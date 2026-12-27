// The meter: map or speedometer on top, fare and controls below.
import MapKit
import SwiftUI

struct MeterScreen: View {
    @Environment(Model.self) private var model
    @AppStorage("panel") private var top = "map"
    @State private var camera = MapCameraPosition.userLocation(followsHeading: true, fallback: .automatic)
    @State private var paying = false
    @State private var choosingTariff = false
    @State private var editingExtras = false
    @State private var addingExtra = false

    var body: some View {
        VStack(spacing: 0) {
            Group { if top == "map" { map } else { Speedometer() } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { chips }
                .overlay(alignment: .bottomTrailing) { panelSwitch }
                .overlay(alignment: .bottom) {
                    if let problem = model.gpsProblem {
                        Text(problem).font(.footnote.bold()).foregroundStyle(.black).padding(10).background(Color.taxi, in: .capsule).padding(12)
                    }
                }
            panel
        }
        .background(Color.surface)
        .sheet(isPresented: $paying, onDismiss: { model.receipt = nil }) { CheckoutSheet() }
        .sheet(isPresented: $choosingTariff) { TariffSheet() }
        .sheet(isPresented: $editingExtras) { ExtrasSheet() }
        .sheet(isPresented: $addingExtra) { NewExtraSheet() }
        .onChange(of: model.meter.status, initial: true) { _, s in
            paying = s == .stopped || model.receipt != nil // stays up to show the receipt
        }
    }

    // MARK: Top half

    private var map: some View {
        Map(position: $camera) {
            if model.simulating, let f = model.fix {
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: f.lat, longitude: f.lng)) {
                    Image(systemName: "car.circle.fill").font(.title).foregroundStyle(Color.onTaxi, Color.taxi)
                }
            } else {
                UserAnnotation()
            }
            if model.meter.status != .vacant, model.path.count > 1 {
                MapPolyline(coordinates: model.path.map { CLLocationCoordinate2D($0) }).stroke(Color.taxi, lineWidth: 5)
            }
            if model.meter.status == .vacant, let p = model.nextJob?.pickup.point {
                Marker("Pick-up", systemImage: "person.fill", coordinate: CLLocationCoordinate2D(p)).tint(Color.ok)
            }
        }
        .mapControls { MapUserLocationButton() }
        .onChange(of: model.simulating) { _, on in if !on { camera = .userLocation(followsHeading: true, fallback: .automatic) } }
        .onChange(of: model.fix) { _, f in
            guard model.simulating, let f else { return }
            camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: f.lat, longitude: f.lng), latitudinalMeters: 600, longitudinalMeters: 600))
        }
        .overlay(alignment: .bottomLeading) {
            VStack(spacing: 0) {
                Text(model.speedText).font(.system(size: 24, weight: .bold)).monospacedDigit()
                Text(model.speedUnit).font(.system(size: 10))
            }
            .frame(width: 66, height: 66).background(Color.bg.opacity(0.82), in: .circle)
            .overlay(Circle().stroke(Color.ink.opacity(0.85), lineWidth: 3)).padding(12)
        }
    }

    private var chips: some View {
        HStack {
            StatusPill(status: model.statusText)
            Spacer()
            gpsChip
            Button { model.setDuty(!model.duty) } label: {
                Text(model.duty ? "On duty" : "Off duty").font(.footnote.bold()).padding(.horizontal, 11).padding(.vertical, 7)
                    .foregroundStyle(model.duty ? Color.onTaxi : .ink).background(model.duty ? Color(hex: 0x2ecc71) : .surface3, in: .capsule)
            }
            .buttonStyle(.plain)
        }
        .padding(12).padding(.trailing, top == "map" ? 48 : 0) // room for the map's location button
    }

    private var gpsChip: some View {
        let acc = model.fix?.acc
        let color = acc.map { $0 <= 20 ? Color.ok : $0 <= 50 ? Color.taxi : Color.bad } ?? Color.muted
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text((model.simulating ? "SIM " : "") + (acc.map { "±\(Int($0.rounded()))m" } ?? "GPS…")).font(.footnote.bold()).monospacedDigit()
        }
        .padding(.horizontal, 10).padding(.vertical, 7).background(Color.surface.opacity(0.9), in: .capsule)
    }

    private var panelSwitch: some View {
        Button { top = top == "map" ? "speedo" : "map" } label: {
            Image(systemName: top == "map" ? "speedometer" : "map").font(.title3).frame(width: 46, height: 46)
                .background(Color.surface, in: .circle).overlay(Circle().stroke(Color.line))
        }
        .buttonStyle(.plain).padding(12)
        .accessibilityLabel(top == "map" ? "Show speedometer" : "Show map")
    }

    // MARK: Fare panel

    private var panel: some View {
        VStack(spacing: 9) {
            HStack {
                Button { choosingTariff = true } label: {
                    HStack(spacing: 6) {
                        Text("TARIFF").font(.system(size: 11)).foregroundStyle(Color.muted)
                        Text(model.tariff?.name ?? "None").bold()
                        if model.meter.manualTariff || model.nextTariff != nil { Tag("manual", .info) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6).background(Color.surface2, in: .capsule).overlay(Capsule().stroke(Color.line))
                }
                .buttonStyle(.plain).disabled(!model.canChooseTariff)
                Spacer()
                Text(.now, style: .time).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Color.muted)
            }
            if let job = model.meter.status == .vacant ? model.nextJob : model.meter.booking { jobRow(job) }
            FareText(fare: Format.pounds(model.fare), size: 80).opacity(model.meter.status == .vacant ? 0.55 : 1)
            Text(fareNote).font(.caption).foregroundStyle(Color.muted)
            HStack(spacing: 6) {
                stat("Distance", model.dist(model.meter.distance))
                stat("Time", Format.clock(model.meter.duration))
                stat("Waiting", Format.clock(model.meter.waiting))
            }
            if model.meter.active { extras }
            actions
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var fareNote: String {
        let m = model.meter, added = m.extrasTotal + m.minFareAdj
        if m.status == .vacant { return "Initial charge" }
        return added > 0 ? "Meter \(Format.money(m.fare)) + extras \(Format.money(added))" : " "
    }

    private func jobRow(_ job: Booking) -> some View {
        HStack {
            Label("\(job.customerName ?? "Job") · \(job.pickup.short)", systemImage: "bell.fill").font(.footnote.bold()).lineLimit(1)
            Spacer()
            if model.meter.status == .vacant {
                Button { model.nextJob = nil } label: { Image(systemName: "xmark").font(.footnote.bold()) }.accessibilityLabel("Remove job")
            }
        }
        .padding(10).background(Color.taxi.opacity(0.14), in: .rect(cornerRadius: 10))
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label.uppercased()).font(.system(size: 11)).foregroundStyle(Color.muted)
            Text(model.meter.status == .vacant ? "–" : value).font(.system(size: 16, weight: .semibold)).monospacedDigit()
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
                        Text(Format.money(x.amount) + (n > 0 ? " × \(n)" : "")).font(.system(size: 12)).foregroundStyle(n > 0 ? Color.link : .muted)
                    }
                    .chip(on: n > 0)
                    .onTapGesture { model.addExtra(id: x.id, name: x.name, amount: x.amount, 1) }
                    .onLongPressGesture { model.addExtra(id: x.id, name: x.name, amount: x.amount, -1) }
                    .accessibilityAddTraits(.isButton)
                }
                Button { addingExtra = true } label: { Label("Other", systemImage: "plus").font(.system(size: 13, weight: .semibold)).chip(on: false) }
                if !model.meter.extras.isEmpty {
                    Button { editingExtras = true } label: { Label("Edit", systemImage: "pencil").font(.system(size: 13, weight: .semibold)).chip(on: false) }
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var actions: some View {
        switch model.meter.status {
        case .vacant: BigButton("HIRE", .ok) { model.hire() }
        case .hired, .paused:
            HStack(spacing: 10) {
                BigButton(model.meter.status == .hired ? "Pause" : "Resume", .surface3, ink: .ink) { model.pauseOrResume() }
                BigButton("STOP", .bad) { model.stop() }
            }
        case .stopped:
            HStack(spacing: 10) {
                BigButton("Resume", .surface3, ink: .ink) { model.pauseOrResume() }
                BigButton("Take payment", .taxi, ink: .onTaxi) { paying = true }
            }
        }
    }
}

private extension View {
    func chip(on: Bool) -> some View {
        padding(.horizontal, 12).frame(minHeight: 50)
            .background(on ? Color.taxi.opacity(0.14) : .surface2, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? Color.taxi : .line))
            .contentShape(.rect)
    }
}

// MARK: Speedometer

private struct Speedometer: View {
    @Environment(Model.self) private var model
    @AppStorage("speedoMax") private var top = 80

    var body: some View {
        let o = model.odometer, f = model.fix
        VStack(spacing: 10) {
            Spacer(minLength: 48)
            Dial(value: model.pace(model.speed ?? 0), top: Double(top))
                .overlay {
                    VStack(spacing: 0) {
                        Text(model.speedText).font(.system(size: 54, weight: .bold)).monospacedDigit()
                        Text(model.speedUnit).foregroundStyle(Color.muted)
                    }
                }
                .frame(maxWidth: 230, maxHeight: 230)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    cell("Max", speed(o.top))
                    cell("Avg moving", o.moving > 5 ? speed(o.distance / o.moving) : "–")
                    cell("Trip odo", model.dist(o.distance))
                }
                GridRow {
                    cell("Heading", model.heading.map { "\(Format.compass($0)) \(Int($0.rounded()))°" } ?? "–")
                    cell("Altitude", f?.alt.map { model.km ? "\(Int($0.rounded())) m" : "\(Int(($0 * 3.28084).rounded())) ft" } ?? "–")
                    cell("GPS", f.map { "±\(Int($0.acc.rounded())) m" } ?? "–")
                }
            }
            Button("Reset trip odometer") { model.resetOdometer() }.font(.footnote).padding(.bottom, 14)
        }
        .padding(.horizontal, 12).background(Color.bg)
    }

    private func speed(_ v: Double) -> String { "\(Int(model.pace(v).rounded())) \(model.speedUnit)" }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(label).font(.system(size: 11)).foregroundStyle(Color.muted)
            Text(value).font(.system(size: 14, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 5).background(Color.surface2, in: .rect(cornerRadius: 9))
    }
}

/// A 240° dial with a needle.
private struct Dial: View {
    var value: Double, top: Double

    var body: some View {
        let share = min(1, max(0, value / max(top, 1)))
        ZStack {
            Circle().trim(from: 0, to: 2 / 3).stroke(Color.surface3, style: StrokeStyle(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(150))
            Circle().trim(from: 0, to: share * 2 / 3).stroke(Color.bar, style: StrokeStyle(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(150))
            GeometryReader { g in
                let r = min(g.size.width, g.size.height) / 2
                ForEach(0..<5) { i in
                    let angle = (150 + 60 * Double(i)) * .pi / 180
                    Text("\(Int(top) * i / 4)").font(.caption2).foregroundStyle(Color.muted)
                        .position(x: g.size.width / 2 + cos(angle) * (r - 24), y: g.size.height / 2 + sin(angle) * (r - 24))
                }
                Capsule().fill(Color.bad).frame(width: 4, height: 20)
                    .position(x: g.size.width / 2, y: g.size.height / 2 - r + 4)
                    .rotationEffect(.degrees(240 * share - 120))
            }
        }
        .aspectRatio(1, contentMode: .fit).padding(6)
        .animation(.linear(duration: 0.9), value: share)
    }
}

// MARK: Tariff and extras

private struct TariffSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    ForEach(model.boot?.tariffs ?? []) { t in
                        row(t.name, t.summary(km: model.km), on: model.tariff?.id == t.id) { model.choose(t) }
                    }
                    if !model.meter.active { row("Automatic", "Use the tariff in force by time and date", on: false) { model.choose(nil) } }
                }
                .listRowBackground(Color.surface)
            }
            .page("Choose tariff")
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, _ note: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { action(); dismiss() } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).bold().foregroundStyle(Color.ink)
                    Text(note).font(.footnote).foregroundStyle(Color.muted)
                }
                Spacer()
                if on { Image(systemName: "checkmark") }
            }
        }
    }
}

private struct ExtrasSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.meter.extras, id: \.name) { e in
                    Stepper {
                        LabeledContent { Text("\(e.qty)").bold().monospacedDigit() } label: {
                            Text(e.name)
                            Text("\(Format.money(e.amount)) each")
                        }
                    } onIncrement: {
                        model.addExtra(id: e.id, name: e.name, amount: e.amount, 1)
                    } onDecrement: {
                        model.addExtra(id: e.id, name: e.name, amount: e.amount, -1)
                    }
                }
                .listRowBackground(Color.surface)
            }
            .page("Extras on this trip")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .onChange(of: model.meter.extras.isEmpty) { _, empty in if empty { dismiss() } }
    }
}

private struct NewExtraSheet: View {
    @Environment(Model.self) private var model
    @State private var name = ""
    @State private var amount = ""

    var body: some View {
        FormSheet("Add extra", save: "Add") {
            let title = name.trimmingCharacters(in: .whitespaces), pence = Format.pence(amount)
            guard !title.isEmpty, pence > 0 else { throw APIError(message: "Enter a description and amount.") }
            model.addExtra(id: nil, name: title, amount: pence, 1)
        } content: {
            Entry("Description", $name, hint: "e.g. Toll, Parking")
            Entry("Amount (£)", $amount, .money, hint: "0.00")
        }
        .presentationDetents([.medium])
    }
}
