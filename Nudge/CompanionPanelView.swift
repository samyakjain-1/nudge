//
//  CompanionPanelView.swift
//  Nudge
//
//  The SwiftUI content hosted inside the notch panel: solid grey cards on pure
//  black, in three tabs. Home is a compact status view (or the setup steps),
//  Chat holds the conversation and Settings holds the tiles.
//

import AVFoundation
import SwiftUI

struct CompanionPanelView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var notchPanelLayout: NotchPanelLayout

    private enum PanelTab: String, CaseIterable {
        case home = "Home"
        case chat = "Chat"
        case settings = "Settings"
    }

    @State private var selectedTab: PanelTab = .home
    @State private var draftChatMessage = ""
    @State private var isShowingColorSwatches = false
    @State private var isShowingSubtitleStyles = false
    @State private var typedAnthropicAPIKey = ""
    @State private var isReplacingAPIKeys = false
    @State private var apiKeySaveErrorMessage: String?

    /// True once nothing is left to set up.
    private var isSetupComplete: Bool {
        companionManager.hasCompletedOnboarding
            && companionManager.allPermissionsGranted
            && companionManager.hasAllAPIKeys
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            notchStrip
            tabBar

            Group {
                switch selectedTab {
                case .home:
                    homeTabContent
                case .chat:
                    chatTabContent
                case .settings:
                    settingsTabContent
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(width: notchPanelLayout.contentWidth)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(notchPanelLayout.isExpanded ? 1 : 0)
        .padding(.horizontal, notchPanelLayout.topFlareRadius)
        // Pure black, so there is no seam against the camera housing
        .background(Color.black)
        .clipShape(NotchExpansionShape(
            expansion: notchPanelLayout.isExpanded ? 1 : 0,
            closedNotchTabFrame: notchPanelLayout.closedNotchTabFrame,
            topFlareRadius: notchPanelLayout.topFlareRadius
        ))
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { contentHeight in
            // The window is sized from this view, so tell it to resize
            notchPanelLayout.measuredContentHeight = contentHeight
            NotificationCenter.default.post(name: .nudgePanelContentHeightDidChange, object: nil)
        }
        .onChange(of: notchPanelLayout.isExpanded) { _, isExpanded in
            // The panel always opens on the compact Home tab
            if isExpanded {
                selectedTab = .home
                isShowingColorSwatches = false
                isShowingSubtitleStyles = false
            }
        }
    }

    // MARK: - Notch Strip

    /// The row level with the notch: title on its left, close button on its right.
    private var notchStrip: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                headerCursorIndicator
                    .frame(width: 16, height: 16)

                Text("Nudge")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                    .fixedSize()
            }
            .padding(.leading, 14)
            .frame(maxWidth: .infinity, alignment: .leading)

            // Clicking the notch again closes the panel, as it did when closed
            Color.clear
                .frame(width: notchPanelLayout.notchWidth)
                .contentShape(Rectangle())
                .onTapGesture {
                    NotificationCenter.default.post(name: .nudgeDismissPanel, object: nil)
                }
                .pointerCursor()

            Button(action: {
                NotificationCenter.default.post(name: .nudgeDismissPanel, object: nil)
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(width: 20, height: 20)
                    .background(
                        Circle()
                            .fill(DS.Colors.panelCard)
                    )
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .padding(.trailing, 14)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: notchPanelLayout.notchStripHeight)
    }

    /// Shows what the cursor on screen shows: the arrow, sound bars while it
    /// listens and a spinner while it thinks.
    @ViewBuilder
    private var headerCursorIndicator: some View {
        let cursorColor = companionManager.selectedCursorColor.color

        switch companionManager.voiceState {
        case .listening:
            CursorWaveformView(cursorColor: cursorColor, audioPowerLevel: companionManager.currentAudioPowerLevel)
        case .processing:
            CursorSpinnerView(cursorColor: cursorColor)
        case .idle, .responding:
            CursorArrowIcon(color: cursorColor)
                .frame(width: 11, height: 11)
                .rotationEffect(.degrees(-35))
                // Faded until there is nothing left to set up
                .opacity(isSetupComplete ? 1 : 0.4)
        }
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(PanelTab.allCases, id: \.self) { tab in
                tabButton(tab)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                .fill(DS.Colors.panelCard)
        )
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private func tabButton(_ tab: PanelTab) -> some View {
        let isSelected = selectedTab == tab
        return Button(action: { selectedTab = tab }) {
            Text(tab.rawValue)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isSelected ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                        .fill(isSelected ? DS.Colors.panelSelectedTab : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // MARK: - Home Tab

    private var homeTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if companionManager.isSpeechModelUnavailable {
                panelCard { speechModelStatusRow }
            }
            if let voiceModelStatusText {
                panelCard { voiceModelStatusRow(voiceModelStatusText) }
            }

            if let walkthrough = companionManager.walkthrough {
                walkthroughCard(walkthrough)
            }

            if isSetupComplete {
                readyCard
                shortcutKeysCard
                quickSettingPills
            } else {
                setupSteps
            }
        }
    }

    private func walkthroughCard(_ walkthrough: Walkthrough) -> some View {
        panelCard {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step \(walkthrough.stepNumber)")
                        .font(.system(size: 12))
                        .foregroundColor(DS.Colors.textTertiary)

                    Text(walkthrough.stepTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    walkthroughButton(title: "Next") { companionManager.goToNextWalkthroughStep() }
                        .disabled(companionManager.voiceState == .processing || companionManager.voiceState == .listening)
                    walkthroughButton(title: "Stop") { companionManager.stopWalkthrough() }
                }
            }
        }
    }

    private func walkthroughButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(DS.Colors.panelSelectedTab))
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private var readyCard: some View {
        panelCard {
            HStack(spacing: 12) {
                CursorArrowIcon(color: companionManager.selectedCursorColor.color)
                    .frame(width: 24, height: 24)
                    .rotationEffect(.degrees(-35))

                Text(statusText)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)

                Spacer()
            }
            .padding(.vertical, 4)
        }
    }

    private var shortcutKeysCard: some View {
        panelCard {
            VStack(spacing: 10) {
                shortcutKeysRow(actionName: "Talk", gestureName: "hold", keySymbols: ["⌃", "⌥"],
                                spokenDescription: "Talk: hold control and option")
                shortcutKeysRow(actionName: "Type", gestureName: "tap twice", keySymbols: ["⌃"], isTappedTwice: true,
                                spokenDescription: "Type: tap control twice")
                shortcutKeysRow(actionName: "Dictate", gestureName: "hold", keySymbols: ["⌘", "⇧"],
                                spokenDescription: "Dictate: hold command and shift")
            }
        }
    }

    private func shortcutKeysRow(
        actionName: String,
        gestureName: String,
        keySymbols: [String],
        isTappedTwice: Bool = false,
        spokenDescription: String
    ) -> some View {
        HStack(spacing: 6) {
            Text(actionName)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textPrimary)

            Text(gestureName)
                .font(.system(size: 12))
                .foregroundColor(DS.Colors.textTertiary)

            Spacer()

            ForEach(keySymbols, id: \.self) { keySymbol in
                keycap(keySymbol)
            }

            if isTappedTwice {
                Text("×2")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(DS.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenDescription)
    }

    /// Drawn like a key on the keyboard, with a lip along the bottom. Not a button.
    private func keycap(_ keySymbol: String) -> some View {
        let keycapShape = RoundedRectangle(cornerRadius: 6, style: .continuous)

        return Text(keySymbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(DS.Colors.textPrimary)
            .frame(width: 28, height: 24)
            .background {
                // The lip is a second key shape peeking out underneath
                keycapShape
                    .fill(DS.Colors.keycapLip)
                    .offset(y: 2)
                keycapShape
                    .fill(LinearGradient(
                        colors: [DS.Colors.keycapTop, DS.Colors.keycapBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
            }
            .overlay(keycapShape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    /// The current model and color at a glance; both lead to Settings.
    private var quickSettingPills: some View {
        HStack(spacing: 8) {
            quickSettingPill(title: selectedModelName, dotColor: nil)
            quickSettingPill(
                title: companionManager.selectedCursorColor.displayName,
                dotColor: companionManager.selectedCursorColor.color
            )
        }
    }

    private func quickSettingPill(title: String, dotColor: Color?) -> some View {
        Button(action: { selectedTab = .settings }) {
            HStack(spacing: 6) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 9, height: 9)
                }

                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(DS.Colors.panelCard)
            )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    @ViewBuilder
    private var setupSteps: some View {
        permissionsCopySection
            .padding(.horizontal, 2)

        if !companionManager.allPermissionsGranted {
            panelCard { settingsSection }
        }

        panelCard { apiKeysSection }

        // The onboarding demo calls Claude, so it waits for the keys too
        if !companionManager.hasCompletedOnboarding
            && companionManager.allPermissionsGranted
            && companionManager.hasAllAPIKeys {
            startButton
        }
    }

    // MARK: - Chat Tab

    @ViewBuilder
    private var chatTabContent: some View {
        if isSetupComplete {
            CompanionPanelChatView(companionManager: companionManager, draftMessage: $draftChatMessage)
        } else {
            panelCard {
                Text("Finish setting up on the Home tab to start chatting.")
                    .font(.system(size: 12))
                    .foregroundColor(DS.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Settings Tab

    private var settingsTabContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                settingsTile(title: "Model", value: selectedModelName, iconName: "cpu", chipColor: DS.Colors.panelModelChip) {
                    let isSonnetSelected = companionManager.selectedModel == "claude-sonnet-5-5"
                    companionManager.setSelectedModel(isSonnetSelected ? "claude-opus-4-6" : "claude-sonnet-5-5")
                }

                settingsTile(
                    title: "Color",
                    value: companionManager.selectedCursorColor.displayName,
                    iconName: "paintpalette.fill",
                    chipColor: companionManager.selectedCursorColor.color,
                    iconColor: companionManager.selectedCursorColor.bubbleTextColor
                ) {
                    isShowingColorSwatches.toggle()
                }

                settingsTile(title: "Voice", value: companionManager.selectedVoice.displayName, iconName: "speaker.wave.2.fill", chipColor: DS.Colors.panelVoiceChip) {
                    companionManager.setSelectedVoice(companionManager.selectedVoice.next)
                }

                settingsTile(
                    title: "Intro",
                    value: companionManager.hasCompletedOnboarding ? "Replay" : "After setup",
                    iconName: "play.fill",
                    chipColor: DS.Colors.panelIntroChip
                ) {
                    if companionManager.hasCompletedOnboarding {
                        companionManager.replayOnboarding()
                    }
                }

                settingsTile(
                    title: "Subtitles",
                    value: companionManager.areSubtitlesEnabled ? "On" : "Off",
                    iconName: "captions.bubble.fill",
                    chipColor: DS.Colors.panelVoiceChip
                ) {
                    companionManager.setSubtitlesEnabled(!companionManager.areSubtitlesEnabled)
                }

                settingsTile(
                    title: "Subtitle style",
                    value: companionManager.selectedSubtitleStyle.displayName,
                    iconName: "textformat",
                    chipColor: DS.Colors.panelModelChip
                ) {
                    isShowingSubtitleStyles.toggle()
                }

                settingsTile(
                    title: "Board",
                    value: companionManager.selectedBoardStyle.displayName,
                    iconName: "rectangle.and.pencil.and.ellipsis",
                    chipColor: DS.Colors.panelIntroChip
                ) {
                    companionManager.setSelectedBoardStyle(companionManager.selectedBoardStyle.next)
                }
            }

            if isShowingSubtitleStyles {
                panelCard {
                    VStack(spacing: 8) {
                        subtitleStylePicker
                        SubtitleStylePreview(
                            style: companionManager.selectedSubtitleStyle,
                            accentColor: companionManager.selectedCursorColor.color
                        )
                    }
                }
            }

            if isShowingColorSwatches {
                panelCard { colorSwatches }
            }

            if isReplacingAPIKeys {
                panelCard { apiKeyEntryForm }
            }

            HStack {
                footerButton(title: "API key", iconName: "key.fill") {
                    if isReplacingAPIKeys {
                        closeAPIKeyEntryForm()
                    } else {
                        isReplacingAPIKeys = true
                    }
                }

                Spacer()

                footerButton(title: "Quit Nudge", iconName: "power") {
                    NSApp.terminate(nil)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 4)
        }
    }

    private func settingsTile(
        title: String,
        value: String,
        iconName: String,
        chipColor: Color,
        iconColor: Color = .white,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            panelCard {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: iconName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(iconColor)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(chipColor)
                        )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(DS.Colors.textPrimary)

                        Text(value)
                            .font(.system(size: 11))
                            .foregroundColor(DS.Colors.textTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private var colorSwatches: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 0) {
            ForEach(CursorColorOption.allCases) { cursorColorOption in
                let isSelected = companionManager.selectedCursorColor == cursorColorOption

                Button(action: { companionManager.setSelectedCursorColor(cursorColorOption) }) {
                    Circle()
                        .fill(cursorColorOption.color)
                        .frame(width: 20, height: 20)
                        .padding(3)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(isSelected ? 0.9 : 0), lineWidth: 1.5)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .accessibilityLabel(cursorColorOption.displayName)
            }
        }
    }

    private var subtitleStylePicker: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(SubtitleStyle.allCases) { subtitleStyle in
                let isSelected = companionManager.selectedSubtitleStyle == subtitleStyle

                Button(action: { companionManager.setSelectedSubtitleStyle(subtitleStyle) }) {
                    Text(subtitleStyle.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(isSelected ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(isSelected ? 0.9 : 0.15), lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
    }

    private func footerButton(title: String, iconName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(DS.Colors.textTertiary)
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // MARK: - Shared Pieces

    private func panelCard<CardContent: View>(@ViewBuilder content: () -> CardContent) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .fill(DS.Colors.panelCard)
            )
    }

    private var selectedModelName: String {
        companionManager.selectedModel == "claude-opus-4-6" ? "Opus" : "Sonnet"
    }

    private var statusText: String {
        switch companionManager.voiceState {
        case .idle:
            return "Ready"
        case .listening:
            return "Listening"
        case .processing:
            return "Thinking"
        case .responding:
            return "Speaking"
        }
    }

    // MARK: - Permissions Copy

    @ViewBuilder
    private var permissionsCopySection: some View {
        if companionManager.allPermissionsGranted && !companionManager.hasAllAPIKeys {
            Text("Add your Anthropic API key below to start talking.")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted {
            Text("Hold Control+Option to talk.")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if companionManager.allPermissionsGranted {
            Text("You're all set. Hit Start to meet Nudge.")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if companionManager.hasCompletedOnboarding {
            // Permissions were revoked after onboarding — tell user to re-grant
            VStack(alignment: .leading, spacing: 6) {
                Text("Permissions needed")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(DS.Colors.textSecondary)

                Text("Some permissions were revoked. Grant all four below to keep using Nudge.")
                    .font(.system(size: 11))
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("This is Nudge.")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(DS.Colors.textSecondary)

                Text("Nothing runs in the background. Nudge will only take a screenshot when you press the hot key. So, you can give that permission in peace. If you are still sus, eh, I can't do much there champ.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(red: 0.9, green: 0.4, blue: 0.4))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Start Button

    @ViewBuilder
    private var startButton: some View {
        if !companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted {
            Button(action: {
                companionManager.triggerOnboarding()
            }) {
                Text("Start")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(DS.Colors.textOnAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                            .fill(DS.Colors.accent)
                    )
            }
            .buttonStyle(.plain)
            .pointerCursor()
        }
    }

    // MARK: - Speech Model

    private var speechModelStatusRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.warning)
                .frame(width: 16)

            Text(speechModelStatusText)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()

            if case .failed = companionManager.speechModelStatus {
                retryButton { companionManager.retryLoadingSpeechModel() }
            }
        }
    }

    private func retryButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Retry")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.textOnAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(DS.Colors.accent)
                )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func voiceModelStatusRow(_ statusText: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.warning)
                .frame(width: 16)

            Text(statusText)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()

            if case .failed = companionManager.voiceModelStatus {
                retryButton { companionManager.loadVoiceModel() }
            }
        }
    }

    /// Nil once the voice is ready.
    private var voiceModelStatusText: String? {
        switch companionManager.voiceModelStatus {
        case .downloading(let percentComplete):
            return "Downloading voice (one time): \(percentComplete)%"
        case .preparing:
            return "Preparing voice…"
        case .failed(let message):
            return "Voice failed to load. \(message)"
        case .notLoaded, .ready:
            return nil
        }
    }

    private var speechModelStatusText: String {
        switch companionManager.speechModelStatus {
        case .downloading(let percentComplete):
            return "Downloading speech model (one time): \(percentComplete)%"
        case .preparing:
            return "Preparing speech model…"
        case .failed(let message):
            return "Speech model failed to load. \(message)"
        case .notLoaded, .ready:
            return ""
        }
    }

    // MARK: - API Key

    @ViewBuilder
    private var apiKeysSection: some View {
        if !companionManager.hasAllAPIKeys || isReplacingAPIKeys {
            apiKeyEntryForm
        } else {
            HStack {
                Text("API key saved in Keychain")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DS.Colors.textTertiary)

                Spacer()

                Button(action: {
                    isReplacingAPIKeys = true
                }) {
                    Text("Change")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
    }

    private var apiKeyEntryForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("API KEY")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(DS.Colors.textTertiary)

            apiKeyField(title: "Anthropic API key", text: $typedAnthropicAPIKey)

            Text("Stored in your Mac's Keychain and sent only to Anthropic.")
                .font(.system(size: 10))
                .foregroundColor(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let apiKeySaveErrorMessage {
                Text(apiKeySaveErrorMessage)
                    .font(.system(size: 10))
                    .foregroundColor(DS.Colors.destructiveText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                let hasNothingTyped = typedAnthropicAPIKey.isEmpty

                Button(action: saveTypedAPIKeys) {
                    Text("Save")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DS.Colors.textOnAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(DS.Colors.accent)
                        )
                        .opacity(hasNothingTyped ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .pointerCursor(isEnabled: !hasNothingTyped)
                .disabled(hasNothingTyped)

                if companionManager.hasAllAPIKeys {
                    Button(action: closeAPIKeyEntryForm) {
                        Text("Cancel")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
            }
        }
    }

    private func apiKeyField(title: String, text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .textFieldStyle(.plain)
            // The panel is always dark, so the placeholder must not follow a light system theme
            .environment(\.colorScheme, .dark)
            .font(.system(size: 12))
            .foregroundColor(DS.Colors.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(DS.Colors.borderSubtle, lineWidth: 0.5)
            )
            .onSubmit(saveTypedAPIKeys)
    }

    private func saveTypedAPIKeys() {
        do {
            try companionManager.saveAPIKeys([
                .anthropic: typedAnthropicAPIKey
            ])
            apiKeySaveErrorMessage = nil
            // Stay on the form if the key is still missing
            if companionManager.hasAllAPIKeys {
                closeAPIKeyEntryForm()
            }
        } catch {
            apiKeySaveErrorMessage = error.localizedDescription
        }
    }

    private func closeAPIKeyEntryForm() {
        typedAnthropicAPIKey = ""
        apiKeySaveErrorMessage = nil
        isReplacingAPIKeys = false
    }

    // MARK: - Permissions

    private var settingsSection: some View {
        VStack(spacing: 2) {
            Text("PERMISSIONS")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(DS.Colors.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)

            microphonePermissionRow

            accessibilityPermissionRow

            screenRecordingPermissionRow

            if companionManager.hasScreenRecordingPermission {
                screenContentPermissionRow
            }

        }
    }

    private var accessibilityPermissionRow: some View {
        let isGranted = companionManager.hasAccessibilityPermission
        return HStack {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isGranted ? DS.Colors.textTertiary : DS.Colors.warning)
                    .frame(width: 16)

                Text("Accessibility")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }

            Spacer()

            if isGranted {
                HStack(spacing: 4) {
                    Circle()
                        .fill(DS.Colors.success)
                        .frame(width: 6, height: 6)
                    Text("Granted")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DS.Colors.success)
                }
            } else {
                HStack(spacing: 6) {
                    Button(action: {
                        // Triggers the system accessibility prompt (AXIsProcessTrustedWithOptions)
                        // on first attempt, then opens System Settings on subsequent attempts.
                        WindowPositionManager.requestAccessibilityPermission()
                    }) {
                        Text("Grant")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DS.Colors.textOnAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(DS.Colors.accent)
                            )
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()

                    Button(action: {
                        // Reveals the app in Finder so the user can drag it into
                        // the Accessibility list if it doesn't appear automatically
                        // (common with unsigned dev builds).
                        WindowPositionManager.revealAppInFinder()
                        WindowPositionManager.openAccessibilitySettings()
                    }) {
                        Text("Find App")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DS.Colors.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .stroke(DS.Colors.borderSubtle, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var screenRecordingPermissionRow: some View {
        let isGranted = companionManager.hasScreenRecordingPermission
        return HStack {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.dashed.badge.record")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isGranted ? DS.Colors.textTertiary : DS.Colors.warning)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Screen Recording")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(DS.Colors.textSecondary)

                    Text(isGranted
                         ? "Only takes a screenshot when you use the hotkey"
                         : "Quit and reopen after granting")
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                }
            }

            Spacer()

            if isGranted {
                HStack(spacing: 4) {
                    Circle()
                        .fill(DS.Colors.success)
                        .frame(width: 6, height: 6)
                    Text("Granted")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DS.Colors.success)
                }
            } else {
                Button(action: {
                    // Triggers the native macOS screen recording prompt on first
                    // attempt (auto-adds app to the list), then opens System Settings
                    // on subsequent attempts.
                    WindowPositionManager.requestScreenRecordingPermission()
                }) {
                    Text("Grant")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DS.Colors.textOnAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(DS.Colors.accent)
                        )
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
        .padding(.vertical, 6)
    }

    private var screenContentPermissionRow: some View {
        let isGranted = companionManager.hasScreenContentPermission
        return HStack {
            HStack(spacing: 8) {
                Image(systemName: "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isGranted ? DS.Colors.textTertiary : DS.Colors.warning)
                    .frame(width: 16)

                Text("Screen Content")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }

            Spacer()

            if isGranted {
                HStack(spacing: 4) {
                    Circle()
                        .fill(DS.Colors.success)
                        .frame(width: 6, height: 6)
                    Text("Granted")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DS.Colors.success)
                }
            } else {
                Button(action: {
                    companionManager.requestScreenContentPermission()
                }) {
                    Text("Grant")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DS.Colors.textOnAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(DS.Colors.accent)
                        )
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
        .padding(.vertical, 6)
    }

    private var microphonePermissionRow: some View {
        let isGranted = companionManager.hasMicrophonePermission
        return HStack {
            HStack(spacing: 8) {
                Image(systemName: "mic")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isGranted ? DS.Colors.textTertiary : DS.Colors.warning)
                    .frame(width: 16)

                Text("Microphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }

            Spacer()

            if isGranted {
                HStack(spacing: 4) {
                    Circle()
                        .fill(DS.Colors.success)
                        .frame(width: 6, height: 6)
                    Text("Granted")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DS.Colors.success)
                }
            } else {
                Button(action: {
                    // Triggers the native macOS microphone permission dialog on
                    // first attempt. If already denied, opens System Settings.
                    let status = AVCaptureDevice.authorizationStatus(for: .audio)
                    if status == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in }
                    } else {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }) {
                    Text("Grant")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DS.Colors.textOnAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(DS.Colors.accent)
                        )
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
        .padding(.vertical, 6)
    }



    // MARK: - Show Nudge Cursor Toggle

    // MARK: - Model Picker

}
