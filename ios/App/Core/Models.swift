// The parts of the JSON API (api/handlers/*.php) this app uses, plus formatting.
import Foundation

/// A labelled point, as used by bookings, saved routes and address search.
struct Spot: Codable, Equatable {
    var label: String?, lat: Double?, lng: Double?
    var point: [Double]? { if let lat, let lng { [lat, lng] } else { nil } }
    /// "12 High Street, Leeds" -> "12 High Street"
    var short: String { label?.split(separator: ",").first.map(String.init) ?? "" }
    var json: [String: Any] { ["label": label ?? "", "lat": lat as Any? ?? NSNull(), "lng": lng as Any? ?? NSNull()] }
}

struct Booking: Codable, Identifiable, Equatable {
    var id: Int
    var status: String
    var source: String?
    var pickup: Spot, dropoff: Spot
    var pickupAt: String?
    var passengers: Int, luggage: Int
    var notes: String?
    var quotePence: Int?, quoteHighPence: Int?
    var distanceM: Int?, durationS: Int?
    var driverId: Int?, driverName: String?
    var customerName: String?, customerPhone: String?, customerEmail: String?

    var pickupDate: Date? { Format.date(pickupAt) }
    var pickupTime: String { pickupDate.map(Format.time) ?? "" }
    var statusLabel: String {
        ["pending": "Waiting", "accepted": "Accepted", "en_route": "On the way", "arrived": "Arrived", "on_trip": "On meter",
         "completed": "Completed", "cancelled": "Cancelled", "no_show": "No-show", "rejected": "Rejected"][status] ?? status
    }
    var quote: String? {
        guard let low = quotePence else { return nil }
        guard let high = quoteHighPence, high != low else { return Format.money(low) }
        return "\(Format.money(low))–\(Format.money(high))"
    }
    /// The next step the driver can take, in order: Accept → On my way → Arrived → Start meter.
    var nextStep: (label: String, status: String)? {
        switch status {
        case "pending": return ("Accept", "accept")
        case "accepted": return ("On my way", "en_route")
        case "en_route": return ("Arrived", "arrived")
        default: return nil
        }
    }
    var canStartMeter: Bool { ["accepted", "en_route", "arrived"].contains(status) }
}

struct Bootstrap: Decodable {
    struct Config: Decodable { var companyName: String?, distanceUnit: String?, version: String?, appUrl: String?, defaultCenter: [Double]? }
    struct Settings: Decodable {
        var tariffMode: String?, allowTariffOverride: String?
        var bankHolidayRegion: String?, extraHolidays: String?, gpsMaxAccuracy: String?
    }
    var user: User, config: Config, settings: Settings
    var tariffs: [Tariff], extras: [Extra], vehicles: [Vehicle]

    var picker: TariffPicker {
        TariffPicker(region: settings.bankHolidayRegion ?? "england-and-wales",
                     extraHolidays: Set((settings.extraHolidays ?? "").split { " ,\n\r\t".contains($0) }.map(String.init)))
    }
}

struct Ping: Decodable { var openJobs: Int, newestOpenId: Int?, myJobs: Int, mySig: String }
struct Login: Decodable { var token: String }
struct Items<T: Decodable>: Decodable { var items: [T] }
struct Address: Decodable { var label: String, sub: String?, postcode: String? }
struct RoadRoute: Decodable { var distanceM: Double, durationS: Double, polyline: String }
struct Finished: Decodable { var trip: Trip, emailedTo: String? }
struct TripReply: Decodable { var trip: Trip }

struct User: Decodable, Identifiable {
    var id = 0, name = "", email = ""
    var phone: String?, badgeNo: String?
    var role = "driver"
    var vehicleId: Int?
    var active = true
    var liveStatus: String?
}
struct Vehicle: Decodable, Identifiable {
    var id = 0, reg = ""
    var make: String?, model: String?, colour: String?, plateNo: String?
    var seats = 4, wheelchair = false, active = true
    var summary: String { [colour, make, model].compactMap { $0 }.joined(separator: " ") }
}
struct Extra: Decodable, Identifiable { var id = 0, name = "", amount = 50; var active: Bool?, sort: Int? }

struct Trip: Decodable, Identifiable {
    struct Line: Decodable { var name: String, amount: Int, qty: Int }
    struct Used: Decodable { var name: String? }
    var id: Int, ref: String, status: String
    var driverName: String?, vehicleReg: String?
    var startedAt: String?, endedAt: String?
    var start: [Double]?, end: [Double]?
    var startAddress: String?, endAddress: String?
    var distanceM: Double, durationS: Double, waitingS: Double
    var tariffLog: [Used]
    var farePence: Int, extras: [Line], minFareAdjPence: Int, tipPence: Int, discountPence: Int, totalPence: Int
    var paymentMethod: String?
    var passengerName: String?, passengerEmail: String?, passengerPhone: String?, notes: String?
    var receiptUrl: String?, receiptEmailedAt: String?
    var polyline: String?

    var started: Date { Format.date(startedAt) ?? .distantPast }
    var ended: Date? { Format.date(endedAt) }
    static let methods = ["cash", "card", "account", "app", "other", "unpaid"]
    static func method(_ m: String?) -> String { m == "app" ? "In-app" : (m ?? "").capitalized }
}
struct TripList: Decodable { var items: [Trip], count: Int, totalPence: Int, distanceM: Double }

struct SavedRoute: Decodable, Identifiable, Equatable {
    var id: Int, name: String, source: String
    var from: Spot, to: Spot, waypoints: [Spot]
    var polyline: String?, distanceM: Double?, durationS: Double?
    var shared: Bool
}
struct SavedReply: Decodable { var route: SavedRoute }

struct Found: Decodable { var label: String, sub: String?, type: String?, lat: Double, lng: Double
    /// Same wording as the web app's search box.
    var spot: Spot {
        let parts = (sub ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let extra = type == "postcode" ? parts.last : parts.first
        return Spot(label: [label, extra].compactMap { $0 }.joined(separator: ", "), lat: lat, lng: lng)
    }
}
struct SearchReply: Decodable { var results: [Found] }

struct Quote: Decodable {
    struct Used: Decodable { var name: String }
    var distanceM: Double, durationS: Double, fareLow: Int, fareHigh: Int, tariff: Used
}

struct Report: Decodable {
    struct Totals: Decodable { var trips: Int, total: Int, fare: Int, extras: Int, tips: Int, discounts: Int, distance: Double, duration: Double, waiting: Double }
    struct Pay: Decodable { var method: String, trips: Int, total: Int }
    struct Day: Decodable { var date: String, trips: Int, total: Int, distance: Double }
    struct Driver: Decodable { var driverId: Int, name: String, trips: Int, total: Int, distance: Double }
    var totals: Totals, byPayment: [Pay], daily: [Day], hourly: [Int], byDriver: [Driver]
}

struct Live: Decodable {
    struct Driver: Decodable, Identifiable { var id: Int, name: String, reg: String?, status: String, lat: Double?, lng: Double?, updatedAt: String? }
    var drivers: [Driver], bookings: [Booking]
}

/// Encoded polyline (precision 5) to [lat, lng] pairs. Port of decodePolyline() in assets/js/util.js.
func decodePolyline(_ text: String) -> [[Double]] {
    let bytes = Array(text.utf8)
    var points: [[Double]] = [], i = 0, lat = 0, lng = 0
    func next() -> Int {
        var shift = 0, result = 0, b = 0
        repeat { b = Int(bytes[i]) - 63; i += 1; result |= (b & 0x1f) << shift; shift += 5 } while b >= 0x20 && i < bytes.count && shift < 60
        return result & 1 == 1 ? ~(result >> 1) : result >> 1
    }
    while i < bytes.count {
        lat += next()
        guard i < bytes.count else { break }
        lng += next()
        points.append([Double(lat) / 1e5, Double(lng) / 1e5])
    }
    return points
}

enum Format {
    static func money(_ pence: Int) -> String { (pence < 0 ? "-" : "") + "£" + pounds(abs(pence)) }
    static func pounds(_ pence: Int) -> String { String(format: "%d.%02d", pence / 100, pence % 100) }
    static func dist(_ m: Double, km: Bool, dp: Int = 2) -> String {
        String(format: "%.\(dp)f ", m / (km ? 1000 : 1609.344)) + (km ? "km" : "mi")
    }
    static func clock(_ s: Double) -> String {
        let s = max(0, Int(s)), h = s / 3600
        return h > 0 ? String(format: "%d:%02d:%02d", h, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded()), h = s / 3600, m = Int((Double(s % 3600) / 60).rounded())
        return h > 0 ? "\(h) h \(m) min" : "\(max(m, s > 0 ? 1 : 0)) min"
    }
    /// "£1,250.5" -> 125050. Anything unreadable is 0.
    static func pence(_ text: String) -> Int {
        let clean = text.filter { !"£, ".contains($0) }
        guard let v = Double(clean), v.isFinite, abs(v) < 1e7 else { return 0 }
        return Int((v * 100).rounded())
    }
    static func compass(_ degrees: Double) -> String {
        ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int((degrees / 45).rounded()) & 7]
    }

    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London")
        f.dateFormat = pattern
        return f
    }
    private static let timeFormat = formatter("HH:mm"), dayFormat = formatter("yyyy-MM-dd"), longFormat = formatter("EEE d MMM yyyy")
    static func time(_ d: Date) -> String { timeFormat.string(from: d) }
    static func day(_ d: Date) -> String { dayFormat.string(from: d) }          // "2026-06-15", as the API expects
    static func day(_ s: String) -> Date? { dayFormat.date(from: s) }
    static func long(_ d: Date) -> String { longFormat.string(from: d) }
    static func relative(_ d: Date) -> String {
        let k = day(d)
        return k == day(Date()) ? "Today" : k == day(Date(timeIntervalSinceNow: -86_400)) ? "Yesterday" : long(d)
    }
    static func date(_ iso: String?) -> Date? { iso.flatMap { try? Date($0, strategy: .iso8601) } }
}
