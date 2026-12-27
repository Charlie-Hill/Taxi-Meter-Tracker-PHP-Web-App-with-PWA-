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

/// Palette from assets/css/app.css. The app follows its theme setting; the widgets are always dark.
extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
    private static let widget = Bundle.main.bundlePath.hasSuffix(".appex")
    private static func theme(_ light: UInt32, _ dark: UInt32) -> Color {
        if widget { return Color(hex: dark) }
        let day = UIColor(Color(hex: light)), night = UIColor(Color(hex: dark))
        return Color(UIColor { $0.userInterfaceStyle == .light ? day : night })
    }
    static let bg = theme(0xf4f5f7, 0x0b0d10), surface = theme(0xffffff, 0x14171c)
    static let surface2 = theme(0xf3f4f6, 0x1b1f26), surface3 = theme(0xe8eaee, 0x232831)
    static let line = theme(0xe2e5ea, 0x2a303a), ink = theme(0x111418, 0xf2f4f7), muted = theme(0x6b7380, 0x8b93a1)
    static let ok = theme(0x138a4a, 0x2ecc71), bad = theme(0xd92d33, 0xff5a5f), info = theme(0x1f6fd1, 0x4da3ff)
    static let taxi = Color(hex: 0xffc400), onTaxi = Color(hex: 0x141414)
    static let fare = theme(0x111418, 0xffc400), bar = theme(0xc99700, 0xffc400)
    static let link = theme(0x7a5c00, 0xffc400) // the yellow is unreadable as text on white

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
            .foregroundStyle(Color.fare).lineLimit(1).minimumScaleFactor(0.5)
    }
}
