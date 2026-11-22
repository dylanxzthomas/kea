import Foundation

/// One revenue figure and its disclosed fiscal period from a validated Financials receipt.
struct CompanyLatestReport: Equatable {
    struct Period: Equatable {
        let start: String
        let end: String
        let amount: Decimal
        let filingURL: URL
    }

    let current: Period
    let prior: Period?
    let quarterly: Bool
    let currency: String
    let basis: String
    let form: String
    let filedAt: String
    let change: Decimal?

    static func from(_ history: OwnerFinancialHistory, for company: ResearchCompany) -> Self? {
        guard history.status == .available, history.symbol == company.symbol, history.cik == company.cik,
              let revenue = history.metrics.first(where: { $0.id == .revenue && $0.status == .available }),
              let currency = revenue.unit, let basis = revenue.accountingBasis else { return nil }
        // At a shared fiscal year-end the annual statement gives the full-year result.
        let quarterly = (revenue.quarterly.first?.periodEnd ?? "") > (revenue.annual.first?.periodEnd ?? "")
        guard let reported = (quarterly ? revenue.quarterly : revenue.annual).first,
              let current = period(reported), current.amount >= 0 else { return nil }

        // A later-filed prior-period revision is outside the current filing's comparison.
        let pair = revenue.yearOverYear(quarterly: quarterly).flatMap { match in
            let sameFiling = match.prior.accession == reported.accession && match.prior.filedAt == reported.filedAt
            return sameFiling || match.prior.filedAt < reported.filedAt ? match : nil
        }
        let prior = pair.flatMap { period($0.prior) }
        return .init(current: current, prior: prior, quarterly: quarterly, currency: currency, basis: basis,
                     form: reported.form, filedAt: reported.filedAt, change: prior == nil ? nil : pair.map { $0.percent / 100 })
    }

    static func from(_ receipt: OwnerTSMQuarterReport, for company: ResearchCompany) -> Self? {
        guard receipt.symbol == company.symbol, receipt.cik == company.cik, let report = receipt.report else { return nil }
        return filed(current: report.current, prior: report.prior, quarterly: true, currency: report.currency,
                     basis: report.accountingBasis, form: "6-K", filedAt: report.filedAt, url: report.exhibitUrl)
    }

    static func from(_ receipt: OwnerANTAnnualReport, for company: ResearchCompany) -> Self? {
        guard receipt.symbol == company.symbol, receipt.cik == company.cik, let report = receipt.report else { return nil }
        return filed(current: report.current, prior: report.prior, quarterly: false, currency: report.currency,
                     basis: report.accountingBasis, form: "424B4", filedAt: report.filedAt, url: report.originalUrl)
    }

    /// At the same dates and duration, prefer the verified issuer-specific report.
    func supersedes(_ history: Self) -> Bool {
        if current.end != history.current.end { return current.end > history.current.end }
        if quarterly != history.quarterly { return !quarterly }
        return current.start == history.current.start
    }

    static func latestEarningsRevenue(in watch: OwnerFilingWatch, for company: ResearchCompany,
                                      now: Date) -> OwnerFilingWatch.VerifiedRevenue? {
        guard OwnerFilingWatch.reportedRevenueIssuers[company.symbol] == company.cik else { return nil }
        return watch.items.compactMap { item -> (report: OwnerFilingWatch.VerifiedRevenue, published: Date)? in
            guard item.symbol == company.symbol, let report = item.verifiedRevenue(now: now),
                  let published = OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true) else { return nil }
            return (report, published)
        }.max { ($0.report.current.periodEnd, $0.published) < ($1.report.current.periodEnd, $1.published) }?.report
    }

    private static func period(_ point: OwnerFinancialHistory.Point) -> Period? {
        guard let amount = point.decimal, let filingURL = secURL(point.filingUrl) else { return nil }
        return .init(start: point.periodStart, end: point.periodEnd, amount: amount, filingURL: filingURL)
    }

    private static func filed(current: OwnerReportedRevenuePeriod, prior: OwnerReportedRevenuePeriod,
                              quarterly: Bool, currency: String, basis: String, form: String,
                              filedAt: String, url: String) -> Self? {
        guard let amount = current.amount, let filingURL = secURL(url) else { return nil }
        let latest = Period(start: current.periodStart, end: current.periodEnd, amount: amount, filingURL: filingURL)
        let change = current.change(from: prior).flatMap { $0.isNaN ? nil : $0 }
        let previous = prior.amount.map { Period(start: prior.periodStart, end: prior.periodEnd, amount: $0, filingURL: filingURL) }
        return .init(current: latest, prior: previous, quarterly: quarterly, currency: currency,
                     basis: basis, form: form, filedAt: filedAt, change: change)
    }

    private static func secURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme == "https", url.host == "www.sec.gov" else { return nil }
        return url
    }
}
