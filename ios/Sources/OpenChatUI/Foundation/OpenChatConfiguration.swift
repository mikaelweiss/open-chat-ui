import Foundation
import SwiftUI

/// A sample photo for Simulator and Harness demos. When any are configured, the Photos drawer shows
/// them in a grid instead of the system picker.
public struct PreviewPhotoSample: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var data: Data
    public var mimeType: String

    public init(id: String = UUID().uuidString, title: String, data: Data, mimeType: String = "image/jpeg") {
        self.id = id
        self.title = title
        self.data = data
        self.mimeType = mimeType
    }

    public var attachment: ChatAttachment {
        let ext = mimeType == "image/png" ? "png" : "jpg"
        return ChatAttachment(kind: .image, filename: "\(title).\(ext)", mimeType: mimeType, data: data)
    }
}

/// Opt-in controls shown in the chat composer.
public struct ComposerOptions: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Attachments, project, connectors, skills, and more menu (`+`).
    public static let plusMenu = ComposerOptions(rawValue: 1 << 0)
    /// Model and reasoning-effort selector pill.
    public static let modelPicker = ComposerOptions(rawValue: 1 << 1)
    /// Dictation microphone button.
    public static let dictation = ComposerOptions(rawValue: 1 << 2)
    /// Live voice waveform button.
    public static let liveVoice = ComposerOptions(rawValue: 1 << 3)

    /// Text input and send/stop button only.
    public static let minimal: ComposerOptions = []
    public static let full: ComposerOptions = [.plusMenu, .modelPicker, .dictation, .liveVoice]
}

/// Opt-in actions shown under completed assistant replies.
public struct MessageActionOptions: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let copy = MessageActionOptions(rawValue: 1 << 0)
    public static let readAloud = MessageActionOptions(rawValue: 1 << 1)
    public static let regenerate = MessageActionOptions(rawValue: 1 << 2)
    public static let feedback = MessageActionOptions(rawValue: 1 << 3)
    /// Opens the share sheet with the reply as plain text.
    public static let share = MessageActionOptions(rawValue: 1 << 4)

    public static let full: MessageActionOptions = [.copy, .share, .readAloud, .regenerate, .feedback]
}

/// Optional features the host app actually backs. Unsupported features stay visible but disabled,
/// with copy that says so, instead of pretending to work.
public struct OpenChatFeatureSupport: Sendable, Hashable {
    public var research: Bool
    public var memory: Bool
    public var connectorDiscovery: Bool

    public init(research: Bool = false, memory: Bool = false, connectorDiscovery: Bool = false) {
        self.research = research
        self.memory = memory
        self.connectorDiscovery = connectorDiscovery
    }
}

/// Files attached to a project. Projects have no file storage of their own, so the host provides it.
@MainActor
public protocol ProjectFileProviding: AnyObject, Sendable {
    func files(in projectID: UUID) -> [ChatAttachment]
    func addFile(_ attachment: ChatAttachment, to projectID: UUID) async throws
    func removeFile(id: UUID, from projectID: UUID) async throws
}

/// Per-card UI state (quiz answers, recipe servings). Incognito conversations should not persist it.
@MainActor
public protocol CardStateStoring: AnyObject, Sendable {
    func state(forKey key: String, conversationID: UUID) -> JSONValue?
    func setState(_ state: JSONValue, forKey key: String, conversationID: UUID)
}

/// Keeps card state for the life of the app process.
@MainActor
public final class InMemoryCardStateStore: CardStateStoring {
    private var values: [String: JSONValue] = [:]

    public init() {}

    public func state(forKey key: String, conversationID: UUID) -> JSONValue? {
        values["\(conversationID.uuidString)/\(key)"]
    }

    public func setState(_ state: JSONValue, forKey key: String, conversationID: UUID) {
        values["\(conversationID.uuidString)/\(key)"] = state
    }
}

/// Everything `ChatView` and `ChatWorkspaceView` need from the host app.
public struct OpenChatConfiguration {
    public var endpoint: ChatEndpoint
    /// Overrides the transport built from `endpoint`, for example a `MockTransport` in previews.
    public var transport: (any ChatTransport)?
    public var brand: OpenChatBrandConfig
    /// Explicit theme override. Leave `nil` to follow system Light/Dark mode using `brand.lightTheme` and `brand.darkTheme`.
    public var theme: ChatTheme?
    public var capabilities: [any ChatCapability]
    public var registry: CapabilityViewRegistry
    /// `nil` keeps conversations in memory only.
    public var store: (any ConversationStore)?
    /// Models offered in the model picker. Empty means only `endpoint.model` is shown.
    public var models: [ModelDescriptor]
    public var skills: [ChatSkill]
    public var connectors: [ConnectorDescriptor]
    /// Sample photos for Simulator and Harness demos. Leave empty in production.
    public var previewPhotos: [PreviewPhotoSample]
    /// The host app's system prompt.
    public var baseInstructions: String?
    public var features: OpenChatFeatureSupport
    public var composerOptions: ComposerOptions
    public var messageActions: MessageActionOptions
    public var preferences: ChatPreferences
    public var projectFiles: (any ProjectFileProviding)?
    public var cardStateStore: any CardStateStoring
    /// Shows the Settings button in the sidebar when set.
    public var onOpenSettings: (@MainActor () -> Void)?
    /// Publishes chats and artifacts as links. `nil` shares the content through the system share sheet.
    public var sharing: (any OpenChatSharingProvider)?
    /// Permission to ask for before the first message leaves the device. `nil` never asks.
    public var sendConsent: ChatSendConsent?
    /// Registers a remote MCP server. `nil` disables "Add custom connector" with an explanation.
    public var onAddCustomConnector: (@MainActor (_ name: String, _ url: URL) async throws -> ConnectorDescriptor)?

    @MainActor
    public init(
        endpoint: ChatEndpoint,
        transport: (any ChatTransport)? = nil,
        brand: OpenChatBrandConfig = .default,
        theme: ChatTheme? = nil,
        capabilities: [any ChatCapability] = [],
        registry: CapabilityViewRegistry = CapabilityViewRegistry(),
        store: (any ConversationStore)? = nil,
        models: [ModelDescriptor] = [],
        skills: [ChatSkill] = [],
        connectors: [ConnectorDescriptor] = [],
        previewPhotos: [PreviewPhotoSample] = [],
        baseInstructions: String? = nil,
        features: OpenChatFeatureSupport = OpenChatFeatureSupport(),
        composerOptions: ComposerOptions = .full,
        messageActions: MessageActionOptions = .full,
        preferences: ChatPreferences? = nil,
        projectFiles: (any ProjectFileProviding)? = nil,
        cardStateStore: (any CardStateStoring)? = nil,
        onOpenSettings: (@MainActor () -> Void)? = nil,
        sharing: (any OpenChatSharingProvider)? = nil,
        sendConsent: ChatSendConsent? = nil,
        onAddCustomConnector: (@MainActor (_ name: String, _ url: URL) async throws -> ConnectorDescriptor)? = nil
    ) {
        self.endpoint = endpoint
        self.transport = transport
        self.brand = brand
        self.theme = theme
        self.capabilities = capabilities
        self.registry = registry
        self.store = store
        self.models = models
        self.skills = skills
        self.connectors = connectors
        self.previewPhotos = previewPhotos
        self.baseInstructions = baseInstructions
        self.features = features
        self.composerOptions = composerOptions
        self.messageActions = messageActions
        self.preferences = preferences ?? ChatPreferences(connectors: connectors)
        self.projectFiles = projectFiles
        self.cardStateStore = cardStateStore ?? InMemoryCardStateStore()
        self.onOpenSettings = onOpenSettings
        self.sharing = sharing
        self.sendConsent = sendConsent
        self.onAddCustomConnector = onAddCustomConnector
    }

    /// Resolves the active theme for the given system color scheme.
    /// Returns the explicit `theme` override when set, otherwise `brand.lightTheme` or `brand.darkTheme`.
    public func resolvedTheme(for colorScheme: ColorScheme) -> ChatTheme {
        theme ?? brand.theme(for: colorScheme)
    }

    /// Resolves the active theme while respecting a host-applied `.environment(\.chatTheme, ...)` override.
    func resolvedTheme(for colorScheme: ColorScheme, inherited: ChatTheme?, isAdaptive: Bool) -> ChatTheme {
        if let theme { return theme }
        if let inherited, !isAdaptive { return inherited }
        return brand.theme(for: colorScheme)
    }

    /// Models shown in the picker, falling back to the endpoint's model.
    public var availableModels: [ModelDescriptor] {
        if !models.isEmpty { return models }
        return [ModelDescriptor(id: endpoint.model, displayName: endpoint.model, supportsReasoning: true)]
    }

    public var defaultModelID: String {
        endpoint.model.isEmpty ? (models.first?.id ?? "") : endpoint.model
    }

    public func model(withID id: String) -> ModelDescriptor? {
        availableModels.first { $0.id == id }
    }

    public func makeTransport() -> any ChatTransport {
        transport ?? endpoint.makeTransport()
    }

    /// The capability registry with the person's connector and permission choices applied.
    @MainActor
    public func makeCapabilityRegistry() -> CapabilityRegistry {
        var registry = CapabilityRegistry(capabilities)
        preferences.applyPolicies(to: &registry, capabilities: capabilities)
        return registry
    }

    @MainActor
    public func makeSession(conversation: ChatConversation = ChatConversation()) -> ChatSession {
        let modelID = conversation.modelID ?? defaultModelID
        let effort = conversation.reasoningEffort ?? model(withID: modelID)?.startingEffort
        let sessionConfiguration = ChatSessionConfiguration(
            model: modelID,
            baseInstructions: baseInstructions,
            skills: skills,
            reasoningEffort: effort,
            historyMode: endpoint.historyMode,
            backgroundRuns: endpoint.backgroundRuns
        )
        return ChatSession(
            conversation: conversation,
            transport: makeTransport(),
            configuration: sessionConfiguration,
            capabilities: makeCapabilityRegistry(),
            store: store
        )
    }

    @MainActor
    public func makeWorkspace() -> ChatWorkspace {
        let configuration = self
        return ChatWorkspace(store: store ?? InMemoryConversationStore()) { conversation in
            configuration.makeSession(conversation: conversation)
        }
    }
}

public enum PermissionMode: String, Sendable, Hashable, CaseIterable, Identifiable {
    /// Each tool follows its own default policy.
    case auto
    /// Every tool that would run on its own asks first.
    case ask

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .ask: return "Manual"
        }
    }

    /// The title on the Permission page.
    public var title: String {
        switch self {
        case .auto: return "Automatically approve"
        case .ask: return "Manually approve"
        }
    }

    public var systemImage: String {
        switch self {
        case .auto: return "forward"
        case .ask: return "hand.raised"
        }
    }
}

/// An alert shown the first time the person sends something to the model, for example to ask before
/// messages go to a third-party AI service. Cancelling sends nothing and keeps the draft.
public struct ChatSendConsent {
    public var title: String
    public var message: String
    public var acceptTitle: String
    /// Whether the person already accepted. The host stores the answer.
    public var isAccepted: @MainActor () -> Bool
    public var accept: @MainActor () -> Void

    public init(
        title: String,
        message: String,
        acceptTitle: String = "Accept",
        isAccepted: @escaping @MainActor () -> Bool,
        accept: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.message = message
        self.acceptTitle = acceptTitle
        self.isAccepted = isAccepted
        self.accept = accept
    }
}

/// What an on-device or built-in connector may do: read data, and change or send it. `nil` keeps the
/// capability's default for that kind of tool.
public struct ConnectorAccess: Sendable, Hashable {
    public var read: ApprovalPolicy?
    public var write: ApprovalPolicy?

    public init(read: ApprovalPolicy? = nil, write: ApprovalPolicy? = nil) {
        self.read = read
        self.write = write
    }

    /// The same policy for every tool.
    public init(all policy: ApprovalPolicy) {
        self.init(read: policy, write: policy)
    }
}

/// Choices the person makes in the More and Connectors sheets. Shared by every session in a workspace.
@MainActor
@Observable
public final class ChatPreferences {
    public var isResearchEnabled = false
    public var isMemoryEnabled = false
    public var isConnectorDiscoveryEnabled = false
    public var permissionMode: PermissionMode = .auto
    public var connectors: [ConnectorDescriptor]
    /// Read and write access for built-in and on-device connectors, keyed by connector ID. Missing
    /// means the capability's default.
    public var connectorAccess: [String: ConnectorAccess] = [:]

    public init(connectors: [ConnectorDescriptor] = []) {
        self.connectors = connectors
    }

    public func access(forConnector id: String) -> ConnectorAccess? {
        connectorAccess[id]
    }

    public func setToolPolicy(_ policy: ApprovalPolicy, connectorID: String, toolName: String) {
        guard let index = connectors.firstIndex(where: { $0.id == connectorID }),
              let toolIndex = connectors[index].toolPolicies.firstIndex(where: { $0.toolName == toolName }) else { return }
        connectors[index].toolPolicies[toolIndex].policy = policy
    }

    public func applyPolicies(to registry: inout CapabilityRegistry, capabilities: [any ChatCapability]) {
        Self.applyPolicies(
            to: &registry,
            capabilities: capabilities,
            connectors: connectors,
            connectorAccess: connectorAccess,
            permissionMode: permissionMode
        )
    }

    /// Connector choices first, then the global permission mode. "Ask" never loosens a `.never` policy.
    nonisolated public static func applyPolicies(
        to registry: inout CapabilityRegistry,
        capabilities: [any ChatCapability],
        connectors: [ConnectorDescriptor],
        connectorAccess: [String: ConnectorAccess],
        permissionMode: PermissionMode
    ) {
        for connector in connectors {
            switch connector.kind {
            case .builtIn, .appleFramework:
                guard let access = connectorAccess[connector.id],
                      let capability = capabilities.first(where: { $0.id == connector.id }) else { continue }
                for tool in capability.tools {
                    if let policy = tool.isReadOnly ? access.read : access.write {
                        registry.setPolicy(policy, forTool: tool.name)
                    }
                }
            case .remoteMCP:
                for toolPolicy in connector.toolPolicies {
                    registry.setPolicy(toolPolicy.policy, forTool: toolPolicy.toolName)
                }
            }
        }
        guard permissionMode == .ask else { return }
        for capability in capabilities {
            for tool in capability.tools where registry.policy(forTool: tool.name) == .alwaysAllow {
                registry.setPolicy(.ask, forTool: tool.name)
            }
        }
    }
}
