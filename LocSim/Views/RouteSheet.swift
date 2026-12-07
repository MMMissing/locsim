import CoreLocation
import LocSimCore
import SwiftUI

/// Speeds and distances in kilometers or miles, as chosen in Settings or by region.
enum RouteText {
    static var unit: RouteSpeed.Unit {
        switch UnitsOption(rawValue: UserDefaults.standard.string(forKey: SettingsKey.units) ?? "") ?? .automatic {
        case .metric: return .kilometersPerHour
        case .imperial: return .milesPerHour
        case .automatic: return Locale.current.measurementSystem == .metric ? .kilometersPerHour : .milesPerHour
        }
    }

    static let presetNames: [LocalizedStringKey] = ["Walk", "Run", "Bike", "Car", "Highway"]
    static var presetTitles: [String] {
        [String(localized: "Walk"), String(localized: "Run"), String(localized: "Bike"), String(localized: "Car"),
         String(localized: "Highway")]
    }

    static func unitSpeed(_ unit: RouteSpeed.Unit) -> UnitSpeed {
        unit == .kilometersPerHour ? .kilometersPerHour : .milesPerHour
    }

    /// A speed given in `unit`, e.g. "50 km/h".
    static func speed(_ value: Double, _ unit: RouteSpeed.Unit) -> String {
        format(Measurement(value: value, unit: unitSpeed(unit)), decimals: 0...1)
    }

    /// A speed in meters per second, shown in `unit`.
    static func speed(metersPerSecond: Double, _ unit: RouteSpeed.Unit) -> String {
        let value = Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond).converted(to: unitSpeed(unit)).value
        return speed(value, unit)
    }

    /// In the chosen unit, not by region: "850 m", "2.7 km", "1.7 mi", "300 ft".
    static func distance(_ meters: Double, _ unit: RouteSpeed.Unit = RouteText.unit) -> String {
        switch unit {
        case .kilometersPerHour:
            // Compared after rounding: 999.6 m is "1 km", not "1,000 m".
            let rounded = meters.rounded()
            if rounded < 1000 { return format(Measurement(value: rounded, unit: UnitLength.meters), decimals: 0...0) }
            return format(Measurement(value: meters / 1000, unit: UnitLength.kilometers), decimals: 0...1)
        case .milesPerHour:
            let miles = meters / 1609.344
            if miles < 0.1 { return format(Measurement(value: (meters * 3.28084).rounded(), unit: UnitLength.feet), decimals: 0...0) }
            return format(Measurement(value: miles, unit: UnitLength.miles), decimals: 0...1)
        }
    }

    private static func format<U: Dimension>(_ value: Measurement<U>, decimals: ClosedRange<Int>) -> String {
        value.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                     numberFormatStyle: .number.precision(.fractionLength(decimals))))
            // Number and unit stay on one line when a label wraps.
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// Whole minutes, seconds only under a minute: "33 min", "1 hr, 5 min", "40 sec".
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–" }
        let rounded = max(0, seconds.rounded())
        if rounded < 60 {
            return Duration.seconds(rounded).formatted(.units(allowed: [.seconds], width: .abbreviated))
        }
        return Duration.seconds((rounded / 60).rounded() * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    /// Why a route cannot move now, and for how long. Rounded up, so it never says "0 sec".
    static func restHint(_ seconds: TimeInterval) -> String {
        String(localized: "A break is needed after an hour of movement: 15 minutes standing still or 5 minutes on the real location. Possible again in \(duration(seconds.rounded(.up))).")
    }

    /// A typed speed in `unit`, with a dot or a comma.
    static func parse(_ text: String, _ unit: RouteSpeed.Unit) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), RouteSpeed.range(unit).contains(value) else { return nil }
        return value
    }

    /// "Enter a speed from 1 to 200 km/h."
    static func rangeHint(_ unit: RouteSpeed.Unit) -> String {
        let range = RouteSpeed.range(unit)
        return String(localized: "Enter a speed from \(Int(range.lowerBound)) to \(speed(range.upperBound, unit)).")
    }

}

/// VoiceOver announcements about routes, which change the screen without moving the focus.
@MainActor
enum RouteSpeech {
    /// Right after an alert closes or the focused button disappears, VoiceOver would cut an
    /// announcement short, so it comes this much later there.
    static let afterChange = Duration.milliseconds(600)

    static var breakOver: String {
        String(localized: "Break over. Routes can move again.",
               comment: "VoiceOver announcement when the break of routes after an hour of movement ends")
    }

    /// Only while LocSim is in front; in the background a notification says it.
    static func announce(_ text: String, after delay: Duration = .zero) {
        Task { @MainActor in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard UIApplication.shared.applicationState == .active else { return }
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// Waits while the break after an hour of movement lasts. True once a running break is over;
    /// false when there was none or the wait was cancelled.
    static func breakEnded(_ session: SimulationSession) async -> Bool {
        var left = session.routeRestLeft
        guard left > 0 else { return false }
        while left > 0 {
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return false }
            left = session.routeRestLeft
        }
        return true
    }
}

/// Starts a route from the simulated place to the pin.
struct RouteSheet: View {
    enum SpeedChoice: Hashable {
        case automatic
        case preset(Int)
        case custom
    }

    @EnvironmentObject private var session: SimulationSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingsKey.keepAlive) private var keepAlive = true
    let start: CLLocationCoordinate2D
    let destination: CLLocationCoordinate2D
    let name: String?

    @State private var mode = RoutePlayer.Mode.straight
    @State private var choice = SpeedChoice.preset(0)
    @State private var customText = ""
    @State private var path: RoutePath?
    /// Speeds by road; only for routes by car.
    @State private var automatic: SpeedProfile?
    @State private var roads: String?
    @State private var finding = false
    @State private var notFound = false
    /// Not found on an iPhone in China, with a point outside mainland China.
    @State private var onlyInMainland = false
    /// The break ended while the sheet was open; Start is possible from that moment.
    @State private var breakOver = false
    private let unit = RouteText.unit

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        Text("A route uses more battery than a location that stays in place: LocSim keeps sending new points, and the map follows along.")
                    } icon: {
                        Image(systemName: "battery.50percent")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                Section {
                    GlassSegments(title: "Way", selection: wayBinding, options: [
                        (value: RoutePlayer.Mode.straight, label: "Straight Line"),
                        (value: RoutePlayer.Mode.driving, label: "By Car"),
                        (value: RoutePlayer.Mode.walking, label: "On Foot"),
                    ])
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
                if !breakOver, session.routeRestLeft > 0 {
                    Section {
                        // Counts down on its own while the sheet is open.
                        TimelineView(.periodic(from: .now, by: 15)) { _ in
                            Label(RouteText.restHint(session.routeRestLeft), systemImage: "hourglass")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Move Here")
            .navigationBarTitleDisplayMode(.inline)
            // Here, not on the switch: turned on, its section disappears in the same update.
            .onChange(of: keepAlive) { _, on in session.keepAliveChanged(on) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { startRoute() }
                        .fontWeight(.semibold)
                        .prominentInToolbar()
                        .disabled(!canStart)
                }
            }
            .task(id: mode) { await findPath() }
            // Start is possible the moment the break ends, not only at the next redraw.
            .task {
                guard await RouteSpeech.breakEnded(session) else { return }
                breakOver = true
                RouteSpeech.announce(RouteSpeech.breakOver)
            }
        }
        .presentationDetents([.custom(RouteSheetHeight.self), .large])
    }

    /// Way and speed change together: changed afterwards, the speed menu would for a moment hold
    /// a choice it does not list, such as Automatic, which only routes by car have.
    private var wayBinding: Binding<RoutePlayer.Mode> {
        Binding(get: { mode }, set: { newMode in
            guard newMode != mode else { return }
            choice = Self.speedChoice(choice, for: newMode)
            mode = newMode
        })
    }

    private static func speedChoice(_ choice: SpeedChoice, for mode: RoutePlayer.Mode) -> SpeedChoice {
        switch mode {
        case .driving: return .automatic
        case .walking: return choice == .custom ? .custom : .preset(0)
        case .straight, .track: return choice == .automatic ? .preset(3) : choice
        }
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
            Text(notFoundText)
                .foregroundStyle(.secondary)
        } else if let path {
            LabeledContent("Distance", value: RouteText.distance(path.length, unit))
            if path.length > MovementLimit.maxLength {
                Text("Routes can be up to \(RouteText.distance(MovementLimit.maxLength, unit)) long.")
                    .foregroundStyle(.red)
            } else if let profile {
                LabeledContent("Duration", value: RouteText.duration(profile.time(from: 0, to: path.length)))
            }
        }
    }

    private var speedSection: some View {
        Section {
            // A menu: one row, with the choice and its speed on the right.
            Picker("Speed", selection: $choice) {
                if mode == .driving {
                    // Only the name: its speed changes with the road, the footer explains it.
                    Text("Automatic")
                        .tag(SpeedChoice.automatic)
                }
                ForEach(RouteText.presetTitles.indices, id: \.self) { index in
                    Text(verbatim: "\(RouteText.presetTitles[index]) · \(RouteText.speed(RouteSpeed.presets(unit)[index], unit))")
                        .tag(SpeedChoice.preset(index))
                }
                Text("Custom")
                    .tag(SpeedChoice.custom)
            }
            .pickerStyle(.menu)
            if choice == .custom {
                HStack {
                    TextField("Speed", text: $customText)
                        .keyboardType(.decimalPad)
                    Text(RouteText.unitSpeed(unit).symbol)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            if choice == .automatic {
                Text("Adjusts the speed to the roads it recognizes. It can be wrong.")
            } else if choice == .custom, profile == nil {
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
            }
        } footer: {
            Text("A route needs this to go on while the app you test is in front.")
        }
    }

    private var profile: SpeedProfile? {
        switch choice {
        case .automatic:
            return automatic
        case .preset(let index):
            return .constant(RouteSpeed.metersPerSecond(RouteSpeed.presets(unit)[index], unit))
        case .custom:
            return RouteText.parse(customText, unit).map { .constant(RouteSpeed.metersPerSecond($0, unit)) }
        }
    }

    private var canStart: Bool {
        guard let path, path.length > 0, path.length <= MovementLimit.maxLength, profile != nil, !finding
        else { return false }
        return session.canStartRoute && !session.routeNeedsBackground && session.routeRestLeft == 0
    }

    private func findPath() async {
        notFound = false
        roads = nil
        if mode == .straight {
            finding = false
            automatic = nil
        } else {
            path = nil
            automatic = nil
            finding = true
        }
        do {
            let plan = try await RoutePlanner.plan(from: start, to: destination, mode: mode, unit: unit)
            guard !Task.isCancelled else { return }
            path = plan.path
            automatic = plan.automatic
            roads = plan.roads
            // Filled only in test builds.
            session.noteRoute(plan.debug)
            // Only after a search: Straight Line needs none and is the way the sheet opens with.
            if mode != .straight { RouteSpeech.announce(searchResult(plan.path)) }
        } catch {
            guard !Task.isCancelled else { return }
            onlyInMainland = RoutePlanner.onlyInMainland(from: start, to: destination)
            notFound = true
            session.noteRoute([RoutePlanner.failureLine(error, from: start, to: destination, mode: mode)])
            if mode != .straight { RouteSpeech.announce(notFoundText) }
        }
        finding = false
    }

    private var notFoundText: String {
        onlyInMainland
            ? String(localized: "Apple Maps in China finds routes only within mainland China. Try Straight Line.")
            : String(localized: "No route found. Try Straight Line.")
    }

    /// What the summary shows once a route is found, for VoiceOver.
    private func searchResult(_ path: RoutePath) -> String {
        if path.length > MovementLimit.maxLength {
            return String(localized: "Routes can be up to \(RouteText.distance(MovementLimit.maxLength, unit)) long.")
        }
        return String(localized: "Route found: \(RouteText.distance(path.length, unit))",
                      comment: "VoiceOver after By Car or On Foot found a route: its length, e.g. Route found: 12.3 km")
    }

    private func startRoute() {
        guard let path, let profile else { return }
        session.startRoute(
            path, profile: profile, automatic: automatic, isAutomatic: choice == .automatic, to: name, mode: mode,
            roads: roads)
        dismiss()
    }
}

/// Tall enough for everything in the sheet at the default text size, also with the background
/// switch and a speed of one's own, so nothing needs dragging up; small iPhones get the whole height.
private struct RouteSheetHeight: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        min(context.maxDetentValue, 660)
    }
}

/// Shown above Set Location and Clear while a route runs.
struct RouteBar: View {
    @EnvironmentObject private var session: SimulationSession
    @ObservedObject private var route = RoutePlayer.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Set by the map once a route started, so VoiceOver reads where it goes.
    private let titleFocus: AccessibilityFocusState<Bool>.Binding
    @State private var askingSpeed = false
    @State private var speedText = ""
    /// Counts the breaks that ended while the bar was shown.
    @State private var breaksOver = 0
    private let unit = RouteText.unit

    init(titleFocus: AccessibilityFocusState<Bool>.Binding) {
        self.titleFocus = titleFocus
    }

    var body: some View {
        // Read here, so Resume is possible the moment a break ends, not only at the next tick.
        let _ = breaksOver
        if let current = route.route {
            // Also redraws now and then while the route stands, for the break countdown.
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                bar(current)
            }
            // The moving point glides in an animation; the numbers must not fade along with it.
            .transaction { $0.animation = nil }
            // The pause after an hour of movement changes only the title and the buttons.
            .onChange(of: route.phase) { old, new in
                let left = session.routeRestLeft
                guard old == .moving, new == .paused, left > 0 else { return }
                RouteSpeech.announce(String(
                    localized: "Route paused for a break. Possible again in \(RouteText.duration(left.rounded(.up))).",
                    comment: "VoiceOver announcement when a route pauses after an hour of movement, e.g. Possible again in 15 min"))
            }
            .task(id: route.phase) {
                guard route.phase == .paused, await RouteSpeech.breakEnded(session) else { return }
                breaksOver += 1
                RouteSpeech.announce(RouteSpeech.breakOver)
            }
        }
    }

    private func bar(_ current: RoutePlayer.Route) -> some View {
        let length = current.path.length
        let traveled = min(route.traveled, length)
        let restLeft = session.routeRestLeft
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title(current))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .accessibilityFocused(titleFocus)
                Spacer(minLength: 8)
                Text(speedLabel(current))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: traveled, total: max(length, 1))
                .accessibilityLabel(Text("Route progress"))
            Text(detail(traveled: traveled, length: length))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if restLeft > 0 {
                Label(RouteText.restHint(restLeft), systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Like the start: in the background the route would stop and jump ahead on return.
            let needsBackground = route.phase == .paused && session.routeNeedsBackground
            if needsBackground {
                Label(
                    session.backgroundDenied
                        ? String(localized: "To go on, allow location access for LocSim in Settings.")
                        : String(localized: "To go on, turn on Keep Location in Background in Settings."),
                    systemImage: "location.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Like Set Location and Clear: without symbols when the words need the room, one under
            // another at the largest text sizes.
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    buttons(current, restLeft: restLeft, needsBackground: needsBackground, icons: false, stacked: true)
                } else {
                    ViewThatFits(in: .horizontal) {
                        buttons(current, restLeft: restLeft, needsBackground: needsBackground, icons: true, stacked: false)
                        buttons(current, restLeft: restLeft, needsBackground: needsBackground, icons: false, stacked: false)
                    }
                }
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
                    RouteSpeech.announce(
                        String(localized: "Speed: \(RouteText.speed(value, unit))",
                               comment: "VoiceOver after a speed of one's own was saved, e.g. Speed: 50 km/h"),
                        after: RouteSpeech.afterChange)
                } else if !speedText.trimmingCharacters(in: .whitespaces).isEmpty {
                    // Not taken: asked again with the text kept, under the message with the range.
                    Task { @MainActor in
                        try? await Task.sleep(for: RouteSpeech.afterChange)
                        askingSpeed = true
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(RouteText.rangeHint(unit))
        }
    }

    private func buttons(
        _ current: RoutePlayer.Route, restLeft: TimeInterval, needsBackground: Bool, icons: Bool, stacked: Bool
    ) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button {
                if route.phase == .paused { session.resumeRoute() } else { session.pauseRoute() }
            } label: {
                Group {
                    if route.phase == .paused {
                        label("Resume", "play.fill", icons: icons)
                    } else {
                        label("Pause", "pause.fill", icons: icons)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .secondaryButton()
            .disabled(route.phase == .waiting || (route.phase == .paused && restLeft > 0) || needsBackground)
            Menu {
                if current.automatic != nil {
                    Button(automaticTitle(current)) {
                        session.setRouteAutomatic()
                    }
                }
                ForEach(RouteText.presetNames.indices, id: \.self) { index in
                    let value = RouteSpeed.presets(unit)[index]
                    Button {
                        session.setRouteSpeed(RouteSpeed.metersPerSecond(value, unit))
                    } label: {
                        Text(RouteText.presetNames[index])
                        Text(RouteText.speed(value, unit))
                    }
                }
                Button("Custom…") {
                    speedText = ""
                    askingSpeed = true
                }
            } label: {
                label("Speed", "speedometer", icons: icons)
                    .frame(maxWidth: .infinity)
            }
            .secondaryButton()
            Button {
                session.endRoute()
                // The button goes with the bar; said a moment later, VoiceOver does not cut it short.
                RouteSpeech.announce(String(localized: "Route ended", comment: "VoiceOver announcement after End Route"),
                                     after: RouteSpeech.afterChange)
            } label: {
                label("End Route", "stop.fill", icons: icons)
                    .frame(maxWidth: .infinity)
            }
            .secondaryButton()
        }
    }

    @ViewBuilder
    private func label(_ title: LocalizedStringKey, _ symbol: String, icons: Bool) -> some View {
        if icons {
            Label(title, systemImage: symbol)
        } else {
            Text(title)
        }
    }

    private func title(_ current: RoutePlayer.Route) -> String {
        switch route.phase {
        case .paused where session.routeRestLeft > 0: return String(localized: "Break needed")
        case .paused: return String(localized: "Route paused")
        case .waiting: return String(localized: "Route waits for the device")
        case .moving:
            if current.mode == .track {
                return current.destination.map { String(localized: "Playing \($0)") } ?? String(localized: "Playing Track")
            }
            // The panel names the pin right above; while it is the destination, the start is the news.
            if let end = current.path.end?.coordinate, session.target.distance(to: end) < 1 {
                if let origin = current.origin { return String(localized: "Moving from \(origin)") }
                return String(localized: "Moving")
            }
            if let name = current.destination { return String(localized: "Moving to \(name)") }
            return String(localized: "Moving to the destination")
        }
    }

    private func speedLabel(_ current: RoutePlayer.Route) -> String {
        let speed = RouteText.speed(metersPerSecond: route.currentSpeed, unit)
        guard route.isAutomatic else { return speed }
        guard current.mode == .track else { return String(localized: "Automatic · \(speed)") }
        return current.factor > 1 ? String(localized: "As Recorded, \(current.factor)× · \(speed)")
                                  : String(localized: "As Recorded · \(speed)")
    }

    private func automaticTitle(_ current: RoutePlayer.Route) -> String {
        guard current.mode == .track else { return String(localized: "Automatic") }
        switch current.factor {
        case 2: return String(localized: "As Recorded, 2× Faster")
        case 4: return String(localized: "As Recorded, 4× Faster")
        default: return String(localized: "As Recorded")
        }
    }

    private func detail(traveled: Double, length: Double) -> String {
        let left = route.progress.remaining(at: route.now)
        let done = RouteText.distance(traveled, unit), total = RouteText.distance(length, unit)
        guard route.phase == .moving, left.isFinite else {
            return String(localized: "\(done) of \(total) · \(RouteText.duration(left)) left",
                          comment: "Route progress, e.g. 1.2 km of 3.4 km · 4 min left")
        }
        // The screenshots show 9:41; the demo's arrival goes from there.
        let now = Demo.isOn ? Demo.sentTime : Date()
        let arrival = now.addingTimeInterval(left).formatted(date: .omitted, time: .shortened)
        return String(localized: "\(done) of \(total) · \(RouteText.duration(left)) left · arrival \(arrival)",
                      comment: "Route progress while moving, e.g. 1.2 km of 3.4 km · 4 min left · arrival 14:32")
    }
}
