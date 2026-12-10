import Foundation
import OpenChatUI
import OpenChatMath
import OpenChatCharts
import OpenChatMaps
import OpenChatCards
import OpenChatArtifacts
import OpenChatReminders
import OpenChatCalendar
import OpenChatLocation
import OpenChatHealth
import OpenChatMCP
import OpenChatVoice

/// Every screen the Harness can launch into: the deterministic mock scenarios plus live mode.
enum HarnessScenario: Hashable, Identifiable, CaseIterable {
    case mock(MockScenario)
    case live

    static var allCases: [HarnessScenario] {
        MockScenario.allCases.map(HarnessScenario.mock) + [.live]
    }

    /// The `--scenario` value, matching `docs/harness.md`.
    var name: String {
        switch self {
        case .mock(let scenario): return scenario.rawValue
        case .live: return "live"
        }
    }

    var id: String { name }

    var title: String {
        switch self {
        case .mock(let scenario):
            switch scenario {
            case .empty: return "Empty chat"
            case .incognito: return "Incognito"
            case .activeThread: return "Active thread"
            case .cameraDrawer: return "Camera drawer"
            case .photosDrawer: return "Photos drawer"
            case .allCards: return "All cards"
            case .toolApproval: return "Tool approval"
            case .artifactsAndFiles: return "Artifacts and files"
            case .workspaceShell: return "Sidebar"
            }
        case .live:
            return "Live endpoint"
        }
    }

    var systemImage: String {
        switch self {
        case .mock(let scenario):
            switch scenario {
            case .empty: return "bubble.left"
            case .incognito: return "eye.slash"
            case .activeThread: return "text.bubble"
            case .cameraDrawer: return "camera"
            case .photosDrawer: return "photo.on.rectangle"
            case .allCards: return "square.grid.2x2"
            case .toolApproval: return "checkmark.shield"
            case .artifactsAndFiles: return "doc.richtext"
            case .workspaceShell: return "sidebar.left"
            }
        case .live:
            return "antenna.radiowaves.left.and.right"
        }
    }

    /// The mock fixtures behind this scenario. Live mode starts from an empty chat.
    var mockScenario: MockScenario {
        switch self {
        case .mock(let scenario): return scenario
        case .live: return .empty
        }
    }

    init(name: String) {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "live" {
            self = .live
        } else {
            self = MockScenario(rawValue: normalized).map(HarnessScenario.mock) ?? .mock(.empty)
        }
    }

    /// Reads `--scenario <name>` (or `--scenario=<name>`). Missing or unknown names open the empty chat.
    static func fromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> HarnessScenario {
        for (index, argument) in arguments.enumerated() {
            if argument == "--scenario", arguments.indices.contains(index + 1) {
                return HarnessScenario(name: arguments[index + 1])
            }
            if argument.hasPrefix("--scenario=") {
                return HarnessScenario(name: String(argument.dropFirst("--scenario=".count)))
            }
        }
        return .mock(.empty)
    }
}

/// A real endpoint and audio setup chosen in the Live settings sheet. Kept in memory only.
struct LiveConnection: Sendable {
    var endpoint: ChatEndpoint
    var audio: AudioConfiguration
    var summary: String
}

/// Everything one launch of a scenario needs, built fresh each time the scenario changes.
@MainActor
struct HarnessBuild {
    let scenario: HarnessScenario
    let configuration: OpenChatConfiguration
    let workspace: ChatWorkspace
    let voice: VoiceController
    /// The seeded Incognito chat, shown until the person leaves Incognito.
    let incognitoSession: ChatSession?
    /// Composer attachments on launch. The photos drawer uses rendered sample photos.
    let draftAttachments: [ChatAttachment]
    /// Sample photos already selected in the photos drawer on launch.
    let selectedPhotoIDs: [String]
}

/// Wires OpenChatUI, every opt-in capability, and the mock or live transport. No app logic lives here.
@MainActor
enum ScenarioFactory {
    /// Long enough to stream past the bottom of the screen, so sends exercise the scroll behavior.
    static let sampleReply = """
    Here's a walk through how I'd approach it, step by step.

    **1. Start with the goal.** Write one sentence that says what done looks like. It keeps every later choice honest, and it gives you something to check against when the work drifts.

    **2. List what you already have.** Notes, links, half-finished drafts, and people who know the area all count. Most projects start further along than they feel.

    **3. Pick the smallest next step.** Something you can finish in under an hour. Momentum matters more than the perfect plan, and a finished small step teaches you what the next one should be.

    **4. Set a checkpoint.** Choose a day to look back at what worked and what didn't. Adjust the plan then, not every time something feels off.

    **5. Share it early.** A rough version in front of someone else beats a polished version nobody has seen. Feedback is cheapest before you've committed.

    If you tell me more about what you're working on, I can turn this into a plan with real dates and first steps.
    """

    static let brand = OpenChatBrandConfig(appName: "OpenChat", assistantName: "OpenChat", disclaimer: "OpenChat is AI and can make mistakes.")

    static let mockModels: [ModelDescriptor] = [
        ModelDescriptor(
            id: "mock-standard",
            displayName: "Standard",
            summary: "Fast answers for everyday questions",
            supportsReasoning: true,
            supportsImages: true,
            supportsFiles: true,
            defaultReasoningEffort: .medium
        ),
        ModelDescriptor(
            id: "mock-deep",
            displayName: "Deep",
            summary: "Takes longer and works through hard problems",
            supportsReasoning: true,
            supportsImages: true,
            supportsFiles: true,
            defaultReasoningEffort: .medium,
            reasoningEfforts: [.low, .medium, .high, .xhigh, .max],
            effortWarnings: [.max: "4× or more usage"]
        ),
        ModelDescriptor(
            id: "mock-quick",
            displayName: "Quick",
            summary: "Shortest replies for simple tasks",
            supportsImages: true
        ),
        ModelDescriptor(
            id: "mock-standard-previous",
            displayName: "Standard (previous)",
            supportsReasoning: true,
            defaultReasoningEffort: .medium,
            isFeatured: false
        ),
        ModelDescriptor(
            id: "mock-deep-previous",
            displayName: "Deep (previous)",
            supportsReasoning: true,
            defaultReasoningEffort: .high,
            isFeatured: false,
            notice: "Available until December 31. Switch to Deep."
        )
    ]

    static let sampleSkills: [ChatSkill] = [
        ChatSkill(id: "deep-research", name: "Deep research", summary: "Researches a topic across many sources and writes a cited report.", instructions: "Research thoroughly and cite every source."),
        ChatSkill(id: "trip-planner", name: "Trip planner", summary: "Builds a day-by-day itinerary with travel times and bookings to make.", instructions: "Plan trips day by day."),
        ChatSkill(id: "meal-prep", name: "Meal prep", summary: "Turns a week of meals into a shopping list grouped by store aisle.", instructions: "Group shopping lists by aisle.")
    ]

    static let connectors: [ConnectorDescriptor] = [
        ConnectorDescriptor(id: CapabilityID.reminders, displayName: "Reminders", summary: "Create, complete, and list your reminders", systemImage: "checklist", kind: .appleFramework, isEnabled: true),
        ConnectorDescriptor(id: CapabilityID.calendar, displayName: "Calendar", summary: "Check your schedule and add events", systemImage: "calendar", kind: .appleFramework, isEnabled: true),
        ConnectorDescriptor(id: CapabilityID.location, displayName: "Location", summary: "Use your current location for nearby answers", systemImage: "location", kind: .appleFramework, isEnabled: true),
        ConnectorDescriptor(id: CapabilityID.health, displayName: "Health", summary: "Read activity data such as steps", systemImage: "heart", kind: .appleFramework, isEnabled: true)
    ]

    /// The mock endpoint is never contacted; `MockTransport` answers every request.
    static let mockEndpoint = ChatEndpoint(
        providerID: "mock",
        displayName: "Sample data",
        baseURL: URL(fileURLWithPath: "/"),
        wireFormat: .openResponses,
        auth: .none,
        model: "mock-standard"
    )

    static func make(scenario: HarnessScenario, live: LiveConnection?, onOpenSettings: @escaping @MainActor () -> Void) async -> HarnessBuild {
        let mock = scenario.mockScenario
        let registry = CapabilityViewRegistry()
        var capabilities: [any ChatCapability] = []
        capabilities += registry.registerMath()
        capabilities += registry.registerCharts()
        capabilities += registry.registerMaps()
        capabilities += registry.registerStandardCards()
        capabilities += registry.registerArtifacts()
        capabilities += registry.registerReminders()
        capabilities += registry.registerCalendar()
        capabilities += registry.registerLocation()
        capabilities += registry.registerHealth()
        capabilities += registry.registerMCPApps()

        let voice = VoiceController(configuration: live?.audio ?? .onDevice)
        registry.registerVoiceHandlers(voice)

        let isLive = live != nil && scenario == .live
        let endpoint = isLive ? (live?.endpoint ?? mockEndpoint) : mockEndpoint
        let models: [ModelDescriptor] = isLive
            ? [ModelDescriptor(id: endpoint.model, displayName: endpoint.model, summary: endpoint.displayName, supportsReasoning: true, supportsImages: true)]
            : mockModels

        let previewPhotos = mock == .photosDrawer ? SamplePhotos.make() : []
        let configuration = OpenChatConfiguration(
            endpoint: endpoint,
            transport: isLive ? nil : MockTransport(scenario: mock, eventDelay: .milliseconds(18), fallbackText: Self.sampleReply),
            brand: brand,
            capabilities: capabilities,
            registry: registry,
            store: InMemoryConversationStore(conversations: mock.seedConversations, projects: mock.seedProjects),
            models: models,
            skills: sampleSkills,
            connectors: connectors,
            previewPhotos: previewPhotos,
            baseInstructions: "You are OpenChat, a helpful assistant in a demo app.",
            onOpenSettings: onOpenSettings
        )

        let workspace = configuration.makeWorkspace()
        await workspace.load()
        if let selected = mock.selectedConversationID, !mock.isIncognito {
            await workspace.perform(.selectSession(selected))
        }

        var incognitoSession: ChatSession?
        if mock.isIncognito, let seed = mock.seedConversations.first {
            // Saved history never includes Incognito chats, so the seed gets its own session.
            await workspace.perform(.enterIncognito)
            incognitoSession = configuration.makeSession(conversation: seed)
        }

        // Two photos already in the draft and a third selected in the grid, so the
        // attachment chips, the numbered badge, and the Attach pill all show on launch.
        let draftAttachments = previewPhotos.count >= 3 ? previewPhotos.prefix(2).map(\.attachment) : mock.draftAttachments
        let selectedPhotoIDs = previewPhotos.count >= 3 ? [previewPhotos[2].id] : []

        return HarnessBuild(
            scenario: scenario,
            configuration: configuration,
            workspace: workspace,
            voice: voice,
            incognitoSession: incognitoSession,
            draftAttachments: draftAttachments,
            selectedPhotoIDs: selectedPhotoIDs
        )
    }
}

extension VoiceController: @retroactive VoiceInteractionProvider {}
