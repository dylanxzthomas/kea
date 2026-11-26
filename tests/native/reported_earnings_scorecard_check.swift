import Foundation

/// Focused offline check for the Earnings & estimates reported-quarter scorecard.
/// Synthetic SEC-shaped rows only; no network, provider, stored app data or model call.
@main struct ReportedEarningsScorecardCheck {
    typealias History = OwnerFinancialHistory
    typealias Point = OwnerFinancialHistory.Point

    static let nvidia = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")

    static func filing(_ accession: String) -> String {
        "https://www.sec.gov/Archives/edgar/data/1045810/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)-index.html"
    }

    static func point(_ value: String, _ start: String, _ end: String, filed: String, accession: String,
                      url: String? = nil, form: String = "10-Q") -> Point {
        .init(value: value, periodStart: start, periodEnd: end, form: form, filedAt: filed, accession: accession,
              filingUrl: url ?? filing(accession))
    }

    static func metric(_ id: History.Metric.ID, unit: String?, basis: String? = "US GAAP", quarterly: [Point],
                       status: History.Availability = .available) -> History.Metric {
        .init(id: id, label: id.label, status: status, accountingBasis: basis, taxonomy: "us-gaap", concept: id.rawValue,
              unit: unit, annual: [], quarterly: quarterly)
    }

    static func history(revenue: History.Metric?, eps: History.Metric?, symbol: String = "NVDA", cik: String = "0001045810",
                        status: History.Availability = .available) -> History {
        let core = History.Metric.ID.core.map { id -> History.Metric in
            if id == .revenue, let revenue { return revenue }
            return metric(id, unit: nil, basis: nil, quarterly: [], status: .unavailable)
        }
        return .init(schemaVersion: "financial-history-v2", symbol: symbol, cik: cik, status: status,
                     sourceUrl: "https://data.sec.gov/api/xbrl/companyfacts/CIK\(cik).json", retrievedAt: "2026-11-21T12:00:00Z",
                     metrics: core, supplementalMetrics: eps.map { [$0] })
    }

    static func main() throws {
        let locale = Locale(identifier: "en_US")
        // Fiscal quarters on a 52/53-week calendar: the prior-year end differs by a few days.
        let q3 = ("2026-07-27", "2026-10-26"), q2 = ("2026-04-27", "2026-07-26"), q1 = ("2026-01-26", "2026-04-26")
        let q3Prior = ("2025-07-28", "2025-10-26"), q2Prior = ("2025-04-28", "2025-07-27")
        let revenue = metric(.revenue, unit: "USD", quarterly: [
            point("57006000000", q3.0, q3.1, filed: "2026-11-19", accession: "0001045810-26-000200"),
            point("46743000000", q2.0, q2.1, filed: "2026-08-27", accession: "0001045810-26-000150"),
            point("44062000000", q1.0, q1.1, filed: "2026-05-28", accession: "0001045810-26-000100"),
            point("35082000000", q3Prior.0, q3Prior.1, filed: "2025-11-20", accession: "0001045810-25-000200"),
            point("30040000000", q2Prior.0, q2Prior.1, filed: "2025-08-27", accession: "0001045810-25-000150"),
        ])
        let eps = metric(.dilutedEPS, unit: "USD/shares", quarterly: [
            point("2.31", q3.0, q3.1, filed: "2026-11-19", accession: "0001045810-26-000200"),
            // Same interval reported by a different filing: must not be grouped with revenue.
            point("1.08", q2.0, q2.1, filed: "2026-09-10", accession: "0001045810-26-000160"),
            point("0.78", q3Prior.0, q3Prior.1, filed: "2025-11-20", accession: "0001045810-25-000200"),
            point("-0.10", q2Prior.0, q2Prior.1, filed: "2025-08-27", accession: "0001045810-25-000150"),
        ])
        guard let card = ReportedEarningsScorecard.make(from: history(revenue: revenue, eps: eps), for: nvidia) else {
            preconditionFailure("scorecard from validated history")
        }
        precondition(card.symbol == "NVDA" && card.cik == nvidia.cik)
        precondition(card.quarters.map(\.end) == [q3.1, q2.1, q1.1, q3Prior.1, q2Prior.1], "newest fiscal quarter first")
        precondition(card.quarter(id: nil)?.end == q3.1 && card.quarter(id: "\(q1.0)|\(q1.1)")?.end == q1.1)
        precondition(card.quarter(id: "missing")?.end == q3.1, "an unknown selection falls back to the newest quarter")

        // Paired quarter: one filing, both metrics, prior-year from a genuine reported quarter with its own link.
        let latest = card.quarters[0]
        precondition(!latest.isSplit && latest.hasBoth && latest.filings.count == 1)
        let paired = latest.filings[0]
        precondition(paired.source.accession == "0001045810-26-000200" && paired.source.filing.absoluteString == filing("0001045810-26-000200"))
        guard let revenuePrior = paired.revenue?.prior, let epsPrior = paired.eps?.prior else { preconditionFailure("prior-year figures") }
        precondition(revenuePrior.end == q3Prior.1 && revenuePrior.value == 35_082_000_000)
        precondition(revenuePrior.source.filing.absoluteString == filing("0001045810-25-000200"), "prior keeps its exact SEC source")
        precondition(revenuePrior.change == 21_924_000_000)
        precondition(revenuePrior.percent.map { abs(NSDecimalNumber(decimal: $0).doubleValue - 62.4935865) < 0.0001 } == true)
        precondition(epsPrior.change == Decimal(string: "1.53")! && epsPrior.percent == nil, "EPS uses an absolute per-share change")
        precondition(paired.eps?.currency == "USD" && paired.revenue?.currency == "USD" && paired.eps?.basis == "US GAAP")

        // Different filings for the same interval stay separate, each with its own source.
        let split = card.quarters[1]
        precondition(split.isSplit && !split.hasBoth && split.filings.count == 2)
        precondition(split.filings[0].revenue != nil && split.filings[0].eps == nil && split.filings[1].eps != nil)
        precondition(split.filings[0].source != split.filings[1].source && Set(split.filings.map(\.id)).count == 2)
        // EPS loss baseline: the absolute change remains meaningful.
        precondition(split.filings[1].eps?.prior?.change == Decimal(string: "1.18")!)

        // Revenue-only quarter is retained and disclosed.
        let revenueOnly = card.quarters[2]
        precondition(!revenueOnly.isSplit && revenueOnly.filings[0].eps == nil && revenueOnly.filings[0].revenue?.prior == nil)
        precondition(card.coverage == .init(paired: 3, revenueOnly: 1, epsOnly: 0, split: 1))

        // Basis or currency disagreement prevents grouping even within one filing.
        let ifrsEPS = metric(.dilutedEPS, unit: "USD/shares", basis: "IFRS", quarterly: [
            point("2.31", q3.0, q3.1, filed: "2026-11-19", accession: "0001045810-26-000200")])
        precondition(ReportedEarningsScorecard.make(from: history(revenue: revenue, eps: ifrsEPS), for: nvidia)?.quarters[0].isSplit == true)
        let twdEPS = metric(.dilutedEPS, unit: "TWD/shares", quarterly: [
            point("2.31", q3.0, q3.1, filed: "2026-11-19", accession: "0001045810-26-000200")])
        precondition(ReportedEarningsScorecard.make(from: history(revenue: revenue, eps: twdEPS), for: nvidia)?.quarters[0].isSplit == true)
        let sameFilingOtherURL = metric(.dilutedEPS, unit: "USD/shares", quarterly: [
            point("2.31", q3.0, q3.1, filed: "2026-11-19", accession: "0001045810-26-000200",
                  url: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000200/nvda-20261026.htm")])
        precondition(ReportedEarningsScorecard.make(from: history(revenue: revenue, eps: sameFilingOtherURL), for: nvidia)?.quarters[0].isSplit == true)

        // Exact issuer identity and availability.
        precondition(ReportedEarningsScorecard.make(from: history(revenue: revenue, eps: eps, symbol: "AMD"), for: nvidia) == nil)
        precondition(ReportedEarningsScorecard.make(from: history(revenue: revenue, eps: eps, cik: "0000002488"), for: nvidia) == nil)
        precondition(ReportedEarningsScorecard.make(from: history(revenue: revenue, eps: eps, status: .unavailable), for: nvidia) == nil)
        precondition(ReportedEarningsScorecard.make(from: nil, for: nvidia) == nil)
        precondition(ReportedEarningsScorecard.make(from: history(revenue: nil, eps: nil), for: nvidia) == nil)

        // Source and period validation: non-SEC, plain HTTP, query strings, filing before period end,
        // non-quarter durations and unusable units are left out rather than shown.
        let unsafe = metric(.revenue, unit: "USD", quarterly: [
            point("1", q3.0, q3.1, filed: "2026-11-19", accession: "a", url: "https://example.com/a.htm"),
            point("1", q2.0, q2.1, filed: "2026-08-27", accession: "b", url: "http://www.sec.gov/b.htm"),
            point("1", q1.0, q1.1, filed: "2026-05-28", accession: "c", url: "https://www.sec.gov/c.htm?token=1"),
            point("1", q3Prior.0, q3Prior.1, filed: "2025-10-01", accession: "d"),
            point("1", "2025-01-27", "2026-01-25", filed: "2026-02-25", accession: "e", form: "10-K"),
            point("1", "2025-07-28", "2026-01-25", filed: "2026-02-25", accession: "f"),
        ])
        precondition(ReportedEarningsScorecard.make(from: history(revenue: unsafe, eps: nil), for: nvidia) == nil)
        precondition(ReportedEarningsScorecard.make(from: history(revenue: nil, eps: metric(.dilutedEPS, unit: "USD", quarterly: eps.quarterly)),
                                                    for: nvidia) == nil, "EPS needs a per-share unit")
        precondition(ReportedEarningsScorecard.make(from: history(revenue: metric(.revenue, unit: "dollars", quarterly: revenue.quarterly), eps: nil),
                                                    for: nvidia) == nil, "currency must be an ISO code")

        // Conflicting rows for one interval are ambiguous and dropped; identical repeats are kept.
        let conflicting = metric(.revenue, unit: "USD", quarterly: [
            point("57006000000", q3.0, q3.1, filed: "2026-11-19", accession: "0001045810-26-000200"),
            point("57100000000", q3.0, q3.1, filed: "2026-12-01", accession: "0001045810-26-000210"),
            point("46743000000", q2.0, q2.1, filed: "2026-08-27", accession: "0001045810-26-000150"),
            point("46743000000", q2.0, q2.1, filed: "2026-08-27", accession: "0001045810-26-000150"),
        ])
        precondition(ReportedEarningsScorecard.make(from: history(revenue: conflicting, eps: nil), for: nvidia)?.quarters.map(\.end) == [q2.1])

        // Prior-year match must be unique, duration-compatible, and growth needs a positive base.
        let doubled = metric(.revenue, unit: "USD", quarterly: revenue.quarterly + [
            point("35000000000", "2025-07-26", "2025-10-25", filed: "2025-11-21", accession: "0001045810-25-000201")])
        let doubledCard = ReportedEarningsScorecard.make(from: history(revenue: doubled, eps: nil), for: nvidia)
        precondition(doubledCard?.quarters.first?.filings.first?.revenue?.prior == nil, "two candidate prior quarters → no comparison")
        let negativeBase = metric(.revenue, unit: "USD", quarterly: [
            point("100", q3.0, q3.1, filed: "2026-11-19", accession: "x1"),
            point("-5", q3Prior.0, q3Prior.1, filed: "2025-11-20", accession: "x2")])
        let negativePrior = ReportedEarningsScorecard.make(from: history(revenue: negativeBase, eps: nil), for: nvidia)?
            .quarters.first?.filings.first?.revenue?.prior
        precondition(negativePrior?.percent == nil && negativePrior?.change == 105)
        let shortPrior = metric(.revenue, unit: "USD", quarterly: [
            point("100", q3.0, q3.1, filed: "2026-11-19", accession: "y1"),
            point("90", "2025-08-25", "2025-10-26", filed: "2025-11-20", accession: "y2")])
        precondition(ReportedEarningsScorecard.make(from: history(revenue: shortPrior, eps: nil), for: nvidia)?
            .quarters.first?.filings.first?.revenue?.prior == nil, "a two-month stub is not a comparable quarter")

        // Recent quarters only, newest first.
        var many: [Point] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let base = formatter.date(from: "2026-09-30")!
        for index in 0..<12 {
            let end = calendar.date(byAdding: .month, value: -3 * index, to: base)!
            let start = calendar.date(byAdding: .day, value: -90, to: end)!
            let filed = calendar.date(byAdding: .day, value: 30, to: end)!
            many.append(point("\(1000 + index)", formatter.string(from: start), formatter.string(from: end),
                              filed: formatter.string(from: filed), accession: "m\(index)"))
        }
        let limited = ReportedEarningsScorecard.make(from: history(revenue: metric(.revenue, unit: "USD", quarterly: many.reversed()), eps: nil),
                                                     for: nvidia)
        precondition(limited?.quarters.count == ReportedEarningsScorecard.quarterLimit && limited?.quarters.first?.end == "2026-09-30")

        // Text.
        precondition(ReportedEarningsScorecard.compact(57_006_000_000, currency: "USD", locale: locale) == "USD 57.01B")
        precondition(ReportedEarningsScorecard.compact(-1_500_000, currency: "USD", locale: locale) == "USD -1.5M")
        precondition(ReportedEarningsScorecard.perShare(Decimal(string: "2.31")!, currency: "USD", locale: locale) == "USD 2.31")
        precondition(ReportedEarningsScorecard.signedPerShare(Decimal(string: "1.53")!, currency: "USD", locale: locale) == "+1.53 USD")
        precondition(ReportedEarningsScorecard.percent(Decimal(string: "62.495")!, locale: locale) == "+62.5%")
        precondition(ReportedEarningsScorecard.percent(0, locale: locale) == "0.0%")

        let documents = URL(fileURLWithPath: "App/IncludedFinancials", isDirectory: true)
        func read<T: Decodable>(_ name: String, as: T.Type) throws -> T {
            try ResearchJSON.decoder.decode(T.self, from: Data(contentsOf: documents.appendingPathComponent(name + ".json")))
        }
        let now = OwnerFilingCheckValidator.timestamp("2026-11-26T00:00:00Z")!
        let apple = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
        let appleHistory = try read("AAPL", as: History.self)
        try appleHistory.validate(for: apple, now: now, depth: .extended)
        let appleScorecard = ReportedEarningsScorecard.make(from: appleHistory, for: apple)
        let releases = (appleHistory.earningsReleases ?? []).compactMap { item -> PublishedEarningsQuarter? in
            guard let revenue = item.verifiedRevenue(now: now) else { return nil }
            return .earningsRelease(item, revenue: revenue, eps: item.verifiedDilutedEPS(now: now))
        }
        let timeline = ReportedQuarterTimeline(published: releases, included: appleScorecard)
        let newer = timeline.selected(nil)
        precondition(newer?.end == "2026-09-26" && newer?.statements == nil, "release arrives before a filed standalone quarter")
        precondition(newer?.published?.eps?.current.amount == Decimal(210) / 100 && newer?.published?.source.host == "www.sec.gov")
        let matched = timeline.selected("2026-06-27")
        precondition(matched?.published != nil && matched?.statements?.included == true, "keep release and financial statements apart for the same quarter")
        let refreshed = ReportedQuarterTimeline(published: releases, included: appleScorecard, connected: appleScorecard)
        precondition(refreshed.selected("2026-06-27")?.statements?.included == false && refreshed.selected("2026-09-26")?.statements == nil)
        precondition(Set(timeline.quarters.map(\.end)).count == timeline.quarters.count)
        precondition(timeline.selected("missing")?.end == "2026-09-26")
        precondition(ReportedQuarterTimeline().selected(nil) == nil, "missing evidence does not add an empty period")

        let tsm = ResearchCompany.initial.first { $0.symbol == "TSM" }!
        let tsmReport = try read("TSM-quarter-report", as: OwnerTSMQuarterReport.self)
        let taiwan = PublishedEarningsQuarter.tsm(tsmReport, company: tsm, now: now)
        precondition(taiwan.count == 3 && taiwan.first?.basis == "Taiwan-endorsed IAS 34" && taiwan.first?.currency == "TWD")
        precondition(taiwan.first?.source == taiwan.first?.eps?.exhibit && taiwan.first?.revenueChange != nil)
        precondition(PublishedEarningsQuarter.tsm(tsmReport, company: apple, now: now).isEmpty)
        let ant = ResearchCompany.initial.first { $0.symbol == "ANT" }!
        let antReport = try read("ANT-prospectus-financials", as: OwnerProspectusFinancials.self)
        let anthropic = PublishedEarningsQuarter.prospectus(antReport, company: ant, now: now)
        precondition(anthropic.count == 7 && anthropic.first?.basis == "US GAAP · unaudited")
        precondition(anthropic.first?.priorEnd == "2025-09-30" && anthropic.first?.revenueChange != nil && anthropic.first?.eps == nil)
        precondition(anthropic.last?.revenueChange == nil, "an omitted prior-year value does not create a percentage")
        precondition(PublishedEarningsQuarter.prospectus(antReport, company: apple, now: now).isEmpty)

        print("Reported earnings scorecard and timeline passed exact filing, basis, period, issuer, native figures and bundled exhibit checks.")
    }
}
