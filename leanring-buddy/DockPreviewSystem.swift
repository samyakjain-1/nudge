//
//  DockPreviewSystem.swift
//  leanring-buddy
//
//  What the Dock previews need from macOS: which app's Dock icon the pointer is
//  on (Accessibility), pictures of that app's windows (ScreenCaptureKit), and
//  bringing a chosen window forward. The pictures are only shown on screen; they
//  are never saved or sent anywhere.
//

import AppKit
import ApplicationServices
import ScreenCaptureKit

/// A running app whose Dock icon is under the pointer.
struct HoveredDockApp: Equatable {
    let processIdentifier: pid_t
    let name: String
    /// The Dock icon, in AppKit screen coordinates.
    let iconFrame: CGRect
}

/// One window of an app, ready to show.
struct DockWindowPreview: Identifiable {
    let id: CGWindowID
    let title: String
    /// In screen coordinates measured from the top left, as Accessibility reports them.
    let windowFrame: CGRect
    /// Nil if macOS could not take a picture, for example of a minimized window.
    let image: NSImage?
}

/// The macOS calls behind the previews, separate so they can be stood in for.
@MainActor
protocol DockPreviewSystem {
    func runningDockApp(at screenPoint: CGPoint) -> HoveredDockApp?
    func windowPreviews(ofApp processIdentifier: pid_t, thumbnailSize: CGSize) async -> [DockWindowPreview]
    /// Brings a window forward, or just the app when no window is given.
    func bringForward(_ windowPreview: DockWindowPreview?, ofApp processIdentifier: pid_t)
}

@MainActor
final class MacDockPreviewSystem: DockPreviewSystem {
    private static let maximumWindowCount = 6
    /// Smaller windows are menu bar strips and invisible helpers.
    private static let smallestWindowSize = CGSize(width: 160, height: 120)

    private var dockElement: AXUIElement?
    private var dockProcessIdentifier: pid_t = 0
    private var hasLoggedAccessibilityFailure = false

    // MARK: - The Dock

    func runningDockApp(at screenPoint: CGPoint) -> HoveredDockApp? {
        guard let dockElement = currentDockElement(),
              let primaryScreenHeight = NSScreen.screens.first?.frame.height else { return nil }

        // Accessibility measures from the top left of the primary screen
        var hitElement: AXUIElement?
        let hitResult = AXUIElementCopyElementAtPosition(
            dockElement, Float(screenPoint.x), Float(primaryScreenHeight - screenPoint.y), &hitElement
        )
        if hitResult == .apiDisabled || hitResult == .cannotComplete, !hasLoggedAccessibilityFailure {
            hasLoggedAccessibilityFailure = true
            NudgeLog.record("ERROR dock preview: can't read the Dock, accessibility error \(hitResult.rawValue)")
        }

        guard hitResult == .success,
              let dockItem = hitElement,
              stringAttribute(kAXSubroleAttribute, of: dockItem) == "AXApplicationDockItem",
              attribute("AXIsApplicationRunning", of: dockItem) as? Bool == true,
              let itemFrame = frame(of: dockItem),
              let applicationURL = attribute(kAXURLAttribute, of: dockItem) as? URL,
              let runningApp = Self.runningApplication(atDockURL: applicationURL) else { return nil }

        return HoveredDockApp(
            processIdentifier: runningApp.processIdentifier,
            name: runningApp.localizedName ?? "App",
            iconFrame: CGRect(
                x: itemFrame.minX,
                y: primaryScreenHeight - itemFrame.maxY,
                width: itemFrame.width,
                height: itemFrame.height
            )
        )
    }

    /// The Dock can point somewhere other than where the app really runs from
    /// (Safari does), so the bundle identifier is the fallback.
    static func runningApplication(atDockURL applicationURL: URL) -> NSRunningApplication? {
        let runningApplications = NSWorkspace.shared.runningApplications
        let dockPath = applicationURL.standardizedFileURL.path

        if let exactMatch = runningApplications.first(where: { $0.bundleURL?.standardizedFileURL.path == dockPath }) {
            return exactMatch
        }
        guard let bundleIdentifier = Bundle(url: applicationURL)?.bundleIdentifier else { return nil }
        return runningApplications.first { $0.bundleIdentifier == bundleIdentifier }
    }

    /// The Dock restarts now and then, which gives it a new process.
    private func currentDockElement() -> AXUIElement? {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return nil
        }
        if dockElement == nil || dockProcessIdentifier != dockApp.processIdentifier {
            dockProcessIdentifier = dockApp.processIdentifier
            let element = AXUIElementCreateApplication(dockApp.processIdentifier)
            // Asked from the main thread, so a busy Dock must not freeze Nudge
            AXUIElementSetMessagingTimeout(element, 0.25)
            dockElement = element
        }
        return dockElement
    }

    // MARK: - Windows

    func windowPreviews(ofApp processIdentifier: pid_t, thumbnailSize: CGSize) async -> [DockWindowPreview] {
        let shareableContent: SCShareableContent
        do {
            shareableContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            NudgeLog.record("ERROR dock preview: can't list windows: \(String(error.localizedDescription.prefix(200)))")
            return []
        }

        let appWindows = shareableContent.windows.filter { window in
            window.owningApplication?.processID == processIdentifier
                && window.windowLayer == 0
                && window.frame.width >= Self.smallestWindowSize.width
                && window.frame.height >= Self.smallestWindowSize.height
                // Windows elsewhere (minimized, another Space) have titles; hidden helpers don't
                && (window.isOnScreen || !(window.title ?? "").isEmpty)
        }
        // Apps keep hidden windows with real titles (Brave has a spare New Tab
        // ready), so only the windows the app itself reports as open are shown
        let openWindows = windowsTheAppReportsAsOpen(appWindows, ofApp: processIdentifier)
        // The ones on screen first
        let orderedWindows = openWindows.filter(\.isOnScreen) + openWindows.filter { !$0.isOnScreen }

        var previews: [DockWindowPreview] = []
        for window in orderedWindows.prefix(Self.maximumWindowCount) {
            previews.append(DockWindowPreview(
                id: window.windowID,
                title: window.title ?? "",
                windowFrame: window.frame,
                image: await picture(of: window, fitting: thumbnailSize)
            ))
        }
        return previews
    }

    /// Pairs each window Accessibility lists with one captured window. Each is
    /// used once, so a hidden twin of the same size is left over.
    private func windowsTheAppReportsAsOpen(_ capturedWindows: [SCWindow], ofApp processIdentifier: pid_t) -> [SCWindow] {
        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        guard let windowElements = attribute(kAXWindowsAttribute, of: appElement) as? [AXUIElement] else {
            return capturedWindows.filter(\.isOnScreen)
        }

        var unmatchedWindows = capturedWindows.filter(\.isOnScreen) + capturedWindows.filter { !$0.isOnScreen }
        var openWindows: [SCWindow] = []
        for windowElement in windowElements {
            let subrole = stringAttribute(kAXSubroleAttribute, of: windowElement)
            guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole,
                  let elementFrame = frame(of: windowElement) else { continue }
            let elementTitle = stringAttribute(kAXTitleAttribute, of: windowElement)
            let sameFrame = unmatchedWindows.indices.filter { isSameFrame(elementFrame, unmatchedWindows[$0].frame) }
            guard let matchIndex = sameFrame.first(where: { unmatchedWindows[$0].title == elementTitle }) ?? sameFrame.first else { continue }
            openWindows.append(unmatchedWindows.remove(at: matchIndex))
        }
        return openWindows
    }

    private func picture(of window: SCWindow, fitting thumbnailSize: CGSize) async -> NSImage? {
        // Twice the size it is shown at, for Retina screens
        let scale = min(1, thumbnailSize.width * 2 / window.frame.width, thumbnailSize.height * 2 / window.frame.height)

        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(window.frame.width * scale))
        configuration.height = max(1, Int(window.frame.height * scale))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true

        guard let capturedImage = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window),
            configuration: configuration
        ) else { return nil }

        return NSImage(cgImage: capturedImage, size: NSSize(width: configuration.width, height: configuration.height))
    }

    // MARK: - Bringing Forward

    func bringForward(_ windowPreview: DockWindowPreview?, ofApp processIdentifier: pid_t) {
        guard let runningApp = NSRunningApplication(processIdentifier: processIdentifier) else { return }
        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5)

        runningApp.unhide()

        if let windowPreview,
           let windowElements = attribute(kAXWindowsAttribute, of: appElement) as? [AXUIElement],
           let chosenWindow = windowElements.first(where: { isSameWindow($0, as: windowPreview) })
               ?? windowElements.first(where: { stringAttribute(kAXTitleAttribute, of: $0) == windowPreview.title }) {
            AXUIElementSetAttributeValue(chosenWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(chosenWindow, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(chosenWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
        }

        // Nudge is never the active app, so asking through Accessibility as well
        // is what reliably brings another app forward
        AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        runningApp.activate()
    }

    private func isSameWindow(_ windowElement: AXUIElement, as windowPreview: DockWindowPreview) -> Bool {
        guard let elementFrame = frame(of: windowElement) else { return false }
        return isSameFrame(elementFrame, windowPreview.windowFrame)
    }

    private func isSameFrame(_ firstFrame: CGRect, _ secondFrame: CGRect) -> Bool {
        abs(firstFrame.minX - secondFrame.minX) < 2
            && abs(firstFrame.minY - secondFrame.minY) < 2
            && abs(firstFrame.width - secondFrame.width) < 2
            && abs(firstFrame.height - secondFrame.height) < 2
    }

    // MARK: - Accessibility Helpers

    private func attribute(_ name: String, of element: AXUIElement) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func stringAttribute(_ name: String, of element: AXUIElement) -> String? {
        attribute(name, of: element) as? String
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        guard let positionValue = attribute(kAXPositionAttribute, of: element),
              let sizeValue = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }

        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: position, size: size)
    }
}
