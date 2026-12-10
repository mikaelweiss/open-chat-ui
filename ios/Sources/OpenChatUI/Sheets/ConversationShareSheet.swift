import SwiftUI

/// "Share": who can open the link, then a link from the app's sharing service handed to the system
/// share sheet. Only the messages so far are shared.
struct ConversationShareSheet: View {
    let conversation: ChatConversation
    let sharing: any OpenChatSharingProvider

    @Environment(\.chatTheme) private var theme
    @State private var access: OpenChatShareAccess = .anyoneWithLink
    @State private var isCreating = false
    @State private var link: SharedLink?
    @State private var errorText: String?

    private struct SharedLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        OpenChatSheet(title: "Share") {
            OpenChatSheetSection {
                OpenChatSheetRow(systemImage: "bubble.left.and.text.bubble.right", title: conversation.title)
            }
            OpenChatSheetSection("Who has access", footer: errorText ?? "Only messages up to this point will be shared.") {
                accessRow(.onlyMe, title: "Only you have access", systemImage: "lock")
                accessRow(.anyoneWithLink, title: "Anyone with the link", systemImage: "globe")
            }
            SheetPrimaryButton(title: isCreating ? "Creating link..." : "Share link", systemImage: "square.and.arrow.up", isEnabled: !isCreating) {
                createLink()
            }
        }
        #if os(iOS)
        .sheet(item: $link) { link in
            ActivityShareSheet(items: [link.url])
                .presentationDetents([.medium, .large])
        }
        #endif
    }

    private func accessRow(_ option: OpenChatShareAccess, title: String, systemImage: String) -> some View {
        Button {
            access = option
        } label: {
            OpenChatSheetRow(systemImage: systemImage, title: title) {
                SelectionCheckmark(isSelected: access == option)
            }
        }
        .buttonStyle(.plain)
    }

    private func createLink() {
        isCreating = true
        errorText = nil
        Task {
            defer { isCreating = false }
            do {
                let url = try await sharing.shareLink(for: conversation, access: access)
                #if os(iOS)
                link = SharedLink(url: url)
                #else
                OpenChatPasteboard.copy(url.absoluteString)
                #endif
            } catch {
                OpenChatLog(category: "UI.Share").error("Creating a share link failed: \(ChatError.wrap(error).diagnosticMessage)")
                errorText = "The link couldn't be created. Try again."
            }
        }
    }
}
