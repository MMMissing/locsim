import SwiftUI

/// Technical state for testers, in TestFlight and Xcode builds only: memory, CPU, connection,
/// route and settings, to copy into a report. No coordinates or place names.
struct DebugView: View {
    @EnvironmentObject private var session: SimulationSession
    @AppStorage(SettingsKey.routeRate) private var routeRate = RoutePlayer.defaultRate
    @AppStorage(SettingsKey.haptics) private var haptics = true
    @AppStorage(SettingsKey.mapOffsetOverride) private var mapOffsetOverride = MapOffset.Override.automatic.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var sampler = ProcessSampler()
    @State private var copied = 0
    @State private var copiedAt: Date?

    var body: some View {
        List {
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .font(.footnote.monospaced())
                }
            }
            Section {
                Picker(selection: $routeRate) {
                    ForEach(RoutePlayer.rates, id: \.self) { rate in
                        Text(verbatim: "\(rate)").tag(rate)
                    }
                } label: {
                    Text(verbatim: "Route points per second, at most")
                }
            } footer: {
                Text(verbatim: "More points move more smoothly in other apps and cost more CPU. A running route uses it from its next point.")
            }
            Section {
                Picker(selection: $mapOffsetOverride) {
                    ForEach(MapOffset.Override.allCases, id: \.self) { option in
                        Text(verbatim: option.rawValue).tag(option.rawValue)
                    }
                } label: {
                    Text(verbatim: "Map offset in China")
                }
                .onChange(of: mapOffsetOverride) { _, _ in
                    session.mapOffsetChanged()
                    session.coordinateFormatChanged()
                }
            } footer: {
                Text(verbatim: "Automatic follows the comparison of map and location fix. Offset converts positions in mainland China as if the map showed GCJ-02.")
            }
            Section {
                Button {
                    Survey.reset()
                } label: {
                    Text(verbatim: "Reset survey")
                }
            } footer: {
                Text(verbatim: "Offers the survey again at the next launch, as if it was never offered or sent, with a new sender. Apple's DeviceCheck still lets each iPhone send once; builds run from Xcode invite on every launch, can send again and mark their answers as test answers.")
            }
            Section {
                Button {
                    Clipboard.copy(lines.joined(separator: "\n"))
                    copied += 1
                    copiedAt = Date()
                    AccessibilityNotification.Announcement(String(localized: "Copied")).post()
                } label: {
                    // For two seconds; the sampler redraws the screen every second.
                    if let copiedAt, Date().timeIntervalSince(copiedAt) < 2 {
                        Label("Copied", systemImage: "checkmark")
                    } else {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                }
            }
        }
        .navigationTitle("Debug Info")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(trigger: copied) { _, _ in haptics ? .success : nil }
        .onAppear { sampler.start() }
        .onDisappear { sampler.stop() }
        // In the background it would wake LocSim every second and add to the CPU of a route.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { sampler.stop() } else if phase == .active { sampler.start() }
        }
    }

    private var lines: [String] {
        [ProcessStats.appLine, ProcessStats.buildLine, sampler.line] + session.debugLines() + [MapOffset.debugLine, Survey.debugLine]
    }
}
