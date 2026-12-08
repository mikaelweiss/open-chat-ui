import Foundation
import OpenChatCore
import OpenChatModels
import OpenChatTransports

/// Counts executions so tests can prove a tool did or didn't run.
final class ExecutionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(tool: String, arguments: String)] = []

    func record(_ tool: String, _ arguments: String) {
        lock.withLock { entries.append((tool, arguments)) }
    }

    var tools: [String] {
        lock.withLock { entries.map(\.tool) }
    }
}

struct TestCapability: ChatCapability {
    var id: String
    var displayName: String = "Test"
    var systemImage: String = "hammer"
    var toolNames: [String]
    var defaultApprovalPolicy: ApprovalPolicy
    var log: ExecutionLog
    var artifactTitle: String?

    var tools: [ChatToolDefinition] {
        toolNames.map { ChatToolDefinition(name: $0, description: "Test tool \($0)") }
    }

    func approvalSummary(toolName: String, argumentsJSON: String) -> String? {
        "Run \(toolName)"
    }

    func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        log.record(toolName, argumentsJSON)
        var artifacts: [ArtifactItem] = []
        if let artifactTitle {
            artifacts.append(ArtifactItem(kind: .file, title: artifactTitle, mimeType: "text/csv", filename: "data.csv", storage: .inline("a,b")))
        }
        return CapabilityResult(output: #"{"ok":true,"tool":"\#(toolName)"}"#, artifacts: artifacts)
    }
}

@MainActor
func makeSession(
    steps: [MockTransport.Step],
    capabilities: [any ChatCapability] = [],
    store: (any ConversationStore)? = nil,
    conversation: ChatConversation = ChatConversation(),
    configuration: ChatSessionConfiguration = ChatSessionConfiguration(model: "test-model")
) -> (ChatSession, MockTransport) {
    let transport = MockTransport(steps: steps)
    let session = ChatSession(
        conversation: conversation,
        transport: transport,
        configuration: configuration,
        capabilities: CapabilityRegistry(capabilities),
        store: store
    )
    return (session, transport)
}

/// Polls a main-actor condition, failing open after a timeout so a broken test can't hang.
@MainActor
func waitUntil(timeout: Duration = .seconds(2), _ condition: @MainActor () -> Bool) async {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition(), clock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "OpenChatCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
}

/// A resumable transport with scripted `send` and `resume` streams that records every server call.
final class MockResumableTransport: ResumableChatTransport, @unchecked Sendable {
    struct ResumeCall: Equatable {
        var runID: String
        var afterSequence: Int?
    }

    struct ApprovalCall: Equatable {
        var runID: String
        var callID: String
        var decision: ApprovalDecision
    }

    let sends: MockTransport
    private let resumes: MockTransport
    private let lock = NSLock()
    private var recordedResumes: [ResumeCall] = []
    private var recordedCancels: [String] = []
    private var recordedApprovals: [ApprovalCall] = []
    private let approvalError: ChatError?

    init(sendSteps: [MockTransport.Step] = [], resumeSteps: [MockTransport.Step] = [], approvalError: ChatError? = nil) {
        self.sends = MockTransport(steps: sendSteps)
        self.resumes = MockTransport(steps: resumeSteps)
        self.approvalError = approvalError
    }

    var resumeCalls: [ResumeCall] { lock.withLock { recordedResumes } }
    var cancelledRunIDs: [String] { lock.withLock { recordedCancels } }
    var approvalCalls: [ApprovalCall] { lock.withLock { recordedApprovals } }

    func send(_ request: ChatRequest) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        sends.send(request)
    }

    func resume(runID: String, afterSequence: Int?) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        lock.withLock { recordedResumes.append(ResumeCall(runID: runID, afterSequence: afterSequence)) }
        return resumes.send(ChatRequest(model: "resume", items: []))
    }

    func cancel(runID: String) async throws {
        lock.withLock { recordedCancels.append(runID) }
    }

    func resolveApproval(runID: String, callID: String, decision: ApprovalDecision) async throws {
        lock.withLock { recordedApprovals.append(ApprovalCall(runID: runID, callID: callID, decision: decision)) }
        if let approvalError { throw approvalError }
    }
}

/// Polls an async condition, failing open after a timeout so a broken test can't hang.
@MainActor
func eventually(timeout: Duration = .seconds(2), _ condition: () async throws -> Bool) async rethrows {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while try await !condition(), clock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}
