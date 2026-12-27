// Trip history and the page for one trip.
import SwiftUI

struct TripsScreen: View {
    @Environment(Model.self) private var model
    @State private var filter = Filter()
    @State private var search = ""

    private struct Key: Hashable { var filter: Filter, latest: String? }

    var body: some View {
        NavigationStack {
            Remote(id: Key(filter: filter, latest: model.receipt?.trip?.ref)) { [filter] in
                let list: TripList = try await API.shared.get("trip.list", filter.query.merging(["limit": "200"]) { $1 })
                return list
            } content: { list in
                trips(list)
            }
            .page("Trips")
            .searchable(text: $search, prompt: "Address, passenger or receipt no.")
            .task(id: search) {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { filter.search = search }
            }
            .toolbar { ToolbarItem(placement: .primaryAction) { CSVButton(filter: filter) } }
            .navigationDestination(for: Int.self) { TripPage(id: $0) }
        }
    }

    private func trips(_ list: TripList) -> some View {
        List {
            Group {
                Section {
                    FilterRows(filter: $filter, periods: [.today, .yesterday, .week, .month, .last30, .custom])
                    LabeledContent("\(list.count) trip\(list.count == 1 ? "" : "s") · \(model.dist(list.distanceM, dp: 1))", value: Format.money(list.totalPence)).bold()
                }
                ForEach(byDay(list.items), id: \.day) { group in
                    Section {
                        ForEach(group.trips) { t in NavigationLink(value: t.id) { row(t) } }
                    } header: {
                        HStack { Text(group.day); Spacer(); Text(Format.money(group.trips.reduce(0) { $0 + $1.totalPence })) }
                    }
                }
                if list.items.isEmpty { Text("No trips in this period.").foregroundStyle(Color.muted) }
                if list.count > list.items.count {
                    Text("Showing the latest \(list.items.count) of \(list.count). Narrow the dates to see more.").font(.footnote).foregroundStyle(Color.muted)
                }
            }
            .listRowBackground(Color.surface)
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ t: Trip) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading) {
                Text(Format.time(t.started)).bold().monospacedDigit()
                Text(Format.clock(t.durationS)).font(.caption).foregroundStyle(Color.muted)
            }
            VStack(alignment: .leading, spacing: 4) {
                Leg(color: .ok, text: t.startAddress ?? "Unknown start")
                Leg(color: .bad, text: t.endAddress ?? "Unknown end")
                Text([t.ref, model.dist(t.distanceM), Trip.method(t.paymentMethod), model.admin ? t.driverName : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
            Text(Format.money(t.totalPence)).bold().monospacedDigit()
        }
    }

    private func byDay(_ trips: [Trip]) -> [(day: String, trips: [Trip])] {
        var out: [(day: String, trips: [Trip])] = []
        for t in trips {
            let day = Format.relative(t.started)
            if out.last?.day == day { out[out.count - 1].trips.append(t) } else { out.append((day, [t])) }
        }
        return out
    }
}

struct TripPage: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    var id: Int
    @State private var edits = 0
    @State private var editing: Trip?
    @State private var deleting = false

    var body: some View {
        Remote(id: edits) {
            let reply: TripReply = try await API.shared.get("trip.get", ["id": "\(id)"])
            return reply.trip
        } content: { trip in
            page(trip)
        }
        .sheet(item: $editing) { t in EditTrip(trip: t) { edits += 1 } }
    }

    private func page(_ t: Trip) -> some View {
        List {
            Group {
                Section {
                    RouteMap(line: t.polyline.map(decodePolyline) ?? [], pins: [t.start.map(Pin.start), t.end.map(Pin.end)].compactMap { $0 })
                        .frame(height: 240).listRowInsets(EdgeInsets())
                    HStack {
                        VStack(alignment: .leading) {
                            Text(t.status == "completed" ? Trip.method(t.paymentMethod) : t.status.uppercased()).font(.footnote).foregroundStyle(Color.muted)
                            Text(Format.money(t.totalPence)).font(.largeTitle.bold()).monospacedDigit()
                        }
                        Spacer()
                        Text("\(Format.long(t.started))\n\(Format.time(t.started)) – \(t.ended.map(Format.time) ?? "")")
                            .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.trailing)
                    }
                    Leg(color: .ok, text: t.startAddress ?? "Unknown")
                    Leg(color: .bad, text: t.endAddress ?? "Unknown")
                }
                Section {
                    LabeledContent("Distance", value: model.dist(t.distanceM))
                    LabeledContent("Duration", value: Format.clock(t.durationS))
                    LabeledContent("Waiting", value: Format.clock(t.waitingS))
                    ForEach(facts(t), id: \.0) { LabeledContent($0.0, value: $0.1) }
                }
                Section("Fare") {
                    ForEach(Array(fares(t).enumerated()), id: \.offset) { LabeledContent($0.element.0, value: Format.money($0.element.1)) }
                    LabeledContent("Total", value: Format.money(t.totalPence)).bold()
                }
                if let notes = t.notes, !notes.isEmpty { Section("Notes") { Text(notes) } }
            }
            .listRowBackground(Color.surface)
            if t.status == "completed" { ReceiptButtons(trip: t) }
            if let sent = Format.date(t.receiptEmailedAt) {
                Text("Receipt emailed \(Format.long(sent)) \(Format.time(sent))").font(.footnote).foregroundStyle(Color.muted).listRowBackground(Color.clear)
            }
        }
        .page(t.ref)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = t } }
            if model.admin { ToolbarItem(placement: .primaryAction) { Button("Delete", systemImage: "trash", role: .destructive) { deleting = true } } }
        }
        .confirmationDialog("Permanently delete trip \(t.ref)? This cannot be undone.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete trip", role: .destructive) {
                Task {
                    do { try await API.shared.post("trip.delete", ["id": t.id]); model.say("Trip deleted"); dismiss() }
                    catch { model.say(error.localizedDescription) }
                }
            }
        }
    }

    private func facts(_ t: Trip) -> [(String, String)] {
        let all: [(String, String?)] = [("Driver", t.driverName), ("Vehicle", t.vehicleReg), ("Passenger", t.passengerName), ("Email", t.passengerEmail), ("Phone", t.passengerPhone)]
        return all.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
    }

    private func fares(_ t: Trip) -> [(String, Int)] {
        var names: [String] = []
        for n in t.tariffLog.compactMap(\.name) where !names.contains(n) { names.append(n) }
        var out = [("Meter fare" + (names.isEmpty ? "" : " (\(names.joined(separator: ", ")))"), t.farePence)]
        out += t.extras.map { ($0.qty > 1 ? "\($0.name) × \($0.qty)" : $0.name, $0.amount * $0.qty) }
        if t.minFareAdjPence > 0 { out.append(("Minimum fare adjustment", t.minFareAdjPence)) }
        if t.tipPence > 0 { out.append(("Tip", t.tipPence)) }
        if t.discountPence > 0 { out.append(("Discount", -t.discountPence)) }
        return out
    }
}

private struct EditTrip: View {
    @Environment(Model.self) private var model
    var trip: Trip, saved: () -> Void
    @State private var from: String
    @State private var to: String
    @State private var method: String
    @State private var tip: String
    @State private var name: String
    @State private var email: String
    @State private var phone: String
    @State private var notes: String

    init(trip t: Trip, saved: @escaping () -> Void) {
        trip = t
        self.saved = saved
        _from = State(initialValue: t.startAddress ?? "")
        _to = State(initialValue: t.endAddress ?? "")
        _method = State(initialValue: t.paymentMethod ?? "cash")
        _tip = State(initialValue: Format.pounds(t.tipPence))
        _name = State(initialValue: t.passengerName ?? "")
        _email = State(initialValue: t.passengerEmail ?? "")
        _phone = State(initialValue: t.passengerPhone ?? "")
        _notes = State(initialValue: t.notes ?? "")
    }

    var body: some View {
        FormSheet("Edit trip") {
            try await API.shared.post("trip.update", [
                "id": trip.id, "passenger_name": name, "passenger_email": email, "passenger_phone": phone,
                "start_address": from, "end_address": to, "payment_method": method, "notes": notes, "tip_pence": Format.pence(tip),
            ])
            model.say("Trip updated")
            saved()
        } content: {
            Section {
                Entry("From", $from)
                Entry("To", $to)
                Picker("Payment", selection: $method) { ForEach(Trip.methods, id: \.self) { Text(Trip.method($0)) } }
                Entry("Tip (£)", $tip, .money)
            }
            Section("Passenger") {
                Entry("Name", $name, .name)
                Entry("Email", $email, .email)
                Entry("Phone", $phone, .phone)
            }
            Section("Notes") { TextField("Notes", text: $notes, axis: .vertical) }
        }
    }
}
