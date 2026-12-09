import Foundation
import SwiftUI

/// The scrolling thread. Rows are plain views; Liquid Glass is never applied inside them.
struct MessageThreadView: View {
    let session: ChatSession
    let screen: ChatScreenState
    let configuration: OpenChatConfiguration
    let context: ChatCapabilityContext

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand

    static let bottomID = "thread-bottom"

    private var registry: CapabilityViewRegistry { configuration.registry }

    private var rows: [ThreadRow] {
        let viewRegistry = registry
        return ThreadLayout.rows(
            items: session.conversation.items,
            isGenerating: session.isGenerating,
            rendersToolResult: { viewRegistry.hasToolResultRenderer(for: $0) }
        )
    }

    private var lastAssistantMessageID: String? {
        session.conversation.messages.last { $0.role == .assistant }?.id
    }

    /// Changes whenever streamed content grows, so the thread can follow the reply.
    private var streamFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(session.conversation.items.count)
        if let last = session.conversation.items.last {
            switch last {
            case .message(let message): hasher.combine(message.text.count)
            case .reasoning(let reasoning): hasher.combine(reasoning.displayText.count)
            default: hasher.combine(last.id)
            }
        }
        hasher.combine(session.isGenerating)
        return hasher.finalize()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(rows) { row in
                        rowView(row)
                            .id(row.id)
                    }
                    if let error = session.lastError, error.kind != .cancelled {
                        ChatErrorRow(
                            error: error,
                            onRetry: { session.send(.regenerate) },
                            onDismiss: { session.send(.dismissError) }
                        )
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - (geometry.contentOffset.y + geometry.containerSize.height) > 120
            } action: { _, isUp in
                screen.isScrolledUp = isUp
            }
            .onChange(of: screen.scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(.snappy) {
                    proxy.scrollTo(target, anchor: target == Self.bottomID ? .bottom : .center)
                }
                screen.scrollTarget = nil
            }
            .onChange(of: streamFingerprint) {
                guard !screen.isScrolledUp, !screen.isFindActive else { return }
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: ThreadRow) -> some View {
        switch row {
        case .userMessage(let message):
            UserMessageBubble(message: message, highlight: screen.activeHighlight)
                .padding(.top, 6)

        case .reasoning(let reasoning):
            ReasoningAccordionView(reasoning: reasoning)

        case .toolSteps(_, let steps):
            ToolStepGroupView(steps: steps)

        case .approval(let call):
            ToolApprovalCardView(call: call, systemImage: systemImage(for: call)) { decision in
                session.send(.resolveApproval(callID: call.callID, decision: decision))
            }

        case .declined(let call):
            DeclinedToolRow(call: call)

        case .toolResult(let result, let capabilityID):
            if let view = registry.toolResultView(for: result, capabilityID: capabilityID, context: context) {
                view
            }

        case .artifact(let artifact):
            if let view = registry.artifactView(for: artifact, context: context) {
                view
            } else {
                ArtifactFallbackCard(artifact: artifact)
            }

        case .assistantMessage(let message, let showsActions, let isFirstReply):
            VStack(alignment: .leading, spacing: 12) {
                MarkdownMessageView(text: message.text, highlight: screen.activeHighlight)
                if message.status == .incomplete {
                    Text("This reply is incomplete.")
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                }
                if showsActions && !configuration.messageActions.isEmpty {
                    MessageActionBar(
                        message: message,
                        options: configuration.messageActions,
                        canRegenerate: message.id == lastAssistantMessageID && !session.isGenerating,
                        voice: registry.voice,
                        onCopy: { OpenChatPasteboard.copy(MarkdownPlainText.from(message.text)) },
                        onReadAloud: { readAloud(message) },
                        onRegenerate: { session.send(.regenerate) },
                        onFeedback: { session.send(.setFeedback(messageID: message.id, $0)) }
                    )
                }
                if isFirstReply && session.conversation.isIncognito {
                    Text(brand.resolvedIncognitoNotice)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .padding(.top, 2)
                }
            }

        case .pendingReply:
            PendingReplyIndicator()
        }
    }

    private func systemImage(for call: ToolCallItem) -> String {
        configuration.capabilities.first { $0.id == call.capabilityID }?.systemImage ?? "wrench.and.screwdriver"
    }

    private func readAloud(_ message: MessageItem) {
        guard let voice = registry.voice else {
            screen.show("Read Aloud isn't set up in this app.")
            return
        }
        if voice.speakingMessageID == message.id {
            voice.stopSpeaking()
        } else {
            let text = MarkdownPlainText.from(message.text)
            Task { await voice.readAloud(text, messageID: message.id) }
        }
    }
}

/// Markdown flattened to readable plain text for copying and Read Aloud.
public enum MarkdownPlainText {
    public static func from(_ markdown: String) -> String {
        MarkdownBlockParser().parse(markdown).map(plain).joined(separator: "\n\n")
    }

    private static func inline(_ text: String) -> String {
        MarkdownInlineParser.plainText(MarkdownInlineParser().parse(text))
    }

    private static func plain(_ block: MarkdownBlock) -> String {
        switch block {
        case .heading(_, let text), .paragraph(let text):
            return inline(text)
        case .unorderedList(let items):
            return items.map { "• " + listItem($0) }.joined(separator: "\n")
        case .orderedList(let start, let items):
            return items.enumerated().map { "\(start + $0.offset). " + listItem($0.element) }.joined(separator: "\n")
        case .table(let header, _, let rows):
            return ([header] + rows).map { $0.map(inline).joined(separator: "\t") }.joined(separator: "\n")
        case .codeBlock(_, let code):
            return code
        case .blockquote(let children):
            return children.map(plain).joined(separator: "\n")
        case .displayMath(let latex):
            return latex
        case .thematicBreak:
            return ""
        }
    }

    private static func listItem(_ item: MarkdownListItem) -> String {
        let children = item.children.map(plain).filter { !$0.isEmpty }
        return ([inline(item.text)] + children).joined(separator: "\n")
    }
}
