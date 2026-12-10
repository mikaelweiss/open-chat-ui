import Foundation
import Testing
@testable import OpenChatUI

@Suite("ThreadLayout")
struct ThreadLayoutTests {
    private func user(_ id: String, _ text: String = "Hi") -> ChatItem {
        .message(MessageItem(id: id, role: .user, text: text))
    }

    private func assistant(_ id: String, _ text: String = "Hello", status: ItemStatus = .completed) -> ChatItem {
        .message(MessageItem(id: id, role: .assistant, parts: [.text(text)], status: status))
    }

    private func call(_ id: String, name: String = "search", approval: ToolApprovalState = .notRequired, capabilityID: String? = nil) -> ChatItem {
        .toolCall(ToolCallItem(id: id, callID: "call_" + id, name: name, argumentsJSON: "{}", approval: approval, capabilityID: capabilityID))
    }

    private func result(for callID: String, isError: Bool = false) -> ChatItem {
        .toolResult(ToolResultItem(id: "result_" + callID, callID: "call_" + callID, name: "search", output: "{}", isError: isError))
    }

    @Test("Reasoning and consecutive tool calls collapse into one activity row with their results")
    func groupsActivity() {
        let rows = ThreadLayout.rows(
            items: [
                user("u1"), .reasoning(ReasoningItem(id: "r1", summary: ["Looking it up."])),
                call("a"), result(for: "a"), call("b"), result(for: "b", isError: true), assistant("m1")
            ],
            isGenerating: false
        )
        #expect(rows.map(\.id) == ["u1", "r1", "m1"])
        guard case .activity(_, let entries) = rows[1] else {
            Issue.record("Expected an activity row")
            return
        }
        #expect(entries.map(\.id) == ["r1", "a", "b"])
        let steps = entries.compactMap { entry -> ToolStep? in
            if case .tool(let step) = entry { return step }
            return nil
        }
        #expect(steps.map(\.failed) == [false, true])
        #expect(!ActivityFormatter.isRunning(entries))
    }

    @Test("A visible output splits activity into separate rows")
    func outputSplitsActivity() {
        let rows = ThreadLayout.rows(
            items: [user("u1"), call("a"), result(for: "a"), assistant("m1"), call("b"), result(for: "b"), assistant("m2")],
            isGenerating: false
        )
        #expect(rows.map(\.id) == ["u1", "a", "m1", "b", "m2"])
    }

    @Test("Pending calls wait as running steps and declined or blocked calls become declined rows")
    func approvalAndDeclinedRows() {
        let rows = ThreadLayout.rows(
            items: [user("u1"), call("a", approval: .declined), result(for: "a", isError: true), call("b", approval: .blocked), call("c", approval: .pending)],
            isGenerating: false
        )
        #expect(rows.map(\.id) == ["u1", "declined-a", "declined-b", "c"])
        guard case .activity(_, let entries) = rows[3], case .tool(let step) = entries.first else {
            Issue.record("Expected the pending call as a running step")
            return
        }
        #expect(step.isRunning)
    }

    @Test("Empty completed reasoning is hidden; empty in-progress reasoning is shown")
    func reasoningVisibility() {
        let hidden = ThreadLayout.rows(items: [user("u1"), .reasoning(ReasoningItem(id: "r1", status: .completed))], isGenerating: false)
        #expect(hidden.map(\.id) == ["u1"])

        let streaming = ThreadLayout.rows(items: [user("u1"), .reasoning(ReasoningItem(id: "r1", status: .inProgress))], isGenerating: true)
        #expect(streaming.map(\.id) == ["u1", "r1"])
    }

    @Test("Only the last completed reply of each turn gets the action bar, never while the final turn streams")
    func actionBarPlacement() {
        let items = [user("u1"), assistant("m1"), assistant("m2"), user("u2"), assistant("m3", status: .inProgress)]
        let rows = ThreadLayout.rows(items: items, isGenerating: true)
        let actions = rows.compactMap { row -> String? in
            if case .assistantMessage(let message, true, _) = row { return message.id }
            return nil
        }
        #expect(actions == ["m2"])

        let settled = ThreadLayout.rows(items: [user("u1"), assistant("m1")], isGenerating: false)
        guard case .assistantMessage(_, let showsActions, let isFirst) = settled.last else {
            Issue.record("Expected an assistant row")
            return
        }
        #expect(showsActions)
        #expect(isFirst)
    }

    @Test("A pending indicator appears only while waiting for visible output")
    func pendingIndicator() {
        let waiting = ThreadLayout.rows(items: [user("u1")], isGenerating: true)
        #expect(waiting.last == .pendingReply)

        let streaming = ThreadLayout.rows(items: [user("u1"), assistant("m1", status: .inProgress)], isGenerating: true)
        #expect(streaming.last?.id == "m1")

        let approval = ThreadLayout.rows(items: [user("u1"), call("a", approval: .pending)], isGenerating: true)
        #expect(approval.last?.id == "a")

        let thought = ThreadLayout.rows(items: [user("u1"), .reasoning(ReasoningItem(id: "r1", summary: ["Done thinking."]))], isGenerating: true)
        #expect(thought.last?.id == "r1")

        let idle = ThreadLayout.rows(items: [user("u1")], isGenerating: false)
        #expect(idle.last?.id == "u1")
    }

    @Test("Tool results render on their own only when a renderer exists and the call succeeded")
    func toolResultRows() {
        let items = [user("u1"), call("a", capabilityID: "cards.weather"), result(for: "a"), call("b", capabilityID: "cards.weather"), result(for: "b", isError: true)]
        let rows = ThreadLayout.rows(items: items, isGenerating: false) { $0 == "cards.weather" }
        #expect(rows.map(\.id) == ["u1", "a", "result_a", "b"])

        let unrendered = ThreadLayout.rows(items: items, isGenerating: false)
        #expect(unrendered.map(\.id) == ["u1", "a"])
    }

    @Test("Whitespace-only assistant messages and system messages produce no rows")
    func skipsEmptyAndSystem() {
        let rows = ThreadLayout.rows(
            items: [.message(MessageItem(id: "s", role: .system, text: "Be brief.")), user("u1"), assistant("m1", "  \n ")],
            isGenerating: false
        )
        #expect(rows.map(\.id) == ["u1"])
    }

    @Test("The latest user message is the one a sent turn scrolls to the top")
    func latestUserMessage() {
        let rows = ThreadLayout.rows(items: [user("u1"), assistant("m1"), user("u2"), call("a")], isGenerating: true)
        #expect(ThreadLayout.latestUserMessageID(in: rows) == "u2")
        #expect(ThreadLayout.latestUserMessageID(in: []) == nil)
    }

    @Test("Trailing space fills the viewport under a short turn and vanishes once the turn is taller", arguments: [
        (800.0, nil as Double?, 800.0),
        (800.0, 300.0, 500.0),
        (800.0, 800.0, 0.0),
        (800.0, 1_200.0, 0.0)
    ])
    func trailingSpace(viewport: Double, turnHeight: Double?, expected: Double) {
        #expect(ThreadLayout.trailingSpace(viewportHeight: viewport, latestTurnHeight: turnHeight) == expected)
    }
}

@Suite("ToolStepFormatter")
struct ToolStepFormatterTests {
    @Test("Tool names in any common case become plain sentences", arguments: [
        ("create_reminder", "Create reminder"),
        ("createReminder", "Create reminder"),
        ("create-reminder", "Create reminder"),
        ("weather.lookup", "Weather lookup"),
        ("", "Tool"),
        ("___", "Tool")
    ])
    func humanize(input: String, expected: String) {
        #expect(ToolStepFormatter.humanize(input) == expected)
    }

    @Test("Finished activity names its only tool, counts several, and falls back to the first thought")
    func finishedActivityTitle() {
        let done = ToolResultItem(id: "r", callID: "1", name: "x", output: "{}")
        let one = ActivityEntry.tool(ToolStep(call: ToolCallItem(callID: "1", name: "delete_reminders", argumentsJSON: "{}"), result: done))
        let two = ActivityEntry.tool(ToolStep(call: ToolCallItem(callID: "2", name: "search", argumentsJSON: "{}"), result: done))
        let thought = ActivityEntry.thought(ReasoningItem(id: "t", summary: ["**Planning** the demos. Then checking.", "- Second line."]))
        #expect(ActivityFormatter.title(for: [thought, one]) == "Delete reminders")
        #expect(ActivityFormatter.title(for: [one, two, two, two]) == "4 steps")
        #expect(ActivityFormatter.title(for: [thought]) == "Planning the demos.")
        guard case .thought(let reasoning) = thought else { return }
        #expect(ActivityFormatter.thoughtLines(reasoning) == ["**Planning** the demos. Then checking.", "Second line."])
    }

    @Test("Running activity shows the newest thought or the running tool")
    func runningActivityTitle() {
        let thinking = ActivityEntry.thought(ReasoningItem(id: "t", summary: ["First idea.", "Choosing which demos to send."], status: .inProgress))
        let empty = ActivityEntry.thought(ReasoningItem(id: "e", status: .inProgress))
        let running = ActivityEntry.tool(ToolStep(call: ToolCallItem(callID: "1", name: "swc_read_passage", argumentsJSON: "{}", displayTitle: "Read Scripture Passage")))
        #expect(ActivityFormatter.title(for: [thinking]) == "Choosing which demos to send.")
        #expect(ActivityFormatter.title(for: [empty]) == "Thinking...")
        #expect(ActivityFormatter.title(for: [thinking, running]) == "Read Scripture Passage")
    }

    @Test("Tool titles prefer the capability's readable name")
    func toolTitle() {
        #expect(ToolStepFormatter.toolTitle(for: ToolCallItem(callID: "1", name: "swc_read_passage", argumentsJSON: "{}")) == "Swc read passage")
        #expect(ToolStepFormatter.toolTitle(for: ToolCallItem(callID: "1", name: "swc_read_passage", argumentsJSON: "{}", displayTitle: "Read Scripture Passage")) == "Read Scripture Passage")
    }

    @Test("Declined rows prefer the approval summary and explain blocked tools")
    func declined() {
        var call = ToolCallItem(callID: "1", name: "share_location", argumentsJSON: "{}", approval: .declined, approvalSummary: "Share your location with Jordan")
        #expect(ToolStepFormatter.declinedTitle(for: call) == "Didn't run: Share your location with Jordan")
        #expect(ToolStepFormatter.declinedDetail(for: call) == "This request was declined")
        call.approval = .blocked
        call.approvalSummary = "  "
        #expect(ToolStepFormatter.declinedTitle(for: call) == "Didn't run: Share location")
        #expect(ToolStepFormatter.declinedDetail(for: call) == "This tool is turned off")
    }

    @Test("Approval targets name what the call acts on, falling back to the tool name", arguments: [
        (#"{"title":"Call the dentist"}"#, "Call the dentist"),
        (#"{"query":"coffee","name":"  Blue Bottle "}"#, "Blue Bottle"),
        (#"{"recipient":"Jordan","precise":true}"#, "Jordan"),
        (#"{"title":"   ","id":"r1"}"#, "Delete reminder"),
        (#"{"title":42}"#, "Delete reminder"),
        ("not json", "Delete reminder")
    ])
    func targetSummary(argumentsJSON: String, expected: String) {
        let call = ToolCallItem(callID: "1", name: "delete_reminder", argumentsJSON: argumentsJSON)
        #expect(ToolStepFormatter.targetSummary(for: call) == expected)
    }

}
