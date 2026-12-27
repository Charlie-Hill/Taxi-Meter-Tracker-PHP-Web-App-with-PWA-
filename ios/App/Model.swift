// The one session object behind the phone screen, CarPlay, the Live Activity and Siri.
// Connects GPS -> meter -> trip recording -> outbox, like assets/js/trip.js and app.js.
import ActivityKit
import AudioToolbox
import Foundation
import Observation
import UserNotifications

@MainActor @Observable final class Model {
    static let shared = Model()

    private(set) var boot: Bootstrap?
    private(set) var signedIn = API.shared.token != nil
    private(set) var meter: Meter = Disk.load("meter") ?? Meter()
    private(set) var fix: Fix?
    private(set) var speed: Double?
    private(set) var path: [[Double]] = Disk.load("track") ?? [] // [lat, lng] of the current trip
    private(set) var openJobs: [Booking] = []
    private(set) var myJobs: [Booking] = []
    private(set) var duty = UserDefaults.standard.object(forKey: "duty") as? Bool ?? true
    private(set) var nextTariff: Tariff? // chosen by hand before hiring
    private(set) var gpsProblem: String?
    private(set) var settings: [String: String] = [:]   // as edited on the admin screens
    private(set) var routes: [SavedRoute] = []
    private(set) var jobsVersion = 0                    // goes up when the job lists may have changed
    private(set) var offline = false
    private(set) var unsynced = 0
    private(set) var heading: Double?
    private(set) var odometer: Odometer = Disk.load("odometer") ?? Odometer()
    private(set) var simulating = false
    var nextJob: Booking?                // accepted job waiting for HIRE
    var receipt: Receipt?                // the trip just completed on the phone
    var tab = "meter"
    var notice: String?                  // one-line result shown by whichever screen is visible

    struct Odometer: Codable { var distance = 0.0, moving = 0.0, top = 0.0 } // metres, seconds, m/s
    struct Receipt: Identifiable { var id: String, total: Int, distance: Double, duration: Double, trip: Trip? = nil, emailedTo: String? = nil, problem: String? = nil }

    /// The CarPlay scene listens here; SwiftUI observes the properties directly.
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var onNewJob: (Booking) -> Void = { _ in }
    @ObservationIgnored var onNotice: (String) -> Void = { _ in }

    @ObservationIgnored private let gps = GPS()
    @ObservationIgnored private let outbox = Outbox()
    @ObservationIgnored private var track = Track()
    @ObservationIgnored private var pending: [[Double?]] = Disk.load("pending") ?? []
    @ObservationIgnored private var lastRecorded: Fix?
    @ObservationIgnored private var lastMove = 0.0
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private var heartbeat: Timer?
    @ObservationIgnored private var lastCommit = 0.0
    @ObservationIgnored private var lastTariffCheck = 0.0
    @ObservationIgnored private var lastFlush = 0.0
    @ObservationIgnored private var jobsSignature = ""
    @ObservationIgnored private var activity = Activity<MeterActivity>.activities.first

    /// Screens currently in use: "phone", "car".
    @ObservationIgnored private var screens: Set<String> = []

    private init() {
        if let raw: Data = Disk.load("boot") { useBoot(raw) }
        gps.onFix = { [weak self] in self?.handle($0) }
        gps.onProblem = { [weak self] in self?.gpsProblem = $0 }
        API.shared.onAuthLost = { [weak self] in
            guard let self, !self.meter.active else { return } // finish the trip first; the outbox keeps it safe
            self.forgetLogin()
            self.say("Your session has expired. Please sign in again.")
        }
        API.shared.onReach = { [weak self] ok in if let self, self.offline == ok { self.offline = !ok } }
        unsynced = outbox.count
        outbox.onCount = { [weak self] in self?.unsynced = $0 }
        MeterCommand.run = { [weak self] in self?.command($0) ?? "" }
    }

    var admin: Bool { boot?.user.role == "admin" }
    var user: User { boot?.user ?? User() }
    var vehicles: [Vehicle] { boot?.vehicles ?? [] }
    /// Where to centre maps and searches.
    var here: [Double]? { fix.map { [$0.lat, $0.lng] } ?? boot?.config.defaultCenter }
    var km: Bool { boot?.config.distanceUnit == "km" }
    var tariff: Tariff? { meter.status != .vacant ? meter.tariff : nextTariff ?? boot?.picker.pick(boot?.tariffs ?? []) }
    var canChooseTariff: Bool { boot?.settings.allowTariffOverride == "1" && meter.status != .stopped }
    var fare: Int { meter.status == .vacant ? tariff?.initialPence ?? 0 : meter.total }
    var statusText: String { meter.status == .vacant ? "FOR HIRE" : meter.status.rawValue.uppercased() }
    var speedUnit: String { km ? "km/h" : "mph" }
    func pace(_ metresPerSecond: Double) -> Double { metresPerSecond * (km ? 3.6 : 2.236936) }
    var speedText: String { speed.map { "\(Int(pace($0).rounded()))" } ?? "–" }
    func dist(_ m: Double, dp: Int = 2) -> String { Format.dist(m, km: km, dp: dp) }
    func jobDistance(_ b: Booking) -> String? {
        guard let f = fix, let lat = b.pickup.lat, let lng = b.pickup.lng else { return nil }
        return dist(metres(f.lat, f.lng, lat, lng), dp: 1) + " away"
    }

    // MARK: Session

    func screen(_ name: String, visible: Bool) {
        if visible { screens.insert(name) } else { screens.remove(name) }
        retune()
        if visible { beat(); Task { await refresh() } }
    }

    func signIn(server: String, email: String, password: String) async throws {
        API.shared.server = API.cleanServer(server)
        let login: Login = try await API.shared.post("auth.login", ["email": email, "password": password])
        API.shared.setToken(login.token)
        do { try await loadBoot() } catch { API.shared.setToken(nil); throw error }
        signedIn = true
        notice = nil
        retune()
        beat()
    }

    func signOut() {
        guard meter.status == .vacant, outbox.count == 0 else { return say("Finish and sync the current trip first.") }
        Task {
            _ = try? await API.shared.send("auth.logout", body: Data("{}".utf8))
            forgetLogin()
        }
    }

    private func forgetLogin() {
        API.shared.setToken(nil)
        signedIn = false
        openJobs = []; myJobs = []; routes = []; jobsSignature = ""
        nextJob = nil; tab = "meter"
        retune()
        onChange()
    }

    func loadBoot() async throws {
        let raw = try await API.shared.send("bootstrap", body: nil)
        let _: Bootstrap = try API.decode(raw)
        useBoot(raw)
        Disk.save(raw, "boot") // lets the meter start offline
    }

    private func useBoot(_ raw: Data) {
        boot = try? API.decode(raw)
        track.maxAcc = maxAcc
        // The same settings again as plain text, whatever their JSON type, for the admin forms.
        let data = ((try? JSONSerialization.jsonObject(with: raw)) as? [String: Any])?["data"] as? [String: Any]
        settings = (data?["settings"] as? [String: Any] ?? [:]).mapValues { $0 as? String ?? (($0 as? Bool) == true ? "1" : "") }
    }

    private var maxAcc: Double { boot?.settings.gpsMaxAccuracy.flatMap(Double.init) ?? 50 }

    private func refresh() async {
        guard signedIn else { return }
        try? await loadBoot()
        await loadJobs()
        if screens.contains("car") { await loadRoutes() }
        askForAlerts()
        onChange()
    }

    func setDuty(_ on: Bool) {
        duty = on
        UserDefaults.standard.set(on, forKey: "duty")
        retune()
        beat()
        onChange()
    }

    /// Runs GPS and timers only as hard as the current state needs.
    private func retune() {
        let wanted = signedIn && (duty || meter.status != .vacant || !screens.isEmpty)
        gps.set(!wanted ? .off : meter.active ? .hired : .waiting)
        if meter.active, meterTimer == nil {
            meterTimer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        } else if !meter.active {
            meterTimer?.invalidate()
            meterTimer = nil
        }
        if wanted, heartbeat == nil {
            heartbeat = .scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
            heartbeat?.tolerance = 3
        } else if !wanted {
            heartbeat?.invalidate()
            heartbeat = nil
        }
    }

    /// Position and status for dispatch; the reply says whether the job lists have changed.
    private func beat() {
        outbox.flush()
        Disk.save(odometer, "odometer")
        guard signedIn else { return }
        let f = duty ? currentFix : nil
        let status = meter.status != .vacant ? "busy" : duty ? "available" : "offline"
        Task {
            guard let p: Ping = try? await API.shared.post("driver.ping", [
                "status": status, "lat": f?.lat, "lng": f?.lng, "heading": f?.heading, "speed": f.flatMap { _ in speed }, "acc": f?.acc,
            ]) else { return }
            let signature = "\(p.openJobs)|\(p.newestOpenId ?? 0)|\(p.mySig)"
            guard signature != jobsSignature else { return }
            jobsSignature = signature
            await loadJobs()
            let seen = UserDefaults.standard.integer(forKey: "seenJob")
            if let newest = p.newestOpenId, newest > seen {
                UserDefaults.standard.set(newest, forKey: "seenJob")
                if seen > 0, duty, let job = openJobs.first(where: { $0.id == newest }) { alert(job) }
            }
        }
    }

    func say(_ text: String) { notice = text; onNotice(text) }

    // MARK: GPS

    /// While waiting, fixes only arrive after moving 10 m, so an older one still says where the car is.
    private var currentFix: Fix? { fix.flatMap { nowMs() - $0.ts < 600_000 ? $0 : nil } }

    private func handle(_ f: Fix) {
        let event = track.handle(f)
        fix = f
        speed = track.speed
        if let h = f.heading, (f.speed ?? 2) > 1 { heading = h }
        if let v = speed, v > odometer.top, f.acc < 30 { odometer.top = v }
        if case .move(let d) = event {
            odometer.distance += d
            if f.ts - lastMove < 10_000 { odometer.moving += (f.ts - lastMove) / 1000 }
            lastMove = f.ts
        }
        guard meter.status == .hired else { return }
        switch event {
        case .none: break
        case .move(let d):
            meter.addDistance(d)
            record(f)
        case .gap(let d, let from):
            meter.addGap(d)
            record(f, force: true)
            if d > 300 { snapGap(d, from, f) }
        }
    }

    func resetOdometer() { odometer = Odometer() }

    /// Follows a saved route, or a random drive nearby, instead of the real GPS.
    func simulate(_ route: SavedRoute?) async throws {
        var line = route?.polyline
        if line == nil, let c = here {
            let angle = Double.random(in: 0..<(2 * .pi)), km = Double.random(in: 3..<6)
            let end = [c[0] + cos(angle) * km / 111, c[1] + sin(angle) * km / (111 * cos(c[0] * .pi / 180))]
            let r: RoadRoute = try await API.shared.post("geo.route", ["points": [c, end]])
            line = r.polyline
        }
        let points = decodePolyline(line ?? "")
        guard points.count > 1 else { throw APIError(message: "That route has no path to follow.") }
        restartTrack()
        gps.simulate(points) { [weak self] in self?.stopSimulating() }
        simulating = true
        tab = "meter"
    }
    func stopSimulating() {
        gps.stopSimulating()
        simulating = false
        restartTrack()
        say("Simulation finished")
    }
    private func restartTrack() { track = Track(); track.maxAcc = maxAcc; fix = nil; speed = nil }

    /// Straight lines under-measure real roads: ask the router for the road distance.
    private func snapGap(_ d: Double, _ a: Fix, _ b: Fix) {
        let trip = meter.uuid
        Task {
            guard let r: RoadRoute = try? await API.shared.post("geo.route", ["points": [[a.lat, a.lng], [b.lat, b.lng]]]),
                  r.distanceM > d, r.distanceM < d * 2.5, meter.uuid == trip else { return }
            meter.addDistance(r.distanceM - d)
        }
    }

    private func record(_ f: Fix, force: Bool = false) {
        if !force, let l = lastRecorded, f.ts - l.ts < 3000, metres(l, f) < 30 { return }
        lastRecorded = f
        meter.seq += 1
        func round(_ v: Double, _ p: Double) -> Double { (v * p).rounded() / p }
        pending.append([Double(meter.seq), round(f.lat, 1e6), round(f.lng, 1e6), f.ts, f.speed.map { round($0, 10) }, f.acc.rounded()])
        path.append([f.lat, f.lng])
    }

    private func flushPoints(force: Bool = false) {
        guard let uuid = meter.uuid, !pending.isEmpty else { return }
        guard force || pending.count >= 10 || nowMs() - lastFlush > 30_000 else { return }
        outbox.add("trip.points", ["uuid": uuid, "points": pending.map { $0.map { $0 as Any? ?? NSNull() } }])
        pending = []
        lastFlush = nowMs()
    }

    // MARK: Meter

    private func tick() {
        let before = meter.fare, now = nowMs()
        meter.tick(now)
        if now - lastTariffCheck > 20_000 {
            lastTariffCheck = now
            if let boot, boot.settings.tariffMode == "auto", !meter.manualTariff, meter.status == .hired,
               let t = boot.picker.pick(boot.tariffs), t.id != meter.tariff?.id {
                meter.setTariff(t, now: now)
                say("Tariff changed to \(t.name)")
            }
            flushPoints()
        }
        if meter.fare != before || now - lastCommit >= 10_000 { commit() }
    }

    /// Save to disk and refresh the Live Activity and CarPlay. Called on fare changes and at most every 10 s otherwise.
    private func commit() {
        lastCommit = nowMs()
        Disk.save(meter, "meter")
        Disk.save(pending, "pending")
        Disk.save(path, "track")
        updateActivity()
        onChange()
    }

    private func command(_ c: MeterCommand) -> String {
        switch c {
        case .hire where meter.status == .vacant:
            // iOS only lets GPS start while the app is on screen (phone or CarPlay); being on duty keeps it running.
            guard gps.mode != .off else { return "Go on duty in Taxi Meter first." }
            hire()
        case .hire where meter.status == .paused: pauseOrResume()
        case .pause where meter.active: pauseOrResume()
        case .stop: stop()
        default: break
        }
        return meter.status == .vacant ? "The meter is not running." : "\(statusText.capitalized), \(Format.money(fare))."
    }

    func hire(_ job: Booking? = nil) {
        guard meter.status == .vacant else { return say("The meter is already running.") }
        guard let t = tariff else { return say("No tariffs are set up.") }
        let f = currentFix, job = job ?? nextJob
        nextJob = nil
        if f == nil { say("No GPS fix yet. Distance starts counting once GPS locks on.") }
        var start = f.map { Meter.Place(lat: $0.lat, lng: $0.lng, address: job?.pickup.label) }
        if start == nil, let lat = job?.pickup.lat, let lng = job?.pickup.lng { start = .init(lat: lat, lng: lng, address: job?.pickup.label) }
        meter.hire(t, booking: job, start: start)
        meter.manualTariff = nextTariff != nil
        nextTariff = nil
        pending = []; path = []; lastRecorded = nil
        lastTariffCheck = nowMs(); lastFlush = nowMs()
        track.resetAnchor()
        if let f { record(f, force: true) }
        outbox.add("trip.start", [
            "uuid": meter.uuid, "started_at": meter.startedAt, "booking_id": job?.id, "vehicle_id": boot?.user.vehicleId,
            "start_lat": start?.lat, "start_lng": start?.lng, "start_address": start?.address, "tariff_log": tariffLog,
        ])
        retune()
        commit()
        findAddresses()
    }

    func pauseOrResume() {
        if meter.status == .hired { meter.pause() } else { meter.resume() }
        retune()
        commit()
    }

    func stop() {
        guard meter.active else { return }
        let f = currentFix
        if let f, meter.status == .hired { record(f, force: true) }
        meter.stop(end: f.map { .init(lat: $0.lat, lng: $0.lng) })
        flushPoints(force: true)
        retune()
        commit()
        findAddresses()
    }

    func choose(_ t: Tariff?) {
        if meter.active { if let t { meter.setTariff(t, manual: true) } } else { nextTariff = t }
        commit()
    }

    func addExtra(id: Int?, name: String, amount: Int, _ delta: Int) {
        meter.addExtra(id: id, name: name, amount: amount, delta: delta)
        commit()
    }
    func clearExtras() { meter.extras = []; commit() }
    func quantity(_ id: Int) -> Int { meter.extras.first { $0.id == id }?.qty ?? 0 }

    struct Payment {
        var method = "cash", tip = 0, discount = 0
        var from = "", to = "", name = "", email = "", phone = "", notes = ""
    }

    /// Paid from the car: just the method, everything else from the job.
    func finish(_ method: String) {
        let b = meter.booking
        finish(Payment(method: method, name: b?.customerName ?? "", email: b?.customerEmail ?? "", phone: b?.customerPhone ?? ""), showReceipt: false)
    }

    func finish(_ p: Payment, showReceipt: Bool) {
        guard meter.status == .stopped else { return }
        flushPoints(force: true)
        func text(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        let m = meter, b = m.booking, total = m.total + p.tip - p.discount, id = m.uuid ?? ""
        let from = text(p.from) ?? m.start?.address, to = text(p.to) ?? m.end?.address
        if showReceipt { receipt = Receipt(id: id, total: total, distance: m.distance, duration: m.duration) }
        outbox.add("trip.finish", [
            "uuid": m.uuid, "started_at": m.startedAt, "ended_at": m.endedAt, "booking_id": b?.id, "vehicle_id": boot?.user.vehicleId,
            "start_lat": m.start?.lat, "start_lng": m.start?.lng, "start_address": from,
            "end_lat": m.end?.lat, "end_lng": m.end?.lng, "end_address": to,
            "distance_m": m.distance.rounded(), "duration_s": m.duration.rounded(), "waiting_s": m.waiting.rounded(),
            "tariff_log": tariffLog, "fare_pence": m.fare, "min_fare_adj_pence": m.minFareAdj,
            "extras": m.extras.map { ["name": $0.name, "amount": $0.amount, "qty": $0.qty] as [String: Any] },
            "tip_pence": p.tip, "discount_pence": p.discount, "payment_method": p.method,
            "passenger_name": text(p.name), "passenger_email": text(p.email), "passenger_phone": text(p.phone), "notes": text(p.notes),
        ]) { [weak self] result in
            guard let self else { return }
            let shown = self.receipt?.id == id
            switch result {
            case .success(let data):
                let done = try? API.decode(data) as Finished
                if shown { self.receipt?.trip = done?.trip; self.receipt?.emailedTo = done?.emailedTo }
                else { self.say("\(done?.trip.ref ?? "Trip") saved · \(Format.money(done?.trip.totalPence ?? total))") }
            case .failure(let e):
                let problem = "Could not save the trip: \(e.localizedDescription)"
                if shown { self.receipt?.problem = problem } else { self.say(problem) }
            }
        }
        reset()
    }

    func cancelTrip() {
        outbox.add("trip.cancel", ["uuid": meter.uuid])
        reset()
    }

    private func reset() {
        meter = Meter()
        pending = []; path = []; lastRecorded = nil
        retune()
        commit()
    }

    private var tariffLog: [[String: Any]] { meter.tariffLog.map { ["id": $0.id, "name": $0.name, "code": $0.code, "at": $0.at] } }

    private func findAddresses() {
        for end in [\Meter.start, \Meter.end] {
            guard let p = meter[keyPath: end], p.address == nil else { continue }
            let trip = meter.uuid
            Task {
                guard let a: Address = try? await API.shared.get("geo.reverse", ["lat": "\(p.lat)", "lng": "\(p.lng)"]), meter.uuid == trip else { return }
                let postcode = a.postcode.flatMap { (a.sub ?? "").isEmpty || a.label.contains($0) ? nil : $0 }
                meter[keyPath: end]?.address = [a.label, postcode].compactMap { $0 }.joined(separator: ", ")
                commit()
            }
        }
    }

    // MARK: Jobs

    func loadJobs() async {
        guard signedIn else { return }
        myJobs = await jobs("mine") ?? myJobs
        openJobs = await jobs("open") ?? openJobs
        jobsVersion += 1
        if let id = nextJob?.id, !offline { nextJob = myJobs.first { $0.id == id && $0.canStartMeter } }
        onChange()
    }
    private func jobs(_ scope: String) async -> [Booking]? {
        (try? await API.shared.get("booking.list", ["scope": scope]) as Items<Booking>)?.items
    }

    /// `status` is "accept" or a booking status such as "en_route".
    func update(_ job: Booking, to status: String) {
        Task {
            do {
                if status == "accept" { _ = try await API.shared.send("booking.accept", body: API.json(["id": job.id])) }
                else { _ = try await API.shared.send("booking.status", body: API.json(["id": job.id, "status": status])) }
            } catch { say(error.localizedDescription) }
            await loadJobs()
        }
    }

    func loadRoutes() async {
        guard let r: Items<SavedRoute> = try? await API.shared.get("route.list") else { return }
        routes = r.items
        onChange()
    }

    // MARK: Job alerts

    /// A CarPlay pop-up when the app is open in the car, a sound and message on the phone, or a notification behind other apps.
    private func alert(_ job: Booking) {
        onNewJob(job)
        let text = [job.pickupTime, job.pickup.label, job.quote].compactMap { $0 }.joined(separator: " · ")
        let sounds = UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true
        if screens.contains("phone") {
            notice = "New job: \(text)"
            if sounds { AudioServicesPlayAlertSound(1007) }
            return
        }
        let note = UNMutableNotificationContent()
        note.title = "New job"
        note.body = text
        note.sound = sounds ? .default : nil
        note.categoryIdentifier = "job"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "job-\(job.id)", content: note, trigger: nil))
    }

    private func askForAlerts() {
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([UNNotificationCategory(identifier: "job", actions: [], intentIdentifiers: [], options: .allowInCarPlay)])
        center.requestAuthorization(options: [.alert, .sound, .carPlay]) { @Sendable _, _ in }
    }

    // MARK: Live Activity (Lock Screen, Dynamic Island and, on iOS 26+, the CarPlay Dashboard)

    private func updateActivity() {
        guard meter.status != .vacant else {
            guard activity != nil else { return }
            activity = nil
            Task { for a in Activity<MeterActivity>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let running = meter.status == .hired
        let content = ActivityContent(
            state: MeterActivity.ContentState(
                status: statusText, fare: Format.pounds(meter.total), distance: dist(meter.distance), tariff: meter.tariff?.name ?? "",
                clock: Format.clock(meter.duration),
                runningSince: running ? Date(timeIntervalSince1970: ((nowMs() / 1000) - meter.duration).rounded()) : nil),
            staleDate: running ? Date(timeIntervalSinceNow: 120) : nil)
        if let activity {
            Task { await activity.update(content) }
        } else {
            activity = try? Activity.request(attributes: MeterActivity(), content: content)
        }
    }
}
