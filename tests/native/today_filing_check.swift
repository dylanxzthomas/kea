// Today's latest-filing selection, session binding and read spacing.
// Authored fictional values only; no network, model, credential or real filing.
@main struct TodayFilingCheck {
    static func main() throws {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        let now = ISO8601DateFormatter().date(from: "2026-11-01T12:00:00Z")!
        func item(_ symbol: String, _ cik: String, _ seq: String, form: String = "8-K", published: String, status: String,
                  revenue: Bool, ready: Bool = false) -> [String: Any] {
            let acc = "\(cik)-26-\(seq)", path = acc.replacingOccurrences(of: "-", with: "")
            var x: [String: Any] = ["symbol": symbol, "event_id": "sec:\(cik):\(acc)", "form": form, "published_at": published,
                                    "source_url": "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(path)/\(acc)-index.htm",
                                    "status": status, "version_id": ready ? "research:" + String(repeating: String(seq.suffix(1)), count: 64) : NSNull()]
            if revenue {
                x["reported_revenue"] = ["schema_version": "sec-earnings-revenue-v1",
                                         "exhibit_url": "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(path)/ex991.htm",
                                         "source_sha256": String(repeating: "ab", count: 32), "retrieved_at": "2026-10-31T00:00:00Z", "currency": "USD",
                                         "current": ["period_end": "2026-09-27", "amount_millions": "102466"],
                                         "prior": ["period_end": "2025-09-27", "amount_millions": "94930"]]
            }
            return x
        }
        let issuers: [[String: Any]] = [["cik": "0000320193", "symbols": ["AAPL"], "state": "watching", "checked_at": NSNull()],
                                        ["cik": "0001045810", "symbols": ["NVDA"], "state": "watching", "checked_at": NSNull()]]
        func watch(_ items: [[String: Any]], issuers watched: [[String: Any]]? = nil) throws -> OwnerFilingWatch {
            let object: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-01T11:00:00Z", "next_check_at": NSNull(),
                                         "status": "active", "budget_status": NSNull(), "issuers": watched ?? issuers, "items": items]
            let w = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: object))
            try w.validate(companies: ResearchCompany.initial, now: now)
            return w
        }
        let session = UUID(), other = UUID()
        func select(_ w: OwnerFilingWatch, companies: [ResearchCompany] = ResearchCompany.initial,
                    followed: [ResearchCompany] = ResearchCompany.initial) -> TodayFiling? {
            TodayFiling.highlights(from: w, companies: companies, followed: followed, session: session, readAt: now).first
        }
        let ready = item("NVDA", "0001045810", "000011", form: "10-Q", published: "2026-10-20T20:00:00Z", status: "ready", revenue: false, ready: true)
        let release = item("AAPL", "0000320193", "000101", published: "2026-10-30T20:30:00Z", status: "queued", revenue: true)
        let plain = item("AAPL", "0000320193", "000102", published: "2026-10-31T20:00:00Z", status: "filing_available", revenue: false)

        // With both issuers followed, keep the filing priority used by Updates.
        let both = try watch([release, ready])
        let lead = select(both)
        check(lead?.item.id == both.lead(now: now)?.id && lead?.item.symbol == "AAPL", "Today shows the same lead Updates features")
        check(lead?.company == ResearchCompany.initial.first { $0.symbol == "AAPL" }, "company comes from the authenticated registry")
        if case .quarter(let revenue)? = lead?.figure {
            check(revenue.current.amountMillions == Decimal(102466) && revenue.prior.amountMillions == Decimal(94930), "verified revenue keeps its exact reported amounts")
            check(revenue.current.periodEnd == "2026-09-27", "verified revenue keeps its reported period")
        } else { check(false, "a verified release carries its reported change") }
        check(lead?.item.publishedAt == "2026-10-30T20:30:00Z", "the filing keeps its original publication time")
        check(lead?.item.sourceUrl.hasPrefix("https://www.sec.gov/Archives/edgar/data/320193/") == true, "the filing keeps its SEC source")

        let onlyReady = select(try watch([ready, plain]))
        check(onlyReady?.item.symbol == "NVDA" && onlyReady?.item.status == .ready, "a newer filing without a verified figure does not displace the ready brief")
        check(onlyReady?.figure == nil, "no figure is shown when none verified")
        check(select(try watch([plain]))?.item.status == .filingAvailable, "use a labeled original notice when it is the only update")
        check(select(try watch([])) == nil, "empty receipt: no card")

        // A figure that fails verification is never shown, and cannot make a pending filing lead.
        let amended = item("AAPL", "0000320193", "000103", form: "8-K/A", published: "2026-10-31T00:00:00Z", status: "queued", revenue: true)
        check(select(try watch([amended]))?.figure == nil, "unverified figure on a pending filing never becomes a reported result")
        check(select(try watch([amended, ready]))?.item.symbol == "NVDA", "unverified figure does not displace the ready brief")

        // The issuer must be in the registry passed at selection time.
        check(select(both, companies: ResearchCompany.initial.filter { $0.symbol != "AAPL" })?.item.symbol == "NVDA",
              "exclude the filing outside the registry")
        let foreign = ResearchCompany.initial.map { $0.symbol == "AAPL" ? ResearchCompany(symbol: "AAPL", name: $0.name, cik: "0000000001") : $0 }
        check(select(both, companies: foreign)?.item.symbol == "NVDA", "exclude the registry issuer mismatch")
        let apple = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
        let nvidia = ResearchCompany.initial.first { $0.symbol == "NVDA" }!
        check(select(both, followed: [nvidia])?.item.symbol == "NVDA", "a newer unfollowed company does not take over Today")
        check(select(both, followed: []) == nil, "a saved empty watchlist gets no filing")
        let releaseID = select(both, followed: [apple])!.item.id
        check(both.filingUpdate(symbol: "AAPL", eventID: releaseID, now: now)?.id == releaseID, "open the exact retained filing")
        check(both.filingUpdate(symbol: "NVDA", eventID: releaseID, now: now) == nil, "event and ticker must both match")
        check(both.filingUpdate(symbol: "AAPL", eventID: "unavailable", now: now) == nil, "never switch to a different filing if the chosen one is gone")

        let alphabet = ResearchCompany.initial.first { $0.symbol == "GOOGL" }!
        let issuer: [String: Any] = ["cik": alphabet.cik, "symbols": ["GOOG"], "state": "quiet", "checked_at": NSNull()]
        let googleNotice = item("GOOG", alphabet.cik, "000201", form: "10-Q", published: "2026-10-31", status: "filing_available", revenue: false)
        let google = try watch([googleNotice], issuers: [issuer])
        check(select(google, followed: [alphabet])?.item.symbol == "GOOG", "the second share class follows the same registered SEC issuer")

        let combined = try watch([plain, release, ready, googleNotice], issuers: issuers + [issuer])
        let followed = [apple, nvidia, alphabet, ResearchCompany.initial.first { $0.symbol == "GOOG" }!]
        let highlights = TodayFiling.highlights(from: combined, companies: ResearchCompany.initial, followed: followed,
                                                session: session, readAt: now)
        check(highlights.map(\.item.symbol) == ["AAPL", "NVDA", "GOOG"], "one ranked event per followed issuer, even with two share classes")
        check(highlights.map(\.item.id) == [releaseID, onlyReady!.item.id, select(google)!.item.id],
              "each highlight has its own exact original event")

        // Session binding.
        check(lead?.isCurrent(connected: true, session: session) == true, "the session that read it may show it")
        check(lead?.isCurrent(connected: true, session: other) == false, "another session never shows it")
        check(lead?.isCurrent(connected: false, session: session) == false, "a disconnected desk never shows it")

        // Read spacing.
        var policy = TodayFilingReadPolicy()
        check(policy.shouldRead(visible: true, connected: true, session: session, now: now), "first visible connected Today reads")
        check(!policy.shouldRead(visible: false, connected: true, session: session, now: now), "Today off screen does not read")
        check(!policy.shouldRead(visible: true, connected: false, session: session, now: now), "a disconnected desk does not read")
        check(!policy.shouldRead(visible: true, connected: false, session: session, now: now, explicit: true), "a pull does not read while disconnected")
        policy.began(session: session, at: now)
        check(!policy.shouldRead(visible: true, connected: true, session: session, now: now), "unchanged screen does not read again")
        check(!policy.shouldRead(visible: true, connected: true, session: session, now: now.addingTimeInterval(119)), "a quick return to Today does not read again")
        check(policy.delay(session: session, now: now.addingTimeInterval(119)) == 1, "a quick return sleeps only until the existing check is due")
        check(policy.delay(session: session, now: now.addingTimeInterval(120)) == 0, "the check is due when its existing interval elapses")
        check(policy.delay(session: other, now: now) == 0, "another session does not inherit the previous check delay")
        check(policy.delay(session: session, now: now.addingTimeInterval(-1)) == 0, "a clock correction does not extend the delay")
        check(policy.shouldRead(visible: true, connected: true, session: session, now: now.addingTimeInterval(120)), "a return after the spacing reads")
        check(policy.shouldRead(visible: true, connected: true, session: session, now: now.addingTimeInterval(5), explicit: true), "a pull to refresh reads now")
        check(policy.shouldRead(visible: false, connected: true, session: session, now: now.addingTimeInterval(5), explicit: true), "a pull reads even as Today leaves the screen")
        check(policy.shouldRead(visible: true, connected: true, session: other, now: now.addingTimeInterval(1)), "a new session reads immediately")
        check(policy.shouldRead(visible: true, connected: true, session: session, now: now.addingTimeInterval(-10)), "a clock set backwards does not block the next read")
        policy.reset()
        check(policy.shouldRead(visible: true, connected: true, session: session, now: now), "after a disconnect the next connection reads")

        print("Today filing checks: \(passed) passed. Authored values only.")
    }
}
