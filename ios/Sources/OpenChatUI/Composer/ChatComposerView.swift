import Foundation
import SwiftUI

/// Floating glass composer. Idle it is one pill; focused, with text, attachments, skills, or an open
/// drawer it expands into a card with a model pill and Send/Stop.
struct ChatComposerView: View {
    @Bindable var session: ChatSession
    @Bindable var screen: ChatScreenState
    let configuration: OpenChatConfiguration
    let canUseProjects: Bool

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @FocusState private var isTextFocused: Bool
    @State private var isTranscribing = false

    private var voice: (any VoiceInteractionProvider)? { configuration.registry.voice }
    private var isRecording: Bool { voice?.isRecording ?? false }
    private var enabledSkills: [ChatSkill] { session.configuration.skills.filter(\.isEnabled) }
    private var composerOptions: ComposerOptions { configuration.composerOptions }
    private var showsSecondaryRow: Bool {
        composerOptions.contains(.plusMenu) || composerOptions.contains(.modelPicker) || composerOptions.contains(.dictation)
    }

    private var hasContent: Bool {
        !session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !screen.draftAttachments.isEmpty
    }

    /// On the Mac the text field is always there to click into, so the composer never collapses.
    private var isExpanded: Bool {
        #if os(macOS)
        return true
        #else
        return isTextFocused || screen.isComposerFocusRequested || !session.draft.isEmpty || !screen.draftAttachments.isEmpty
            || screen.drawer != nil || !enabledSkills.isEmpty || isRecording || isTranscribing
        #endif
    }

    /// Skills matching a "/query" being typed, shown above the composer.
    private var slashSuggestions: [ChatSkill] {
        guard let query = SkillMatcher.slashQuery(in: session.draft) else { return [] }
        return SkillMatcher.matches(query, in: session.configuration.skills.filter { !$0.isEnabled })
    }

    var body: some View {
        VStack(spacing: 10) {
            if !slashSuggestions.isEmpty {
                slashSuggestionList
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let controller = screen.voiceMode {
                VoiceModeBar(controller: controller, onEnd: endVoiceMode) {
                    plusMenu
                } modelPill: {
                    modelPill
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                Group {
                    if isExpanded || !showsSecondaryRow {
                        expandedCard
                    } else {
                        idlePill
                    }
                }
                .glassEffect(.regular.tint(theme.canvasColor.opacity(0.75)), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, screen.drawer == nil ? 8 : 0)
            }

            if let drawer = screen.drawer {
                drawerView(drawer)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.28), value: isExpanded)
        .animation(.snappy(duration: 0.3), value: screen.voiceMode == nil)
        .animation(.snappy(duration: 0.22), value: slashSuggestions.map(\.id))
        .animation(.snappy(duration: 0.28), value: screen.drawer)
        .onChange(of: isTextFocused) { _, focused in
            screen.isComposerFocused = focused
            if focused {
                screen.drawer = nil
            } else {
                screen.isComposerFocusRequested = false
            }
        }
    }

    private var slashSuggestionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(slashSuggestions) { skill in
                    Button {
                        if let query = SkillMatcher.slashQuery(in: session.draft) {
                            session.draft = String(session.draft.dropLast(query.count + 1))
                        }
                        session.send(.setSkillEnabled(id: skill.id, enabled: true))
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(SkillChip.slug(for: skill))
                                .font(theme.bodyFont(monospaced: true))
                                .foregroundStyle(theme.accentColor)
                            Text(skill.summary)
                                .font(theme.captionFont)
                                .foregroundStyle(theme.mutedTextColor)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: 220)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular.tint(theme.canvasColor.opacity(0.75)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Idle

    private var idlePill: some View {
        HStack(spacing: 8) {
            if composerOptions.contains(.plusMenu) {
                plusMenu
            }
            Button {
                screen.isComposerFocusRequested = true
            } label: {
                Text(brand.resolvedComposerPlaceholder)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .padding(.leading, composerOptions.contains(.plusMenu) ? 0 : 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(brand.resolvedComposerPlaceholder)
            if composerOptions.contains(.dictation) {
                micButton
            }
            if composerOptions.contains(.liveVoice) && !session.isGenerating {
                PrimaryCircleButton(systemImage: "waveform", accessibilityLabel: "Start voice mode") {
                    startVoiceMode()
                }
            } else {
                primaryButton
            }
        }
        .padding(10)
    }

    // MARK: Expanded

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !screen.draftAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(screen.draftAttachments) { attachment in
                            AttachmentChip(attachment: attachment) {
                                withAnimation(.snappy) { screen.removeAttachment(attachment.id) }
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                }
            }

            if !enabledSkills.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(enabledSkills) { skill in
                            SkillChip(skill: skill) {
                                session.send(.setSkillEnabled(id: skill.id, enabled: false))
                            }
                        }
                    }
                }
            }

            if showsSecondaryRow {
                TextField(brand.resolvedComposerPlaceholder, text: $session.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .focused($isTextFocused)
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        if hasContent && !session.isGenerating { send() }
                    }
                    .task { isTextFocused = true }
                    #endif
                    .task(id: screen.isComposerFocusRequested) {
                        if screen.isComposerFocusRequested { isTextFocused = true }
                    }

                HStack(spacing: 8) {
                    if composerOptions.contains(.plusMenu) {
                        plusMenu
                    }
                    if composerOptions.contains(.modelPicker) {
                        modelPill
                    }
                    Spacer(minLength: 0)
                    if composerOptions.contains(.dictation) {
                        micButton
                    }
                    primaryButton
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(brand.resolvedComposerPlaceholder, text: $session.draft, axis: .vertical)
                        .lineLimit(1...6)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .focused($isTextFocused)
                        .padding(.leading, 10)
                        .padding(.vertical, 7)
                        #if os(macOS)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            if hasContent && !session.isGenerating { send() }
                        }
                        #endif
                        .task(id: screen.isComposerFocusRequested) {
                            if screen.isComposerFocusRequested { isTextFocused = true }
                        }
                    primaryButton
                }
            }
        }
        .padding(.horizontal, showsSecondaryRow ? 12 : 6)
        .padding(.vertical, showsSecondaryRow ? 10 : 6)
    }

    private var modelPill: some View {
        Button {
            screen.activeSheet = .model
        } label: {
            HStack(spacing: 5) {
                Text(modelName)
                    .foregroundStyle(theme.primaryTextColor)
                if let effortName {
                    Text(effortName)
                        .foregroundStyle(theme.secondaryTextColor)
                }
            }
            .font(theme.captionFont.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(theme.hairlineColor, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model: \(modelLabel)")
    }

    private var modelName: String {
        let modelID = session.configuration.model
        return configuration.model(withID: modelID)?.displayName ?? modelID
    }

    private var effortName: String? {
        guard let effort = session.configuration.reasoningEffort, effort != .none else { return nil }
        return effort.displayName
    }

    private var modelLabel: String {
        [modelName, effortName].compactMap { $0 }.joined(separator: " ")
    }

    @ViewBuilder
    private var primaryButton: some View {
        if session.isGenerating {
            PrimaryCircleButton(systemImage: "stop.fill", accessibilityLabel: "Stop") {
                session.send(.stopGeneration)
            }
        } else if hasContent {
            PrimaryCircleButton(systemImage: "arrow.up", accessibilityLabel: "Send") {
                send()
            }
        } else if composerOptions.contains(.liveVoice) {
            PrimaryCircleButton(systemImage: "waveform", accessibilityLabel: "Start voice mode") {
                startVoiceMode()
            }
        } else {
            PrimaryCircleButton(systemImage: "arrow.up", accessibilityLabel: "Send") {
                send()
            }
            .opacity(0.35)
            .disabled(true)
        }
    }

    // MARK: Shared controls

    private var plusMenu: some View {
        ComposerPlusMenu(canUseProjects: canUseProjects) { action in
            handle(action)
        }
    }

    private var micButton: some View {
        Button {
            toggleDictation()
        } label: {
            Group {
                if isTranscribing {
                    ProgressView()
                        .controlSize(.small)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                } else if isRecording, let voice {
                    VoiceLevelBars(level: { voice.inputLevel })
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                } else {
                    Image(systemName: "mic")
                        .font(.system(size: 16, weight: .medium))
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .foregroundStyle(theme.primaryTextColor)
            .frame(width: isRecording ? 56 : 36, height: 36)
            .background(theme.hairlineColor, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isTranscribing)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: isRecording)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: isTranscribing)
        .accessibilityLabel(isRecording ? "Stop dictation" : (isTranscribing ? "Transcribing" : "Dictate"))
    }

    @ViewBuilder
    private func drawerView(_ drawer: ComposerDrawer) -> some View {
        switch drawer {
        case .camera:
            InlineCameraDrawer(samplePhoto: configuration.previewPhotos.first) { attachment in
                withAnimation(.snappy) { screen.attach([attachment]) }
            } onClose: {
                screen.drawer = nil
            }
        case .photos:
            InlinePhotosDrawer(samples: configuration.previewPhotos, initialSelectedSampleIDs: screen.initialSelectedPhotoIDs) { attachments in
                withAnimation(.snappy) { screen.attach(attachments) }
                screen.drawer = nil
            } onClose: {
                screen.drawer = nil
            }
            .onDisappear { screen.initialSelectedPhotoIDs = [] }
        }
    }

    // MARK: Actions

    private func handle(_ action: ComposerPlusAction) {
        switch action {
        case .camera:
            isTextFocused = false
            screen.drawer = .camera
        case .photos:
            isTextFocused = false
            screen.drawer = .photos
        case .files:
            screen.isFileImporterPresented = true
        case .project:
            screen.activeSheet = .projectPicker
        case .connectors:
            screen.activeSheet = .connectors
        case .skills:
            screen.activeSheet = .skills
        case .more:
            screen.activeSheet = .more
        }
    }

    private func send() {
        guard !session.isGenerating, hasContent else { return }
        screen.withSendConsent { sendDraft() }
    }

    private func sendDraft() {
        let text = session.draft
        let attachments = screen.draftAttachments
        session.draft = ""
        screen.draftAttachments = []
        screen.drawer = nil
        screen.endedVoiceChat = nil
        isTextFocused = false
        screen.isComposerFocusRequested = false
        session.send(.sendMessage(text: text, attachments: attachments))
    }

    private func toggleDictation() {
        guard let voice else {
            screen.show("Dictation isn't set up in this app.")
            return
        }
        if voice.isRecording {
            isTranscribing = true
            Task {
                let transcript = await voice.stopRecordingAndTranscribe()
                isTranscribing = false
                guard let transcript, !transcript.isEmpty else {
                    screen.show("Nothing was transcribed. Try again.")
                    return
                }
                session.draft = session.draft.isEmpty ? transcript : session.draft + " " + transcript
                screen.isComposerFocusRequested = true
            }
        } else {
            Task {
                await voice.startRecording()
                if !voice.isRecording {
                    screen.show("Dictation couldn't start. Check microphone access in Settings.")
                }
            }
        }
    }

    /// The app's own realtime voice screen when it has one, else the built-in turn-based voice mode.
    private func startVoiceMode() {
        isTextFocused = false
        screen.withSendConsent { openVoiceMode() }
    }

    private func openVoiceMode() {
        if configuration.registry.liveVoice != nil {
            screen.activeSheet = .liveVoice
        } else if let voice {
            screen.endedVoiceChat = nil
            let controller = VoiceModeController(voice: voice, session: session) { [screen] message in
                screen.voiceMode?.end()
                screen.voiceMode = nil
                screen.show(message)
            }
            screen.voiceMode = controller
            controller.start()
        } else {
            screen.show("Voice mode isn't set up in this app.")
        }
    }

    private func endVoiceMode() {
        guard let controller = screen.voiceMode else { return }
        let duration = controller.end()
        screen.voiceMode = nil
        screen.endedVoiceChat = EndedVoiceChat(duration: duration)
    }
}

/// 64pt attachment thumbnail with a circular remove button.
struct AttachmentChip: View {
    let attachment: ChatAttachment
    let onRemove: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if attachment.kind == .image {
                    AttachmentImage(data: attachment.data)
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: attachment.kind == .audio ? "waveform" : "doc")
                            .font(.system(size: 18))
                        Text(fileExtension)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.elevatedSurfaceColor)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
            .accessibilityLabel(attachment.filename)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.primaryActionForeground)
                    .frame(width: 20, height: 20)
                    .background(theme.primaryActionFill, in: Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("Remove \(attachment.filename)")
        }
    }

    private var fileExtension: String {
        let ext = (attachment.filename as NSString).pathExtension
        return ext.isEmpty ? "File" : ext.uppercased()
    }
}

/// The highlighted "/skill-name" for a skill added to the message. Tapping it removes the skill.
struct SkillChip: View {
    let skill: ChatSkill
    let onRemove: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Button(action: onRemove) {
            Text(SkillChip.slug(for: skill))
                .font(theme.bodyFont(monospaced: true))
                .foregroundStyle(theme.accentColor)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(theme.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(skill.name)
        .accessibilityHint("Removes this skill from the message")
    }

    /// "Deep Research" becomes "/deep-research".
    nonisolated static func slug(for skill: ChatSkill) -> String {
        let words = skill.name.lowercased().split { !$0.isLetter && !$0.isNumber }
        return "/" + (words.isEmpty ? skill.id : words.joined(separator: "-"))
    }
}

/// Five bars that follow the microphone level while dictating. The outer bars move less, so the
/// meter reads as a voice shape instead of a flat block.
struct VoiceLevelBars: View {
    let level: () -> Double

    @State private var smoothed: Double = 0

    private static let weights: [Double] = [0.45, 0.75, 1, 0.75, 0.45]

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(Self.weights.indices, id: \.self) { index in
                    let wobble = (sin(time * 9 + Double(index) * 1.3) + 1) / 2
                    let height = 4 + 16 * Self.weights[index] * min(1, smoothed * (0.75 + 0.25 * wobble))
                    Capsule()
                        .frame(width: 3, height: height)
                }
            }
            .frame(height: 20)
            .onChange(of: context.date) {
                smoothed = smoothed * 0.6 + level() * 0.4
            }
        }
        .accessibilityHidden(true)
    }
}
