import CoreLocation
import LocSimCore
import SwiftUI

/// A track picked to play: its first point is set, then it moves along like Move Here.
struct TrackStart {
    let path: RoutePath
    let profile: SpeedProfile
    /// The speeds from the file, so the route bar can go back to them.
    let recorded: SpeedProfile?
    /// How many times faster than recorded `recorded` plays.
    let factor: Int
    let name: String
}

/// What a GPX file holds: tracks to play and places to add to Favorites.
struct GPXImportView: View {
    enum SpeedChoice: Hashable {
        /// The speeds the track was recorded at, this many times faster.
        case recorded(Int)
        case preset(Int)
        case custom
    }

    @EnvironmentObject private var session: SimulationSession
    @EnvironmentObject private var favorites: FavoriteList
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingsKey.keepAlive) private var keepAlive = true
    let opened: GPXImport.Opened
    let onPlay: (TrackStart) -> Void

    @State private var unchecked: Set<Int> = []
    /// The favorites added from this file, so Undo removes exactly them.
    @State private var added: [UUID] = []
    @State private var trackIndex = 0
    @State private var choice = SpeedChoice.preset(0)
    @State private var customText = ""
    private let unit = RouteText.unit
    /// Well below what the iCloud key-value store takes, so a synced list always fits.
    private static let listLimit = 64_000

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(opened.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
                // Here, not on the switch: turned on, its section disappears in the same update.
                .onChange(of: keepAlive) { _, on in session.keepAliveChanged(on) }
        }
        .onAppear { pickTrack(0) }
    }

    @ViewBuilder
    private var content: some View {
        if let failure = opened.failure {
            ContentUnavailableView("Can't Open File", systemImage: "doc.questionmark",
                                   description: Text(failure.message))
        } else if opened.places.isEmpty && opened.tracks.isEmpty {
            ContentUnavailableView("Nothing to Import", systemImage: "doc.questionmark",
                                   description: Text("This GPX file has no places, routes or tracks."))
        } else {
            Form {
                if !opened.tracks.isEmpty { trackSections }
                if !opened.places.isEmpty { placesSection }
            }
        }
    }

    // MARK: - Tracks

    private var track: GPXImport.Opened.Track { opened.tracks[min(trackIndex, opened.tracks.count - 1)] }

    @ViewBuilder
    private var trackSections: some View {
        let plan = track.plan
        Section {
            if opened.tracks.count > 1 {
                Picker("Track", selection: Binding(get: { trackIndex }, set: { pickTrack($0) })) {
                    ForEach(opened.tracks.indices, id: \.self) { index in
                        Text(verbatim: opened.tracks[index].name).tag(index)
                    }
                }
                .pickerStyle(.menu)
            }
            LabeledContent("Distance", value: RouteText.distance(plan.length, unit))
            // Always there, so the speed field below does not move once a valid speed is typed.
            LabeledContent("Duration", value: duration(plan).map(RouteText.duration) ?? "–")
            speedPicker(plan)
            if choice == .custom {
                HStack {
                    TextField("Speed", text: $customText)
                        .keyboardType(.decimalPad)
                    Text(RouteText.unitSpeed(unit).symbol)
                        .foregroundStyle(.secondary)
                }
            }
            if let problem = problem(plan) {
                Text(problem)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(opened.tracks.count > 1 ? "Tracks" : "Track")
        } footer: {
            Text(trackFooter)
        }
        if session.routeNeedsBackground {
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
        if session.routeRestLeft > 0 {
            Section {
                // Counts down on its own while the sheet is open.
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    Label(RouteText.restHint(session.routeRestLeft), systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                }
            }
        }
        Section {
            let enabled = canPlay(plan)
            Button {
                play()
            } label: {
                Label("Play Track", systemImage: "play.fill")
                    .foregroundStyle(Self.buttonStyle(enabled))
            }
            .disabled(!enabled)
        }
    }

    /// In a form a disabled button keeps its colors; it is greyed out here so it looks unavailable.
    private static func buttonStyle(_ enabled: Bool) -> AnyShapeStyle {
        enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)
    }

    private func speedPicker(_ plan: TrackPlan) -> some View {
        // A menu: one row, with the choice and its speed on the right.
        Picker("Speed", selection: $choice) {
            if plan.hasTimes {
                Text("As Recorded").tag(SpeedChoice.recorded(1))
                Text("As Recorded, 2× Faster").tag(SpeedChoice.recorded(2))
                Text("As Recorded, 4× Faster").tag(SpeedChoice.recorded(4))
            }
            ForEach(RouteText.presetTitles.indices, id: \.self) { index in
                Text(verbatim: "\(RouteText.presetTitles[index]) · \(RouteText.speed(RouteSpeed.presets(unit)[index], unit))")
                    .tag(SpeedChoice.preset(index))
            }
            Text("Custom").tag(SpeedChoice.custom)
        }
        .pickerStyle(.menu)
    }

    private var trackFooter: String {
        [
            track.plan.hasTimes ? nil : String(localized: "The file has no times, so choose a speed."),
            track.segments > 1
                ? String(localized: "Gaps between the parts of the track are crossed in a straight line.") : nil,
            String(localized: "Playing sets the first point of the track, then moves along it."),
            track.plan.hasTimes ? String(localized: "Time spent standing is left out.") : nil,
        ].compactMap { $0 }.joined(separator: " ")
    }

    /// The recorded speeds first; a file without times starts at the first speed, as Move Here does.
    private func pickTrack(_ index: Int) {
        guard opened.tracks.indices.contains(index) else { return }
        trackIndex = index
        if opened.tracks[index].plan.hasTimes {
            if case .recorded = choice {} else { choice = .recorded(1) }
        } else if case .recorded = choice {
            choice = .preset(0)
        }
    }

    private func profile(_ plan: TrackPlan) -> SpeedProfile? {
        switch choice {
        case .recorded(let factor):
            return plan.recorded(factor: Double(factor))
        case .preset(let index):
            return .constant(RouteSpeed.metersPerSecond(RouteSpeed.presets(unit)[index], unit))
        case .custom:
            return RouteText.parse(customText, unit).map { .constant(RouteSpeed.metersPerSecond($0, unit)) }
        }
    }

    private func duration(_ plan: TrackPlan) -> Double? {
        profile(plan).map { $0.time(from: 0, to: plan.length) }
    }

    /// The limits of Move Here; a longer track is not cut short, it does not play.
    private func problem(_ plan: TrackPlan) -> String? {
        if plan.length > MovementLimit.maxLength {
            return String(localized: "Tracks can be up to \(RouteText.distance(MovementLimit.maxLength, unit)) long.")
        }
        if let duration = duration(plan), duration > MovementLimit.maxMoving {
            return String(localized: "Tracks can move for up to \(RouteText.duration(MovementLimit.maxMoving)). Choose a faster speed.")
        }
        if choice == .custom, profile(plan) == nil, !customText.trimmingCharacters(in: .whitespaces).isEmpty {
            return RouteText.rangeHint(unit)
        }
        return nil
    }

    private func canPlay(_ plan: TrackPlan) -> Bool {
        profile(plan) != nil && problem(plan) == nil && !session.routeNeedsBackground && session.routeRestLeft == 0
    }

    private func play() {
        let plan = track.plan
        guard let profile = profile(plan) else { return }
        // The route bar offers the recorded speeds as they were chosen here, or as recorded.
        let recorded: SpeedProfile?
        var factor = 1
        if case .recorded(let chosen) = choice {
            recorded = profile
            factor = chosen
        } else {
            recorded = plan.recorded()
        }
        onPlay(TrackStart(path: plan.path, profile: profile, recorded: recorded, factor: factor, name: track.name))
    }

    // MARK: - Places

    private var placesSection: some View {
        let places = opened.places
        let saved = savedPlaces
        let chosen = places.indices.filter { !saved.contains($0) && !unchecked.contains($0) }
        let fitting = fittingCount(chosen)
        return Section {
            ForEach(places.indices, id: \.self) { index in
                placeRow(places[index], saved: saved.contains(index), checked: !unchecked.contains(index)) {
                    if unchecked.contains(index) { unchecked.remove(index) } else { unchecked.insert(index) }
                }
            }
            if added.isEmpty {
                Button {
                    add(chosen.prefix(fitting).map { favorite(places[$0]) })
                } label: {
                    Label(addTitle(fitting), systemImage: "star.fill")
                        .foregroundStyle(Self.buttonStyle(fitting > 0))
                }
                .disabled(fitting == 0)
            } else {
                Button("Undo", role: .destructive) { undo() }
            }
        } header: {
            Text("Places")
        } footer: {
            if !added.isEmpty {
                Text(added.count == 1 ? String(localized: "Added 1 place to Favorites.")
                                      : String(localized: "Added \(added.count) places to Favorites."))
            } else if fitting < chosen.count {
                Text("Only \(fitting) of \(chosen.count) places fit in Favorites.")
            }
        }
    }

    private func addTitle(_ count: Int) -> String {
        switch count {
        case 0: return String(localized: "Add to Favorites")
        case 1: return String(localized: "Add 1 Place to Favorites")
        default: return String(localized: "Add \(count) Places to Favorites")
        }
    }

    private func placeRow(
        _ place: GPXImport.Opened.Place, saved: Bool, checked: Bool, toggle: @escaping () -> Void
    ) -> some View {
        Button(action: toggle) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: place.name)
                        .foregroundStyle(.primary)
                    Text(saved ? String(localized: "Already in Favorites") : CoordinateParser.format(coordinate(place)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: !saved && checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(saved ? Color.secondary : Color.accentColor)
                    .accessibilityHidden(true)
            }
        }
        .disabled(saved || !added.isEmpty)
        .accessibilityAddTraits(!saved && checked ? .isSelected : [])
    }

    private func coordinate(_ place: GPXImport.Opened.Place) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
    }

    private func favorite(_ place: GPXImport.Opened.Place) -> Favorite {
        Favorite(name: place.name, latitude: place.latitude, longitude: place.longitude)
    }

    /// Places already in Favorites, by the rule the iCloud merge uses: same name, within a meter.
    /// Only favorites with the same name are compared, so a large file stays quick.
    private var savedPlaces: Set<Int> {
        let byName = Dictionary(grouping: favorites.items, by: \.name)
        var saved = Set<Int>()
        for (index, place) in opened.places.enumerated() {
            guard let same = byName[place.name] else { continue }
            let c = coordinate(place)
            if same.contains(where: { $0.coordinate.distance(to: c) < 1 }) { saved.insert(index) }
        }
        return saved
    }

    /// How many of the chosen places fit, in order, so the stored list stays below the limit.
    private func fittingCount(_ chosen: [Int]) -> Int {
        // A JSON array: the brackets and a comma between two entries.
        var total = 1 + ((try? JSONEncoder().encode(favorites.items).count) ?? Self.listLimit)
        var count = 0
        for index in chosen {
            total += opened.places[index].size + 1
            guard total <= Self.listLimit else { break }
            count += 1
        }
        return count
    }

    private func add(_ new: [Favorite]) {
        guard !new.isEmpty else { return }
        favorites.items.append(contentsOf: new)
        added = new.map(\.id)
        AccessibilityNotification.Announcement(
            new.count == 1 ? String(localized: "Added 1 place to Favorites.")
                           : String(localized: "Added \(new.count) places to Favorites.")).post()
    }

    /// Removes only what this import added, also when renamed meanwhile: it is the same favorite.
    private func undo() {
        let ids = Set(added)
        favorites.items.removeAll { ids.contains($0.id) }
        added = []
    }
}
