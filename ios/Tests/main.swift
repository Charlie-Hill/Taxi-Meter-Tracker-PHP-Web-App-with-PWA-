// Checks the Swift meter against the JavaScript one (see vectors.mjs):
//   swiftc App/Core/*.swift Tests/main.swift -o check && ./check vectors.json
import Foundation

struct Vectors: Decodable {
    struct Op: Decodable { var op: String, v: Double, now: Double }
    struct Run: Decodable { var tariff: Int, end: Double, ops: [Op], out: [[Double]] }
    struct Picks: Decodable { var region: String, picks: String, holidays: [[String]] }
    struct RawFix: Decodable { var lat: Double, lng: Double, acc: Double, speed: Double?, ts: Double }
    struct Event: Decodable { var kind: String, d: Double, speed: Double? }
    struct Drive: Decodable { var fixes: [RawFix], out: [Event] }
    var tariffs: [Tariff], meters: [Run], from: Double, step: Double, extra: [String], picks: [Picks], tracks: [Drive]
}

let decoder = JSONDecoder()
decoder.keyDecodingStrategy = .convertFromSnakeCase
let v = try decoder.decode(Vectors.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var checks = 0, failures = 0
func expect(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; if failures <= 20 { print("FAIL", what()) } }
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-6 * max(1, abs(b)) }

for (n, run) in v.meters.enumerated() {
    var m = Meter()
    m.hire(v.tariffs[run.tariff], now: 1_750_000_000_000)
    func compare(_ i: Int) {
        let got = [Double(m.fare), m.distance, m.duration, m.waiting, Double(m.total)]
        expect(zip(got, run.out[i]).allSatisfy(near), "meter \(n) step \(i): \(got) != \(run.out[i])")
    }
    for (i, o) in run.ops.enumerated() {
        switch o.op {
        case "move": m.addDistance(o.v); m.tick(o.now)
        case "gap": m.addGap(o.v)
        case "tariff": m.setTariff(v.tariffs[Int(o.v)], manual: true, now: o.now)
        case "pause": m.pause(o.now)
        case "resume": m.resume(o.now)
        default: m.tick(o.now)
        }
        compare(i)
        if i == 450 { m = try JSONDecoder().decode(Meter.self, from: JSONEncoder().encode(m)) } // survives an app restart
    }
    m.stop(now: run.end)
    compare(run.ops.count)
}

for p in v.picks {
    let picker = TariffPicker(region: p.region, extraHolidays: Set(v.extra))
    for (i, want) in p.picks.enumerated() {
        let at = Date(timeIntervalSince1970: (v.from + Double(i) * v.step) / 1000)
        expect(picker.pick(v.tariffs, at: at).map { "\($0.id)" } == "\(want)", "\(p.region) tariff at \(at), expected \(want)")
    }
    for (i, want) in p.holidays.enumerated() {
        expect(TariffPicker.bankHolidays(2020 + i, p.region).sorted() == want, "\(p.region) holidays \(2020 + i)")
    }
}

for (n, t) in v.tracks.enumerated() {
    var track = Track()
    for (i, (f, want)) in zip(t.fixes, t.out).enumerated() {
        var got = ("none", 0.0)
        switch track.handle(Fix(lat: f.lat, lng: f.lng, acc: f.acc, speed: f.speed, heading: nil, ts: f.ts)) {
        case .none: break
        case .move(let d): got = ("move", d)
        case .gap(let d, _): got = ("gap", d)
        }
        expect(got.0 == want.kind && near(got.1, want.d) && near(track.speed ?? 0, want.speed ?? 0), "track \(n) fix \(i): \(got) != \(want)")
    }
}

print("\(checks - failures)/\(checks) checks match the web app")
exit(failures == 0 && checks > 100_000 ? 0 : 1)
