import Foundation
import SwiftUI
import OpenChatUI

/// A dark card listing curated places: photo, name, description, and highlights such as
/// `"Fall colors · Seasonal road"`. Tapping a place opens its website or Apple Maps.
public struct PlaceListCardView: View {
    public let payload: PlaceListPayload
    public let context: any CapabilityViewContext

    @Environment(\.chatTheme) private var theme
    @Environment(\.openURL) private var openURL

    public init(payload: PlaceListPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    public var body: some View {
        CapabilityCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                CapabilityCardHeader(systemImage: "mappin.and.ellipse", title: payload.title, subtitle: PlaceText.countLabel(payload.places.count))
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                ForEach(Array(payload.places.enumerated()), id: \.element.id) { index, place in
                    if index > 0 {
                        Rectangle()
                            .fill(theme.hairlineColor)
                            .frame(height: 1)
                            .padding(.leading, 16)
                    }
                    PlaceRow(place: place, index: index + 1) {
                        open(place)
                    }
                }
            }
            .padding(.bottom, 6)
        }
    }

    private func open(_ place: PlaceListPayload.Place) {
        if let website = place.websiteURL {
            openURL(website)
        } else if place.coordinate != nil || place.address != nil,
                  let url = PlaceText.appleMapsURL(name: place.name, coordinate: place.coordinate, address: place.address) {
            openURL(url)
        }
    }
}

struct PlaceRow: View {
    let place: PlaceListPayload.Place
    let index: Int
    let onOpen: () -> Void

    @Environment(\.chatTheme) private var theme

    private var canOpen: Bool {
        place.websiteURL != nil || place.coordinate != nil || place.address != nil
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: 12) {
                thumbnail
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name)
                        .font(theme.bodyFont.weight(.semibold))
                        .foregroundStyle(theme.primaryTextColor)
                        .lineLimit(2)
                    if let summary = place.summary, !summary.isEmpty {
                        Text(summary)
                            .font(theme.bodyFont(size: theme.typography.bodySize - 2))
                            .foregroundStyle(theme.secondaryTextColor)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let tags = PlaceText.tagLine(for: place) {
                        Text(tags)
                            .font(theme.captionFont)
                            .foregroundStyle(theme.mutedTextColor)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if canOpen {
                    Image(systemName: place.websiteURL != nil ? "arrow.up.right" : "map")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.mutedTextColor)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canOpen)
        .accessibilityElement(children: .combine)
        .accessibilityHint(place.websiteURL != nil ? "Opens the website" : (canOpen ? "Opens in Apple Maps" : ""))
    }

    @ViewBuilder private var thumbnail: some View {
        if place.imageURL != nil {
            CapabilityRemoteImage(url: place.imageURL, placeholderSymbol: "mappin")
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Text("\(index)")
                .font(theme.bodyFont.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
                .frame(width: 32, height: 32)
                .background(theme.cardInsetColor, in: Circle())
                .accessibilityHidden(true)
        }
    }
}
