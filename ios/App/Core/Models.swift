// The parts of the JSON API (api/handlers/*.php) this app uses, plus formatting.
import Foundation

struct Booking: Codable, Identifiable, Equatable {
    struct Place: Codable, Equatable { var label: String?, lat: Double?, lng: Double? }
    var id: Int
    var status: String
    var pickup: Place, dropoff: Place
    var pickupAt: String?
    var passengers: Int, luggage: Int
    var notes: String?
    var quotePence: Int?, quoteHighPence: Int?
    var distanceM: Int?, durationS: Int?
    var driverId: Int?
    var customerName: String?, customerPhone: String?, customerEmail: String?

    var pickupDate: Date? { pickupAt.flatMap { try? Date($0, strategy: .iso8601) } }
    var pickupTime: String { pickupDate.map(Format.time) ?? "" }
    var statusLabel: String {
        ["pending": "Waiting", "accepted": "Accepted", "en_route": "On the way", "arrived": "Arrived", "on_trip": "On meter"][status] ?? status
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
    struct User: Decodable { var id: Int, name: String, vehicleId: Int? }
    struct Config: Decodable { var companyName: String?, distanceUnit: String? }
    struct Extra: Decodable, Identifiable { var id: Int, name: String, amount: Int }
    struct Settings: Decodable {
        var tariffMode: String?, allowTariffOverride: String?
        var bankHolidayRegion: String?, extraHolidays: String?, gpsMaxAccuracy: String?
    }
    var user: User, config: Config, settings: Settings
    var tariffs: [Tariff], extras: [Extra]

    var picker: TariffPicker {
        TariffPicker(region: settings.bankHolidayRegion ?? "england-and-wales",
                     extraHolidays: Set((settings.extraHolidays ?? "").split { " ,\n\r\t".contains($0) }.map(String.init)))
    }
}

struct Ping: Decodable { var openJobs: Int, newestOpenId: Int?, myJobs: Int, mySig: String }
struct Login: Decodable { var token: String }
struct Items<T: Decodable>: Decodable { var items: [T] }
struct Address: Decodable { var label: String, sub: String?, postcode: String? }
struct RoadRoute: Decodable { var distanceM: Double }
struct Finished: Decodable { struct Trip: Decodable { var ref: String, totalPence: Int }; var trip: Trip }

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
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London")
        f.dateFormat = "HH:mm"
        return f
    }()
    static func time(_ d: Date) -> String { timeFormatter.string(from: d) }
}
