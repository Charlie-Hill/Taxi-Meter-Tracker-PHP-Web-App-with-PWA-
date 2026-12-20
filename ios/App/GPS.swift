// CoreLocation wrapper. Full rate only while hired; low power while waiting for work.
import CoreLocation

@MainActor final class GPS: NSObject, CLLocationManagerDelegate {
    enum Mode { case off, waiting, hired }

    private let manager = CLLocationManager()
    private(set) var mode = Mode.off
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
                ts: ($0.timestamp.timeIntervalSince1970 * 1000).rounded())
        }
        MainActor.assumeIsolated { fixes.forEach(onFix) }
    }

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
