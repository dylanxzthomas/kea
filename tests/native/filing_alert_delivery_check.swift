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
        FilingAlert.Scope.make(origin: origin, connected: true, sampleMode: false, setupComplete: true,
                               followed: symbols.map(company), listingDirectory: [])!
    }

    @MainActor static func main() async {
        leadershipTopicChecks()
        retainedIssuerSourceChecks()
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

        await topicChecks()
        await checkListedAlerts()
        print("Filing alert delivery checks passed: \(passed) assertions (designated types, exact routes, opt-in permission, quiet baselines, issuer and listing scope, both watches, retries, bounds and filing topics).")
    }

    private static func leadershipTopicChecks() {
        let nvidia = company("NVDA").cik
        let followed = scope(["NVDA"])
        let symbols = [nvidia: ["NVDA"]]
        let topics: Set<FilingAlert.Kind> = [.leadershipChange]
        var metadata = item("NVDA", nvidia, 55, form: "8-K", published: "2026-11-23T10:05:00Z", notice: "director_or_officer_notice")
        let url = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000055/nvda-20261122.htm"
        metadata["source_url"] = url
        var verified = metadata
        verified["reported_current_event"] = ["schema_version": "sec-current-report-facts-v1", "kind": "ceo_reinstatement",
            "source_sha256": String(repeating: "c", count: 64), "source_url": url, "retrieved_at": "2026-11-23T10:10:00Z",
            "activity_date": "2026-11-22", "leadership": ["chief_executive": "Jen-Hsun Huang", "chief_financial_officer": "Colette M. Kress"]] as [String: Any]
        let incoming = receipt([verified], symbols: symbols)
        let initial = FilingAlert.plan(receipt([], symbols: symbols), scope: followed, baseline: nil, now: now, topics: topics)
        let pending = FilingAlert.plan(receipt([metadata], symbols: symbols), scope: followed, baseline: initial.baseline, now: now, topics: topics)
        check(pending.deliver.isEmpty && pending.baseline.entries.isEmpty, "an opted-in new leadership notice waits for verified roles")
        let listing = SECListing(symbol: "NVDA", name: company("NVDA").name, cik: nvidia, exchange: "Nasdaq")
        let report = SECListingDetailReceipt.Filing(form: "8-K", accession: "0001045810-26-000055", filedAt: "2026-11-23",
            documentUrl: url, noticeKind: .directorOrOfficerNotice)
        let exactWatch = SECListingWatchReceipt(schemaVersion: "sec-listing-watch-v1", results: [
            .init(listing: listing, followedAt: "2026-11-21T12:00:00Z", filingsRetrievedAt: "2026-11-23T11:50:00Z",
                  status: .watching, filings: [report]),
        ])
        let exact = FilingAlert.planListed(exactWatch, origin: followed.origin, baseline: pending.baseline, now: now, topics: topics)
        check(exact.deliver.isEmpty && exact.baseline.entries.isEmpty, "listing metadata cannot consume an expected issuer-verified alert")
        let proof = FilingAlert.plan(incoming, scope: followed, baseline: exact.baseline, now: now, topics: topics)
        check(proof.deliver.count == 1 && proof.deliver[0].kind == .leadershipChange, "new verified leadership proof queues exactly one alert")
        let notice = FilingAlert.notice(for: proof.deliver[0])
        check(FilingAlert.route(from: notice.userInfo)?.eventID == metadata["event_id"] as? String, "executive alert opens the exact filing")
        let off = FilingAlert.plan(incoming, scope: followed, baseline: initial.baseline, now: now)
        check(off.deliver.isEmpty && off.baseline.entries.first?.state == .seen, "executive notifications start off")
        check(FilingAlert.plan(incoming, scope: followed, baseline: off.baseline, now: now, topics: topics).deliver.isEmpty,
              "enabling the topic does not announce earlier verified changes")
        let quiet = FilingAlert.plan(receipt([metadata], symbols: symbols), scope: followed, baseline: nil, now: now, topics: topics)
        check(FilingAlert.plan(incoming, scope: followed, baseline: quiet.baseline, now: now, topics: topics).deliver.isEmpty,
              "source verification preserves the first check's quiet baseline")
    }

    private static func retainedIssuerSourceChecks() {
        let nvidia = company("NVDA")
        let listing = SECListing(symbol: "NVDA", name: nvidia.name, cik: nvidia.cik, exchange: "Nasdaq")
        func followed(_ directory: [SECListing]) -> FilingAlert.Scope {
            FilingAlert.Scope.make(origin: "https://desk.example.test", connected: true, sampleMode: false,
                                   setupComplete: true, followed: [nvidia], listingDirectory: directory)!
        }
        let exact = followed([listing])
        let scope = [nvidia.cik: [nvidia.symbol]]
        let initial = FilingAlert.plan(receipt([], symbols: scope), scope: exact, baseline: nil, now: now)
        let earnings = item(nvidia.symbol, nvidia.cik, 41, form: "8-K", published: "2026-11-23T10:05:00Z", notice: "earnings_release")
        let updated = receipt([earnings], symbols: scope)
        let next = FilingAlert.plan(updated, scope: exact, baseline: initial.baseline, now: now)
        let entry = next.deliver.first!
        let original = entry.originalReport!
        check(next.deliver.count == 1 && entry.listedReport == nil && entry.issuerReport == original, "retaining a source keeps issuer delivery and deduplication")
        check(original.verifiedIssuerItem(in: updated, now: now) == updated.items[0], "issuer evidence must name the saved filing")
        let wrongDay = FilingAlert.ListedReport(listing: listing, accession: original.accession, form: original.form,
                                                filedAt: "2026-11-22", documentURL: original.documentURL)
        check(wrongDay.verifiedIssuerItem(in: updated, now: now) == nil, "a filing on another SEC day cannot provide evidence")
        let copiedURL = FilingAlert.ListedReport(listing: listing, accession: original.accession, form: original.form,
                                                filedAt: original.filedAt, documentURL: original.documentURL.replacingOccurrences(of: "filing.htm", with: "other.htm"))
        check(copiedURL.verifiedIssuerItem(in: updated, now: now) == nil, "another document in the same accession cannot provide evidence")
        let restored = try! JSONDecoder().decode(FilingAlert.Baseline.self, from: JSONEncoder().encode(next.baseline))
        let missing = receipt([], symbols: scope)
        let retry = FilingAlert.plan(missing, scope: exact, baseline: restored, now: now)
        check(retry.deliver.count == 1 && FilingAlert.listedReport(from: FilingAlert.notice(for: retry.deliver[0]).userInfo) == original,
              "a restored queued alert opens its original even after leaving the feed")
        check(original.verifiedIssuerItem(in: missing, now: now) == nil, "source continuity does not recover absent facts")
        let wrong = SECListing(symbol: "NVDA", name: nvidia.name, cik: apple, exchange: "Nasdaq")
        let anotherVenue = SECListing(symbol: "NVDA", name: nvidia.name, cik: nvidia.cik, exchange: "NYSE")
        for unresolved in [followed([wrong]), followed([listing, anotherVenue])] {
            let next = FilingAlert.plan(updated, scope: unresolved, baseline: initial.baseline, now: now)
            check(next.deliver.first?.originalReport == nil && next.deliver.count == 1,
                  "unverified or ambiguous venue preserves the original issuer route")
        }
    }

    @MainActor private static func checkListedAlerts() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kea-listed-alerts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "kea-listed-alert-check-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = ResearchFileStore(directory: root), center = FakeFilingCenter()
        center.status = .allowed
        let followed = scope(["AAPL"])
        let pltr = "0001321655"
        let watch = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        await watch.setEnabled(true)

        func listing(_ ticker: String, _ cik: String, reports: [Int], checked: String = "2026-11-23T10:00:00Z",
                     followedAt: String = "2026-11-22T09:00:00Z", status: String = "watching", form: String = "10-Q",
                     notice: String? = nil) -> [String: Any] {
            let holdings = reports.map { sequence -> [String: String] in
                let accession = "\(cik)-26-\(String(format: "%06d", sequence))"
                var entry = ["accession": accession, "form": form, "filed_at": "2026-11-23",
                             "document_url": "https://www.sec.gov/Archives/edgar/data/\(UInt64(cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/filing.htm"]
                entry["notice_kind"] = notice
                return entry
            }
            return ["listing": ["symbol": ticker, "cik": cik, "name": ticker, "exchange": "Nasdaq"],
                    "followed_at": followedAt, "filings_retrieved_at": checked, "status": status, "filings": holdings]
        }
        func listed(_ rows: [[String: Any]]) -> SECListingWatchReceipt {
            let data = try! JSONSerialization.data(withJSONObject: ["schema_version": "sec-listing-watch-v1", "results": rows])
            let response = try! ResearchJSON.decoder.decode(SECListingWatchReceipt.self, from: data)
            try! response.validate(now: now)
            return response
        }

        let initial = listed([listing("PLTR", pltr, reports: [1]), listing("AAPL", apple, reports: [1])])
        await watch.observeListed(initial, scope: followed)
        check(center.added.isEmpty && watch.baseline?.listedChecks?.count == 2, "first read quiet for each followed listing")
        let inconsistent = listed([listing("PLTR", pltr, reports: [1, 2]), listing("AAPL", apple, reports: [1])])
        await watch.observeListed(inconsistent, scope: followed)
        check(center.added.isEmpty && watch.baseline?.entries.count == 2, "same check timestamp does not announce or consume a newly observed item")
        let next = listed([listing("PLTR", pltr, reports: [1, 2], checked: "2026-11-23T11:00:00Z"), listing("AAPL", apple, reports: [1])])
        center.failNext = 1
        await watch.observeListed(next, scope: followed)
        check(watch.baseline?.queued.first?.listedReport?.listing.symbol == "PLTR", "listed retry persists the exact report")
        await watch.observe(receipt([item("AAPL", apple, 1)]), scope: followed)
        check(center.added.isEmpty && watch.baseline?.queued.count == 1, "curated receipt keeps the listed queue intact")
        await watch.observeListed(next, scope: followed)
        let notice = center.added.last!
        let source = FilingAlert.listedReport(from: notice.userInfo)
        check(center.added.count == 1 && source?.listing.symbol == "PLTR" && source?.accession == "0001321655-26-000002", "listed retry opens the exact listing and accession")
        check(source?.source?.absoluteString.hasSuffix("/000132165526000002/filing.htm") == true, "original SEC URL travels with the route")
        var tampered = notice.userInfo
        tampered["documentURL"] = "https://www.sec.gov/Archives/edgar/data/320193/000132165526000002/filing.htm"
        check(FilingAlert.listedReport(from: tampered) == nil, "foreign issuer source cannot open from a notification")
        let restored = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        center.delivered.removeAll()
        await restored.observeListed(next, scope: followed)
        check(center.added.count == 1, "read and relaunch do not repeat wider alerts")

        let curatedNew = item("AAPL", apple, 8)
        await restored.observe(receipt([item("AAPL", apple, 1), curatedNew]), scope: followed)
        check(center.added.count == 2, "curated notices still deliver after listed reads")
        let overlap = listed([listing("PLTR", pltr, reports: [1, 2], checked: "2026-11-23T11:00:00Z"),
                              listing("AAPL", apple, reports: [1, 8], checked: "2026-11-23T11:00:00Z")])
        await restored.observeListed(overlap, scope: followed)
        check(center.added.count == 2, "the same SEC event is deduplicated across both watches")
        let refollowed = listed([listing("PLTR", pltr, reports: [3], checked: "2026-11-23T11:45:00Z", followedAt: "2026-11-23T11:30:00Z")])
        await restored.observeListed(refollowed, scope: followed)
        check(center.added.count == 2 && restored.baseline?.listedChecks?.count == 1, "re-followed listing starts quietly with a new subscription")
        let agreementBeforeOptIn = listed([listing("PLTR", pltr, reports: [4], checked: "2026-11-23T11:50:00Z",
                                                     followedAt: "2026-11-23T11:30:00Z", form: "8-K", notice: "material_agreement")])
        await restored.observeListed(agreementBeforeOptIn, scope: followed)
        check(center.added.count == 2, "material agreements are opt-in")
        restored.setTopic(.materialAgreement, on: true)
        await restored.observeListed(agreementBeforeOptIn, scope: followed)
        check(center.added.count == 2, "enabling material agreements does not replay an earlier filing")
        let agreement = listed([listing("PLTR", pltr, reports: [5], checked: "2026-11-23T11:55:00Z",
                                         followedAt: "2026-11-23T11:30:00Z", form: "8-K", notice: "material_agreement")])
        await restored.observeListed(agreement, scope: followed)
        check(center.added.count == 3 && center.added.last?.title == "PLTR · Material agreement (8-K)", "opted-in new agreements notify once")
        check(center.added.last.flatMap { FilingAlert.listedReport(from: $0.userInfo) }?.accession == "0001321655-26-000005",
              "the agreement alert preserves the original report")
    }

    /// CLAUDE-70: which filing types may notify.
    @MainActor static func topicChecks() async {
        let defaultsTopics: Set<FilingAlert.Kind> = [.annualReport, .monthlyRevenue, .quarterlyReport, .earningsRelease]
        // Prior settings: no saved topics means all four; unreadable data never silences alerts; unknown names are ignored.
        check(FilingAlert.Topics.decode(nil) == defaultsTopics && FilingAlert.Topics.decode(Data("not json".utf8)) == defaultsTopics,
              "absent or unreadable topics keep the earlier four types")
        check(FilingAlert.Topics.decode(Data(#"["earningsRelease","pressRelease"]"#.utf8)) == [.earningsRelease], "unknown topic names ignored")
        check(FilingAlert.Topics.decode(Data("[]".utf8)).isEmpty, "an explicit all-off choice is kept")
        check(FilingAlert.Topics.decode(FilingAlert.Topics.encode([.annualReport, .monthlyRevenue])) == [.annualReport, .monthlyRevenue], "topics round-trip")
        check(FilingAlert.Topics.key != FilingAlertStore.enabledKey, "topics stored apart from the on/off setting")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kea-filing-topics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "kea-filing-topics-check-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // An existing reader: notifications already on and a saved record, but no topic choice yet.
        defaults.set(true, forKey: FilingAlertStore.enabledKey)
        let files = ResearchFileStore(directory: root)
        let center = FakeFilingCenter()
        center.status = .allowed
        let followed = scope(["AAPL", "GOOGL"])
        let base = [item("AAPL", apple, 1, form: "8-K", published: "2026-11-20", notice: "earnings_release"), item("GOOG", alphabet, 1, published: "2026-11-19")]
        var store = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        check(store.enabled && store.topics == defaultsTopics && defaults.data(forKey: FilingAlert.Topics.key) == nil,
              "existing readers keep the earlier four without a write")
        await store.observe(receipt(base), scope: followed)
        check(center.added.isEmpty && store.baseline?.entries.count == 2, "quiet baseline as before")

        // All topics off: new filings are recorded as seen, nothing notifies, and the status says why.
        for kind in FilingAlert.Kind.allCases { store.setTopic(kind, on: false) }
        check(store.topics.isEmpty && store.enabled && store.baseline != nil, "turning topics off keeps the setting and the record")
        let earnings2 = item("AAPL", apple, 20, form: "8-K", published: "2026-11-22", notice: "earnings_release")
        let quarterly2 = item("GOOG", alphabet, 21, published: "2026-11-22T21:05:00Z")
        await store.observe(receipt(base + [earnings2, quarterly2]), scope: followed)
        check(center.added.isEmpty, "all topics off: nothing notifies")
        check(store.baseline?.entries.filter { $0.state == .seen }.count == 4, "filings are still observed while their topic is off")
        if case .nothingNew = store.outcome {} else { check(false, "all-off outcome") }
        check(store.status(sampleMode: false, connected: true).hasPrefix("All filing types are off."), "all-off status")
        check(store.status(sampleMode: true, connected: true).contains("sample"), "sample status unchanged")

        // Re-enabling a topic, even after a relaunch, never replays filings seen while it was off.
        store.setTopic(.quarterlyReport, on: true)
        store.setTopic(.earningsRelease, on: true)
        store = FilingAlertStore(center: center, files: files, defaults: defaults, now: { now })
        check(store.topics == [.quarterlyReport, .earningsRelease], "topic choice survives relaunch")
        await store.observe(receipt(base + [earnings2, quarterly2]), scope: followed)
        check(center.added.isEmpty, "re-enabled topics don't replay already-seen filings")

        // Mixed-topic receipt: only enabled types notify; the rest are recorded as seen.
        store.setTopic(.earningsRelease, on: false)
        let earnings3 = item("AAPL", apple, 30, form: "8-K", published: "2026-11-23", notice: "earnings_release")
        let quarterly3 = item("AAPL", apple, 31, published: "2026-11-23")
        let annual3 = item("GOOG", alphabet, 32, form: "10-K", published: "2026-11-23")
        await store.observe(receipt(base + [earnings2, quarterly2, earnings3, quarterly3, annual3]), scope: followed)
        check(center.added.count == 1 && center.added[0].title == "AAPL · Quarterly report (10-Q)", "only the enabled topic notifies")
        check(store.baseline?.entries.first { $0.eventID.hasSuffix("-26-000030") }?.state == .seen
              && store.baseline?.entries.first { $0.eventID.hasSuffix("-26-000032") }?.state == .seen, "other topics recorded as seen")
        // Exact event route for what was delivered.
        check(FilingAlert.route(from: center.added[0].userInfo).map { $0.symbol == "AAPL" && $0.eventID == "sec:\(apple):\(apple)-26-000031" } == true,
              "notification opens its exact filing")
        // Turning earnings back on later still doesn't announce the earnings release seen while it was off.
        store.setTopic(.earningsRelease, on: true)
        await store.observe(receipt(base + [earnings2, quarterly2, earnings3, quarterly3, annual3]), scope: followed)
        check(center.added.count == 1, "no replay after turning a topic back on")

        // Turning notifications off and on still starts quietly and keeps the topic choice.
        await store.setEnabled(false)
        await store.setEnabled(true)
        check(store.topics == [.quarterlyReport, .earningsRelease] && store.baseline == nil, "on/off behaves as before and keeps topics")

        // Planning: a queued retry whose topic is now off is not delivered and becomes seen.
        let entry = FilingAlert.Baseline.Entry(eventID: "sec:\(apple):\(apple)-26-000040", issuer: apple, symbol: "AAPL", form: "10-Q",
                                               publishedAt: "2026-11-23", kind: .quarterlyReport, state: .queued)
        let queued = FilingAlert.Baseline(origin: "https://desk.example.test", issuers: [apple, alphabet], entries: [entry])
        let retry = FilingAlert.plan(receipt([item("AAPL", apple, 40, published: "2026-11-23")]), scope: followed, baseline: queued,
                                     now: now, topics: [.earningsRelease])
        check(retry.deliver.isEmpty && retry.baseline.entries.first?.state == .seen, "a queued retry for a disabled topic isn't sent")
        let retryOn = FilingAlert.plan(receipt([item("AAPL", apple, 40, published: "2026-11-23")]), scope: followed, baseline: queued, now: now)
        check(retryOn.deliver.count == 1, "default topics keep earlier retry behavior")
        // Planning itself gates new filings by topic (the store's delivery check is a second guard).
        let fresh10Q = item("AAPL", apple, 42, published: "2026-11-23")
        let gated = FilingAlert.plan(receipt([fresh10Q]), scope: followed, baseline: queued, now: now, topics: [.annualReport])
        check(!gated.deliver.contains { $0.eventID.hasSuffix("-26-000042") }
              && gated.baseline.entries.first { $0.eventID.hasSuffix("-26-000042") }?.state == .seen, "a new filing of a disabled topic is planned as seen")
        let open = FilingAlert.plan(receipt([fresh10Q]), scope: followed, baseline: queued, now: now, topics: [.quarterlyReport])
        check(open.deliver.contains { $0.eventID.hasSuffix("-26-000042") }, "a new filing of an enabled topic is planned for delivery")
        // Ineligible forms never notify whatever the topics.
        let amended = FilingAlert.plan(receipt([item("AAPL", apple, 41, form: "10-Q/A", published: "2026-11-23")]), scope: followed,
                                       baseline: queued, now: now, topics: Set(FilingAlert.Kind.allCases))
        check(!amended.deliver.contains { $0.eventID.hasSuffix("-26-000041") }, "amendments still never notify")

        let tsm = company("TSM").cik
        let tsmIssuer = [tsm: ["TSM"]]
        let tsmScope = FilingAlert.Scope.make(origin: "https://desk.example.test", connected: true, sampleMode: false,
                                              setupComplete: true, followed: [company("TSM")])!
        await store.observe(receipt([], symbols: tsmIssuer), scope: tsmScope)
        store.setTopic(.monthlyRevenue, on: true)
        var monthly = item("TSM", tsm, 51, form: "6-K", published: "2026-11-22T15:00:00Z")
        monthly["source_url"] = "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000051/tsm-revenue20261122.htm"
        monthly["reported_monthly_revenue"] = ["schema_version": "sec-tsm-monthly-revenue-v1", "currency": "TWD",
                                                "source_sha256": String(repeating: "a", count: 64), "retrieved_at": "2026-11-22T15:05:00Z",
                                                "current": ["period_end": "2026-10-31", "amount_thousands": "12345"],
                                                "prior": ["period_end": "2025-10-31", "amount_thousands": "10000"]] as [String: Any]
        let unclassified = item("TSM", tsm, 52, form: "6-K", published: "2026-11-22T15:00:00Z")
        await store.observe(receipt([monthly, unclassified], symbols: tsmIssuer), scope: tsmScope)
        check(center.added.count == 2 && center.added.last?.title == "TSM · Monthly revenue report (6-K)", "the monthly topic delivers only a verified monthly filing")
        check(center.added.last.flatMap { FilingAlert.listedReport(from: $0.userInfo) }?.eventID == monthly["event_id"] as? String,
              "the monthly notification opens the exact 6-K")

        let listing = SECListing(symbol: "TSM", name: company("TSM").name, cik: tsm, exchange: "NYSE")
        let matched = SECListingDetailReceipt.Filing(form: "6-K", accession: "0001046179-26-000051", filedAt: "2026-11-22",
                                                    documentUrl: monthly["source_url"] as! String)
        let other = SECListingDetailReceipt.Filing(form: "6-K", accession: "0001046179-26-000052", filedAt: "2026-11-22",
            documentUrl: "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000052/other.htm")
        func exact(_ filings: [SECListingDetailReceipt.Filing], checked: String, followed: String = "2026-11-20T11:00:00Z") -> SECListingWatchReceipt {
            .init(schemaVersion: "sec-listing-watch-v1", results: [
                .init(listing: listing, followedAt: followed, filingsRetrievedAt: checked, status: .watching, filings: filings),
            ])
        }
        let firstTime = now.addingTimeInterval(-2 * 86_400)
        let initial = exact([], checked: "2026-11-21T10:00:00Z")
        let checked = exact([matched, other], checked: "2026-11-23T10:00:00Z")
        try! initial.validate(now: firstTime)
        try! checked.validate(now: now)
        let subscribed = scope([])
        let baseline = FilingAlert.planListed(initial, origin: subscribed.origin, baseline: nil, now: firstTime).baseline
        let evidence = FilingAlert.monthlyEvidence(in: receipt([monthly, unclassified], symbols: tsmIssuer), now: now)
        check(evidence.count == 1, "the exact alert can use only a verified issuer-monitor report")
        let waiting = FilingAlert.planListed(checked, origin: subscribed.origin, baseline: baseline, now: now)
        check(waiting.deliver.isEmpty && waiting.baseline.entries.isEmpty, "a 6-K label alone cannot qualify a monthly alert")
        let resolved = FilingAlert.planListed(checked, origin: subscribed.origin, baseline: waiting.baseline,
                                              now: now, monthlyEvidence: evidence)
        check(resolved.deliver.count == 1 && resolved.deliver[0].kind == .monthlyRevenue
              && resolved.deliver[0].eventID == monthly["event_id"] as? String,
              "verified monthly evidence can arrive after an unchanged exact-listing check")
        let exactNotice = FilingAlert.notice(for: resolved.deliver[0])
        check(FilingAlert.listedReport(from: exactNotice.userInfo)?.source?.absoluteString == matched.documentUrl,
              "a portfolio-only follow opens the exact checked TSMC report")
        let monthlyReport = FilingAlert.listedReport(from: exactNotice.userInfo)!
        let monthlyWatch = receipt([monthly, unclassified], symbols: tsmIssuer)
        let verified = monthlyReport.monthlyRevenue(in: monthlyWatch, now: now)
        check(verified?.currentTWD == 12_345_000 && verified?.priorTWD == 10_000_000 && verified?.change == Decimal(string: "0.2345"),
              "the notification reader keeps the exact month and reported comparison")
        check(monthlyReport.monthlyRevenue(in: nil, now: now) == nil, "the link alone cannot prove figures")
        check(monthlyReport.monthlyRevenue(in: receipt([unclassified], symbols: tsmIssuer), now: now) == nil,
              "other accessions never fill in a monthly figure")
        let otherDocument = FilingAlert.ListedReport(listing: listing, accession: matched.accession, form: matched.form,
            filedAt: "2026-11-21", documentURL: matched.documentUrl.replacingOccurrences(of: "20261122.htm", with: "20261121.htm"))
        check(otherDocument.valid && otherDocument.monthlyRevenue(in: monthlyWatch, now: now) == nil,
              "another document inside the same accession never supplies a figure")
        let historyOnly: [String: Any] = [
            "schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-23T11:55:00Z", "status": "active",
            "issuers": [["cik": tsm, "symbols": ["TSM"], "state": "quiet", "checked_at": "2026-11-23T11:55:00Z"]],
            "items": [], "tsm_monthly_revenue_history": [monthly]
        ]
        func archived(_ payload: [String: Any]) -> OwnerFilingWatch {
            let decoded = try! ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: payload))
            try! decoded.validate(companies: directory, now: now)
            return decoded
        }
        check(monthlyReport.monthlyRevenue(in: archived(historyOnly), now: now) == verified,
              "the reader restores exact figures from the retained monthly history after the feed rolls over")
        var conflicting = monthly
        var wrongAmount = conflicting["reported_monthly_revenue"] as! [String: Any]
        wrongAmount["current"] = ["period_end": "2026-10-31", "amount_thousands": "12346"]
        conflicting["reported_monthly_revenue"] = wrongAmount
        var ambiguous = historyOnly
        ambiguous["items"] = [conflicting]
        check(monthlyReport.monthlyRevenue(in: archived(ambiguous), now: now) == nil,
              "conflicting copies of the same release do not supply a figure")

        let statement = FilingAlert.ListedReport(listing: .init(symbol: "AAPL", name: "Apple", cik: apple, exchange: "Nasdaq"),
            accession: "\(apple)-26-000073", form: "10-Q", filedAt: "2026-11-21",
            documentURL: "https://www.sec.gov/Archives/edgar/data/320193/000032019326000073/filing.htm")
        let amendment = FilingAlert.ListedReport(listing: statement.listing, accession: statement.accession, form: "10-Q/A",
            filedAt: statement.filedAt, documentURL: statement.documentURL)
        check(amendment.canOpen && !amendment.valid && FilingAlert.listedReport(from: amendment.userInfo) == nil,
              "an exact amendment opens from portfolio research without becoming a notification target")
        let invalidAmendment = FilingAlert.ListedReport(listing: statement.listing, accession: statement.accession, form: "10-Q/A",
            filedAt: statement.filedAt, documentURL: statement.documentURL.replacingOccurrences(of: "/320193/", with: "/123456/"))
        check(!invalidAmendment.canOpen, "an amendment from a different issuer cannot open")
        let foreign = FilingAlert.ListedReport(listing: .init(symbol: "TSM", name: "Taiwan Semiconductor", cik: "0001046179", exchange: "NYSE"),
            accession: "0001046179-26-000073", form: "6-K", filedAt: "2026-11-21",
            documentURL: "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000073/filing.htm")
        check(foreign.canOpen && !foreign.valid && FilingAlert.listedReport(from: foreign.userInfo) == nil,
              "a general 6-K opens from followed filings without enabling 6-K notifications")
        check(foreign.monthlyRevenue(in: archived(historyOnly), now: now) == nil,
              "a general 6-K cannot display another filing’s monthly revenue")
        let unrelatedForm = FilingAlert.ListedReport(listing: foreign.listing, accession: foreign.accession, form: "S-1",
            filedAt: foreign.filedAt, documentURL: foreign.documentURL)
        check(!unrelatedForm.canOpen, "a form outside the followed watch cannot use the watched filing route")
        func observed(source: String, status: OwnerFilingWatch.Item.Status = .filingAvailable) -> OwnerFilingWatch.Item {
            .init(symbol: "AAPL", eventId: statement.eventID, form: statement.form, publishedAt: "2026-11-22T02:10:00Z",
                  sourceUrl: source, status: status, versionId: nil)
        }
        check(FilingAlert.periodicReport(for: observed(source: statement.documentURL), listing: statement.listing) == statement,
              "a periodic notice from the issuer watch opens the exact original statement")
        let indexOnly = statement.documentURL.replacingOccurrences(of: "filing.htm", with: "\(statement.accession)-index.html")
        check(FilingAlert.periodicReport(for: observed(source: indexOnly), listing: statement.listing) == nil,
              "an index-only notice keeps its existing route")
        check(FilingAlert.periodicReport(for: observed(source: statement.documentURL, status: .ready), listing: statement.listing) == nil,
              "ready briefs keep their original reader")
        check(FilingAlert.originalReport(for: observed(source: statement.documentURL, status: .running), listing: statement.listing, now: now) == statement,
              "an in-progress filing keeps its verified original document")
        let differentIssuer = SECListing(symbol: "AAPL", name: "Apple", cik: "0001045810", exchange: "Nasdaq")
        check(FilingAlert.originalReport(for: observed(source: statement.documentURL), listing: differentIssuer, now: now) == nil,
              "an identical ticker does not validate another issuer's original document")
        let nextAccession = statement.documentURL.replacingOccurrences(of: "000032019326000073", with: "000032019326000074")
        check(FilingAlert.originalReport(for: observed(source: nextAccession), listing: statement.listing, now: now) == nil,
              "a mismatched accession does not supply an original document for restoration")
        var ready = item("AAPL", apple, 73, published: "2026-11-22T02:10:00Z")
        let version = "research:" + String(repeating: "a", count: 64)
        ready["status"] = "ready"
        ready["version_id"] = version
        check(statement.readyBrief(in: receipt([ready]), now: now)?.versionId == version,
              "an Eastern filing date matches a timestamp after UTC midnight")
        check(statement.readyBrief(in: receipt([ready], status: "check_failed"), now: now)?.versionId == version,
              "a later monitor failure does not remove the retained ready brief for that filing")
        check(statement.readyBrief(in: receipt([item("AAPL", apple, 73)]), now: now) == nil,
              "metadata without a ready version cannot open a brief")
        var anotherFiling = item("AAPL", apple, 74, published: "2026-11-22T02:10:00Z")
        anotherFiling["status"] = "ready"
        anotherFiling["version_id"] = version
        check(statement.readyBrief(in: receipt([anotherFiling]), now: now) == nil, "another accession cannot open a brief")
        for (field, wrong) in [("source_url", statement.documentURL.replacingOccurrences(of: "filing.htm", with: "other.htm")),
                               ("form", "10-K"), ("published_at", "2026-11-22")] {
            var mismatch = ready
            mismatch[field] = wrong
            check(statement.readyBrief(in: receipt([mismatch]), now: now) == nil, "a different filing \(field) cannot open a brief")
        }
        var notified = resolved.baseline
        notified.entries[0].state = .sent
        check(FilingAlert.planListed(checked, origin: subscribed.origin, baseline: notified, now: now,
                                     monthlyEvidence: evidence).deliver.isEmpty, "the same accession across watches stays deduplicated")
        let initiallyVisible = FilingAlert.planListed(checked, origin: subscribed.origin, baseline: nil, now: now).baseline
        check(FilingAlert.planListed(checked, origin: subscribed.origin, baseline: initiallyVisible, now: now,
                                    monthlyEvidence: evidence).deliver.isEmpty, "late evidence never announces the first exact snapshot")
        let disabledBaseline = FilingAlert.planListed(checked, origin: subscribed.origin, baseline: baseline, now: now,
                                                       topics: [.annualReport]).baseline
        check(FilingAlert.planListed(checked, origin: subscribed.origin, baseline: disabledBaseline, now: now,
                                     monthlyEvidence: evidence).deliver.isEmpty, "files first observed with the monthly topic off stay quiet")
        let refollow = exact([matched], checked: "2026-11-23T11:40:00Z", followed: "2026-11-23T11:30:00Z")
        check(FilingAlert.planListed(refollow, origin: subscribed.origin, baseline: baseline, now: now,
                                     monthlyEvidence: evidence).deliver.isEmpty, "a later subscription gets its own quiet baseline")
    }
}
