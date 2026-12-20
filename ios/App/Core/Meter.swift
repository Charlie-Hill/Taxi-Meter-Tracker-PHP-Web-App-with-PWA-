// Taxi meter engine. A line-for-line port of assets/js/meter.js - keep the two in step.
// Tests/vectors.json is generated from the JavaScript version and checked in CI.
import Foundation

struct Meter: Codable {
    enum Status: String, Codable { case vacant, hired, paused, stopped }

    struct Extra: Codable, Equatable { var id: Int?; var name: String; var amount: Int; var qty: Int }
    struct TariffEntry: Codable { var id: Int; var name: String; var code: String; var at: Double }
    struct Place: Codable { var lat: Double; var lng: Double; var address: String? }

    var status = Status.vacant
    var uuid: String?
    var startedAt = 0.0, endedAt: Double?, lastTick = 0.0 // epoch ms, as the API uses
    var tariff: Tariff?
    var manualTariff = false
    var credit = 0.0
    var fare = 0
    var distance = 0.0, duration = 0.0, waiting = 0.0, pendingDist = 0.0
    var gapTime = 0.0, gapDist = 0.0, gapSince = 0.0, gapResolved = false
    var extras: [Extra] = []
    var tariffLog: [TariffEntry] = []
    var booking: Booking?
    var start: Place?, end: Place?
    var seq = 0

    var active: Bool { status == .hired || status == .paused }

    mutating func hire(_ t: Tariff, booking: Booking? = nil, start: Place? = nil, now: Double = nowMs()) {
        guard !active else { return }
        self = Meter()
        status = .hired
        uuid = UUID().uuidString.lowercased()
        startedAt = now
        lastTick = now
        tariff = t
        fare = t.initialPence
        credit = Double(t.initialM)
        tariffLog = [.init(id: t.id, name: t.name, code: t.code, at: now)]
        self.booking = booking
        self.start = start
    }

    /// Prepaid credit (already charged distance) is kept when switching tariff.
    mutating func setTariff(_ t: Tariff, manual: Bool = false, now: Double = nowMs()) {
        if manual { manualTariff = true }
        guard let cur = tariff, cur.id != t.id else { return }
        tariff = t
        tariffLog.append(.init(id: t.id, name: t.name, code: t.code, at: now))
    }

    /// Distance from accepted GPS movement (metres).
    mutating func addDistance(_ m: Double) {
        guard status == .hired, m > 0 else { return }
        if gapTime > 0 && !gapResolved { gapDist += m } else { pendingDist += m }
    }

    /// GPS was interrupted and moved `m` metres meanwhile.
    mutating func addGap(_ m: Double) {
        guard status == .hired else { return }
        if gapTime > 0 { gapDist += m; gapResolved = true } else { pendingDist += m }
    }

    private mutating func advance(_ adv: Double) {
        guard let t = tariff else { return }
        credit -= adv
        var guardCount = 0
        while credit < -1e-6 && guardCount < 100_000 {
            fare += t.incPence
            credit += Double(t.incM)
            guardCount += 1
        }
    }

    mutating func tick(_ now: Double = nowMs()) {
        if lastTick == 0 { lastTick = now }
        let dt = (now - lastTick) / 1000
        guard dt > 0 else { return }
        lastTick = now
        guard status == .hired, let t = tariff else { pendingDist = 0; return }

        if dt > 8 { // suspended: wait for GPS to say how far we went before charging the gap
            duration += dt
            gapTime += dt
            gapSince = now
            return
        }
        if gapTime > 0 && !gapResolved && now - gapSince <= 20_000 {
            gapTime += dt
            duration += dt
            gapDist += pendingDist
            pendingDist = 0
            return
        }
        if gapTime > 0 {
            let timeAdv = gapTime * t.changeSpeed
            if timeAdv > gapDist { waiting += gapTime }
            distance += gapDist
            advance(max(gapDist, timeAdv))
            gapTime = 0; gapDist = 0; gapResolved = false
        }

        let d = pendingDist
        pendingDist = 0
        distance += d
        duration += dt
        let timeAdv = dt * t.changeSpeed
        if timeAdv > d { waiting += dt }
        advance(max(d, timeAdv))
    }

    mutating func pause(_ now: Double = nowMs()) {
        guard status == .hired else { return }
        tick(now)
        status = .paused
    }

    /// Resume after a pause, or after STOP was pressed by mistake.
    mutating func resume(_ now: Double = nowMs()) {
        guard status == .paused || status == .stopped else { return }
        status = .hired
        lastTick = now
        endedAt = nil
    }

    mutating func stop(end: Place? = nil, now: Double = nowMs()) {
        guard active else { return }
        if status == .hired { tick(now) }
        if gapTime > 0 { // settle any outstanding gap
            distance += gapDist
            advance(max(gapDist, gapTime * (tariff?.changeSpeed ?? 0)))
            gapTime = 0; gapDist = 0
        }
        status = .stopped
        endedAt = now
        self.end = end
    }

    mutating func addExtra(id: Int?, name: String, amount: Int, delta: Int) {
        if let i = extras.firstIndex(where: { $0.id == id && $0.name == name && $0.amount == amount }) {
            extras[i].qty += delta
            if extras[i].qty <= 0 { extras.remove(at: i) }
        } else if delta > 0 {
            extras.append(.init(id: id, name: name, amount: amount, qty: delta))
        }
    }

    var extrasTotal: Int { extras.reduce(0) { $0 + $1.amount * $1.qty } }
    var minFareAdj: Int { max(0, (tariff?.minFarePence ?? 0) - fare) }
    /// Fare shown on the meter (including extras).
    var total: Int { fare + minFareAdj + extrasTotal }
}

func nowMs() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }
