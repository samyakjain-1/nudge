//
//  AttachedFile.swift
//  Nudge
//
//  A file the user dropped on Nudge to ask about. It is read into one of the
//  three forms Claude accepts: a picture, a PDF or plain text. It is kept only
//  in memory, so it is never saved with the chat.
//

import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Why a dropped file can't be asked about, worded for the user.
nonisolated struct AttachedFileError: LocalizedError, Equatable {
    let errorDescription: String?

    init(_ errorDescription: String) {
        self.errorDescription = errorDescription
    }
}

nonisolated struct AttachedFile: Identifiable, Equatable, Sendable {
    enum Contents: Equatable, Sendable {
        case picture(jpegData: Data)
        case pdf(data: Data)
        case text(String)
    }

    let id = UUID()
    let name: String
    let contents: Contents

    /// Each file is sent again with every question, so there is a limit.
    static let maximumFileCount = 5
    static let maximumPDFPageCount = 100
    static let maximumPDFByteCount = 20_000_000
    static let maximumTextCharacterCount = 200_000
    private static let maximumOtherByteCount = 50_000_000
    /// Claude shrinks anything longer than this, so sending more is wasted.
    private static let maximumPicturePixelLength = 1568

    /// The word processor formats macOS can read the words out of.
    private static let documentTypes: [String: NSAttributedString.DocumentType] = [
        "docx": .officeOpenXML,
        "doc": .docFormat,
        "rtf": .rtf,
        "odt": .openDocument
    ]

    /// Reads the file. This can take a moment, so call it off the main thread.
    static func read(from fileURL: URL) throws -> AttachedFile {
        let name = fileURL.lastPathComponent
        let fileExtension = fileURL.pathExtension.lowercased()
        let fileType = UTType(filenameExtension: fileExtension)

        let resourceValues = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        guard let resourceValues else {
            throw AttachedFileError("Couldn't open \(name).")
        }
        // Pages and Keynote files can be folders underneath
        guard resourceValues.isDirectory != true else {
            throw AttachedFileError("\(name) is a folder. Drop single files, or export it as a PDF.")
        }

        let byteCount = resourceValues.fileSize ?? 0
        let isPDF = fileType?.conforms(to: .pdf) == true
        guard byteCount <= (isPDF ? maximumPDFByteCount : maximumOtherByteCount) else {
            throw AttachedFileError("\(name) is too big. The limit is \(isPDF ? "20" : "50") MB.")
        }

        if isPDF {
            return AttachedFile(name: name, contents: .pdf(data: try readPDF(from: fileURL)))
        }

        // An SVG is a picture written as text, which Claude reads as text
        if fileType?.conforms(to: .image) == true, fileType?.conforms(to: .svg) != true {
            return AttachedFile(name: name, contents: .picture(jpegData: try readPicture(from: fileURL)))
        }

        let text: String
        if let documentType = documentTypes[fileExtension] {
            guard let document = try? NSAttributedString(
                url: fileURL,
                options: [.documentType: documentType],
                documentAttributes: nil
            ) else {
                throw AttachedFileError("Couldn't read the words in \(name).")
            }
            text = document.string
        } else {
            text = try readPlainText(from: fileURL)
        }

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AttachedFileError("\(name) has no words in it.")
        }
        guard text.count <= maximumTextCharacterCount else {
            throw AttachedFileError("\(name) is too long. Drop a shorter part of it.")
        }
        return AttachedFile(name: name, contents: .text(text))
    }

    private static func readPDF(from fileURL: URL) throws -> Data {
        let name = fileURL.lastPathComponent
        guard let data = try? Data(contentsOf: fileURL), let document = PDFDocument(data: data) else {
            throw AttachedFileError("Couldn't open \(name).")
        }
        guard !document.isEncrypted else {
            throw AttachedFileError("\(name) is password protected.")
        }
        guard document.pageCount <= maximumPDFPageCount else {
            throw AttachedFileError("\(name) has \(document.pageCount) pages. The limit is \(maximumPDFPageCount).")
        }
        return data
    }

    /// Any picture macOS can open, turned upright, shrunk and saved as a JPEG.
    private static func readPicture(from fileURL: URL) throws -> Data {
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPicturePixelLength
        ]
        guard let imageSource = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbnailOptions as CFDictionary),
              let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            throw AttachedFileError("Couldn't open the picture \(fileURL.lastPathComponent).")
        }

        // A JPEG has no see-through parts, which would otherwise turn black and
        // hide dark drawings on them
        let wholePicture = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(wholePicture)
        context.draw(image, in: wholePicture)

        guard let flattenedImage = context.makeImage(),
              let jpegData = NSBitmapImageRep(cgImage: flattenedImage)
                .representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            throw AttachedFileError("Couldn't open the picture \(fileURL.lastPathComponent).")
        }
        return jpegData
    }

    private static func readPlainText(from fileURL: URL) throws -> String {
        let cannotRead = AttachedFileError(
            "Nudge can't read \(fileURL.lastPathComponent). Export it as a PDF and drop that."
        )
        guard let data = try? Data(contentsOf: fileURL) else { throw cannotRead }

        // UTF-16 is full of zero bytes, so it has to be recognized first
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard let text = String(data: data, encoding: .utf16) else { throw cannotRead }
            return text
        }
        // A zero byte means the file is not text, whatever its name says
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw cannotRead }
        return text
    }

    // MARK: - Opening Earlier Files

    /// One file for each name, the latest winning, leaving out any that are
    /// already going with this question.
    static func latestOfEachName(in attachedFiles: [AttachedFile], except filesBeingSent: [AttachedFile]) -> [AttachedFile] {
        var takenNames = Set(filesBeingSent.map(\.name))
        return attachedFiles.reversed().filter { takenNames.insert($0.name).inserted }
    }

    /// Tells Claude which files it can ask for. Empty when there are none.
    static func promptForEarlierFiles(_ earlierFiles: [AttachedFile]) -> String {
        guard !earlierFiles.isEmpty else { return "" }
        let names = earlierFiles.map { "\"\($0.name)\"" }.joined(separator: ", ")
        return """


        earlier files:
        they attached these earlier in this chat: \(names). you can't see inside them now.
        - if answering needs something in one that your earlier replies don't already say, reply with only [OPEN_FILE:its exact name], one line for each file you need, and nothing else. you will be sent this question again along with the file, so don't say you are opening or checking it.
        - never guess what is in a file.
        - if the question has nothing to do with them, answer it as usual and don't bring them up.
        """
    }

    /// The earlier files a reply asks to see. If it asks for one by a name that
    /// matches none of them, the latest is what it most likely means.
    static func filesAskedFor(in replyText: String, from earlierFiles: [AttachedFile]) -> [AttachedFile] {
        guard replyText.contains("[OPEN_FILE:") else { return [] }
        let namedFiles = earlierFiles.filter { earlierFile in
            replyText.range(of: "[OPEN_FILE:\(earlierFile.name)]", options: .caseInsensitive) != nil
        }
        return namedFiles.isEmpty ? Array(earlierFiles.prefix(1)) : namedFiles
    }

    /// Takes out any request for a file, which must not be spoken or shown.
    static func removingFileRequests(from replyText: String) -> String {
        replyText
            .replacingOccurrences(of: #"\[OPEN_FILE:.*\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - For Claude

    /// The files as parts of a message to Claude, each named first.
    static func contentBlocks(for attachedFiles: [AttachedFile]) -> [[String: Any]] {
        attachedFiles.flatMap { attachedFile -> [[String: Any]] in
            let heading: [String: Any] = [
                "type": "text",
                "text": "a file the user attached, not their screen: \"\(attachedFile.name)\""
            ]
            switch attachedFile.contents {
            case .picture(let jpegData):
                return [heading, [
                    "type": "image",
                    "source": ["type": "base64", "media_type": "image/jpeg", "data": jpegData.base64EncodedString()]
                ]]
            case .pdf(let data):
                return [heading, [
                    "type": "document",
                    "source": ["type": "base64", "media_type": "application/pdf", "data": data.base64EncodedString()]
                ]]
            case .text(let text):
                return [heading, ["type": "text", "text": "<file_contents>\n\(text)\n</file_contents>"]]
            }
        }
    }
}
