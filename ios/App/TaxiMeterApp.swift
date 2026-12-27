import AppIntents
import SwiftUI

@main struct TaxiMeterApp: App {
    init() { _ = Model.shared } // ready for Siri and widget buttons even when no screen is open

    var body: some Scene { WindowGroup { RootView() } }
}

private struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @AppStorage("theme") private var theme = "dark"
    @AppStorage("keepAwake") private var keepAwake = true
    private let model = Model.shared

    /// Keeps the screen on while the meter is showing or running.
    private var stayOn: Bool { keepAwake && model.signedIn && (model.tab == "meter" || model.meter.active) }

    var body: some View {
        Group { if model.signedIn { MainScreen() } else { SignInScreen() } }
            .environment(model)
            .environment(\.timeZone, TariffPicker.london.timeZone).environment(\.locale, Locale(identifier: "en_GB"))
            .tint(Color.link).foregroundStyle(Color.ink)
            .preferredColorScheme(theme == "dark" ? .dark : theme == "light" ? .light : nil)
            .onChange(of: phase, initial: true) { _, p in
                if p == .active { model.screen("phone", visible: true) }
                if p == .background { model.screen("phone", visible: false) }
            }
            .onChange(of: stayOn, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
    }
}

private struct MainScreen: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            MeterScreen().tabItem { Label("Meter", systemImage: "gauge.with.needle") }.tag("meter")
            JobsScreen().tabItem { Label("Jobs", systemImage: "bell") }.tag("jobs").badge(model.openJobs.count + model.myJobs.count)
            RoutesScreen().tabItem { Label("Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }.tag("routes")
            TripsScreen().tabItem { Label("Trips", systemImage: "list.bullet.rectangle") }.tag("trips")
            MoreScreen().tabItem { Label("More", systemImage: "ellipsis") }.tag("more")
        }
        .safeAreaInset(edge: .top, spacing: 0) { if model.offline || model.unsynced > 0 { syncBar } }
        .modifier(Toasts())
    }

    private var syncBar: some View {
        let n = model.unsynced, updates = "\(n) update\(n == 1 ? "" : "s")"
        let text = !model.offline ? "Syncing \(updates)…" : n > 0 ? "Offline. \(updates) saved, will sync automatically" : "Offline. The meter keeps working"
        return Label(text, systemImage: model.offline ? "wifi.slash" : "arrow.triangle.2.circlepath")
            .font(.footnote.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
            .foregroundStyle(model.offline ? Color.onTaxi : .ink).background(model.offline ? Color.taxi : .surface3)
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
