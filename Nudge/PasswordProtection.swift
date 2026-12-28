//
//  PasswordProtection.swift
//  Nudge
//
//  Keeps passwords out of what is sent to Claude. While one is being typed no
//  screenshot is taken at all, and a password manager's windows are left out of
//  every screenshot.
//

import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum PasswordProtection {

    /// The start of each password manager's bundle identifier, in lowercase.
    private static let passwordManagerIdentifierPrefixes = [
        "com.apple.passwords",
        "com.apple.keychainaccess",
        "com.1password.",
        "com.agilebits.",
        "com.bitwarden.",
        "com.lastpass.",
        "com.dashlane.",
        "me.proton.pass",
        "org.keepassxc.",
        "in.sinew.enpass",
        "com.markmcguill.strongbox",
        "com.nordpass.",
        "com.nordsec.nordpass",
        "com.callpod.keeper",
        "com.keepersecurity.",
        "com.siber.roboform"
    ]

    static func isPasswordManager(bundleIdentifier: String?) -> Bool {
        guard let lowercasedIdentifier = bundleIdentifier?.lowercased() else { return false }
        return passwordManagerIdentifierPrefixes.contains { lowercasedIdentifier.hasPrefix($0) }
    }

    /// The app a password is being typed in, or nil when none is.
    static func nameOfAppTakingAPassword() -> String? {
        // macOS turns this on for password boxes, so other apps can't read the
        // keys. Some apps, like a terminal, can also leave it on by choice
        if IsSecureEventInputEnabled() {
            return nameOfAppHoldingSecureInput() ?? "an app"
        }

        // Not every password box turns that on, so also look at where the keys go.
        // The front app is asked, as Nudge's own panels never become the front app
        guard let frontApplication = NSWorkspace.shared.frontmostApplication else { return nil }
        let applicationElement = AXUIElementCreateApplication(frontApplication.processIdentifier)
        // An app that has hung must not hold up the request
        AXUIElementSetMessagingTimeout(applicationElement, 0.5)

        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(applicationElement, kAXFocusedUIElementAttribute as CFString, &focusedValue) == .success,
              let focusedValue, CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else { return nil }

        var subroleValue: CFTypeRef?
        AXUIElementCopyAttributeValue(focusedValue as! AXUIElement, kAXSubroleAttribute as CFString, &subroleValue)
        guard subroleValue as? String == kAXSecureTextFieldSubrole as String else { return nil }
        return frontApplication.localizedName ?? "an app"
    }

    private static func nameOfAppHoldingSecureInput() -> String? {
        // macOS has no named constant for this entry
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let processIdentifier = session["kCGSSessionSecureInputPID"] as? Int else { return nil }
        return NSRunningApplication(processIdentifier: pid_t(processIdentifier))?.localizedName
    }
}

/// Why no screenshot was taken.
struct PasswordBeingTypedError: LocalizedError {
    let appName: String

    var errorDescription: String? {
        "No screenshot while a password is being typed in \(appName)."
    }
}
