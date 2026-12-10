import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
@preconcurrency import PhotosUI
#endif

/// Short dates for list rows: "now", "5m", "3h", "Apr 26", or "Dec 3, 2025" for other years.
enum ShortDate {
    static func text(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600))h" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        var style = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated)
            .day()
        if !sameYear { style = style.year() }
        return date.formatted(style)
    }
}

/// Projects tab: large title, search, an Active or Archived filter, Pinned and All lists, and a
/// New project button docked above the tab bar.
struct ProjectsHubView: View {
    let workspace: ChatWorkspace
    let configuration: OpenChatConfiguration
    let openSidebar: (() -> Void)?
    /// The shell's tab bar, placed inside the navigation stack so lists inset above it.
    var bottomBar: AnyView?
    let onOpenChat: () -> Void

    @Environment(\.chatTheme) private var theme
    @State private var path: [UUID] = []
    @State private var showsArchived = false
    @State private var isCreating = false
    @State private var query = ""
    @State private var isSearching = false

    private func matching(_ projects: [ChatProject]) -> [ChatProject] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let sorted = projects.sorted { $0.updatedAt > $1.updatedAt }
        guard !needle.isEmpty else { return sorted }
        return sorted.filter { $0.name.localizedCaseInsensitiveContains(needle) || $0.instructions.localizedCaseInsensitiveContains(needle) }
    }

    private var archived: [ChatProject] { matching(workspace.projects.filter(\.isArchived)) }
    private var pinned: [ChatProject] { matching(workspace.pinnedProjects) }
    private var unpinned: [ChatProject] { matching(workspace.activeProjects.filter { !$0.isPinned }) }

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationTitle(showsArchived ? "Archived" : "Projects")
                .openChatLargeNavigationTitle()
                .openChatSearch(text: $query, isPresented: $isSearching, prompt: "Search projects")
                .toolbar {
                    if let openSidebar {
                        ToolbarItem(placement: .navigation) {
                            Button(action: openSidebar) {
                                MenuBarsGlyph()
                            }
                            .accessibilityLabel("Open sidebar")
                        }
                    }
                    #if os(iOS)
                    DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
                    #else
                    DefaultToolbarItem(kind: .search, placement: .primaryAction)
                    #endif
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Picker("Show", selection: $showsArchived) {
                                Label("Active", systemImage: "folder").tag(false)
                                Label("Archived", systemImage: "archivebox").tag(true)
                            }
                        } label: {
                            Label("Filter", systemImage: "line.3.horizontal.decrease")
                        }
                        .menuIndicator(.hidden)
                    }
                    #if os(macOS)
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            isCreating = true
                        } label: {
                            Label("New project", systemImage: "plus")
                        }
                    }
                    #endif
                }
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        #if !os(macOS)
                        if !showsArchived {
                            SheetPrimaryButton(title: "New project", systemImage: "plus") {
                                isCreating = true
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        #endif
                        bottomBar
                    }
                }
                .openChatStaysUnderKeyboard()
                .navigationDestination(for: UUID.self) { projectID in
                    ProjectDetailView(workspace: workspace, configuration: configuration, projectID: projectID, onOpenChat: onOpenChat)
                }
        }
        .tint(theme.primaryTextColor)
        .animation(.snappy, value: showsArchived)
        .sheet(isPresented: $isCreating) {
            ProjectDetailsSheet(title: "Create a project") { name, goal in
                workspace.send(.createProject(name: name, instructions: goal))
            }
            .openChatEnvironment(configuration)
        }
    }

    @ViewBuilder
    private var list: some View {
        let sections: [(String?, [ChatProject])] = showsArchived
            ? [(nil, archived)]
            : [("Pinned", pinned), (pinned.isEmpty ? nil : "All", unpinned)]
        let isEmpty = sections.allSatisfy { $0.1.isEmpty }
        List {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                if !section.1.isEmpty {
                    Section {
                        ForEach(section.1) { project in
                            projectRow(project)
                        }
                    } header: {
                        if let title = section.0 {
                            ListSectionHeader(title: title)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.canvasColor.ignoresSafeArea())
        .overlay {
            if isEmpty {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if showsArchived {
                    ContentUnavailableView("No Archived Projects", systemImage: "archivebox")
                } else {
                    ContentUnavailableView("No Projects", systemImage: "folder", description: Text("Projects keep related chats, files, and instructions together."))
                }
            }
        }
    }

    private func projectRow(_ project: ChatProject) -> some View {
        Button {
            path.append(project.id)
        } label: {
            ListRowLabel(systemImage: "folder", title: project.name, detail: ShortDate.text(for: project.updatedAt))
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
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

/// Plain list row: optional icon, title, and a muted trailing detail such as a date.
struct ListRowLabel: View {
    var systemImage: String?
    let title: String
    var subtitle: String?
    var detail: String?

    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 17))
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if let detail {
                Text(detail)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .monospacedDigit()
            }
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// Section title for plain lists, matching the sidebar's headers.
struct ListSectionHeader: View {
    let title: String

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Text(title)
            .font(theme.bodyFont(size: 15, weight: .semibold))
            .foregroundStyle(theme.secondaryTextColor)
            .textCase(nil)
            .padding(.leading, 4)
    }
}

/// One project: its goal, Instructions, Files, and Memory tiles, recent chats, and a floating New chat button.
struct ProjectDetailView: View {
    let workspace: ChatWorkspace
    let configuration: OpenChatConfiguration
    let projectID: UUID
    let onOpenChat: () -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.chatBrand) private var brand
    @Environment(\.dismiss) private var dismiss
    @State private var files: [ChatAttachment] = []
    @State private var openSheet: ProjectSheet?
    @State private var isConfirmingDelete = false
    @State private var errorText: String?

    private enum ProjectSheet: String, Identifiable {
        case details, instructions, files, memory
        var id: String { rawValue }
    }

    private var project: ChatProject? {
        workspace.projects.first { $0.id == projectID }
    }

    var body: some View {
        Group {
            if let project {
                content(project)
            } else {
                ContentUnavailableView("Project Deleted", systemImage: "folder.badge.minus")
            }
        }
        .background(theme.canvasColor.ignoresSafeArea())
        .navigationTitle(project?.name ?? "Project")
        .openChatInlineNavigationTitle()
        .toolbar {
            if let project {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        var updated = project
                        updated.isPinned.toggle()
                        workspace.send(.updateProject(updated))
                    } label: {
                        Label(project.isPinned ? "Unpin" : "Pin", systemImage: project.isPinned ? "pin.fill" : "pin")
                    }
                    Menu {
                        Button { openSheet = .details } label: { Label("Edit details", systemImage: "square.and.pencil") }
                        Button {
                            workspace.send(.archiveProject(project.id, !project.isArchived))
                        } label: {
                            Label(project.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox")
                        }
                        Button(role: .destructive) { isConfirmingDelete = true } label: { Label("Delete", systemImage: "trash") }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
        }
        .task { reloadFiles() }
        .sheet(item: $openSheet) { sheet in
            sheetContent(sheet)
                .openChatEnvironment(configuration)
        }
        .confirmationDialog("Delete this project?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                workspace.send(.deleteProject(projectID))
                dismiss()
            }
        } message: {
            Text("Its chats stay in your history.")
        }
    }

    private func content(_ project: ChatProject) -> some View {
        let chats = workspace.conversations(inProject: projectID)
        return List {
            Section {
                VStack(spacing: 12) {
                    Button { openSheet = .details } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(theme.secondaryTextColor)
                            Text(project.instructions.isEmpty ? "Add what this project is for" : project.instructions)
                                .font(theme.bodyFont)
                                .foregroundStyle(project.instructions.isEmpty ? theme.mutedTextColor : theme.secondaryTextColor)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(16)
                        .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 10) {
                        tile("Instructions", systemImage: "list.bullet.rectangle") { openSheet = .instructions }
                        tile(filesTitle, systemImage: "doc.on.doc") { openSheet = .files }
                        tile("Memory", systemImage: "brain") { openSheet = .memory }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }

            Section {
                ForEach(chats) { conversation in
                    Button {
                        workspace.send(.selectSession(conversation.id))
                        onOpenChat()
                    } label: {
                        ListRowLabel(title: conversation.title, detail: ShortDate.text(for: conversation.updatedAt))
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                }
                if chats.isEmpty {
                    Text("Chats in this project show up here.")
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } header: {
                ListSectionHeader(title: "Recents")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaBar(edge: .bottom, alignment: .trailing) {
            PrimaryCircleButton(systemImage: "plus", size: 56, accessibilityLabel: "New chat in this project") {
                workspace.send(.newSession(projectID: projectID))
                onOpenChat()
            }
            .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
            .padding(.trailing, 20)
            .padding(.bottom, 8)
        }
    }

    private var filesTitle: String {
        guard configuration.projectFiles != nil else { return "Files" }
        return files.count == 1 ? "1 file" : "\(files.count) files"
    }

    private func tile(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 19))
                Text(title)
                    .font(theme.bodyFont(size: 15))
                    .lineLimit(1)
            }
            .foregroundStyle(theme.primaryTextColor)
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ProjectSheet) -> some View {
        switch sheet {
        case .details:
            if let project {
                ProjectDetailsSheet(title: "Edit details", name: project.name, goal: project.instructions) { name, goal in
                    var updated = project
                    updated.name = name
                    updated.instructions = goal
                    workspace.send(.updateProject(updated))
                }
            }
        case .instructions:
            if let project {
                ProjectInstructionsSheet(instructions: project.instructions) { text in
                    var updated = project
                    updated.instructions = text
                    workspace.send(.updateProject(updated))
                }
                .presentationDetents([.medium, .large])
            }
        case .files:
            ProjectFilesSheet(configuration: configuration, files: files, errorText: errorText, onAdd: { attachments in
                Task { await add(attachments) }
            }, onRemove: { file in
                Task { await remove(file) }
            })
            .presentationDetents([.medium, .large])
        case .memory:
            OpenChatSheet(title: "Memory") {
                OpenChatSheetSection {
                    OpenChatSheetRow(systemImage: "brain", title: "Memory", subtitle: memoryText)
                }
            }
            .presentationDetents([.medium])
        }
    }

    private var memoryText: String {
        guard configuration.features.memory else { return "Memory isn't set up in this app." }
        return configuration.preferences.isMemoryEnabled
            ? "On. \(brand.assistantName) can use details from chats in this project."
            : "Off. Turn it on in More."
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

/// Name and goal for a new or existing project, confirmed from the toolbar.
struct ProjectDetailsSheet: View {
    let title: String
    var name = ""
    var goal = ""
    let onSave: (_ name: String, _ goal: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draftName = ""
    @State private var draftGoal = ""
    @State private var hasLoaded = false

    private var trimmedName: String { draftName.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        OpenChatSheet(title: title) {
            SheetTextInput(label: "What are you working on?", prompt: "Name your project", text: $draftName)
            SheetTextInput(label: "What are you trying to achieve?", prompt: "Describe your project, goals, or subject", text: $draftGoal, lineLimit: 3...10)
        } trailing: {
            Button(role: .confirm) {
                onSave(trimmedName, draftGoal.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            }
            .disabled(trimmedName.isEmpty)
        }
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            draftName = name
            draftGoal = goal
        }
    }
}

/// Instructions added to every chat in a project.
struct ProjectInstructionsSheet: View {
    let instructions: String
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.chatBrand) private var brand
    @State private var draft = ""
    @State private var hasLoaded = false

    var body: some View {
        OpenChatSheet(title: "Instructions") {
            SheetTextInput(label: "Added to every chat in this project", prompt: "How should \(brand.assistantName) work in this project?", text: $draft, lineLimit: 6...20)
        } trailing: {
            Button(role: .confirm) {
                onSave(draft.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            }
        }
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            draft = instructions
        }
    }
}

/// A project's files with Add and Remove.
struct ProjectFilesSheet: View {
    let configuration: OpenChatConfiguration
    let files: [ChatAttachment]
    let errorText: String?
    let onAdd: ([ChatAttachment]) -> Void
    let onRemove: (ChatAttachment) -> Void

    @Environment(\.chatTheme) private var theme
    @State private var isImportingFile = false
    @State private var isTakingPhoto = false
    @State private var isAddingText = false
    #if os(iOS)
    @State private var isChoosingPhoto = false
    @State private var photoItems: [PhotosPickerItem] = []
    #endif

    var body: some View {
        OpenChatSheet(title: "Files") {
            if configuration.projectFiles == nil {
                OpenChatSheetSection {
                    OpenChatSheetRow(systemImage: "doc", title: "Project files aren't available in this app.")
                }
            } else {
                OpenChatSheetSection(footer: errorText) {
                    if files.isEmpty {
                        OpenChatSheetRow(title: "No files yet.")
                    }
                    ForEach(files, id: \.id) { file in
                        OpenChatSheetRow(systemImage: file.kind == .image ? "photo" : "doc", title: file.filename) {
                            Button {
                                onRemove(file)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(theme.mutedTextColor)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(file.filename)")
                        }
                    }
                }
            }
        } trailing: {
            if configuration.projectFiles != nil {
                Menu {
                    Button { isTakingPhoto = true } label: { Label("Take photo", systemImage: "camera") }
                    #if os(iOS)
                    Button { isChoosingPhoto = true } label: { Label("Choose photo", systemImage: "photo.on.rectangle") }
                    #endif
                    Button { isImportingFile = true } label: { Label("Choose file", systemImage: "doc") }
                    Button { isAddingText = true } label: { Label("Add text", systemImage: "text.alignleft") }
                } label: {
                    Label("Add files", systemImage: "plus")
                }
                .menuOrder(.fixed)
            }
        }
        .fileImporter(isPresented: $isImportingFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { onAdd(await AttachmentLoader.load(urls)) }
        }
        .sheet(isPresented: $isTakingPhoto) {
            InlineCameraDrawer(samplePhoto: configuration.previewPhotos.first, height: 520) { attachment in
                isTakingPhoto = false
                onAdd([attachment])
            } onClose: {
                isTakingPhoto = false
            }
            .openChatEnvironment(configuration)
            .presentationDetents([.large])
        }
        .sheet(isPresented: $isAddingText) {
            AddProjectTextSheet { attachment in onAdd([attachment]) }
                .openChatEnvironment(configuration)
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
                onAdd(attachments)
            }
        }
        #endif
    }
}

/// Adds a text note to a project as a plain-text file.
struct AddProjectTextSheet: View {
    let onAdd: (ChatAttachment) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var noteText = ""

    var body: some View {
        OpenChatSheet(title: "Add text") {
            SheetTextInput(label: "Title", prompt: "Meeting notes", text: $title)
            SheetTextInput(label: "Text", prompt: "Paste or type text", text: $noteText, lineLimit: 6...16)
        } trailing: {
            Button(role: .confirm) {
                let name = ArtifactExport.sanitizedFilename(title.isEmpty ? "Note" : title)
                onAdd(ChatAttachment(kind: .file, filename: name + ".txt", mimeType: "text/plain", data: Data(noteText.utf8)))
                dismiss()
            }
            .disabled(noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
