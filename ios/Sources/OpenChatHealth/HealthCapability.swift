import Foundation
import OpenChatUI
#if canImport(HealthKit)
import HealthKit
#endif

/// Health metrics the connector can read. Read-only: this module never writes to Health.
public enum HealthMetric: String, Sendable, Hashable, CaseIterable {
    case steps
    case activeEnergy
    case walkingRunningDistance
    case flightsClimbed
    case heartRate
    case restingHeartRate

    /// Lowercase phrase that reads naturally after "your", for example "Read your step count".
    public var phrase: String {
        switch self {
        case .steps: return "step count"
        case .activeEnergy: return "active energy"
        case .walkingRunningDistance: return "walking and running distance"
        case .flightsClimbed: return "flights climbed"
        case .heartRate: return "heart rate"
        case .restingHeartRate: return "resting heart rate"
        }
    }

    public var unitLabel: String {
        switch self {
        case .steps: return "steps"
        case .activeEnergy: return "kcal"
        case .walkingRunningDistance: return "km"
        case .flightsClimbed: return "flights"
        case .heartRate, .restingHeartRate: return "bpm"
        }
    }

    /// Daily totals for counts and energy, daily averages for heart rates.
    public var isCumulative: Bool {
        switch self {
        case .steps, .activeEnergy, .walkingRunningDistance, .flightsClimbed: return true
        case .heartRate, .restingHeartRate: return false
        }
    }
}

/// A parsed Health tool call. Pure, so approval copy and limits can be tested without HealthKit.
public struct HealthRequest: Sendable, Hashable {
    public static let maximumDays = 30

    public var metric: HealthMetric
    public var days: Int

    public static func parse(toolName: String, argumentsJSON: String) -> HealthRequest? {
        guard toolName == HealthCapability.readTool else { return nil }
        let arguments = ToolArguments(argumentsJSON)
        guard let raw = arguments.string("metric"), let metric = HealthMetric(rawValue: raw) else { return nil }
        let days = min(max(arguments.int("days") ?? 7, 1), maximumDays)
        return HealthRequest(metric: metric, days: days)
    }

    public var approvalSummary: String {
        let period = days == 1 ? "today" : "the last \(days) days"
        return "Read your \(metric.phrase) for \(period)"
    }
}

/// Reads daily Health summaries with HealthKit. Every tool asks first by default.
///
/// The host app needs the HealthKit entitlement and `NSHealthShareUsageDescription`. Without them the
/// tool reports that Health isn't set up instead of failing silently.
public struct HealthCapability: ChatCapability {
    public static let readTool = "read_health_data"

    public let id = CapabilityID.health
    public let displayName = "Health"
    public let systemImage = "heart.text.square"
    public let defaultApprovalPolicy: ApprovalPolicy = .ask

    public init() {}

    public var tools: [ChatToolDefinition] {
        [
            ChatToolDefinition(
                name: Self.readTool,
                description: "Read daily Health data: totals for steps, active energy, distance, and flights; averages for heart rate.",
                parameters: .object(
                    properties: [
                        "metric": .string(enumValues: HealthMetric.allCases.map(\.rawValue)),
                        "days": .integer(description: "How many days back to read, including today. 1 to 30. Defaults to 7.")
                    ],
                    required: ["metric"]
                )
            ).readOnly()
        ]
    }

    public func approvalSummary(toolName: String, argumentsJSON: String) -> String? {
        HealthRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON)?.approvalSummary
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let request = HealthRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON) else {
            return .failure("That Health data type isn't available.")
        }
        #if canImport(HealthKit)
        return await HealthReader.read(request, context: context)
        #else
        return .failure("Health data isn't available on this device.")
        #endif
    }
}

#if canImport(HealthKit)
enum HealthReader {
    private static let log = OpenChatLog(category: "Connectors.Health")

    static func read(_ request: HealthRequest, context: CapabilityContext) async -> CapabilityResult {
        guard HKHealthStore.isHealthDataAvailable() else {
            return .failure("Health data isn't available on this device.")
        }
        let store = HKHealthStore()
        let type = Self.quantityType(for: request.metric)
        do {
            try await store.requestAuthorization(toShare: [], read: [type])
        } catch {
            log.error("Health authorization failed: \(error)")
            return .failure("Health access isn't set up in this app.")
        }

        var calendar = Calendar.current
        calendar.timeZone = context.timeZone
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: context.now)) ?? context.now
        let start = calendar.date(byAdding: .day, value: -request.days, to: endOfToday) ?? context.now
        let predicate = HKSamplePredicate.quantitySample(
            type: type,
            predicate: HKQuery.predicateForSamples(withStart: start, end: endOfToday)
        )
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: predicate,
            options: request.metric.isCumulative ? .cumulativeSum : .discreteAverage,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        )

        let healthUnit = Self.unit(for: request.metric)
        var days: [JSONValue] = []
        do {
            let collection = try await descriptor.result(for: store)
            for statistics in collection.statistics() {
                let quantity = request.metric.isCumulative ? statistics.sumQuantity() : statistics.averageQuantity()
                guard let value = quantity?.doubleValue(for: healthUnit) else { continue }
                days.append([
                    "date": .string(statistics.startDate.formatted(.iso8601.year().month().day())),
                    "value": .number((value * 10).rounded() / 10)
                ])
            }
        } catch {
            log.error("Health query failed: \(error)")
            return .failure("Health data couldn't be read. Try again.")
        }

        var output: [String: JSONValue] = [
            "metric": .string(request.metric.rawValue),
            "unit": .string(request.metric.unitLabel),
            "days": .array(days)
        ]
        if days.isEmpty {
            // Health never reveals whether read access was denied, so say both possibilities plainly.
            output["note"] = .string("No data was found. Health access may be off for this app, or there's no data for this period.")
        }
        return .json(.object(output))
    }

    private static func quantityType(for metric: HealthMetric) -> HKQuantityType {
        switch metric {
        case .steps: return HKQuantityType(.stepCount)
        case .activeEnergy: return HKQuantityType(.activeEnergyBurned)
        case .walkingRunningDistance: return HKQuantityType(.distanceWalkingRunning)
        case .flightsClimbed: return HKQuantityType(.flightsClimbed)
        case .heartRate: return HKQuantityType(.heartRate)
        case .restingHeartRate: return HKQuantityType(.restingHeartRate)
        }
    }

    private static func unit(for metric: HealthMetric) -> HKUnit {
        switch metric {
        case .steps, .flightsClimbed: return .count()
        case .activeEnergy: return .kilocalorie()
        case .walkingRunningDistance: return .meterUnit(with: .kilo)
        case .heartRate, .restingHeartRate: return HKUnit.count().unitDivided(by: .minute())
        }
    }
}
#endif

extension CapabilityViewRegistry {
    /// Health has no custom card; its calls show as tool steps and approval cards.
    @discardableResult
    public func registerHealth() -> [any ChatCapability] {
        [HealthCapability()]
    }
}
