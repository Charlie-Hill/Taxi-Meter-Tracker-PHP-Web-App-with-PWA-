// UK tariff selection. Mirrors assets/js/tariff.js and api/lib/tariff.php.
import Foundation

struct Tariff: Codable, Equatable, Identifiable {
    struct Rule: Codable, Equatable {
        var days: [Int]?, date: String?, holiday: Bool?, from: String?, to: String?
    }
    var id: Int
    var name: String
    var code: String
    var initialPence: Int, initialM: Int
    var incPence: Int, incM: Int, incS: Int
    var minFarePence: Int
    var rules: [Rule]
    var priority: Int
    var isDefault: Bool
    var active: Bool?, sort: Int? // only sent to the tariff editor

    /// Below this speed (m/s) the meter charges for time rather than distance.
    var changeSpeed: Double { incS > 0 ? Double(incM) / Double(incS) : 0 }

    /// Steady-travel estimate in pence. Same model as estimateFare() in tariff.js and the server.
    func estimate(metres: Double, seconds: Double) -> Int {
        let step = Double(max(1, incM))
        let over = metres + (incS > 0 ? step / Double(incS) : 0) * seconds * 0.15 - Double(initialM)
        return max(initialPence + (over > 0 ? Int((over / step).rounded(.up)) * incPence : 0), minFarePence)
    }

    func summary(km: Bool) -> String {
        func p(_ v: Int) -> String { v < 100 ? "\(v)p" : Format.money(v) }
        let d = { (m: Int) in Format.dist(Double(m), km: km) }
        return "\(p(initialPence)) first \(d(initialM)), then \(p(incPence)) per \(d(incM))" + (incS > 0 ? " or \(incS)s waiting" : "")
    }
}

struct TariffPicker {
    var region = "england-and-wales"
    var extraHolidays: Set<String> = []

    func pick(_ tariffs: [Tariff], at date: Date = Date()) -> Tariff? {
        let ranked = tariffs.enumerated().sorted { ($1.element.priority, $0.offset) < ($0.element.priority, $1.offset) }
        return ranked.map(\.element).first { $0.rules.contains { matches($0, date) } }
            ?? tariffs.first(where: \.isDefault) ?? tariffs.first
    }

    func matches(_ rule: Tariff.Rule, _ date: Date) -> Bool {
        let cal = Self.london
        let c = cal.dateComponents([.hour, .minute], from: date)
        let t = c.hour! * 60 + c.minute!
        let from = Self.minutes(rule.from ?? "00:00"), to = Self.minutes(rule.to ?? "24:00")
        if from < to { return t >= from && t < to && dayMatches(rule, date) }
        if from == to { return dayMatches(rule, date) }
        // Wraps past midnight: belongs to the day it starts on.
        if t >= from && dayMatches(rule, date) { return true }
        return t < to && dayMatches(rule, cal.date(byAdding: .day, value: -1, to: date)!)
    }

    private func dayMatches(_ rule: Tariff.Rule, _ date: Date) -> Bool {
        let c = Self.london.dateComponents([.year, .month, .day, .weekday], from: date)
        let md = String(format: "%02d-%02d", c.month!, c.day!)
        if rule.holiday == true {
            let ymd = "\(c.year!)-\(md)"
            return Self.bankHolidays(c.year!, region).contains(ymd) || extraHolidays.contains(ymd)
        }
        if let d = rule.date { return d == md }
        return rule.days?.contains(c.weekday! - 1) ?? false
    }

    static func minutes(_ s: String) -> Int {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? min(1440, p[0] * 60 + p[1]) : 0
    }

    static let london: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()

    /// Bank holidays for a year as "YYYY-MM-DD".
    static func bankHolidays(_ y: Int, _ region: String) -> Set<String> {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let scotland = region == "scotland", ni = region == "northern-ireland"
        var set = Set<String>()
        func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
        func plus(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d)! }
        func dow(_ d: Date) -> Int { cal.component(.weekday, from: d) - 1 }
        func key(_ d: Date) -> String {
            let c = cal.dateComponents([.year, .month, .day], from: d)
            return String(format: "%d-%02d-%02d", c.year!, c.month!, c.day!)
        }
        func substituted(_ m: Int, _ d: Int) { // moves to the next free weekday
            var t = day(m, d)
            while [0, 6].contains(dow(t)) || set.contains(key(t)) { t = plus(t, 1) }
            set.insert(key(t))
        }
        func firstMonday(_ m: Int) -> Date { let f = day(m, 1); return plus(f, (1 - dow(f) + 7) % 7) }
        func lastMonday(_ m: Int) -> Date { let l = plus(day(m + 1, 1), -1); return plus(l, -((dow(l) + 6) % 7)) }

        let (em, ed) = easter(y)
        substituted(1, 1)
        if scotland { substituted(1, 2) }
        if ni { substituted(3, 17) }
        set.insert(key(plus(day(em, ed), -2)))
        if !scotland { set.insert(key(plus(day(em, ed), 1))) }
        set.insert(key(firstMonday(5)))
        set.insert(key(lastMonday(5)))
        if ni { substituted(7, 12) }
        set.insert(key(scotland ? firstMonday(8) : lastMonday(8)))
        if scotland { substituted(11, 30) }
        substituted(12, 25)
        substituted(12, 26)
        return set
    }

    private static func easter(_ y: Int) -> (month: Int, day: Int) {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3, h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) / 451
        return ((h + l - 7 * m + 114) / 31, (h + l - 7 * m + 114) % 31 + 1)
    }
}
