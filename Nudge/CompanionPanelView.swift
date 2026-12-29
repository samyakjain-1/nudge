//
//  CompanionPanelView.swift
//  Nudge
//
//  The SwiftUI content hosted inside the notch panel, on pure black, in four
//  tabs. Home is a compact status view with the shortcuts as colored folders (or
//  the setup steps), Chat holds the conversation, Sketchbook every board Nudge
//  has drawn and Settings the choices. Only Home is colorful; pen marks show
//  which tab and which choice is picked.
//

import AVFoundation
import SwiftUI

struct CompanionPanelView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var notchPanelLayout: NotchPanelLayout

    private enum PanelTab: String, CaseIterable {
        case home = "Home"
        case chat = "Chat"
        case sketchbook = "Sketchbook"
        case settings = "Settings"
    }

    @State private var selectedTab: PanelTab = .home
    @State private var draftChatMessage = ""
    @State private var isShowingSubtitleStyles = false
    @ObservedObject private var spendStore = APISpendStore.shared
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
                    // Its folders reach both edges, so it pads its own parts
                    homeTabContent
                case .chat:
                    chatTabContent
                        .padding(.horizontal, 14)
                case .sketchbook:
                    SketchbookView(companionManager: companionManager)
                        .padding(.horizontal, 14)
                case .settings:
                    settingsTabContent
                        .padding(.horizontal, 14)
                }
            }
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
            // The panel opens on the compact Home tab, or on Chat when there
            // are files to see there
            if isExpanded {
                let isAboutFiles = notchPanelLayout.isOpeningForFiles || !companionManager.attachedFiles.isEmpty
                selectedTab = isAboutFiles ? .chat : .home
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
        HStack(spacing: 0) {
            ForEach(PanelTab.allCases, id: \.self) { tab in
                PanelTabButton(
                    title: tab.rawValue,
                    isSelected: selectedTab == tab,
                    penColor: companionManager.selectedCursorColor.color,
                    action: { selectedTab = tab }
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    // MARK: - Home Tab

    private var homeTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 10) {
                if companionManager.isSpeechModelUnavailable {
                    panelCard {
                        VStack(alignment: .leading, spacing: 8) {
                            speechModelStatusRow
                            downloadLine(for: companionManager.speechModelStatus)
                        }
                    }
                }
                if let voiceModelStatusText {
                    panelCard {
                        VStack(alignment: .leading, spacing: 8) {
                            voiceModelStatusRow(voiceModelStatusText)
                            downloadLine(for: companionManager.voiceModelStatus)
                        }
                    }
                }
                if let walkthrough = companionManager.walkthrough {
                    walkthroughCard(walkthrough)
                }
            }
            .padding(.horizontal, 14)

            if isSetupComplete {
                shortcutFolders
                homeFooter
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    setupSteps
                }
                .padding(.horizontal, 14)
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

    /// The three ways to use Nudge, each a folder whose tab overlaps the one above.
    private var shortcutFolders: some View {
        VStack(spacing: -12) {
            ShortcutFolder(title: "TALK", wordBeforeKeys: "hold", keySymbols: ["⌃", "⌥"],
                           color: DS.Colors.folderCoral, isTabOnRight: false,
                           spokenDescription: "Talk: hold control and option")
            ShortcutFolder(title: "TYPE", keySymbols: ["⌃"], wordAfterKeys: "twice",
                           color: DS.Colors.folderButter, isTabOnRight: true,
                           spokenDescription: "Type: tap control twice")
            ShortcutFolder(title: "DICTATE", wordBeforeKeys: "hold", keySymbols: ["⌘", "⇧"],
                           color: DS.Colors.folderSky, isTabOnRight: false,
                           spokenDescription: "Dictate: hold command and shift")
        }
    }

    /// The model and this month's spending at a glance; both lead to Settings.
    private var homeFooter: some View {
        HStack {
            footerTextButton(selectedModelName) { selectedTab = .settings }
            Spacer()
            footerTextButton("\(spendStore.formattedTotal) this month") { selectedTab = .settings }
        }
        .padding(.horizontal, 18)
        .padding(.top, 2)
        .onAppear { spendStore.readCurrentMonth() }
    }

    private func footerTextButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    @ViewBuilder
    private var setupSteps: some View {
        HStack(spacing: 12) {
            NudgeBuddyView(color: companionManager.selectedCursorColor.color, mood: .happy, size: 44)
            Text("Let's set up")
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(DS.Colors.textPrimary)
        }
        .padding(.horizontal, 4)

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
            settingsList

            APISpendCard(spendStore: spendStore, penColor: companionManager.selectedCursorColor.color)

            if isReplacingAPIKeys {
                panelCard { apiKeyEntryForm }
            }

            panelCard {
                HStack {
                    footerButton(title: "API key · \(companionManager.hasAllAPIKeys ? "saved" : "missing")", iconName: "key.fill") {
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
            }
        }
    }

    private var settingsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingsRow("Model") {
                PenChoice(
                    options: [("claude-sonnet-5-5", "Sonnet"), ("claude-opus-4-6", "Opus")],
                    selection: companionManager.selectedModel == "claude-opus-4-6" ? "claude-opus-4-6" : "claude-sonnet-5-5",
                    mark: .loop,
                    penColor: companionManager.selectedCursorColor.color,
                    onChoose: { companionManager.setSelectedModel($0) }
                )
            }
            rowDivider

            settingsRow("Voice") {
                PenChoice(
                    options: NudgeVoiceOption.allCases.map { ($0, $0.displayName) },
                    selection: companionManager.selectedVoice,
                    mark: .underline,
                    penColor: companionManager.selectedCursorColor.color,
                    onChoose: { companionManager.setSelectedVoice($0) }
                )
            }
            rowDivider

            settingsRow("Arrow color") { colorSwatches }
            rowDivider

            settingsRow("Board") {
                PenChoice(
                    options: [BoardStyle.chalk, BoardStyle.paper].map { ($0, $0.displayName) },
                    selection: companionManager.selectedBoardStyle,
                    mark: .loop,
                    penColor: companionManager.selectedCursorColor.color,
                    onChoose: { companionManager.setSelectedBoardStyle($0) }
                )
            }
            rowDivider

            settingsButtonRow("Subtitles", action: {
                companionManager.setSubtitlesEnabled(!companionManager.areSubtitlesEnabled)
            }) {
                ZStack {
                    HandDrawnBox()
                        .stroke(DS.Colors.textSecondary, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                        .frame(width: 13, height: 13)
                    if companionManager.areSubtitlesEnabled {
                        HandDrawnTick()
                            .stroke(companionManager.selectedCursorColor.color,
                                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                            .frame(width: 17, height: 15)
                            .offset(x: 3, y: -3)
                    }
                }
                .frame(width: 22, height: 18)
                .accessibilityLabel(companionManager.areSubtitlesEnabled ? "On" : "Off")
            }
            rowDivider

            settingsButtonRow("Subtitle style", action: { isShowingSubtitleStyles.toggle() }) {
                rowValue("\(companionManager.selectedSubtitleStyle.displayName) \(isShowingSubtitleStyles ? "⌄" : "›")")
            }
            if isShowingSubtitleStyles {
                VStack(spacing: 8) {
                    subtitleStylePicker
                    SubtitleStylePreview(
                        style: companionManager.selectedSubtitleStyle,
                        accentColor: companionManager.selectedCursorColor.color
                    )
                }
                .padding(.bottom, 10)
            }
            rowDivider

            settingsButtonRow("Replay intro", action: {
                if companionManager.hasCompletedOnboarding {
                    companionManager.replayOnboarding()
                }
            }) {
                rowValue(companionManager.hasCompletedOnboarding ? "▶" : "After setup")
            }
        }
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                .fill(DS.Colors.panelCard)
        )
    }

    private func settingsRow<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .fixedSize()
            Spacer(minLength: 0)
            value()
        }
        .frame(minHeight: 34)
    }

    /// A row that does one thing wherever it is clicked.
    private func settingsButtonRow<Value: View>(
        _ title: String,
        action: @escaping () -> Void,
        @ViewBuilder value: () -> Value
    ) -> some View {
        Button(action: action) {
            settingsRow(title, value: value)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func rowValue(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(DS.Colors.textSecondary)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
    }

    private var colorSwatches: some View {
        HStack(spacing: 3) {
            ForEach(CursorColorOption.allCases) { cursorColorOption in
                let isSelected = companionManager.selectedCursorColor == cursorColorOption

                Button(action: { companionManager.setSelectedCursorColor(cursorColorOption) }) {
                    Circle()
                        .fill(cursorColorOption.color)
                        .frame(width: 13, height: 13)
                        .padding(4)
                        .overlay {
                            if isSelected {
                                HandDrawnLoop()
                                    .stroke(DS.Colors.chalkWhite, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .help(cursorColorOption.displayName)
                .accessibilityLabel(cursorColorOption.displayName)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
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
                        .overlay {
                            if isSelected {
                                HandDrawnLoop()
                                    .stroke(companionManager.selectedCursorColor.color,
                                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                            }
                        }
                        .contentShape(Rectangle())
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
        companionManager.selectedModel == "claude-opus-4-6" ? "Opus 4.6" : "Sonnet 5.5"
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
            // The tour that follows talks and listens, so both models come first.
            // A voice that failed doesn't hold it back: the cards say the same.
            let canStart = !companionManager.isSpeechModelUnavailable && !companionManager.isVoiceModelStillLoading

            Button(action: {
                companionManager.triggerOnboarding()
            }) {
                Text(isAModelStillLoading ? "Getting ready…" : "Start")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(canStart ? DS.Colors.textOnAccent : DS.Colors.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                            .fill(canStart ? DS.Colors.accent : DS.Colors.panelCard)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canStart)
            .pointerCursor(isEnabled: canStart)
        }
    }

    /// True while either model is on its way. One that failed is not: the row
    /// above says so and offers a retry.
    private var isAModelStillLoading: Bool {
        if case .failed = companionManager.speechModelStatus { return false }
        return companionManager.isSpeechModelUnavailable || companionManager.isVoiceModelStillLoading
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

    /// How much of a model has downloaded, under the words that say so.
    @ViewBuilder
    private func downloadLine(for modelStatus: SpeechModelStatus) -> some View {
        if case .downloading(let percentComplete) = modelStatus {
            HandDrawnProgressLine(
                fraction: Double(percentComplete) / 100,
                color: companionManager.selectedCursorColor.color
            )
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

    private var grantedTick: some View {
        HandDrawnTick()
            .stroke(DS.Colors.chalkGreen, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            .frame(width: 18, height: 13)
            .accessibilityLabel("Granted")
    }

    private var accessibilityPermissionRow: some View {
        let isGranted = companionManager.hasAccessibilityPermission
        return HStack {
            HStack(spacing: 8) {
                Text("Accessibility")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }

            Spacer()

            if isGranted {
                grantedTick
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
                grantedTick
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
                Text("Screen Content")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }

            Spacer()

            if isGranted {
                grantedTick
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
                Text("Microphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }

            Spacer()

            if isGranted {
                grantedTick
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



}

// MARK: - Pieces

private struct PanelTabButton: View {
    let title: String
    let isSelected: Bool
    let penColor: Color
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isSelected || isHovering ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                .fixedSize()
                .padding(.bottom, 9)
                .overlay(alignment: .bottom) {
                    if isSelected {
                        HandDrawnUnderline()
                            .stroke(penColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                            .frame(height: 5)
                            .padding(.horizontal, -5)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One way to use Nudge and its keys, on a colored folder.
private struct ShortcutFolder: View {
    let title: String
    var wordBeforeKeys: String?
    let keySymbols: [String]
    var wordAfterKeys: String?
    let color: Color
    let isTabOnRight: Bool
    let spokenDescription: String

    var body: some View {
        VStack(alignment: isTabOnRight ? .trailing : .leading, spacing: 0) {
            UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous)
                .fill(color)
                .frame(width: 104, height: 12)
                .padding(.horizontal, 24)

            HStack {
                Text(title)
                    .font(.system(size: 18, weight: .medium, design: .monospaced))
                Spacer()
                HStack(spacing: 5) {
                    if let wordBeforeKeys {
                        Text(wordBeforeKeys)
                    }
                    ForEach(keySymbols, id: \.self) { keySymbol in
                        KeycapView(keySymbol: keySymbol)
                    }
                    if let wordAfterKeys {
                        Text(wordAfterKeys)
                    }
                }
                .font(.system(size: 13, weight: .medium))
            }
            .foregroundColor(.black)
            .padding(.horizontal, 18)
            .padding(.top, 5)
            .padding(.bottom, 19)
            .background(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenDescription)
    }
}

/// A few choices side by side, the picked one marked with the pen.
private struct PenChoice<Value: Hashable>: View {
    enum Mark { case loop, underline }

    let options: [(value: Value, title: String)]
    let selection: Value
    let mark: Mark
    let penColor: Color
    let onChoose: (Value) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection

                Button(action: { onChoose(option.value) }) {
                    Text(option.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundColor(isSelected ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .overlay {
                            if isSelected {
                                selectionMark
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var selectionMark: some View {
        let style = StrokeStyle(lineWidth: 1.6, lineCap: .round)
        switch mark {
        case .loop:
            HandDrawnLoop()
                .stroke(penColor, style: style)
                .padding(.horizontal, 2)
                .padding(.vertical, 1)
        case .underline:
            VStack {
                Spacer()
                HandDrawnUnderline()
                    .stroke(penColor, style: style)
                    .frame(height: 4)
                    .padding(.horizontal, 8)
            }
        }
    }
}
