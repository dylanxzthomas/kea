import Foundation

/// Offline check for verified results on Reported calendar rows. Authored SEC-shaped receipts only:
/// no network, user records, provider or model call.
@main struct CalendarResultsCheck {
    static let now = ISO8601DateFormatter().date(from: "2026-11-23T15:00:00Z")!
    static let nvda = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
    static let aapl = ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000320193")
    static let companies = [nvda, aapl]
    static let sha = String(repeating: "a", count: 64)

    static func folder(_ cik: String, _ accession: String) -> String {
        "https://www.sec.gov/Archives/edgar/data/\(UInt64(cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/"
    }

    static func item(_ company: ResearchCompany, _ accession: String, published: String = "2026-11-19T21:30:00Z",
                     revenue: (String, String)? = ("57006", "35082"), eps: (String, String)? = ("1.30", "0.78"),
                     epsPeriods: (String, String) = ("2026-10-26", "2025-10-26"), shaValue: String = sha,
                     source: String = "nvda-8k.htm", exhibit: String = "q3fy27pr.htm", eventCIK: String? = nil) -> [String: Any] {
        let base = folder(company.cik, accession)
        var value: [String: Any] = ["symbol": company.symbol, "event_id": "sec:\(eventCIK ?? company.cik):\(accession)", "form": "8-K",
                                    "published_at": published, "source_url": base + source, "status": "filing_available",
                                    "notice_kind": "earnings_release"]
        if let revenue {
            value["reported_revenue"] = ["schema_version": "sec-earnings-revenue-v1", "exhibit_url": base + exhibit, "source_sha256": shaValue,
                                         "retrieved_at": "2026-11-19T22:00:00Z", "currency": "USD",
                                         "current": ["period_end": "2026-10-26", "amount_millions": revenue.0],
                                         "prior": ["period_end": "2025-10-26", "amount_millions": revenue.1]]
        }
        if let eps {
            value["reported_eps"] = ["schema_version": "sec-earnings-diluted-eps-v1", "exhibit_url": base + exhibit, "source_sha256": shaValue,
                                     "retrieved_at": "2026-11-19T22:00:00Z", "currency": "USD", "unit_label": "reported dollars per diluted share",
                                     "current": ["period_end": epsPeriods.0, "amount_per_share": eps.0],
                                     "prior": ["period_end": epsPeriods.1, "amount_per_share": eps.1]]
        }
        return value
    }

    static func decodeItem(_ value: [String: Any]) -> OwnerFilingWatch.Item {
        try! ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: value))
    }

    static func watch(_ items: [[String: Any]]) -> OwnerFilingWatch {
        let data: [String: Any] = ["schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": "2026-11-23T14:00:00Z",
                                   "issuers": [["cik": nvda.cik, "symbols": ["NVDA"], "state": "quiet", "checked_at": "2026-11-23T14:00:00Z"],
                                               ["cik": aapl.cik, "symbols": ["AAPL"], "state": "quiet", "checked_at": "2026-11-23T14:00:00Z"]],
                                   "items": items]
        return try! ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: data))
    }

    static func main() {
        let locale = Locale(identifier: "en_US")
        let accession = "0001045810-26-000200"

        // MARK: Same-filing pairing
        let paired = watch([item(nvda, accession)])
        try! paired.validate(companies: companies, now: now)
        let events = EarningsCalendarEvent.releases(paired, companies: companies, now: now)
        precondition(events.count == 1)
        let event = events[0]
        guard let result = event.result, let revenue = result.revenue, let eps = result.eps else { preconditionFailure("paired result") }
        precondition(event.periodEnd == "2026-10-26" && result.periodEnd == "2026-10-26" && result.priorEnd == "2025-10-26")
        precondition(revenue.current.amountMillions == 57006 && revenue.prior.amountMillions == 35082 && eps.current.amount == Decimal(string: "1.30"))
        // Year over year only between the two displayed same-exhibit quarters.
        precondition(revenue.changePercent == (Decimal(57006) - 35082) / 35082 * 100)
        precondition(result.epsChange == Decimal(string: "0.52"))
        precondition(result.summary(locale: locale) == "Revenue USD 57.01B, +62.5% YoY · Diluted EPS USD 1.30")
        let summary = result.summaryParts(locale: locale)
        precondition(summary.compactMap(\.percent) == [revenue.changePercent])
        precondition(summary.first(where: { $0.percent != nil })?.figure == "+62.5%")
        // Exact exhibit opening, separate from the filing's own document.
        precondition(result.exhibit.absoluteString == folder(nvda.cik, accession) + "q3fy27pr.htm")
        precondition(event.source?.absoluteString == folder(nvda.cik, accession) + "nvda-8k.htm" && event.source != result.exhibit)
        precondition(!event.resultWithheld && !result.epsWithheld)

        // MARK: Partial figures
        let revenueOnly = EarningsCalendarEvent.releases(watch([item(nvda, accession, eps: nil)]), companies: companies, now: now)[0]
        precondition(revenueOnly.result?.revenue != nil && revenueOnly.result?.eps == nil && revenueOnly.result?.epsWithheld == false)
        precondition(revenueOnly.result?.summary(locale: locale) == "Revenue USD 57.01B, +62.5% YoY")
        // EPS from other quarters than the revenue isn't verified, so the row is revenue-only.
        let shifted = EarningsCalendarEvent.releases(watch([item(nvda, accession, epsPeriods: ("2026-07-26", "2025-07-27"))]),
                                                     companies: companies, now: now)[0]
        precondition(shifted.result?.eps == nil && shifted.result?.revenue != nil)
        // Pairing rules directly: EPS-only, matched, and EPS from another exhibit or quarter withheld.
        let exhibit = URL(string: folder(nvda.cik, accession) + "q3fy27pr.htm")!
        let otherExhibit = URL(string: folder(nvda.cik, accession) + "other.htm")!
        let verifiedEPS = OwnerFilingWatch.VerifiedEPS(current: .init(end: "2026-10-26", amount: Decimal(string: "1.30")!),
                                                      prior: .init(end: "2025-10-26", amount: Decimal(string: "0.78")!), currency: "USD", exhibit: exhibit)
        let epsOnly = EarningsCalendarResult.pair(revenue: nil, eps: verifiedEPS)
        precondition(epsOnly?.revenue == nil && epsOnly?.eps == verifiedEPS && epsOnly?.periodEnd == "2026-10-26")
        precondition(epsOnly?.summary(locale: locale) == "Diluted EPS USD 1.30" && epsOnly?.exhibit == exhibit)
        precondition(epsOnly?.summaryParts(locale: locale).compactMap(\.percent).isEmpty == true)
        let elsewhere = OwnerFilingWatch.VerifiedEPS(current: verifiedEPS.current, prior: verifiedEPS.prior, currency: "USD", exhibit: otherExhibit)
        precondition(EarningsCalendarResult.pair(revenue: revenue, eps: elsewhere)?.eps == nil
                     && EarningsCalendarResult.pair(revenue: revenue, eps: elsewhere)?.epsWithheld == true)
        let otherQuarter = OwnerFilingWatch.VerifiedEPS(current: .init(end: "2026-07-26", amount: 1), prior: verifiedEPS.prior, currency: "USD", exhibit: exhibit)
        precondition(EarningsCalendarResult.pair(revenue: revenue, eps: otherQuarter)?.epsWithheld == true)
        let otherCurrency = OwnerFilingWatch.VerifiedEPS(current: verifiedEPS.current, prior: verifiedEPS.prior, currency: nil, exhibit: exhibit)
        precondition(EarningsCalendarResult.pair(revenue: revenue, eps: otherCurrency)?.epsWithheld == true)
        precondition(EarningsCalendarResult.pair(revenue: revenue, eps: verifiedEPS)?.eps == verifiedEPS)
        precondition(EarningsCalendarResult.pair(revenue: nil, eps: nil) == nil)
        // Loss per share stays meaningful as an absolute change.
        let loss = EarningsCalendarEvent.releases(watch([item(nvda, accession, eps: ("-0.10", "0.25"))]), companies: companies, now: now)[0]
        precondition(loss.result?.epsChange == Decimal(string: "-0.35"))

        // MARK: Unavailable figures
        let malformed = EarningsCalendarEvent.releases(watch([item(nvda, accession, shaValue: "not-a-hash")]), companies: companies, now: now)
        precondition(malformed.count == 1 && malformed[0].result == nil && !malformed[0].resultWithheld && malformed[0].periodEnd == nil,
                     "an earnings release without verified figures still lists, with no invented result")
        let noFigures = EarningsCalendarEvent.releases(watch([item(nvda, accession, revenue: nil, eps: nil)]), companies: companies, now: now)
        precondition(noFigures.count == 1 && noFigures[0].result == nil)

        // MARK: Conflicting issuers
        // A ticker whose filing ID names another issuer never appears; nor does an uncovered company.
        let crossed = OwnerFilingWatch.Item(symbol: "NVDA", eventId: "sec:\(aapl.cik):\(accession)", form: "8-K", publishedAt: "2026-11-19T21:30:00Z",
                                            sourceUrl: folder(nvda.cik, accession) + "nvda-8k.htm", status: .filingAvailable, versionId: nil,
                                            noticeKind: .earningsRelease)
        precondition(EarningsCalendarEvent.releases(nil, archived: [crossed], companies: companies, now: now).isEmpty)
        precondition(EarningsCalendarEvent.releases(paired, companies: [aapl], now: now).isEmpty)

        // MARK: Archived releases and conflicting records of one filing
        let archivedSame = decodeItem(item(nvda, accession))
        let merged = EarningsCalendarEvent.releases(paired, archived: [archivedSame], companies: companies, now: now)
        precondition(merged.count == 1 && merged[0].result == result, "the same filing in both receipts is one row")
        // (Its own quarter must end before it was published, or verification rejects the figures.)
        let archivedOnly = EarningsCalendarEvent.releases(nil, archived: [decodeItem(item(nvda, "0001045810-26-000150"))],
                                                          companies: companies, now: now)
        precondition(archivedOnly.count == 1 && archivedOnly[0].result?.revenue != nil, "an archived release from the loaded history adds its row")
        let partial = item(nvda, accession, eps: nil)
        let completed = EarningsCalendarEvent.releases(watch([partial]), archived: [archivedSame], companies: companies, now: now)[0]
        let completeFirst = EarningsCalendarEvent.releases(paired, archived: [decodeItem(partial)], companies: companies, now: now)[0]
        precondition(completed.result == result && completeFirst.result == result && !completed.resultWithheld,
                     "a complete verified receipt adds its EPS when another record carries identical revenue")
        let conflictingEPS = decodeItem(item(nvda, accession, eps: ("1.31", "0.78")))
        precondition(EarningsCalendarEvent.releases(paired, archived: [conflictingEPS], companies: companies, now: now)[0].result == nil,
                     "two different verified EPS results for the same filing withhold the figures")
        let conflictingAmounts = decodeItem(item(nvda, accession, revenue: ("57100", "35082")))
        let conflicted = EarningsCalendarEvent.releases(paired, archived: [conflictingAmounts], companies: companies, now: now)
        precondition(conflicted.count == 1 && conflicted[0].result == nil && conflicted[0].resultWithheld && conflicted[0].periodEnd == nil)
        let conflictingDocument = decodeItem(item(nvda, accession, source: "other-8k.htm"))
        let documentConflict = EarningsCalendarEvent.releases(paired, archived: [conflictingDocument], companies: companies, now: now)
        precondition(documentConflict.count == 1 && documentConflict[0].result == nil && documentConflict[0].resultWithheld)
        let conflictingDate = decodeItem(item(nvda, accession, published: "2026-11-20T21:30:00Z"))
        precondition(EarningsCalendarEvent.releases(paired, archived: [conflictingDate], companies: companies, now: now)[0].result == nil)

        // MARK: Upcoming dates, TSMC monthly sales and samples unchanged
        let schedule = EarningsCalendarEvent.issuerSchedule(companies: ResearchCompany.initial, now: now)
        precondition(schedule.count == 3 && schedule.allSatisfy { $0.result == nil && $0.kind.isUpcoming })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let combined = schedule + events
        precondition(EarningsCalendarEvent.inMonth(combined, month: now, symbol: nil, upcoming: false, calendar: calendar).map(\.id) == [event.id])
        precondition(EarningsCalendarEvent.inMonth(combined, month: now, symbol: nil, upcoming: true, calendar: calendar).allSatisfy { $0.result == nil })
        precondition(EarningsCalendarEvent.monthlyResults(nil, companies: ResearchCompany.initial, now: now).isEmpty)
        precondition(EarningsCalendarEvent.examples(companies: [nvda], today: now, calendar: calendar).allSatisfy { $0.result == nil && $0.source == nil })

        print("Calendar results: same-filing revenue and EPS pairing, bounded YoY, revenue-only, EPS-only and withheld EPS, unavailable figures, conflicting issuers and records, archived releases, exact exhibit links and unchanged upcoming dates passed.")
    }
}
