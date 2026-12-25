//
//  FrontWindowControls.swift
//  leanring-buddy
//
//  Reads the names and positions of the buttons, links and menus in the app
//  the user is looking at, so Claude can point at them exactly instead of
//  estimating where they are from the screenshot.
//

import AppKit
import ApplicationServices

nonisolated struct FrontWindowControl: Sendable, Equatable {
    let kind: String
    let name: String
    /// Accessibility coordinates: points from the top left of the main screen.
    let frame: CGRect
}

nonisolated enum FrontWindowControlReader {

    private static let controlKindsByRole = [
        "AXButton": "button", "AXLink": "link", "AXTextField": "text field", "AXTextArea": "text area",
        "AXPopUpButton": "pop-up menu", "AXMenuButton": "menu button", "AXCheckBox": "checkbox",
        "AXRadioButton": "tab", "AXComboBox": "combo box", "AXDisclosureTriangle": "disclosure arrow",
        "AXSlider": "slider", "AXRow": "row"
    ]

    /// Text typed into these is the user's content, not a name for the control.
    private static let rolesHoldingUserText: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]

    /// Chromium browsers only describe their web pages once something asks them to.
    private static let chromiumBrowserBundleIdentifiers: Set<String> = [
        "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"
    ]

    /// Enough for a busy web page while keeping the request small.
    private static let maximumControlCount = 150
    private static let maximumNameLength = 60

    /// Walks the focused window breadth first, so that when time runs out on a
    /// huge window the toolbar and sidebar have already been read.
    static func readControls(
        processIdentifier: pid_t,
        bundleIdentifier: String?,
        timeLimit: TimeInterval = 1.5
    ) -> [FrontWindowControl] {
        let application = AXUIElementCreateApplication(processIdentifier)
        // A hung app must not hold up the reply
        AXUIElementSetMessagingTimeout(application, 0.25)
        askAppToDescribeItsContents(application, bundleIdentifier: bundleIdentifier)

        let deadline = Date().addingTimeInterval(timeLimit)
        var controls = menuBarControls(of: application)

        guard let window = focusedWindow(of: application),
              let windowFrame = details(of: window).frame else { return controls }

        // Each element is queued with the area it can be seen in, so rows
        // scrolled out of a list are left out
        var elementsToVisit: [(element: AXUIElement, visibleArea: CGRect)] = [(window, windowFrame)]
        var nextIndex = 0

        while nextIndex < elementsToVisit.count,
              controls.count < maximumControlCount,
              Date() < deadline {
            let (element, visibleArea) = elementsToVisit[nextIndex]
            nextIndex += 1

            let elementDetails = details(of: element)
            var visibleAreaForChildren = visibleArea

            if let frame = elementDetails.frame, frame.width > 0, frame.height > 0 {
                if !frame.intersects(visibleArea) { continue }
                if elementDetails.role == "AXScrollArea" {
                    visibleAreaForChildren = visibleArea.intersection(frame)
                }
                if let kind = controlKindsByRole[elementDetails.role],
                   frame.width > 3, frame.height > 3,
                   visibleArea.contains(CGPoint(x: frame.midX, y: frame.midY)),
                   let name = name(of: element, details: elementDetails) {
                    controls.append(FrontWindowControl(kind: kind, name: name, frame: frame))
                }
            }

            for child in elementDetails.children {
                elementsToVisit.append((child, visibleAreaForChildren))
            }
        }

        return controls
    }

    private static func askAppToDescribeItsContents(_ application: AXUIElement, bundleIdentifier: String?) {
        // Electron apps listen for this one, and everything else ignores it
        AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        guard let bundleIdentifier, chromiumBrowserBundleIdentifiers.contains(bundleIdentifier),
              attribute(application, "AXEnhancedUserInterface") as? Bool != true else { return }
        AXUIElementSetAttributeValue(application, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        // The browser builds its description in the background the first time
        Thread.sleep(forTimeInterval: 0.5)
    }

    private static func focusedWindow(of application: AXUIElement) -> AXUIElement? {
        if let window = attribute(application, "AXFocusedWindow") ?? attribute(application, "AXMainWindow") {
            return (window as! AXUIElement)
        }
        return (attribute(application, "AXWindows") as? [AXUIElement])?.first
    }

    /// Only the titles along the top: what is inside a closed menu is not on screen.
    private static func menuBarControls(of application: AXUIElement) -> [FrontWindowControl] {
        guard let menuBar = attribute(application, "AXMenuBar") else { return [] }
        return details(of: menuBar as! AXUIElement).children.compactMap { menuBarItem in
            let itemDetails = details(of: menuBarItem)
            guard let title = tidied(itemDetails.title), let frame = itemDetails.frame else { return nil }
            return FrontWindowControl(kind: "menu", name: title, frame: frame)
        }
    }

    private struct ElementDetails {
        var role = ""
        var title: String?
        var description: String?
        var frame: CGRect?
        var children: [AXUIElement] = []
    }

    /// Asks for everything in one message, which is much faster than one at a time.
    private static func details(of element: AXUIElement) -> ElementDetails {
        let attributeNames = ["AXRole", "AXTitle", "AXDescription", "AXPosition", "AXSize", "AXChildren", "AXVisibleRows"]
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributeNames as CFArray, [], &values) == .success,
              let values = values as? [AnyObject], values.count == attributeNames.count else { return ElementDetails() }

        var elementDetails = ElementDetails()
        elementDetails.role = values[0] as? String ?? ""
        elementDetails.title = values[1] as? String
        elementDetails.description = values[2] as? String

        // A missing attribute comes back as an error value, which the type check rejects
        var origin = CGPoint.zero
        var size = CGSize.zero
        if CFGetTypeID(values[3]) == AXValueGetTypeID(), CFGetTypeID(values[4]) == AXValueGetTypeID(),
           AXValueGetValue(values[3] as! AXValue, .cgPoint, &origin),
           AXValueGetValue(values[4] as! AXValue, .cgSize, &size) {
            elementDetails.frame = CGRect(origin: origin, size: size)
        }

        // Long tables list every row as a child, but only the visible ones matter
        let visibleRows = values[6] as? [AXUIElement]
        let allChildren = values[5] as? [AXUIElement] ?? []
        if let visibleRows, !visibleRows.isEmpty {
            let otherChildren = allChildren.filter { child in
                attribute(child, "AXRole") as? String != "AXRow"
            }
            elementDetails.children = visibleRows + otherChildren
        } else {
            elementDetails.children = allChildren
        }
        return elementDetails
    }

    private static func name(of element: AXUIElement, details elementDetails: ElementDetails) -> String? {
        if let name = tidied(elementDetails.title) ?? tidied(elementDetails.description) { return name }
        if let labelElement = attribute(element, "AXTitleUIElement"),
           let name = tidied(attribute(labelElement as! AXUIElement, "AXValue") as? String) { return name }
        if let name = tidied(attribute(element, "AXPlaceholderValue") as? String) { return name }
        if !rolesHoldingUserText.contains(elementDetails.role),
           let name = tidied(textInside(element).joined(separator: " ")) { return name }
        return tidied(attribute(element, "AXHelp") as? String)
    }

    /// Links and sidebar rows often carry their name as text inside them.
    private static func textInside(_ element: AXUIElement, depth: Int = 0) -> [String] {
        guard depth <= 3 else { return [] }
        var foundText: [String] = []
        for child in details(of: element).children.prefix(8) {
            if attribute(child, "AXRole") as? String == "AXStaticText" {
                if let value = attribute(child, "AXValue") as? String { foundText.append(value) }
            } else {
                foundText += textInside(child, depth: depth + 1)
            }
            if foundText.count >= 2 { break }
        }
        return foundText
    }

    private static func attribute(_ element: AXUIElement, _ attributeName: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attributeName as CFString, &value) == .success ? value : nil
    }

    /// One line, no double quotes (the list wraps names in them), not too long.
    private static func tidied(_ text: String?) -> String? {
        guard let text else { return nil }
        let singleLine = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: "\"", with: "'")
        return singleLine.isEmpty ? nil : String(singleLine.prefix(maximumNameLength))
    }
}

/// Turns the controls into the text sent to Claude next to a screenshot.
nonisolated enum FrontWindowControlList {

    /// The list for one screenshot, in that screenshot's pixels, or nil when
    /// none of the controls are on that screen.
    static func text(
        for controls: [FrontWindowControl],
        displayFrame: CGRect,
        screenshotWidthInPixels: Int,
        screenshotHeightInPixels: Int,
        mainScreenHeight: CGFloat
    ) -> String? {
        let pixelsPerPointAcross = CGFloat(screenshotWidthInPixels) / displayFrame.width
        let pixelsPerPointDown = CGFloat(screenshotHeightInPixels) / displayFrame.height

        let lines: [String] = controls.compactMap { control in
            // displayFrame is in AppKit coordinates, which count up from the
            // bottom of the main screen, so flip the control to match
            let center = CGPoint(x: control.frame.midX, y: mainScreenHeight - control.frame.midY)
            guard displayFrame.contains(center) else { return nil }

            let pixelX = Int(((center.x - displayFrame.minX) * pixelsPerPointAcross).rounded())
            let pixelY = Int(((displayFrame.maxY - center.y) * pixelsPerPointDown).rounded())
            let pixelWidth = Int((control.frame.width * pixelsPerPointAcross).rounded())
            let pixelHeight = Int((control.frame.height * pixelsPerPointDown).rounded())
            return "\(control.kind) \"\(control.name)\" center \(pixelX),\(pixelY) size \(pixelWidth)x\(pixelHeight)"
        }

        guard !lines.isEmpty else { return nil }
        return "controls in the front app, read from macOS:\n" + lines.joined(separator: "\n")
    }
}
