// Route planner with fare estimates, and saved routes.
import SwiftUI

struct RoutesScreen: View {
    @Environment(Model.self) private var model
    @State private var saved = false
    @State private var from: Spot?
    @State private var to: Spot?
    @State private var stops: [Stop] = []
    @State private var leaving = Date()
    @State private var route: RoadRoute?
    @State private var problem = ""
    @State private var loaded: SavedRoute?
    @State private var shown: Points? // the points `route` belongs to
    @State private var booking = false
    @State private var naming = false
    @State private var name = ""

    private struct Stop: Identifiable, Equatable { let id = UUID(); var spot: Spot? }
    private struct Points: Equatable { var all: [[Double]] }

    private var spots: [Spot] { [from].compactMap { $0 } + stops.compactMap(\.spot) + [to].compactMap { $0 } }
    private var points: Points? { from?.point == nil || to?.point == nil ? nil : Points(all: spots.compactMap(\.point)) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Show", selection: $saved) { Text("Plan").tag(false); Text("Saved").tag(true) }
                    .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
                if saved { savedList } else { planner }
            }
            .page("Routes")
            .toolbar {
                if !saved {
                    ToolbarItem(placement: .topBarLeading) { Button("Clear", action: clear) }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Swap", systemImage: "arrow.up.arrow.down") { (from, to) = (to, from); stops.reverse() }
                    }
                }
            }
            .task(id: points) { await plan() }
            .sheet(isPresented: $booking) { BookingForm(pickup: from, dropoff: to, when: leaving) }
            .alert(updating == nil ? "Save route" : "Update route", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { Task { await save() } }
            }
        }
        .onAppear { if from == nil { Task { await startHere() } } }
    }

    // MARK: Planner

    private var pins: [Pin] {
        var out: [Pin] = []
        if let p = from?.point { out.append(.start(p)) }
        for (i, s) in stops.enumerated() { if let p = s.spot?.point { out.append(Pin(title: "Stop \(i + 1)", symbol: "\(i + 1).circle", color: .info, at: p)) } }
        if let p = to?.point { out.append(.end(p)) }
        return out
    }

    private var planner: some View {
        List {
            Group {
                Section {
                    PlaceField(prompt: "Pick-up: address or postcode", color: .ok, place: $from)
                    ForEach($stops) { $stop in PlaceField(prompt: "Stop", color: .info, place: $stop.spot) }
                        .onDelete { stops.remove(atOffsets: $0) }
                    PlaceField(prompt: "Destination", color: .bad, place: $to)
                    if stops.count < 3 { Button("Add stop", systemImage: "plus") { stops.append(Stop()) } }
                    DatePicker("Leaving", selection: $leaving)
                }
                Section {
                    RouteMap(line: route.map { decodePolyline($0.polyline) } ?? [], pins: pins).frame(height: 260).listRowInsets(EdgeInsets())
                }
                if let route { result(route) } else if !problem.isEmpty { Text(problem).foregroundStyle(Color.bad) }
            }
            .listRowBackground(Color.surface)
        }
        .scrollContentBackground(.hidden)
    }

    private func result(_ r: RoadRoute) -> some View {
        let tariff = model.boot?.picker.pick(model.boot?.tariffs ?? [], at: leaving)
        let low = tariff?.estimate(metres: r.distanceM, seconds: r.durationS) ?? 0
        let high = max(low, tariff?.estimate(metres: r.distanceM * 1.05, seconds: r.durationS * 1.5) ?? 0)
        return Section {
            LabeledContent("Distance", value: model.dist(r.distanceM, dp: 1))
            LabeledContent("Drive time", value: Format.duration(r.durationS))
            if let tariff {
                LabeledContent("Estimate (\(tariff.name))", value: low == high ? Format.money(low) : "\(Format.money(low))–\(Format.money(high))").bold()
            }
            Button(updating == nil ? "Save route" : "Update saved route", systemImage: "star") {
                name = loaded?.name ?? "\(from?.short ?? "") → \(to?.short ?? "")"
                naming = true
            }
            Button("Create booking", systemImage: "bell") { booking = true }
            if let end = to?.point { NavigateMenu(to: end, from: from?.point) { Label("Open in maps", systemImage: "location.fill") } }
        } footer: { Text("Assumes normal traffic. The meter decides the actual fare.") }
    }

    /// Recorded routes are kept as they are; saving one again makes a new planned route.
    private var updating: Int? { loaded?.source == "plan" ? loaded?.id : nil }

    private func plan() async {
        guard let p = points else { route = nil; shown = nil; problem = ""; return }
        guard p != shown else { return }
        problem = ""
        do {
            let r: RoadRoute = try await API.shared.post("geo.route", ["points": p.all])
            guard !Task.isCancelled else { return }
            route = r
            shown = p
        } catch is CancellationError {
        } catch { route = nil; shown = nil; problem = error.localizedDescription }
    }

    private func startHere() async {
        guard let f = model.fix else { return }
        let a = try? await API.shared.get("geo.reverse", ["lat": "\(f.lat)", "lng": "\(f.lng)"]) as Address
        if from == nil { from = Spot(label: a?.label ?? "Current location", lat: f.lat, lng: f.lng) }
    }

    private func clear() { from = nil; to = nil; stops = []; loaded = nil; leaving = Date() }

    private func save() async {
        guard let route, let from, let to, !name.isEmpty else { return }
        do {
            let r: SavedReply = try await API.shared.post("route.save", [
                "id": updating, "name": name, "from": from.json, "to": to.json, "waypoints": stops.compactMap { $0.spot?.json },
                "polyline": route.polyline, "distance_m": route.distanceM, "duration_s": route.durationS,
            ])
            loaded = r.route
            await model.loadRoutes()
            model.say("Route saved")
        } catch { model.say(error.localizedDescription) }
    }

    // MARK: Saved

    private var savedList: some View {
        List {
            ForEach(model.routes) { r in
                Button { open(r) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(r.name).bold().foregroundStyle(Color.ink)
                            if r.source == "trip" { Tag("recorded") }
                            if r.shared { Tag("shared", .info) }
                        }
                        Text([r.distanceM.map { model.dist($0, dp: 1) }, r.durationS.map(Format.duration), "\(r.from.short) → \(r.to.short)"].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Color.muted)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        Task {
                            do { try await API.shared.post("route.delete", ["id": r.id]) } catch { model.say(error.localizedDescription) }
                            await model.loadRoutes()
                        }
                    }
                }
            }
            .listRowBackground(Color.surface)
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if model.routes.isEmpty {
                ContentUnavailableView("No saved routes yet", systemImage: "star", description: Text("Plan a route and save it, or save one from a completed trip."))
            }
        }
        .task { await model.loadRoutes() }
        .refreshable { await model.loadRoutes() }
    }

    private func open(_ r: SavedRoute) {
        loaded = r
        from = r.from
        to = r.to
        stops = r.waypoints.map { Stop(spot: $0) }
        route = r.polyline.map { RoadRoute(distanceM: r.distanceM ?? 0, durationS: r.durationS ?? 0, polyline: $0) }
        shown = route == nil ? nil : points // keep the recorded path rather than planning it again
        saved = false
    }
}
