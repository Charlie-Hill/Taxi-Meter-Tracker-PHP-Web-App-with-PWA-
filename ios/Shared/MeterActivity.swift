// Shared by the app and the widget extension: Live Activity data, the app palette and meter commands.
import ActivityKit
import AppIntents
import SwiftUI

struct MeterActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var status: String       // HIRED, PAUSED, STOPPED
        var fare: String         // "6.00"
        var distance: String
        var tariff: String
        var clock: String        // shown when not running
        var runningSince: Date?  // the system ticks the clock from here, without waking the app
    }
}

enum MeterCommand {
    case hire, pause, stop
    /// Set by the app. LiveActivityIntents run in the app's process, so no App Group is needed.
    @MainActor static var run: (MeterCommand) -> String = { _ in "Open Taxi Meter first." }
}

struct HireIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start meter"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(MeterCommand.run(.hire))")
    }
}
struct PauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume meter"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(MeterCommand.run(.pause))")
    }
}
struct StopIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop meter"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(MeterCommand.run(.stop))")
    }
}

/// Dark palette from assets/css/app.css.
extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
    static let bg = Color(hex: 0x0b0d10), surface = Color(hex: 0x14171c), surface2 = Color(hex: 0x1b1f26), surface3 = Color(hex: 0x232831)
    static let line = Color(hex: 0x2a303a), ink = Color(hex: 0xf2f4f7), muted = Color(hex: 0x8b93a1)
    static let taxi = Color(hex: 0xffc400), ok = Color(hex: 0x2ecc71), bad = Color(hex: 0xff5a5f), info = Color(hex: 0x4da3ff)

    static func status(_ s: String) -> Color { ["HIRED": bad, "PAUSED": info, "STOPPED": taxi][s] ?? ok }
}

struct StatusPill: View {
    var status: String
    var size: CGFloat = 14
    var body: some View {
        Text(status).font(.system(size: size, weight: .heavy)).tracking(size * 0.12).lineLimit(1).fixedSize()
            .padding(.horizontal, size * 0.8).padding(.vertical, size * 0.4)
            .foregroundStyle(status == "HIRED" || status == "PAUSED" ? .white : Color(hex: 0x111111))
            .background(Color.status(status), in: .rect(cornerRadius: size * 0.55))
    }
}

struct FareText: View {
    var fare: String
    var size: CGFloat
    var body: some View {
        (Text("£").font(.system(size: size * 0.42, weight: .bold, design: .monospaced))
            + Text(fare).font(.system(size: size, weight: .bold, design: .monospaced)))
            .foregroundStyle(Color.taxi).lineLimit(1).minimumScaleFactor(0.5)
    }
}
