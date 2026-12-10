import Foundation
import Observation
import OpenChatModels
import OpenChatTransports

/// Headless state for one conversation. Views render it and dispatch `ChatSessionCommand`s;
/// streaming, the tool loop, and approval gates all live here.
@MainActor
@Observable
public final class ChatSession {
    public private(set) var conversation: ChatConversation
    public private(set) var configuration: ChatSessionConfiguration
    public private(set) var isGenerating = false
    /// Show `lastError?.userMessage` only. The diagnostic message goes to logs.
    public private(set) var lastError: ChatError?
    /// Tools the person chose "Always allow" for during this session.
    public private(set) var alwaysAllowedTools: Set<String> = []
    public var capabilities: CapabilityRegistry
    /// Composer text.
    public var draft = ""

    /// Called after the conversation changes, so a workspace can keep its list in sync.
    @ObservationIgnored public var onConversationChange: (@MainActor (ChatConversation) -> Void)?

    @ObservationIgnored private let transport: any ChatTransport
    @ObservationIgnored private let store: (any ConversationStore)?
    @ObservationIgnored private var generationTask: Task<Void, Never>?
    /// Item count when the last response completed; stateful requests send only later items.
    @ObservationIgnored private var statefulCursor: Int?
    @ObservationIgnored private let log = OpenChatLog(category: "ChatSession")
    @ObservationIgnored private let blockParser = MarkdownBlockParser()
    /// Set by `detach` so the interrupted stream leaves its background run untouched.
    @ObservationIgnored private var detachRequested = false

    public init(
        conversation: ChatConversation = ChatConversation(),
        transport: any ChatTransport,
        configuration: ChatSessionConfiguration,
        capabilities: CapabilityRegistry = CapabilityRegistry(),
        store: (any ConversationStore)? = nil
    ) {
        self.conversation = conversation
        self.transport = transport
        self.configuration = configuration
        self.capabilities = capabilities
        self.store = store
        if conversation.modelID == nil {
            self.conversation.modelID = configuration.model
        }
    }

    // MARK: - Derived state

    /// Tool calls waiting for the person to allow or decline them.
    public var pendingApprovals: [ToolCallItem] {
        conversation.items.compactMap(\.toolCall).filter { $0.approval == .pending }
    }

    /// Items the UI should render. Reasoning with nothing to show is never included.
    public var visibleItems: [ChatItem] {
        conversation.items.filter { item in
            if case .reasoning(let reasoning) = item { return reasoning.hasVisibleContent }
            return true
        }
    }

    /// Artifacts and files across the conversation, newest first.
    public var activityItems: [ArtifactItem] {
        var indexed: [(Int, ArtifactItem)] = []
        for (offset, item) in conversation.items.enumerated() {
            if let artifact = item.artifact {
                indexed.append((offset, artifact))
            }
        }
        indexed.sort { lhs, rhs in
            if lhs.1.createdAt == rhs.1.createdAt {
                return lhs.0 > rhs.0
            }
            return lhs.1.createdAt > rhs.1.createdAt
        }
        return indexed.map(\.1)
    }

    public var files: [ArtifactItem] {
        activityItems.filter { $0.kind == .file }
    }

    private var resumable: (any ResumableChatTransport)? {
        transport as? any ResumableChatTransport
    }

    /// Whether new responses run as background runs whose IDs are saved for re-attaching.
    private var tracksBackgroundRuns: Bool {
        configuration.backgroundRuns && resumable != nil && !conversation.isIncognito
    }

    /// Server-side tool calls waiting for a decision. Their run stays open until they're answered.
    private var hasPendingServerApprovals: Bool {
        pendingApprovals.contains { $0.origin != .client }
    }

    // MARK: - Commands

    /// Dispatches a command without waiting for it to finish.
    public func send(_ command: ChatSessionCommand) {
        Task { await self.perform(command) }
    }

    /// Runs a command and waits until it, including any generation it starts, is done.
    public func perform(_ command: ChatSessionCommand) async {
        switch command {
        case .sendMessage(let text, let attachments):
            await sendMessage(text: text, attachments: attachments)
        case .stopGeneration:
            await stopGeneration()
        case .detach:
            await detach()
        case .resumeIfNeeded:
            await resumeIfNeeded()
        case .regenerate:
            guard !isGenerating, let index = conversation.items.lastIndex(where: { $0.message?.role == .user }) else { return }
            truncate(after: index)
            await generate(resumingTools: false)
        case .resolveApproval(let callID, let decision):
            await resolveApproval(callID: callID, decision: decision)
        case .setFeedback(let messageID, let feedback):
            guard let index = index(ofItem: messageID), case .message(var message) = conversation.items[index] else { return }
            message.feedback = feedback
            conversation.items[index] = .message(message)
            await persist()
        case .renameArtifact(let id, let title):
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let index = index(ofItem: id), case .artifact(var artifact) = conversation.items[index] else { return }
            artifact.title = trimmed
            conversation.items[index] = .artifact(artifact)
            await persist()
        case .setModel(let model):
            configuration.model = model
            conversation.modelID = model
            notifyChange()
        case .setReasoningEffort(let effort):
            configuration.reasoningEffort = effort
            conversation.reasoningEffort = effort
            notifyChange()
        case .editAndResend(let messageID, let text):
            guard !isGenerating, let index = index(ofItem: messageID), case .message(var message) = conversation.items[index], message.role == .user else { return }
            message.parts = message.parts.filter { $0.text == nil } + [.text(text)]
            conversation.items[index] = .message(message)
            truncate(after: index)
            await generate(resumingTools: false)
        case .setSkillEnabled(let id, let enabled):
            guard let index = configuration.skills.firstIndex(where: { $0.id == id }) else { return }
            configuration.skills[index].isEnabled = enabled
        case .dismissError:
            lastError = nil
        }
    }

    // MARK: - Background runs

    /// Stops the response on this device and, for a background run, on the server too.
    private func stopGeneration() async {
        let runID = conversation.activeRunID
        let task = generationTask
        task?.cancel()
        await task?.value
        guard let runID else { return }
        if let resumable {
            do {
                try await resumable.cancel(runID: runID)
            } catch {
                log.error("Cancelling background run failed: \(ChatError.wrap(error).diagnosticMessage)")
            }
        }
        // A detached run has no local task, so settle what it left here.
        if conversation.activeRunID != nil {
            clearActiveRun()
            settleInterruptedRun()
        }
        await persist()
    }

    /// Stops listening to a background run without stopping it, so `resumeIfNeeded` can pick it up.
    private func detach() async {
        guard isGenerating, conversation.activeRunID != nil, resumable != nil, let task = generationTask else { return }
        detachRequested = true
        task.cancel()
        await task.value
        await persist()
    }

    /// Re-attaches to the conversation's background run, if one is still in progress.
    ///
    /// Already-applied events are skipped using `lastEventSequence`, so text is never duplicated.
    /// A run the server no longer knows about is cleared without showing an error.
    public func resumeIfNeeded() async {
        guard !isGenerating, let runID = conversation.activeRunID, let resumable else { return }
        // The run is paused on the server until every server-side approval is answered.
        guard !hasPendingServerApprovals else { return }
        let afterSequence = conversation.lastEventSequence
        await runGeneration {
            await self.runLoop(resumingTools: false, resume: ResumePoint(runID: runID, afterSequence: afterSequence, transport: resumable))
        }
    }

    /// Replaces the conversation with a newer copy, for example one a server sync wrote to the store.
    /// Ignored while generating. The composer draft is kept.
    public func sync(from updated: ChatConversation) {
        guard updated.id == conversation.id, !isGenerating, updated != conversation else { return }
        if updated.items != conversation.items || updated.previousResponseID != conversation.previousResponseID {
            statefulCursor = nil
        }
        conversation = updated
        notifyChange()
    }

    private func clearActiveRun() {
        conversation.activeRunID = nil
        conversation.lastEventSequence = nil
    }

    /// Marks what an abandoned run left behind as incomplete and closes its open tool calls.
    private func settleInterruptedRun() {
        let accumulator = ResponseAccumulator(startIndex: interruptedRunStartIndex(), model: configuration.model)
        finalizeResponse(accumulator, outcome: .cancelled)
        for (offset, item) in conversation.items.enumerated() {
            if case .toolCall(var call) = item, call.origin != .client, call.approval == .pending {
                call.approval = .declined
                conversation.items[offset] = .toolCall(call)
            }
        }
        closeUnansweredToolCalls(stopped: true)
    }

    /// A detached run is superseded by a new request: stop it on the server and settle what it left.
    private func abandonDetachedRun() async {
        guard let runID = conversation.activeRunID else { return }
        clearActiveRun()
        settleInterruptedRun()
        guard let resumable else { return }
        do {
            try await resumable.cancel(runID: runID)
        } catch {
            log.error("Cancelling superseded background run failed: \(ChatError.wrap(error).diagnosticMessage)")
        }
    }

    /// The server no longer has the run. Prefer a newer stored copy; otherwise keep what arrived.
    private func recoverExpiredRun(_ runID: String) async {
        log.info("Background run is no longer available; clearing it")
        clearActiveRun()
        if let store, let stored = try? await store.loadConversation(id: conversation.id), stored.activeRunID != runID {
            if stored.items != conversation.items { statefulCursor = nil }
            conversation = stored
            conversation.activeRunID = nil
            conversation.lastEventSequence = nil
            return
        }
        settleInterruptedRun()
    }

    private func sendMessage(text: String, attachments: [ChatAttachment]) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isGenerating, !trimmed.isEmpty || !attachments.isEmpty else { return }
        await abandonDetachedRun()
        // A new message implicitly declines anything still waiting for approval.
        closeUnansweredToolCalls(stopped: false)
        var parts: [MessagePart] = attachments.map { attachment in
            switch attachment.kind {
            case .image: return .image(attachment)
            case .file: return .file(attachment)
            case .audio: return .audio(attachment)
            }
        }
        if !trimmed.isEmpty { parts.insert(.text(trimmed), at: 0) }
        conversation.items.append(.message(MessageItem(role: .user, parts: parts)))
        if conversation.title == ChatConversation.untitled, !trimmed.isEmpty {
            conversation.title = ChatConversation.suggestedTitle(from: trimmed)
        }
        conversation.updatedAt = Date()
        draft = ""
        await generate(resumingTools: false)
    }

    private func resolveApproval(callID: String, decision: ApprovalDecision) async {
        guard let index = conversation.items.firstIndex(where: { $0.toolCall?.callID == callID && $0.toolCall?.approval == .pending }),
              case .toolCall(var call) = conversation.items[index] else { return }
        switch decision {
        case .allowOnce:
            call.approval = .allowedOnce
        case .allowAlways:
            call.approval = .allowedAlways
            alwaysAllowedTools.insert(call.name)
        case .decline:
            call.approval = .declined
        }
        conversation.items[index] = .toolCall(call)
        var decided: [String] = [call.callID]
        // "Always allow" also covers other pending calls to the same tool.
        if decision == .allowAlways {
            for (offset, item) in conversation.items.enumerated() {
                if case .toolCall(var other) = item, other.approval == .pending, other.name == call.name {
                    other.approval = .allowedAlways
                    conversation.items[offset] = .toolCall(other)
                    decided.append(other.callID)
                }
            }
        }
        if call.origin != .client, let runID = conversation.activeRunID, let resumable {
            await forwardRemoteApprovals(decided, decision: decision, runID: runID, transport: resumable)
            return
        }
        if pendingApprovals.isEmpty {
            await generate(resumingTools: true)
        } else {
            notifyChange()
        }
    }

    /// Sends decisions for server-side tool calls, then re-attaches once nothing is left to decide.
    private func forwardRemoteApprovals(_ callIDs: [String], decision: ApprovalDecision, runID: String, transport: any ResumableChatTransport) async {
        await persist()
        let remoteIDs = Set(conversation.items.compactMap { item -> String? in
            guard let call = item.toolCall, call.origin != .client, callIDs.contains(call.callID) else { return nil }
            return call.callID
        })
        do {
            for callID in callIDs where remoteIDs.contains(callID) {
                try await transport.resolveApproval(runID: runID, callID: callID, decision: decision)
            }
        } catch {
            let chatError = ChatError.wrap(error)
            log.error("Forwarding approval failed: \(chatError.diagnosticMessage)")
            // Put the calls back so the person can answer again.
            for (offset, item) in conversation.items.enumerated() {
                if case .toolCall(var call) = item, remoteIDs.contains(call.callID) {
                    call.approval = .pending
                    conversation.items[offset] = .toolCall(call)
                }
            }
            lastError = chatError
            await persist()
            return
        }
        if pendingApprovals.isEmpty {
            await resumeIfNeeded()
        }
    }

    // MARK: - Generation loop

    private func generate(resumingTools: Bool) async {
        guard !isGenerating else { return }
        await abandonDetachedRun()
        await runGeneration { await self.runLoop(resumingTools: resumingTools, resume: nil) }
    }

    private func runGeneration(_ body: @escaping @MainActor () async -> Void) async {
        isGenerating = true
        lastError = nil
        detachRequested = false
        let task = Task { await body() }
        generationTask = task
        await task.value
        if generationTask == task { generationTask = nil }
        detachRequested = false
        isGenerating = false
        await persist()
    }

    /// Where a resumed background run picks up.
    private struct ResumePoint {
        let runID: String
        let afterSequence: Int?
        let transport: any ResumableChatTransport
    }

    private enum ResponseOutcome {
        case completed(toolCalls: [ToolCallItem])
        /// Stopped by the person.
        case cancelled
        /// This device stopped listening; the background run continues on the server.
        case detached
        /// The connection dropped during a background run, which may still be running.
        case disconnected(ChatError)
        /// The server no longer has the background run being resumed.
        case runExpired(runID: String)
        case failed(ChatError)
    }

    private func runLoop(resumingTools: Bool, resume: ResumePoint?) async {
        var iterations = 0
        if resumingTools {
            await executeReadyToolCalls()
            iterations = 1
        }
        var resumePoint = resume
        while !Task.isCancelled {
            let outcome = await streamResponse(resuming: resumePoint)
            resumePoint = nil
            switch outcome {
            case .cancelled:
                closeUnansweredToolCalls(stopped: true)
                return
            case .detached:
                return
            case .disconnected(let error):
                log.error("Background run stream dropped: \(error.diagnosticMessage)")
                lastError = error
                return
            case .runExpired(let runID):
                await recoverExpiredRun(runID)
                return
            case .failed(let error):
                log.error("Response failed: \(error.diagnosticMessage)")
                lastError = error
                closeUnansweredToolCalls(stopped: true)
                return
            case .completed(let calls):
                // Calls the server already answered never run here.
                let answered = Set(conversation.items.compactMap { $0.toolResult?.callID })
                let clientCalls = calls.filter { $0.origin == .client && !answered.contains($0.callID) }
                guard !clientCalls.isEmpty else { return }
                iterations += 1
                guard iterations <= max(configuration.maxToolIterations, 1) else {
                    log.error("Stopped after \(configuration.maxToolIterations) tool rounds")
                    closeUnansweredToolCalls(stopped: true)
                    return
                }
                applyApprovalPolicies(to: clientCalls)
                guard pendingApprovals.isEmpty else { return }
                await executeReadyToolCalls()
                if Task.isCancelled {
                    closeUnansweredToolCalls(stopped: true)
                    return
                }
            }
        }
        closeUnansweredToolCalls(stopped: true)
    }

    private func streamResponse(resuming resume: ResumePoint?) async -> ResponseOutcome {
        let stream: AsyncThrowingStream<ChatStreamEvent, any Error>
        var accumulator: ResponseAccumulator
        if let resume {
            // Items the run produced before this device stopped listening are continued, not repeated.
            accumulator = ResponseAccumulator(startIndex: interruptedRunStartIndex(), model: configuration.model)
            accumulator.responseID = resume.runID
            stream = resume.transport.resume(runID: resume.runID, afterSequence: resume.afterSequence)
        } else {
            var request = buildRequest()
            request.background = tracksBackgroundRuns
            accumulator = ResponseAccumulator(startIndex: conversation.items.count, model: configuration.model)
            stream = transport.send(request)
        }
        var outcome: ResponseOutcome
        do {
            for try await event in stream {
                let runID = conversation.activeRunID
                apply(event, to: &accumulator)
                // Save a new run ID right away, so quitting the app mid-response can still re-attach.
                if conversation.activeRunID != runID {
                    await persist()
                }
            }
            outcome = Task.isCancelled ? interruption() : .completed(toolCalls: [])
        } catch {
            let chatError = ChatError.wrap(error)
            if chatError.kind == .cancelled || Task.isCancelled {
                outcome = interruption()
            } else if let resume, chatError.kind == .notFound {
                outcome = .runExpired(runID: resume.runID)
            } else if conversation.activeRunID != nil, resumable != nil, [.offline, .network, .timeout].contains(chatError.kind) {
                outcome = .disconnected(chatError)
            } else {
                outcome = .failed(chatError)
            }
        }
        switch outcome {
        case .detached, .disconnected, .runExpired:
            // The run may still be going; leave its items open so resuming continues them.
            return outcome
        case .completed:
            finalizeResponse(accumulator, outcome: outcome)
            let start = min(accumulator.startIndex, conversation.items.count)
            outcome = .completed(toolCalls: conversation.items[start...].compactMap(\.toolCall))
            if let responseID = accumulator.responseID {
                conversation.previousResponseID = responseID
                statefulCursor = conversation.items.count
            } else {
                statefulCursor = nil
                conversation.previousResponseID = nil
            }
            if !hasPendingServerApprovals {
                clearActiveRun()
            }
        case .cancelled, .failed:
            finalizeResponse(accumulator, outcome: outcome)
            clearActiveRun()
        }
        conversation.updatedAt = Date()
        return outcome
    }

    /// Why the local stream stopped early: a detach keeps the background run, anything else stops it.
    private func interruption() -> ResponseOutcome {
        detachRequested && conversation.activeRunID != nil ? .detached : .cancelled
    }

    private struct ResponseAccumulator {
        let startIndex: Int
        var model: String
        var responseID: String?
        var usage: TokenUsage?
        var finishReason: FinishReason?
    }

    private func apply(_ event: ChatStreamEvent, to accumulator: inout ResponseAccumulator) {
        switch event {
        case .responseStarted(let responseID, let model):
            if let responseID { accumulator.responseID = responseID }
            if let model { accumulator.model = model }
            if tracksBackgroundRuns, let responseID, conversation.activeRunID != responseID {
                conversation.activeRunID = responseID
                conversation.lastEventSequence = nil
            }

        case .sequence(let sequence):
            if conversation.activeRunID != nil {
                conversation.lastEventSequence = max(conversation.lastEventSequence ?? sequence, sequence)
            }

        case .textDelta(let itemID, let delta):
            updateMessage(itemID, model: accumulator.model) { $0.appendText(delta) }

        case .reasoningSummaryDelta(let itemID, let delta):
            updateReasoning(itemID) { reasoning in
                if reasoning.summary.isEmpty {
                    reasoning.summary = [delta]
                } else {
                    reasoning.summary[reasoning.summary.count - 1] += delta
                }
            }

        case .reasoningTextDelta(let itemID, let delta):
            updateReasoning(itemID) { $0.content += delta }

        case .reasoningCompleted(let final):
            updateReasoning(final.id) { reasoning in
                if !final.summary.isEmpty { reasoning.summary = final.summary }
                if !final.content.isEmpty { reasoning.content = final.content }
                if final.encryptedContent != nil { reasoning.encryptedContent = final.encryptedContent }
                if final.providerItem != nil { reasoning.providerItem = final.providerItem }
                reasoning.status = .completed
                reasoning.completedAt = reasoning.completedAt ?? final.completedAt ?? Date()
            }

        case .toolCallStarted(let itemID, let callID, let name):
            if index(ofItem: itemID) == nil {
                conversation.items.append(.toolCall(ToolCallItem(id: itemID, callID: callID, name: name, argumentsJSON: "", status: .inProgress)))
            }

        case .toolCallArgumentsDelta(let itemID, let delta):
            if let index = index(ofItem: itemID), case .toolCall(var call) = conversation.items[index] {
                call.argumentsJSON += delta
                conversation.items[index] = .toolCall(call)
            }

        case .toolCallCompleted(var call):
            let existingIndex = index(ofItem: call.id)
            if call.origin == .client {
                call.status = .completed
                // Client calls get their approval from local policy once the response completes.
                call.approval = .notRequired
                if let capability = capabilities.capability(forTool: call.name) {
                    call.capabilityID = capability.id
                    call.approvalSummary = capability.approvalSummary(toolName: call.name, argumentsJSON: call.argumentsJSON)
                    call.displayTitle = capability.toolTitle(toolName: call.name)
                }
            } else {
                // Server calls keep their status and any pending approval the server asked for,
                // unless this device already answered it.
                if call.status == .inProgress { call.status = .completed }
                if let existingIndex, case .toolCall(let existing) = conversation.items[existingIndex],
                   call.approval == .pending, existing.approval != .pending, existing.approval != .notRequired {
                    call.approval = existing.approval
                }
            }
            if let existingIndex {
                conversation.items[existingIndex] = .toolCall(call)
            } else {
                conversation.items.append(.toolCall(call))
            }

        case .toolResult(let result):
            if let index = index(ofItem: result.id) {
                conversation.items[index] = .toolResult(result)
            } else if let index = conversation.items.lastIndex(where: { $0.toolResult?.callID == result.callID }) {
                conversation.items[index] = .toolResult(result)
            } else {
                conversation.items.append(.toolResult(result))
            }

        case .citation(let itemID, let citation):
            updateMessage(itemID, model: accumulator.model) { $0.parts.append(.citation(citation)) }

        case .artifact(let artifact):
            conversation.items.append(.artifact(artifact))

        case .usage(let usage):
            accumulator.usage = (accumulator.usage ?? TokenUsage()) + usage

        case .completed(let responseID, let finishReason):
            if let responseID { accumulator.responseID = responseID }
            accumulator.finishReason = finishReason
        }
    }

    private func updateMessage(_ itemID: String, model: String, _ update: (inout MessageItem) -> Void) {
        if let index = index(ofItem: itemID), case .message(var message) = conversation.items[index] {
            update(&message)
            conversation.items[index] = .message(message)
        } else {
            var message = MessageItem(id: itemID, role: .assistant, parts: [], status: .inProgress, modelID: model)
            update(&message)
            conversation.items.append(.message(message))
        }
    }

    private func updateReasoning(_ itemID: String, _ update: (inout ReasoningItem) -> Void) {
        if let index = index(ofItem: itemID), case .reasoning(var reasoning) = conversation.items[index] {
            update(&reasoning)
            conversation.items[index] = .reasoning(reasoning)
        } else {
            var reasoning = ReasoningItem(id: itemID, status: .inProgress)
            update(&reasoning)
            conversation.items.append(.reasoning(reasoning))
        }
    }

    /// Settles statuses for this response's items and drops ones with nothing worth keeping.
    private func finalizeResponse(_ accumulator: ResponseAccumulator, outcome: ResponseOutcome) {
        let start = min(accumulator.startIndex, conversation.items.count)
        let interrupted: Bool
        switch outcome {
        case .completed: interrupted = false
        case .cancelled, .failed, .detached, .disconnected, .runExpired: interrupted = true
        }
        var kept: [ChatItem] = []
        var lastMessageOffset: Int?
        for item in conversation.items[start...] {
            switch item {
            case .message(var message):
                if message.status == .inProgress {
                    message.status = interrupted ? .incomplete : .completed
                }
                guard !message.parts.isEmpty, !(message.text.isEmpty && message.attachments.isEmpty && message.citations.isEmpty) else { continue }
                if !interrupted { message.finishReason = accumulator.finishReason }
                kept.append(.message(message))
                lastMessageOffset = kept.count - 1
            case .reasoning(var reasoning):
                if reasoning.status == .inProgress {
                    reasoning.status = interrupted ? .incomplete : .completed
                    reasoning.completedAt = reasoning.completedAt ?? Date()
                }
                // Empty reasoning is dropped unless it carries encrypted content to round-trip.
                guard reasoning.hasVisibleContent || reasoning.encryptedContent != nil || reasoning.providerItem != nil else { continue }
                kept.append(.reasoning(reasoning))
            case .toolCall(let call):
                // A call whose arguments never finished can't be answered; drop it.
                guard call.status != .inProgress else { continue }
                kept.append(item)
            default:
                kept.append(item)
            }
        }
        if let offset = lastMessageOffset, let usage = accumulator.usage, case .message(var message) = kept[offset] {
            message.usage = usage
            kept[offset] = .message(message)
        }
        conversation.items.replaceSubrange(start..., with: kept)
    }

    private func applyApprovalPolicies(to calls: [ToolCallItem]) {
        for call in calls {
            guard let index = index(ofItem: call.id), case .toolCall(var item) = conversation.items[index] else { continue }
            if alwaysAllowedTools.contains(item.name) {
                item.approval = .allowedAlways
            } else {
                switch capabilities.policy(forTool: item.name) {
                case .alwaysAllow: item.approval = .notRequired
                case .ask: item.approval = .pending
                case .never: item.approval = .blocked
                }
            }
            conversation.items[index] = .toolCall(item)
        }
    }

    /// Runs or refuses every settled client tool call that has no result yet.
    private func executeReadyToolCalls() async {
        let answered = Set(conversation.items.compactMap { $0.toolResult?.callID })
        let calls = conversation.items.compactMap(\.toolCall).filter {
            $0.origin == .client && $0.approval != .pending && !answered.contains($0.callID)
        }
        for call in calls {
            if Task.isCancelled { return }
            let result: ToolResultItem
            switch call.approval {
            case .declined:
                result = ToolResultItem(callID: call.callID, name: call.name, output: ToolRefusal.declined(toolName: call.name), isError: true)
            case .blocked:
                result = ToolResultItem(callID: call.callID, name: call.name, output: ToolRefusal.blocked(toolName: call.name), isError: true)
            default:
                result = await execute(call)
            }
            conversation.items.append(.toolResult(result))
        }
    }

    private func execute(_ call: ToolCallItem) async -> ToolResultItem {
        guard let capability = capabilities.capability(forTool: call.name) else {
            return ToolResultItem(callID: call.callID, name: call.name, output: ToolRefusal.unknown(toolName: call.name), isError: true)
        }
        let context = CapabilityContext(conversationID: conversation.id, isIncognito: conversation.isIncognito)
        do {
            let outcome = try await capability.execute(toolName: call.name, argumentsJSON: call.argumentsJSON, context: context)
            for artifact in outcome.artifacts {
                conversation.items.append(.artifact(artifact))
            }
            return ToolResultItem(callID: call.callID, name: call.name, output: outcome.output, isError: outcome.isError, artifactIDs: outcome.artifacts.map(\.id))
        } catch {
            log.error("Tool \(call.name) failed: \(ChatError.wrap(error).diagnosticMessage)")
            return ToolResultItem(callID: call.callID, name: call.name, output: ToolRefusal.failed(toolName: call.name), isError: true)
        }
    }

    /// Gives every client call without a result a refusal, so history stays valid for the next request.
    private func closeUnansweredToolCalls(stopped: Bool) {
        let answered = Set(conversation.items.compactMap { $0.toolResult?.callID })
        for (offset, item) in conversation.items.enumerated() {
            guard case .toolCall(var call) = item, call.origin == .client, !answered.contains(call.callID) else { continue }
            let output: String
            if call.approval == .pending {
                call.approval = .declined
                conversation.items[offset] = .toolCall(call)
                output = ToolRefusal.declined(toolName: call.name)
            } else {
                output = stopped ? ToolRefusal.stopped(toolName: call.name) : ToolRefusal.declined(toolName: call.name)
            }
            conversation.items.append(.toolResult(ToolResultItem(callID: call.callID, name: call.name, output: output, isError: true)))
        }
    }

    private func buildRequest() -> ChatRequest {
        var items = conversation.items
        var previousResponseID: String?
        if configuration.historyMode == .statefulPreviousResponseID,
           let cursor = statefulCursor, let responseID = conversation.previousResponseID, cursor <= items.count {
            items = Array(items[cursor...])
            previousResponseID = responseID
        }
        return ChatRequest(
            model: configuration.model,
            items: items,
            instructions: configuration.combinedInstructions,
            tools: capabilities.enabledTools,
            reasoningEffort: configuration.reasoningEffort,
            historyMode: configuration.historyMode,
            previousResponseID: previousResponseID
        )
    }

    // MARK: - Helpers

    private func index(ofItem id: String) -> Int? {
        conversation.items.lastIndex { $0.id == id }
    }

    /// Index after the latest request's inputs: the last user message or client tool result.
    private func runStartIndex() -> Int {
        let clientCallIDs = Set(conversation.items.compactMap { item -> String? in
            guard let call = item.toolCall, call.origin == .client else { return nil }
            return call.callID
        })
        let lastInput = conversation.items.lastIndex { item in
            if item.message?.role == .user { return true }
            if let result = item.toolResult { return clientCallIDs.contains(result.callID) }
            return false
        }
        return lastInput.map { $0 + 1 } ?? 0
    }

    /// Start of the items an interrupted run left open, including any still marked in progress.
    private func interruptedRunStartIndex() -> Int {
        let firstOpen = conversation.items.firstIndex { item in
            switch item {
            case .message(let message): return message.status == .inProgress
            case .reasoning(let reasoning): return reasoning.status == .inProgress
            case .toolCall(let call): return call.status == .inProgress
            case .toolResult, .artifact: return false
            }
        }
        return min(runStartIndex(), firstOpen ?? Int.max)
    }

    private func truncate(after index: Int) {
        let next = index + 1
        if next < conversation.items.count {
            conversation.items.removeSubrange(next...)
        }
        // History changed, so a stored response ID no longer matches it.
        statefulCursor = nil
        conversation.previousResponseID = nil
    }

    private func persist() async {
        conversation.updatedAt = max(conversation.updatedAt, conversation.createdAt)
        notifyChange()
        guard !conversation.isIncognito, let store else { return }
        do {
            try await store.save(conversation)
        } catch {
            let chatError = ChatError.wrap(error)
            log.error("Saving conversation failed: \(chatError.diagnosticMessage)")
            lastError = ChatError(.storageFailed, diagnostic: chatError.diagnosticMessage)
        }
    }

    private func notifyChange() {
        onConversationChange?(conversation)
    }

    /// Lets the workspace change titles, pins, and projects without racing the session's own saves.
    func updateConversationMetadata(_ update: (inout ChatConversation) -> Void) {
        let items = conversation.items
        update(&conversation)
        conversation.items = items
    }

    func setProjectInstructions(_ instructions: String?) {
        configuration.projectInstructions = instructions
    }

    // MARK: - Search and outline

    /// Case- and diacritic-insensitive search over message text.
    public func search(_ query: String) -> [SessionSearchMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var matches: [SessionSearchMatch] = []
        for message in conversation.messages where message.role == .user || message.role == .assistant {
            let text = message.text
            var count = 0
            var firstRange: Range<String.Index>?
            var searchStart = text.startIndex
            while searchStart < text.endIndex, let range = text.range(of: needle, options: options, range: searchStart..<text.endIndex) {
                count += 1
                if firstRange == nil { firstRange = range }
                searchStart = range.upperBound
            }
            guard let firstRange else { continue }
            matches.append(SessionSearchMatch(itemID: message.id, role: message.role, snippet: Self.snippet(text, around: firstRange), matchCount: count))
        }
        return matches
    }

    static func snippet(_ text: String, around range: Range<String.Index>, context: Int = 40) -> String {
        let start = text.index(range.lowerBound, offsetBy: -context, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: context, limitedBy: text.endIndex) ?? text.endIndex
        var snippet = text[start..<end]
            .split(whereSeparator: { $0.isNewline })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        if start > text.startIndex { snippet = "…" + snippet }
        if end < text.endIndex { snippet += "…" }
        return snippet
    }

    /// One entry per user prompt plus the headings inside assistant responses.
    public var outline: [OutlineEntry] {
        var entries: [OutlineEntry] = []
        for message in conversation.messages {
            switch message.role {
            case .user:
                let title = ChatConversation.suggestedTitle(from: message.text, maxLength: 60)
                entries.append(OutlineEntry(id: message.id, itemID: message.id, title: title, kind: .turn))
            case .assistant:
                var headingIndex = 0
                for block in blockParser.parse(message.text) {
                    guard case .heading(let level, let text) = block else { continue }
                    let title = MarkdownInlineParser.plainText(MarkdownInlineParser().parse(text))
                    entries.append(OutlineEntry(id: "\(message.id)#\(headingIndex)", itemID: message.id, title: title, kind: .heading(level: level)))
                    headingIndex += 1
                }
            case .system, .developer:
                continue
            }
        }
        return entries
    }
}
