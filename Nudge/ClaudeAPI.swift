//
//  ClaudeAPI.swift
//  Claude API Implementation with streaming support
//

import Foundation

/// Claude API helper with streaming for progressive text display.
class ClaudeAPI {
    private static let tlsWarmupLock = NSLock()
    private static var hasStartedTLSWarmup = false

    private let apiURL = URL(string: "https://api.anthropic.com/v1/messages")!
    var model: String
    private let session: URLSession

    init(model: String = "claude-sonnet-5-5") {
        self.model = model

        // Use .default instead of .ephemeral so TLS session tickets are cached.
        // Ephemeral sessions do a full TLS handshake on every request, which causes
        // transient -1200 (errSSLPeerHandshakeFail) errors with large image payloads.
        // Disable URL/cookie caching to avoid storing responses or credentials on disk.
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = true
        config.urlCache = nil
        config.httpCookieStorage = nil
        self.session = URLSession(configuration: config)

        // Fire a lightweight HEAD request in the background to pre-establish the TLS
        // connection. This caches the TLS session ticket so the first real API call
        // (which carries a large image payload) doesn't need a cold TLS handshake.
        warmUpTLSConnectionIfNeeded()
    }

    private func makeAPIRequest() throws -> URLRequest {
        // Read on every request so a newly saved key applies without a relaunch
        guard let anthropicAPIKey = KeychainAPIKeyStore.read(.anthropic) else {
            throw NSError(
                domain: "ClaudeAPI",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No Anthropic API key. Add one in the notch panel."]
            )
        }

        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(anthropicAPIKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        return request
    }

    /// Detects the MIME type of image data by inspecting the first bytes.
    /// Screen captures from ScreenCaptureKit are JPEG, but pasted images from the
    /// clipboard are PNG. The API rejects requests where the declared media_type
    /// doesn't match the actual image format.
    private func detectImageMediaType(for imageData: Data) -> String {
        // PNG files start with the 8-byte signature: 89 50 4E 47 0D 0A 1A 0A
        if imageData.count >= 4 {
            let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
            let firstFourBytes = [UInt8](imageData.prefix(4))
            if firstFourBytes == pngSignature {
                return "image/png"
            }
        }
        // Default to JPEG — screen captures use JPEG compression
        return "image/jpeg"
    }

    /// Sends a no-op HEAD request to the API host to establish and cache a TLS session.
    /// Failures are silently ignored — this is purely an optimization.
    private func warmUpTLSConnectionIfNeeded() {
        Self.tlsWarmupLock.lock()
        let shouldStartTLSWarmup = !Self.hasStartedTLSWarmup
        if shouldStartTLSWarmup {
            Self.hasStartedTLSWarmup = true
        }
        Self.tlsWarmupLock.unlock()

        guard shouldStartTLSWarmup else { return }

        guard var warmupURLComponents = URLComponents(url: apiURL, resolvingAgainstBaseURL: false) else {
            return
        }

        // The TLS session ticket is host-scoped, so warming the root host is enough.
        // Hitting the host instead of `/v1/messages` avoids extra endpoint-specific noise.
        warmupURLComponents.path = "/"
        warmupURLComponents.query = nil
        warmupURLComponents.fragment = nil

        guard let warmupURL = warmupURLComponents.url else {
            return
        }

        var warmupRequest = URLRequest(url: warmupURL)
        warmupRequest.httpMethod = "HEAD"
        warmupRequest.timeoutInterval = 10
        session.dataTask(with: warmupRequest) { _, _, _ in
            // Response doesn't matter — the TLS handshake is the goal
        }.resume()
    }

    /// Send a vision request to Claude with streaming.
    /// Calls `onTextChunk` on the main actor each time new text arrives so the UI updates progressively.
    /// Returns the full accumulated text and total duration when the stream completes.
    func analyzeImageStreaming(
        attachedFiles: [AttachedFile] = [],
        images: [(data: Data, label: String)],
        systemPrompt: String,
        conversationHistory: [(userPlaceholder: String, assistantResponse: String)] = [],
        userPrompt: String,
        allowsWebSearch: Bool = false,
        onWebSearchStarted: (@MainActor @Sendable () -> Void)? = nil,
        onTextChunk: @MainActor @Sendable (String) -> Void
    ) async throws -> (text: String, duration: TimeInterval) {
        let startTime = Date()

        var request = try makeAPIRequest()

        // Build messages array
        var messages: [[String: Any]] = []

        for (userPlaceholder, assistantResponse) in conversationHistory {
            messages.append(["role": "user", "content": userPlaceholder])
            messages.append(["role": "assistant", "content": assistantResponse])
        }

        // Build current message with the attached files, all labeled images and
        // the prompt. Claude reads documents best when they come first
        var contentBlocks: [[String: Any]] = AttachedFile.contentBlocks(for: attachedFiles)
        for image in images {
            contentBlocks.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": detectImageMediaType(for: image.data),
                    "data": image.data.base64EncodedString()
                ]
            ])
            contentBlocks.append([
                "type": "text",
                "text": image.label
            ])
        }
        contentBlocks.append([
            "type": "text",
            "text": userPrompt
        ])
        messages.append(["role": "user", "content": contentBlocks])

        var body: [String: Any] = [
            "model": model,
            // Room for a drawing after the answer. This is only a ceiling: a
            // short reply costs the same as with a lower one.
            // Sonnet 5.5 counts the same text as more tokens than 4.6 did.
            "max_tokens": 5500,
            "stream": true,
            "system": systemPrompt,
            "messages": messages
        ]
        if model == "claude-sonnet-5-5" {
            // Turns thinking off so the reply starts sooner. Only Sonnet 5.5
            // accepts this, so it is never sent with Opus.
            body["thinking"] = ["type": "between_tools"]
            body["output_config"] = ["effort": "high"]
            // If a safety check declines the request, the API retries it on
            // another model where it can.
            body["fallbacks"] = "default"
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        if allowsWebSearch {
            // Anthropic runs the searches inside this same request. The basic
            // version, because result filtering adds a code step and more wait.
            body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 3]]
        }

        let bodyData = try JSONSerialization.data(withJSONObject: body)
        request.httpBody = bodyData
        let payloadMB = Double(bodyData.count) / 1_048_576.0
        print("🌐 Claude streaming request: \(String(format: "%.1f", payloadMB))MB, \(images.count) image(s)")

        // Use bytes streaming for SSE (Server-Sent Events)
        let (byteStream, response) = try await session.bytes(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw NSError(
                domain: "ClaudeAPI",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid HTTP response"]
            )
        }

        // If non-2xx status, read the full body as error text
        guard (200...299).contains(httpResponse.statusCode) else {
            var errorBodyChunks: [String] = []
            for try await line in byteStream.lines {
                errorBodyChunks.append(line)
            }
            let errorBody = errorBodyChunks.joined(separator: "\n")
            // Web search can be turned off for the whole account in the Claude
            // Console, which rejects the request. Answer without it instead.
            if allowsWebSearch, httpResponse.statusCode == 400,
               errorBody.localizedCaseInsensitiveContains("web search") || errorBody.contains("web_search") {
                NudgeLog.record("web search rejected by the API, answering without it")
                return try await analyzeImageStreaming(
                    attachedFiles: attachedFiles,
                    images: images,
                    systemPrompt: systemPrompt,
                    conversationHistory: conversationHistory,
                    userPrompt: userPrompt,
                    onTextChunk: onTextChunk
                )
            }
            throw NSError(
                domain: "ClaudeAPI",
                code: httpResponse.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "API Error (\(httpResponse.statusCode)): \(errorBody)"]
            )
        }

        // Parse SSE stream — each event is "data: {json}\n\n"
        var accumulatedResponseText = ""
        // Counted however the stream ends, as a reply cut off is still billed
        var usage = ClaudeUsage(requestedModel: model)
        defer { APISpendStore.shared.add(usage) }
        // Text before and after a search arrives as separate blocks, which
        // would otherwise run together as one word
        var needsSpaceAfterSearch = false

        for try await line in byteStream.lines {
            // SSE lines look like: "data: {...}"
            guard line.hasPrefix("data: ") else { continue }
            let jsonString = String(line.dropFirst(6)) // Drop "data: " prefix

            // End of stream marker
            guard jsonString != "[DONE]" else { break }

            guard let jsonData = jsonString.data(using: .utf8),
                  let eventPayload = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                  let eventType = eventPayload["type"] as? String else {
                continue
            }
            usage.read(event: eventPayload)

            if eventType == "content_block_start",
               let contentBlock = eventPayload["content_block"] as? [String: Any],
               contentBlock["type"] as? String == "server_tool_use" {
                // The query is left out of the log, since it says what was asked
                NudgeLog.record("searching the web")
                await onWebSearchStarted?()
                needsSpaceAfterSearch = !accumulatedResponseText.isEmpty
            }

            // A declined request still succeeds, possibly with no text at all
            if eventType == "message_delta",
               let delta = eventPayload["delta"] as? [String: Any],
               delta["stop_reason"] as? String == "refusal",
               accumulatedResponseText.isEmpty {
                throw NSError(
                    domain: "ClaudeAPI",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Claude declined to answer that."]
                )
            }

            // We care about content_block_delta events that contain text chunks
            if eventType == "content_block_delta",
               let delta = eventPayload["delta"] as? [String: Any],
               let deltaType = delta["type"] as? String,
               deltaType == "text_delta",
               let textChunk = delta["text"] as? String {
                if needsSpaceAfterSearch {
                    accumulatedResponseText += " "
                    needsSpaceAfterSearch = false
                }
                accumulatedResponseText += textChunk
                // Send the accumulated text so far to the UI for progressive rendering
                let currentAccumulatedText = accumulatedResponseText
                await onTextChunk(currentAccumulatedText)
            }
        }

        let duration = Date().timeIntervalSince(startTime)
        return (text: accumulatedResponseText, duration: duration)
    }

    /// A streamed request with words only, for a job given to a model of its
    /// own. Returns the text and why the reply ended.
    func writeStreaming(
        model: String,
        systemPrompt: String,
        userPrompt: String,
        allowsFallbackModel: Bool = true,
        onTextChunk: @MainActor @Sendable (String) -> Void
    ) async throws -> (text: String, stopReason: String?) {
        var request = try makeAPIRequest()
        var body: [String: Any] = [
            "model": model,
            // A large model runs to about 5,000 tokens. Only a ceiling.
            "max_tokens": 10_000,
            "stream": true,
            "system": systemPrompt,
            "messages": [["role": "user", "content": userPrompt]],
            // Nearly as good as higher settings at this, and quicker and cheaper
            "output_config": ["effort": "low"]
        ]
        if allowsFallbackModel {
            // Should a safety filter wrongly decline, another model answers
            body["fallbacks"] = "default"
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (byteStream, response) = try await session.bytes(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1

        guard (200...299).contains(statusCode) else {
            var errorBodyChunks: [String] = []
            for try await line in byteStream.lines {
                errorBodyChunks.append(line)
            }
            let errorBody = errorBodyChunks.joined(separator: "\n")
            // The fallback is an extra that must not be able to stop the request
            if allowsFallbackModel, statusCode == 400, errorBody.localizedCaseInsensitiveContains("fallback") {
                NudgeLog.record("fallback model rejected by the API, asking without it")
                return try await writeStreaming(
                    model: model,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    allowsFallbackModel: false,
                    onTextChunk: onTextChunk
                )
            }
            throw NSError(
                domain: "ClaudeAPI",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "API Error (\(statusCode)): \(errorBody)"]
            )
        }

        var accumulatedText = ""
        var stopReason: String?
        var usage = ClaudeUsage(requestedModel: model)
        defer { APISpendStore.shared.add(usage) }
        for try await line in byteStream.lines {
            guard line.hasPrefix("data: "),
                  let jsonData = String(line.dropFirst(6)).data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else { continue }
            usage.read(event: event)

            // The API can give up partway through, for example when overloaded
            if event["type"] as? String == "error" {
                throw NSError(
                    domain: "ClaudeAPI",
                    code: statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "The reply was cut off by an API error: \(event["error"] ?? "unknown")"]
                )
            }
            guard let delta = event["delta"] as? [String: Any] else { continue }

            if delta["type"] as? String == "text_delta", let textChunk = delta["text"] as? String {
                accumulatedText += textChunk
                let textSoFar = accumulatedText
                await onTextChunk(textSoFar)
            } else if let reason = delta["stop_reason"] as? String {
                stopReason = reason
            }
        }
        return (text: accumulatedText, stopReason: stopReason)
    }

}
