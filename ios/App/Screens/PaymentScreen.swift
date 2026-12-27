// Taking payment, and the receipt afterwards.
import QuickLook
import SwiftUI

/// Payment, then the receipt, in one sheet.
struct CheckoutSheet: View {
    @Environment(Model.self) private var model
    var body: some View { if model.receipt != nil { ReceiptSheet() } else { PaymentSheet() } }
}

private struct PaymentSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pay = Model.Payment()
    @State private var tip = Tip.none
    @State private var otherTip = ""
    @State private var received = ""
    @State private var discount = ""
    @State private var showMore = false
    @State private var confirmCancel = false

    private enum Tip: String, CaseIterable { case none = "None", one = "£1", two = "£2", five = "£5", round = "Round up", other = "Other" }

    private var tipPence: Int {
        let t = model.meter.total
        switch tip {
        case .none: return 0
        case .one: return 100
        case .two: return 200
        case .five: return 500
        case .round: return t % 100 == 0 ? 100 : 100 - t % 100
        case .other: return max(0, Format.pence(otherTip))
        }
    }
    private var off: Int { min(model.meter.total, max(0, Format.pence(discount))) }
    private var total: Int { model.meter.total + tipPence - off }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    summary
                    payment
                    details
                    Section {
                        Button("Resume meter") { model.pauseOrResume(); dismiss() }
                        Button("Cancel trip", role: .destructive) { confirmCancel = true }
                    }
                }
                .listRowBackground(Color.surface)
            }
            .page("Take payment")
            .safeAreaInset(edge: .bottom) {
                BigButton("Complete \(Format.money(total))", .taxi, ink: .onTaxi, action: complete).padding(16).background(Color.bg)
            }
            .confirmationDialog("Cancel this trip? It will be recorded as cancelled with no charge.", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Cancel trip", role: .destructive) { model.cancelTrip(); dismiss() }
            }
        }
        .modifier(Toasts())
        .onAppear(perform: prefill)
        .onChange(of: model.meter.start?.address) { _, a in if pay.from.isEmpty { pay.from = a ?? "" } } // looked up after stopping
        .onChange(of: model.meter.end?.address) { _, a in if pay.to.isEmpty { pay.to = a ?? "" } }
    }

    private var summary: some View {
        let m = model.meter
        var names: [String] = []
        for t in m.tariffLog where !names.contains(t.name) { names.append(t.name) }
        return Section {
            LabeledContent("Meter fare (\(names.joined(separator: ", ")))", value: Format.money(m.fare))
            if m.minFareAdj > 0 { LabeledContent("Minimum fare adjustment", value: Format.money(m.minFareAdj)) }
            ForEach(m.extras, id: \.name) { LabeledContent($0.qty > 1 ? "\($0.name) × \($0.qty)" : $0.name, value: Format.money($0.amount * $0.qty)) }
            if tipPence > 0 { LabeledContent("Tip", value: Format.money(tipPence)) }
            if off > 0 { LabeledContent("Discount", value: Format.money(-off)) }
            LabeledContent("Total", value: Format.money(total)).font(.title2.bold())
        } footer: {
            Text("\(model.dist(m.distance)) · \(Format.clock(m.duration)) · waiting \(Format.clock(m.waiting))")
        }
    }

    private var payment: some View {
        Section("Payment") {
            Picker("Method", selection: $pay.method) {
                ForEach(["cash", "card", "account", "other"], id: \.self) { Text($0.capitalized) }
            }
            .pickerStyle(.segmented)
            if pay.method == "cash" {
                Entry("Cash received (£)", $received, .money, hint: "0.00")
                let cash = Format.pence(received)
                if cash > 0 {
                    LabeledContent(cash >= total ? "Change" : "Short by", value: Format.money(abs(cash - total)))
                        .bold().foregroundStyle(cash >= total ? Color.ok : .bad)
                }
            }
            Picker("Tip", selection: $tip) { ForEach(Tip.allCases, id: \.self) { Text($0.rawValue) } }
            if tip == .other { Entry("Tip amount (£)", $otherTip, .money, hint: "0.00") }
        }
    }

    private var details: some View {
        Section {
            DisclosureGroup("Discount, passenger and addresses", isExpanded: $showMore) {
                Entry("Discount (£)", $discount, .money, hint: "0.00")
                Entry("From", $pay.from)
                Entry("To", $pay.to)
                Entry("Name", $pay.name, .name)
                Entry("Email", $pay.email, .email, hint: "Sends the receipt")
                Entry("Phone", $pay.phone, .phone)
                Entry("Notes", $pay.notes)
            }
        }
    }

    private func prefill() {
        let m = model.meter, b = m.booking
        pay.from = m.start?.address ?? ""
        pay.to = m.end?.address ?? ""
        pay.name = b?.customerName ?? ""
        pay.email = b?.customerEmail ?? ""
        pay.phone = b?.customerPhone ?? ""
        showMore = b != nil
    }

    private func complete() {
        let email = pay.email.trimmingCharacters(in: .whitespaces)
        guard email.isEmpty || email.wholeMatch(of: #/[^@\s]+@[^@\s]+\.[^@\s]+/#) != nil else { return model.say("That email address looks wrong.") }
        pay.tip = tipPence
        pay.discount = off
        model.finish(pay, showReceipt: true)
    }
}

/// Shown after a trip. The receipt buttons appear once the server has the trip.
private struct ReceiptSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let r = model.receipt {
                    Section {
                        VStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(Color.ok)
                            Text(Format.money(r.trip?.totalPence ?? r.total)).font(.system(size: 44, weight: .bold)).monospacedDigit()
                            Text([r.trip.map { "Receipt \($0.ref)" }, model.dist(r.distance), Format.clock(r.duration)].compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(Color.muted)
                            if let to = r.emailedTo { Text("The receipt is being emailed to \(to)").font(.footnote) }
                            if let problem = r.problem { Text(problem).font(.footnote.bold()).foregroundStyle(Color.bad) }
                        }
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                    if let trip = r.trip {
                        ReceiptButtons(trip: trip)
                    } else if r.problem == nil {
                        Section {
                            Label(model.offline ? "Saved on this phone. The receipt will be ready when you're back online." : "Saving…", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .listRowBackground(Color.surface)
                    }
                }
            }
            .page("Trip complete")
            .safeAreaInset(edge: .bottom) { BigButton("New hire", .taxi, ink: .onTaxi) { dismiss() }.padding(16).background(Color.bg) }
        }
        .modifier(Toasts())
    }
}

/// Used after a trip and on the trip page.
struct ReceiptButtons: View {
    @Environment(Model.self) private var model
    @Environment(\.openURL) private var openURL
    var trip: Trip
    @State private var share: SharedFile?
    @State private var preview: URL?
    @State private var emailing = false
    @State private var email = ""
    @State private var naming = false
    @State private var routeName = ""

    private var company: String { model.boot?.config.companyName ?? "Taxi" }

    var body: some View {
        // One row holds every button, so the sheets and alerts below are attached once.
        Section("Receipt") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) { buttons }
                .buttonStyle(.bordered).font(.subheadline.bold())
                .sheet(item: $share) { ShareSheet(url: $0.url) }
                .quickLookPreview($preview)
                .alert("Email receipt", isPresented: $emailing) {
                    TextField("Passenger email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    Button("Cancel", role: .cancel) {}
                    Button("Send") { Task { await send() } }
                }
                .alert("Save route", isPresented: $naming) {
                    TextField("Route name", text: $routeName)
                    Button("Cancel", role: .cancel) {}
                    Button("Save") { Task { await saveRoute() } }
                }
        }
        .listRowBackground(Color.surface)
    }

    @ViewBuilder private var buttons: some View {
        TaskButton("Share PDF", "square.and.arrow.up") { share = SharedFile(url: try await pdf()) }
        TaskButton("Open PDF", "doc.text") { preview = try await pdf() }
        Button { email = trip.passengerEmail ?? ""; emailing = true } label: { Label("Email", systemImage: "envelope") }
        if let link = trip.receiptUrl {
            Button { text(link) } label: { Label("Text link", systemImage: "message") }
            Button { UIPasteboard.general.string = link; model.say("Receipt link copied") } label: { Label("Copy link", systemImage: "link") }
        }
        Button {
            routeName = [trip.startAddress, trip.endAddress].compactMap { $0?.split(separator: ",").first.map(String.init) }.joined(separator: " → ")
            naming = true
        } label: { Label("Save route", systemImage: "star") }
    }

    private func pdf() async throws -> URL {
        try await API.shared.download("trip.pdf", ["id": "\(trip.id)"], as: "receipt-\(trip.ref).pdf")
    }

    private func send() async {
        do {
            try await API.shared.post("trip.email", ["id": trip.id, "email": email])
            model.say("Receipt sent to \(email)")
        } catch let e as APIError where e.code == "mail_not_configured" || e.code == "mail_failed" {
            // Fall back to the phone's own mail app with a link to the PDF.
            let body = "Hello,\n\nHere is your receipt \(trip.ref) for \(Format.money(trip.totalPence)):\n\(trip.receiptUrl ?? "")\n\nThank you,\n\(company)"
            open("mailto:\(escape(email))?subject=\(escape("Your receipt \(trip.ref)"))&body=\(escape(body))")
        } catch { model.say(error.localizedDescription) }
    }

    private func text(_ link: String) {
        let phone = (trip.passengerPhone ?? "").filter { "+0123456789".contains($0) }
        open("sms:\(phone)&body=" + escape("Your \(company) receipt \(trip.ref) (\(Format.money(trip.totalPence))): \(link)"))
    }

    private func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
    private func open(_ link: String) { if let url = URL(string: link) { openURL(url) } }

    private func saveRoute() async {
        do {
            try await API.shared.post("route.fromTrip", ["trip_id": trip.id, "name": routeName])
            await model.loadRoutes()
            model.say("Route saved")
        } catch { model.say(error.localizedDescription) }
    }
}
