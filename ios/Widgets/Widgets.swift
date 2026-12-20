// CarPlay Dashboard (iOS 26+), Lock Screen and Dynamic Island. None of this needs a CarPlay entitlement.
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct TaxiWidgets: WidgetBundle {
    var body: some Widget {
        MeterLiveActivity()
        MeterControls()
    }
}

struct MeterLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeterActivity.self) { context in
            LiveMeter(s: context.state, stale: context.isStale)
                .activityBackgroundTint(.surface)
                .activitySystemActionForegroundColor(.taxi)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { StatusPill(status: s.status, size: 12) }
                DynamicIslandExpandedRegion(.trailing) { MeterClock(s: s).foregroundStyle(Color.muted) }
                DynamicIslandExpandedRegion(.center) { FareText(fare: s.fare, size: 36) }
                DynamicIslandExpandedRegion(.bottom) { MeterButtons(status: s.status) }
            } compactLeading: {
                Image(systemName: "car.fill").foregroundStyle(Color.status(s.status))
            } compactTrailing: {
                Text("£" + s.fare).monospacedDigit().bold().foregroundStyle(Color.taxi)
            } minimal: {
                Image(systemName: "car.fill").foregroundStyle(Color.status(s.status))
            }
        }
        .supplementalActivityFamilies([.small]) // CarPlay Dashboard
    }
}

private struct LiveMeter: View {
    @Environment(\.activityFamily) private var family
    var s: MeterActivity.ContentState
    var stale: Bool

    var body: some View {
        VStack(spacing: family == .small ? 2 : 10) {
            HStack {
                StatusPill(status: s.status, size: family == .small ? 10 : 13)
                Spacer()
                MeterClock(s: s)
            }
            HStack(alignment: .firstTextBaseline) {
                FareText(fare: s.fare, size: family == .small ? 34 : 46)
                Spacer()
                Text(s.distance).foregroundStyle(Color.ink)
            }
            if family != .small { MeterButtons(status: s.status) }
        }
        .font(.system(size: family == .small ? 13 : 16, weight: .semibold)).foregroundStyle(Color.muted)
        .padding(family == .small ? 10 : 16)
        .opacity(stale ? 0.4 : 1) // no update for a while: don't present an old fare as live
    }
}

private struct MeterClock: View {
    var s: MeterActivity.ContentState
    var body: some View {
        Group {
            if let since = s.runningSince {
                Text(timerInterval: since...since.addingTimeInterval(86_400), countsDown: false)
            } else {
                Text(s.clock)
            }
        }
        .monospacedDigit().multilineTextAlignment(.trailing).frame(maxWidth: 76, alignment: .trailing)
    }
}

private struct MeterButtons: View {
    var status: String
    var body: some View {
        if status != "STOPPED" {
            HStack(spacing: 10) {
                ActionButton(status == "PAUSED" ? "Resume" : "Pause", .surface3, PauseIntent())
                ActionButton("STOP", .bad, StopIntent())
            }
        }
    }
}

private struct ActionButton<I: AppIntent>: View {
    var title: String, color: Color, intent: I
    init(_ title: String, _ color: Color, _ intent: I) { self.title = title; self.color = color; self.intent = intent }
    var body: some View {
        Button(intent: intent) {
            Text(title).font(.system(size: 17, weight: .heavy)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(color, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain).frame(minHeight: 38, maxHeight: 56)
    }
}

/// HIRE / STOP for the CarPlay widget stack. Deliberately static: the fare is in the Live Activity.
struct MeterControls: Widget {
    struct Entry: TimelineEntry { let date = Date.now }
    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry() }
        func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
        func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
            completion(Timeline(entries: [Entry()], policy: .never))
        }
    }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "controls", provider: Provider()) { _ in
            VStack(spacing: 8) {
                ActionButton("HIRE", .ok, HireIntent())
                ActionButton("STOP", .bad, StopIntent())
            }
            .containerBackground(Color.surface, for: .widget)
        }
        .configurationDisplayName("Taxi Meter")
        .description("Start and stop the meter.")
        .supportedFamilies([.systemSmall])
    }
}
