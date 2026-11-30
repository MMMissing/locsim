import ActivityKit
import AppIntents
import Foundation

/// Shown on the Lock Screen and in the Dynamic Island while a location is simulated,
/// so it is always clear that the location is not real.
struct SimulationActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var name: String
        var coordinate: String
        var reconnecting: Bool
        // Part of the state, not of the attributes: a new Set updates the activity in place.
        var startedAt: Date
        /// The Set is still connecting; nothing is simulated yet.
        var connecting = false
        /// For VoiceOver, which reads degree symbols poorly.
        var spokenCoordinate: String?
        /// The location moves along a route; name and coordinate are its destination.
        var route: Route?

        enum CodingKeys: String, CodingKey {
            case name, coordinate, reconnecting, startedAt, connecting, spokenCoordinate, route
        }

        struct Route: Codable, Hashable {
            /// While moving, the bar fills from `start` to `end` on its own; nil while paused.
            var start: Date?
            var end: Date?
            /// Part of the way done, for a route that stands.
            var done: Double
            /// Distance left and speed when the app last updated it, e.g. "12.3 km left · 80 km/h".
            var detail: String?
        }
    }
}

// In an extension, so the memberwise init stays.
extension SimulationActivityAttributes.ContentState {
    // An activity left by an older build lacks the newer fields; it must still decode, or it
    // cannot be ended and stays on screen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        coordinate = try c.decode(String.self, forKey: .coordinate)
        reconnecting = try c.decodeIfPresent(Bool.self, forKey: .reconnecting) ?? false
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        connecting = try c.decodeIfPresent(Bool.self, forKey: .connecting) ?? false
        spokenCoordinate = try c.decodeIfPresent(String.self, forKey: .spokenCoordinate)
        route = try? c.decodeIfPresent(Route.self, forKey: .route)
    }
}

/// The Stop button of the Live Activity. The system runs it in the app's process,
/// which holds the connection to the device.
struct StopSimulationIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Clear Location"
    static let description = IntentDescription("Ends the simulated location and restores the real one.")
    // Only for the button; Shortcuts already offers Clear Location.
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if LOCSIM_APP
        let session = SimulationSession.shared
        await session.clear()
        // iOS may suspend LocSim as soon as this returns; the activity must be gone by then.
        // Kept when the Clear failed, is still waiting for the device, or a new Set started
        // meanwhile: the location may still be simulated.
        // A failed Clear is reported, so the Control Center button does not look like it worked.
        if let error = session.state.error { throw LocationIntentError(error.summary) }
        guard session.active == nil, session.state != .connecting, !session.isClearing,
              session.unclearedPlace == nil else { return .result() }
        for activity in Activity<SimulationActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        #endif
        return .result()
    }
}
