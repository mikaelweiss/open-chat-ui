import CoreLocation
import Foundation
import OpenChatUI

/// A parsed Location tool call. Pure, so approval copy can be tested without CoreLocation.
public enum LocationRequest: Sendable, Hashable {
    case current(precise: Bool)
    case share(recipient: String?)

    public static func parse(toolName: String, argumentsJSON: String) -> LocationRequest? {
        let arguments = ToolArguments(argumentsJSON)
        switch toolName {
        case LocationCapability.currentTool:
            return .current(precise: arguments.string("precision") == "precise")
        case LocationCapability.shareTool:
            return .share(recipient: arguments.string("recipient"))
        default:
            return nil
        }
    }

    public var approvalSummary: String {
        switch self {
        case .current(let precise):
            return precise ? "Use your precise location" : "Use your approximate location"
        case .share(let recipient):
            if let recipient { return "Share your current location with \(recipient)" }
            return "Share your current location"
        }
    }
}

/// A one-time location reading, already rounded for the requested precision.
public struct LocationReading: Sendable, Hashable {
    public var latitude: Double
    public var longitude: Double
    public var accuracyMeters: Double

    public init(latitude: Double, longitude: Double, accuracyMeters: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracyMeters = accuracyMeters
    }

    /// Approximate readings keep two decimal places, about 1 km.
    public func rounded(precise: Bool) -> LocationReading {
        guard !precise else { return self }
        func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        return LocationReading(latitude: round2(latitude), longitude: round2(longitude), accuracyMeters: max(accuracyMeters, 1_000))
    }

    public var mapsURL: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "ll", value: "\(latitude),\(longitude)")]
        return components?.url
    }
}

/// Reads the device location with CoreLocation, once per call. Every tool asks first by default.
public struct LocationCapability: ChatCapability {
    public static let currentTool = "get_current_location"
    public static let shareTool = "share_location"

    public let id = CapabilityID.location
    public let displayName = "Location"
    public let systemImage = "location"
    public let defaultApprovalPolicy: ApprovalPolicy = .ask
    /// How long to wait for a fix before giving up.
    public var timeout: Duration

    public init(timeout: Duration = .seconds(15)) {
        self.timeout = timeout
    }

    public var tools: [ChatToolDefinition] {
        [
            ChatToolDefinition(
                name: Self.currentTool,
                description: "Get the device's current location. Use approximate precision unless the task needs an exact spot.",
                parameters: .object(properties: [
                    "precision": .string(description: "How exact the location should be.", enumValues: ["approximate", "precise"])
                ])
            ).readOnly(),
            ChatToolDefinition(
                name: Self.shareTool,
                description: "Get the current location as an Apple Maps link to put in a message for someone. This doesn't send anything by itself.",
                parameters: .object(properties: [
                    "recipient": .string(description: "Who the location is for.")
                ])
            )
        ]
    }

    public func approvalSummary(toolName: String, argumentsJSON: String) -> String? {
        LocationRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON)?.approvalSummary
    }

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        guard let request = LocationRequest.parse(toolName: toolName, argumentsJSON: argumentsJSON) else {
            return .failure("This Location action isn't available.")
        }
        let precise: Bool
        switch request {
        case .current(let wantsPrecise): precise = wantsPrecise
        case .share: precise = true
        }

        let reading: LocationReading
        switch await LocationReader.read(timeout: timeout) {
        case .success(let value): reading = value.rounded(precise: precise)
        case .failure(let failure): return .failure(failure.message)
        }

        var output: [String: JSONValue] = [
            "latitude": .number(reading.latitude),
            "longitude": .number(reading.longitude),
            "accuracyMeters": .number(reading.accuracyMeters.rounded())
        ]
        if let url = reading.mapsURL { output["mapsURL"] = .string(url.absoluteString) }
        if case .share(let recipient) = request {
            let person = recipient ?? "them"
            output["note"] = .string("The location wasn't sent. Include the maps link in a message to \(person).")
        }
        return .json(.object(output))
    }
}

enum LocationFailure: Error {
    case denied
    case restricted
    case unavailable
    case timedOut

    var message: String {
        switch self {
        case .denied: return "Location access is off. You can turn it on in Settings > Privacy & Security > Location Services."
        case .restricted: return "Location access is restricted on this device."
        case .unavailable: return "The current location isn't available right now."
        case .timedOut: return "The location took too long to find. Try again."
        }
    }
}

/// One live-updates session that stops at the first usable fix or a permission problem.
enum LocationReader {
    private static let log = OpenChatLog(category: "Connectors.Location")

    static func read(timeout: Duration) async -> Result<LocationReading, LocationFailure> {
        await withTaskGroup(of: Result<LocationReading, LocationFailure>.self) { group in
            group.addTask { await firstFix() }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return .failure(.timedOut)
            }
            let first = await group.next() ?? .failure(.unavailable)
            group.cancelAll()
            return first
        }
    }

    private static func firstFix() async -> Result<LocationReading, LocationFailure> {
        #if os(iOS)
        // Keeps when-in-use authorization alive and prompts once if it hasn't been decided.
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        #endif
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if Task.isCancelled { return .failure(.timedOut) }
                if update.authorizationDenied || update.authorizationDeniedGlobally {
                    return .failure(.denied)
                }
                if update.authorizationRestricted {
                    return .failure(.restricted)
                }
                if let location = update.location, location.horizontalAccuracy >= 0 {
                    return .success(LocationReading(
                        latitude: location.coordinate.latitude,
                        longitude: location.coordinate.longitude,
                        accuracyMeters: location.horizontalAccuracy
                    ))
                }
            }
        } catch {
            log.error("Location updates failed: \(error)")
        }
        return .failure(.unavailable)
    }
}

extension CapabilityViewRegistry {
    /// Location has no custom card; its calls show as tool steps and approval cards.
    @discardableResult
    public func registerLocation() -> [any ChatCapability] {
        [LocationCapability()]
    }
}
