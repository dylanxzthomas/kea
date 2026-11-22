import Foundation

// What changed card selection. Authored fictional values only; no network, model or credential.
@main struct UpdatesLeadCheck {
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
        func issuer(_ cik: String, _ symbol: String, _ state: String = "watching", checked: Bool = false) -> [String: Any] {
            ["cik": cik, "symbols": [symbol], "state": state,
             "checked_at": checked ? "2026-11-01T10:59:59Z" : NSNull()]
        }
        func watch(_ items: [[String: Any]], issuers: [[String: Any]]? = nil) throws -> OwnerFilingWatch {
            let object: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-01T11:00:00Z", "next_check_at": NSNull(),
                                         "status": "active", "budget_status": NSNull(),
                                         "issuers": issuers ?? [issuer("0000320193", "AAPL"), issuer("0001652044", "GOOG"),
                                                                issuer("0001045810", "NVDA")],
                                         "items": items]
            let w = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: object))
            try w.validate(companies: ResearchCompany.initial, now: now)
            return w
        }
        let readyOld = item("NVDA", "0001045810", "000011", published: "2026-10-20T20:00:00Z", status: "ready", revenue: false, ready: true)
        let aaplQueued = item("AAPL", "0000320193", "000101", published: "2026-10-30T20:30:00Z", status: "queued", revenue: true)
        let aaplFailed = item("AAPL", "0000320193", "000102", published: "2026-10-30T20:30:00Z", status: "failed", revenue: true)
        let pendingPlain = item("GOOG", "0001652044", "000090", published: "2026-10-31T20:00:00Z", status: "running", revenue: false)

        // A newer verified release leads while its brief is queued or failed; the ready brief stays in the list.
        let w1 = try watch([aaplQueued, readyOld])
        check(w1.lead(now: now)?.symbol == "AAPL" && w1.lead(now: now)?.status == .queued, "newer verified queued release leads")
        check(w1.newestReady?.symbol == "NVDA", "older ready brief still available")
        check(try watch([aaplFailed, readyOld]).lead(now: now)?.status == .failed, "failed brief with verified release still leads")
        // A newer filing without a verified figure never displaces the ready brief.
        check(try watch([pendingPlain, readyOld]).lead(now: now)?.symbol == "NVDA", "unqualified pending filing does not lead")
        // An older verified release does not displace a newer ready brief.
        let readyNew = item("NVDA", "0001045810", "000012", published: "2026-10-31T21:00:00Z", status: "ready", revenue: false, ready: true)
        check(try watch([readyNew, aaplQueued]).lead(now: now)?.symbol == "NVDA", "newer ready brief keeps the card")
        check(try watch([readyOld, aaplQueued, readyNew]).lead(now: now)?.versionId == readyNew["version_id"] as? String,
              "newest ready is chosen by time when wire items arrive out of order")
        // Equal publication time keeps the ready brief.
        let readySame = item("NVDA", "0001045810", "000013", published: "2026-10-30T20:30:00Z", status: "ready", revenue: false, ready: true)
        check(try watch([aaplQueued, readySame]).lead(now: now)?.symbol == "NVDA", "tie keeps the ready brief")
        // Invalid figure (wrong form) cannot lead.
        let aaplAmended = item("AAPL", "0000320193", "000103", form: "8-K/A", published: "2026-10-31T00:00:00Z", status: "queued", revenue: true)
        check(try watch([aaplAmended, readyOld]).lead(now: now)?.symbol == "NVDA", "figure failing verification does not lead")
        // No ready brief: the verified release leads; nothing qualifies: no card.
        check(try watch([aaplQueued]).lead(now: now)?.symbol == "AAPL", "verified release leads with no ready brief")
        check(try watch([pendingPlain]).lead(now: now) == nil, "no ready brief and no verified figure: no card")
        check(try watch([]).lead(now: now) == nil, "empty receipt: no card")
        let appleQuiet = issuer("0000320193", "AAPL", "quiet", checked: true)
        let nvidiaQuiet = issuer("0001045810", "NVDA", "quiet", checked: true)
        let quietWithEarlierBrief = try watch([readyOld], issuers: [appleQuiet, nvidiaQuiet])
        check(quietWithEarlierBrief.latestCheckWasQuiet && quietWithEarlierBrief.newestReady != nil,
              "a verified quiet check can still show an earlier brief")
        check(try !watch([], issuers: []).latestCheckWasQuiet, "empty coverage is not a verified quiet check")
        check(try !watch([], issuers: [appleQuiet, issuer("0001045810", "NVDA", "quiet")]).latestCheckWasQuiet,
              "an unverified issuer cannot be used to call a check quiet")
        check(try !watch([], issuers: [appleQuiet, issuer("0001045810", "NVDA", "no_eligible_filing", checked: true)]).latestCheckWasQuiet,
              "new filings outside brief coverage still count as a change")

        print("Updates lead checks: \(passed) passed. Authored values only.")
    }
}
