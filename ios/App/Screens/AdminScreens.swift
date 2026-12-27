// Administrator screens: company, email, tariffs, extras, users, vehicles, live map and the booking link.
import MapKit
import SwiftUI

// MARK: Company and email

/// Edits server settings as plain text and sends back only what changed.
private struct SettingsForm<Content: View>: View {
    @Environment(Model.self) private var model
    private let title: String
    private let content: (Binding<[String: String]>) -> Content
    @State private var draft: [String: String] = [:]

    init(_ title: String, @ViewBuilder content: @escaping (Binding<[String: String]>) -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        Form { Group { content($draft) }.listRowBackground(Color.surface) }
            .page(title)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    TaskButton(action: save) { Text("Save").bold() }.disabled(changes.isEmpty)
                }
            }
            .onAppear { if draft.isEmpty { draft = model.settings } }
    }

    private var changes: [String: String] { draft.filter { model.settings[$0.key] != $0.value } }

    private func save() async throws {
        try await API.shared.post("settings.save", ["settings": changes])
        try await model.loadBoot()
        draft = model.settings
        model.say("Settings saved")
    }
}

private extension Binding where Value == [String: String] {
    func text(_ key: String) -> Binding<String> { Binding<String> { wrappedValue[key] ?? "" } set: { wrappedValue[key] = $0 } }
    func flag(_ key: String) -> Binding<Bool> { Binding<Bool> { wrappedValue[key] == "1" } set: { wrappedValue[key] = $0 ? "1" : "0" } }
}

private struct Choice: View {
    var label: String, selection: Binding<String>, options: [(String, String)]
    init(_ label: String, _ selection: Binding<String>, _ options: [(String, String)]) { self.label = label; self.selection = selection; self.options = options }
    var body: some View {
        Picker(label, selection: selection) { ForEach(options.indices, id: \.self) { i in Text(options[i].1).tag(options[i].0) } }
    }
}

struct CompanyScreen: View {
    var body: some View {
        SettingsForm("Company and receipts") { s in
            Section("Business") {
                Entry("Name", s.text("company_name"), .name)
                Entry("Phone", s.text("company_phone"), .phone)
                Entry("Email", s.text("company_email"), .email)
                Entry("Website", s.text("company_website"), .web)
                Entry("Address", s.text("company_address"))
                Choice("Licence type", s.text("licence_type"), [("Hackney Carriage", "Hackney Carriage"), ("Private Hire", "Private Hire"), ("Hackney Carriage & Private Hire", "Both")])
                Entry("Licensing authority", s.text("licensing_authority"), hint: "e.g. Leeds City Council")
            }
            Section("Receipts") {
                Entry("Number prefix", s.text("receipt_prefix"))
                Entry("VAT number", s.text("vat_number"), hint: "Blank if not registered")
                Entry("VAT rate %", s.text("vat_rate"), .money)
                TextField("Receipt footer", text: s.text("receipt_footer"), axis: .vertical)
                Toggle("Email receipts automatically", isOn: s.flag("auto_email_receipts"))
            }
            Section {
                Choice("Tariff switching", s.text("tariff_mode"), [("start", "Fixed at start of hire"), ("auto", "Switch at tariff times")])
                Choice("Bank holidays", s.text("bank_holiday_region"), [("england-and-wales", "England & Wales"), ("scotland", "Scotland"), ("northern-ireland", "Northern Ireland")])
                Entry("Extra holidays", s.text("extra_holidays"), .number, hint: "YYYY-MM-DD, …")
                Toggle("Drivers may change tariff", isOn: s.flag("allow_tariff_override"))
                Choice("Distance unit", s.text("distance_unit"), [("mi", "Miles"), ("km", "Kilometres")])
                Entry("Max GPS error (m)", s.text("gps_max_accuracy"), .number)
            } header: { Text("Meter") } footer: { Text("Extra holidays are one-off bank holidays, such as royal events.") }
            Section("Online booking") {
                Toggle("Accept online bookings", isOn: s.flag("booking_enabled"))
                TextField("Message on booking page", text: s.text("booking_notice_text"), axis: .vertical)
                Entry("Map latitude", s.text("default_lat"), .number)
                Entry("Map longitude", s.text("default_lng"), .number)
            }
        }
    }
}

struct EmailScreen: View {
    @Environment(Model.self) private var model
    private struct Sent: Decodable { var to: String }

    var body: some View {
        SettingsForm("Email") { s in
            Section {
                Entry("From address", s.text("mail_from"), .email, hint: model.settings["company_email"] ?? "")
                Entry("From name", s.text("mail_from_name"), hint: model.settings["company_name"] ?? "")
                Choice("Send using", s.text("mail_transport"), [("mail", "Server mail"), ("smtp", "SMTP (recommended)")])
            }
            if s.wrappedValue["mail_transport"] == "smtp" {
                Section {
                    Entry("Host", s.text("smtp_host"), .web, hint: "smtp.gmail.com")
                    Entry("Port", s.text("smtp_port"), .number)
                    Choice("Security", s.text("smtp_secure"), [("tls", "STARTTLS (587)"), ("ssl", "SSL/TLS (465)"), ("none", "None (25)")])
                    Entry("Username", s.text("smtp_user"), .email)
                    Entry("Password", s.text("smtp_pass"), .secret, hint: model.settings["smtp_pass_set"] == "1" ? "Unchanged" : "")
                } header: { Text("SMTP") } footer: { Text("For Gmail or Microsoft 365, use an app password.") }
            }
            Section {
                TaskButton("Send test email", "paperplane") {
                    let sent: Sent = try await API.shared.post("mail.test", [:])
                    model.say("Test email sent to \(sent.to)")
                }
            } footer: { Text("Used for PDF receipts and booking confirmations. Save first, then send a test.") }
        }
    }
}

// MARK: Lists

/// The shared shape of the tariff, extra, user and vehicle screens: a list, tap to edit, plus to add.
private struct Records<Item: Decodable & Identifiable, Row: View, Editor: View>: View {
    private let title: String, route: String, note: String, blank: Item
    private let row: (Item) -> Row
    private let editor: (Item, @escaping () -> Void) -> Editor
    @State private var edits = 0
    @State private var editing: Item?

    init(_ title: String, route: String, note: String = "", blank: Item, @ViewBuilder row: @escaping (Item) -> Row,
         @ViewBuilder editor: @escaping (Item, @escaping () -> Void) -> Editor) {
        self.title = title
        self.route = route
        self.note = note
        self.blank = blank
        self.row = row
        self.editor = editor
    }

    var body: some View {
        Remote(id: edits) {
            let list: Items<Item> = try await API.shared.get(route)
            return list.items
        } content: { (items: [Item]) in
            List {
                Section {
                    ForEach(items) { item in
                        Button { editing = item } label: { row(item).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    }
                } footer: { Text(note) }
                .listRowBackground(Color.surface)
            }
        }
        .page(title)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Add", systemImage: "plus") { editing = blank } } }
        .sheet(item: $editing) { item in editor(item) { edits += 1 } }
    }
}

private struct RecordRow: View {
    var title: String, note: String, tags: [(String, Color)] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(title).bold(); ForEach(tags.indices, id: \.self) { Tag(tags[$0].0, tags[$0].1) } }
            Text(note).font(.footnote).foregroundStyle(Color.muted)
        }
    }
}

struct ExtrasScreen: View {
    var body: some View {
        Records("Extras", route: "extra.list", note: "One-tap charges on the meter. Card surcharges on consumer payments are not allowed in the UK.", blank: Extra()) { x in
            RecordRow(title: x.name, note: Format.money(x.amount), tags: x.active == false ? [("off", .bad)] : [])
        } editor: { x, saved in
            ExtraEditor(extra: x, saved: saved)
        }
    }
}

private struct ExtraEditor: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var extra: Extra
    var saved: () -> Void
    @State private var amount = ""

    var body: some View {
        FormSheet(extra.id > 0 ? "Edit extra" : "New extra") {
            try await API.shared.post("extra.save", ["id": extra.id > 0 ? extra.id : nil, "name": extra.name, "amount": Format.pence(amount), "sort": extra.sort ?? 0, "active": extra.active ?? true])
            try await model.loadBoot()
            saved()
        } content: {
            Section {
                Entry("Name", $extra.name)
                Entry("Amount (£)", $amount, .money)
                Stepper("Order: \(extra.sort ?? 0)", value: Binding { extra.sort ?? 0 } set: { extra.sort = $0 })
                Toggle("Active", isOn: Binding { extra.active ?? true } set: { extra.active = $0 })
            }
            if extra.id > 0 {
                TaskButton("Delete", "trash") {
                    try await API.shared.post("extra.delete", ["id": extra.id])
                    try await model.loadBoot()
                    saved()
                    dismiss()
                }
            }
        }
        .onAppear { amount = Format.pounds(extra.amount) }
    }
}

struct UsersScreen: View {
    @Environment(Model.self) private var model
    var body: some View {
        Records("Drivers and users", route: "user.list", blank: User()) { u in
            RecordRow(title: u.name, note: note(u), tags: tags(u))
        } editor: { u, saved in
            UserEditor(user: u, saved: saved)
        }
    }
    private func note(_ u: User) -> String {
        let badge = (u.badgeNo ?? "").isEmpty ? nil : "Badge \(u.badgeNo ?? "")"
        return [u.email, badge, model.vehicles.first { $0.id == u.vehicleId }?.reg].compactMap { $0 }.joined(separator: " · ")
    }
    private func tags(_ u: User) -> [(String, Color)] {
        var out: [(String, Color)] = []
        if u.role == "admin" { out.append(("admin", .muted)) }
        if !u.active { out.append(("disabled", .bad)) }
        if let live = u.liveStatus, live != "offline" { out.append((live, .ok)) }
        return out
    }
}

private struct UserEditor: View {
    @Environment(Model.self) private var model
    @State var user: User
    var saved: () -> Void
    @State private var password = ""

    var body: some View {
        FormSheet(user.id > 0 ? "Edit user" : "New user") {
            try await API.shared.post("user.save", [
                "id": user.id > 0 ? user.id : nil, "name": user.name, "email": user.email, "phone": user.phone, "badge_no": user.badgeNo,
                "role": user.role, "vehicle_id": user.vehicleId, "active": user.active, "password": password,
            ])
            if user.id == model.user.id { try? await model.loadBoot() }
            model.say("Saved")
            saved()
        } content: {
            Section {
                Entry("Name", $user.name, .name)
                Entry("Email (sign-in)", $user.email, .email)
                Entry("Phone", $user.phone.orEmpty, .phone)
                Entry("Badge / licence no.", $user.badgeNo.orEmpty)
                Choice("Role", $user.role, [("driver", "Driver"), ("admin", "Administrator")])
                VehiclePicker(vehicle: $user.vehicleId)
            }
            Section {
                Entry(user.id > 0 ? "New password" : "Password", $password, .secret, hint: user.id > 0 ? "Leave blank to keep" : "At least 8 characters")
                Toggle("Account active", isOn: $user.active)
            }
        }
    }
}

private extension Binding where Value == String? {
    var orEmpty: Binding<String> { Binding<String> { wrappedValue ?? "" } set: { wrappedValue = $0 } }
}

struct VehiclesScreen: View {
    var body: some View {
        Records("Vehicles", route: "vehicle.list", blank: Vehicle()) { v in
            RecordRow(title: v.reg, note: note(v), tags: (v.active ? [] : [("off road", .bad)]) + (v.wheelchair ? [("WAV", .info)] : []))
        } editor: { v, saved in
            VehicleEditor(vehicle: v, saved: saved)
        }
    }
    private func note(_ v: Vehicle) -> String {
        [v.summary, (v.plateNo ?? "").isEmpty ? "" : "Plate \(v.plateNo ?? "")", "\(v.seats) seats"].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct VehicleEditor: View {
    @Environment(Model.self) private var model
    @State var vehicle: Vehicle
    var saved: () -> Void

    var body: some View {
        FormSheet(vehicle.id > 0 ? "Edit vehicle" : "New vehicle") {
            try await API.shared.post("vehicle.save", [
                "id": vehicle.id > 0 ? vehicle.id : nil, "reg": vehicle.reg, "plate_no": vehicle.plateNo, "make": vehicle.make, "model": vehicle.model,
                "colour": vehicle.colour, "seats": vehicle.seats, "wheelchair": vehicle.wheelchair, "active": vehicle.active,
            ])
            try await model.loadBoot()
            model.say("Saved")
            saved()
        } content: {
            Entry("Registration", $vehicle.reg)
            Entry("Council plate no.", $vehicle.plateNo.orEmpty)
            Entry("Make", $vehicle.make.orEmpty, .name)
            Entry("Model", $vehicle.model.orEmpty, .name)
            Entry("Colour", $vehicle.colour.orEmpty, .name)
            Stepper("Passenger seats: \(vehicle.seats)", value: $vehicle.seats, in: 1...16)
            Toggle("Wheelchair accessible", isOn: $vehicle.wheelchair)
            Toggle("In service", isOn: $vehicle.active)
        }
    }
}

// MARK: Tariffs

private let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

struct TariffsScreen: View {
    @Environment(Model.self) private var model

    private var blank: Tariff {
        let n = (model.boot?.tariffs.count ?? 0) + 1
        return Tariff(id: 0, name: "Tariff \(n)", code: "\(n)", initialPence: 300, initialM: 402, incPence: 20, incM: 161, incS: 36, minFarePence: 0, rules: [], priority: 0, isDefault: false)
    }

    var body: some View {
        let now = model.boot?.picker.pick(model.boot?.tariffs ?? [])?.id
        Records("Tariffs", route: "tariff.list",
                note: "Copy the figures from your council tariff card. The highest-priority tariff whose time rule matches is used; otherwise the default.", blank: blank) { t in
            RecordRow(title: t.name, note: t.summary(km: model.km) + "\n" + rules(t), tags: tags(t, now))
        } editor: { t, saved in
            TariffEditor(tariff: t, saved: saved)
        }
    }

    private func tags(_ t: Tariff, _ now: Int?) -> [(String, Color)] {
        var out: [(String, Color)] = []
        if t.isDefault { out.append(("default", .muted)) }
        if t.id == now { out.append(("in force now", .ok)) }
        if t.active == false { out.append(("off", .bad)) }
        return out
    }

    private func rules(_ t: Tariff) -> String {
        if t.rules.isEmpty { return "No time rules (used when nothing else applies)" }
        return t.rules.map { r in
            let days = r.days ?? []
            let when = r.holiday == true ? "Bank holidays" : r.date.map { $0.split(separator: "-").reversed().joined(separator: "/") }
                ?? (days.count == 7 ? "Every day" : days.map { dayNames[$0] }.joined(separator: ", "))
            return "\(when) \(r.from ?? "00:00")–\(r.to ?? "24:00")"
        }.joined(separator: " · ")
    }
}

private struct TariffEditor: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let id: Int, saved: () -> Void
    @State private var name: String
    @State private var code: String
    @State private var initial: String
    @State private var initialYards: String
    @State private var step: String
    @State private var stepYards: String
    @State private var stepSeconds: String
    @State private var minimum: String
    @State private var priority: Int
    @State private var sort: Int
    @State private var isDefault: Bool
    @State private var active: Bool
    @State private var rules: [Rule]
    @State private var confirmOff = false

    struct Rule: Identifiable {
        enum Kind: String, CaseIterable { case weekly = "Days of week", holiday = "Bank holidays", date = "Fixed date" }
        let id = UUID()
        var kind = Kind.weekly, days: Set<Int> = Set(0...6), month = 12, day = 25, from = "22:00", to = "06:00"

        init() {}
        init(_ r: Tariff.Rule) {
            kind = r.holiday == true ? .holiday : r.date != nil ? .date : .weekly
            days = Set(r.days ?? [])
            let d = (r.date ?? "12-25").split(separator: "-").compactMap { Int($0) }
            if d.count == 2 { month = d[0]; day = d[1] }
            from = r.from ?? "00:00"
            to = r.to ?? "24:00"
        }
        var json: [String: Any] {
            var out: [String: Any] = ["from": from, "to": to]
            switch kind {
            case .weekly: out["days"] = days.sorted()
            case .holiday: out["holiday"] = true
            case .date: out["date"] = String(format: "%02d-%02d", month, day)
            }
            return out
        }
    }

    init(tariff t: Tariff, saved: @escaping () -> Void) {
        id = t.id
        self.saved = saved
        func yards(_ m: Int) -> String { "\(Int((Double(m) / 0.9144).rounded()))" }
        _name = State(initialValue: t.name)
        _code = State(initialValue: t.code)
        _initial = State(initialValue: Format.pounds(t.initialPence))
        _initialYards = State(initialValue: yards(t.initialM))
        _step = State(initialValue: "\(t.incPence)")
        _stepYards = State(initialValue: yards(t.incM))
        _stepSeconds = State(initialValue: "\(t.incS)")
        _minimum = State(initialValue: Format.pounds(t.minFarePence))
        _priority = State(initialValue: t.priority)
        _sort = State(initialValue: t.sort ?? 0)
        _isDefault = State(initialValue: t.isDefault)
        _active = State(initialValue: t.active ?? true)
        _rules = State(initialValue: t.rules.map { Rule($0) })
    }

    private func metres(_ yards: String) -> Int { Int(((Double(yards) ?? 0) * 0.9144).rounded()) }
    private var incM: Int { max(1, metres(stepYards)) }
    private var incS: Int { Int(stepSeconds) ?? 0 }
    private var incPence: Int { Int(step) ?? 20 }

    private var preview: String {
        let mile = Int((1609.344 / Double(incM) * Double(incPence)).rounded())
        var out = "≈ \(Format.money(mile)) per mile after the initial charge"
        if incS > 0 {
            let speed = String(format: "%.1f", Double(incM) / Double(incS) * 2.236936), hour = Int((3600 / Double(incS) * Double(incPence)).rounded())
            out += "; waiting time charged below \(speed) mph (\(Format.money(hour))/hour)"
        }
        return out + ". 1 mile = 1760 yards."
    }

    var body: some View {
        FormSheet(id > 0 ? "Edit tariff" : "New tariff", action: save) {
            fares
            ruleList
            options
        }
        .confirmationDialog("Turn off \(name)?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) {
                Task {
                    do {
                        try await API.shared.post("tariff.delete", ["id": id])
                        try await model.loadBoot()
                        saved()
                        dismiss()
                    } catch { model.say(error.localizedDescription) }
                }
            }
        }
    }

    @ViewBuilder private var fares: some View {
        Section {
            Entry("Name", $name)
            Entry("Code (shown on meter)", $code)
        }
        Section {
            Entry("Initial charge (£)", $initial, .money)
            Entry("…covers first (yards)", $initialYards, .number)
            Entry("Increment (pence)", $step, .number)
            Entry("…per (yards)", $stepYards, .number)
            Entry("…or per seconds waiting", $stepSeconds, .number)
            Entry("Minimum fare (£)", $minimum, .money)
        } header: { Text("Fare") } footer: { Text(preview) }
    }

    private var ruleList: some View {
        ForEach($rules) { $rule in
            let id = rule.id
            RuleSection(rule: $rule) { rules.removeAll { $0.id == id } }
        }
    }

    @ViewBuilder private var options: some View {
        Section {
            Button("Add time rule", systemImage: "plus") { rules.append(Rule()) }
            Stepper("Priority: \(priority)", value: $priority, in: -100...100)
            Stepper("Display order: \(sort)", value: $sort, in: 0...100)
            Toggle("Default tariff", isOn: $isDefault)
            Toggle("Active", isOn: $active)
        } footer: { Text("When rules overlap, the higher priority wins.") }
        if id > 0 { Button("Turn off tariff", role: .destructive) { confirmOff = true } }
    }

    private func save() async throws {
        try await API.shared.post("tariff.save", [
            "id": id > 0 ? id : nil, "name": name, "code": code, "initial_pence": Format.pence(initial), "initial_m": metres(initialYards),
            "inc_pence": incPence, "inc_m": incM, "inc_s": incS, "min_fare_pence": Format.pence(minimum), "rules": rules.map(\.json),
            "priority": priority, "sort": sort, "is_default": isDefault, "active": active,
        ])
        try await model.loadBoot()
        model.say("Tariff saved")
        saved()
    }
}

private struct RuleSection: View {
    @Binding var rule: TariffEditor.Rule
    var remove: () -> Void

    var body: some View {
        Section("Applies") {
            Picker("When", selection: $rule.kind) { ForEach(TariffEditor.Rule.Kind.allCases, id: \.self) { Text($0.rawValue) } }
            if rule.kind == .weekly {
                HStack(spacing: 5) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { d in
                        let on = rule.days.contains(d)
                        Button { if on { rule.days.remove(d) } else { rule.days.insert(d) } } label: {
                            Text(dayNames[d].prefix(2)).font(.footnote.bold()).frame(maxWidth: .infinity, minHeight: 34)
                                .foregroundStyle(on ? Color.onTaxi : .ink).background(on ? Color.taxi : .surface3, in: .rect(cornerRadius: 8))
                        }
                        .accessibilityLabel(dayNames[d]).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .buttonStyle(.plain)
            }
            if rule.kind == .date {
                Stepper("Day: \(rule.day)", value: $rule.day, in: 1...31)
                Stepper("Month: \(rule.month)", value: $rule.month, in: 1...12)
            }
            DatePicker("From", selection: time($rule.from), displayedComponents: .hourAndMinute)
            DatePicker("To", selection: time($rule.to, end: true), displayedComponents: .hourAndMinute)
            Button("Remove rule", role: .destructive, action: remove)
        }
    }

    /// "HH:mm" text as a date for the picker. The end of the day is 24:00 on the server and 23:59 here, as in the web app.
    private func time(_ text: Binding<String>, end: Bool = false) -> Binding<Date> {
        let cal = TariffPicker.london
        return Binding<Date> {
            let m = min(1439, TariffPicker.minutes(text.wrappedValue))
            return cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        } set: {
            let t = Format.time($0)
            text.wrappedValue = end && t == "23:59" ? "24:00" : t
        }
    }
}

// MARK: Live map and booking link

struct LiveScreen: View {
    @Environment(Model.self) private var model
    @State private var live: Live?
    @State private var camera = MapCameraPosition.automatic

    private func color(_ status: String) -> Color { status == "available" ? .ok : status == "busy" ? .taxi : .muted }

    var body: some View {
        VStack(spacing: 0) {
            Map(position: $camera) {
                ForEach(live?.drivers ?? []) { d in
                    if let lat = d.lat, let lng = d.lng {
                        Marker("\(d.name) · \(d.status)", systemImage: "car.fill", coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng)).tint(color(d.status))
                    }
                }
                ForEach(live?.bookings ?? []) { b in
                    if let p = b.pickup.point {
                        Marker("\(b.pickupTime) \(b.customerName ?? "")", systemImage: "person.fill", coordinate: CLLocationCoordinate2D(p)).tint(Color.info)
                    }
                }
            }
            List {
                Section("\(live?.drivers.count ?? 0) on duty · \(live?.bookings.count ?? 0) active bookings") {
                    ForEach(live?.drivers ?? []) { d in
                        HStack {
                            RecordRow(title: d.name, note: "\(d.reg ?? "No vehicle") · last seen \(Format.date(d.updatedAt).map(Format.time) ?? "")")
                            Spacer()
                            Tag(d.status, d.status == "available" ? .ok : .link)
                        }
                    }
                }
                .listRowBackground(Color.surface)
            }
            .frame(maxHeight: 280)
        }
        .page("Live map")
        .task {
            while !Task.isCancelled {
                do { live = try await API.shared.get("live") as Live }
                catch is CancellationError { return }
                catch { model.say(error.localizedDescription) }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

struct BookingLinkScreen: View {
    @Environment(Model.self) private var model
    private var link: String { (model.boot?.config.appUrl ?? API.shared.server) + "/book.html" }

    var body: some View {
        List {
            Section {
                Text("Customers can get an instant quote, book a taxi and track their driver live at:")
                if let url = URL(string: link) {
                    Link(link, destination: url)
                    ShareLink(item: url)
                }
                Button("Copy link", systemImage: "doc.on.doc") { UIPasteboard.general.string = link; model.say("Link copied") }
            } footer: {
                Text(model.settings["booking_enabled"] == "1" ? "Online booking is on. New bookings appear under Jobs for all drivers on duty." : "Online booking is off. Turn it on in Company and receipts.")
            }
            .listRowBackground(Color.surface)
        }
        .page("Customer booking page")
    }
}
