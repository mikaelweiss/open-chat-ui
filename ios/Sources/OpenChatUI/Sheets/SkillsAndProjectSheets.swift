import Foundation
import SwiftUI

/// "Skills" sheet: searchable list; each row opens a detail sheet with "Add to message".
struct SkillsSheet: View {
    let session: ChatSession

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selectedSkill: ChatSkill?

    private var skills: [ChatSkill] {
        let all = session.configuration.skills
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(needle) || $0.summary.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        SheetScaffold(title: "Skills") {
            SheetSearchField(prompt: "Search skills", text: $query)
            if session.configuration.skills.isEmpty {
                SheetSection {
                    SheetRow(title: "No skills are set up in this app.")
                }
            } else if skills.isEmpty {
                SheetSection {
                    SheetRow(title: "No skills match your search.")
                }
            } else {
                SheetSection {
                    ForEach(Array(skills.enumerated()), id: \.element.id) { index, skill in
                        if index > 0 { SheetDivider() }
                        Button {
                            selectedSkill = skill
                        } label: {
                            SheetRow(systemImage: "sparkles", title: skill.name, subtitle: skill.summary) {
                                if skill.isEnabled {
                                    Text("Added")
                                        .font(theme.captionFont)
                                        .foregroundStyle(theme.mutedTextColor)
                                } else {
                                    DisclosureChevron()
                                }
                            }
                        }
                        .buttonStyle(.plain)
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

struct SkillDetailSheet: View {
    let skill: ChatSkill
    let isAdded: Bool
    let onToggle: (Bool) -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        SheetScaffold(title: skill.name) {
            Text(SkillChip.slug(for: skill))
                .font(theme.captionFont.weight(.medium))
                .foregroundStyle(theme.accentColor)
                .padding(.horizontal, 4)
            Text(skill.summary)
                .font(theme.bodyFont)
                .foregroundStyle(theme.primaryTextColor)
                .padding(.horizontal, 4)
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
        SheetScaffold(title: currentProjectID == nil ? "Add to project" : "Change project") {
            SheetSearchField(prompt: "Search projects", text: $query)

            SheetSection {
                Button {
                    isCreating = true
                } label: {
                    SheetRow(systemImage: "plus", title: "Create a project")
                }
                .buttonStyle(.plain)
            }

            if !projects.isEmpty {
                SheetSection("Projects") {
                    ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                        if index > 0 { SheetDivider() }
                        Button {
                            onSelect(project.id)
                            dismiss()
                        } label: {
                            SheetRow(systemImage: "folder", title: project.name) {
                                SelectionCheckmark(isSelected: project.id == currentProjectID)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if !workspace.activeProjects.isEmpty {
                SheetSection {
                    SheetRow(title: "No projects match your search.")
                }
            }

            if currentProjectID != nil {
                SheetSection {
                    Button {
                        onSelect(nil)
                        dismiss()
                    } label: {
                        SheetRow(systemImage: "folder.badge.minus", title: "Remove from project")
                    }
                    .buttonStyle(.plain)
                }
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

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var goal = ""

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        SheetScaffold(title: "New project") {
            SheetTextInput(label: "What are you working on?", prompt: "Project name", text: $name)
            SheetTextInput(
                label: "What are you trying to achieve?",
                prompt: "Describe your goal, the audience, and anything to keep in mind.",
                text: $goal,
                lineLimit: 4...10
            )
            SheetPrimaryButton(title: "Create project", isEnabled: !trimmedName.isEmpty) {
                onCreate(trimmedName, goal.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            }
        }
    }
}
