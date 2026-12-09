import Foundation
import SwiftUI
import OpenChatUI

extension CapabilityViewRegistry {
    /// Registers the inline widget, artifact preview, full-screen viewer, and file card renderers.
    ///
    /// Returns the capabilities to pass to `OpenChatConfiguration.capabilities`:
    /// `ArtifactsCapability`, `WidgetsCapability`, and `FilesCapability`.
    @discardableResult
    public func registerArtifacts() -> [any ChatCapability] {
        registerArtifactRenderer(
            inlineWidget: { artifact, context in
                AnyView(InlineWidgetCardView(artifact: artifact, context: context))
            },
            artifactPreview: { artifact, context in
                AnyView(ArtifactCardView(artifact: artifact, context: context))
            },
            fullScreen: { artifact, context, dismiss in
                AnyView(ArtifactViewerSheet(artifact: artifact, context: context, dismiss: dismiss))
            },
            fileCard: { artifact, _ in
                AnyView(FileCardView(artifact: artifact))
            }
        )
        return [ArtifactsCapability(), WidgetsCapability(), FilesCapability()]
    }
}
