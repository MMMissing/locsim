import CoreLocation
import LocSimCore
import SwiftUI

/// Speeds and distances in the units of the region: km/h or mph.
enum RouteText {
    static var unit: RouteSpeed.Unit {
        Locale.current.measurementSystem == .metric ? .kilometersPerHour : .milesPerHour
    }

    static let presetNames: [LocalizedStringKey] = ["Walk", "Run", "Bike", "Car", "Highway"]

    static func unitSpeed(_ unit: RouteSpeed.Unit) -> UnitSpeed {
        unit == .kilometersPerHour ? .kilometersPerHour : .milesPerHour
    }

    /// A speed given in `unit`, e.g. "50 km/h".
    static func speed(_ value: Double, _ unit: RouteSpeed.Unit) -> String {
        Measurement(value: value, unit: unitSpeed(unit)).formatted(
            .measurement(width: .abbreviated, usage: .asProvided,
                         numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    /// A speed in meters per second, shown in `unit`.
    static func speed(metersPerSecond: Double, _ unit: RouteSpeed.Unit) -> String {
        let value = Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond).converted(to: unitSpeed(unit)).value
        return speed(value, unit)
    }

    static func distance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–" }
        return Duration.seconds(max(0, seconds.rounded())).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }

    /// A typed speed in `unit`, with a dot or a comma.
    static func parse(_ text: String, _ unit: RouteSpeed.Unit) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), RouteSpeed.range(unit).contains(value) else { return nil }
        return value
    }

    /// "Enter a speed from 1 to 300 km/h."
    static func rangeHint(_ unit: RouteSpeed.Unit) -> String {
        let range = RouteSpeed.range(unit)
        return String(localized: "Enter a speed from \(Int(range.lowerBound)) to \(speed(range.upperBound, unit)).")
    }
}

/// Starts a route from the simulated place to the pin.
struct RouteSheet: View {
    @EnvironmentObject private var session: SimulationSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingsKey.keepAlive) private var keepAlive = true
    let start: CLLocationCoordinate2D
    let destination: CLLocationCoordinate2D
    let name: String?

    @State private var mode = RoutePlayer.Mode.straight
    /// Index into the presets; nil for a speed of one's own.
    @State private var preset: Int? = 0
    @State private var customText = ""
    @State private var path: RoutePath?
    @State private var finding = false
    @State private var notFound = false
    private let unit = RouteText.unit

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Way", selection: $mode) {
                        Text("Straight Line").tag(RoutePlayer.Mode.straight)
                        Text("By Car").tag(RoutePlayer.Mode.driving)
                        Text("On Foot").tag(RoutePlayer.Mode.walking)
                    }
                    .pickerStyle(.segmented)
                    summary
                } footer: {
                    if mode != .straight {
                        Text("Apple Maps finds the route and receives the start and the destination.")
                    }
                }
                speedSection
                if session.routeNeedsBackground {
                    backgroundSection
                }
            }
            .navigationTitle("Move Here")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { startRoute() }
                        .fontWeight(.semibold)
                        .disabled(!canStart)
                }
            }
            .task(id: mode) { await findPath() }
            .onChange(of: mode) { _, newMode in
                // A speed typed in stays; a preset follows the way.
                guard preset != nil else { return }
                switch newMode {
                case .driving: preset = 3
                case .walking: preset = 0
                case .straight: break
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var summary: some View {
        if finding {
            HStack(spacing: 8) {
                ProgressView()
                Text("Finding a route…")
                    .foregroundStyle(.secondary)
            }
        } else if notFound {
            Text("No route found. Try Straight Line.")
                .foregroundStyle(.secondary)
        } else if let path {
            LabeledContent("Distance", value: RouteText.distance(path.length))
            if let speed {
                LabeledContent("Duration", value: RouteText.duration(path.length / speed))
            }
        }
    }

    private var speedSection: some View {
        Section {
            ForEach(RouteText.presetNames.indices, id: \.self) { index in
                choice(Text(RouteText.presetNames[index]),
                       value: RouteText.speed(RouteSpeed.presets(unit)[index], unit),
                       selected: preset == index) { preset = index }
            }
            choice(Text("Custom"), value: nil, selected: preset == nil) { preset = nil }
            if preset == nil {
                HStack {
                    TextField("Speed", text: $customText)
                        .keyboardType(.decimalPad)
                    Text(RouteText.unitSpeed(unit).symbol)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Speed")
        } footer: {
            if preset == nil, speed == nil {
                Text(RouteText.rangeHint(unit))
            }
        }
    }

    private var backgroundSection: some View {
        Section {
            if session.backgroundDenied {
                Button("Allow Location Access") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else {
                Toggle("Keep Location in Background", isOn: $keepAlive)
                    .onChange(of: keepAlive) { _, on in session.keepAliveChanged(on) }
            }
        } footer: {
            Text("A route needs this to go on while the app you test is in front.")
        }
    }

    private func choice(_ title: Text, value: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                title
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let value {
                    Text(value)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Meters per second.
    private var speed: Double? {
        if let preset { return RouteSpeed.metersPerSecond(RouteSpeed.presets(unit)[preset], unit) }
        return RouteText.parse(customText, unit).map { RouteSpeed.metersPerSecond($0, unit) }
    }

    private var canStart: Bool {
        guard let path, path.length > 0, speed != nil, !finding else { return false }
        return session.canStartRoute && !session.routeNeedsBackground
    }

    private func findPath() async {
        notFound = false
        guard mode != .straight else {
            finding = false
            path = RoutePath([GeoPoint(start), GeoPoint(destination)])
            return
        }
        path = nil
        finding = true
        do {
            let found = try await RoutePlanner.path(from: start, to: destination, mode: mode)
            guard !Task.isCancelled else { return }
            path = found
        } catch {
            guard !Task.isCancelled else { return }
            notFound = true
        }
        finding = false
    }

    private func startRoute() {
        guard let path, let speed else { return }
        session.startRoute(path, to: name, mode: mode, speed: speed)
        dismiss()
    }
}

/// Shown above Set Location and Clear while a route runs.
struct RouteBar: View {
    @EnvironmentObject private var session: SimulationSession
    @ObservedObject private var route = RoutePlayer.shared
    @State private var askingSpeed = false
    @State private var speedText = ""
    private let unit = RouteText.unit

    var body: some View {
        if let current = route.route {
            let length = current.path.length
            let traveled = min(route.traveled, length)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title(current))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text(RouteText.speed(metersPerSecond: route.progress.speed, unit))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: traveled, total: max(length, 1))
                    .accessibilityLabel(Text(title(current)))
                Text(detail(traveled: traveled, length: length))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button {
                        if route.phase == .paused { session.resumeRoute() } else { session.pauseRoute() }
                    } label: {
                        Group {
                            if route.phase == .paused {
                                Label("Resume", systemImage: "play.fill")
                            } else {
                                Label("Pause", systemImage: "pause.fill")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .secondaryButton()
                    .disabled(route.phase == .waiting)
                    Menu {
                        ForEach(RouteText.presetNames.indices, id: \.self) { index in
                            let value = RouteSpeed.presets(unit)[index]
                            Button {
                                session.setRouteSpeed(RouteSpeed.metersPerSecond(value, unit))
                            } label: {
                                // The second text shows as the subtitle of the menu item.
                                Text(RouteText.presetNames[index])
                                Text(RouteText.speed(value, unit))
                            }
                        }
                        Button("Custom…") {
                            speedText = ""
                            askingSpeed = true
                        }
                    } label: {
                        Label("Speed", systemImage: "speedometer")
                            .frame(maxWidth: .infinity)
                    }
                    .secondaryButton()
                    Button {
                        session.endRoute()
                    } label: {
                        Label("End Route", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .secondaryButton()
                }
                .font(.subheadline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .alert("Speed", isPresented: $askingSpeed) {
                TextField(RouteText.unitSpeed(unit).symbol, text: $speedText)
                    .keyboardType(.decimalPad)
                Button("Save") {
                    if let value = RouteText.parse(speedText, unit) {
                        session.setRouteSpeed(RouteSpeed.metersPerSecond(value, unit))
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(RouteText.rangeHint(unit))
            }
        }
    }

    private func title(_ current: RoutePlayer.Route) -> String {
        switch route.phase {
        case .paused: return String(localized: "Route paused")
        case .waiting: return String(localized: "Route waits for the device")
        case .moving:
            if let name = current.destination { return String(localized: "Moving to \(name)") }
            return String(localized: "Moving to the pin")
        }
    }

    private func detail(traveled: Double, length: Double) -> String {
        let left = route.progress.speed > 0 ? (length - traveled) / route.progress.speed : .infinity
        return String(
            localized: "\(RouteText.distance(traveled)) of \(RouteText.distance(length)) · \(RouteText.duration(left)) left",
            comment: "Route progress, e.g. 1.2 km of 3.4 km · 4 min left")
    }
}
