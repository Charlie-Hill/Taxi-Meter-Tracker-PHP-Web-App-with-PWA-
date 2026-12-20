import AppIntents
import SwiftUI

@main struct TaxiMeterApp: App {
    init() { _ = Model.shared } // ready for Siri and widget buttons even when no screen is open

    var body: some Scene { WindowGroup { RootView() } }
}

private struct RootView: View {
    @Environment(\.scenePhase) private var phase
    private let model = Model.shared

    var body: some View {
        Group { if model.signedIn { MeterScreen() } else { SignInScreen() } }
            .environment(model)
            .tint(Color.taxi).foregroundStyle(Color.ink)
            .preferredColorScheme(.dark)
            .onChange(of: phase, initial: true) { _, p in
                if p == .active { model.screen("phone", visible: true) }
                if p == .background { model.screen("phone", visible: false) }
            }
    }
}

/// "Hey Siri, start Taxi Meter" - hands-free control in the car, with or without the CarPlay app.
struct SiriShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: HireIntent(), phrases: ["Start \(.applicationName)", "Hire \(.applicationName)"], shortTitle: "Hire", systemImageName: "play.fill")
        AppShortcut(intent: PauseIntent(), phrases: ["Pause \(.applicationName)", "Resume \(.applicationName)"], shortTitle: "Pause", systemImageName: "pause.fill")
        AppShortcut(intent: StopIntent(), phrases: ["Stop \(.applicationName)"], shortTitle: "Stop", systemImageName: "stop.fill")
    }
}
