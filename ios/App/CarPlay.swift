// The CarPlay app: Meter, Jobs and Routes tabs built from Apple's "driving task" templates.
// CarPlay draws these itself, so the palette shows up in the icons and the Live Activity rather than the layout.
import CarPlay

@MainActor final class CarPlayScene: UIResponder, CPTemplateApplicationSceneDelegate {
    private let model = Model.shared
    private var ui: CPInterfaceController?
    private weak var scene: CPTemplateApplicationScene?
    private let meterTab = CPInformationTemplate(title: "Taxi Meter", layout: .twoColumn, items: [], actions: [])
    private let jobsTab = CPListTemplate(title: "Jobs", sections: [])
    private let routesTab = CPListTemplate(title: "Routes", sections: [])
    private lazy var tabs = CPTabBarTemplate(templates: [meterTab, jobsTab, routesTab])
    private var choicesPage: CPListTemplate? // extras and tariffs
    private var jobPage: (job: Booking, template: CPInformationTemplate)?
    private var drawn = "", drawnAt = Date.distantPast
    private var drawnJobs: [Booking]?
    private var drawnRoutes: [SavedRoute]?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect ui: CPInterfaceController) {
        self.ui = ui
        self.scene = scene
        meterTab.tabTitle = "Meter"
        meterTab.tabImage = UIImage(systemName: "gauge.with.needle")
        jobsTab.tabTitle = "Jobs"
        jobsTab.tabImage = UIImage(systemName: "bell")
        jobsTab.emptyViewTitleVariants = ["No jobs right now"]
        jobsTab.emptyViewSubtitleVariants = ["New web bookings appear here."]
        routesTab.tabTitle = "Routes"
        routesTab.tabImage = UIImage(systemName: "star")
        routesTab.emptyViewTitleVariants = ["No saved routes"]
        routesTab.emptyViewSubtitleVariants = ["Save routes on your phone to open them here."]
        model.onChange = { [weak self] in self?.draw() }
        model.onNotice = { [weak self] in self?.alert($0) }
        model.onNewJob = { [weak self] in self?.offer($0) }
        draw(force: true)
        ui.setRootTemplate(tabs, animated: false, completion: nil)
        model.screen("car", visible: true)
        if model.signedIn { Task { await model.loadRoutes() } }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController ui: CPInterfaceController) {
        self.ui = nil
        choicesPage = nil
        jobPage = nil
        drawnJobs = nil
        drawnRoutes = nil
        model.onChange = {}
        model.onNotice = { _ in }
        model.onNewJob = { _ in }
        model.screen("car", visible: false)
    }

    /// State changes are drawn at once; a running fare at most every 10 seconds, as Apple requires for this app type.
    private func draw(force: Bool = false) {
        let m = model.meter
        let state = "\(model.signedIn)\(model.duty)\(m.status)\(m.extrasTotal)\(model.tariff?.id ?? 0)\(m.uuid ?? "")"
        if force || state != drawn || Date().timeIntervalSince(drawnAt) >= 10 {
            drawn = state
            drawnAt = Date()
            drawMeter()
        }
        drawJobs()
        drawRoutes()
    }

    // MARK: Meter

    private func drawMeter() {
        let m = model.meter
        guard model.signedIn else {
            meterTab.title = "Taxi Meter"
            meterTab.items = [CPInformationItem(title: "Not signed in", detail: nil)]
            meterTab.actions = []
            return
        }
        meterTab.title = model.statusText
        var items = [
            CPInformationItem(title: "Fare", detail: Format.money(model.fare)),
            CPInformationItem(title: "Tariff", detail: model.tariff?.name ?? "None"),
        ]
        if m.status != .vacant {
            items += [
                CPInformationItem(title: "Distance", detail: model.dist(m.distance)),
                CPInformationItem(title: "Time", detail: "\(Format.clock(m.duration)) (waiting \(Format.clock(m.waiting)))"),
            ]
            if m.extrasTotal > 0 { items.append(CPInformationItem(title: "Extras included", detail: Format.money(m.extrasTotal))) }
        }
        meterTab.items = items

        switch m.status {
        case .vacant:
            meterTab.actions = [
                button("Hire", .confirm) { $0.model.hire() },
                button(model.duty ? "Go off duty" : "Go on duty") { $0.model.setDuty(!$0.model.duty) },
            ]
            if model.canChooseTariff { meterTab.actions.append(button("Tariff") { $0.showChoices("Tariff") }) }
        case .hired, .paused:
            meterTab.actions = [
                button("Stop", .cancel) { $0.model.stop() },
                button(m.status == .hired ? "Pause" : "Resume") { $0.model.pauseOrResume() },
                button(model.canChooseTariff ? "Extras, tariff" : "Extras") { $0.showChoices("Extras") },
            ]
        case .stopped:
            meterTab.actions = [
                button("Paid cash", .confirm) { $0.model.finish("cash") },
                button("Paid card", .confirm) { $0.model.finish("card") },
                button("Resume") { $0.model.pauseOrResume() },
            ]
        }
    }

    private func button(_ title: String, _ style: CPTextButtonStyle = .normal, _ action: @escaping (CarPlayScene) -> Void) -> CPTextButton {
        CPTextButton(title: title, textStyle: style) { [weak self] _ in if let self { action(self) } }
    }

    private func showChoices(_ title: String) {
        let page = CPListTemplate(title: title, sections: choices())
        choicesPage = page
        ui?.pushTemplate(page, animated: true, completion: nil)
    }

    /// Extras need a hire to go on; the tariff can be picked before or during one.
    private func choices() -> [CPListSection] {
        var out = model.meter.active ? [extrasSection()] : []
        if model.canChooseTariff {
            var rows = (model.boot?.tariffs ?? []).map { t in
                row(t.name, t.summary(km: model.km), t.id == model.tariff?.id ? "checkmark.circle.fill" : "circle") { $0.model.choose(t); $0.redrawChoices() }
            }
            if !model.meter.active { rows.append(row("Automatic", "By time and date", "clock") { $0.model.choose(nil); $0.redrawChoices() }) }
            out.append(CPListSection(items: rows, header: "Tariff", sectionIndexTitle: nil))
        }
        return out
    }

    private func extrasSection() -> CPListSection {
        var rows = (model.boot?.extras ?? []).map { x in
            let n = model.quantity(x.id)
            return row(x.name, n > 0 ? "\(Format.money(x.amount)) × \(n)" : Format.money(x.amount), n > 0 ? "checkmark.circle.fill" : "plus.circle") {
                $0.model.addExtra(id: x.id, name: x.name, amount: x.amount, 1)
                $0.redrawChoices()
            }
        }
        if !model.meter.extras.isEmpty {
            rows.append(row("Remove all extras", nil, "trash") { $0.model.clearExtras(); $0.redrawChoices() })
        }
        return CPListSection(items: rows)
    }

    private func redrawChoices() { choicesPage?.updateSections(choices()) }

    private func row(_ title: String, _ detail: String?, _ symbol: String, _ action: @escaping (CarPlayScene) -> Void) -> CPListItem {
        let taxi = UIColor(red: 1, green: 196 / 255, blue: 0, alpha: 1)
        let image = UIImage(systemName: symbol)?.withTintColor(taxi, renderingMode: .alwaysOriginal)
        let item = CPListItem(text: title, detailText: detail, image: image)
        item.handler = { [weak self] _, done in
            if let self { action(self) }
            done()
        }
        return item
    }

    // MARK: Jobs

    private func drawJobs() {
        guard drawnJobs != model.myJobs + model.openJobs else { return }
        drawnJobs = model.myJobs + model.openJobs
        func section(_ title: String, _ jobs: [Booking]) -> CPListSection? {
            guard !jobs.isEmpty else { return nil }
            let rows = jobs.map { job in
                let detail = [job.dropoff.label.map { "to " + $0 }, job.quote].compactMap { $0 }.joined(separator: " · ")
                return row("\(job.pickupTime)  \(job.pickup.label ?? "")", detail, job.status == "pending" ? "bell.fill" : "car.fill") { $0.show(job) }
            }
            return CPListSection(items: rows, header: title, sectionIndexTitle: nil)
        }
        jobsTab.updateSections([section("My jobs", model.myJobs), section("Open", model.openJobs)].compactMap { $0 })
        jobsTab.showsTabBadge = !model.openJobs.isEmpty

        // Keep an open job page in step, e.g. Accept -> On my way -> Arrived.
        if let page = jobPage, let now = (model.myJobs + model.openJobs).first(where: { $0.id == page.job.id }), now != page.job {
            jobPage = (now, page.template)
            page.template.items = items(now)
            page.template.actions = actions(now)
        }
    }

    private func show(_ job: Booking) {
        let page = CPInformationTemplate(title: "\(job.pickupTime) · \(job.statusLabel)", layout: .leading, items: items(job), actions: actions(job))
        jobPage = (job, page)
        ui?.pushTemplate(page, animated: true, completion: nil)
    }

    private func items(_ job: Booking) -> [CPInformationItem] {
        let people = [job.customerName, "\(job.passengers) pax", job.luggage > 0 ? "\(job.luggage) bags" : nil, job.quote]
        return [
            CPInformationItem(title: "Pick-up", detail: [job.pickup.label, model.jobDistance(job)].compactMap { $0 }.joined(separator: " · ")),
            job.dropoff.label.map { CPInformationItem(title: "Destination", detail: $0) },
            CPInformationItem(title: "Passenger", detail: people.compactMap { $0 }.joined(separator: " · ")),
            job.notes.map { CPInformationItem(title: "Notes", detail: $0) },
        ].compactMap { $0 }
    }

    /// Three buttons at most: the next step first, then navigation and calling.
    private func actions(_ job: Booking) -> [CPTextButton] {
        var out: [CPTextButton] = []
        if let next = job.nextStep {
            out.append(button(next.label, .confirm) { $0.model.update(job, to: next.status) })
        } else if job.canStartMeter {
            out.append(button("Start meter", .confirm) {
                $0.model.hire(job)
                $0.tabs.select($0.meterTab)
                $0.ui?.popToRootTemplate(animated: true, completion: nil)
            })
        }
        let target = job.status == "on_trip" ? job.dropoff : job.pickup
        if job.status != "pending", job.status != "arrived", let lat = target.lat, let lng = target.lng {
            out.append(button("Navigate") { $0.open("maps://?daddr=\(lat),\(lng)&dirflg=d") })
        }
        if job.status != "pending", let phone = job.customerPhone?.filter({ "+0123456789".contains($0) }), !phone.isEmpty {
            out.append(button("Call") { $0.open("tel:\(phone)") })
        }
        return Array(out.prefix(3))
    }

    // MARK: Routes

    /// Saved routes open in Apple Maps, which does the guiding. Cars limit how many rows a list may have.
    private func drawRoutes() {
        guard drawnRoutes != model.routes else { return }
        drawnRoutes = model.routes
        let rows = model.routes.filter { $0.to.point != nil }.prefix(CPListTemplate.maximumItemCount).map { r in
            let detail = ["to " + r.to.short, r.distanceM.map { model.dist($0, dp: 1) }, r.durationS.map(Format.duration)].compactMap { $0 }.joined(separator: " · ")
            return row(r.name, detail, "location.fill") {
                if let lat = r.to.lat, let lng = r.to.lng { $0.open("maps://?daddr=\(lat),\(lng)&dirflg=d") }
            }
        }
        routesTab.updateSections([CPListSection(items: rows)])
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { scene?.open(url, options: nil, completionHandler: nil) }
    }

    // MARK: Alerts

    private func offer(_ job: Booking) {
        guard model.meter.status == .vacant else { return } // the tab badge is enough during a hire
        let summary = [job.pickupTime, job.pickup.label, job.quote].compactMap { $0 }.joined(separator: " · ")
        alert("New job: \(summary)", "New job \(job.pickupTime)", accept: CPAlertAction(title: "Accept", style: .default) { [weak self] _ in
            self?.dismiss()
            self?.model.update(job, to: "accept")
        })
    }

    private func alert(_ titles: String..., accept: CPAlertAction? = nil) {
        guard let ui, ui.presentedTemplate == nil else { return }
        let close = CPAlertAction(title: accept == nil ? "OK" : "Not now", style: .cancel) { [weak self] _ in self?.dismiss() }
        ui.presentTemplate(CPAlertTemplate(titleVariants: titles, actions: [accept, close].compactMap { $0 }), animated: true, completion: nil)
    }

    private func dismiss() { ui?.dismissTemplate(animated: true, completion: nil) }
}
