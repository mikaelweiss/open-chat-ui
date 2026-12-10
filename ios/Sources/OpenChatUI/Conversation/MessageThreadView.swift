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

    @State private var viewportHeight: Double = 0
    @State private var visibleBottom: Double = 0
    /// Where the latest user message sits in the content, keyed by its ID so a reading from an older
    /// turn never applies to a new one.
    @State private var latestUserOffset: (id: String, minY: Double)?
    @State private var contentEndMinY: Double?
    /// The just-sent user message, until the thread has scrolled it to the top.
    @State private var sentMessageID: String?
    /// Lazy rows settle to their real heights after a chat opens. Until the person scrolls or sends,
    /// the thread stays pinned to its end so that settling doesn't leave it short.
    @State private var holdsEndOnOpen = true
    @State private var position = ScrollPosition(edge: .bottom)

    static let bottomID = "thread-bottom"
    private nonisolated static let coordinateSpace = "thread-content"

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

    private func latestTurnHeight(latestUserID: String?) -> Double? {
        guard let offset = latestUserOffset, offset.id == latestUserID, let end = contentEndMinY else { return nil }
        return end - offset.minY
    }

    /// A long latest turn whose user message was never laid out needs no space below it.
    private func trailingSpace(latestUserID: String?) -> Double {
        let turnHeight = latestTurnHeight(latestUserID: latestUserID)
        guard turnHeight != nil || sentMessageID != nil else { return 0 }
        return ThreadLayout.trailingSpace(viewportHeight: viewportHeight, latestTurnHeight: turnHeight)
    }

    private var hasContentBelow: Bool {
        guard let end = contentEndMinY else { return false }
        return end - visibleBottom > 120
    }

    var body: some View {
        let rows = self.rows
        let latestUserID = ThreadLayout.latestUserMessageID(in: rows)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(rows) { row in
                    rowView(row, isLast: row.id == rows.last?.id)
                        .id(row.id)
                        .onGeometryChange(for: Double.self) { $0.frame(in: .named(Self.coordinateSpace)).minY } action: { minY in
                            if row.id == latestUserID { latestUserOffset = (row.id, minY) }
                        }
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
                    .onGeometryChange(for: Double.self) { $0.frame(in: .named(Self.coordinateSpace)).minY } action: { minY in
                        contentEndMinY = minY
                    }
                Color.clear
                    .frame(height: trailingSpace(latestUserID: latestUserID))
                    .id(Self.bottomID)
            }
            .padding(.horizontal, 20)
            // Clears the fade under the navigation bar, so the first message is never dimmed.
            .padding(.top, 28)
            .padding(.bottom, 12)
            .coordinateSpace(name: Self.coordinateSpace)
        }
        .scrollPosition($position)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Double.self) { geometry in
            geometry.containerSize.height - 20
        } action: { _, height in
            viewportHeight = height
        }
        .onScrollGeometryChange(for: Double.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top + geometry.containerSize.height
        } action: { _, bottom in
            visibleBottom = bottom
        }
        .onScrollGeometryChange(for: Double.self) { geometry in
            geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
        } action: { _, _ in
            guard holdsEndOnOpen else { return }
            position.scrollTo(edge: .bottom)
        }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { holdsEndOnOpen = false }
        }
        .onChange(of: hasContentBelow, initial: true) { _, isBelow in
            screen.isScrolledUp = isBelow
        }
        .onChange(of: screen.scrollTarget) { _, target in
            guard let target else { return }
            holdsEndOnOpen = false
            withAnimation(.snappy) {
                if target == Self.bottomID {
                    position.scrollTo(edge: .bottom)
                } else {
                    position.scrollTo(id: target, anchor: .center)
                }
            }
            screen.scrollTarget = nil
        }
        .onChange(of: latestUserID) { _, newID in
            guard let newID else { return }
            holdsEndOnOpen = false
            sentMessageID = newID
            Task { @MainActor in
                await Task.yield()
                withAnimation(.smooth(duration: 0.4)) {
                    position.scrollTo(id: newID, anchor: .top)
                } completion: {
                    if sentMessageID == newID { sentMessageID = nil }
                }
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: ThreadRow, isLast: Bool) -> some View {
        switch row {
        case .userMessage(let message):
            UserMessageBubble(message: message, highlight: screen.activeHighlight)
                .padding(.top, 6)

        case .activity(let id, let entries):
            ActivityRowView(entries: entries, isWorking: session.isGenerating && isLast) {
                screen.activeSheet = .activitySummary(rowID: id)
            }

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
                if showsActions, message.id == lastAssistantMessageID, let disclaimer = brand.disclaimer, !disclaimer.isEmpty {
                    Text(disclaimer)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .padding(.top, 6)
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
