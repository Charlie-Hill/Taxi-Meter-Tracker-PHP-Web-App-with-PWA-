// Bookings: accept, progress, start the meter, assign, and take phone bookings.
import SwiftUI

struct JobsScreen: View {
    private enum Scope: String, CaseIterable { case open = "Open", mine = "My jobs", all = "All", history = "History" }

    @Environment(Model.self) private var model
    @State private var scope = Scope.open
    @State private var adding = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Show", selection: $scope) {
                    ForEach(Scope.allCases.filter { $0 != .all || model.admin }, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
                Remote(id: model.jobsVersion) { [scope] in
                    let r: Items<Booking> = try await API.shared.get("booking.list", ["scope": scope == .mine ? "mine" : scope.rawValue.lowercased()])
                    return r.items
                } content: { jobs in
                    list(jobs)
                }
                .id(scope)
            }
            .page("Jobs")
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("New booking", systemImage: "plus") { adding = true } } }
            .sheet(isPresented: $adding) { BookingForm() }
        }
    }

    private func list(_ jobs: [Booking]) -> some View {
        List {
            ForEach(byDay(jobs), id: \.day) { group in
                Section(group.day) { ForEach(group.jobs) { JobCard(job: $0) } }.listRowBackground(Color.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .overlay { if jobs.isEmpty { ContentUnavailableView(emptyText, systemImage: "bell") } }
    }

    private var emptyText: String {
        switch scope {
        case .open: "No open jobs right now"
        case .mine: "You have no accepted jobs"
        case .all: "No active bookings"
        case .history: "No past bookings"
        }
    }

    private func byDay(_ jobs: [Booking]) -> [(day: String, jobs: [Booking])] {
        var out: [(day: String, jobs: [Booking])] = []
        for job in jobs {
            let day = job.pickupDate.map(Format.relative) ?? "No date"
            if out.last?.day == day { out[out.count - 1].jobs.append(job) } else { out.append((day, [job])) }
        }
        return out
    }
}

private struct JobCard: View {
    @Environment(Model.self) private var model
    @Environment(\.openURL) private var openURL
    var job: Booking
    @State private var assigning = false
    @State private var confirming: String?

    private var mine: Bool { job.driverId == model.user.id }
    private var tone: Color {
        switch job.status {
        case "pending": .link
        case "accepted", "en_route": .info
        case "arrived", "on_trip": .ok
        case "completed": .muted
        default: .bad
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(job.pickupTime).font(.title3.bold()).monospacedDigit()
                Tag(job.statusLabel, tone)
                Spacer()
                if let q = job.quote { Text(q).bold() }
            }
            Leg(color: .ok, text: job.pickup.label ?? "", note: job.status == "pending" ? model.jobDistance(job) : nil)
            if let to = job.dropoff.label, !to.isEmpty {
                Leg(color: .bad, text: to, note: job.distanceM.map { "\(model.dist(Double($0), dp: 1)) · \(Format.duration(Double(job.durationS ?? 0)))" })
            }
            Text(facts).font(.footnote).foregroundStyle(Color.muted)
            if let notes = job.notes, !notes.isEmpty { Text(notes).font(.footnote).padding(8).background(Color.surface2, in: .rect(cornerRadius: 8)) }
            buttons
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $assigning) { AssignSheet(job: job) }
        .confirmationDialog(confirming == "no_show" ? "Mark the passenger as a no-show?" : "Cancel this booking?",
                            isPresented: Binding { confirming != nil } set: { if !$0 { confirming = nil } }, titleVisibility: .visible, presenting: confirming) { status in
            Button(status == "no_show" ? "Mark as no-show" : "Cancel booking", role: .destructive) { model.update(job, to: status) }
            Button("Go back", role: .cancel) {}
        }
    }

    private var facts: String {
        [job.customerName, "\(job.passengers) pax", job.luggage > 0 ? "\(job.luggage) bags" : nil, mine ? nil : job.driverName, job.source == "web" ? "Online" : "Phone"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if job.status == "pending", job.driverId == nil { main("Accept") { model.update(job, to: "accept") } }
            if mine, let next = job.nextStep, job.status != "pending" { main(next.label) { model.update(job, to: next.status) } }
            if mine, job.canStartMeter { start }
            if mine, job.status == "on_trip" { main("Open meter") { model.tab = "meter" } }
            Spacer(minLength: 0)
            if ["accepted", "en_route", "on_trip"].contains(job.status), mine, let p = (job.status == "on_trip" ? job.dropoff : job.pickup).point {
                NavigateMenu(to: p) { Image(systemName: "location.fill").accessibilityLabel("Navigate") }
            }
            if mine || model.admin, job.status != "completed", let phone = job.customerPhone?.filter({ "+0123456789".contains($0) }), !phone.isEmpty {
                Button { if let url = URL(string: "tel:\(phone)") { openURL(url) } } label: { Image(systemName: "phone.fill").accessibilityLabel("Call") }
            }
            if !options.isEmpty {
                Menu { ForEach(options, id: \.self) { option($0) } } label: { Image(systemName: "ellipsis").frame(minHeight: 20).accessibilityLabel("More options") }
            }
        }
        .buttonStyle(.bordered).font(.subheadline.bold())
    }

    private func main(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).foregroundStyle(Color.onTaxi) }.buttonStyle(.borderedProminent).tint(Color.taxi)
    }

    /// Takes the job to the meter; HIRE starts the fare once the passenger is on board.
    @ViewBuilder private var start: some View {
        let action: () -> Void = {
            guard model.meter.status == .vacant else { return model.say("The meter is already running.") }
            model.nextJob = job
            model.tab = "meter"
            model.say("Press HIRE when the passenger is on board")
        }
        if job.status == "arrived" { main("Start meter", action) } else { Button("Start meter", action: action) }
    }

    private var options: [String] {
        var out: [String] = []
        if mine, job.canStartMeter { out += ["release", "no_show", "cancelled"] }
        if model.admin, job.canStartMeter || job.status == "pending" { out.append("assign") }
        if model.admin, !mine, ["pending", "accepted"].contains(job.status) { out.append("cancelled") }
        return out
    }

    @ViewBuilder private func option(_ o: String) -> some View {
        switch o {
        case "release":
            Button("Release job", systemImage: "arrow.uturn.backward") {
                Task {
                    do { try await API.shared.post("booking.release", ["id": job.id]); model.say("Job released back to the open list") }
                    catch { model.say(error.localizedDescription) }
                    await model.loadJobs()
                }
            }
        case "assign": Button("Assign driver", systemImage: "person") { assigning = true }
        case "no_show": Button("Passenger no-show", systemImage: "person.slash", role: .destructive) { confirming = o }
        default: Button("Cancel booking", systemImage: "xmark", role: .destructive) { confirming = o }
        }
    }
}

/// Apple Maps, Google Maps or Waze.
struct NavigateMenu<Content: View>: View {
    @Environment(\.openURL) private var openURL
    private let to: [Double], from: [Double]?
    private let label: Content

    init(to: [Double], from: [Double]? = nil, @ViewBuilder label: () -> Content) {
        self.to = to
        self.from = from
        self.label = label()
    }

    var body: some View {
        let d = "\(to[0]),\(to[1])", s = from.map { "\($0[0]),\($0[1])" }
        Menu {
            Button("Apple Maps") { open("https://maps.apple.com/?daddr=\(d)&dirflg=d" + (s.map { "&saddr=\($0)" } ?? "")) }
            Button("Google Maps") { open("https://www.google.com/maps/dir/?api=1&destination=\(d)&travelmode=driving" + (s.map { "&origin=\($0)" } ?? "")) }
            Button("Waze") { open("https://waze.com/ul?ll=\(d)&navigate=yes") }
        } label: { label }
    }

    private func open(_ link: String) { if let url = URL(string: link) { openURL(url) } }
}

private struct AssignSheet: View {
    @Environment(Model.self) private var model
    var job: Booking
    @State private var driver: Int?
    @State private var drivers: [User] = []

    var body: some View {
        FormSheet("Assign driver") {
            try await API.shared.post("booking.assign", ["id": job.id, "driver_id": driver])
            await model.loadJobs()
            model.say("Booking updated")
        } content: {
            Picker("Driver", selection: $driver) {
                Text("Unassigned (open)").tag(Int?.none)
                ForEach(drivers) { d in
                    Text(d.name + ((d.liveStatus ?? "offline") == "offline" ? "" : " · \(d.liveStatus ?? "")")).tag(Int?.some(d.id))
                }
            }
            .pickerStyle(.inline)
        }
        .task {
            driver = job.driverId
            drivers = ((try? await API.shared.get("user.list") as Items<User>)?.items ?? []).filter(\.active)
        }
    }
}

/// A phone booking. Also opened from the route planner with the places filled in.
struct BookingForm: View {
    @Environment(Model.self) private var model
    @State private var pickup: Spot?
    @State private var dropoff: Spot?
    @State private var when: Date
    @State private var name = ""
    @State private var phone = ""
    @State private var email = ""
    @State private var passengers = 1
    @State private var luggage = 0
    @State private var notes = ""
    @State private var mine = true
    @State private var quote = ""

    init(pickup: Spot? = nil, dropoff: Spot? = nil, when: Date? = nil) {
        _pickup = State(initialValue: pickup)
        _dropoff = State(initialValue: dropoff)
        _when = State(initialValue: when ?? Date(timeIntervalSinceNow: 900))
    }

    private struct Ask: Equatable { var from: Spot?, to: Spot?, when: Date }

    var body: some View {
        FormSheet("New booking", save: "Create", action: create) {
            Section {
                PlaceField(prompt: "Pick-up address or postcode", color: .ok, place: $pickup, freeText: true)
                PlaceField(prompt: "Destination (optional)", color: .bad, place: $dropoff, freeText: true)
                DatePicker("Pick-up time", selection: $when)
            } footer: { Text(quote) }
            Section("Customer") {
                Entry("Name", $name, .name)
                Entry("Phone", $phone, .phone)
                Entry("Email", $email, .email, hint: "For confirmation and receipt")
            }
            Section {
                Stepper("Passengers: \(passengers)", value: $passengers, in: 1...16)
                Stepper("Luggage: \(luggage)", value: $luggage, in: 0...20)
                TextField("Notes, e.g. flight number, child seat", text: $notes, axis: .vertical)
                Toggle("Assign to me", isOn: $mine)
            }
        }
        .task(id: Ask(from: pickup, to: dropoff, when: when)) { await getQuote() }
    }

    private func getQuote() async {
        guard let p = pickup, let d = dropoff, p.point != nil, d.point != nil else { quote = ""; return }
        quote = "Getting a quote…"
        do {
            let q: Quote = try await API.shared.post("public.quote", ["pickup": p.json, "dropoff": d.json, "pickup_at": when.timeIntervalSince1970 * 1000])
            quote = "\(model.dist(q.distanceM, dp: 1)) · \(Format.duration(q.durationS)) · estimate \(Format.money(q.fareLow))–\(Format.money(q.fareHigh)) (\(q.tariff.name))"
        } catch is CancellationError {
        } catch { quote = error.localizedDescription }
    }

    private func create() async throws {
        guard let pickup else { throw APIError(message: "Enter a pick-up address.") }
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw APIError(message: "Enter the customer name.") }
        try await API.shared.post("booking.create", [
            "pickup": pickup.json, "dropoff": dropoff?.json, "pickup_at": (when.timeIntervalSince1970 * 1000).rounded(),
            "customer_name": name, "customer_phone": phone, "customer_email": email,
            "passengers": passengers, "luggage": luggage, "notes": notes, "assign_self": mine,
        ])
        await model.loadJobs()
        model.say("Booking created")
    }
}
