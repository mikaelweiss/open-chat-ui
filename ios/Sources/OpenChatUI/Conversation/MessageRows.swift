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
            min(length, openChatReadableWidth) * 0.8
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

/// One muted line for a stretch of reasoning and tool calls. While work runs it leads with a live
/// indicator and shows the newest step. Tapping opens the Summary sheet.
struct ActivityRowView: View {
    let entries: [ActivityEntry]
    /// The reply is still working on this stretch, even between steps.
    var isWorking = false
    let onOpen: () -> Void

    @Environment(\.chatTheme) private var theme

    private var isRunning: Bool { isWorking || ActivityFormatter.isRunning(entries) }
    private var title: String { ActivityFormatter.title(for: entries) }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                if isRunning {
                    ActivityIndicator()
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                Text(title)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
            }
            .font(theme.captionFont)
            .foregroundStyle(theme.mutedTextColor)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy, value: isRunning)
        .accessibilityLabel(title)
        .accessibilityHint("Shows the summary")
    }
}

/// Live working indicator: the brand mark animating, or a softly pulsing dot when there is none.
struct ActivityIndicator: View {
    var size: CGFloat = 14

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand

    var body: some View {
        Group {
            if brand.mark == .none {
                TimelineView(.animation) { context in
                    let phase = (sin(context.date.timeIntervalSinceReferenceDate * 3.5) + 1) / 2
                    Circle()
                        .fill(theme.secondaryTextColor.opacity(0.35 + 0.55 * phase))
                        .frame(width: size * 0.6, height: size * 0.6)
                }
            } else {
                OpenChatBrandMark(size: size, isAnimating: true)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Approval card that stands in for the composer: "<Brand> wants to <action>", target pill, details,
/// three decisions, and a stop button.
public struct ToolApprovalCardView: View {
    public let call: ToolCallItem
    public let systemImage: String
    public let onDecision: (ApprovalDecision) -> Void
    /// Stops the reply. Shown as a small button in the corner when set.
    public var onStop: (() -> Void)?

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @State private var showsDetails = false

    public init(call: ToolCallItem, systemImage: String = "wrench.and.screwdriver", onStop: (() -> Void)? = nil, onDecision: @escaping (ApprovalDecision) -> Void) {
        self.call = call
        self.systemImage = systemImage
        self.onStop = onStop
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
        VStack(alignment: .leading, spacing: 0) {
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
        .padding(16)
        .padding(.bottom, onStop == nil ? 0 : 36)
        .overlay(alignment: .bottomTrailing) {
            if let onStop {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.primaryActionForeground)
                        .frame(width: 28, height: 28)
                        .background(theme.primaryActionFill, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(14)
                .accessibilityLabel("Stop")
            }
        }
        .glassEffect(.regular.tint(theme.canvasColor.opacity(0.75)), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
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

/// Copy, Share, Read Aloud, feedback, and Regenerate under a completed reply.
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
            if options.contains(.share) {
                ShareLink(item: MarkdownPlainText.from(message.text)) {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
            }
            if options.contains(.readAloud) {
                iconButton(isSpeakingThis ? "stop.fill" : "play", label: isSpeakingThis ? "Stop reading" : "Read aloud", action: onReadAloud)
            }
            if options.contains(.feedback) {
                iconButton(message.feedback == .positive ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Good response") {
                    onFeedback(message.feedback == .positive ? nil : .positive)
                }
                iconButton(message.feedback == .negative ? "hand.thumbsdown.fill" : "hand.thumbsdown", label: "Bad response") {
                    onFeedback(message.feedback == .negative ? nil : .negative)
                }
            }
            if options.contains(.regenerate) && canRegenerate {
                iconButton("arrow.clockwise", label: "Regenerate", action: onRegenerate)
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

/// "Thinking..." with a live indicator while a reply starts and nothing visible has streamed yet.
struct PendingReplyIndicator: View {
    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            ActivityIndicator()
            Text("Thinking...")
        }
        .font(theme.captionFont)
        .foregroundStyle(theme.mutedTextColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Waiting for a reply")
    }
}

/// "⊘ Stopped · Try again" under a reply that was stopped before it finished.
struct StoppedReplyRow: View {
    var onRetry: (() -> Void)?

    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "nosign")
                .font(.system(size: 12, weight: .medium))
            Text(onRetry == nil ? "Stopped" : "Stopped ·")
            if let onRetry {
                Button("Try again", action: onRetry)
                    .foregroundStyle(theme.accentColor)
                    .buttonStyle(.plain)
            }
        }
        .font(theme.captionFont)
        .foregroundStyle(theme.mutedTextColor)
    }
}

/// A muted inline line for a failed or stopped reply: "Stopped · Try again" or the plain-language error.
struct ChatErrorRow: View {
    let error: ChatError
    let onRetry: () -> Void
    let onDismiss: () -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: error.kind == .cancelled ? "nosign" : "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
            (Text(error.kind == .cancelled ? "Stopped" : error.userMessage)
                + (error.isRetryable ? Text(" · ") : Text("")))
            if error.isRetryable {
                Button("Try again", action: onRetry)
                    .foregroundStyle(theme.accentColor)
                    .buttonStyle(.plain)
            }
        }
        .font(theme.captionFont)
        .foregroundStyle(theme.mutedTextColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("Dismiss", systemImage: "xmark", action: onDismiss)
        }
    }
}
