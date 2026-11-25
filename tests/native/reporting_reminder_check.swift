import Foundation

/// Foundation check for reporting reminders. A fake notification store; no system prompt,
/// no actual notification and no network.
final class FakeReminderCenter: ReportingReminderCenter {
    var status: ReportingReminderAuthorization = .notDetermined
    var grant = true
    var failNextAdd = false
    var prompts = 0
    var adds = 0
    var removedDelivered: [String] = []
    var requests: [String: ReportingReminder.Request] = [:]
    var foreign: [ReportingReminder.Pending] = []
    var onPrompt: (() -> Void)?
    var firedBefore: Date?

    func authorization() async -> ReportingReminderAuthorization { status }
    func requestAuthorization() async throws -> Bool {
        prompts += 1
        onPrompt?()
        status = grant ? .allowed : .denied
        return grant
    }
    func pending() async -> [ReportingReminder.Pending] {
        requests.values.map { request in
            .init(identifier: request.identifier, fireDate: firedBefore.map { $0 >= request.fireDate } == true ? nil : request.fireDate)
        }
            .sorted { $0.identifier < $1.identifier } + foreign
    }
    func add(_ request: ReportingReminder.Request) async throws {
        if failNextAdd { failNextAdd = false; throw CocoaError(.featureUnsupported) }
        adds += 1
        requests[request.identifier] = request   // same identifier replaces, as the system store does
    }
    func remove(_ identifiers: [String]) async {
        for id in identifiers { requests[id] = nil }
        removedDelivered += identifiers
    }
}

@main enum ReportingReminderCheck {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
        guard condition() else { fatalError("FAILED (line \(line)): \(label)") }
        passed += 1
    }

    typealias R = ReportingReminder

    @MainActor static func main() async {
        let now = ResearchDate.parse("2026-11-23T12:00:00-06:00")!

        // Eligibility uses the calendar's actual verified schedule.
        let schedule = EarningsCalendarEvent.issuerSchedule(companies: ResearchCompany.initial, now: now)
        let tsmSales = schedule.filter { $0.kind == .monthlySales && $0.symbol == "TSM" }
        check(tsmSales.count == 2, "two published TSMC dates")
        let december = tsmSales[0]
        let broadcom = schedule.first { $0.kind == .earningsCall && $0.symbol == "AVGO" }!
        check(R.eligibility(broadcom, sample: true, now: now) == .sample, "no sample call reminder")
        let callReminder = R.request(for: broadcom, lead: .oneHour, now: now)!
        check(callReminder.fireDate == ResearchDate.parse("2026-12-09T21:00:00Z") && callReminder.title == "AVGO · Earnings call", "Broadcom hour lead and call identity")
        let callRoute = R.route(from: callReminder.userInfo as [AnyHashable: Any])
        check(callRoute?.symbol == "AVGO" && callRoute?.eventID == broadcom.id, "Broadcom reminder routes to the exact scheduled call")
        check(R.request(for: broadcom, lead: .atEvent, now: broadcom.date) == nil, "elapsed earnings call cannot schedule a reminder")
        check(december.date == ResearchDate.parse("2026-12-10T05:30:00Z"), "fixed instant from the +08:00 listing")
        check(R.eligibility(december, sample: false, now: now) == .eligible, "verified future event is eligible")
        check(R.eligibility(december, sample: true, now: now) == .sample, "never in the fictional calendar")
        let gregorian = Calendar(identifier: .gregorian)
        for example in EarningsCalendarEvent.examples(companies: ResearchCompany.initial, today: now, calendar: gregorian) {
            check(R.eligibility(example, sample: false, now: now) == .sample, "sample event \(example.id) rejected even outside sample mode")
        }
        func event(_ id: String = "tsm-sales-x", symbol: String = "TSM", at date: Date, kind: EarningsCalendarEvent.Kind = .monthlySales,
                   source: URL? = URL(string: "https://investor.tsmc.com/english/financial-calendar")) -> EarningsCalendarEvent {
            .init(id: id, symbol: symbol, date: date, kind: kind, periodEnd: nil, source: source)
        }
        let soon = now.addingTimeInterval(2 * 3_600)
        check(R.eligibility(event(at: soon, kind: .release), sample: false, now: now) == .notUpcoming, "reported release rejected")
        check(R.eligibility(event(at: soon, kind: .filing), sample: false, now: now) == .notUpcoming, "filing rejected")
        check(R.eligibility(event(at: soon, kind: .scheduled, source: nil), sample: false, now: now) == .unverified, "no source rejected")
        check(R.eligibility(event(at: soon, source: URL(string: "http://investor.tsmc.com/x")), sample: false, now: now) == .unverified, "http source rejected")
        check(R.eligibility(event(at: soon, source: URL(string: "https://u:p@investor.tsmc.com/x")), sample: false, now: now) == .unverified, "credentialed source rejected")
        check(R.eligibility(event(at: now.addingTimeInterval(-60)), sample: false, now: now) == .past, "past event rejected")
        check(R.eligibility(event(at: now.addingTimeInterval(59)), sample: false, now: now) == .past, "inside the one-minute margin rejected")
        check(R.eligibility(event(symbol: "tsm", at: soon), sample: false, now: now) == .invalidIdentity, "non-canonical symbol rejected")
        check(R.eligibility(event("bad id", at: soon), sample: false, now: now) == .invalidIdentity, "whitespace event id rejected")

        // Reminder times: fixed instant minus lead; options shrink as the event nears.
        check(R.leads(for: december, now: now) == [.atEvent, .oneHour, .oneDay], "all leads weeks ahead")
        check(R.leads(for: event(at: soon), now: now) == [.atEvent, .oneHour], "no 1-day lead two hours out")
        check(R.leads(for: event(at: now.addingTimeInterval(30 * 60)), now: now) == [.atEvent], "only at-event 30 minutes out")
        check(R.fireDate(for: december, lead: .oneHour) == ResearchDate.parse("2026-12-10T04:30:00Z"), "one hour before")
        check(R.fireDate(for: december, lead: .oneDay) == ResearchDate.parse("2026-12-09T05:30:00Z"), "one day before")

        // Trigger components pin the instant across device time-zone changes.
        let fire = R.fireDate(for: december, lead: .oneHour)
        let original = NSTimeZone.default
        for zone in ["America/Chicago", "Asia/Taipei", "Pacific/Kiritimati", "America/Los_Angeles"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            let parts = R.triggerComponents(for: fire)
            check(parts.timeZone?.secondsFromGMT(for: fire) == 0 && parts.calendar?.date(from: parts) == fire, "same instant in \(zone)")
            check(parts.hour == 4 && parts.minute == 30 && parts.day == 10, "UTC wall clock in \(zone)")
        }
        NSTimeZone.default = original

        // Identity and routing payload: exact symbol and event id only.
        let id = R.identifier(symbol: "TSM", eventID: december.id)!
        check(id == "kea.reporting.v1:TSM:tsm-sales-2026-12-10T13:30:00+08:00", "Kea-scoped identifier")
        check(R.routing(symbol: "TSM", eventID: december.id) == ["kea.route": "reporting-event.v1", "symbol": "TSM", "eventId": december.id], "routing payload")
        let routed = R.route(from: R.routing(symbol: "TSM", eventID: december.id) as [AnyHashable: Any])
        check(routed?.symbol == "TSM" && routed?.eventID == december.id && routed?.snapshot == nil, "legacy routing round trip")
        var extra = R.routing(symbol: "TSM", eventID: december.id) as [AnyHashable: Any]; extra["price"] = "1"
        check(R.route(from: extra) == nil, "extra context rejected")
        check(R.route(from: ["kea.route": "other", "symbol": "TSM", "eventId": "x"]) == nil, "foreign route rejected")

        let chicago = TimeZone(identifier: "America/Chicago")!, us = Locale(identifier: "en_US")
        let request = R.request(for: december, lead: .oneHour, now: now, timeZone: chicago, locale: us)!
        check(request.identifier == id && request.fireDate == fire, "request identity and time")
        let notification = R.route(from: request.userInfo as [AnyHashable: Any])
        let replay = notification?.snapshot?.event
        check(replay?.date == december.date && replay?.source == december.source && replay?.periodEnd == december.periodEnd, "original event source survives route payload")
        check(replay?.scheduleIsCurrent == false, "saved schedule is not represented as a live confirmation")
        check(R.request(for: replay!, lead: .oneHour, now: now) == nil, "saved reminder cannot schedule another notification offline")
        var wrongID = request.userInfo
        wrongID["eventId"] = "other-date"
        check(R.route(from: wrongID) == nil, "reminder and snapshot must identify the same event")
        var wrongHost = request.userInfo
        wrongHost["snapshot"] = request.userInfo["snapshot"]?.replacingOccurrences(of: "investor.tsmc.com", with: "example.com")
        check(R.route(from: wrongHost) == nil, "foreign source is rejected")
        var oversized = request.userInfo
        oversized["snapshot"] = String(repeating: "x", count: 2_049)
        check(R.route(from: oversized) == nil, "snapshot is bounded")
        check(R.Snapshot(event("sample-event", at: soon)) == nil, "sample snapshots can't be carried by reminders")
        check(request.title == "TSM · Monthly sales release", "original event type in title")
        check(request.body.contains("Dec 9, 2026") && request.body.contains("11:30") && request.body.contains("CST") && request.body.contains("investor.tsmc.com"),
              "body states the listed local time, zone and issuer source: \(request.body)")
        check(R.request(for: event(at: soon), lead: .oneDay, now: now) == nil, "no request for a lead already past")

        // Store: permission only from the action, actual pending status, relaunch, replace, cancel.
        let center = FakeReminderCenter()
        var clock = now
        var store = ReportingReminderStore(center: center, clock: { clock })
        var ok = false
        await store.refresh()
        check(center.prompts == 0 && store.authorization == .notDetermined && store.loaded, "refresh never prompts")
        check(store.status(of: december) == .none, "nothing scheduled")
        ok = await store.schedule(december, lead: .oneHour, sample: true); check(!ok && center.prompts == 0 && center.adds == 0, "sample never schedules or prompts")
        center.grant = false
        ok = await store.schedule(december, lead: .oneHour, sample: false); check(!ok, "denied permission")
        check(center.prompts == 1 && center.adds == 0 && store.problems[id] == .denied && store.authorization == .denied, "denied: one prompt, nothing added")
        ok = await store.schedule(december, lead: .oneHour, sample: false); check(!ok && center.prompts == 1, "denied is not re-prompted")
        center.status = .notDetermined; center.grant = true
        ok = await store.schedule(december, lead: .oneHour, sample: false, timeZone: chicago, locale: us); check(ok, "allowed schedules")
        check(center.prompts == 2 && center.adds == 1 && store.problems[id] == nil, "prompted once more, then added")
        check(store.status(of: december) == .scheduled(.oneHour, fire), "pending status from the store")

        store = ReportingReminderStore(center: center, clock: { clock })
        check(store.status(of: december) == .none && !store.loaded, "new launch knows nothing until it reads the system store")
        await store.refresh()
        check(store.status(of: december) == .scheduled(.oneHour, fire), "status survives relaunch via the system store")

        ok = await store.schedule(december, lead: .oneDay, sample: false); check(ok, "change lead")
        check(center.requests.count == 1 && store.status(of: december) == .scheduled(.oneDay, R.fireDate(for: december, lead: .oneDay)), "one reminder per event, replaced")
        check(store.status(of: tsmSales[1]) == .none, "January event independent")

        // Moved: the same event id now lists another time.
        let moved = event(december.id, at: december.date.addingTimeInterval(86_400))
        check(store.status(of: moved) == .moved(R.fireDate(for: december, lead: .oneDay)), "moved event flagged")
        check(R.eligibility(moved, sample: false, now: now) == .eligible, "moved event can be rescheduled")

        // Orphans: an event the issuer removed or re-listed under a new id.
        check(R.orphans(pending: store.pending, events: [tsmSales[1]], now: now).map(\.identifier) == [id], "orphan detected")
        check(R.orphans(pending: store.pending, events: schedule, now: now).isEmpty, "no orphan while listed")

        // Foreign requests are ignored.
        center.foreign = [.init(identifier: "other.app.thing", fireDate: fire)]
        await store.refresh()
        check(store.pending.map(\.identifier) == [id], "only Kea-scoped reminders read")

        // Cancel removes pending and delivered.
        await store.cancel(december)
        check(center.requests.isEmpty && center.removedDelivered == [id] && store.status(of: december) == .none, "cancel removes pending and delivered")
        await store.cancel(identifiers: ["other.app.thing"])
        check(center.removedDelivered == [id], "never removes another app's or non-Kea identifier")

        // Failure and retry.
        center.failNextAdd = true
        ok = await store.schedule(december, lead: .atEvent, sample: false); check(!ok && store.problems[id] == .failed, "add failure reported")
        ok = await store.schedule(december, lead: .atEvent, sample: false); check(ok && store.problems[id] == nil, "retry succeeds and clears the problem")

        // Expiry: the prompt can outlast the reminder time; a passed reminder is expired.
        await store.cancel(december)
        center.status = .notDetermined
        let close = event("tsm-sales-close", at: now.addingTimeInterval(90))
        center.onPrompt = { clock = now.addingTimeInterval(60) }
        ok = await store.schedule(close, lead: .atEvent, sample: false); check(!ok, "no add when time passes during the prompt")
        check(center.adds == 3 && store.problems[R.identifier(symbol: "TSM", eventID: close.id)!] == .ineligible, "expired after prompt, nothing added")
        center.onPrompt = nil
        clock = now
        ok = await store.schedule(december, lead: .atEvent, sample: false); check(ok, "schedule at event")
        clock = december.date.addingTimeInterval(1)
        check(store.status(of: december) == .expired && R.eligibility(december, sample: false, now: clock) == .past, "after the event the reminder is expired")
        center.firedBefore = clock
        await store.refresh()
        check(store.status(of: december) == .expired, "a request without a future trigger is expired")

        clock = now
        center.status = .notDetermined
        center.onPrompt = { clock = now.addingTimeInterval(120) }
        var expiringSchedule = event("tsm-sales-delayed", at: soon)
        expiringSchedule.scheduleCheckedAt = now.addingTimeInterval(-30 * 60)
        let adds = center.adds
        ok = await store.schedule(expiringSchedule, lead: .atEvent, sample: false)
        check(!ok && center.adds == adds, "schedule verification must still be current after a permission prompt")

        print("Reporting reminder checks passed: \(passed) assertions (eligibility, reminder time, time zones, identity, routing payload, permission, relaunch, replace, move, orphans, cancel, retry, expiry).")
    }
}
