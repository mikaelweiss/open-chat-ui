import Foundation
import SwiftUI

/// Right-aligned user message: image thumbnails and file chips above a slate-blue pill.
struct UserMessageBubble: View {
    let message: MessageItem
    let highlight: String?

    @Environment(\.chatTheme) private var theme

    private var images: [ChatAttachment] {
        message.attachments.filter { $0.kind == .image }
    }

    private var files: [ChatAttachment] {
        message.attachments.filter { $0.kind != .image }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(images) { image in
                        AttachmentImage(data: image.data)
                            .frame(width: 92, height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
                            .accessibilityLabel(image.filename)
                    }
                }
            }
            ForEach(files) { file in
                AttachmentFileChip(attachment: file)
            }
            if !message.text.isEmpty {
                Text(attributedText)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineSpacing(theme.typography.bodyLineSpacing)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(theme.userBubbleColor, in: RoundedRectangle(cornerRadius: theme.radii.bubble, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .containerRelativeFrame(.horizontal, alignment: .trailing) { length, _ in
            length * 0.8
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var attributedText: AttributedString {
        var attributed = AttributedString(message.text)
        if let highlight, !highlight.isEmpty {
            MarkdownInlineRenderer.highlight(highlight, in: &attributed, color: theme.highlightColor)
        }
        return attributed
    }
}

struct AttachmentFileChip: View {
    let attachment: ChatAttachment

    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: attachment.kind == .audio ? "waveform" : "doc")
                .foregroundStyle(theme.secondaryTextColor)
            Text(attachment.filename)
                .font(theme.captionFont)
                .foregroundStyle(theme.primaryTextColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.radii.chip, style: .continuous)
                .strokeBorder(theme.hairlineColor, lineWidth: 1)
        )
    }
}

/// Collapsible reasoning summary. Streaming shows "Thinking..."; completed collapses to one muted line.
public struct ReasoningAccordionView: View {
    public let reasoning: ReasoningItem

    @Environment(\.chatTheme) private var theme
    @State private var isExpanded = false

    public init(reasoning: ReasoningItem) {
        self.reasoning = reasoning
    }

    private var isStreaming: Bool {
        reasoning.status == .inProgress
    }

    /// Summary paragraphs split into bullet steps.
    private var steps: [String] {
        let paragraphs = reasoning.summary.isEmpty ? [reasoning.content] : reasoning.summary
        return paragraphs
            .flatMap { $0.components(separatedBy: "\n") }
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "-*• ")) }
            .filter { !$0.isEmpty }
    }

    /// First line of the summary, used as the collapsed disclosure label.
    private var collapsedTitle: String {
        guard let first = steps.first else { return "Summary" }
        let headline = MarkdownInlineParser.plainText(MarkdownInlineParser().parse(first))
        if let end = headline.firstIndex(where: { $0 == "." || $0 == "\n" }) {
            return String(headline[...end])
        }
        return headline
    }

    public var body: some View {
        if isStreaming || isExpanded {
            expandedCard
        } else {
            Button {
                withAnimation(.snappy) { isExpanded = true }
            } label: {
                HStack(spacing: 4) {
                    Text(collapsedTitle)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(theme.captionFont)
                .foregroundStyle(theme.mutedTextColor)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show reasoning summary")
        }
    }

    private var expandedCard: some View {
        ChatCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    guard !isStreaming else { return }
                    withAnimation(.snappy) { isExpanded = false }
                } label: {
                    HStack {
                        Text("Summary")
                            .font(theme.captionFont.weight(.semibold))
                            .foregroundStyle(theme.secondaryTextColor)
                        Spacer()
                        if !isStreaming {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(theme.mutedTextColor)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isStreaming ? "Reasoning in progress" : "Hide reasoning summary")

                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        MarkdownInlineRenderer(theme: theme, math: nil, highlight: nil, fontSize: theme.typography.captionSize + 1, color: theme.secondaryTextColor)
                            .text(step)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(theme.captionFont)
                    .foregroundStyle(theme.secondaryTextColor)
                }

                if isStreaming {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Thinking...")
                    }
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                }
            }
        }
    }
}

/// Grouped disclosure for tool calls that ran: "Create reminder >" or "4 steps >".
public struct ToolStepGroupView: View {
    public let steps: [ToolStep]

    @Environment(\.chatTheme) private var theme
    @State private var isExpanded = false

    public init(steps: [ToolStep]) {
        self.steps = steps
    }

    private var isRunning: Bool {
        steps.contains(where: \.isRunning)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if isRunning {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(ToolStepFormatter.groupTitle(for: steps))
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(theme.captionFont)
                .foregroundStyle(theme.mutedTextColor)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Hide steps" : "Show steps")

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(steps) { step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: icon(for: step))
                                .foregroundStyle(step.failed ? theme.destructiveColor : theme.secondaryTextColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ToolStepFormatter.humanize(step.call.name))
                                    .foregroundStyle(theme.primaryTextColor)
                                if let summary = step.call.approvalSummary, !summary.isEmpty {
                                    Text(summary)
                                        .foregroundStyle(theme.mutedTextColor)
                                }
                                if step.failed {
                                    Text("This step didn't finish.")
                                        .foregroundStyle(theme.mutedTextColor)
                                }
                            }
                        }
                        .font(theme.captionFont)
                    }
                }
                .padding(.leading, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func icon(for step: ToolStep) -> String {
        if step.isRunning { return "circle.dotted" }
        return step.failed ? "exclamationmark.circle" : "checkmark.circle"
    }
}

/// Inline approval card: "<Brand> wants to <action>", target pill, details, and three decisions.
public struct ToolApprovalCardView: View {
    public let call: ToolCallItem
    public let systemImage: String
    public let onDecision: (ApprovalDecision) -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @State private var showsDetails = false

    public init(call: ToolCallItem, systemImage: String = "wrench.and.screwdriver", onDecision: @escaping (ApprovalDecision) -> Void) {
        self.call = call
        self.systemImage = systemImage
        self.onDecision = onDecision
    }

    private var actionPhrase: String {
        let title = ToolStepFormatter.title(for: call)
        return title.prefix(1).lowercased() + title.dropFirst()
    }

    private struct ArgumentRow: Identifiable {
        let key: String
        let value: String
        var id: String { key }
    }

    private var argumentRows: [ArgumentRow] {
        guard case .object(let object)? = call.arguments else { return [] }
        return object.keys.sorted().compactMap { key in
            guard let value = object[key] else { return nil }
            return ArgumentRow(key: ToolStepFormatter.humanize(key), value: Self.displayValue(value))
        }
    }

    static func displayValue(_ value: JSONValue) -> String {
        switch value {
        case .string(let text): return text
        case .bool(let flag): return flag ? "Yes" : "No"
        case .number(let number):
            return number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
        case .null: return "None"
        case .array(let values): return values.map(displayValue).joined(separator: ", ")
        case .object(let object): return object.keys.sorted().map { "\(ToolStepFormatter.humanize($0)): \(displayValue(object[$0] ?? .null))" }.joined(separator: ", ")
        }
    }

    public var body: some View {
        ChatCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.primaryTextColor)
                    .frame(width: 34, height: 34)
                    .background(theme.elevatedSurfaceColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)

                Text("\(brand.assistantName) wants to \(actionPhrase)")
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(theme.primaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)

                Text(ToolStepFormatter.targetSummary(for: call))
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(theme.canvasColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !argumentRows.isEmpty {
                    Button {
                        withAnimation(.snappy) { showsDetails.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(showsDetails ? "Hide details" : "Show details")
                            Image(systemName: showsDetails ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryTextColor)
                    }
                    .buttonStyle(.plain)

                    if showsDetails {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(argumentRows) { row in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.key)
                                        .foregroundStyle(theme.mutedTextColor)
                                    Spacer(minLength: 12)
                                    Text(row.value)
                                        .foregroundStyle(theme.primaryTextColor)
                                        .multilineTextAlignment(.trailing)
                                }
                                .font(theme.captionFont)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    outlineButton("Decline") { onDecision(.decline) }
                    outlineButton("Always allow") { onDecision(.allowAlways) }
                    Button {
                        onDecision(.allowOnce)
                    } label: {
                        Text("Allow once")
                            .font(theme.captionFont.weight(.semibold))
                            .foregroundStyle(theme.primaryActionForeground)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(theme.primaryActionFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func outlineButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .overlay(Capsule().strokeBorder(theme.separatorColor, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// "Didn't run: <title>" disclosure for declined or blocked tool calls.
struct DeclinedToolRow: View {
    let call: ToolCallItem

    @Environment(\.chatTheme) private var theme
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(ToolStepFormatter.declinedTitle(for: call))
                        .lineLimit(1)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(theme.captionFont)
                .foregroundStyle(theme.mutedTextColor)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                HStack(spacing: 6) {
                    Image(systemName: "nosign")
                    Text(ToolStepFormatter.declinedDetail(for: call))
                }
                .font(theme.captionFont)
                .foregroundStyle(theme.secondaryTextColor)
                .padding(.leading, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Copy, Read Aloud, Regenerate, and feedback buttons under a completed reply.
struct MessageActionBar: View {
    let message: MessageItem
    let options: MessageActionOptions
    let canRegenerate: Bool
    let voice: (any VoiceInteractionProvider)?
    let onCopy: () -> Void
    let onReadAloud: () -> Void
    let onRegenerate: () -> Void
    let onFeedback: (MessageFeedback?) -> Void

    @Environment(\.chatTheme) private var theme
    @State private var didCopy = false

    private var isSpeakingThis: Bool {
        voice?.speakingMessageID == message.id
    }

    var body: some View {
        HStack(spacing: 18) {
            if options.contains(.copy) {
                iconButton(didCopy ? "checkmark" : "doc.on.doc", label: didCopy ? "Copied" : "Copy") {
                    onCopy()
                    didCopy = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        didCopy = false
                    }
                }
            }
            if options.contains(.readAloud) {
                iconButton(isSpeakingThis ? "stop.fill" : "play", label: isSpeakingThis ? "Stop reading" : "Read aloud", action: onReadAloud)
            }
            if options.contains(.regenerate) && canRegenerate {
                iconButton("arrow.clockwise", label: "Regenerate", action: onRegenerate)
            }
            if options.contains(.feedback) {
                iconButton(message.feedback == .positive ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Good response") {
                    onFeedback(message.feedback == .positive ? nil : .positive)
                }
                iconButton(message.feedback == .negative ? "hand.thumbsdown.fill" : "hand.thumbsdown", label: "Bad response") {
                    onFeedback(message.feedback == .negative ? nil : .negative)
                }
            }
            Spacer()
        }
        .font(.system(size: 15))
        .foregroundStyle(theme.secondaryTextColor)
    }

    private func iconButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Shown for artifacts no registered module can render. Says so plainly instead of showing raw data.
struct ArtifactFallbackCard: View {
    let artifact: ArtifactItem
    var onOpen: (() -> Void)?

    @Environment(\.chatTheme) private var theme

    private var kindLabel: String {
        switch artifact.kind {
        case .inlineWidget: return "Interactive card"
        case .artifact: return "Artifact"
        case .file: return artifact.filename ?? "File"
        }
    }

    private var icon: String {
        switch artifact.kind {
        case .inlineWidget: return "square.grid.2x2"
        case .artifact: return "doc.richtext"
        case .file: return "doc"
        }
    }

    var body: some View {
        ChatCard {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 40, height: 40)
                    .background(theme.elevatedSurfaceColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(artifact.title)
                        .font(theme.bodyFont.weight(.semibold))
                        .foregroundStyle(theme.primaryTextColor)
                        .lineLimit(2)
                    Text("\(kindLabel) · This app can't show a preview.")
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Subtle pulsing indicator while a reply starts (or the host's custom brand mark when set).
struct PendingReplyIndicator: View {
    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand

    var body: some View {
        Group {
            if brand.mark == .none {
                TimelineView(.animation) { context in
                    let phase = (sin(context.date.timeIntervalSinceReferenceDate * 3.5) + 1) / 2
                    Circle()
                        .fill(theme.secondaryTextColor.opacity(0.35 + 0.55 * phase))
                        .frame(width: 10, height: 10)
                }
            } else {
                OpenChatBrandMark(size: 18, isAnimating: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityLabel("Waiting for a reply")
    }
}

/// Plain-language error with Try again for retryable failures.
struct ChatErrorRow: View {
    let error: ChatError
    let onRetry: () -> Void
    let onDismiss: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        ChatCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(theme.destructiveColor)
                    Text(error.userMessage)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 16) {
                    if error.isRetryable {
                        Button("Try again", action: onRetry)
                            .foregroundStyle(theme.primaryTextColor)
                    }
                    Button("Dismiss", action: onDismiss)
                        .foregroundStyle(theme.secondaryTextColor)
                }
                .font(theme.captionFont.weight(.semibold))
                .buttonStyle(.plain)
            }
        }
    }
}
