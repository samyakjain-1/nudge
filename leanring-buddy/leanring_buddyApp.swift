//
//  leanring_buddyApp.swift
//  leanring-buddy
//
//  Notch-only companion app. No dock icon, no main window — just an
//  always-available tab at the laptop's notch. Clicking it opens a floating
//  panel with companion voice controls.
//

import ServiceManagement
import SwiftUI

@main
struct leanring_buddyApp: App {
    @NSApplicationDelegateAdaptor(CompanionAppDelegate.self) var appDelegate

    var body: some Scene {
        // The app lives entirely in the notch panel managed by the AppDelegate.
        // This empty Settings scene satisfies SwiftUI's requirement for at least
        // one scene but is never shown (LSUIElement=true removes the app menu).
        Settings {
            EmptyView()
        }
    }
}

/// Manages the companion lifecycle: creates the notch panel and starts
/// the companion voice pipeline on launch.
@MainActor
final class CompanionAppDelegate: NSObject, NSApplicationDelegate {
    private var notchPanelManager: NotchPanelManager?
    private var dockPreviewController: DockPreviewController?
    private let companionManager = CompanionManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NudgeLog.start()
        print("🎯 Nudge: Starting...")
        print("🎯 Nudge: Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")")

        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 0])

        notchPanelManager = NotchPanelManager(companionManager: companionManager)
        companionManager.start()
        dockPreviewController = DockPreviewController(companionManager: companionManager)
        dockPreviewController?.start()
        // Auto-open the panel if the user still needs to do something:
        // they haven't onboarded yet, permissions were revoked, or an API key
        // is missing.
        if !companionManager.hasCompletedOnboarding
            || !companionManager.allPermissionsGranted
            || !companionManager.hasAllAPIKeys {
            notchPanelManager?.showPanelOnLaunch()
        }
        registerAsLoginItemIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NudgeLog.record("quitting normally")
        companionManager.stop()
    }

    /// Registers the app as a login item so it launches automatically on
    /// startup. Uses SMAppService which shows the app in System Settings >
    /// General > Login Items, letting the user toggle it off if they want.
    private func registerAsLoginItemIfNeeded() {
        let loginItemService = SMAppService.mainApp
        if loginItemService.status != .enabled {
            do {
                try loginItemService.register()
                print("🎯 Nudge: Registered as login item")
            } catch {
                print("⚠️ Nudge: Failed to register as login item: \(error)")
            }
        }
    }
}
