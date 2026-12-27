// Profile, app settings and the way in to reports and the admin screens.
import SwiftUI

struct MoreScreen: View {
    @Environment(Model.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section("You") {
                        item("person", model.user.name, profileNote) { ProfileScreen() }
                        item("chart.bar", "Reports and earnings", "Takings, hours, CSV export") { ReportsScreen() }
                        item("slider.horizontal.3", "App settings", "Theme, screen, sounds, GPS simulator") { AppSettingsScreen() }
                    }
                    if model.admin {
                        Section("Admin") {
                            item("building.2", "Company and receipts", model.settings["company_name"] ?? "") { CompanyScreen() }
                            item("gauge.with.needle", "Tariffs", "\(model.boot?.tariffs.count ?? 0) active") { TariffsScreen() }
                            item("plus.circle", "Extras", "Luggage, airport fees, soiling…") { ExtrasScreen() }
                            item("person.2", "Drivers and users", "Accounts and access") { UsersScreen() }
                            item("car", "Vehicles", "Registrations and plates") { VehiclesScreen() }
                            item("envelope", "Email", model.settings["mail_configured"] == "1" ? "Configured" : "Not set up") { EmailScreen() }
                            item("map", "Live map", "Drivers on duty and active jobs") { LiveScreen() }
                            item("link", "Customer booking page", "Share your online booking link") { BookingLinkScreen() }
                        }
                    }
                    Section {
                        Button("Sign out", role: .destructive) { model.signOut() }
                    } footer: {
                        Text("\(model.user.email)\nServer version \(model.boot?.config.version ?? "")")
                    }
                }
                .listRowBackground(Color.surface)
            }
            .page("More")
        }
    }

    private var profileNote: String {
        let car = model.vehicles.first { $0.id == model.user.vehicleId }?.reg ?? "No vehicle selected"
        let badge = model.user.badgeNo ?? ""
        return badge.isEmpty ? car : "Badge \(badge) · \(car)"
    }

    private func item<Page: View>(_ symbol: String, _ title: String, _ note: String, @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink { page() } label: {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).bold()
                    if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.muted) }
                }
            } icon: { Image(systemName: symbol).foregroundStyle(Color.link) }
        }
    }
}

private struct ProfileScreen: View {
    @Environment(Model.self) private var model
    @State private var name = ""
    @State private var phone = ""
    @State private var badge = ""
    @State private var vehicle: Int?
    @State private var current = ""
    @State private var password = ""

    var body: some View {
        Form {
            Group {
                Section {
                    Entry("Name", $name, .name)
                    Entry("Phone", $phone, .phone)
                    Entry("Badge / licence no.", $badge)
                    VehiclePicker(vehicle: $vehicle)
                    TaskButton("Save profile", "checkmark") {
                        try await API.shared.post("auth.profile", ["name": name, "phone": phone, "badge_no": badge, "vehicle_id": vehicle as Any? ?? NSNull()])
                        try await model.loadBoot()
                        model.say("Profile saved")
                    }
                } footer: { Text("The badge number is printed on receipts. Choose the vehicle you are driving today.") }
                Section {
                    Entry("Current password", $current, .secret)
                    Entry("New password", $password, .secret, hint: "At least 8 characters")
                    TaskButton("Change password", "key") {
                        try await API.shared.post("auth.password", ["current": current, "password": password])
                        current = ""; password = ""
                        model.say("Password changed. Other devices were signed out.")
                    }
                }
            }
            .listRowBackground(Color.surface)
        }
        .page("Profile")
        .onAppear {
            let u = model.user
            (name, phone, badge, vehicle) = (u.name, u.phone ?? "", u.badgeNo ?? "", u.vehicleId)
        }
    }
}

struct VehiclePicker: View {
    @Environment(Model.self) private var model
    @Binding var vehicle: Int?
    var body: some View {
        Picker("Vehicle", selection: $vehicle) {
            Text("None").tag(Int?.none)
            ForEach(model.vehicles) { v in Text("\(v.reg) · \(v.summary)").tag(Int?.some(v.id)) }
        }
    }
}

private struct AppSettingsScreen: View {
    @Environment(Model.self) private var model
    @AppStorage("theme") private var theme = "dark"
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage("sounds") private var sounds = true
    @AppStorage("speedoMax") private var speedoMax = 80
    @State private var route: Int?

    var body: some View {
        Form {
            Group {
                Section {
                    Picker("Theme", selection: $theme) { Text("Dark").tag("dark"); Text("Light").tag("light"); Text("Auto").tag("auto") }.pickerStyle(.segmented)
                } footer: { Text("Dark is easiest on the eyes when driving at night.") }
                Section {
                    Toggle(isOn: Binding { model.duty } set: { model.setDuty($0) }) {
                        Text("On duty")
                        Text("Receive job alerts and share your location with dispatch")
                    }
                    Toggle(isOn: $keepAwake) {
                        Text("Keep screen awake")
                        Text("While the meter is open or running")
                    }
                    Toggle(isOn: $sounds) {
                        Text("Job alert sounds")
                        Text("Sound and vibrate for new jobs")
                    }
                    Picker("Speedometer scale", selection: $speedoMax) { ForEach([60, 80, 100, 120, 140, 160], id: \.self) { Text("\($0)") } }
                }
                Section {
                    Picker("Route", selection: $route) {
                        Text("Random drive near me").tag(Int?.none)
                        ForEach(model.routes.filter { $0.polyline != nil }) { r in Text(r.name).tag(Int?.some(r.id)) }
                    }
                    if model.simulating {
                        Button("Stop simulation", systemImage: "stop.fill") { model.stopSimulating() }
                    } else {
                        TaskButton("Start simulation", "car") { try await model.simulate(model.routes.first { $0.id == route }) }
                    }
                } header: { Text("GPS simulator") } footer: {
                    Text("Drives a route virtually, to test the meter and CarPlay without moving. Real GPS is ignored while it runs. Trips you complete are saved as real trips.")
                }
                Section {
                    LabeledContent("Updates waiting to sync", value: "\(model.unsynced)")
                }
            }
            .listRowBackground(Color.surface)
        }
        .page("App settings")
        .task { await model.loadRoutes() }
    }
}
