// Takings by day, hour, payment method and driver.
import Charts
import SwiftUI

struct ReportsScreen: View {
    @Environment(Model.self) private var model
    @State private var filter = Filter()

    var body: some View {
        Remote(id: filter) { [filter] in
            let report: Report = try await API.shared.get("report.summary", filter.query)
            return report
        } content: { report in
            List {
                Section { FilterRows(filter: $filter, periods: [.today, .yesterday, .week, .lastWeek, .month, .year, .custom]) }.listRowBackground(Color.surface)
                tiles(report.totals)
                if report.totals.trips > 0 { charts(report) } else { Text("No completed trips in this period.").foregroundStyle(Color.muted).listRowBackground(Color.surface) }
            }
        }
        .page("Reports")
        .toolbar { ToolbarItem(placement: .primaryAction) { CSVButton(filter: filter) } }
    }

    private func tiles(_ t: Report.Totals) -> some View {
        let hours = t.duration / 3600, trips = "\(t.trips) trip\(t.trips == 1 ? "" : "s")"
        return Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                tile("Takings", Format.money(t.total), trips)
                tile("Average fare", t.trips > 0 ? Format.money(Int((Double(t.total) / Double(t.trips)).rounded())) : "–", t.tips > 0 ? "incl. \(Format.money(t.tips)) tips" : " ")
                tile("Distance on hire", model.dist(t.distance, dp: 1), t.trips > 0 ? "\(model.dist(t.distance / Double(t.trips), dp: 1)) per trip" : " ")
                tile("Time on hire", Format.duration(t.duration), hours > 0.05 ? "\(Format.money(Int((Double(t.total) / hours).rounded()))) per hour" : " ")
                tile("Meter fares", Format.money(t.fare), "Extras \(Format.money(t.extras))")
                tile("Waiting time", Format.duration(t.waiting), t.discounts > 0 ? "Discounts \(Format.money(t.discounts))" : " ")
            }
        }
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
    }

    private func tile(_ label: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(Color.muted)
            Text(value).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7)
            Text(note).font(.caption2).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.surface, in: .rect(cornerRadius: 12))
    }

    @ViewBuilder private func charts(_ r: Report) -> some View {
        let days = allDays(r)
        Group {
            if days.count > 1 { BarCard(title: "Takings by day", bars: days, height: 170) }
            BarCard(title: "Takings by hour of day", bars: r.hourly.enumerated().map { i, v in
                let hour = String(format: "%02d", i)
                return BarCard.Bar(id: i, label: hour, detail: "\(hour):00–\(hour):59", value: v)
            }, height: 130)
            Section("By payment method") {
                ForEach(r.byPayment, id: \.method) { share(Trip.method($0.method), "\($0.trips) trips", $0.total, of: r.byPayment.map(\.total).max()) }
            }
            if !r.byDriver.isEmpty {
                Section("By driver") {
                    ForEach(r.byDriver, id: \.driverId) { share($0.name, "\($0.trips) trips · \(model.dist($0.distance, dp: 0))", $0.total, of: r.byDriver.map(\.total).max()) }
                }
            }
            Section("Daily breakdown") {
                ForEach(r.daily, id: \.date) { d in
                    LabeledContent {
                        Text(Format.money(d.total)).monospacedDigit()
                    } label: {
                        Text(Format.day(d.date).map(Format.long) ?? d.date)
                        Text("\(d.trips) trip\(d.trips == 1 ? "" : "s") · \(model.dist(d.distance, dp: 1))")
                    }
                }
            }
        }
        .listRowBackground(Color.surface)
    }

    private func share(_ label: String, _ note: String, _ value: Int, of top: Int?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(label); Text(note).font(.caption).foregroundStyle(Color.muted); Spacer(); Text(Format.money(value)).bold().monospacedDigit() }
            GeometryReader { g in
                Capsule().fill(Color.surface3)
                Capsule().fill(Color.bar).frame(width: max(3, g.size.width * Double(value) / Double(max(top ?? 1, 1))))
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }

    /// Every day in the period, so days without trips show as gaps.
    private func allDays(_ r: Report) -> [BarCard.Bar] {
        let span = filter.days
        guard let first = Format.day(span.from), let last = Format.day(span.to) else { return [] }
        let known = Dictionary(r.daily.map { ($0.date, $0) }) { $1 }
        var out: [BarCard.Bar] = [], date = first
        while date <= last, out.count < 400 {
            let d = known[Format.day(date)], long = Format.long(date) // "Mon 15 Jun 2026"
            let words = long.split(separator: " ")
            out.append(.init(id: out.count, label: words.count > 2 ? "\(words[1]) \(words[2])" : long, detail: "\(long) · \(d?.trips ?? 0) trips", value: d?.total ?? 0))
            date = TariffPicker.london.date(byAdding: .day, value: 1, to: date)!
        }
        return out
    }
}

/// One series of bars; touch and hold for the exact value.
private struct BarCard: View {
    struct Bar: Identifiable { var id: Int, label: String, detail: String, value: Int }
    var title: String, bars: [Bar], height: CGFloat
    @State private var picked: String?

    /// About six labels, whatever the length of the period.
    private var ticks: [String] { stride(from: 0, to: bars.count, by: max(1, (bars.count + 5) / 6)).map { "\($0)" } }

    var body: some View {
        let bar = picked.flatMap { Int($0) }.flatMap { p in bars.first { $0.id == p } }
        let peak = bars.map(\.value).max() ?? 0
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(bar.map { "\($0.detail)  \(Format.money($0.value))" } ?? "Peak \(Format.money(peak))").font(.caption).foregroundStyle(Color.muted)
                }
                Chart(bars) { b in
                    BarMark(x: .value("When", "\(b.id)"), y: .value("Takings", Double(b.value) / 100), width: .ratio(0.7))
                        .foregroundStyle(Color.bar.opacity(bar == nil || bar?.id == b.id ? 1 : 0.4))
                        .cornerRadius(3)
                        .accessibilityLabel(b.detail).accessibilityValue(Format.money(b.value))
                }
                .chartXSelection(value: $picked)
                .chartXAxis {
                    AxisMarks(values: ticks) { mark in
                        AxisValueLabel { if let i = mark.as(String.self).flatMap({ Int($0) }), bars.indices.contains(i) { Text(bars[i].label) } }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                        AxisGridLine().foregroundStyle(Color.line)
                        AxisValueLabel { if let v = mark.as(Double.self) { Text("£\(Int(v))") } }
                    }
                }
                .frame(height: height)
            }
        }
    }
}
