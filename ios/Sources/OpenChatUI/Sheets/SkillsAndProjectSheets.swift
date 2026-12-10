import Foundation
import SwiftUI

/// "Skills" sheet: each skill as "/slug" with its description. Tapping one adds it to the message;
/// the info button shows details. Search sits at the bottom.
struct SkillsSheet: View {
    let session: ChatSession

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selectedSkill: ChatSkill?

    private var skills: [ChatSkill] {
        SkillMatcher.matches(query, in: session.configuration.skills)
    }

    var body: some View {
        OpenChatSheet(title: "Skills", search: $query, searchPrompt: "Search", searchAtBottom: true) {
            if session.configuration.skills.isEmpty {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: "No skills are set up in this app.")
                }
            } else if skills.isEmpty {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: "No skills match your search.")
                }
            } else {
                OpenChatSheetSection {
                    ForEach(skills, id: \.id) { skill in
                        SkillRow(skill: skill, onSelect: {
                            session.send(.setSkillEnabled(id: skill.id, enabled: true))
                            dismiss()
                        }, onInfo: {
                            selectedSkill = skill
                        })
                    }
                }
            }
        }
        .sheet(item: $selectedSkill) { skill in
            SkillDetailSheet(
                skill: skill,
                isAdded: session.configuration.skills.first { $0.id == skill.id }?.isEnabled ?? false,
                onToggle: { enabled in
                    session.send(.setSkillEnabled(id: skill.id, enabled: enabled))
                    selectedSkill = nil
                    if enabled { dismiss() }
                }
            )
            .environment(\.chatTheme, theme)
            .presentationDetents([.medium])
        }
    }
}

/// "/slug", a two-line description, and an info button.
struct SkillRow: View {
    let skill: ChatSkill
    let onSelect: () -> Void
    var onInfo: (() -> Void)?

    @Environment(\.chatTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(SkillChip.slug(for: skill))
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                    Text(skill.summary)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(skill.isEnabled ? "Already added" : "Adds it to your message")
            if let onInfo {
                Button(action: onInfo) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 17))
                        .foregroundStyle(theme.mutedTextColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("About \(skill.name)")
            }
        }
        .padding(.vertical, 4)
    }
}

/// Matches skills by slug, name, or description, for search and "/" suggestions.
enum SkillMatcher {
    static func matches(_ query: String, in skills: [ChatSkill]) -> [ChatSkill] {
        let needle = query.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !needle.isEmpty else { return skills }
        return skills.filter {
            SkillChip.slug(for: $0).localizedCaseInsensitiveContains(needle)
                || $0.name.localizedCaseInsensitiveContains(needle)
                || $0.summary.localizedCaseInsensitiveContains(needle)
        }
    }

    /// The "/query" being typed at the end of a draft, if any, without the slash.
    static func slashQuery(in draft: String) -> String? {
        guard let token = draft.split(separator: " ", omittingEmptySubsequences: false).last,
              token.hasPrefix("/"), !token.contains("\n") else { return nil }
        return String(token.dropFirst())
    }
}

struct SkillDetailSheet: View {
    let skill: ChatSkill
    let isAdded: Bool
    let onToggle: (Bool) -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        OpenChatSheet(title: skill.name) {
            OpenChatSheetSection {
                VStack(alignment: .leading, spacing: 6) {
                    Text(SkillChip.slug(for: skill))
                        .font(theme.captionFont.weight(.medium))
                        .foregroundStyle(theme.accentColor)
                    Text(skill.summary)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                }
                .padding(.vertical, 4)
            }
            if isAdded {
                SheetPrimaryButton(title: "Remove from message", systemImage: "minus") { onToggle(false) }
            } else {
                SheetPrimaryButton(title: "Add to message", systemImage: "plus") { onToggle(true) }
            }
        }
    }
}

/// "Add to project" / "Change project": searchable project list plus "Create a project".
struct ProjectPickerSheet: View {
    let workspace: ChatWorkspace
    let currentProjectID: UUID?
    let onSelect: (UUID?) -> Void

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var isCreating = false

    private var projects: [ChatProject] {
        let all = workspace.activeProjects.sorted { $0.updatedAt > $1.updatedAt }
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        OpenChatSheet(title: currentProjectID == nil ? "Add to project" : "Change project", search: $query, searchPrompt: "Search projects") {
            if projects.isEmpty {
                OpenChatSheetSection {
                    OpenChatSheetRow(title: workspace.activeProjects.isEmpty ? "No projects yet. Create one with +." : "No projects match your search.")
                }
            } else {
                OpenChatSheetSection {
                    ForEach(projects, id: \.id) { project in
                        Button {
                            onSelect(project.id)
                            dismiss()
                        } label: {
                            OpenChatSheetRow(systemImage: "folder", title: project.name) {
                                HStack(spacing: 10) {
                                    Text(ShortDate.text(for: project.updatedAt))
                                        .font(theme.captionFont)
                                        .foregroundStyle(theme.mutedTextColor)
                                    SelectionCheckmark(isSelected: project.id == currentProjectID)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } trailing: {
            Button {
                isCreating = true
            } label: {
                Label("Create a project", systemImage: "plus")
            }
        }
        .sheet(isPresented: $isCreating) {
            CreateProjectSheet { name, goal in
                Task {
                    await workspace.perform(.createProject(name: name, instructions: goal))
                    if let created = workspace.projects.last(where: { $0.name == name }) {
                        onSelect(created.id)
                    }
                    dismiss()
                }
            }
            .environment(\.chatTheme, theme)
            .presentationDetents([.large])
        }
    }
}

/// New project: "What are you working on?" and "What are you trying to achieve?".
struct CreateProjectSheet: View {
    let onCreate: (_ name: String, _ goal: String) -> Void

    var body: some View {
        ProjectDetailsSheet(title: "Create a project", onSave: onCreate)
    }
}
