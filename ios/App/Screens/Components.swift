// Pieces shared by the phone screens.
import MapKit
import QuickLook
import SwiftUI

extension CLLocationCoordinate2D {
    init(_ p: [Double]) { self.init(latitude: p[0], longitude: p[1]) }
}

// MARK: Buttons and messages

struct BigButton: View {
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

/// A button that talks to the server: shows progress, and reports any error as a message.
struct TaskButton<Content: View>: View {
    @Environment(Model.self) private var model
    @State private var busy = false
    private let action: @MainActor () async throws -> Void
    private let content: Content

    init(action: @escaping @MainActor () async throws -> Void, @ViewBuilder label: () -> Content) {
        self.action = action
        self.content = label()
    }

    var body: some View {
        Button {
            busy = true
            Task {
                do { try await action() } catch { model.say(error.localizedDescription) }
                busy = false
            }
        } label: {
            if busy { ProgressView() } else { content }
        }
        .disabled(busy)
    }
}

extension TaskButton where Content == Label<Text, Image> {
    init(_ title: String, _ symbol: String, action: @escaping @MainActor () async throws -> Void) {
        self.init(action: action) { Label(title, systemImage: symbol) }
    }
}

/// Shows `Model.notice` for a few seconds, like toasts in the web app.
struct Toasts: ViewModifier {
    @Environment(Model.self) private var model
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let text = model.notice {
                Text(text).font(.subheadline.bold()).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Color.surface3, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
                    .shadow(radius: 12, y: 4).padding(.horizontal, 16).padding(.top, 6)
                    .onTapGesture { model.notice = nil }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { model.notice = nil }
                    }
            }
        }
        .animation(.snappy, value: model.notice)
    }
}

struct Tag: View {
    var text: String, color: Color
    init(_ text: String, _ color: Color = .muted) { self.text = text; self.color = color }
    var body: some View {
        Text(text).font(.caption2.bold()).foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 3).background(color.opacity(0.15), in: .capsule)
    }
}

/// Green or red dot, then an address.
struct Leg: View {
    var color: Color, text: String
    var note: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Circle().fill(color).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(text).font(.subheadline.weight(.semibold))
                if let note { Text(note).font(.caption).foregroundStyle(Color.muted) }
            }
        }
    }
}

// MARK: Pages and forms

extension View {
    /// The app's background behind a List or Form.
    func page(_ title: String) -> some View {
        scrollContentBackground(.hidden).background(Color.bg).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// Loads something from the server, with progress, retry and pull-to-refresh. Reloads when `id` changes.
struct Remote<Value, Content: View>: View {
    private let id: AnyHashable
    private let load: @MainActor () async throws -> Value
    private let content: (Value) -> Content
    @Environment(Model.self) private var model
    @State private var value: Value?
    @State private var problem: String?

    init(id: AnyHashable = 0, load: @escaping @MainActor () async throws -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.id = id
        self.load = load
        self.content = content
    }

    var body: some View {
        Group {
            if let value {
                content(value)
            } else if let problem {
                ContentUnavailableView {
                    Label(problem, systemImage: "wifi.slash")
                } actions: {
                    Button("Try again") { Task { await refresh() } }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.bg)
        .task(id: id) { await refresh() }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        do { value = try await load(); problem = nil }
        catch is CancellationError {}
        catch {
            problem = error.localizedDescription
            if value != nil { model.say(error.localizedDescription) } // keep showing what we have
        }
    }
}

/// A form in a sheet, with Cancel and an action such as Save that closes it when it succeeds.
struct FormSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    private let title: String, save: String
    private let action: @MainActor () async throws -> Void
    private let content: Content

    init(_ title: String, save: String = "Save", action: @escaping @MainActor () async throws -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.save = save
        self.action = action
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            Form { Group { content }.listRowBackground(Color.surface) }
                .page(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        TaskButton(action: { try await action(); dismiss() }) { Text(save).bold() }
                    }
                }
        }
        .modifier(Toasts())
    }
}

/// Label on the left, text on the right.
struct Entry: View {
    enum Kind { case text, name, email, phone, money, number, web, secret }
    var label: String
    @Binding var text: String
    var kind = Kind.text
    var hint = ""

    init(_ label: String, _ text: Binding<String>, _ kind: Kind = .text, hint: String = "") {
        self.label = label
        self._text = text
        self.kind = kind
        self.hint = hint
    }

    private var keyboard: UIKeyboardType {
        switch kind {
        case .email: .emailAddress
        case .phone: .phonePad
        case .money: .decimalPad
        case .number: .numbersAndPunctuation
        case .web: .URL
        default: .default
        }
    }
    private var plain: Bool { [.email, .web, .secret].contains(kind) }

    var body: some View {
        LabeledContent(label) {
            Group { if kind == .secret { SecureField(hint, text: $text) } else { TextField(hint, text: $text) } }
                .multilineTextAlignment(.trailing).keyboardType(keyboard)
                .textInputAutocapitalization(plain ? .never : kind == .name ? .words : .sentences).autocorrectionDisabled(plain || kind == .name)
        }
    }
}

// MARK: Sharing files

struct SharedFile: Identifiable { var url: URL; var id: URL { url } }

struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: Maps

struct Pin: Identifiable {
    var id: String { title + symbol }
    var title: String, symbol: String, color: Color, at: [Double]
    static func start(_ p: [Double]) -> Pin { Pin(title: "Start", symbol: "a.circle", color: .ok, at: p) }
    static func end(_ p: [Double]) -> Pin { Pin(title: "End", symbol: "b.circle", color: .bad, at: p) }
}

/// A route and its pins, framed to fit.
struct RouteMap: View {
    var line: [[Double]] = []
    var pins: [Pin] = []
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        Map(position: $camera) {
            ForEach(pins) { p in Marker(p.title, systemImage: p.symbol, coordinate: CLLocationCoordinate2D(p.at)).tint(p.color) }
            if line.count > 1 { MapPolyline(coordinates: line.map { CLLocationCoordinate2D($0) }).stroke(Color.taxi, lineWidth: 5) }
        }
        .onChange(of: line) { camera = .automatic }
        .onChange(of: pins.map(\.at)) { camera = .automatic }
    }
}

// MARK: Address search

/// Shows the chosen place; tap to search by address or postcode, use the current position, or pick on a map.
struct PlaceField: View {
    var prompt: String, color: Color
    @Binding var place: Spot?
    var freeText = false // bookings may use an address the search doesn't know
    @State private var searching = false

    var body: some View {
        Button { searching = true } label: {
            HStack(spacing: 10) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(place?.label ?? prompt).foregroundStyle(place == nil ? Color.muted : .ink).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $searching) { PlaceSearch(title: prompt, freeText: freeText) { place = $0; searching = false } }
    }
}

private struct PlaceSearch: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    var title: String, freeText: Bool, choose: (Spot) -> Void
    @State private var query = ""
    @State private var results: [Found] = []
    @State private var note = ""

    private var text: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let f = model.fix {
                        TaskButton("Use my current location", "location.fill") { choose(await Self.name([f.lat, f.lng])) }
                    }
                    NavigationLink { MapPicker(choose: choose) } label: { Label("Choose on the map", systemImage: "mappin.and.ellipse") }
                    if freeText, !text.isEmpty { Button("Use “\(text)” as typed") { choose(Spot(label: text)) } }
                }
                .listRowBackground(Color.surface)
                Section {
                    ForEach(results.indices, id: \.self) { i in
                        Button { choose(results[i].spot) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(results[i].label).bold().foregroundStyle(Color.ink)
                                if let sub = results[i].sub, !sub.isEmpty { Text(sub).font(.footnote).foregroundStyle(Color.muted) }
                            }
                        }
                    }
                    if !note.isEmpty { Text(note).foregroundStyle(Color.muted) }
                }
                .listRowBackground(Color.surface)
            }
            .page(title)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Address, place or postcode")
            .autocorrectionDisabled()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: text) { await search() }
        }
        .modifier(Toasts())
    }

    private func search() async {
        guard text.count >= 3 else { results = []; note = ""; return }
        try? await Task.sleep(for: .milliseconds(320))
        guard !Task.isCancelled else { return }
        var q = ["q": text]
        if let c = model.here { q["lat"] = "\(c[0])"; q["lng"] = "\(c[1])" }
        do {
            let r: SearchReply = try await API.shared.get("geo.search", q)
            results = r.results
            note = results.isEmpty ? "No matches. Try a postcode or street name." : ""
        } catch is CancellationError {
        } catch { results = []; note = error.localizedDescription }
    }

    static func name(_ p: [Double]) async -> Spot {
        let a = try? await API.shared.get("geo.reverse", ["lat": "\(p[0])", "lng": "\(p[1])"]) as Address
        return Spot(label: a?.label ?? String(format: "%.5f, %.5f", p[0], p[1]), lat: p[0], lng: p[1])
    }
}

private struct MapPicker: View {
    @Environment(Model.self) private var model
    var choose: (Spot) -> Void
    @State private var point: [Double]?
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        MapReader { map in
            Map(position: $camera) {
                UserAnnotation()
                if let point { Marker("Chosen point", coordinate: CLLocationCoordinate2D(point)).tint(Color.taxi) }
            }
            .onTapGesture { tap in
                if let c = map.convert(tap, from: .local) { point = [c.latitude, c.longitude] }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let point {
                TaskButton(action: { choose(await PlaceSearch.name(point)) }) {
                    Text("Use this point").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).tint(Color.taxi).foregroundStyle(Color.onTaxi).padding(16)
            } else {
                Text("Tap the map to choose a point").font(.subheadline.bold()).padding(12).background(Color.surface, in: .capsule).padding(16)
            }
        }
        .navigationTitle("Choose on the map").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard let c = model.here else { return }
            camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(c), latitudinalMeters: 4000, longitudinalMeters: 4000))
        }
    }
}

// MARK: Dates and filters

enum Period: String, CaseIterable {
    case today = "Today", yesterday = "Yesterday", week = "This week", lastWeek = "Last week", month = "This month"
    case last30 = "Last 30 days", year = "This year", custom = "Custom"
}

struct Filter: Hashable {
    var period = Period.week, from = Date(), to = Date(), driver: Int?, search = ""

    /// First and last day, as the API expects them.
    var days: (from: String, to: String) {
        func ago(_ n: Int) -> String { Format.day(TariffPicker.london.date(byAdding: .day, value: -n, to: Date())!) }
        let today = ago(0), monday = (TariffPicker.london.component(.weekday, from: Date()) + 5) % 7
        switch period {
        case .today: return (today, today)
        case .yesterday: return (ago(1), ago(1))
        case .week: return (ago(monday), today)
        case .lastWeek: return (ago(monday + 7), ago(monday + 1))
        case .month: return (String(today.prefix(8)) + "01", today)
        case .last30: return (ago(29), today)
        case .year: return (String(today.prefix(5)) + "01-01", today)
        case .custom: return (Format.day(min(from, to)), Format.day(max(from, to)))
        }
    }
    var query: [String: String] {
        ["from": days.from, "to": days.to, "driver_id": driver.map(String.init) ?? "", "q": search.trimmingCharacters(in: .whitespaces)]
    }
}

struct FilterRows: View {
    @Environment(Model.self) private var model
    @Binding var filter: Filter
    var periods: [Period]
    @State private var drivers: [User] = []

    var body: some View {
        Picker("Period", selection: $filter.period) { ForEach(periods, id: \.self) { Text($0.rawValue) } }
        if filter.period == .custom {
            DatePicker("From", selection: $filter.from, displayedComponents: .date)
            DatePicker("To", selection: $filter.to, displayedComponents: .date)
        }
        if model.admin {
            Picker("Driver", selection: $filter.driver) {
                Text("All drivers").tag(Int?.none)
                ForEach(drivers) { Text($0.name).tag(Int?.some($0.id)) }
            }
            .task { drivers = (try? await API.shared.get("user.list") as Items<User>)?.items ?? [] }
        }
    }
}

/// Exports the filtered trips and opens the share sheet.
struct CSVButton: View {
    var filter: Filter
    @State private var file: SharedFile?
    var body: some View {
        TaskButton("CSV", "square.and.arrow.up") {
            let d = filter.days
            file = SharedFile(url: try await API.shared.download("trip.csv", filter.query, as: "trips-\(d.from)-to-\(d.to).csv"))
        }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
    }
}
