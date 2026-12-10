//
//  CompanyLatestReport.swift
//  Kea
//
//  `CompanyLatestReport`: the latest filed revenue, operating margin and earnings for a company,
//  built from validated financial history or bundled TSM/ANT receipts, with `ReportedAmountText`
//  for compact amount display. Foundation only; the view is in CompanyLatestReportView.swift.
//  Design: docs/design/company-research.md
//

import Foundation

/// One readable form for a filed amount. A currency is shown only when the filing proved it; an
/// unlabeled amount keeps the word "reported" instead of borrowing one. Scaling only moves the
/// decimal point for reading: "USD 115.84B" or "115.84B reported", never "115,844 million (reported)".
enum ReportedAmountText {
    static func compact(_ value: Decimal, currency: String?, locale: Locale) -> String {
        let (amount, suffix) = scaled(value)
        let number = amount.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        guard let currency else { return "\(number)\(suffix) reported" }
        return "\(currency) \(number)\(suffix)"
    }

    static func signedChange(_ value: Decimal, currency: String, perShare: Bool, locale: Locale) -> String {
        let (amount, suffix) = perShare ? (value, "") : scaled(value)
        let digits = perShare ? 2...4 : 0...2
        let format = Decimal.FormatStyle.Currency(code: currency, locale: locale)
            .presentation(currency == "USD" ? .standard : .isoCode).precision(.fractionLength(digits))
            .sign(strategy: .always(showZero: false))
        return amount.formatted(format) + suffix
    }

    private static func scaled(_ value: Decimal) -> (Decimal, String) {
        let unit: (scale: Decimal, suffix: String)
        switch value < 0 ? -value : value {
        case 1_000_000_000_000...: unit = (1_000_000_000_000, "T")
        case 1_000_000_000...: unit = (1_000_000_000, "B")
        case 1_000_000...: unit = (1_000_000, "M")
        default: unit = (1, "")
        }
        return (value / unit.scale, unit.suffix)
    }
}

/// One revenue figure and its disclosed fiscal period from a validated Financials receipt.
struct CompanyLatestReport: Equatable {
    struct Period: Equatable {
        let start: String
        let end: String
        let amount: Decimal
        let filingURL: URL
    }

    struct OperatingMargin: Equatable {
        let current: Decimal
        let prior: Decimal?

        var changePoints: Decimal? { prior.map { (current - $0) * 100 } }
    }

    struct Earnings {
        let item: OwnerFilingWatch.Item
        let revenue: OwnerFilingWatch.VerifiedRevenue
        let eps: OwnerFilingWatch.VerifiedEPS?
        let operatingMargin: OperatingMargin?
        let published: Date

        private var coveredFigures: Int {
            [revenue.grossMargin != nil, eps != nil, operatingMargin != nil].filter { $0 }.count
        }

        func isAheadOfQuarterlyStatements(through latestEnd: String?) -> Bool {
            latestEnd.map { revenue.current.periodEnd > $0 } ?? true
        }

        /// Use the newer quarter or filing. Enrich an equally recent copy only with the exact same evidence.
        func isPreferred(to other: Self) -> Bool {
            let date = (revenue.current.periodEnd, published)
            let otherDate = (other.revenue.current.periodEnd, other.published)
            if date != otherDate { return date > otherDate }
            return item.eventId == other.item.eventId && revenue.exhibit == other.revenue.exhibit
                && revenue.sourceSHA256 == other.revenue.sourceSHA256 && revenue.currency == other.revenue.currency
                && revenue.current == other.revenue.current && revenue.prior == other.revenue.prior
                && coveredFigures > other.coveredFigures
        }
    }

    let current: Period
    let prior: Period?
    let quarterly: Bool
    let currency: String
    let basis: String
    let form: String
    let filedAt: String
    let change: Decimal?
    var accession: String? = nil
    var dilutedEPS: OwnerFilingWatch.VerifiedEPS? = nil
    var operatingMargin: OperatingMargin? = nil
    var isUnaudited = false

    static func from(_ history: OwnerFinancialHistory, for company: ResearchCompany) -> Self? {
        guard history.symbol == company.symbol, history.cik == company.cik else { return nil }
        let annual = history.reportedRevenue(period: .annual)
        let interim = history.reportedRevenue(period: .quarterly)
        // At a shared fiscal year-end the annual statement gives the full-year result.
        let quarterly = (interim?.quarterly.first?.periodEnd ?? "") > (annual?.annual.first?.periodEnd ?? "")
        guard let revenue = quarterly ? interim : annual, revenue.status == .available,
              let currency = revenue.unit, let basis = revenue.accountingBasis,
              let reported = (quarterly ? revenue.quarterly : revenue.annual).first,
              let current = period(reported), current.amount >= 0 else { return nil }

        // A later-filed prior-period revision is outside the current filing's comparison.
        let pair = revenue.yearOverYear(quarterly: quarterly).flatMap { match in
            let sameFiling = match.prior.accession == reported.accession && match.prior.filedAt == reported.filedAt
            return sameFiling || match.prior.filedAt < reported.filedAt ? match : nil
        }
        let prior = pair.flatMap { period($0.prior) }
        let selection: FinancialHistorySelection.Period = quarterly ? .quarterly : .annual
        let margin = history.operatingMargin(for: reported, period: selection, currency: currency, basis: basis).map { current in
            let priorRate = pair.flatMap { history.operatingMargin(for: $0.prior, period: selection, currency: currency, basis: basis) }
            return OperatingMargin(current: current, prior: priorRate)
        }
        return .init(current: current, prior: prior, quarterly: quarterly, currency: currency, basis: basis,
                     form: reported.form, filedAt: reported.filedAt, change: prior == nil ? nil : pair.map { $0.percent / 100 },
                     accession: reported.accession, operatingMargin: margin)
    }

    static func from(_ receipt: OwnerTSMQuarterReport, for company: ResearchCompany) -> Self? {
        guard receipt.symbol == company.symbol, receipt.cik == company.cik, let report = receipt.report else { return nil }
        var latest = filed(current: report.current, prior: report.prior, quarterly: true, currency: report.currency,
                           basis: report.accountingBasis, form: "6-K", filedAt: report.filedAt, url: report.exhibitUrl,
                           accession: report.accession)
        latest?.dilutedEPS = report.verifiedDilutedEPS
        return latest
    }

    static func from(_ receipt: OwnerANTAnnualReport, for company: ResearchCompany) -> Self? {
        guard receipt.symbol == company.symbol, receipt.cik == company.cik, let report = receipt.report else { return nil }
        return filed(current: report.current, prior: report.prior, quarterly: false, currency: report.currency,
                     basis: report.accountingBasis, form: "424B4", filedAt: report.filedAt, url: report.originalUrl,
                     accession: report.accession)
    }

    static func from(_ receipt: OwnerProspectusFinancials, for company: ResearchCompany) -> Self? {
        guard receipt.symbol == company.symbol, receipt.cik == company.cik, let report = receipt.report,
              let current = report.quarterly.last, let prior = current.priorYear(in: report.quarterly) else { return nil }
        func revenue(_ quarter: OwnerProspectusFinancials.Quarter) -> OwnerReportedRevenuePeriod {
            .init(periodStart: quarter.periodStart, periodEnd: quarter.periodEnd, value: quarter.revenue)
        }
        func margin(_ quarter: OwnerProspectusFinancials.Quarter) -> Decimal? {
            guard let sales = OwnerProspectusFinancials.Quarter.dollars(quarter.revenue), sales > 0,
                  let income = OwnerProspectusFinancials.Quarter.dollars(quarter.operatingIncome) else { return nil }
            return Decimal(income) / Decimal(sales)
        }
        var latest = filed(current: revenue(current), prior: revenue(prior), quarterly: true, currency: report.currency,
                           basis: report.accountingBasis, form: "424B4", filedAt: report.filedAt, url: report.originalUrl,
                           accession: report.accession)
        latest?.isUnaudited = true
        latest?.operatingMargin = margin(current).map { OperatingMargin(current: $0, prior: margin(prior)) }
        return latest
    }

    /// At the same dates and duration, prefer the verified issuer-specific report.
    func supersedes(_ history: Self) -> Bool {
        if current.end != history.current.end { return current.end > history.current.end }
        if quarterly != history.quarterly { return !quarterly }
        return current.start == history.current.start
    }

    static func latestEarningsRevenue(in watch: OwnerFilingWatch, for company: ResearchCompany,
                                      now: Date) -> OwnerFilingWatch.VerifiedRevenue? {
        latestEarningsRevenue(in: watch.items, for: company, now: now)
    }

    static func latestEarningsRevenue(in items: [OwnerFilingWatch.Item], for company: ResearchCompany,
                                      now: Date) -> OwnerFilingWatch.VerifiedRevenue? {
        latestEarnings(in: items, for: company, now: now)?.revenue
    }

    static func latestEarnings(in items: [OwnerFilingWatch.Item], for company: ResearchCompany, now: Date) -> Earnings? {
        guard OwnerFilingWatch.reportedRevenueIssuers[company.symbol] == company.cik else { return nil }
        return items.compactMap { item -> Earnings? in
            guard item.symbol == company.symbol, let revenue = item.verifiedRevenue(now: now),
                  let published = OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true) else { return nil }
            let margin: OperatingMargin? = if let income = item.verifiedOperatingIncome(now: now), revenue.current.amountMillions > 0 {
                .init(current: income.current.operating / revenue.current.amountMillions,
                      prior: revenue.prior.amountMillions > 0 ? income.prior.operating / revenue.prior.amountMillions : nil)
            } else { nil }
            return .init(item: item, revenue: revenue, eps: item.verifiedDilutedEPS(now: now), operatingMargin: margin, published: published)
        }.max { $1.isPreferred(to: $0) }
    }

    static func includedSupplemental(for company: ResearchCompany) -> Self? {
        switch (company.symbol, company.cik) {
        case ("ANT", "0002130357"):
            return IncludedFinancialHistory.antQuarter.flatMap { from($0, for: company) }
        case ("TSM", "0001046179"):
            return IncludedFinancialHistory.tsmQuarter.flatMap { from($0, for: company) }
        default:
            return nil
        }
    }

    private static func period(_ point: OwnerFinancialHistory.Point) -> Period? {
        guard let amount = point.decimal, let filingURL = secURL(point.filingUrl) else { return nil }
        return .init(start: point.periodStart, end: point.periodEnd, amount: amount, filingURL: filingURL)
    }

    private static func filed(current: OwnerReportedRevenuePeriod, prior: OwnerReportedRevenuePeriod,
                              quarterly: Bool, currency: String, basis: String, form: String,
                              filedAt: String, url: String, accession: String) -> Self? {
        guard let amount = current.amount, let filingURL = secURL(url) else { return nil }
        let latest = Period(start: current.periodStart, end: current.periodEnd, amount: amount, filingURL: filingURL)
        let change = current.change(from: prior).flatMap { $0.isNaN ? nil : $0 }
        let previous = prior.amount.map { Period(start: prior.periodStart, end: prior.periodEnd, amount: $0, filingURL: filingURL) }
        return .init(current: latest, prior: previous, quarterly: quarterly, currency: currency,
                     basis: basis, form: form, filedAt: filedAt, change: change, accession: accession)
    }

    private static func secURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme == "https", url.host == "www.sec.gov" else { return nil }
        return url
    }
}

/// One company's newest verifiable revenue disclosure. Period lengths and currencies
/// travel with each amount so monthly sales and annual revenue can share a watchlist.
struct WatchlistRevenue: Equatable {
    enum Period: String { case month = "Month ended", quarter = "Quarter ended", year = "Year ended" }

    let period: Period
    let end: String
    let amount: Decimal
    let currency: String?
    let change: Decimal?
    let source: URL
    var isUnaudited = false
    var label = "Revenue"

    static func latest(for company: ResearchCompany, filed: CompanyLatestReport?,
                       watch: OwnerFilingWatch?, now: Date) -> Self? {
        var latest = statement(filed)
        if let watch, let earnings = CompanyLatestReport.latestEarningsRevenue(in: watch, for: company, now: now),
           earnings.current.periodEnd > (latest?.end ?? "") {
            latest = release(earnings)
        }
        if company.symbol == "TSM", company.cik == "0001046179", let month = watch?.latestTSMMonthlyRevenue(now: now),
           month.currentEnd > (latest?.end ?? "") {
            latest = Self(period: .month, end: month.currentEnd, amount: month.currentTWD,
                          currency: "TWD", change: month.change, source: month.filing)
        }
        return latest
    }

    static func included(for company: ResearchCompany, now: Date) -> Self? {
        let history = IncludedFinancialHistory.recent(for: company)
        let report = CompanyLatestReport.includedSupplemental(for: company)
            ?? history.flatMap { CompanyLatestReport.from($0, for: company) }
        let latest = statement(report)
        if let releases = history?.earningsReleases,
           let earnings = CompanyLatestReport.latestEarningsRevenue(in: releases, for: company, now: now),
           earnings.current.periodEnd > (latest?.end ?? "") {
            return release(earnings)
        }
        return latest
    }

    static func included(for listing: SECListing, checked: OwnerFilingWatch.Item?, now: Date) -> Self? {
        let quarterly = IncludedReportedScreens.latestFact(for: listing, period: .quarterly)
        if let newest = IncludedListedEarnings.newest(for: listing, after: quarterly?.result.periodEnd,
                                                     checked: checked, now: now) {
            return release(newest.revenue)
        }
        let period: ReportedScreenPeriod = quarterly == nil ? .annual : .quarterly
        guard let fact = quarterly ?? IncludedReportedScreens.latestFact(for: listing, period: period),
              let amount = fact.result.reportedRevenue, let source = fact.result.filing else { return nil }
        let growth = IncludedReportedScreens.facts(for: listing, period: period).first {
            $0.metric == .revenueGrowth && $0.sameRevenue(as: fact)
        }?.result.signedRate
        return Self(period: period == .quarterly ? .quarter : .year, end: fact.result.periodEnd,
                    amount: amount, currency: fact.result.unit, change: growth.map { $0 / 100 },
                    source: source, label: fact.result.revenueLabel)
    }

    private static func statement(_ filed: CompanyLatestReport?) -> Self? {
        filed.map {
            Self(period: $0.quarterly ? .quarter : .year, end: $0.current.end, amount: $0.current.amount,
                 currency: $0.currency, change: $0.change, source: $0.current.filingURL, isUnaudited: $0.isUnaudited)
        }
    }

    private static func release(_ earnings: OwnerFilingWatch.VerifiedRevenue) -> Self {
        Self(period: .quarter, end: earnings.current.periodEnd, amount: earnings.current.amountMillions * 1_000_000,
             currency: earnings.currency, change: earnings.changePercent / 100, source: earnings.exhibit)
    }

    func displayAmount(locale: Locale) -> String {
        ReportedAmountText.compact(amount, currency: currency, locale: locale)
    }
}
