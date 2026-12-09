import Foundation
import SwiftUI
import OpenChatUI

/// Current conditions over a sky gradient, with an hourly forecast strip.
public struct WeatherCardView: View {
    public let payload: WeatherPayload
    public let context: any CapabilityViewContext

    @Environment(\.chatTheme) private var theme

    public init(payload: WeatherPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    private var sky: WeatherSky { WeatherSky(symbolName: payload.current.symbolName) }

    private var gradient: LinearGradient {
        let stops = sky.gradient(for: theme)
        return LinearGradient(
            colors: [Color(chatColor: stops.top), Color(chatColor: stops.bottom)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public var body: some View {
        CapabilityCard(padding: 0) {
            VStack(alignment: .leading, spacing: 16) {
                currentConditions
                if !payload.hourly.isEmpty {
                    CardHairline()
                    hourlyStrip
                }
                if let attribution = payload.attribution, !attribution.isEmpty {
                    Text(attribution)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryTextColor)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(gradient)
        }
    }

    private var currentConditions: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 11))
                    Text(payload.locationName)
                        .font(theme.bodyFont.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(theme.primaryTextColor)
                Text(WeatherText.temperature(payload.current.temperature))
                    .font(theme.bodyFont(size: 56, weight: .light))
                    .foregroundStyle(theme.primaryTextColor)
                    .accessibilityLabel("\(Int(payload.current.temperature.rounded())) degrees")
                Text(payload.current.condition)
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                if let highLow = WeatherText.highLow(payload.current) {
                    Text(highLow)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryTextColor)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: payload.current.symbolName)
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 40))
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var hourlyStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                ForEach(Array(payload.hourly.enumerated()), id: \.offset) { index, hour in
                    VStack(spacing: 8) {
                        Group {
                            if index == 0 {
                                Text("Now")
                            } else {
                                Text(hour.date, format: .dateTime.hour())
                            }
                        }
                        .font(theme.captionFont.weight(.semibold))
                        .foregroundStyle(theme.secondaryTextColor)
                        Image(systemName: hour.symbolName)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 18))
                            .frame(height: 22)
                        Text(WeatherText.temperature(hour.temperature))
                            .font(theme.bodyFont(size: 15, weight: .medium))
                            .foregroundStyle(theme.primaryTextColor)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
