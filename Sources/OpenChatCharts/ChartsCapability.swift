import Foundation
import OpenChatUI

/// Chart data prepared for display: invalid values dropped, categories in first-seen order.
public struct ChartData: Sendable, Hashable {
    public struct Entry: Sendable, Hashable {
        public var series: String
        public var value: Double
    }

    public static let maximumSeries = 8
    public static let maximumPointsPerSeries = 500

    public var payload: ChartPayload
    /// Category labels in the order they first appear across series.
    public var categories: [String]

    public init(_ payload: ChartPayload) {
        var cleaned = payload
        var seenNames: Set<String> = []
        cleaned.series = payload.series.prefix(Self.maximumSeries).compactMap { series in
            var series = series
            let name = series.name.trimmingCharacters(in: .whitespacesAndNewlines)
            series.name = name.isEmpty ? "Series \(seenNames.count + 1)" : name
            guard seenNames.insert(series.name).inserted else { return nil }
            series.points = Array(series.points.filter { $0.y.isFinite && ($0.x?.isFinite ?? true) }.prefix(Self.maximumPointsPerSeries))
            return series
        }
        self.payload = cleaned
        var seen: Set<String> = []
        categories = cleaned.series.flatMap(\.points).map(\.label).filter { seen.insert($0).inserted }
    }

    public var seriesNames: [String] { payload.series.map(\.name) }

    public var isEmpty: Bool { payload.series.allSatisfy { $0.points.isEmpty } }

    /// Scatter charts with an `x` on every point plot on a numeric axis; everything else is categorical.
    public var usesNumericXAxis: Bool {
        payload.kind == .scatter && !isEmpty && payload.series.allSatisfy { $0.points.allSatisfy { $0.x != nil } }
    }

    /// Values for one category across every series, in series order. Used by the touch tooltip.
    public func entries(forCategory label: String) -> [Entry] {
        payload.series.compactMap { series in
            series.points.first { $0.label == label }.map { Entry(series: series.name, value: $0.y) }
        }
    }

    /// The point nearest to `x` on a numeric axis, for the scatter tooltip.
    public func nearestPoint(toX x: Double) -> (series: String, point: ChartPayload.Point)? {
        var best: (series: String, point: ChartPayload.Point, distance: Double)?
        for series in payload.series {
            for point in series.points {
                guard let pointX = point.x else { continue }
                let distance = abs(pointX - x)
                if best == nil || distance < best!.distance {
                    best = (series.name, point, distance)
                }
            }
        }
        return best.map { ($0.series, $0.point) }
    }

    public static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Bar, line, area, and scatter charts drawn with Swift Charts.
public struct ChartsCapability: ChatCapability {
    public static let toolName = "show_chart"

    public let id = CapabilityID.chart
    public let displayName = "Charts"
    public let systemImage = "chart.bar.xaxis"
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    public var tools: [ChatToolDefinition] {
        let point = JSONSchemaValue.object(
            properties: [
                "label": .string(description: "Category label, or the formatted x value."),
                "x": .number(description: "Numeric x value, for scatter charts only."),
                "y": .number(description: "The value to plot.")
            ],
            required: ["label", "y"]
        )
        let series = JSONSchemaValue.object(
            properties: [
                "name": .string(description: "Legend name for this series, for example \"2025\"."),
                "points": .array(items: point)
            ],
            required: ["name", "points"]
        )
        return [
            ChatToolDefinition(
                name: Self.toolName,
                description: "Show data as a chart in the chat. Use several series for grouped bars or multiple lines.",
                parameters: .object(
                    properties: [
                        "kind": .string(description: "Chart type.", enumValues: ["bar", "line", "area", "scatter"]),
                        "title": .string(description: "Short chart title."),
                        "subtitle": .string(description: "Units or context, for example \"Seattle, in inches\"."),
                        "xAxisLabel": .string(),
                        "yAxisLabel": .string(),
                        "series": .array(items: series, description: "Up to 8 series.")
                    ],
                    required: ["kind", "title", "series"]
                )
            )
        ]
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard toolName == Self.toolName else {
            return .failure("This chart tool isn't available.")
        }
        let payload: ChartPayload
        do {
            payload = try ToolArguments(argumentsJSON).decode(ChartPayload.self)
        } catch {
            OpenChatLog(category: "Charts").error("Chart arguments failed to decode: \(error)")
            return .failure("The chart data was incomplete, so no chart was shown.")
        }
        let data = ChartData(payload)
        guard !data.isEmpty else {
            return .failure("The chart had no values to plot, so no chart was shown.")
        }
        return .card(capabilityID: id, title: data.payload.title, payload: data.payload)
    }
}

extension CapabilityViewRegistry {
    /// Renders chart cards and returns the charts capability.
    @discardableResult
    public func registerCharts() -> [any ChatCapability] {
        registerCard(capabilityID: CapabilityID.chart, payload: ChartPayload.self) { payload, _, _ in
            ChartCardView(payload: payload)
        }
        return [ChartsCapability()]
    }
}
