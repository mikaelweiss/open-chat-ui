import Foundation
import SwiftUI

/// Sheets `ChatView` can present.
enum ChatSheet: Identifiable {
    case model
    case more
    case connectors
    case skills
    case projectPicker
    case outline
    case activity
    case activitySummary(rowID: String)
    case capability(title: String, content: AnyView)
    case share(CapabilityShareItem)
    case shareConversation
    case liveVoice

    var id: String {
        switch self {
        case .model: return "model"
        case .more: return "more"
        case .connectors: return "connectors"
        case .skills: return "skills"
        case .projectPicker: return "project-picker"
        case .outline: return "outline"
        case .activity: return "activity"
        case .activitySummary(let rowID): return "activity-summary-" + rowID
        case .capability(let title, _): return "capability-" + title
        case .share: return "share"
        case .shareConversation: return "share-conversation"
        case .liveVoice: return "live-voice"
        }
    }
}

/// A sheet to open when a chat first appears, for Harness scenarios and demos.
public enum ChatInitialSheet: String, Sendable, Hashable, CaseIterable {
    case model
    case more
    case connectors
    case skills
    case projectPicker = "project-picker"
    case outline
    case activity
    /// The Summary of the chat's first activity row.
    case summary
}

/// The inline drawer open below the composer.
public enum ComposerDrawer: String, Sendable, Hashable {
    case camera
    case photos

    /// Maps a Harness scenario's drawer.
    public init(_ drawer: MockScenario.ComposerDrawer) {
        switch drawer {
        case .camera: self = .camera
        case .photos: self = .photos
        }
    }
}

struct EndedVoiceChat: Equatable {
    let duration: TimeInterval
}

/// Presentation-only state for one `ChatView`: open sheets, drawers, draft attachments, find, and scroll targets.
/// Conversation state and every action that changes it stay in `ChatSession`.
@MainActor
@Observable
final class ChatScreenState {
    var activeSheet: ChatSheet?
    var fullScreenArtifact: ArtifactItem?
    var drawer: ComposerDrawer?
    var draftAttachments: [ChatAttachment] = []
    var isComposerFocusRequested = false

    @ObservationIgnored var sendConsent: ChatSendConsent?
    /// What to send once the person accepts the consent alert, which shows while this is set.
    var sendAwaitingConsent: (@MainActor () -> Void)?

    /// Runs `send` now, or after the person accepts the app's consent alert.
    func withSendConsent(_ send: @escaping @MainActor () -> Void) {
        if let sendConsent, !sendConsent.isAccepted() {
            sendAwaitingConsent = send
        } else {
            send()
        }
    }
    /// Mirrors the composer's keyboard focus so outer chrome can step aside.
    var isComposerFocused = false
    var isFileImporterPresented = false
    var notice: String?

    var isFindActive = false
    var findQuery = ""
    var find = FindInSessionState()

    /// Item to scroll to next; cleared by the thread once it scrolls.
    var scrollTarget: String?
    var isScrolledUp = false

    var isRenaming = false
    var renameText = ""
    var isConfirmingDelete = false
    /// The running voice mode, which replaces the composer.
    var voiceMode: VoiceModeController?
    /// The voice chat that just ended, shown as a pill above the composer until the next message.
    var endedVoiceChat: EndedVoiceChat?
    /// Set by the session menu; `ChatView` performs the removal and confirms it.
    var removeFromProjectRequested = false

    /// Sample photos pre-selected the first time the photos drawer opens. Consumed once.
    var initialSelectedPhotoIDs: [String]

    init(drawer: ComposerDrawer? = nil, draftAttachments: [ChatAttachment] = [], initialSelectedPhotoIDs: [String] = []) {
        self.drawer = drawer
        self.draftAttachments = draftAttachments
        self.initialSelectedPhotoIDs = initialSelectedPhotoIDs
    }

    var activeHighlight: String? {
        isFindActive && !findQuery.trimmingCharacters(in: .whitespaces).isEmpty ? findQuery : nil
    }

    func show(_ notice: String) {
        self.notice = notice
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.notice == notice { self?.notice = nil }
        }
    }

    func attach(_ attachments: [ChatAttachment]) {
        let existing = Set(draftAttachments.map(\.id))
        draftAttachments += attachments.filter { !existing.contains($0.id) }
    }

    func removeAttachment(_ id: UUID) {
        draftAttachments.removeAll { $0.id == id }
    }
}

/// The `CapabilityViewContext` handed to registered capability views inside a `ChatView`.
@MainActor
@Observable
final class ChatCapabilityContext: CapabilityViewContext {
    private weak var session: ChatSession?
    private let screen: ChatScreenState
    private let cardStateStore: any CardStateStoring
    private let sharing: (any OpenChatSharingProvider)?
    var theme: ChatTheme
    let brand: OpenChatBrandConfig

    init(session: ChatSession, screen: ChatScreenState, configuration: OpenChatConfiguration) {
        self.session = session
        self.screen = screen
        self.sharing = configuration.sharing
        self.cardStateStore = configuration.cardStateStore
        self.theme = configuration.theme ?? configuration.brand.darkTheme
        self.brand = configuration.brand
    }

    var conversationID: UUID {
        session?.conversation.id ?? UUID()
    }

    var isIncognito: Bool {
        session?.conversation.isIncognito ?? false
    }

    func sendFollowUp(_ text: String) {
        guard let session else { return }
        guard !session.isGenerating else {
            screen.show("Wait for the current reply to finish, then try again.")
            return
        }
        screen.withSendConsent { session.send(.sendMessage(text: text)) }
    }

    func presentSheet(title: String, content: AnyView) {
        screen.activeSheet = .capability(title: title, content: content)
    }

    func openArtifact(_ artifact: ArtifactItem) {
        screen.fullScreenArtifact = artifact
    }

    func copyToClipboard(_ text: String) {
        OpenChatPasteboard.copy(text)
        screen.show("Copied")
    }

    func share(_ item: CapabilityShareItem) {
        screen.activeSheet = .share(item)
    }

    func renameArtifact(_ artifactID: String, to title: String) {
        session?.send(.renameArtifact(id: artifactID, title: title))
    }

    func artifactShareLink(for artifact: ArtifactItem) async throws -> URL? {
        guard let sharing else { return nil }
        return try await sharing.shareLink(for: artifact, conversationID: conversationID)
    }

    func persistCardState(_ state: JSONValue, forKey key: String) {
        cardStateStore.setState(state, forKey: key, conversationID: conversationID)
    }

    func loadCardState(forKey key: String) -> JSONValue? {
        cardStateStore.state(forKey: key, conversationID: conversationID)
    }
}
