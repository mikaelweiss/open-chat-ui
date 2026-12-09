import SwiftUI

public enum ComposerPlusAction: String, Sendable, Hashable, CaseIterable {
    case camera
    case photos
    case files
    case project
    case connectors
    case skills
    case more

    public var title: String {
        switch self {
        case .camera: return "Camera"
        case .photos: return "Photos"
        case .files: return "Files"
        case .project: return "Project"
        case .connectors: return "Connectors"
        case .skills: return "Skills"
        case .more: return "More"
        }
    }

    public var systemImage: String {
        switch self {
        case .camera: return "camera"
        case .photos: return "photo.on.rectangle"
        case .files: return "paperclip"
        case .project: return "folder"
        case .connectors: return "point.3.connected.trianglepath.dotted"
        case .skills: return "sparkles"
        case .more: return "slider.horizontal.3"
        }
    }
}

/// The composer's `+` menu: Camera, Photos, Files, Project, then Connectors, Skills, More.
struct ComposerPlusMenu: View {
    let canUseProjects: Bool
    let onSelect: (ComposerPlusAction) -> Void

    @Environment(\.chatTheme) private var theme

    var body: some View {
        Menu {
            item(.camera)
            item(.photos)
            item(.files)
            item(.project)
                .disabled(!canUseProjects)
            Divider()
            item(.connectors)
            item(.skills)
            item(.more)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(theme.primaryTextColor)
                .frame(width: 36, height: 36)
                .background(theme.hairlineColor, in: Circle())
                .contentShape(Circle())
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Add")
    }

    private func item(_ action: ComposerPlusAction) -> some View {
        Button {
            onSelect(action)
        } label: {
            Label(action.title, systemImage: action.systemImage)
        }
    }
}
