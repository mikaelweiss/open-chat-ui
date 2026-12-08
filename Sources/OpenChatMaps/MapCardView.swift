import CoreLocation
import Foundation
import MapKit
import SwiftUI
import OpenChatUI

extension GeoCoordinate {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

extension MapCameraPosition {
    static func fitting(_ payload: MapPayload) -> MapCameraPosition {
        guard let region = MapRegionMath.region(for: payload) else { return .automatic }
        return .region(MKCoordinateRegion(
            center: region.center.clCoordinate,
            span: MKCoordinateSpan(latitudeDelta: region.spanDegrees, longitudeDelta: region.spanDegrees)
        ))
    }
}

/// A map preview with pins, a title, and a place count. Tap to open a larger interactive map.
public struct MapCardView: View {
    public let payload: MapPayload
    public let context: any CapabilityViewContext

    @Environment(\.chatTheme) private var theme
    @Environment(\.openURL) private var openURL

    public init(payload: MapPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    private var pins: [MapPayload.Pin] {
        payload.pins.filter { $0.coordinate.isValid }
    }

    public var body: some View {
        CapabilityCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: expand) {
                    Map(initialPosition: .fitting(payload), interactionModes: []) {
                        ForEach(pins) { pin in
                            Marker(pin.title, coordinate: pin.coordinate.clCoordinate)
                                .tint(theme.accentColor)
                        }
                    }
                    .mapStyle(.standard(pointsOfInterest: .excludingAll))
                    .frame(height: 190)
                    .allowsHitTesting(false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open a larger map")

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(payload.title)
                            .font(theme.bodyFont.weight(.semibold))
                            .foregroundStyle(theme.primaryTextColor)
                            .lineLimit(1)
                        Text(PlaceText.countLabel(pins.count))
                            .font(theme.captionFont)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    Spacer(minLength: 8)
                    if pins.count == 1, let pin = pins.first {
                        CapabilityPillButton("Open in Maps", systemImage: "arrow.up.right", style: .subtle) {
                            open(pin)
                        }
                    } else {
                        CapabilityPillButton("View map", style: .subtle, action: expand)
                    }
                }
                .padding(14)
            }
        }
    }

    private func expand() {
        context.presentSheet(
            title: payload.title,
            content: AnyView(MapDetailView(payload: payload).environment(\.chatTheme, context.theme))
        )
    }

    private func open(_ pin: MapPayload.Pin) {
        if let url = PlaceText.appleMapsURL(name: pin.title, coordinate: pin.coordinate) {
            openURL(url)
        }
    }
}

/// The larger map in a sheet: pan, zoom, and a row per pin that opens Apple Maps.
struct MapDetailView: View {
    let payload: MapPayload

    @Environment(\.chatTheme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var position: MapCameraPosition = .automatic

    private var pins: [MapPayload.Pin] {
        payload.pins.filter { $0.coordinate.isValid }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Map(position: $position) {
                ForEach(pins) { pin in
                    Marker(pin.title, coordinate: pin.coordinate.clCoordinate)
                        .tint(theme.accentColor)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .frame(height: 360)
            .clipShape(RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous))
            .onAppear { position = .fitting(payload) }

            VStack(spacing: 0) {
                ForEach(Array(pins.enumerated()), id: \.element.id) { index, pin in
                    if index > 0 {
                        Rectangle().fill(theme.hairlineColor).frame(height: 1)
                    }
                    Button {
                        if let url = PlaceText.appleMapsURL(name: pin.title, coordinate: pin.coordinate) {
                            openURL(url)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(theme.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pin.title)
                                    .font(theme.bodyFont)
                                    .foregroundStyle(theme.primaryTextColor)
                                if let subtitle = pin.subtitle, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(theme.captionFont)
                                        .foregroundStyle(theme.secondaryTextColor)
                                }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.mutedTextColor)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens in Apple Maps")
                }
            }
            .background(theme.cardFillColor, in: RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous)
                    .strokeBorder(theme.hairlineColor, lineWidth: 1)
            )
        }
    }
}
