import Foundation
import SwiftUI
import OpenChatUI

/// Horizontal row of image tiles with source domains. Tapping one opens a zoomable full-screen lightbox.
public struct ImageCarouselCardView: View {
    public let payload: ImageCarouselPayload
    public let context: any CapabilityViewContext

    @State private var lightbox: LightboxSelection?
    @Environment(\.chatTheme) private var theme

    public init(payload: ImageCarouselPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    struct LightboxSelection: Identifiable {
        let index: Int
        var id: Int { index }
    }

    public var body: some View {
        CapabilityCard(padding: 0) {
            VStack(alignment: .leading, spacing: 12) {
                if let title = payload.title, !title.isEmpty {
                    CapabilityCardHeader(
                        systemImage: "photo.on.rectangle",
                        title: title,
                        subtitle: CardText.count(payload.images.count, "image", "images")
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(payload.images.enumerated()), id: \.element.id) { index, image in
                            Button {
                                lightbox = LightboxSelection(index: index)
                            } label: {
                                tile(image)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(image.altText ?? image.caption ?? "Image \(index + 1)")
                            .accessibilityHint("Opens the image full screen.")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, (payload.title ?? "").isEmpty ? 16 : 0)
                }
                .padding(.bottom, 16)
            }
        }
        .cardFullScreenCover(item: $lightbox) { selection in
            ImageLightbox(images: payload.images, initialIndex: selection.index)
                .environment(\.chatTheme, theme)
        }
    }

    private func tile(_ image: ImageCarouselPayload.Image) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CapabilityRemoteImage(url: image.url)
                .frame(width: 220, height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let caption = image.caption, !caption.isEmpty {
                Text(caption)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineLimit(1)
            }
            Text(CardText.domain(of: image.sourceURL ?? image.url))
                .font(theme.captionFont)
                .foregroundStyle(theme.mutedTextColor)
                .lineLimit(1)
        }
        .frame(width: 220, alignment: .leading)
    }
}

/// Full-screen image viewer: swipe between images, pinch or double-tap to zoom.
struct ImageLightbox: View {
    let images: [ImageCarouselPayload.Image]
    @State private var selection: Int

    @Environment(\.chatTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    init(images: [ImageCarouselPayload.Image], initialIndex: Int) {
        self.images = images
        _selection = State(initialValue: min(max(initialIndex, 0), max(images.count - 1, 0)))
    }

    var body: some View {
        ZStack {
            theme.canvasColor.ignoresSafeArea()
            pager
            VStack {
                HStack {
                    Spacer()
                    GlassEffectContainer {
                        GlassCircleButton(systemImage: "xmark", size: 40, accessibilityLabel: "Close") {
                            dismiss()
                        }
                    }
                }
                .padding(16)
                Spacer()
                if images.indices.contains(selection) {
                    caption(for: images[selection])
                        .padding(16)
                }
            }
        }
    }

    @ViewBuilder private var pager: some View {
        #if os(iOS)
        TabView(selection: $selection) {
            ForEach(Array(images.enumerated()), id: \.element.id) { index, image in
                ZoomableImage(url: image.url)
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
        #else
        if images.indices.contains(selection) {
            ZoomableImage(url: images[selection].url)
        }
        #endif
    }

    private func caption(for image: ImageCarouselPayload.Image) -> some View {
        VStack(spacing: 4) {
            if let caption = image.caption, !caption.isEmpty {
                Text(caption)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .multilineTextAlignment(.center)
            }
            Text(CardText.domain(of: image.sourceURL ?? image.url))
                .font(theme.captionFont)
                .foregroundStyle(theme.secondaryTextColor)
        }
        .frame(maxWidth: .infinity)
    }
}

/// An image that zooms with a pinch and resets with a double tap.
struct ZoomableImage: View {
    let url: URL

    @State private var scale: CGFloat = 1
    @State private var settledScale: CGFloat = 1

    var body: some View {
        CapabilityRemoteImage(url: url, contentMode: .fit)
            .scaleEffect(scale)
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        scale = min(max(settledScale * value.magnification, 1), 5)
                    }
                    .onEnded { _ in
                        settledScale = scale
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappy) {
                    scale = scale > 1 ? 1 : 2.5
                    settledScale = scale
                }
            }
            .accessibilityAddTraits(.isImage)
            .accessibilityHint("Double-tap to zoom.")
    }
}
