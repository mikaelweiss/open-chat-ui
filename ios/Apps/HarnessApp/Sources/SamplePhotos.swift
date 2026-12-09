import SwiftUI
import UIKit
import OpenChatUI

/// Sample photos drawn at launch so the Photos drawer looks real on a fresh Simulator.
@MainActor
enum SamplePhotos {
    private struct Scene {
        let id: String
        let title: String
        let symbol: String
        let colors: [Color]
        let symbolColor: Color
    }

    private static let scenes: [Scene] = [
        Scene(id: "sample-beach", title: "Beach", symbol: "beach.umbrella.fill", colors: [Color(red: 0.36, green: 0.73, blue: 0.93), Color(red: 0.96, green: 0.86, blue: 0.62)], symbolColor: Color(red: 0.93, green: 0.38, blue: 0.32)),
        Scene(id: "sample-mountains", title: "Mountains", symbol: "mountain.2.fill", colors: [Color(red: 0.98, green: 0.62, blue: 0.45), Color(red: 0.35, green: 0.30, blue: 0.55)], symbolColor: Color(red: 0.16, green: 0.15, blue: 0.28)),
        Scene(id: "sample-forest", title: "Forest", symbol: "tree.fill", colors: [Color(red: 0.62, green: 0.82, blue: 0.58), Color(red: 0.12, green: 0.35, blue: 0.24)], symbolColor: Color(red: 0.07, green: 0.22, blue: 0.14)),
        Scene(id: "sample-city", title: "City at night", symbol: "building.2.fill", colors: [Color(red: 0.10, green: 0.12, blue: 0.30), Color(red: 0.55, green: 0.30, blue: 0.60)], symbolColor: Color(red: 0.98, green: 0.84, blue: 0.45)),
        Scene(id: "sample-snow", title: "Snow day", symbol: "snowflake", colors: [Color(red: 0.86, green: 0.93, blue: 0.99), Color(red: 0.55, green: 0.70, blue: 0.88)], symbolColor: .white),
        Scene(id: "sample-desert", title: "Desert", symbol: "sun.max.fill", colors: [Color(red: 0.99, green: 0.80, blue: 0.45), Color(red: 0.85, green: 0.45, blue: 0.25)], symbolColor: Color(red: 1.0, green: 0.95, blue: 0.75)),
        Scene(id: "sample-lake", title: "Lake", symbol: "sailboat.fill", colors: [Color(red: 0.70, green: 0.86, blue: 0.95), Color(red: 0.18, green: 0.42, blue: 0.62)], symbolColor: .white),
        Scene(id: "sample-garden", title: "Garden", symbol: "camera.macro", colors: [Color(red: 0.98, green: 0.78, blue: 0.84), Color(red: 0.45, green: 0.66, blue: 0.40)], symbolColor: Color(red: 0.92, green: 0.30, blue: 0.48)),
        Scene(id: "sample-stars", title: "Night sky", symbol: "moon.stars.fill", colors: [Color(red: 0.05, green: 0.06, blue: 0.16), Color(red: 0.20, green: 0.18, blue: 0.42)], symbolColor: Color(red: 0.96, green: 0.92, blue: 0.70))
    ]

    static func make() -> [PreviewPhotoSample] {
        scenes.compactMap { scene in
            let renderer = ImageRenderer(content: SceneView(scene: scene))
            renderer.scale = 2
            guard let data = renderer.uiImage?.pngData() else { return nil }
            return PreviewPhotoSample(id: scene.id, title: scene.title, data: data, mimeType: "image/png")
        }
    }

    private struct SceneView: View {
        let scene: Scene

        var body: some View {
            ZStack {
                LinearGradient(colors: scene.colors, startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color.white.opacity(0.35), .clear], center: .topLeading, startRadius: 10, endRadius: 320)
                Image(systemName: scene.symbol)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 170, height: 170)
                    .foregroundStyle(scene.symbolColor)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            }
            .frame(width: 400, height: 400)
        }
    }
}
