// GPS noise filter. Port of Gps.handle() in assets/js/gps.js; pure so it can be tested.
import Foundation

struct Fix: Equatable {
    var lat: Double, lng: Double, acc: Double
    var speed: Double?    // m/s, nil when unknown
    var heading: Double?
    var ts: Double        // epoch ms
    var alt: Double? = nil
}

struct Track {
    enum Event: Equatable { case none, move(Double), gap(Double, from: Fix) }

    var maxAcc = 50.0
    private(set) var anchor: Fix?   // last accepted point (for distance)
    private(set) var last: Fix?     // last raw fix
    private(set) var speed: Double? // smoothed m/s

    /// Forget the distance anchor (call when a new trip starts).
    mutating func resetAnchor() { anchor = last.flatMap { $0.acc <= maxAcc ? $0 : nil } }

    mutating func handle(_ f: Fix) -> Event {
        var v = f.speed
        if v == nil, let p = last {
            let dt = (f.ts - p.ts) / 1000
            if dt > 0.5 && dt < 10 { v = metres(p, f) / dt }
        }
        if let v { speed = v < 0.4 ? 0 : speed.map { $0 * 0.4 + v * 0.6 } ?? v }
        last = f

        guard f.acc <= maxAcc else { return .none } // too inaccurate to measure distance
        guard let a = anchor else { anchor = f; return .none }
        let d = metres(a, f), dt = (f.ts - a.ts) / 1000
        guard dt > 0 else { return .none }
        if dt > 15 { // interrupted (tunnel): report the straight-line gap separately
            anchor = f
            return .gap(d > max(25, f.acc) ? d : 0, from: a)
        }
        if d / dt > 70 { return .none } // >156 mph: a GPS jump
        if let s = f.speed, s < 0.5, d < max(15, f.acc) { return .none } // jitter while parked
        if d < max(4, min(f.acc, a.acc) * 0.5) { return .none } // wait until we've clearly moved
        anchor = f
        return .move(d)
    }
}

func metres(_ a: Fix, _ b: Fix) -> Double { metres(a.lat, a.lng, b.lat, b.lng) }

func metres(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
    let r = Double.pi / 180
    let s = pow(sin((lat2 - lat1) * r / 2), 2) + cos(lat1 * r) * cos(lat2 * r) * pow(sin((lng2 - lng1) * r / 2), 2)
    return 2 * 6_371_008.8 * asin(min(1, sqrt(s)))
}
