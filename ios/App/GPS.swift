// CoreLocation wrapper. Full rate only while hired; low power while waiting for work.
import CoreLocation

@MainActor final class GPS: NSObject, CLLocationManagerDelegate {
    enum Mode { case off, waiting, hired }

    private let manager = CLLocationManager()
    private(set) var mode = Mode.off
    private var drive: Timer? // the simulator; real fixes are ignored while it runs
    var simulating: Bool { drive != nil }
    var onFix: (Fix) -> Void = { _ in }
    var onProblem: (String?) -> Void = { _ in }

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func set(_ new: Mode) {
        guard new != mode else { return }
        if new == .off { manager.stopUpdatingLocation(); mode = new; return }
        manager.desiredAccuracy = new == .hired ? kCLLocationAccuracyBest : kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = new == .hired ? kCLDistanceFilterNone : 10
        if mode == .off {
            manager.requestWhenInUseAuthorization()
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
        }
        mode = new
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.filter { $0.horizontalAccuracy >= 0 }.map {
            Fix(lat: $0.coordinate.latitude, lng: $0.coordinate.longitude, acc: $0.horizontalAccuracy,
                speed: $0.speed >= 0 ? $0.speed : nil, heading: $0.course >= 0 ? $0.course : nil,
                ts: ($0.timestamp.timeIntervalSince1970 * 1000).rounded(), alt: $0.verticalAccuracy > 0 ? $0.altitude : nil)
        }
        MainActor.assumeIsolated { if !simulating { fixes.forEach(onFix) } }
    }

    /// Drives along `path` ([lat, lng] pairs) at town speeds with stops, one fix a second. Port of simulate() in gps.js.
    func simulate(_ path: [[Double]], ended: @escaping () -> Void) {
        stopSimulating()
        guard path.count > 1 else { return }
        sim = Sim(path: path, ended: ended)
        drive = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
    }

    private struct Sim {
        var path: [[Double]], ended: () -> Void
        var leg = 0, along = 0.0, speed = 0.0, wait = 0
        func length(_ i: Int) -> Double { metres(path[i][0], path[i][1], path[i + 1][0], path[i + 1][1]) }
    }
    private var sim: Sim?

    private func step() {
        guard var s = sim else { return }
        guard s.leg < s.path.count - 1 else { stopSimulating(); return s.ended() }
        if s.wait > 0 {
            s.wait -= 1
            s.speed = 0
        } else {
            if Double.random(in: 0..<1) < 0.012 { s.wait = Int.random(in: 5..<30) } // lights, traffic
            let target = 28 * 0.44704 * Double.random(in: 0.6..<1.1)
            s.speed = max(0, s.speed + max(-3, min(2, target - s.speed)))
        }
        var left = s.speed
        while left > 0, s.leg < s.path.count - 1 {
            let rest = s.length(s.leg) - s.along
            if left < rest { s.along += left; left = 0 } else { left -= rest; s.along = 0; s.leg += 1 }
        }
        sim = s
        let i = min(s.leg, s.path.count - 2), a = s.path[i], b = s.path[i + 1]
        let k = s.leg > i ? 1 : min(1, s.along / max(s.length(i), 0.01))
        let dLat = b[0] - a[0], dLng = b[1] - a[1]
        let heading = atan2(dLng * cos(a[0] * .pi / 180), dLat) * 180 / .pi
        onFix(Fix(lat: a[0] + dLat * k, lng: a[1] + dLng * k, acc: Double.random(in: 5..<9), speed: s.speed,
                  heading: heading < 0 ? heading + 360 : heading, ts: nowMs(), alt: 60))
    }

    func stopSimulating() { drive?.invalidate(); drive = nil; sim = nil }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let status = m.authorizationStatus, precise = m.accuracyAuthorization == .fullAccuracy
        MainActor.assumeIsolated {
            switch status {
            case .denied, .restricted: onProblem("Location is off for Taxi Meter")
            case .notDetermined: break
            default: onProblem(precise ? nil : "Precise Location is off for Taxi Meter")
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}
