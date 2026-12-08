import Charts
import Foundation
import SwiftUI
import OpenChatUI

/// Series colors derived from theme tokens: blue first, then the coral accent, then supporting hues.
enum ChartPalette {
    static func colors(for theme: ChatTheme) -> [Color] {
        let tokens = theme.colors
        let blue = tokens.userBubble.mixed(with: RGBAColor(red: 0.36, green: 0.6, blue: 0.98), amount: 0.9)
        let violet = tokens.userBubble.mixed(with: RGBAColor(red: 0.62, green: 0.5, blue: 0.95), amount: 0.85)
        let sand = tokens.accent.mixed(with: tokens.primaryText, amount: 0.5)
        return [
            Color(chatColor: blue),
            theme.accentColor,
            theme.successColor,
            Color(chatColor: violet),
            Color(chatColor: sand),
            theme.secondaryTextColor,
            Color(chatColor: blue.mixed(with: tokens.primaryText, amount: 0.45)),
            Color(chatColor: tokens.accent.mixed(with: tokens.canvas, amount: 0.35))
        ]
    }
}

/// A chart card: title, Swift Charts plot with grouped series, legend dots, and a touch tooltip.
public struct ChartCardView: View {
    public let payload: ChartPayload

    @Environment(\.chatTheme) private var theme
    @State private var selectedCategory: String?
    @State private var selectedX: Double?

    private let data: ChartData

    public init(payload: ChartPayload) {
        self.payload = payload
        self.data = ChartData(payload)
    }

    private var seriesColors: [Color] {
        let palette = ChartPalette.colors(for: theme)
        return data.seriesNames.indices.map { palette[$0 % palette.count] }
    }

    public var body: some View {
        CapabilityCard {
            VStack(alignment: .leading, spacing: 14) {
                CapabilityCardHeader(title: data.payload.title, subtitle: data.payload.subtitle)
                if data.isEmpty {
                    Text("There's no data to show.")
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                } else {
                    chart
                        .frame(height: 220)
                    if data.seriesNames.count > 1 {
                        legend
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(data.payload.title)
    }

    // MARK: Chart

    @ViewBuilder
    private var chart: some View {
        if data.usesNumericXAxis {
            styledChart.chartXSelection(value: $selectedX)
        } else {
            styledChart.chartXSelection(value: $selectedCategory)
        }
    }

    private var styledChart: some View {
        Chart {
            ForEach(data.payload.series) { series in
                ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                    marks(for: point, in: series)
                }
            }
            selectionRule
        }
        .chartForegroundStyleScale(domain: data.seriesNames, range: seriesColors)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks { _ in
                AxisValueLabel()
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(theme.hairlineColor)
                AxisValueLabel()
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
            }
        }
        .axisLabels(x: data.payload.xAxisLabel, y: data.payload.yAxisLabel, theme: theme)
    }

    @ChartContentBuilder
    private func marks(for point: ChartPayload.Point, in series: ChartPayload.Series) -> some ChartContent {
        let isDimmed = selectedCategory != nil && selectedCategory != point.label
        switch data.payload.kind {
        case .bar:
            BarMark(
                x: .value("Category", point.label),
                y: .value("Value", point.y)
            )
            .foregroundStyle(by: .value("Series", series.name))
            .position(by: .value("Series", series.name))
            .cornerRadius(4)
            .opacity(isDimmed ? 0.45 : 1)
        case .line:
            LineMark(
                x: .value("Category", point.label),
                y: .value("Value", point.y)
            )
            .foregroundStyle(by: .value("Series", series.name))
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            PointMark(
                x: .value("Category", point.label),
                y: .value("Value", point.y)
            )
            .foregroundStyle(by: .value("Series", series.name))
            .symbolSize(isDimmed ? 18 : 36)
        case .area:
            AreaMark(
                x: .value("Category", point.label),
                y: .value("Value", point.y)
            )
            .foregroundStyle(by: .value("Series", series.name))
            .interpolationMethod(.catmullRom)
            .opacity(0.35)
            LineMark(
                x: .value("Category", point.label),
                y: .value("Value", point.y)
            )
            .foregroundStyle(by: .value("Series", series.name))
            .interpolationMethod(.catmullRom)
        case .scatter:
            if data.usesNumericXAxis {
                PointMark(
                    x: .value("X", point.x ?? 0),
                    y: .value("Value", point.y)
                )
                .foregroundStyle(by: .value("Series", series.name))
                .symbolSize(48)
            } else {
                PointMark(
                    x: .value("Category", point.label),
                    y: .value("Value", point.y)
                )
                .foregroundStyle(by: .value("Series", series.name))
                .symbolSize(isDimmed ? 24 : 48)
            }
        }
    }

    @ChartContentBuilder
    private var selectionRule: some ChartContent {
        if data.usesNumericXAxis {
            if let selectedX, let nearest = data.nearestPoint(toX: selectedX), let x = nearest.point.x {
                RuleMark(x: .value("X", x))
                    .foregroundStyle(theme.mutedTextColor.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, spacing: 6, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        ChartTooltip(
                            title: nearest.point.label,
                            entries: [ChartData.Entry(series: nearest.series, value: nearest.point.y)],
                            colors: colorMap
                        )
                    }
            }
        } else if let selectedCategory, !data.entries(forCategory: selectedCategory).isEmpty {
            RuleMark(x: .value("Category", selectedCategory))
                .foregroundStyle(theme.mutedTextColor.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .annotation(position: .top, spacing: 6, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                    ChartTooltip(
                        title: selectedCategory,
                        entries: data.entries(forCategory: selectedCategory),
                        colors: colorMap
                    )
                }
        }
    }

    private var colorMap: [String: Color] {
        Dictionary(uniqueKeysWithValues: zip(data.seriesNames, seriesColors))
    }

    // MARK: Legend

    private var legend: some View {
        HStack(spacing: 16) {
            ForEach(Array(zip(data.seriesNames, seriesColors).enumerated()), id: \.offset) { _, item in
                HStack(spacing: 6) {
                    Circle()
                        .fill(item.1)
                        .frame(width: 8, height: 8)
                    Text(item.0)
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
    }
}

/// The popover shown while touching or dragging across the chart.
struct ChartTooltip: View {
    let title: String
    let entries: [ChartData.Entry]
    let colors: [String: Color]

    @Environment(\.chatTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                HStack(spacing: 6) {
                    Circle()
                        .fill(colors[entry.series] ?? theme.secondaryTextColor)
                        .frame(width: 6, height: 6)
                    if entries.count > 1 {
                        Text(entry.series)
                            .font(theme.captionFont)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    Text(ChartData.format(entry.value))
                        .font(theme.captionFont.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.primaryTextColor)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(theme.elevatedSurfaceColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.hairlineColor, lineWidth: 1)
        )
    }
}

extension View {
    /// Axis titles only when the payload has them, so an empty title never reserves space.
    @ViewBuilder
    fileprivate func axisLabels(x: String?, y: String?, theme: ChatTheme) -> some View {
        let xLabel = x?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let yLabel = y?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch (xLabel.isEmpty, yLabel.isEmpty) {
        case (true, true):
            self
        case (false, true):
            chartXAxisLabel(position: .bottom, alignment: .center) { axisTitle(xLabel, theme: theme) }
        case (true, false):
            chartYAxisLabel(position: .leading, alignment: .center) { axisTitle(yLabel, theme: theme) }
        case (false, false):
            chartXAxisLabel(position: .bottom, alignment: .center) { axisTitle(xLabel, theme: theme) }
                .chartYAxisLabel(position: .leading, alignment: .center) { axisTitle(yLabel, theme: theme) }
        }
    }
}

@MainActor
private func axisTitle(_ text: String, theme: ChatTheme) -> some View {
    Text(text)
        .font(theme.captionFont)
        .foregroundStyle(theme.mutedTextColor)
}
