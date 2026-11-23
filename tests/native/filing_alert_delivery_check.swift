import Foundation

/// Offline check for local filing notifications. Authored monitor receipts and a fake notification center only.
@MainActor final class FakeFilingCenter: FilingAlertCenter {
    var status = FilingAlertAuthorization.notDetermined
    var grant = true
    var prompts = 0
    var added: [FilingAlert.Notice] = []
    var delivered: Set<String> = []
    var pending: Set<String> = []
    var failNext = 0
    var authorizationObserved: (() -> Void)?

    func authorization() async -> FilingAlertAuthorization {
        authorizationObserved?()
        return status
    }
    func requestAuthorization() async -> Bool {
        prompts += 1
        status = grant ? .allowed : .denied
        return grant
    }
    func deliveredIdentifiers() async -> Set<String> { delivered }
    func pendingIdentifiers() async -> Set<String> { pending }
    func add(_ notice: FilingAlert.Notice) async throws {
        if failNext > 0 { failNext -= 1; throw CocoaError(.featureUnsupported) }
        added.append(notice)
        delivered.insert(notice.identifier)
    }
}

@main enum FilingAlertDeliveryCheck {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
        guard condition() else { fatalError("FAILED (line \(line)): \(label)") }
        passed += 1
    }

    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
    static let apple = "0000320193", alphabet = "0001652044", microsoft = "0000789019"
    static let directory = ResearchCompany.initial
    static func company(_ symbol: String) -> ResearchCompany { directory.first { $0.symbol == symbol }! }

    static func item(_ symbol: String, _ cik: String, _ sequence: Int, form: String = "10-Q", published: String = "2026-11-21",
                     notice: String? = nil) -> [String: Any] {
        let accession = "\(cik)-26-\(String(format: "%06d", sequence))"
        var value: [String: Any] = [
            "symbol": symbol, "event_id": "sec:\(cik):\(accession)", "form": form, "published_at": published,
            "source_url": "https://www.sec.gov/Archives/edgar/data/\(UInt64(cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/filing.htm",
            "status": "filing_available"
        ]
        if let notice { value["notice_kind"] = notice }
        return value
    }

    static func receipt(_ items: [[String: Any]], status: String = "active", checked: [String: Bool] = [:],
                        symbols: [String: [String]] = [apple: ["AAPL"], alphabet: ["GOOG", "GOOGL"], microsoft: ["MSFT"]]) -> OwnerFilingWatch {
        let issuers: [[String: Any]] = symbols.keys.sorted().map { cik in
            var issuer: [String: Any] = ["cik": cik, "symbols": symbols[cik]!, "state": "quiet"]
            if checked[cik] ?? true { issuer["checked_at"] = "2026-11-23T11:55:00Z" }
            return issuer
        }
        let object: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-23T11:55:00Z",
                                     "next_check_at": "2026-11-23T12:25:00Z", "status": status, "issuers": issuers, "items": items]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let watch = try! decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: object))
        try! watch.validate(companies: directory, now: now)
        return watch
    }

    static func scope(_ symbols: [String], origin: String = "https://desk.example.test") -> FilingAlert.Scope {
        FilingAlert.Scope.make(origin: origin, connected: true, sampleMode: false, setupComplete: true, followed: symbols.map(company))!
    }

    @MainActor static func main() async {
        // Designated types only.
        let probe = receipt([item("AAPL", apple, 1, form: "8-K", notice: "earnings_release"), item("AAPL", apple, 2, form: "8-K", notice: "director_or_officer_notice"),
                             item("AAPL", apple, 3, form: "8-K"), item("AAPL", apple, 4), item("AAPL", apple, 5, form: "10-K"),
                             item("AAPL", apple, 6, form: "10-K/A"), item("AAPL", apple, 7, form: "10-Q/A"), item("AAPL", apple, 8, form: "S-1"),
                             item("AAPL", apple, 9, form: "424B4"), item("AAPL", apple, 10, form: "20-F")])
        check(probe.items.map { FilingAlert.kind(of: $0, now: now) } == [.earningsRelease, nil, nil, .quarterlyReport, .annualReport, nil, nil, nil, nil, .annualReport],
              "only earnings releases and original periodic reports qualify")

        // Identity, identifier and route payload.
        let event = "sec:\(apple):\(apple)-26-000004"
        check(FilingAlert.issuer(of: event) == apple && FilingAlert.issuer(of: "sec:320193:\(apple)-26-000004") == nil, "issuer from the event id")
        check(FilingAlert.identifier(eventID: event) == "kea.filing.v1:" + event, "stable identifier")
        let info: [AnyHashable: Any] = FilingAlert.routing(symbol: "AAPL", eventID: event)
        check(FilingAlert.route(from: info).map { $0.symbol == "AAPL" && $0.eventID == event } == true, "route round trip")
        var extra = info; extra["x"] = "1"
        check(FilingAlert.route(from: extra) == nil, "extra keys rejected")
        check(FilingAlert.route(from: ["kea.route": "reporting-event.v1", "symbol": "AAPL", "eventId": event]) == nil, "other routes rejected")
        check(FilingAlert.route(from: ["kea.route": FilingAlert.route, "symbol": "AAPL", "eventId": "sec:1:2"]) == nil, "malformed event rejected")
        check(FilingAlert.route(from: ["kea.route": FilingAlert.route, "symbol": "aapl", "eventId": event]) == nil, "malformed ticker rejected")

        // Setup, sample mode and disconnected states have no scope.
        check(FilingAlert.Scope.make(origin: "https://desk.example.test", connected: true, sampleMode: true, setupComplete: true, followed: [company("AAPL")]) == nil, "sample mode off")
        check(FilingAlert.Scope.make(origin: "https://desk.example.test", connected: true, sampleMode: false, setupComplete: false, followed: [company("AAPL")]) == nil, "setup off")
        check(FilingAlert.Scope.make(origin: "https://desk.example.test", connected: false, sampleMode: false, setupComplete: true, followed: [company("AAPL")]) == nil, "disconnected off")
        check(FilingAlert.Scope.make(origin: nil, connected: true, sampleMode: false, setupComplete: true, followed: [company("AAPL")]) == nil, "no origin off")
        check(scope(["GOOG", "GOOGL"]).issuers == [alphabet], "share classes are one issuer")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kea-filing-alerts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "kea-filing-alert-check-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = ResearchFileStore(directory: root)
        let file = files.url(FilingAlertStore.filename)
        let center = FakeFilingCenter()
        let followed = scope(["AAPL", "GOOGL"])
        let base = [item("AAPL", apple, 1, form: "8-K", published: "2026-11-20", notice: "earnings_release"), item("GOOG", alphabet, 1, published: "2026-11-19")]

        // Off by default: nothing is read into a record, written or prompted.
        var store = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        check(!store.enabled && store.status(sampleMode: false, connected: true).hasPrefix("Off."), "off by default")
        await store.refresh()
        await store.observe(receipt(base), scope: followed)
        check(center.prompts == 0 && center.added.isEmpty && !FileManager.default.fileExists(atPath: file.path), "disabled reads stay silent and unrecorded")

        // Denied at the opt-in: one prompt, stays off, no repeat prompt.
        center.grant = false
        await store.setEnabled(true)
        check(center.prompts == 1 && !store.enabled && store.authorization == .denied, "denied leaves the setting off")
        await store.setEnabled(true)
        check(center.prompts == 1 && !store.enabled, "never prompts again after a denial")
        check(store.status(sampleMode: false, connected: true).contains("Settings"), "denied status points to Settings")
        check(store.status(sampleMode: true, connected: true).contains("sample"), "sample status")

        // Allowed: enabling prompts only from the setting.
        center.status = .notDetermined; center.grant = true
        await store.setEnabled(true)
        check(center.prompts == 2 && store.enabled && defaults.bool(forKey: FilingAlertStore.enabledKey), "opt-in prompt and saved setting")

        // Sample mode or setup never records anything even when on.
        await store.observe(receipt(base), scope: nil)
        check(store.baseline == nil && !FileManager.default.fileExists(atPath: file.path), "no scope, no record")

        // The first authenticated read is quiet.
        await store.observe(receipt(base), scope: followed)
        check(center.added.isEmpty, "first read is the quiet baseline")
        check(store.baseline?.entries.count == 2 && store.baseline?.issuers == [apple, alphabet].sorted(), "baseline records filings and checked issuers")
        if case .baselineRecorded = store.outcome {} else { check(false, "baseline outcome") }
        check(store.status(sampleMode: false, connected: true).contains("next checks the monitor on this iPhone"), "status explains when delivery happens")

        // A new eligible filing notifies once.
        let quarterly = item("AAPL", apple, 2, published: "2026-11-22T21:05:00Z")
        await store.observe(receipt(base + [quarterly]), scope: followed)
        check(center.added.count == 1, "new filing notifies")
        let sent = center.added[0]
        check(sent.identifier == "kea.filing.v1:sec:\(apple):\(apple)-26-000002" && sent.title == "AAPL · Quarterly report (10-Q)", "identifies the company and filing")
        check(FilingAlert.route(from: sent.userInfo).map { $0.symbol == "AAPL" && $0.eventID == "sec:\(apple):\(apple)-26-000002" } == true, "routable to its Filing update")
        check(sent.body.contains("Kea found it when it checked your filing monitor"), "body says when Kea found it")
        if case .delivered(1, _) = store.outcome {} else { check(false, "delivered outcome") }

        // Refreshing and relaunching never repeat it.
        await store.observe(receipt(base + [quarterly]), scope: followed)
        store = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        check(store.enabled && store.baseline?.entries.count == 3, "setting and record survive relaunch")
        await store.observe(receipt(base + [quarterly]), scope: followed)
        check(center.added.count == 1, "no repeat across refreshes or relaunch")

        // Share classes: the same issuer accession under another ticker is the same filing.
        let googleReport = item("GOOG", alphabet, 2, published: "2026-11-22")
        await store.observe(receipt(base + [quarterly, googleReport]), scope: followed)
        check(center.added.count == 2 && center.added[1].title.hasPrefix("GOOG ·"), "followed issuer via another share class notifies")
        var asClassA = googleReport; asClassA["symbol"] = "GOOGL"
        // The reader cleared the delivered notification, so only the issuer/accession record prevents a repeat.
        center.delivered.removeAll()
        await store.observe(receipt(base + [quarterly, asClassA]), scope: followed)
        check(center.added.count == 2, "no repeat for another share class")

        // Ineligible, stale and unfollowed filings are recorded without notifying.
        let quiet = [item("AAPL", apple, 3, form: "8-K", notice: "director_or_officer_notice"), item("AAPL", apple, 4, form: "10-K/A"),
                     item("AAPL", apple, 5, published: "2026-10-01"), item("MSFT", microsoft, 1, published: "2026-11-22")]
        await store.observe(receipt(base + [quarterly, googleReport] + quiet), scope: followed)
        check(center.added.count == 2, "ineligible, stale and unfollowed stay quiet")
        check(store.baseline?.entries.contains { $0.issuer == microsoft } == false, "unfollowed issuers aren't recorded")

        // Following a new issuer records its current filings quietly first.
        let wider = scope(["AAPL", "GOOGL", "MSFT"])
        let current = base + [quarterly, googleReport] + quiet
        await store.observe(receipt(current), scope: wider)
        check(center.added.count == 2 && store.baseline?.issuers.contains(microsoft) == true, "newly followed issuer starts quietly")
        let msftNew = item("MSFT", microsoft, 2, form: "10-Q", published: "2026-11-23")
        await store.observe(receipt(current + [msftNew]), scope: wider)
        check(center.added.count == 3 && center.added[2].title.hasPrefix("MSFT ·"), "then its new filing notifies")

        // An issuer the monitor hasn't checked yet isn't baselined.
        var fresh = FilingAlert.plan(receipt([item("AAPL", apple, 1)], checked: [apple: false]), scope: scope(["AAPL"]), baseline: nil, now: now)
        check(fresh.deliver.isEmpty && fresh.baseline.issuers.isEmpty, "unchecked issuer stays unbaselined")
        fresh = FilingAlert.plan(receipt([item("AAPL", apple, 1), item("AAPL", apple, 2)], checked: [apple: false]), scope: scope(["AAPL"]), baseline: fresh.baseline, now: now)
        check(fresh.deliver.isEmpty, "filings listed before the first check stay quiet")
        fresh = FilingAlert.plan(receipt([item("AAPL", apple, 1), item("AAPL", apple, 2), item("AAPL", apple, 3)]), scope: scope(["AAPL"]), baseline: fresh.baseline, now: now)
        check(fresh.deliver.isEmpty && fresh.baseline.issuers == [apple], "the first checked read is quiet too")

        // Monitor failures and non-active reads keep the record unchanged.
        let held = store.baseline
        let addedBefore = center.added.count
        var sameSession = true
        center.authorizationObserved = { sameSession = false }
        await store.observe(receipt(current + [msftNew, item("AAPL", apple, 6)]), scope: wider) { sameSession }
        center.authorizationObserved = nil
        check(center.added.count == addedBefore && store.baseline == held, "a scope change during notification authorization cannot record or send the old filing")
        await store.observe(receipt(current + [msftNew, item("AAPL", apple, 6)], status: "check_failed"), scope: wider)
        await store.observe(receipt(current + [msftNew, item("AAPL", apple, 6)], status: "starting"), scope: wider)
        check(center.added.count == addedBefore && store.baseline?.entries == held?.entries && store.baseline?.issuers == held?.issuers, "failed checks preserve the record")

        // A different private origin starts over quietly.
        let elsewhere = scope(["AAPL", "GOOGL", "MSFT"], origin: "https://other.example.test")
        await store.observe(receipt(current + [msftNew, item("AAPL", apple, 6)]), scope: elsewhere)
        check(center.added.count == addedBefore && store.baseline?.origin == "https://other.example.test", "another origin never replays old filings")
        await store.observe(receipt(current + [msftNew, item("AAPL", apple, 6)]), scope: wider)
        check(center.added.count == addedBefore, "returning to the first origin is quiet as well")

        // A failed add retries with the same identifier and delivers once.
        let retry = item("AAPL", apple, 7, form: "10-K", published: "2026-11-23")
        center.failNext = 1
        await store.observe(receipt(current + [msftNew, item("AAPL", apple, 6), retry]), scope: wider)
        check(center.added.count == addedBefore && store.baseline?.queued.count == 1, "failed add stays queued")
        if case .retryPending(1, _) = store.outcome {} else { check(false, "retry outcome") }
        check(store.status(sampleMode: false, connected: true).contains("retries"), "retry status")
        await store.observe(receipt(current + [msftNew, item("AAPL", apple, 6), retry]), scope: wider)
        check(center.added.count == addedBefore + 1 && store.baseline?.queued.isEmpty == true, "retry delivers once")

        // A queued entry whose notification already went out (crash before the second save) isn't repeated.
        var crashed = store.baseline!
        let lost = item("AAPL", apple, 8, published: "2026-11-23")
        let lostID = "sec:\(apple):\(apple)-26-000008"
        crashed.entries.append(.init(eventID: lostID, issuer: apple, symbol: "AAPL", form: "10-Q", publishedAt: "2026-11-23", kind: .quarterlyReport, state: .queued))
        try! files.save(crashed, to: FilingAlertStore.filename)
        center.delivered.insert(FilingAlert.identifier(eventID: lostID))
        store = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        let listed = current + [msftNew, item("AAPL", apple, 6), retry, lost]
        await store.observe(receipt(listed), scope: wider)
        check(center.added.count == addedBefore + 1 && store.baseline?.entries.first { $0.eventID == lostID }?.state == .sent, "already delivered identifier isn't added again")

        // Notifications turned off in Settings: new filings are recorded, not announced later.
        center.status = .denied
        let whileOff = item("GOOG", alphabet, 3, published: "2026-11-23")
        await store.observe(receipt(listed + [whileOff]), scope: wider)
        center.status = .allowed
        await store.observe(receipt(listed + [whileOff]), scope: wider)
        check(center.added.count == addedBefore + 1 && center.prompts == 2, "filings seen while denied never notify later, and no prompt")
        // Permission reset outside Kea: a monitor read never prompts; only the setting does.
        center.status = .notDetermined
        await store.observe(receipt(listed + [whileOff, item("GOOG", alphabet, 4, published: "2026-11-23")]), scope: wider)
        check(center.prompts == 2 && center.added.count == addedBefore + 1, "a monitor read never asks for permission")
        if case .notificationsOff = store.outcome {} else { check(false, "undetermined permission records quietly") }
        center.status = .allowed

        // Turning the setting off and on clears the record so the next read is quiet.
        await store.setEnabled(false)
        check(!store.enabled && store.baseline == nil && !FileManager.default.fileExists(atPath: file.path), "off clears the record")
        await store.observe(receipt(listed + [whileOff]), scope: wider)
        check(store.baseline == nil, "off ignores reads")
        await store.setEnabled(true)
        check(center.prompts == 2, "already allowed: no prompt")
        await store.observe(receipt(listed + [whileOff, item("AAPL", apple, 9)]), scope: wider)
        check(center.added.count == addedBefore + 1, "re-enabling starts quietly")

        // An unreadable record is moved aside and restarts quietly.
        try! Data("{".utf8).write(to: file)
        store = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        check(store.baseline == nil, "unreadable record not trusted")
        await store.observe(receipt(listed + [item("AAPL", apple, 10)]), scope: wider)
        check(center.added.count == addedBefore + 1 && store.baseline != nil, "restarts quietly after an unreadable record")

        // A record that can't be saved sends nothing.
        let blockedRoot = root.appendingPathComponent("not-a-folder")
        try! Data("x".utf8).write(to: blockedRoot)
        let unsaved = FilingAlertStore(center: center, files: ResearchFileStore(directory: blockedRoot), defaults: defaults, now: { now })
        await unsaved.observe(receipt(base), scope: followed)
        await unsaved.observe(receipt(base + [item("AAPL", apple, 11)]), scope: followed)
        check(center.added.count == addedBefore + 1 && unsaved.outcome == .saveFailed(now), "no delivery without a saved record")
        check(unsaved.status(sampleMode: false, connected: true).contains("couldn’t save"), "save failure status")

        // Bounded record that keeps every filing the current read lists.
        var big = FilingAlert.Baseline(origin: "https://desk.example.test", issuers: [apple])
        for index in 0..<450 {
            big.entries.append(.init(eventID: "sec:\(apple):\(apple)-25-\(String(format: "%06d", index))", issuer: apple, symbol: "AAPL", form: "10-Q",
                                     publishedAt: "2025-01-01", kind: .quarterlyReport, state: .seen))
        }
        let keep = item("AAPL", apple, 12, published: "2026-11-23")
        let bounded = FilingAlert.plan(receipt([keep, item("AAPL", apple, 1)]), scope: scope(["AAPL"]), baseline: big, now: now)
        check(bounded.baseline.entries.count == FilingAlert.capacity, "record stays bounded")
        check(bounded.baseline.entries.contains { $0.eventID == "sec:\(apple):\(apple)-26-000012" } && bounded.deliver.count == 2, "current filings kept and the new ones due")

        print("Filing alert delivery checks passed: \(passed) assertions (designated types, identity and route, opt-in permission, quiet baselines, share-class and relaunch dedup, origin and issuer scope, failures, retries, crash recovery, bounds).")
    }
}
