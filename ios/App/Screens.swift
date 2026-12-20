// The phone side: sign in, the meter, payment and jobs. Everything else stays in the web app.
import MapKit
import SwiftUI

struct SignInScreen: View {
    @Environment(Model.self) private var model
    @State private var server = API.shared.server
    @State private var email = UserDefaults.standard.string(forKey: "email") ?? ""
    @State private var password = ""
    @State private var error = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 14) {
            Text("TAXI").font(.system(size: 24, weight: .heavy)).tracking(4).foregroundStyle(Color(hex: 0x111111))
                .padding(.horizontal, 18).padding(.vertical, 8).background(Color.taxi, in: .rect(cornerRadius: 8))
            Text("Sign in").font(.title2.bold())
            Group {
                TextField("Server, e.g. taxi.example.co.uk", text: $server).keyboardType(.URL).textContentType(.URL)
                TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.username)
                SecureField("Password", text: $password).textContentType(.password)
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12).background(Color.surface2, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
            if let message = error.isEmpty ? model.notice : error { Text(message).foregroundStyle(Color.bad).font(.subheadline.bold()) }
            BigButton(busy ? "Signing in…" : "Sign in", .taxi, ink: Color(hex: 0x141414), action: signIn)
                .disabled(busy || server.isEmpty || email.isEmpty || password.isEmpty)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.bg)
    }

    private func signIn() {
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                try await model.signIn(server: server, email: email, password: password)
                UserDefaults.standard.set(email, forKey: "email")
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct MeterScreen: View {
    @Environment(Model.self) private var model
    @State private var camera = MapCameraPosition.userLocation(followsHeading: true, fallback: .automatic)
    @State private var paying = false
    @State private var showingJobs = false

    var body: some View {
        VStack(spacing: 0) {
            map
            panel
        }
        .background(Color.surface)
        .sheet(isPresented: $paying) { PaymentSheet() }
        .sheet(isPresented: $showingJobs) { JobsSheet() }
        .onChange(of: model.meter.status, initial: true) { _, s in paying = s == .stopped }
        .alert(model.notice ?? "", isPresented: Binding { model.notice != nil } set: { if !$0 { model.notice = nil } }) {}
    }

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()
            if model.path.count > 1 {
                MapPolyline(coordinates: model.path.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }).stroke(Color.taxi, lineWidth: 5)
            }
        }
        .mapControls { MapUserLocationButton() }
        .overlay(alignment: .topLeading) { StatusPill(status: model.statusText).padding(12) }
        .overlay(alignment: .bottomLeading) {
            VStack(spacing: 0) {
                Text(model.speedText).font(.system(size: 24, weight: .bold)).monospacedDigit()
                Text(model.km ? "km/h" : "mph").font(.system(size: 10))
            }
            .frame(width: 66, height: 66).background(Color.bg.opacity(0.82), in: .circle)
            .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 3)).padding(12)
        }
        .overlay(alignment: .bottom) {
            if let problem = model.gpsProblem {
                Text(problem).font(.footnote.bold()).foregroundStyle(.black).padding(10).background(Color.taxi, in: .capsule).padding(12)
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 10) {
            HStack {
                tariffMenu
                Spacer()
                Button { showingJobs = true } label: {
                    Label("\(model.openJobs.count + model.myJobs.count)", systemImage: "bell.fill").font(.subheadline.bold())
                }
                Menu {
                    Button(model.duty ? "Go off duty" : "Go on duty") { model.setDuty(!model.duty) }
                    Button("Sign out", role: .destructive) { model.signOut() }
                } label: {
                    Text(model.duty ? "On duty" : "Off duty").font(.subheadline.bold()).padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(model.duty ? Color(hex: 0x006622) : .ink).background(model.duty ? Color.ok : .surface3, in: .capsule)
                }
            }
            FareText(fare: Format.pounds(model.fare), size: 84).opacity(model.meter.status == .vacant ? 0.55 : 1)
            HStack(spacing: 6) {
                stat("Distance", model.dist(model.meter.distance))
                stat("Time", Format.clock(model.meter.duration))
                stat("Waiting", Format.clock(model.meter.waiting))
            }
            if model.meter.active { extras }
            actions
        }
        .padding(16)
    }

    private var tariffMenu: some View {
        Menu {
            ForEach(model.boot?.tariffs ?? []) { t in Button(t.name) { model.choose(t) } }
            if !model.meter.active { Button("Automatic") { model.choose(nil) } }
        } label: {
            HStack(spacing: 6) {
                Text("TARIFF").font(.system(size: 11)).foregroundStyle(Color.muted)
                Text(model.tariff?.name ?? "None").bold().foregroundStyle(Color.ink)
            }
            .padding(.horizontal, 12).padding(.vertical, 6).background(Color.surface2, in: .capsule).overlay(Capsule().stroke(Color.line))
        }
        .disabled(!model.canChooseTariff)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label.uppercased()).font(.system(size: 11)).foregroundStyle(Color.muted)
            Text(value).font(.system(size: 16, weight: .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity).padding(.vertical, 7).background(Color.surface2, in: .rect(cornerRadius: 10))
    }

    /// Tap adds one, as in the web app; long-press removes one.
    private var extras: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.boot?.extras ?? []) { x in
                    let n = model.quantity(x.id)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(x.name).font(.system(size: 13, weight: .semibold))
                        Text(Format.money(x.amount) + (n > 0 ? " × \(n)" : "")).font(.system(size: 12)).foregroundStyle(n > 0 ? Color.taxi : .muted)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 52)
                    .background(n > 0 ? Color.taxi.opacity(0.14) : .surface2, in: .rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(n > 0 ? Color.taxi : .line))
                    .onTapGesture { model.addExtra(id: x.id, name: x.name, amount: x.amount, 1) }
                    .onLongPressGesture { model.addExtra(id: x.id, name: x.name, amount: x.amount, -1) }
                    .accessibilityAddTraits(.isButton)
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        switch model.meter.status {
        case .vacant: BigButton("HIRE", .ok) { model.hire() }
        case .hired, .paused:
            HStack(spacing: 10) {
                BigButton(model.meter.status == .hired ? "Pause" : "Resume", .surface3) { model.pauseOrResume() }
                BigButton("STOP", .bad) { model.stop() }
            }
        case .stopped: BigButton("Take payment", .taxi, ink: Color(hex: 0x141414)) { paying = true }
        }
    }
}

struct PaymentSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var method = "cash"
    @State private var tip = 0
    @State private var email = ""
    @State private var confirmCancel = false

    var body: some View {
        let m = model.meter
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Meter fare (\(m.tariff?.name ?? ""))", value: Format.money(m.fare))
                    if m.minFareAdj > 0 { LabeledContent("Minimum fare adjustment", value: Format.money(m.minFareAdj)) }
                    ForEach(m.extras, id: \.name) { LabeledContent($0.qty > 1 ? "\($0.name) × \($0.qty)" : $0.name, value: Format.money($0.amount * $0.qty)) }
                    if tip > 0 { LabeledContent("Tip", value: Format.money(tip)) }
                    LabeledContent("Total", value: Format.money(m.total + tip)).font(.title2.bold())
                } footer: {
                    Text("\(model.dist(m.distance)) · \(Format.clock(m.duration)) · waiting \(Format.clock(m.waiting))")
                }
                Section("Payment") {
                    Picker("Method", selection: $method) {
                        ForEach(["cash", "card", "account", "other"], id: \.self) { Text($0.capitalized) }
                    }
                    Picker("Tip", selection: $tip) {
                        ForEach([0, 100, 200, 500], id: \.self) { Text($0 == 0 ? "None" : "£\($0 / 100)") }
                    }
                }
                .pickerStyle(.segmented)
                Section("Receipt") {
                    TextField("Passenger email (optional)", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    Button("Resume meter") { model.pauseOrResume(); dismiss() }
                    Button("Cancel trip", role: .destructive) { confirmCancel = true }
                }
            }
            .scrollContentBackground(.hidden).background(Color.bg)
            .navigationTitle("Take payment").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                BigButton("Complete \(Format.money(m.total + tip))", .taxi, ink: Color(hex: 0x141414)) {
                    model.finish(method, tip: tip, email: email.isEmpty ? nil : email.trimmingCharacters(in: .whitespaces))
                    dismiss()
                }
                .padding(16)
            }
            .confirmationDialog("Cancel this trip? It will be recorded as cancelled with no charge.", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Cancel trip", role: .destructive) { model.cancelTrip(); dismiss() }
            }
            .onAppear { email = m.booking?.customerEmail ?? "" }
        }
    }
}

struct JobsSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                section("My jobs", model.myJobs)
                section("Open", model.openJobs)
            }
            .overlay { if model.myJobs.isEmpty && model.openJobs.isEmpty { ContentUnavailableView("No jobs right now", systemImage: "bell") } }
            .scrollContentBackground(.hidden).background(Color.bg)
            .navigationTitle("Jobs").navigationBarTitleDisplayMode(.inline)
            .refreshable { await model.loadJobs() }
        }
    }

    @ViewBuilder private func section(_ title: String, _ jobs: [Booking]) -> some View {
        if !jobs.isEmpty { Section(title) { ForEach(jobs) { card($0) }.listRowBackground(Color.surface) } }
    }

    private func card(_ job: Booking) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(job.pickupTime).font(.title3.bold()).monospacedDigit()
                Text(job.statusLabel).font(.caption.bold()).foregroundStyle(job.status == "pending" ? Color.taxi : .info)
                Spacer()
                if let q = job.quote { Text(q).bold() }
            }
            leg(.ok, job.pickup.label)
            leg(.bad, job.dropoff.label)
            Text([job.customerName, "\(job.passengers) pax", job.notes].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.muted)
            HStack {
                if let next = job.nextStep { Button(next.label) { model.update(job, to: next.status) }.buttonStyle(.borderedProminent).foregroundStyle(.black) }
                if job.canStartMeter, model.meter.status == .vacant { Button("Start meter") { model.hire(job); dismiss() }.buttonStyle(.bordered) }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func leg(_ color: Color, _ label: String?) -> some View {
        if let label { Label { Text(label).bold() } icon: { Circle().fill(color).frame(width: 9, height: 9) } }
    }
}

private struct BigButton: View {
    var title: String, color: Color, ink: Color, action: () -> Void
    init(_ title: String, _ color: Color, ink: Color = .white, action: @escaping () -> Void) {
        self.title = title; self.color = color; self.ink = ink; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 19, weight: .heavy)).foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 58).background(color, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}
