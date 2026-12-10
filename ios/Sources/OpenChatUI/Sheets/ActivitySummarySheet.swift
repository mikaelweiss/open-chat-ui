import SwiftUI

/// "Summary": the timeline behind one activity row. Thoughts are bullets, tool calls show their
/// icon, title, and target, and expand to their input and output. It follows the live session, so it
/// keeps updating while the work runs.
struct ActivitySummarySheet: View {
    let session: ChatSession
    let rowID: String
    let configuration: OpenChatConfiguration

    @Environment(\.chatTheme) private var theme
    @State private var expandedStepIDs: Set<String> = []

    private enum TimelineItem: Identifiable {
        case thought(id: String, text: String)
        case tool(ToolStep)
        case thinking

        var id: String {
            switch self {
            case .thought(let id, _): return id
            case .tool(let step): return step.id
            case .thinking: return "thinking"
            }
        }
    }

    private var entries: [ActivityEntry] {
        let registry = configuration.registry
        let rows = ThreadLayout.rows(
            items: session.conversation.items,
            isGenerating: session.isGenerating,
            rendersToolResult: { registry.hasToolResultRenderer(for: $0) }
        )
        for case .activity(let id, let entries) in rows where id == rowID {
            return entries
        }
        return []
    }

    private var timeline: [TimelineItem] {
        let entries = self.entries
        var items: [TimelineItem] = []
        for entry in entries {
            switch entry {
            case .thought(let reasoning):
                for (index, line) in ActivityFormatter.thoughtLines(reasoning).enumerated() {
                    items.append(.thought(id: "\(reasoning.id)-\(index)", text: line))
                }
            case .tool(let step):
                items.append(.tool(step))
            }
        }
        if ActivityFormatter.isRunning(entries), !(entries.last.map(isRunningTool) ?? false) {
            items.append(.thinking)
        }
        return items
    }

    private func isRunningTool(_ entry: ActivityEntry) -> Bool {
        if case .tool(let step) = entry { return step.isRunning }
        return false
    }

    var body: some View {
        OpenChatSheet(title: "Summary", layout: .plain) {
            let items = timeline
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    timelineRow(item, isFirst: index == 0, isLast: index == items.count - 1)
                }
            }
            .animation(.snappy, value: items.map(\.id))
        }
    }

    private func timelineRow(_ item: TimelineItem, isFirst: Bool, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 4) {
                connector.frame(height: 8).opacity(isFirst ? 0 : 1)
                marker(for: item)
                    .frame(width: 22, height: 22)
                connector.frame(maxHeight: .infinity).opacity(isLast ? 0 : 1)
            }
            .frame(width: 22)

            content(for: item)
                .padding(.top, 9)
                .padding(.bottom, isLast ? 0 : 18)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var connector: some View {
        Rectangle()
            .fill(theme.separatorColor)
            .frame(width: 1)
    }

    @ViewBuilder
    private func marker(for item: TimelineItem) -> some View {
        switch item {
        case .thought, .thinking:
            Circle()
                .fill(theme.secondaryTextColor)
                .frame(width: 5, height: 5)
        case .tool(let step):
            if step.isRunning {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: step.failed ? "exclamationmark.circle" : systemImage(for: step.call))
                    .font(.system(size: 15))
                    .foregroundStyle(step.failed ? theme.destructiveColor : theme.secondaryTextColor)
            }
        }
    }

    @ViewBuilder
    private func content(for item: TimelineItem) -> some View {
        switch item {
        case .thought(_, let text):
            MarkdownInlineRenderer(theme: theme, math: nil, highlight: nil, fontSize: theme.typography.bodySize, color: theme.primaryTextColor)
                .text(text)
                .fixedSize(horizontal: false, vertical: true)
        case .thinking:
            Text("Thinking...")
                .font(theme.bodyFont)
                .foregroundStyle(theme.secondaryTextColor)
        case .tool(let step):
            toolContent(step)
        }
    }

    private func toolContent(_ step: ToolStep) -> some View {
        let isExpanded = expandedStepIDs.contains(step.id)
        let input = inputText(for: step.call)
        let output = step.result.map(outputText)
        let canExpand = input != nil || output != nil
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                guard canExpand else { return }
                withAnimation(.snappy) {
                    if isExpanded { expandedStepIDs.remove(step.id) } else { expandedStepIDs.insert(step.id) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ToolStepFormatter.toolTitle(for: step.call))
                            .font(theme.bodyFont)
                            .foregroundStyle(theme.primaryTextColor)
                        if let target = ToolStepFormatter.target(of: step.call) {
                            Text(target)
                                .font(theme.bodyFont)
                                .foregroundStyle(theme.secondaryTextColor)
                                .lineLimit(2)
                        }
                        if step.failed {
                            Text("This step didn't finish.")
                                .font(theme.captionFont)
                                .foregroundStyle(theme.mutedTextColor)
                        }
                    }
                    Spacer(minLength: 8)
                    if canExpand {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.mutedTextColor)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(canExpand ? (isExpanded ? "Hides details" : "Shows details") : "")

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    if let input { detailBox("Input", text: input) }
                    if let output { detailBox("Output", text: output) }
                }
                .padding(.top, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func detailBox(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
            Text(text)
                .font(theme.captionFont)
                .foregroundStyle(theme.primaryTextColor)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func systemImage(for call: ToolCallItem) -> String {
        configuration.capabilities.first { $0.id == call.capabilityID }?.systemImage ?? "wrench.and.screwdriver"
    }

    private func inputText(for call: ToolCallItem) -> String? {
        guard case .object(let object)? = call.arguments, !object.isEmpty else { return nil }
        return object.keys.sorted().map { key in
            "\(ToolStepFormatter.humanize(key)): \(ToolApprovalCardView.displayValue(object[key] ?? .null))"
        }
        .joined(separator: "\n")
    }

    /// Readable output, capped so a large payload can't stall the sheet.
    private func outputText(_ result: ToolResultItem) -> String {
        let readable: String
        if let value = JSONValue.parse(result.output) {
            switch value {
            case .object(let object):
                readable = object.keys.sorted().map { "\(ToolStepFormatter.humanize($0)): \(ToolApprovalCardView.displayValue(object[$0] ?? .null))" }.joined(separator: "\n")
            case .array(let values):
                readable = values.map(ToolApprovalCardView.displayValue).joined(separator: "\n")
            default:
                readable = ToolApprovalCardView.displayValue(value)
            }
        } else {
            readable = result.output
        }
        let limit = 2_000
        return readable.count > limit ? String(readable.prefix(limit)) + "…" : readable
    }
}
