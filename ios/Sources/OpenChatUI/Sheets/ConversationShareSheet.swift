import SwiftUI

/// "Share": who can open the chat's link, then the link handed to the system share sheet. Choosing
/// "Only you have access" turns an existing link off. Only the messages so far are shared.
struct ConversationShareSheet: View {
    let conversation: ChatConversation
    let sharing: any OpenChatSharingProvider

    @Environment(\.chatTheme) private var theme
    @State private var access: OpenChatShareAccess = .anyoneWithLink
    @State private var isWorking = false
    @State private var link: SharedLink?
    @State private var errorText: String?

    private struct SharedLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var footer: String {
        if let errorText { return errorText }
        return access == .onlyMe ? "Only you can see this chat." : "Only messages up to this point will be shared."
    }

    var body: some View {
        OpenChatSheet(title: "Share") {
            OpenChatSheetSection {
                OpenChatSheetRow(systemImage: "bubble.left.and.text.bubble.right", title: conversation.title)
            }
            if sharing.supportedAccess.count > 1 {
                OpenChatSheetSection("Who has access", footer: footer) {
                    ForEach(sharing.supportedAccess, id: \.self) { option in
                        Button {
                            choose(option)
                        } label: {
                            OpenChatSheetRow(systemImage: option == .onlyMe ? "lock" : "globe", title: title(for: option)) {
                                SelectionCheckmark(isSelected: access == option)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                    }
                }
            } else {
                OpenChatSheetSection(footer: footer) {
                    EmptyView()
                }
            }
            SheetPrimaryButton(
                title: isWorking ? "Working..." : "Share link",
                systemImage: "square.and.arrow.up",
                isEnabled: !isWorking && access == .anyoneWithLink
            ) {
                shareLink()
            }
        }
        .task {
            let current = await sharing.currentAccess(for: conversation.id)
            access = sharing.supportedAccess.contains(current) ? current : (sharing.supportedAccess.first ?? .anyoneWithLink)
        }
        #if os(iOS)
        .sheet(item: $link) { link in
            ActivityShareSheet(items: [link.url])
                .presentationDetents([.medium, .large])
        }
        #endif
    }

    private func title(for option: OpenChatShareAccess) -> String {
        switch option {
        case .onlyMe: return "Only you have access"
        case .anyoneWithLink: return "Anyone with the link"
        }
    }

    /// Turning the link off happens right away; opening it up waits for Share link.
    private func choose(_ option: OpenChatShareAccess) {
        guard option != access else { return }
        let previous = access
        access = option
        guard option == .onlyMe else { return }
        run {
            _ = try await sharing.setAccess(.onlyMe, for: conversation)
        } onFailure: {
            access = previous
        }
    }

    private func shareLink() {
        run {
            guard let url = try await sharing.setAccess(.anyoneWithLink, for: conversation) else { return }
            #if os(iOS)
            link = SharedLink(url: url)
            #else
            OpenChatPasteboard.copy(url.absoluteString)
            #endif
        } onFailure: {}
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void, onFailure: @escaping @MainActor () -> Void) {
        isWorking = true
        errorText = nil
        Task {
            defer { isWorking = false }
            do {
                try await work()
            } catch {
                OpenChatLog(category: "UI.Share").error("Changing chat sharing failed: \(ChatError.wrap(error).diagnosticMessage)")
                errorText = "That didn't work. Check your connection and try again."
                onFailure()
            }
        }
    }
}
