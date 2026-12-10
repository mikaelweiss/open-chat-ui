import Foundation
import SwiftUI

/// Something a capability view can hand to the system share sheet.
public enum CapabilityShareItem: Sendable, Hashable {
    case text(String)
    case url(URL)
}

/// What a capability view can ask the chat to do. Supplied by `ChatView` to every registered renderer.
@MainActor
public protocol CapabilityViewContext: AnyObject, Sendable {
    var conversationID: UUID { get }
    var isIncognito: Bool { get }
    var theme: ChatTheme { get }
    var brand: OpenChatBrandConfig { get }
    /// Sends `text` as a new user message, as if the person typed it.
    func sendFollowUp(_ text: String)
    /// Presents `content` in a themed sheet with a close button and centered title.
    func presentSheet(title: String, content: AnyView)
    /// Opens an artifact full screen with the registered artifact viewer.
    func openArtifact(_ artifact: ArtifactItem)
    func copyToClipboard(_ text: String)
    func share(_ item: CapabilityShareItem)
    /// Stores small per-card UI state (quiz answers, servings) for this conversation.
    func persistCardState(_ state: JSONValue, forKey key: String)
    func loadCardState(forKey key: String) -> JSONValue?
    /// Saves a new title for an artifact or file in this chat.
    func renameArtifact(_ artifactID: String, to title: String)
    /// A hosted link to the artifact, or `nil` when the app has no sharing service.
    func artifactShareLink(for artifact: ArtifactItem) async throws -> URL?
}

extension CapabilityViewContext {
    public func renameArtifact(_ artifactID: String, to title: String) {}
    public func artifactShareLink(for artifact: ArtifactItem) async throws -> URL? { nil }
}

/// Who can open a shared chat link.
public enum OpenChatShareAccess: String, Sendable, Hashable, CaseIterable {
    case onlyMe
    case anyoneWithLink
}

/// Publishes chats and artifacts as links on the host app's own servers. OpenChatUI only draws the
/// Share sheets; without a provider it falls back to the system share sheet with the content itself.
public protocol OpenChatSharingProvider: Sendable {
    /// The access choices the Share sheet offers. One choice hides the picker.
    var supportedAccess: [OpenChatShareAccess] { get }
    /// Who can open the chat's link now, `.onlyMe` when it has none.
    func currentAccess(for conversationID: UUID) async -> OpenChatShareAccess
    /// Sets who can open the chat's link. `.anyoneWithLink` returns a link to the chat as it stands
    /// now, without later messages; `.onlyMe` turns any existing link off and returns `nil`.
    func setAccess(_ access: OpenChatShareAccess, for conversation: ChatConversation) async throws -> URL?
    /// A link to the artifact's latest version.
    func shareLink(for artifact: ArtifactItem, conversationID: UUID) async throws -> URL
}

extension OpenChatSharingProvider {
    public var supportedAccess: [OpenChatShareAccess] { OpenChatShareAccess.allCases }
    public func currentAccess(for conversationID: UUID) async -> OpenChatShareAccess { .onlyMe }
}

public typealias ToolResultViewRenderer = @MainActor (ToolResultItem, any CapabilityViewContext) -> AnyView
public typealias ArtifactViewRenderer = @MainActor (ArtifactItem, any CapabilityViewContext) -> AnyView
public typealias FullScreenArtifactRenderer = @MainActor (ArtifactItem, any CapabilityViewContext, _ dismiss: @escaping @MainActor () -> Void) -> AnyView
public typealias InlineMathRenderer = @MainActor (_ latex: String, ChatTheme) -> Text
public typealias DisplayMathRenderer = @MainActor (_ latex: String, ChatTheme) -> AnyView
public typealias LiveVoiceRenderer = @MainActor (any CapabilityViewContext, _ dismiss: @escaping @MainActor () -> Void) -> AnyView

/// Dictation and Read Aloud as the composer and action bar need them.
///
/// `OpenChatVoice.VoiceController` already has this shape, so a host app can conform it with
/// `extension VoiceController: VoiceInteractionProvider {}`. Conformers should be `@Observable`
/// so the mic and Read Aloud buttons update as state changes.
@MainActor
public protocol VoiceInteractionProvider: AnyObject, Sendable {
    var isRecording: Bool { get }
    var isSpeaking: Bool { get }
    /// The message being read aloud, if any.
    var speakingMessageID: String? { get }
    func startRecording() async
    /// Stops recording and returns the transcript, or `nil` if nothing usable was heard.
    func stopRecordingAndTranscribe() async -> String?
    func cancelRecording()
    func readAloud(_ text: String, messageID: String?) async
    func stopSpeaking()
    /// Microphone loudness from 0 to 1 while recording, for the level meter.
    var inputLevel: Double { get }
}

extension VoiceInteractionProvider {
    public var inputLevel: Double { 0 }
}

/// Renderers for the artifact kinds that `OpenChatArtifacts` provides. `OpenChatUI` never imports WebKit;
/// it only calls these closures.
public struct ArtifactRendererSet {
    public var inlineWidget: ArtifactViewRenderer?
    public var artifactPreview: ArtifactViewRenderer?
    public var fullScreen: FullScreenArtifactRenderer?
    public var fileCard: ArtifactViewRenderer?

    public init(
        inlineWidget: ArtifactViewRenderer? = nil,
        artifactPreview: ArtifactViewRenderer? = nil,
        fullScreen: FullScreenArtifactRenderer? = nil,
        fileCard: ArtifactViewRenderer? = nil
    ) {
        self.inlineWidget = inlineWidget
        self.artifactPreview = artifactPreview
        self.fullScreen = fullScreen
        self.fileCard = fileCard
    }
}

public struct MathRendererSet {
    /// Inline math as `Text`, so it flows inside a paragraph. `nil` keeps the monospace fallback inline.
    public var inline: InlineMathRenderer?
    public var display: DisplayMathRenderer

    public init(inline: InlineMathRenderer?, display: @escaping DisplayMathRenderer) {
        self.inline = inline
        self.display = display
    }
}

/// Where opt-in modules plug their SwiftUI views into the chat without `OpenChatUI` depending on them.
///
/// Register everything before the first `ChatView` appears. Lookups fall back to plain summary
/// cards, so an unregistered capability never renders as a blank or broken view.
@MainActor
public final class CapabilityViewRegistry {
    private var toolResultRenderers: [String: ToolResultViewRenderer] = [:]
    private var artifactRenderersByCapability: [String: ArtifactViewRenderer] = [:]
    public private(set) var artifactRenderers = ArtifactRendererSet()
    public private(set) var mathRenderers: MathRendererSet?
    public private(set) var voice: (any VoiceInteractionProvider)?
    public private(set) var liveVoice: LiveVoiceRenderer?

    public init() {}

    // MARK: Registration

    /// Renders the result of a tool owned by `capabilityID` inline in the thread.
    public func register(capabilityID: String, renderer: @escaping ToolResultViewRenderer) {
        toolResultRenderers[capabilityID] = renderer
    }

    /// Renders artifacts whose `capabilityID` matches, for example `CapabilityID.weather` cards.
    public func registerArtifactView(capabilityID: String, renderer: @escaping ArtifactViewRenderer) {
        artifactRenderersByCapability[capabilityID] = renderer
    }

    /// Called by `OpenChatArtifacts` to provide widget, artifact, and file views. Passing `nil` keeps
    /// any renderer registered earlier.
    public func registerArtifactRenderer(
        inlineWidget: ArtifactViewRenderer? = nil,
        artifactPreview: ArtifactViewRenderer? = nil,
        fullScreen: FullScreenArtifactRenderer? = nil,
        fileCard: ArtifactViewRenderer? = nil
    ) {
        if let inlineWidget { artifactRenderers.inlineWidget = inlineWidget }
        if let artifactPreview { artifactRenderers.artifactPreview = artifactPreview }
        if let fullScreen { artifactRenderers.fullScreen = fullScreen }
        if let fileCard { artifactRenderers.fileCard = fileCard }
    }

    /// Called by `OpenChatMath`. Without it, math shows as monospace source text.
    public func registerMathRenderer(inline: InlineMathRenderer? = nil, display: @escaping DisplayMathRenderer) {
        mathRenderers = MathRendererSet(inline: inline, display: display)
    }

    /// Plugs in dictation and Read Aloud, plus an optional full-screen live voice mode.
    public func registerVoiceHandlers(_ provider: any VoiceInteractionProvider, liveVoice: LiveVoiceRenderer? = nil) {
        voice = provider
        self.liveVoice = liveVoice
    }

    // MARK: Lookup

    public func hasToolResultRenderer(for capabilityID: String) -> Bool {
        toolResultRenderers[capabilityID] != nil
    }

    public func toolResultView(for result: ToolResultItem, capabilityID: String, context: any CapabilityViewContext) -> AnyView? {
        toolResultRenderers[capabilityID].map { $0(result, context) }
    }

    /// The registered view for an artifact, or `nil` when the caller should show a fallback card.
    ///
    /// Kind-based artifact renderers only receive artifacts that belong to the artifacts capability,
    /// so a card payload is never handed to the web widget renderer by mistake.
    public func artifactView(for artifact: ArtifactItem, context: any CapabilityViewContext) -> AnyView? {
        if let capabilityID = artifact.capabilityID, let renderer = artifactRenderersByCapability[capabilityID] {
            return renderer(artifact, context)
        }
        guard Self.isArtifactsCapability(artifact.capabilityID) else { return nil }
        switch artifact.kind {
        case .inlineWidget: return artifactRenderers.inlineWidget?(artifact, context)
        case .artifact: return artifactRenderers.artifactPreview?(artifact, context)
        case .file: return artifactRenderers.fileCard?(artifact, context)
        }
    }

    public func fullScreenArtifactView(for artifact: ArtifactItem, context: any CapabilityViewContext, dismiss: @escaping @MainActor () -> Void) -> AnyView? {
        artifactRenderers.fullScreen?(artifact, context, dismiss)
    }

    static func isArtifactsCapability(_ capabilityID: String?) -> Bool {
        guard let capabilityID else { return true }
        return [CapabilityID.interactiveWidget, CapabilityID.artifact, CapabilityID.file].contains(capabilityID)
    }
}
