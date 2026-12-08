import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
@preconcurrency import PhotosUI
#endif

/// Projects: Pinned and All projects, an Active/Archived filter, and "New project".
struct ProjectsHubView: View {
    let workspace: ChatWorkspace
    let configuration: OpenChatConfiguration
    let onOpenChat: () -> Void

    @Environment(\.chatTheme) private var theme
    @State private var showsArchived = false
    @State private var isCreating = false

    private var archived: [ChatProject] {
        workspace.projects.filter(\.isArchived).sorted { $0.updatedAt > $1.updatedAt }
    }

    private var allActive: [ChatProject] {
        workspace.activeProjects.sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text(showsArchived ? "Archived projects" : "Projects")
                            .font(theme.headlineFont)
                            .foregroundStyle(theme.primaryTextColor)
                        Spacer()
                        Menu {
                            Picker("Show", selection: $showsArchived) {
                                Text("Active").tag(false)
                                Text("Archived").tag(true)
                            }
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease")
                                .foregroundStyle(theme.primaryTextColor)
                                .frame(width: 36, height: 36)
                                .background(theme.hairlineColor, in: Circle())
                        }
                        .accessibilityLabel("Filter projects")
                    }
                    .padding(.horizontal, 4)

                    SheetPrimaryButton(title: "New project", systemImage: "plus") {
                        isCreating = true
                    }

                    if showsArchived {
                        projectSection("Archived", projects: archived, emptyText: "No archived projects.")
                    } else {
                        if !workspace.pinnedProjects.isEmpty {
                            projectSection("Pinned", projects: workspace.pinnedProjects, emptyText: nil)
                        }
                        projectSection("All projects", projects: allActive, emptyText: "Projects keep related chats, files, and instructions together.")
                    }
                }
                .padding(16)
            }
            .background(theme.canvasColor.ignoresSafeArea())
            .navigationDestination(for: UUID.self) { projectID in
                ProjectDetailView(workspace: workspace, configuration: configuration, projectID: projectID, onOpenChat: onOpenChat)
            }
            .openChatHidesNavigationBar()
        }
        .sheet(isPresented: $isCreating) {
            CreateProjectSheet { name, goal in
                workspace.send(.createProject(name: name, instructions: goal))
            }
            .openChatEnvironment(configuration)
            .presentationDetents([.large])
        }
    }

    @ViewBuilder
    private func projectSection(_ title: String, projects: [ChatProject], emptyText: String?) -> some View {
        if projects.isEmpty {
            if let emptyText {
                SheetSection(title) {
                    SheetRow(title: emptyText)
                }
            }
        } else {
            SheetSection(title) {
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 { SheetDivider() }
                    NavigationLink(value: project.id) {
                        SheetRow(systemImage: project.isPinned ? "pin" : "folder", title: project.name, subtitle: chatCountText(project)) {
                            DisclosureChevron()
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            var updated = project
                            updated.isPinned.toggle()
                            workspace.send(.updateProject(updated))
                        } label: {
                            Label(project.isPinned ? "Unpin" : "Pin", systemImage: project.isPinned ? "pin.slash" : "pin")
                        }
                        Button {
                            workspace.send(.archiveProject(project.id, !project.isArchived))
                        } label: {
                            Label(project.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox")
                        }
                    }
                }
            }
        }
    }

    private func chatCountText(_ project: ChatProject) -> String {
        let count = workspace.conversations(inProject: project.id).count
        return count == 1 ? "1 chat" : "\(count) chats"
    }
}

/// One project: Instructions, Files, Memory, and its recent chats.
struct ProjectDetailView: View {
    let workspace: ChatWorkspace
    let configuration: OpenChatConfiguration
    let projectID: UUID
    let onOpenChat: () -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @State private var instructionsDraft = ""
    @State private var isEditingInstructions = false
    @State private var files: [ChatAttachment] = []
    @State private var isImportingFile = false
    @State private var isTakingPhoto = false
    @State private var isAddingText = false
    @State private var errorText: String?
    #if os(iOS)
    @State private var isChoosingPhoto = false
    @State private var photoItems: [PhotosPickerItem] = []
    #endif

    private var project: ChatProject? {
        workspace.projects.first { $0.id == projectID }
    }

    var body: some View {
        SheetScaffold(title: project?.name ?? "Project", isPushed: true) {
            if let project {
                instructionsSection(project)
                filesSection
                memorySection
                recentsSection
            } else {
                SheetSection {
                    SheetRow(title: "This project was deleted.")
                }
            }
        }
        .task { reloadFiles() }
        .fileImporter(isPresented: $isImportingFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await add(await AttachmentLoader.load(urls)) }
        }
        .sheet(isPresented: $isTakingPhoto) {
            InlineCameraDrawer(samplePhoto: configuration.previewPhotos.first, height: 520) { attachment in
                isTakingPhoto = false
                Task { await add([attachment]) }
            } onClose: {
                isTakingPhoto = false
            }
            .openChatEnvironment(configuration)
            .presentationDetents([.large])
        }
        .sheet(isPresented: $isAddingText) {
            AddProjectTextSheet { attachment in
                Task { await add([attachment]) }
            }
            .openChatEnvironment(configuration)
            .presentationDetents([.large])
        }
        #if os(iOS)
        .photosPicker(isPresented: $isChoosingPhoto, selection: $photoItems, maxSelectionCount: 10, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task {
                var attachments: [ChatAttachment] = []
                for (offset, item) in items.enumerated() {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        attachments.append(ChatAttachment(kind: .image, filename: "Photo \(offset + 1).jpg", mimeType: "image/jpeg", data: data))
                    }
                }
                await add(attachments)
            }
        }
        #endif
    }

    // MARK: Sections

    private func instructionsSection(_ project: ChatProject) -> some View {
        SheetSection("Instructions", footer: "Added to every chat in this project.") {
            VStack(alignment: .leading, spacing: 10) {
                if isEditingInstructions {
                    TextField("How should \(brand.assistantName) work in this project?", text: $instructionsDraft, axis: .vertical)
                        .lineLimit(3...12)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                    HStack {
                        Button("Cancel") { isEditingInstructions = false }
                            .foregroundStyle(theme.secondaryTextColor)
                        Spacer()
                        Button("Save") {
                            var updated = project
                            updated.instructions = instructionsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            workspace.send(.updateProject(updated))
                            isEditingInstructions = false
                        }
                        .foregroundStyle(theme.accentColor)
                    }
                    .font(theme.bodyFont.weight(.semibold))
                    .buttonStyle(.plain)
                } else {
                    Text(project.instructions.isEmpty ? "No instructions yet." : project.instructions)
                        .font(theme.bodyFont)
                        .foregroundStyle(project.instructions.isEmpty ? theme.mutedTextColor : theme.primaryTextColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(project.instructions.isEmpty ? "Add instructions" : "Edit instructions") {
                        instructionsDraft = project.instructions
                        isEditingInstructions = true
                    }
                    .font(theme.captionFont.weight(.semibold))
                    .foregroundStyle(theme.accentColor)
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private var filesSection: some View {
        if configuration.projectFiles == nil {
            SheetSection("Files") {
                SheetRow(systemImage: "doc", title: "Project files aren't available in this app.")
            }
        } else {
            SheetSection("Files", footer: errorText) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    if index > 0 { SheetDivider() }
                    SheetRow(systemImage: file.kind == .image ? "photo" : "doc", title: file.filename) {
                        Button {
                            Task { await remove(file) }
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(theme.mutedTextColor)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(file.filename)")
                    }
                }
                if !files.isEmpty { SheetDivider() }
                Menu {
                    Button { isTakingPhoto = true } label: { Label("Take photo", systemImage: "camera") }
                    #if os(iOS)
                    Button { isChoosingPhoto = true } label: { Label("Choose photo", systemImage: "photo.on.rectangle") }
                    #endif
                    Button { isImportingFile = true } label: { Label("Choose file", systemImage: "doc") }
                    Button { isAddingText = true } label: { Label("Add text", systemImage: "text.alignleft") }
                } label: {
                    SheetRow(systemImage: "plus", title: "Add files")
                }
                .menuOrder(.fixed)
                .buttonStyle(.plain)
            }
        }
    }

    private var memorySection: some View {
        SheetSection("Memory") {
            SheetRow(systemImage: "brain", title: "Memory", subtitle: memoryText)
        }
    }

    private var memoryText: String {
        guard configuration.features.memory else { return "Memory isn't set up in this app." }
        return configuration.preferences.isMemoryEnabled
            ? "On. \(brand.assistantName) can use details from chats in this project."
            : "Off. Turn it on in More."
    }

    private var recentsSection: some View {
        let chats = workspace.conversations(inProject: projectID)
        return SheetSection("Recents") {
            Button {
                workspace.send(.newSession(projectID: projectID))
                onOpenChat()
            } label: {
                SheetRow(systemImage: "square.and.pencil", title: "New chat in this project")
            }
            .buttonStyle(.plain)
            ForEach(chats) { conversation in
                SheetDivider()
                Button {
                    workspace.send(.selectSession(conversation.id))
                    onOpenChat()
                } label: {
                    SheetRow(
                        systemImage: "bubble.left",
                        title: conversation.title,
                        subtitle: conversation.updatedAt.formatted(.relative(presentation: .named))
                    ) {
                        DisclosureChevron()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Files

    private func reloadFiles() {
        files = configuration.projectFiles?.files(in: projectID) ?? []
    }

    private func add(_ attachments: [ChatAttachment]) async {
        guard let provider = configuration.projectFiles, !attachments.isEmpty else { return }
        errorText = nil
        for attachment in attachments {
            do {
                try await provider.addFile(attachment, to: projectID)
            } catch {
                OpenChatLog(category: "UI.Projects").error("Adding project file failed: \(ChatError.wrap(error).diagnosticMessage)")
                errorText = "Some files couldn't be added."
            }
        }
        reloadFiles()
    }

    private func remove(_ file: ChatAttachment) async {
        guard let provider = configuration.projectFiles else { return }
        do {
            try await provider.removeFile(id: file.id, from: projectID)
        } catch {
            OpenChatLog(category: "UI.Projects").error("Removing project file failed: \(ChatError.wrap(error).diagnosticMessage)")
            errorText = "That file couldn't be removed."
        }
        reloadFiles()
    }
}

/// Adds a text note to a project as a plain-text file.
struct AddProjectTextSheet: View {
    let onAdd: (ChatAttachment) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var noteText = ""

    var body: some View {
        SheetScaffold(title: "Add text") {
            SheetTextInput(label: "Title", prompt: "Meeting notes", text: $title)
            SheetTextInput(label: "Text", prompt: "Paste or type text", text: $noteText, lineLimit: 6...16)
            SheetPrimaryButton(title: "Add", isEnabled: !noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                let name = ArtifactExport.sanitizedFilename(title.isEmpty ? "Note" : title)
                onAdd(ChatAttachment(kind: .file, filename: name + ".txt", mimeType: "text/plain", data: Data(noteText.utf8)))
                dismiss()
            }
        }
    }
}
