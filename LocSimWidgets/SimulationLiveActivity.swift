import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct LocSimWidgets: WidgetBundle {
    var body: some Widget {
        SimulationLiveActivity()
        LocationStatusWidget()
        if #available(iOS 18.0, *) {
            SetLastLocationControl()
            ClearLocationControl()
        }
    }
}

/// What the activity says about the simulation; outdated wins over the rest.
private enum Status {
    case connecting, active, moving, paused, reconnecting, stale

    init(_ context: ActivityViewContext<SimulationActivityAttributes>) {
        if context.isStale {
            self = .stale
        } else if context.state.connecting {
            self = .connecting
        } else if context.state.reconnecting {
            self = .reconnecting
        } else if let route = context.state.route {
            self = route.end == nil ? .paused : .moving
        } else {
            self = .active
        }
    }

    var symbol: String {
        switch self {
        case .connecting: return "location"
        case .active: return "location.fill"
        case .moving: return "location.north.fill"
        case .paused: return "pause.circle.fill"
        case .reconnecting: return "location.slash.fill"
        case .stale: return "location.slash"
        }
    }

    var color: Color {
        switch self {
        case .connecting, .active, .moving, .paused: return .blue
        case .reconnecting: return .orange
        case .stale: return .gray
        }
    }

    /// Nothing is set yet while connecting, an outdated start time says nothing, and a paused route
    /// stands at a point set long after that time.
    var showsTime: Bool { self != .connecting && self != .stale && self != .paused }

    /// These captions are long in some languages and may take two lines.
    var captionLines: Int { self == .stale || self == .connecting ? 2 : 1 }

    /// Gray text is too faint on the Lock Screen; the outdated hint must stay readable.
    var textColor: Color { self == .stale ? .primary : color }

    /// Always says that the location is simulated, so it is never taken for the real one.
    var caption: String {
        switch self {
        case .connecting: return String(localized: "Connecting · Location not set yet")
        case .active: return String(localized: "Simulated location")
        case .moving: return String(localized: "Simulated location · Moving")
        case .paused: return String(localized: "Simulated location · Paused")
        case .reconnecting: return String(localized: "Simulated location · Reconnecting")
        case .stale: return String(localized: "Open LocSim to check the location")
        }
    }
}

struct SimulationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SimulationActivityAttributes.self) { context in
            LockScreenView(context: context)
                .padding(14)
                .modifier(GlassBackground())
        } dynamicIsland: { context in
            let status = Status(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StatusIcon(status: status)
                        .font(.title2)
                        .padding(.leading, 4)
                        // The caption in the center says the same.
                        .accessibilityHidden(true)
                }
                // Only seen unlocked, where a running timer updates; the Lock Screen shows the start time.
                DynamicIslandExpandedRegion(.trailing) {
                    if status == .moving, let end = context.state.route?.end {
                        Text(end, style: .time)
                            .font(.headline.monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.trailing, 4)
                            .accessibilityLabel(Text("Arrival \(Text(end, style: .time))",
                                                     comment: "When a route arrives, e.g. Arrival 3:42 PM"))
                    } else if status.showsTime {
                        ElapsedTime(since: context.state.startedAt)
                            .font(.headline)
                            .padding(.trailing, 4)
                    }
                }
                // iOS sizes the center region to its content and centers it, so only the
                // caption goes there. Name and coordinate share the full-width bottom region,
                // where they start at the same edge, a little right of the status icon.
                DynamicIslandExpandedRegion(.center) {
                    Text(status.caption)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(status.textColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .bottom, spacing: 0) {
                        // As wide as the status icon above, so the text starts right of it.
                        StatusIcon(status: status)
                            .font(.title2)
                            .padding(.leading, 4)
                            .hidden()
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(placeName(context.state))
                                .font(.headline)
                                .lineLimit(1)
                            if let route = context.state.route {
                                RouteBar(route: route, stale: context.isStale)
                                    .padding(.top, 4)
                                // Outdated, distance and speed may no longer be true.
                                if let detail = route.detail, !context.isStale {
                                    Text(detail)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.primary.opacity(0.8))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                        // Read with the bar.
                                        .accessibilityHidden(true)
                                }
                            } else {
                                Text(context.state.coordinate)
                                    .accessibilityLabel(Text(context.state.spokenCoordinate ?? context.state.coordinate))
                                    .font(.footnote.monospacedDigit().weight(.medium))
                                    // Gray on the black island is too faint for digits.
                                    .foregroundStyle(.primary.opacity(0.8))
                                    .lineLimit(1)
                                    // Shrinks rather than cutting off digits next to a long Clear label.
                                    .minimumScaleFactor(0.7)
                            }
                        }
                        .padding(.leading, Metrics.islandIndent)
                        .accessibilityElement(children: .combine)
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                        ClearButton()
                            .padding(.trailing, 4)
                    }
                }
            } compactLeading: {
                StatusIcon(status: status)
            } compactTrailing: {
                // Left empty on purpose: a running clock next to the camera is distracting.
                // The time is on the Lock Screen and when expanded.
                EmptyView()
            } minimal: {
                StatusIcon(status: status)
            }
            .keylineTint(status.color)
        }
    }
}

// Text follows the system: dark on the light glass, white on the dark one. In Always On the
// glass turns dark in both modes, so all text is white there.
private struct LockScreenView: View {
    let context: ActivityViewContext<SimulationActivityAttributes>
    // Always On: the screen is dimmed, colors and gray text lose most of their contrast.
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        let status = Status(context)
        // Three rows, so the place name gets the full width: long words like "Zurücksetzen"
        // would otherwise cut it off next to the Clear button.
        HStack(alignment: .top, spacing: 12) {
            StatusIcon(status: status)
                .font(.title2)
                .padding(.top, 2)
                // Read out with the text next to it.
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        // The icon carries the color: orange or blue text is too faint on light glass.
                        Text(status.caption)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(dimmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .lineLimit(status.captionLines)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 8)
                        if status == .moving, let end = context.state.route?.end {
                            ArrivalTime(at: end)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(dimmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        } else if status.showsTime {
                            StartTime(since: context.state.startedAt)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(dimmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        }
                    }
                    Text(placeName(context.state))
                        .font(.headline)
                        .foregroundStyle(dimmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .combine)
                HStack(alignment: .center) {
                    if let route = context.state.route {
                        RouteBar(route: route, stale: context.isStale)
                    } else {
                        Text(context.state.coordinate)
                            .accessibilityLabel(Text(context.state.spokenCoordinate ?? context.state.coordinate))
                            .font(.footnote.monospacedDigit().weight(.medium))
                            // Not gray: on the clear glass over a dark wallpaper gray digits vanish,
                            // and in Always On gray fades too much.
                            .foregroundStyle(dimmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 8)
                    ClearButton()
                }
                .padding(.top, 4)
                // Outdated, distance and speed may no longer be true.
                if let detail = context.state.route?.detail, !context.isStale {
                    Text(detail)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(dimmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        // Read with the bar, before the Clear button.
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

/// Without a tint iOS draws a nearly solid plate. A clear tint leaves only the blurred
/// wallpaper, like the system's own glass. In Always On the wallpaper stays visible, only
/// dimmed, so a light one would swallow the white text there; a dark fill keeps it readable.
/// The fill is part of the content: iOS does not reliably re-read a changed tint on wake,
/// which left the activity dark after leaving Always On.
private struct GlassBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLuminanceReduced) private var dimmed

    func body(content: Content) -> some View {
        content
            .background(dimmed ? Color.black.opacity(0.6) : Color.clear)
            .activityBackgroundTint(Self.tint)
            .activitySystemActionForegroundColor(dimmed || colorScheme == .dark ? .white : .black)
    }

    // Before iOS 26 a clear tint has no blur behind it, so text would stand on the bare wallpaper.
    private static var tint: Color? {
        if #available(iOS 26.0, *) { return .clear }
        return nil
    }
}

private struct StatusIcon: View {
    let status: Status
    // Always On dims colors until they are hard to see; white stays readable.
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Image(systemName: status.symbol)
            .foregroundStyle(dimmed ? .white : status.color)
            .accessibilityLabel(status.caption)
    }
}

/// Counts up on its own, without updates from the app, and without an upper limit.
private struct ElapsedTime: View {
    let since: Date

    var body: some View {
        // A timer takes all the width it is offered, which squeezes the place name.
        Text(since, style: .timer)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 76, alignment: .trailing)
    }
}

/// When the location was set. A running timer would show dashes on the locked screen and in
/// Always On, and a fixed time needs no updates.
private struct StartTime: View {
    let since: Date

    var body: some View {
        Text("Since \(Text(since, style: .time))", comment: "When the simulated location was set, e.g. Since 9:16 AM")
            .monospacedDigit()
            .lineLimit(1)
            .multilineTextAlignment(.trailing)
    }
}

/// When a route arrives at the current speed. A fixed time, like the start time, needs no updates.
private struct ArrivalTime: View {
    let at: Date

    var body: some View {
        Text("Arrival \(Text(at, style: .time))", comment: "When a route arrives, e.g. Arrival 3:42 PM")
            .monospacedDigit()
            .lineLimit(1)
            .multilineTextAlignment(.trailing)
    }
}

private struct ClearButton: View {
    // Always On dims colors until they are hard to see; white stays readable.
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Button(intent: StopSimulationIntent()) {
            // Never wrapped: long words like "Zurücksetzen" would break; the place name gives way.
            Label("Clear", systemImage: "arrow.uturn.backward")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(dimmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: 30)
        }
        // A neutral translucent fill: blue is kept for the status. The glass button style is
        // not drawn in Live Activities (tested on iOS 27), the button disappears with it.
        .buttonStyle(.bordered)
        .tint(dimmed ? .white : .primary)
        .accessibilityLabel(Text("Clear the simulated location"))
    }
}

/// On a route the name is the destination. A label, so that a place without a name reads well too.
private func placeName(_ state: SimulationActivityAttributes.ContentState) -> String {
    guard state.route != nil else { return state.name }
    return String(localized: "Destination: \(state.name)",
                  comment: "Destination of a route in the Live Activity, e.g. Destination: Berlin")
}

/// Fills on its own from two dates while moving, so the app needs no update per point. Outdated,
/// it stands still: LocSim may have ended, and the location with it.
private struct RouteBar: View {
    let route: SimulationActivityAttributes.ContentState.Route
    let stale: Bool
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Group {
            if !stale, let start = route.start, let end = route.end, start < end {
                ProgressView(timerInterval: start...end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                ProgressView(value: done)
            }
        }
        .progressViewStyle(.linear)
        .tint(dimmed ? .white : .blue)
        .accessibilityLabel(Text("Route progress", comment: "VoiceOver label of the progress bar in the Live Activity"))
        .accessibilityValue(spokenValue)
    }

    private var done: Double { min(max(route.done, 0), 1) }

    /// Distance left and speed, from the line below the bar, which VoiceOver skips.
    private var spokenValue: Text {
        if !stale, let detail = route.detail { return Text(detail) }
        return Text(done, format: .percent.precision(.fractionLength(0)))
    }
}

private enum Metrics {
    /// Space between the status icon and the start of name and coordinate.
    static let islandIndent: CGFloat = 10
}
