// Portfolio → What changed (CLAUDE-90): holdings scope from the selected accounts or manual portfolio,
// up to three disclosures with one per issuer, verified changes first, exact wider listings, quiet and
// disconnected states, and the exact navigation target. Test values and bundled receipts only. No network.
@main struct PortfolioChangesCheck {
    @MainActor static func main() async throws {
        var passed = 0
        func check(_ condition: Bool, _ name: String) { precondition(condition, "FAIL: \(name)"); passed += 1 }
        let now = ISO8601DateFormatter().date(from: "2026-11-01T12:00:00Z")!
        let session = UUID()
        let directory = ResearchCompany.initial
        func company(_ symbol: String) -> ResearchCompany { directory.first { $0.symbol == symbol }! }
        let apple = company("AAPL"), nvidia = company("NVDA"), goog = company("GOOG"), googl = company("GOOGL")

        func item(_ symbol: String, _ cik: String, _ seq: String, form: String = "8-K", published: String, status: String,
                  revenue: Bool = false, ready: Bool = false) -> [String: Any] {
            let accession = "\(cik)-26-\(seq)", path = accession.replacingOccurrences(of: "-", with: "")
            var value: [String: Any] = ["symbol": symbol, "event_id": "sec:\(cik):\(accession)", "form": form, "published_at": published,
                                        "source_url": "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(path)/\(accession)-index.htm",
                                        "status": status, "version_id": ready ? "research:" + String(repeating: String(seq.suffix(1)), count: 64) : NSNull()]
            if revenue {
                value["reported_revenue"] = ["schema_version": "sec-earnings-revenue-v1",
                                             "exhibit_url": "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(path)/ex991.htm",
                                             "source_sha256": String(repeating: "ab", count: 32), "retrieved_at": "2026-10-31T00:00:00Z", "currency": "USD",
                                             "current": ["period_end": "2026-09-27", "amount_millions": "102466"],
                                             "prior": ["period_end": "2025-09-27", "amount_millions": "94930"]]
            }
            return value
        }
        let issuers: [[String: Any]] = [
            ["cik": apple.cik, "symbols": ["AAPL"], "state": "watching", "checked_at": NSNull()],
            ["cik": nvidia.cik, "symbols": ["NVDA"], "state": "watching", "checked_at": NSNull()],
            ["cik": goog.cik, "symbols": ["GOOG", "GOOGL"], "state": "watching", "checked_at": NSNull()],
            ["cik": company("TSLA").cik, "symbols": ["TSLA"], "state": "watching", "checked_at": NSNull()],
        ]
        func watch(_ items: [[String: Any]], checks: [[String: Any]]? = nil, nextCheckAt: String? = nil) throws -> OwnerFilingWatch {
            let object: [String: Any] = ["schema_version": "owner-filing-watch-v1", "last_checked_at": "2026-11-01T11:50:00Z",
                                         "next_check_at": nextCheckAt.map { $0 as Any } ?? NSNull(),
                                         "status": "active", "budget_status": NSNull(), "issuers": checks ?? issuers, "items": items]
            let value = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: object))
            try value.validate(companies: directory, now: now)
            return value
        }
        let release = item("AAPL", apple.cik, "000101", published: "2026-10-30T20:30:00Z", status: "queued", revenue: true)
        let ready = item("NVDA", nvidia.cik, "000011", form: "10-Q", published: "2026-10-20T20:00:00Z", status: "ready", ready: true)
        let googNotice = item("GOOG", goog.cik, "000201", form: "10-Q", published: "2026-10-31T21:00:00Z", status: "filing_available")
        let receipt = try watch([release, ready, googNotice])

        // MARK: Scope from exactly the selected linked accounts.
        func position(_ ticker: String, mic: String = "XNAS", kind: String = "stock") -> [String: Any] {
            ["id": UUID().uuidString.lowercased(), "kind": kind, "ticker": ticker, "name": ticker, "exchange": mic,
             "quantity": "10", "average_cost": "20", "currency": "USD"]
        }
        func accounts(_ groups: [[[String: Any]]]) throws -> [BrokeragePortfolioReceipt.Account] {
            let rows = groups.enumerated().map { index, positions -> [String: Any] in
                ["id": String(repeating: String(index), count: 64), "name": "Account \(index)", "positions_as_of": "2026-11-01T10:00:00Z",
                 "cash_as_of": NSNull(), "positions": positions, "cash": NSNull(), "unsupported_positions": 0]
            }
            let portfolio = try ResearchJSON.decoder.decode(BrokeragePortfolioReceipt.self, from: JSONSerialization.data(withJSONObject:
                ["schema_version": "brokerage-portfolio-v1", "status": "available", "source": "SnapTrade",
                 "retrieved_at": "2026-11-01T10:00:00Z", "accounts": rows]))
            try portfolio.validate(now: now)
            return portfolio.accounts
        }
        let linked = try accounts([[position("AAPL"), position("GOOGL"), position("PLTR")], [position("NVDA"), position("GOOG")]])
        let firstOnly = PortfolioChangesScope.linked([linked[0]], directory: directory)
        let secondOnly = PortfolioChangesScope.linked([linked[1]], directory: directory)
        let all = PortfolioChangesScope.linked(linked, directory: directory)
        check(firstOnly.companies.map(\.symbol) == ["AAPL", "GOOGL"] && firstOnly.listings.map(\.id) == ["PLTR@Nasdaq"], "only the selected account's holdings")
        check(firstOnly.expectedIssuers == ["PLTR@Nasdaq": "0001321655"], "an unambiguous included listing identifies the wider holding")
        let otherVenue = try accounts([[position("PLTR", mic: "XNYS")]])
        check(PortfolioChangesScope.linked(otherVenue, directory: directory).expectedIssuers.isEmpty,
              "the included issuer must also match the brokerage venue")
        check(secondOnly.companies.map(\.symbol).sorted() == ["GOOG", "NVDA"] && secondOnly.listings.isEmpty, "another account's holdings")
        check(Mirror(reflecting: all).children.map(\.label) == ["companies", "listings", "expectedIssuers"],
              "the research scope carries tickers and issuers only, never account IDs, quantities or balances")

        func reread(_ account: BrokeragePortfolioReceipt.Account, positions: [BrokeragePortfolioReceipt.Position]?,
                    connection: BrokeragePortfolioReceipt.Account.ConnectionStatus = .active) -> BrokeragePortfolioReceipt.Account {
            .init(id: account.id, name: account.name, positionsAsOf: account.positionsAsOf, cashAsOf: nil,
                  positions: positions, cash: nil, unsupportedPositions: 0, connectionStatus: connection)
        }
        var retained = LinkedHoldingsFilingScope()
        let failedFirst = reread(linked[0], positions: nil)
        let cold = retained.update([failedFirst, linked[1]], directory: directory)
        check(cold.retained == 0 && cold.unreadable == 1 && cold.scope == secondOnly, "no holdings are made up during the first partial read")
        _ = retained.update(linked, directory: directory)
        let partial = retained.update([failedFirst, linked[1]], directory: directory)
        check(partial.scope == all && partial.current == secondOnly && partial.retained == 1 && partial.unreadable == 1,
              "the old issuer scope stays visible but follow proposals use just checked positions")
        let selectedPartial = retained.snapshot([failedFirst], directory: directory)
        check(selectedPartial.scope == firstOnly && selectedPartial.current.isEmpty && selectedPartial.retentionNote != nil,
              "Portfolio’s selected partial account retains only that account’s filing scope and labels it")
        let selectedCurrent = retained.snapshot([linked[1]], directory: directory)
        check(selectedCurrent.scope == secondOnly && selectedCurrent.retentionNote == nil,
              "a different selected account does not display the partial account’s filings or warning")
        let retainedAccount = retained.choices.first { $0.id == linked[0].id }?.filings
        let currentAccount = retained.choices.first { $0.id == linked[1].id }?.filings
        check(retainedAccount?.scope == firstOnly && retainedAccount?.current.isEmpty == true && retainedAccount?.retained == 1,
              "an individual partial account retains its own stories without offering stale follow proposals")
        check(currentAccount?.scope == secondOnly && currentAccount?.current == secondOnly && currentAccount?.unreadable == 0,
              "a healthy selection excludes filings and sync warnings from the partial account")
        check(retained.update([failedFirst, linked[1]], directory: directory).scope == all, "a repeated partial result preserves the same issuers")
        let removed = retained.update([linked[1]], directory: directory)
        check(removed.scope == secondOnly && removed.accountCount == 1, "removing an account drops its previous issuers")
        check(retained.choices.map(\.id) == [linked[1].id], "a removed account is no longer selectable")
        check(retained.update([failedFirst, linked[1]], directory: directory).retained == 0, "a returning account cannot inherit the removed cache")
        _ = retained.update(linked, directory: directory)
        let disabled = reread(linked[0], positions: linked[0].positions, connection: .needsReconnect)
        check(retained.snapshot([reread(linked[0], positions: nil, connection: .disconnected)], directory: directory).scope.isEmpty,
              "a disconnected selection cannot carry forward the prior issuer scope even before retention is updated")
        check(retained.update([disabled, linked[1]], directory: directory).scope == secondOnly, "a disabled brokerage clears its earlier filing scope")
        check(retained.update([failedFirst, linked[1]], directory: directory).retained == 0, "a disabled account scope stays cleared")
        _ = retained.update(linked, directory: directory)
        let empty = reread(linked[0], positions: [])
        check(retained.update([empty, linked[1]], directory: directory).scope == secondOnly, "a confirmed empty account supersedes earlier holdings")
        check(retained.update([failedFirst, linked[1]], directory: directory).retained == 0, "old issuers do not reappear after confirmation")
        _ = retained.update(linked, directory: directory)
        let sameOtherAccount = reread(linked[1], positions: linked[0].positions)
        let overlapping = retained.update([failedFirst, sameOtherAccount], directory: directory)
        check(overlapping.scope == firstOnly && overlapping.current == firstOnly, "shared issuers and exact listings appear once across current and earlier scopes")
        let sharedScopes = LinkedHoldingsFilingStore()
        func brokerage(_ accounts: [BrokeragePortfolioReceipt.Account], status: BrokeragePortfolioReceipt.Status = .available) -> BrokeragePortfolioReceipt {
            .init(schemaVersion: "brokerage-portfolio-v1", status: status, source: "SnapTrade", retrievedAt: nil, accounts: accounts)
        }
        var sharedUpdates = 0
        let observation = sharedScopes.objectWillChange.sink { sharedUpdates += 1 }
        sharedScopes.accept(brokerage(linked), session: session, directory: directory)
        sharedScopes.accept(brokerage(linked), session: session, directory: directory)
        check(sharedUpdates == 1, "a repeated verified scope does not redraw filing readers")
        sharedScopes.accept(brokerage([failedFirst, linked[1]]), session: session, directory: directory)
        check(sharedUpdates == 2, "an account coverage change updates open filing readers")
        observation.cancel()
        check(sharedScopes.snapshot(in: session)?.combined.scope == all && sharedScopes.snapshot(in: session)?.combined.current == secondOnly,
              "a newly opened tab sees the current session’s retained and confirmed scopes")
        sharedScopes.accept(brokerage([], status: .unavailable), session: session, directory: directory)
        check(sharedScopes.snapshot(in: session)?.combined.scope == all, "a full read failure preserves the shared scope")
        let newSession = UUID()
        sharedScopes.discard(in: newSession)
        check(sharedScopes.snapshot(in: session)?.combined.scope == all, "late invalidation from another session cannot erase the active scope")
        sharedScopes.discard(in: session)
        check(sharedScopes.snapshot(in: session) == nil, "brokerage authentication rejection clears the verified scope immediately")
        sharedScopes.accept(brokerage([failedFirst, linked[1]]), session: session, directory: directory)
        check(sharedScopes.snapshot(in: session)?.combined.scope == secondOnly,
              "a later partial read cannot restore holdings from before the rejected brokerage credentials")
        sharedScopes.accept(brokerage([linked[1]]), session: session, directory: directory)
        check(sharedScopes.snapshot(in: session)?.accounts.map(\.id) == [linked[1].id],
              "an open account reader can tell removal from a same-name account still included in All accounts")
        check(sharedScopes.snapshot(in: newSession) == nil, "a different connection cannot read an earlier account")
        sharedScopes.accept(brokerage([failedFirst, linked[1]]), session: newSession, directory: directory)
        check(sharedScopes.snapshot(in: session) == nil && sharedScopes.snapshot(in: newSession)?.combined.scope == secondOnly,
              "a partial read on a new connection cannot inherit previous holdings for the same account ID")
        sharedScopes.reset(for: newSession)
        check(sharedScopes.snapshot(in: newSession)?.combined.scope == secondOnly, "session notification keeps a newly accepted snapshot")
        sharedScopes.reset(for: UUID())
        check(sharedScopes.snapshot(in: newSession) == nil, "a connection change clears the shared account read")

        let nvdaListing = HeldSECListing(symbol: "NVDA", exchange: "Nasdaq")
        let nvdaOtherVenue = HeldSECListing(symbol: "NVDA", exchange: "NYSE")
        let exact = PortfolioChangesScope.manualCompanies(symbols: ["AAPL"], listings: [nvdaListing],
            expectedIssuers: [nvdaListing.id: nvidia.cik], directory: directory)
        check(Set(exact.map(\.symbol)) == ["AAPL", "NVDA"], "a verified exact holding includes the same issuer research as a ticker-only holding")
        check(PortfolioChangesScope.manualCompanies(symbols: [], listings: [nvdaListing],
            expectedIssuers: [nvdaListing.id: apple.cik], directory: directory).isEmpty, "a different saved issuer never inherits the ticker’s figures")
        check(PortfolioChangesScope.manualCompanies(symbols: [], listings: [nvdaOtherVenue],
            expectedIssuers: [nvdaOtherVenue.id: nvidia.cik], directory: directory).isEmpty, "the venue must match the verified listing too")

        func select(_ scope: PortfolioChangesScope, watch: OwnerFilingWatch? = receipt, listed: [HeldSECFilingReceipt.Entry] = [],
                    listingWatch: SECListingWatchReceipt? = nil, retained: [HeldSECFilingReceipt.Entry] = [],
                    latestMaterialFirst: Bool = false) -> [PortfolioChange] {
            PortfolioChanges.select(watch: watch, directory: directory, scope: scope, listed: listed, listingWatch: listingWatch, retained: retained,
                                    session: session, readAt: now, latestMaterialFirst: latestMaterialFirst)
        }
        func symbols(_ changes: [PortfolioChange]) -> [String] {
            changes.map {
                switch $0.source {
                case .watch(let filing): filing.item.symbol
                case .listing(let listing, _): listing.symbol
                }
            }
        }

        // MARK: Filtered accounts, verified first, one per issuer.
        check(symbols(select(secondOnly)) == ["NVDA", "GOOG"], "the second account: its ready brief, then its notice; no Apple")
        check(symbols(select(firstOnly)) == ["AAPL", "GOOG"], "holding GOOGL surfaces the issuer's GOOG filing once")
        let both = select(all)
        check(symbols(both) == ["AAPL", "NVDA", "GOOG"] && both.map(\.isVerified) == [true, true, false], "verified change and ready brief lead the notice")
        check(Set(both.map(\.issuer)).count == both.count, "one disclosure per issuer")
        let included = [company("TSLA").cik, goog.cik, company("TSLA").cik, company("MSFT").cik]
        check(PortfolioChanges.previewSlots(checked: both, includedIssuers: included) == [.checked(0), .checked(1), .included(0)],
              "current verified checks lead the included report for another holding, then notices")
        check(PortfolioChanges.previewSlots(checked: [both[2]], includedIssuers: included) == [.included(0), .included(3), .checked(0)],
              "only one preview per issuer when checked notices and included reports overlap")
        check(PortfolioChanges.previewSlots(checked: [], includedIssuers: []) == [], "an empty portfolio has no preview")
        let chronological = select(all, latestMaterialFirst: true)
        check(symbols(chronological) == ["GOOG", "AAPL", "NVDA"], "a fresher dated material holding filing leads older verified highlights")
        let laterForApple = item("AAPL", apple.cik, "000102", form: "10-Q", published: "2026-10-31T20:00:00Z", status: "filing_available")
        let datedAppleFilings = try watch([release, laterForApple, ready, googNotice])
        check(select(all, watch: datedAppleFilings, latestMaterialFirst: true).first(where: { $0.issuer == apple.cik })?.day == "2026-10-31",
              "portfolio shows the issuer’s newer material filing before its older featured earnings")
        check(PortfolioChanges.latestSlots(checked: chronological, included: [(goog.cik, "2026-10-31", true), (apple.cik, "2026-10-29", true)])
              == [.included(0), .checked(1), .checked(2)], "same-day figures can enrich the lead and an older archive cannot duplicate a holding")
        let candidates = [(apple.cik, false, 1), (nvidia.cik, false, 3), (goog.cik, true, 0),
                          (apple.cik, true, 0), (goog.cik, false, 1), (company("TSLA").cik, false, 2)]
        check(PortfolioChanges.includedPreview(candidates) == [2, 3, 5],
              "verified figures lead in date order; a plain form and repeat issuers do not take a preview slot")
        check(PortfolioChanges.includedPreview([candidates[0], candidates[1]]) == [0],
              "a named filing can stand on its own when the holdings have no recent verified figures")
        let classes = PortfolioChangesScope(companies: [goog, googl], listings: [], expectedIssuers: [:])
        check(select(classes).count == 1, "two classes of one issuer count once")

        // MARK: Exact wider listings, newest notice first, within the window.
        let pltr = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
        func entry(_ listing: SECListing?, requested: String = "PLTR", exchange: String = "Nasdaq", status: String = "available",
                   filed: String = "2026-10-28", accession: String = "0001321655-26-000088", form: String = "8-K",
                   document: String = "release.htm", noticeKind: String? = "earnings_release",
                   stamp: String = "2026-11-01T09:00:00Z") throws -> HeldSECFilingReceipt.Entry {
            var filings: [[String: Any]] = []
            if status == "available", let listing {
                filings = [["form": form, "accession": accession, "filed_at": filed,
                            "notice_kind": form == "8-K" ? noticeKind.map { $0 as Any } ?? NSNull() : NSNull(),
                            "document_url": "https://www.sec.gov/Archives/edgar/data/\(UInt64(listing.cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/\(document)"]]
            }
            let object: [String: Any] = ["requested_symbol": requested, "exchange": exchange, "status": status,
                                         "listing": listing.map { ["symbol": $0.symbol, "name": $0.name, "cik": $0.cik, "exchange": $0.exchange] } ?? NSNull(),
                                         "filings_retrieved_at": status == "available" ? stamp : NSNull(), "filings": filings]
            return try ResearchJSON.decoder.decode(HeldSECFilingReceipt.Entry.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let listedChanges = select(firstOnly, listed: [try entry(pltr)])
        let watchedChecks = issuers.map { $0.merging(["state": "quiet", "checked_at": "2026-11-01T11:50:00Z"]) { _, newest in newest } }
        let checked = try watch([release, ready, googNotice], checks: watchedChecks)
        let partialDate = OwnerFilingCheckValidator.timestamp("2026-11-01T11:45:00Z")
        let sharedDate = OwnerFilingCheckValidator.timestamp("2026-11-01T11:50:00Z")
        let available = try entry(pltr, stamp: "2026-11-01T11:45:00Z")
        let microsoft = company("MSFT")
        let microsoftHolding = HeldSECListing(symbol: "MSFT", exchange: "Nasdaq")
        let directoryScope = PortfolioChangesScope(companies: [apple, microsoft], listings: [], expectedIssuers: [:])
        let expanded = PortfolioChanges.addingUncoveredDirectoryListings(directoryScope, watch: checked, listingWatch: nil, now: now)
        check(expanded.listings == [microsoftHolding] && expanded.expectedIssuers == [microsoftHolding.id: microsoft.cik],
              "a known directory holding outside the issuer monitor joins the exact lookup without rechecking Apple")
        let microsoftListing = SECListing(symbol: "MSFT", name: microsoft.name, cik: microsoft.cik, exchange: "Nasdaq")
        let microsoftCheck = try entry(microsoftListing, requested: "MSFT", filed: "2026-10-31", accession: "0000789019-26-000001",
                                       stamp: "2026-11-01T11:45:00Z")
        let gapCoverage = PortfolioChanges.filingCoverage(watch: checked, scope: expanded, listed: [], now: now)
        let checkedCoverage = PortfolioChanges.filingCoverage(watch: checked, scope: expanded, listed: [microsoftCheck], now: now)
        check(gapCoverage.missingSymbols == ["MSFT"] && gapCoverage.checkedThrough == nil
              && checkedCoverage.missingSymbols.isEmpty && checkedCoverage.checkedThrough == partialDate,
              "the exact check closes only that held issuer's coverage gap and keeps the oldest verification time")
        check(symbols(select(expanded, watch: checked, listed: [microsoftCheck], latestMaterialFirst: true)).contains("MSFT"),
              "the newly checked holding's exact filing joins the preview")
        check(PortfolioChanges.checkedThrough(watch: checked, scope: firstOnly, listed: [available], now: now) == partialDate,
              "mixed coverage uses the oldest check, even if the curated issuer was checked later")
        check(PortfolioChanges.checkedThrough(watch: checked, scope: secondOnly, listed: [available], now: now) == sharedDate,
              "a different account's older lookup does not affect current scope")
        check(PortfolioChanges.checkedThrough(watch: receipt, scope: firstOnly, listed: [available], now: now) == nil,
              "a watched issuer without a successful check cannot establish full coverage")
        check(PortfolioChanges.checkedThrough(watch: checked, scope: firstOnly, listed: [], now: now) == nil,
              "a missing wider listing cannot establish full coverage")
        let earlierListed = try entry(pltr)
        check(PortfolioChanges.checkedThrough(watch: checked, scope: firstOnly, listed: [earlierListed], now: now) == nil
              && !select(firstOnly, watch: checked, listed: [earlierListed]).isEmpty,
              "an old listing receipt stays readable without counting as current coverage")
        let futureListed = try entry(pltr, stamp: "2026-11-01T12:01:00Z")
        check(PortfolioChanges.checkedThrough(watch: checked, scope: firstOnly, listed: [futureListed], now: now) == nil,
              "a future instant cannot establish current coverage")
        let overdue = try watch([release, ready, googNotice], checks: watchedChecks, nextCheckAt: "2026-11-01T11:54:00Z")
        check(PortfolioChanges.checkedThrough(watch: overdue, scope: firstOnly, listed: [available], now: now) == nil,
              "an overdue issuer schedule cannot make the portfolio look current")
        let failedOne = try watch([release, ready, googNotice], checks: watchedChecks.map { issuer in
            issuer["cik"] as? String == apple.cik ? issuer.merging(["state": "check_failed"]) { _, newest in newest } : issuer
        })
        check(PortfolioChanges.checkedThrough(watch: failedOne, scope: firstOnly, listed: [available], now: now) == nil
              && PortfolioChanges.checkedThrough(watch: failedOne, scope: secondOnly, listed: [], now: now) == sharedDate,
              "a failed issuer with a retained timestamp affects only portfolios exposed to it")
        check(symbols(listedChanges) == ["AAPL", "GOOG", "PLTR"], "verified first, then notices newest first across both sources")
        if case .listing(let listing, let filing)? = listedChanges.last?.source {
            check(listing == pltr && listing.originalURL(filing.documentUrl, accession: filing.accession) != nil, "exact ticker, issuer, venue and original source")
        } else { check(false, "a wider listing's original filing") }
        check(select(firstOnly, watch: nil, listed: [try entry(pltr, filed: "2026-09-01")]).isEmpty, "an old filing is not news")
        check(select(firstOnly, watch: nil, listed: [try entry(pltr, filed: "2026-11-02")]).isEmpty, "a future filing is not news")
        check(select(secondOnly, watch: nil, listed: [try entry(pltr)]).isEmpty, "a listing outside the selected scope is ignored")
        check(select(firstOnly, watch: nil, listed: [try entry(nil, status: "unconfirmed")]).isEmpty, "an unconfirmed listing shows nothing")

        let quarter = try entry(pltr, form: "10-Q", document: "quarter.htm")
        let quarterFiling = quarter.filings[0]
        let wording = "Revenue rose during the fourth quarter due to higher test subscription demand."
        func listingWatch(document: String, status: String = "watching",
                          stamp: String = "2026-11-01T09:00:00Z", context: Bool = false,
                          figures: Bool = true, watched: SECListing = pltr,
                          details: SECListingDetailReceipt.Filing = quarterFiling) throws -> SECListingWatchReceipt {
            let filing: [String: Any] = ["form": details.form, "accession": details.accession,
                                          "filed_at": details.filedAt, "document_url": document]
            let wrapped: [String: Any] = ["schema_version": "sec-listing-watch-v1", "results": [[
                "listing": ["symbol": watched.symbol, "name": watched.name, "cik": watched.cik, "exchange": watched.exchange],
                "followed_at": "2026-10-27T10:00:00Z", "status": status, "filings_retrieved_at": stamp,
                "filings": [filing],
                "statement_preview": figures ? ["financials_retrieved_at": "2026-11-01T09:00:00Z", "comparison": [
                    "period_end": "2026-09-30", "period_start": "2026-07-01", "previous_end": "2025-09-30", "previous_start": "2025-07-01",
                    "filed_at": details.filedAt, "accession": details.accession, "form": details.form, "filing_url": details.documentUrl,
                    "metrics": [["id": "revenue", "label": "Revenue", "unit": "USD", "accounting_basis": "US GAAP", "current": "1000", "previous": "900"]]
                ]] as Any : NSNull(),
                "management_context": context ? ["schema_version": "sec-report-management-v1", "parser_version": "sec-mda-quoted-reasons/1",
                    "cik": watched.cik, "filing": filing, "retrieved_at": "2026-11-01T09:00:00Z", "source_sha256": String(repeating: "f", count: 64),
                    "notes": [["topic": "revenue", "text": wording, "truncated": false, "leading_omitted": false]]] as Any : NSNull()
            ]]]
            let value = try ResearchJSON.decoder.decode(SECListingWatchReceipt.self, from: JSONSerialization.data(withJSONObject: wrapped))
            try value.validate(now: now)
            return value
        }
        let figures = try listingWatch(document: quarterFiling.documentUrl)
        let appleListing = SECListing(symbol: apple.symbol, name: apple.name, cik: apple.cik, exchange: "Nasdaq")
        let appleReport = try entry(appleListing, requested: "AAPL", filed: "2026-10-31",
                                    accession: "0000320193-26-000110", form: "10-Q", document: "apple-quarter.htm").filings[0]
        let appleOnly = PortfolioChangesScope(companies: [apple], listings: [], expectedIssuers: [:])
        let freshApple = try listingWatch(document: appleReport.documentUrl, stamp: "2026-11-01T11:30:00Z",
                                          context: true, watched: appleListing, details: appleReport)
        let curatedChange = select(appleOnly, watch: nil, listingWatch: freshApple).first
        check(curatedChange?.amounts.first?.current == 1000 && curatedChange?.managementNote?.text == wording,
              "a subscribed directory company uses figures and management notes from its exact watch")
        check(select(appleOnly, listingWatch: freshApple).count == 1 &&
              select(appleOnly, listingWatch: freshApple).first?.day == appleReport.filedAt,
              "the newer verified exact filing replaces the older issuer highlight")
        let earlierApple = try entry(appleListing, requested: "AAPL", filed: "2026-10-29",
                                      accession: "0000320193-26-000109", form: "10-Q", document: "earlier-quarter.htm").filings[0]
        let olderFigures = try listingWatch(document: earlierApple.documentUrl, watched: appleListing, details: earlierApple)
        let pending = select(appleOnly, watch: datedAppleFilings, listingWatch: olderFigures, latestMaterialFirst: true)
        check(pending.count == 1 && pending.first?.day == "2026-10-31" && pending.first?.isVerified == false,
              "a newer material issuer notice leads the exact watch’s older figures")
        let lateNotice = item("AAPL", apple.cik, "000103", form: "10-Q", published: "2026-11-01T02:00:00Z", status: "filing_available")
        let lateReceipt = try watch([lateNotice])
        check(select(appleOnly, watch: lateReceipt, latestMaterialFirst: true).first?.day == "2026-10-31",
              "after-hours acceptance uses the SEC filing’s Eastern calendar day")
        check(PortfolioChanges.checkedThrough(watch: nil, scope: appleOnly, listed: [], listingWatch: freshApple, now: now)
                == OwnerFilingCheckValidator.timestamp("2026-11-01T11:30:00Z"),
              "a recent exact receipt covers a directory issuer when its broad watch has no check")
        let retainedApple = try listingWatch(document: appleReport.documentUrl, status: "unavailable",
                                             watched: appleListing, details: appleReport)
        check(select(appleOnly, watch: nil, listingWatch: retainedApple).first?.isVerified == true &&
              PortfolioChanges.checkedThrough(watch: nil, scope: appleOnly, listed: [], listingWatch: retainedApple, now: now) == nil,
              "retained directory figures survive an outage while coverage waits for a fresh check")
        check(select(secondOnly, watch: nil, listingWatch: freshApple).isEmpty,
              "an exact curated follow cannot show up in a portfolio without that holding")
        let verified = select(firstOnly, listed: [quarter], listingWatch: figures)
        check(symbols(verified) == ["AAPL", "PLTR", "GOOG"] && verified[1].amounts.first?.current == 1000,
              "a verified wider statement carries exact numbers and precedes ordinary notices")
        let otherDocument = try listingWatch(document: quarterFiling.documentUrl.replacingOccurrences(of: "quarter.htm", with: "other.htm"))
        check(select(firstOnly, watch: nil, listed: [quarter], listingWatch: otherDocument).first?.isVerified == false,
              "differing SEC documents stay as plain notices")
        check(select(secondOnly, watch: nil, listed: [quarter], listingWatch: figures).isEmpty,
              "wider statement figures do not cross the selected account boundary")
        let manual = PortfolioChangesScope(companies: [], listings: [HeldSECListing(symbol: "PLTR", exchange: "Nasdaq")],
                                           expectedIssuers: ["PLTR@Nasdaq": "0000000001"])
        check(select(manual, watch: nil, listed: [try entry(pltr)]).isEmpty, "a manual holding's saved issuer must match")
        check(PortfolioChanges.checkedThrough(watch: nil, scope: manual, listed: [available]) == nil,
              "another issuer's check cannot mark a saved holding as current")
        let fresh = try listingWatch(document: quarterFiling.documentUrl, stamp: "2026-11-01T11:30:00Z")
        let prior = try listingWatch(document: quarterFiling.documentUrl, status: "unavailable")
        let invalidated = try listingWatch(document: quarterFiling.documentUrl, status: "unconfirmed")
        let absent = try entry(nil, status: "unavailable")
        let unconfirmed = try entry(nil, status: "unconfirmed")
        let listedOnly = PortfolioChangesScope(companies: [], listings: firstOnly.listings, expectedIssuers: firstOnly.expectedIssuers)
        let unknown = PortfolioChangesScope(companies: [], listings: firstOnly.listings, expectedIssuers: [:])
        let reasonOnly = try listingWatch(document: quarterFiling.documentUrl, stamp: "2026-11-01T11:30:00Z",
                                          context: true, figures: false)
        let driver = select(listedOnly, watch: nil, listingWatch: reasonOnly).first
        check(driver?.isVerified == true && driver?.managementNote?.text == wording && driver?.amounts.isEmpty == true,
              "an original attributed quote can explain a held filing even while verified figures are unavailable")
        let wrongSource = try listingWatch(document: quarterFiling.documentUrl.replacingOccurrences(of: "quarter.htm", with: "other.htm"),
                                           context: true, figures: false)
        check(select(listedOnly, watch: nil, listed: [quarter], listingWatch: wrongSource).first?.managementNote == nil,
              "management context cannot cross an original document boundary")
        check(select(secondOnly, watch: nil, listingWatch: reasonOnly).isEmpty, "quotes stay in the selected holdings scope")
        check(PortfolioChanges.holdingsNeedingLookup(listedOnly, listingWatch: fresh, now: now).isEmpty,
              "a fresh exact monitor result avoids an on-demand lookup")
        check(PortfolioChanges.holdingsNeedingLookup(listedOnly, listingWatch: figures, now: now) == firstOnly.listings,
              "a monitor check older than one polling cycle plus grace needs a lookup")
        check(select(listedOnly, watch: nil, listingWatch: fresh).first?.amounts.first?.current == 1000,
              "the automatic monitor supplies the verified report without an on-demand receipt")
        check(select(listedOnly, watch: nil, listed: [absent], listingWatch: prior).first?.amounts.first?.current == 1000,
              "a retained verified report survives both lookup and monitor outages for its known exact issuer")
        check(PortfolioChanges.checkedThrough(watch: nil, scope: listedOnly, listed: [absent], listingWatch: prior, now: now) == nil,
              "a retained report never advances coverage through an outage")
        check(PortfolioChanges.checkedThrough(watch: nil, scope: listedOnly, listed: [], listingWatch: fresh, now: now)
                == OwnerFilingCheckValidator.timestamp("2026-11-01T11:30:00Z"),
              "a fresh automatic check reports its actual check time")
        check(select(listedOnly, watch: nil, listed: [unconfirmed], listingWatch: fresh).isEmpty,
              "a current directory rejection takes precedence over a retained monitor record")
        check(select(listedOnly, watch: nil, listingWatch: invalidated).isEmpty,
              "an unconfirmed monitored identity cannot supply a portfolio update")
        check(select(unknown, watch: nil, listingWatch: prior).isEmpty &&
              select(unknown, watch: nil, listingWatch: fresh).first?.isVerified == true,
              "a holding without an expected issuer can use only a current exact check")
        check(select(manual, watch: nil, listingWatch: fresh).isEmpty,
              "the automatic monitor never supplies another issuer's results for the same ticker")
        check(select(listedOnly, watch: nil, listed: [absent], retained: [quarter]).first?.day == quarterFiling.filedAt,
              "an earlier direct result survives an unavailable lookup")
        let saved = PortfolioChanges.resolvedListings(listedOnly, listed: [], listingWatch: nil, retained: [quarter], now: now)
        check(saved.count == 1 && saved.first?.checkedThrough == nil, "earlier direct data does not advance coverage")
        let offsetRead = try entry(pltr, stamp: "2026-11-01T02:30:00-07:00")
        let newerRead = PortfolioChanges.resolvedListings(listedOnly, listed: [absent], listingWatch: prior,
                                                           retained: [offsetRead], now: now)
        check(newerRead.first?.entry.filingsRetrievedAt == offsetRead.filingsRetrievedAt,
              "prior reads are ordered by the actual observation time across time zones")
        check(select(unknown, watch: nil, retained: [quarter]).isEmpty
              && select(secondOnly, watch: nil, retained: [quarter]).isEmpty,
              "earlier direct results require the exact known issuer and holding")
        check(select(listedOnly, watch: nil, listed: [unconfirmed], retained: [quarter]).isEmpty,
              "a current rejection supersedes an earlier direct result")
        let brkA = SECListing(symbol: "BRK-A", name: "BERKSHIRE HATHAWAY INC", cik: "0001067983", exchange: "NYSE")
        let brkB = SECListing(symbol: "BRK-B", name: "BERKSHIRE HATHAWAY INC", cik: "0001067983", exchange: "NYSE")
        let berkshire = PortfolioChangesScope(companies: [], listings: [HeldSECListing(symbol: "BRK-A", exchange: "NYSE"), HeldSECListing(symbol: "BRK-B", exchange: "NYSE")], expectedIssuers: [:])
        let sameIssuer = select(berkshire, watch: nil, listed: [try entry(brkA, requested: "BRK-A", exchange: "NYSE", accession: "0001067983-26-000010"),
                                                                try entry(brkB, requested: "BRK-B", exchange: "NYSE", accession: "0001067983-26-000010")])
        check(sameIssuer.count == 1, "two listed classes of one issuer count once")
        let crossing = try entry(SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq"),
                                 accession: "0001321655-26-000088")
        check(select(firstOnly, watch: nil, listed: [crossing]).count == 1, "a bound original source is kept")

        let dell = SECListing(symbol: "DELL", name: "Dell Technologies Inc.", cik: "0001571996", exchange: "NYSE")
        let rocketLab = SECListing(symbol: "RKLB", name: "Rocket Lab Corporation", cik: "0001819994", exchange: "Nasdaq")
        let lam = SECListing(symbol: "LRCX", name: "Lam Research", cik: "0000707549", exchange: "Nasdaq")
        let lamHistoryBytes = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/Listed-earnings-history.json"))
        let historic = IncludedListedEarnings.decode(lamHistoryBytes)[lam.id] ?? []
        let checkedAt = ResearchDate.parse("2026-11-27T16:00:00Z")!
        let verifiedHistory = IncludedListedEarnings.verifiedHistory(historic, for: lam, now: checkedAt)
        let historicalQuarter = verifiedHistory.first {
            $0.verifiedRevenue(now: checkedAt)?.current.periodEnd == "2024-09-29"
        }
        check(verifiedHistory.count == 16
              && verifiedHistory.last?.verifiedRevenue(now: checkedAt)?.current.periodEnd == "2022-12-25"
              && historicalQuarter?.verifiedDilutedEPS(now: checkedAt)?.current.amount == Decimal(string: "0.86"),
              "all sixteen Lam Research quarters keep their fiscal dates and original split-adjusted EPS")
        check(IncludedListedEarnings.verified(historic, for: lam, now: checkedAt).isEmpty
              && IncludedListedEarnings.verified(Array(historic.prefix(4)), for: lam, now: checkedAt).count == 4,
              "recent feeds retain their separate four-quarter bound")
        check(IncludedListedEarnings.verifiedHistory(historic, for: dell, now: checkedAt).isEmpty
              && IncludedListedEarnings.verifiedHistory(historic.reversed(), for: lam, now: checkedAt).isEmpty
              && IncludedListedEarnings.verifiedHistory(historic + historic.prefix(1), for: lam, now: checkedAt).isEmpty,
              "the historical reader rejects a crossed identity, reordered receipt, and oversized duplicate")
        let archives = IncludedListedEarnings.decode(lamHistoryBytes)
        for (symbol, cik, oldest) in [("AAPL", "0000320193", "2022-12-31"), ("NVDA", "0001045810", "2023-01-29")] {
            let listing = SECListing(symbol: symbol, name: symbol, cik: cik, exchange: "Nasdaq")
            let items = archives[listing.id] ?? []
            let verified = IncludedListedEarnings.verifiedHistory(items, for: listing, now: checkedAt)
            let wrongMarket = SECListing(symbol: symbol, name: symbol, cik: cik, exchange: "NYSE")
            check(verified.count == 16 && verified.last?.verifiedRevenue(now: checkedAt)?.current.periodEnd == oldest,
                  "\(symbol)'s exact offline listing exposes sixteen verified quarters")
            check(IncludedListedEarnings.verifiedHistory(items, for: wrongMarket, now: checkedAt).isEmpty
                  && IncludedListedEarnings.verified(Array(items.prefix(4)), for: listing, now: checkedAt).isEmpty,
                  "curated \(symbol) history cannot impersonate another market or enter the wider recent feed")
        }
        let alphabetClassC = SECListing(symbol: "GOOG", name: "Alphabet Class C", cik: "0001652044", exchange: "Nasdaq")
        let alphabetClassA = SECListing(symbol: "GOOGL", name: "Alphabet Class A", cik: "0001652044", exchange: "Nasdaq")
        let unrelatedClassA = SECListing(symbol: "GOOGL", name: "Other issuer", cik: "0001045810", exchange: "Nasdaq")
        let wrongAlphabetVenue = SECListing(symbol: "GOOGL", name: "Alphabet Class A", cik: "0001652044", exchange: "NYSE")
        let alphabetItems = archives[alphabetClassC.id] ?? []
        let classC = IncludedListedEarnings.verifiedHistory(alphabetItems, for: alphabetClassC, now: checkedAt)
        let classA = IncludedListedEarnings.verifiedHistory(alphabetItems, for: alphabetClassA, now: checkedAt)
        check(classC.count == 15 && classC.map(\.eventId) == classA.map(\.eventId)
              && classC.last?.verifiedRevenue(now: checkedAt)?.current.periodEnd == "2023-03-31",
              "both exact Alphabet share classes show the same verified issuer history")
        check(classC.filter { $0.verifiedDilutedEPS(now: checkedAt) != nil }.count == 15
              && classC.last?.verifiedDilutedEPS(now: checkedAt)?.current.amount == Decimal(string: "1.17")
              && classA.allSatisfy { $0.symbol == "GOOG" },
              "the shared archive keeps its original ticker and shows only verified diluted EPS")
        check(IncludedListedEarnings.verifiedHistory(alphabetItems, for: unrelatedClassA, now: checkedAt).isEmpty
              && IncludedListedEarnings.verifiedHistory(alphabetItems, for: wrongAlphabetVenue, now: checkedAt).isEmpty
              && IncludedListedEarnings.verified(Array(alphabetItems.prefix(4)), for: alphabetClassA, now: checkedAt).isEmpty,
              "the archive cannot cross an issuer, listing venue or feed boundary")
        let knownDELL = HeldSECListing(symbol: dell.symbol, exchange: dell.exchange)
        let wrongDELL = HeldSECListing(symbol: dell.symbol, exchange: "Nasdaq")
        let data = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/Listed-earnings.json"))
        let releases = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let archive = try ResearchJSON.decoder.decode(ListedEarningsArchiveReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": "sec-listed-earnings-v1", "releases": [dell.id: releases[dell.id]!, rocketLab.id: releases[rocketLab.id]!]]))
        func archiveChanges(_ held: HeldSECListing, cik: String?, checked: [HeldSECFilingReceipt.Entry] = [],
                            retained: ListedEarningsArchiveReceipt? = nil,
                            date: String = "2026-11-25T09:00:00Z") -> [PortfolioChange] {
            let scope = PortfolioChangesScope(companies: [], listings: [held], expectedIssuers: cik.map { [held.id: $0] } ?? [:])
            return PortfolioChanges.select(watch: nil, directory: directory, scope: scope, listed: checked,
                                           archive: retained ?? archive, archiveListings: [dell, rocketLab], session: session, readAt: ResearchDate.parse(date)!)
        }
        let archived = archiveChanges(knownDELL, cik: dell.cik)
        check(archived.count == 1 && archived.first?.isVerified == true, "verified archive stays visible if the holdings filing check is unavailable")
        check(archived.first?.earningsRelease?.eventId == "sec:0001571996:0001571996-26-000050",
              "Portfolio opens the retained exact earnings release rather than resolving the latest quarter again")
        check(archived.first?.amounts.first?.current == 54_937_000_000 && archived.first?.earningsExhibit?.lastPathComponent == "exhibit991earnings8kq3fy27.htm",
              "the portfolio figures preserve the exact financial result and its original exhibit")
        check(archived.first?.periods == .init(kind: .quarterly, currentEnd: "2026-10-30", priorEnd: "2025-10-31"),
              "the filing preview dates both comparable quarters separately from the filing day")
        let dellNotice = try entry(dell, requested: dell.symbol, exchange: dell.exchange, filed: "2026-11-24",
                                   accession: "0001571996-26-000050", document: "dell-20261124.htm")
        check(archiveChanges(knownDELL, cik: dell.cik, checked: [dellNotice]) == archived,
              "the original filing notice and retained earnings appear once, with figures")
        func dellArchive(changing modify: (inout [String: Any]) -> Void) throws -> ListedEarningsArchiveReceipt {
            var items = releases[dell.id] as! [[String: Any]]
            modify(&items[0])
            return try ResearchJSON.decoder.decode(ListedEarningsArchiveReceipt.self, from: JSONSerialization.data(withJSONObject:
                ["schema_version": "sec-listed-earnings-v1", "releases": [dell.id: items]]))
        }
        let revenueOnlyArchive = try dellArchive { $0.removeValue(forKey: "reported_eps") }
        check(archiveChanges(knownDELL, cik: dell.cik, checked: [dellNotice], retained: revenueOnlyArchive).first?.amounts.count == 2,
              "an agreeing bundled copy adds its own verified EPS to an incomplete archived copy")
        let different = try dellArchive { item in
            var revenue = item["reported_revenue"] as! [String: Any]
            var current = revenue["current"] as! [String: Any]
            current["amount_millions"] = "54938"
            revenue["current"] = current
            item["reported_revenue"] = revenue
        }
        let withheld = archiveChanges(knownDELL, cik: dell.cik, checked: [dellNotice], retained: different)
        check(withheld.count == 1 && withheld.first?.earningsWithheld == true && withheld.first?.amounts.isEmpty == true
              && withheld.first?.earningsRelease == nil && withheld.first?.eventID == archived.first?.eventID,
              "different available records preserve only the exact filing identity and original route")
        let conflictingItem = different.releases(for: dell, now: checkedAt).first!
        var watchedDell = dellNotice.filings[0]
        watchedDell.earningsExhibitUrl = .init(conflictingItem.verifiedRevenue(now: checkedAt)?.exhibit.absoluteString)
        let followedDell = SECListingWatchReceipt.Entry(listing: dell, followedAt: "2026-11-24T12:00:00Z",
            filingsRetrievedAt: "2026-11-25T08:30:00Z", status: .watching, filings: [watchedDell], earningsRelease: .init(conflictingItem))
        check(followedDell.verifiedEarningsRelease(now: checkedAt) != nil, "a checked exhibit can contribute a different verified copy")
        let dellWatch = SECListingWatchReceipt(schemaVersion: "sec-listing-watch-v1", results: [followedDell])
        let exactDellScope = PortfolioChangesScope(companies: [], listings: [knownDELL], expectedIssuers: [knownDELL.id: dell.cik])
        let watchConflict = PortfolioChanges.select(watch: nil, directory: directory, scope: exactDellScope,
            listed: [dellNotice], listingWatch: dellWatch, archive: archive, archiveListings: [dell], session: session, readAt: checkedAt)
        check(watchConflict.count == 1 && watchConflict[0].earningsWithheld && watchConflict[0].amounts.isEmpty,
              "a disagreement between the exact monitor and archives withholds their figures")
        let differentDocument = try entry(dell, requested: dell.symbol, exchange: dell.exchange, filed: "2026-11-24",
                                          accession: "0001571996-26-000050", document: "alternate.htm")
        check(archiveChanges(knownDELL, cik: dell.cik, checked: [differentDocument]).first?.earningsWithheld == true,
              "same accession with a different primary document cannot borrow archive figures")
        let unconfirmedDell = try entry(nil, requested: dell.symbol, exchange: dell.exchange, status: "unconfirmed")
        check(archiveChanges(knownDELL, cik: dell.cik, checked: [unconfirmedDell]).isEmpty,
              "an authoritative identity rejection prevents an old archive highlight")
        check(archiveChanges(wrongDELL, cik: dell.cik).isEmpty && archiveChanges(knownDELL, cik: "0000000001").isEmpty,
              "the archive cannot cross a holdings exchange or issuer boundary")
        check(archiveChanges(knownDELL, cik: nil).isEmpty, "an unbound holding cannot borrow a listed earnings receipt")
        check(archiveChanges(knownDELL, cik: dell.cik, date: "2027-01-01T09:00:00Z").isEmpty, "old results do not remain portfolio news")

        let knownRocketLab = HeldSECListing(symbol: rocketLab.symbol, exchange: rocketLab.exchange)
        let rocketRead = "2026-11-26T12:00:00Z"
        let rocketRelease = archiveChanges(knownRocketLab, cik: rocketLab.cik, date: rocketRead).first
        let newAgreement = try entry(rocketLab, requested: rocketLab.symbol, filed: "2026-11-25",
                                     accession: "0001819994-26-000099", document: "agreement.htm", noticeKind: "material_agreement")
        let shownAgreement = archiveChanges(knownRocketLab, cik: rocketLab.cik, checked: [newAgreement], date: rocketRead)
        check(shownAgreement.count == 1 && shownAgreement.first?.day == "2026-11-25" &&
              shownAgreement.first?.isMaterialListingNotice == true && shownAgreement.first?.isVerified == false,
              "a fresh material agreement surfaces ahead of a previous earnings release from the same issuer")
        let otherReport = try entry(rocketLab, requested: rocketLab.symbol, filed: "2026-11-25",
                                    accession: "0001819994-26-000098", document: "other.htm", noticeKind: nil)
        check(archiveChanges(knownRocketLab, cik: rocketLab.cik, checked: [otherReport], date: rocketRead).first == rocketRelease,
              "an unclassified current report does not displace a recent verified result")
        check(rocketRelease?.amounts.map(\.current) == [267_834_000, Decimal(string: "-0.12")!]
              && rocketRelease?.amounts.map(\.prior) == [155_080_000, Decimal(string: "-0.03")!],
              "Rocket Lab supplies the original September quarter revenue and GAAP losses per share")
        check(rocketRelease?.amounts.allSatisfy { $0.currency == nil } == true
              && rocketRelease?.earningsExhibit?.lastPathComponent == "rklb-11092026ex991.htm",
              "the original Rocket Lab exhibit prints dollars without an explicit currency code")
        check(archiveChanges(knownRocketLab, cik: "0000000001", date: rocketRead).isEmpty,
              "Rocket Lab still requires the exact named issuer")

        // MARK: Limit, quiet, disconnected or older server.
        let wide = PortfolioChangesScope(companies: all.companies, listings: [HeldSECListing(symbol: "PLTR", exchange: "Nasdaq")], expectedIssuers: [:])
        check(select(wide, listed: [try entry(pltr)]).count == 3, "four candidate issuers, never more than three shown")
        let quiet = try watch([item("TSLA", company("TSLA").cik, "000301", published: "2026-10-31T20:00:00Z", status: "filing_available")])
        check(select(all, watch: quiet).isEmpty, "a filing for a company not held leaves the quiet state")
        check(select(all, watch: nil, listed: []).isEmpty, "disconnected or an older server: nothing invented")
        check(select(PortfolioChangesScope(companies: [], listings: [], expectedIssuers: [:])).isEmpty, "no holdings, no preview")

        // MARK: Navigation target is the exact retained filing.
        if case .watch(let filing)? = both.first?.source {
            check(receipt.filingUpdate(symbol: filing.item.symbol, eventID: filing.item.id, now: now)?.id == filing.item.id,
                  "opens the exact filing route for its own ticker and event")
            check(filing.item.publishedAt == "2026-10-30T20:30:00Z" && filing.session == session, "keeps the filing date and session")
        } else { check(false, "the first change opens a filing route") }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var next = available
        var pauseRead = false
        var releaseRead: CheckedContinuation<Void, Never>?
        var archiveReads = 0
        var archiveUnavailable = false
        let store = OwnerResearchStore(files: ResearchFileStore(directory: root), now: { now }, factory: { _, _ in
            OwnerResearchLoaders(companies: { directory },
                                 drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 listedEarningsArchive: {
                                     archiveReads += 1
                                     try await Task.sleep(for: .milliseconds(30))
                                     if archiveUnavailable { throw OwnerResearchError.offline }
                                     return different
                                 },
                                 heldSECFilings: { _ in
                                     let answer = next
                                     if pauseRead { await withCheckedContinuation { releaseRead = $0 } }
                                     return .init(schemaVersion: "sec-holdings-filings-v1", results: [answer])
                                 })
        })
        try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "a", count: 64))
        for _ in 0..<200 where !store.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        async let portfolioArchive = store.readListedEarningsArchive()
        async let updatesArchive = store.readListedEarningsArchive()
        _ = try await (portfolioArchive, updatesArchive)
        check(archiveReads == 1 && store.currentListedEarningsArchive != nil,
              "Portfolio and Updates share their exact retained archive read")
        archiveUnavailable = true
        do { _ = try await store.readListedEarningsArchive(); check(false, "the archive refresh should fail") }
        catch OwnerResearchError.offline { }
        let afterArchiveFailure = archiveChanges(knownDELL, cik: dell.cik, retained: store.currentListedEarningsArchive)
        check(afterArchiveFailure.first?.earningsWithheld == true,
              "the last verified archive preserves a known disagreement during an outage")
        let holdings = listedOnly.listings
        func retainedRead() -> [HeldSECFilingReceipt.Entry] {
            store.retainedHeldSECFilings(for: holdings, expectedIssuers: listedOnly.expectedIssuers)
        }
        _ = try await store.readHeldSECFilings(holdings)
        check(retainedRead().first?.filings == available.filings, "store retains a verified same-session result")
        check(store.retainedHeldSECFilings(for: holdings, expectedIssuers: [:]).isEmpty, "store requires an expected issuer")
        next = absent
        _ = try await store.readHeldSECFilings(holdings)
        check(retainedRead().count == 1, "an unavailable receipt keeps the previous direct filings")
        next = available
        pauseRead = true
        let earlierRead = Task { try await store.readHeldSECFilings(holdings) }
        for _ in 0..<200 where releaseRead == nil { try await Task.sleep(for: .milliseconds(5)) }
        check(releaseRead != nil, "previous request is still in flight")
        pauseRead = false
        next = unconfirmed
        _ = try await store.readHeldSECFilings(holdings)
        releaseRead?.resume()
        _ = try await earlierRead.value
        check(retainedRead().isEmpty, "a late result cannot revive a rejected identity")
        next = absent
        _ = try await store.readHeldSECFilings(holdings)
        check(store.rejectedHeldSECFilings(for: holdings, expectedIssuers: listedOnly.expectedIssuers).first?.status == .unconfirmed,
              "a provider outage preserves the latest identity rejection")
        next = available
        _ = try await store.readHeldSECFilings(holdings)
        store.disconnect()
        check(retainedRead().isEmpty, "changing connections clears direct filings")
        check(store.currentListedEarningsArchive == nil, "changing connections clears the retained exact earnings archive")

        print("Portfolio changes: \(passed) checks passed (account scope, exact SEC sources, coverage, outage fallback, identity rejection and session isolation).")
    }
}
