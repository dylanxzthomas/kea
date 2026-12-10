//
//  InvestorDigestViews.swift
//  Kea
//
//  The investor digest (Updates and a portfolio's filings): a day-by-day list of disclosures for
//  followed or held companies, built from the filing monitor, followed listings, held-listing
//  filing checks, retained earnings, bundled history, issuer news and corporate transactions.
//  Foundation part: scopes (`PortfolioDigestScope`), verified figures (`DigestReportedFigures`),
//  the digest index (`InvestorDigest`), the spoken briefing script and on-demand filing lookups.
//  iOS part: speech playback (`DigestSpeechSession`), the briefing player and `InvestorDigestView`,
//  which re-reads filings on `TodayFilingReadPolicy.spacing` and brokerage holdings on
//  `OwnerResearchStore.brokerageRefreshInterval` while visible.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/today-and-updates.md
//

import Foundation

extension OwnerFilingWatch.VerifiedCurrentEvent {
    /// A one-sentence description of a verified current event for the digest row.
    func detail(locale: Locale) -> String {
        switch self {
        case .debtOffering(let amount, let date):
            let principal = ReportedAmountText.compact(amount, currency: "CAD", locale: locale)
            return "The offering closed \(ResearchDate.display(date)) with \(principal) in senior notes principal."
        case .dividendAdjustment(let amount, let previous, let period, let payment):
            let format = Decimal.FormatStyle.number.precision(.fractionLength(0...8)).locale(locale)
            let fiscal = "\(period.suffix(2)) \(period.prefix(4))"
            return "\(fiscal) dividend adjusted from TWD \(previous.formatted(format)) to TWD \(amount.formatted(format)) per common share. Payable \(ResearchDate.display(payment))."
        case .buildingAcquisitions(let amount, let month):
            let total = ReportedAmountText.compact(amount, currency: "TWD", locale: locale)
            let monthDate = ResearchDate.parse(month + "-01")
            let monthTitle = monthDate?.formatted(.dateTime.month(.wide).year().locale(locale)) ?? month
            return "TSMC and its subsidiaries reported \(total) in buildings and facilities acquisitions for \(monthTitle)."
        case .equityPlacement(let placement):
            let proceeds = ReportedAmountText.compact(placement.privateProceeds, currency: "USD", locale: locale)
            let shares = placement.privateShares.formatted(.number.locale(locale))
            let price = placement.pricePerShare.formatted(.currency(code: "USD").locale(locale))
            return "Anthropic closed a private placement of \(shares) Class N shares at \(price) each on \(ResearchDate.display(placement.date)). The issuer reported about \(proceeds) in proceeds from that placement."
        case .ceoReinstatement(let name, let cfo, let date):
            return "NVIDIA reinstated \(name) as president, CEO and a director effective \(ResearchDate.display(date)). \(cfo) continues as executive vice president and CFO."
        }
    }
}

// MARK: - Scope

/// Which companies a digest covers when opened from a portfolio: a manual book's tickers, all
/// linked accounts, one account, or one linked position. Held in memory only.
struct PortfolioDigestScope {
    enum LinkedAccounts: Equatable {
        case all
        case account(String)
    }

    /// One linked brokerage position the digest was opened for, re-checked against each portfolio read.
    struct LinkedPosition: Hashable {
        enum Read {
            case verified(BrokeragePortfolioReceipt.Account, BrokeragePortfolioReceipt.Position, retained: Bool)
            case removed
            case unavailable
        }

        let session: UUID
        let accountID: String
        let positionID: String
        let ticker: String
        let kind: BrokeragePortfolioReceipt.Position.Kind
        let venue: String?
        let currency: String?

        init(session: UUID, accountID: String, position: BrokeragePortfolioReceipt.Position) {
            self.session = session
            self.accountID = accountID
            positionID = position.id
            ticker = position.ticker
            kind = position.kind
            venue = position.secExchange ?? position.exchange
            currency = position.currency
        }

        var scopeID: String { "holding:\(accountID)|\(positionID)" }

        /// Finds the position in the current read (or its retained holdings). `.removed` when the
        /// account or position is gone; `.unavailable` when the read can't confirm it.
        func read(_ current: BrokeragePortfolioReceipt?, previous: LinkedPortfolioLastReported, session: UUID) -> Read {
            guard self.session == session, let current, current.status == .available else { return .unavailable }
            guard let account = current.accounts.first(where: { $0.id == accountID }) else { return .removed }
            let dated = previous.accountWithRetainedHoldings(account)
            let display = dated ?? account
            guard let positions = display.positions else { return .unavailable }
            guard let position = positions.first(where: {
                $0.id == positionID && $0.ticker == ticker && $0.kind == kind && $0.currency == currency
                    && ($0.secExchange ?? $0.exchange) == venue
            }), let shares = Decimal(string: position.quantity, locale: Locale(identifier: "en_US_POSIX")),
                !shares.isNaN, shares != 0 else { return dated == nil ? .removed : .unavailable }
            let retained = dated != nil || account.connectionStatus == .disconnected || account.connectionStatus == .needsReconnect
            return .verified(display, position, retained: retained)
        }
    }

    var name: String
    var symbols: Set<String>
    let isSample: Bool
    var extraListings: [HeldSECListing] = []
    var expectedListedIssuers: [String: String] = [:]
    /// An in-memory scope identifier. Two accounts may have the same name and holdings.
    var selectionID: String? = nil
    var positionSymbol: String? = nil
    var openingFilingDay: String? = nil
    var linkedPosition: LinkedPosition? = nil
    var linkedAccounts: LinkedAccounts? = nil
    var linkedHoldingsSession: UUID? = nil
    var holdingsNotice: String? = nil
    func companies(in directory: [ResearchCompany]) -> [ResearchCompany] {
        directory.filter { symbols.contains($0.symbol) }
    }
}

// MARK: - Reported figures

/// Current and prior-year figures checked against the same filing, exhibit or monthly release.
struct DigestReportedFigures: Equatable {
    struct AmountMove: Equatable {
        let text: String
        let value: Decimal
    }

    struct Line: Equatable {
        enum Movement: Equatable {
            case percent(Decimal)
            case perShare(change: Decimal, prior: Decimal)
        }

        let label: String
        let current: String
        let prior: String?
        /// Year-over-year change, when the prior figure allows one.
        let change: String?
        var movement: Movement? = nil
        var amountMove: AmountMove? = nil
    }

    /// e.g. "Quarter ended Oct 26, 2026 · compared with Oct 27, 2025"
    let period: String
    let lines: [Line]
    /// The exact exhibit or monthly-revenue document the figures come from.
    let source: URL
    var isEarningsExhibit = false

    static func release(_ revenue: OwnerFilingWatch.VerifiedRevenue, eps: OwnerFilingWatch.VerifiedEPS?,
                        locale: Locale = .current, dilutedEPSLabel: String = "Diluted EPS") -> Self {
        var lines = [Line(label: "Revenue", current: revenueText(revenue.current.amountMillions, currency: revenue.currency, locale: locale),
                          prior: revenueText(revenue.prior.amountMillions, currency: revenue.currency, locale: locale),
                          change: percentText(revenue.changePercent, locale: locale) + " year over year",
                          movement: .percent(revenue.changePercent),
                          amountMove: signedAmount((revenue.current.amountMillions - revenue.prior.amountMillions) * 1_000_000,
                                                   currency: revenue.currency, locale: locale))]
        // EPS only from the same exhibit, currency and both quarter ends as the revenue.
        if let eps, eps.exhibit == revenue.exhibit, eps.currency == revenue.currency,
           eps.current.end == revenue.current.periodEnd, eps.prior.end == revenue.prior.periodEnd {
            let difference = eps.current.amount - eps.prior.amount
            let change = difference
                .formatted(.number.precision(.fractionLength(2...4)).sign(strategy: .always(includingZero: false)).locale(locale))
            lines.append(Line(label: dilutedEPSLabel, current: perShare(eps.current.amount, currency: eps.currency, locale: locale),
                              prior: perShare(eps.prior.amount, currency: eps.currency, locale: locale),
                              change: "\(change) per share", movement: .perShare(change: difference, prior: eps.prior.amount),
                              amountMove: signedAmount(difference, currency: eps.currency, perShare: true, locale: locale)))
        }
        return Self(period: "Quarter ended \(day(revenue.current.periodEnd, locale: locale)) · compared with \(day(revenue.prior.periodEnd, locale: locale))",
                    lines: lines, source: revenue.exhibit, isEarningsExhibit: true)
    }

    static func monthly(_ month: OwnerFilingWatch.VerifiedMonthlyRevenue, locale: Locale = .current) -> Self {
        let percent = month.change.map { $0 * 100 }
        let change = percent.map { percentText($0, locale: locale) + " year over year" }
        return Self(period: "Month ended \(day(month.currentEnd, locale: locale)) · compared with \(day(month.priorEnd, locale: locale))",
                    lines: [Line(label: "Monthly revenue", current: amount(month.currentTWD, currency: "TWD", locale: locale),
                                 prior: amount(month.priorTWD, currency: "TWD", locale: locale),
                                 change: change, movement: percent.map(Line.Movement.percent),
                                 amountMove: signedAmount(month.currentTWD - month.priorTWD, currency: "TWD", locale: locale))],
                    source: month.filing)
    }

    static func report(_ report: CompanyLatestReport, locale: Locale = .current) -> Self {
        let source = report.current.filingURL
        let sameReport = report.prior.flatMap { $0.filingURL == source ? $0 : nil }
        let prior = sameReport.map { amount($0.amount, currency: report.currency, locale: locale) }
        let percent = prior.flatMap { _ in report.change }.map { $0 * 100 }
        let change = percent.map { percentText($0, locale: locale) + " year over year" }
        let period = "\(report.quarterly ? "Quarter" : "Fiscal year") ended \(day(report.current.end, locale: locale))"
        let basis = report.isUnaudited ? " · Unaudited" : ""
        let line = Line(label: "Revenue", current: amount(report.current.amount, currency: report.currency, locale: locale),
                        prior: prior, change: change, movement: percent.map(Line.Movement.percent),
                        amountMove: sameReport.flatMap {
                            signedAmount(report.current.amount - $0.amount, currency: report.currency, locale: locale)
                        })
        return Self(period: period + basis, lines: [line], source: source)
    }

    static func includedListing(_ fact: IncludedReportedScreens.ListingFact,
                                period: ReportedScreenPeriod, locale: Locale = .current) -> Self? {
        let row = fact.result
        guard let source = row.filing, let current = row.reportedRevenue, let prior = row.priorRevenue,
              current >= 0, prior > 0 else { return nil }
        let end = day(row.periodEnd, locale: locale)
        let percent = (current - prior) / prior * 100
        let line = Line(label: row.revenueLabel, current: amount(current, currency: row.unit, locale: locale),
                        prior: amount(prior, currency: row.unit, locale: locale),
                        change: percentText(percent, locale: locale) + " year over year",
                        movement: .percent(percent),
                        amountMove: signedAmount(current - prior, currency: row.unit, locale: locale))
        return Self(period: "\(period == .quarterly ? "Quarter" : "Fiscal year") ended \(end)", lines: [line], source: source)
    }

    static func statement(_ report: SECListingDetailReceipt.ReportedChanges.Report, source: URL,
                          locale: Locale = .current) -> Self? {
        let metrics = report.headlineMetrics + report.metrics.filter { $0.id == "diluted_eps" }
        let lines = metrics.compactMap { metric -> Line? in
            guard let figures = metric.amounts else { return nil }
            if metric.id == "diluted_eps" {
                let currency = String(metric.unit.prefix(3))
                let difference = figures.current - figures.prior
                let signed = difference.formatted(.number.precision(.fractionLength(2...4)).sign(strategy: .always(includingZero: false)).locale(locale))
                return Line(label: "\(metric.accountingBasis) diluted EPS",
                            current: perShare(figures.current, currency: currency, locale: locale),
                            prior: perShare(figures.prior, currency: currency, locale: locale),
                            change: "\(signed) per share", movement: .perShare(change: difference, prior: figures.prior),
                            amountMove: signedAmount(difference, currency: currency, perShare: true, locale: locale))
            }
            let percent = figures.prior > 0 ? (figures.current - figures.prior) / figures.prior * 100 : nil
            let change = percent.map { percentText($0, locale: locale) + " year over year" }
            return Line(label: metric.displayLabel,
                        current: amount(figures.current, currency: metric.unit, locale: locale),
                        prior: amount(figures.prior, currency: metric.unit, locale: locale),
                        change: change, movement: percent.map(Line.Movement.percent),
                        amountMove: signedAmount(figures.current - figures.prior, currency: metric.unit, locale: locale))
        }
        guard !lines.isEmpty else { return nil }
        let period = report.form.hasPrefix("10-Q") || report.form == "6-K" ? "Quarter" : "Fiscal year"
        return Self(period: "\(period) ended \(day(report.periodEnd, locale: locale)) · compared with \(day(report.previousEnd, locale: locale))",
                    lines: lines, source: source)
    }

    static func revenueText(_ millions: Decimal, currency: String?, locale: Locale) -> String {
        ReportedAmountText.compact(millions * 1_000_000, currency: currency, locale: locale)
    }

    static func amount(_ value: Decimal, currency: String, locale: Locale) -> String {
        let unit: (scale: Decimal, suffix: String)
        switch value < 0 ? -value : value {
        case 1_000_000_000_000...: unit = (1_000_000_000_000, "T")
        case 1_000_000_000...: unit = (1_000_000_000, "B")
        case 1_000_000...: unit = (1_000_000, "M")
        default: unit = (1, "")
        }
        return "\(currency) \((value / unit.scale).formatted(.number.precision(.fractionLength(0...2)).locale(locale)))\(unit.suffix)"
    }

    static func perShare(_ value: Decimal, currency: String?, locale: Locale) -> String {
        let number = value.formatted(.number.precision(.fractionLength(2...4)).locale(locale))
        return currency.map { "\($0) \(number) per diluted share" } ?? "\(number) per diluted share (reported dollars)"
    }

    static func signedAmount(_ value: Decimal, currency: String?, perShare isPerShare: Bool = false,
                             locale: Locale = .current) -> AmountMove? {
        guard let currency, !value.isNaN else { return nil }
        let magnitude = isPerShare ? perShare(abs(value), currency: currency, locale: locale)
            : ReportedAmountText.compact(abs(value), currency: currency, locale: locale)
        let sign = value > 0 ? "+" : value < 0 ? "−" : ""
        return AmountMove(text: sign + magnitude, value: value)
    }

    static func percentText(_ percent: Decimal, locale: Locale) -> String {
        let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
        let text = (percent / 100).formatted(style)
        return percent > 0 && text != Decimal.zero.formatted(style) ? "+" + text : text
    }

    /// A filing's ISO period end as a civil date, independent of the device's time zone.
    static func day(_ value: String, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return value }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
        style.timeZone = TimeZone(secondsFromGMT: 0)!
        return date.formatted(style)
    }
}

// MARK: - Digest index

/// Indexes disclosures by New York filing day. A date-only publication retains its civil date.
struct InvestorDigest {
    /// One disclosure on one day for one company, with optional verified figures and links.
    struct Entry: Identifiable {
        let id: String
        let day: String
        let company: ResearchCompany
        let title: String
        let detail: String?
        let priority: Int
        let filing: OwnerFilingWatch.Item?
        let source: URL?
        /// Verified current and prior-year figures from the corresponding source.
        var figures: DigestReportedFigures? = nil
        var transactionID: String? = nil
        var earningsReceipt: OwnerFilingWatch.Item? = nil
        var isIncludedReport = false
        var managementNote: SECListingStatementReceipt.ManagementContext.Note? = nil
        var quarterStatement: QuarterStatement? = nil
        var periodicFiling: PeriodicFiling? = nil
        var currentEvent: OwnerFilingWatch.VerifiedCurrentEvent? = nil
        var earningsWithheld = false
    }
    static let earningsDisagreement = "Available records disagree on this release. Check the original SEC filing for the figures."
    /// A 10-Q/10-K-style filing on a followed listing that the digest can open as a statement.
    struct PeriodicFiling: Equatable {
        let listing: SECListing
        let accession: String
        let form: String
        let day: String
        let source: URL

        init?(listing: SECListing, filing: SECListingDetailReceipt.Filing, now: Date) {
            guard SECListingStatementReceipt.comparisonPeriod(filing.form) != nil,
                  filing.filedAt.count == 10, InvestorDigest.publishedDay(filing.filedAt) == filing.filedAt,
                  filing.filedAt <= InvestorDigest.day(now),
                  let source = listing.originalURL(filing.documentUrl, accession: filing.accession) else { return nil }
            self.listing = listing
            accession = filing.accession
            form = filing.form
            day = filing.filedAt
            self.source = source
        }

        var eventID: String { "sec:\(listing.cik):\(accession)" }
        var filing: SECListingDetailReceipt.Filing {
            .init(form: form, accession: accession, filedAt: day, documentUrl: source.absoluteString)
        }

        func matches(_ entry: Entry) -> Bool {
            entry.id == eventID && entry.day == day && entry.source == source
                && entry.company.cik == listing.cik && entry.company.symbol == listing.symbol
        }
    }
    /// A quarter's reported changes attached to a periodic filing entry.
    struct QuarterStatement {
        let listing: SECListing
        let filing: SECListingDetailReceipt.Filing
        let report: SECListingDetailReceipt.ReportedChanges.Report
        let source: URL
        let isIncluded: Bool
    }
    /// One company's entries on one day.
    struct Group: Identifiable {
        let company: ResearchCompany
        let entries: [Entry]
        var id: String { company.cik }
    }

    static let zone = TimeZone(identifier: "America/New_York")!
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = zone
        return value
    }

    /// The New York calendar day of `date`.
    static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func pickerDate(_ day: String) -> Date? {
        let fields = day.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2], hour: 12))
    }

    /// The digest day for a timestamp; a date-only value keeps its own date.
    static func publishedDay(_ value: String) -> String? {
        guard let date = OwnerFilingCheckValidator.timestamp(value, dateAllowed: true) else { return nil }
        return value.count == 10 ? value : day(date)
    }

    let entries: [Entry]
    var days: [String] { Set(entries.map(\.day)).sorted(by: >) }
    func earlier(than day: String) -> String? { days.first { $0 < day } }

    /// Only one issuer's entries; nil keeps everything.
    func focused(on issuer: String?) -> Self {
        guard let issuer else { return self }
        return .init(entries: entries.filter { $0.company.cik == issuer })
    }

    /// A release and a periodic report keep their own source and reporting dates. A separate link can
    /// join them only when both current and prior-year quarter ends match the exact listing.
    static func quarterStatement(for entry: Entry, listing: SECListing, archive: SECListingDetailReceipt?,
                                 watched: SECListingWatchReceipt.Entry?, now: Date) -> QuarterStatement? {
        guard listing.symbol == entry.company.symbol, listing.cik == entry.company.cik,
              let release = entry.earningsReceipt, release.symbol == listing.symbol, release.eventId == entry.id,
              let revenue = release.verifiedRevenue(now: now), revenue.exhibit == entry.figures?.source else { return nil }
        let archived = archive.flatMap { $0.listing.id == listing.id ? $0 : nil }
        let followed = watched.flatMap { $0.listing.id == listing.id ? $0 : nil }
        func eligible(_ filing: SECListingDetailReceipt.Filing) -> Bool {
            filing.form == "10-Q" && filing.filedAt >= entry.day && filing.filedAt <= day(now)
        }
        func companion(_ filing: SECListingDetailReceipt.Filing, report: SECListingDetailReceipt.ReportedChanges.Report?,
                       included: Bool) -> QuarterStatement? {
            guard let report, report.periodEnd == revenue.current.periodEnd, report.previousEnd == revenue.prior.periodEnd,
                  let source = listing.originalURL(filing.documentUrl, accession: filing.accession), source != revenue.exhibit else { return nil }
            return .init(listing: listing, filing: filing, report: report, source: source, isIncluded: included)
        }
        let archiveFilings = (archived?.filings ?? []).filter(eligible)
        let archivedReports = archived?.archivedReportedChanges(for: archiveFilings, now: now) ?? [:]
        let candidates = (followed?.filings ?? []).filter(eligible).compactMap { filing in
            companion(filing, report: followed?.verifiedStatementPreview(for: filing, now: now), included: false)
        } + archiveFilings.compactMap { filing in
            companion(filing, report: archivedReports[filing.accession], included: true)
        }
        return candidates.max {
            ($0.filing.filedAt, $0.filing.accession, $0.isIncluded ? 0 : 1)
                < ($1.filing.filedAt, $1.filing.accession, $1.isIncluded ? 0 : 1)
        }
    }

    func addingQuarterStatements(listings: [SECListing], watch: SECListingWatchReceipt?, now: Date) -> Self {
        Self(entries: entries.map { entry in
            guard entry.earningsReceipt != nil else { return entry }
            let matches = listings.filter { $0.symbol == entry.company.symbol && $0.cik == entry.company.cik }
            guard let listing = matches.first, matches.count == 1 else { return entry }
            let archiveListing = IncludedReportedScreens.comparisonListing(symbol: listing.symbol, cik: listing.cik, exchange: listing.exchange) ?? listing
            let archive = IncludedListedFinancialHistory.history(for: archiveListing)
            guard let statement = Self.quarterStatement(for: entry, listing: listing, archive: archive,
                                                         watched: watch?.entry(for: listing), now: now) else { return entry }
            var related = entry
            related.quarterStatement = statement
            return related
        })
    }

    static func companyChoices(_ companies: [ResearchCompany]) -> [ResearchCompany] {
        var seen = Set<String>()
        return companies.filter { seen.insert($0.cik).inserted }
            .sorted { ($0.symbol, $0.cik) < ($1.symbol, $1.cik) }
    }

    func visibleUpdateDays(selected: String) -> [String] {
        let available = days
        let recent = Array(available.prefix(5))
        return available.contains(selected) && !recent.contains(selected) ? recent + [selected] : recent
    }

    static func included(companies: [ResearchCompany], listings: [SECListing], now: Date) -> Self {
        var seenIssuers = Set<String>()
        var entries: [Entry] = []
        for company in companies {
            guard !seenIssuers.contains(company.cik) else { continue }
            let history = IncludedFinancialHistory.recent(for: company)
            let statement = CompanyLatestReport.includedSupplemental(for: company)
                ?? history.flatMap { CompanyLatestReport.from($0, for: company) }
            let entry: Entry
            if let release = includedRelease(history?.earningsReleases ?? [], company: company,
                                             periodFrom: statement?.current.end, now: now) {
                entry = release
            } else if let statement, let accession = statement.accession {
                let figures = DigestReportedFigures.report(statement)
                entry = .init(id: "sec:\(company.cik):\(accession)", day: statement.filedAt, company: company,
                              title: filingTitle(statement.form).0, detail: figures.period, priority: 1,
                              filing: nil, source: figures.source, figures: figures)
            } else { continue }
            guard let day = publishedDay(entry.day), day <= Self.day(now) else { continue }
            seenIssuers.insert(company.cik)
            entries.append(entry)
        }
        for listing in listings where !seenIssuers.contains(listing.cik) {
            let candidates = ReportedScreenPeriod.allCases.compactMap { period -> (ReportedScreenPeriod, IncludedReportedScreens.ListingFact)? in
                guard let fact = IncludedReportedScreens.facts(for: listing, period: period).first(where: { $0.metric == .revenueGrowth }) else { return nil }
                return (period, fact)
            }
            let newest = candidates.max(by: {
                ($0.1.result.periodEnd, $0.0 == .annual ? 1 : 0) < ($1.1.result.periodEnd, $1.0 == .annual ? 1 : 0)
            })
            let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
            let interim = SECListingDetailReceipt.reportedInterimListingIDs.contains(listing.id)
                ? IncludedListedFinancialHistory.history(for: listing)?.latestFiledInterimComparison(now: now) : nil
            let releases = IncludedListedEarnings.forListing(listing, now: now)
            let latestEnd = max(newest?.1.result.periodEnd ?? "", interim?.periodEnd ?? "")
            if let release = includedRelease(releases, company: company, periodFrom: latestEnd,
                                             now: now, dilutedEPSLabel: "GAAP diluted EPS") {
                seenIssuers.insert(listing.cik)
                entries.append(release)
                continue
            }
            if let interim, interim.periodEnd == latestEnd, interim.filedAt <= Self.day(now),
               let source = listing.originalURL(interim.filingUrl, accession: interim.accession),
               let figures = DigestReportedFigures.statement(interim, source: source) {
                seenIssuers.insert(listing.cik)
                entries.append(.init(id: "sec:\(listing.cik):\(interim.accession)", day: interim.filedAt, company: company,
                                     title: "Quarterly report", detail: nil, priority: 0, filing: nil, source: source, figures: figures))
                continue
            }
            guard let (period, fact) = newest, let figures = DigestReportedFigures.includedListing(fact, period: period),
                  fact.result.filedAt <= Self.day(now) else { continue }
            seenIssuers.insert(listing.cik)
            entries.append(.init(id: "sec:\(listing.cik):\(fact.result.accession)", day: fact.result.filedAt, company: company,
                                 title: filingTitle(fact.result.form).0, detail: figures.period, priority: 1,
                                 filing: nil, source: figures.source, figures: figures))
        }
        return Self(entries: entries)
    }

    static func includedRelease(_ items: [OwnerFilingWatch.Item], company: ResearchCompany,
                                periodFrom: String?, now: Date, dilutedEPSLabel: String = "Diluted EPS") -> Entry? {
        let newest = items.compactMap { item -> (OwnerFilingWatch.Item, OwnerFilingWatch.VerifiedRevenue, String)? in
            guard item.symbol == company.symbol, OwnerFilingWatch.reportedRevenueIssuers[item.symbol] == company.cik,
                  let revenue = item.verifiedRevenue(now: now), revenue.current.periodEnd >= (periodFrom ?? ""),
                  let filed = publishedDay(item.publishedAt), filed <= day(now) else { return nil }
            return (item, revenue, filed)
        }.max { ($0.1.current.periodEnd, $0.0.publishedAt) < ($1.1.current.periodEnd, $1.0.publishedAt) }
        guard let (item, revenue, filed) = newest else { return nil }
        let figures = DigestReportedFigures.release(revenue, eps: item.verifiedDilutedEPS(now: now), dilutedEPSLabel: dilutedEPSLabel)
        return .init(id: item.eventId, day: filed, company: company, title: "Reported earnings", detail: figures.period,
                     priority: 0, filing: nil, source: figures.source, figures: figures, earningsReceipt: item)
    }

    static func recentIncluded(companies: [ResearchCompany], listings: [SECListing], now: Date) -> [Entry] {
        let reports = included(companies: companies, listings: listings, now: now)
            .addingListedFilings(includedFilingReceipts(listings), now: now)
        return recent(reports.entries, now: now)
    }

    static func recentFollowedFilings(companies: [ResearchCompany], listings: [SECListing],
                                      watch: SECListingWatchReceipt, excluding: Set<String>, now: Date) -> [Entry] {
        let included = recentIncluded(companies: companies, listings: listings, now: now).map { entry in
            var copy = entry
            copy.isIncludedReport = true
            return copy
        }
        let checked = Self(entries: []).addingListedFilings(explicitlyFollowedFilings(watch), listingWatch: watch, now: now)
        let reports = checked.addingIncludedTimeline(Self(entries: included), now: now).entries.filter {
            ($0.figures != nil || $0.priority <= 2) && !excluding.contains($0.id)
        }
        return recent(reports, now: now)
    }

    static func holdingFilingPreview(included: Self, followed: [HeldSECFilingReceipt.Entry],
                                     watch: SECListingWatchReceipt?, monitored: Self? = nil, now: Date) -> Entry? {
        let checked = (monitored ?? Self(entries: [])).addingListedFilings(followed, listingWatch: watch, now: now)
        let material = checked.addingIncludedTimeline(included, now: now).entries.filter { entry in
            entry.source != nil && (entry.figures != nil || entry.managementNote != nil || entry.priority <= 2)
        }
        return recent(material, now: now).first ?? included.entries.max { $0.day < $1.day }
    }

    private static func recent(_ entries: [Entry], now: Date) -> [Entry] {
        let since = day(calendar.date(byAdding: .day, value: -29, to: now) ?? now)
        let today = day(now)
        return entries.filter { (since...today).contains($0.day) }.sorted { left, right in
            if left.day != right.day { return left.day > right.day }
            if (left.figures != nil) != (right.figures != nil) { return left.figures != nil }
            if (left.managementNote != nil) != (right.managementNote != nil) { return left.managementNote != nil }
            return (left.priority, left.company.symbol, left.id) < (right.priority, right.company.symbol, right.id)
        }
    }

    private static func includedFilingReceipts(_ listings: [SECListing]) -> [HeldSECFilingReceipt.Entry] {
        listings.compactMap { listing in
            guard let receipt = IncludedListedFinancialHistory.history(for: listing),
                  let checked = receipt.filingsRetrievedAt, !receipt.filings.isEmpty else { return nil }
            return .init(requestedSymbol: listing.symbol, exchange: listing.exchange, status: .available,
                         listing: listing, filingsRetrievedAt: checked, filings: receipt.filings)
        }
    }

    static func includedTimeline(companies: [ResearchCompany], listings: [SECListing], now: Date) -> Self {
        let reports = companies.map { company in
            (company, IncludedFinancialHistory.recent(for: company)?.earningsReleases ?? [])
        } + listings.map { listing in
            (ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik), IncludedListedEarnings.forListing(listing, now: now))
        }
        let latest = included(companies: companies, listings: listings, now: now)
        let entries = latest.addingEarnings(reports, after: nil, now: now).entries.map { entry in
            var included = entry
            included.isIncludedReport = true
            return included
        }
        return Self(entries: entries)
    }

    /// An included report can enrich a notice about the same original filing. Earnings copies must
    /// agree before their figures appear. The original filing stays available on a disagreement.
    func addingIncludedTimeline(_ included: Self, now: Date = .now) -> Self {
        let connectedIDs = Set(entries.map(\.id))
        let archived = Dictionary(included.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = entries.map { live -> Entry in
            guard let copy = archived[live.id], copy.isIncludedReport else { return live }
            if let reconciled = Self.reconcilingEarnings(live, with: copy, now: now) { return reconciled }
            guard live.figures == nil,
                  copy.company.cik == live.company.cik, copy.company.symbol == live.company.symbol,
                  copy.day == live.day, let figures = copy.figures,
                  let source = live.source,
                  source == figures.source || source.absoluteString == copy.earningsReceipt?.sourceUrl else { return live }
            return .init(id: live.id, day: live.day, company: live.company, title: copy.title,
                         detail: figures.period, priority: min(live.priority, copy.priority),
                         filing: live.filing, source: figures.source, figures: figures,
                         earningsReceipt: copy.earningsReceipt, isIncludedReport: true, managementNote: live.managementNote,
                         quarterStatement: live.quarterStatement, periodicFiling: live.periodicFiling ?? copy.periodicFiling)
        }
        return .init(entries: merged + included.entries.filter { !connectedIDs.contains($0.id) })
    }

    static func explicitlyFollowedFilings(_ watch: SECListingWatchReceipt?, holdings: [ResearchCompany]? = nil,
                                          now: Date = .now) -> [HeldSECFilingReceipt.Entry] {
        guard let watch else { return [] }
        let followed = holdings.map { $0.compactMap { watch.entry(for: $0) } } ?? watch.results
        return followed.compactMap { entry in
            guard entry.status == .watching || entry.status == .unavailable, let checked = entry.filingsRetrievedAt,
                  let date = OwnerFilingCheckValidator.timestamp(checked), date <= now else { return nil }
            return .init(requestedSymbol: entry.listing.symbol, exchange: entry.listing.exchange, status: .available,
                         listing: entry.listing, filingsRetrievedAt: checked, filings: entry.filings)
        }
    }

    func addingListedFilings(_ results: [HeldSECFilingReceipt.Entry],
                             listingWatch: SECListingWatchReceipt? = nil, now: Date = .now) -> Self {
        var updated = entries
        var indexes = Dictionary(entries.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for result in results {
            guard result.status == .available, let listing = result.listing else { continue }
            let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
            let watched = listingWatch?.entry(for: listing)
            for filing in result.filings {
                let id = "sec:\(listing.cik):\(filing.accession)"
                guard let url = listing.originalURL(filing.documentUrl, accession: filing.accession),
                      let day = Self.publishedDay(filing.filedAt) else { continue }
                let candidate: Entry
                if let release = watched?.verifiedEarningsRelease(for: filing, now: now),
                   let reported = Self.includedRelease([release], company: company, periodFrom: nil, now: now,
                                                       dilutedEPSLabel: "GAAP diluted EPS") {
                    candidate = reported
                } else {
                    let classification = Self.noticeTitle(filing.noticeKind) ?? Self.filingTitle(filing.form)
                    let figures = watched?.verifiedStatementPreview(for: filing, now: now)
                        .flatMap { DigestReportedFigures.statement($0, source: url) }
                    let note = watched?.verifiedManagementNotes(for: filing, now: now).first
                    let verified = figures != nil || note != nil
                    candidate = Entry(id: id, day: day, company: company, title: classification.0,
                                      detail: verified ? nil : "Filed \(filing.form)", priority: verified ? 0 : classification.1,
                                      filing: nil, source: url, figures: figures, managementNote: note,
                                      periodicFiling: PeriodicFiling(listing: listing, filing: filing, now: now))
                }
                if let index = indexes[id] {
                    updated[index] = Self.enriching(updated[index], with: candidate, original: url, now: now)
                } else {
                    indexes[id] = updated.count
                    updated.append(candidate)
                }
            }
        }
        return Self(entries: updated)
    }

    /// The checked, retained and included routes all use the same exact release comparison.
    private static func reconcilingEarnings(_ existing: Entry, with candidate: Entry, now: Date) -> Entry? {
        guard existing.id == candidate.id, existing.company.cik == candidate.company.cik,
              existing.company.symbol == candidate.company.symbol else { return nil }
        if existing.earningsWithheld { return existing }
        if candidate.earningsWithheld {
            return withheldEarnings(existing, original: existing.earningsReceipt.flatMap { URL(string: $0.sourceUrl) } ?? candidate.source)
        }
        guard let current = existing.earningsReceipt, let incoming = candidate.earningsReceipt else {
            if let current = existing.earningsReceipt, candidate.figures == nil,
               let earlier = URL(string: current.sourceUrl), let latest = candidate.source,
               differentPrimaryDocuments(earlier, latest, eventID: existing.id) {
                return withheldEarnings(existing, original: latest)
            }
            if let incoming = candidate.earningsReceipt, existing.figures == nil,
               let earlier = existing.source, let latest = URL(string: incoming.sourceUrl),
               differentPrimaryDocuments(earlier, latest, eventID: existing.id) {
                return withheldEarnings(existing, original: earlier)
            }
            return nil
        }
        guard let currentResult = EarningsCalendarResult.from(current, now: now),
              let incomingResult = EarningsCalendarResult.from(incoming, now: now) else { return nil }
        guard existing.day == candidate.day, current.form == incoming.form, current.sourceUrl == incoming.sourceUrl,
              let reconciled = EarningsCalendarResult.reconcile([currentResult, incomingResult]) else {
            return withheldEarnings(existing, original: URL(string: current.sourceUrl))
        }
        guard reconciled != currentResult, reconciled == incomingResult, let figures = candidate.figures else { return existing }
        return Entry(id: existing.id, day: existing.day, company: existing.company, title: existing.title,
                     detail: figures.period, priority: min(existing.priority, candidate.priority), filing: existing.filing,
                     source: figures.source, figures: figures, earningsReceipt: incoming,
                     isIncludedReport: candidate.isIncludedReport, managementNote: existing.managementNote,
                     quarterStatement: existing.quarterStatement, periodicFiling: existing.periodicFiling)
    }

    private static func differentPrimaryDocuments(_ first: URL, _ second: URL, eventID: String) -> Bool {
        let accession = String(eventID.suffix(20))
        let indexes: Set<String> = ["\(accession)-index.html", "\(accession)-index.htm"]
        return first != second && first.deletingLastPathComponent() == second.deletingLastPathComponent()
            && !indexes.contains(first.lastPathComponent) && !indexes.contains(second.lastPathComponent)
    }

    private static func withheldEarnings(_ entry: Entry, original: URL?) -> Entry {
        .init(id: entry.id, day: entry.day, company: entry.company, title: "Earnings release", detail: nil,
              priority: 0, filing: nil, source: original, earningsWithheld: true)
    }

    /// Merge only an identical report, keeping any working route to a full Kea brief.
    private static func enriching(_ existing: Entry, with candidate: Entry, original: URL, now: Date) -> Entry {
        if let reconciled = reconcilingEarnings(existing, with: candidate, now: now) { return reconciled }
        let canAddFigures = existing.figures == nil && candidate.figures != nil
        let canAddNote = existing.managementNote == nil && candidate.managementNote != nil
        let periodic = candidate.periodicFiling.flatMap { $0.matches(existing) ? $0 : nil }
        guard canAddFigures || canAddNote || (existing.periodicFiling == nil && periodic != nil), existing.day == candidate.day,
              existing.company.cik == candidate.company.cik, existing.company.symbol == candidate.company.symbol,
              existing.source == original || existing.filing?.sourceUrl == original.absoluteString ||
                existing.earningsReceipt?.sourceUrl == original.absoluteString else { return existing }
        return Entry(id: existing.id, day: existing.day, company: existing.company, title: existing.title,
                     detail: existing.detail, priority: min(existing.priority, candidate.priority), filing: existing.filing,
                     source: canAddFigures ? candidate.source : existing.source ?? candidate.source,
                     figures: existing.figures ?? candidate.figures, transactionID: existing.transactionID,
                     earningsReceipt: existing.earningsReceipt ?? candidate.earningsReceipt,
                     isIncludedReport: existing.isIncludedReport, managementNote: existing.managementNote ?? candidate.managementNote,
                     quarterStatement: existing.quarterStatement, periodicFiling: existing.periodicFiling ?? periodic)
    }

    func identifyingPeriodicFilings(_ listings: [SECListing], now: Date) -> Self {
        let byIssuer = Dictionary(grouping: listings, by: \.cik)
        return Self(entries: entries.map { entry in
            guard entry.periodicFiling == nil, let item = entry.filing, item.filedDay == entry.day,
                  let matches = byIssuer[entry.company.cik]?.filter({ $0.symbol == item.symbol }),
                  matches.count == 1, let listing = matches.first, let accession = item.eventId.split(separator: ":").last else { return entry }
            let filing = SECListingDetailReceipt.Filing(form: item.form, accession: String(accession), filedAt: entry.day, documentUrl: item.sourceUrl)
            guard let target = PeriodicFiling(listing: listing, filing: filing, now: now), target.matches(entry) else { return entry }
            var result = entry
            result.periodicFiling = target
            return result
        })
    }

    static func periodicEvidence(for entry: Entry, receipt: SECListingStatementReceipt?, now: Date, locale: Locale = .current) -> Entry {
        guard let target = entry.periodicFiling, target.matches(entry) else { return entry }
        var result = entry
        let verified = receipt.flatMap { value in
            (try? value.validate(listing: target.listing, filing: target.filing, now: now)) == nil ? nil : value
        }
        if result.figures == nil, let comparison = verified?.comparison {
            result.figures = .statement(comparison, source: target.source, locale: locale)
        }
        if result.figures == nil,
           let archived = IncludedListedFinancialHistory.exactComparison(for: target.listing, filing: target.filing, now: now),
           let figures = DigestReportedFigures.statement(archived, source: target.source, locale: locale) {
            result.figures = figures
            result.isIncludedReport = true
        }
        if result.managementNote == nil {
            result.managementNote = verified?.verifiedManagementNotes(now: now).first
        }
        return result
    }

    /// Add source-backed results only for the exact listings in this briefing. A figure
    /// from the retained release can replace bare metadata for the same SEC accession.
    func addingListedEarnings(_ archive: ListedEarningsArchiveReceipt, for listings: [SECListing], now: Date) -> Self {
        let firstDay = Self.day(Self.calendar.date(byAdding: .day, value: -29, to: now) ?? now)
        let reports = listings.map { listing in
            (ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik), archive.releases(for: listing, now: now))
        }
        return addingEarnings(reports, after: firstDay, now: now)
    }

    func addingEarnings(_ reports: [(ResearchCompany, [OwnerFilingWatch.Item])], after firstDay: String?, now: Date) -> Self {
        var updated = entries
        var indexes = Dictionary(entries.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for (company, items) in reports {
            for item in items {
                guard let entry = Self.includedRelease([item], company: company, periodFrom: nil,
                                                       now: now, dilutedEPSLabel: "GAAP diluted EPS"),
                      entry.day >= (firstDay ?? ""), let original = URL(string: item.sourceUrl) else { continue }
                if let index = indexes[entry.id] {
                    updated[index] = Self.enriching(updated[index], with: entry, original: original, now: now)
                } else {
                    indexes[entry.id] = updated.count
                    updated.append(entry)
                }
            }
        }
        return Self(entries: updated)
    }

    func addingTransaction(_ transaction: CorporateTransaction, issuers: Set<String>, locale: Locale = .current) -> Self {
        let parties = [transaction.buyer, transaction.target]
        guard let covered = parties.first(where: { issuers.contains($0.cik) }) else { return self }
        let exactIDs = Set(parties.map { "sec:\($0.cik):\($0.accession)" })
        let originals = Set(parties.flatMap { [$0.formUrl, $0.exhibitUrl] })
        let unique = entries.filter { entry in
            entry.id != transaction.id && !exactIDs.contains(entry.id) && (entry.source.map { !originals.contains($0) } ?? true)
        }
        let company = ResearchCompany(symbol: covered.symbol, name: covered.company, cik: covered.cik)
        let billions = transaction.transactionValue.formatted(.number.locale(locale))
        let detail = "The announcement gives an \(transaction.valueBasis) of \(billions) billion US dollars. It offers \(transaction.paymentSummary(locale: locale)). Closing requires \(transaction.approvalConditions)"
        let event = Entry(id: transaction.id, day: transaction.announcedOn, company: company, title: transaction.title,
                          detail: detail, priority: -1, filing: nil, source: covered.formUrl, transactionID: transaction.id)
        return .init(entries: unique + [event])
    }

    private static func filingTitle(_ form: String) -> (String, Int) {
        switch form {
        case "10-K", "20-F", "40-F", "10-K/A", "20-F/A", "40-F/A": return ("Annual report", 1)
        case "10-Q", "10-Q/A": return ("Quarterly report", 1)
        case "424B4": return ("Prospectus", 1)
        default: return ("Form \(form)", 3)
        }
    }

    private static func noticeTitle(_ notice: OwnerFilingWatch.Item.NoticeKind?) -> (String, Int)? {
        switch notice {
        case .earningsRelease?: return ("Financial results", 0)
        case .acquisitionOrDisposition?: return ("Acquisition or disposition", 1)
        case .materialAgreement?: return ("Material agreement", 1)
        case .financialStatementNotice?: return ("Financial statement notice", 1)
        case .directorOrOfficerNotice?: return ("Director or officer notice", 2)
        case nil: return nil
        }
    }

    func groups(on day: String) -> [Group] {
        let ordered = entries.filter { $0.day == day }.sorted {
            ($0.priority, $0.company.symbol, $0.id) < ($1.priority, $1.company.symbol, $1.id)
        }
        let groups = Dictionary(grouping: ordered, by: { $0.company.cik })
        var seen = Set<String>()
        return ordered.compactMap { event in
            guard seen.insert(event.company.cik).inserted, let entries = groups[event.company.cik] else { return nil }
            return Group(company: event.company, entries: entries)
        }
    }

    static func from(receipt: OwnerFilingWatch, directory: [ResearchCompany], watched: [ResearchCompany], now: Date,
                     locale: Locale = .current) throws -> Self {
        try receipt.validate(companies: directory, now: now)
        let issuers = Set(watched.map(\.cik))
        var items = receipt.items
        let retainedMonth = receipt.retainedMonthlyItem(now: now)
        if let month = retainedMonth, !items.contains(where: { $0.id == month.id }) {
            items.append(month)
        }
        let entries = items.compactMap { item -> Entry? in
            guard let company = directory.first(where: { $0.symbol == item.symbol }), issuers.contains(company.cik),
                  let day = publishedDay(item.publishedAt), let original = URL(string: item.sourceUrl) else { return nil }
            var source = original
            var detail: String?
            var title: String
            var rank: Int
            var figures: DigestReportedFigures?
            let currentEvent = item.verifiedCurrentEvent(now: now)
            let monthly = item.verifiedMonthlyRevenue(now: now) ?? (retainedMonth?.id == item.id ? retainedMonth?.verifiedMonthlyRevenue(now: now) : nil)
            if let month = monthly {
                title = "Monthly revenue"; source = month.filing; rank = 0
                figures = .monthly(month, locale: locale)
                detail = figures?.period
            } else if let revenue = item.verifiedRevenue(now: now) {
                title = "Quarterly earnings release"; source = revenue.exhibit; rank = 0
                figures = .release(revenue, eps: item.verifiedDilutedEPS(now: now), locale: locale)
                detail = figures?.period
            } else if let event = currentEvent {
                title = event.title; rank = event.shouldLead ? 1 : 2
                detail = event.detail(locale: locale)
            } else {
                let classification: (String, Int)
                if item.noticeKind == .earningsRelease { classification = ("Earnings release", 0) }
                else { classification = noticeTitle(item.noticeKind) ?? filingTitle(item.form) }
                title = classification.0; rank = classification.1
                if item.form.hasSuffix("/A") { detail = "Amended filing" }
            }
            return Entry(id: item.id, day: day, company: company, title: title, detail: detail,
                         priority: rank, filing: item, source: source, figures: figures,
                         earningsReceipt: figures?.isEarningsExhibit == true ? item : nil, currentEvent: currentEvent)
        }
        return Self(entries: entries)
    }

    /// A publisher can cover another registered share class of a company on the watchlist.
    static func publisherListings(watched: [ResearchCompany], directory: [ResearchCompany]) -> [String: ResearchCompany] {
        let directory = IssuerHeadlineReceipt.publisherDirectory(directory)
        let selected = watched.filter { choice in directory.contains { $0.symbol == choice.symbol && $0.cik == choice.cik } }
        var listings: [String: ResearchCompany] = [:]
        for publisher in directory where IssuerHeadlineReceipt.supportedSymbols.contains(publisher.symbol) {
            let matches = selected.filter { $0.cik == publisher.cik }
            listings[publisher.symbol] = matches.first { $0.symbol == publisher.symbol } ?? matches.first
        }
        return listings
    }

    /// The owner client validates publisher, URL and timestamp. Only locally selected issuers appear here.
    func addingHeadlines(_ newsroom: IssuerHeadlineReceipt?, watched: [ResearchCompany], directory: [ResearchCompany]) -> Self {
        let listings = Self.publisherListings(watched: watched, directory: directory)
        var seen = Set(entries.map(\.id))
        let stories = (newsroom?.items ?? []).compactMap { item -> Entry? in
            let id = "news:\(item.url.absoluteString)"
            guard let company = listings[item.symbol], let day = Self.publishedDay(item.timestamp),
                  !CorporateTransaction.isIncludedAnnouncement(item.url),
                  seen.insert(id).inserted else { return nil }
            return Entry(id: id, day: day, company: company, title: item.title,
                         detail: "\(item.publisher) · \(item.timestampKind == .updated ? "Updated" : "Published")",
                         priority: 4, filing: nil, source: item.url)
        }
        return .init(entries: entries + stories)
    }

    func addingIncludedNews(for companies: [ResearchCompany], now: Date) -> Self {
        var seen = Set(entries.map(\.id))
        var sources = Set(entries.compactMap(\.source))
        let earningsDays = Set(entries.filter { $0.figures?.isEarningsExhibit == true }.map {
            "\($0.company.cik):\($0.day)"
        })
        let stories = companies.flatMap { company in
            IncludedIssuerNews.recent(for: company, now: now).compactMap { story -> Entry? in
                guard story.transactionID == nil, let source = story.original,
                      let publication = story.publication, let day = Self.publishedDay(publication),
                      day <= Self.day(now),
                      story.topic != .earnings || !earningsDays.contains("\(company.cik):\(day)"),
                      !seen.contains(story.id), sources.insert(source).inserted else { return nil }
                seen.insert(story.id)
                return .init(id: story.id, day: day, company: company, title: story.headline,
                             detail: "\(story.publisher) · \(story.body)", priority: 4, filing: nil, source: source)
            }
        }
        return .init(entries: entries + stories)
    }

    static func sample(briefs: [ResearchBrief], watched: [ResearchCompany]) -> Self {
        var seen = Set<String>()
        let entries = briefs.compactMap { brief -> Entry? in
            guard brief.isDemo, let company = watched.first(where: { $0.symbol == brief.symbol }),
                  let day = publishedDay(brief.publishedAt), seen.insert(brief.id).inserted else { return nil }
            return Entry(id: brief.id, day: day, company: company, title: brief.title, detail: brief.summary,
                         priority: brief.kind == "filing" ? 2 : 1, filing: nil, source: nil)
        }
        return Self(entries: entries)
    }
}

// MARK: - Spoken briefing script

/// A short spoken briefing for one digest day and scope, built only from the entries the digest shows
/// (and their verified figures). Deterministic: the same entries always produce the same script.
/// Fictional sample content is labelled in speech and transcript; nothing unknown is said.
struct DigestBriefingScript: Equatable {
    /// Up to two positive quarterly revenue-growth names from the stock screen that the user doesn't
    /// already follow, mentioned at the end of the briefing.
    struct StockIdea: Equatable {
        let listing: SECListing
        let periodEnd: String
        let growth: Decimal
        let checkedDay: String
        let source: URL

        static func from(screen: ReportedStockScreenReceipt, excluding symbols: Set<String>, issuers: Set<String>) -> [Self] {
            guard screen.metric == .revenueGrowth, screen.period == .quarterly,
                  let checkedDay = InvestorDigest.publishedDay(screen.asOf) else { return [] }
            let excludedSymbols = Set(symbols.map { $0.replacingOccurrences(of: ".", with: "-").uppercased() })
            let ideas = screen.results.lazy.compactMap { row -> Self? in
                guard !issuers.contains(row.listing.cik), !excludedSymbols.contains(row.listing.symbol.replacingOccurrences(of: ".", with: "-")),
                      let rate = row.signedRate, rate > 0, let filing = row.filing else { return nil }
                return Self(listing: row.listing, periodEnd: row.periodEnd, growth: rate, checkedDay: checkedDay, source: filing)
            }
            return Array(ideas.prefix(2))
        }
    }

    struct MarketMove: Equatable {
        let name: String
        let ticker: String
        let issuer: String
        let day: String
        let change: Decimal
        let feed: String
        let traded: String

        init?(company: ResearchCompany, quote: MarketSnapshot) {
            guard quote.availability == .available, quote.ticker == company.symbol,
                  quote.price != nil, let change = quote.changePercent?.value, let asOf = quote.asOf,
                  let day = WatchlistMarketRanking.marketDay(asOf), let traded = quote.asOfText, let source = quote.feed else { return nil }
            self.name = company.displayName
            self.ticker = company.symbol
            self.issuer = company.cik
            self.day = day
            self.change = change
            self.feed = source
            self.traded = traded
        }
    }

    /// One upcoming first-party reporting event for an issuer in the briefing's scope. Only a checked issuer
    /// calendar source counts; the spoken and written text carry the local date only, never a time.
    struct UpcomingReport: Equatable {
        struct Block: Equatable {
            let reports: [UpcomingReport]
            /// In-scope calendar tickers whose source wasn't checked for this briefing (stale, unavailable or missing).
            let incomplete: [String]
        }

        static let limit = 3
        static let windowDays = 30

        let id: String
        let name: String
        let symbol: String
        let kind: IssuerCalendarReceipt.Event.Kind
        /// Local calendar day, YYYY-MM-DD.
        let day: String
        let fiscalPeriod: String?
        let periodEnd: String?
        let source: URL
        var eventName: String? = nil

        /// Calendar tickers the scope's issuers have, by exact issuer CIK. Two classes of one issuer count once.
        static func symbols(for scope: [ResearchCompany], listed: [SECListing] = []) -> [String] {
            let issuers = Set(scope.map(\.cik))
            let directory = IssuerCalendarReceipt.issuersBySymbol.filter { issuers.contains($0.value) }.keys
            return Set(directory).union(listed.filter(IssuerCalendarReceipt.supports).map(\.symbol)).sorted()
        }

        /// The next events within thirty days of the briefing day, from checked sources only. The receipt must
        /// already have passed `validate`.
        static func block(_ receipt: IssuerCalendarReceipt?, scope: [ResearchCompany], listed: [SECListing] = [],
                          briefingDay: String, now: Date,
                          timeZone: TimeZone = .current) -> Block {
            let wanted = symbols(for: scope, listed: listed)
            guard let receipt else { return Block(reports: [], incomplete: wanted) }
            let checked = Set(receipt.sources.filter { $0.status == .checked }.map(\.symbol))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let formatter = DateFormatter()
            formatter.calendar = calendar; formatter.timeZone = timeZone
            formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
            guard let first = formatter.date(from: briefingDay),
                  let end = calendar.date(byAdding: .day, value: windowDays, to: first) else { return Block(reports: [], incomplete: wanted) }
            var seen = Set<String>()
            let reports = receipt.events.compactMap { event -> (Date, UpcomingReport)? in
                let company: ResearchCompany? = if let cik = IssuerCalendarReceipt.issuersBySymbol[event.symbol] {
                    scope.first { $0.cik == cik && $0.symbol == event.symbol } ?? scope.first { $0.cik == cik }
                } else {
                    IssuerCalendarReceipt.listedIssuers.first { $0.symbol == event.symbol }.map {
                        ResearchCompany(symbol: $0.symbol, name: $0.name, cik: $0.cik)
                    }
                }
                guard wanted.contains(event.symbol), checked.contains(event.symbol), let company,
                      let start = OwnerFilingCheckValidator.timestamp(event.startsAt), start >= now, start >= first, start < end,
                      seen.insert(company.cik + "|" + event.id).inserted else { return nil }
                let name = company.displayName
                return (start, UpcomingReport(id: event.id, name: name, symbol: event.symbol, kind: event.kind, day: formatter.string(from: start),
                                              fiscalPeriod: event.fiscalPeriod, periodEnd: event.periodEnd, source: event.sourceUrl,
                                              eventName: event.name))
            }.sorted { ($0.0, $0.1.id) < ($1.0, $1.1.id) }.prefix(limit).map(\.1)
            return Block(reports: reports, incomplete: wanted.filter { !checked.contains($0) })
        }

        /// The same words for the transcript and the voice.
        func sentence(locale: Locale) -> String {
            let when = DigestReportedFigures.day(day, locale: locale)
            switch kind {
            case .earningsCall:
                return "Upcoming: \(name) earnings call on \(when)\(fiscalPeriod.map { ", \($0.replacingOccurrences(of: " · ", with: ", "))" } ?? "")."
            case .monthlySales:
                return "Upcoming: \(name) monthly revenue report on \(when)\(periodEnd.map { ", for the month ended \(DigestReportedFigures.day($0, locale: locale))" } ?? "")."
            case .investorEvent:
                return "Upcoming: \(name) investor event on \(when)\(eventName.map { ", \($0)" } ?? "")."
            }
        }
    }

    struct Segment: Equatable, Identifiable {
        let id: String
        /// What the transcript shows.
        let text: String
        /// What the speech synthesizer says (figures written out for listening).
        let speech: String
        let source: URL?
        var quarterStatementSource: URL? = nil
        var hasEarningsFigures = false
    }

    static let itemLimit = 8

    let day: String
    let isSample: Bool
    let segments: [Segment]
    /// Updates beyond `itemLimit` that the briefing points to rather than reads.
    let omitted: Int

    var transcript: String { segments.map(\.text).joined(separator: "\n\n") }
    func containsEarningsFigures(for events: Set<String>) -> Bool {
        segments.contains { $0.hasEarningsFigures && events.contains($0.id) }
    }
    var itemCount: Int { segments.count - 2 }
    /// Rough listening time at about 150 spoken words a minute.
    var estimatedMinutes: Int { max(1, Int((Double(segments.map { $0.speech.split(separator: " ").count }.reduce(0, +)) / 150).rounded(.up))) }

    /// Reports and market moves match the selected day. Current discovery and scheduling are live additions.
    static func make(groups: [InvestorDigest.Group], day: String, scope: String, isSample: Bool,
                     market: [MarketMove] = [], ideas: [StockIdea] = [], upcoming: UpcomingReport.Block? = nil,
                     locale: Locale = .current, now: Date = .now) -> Self? {
        let isCurrentBriefing = !isSample && day == InvestorDigest.day(now)
        let upcoming = isCurrentBriefing ? upcoming : nil
        let entries = groups.flatMap(\.entries).filter { $0.day == day }.sorted {
            ($0.priority, $0.company.symbol, $0.id) < ($1.priority, $1.company.symbol, $1.id)
        }
        let moves = isSample ? [] : Array(market.filter { $0.day == day }.prefix(4))
        let candidates = isCurrentBriefing ? Array(ideas.filter { $0.checkedDay <= day }.prefix(2)) : []
        guard !entries.isEmpty || !moves.isEmpty || !candidates.isEmpty || upcoming != nil else { return nil }
        let spokenDay = DigestReportedFigures.day(day, locale: locale)
        let fiction = isSample ? "Fictional sample. " : ""
        let marketCount = moves.isEmpty ? 0 : 1
        let eventCount = min(entries.count, itemLimit - marketCount - candidates.count)
        let count = eventCount + marketCount
        let section = candidates.isEmpty ? "" : " Followed by \(candidates.count) \(candidates.count == 1 ? "stock screen idea" : "stock screen ideas")."
        let updates = count == 0 ? "No updates for this date." : "\(count) \(count == 1 ? "update" : "updates"), most material first."
        let introText = "\(fiction)Kea briefing for \(spokenDay), \(scope). \(updates)\(section)"
        var segments = [Segment(id: "intro", text: introText, speech: introText, source: nil)]
        for entry in entries.prefix(eventCount) {
            var text = "\(fiction)\(entry.company.displayName) (\(entry.company.symbol)): \(entry.title)."
            var speech = "\(fiction)\(entry.company.displayName): \(entry.title)."
            if entry.earningsWithheld && !isSample {
                text += " " + InvestorDigest.earningsDisagreement
                speech += " " + InvestorDigest.earningsDisagreement
            } else if let figures = entry.figures, !isSample {
                text += " " + figures.period + "."
                speech += " " + spokenPeriod(figures.period) + "."
                for line in figures.lines {
                    text += " \(line.label) \(line.current)"
                    speech += " \(line.label) \(spoken(line.current))"
                    if let prior = line.prior {
                        let change = line.change.map { ", \($0)" } ?? ""
                        text += ", compared with \(prior) a year earlier\(change)"
                        speech += ", compared with \(spoken(prior)) a year earlier\(line.change.map { ", " + spoken($0) } ?? "")"
                    }
                    text += "."
                    speech += "."
                }
            } else if let event = entry.currentEvent, !isSample {
                let detail = event.detail(locale: locale)
                text += " \(detail)"
                speech += " \(spoken(detail))"
            } else if let detail = entry.detail, entry.figures == nil, entry.priority >= 4 || entry.transactionID != nil || isSample {
                // Headlines name their publisher; sample briefs keep their fictional summary.
                text += " \(detail)"
                speech += " \(detail)"
            }
            if !isSample, let note = entry.managementNote {
                text += " Management’s explanation \(note.quote)"
                speech += " Management said, \(note.quote)"
            }
            let statement = isSample ? nil : entry.quarterStatement
            if let statement {
                let date = DigestReportedFigures.day(statement.filing.filedAt, locale: locale)
                text += " The Form 10-Q for this quarter was filed \(date)."
                speech += " The quarterly report was filed \(date)."
            }
            segments.append(Segment(id: entry.id, text: text, speech: speech, source: isSample ? nil : entry.source,
                                    quarterStatementSource: statement?.source,
                                    hasEarningsFigures: !isSample && entry.figures?.isEarningsExhibit == true))
        }
        if !moves.isEmpty {
            let heading = "Largest price moves since previous close."
            var text = heading
            var speech = heading
            for move in moves {
                let direction = move.change > 0 ? "up" : move.change < 0 ? "down" : "unchanged"
                let magnitude = abs(move.change).formatted(.number.precision(.fractionLength(0...2)).locale(locale))
                let when = ResearchDate.displayWithTimeZone(move.traded, locale: locale)
                text += " \(move.ticker) \(direction)\(move.change == 0 ? "" : " \(magnitude)%"). \(move.feed), last trade \(when)."
                speech += " \(move.name) \(direction)\(move.change == 0 ? "" : " \(magnitude) percent"). Source \(move.feed)."
            }
            segments.append(Segment(id: "market-moves", text: text, speech: speech, source: nil))
        }
        if let upcoming {
            if upcoming.reports.isEmpty {
                let none = "Upcoming reports: no verified upcoming dates in the next \(UpcomingReport.windowDays) days."
                segments.append(Segment(id: "upcoming", text: none, speech: none, source: nil))
            }
            for report in upcoming.reports {
                let sentence = report.sentence(locale: locale)
                segments.append(Segment(id: "upcoming:\(report.id)", text: sentence, speech: sentence, source: report.source))
            }
            if !upcoming.incomplete.isEmpty {
                let note = "The issuer calendar for \(upcoming.incomplete.joined(separator: ", ")) couldn’t be confirmed for this briefing."
                segments.append(Segment(id: "upcoming-status", text: note, speech: note, source: nil))
            }
        }
        for idea in candidates {
            let checkedDay = DigestReportedFigures.day(idea.checkedDay, locale: locale)
            let end = DigestReportedFigures.day(idea.periodEnd, locale: locale)
            let digits = idea.growth.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
            let text = "Stock screen idea · \(idea.listing.symbol). Revenue grew \(digits)% year over year in the quarter ended \(end). Screen checked \(checkedDay)."
            let speech = "Stock screen idea. \(idea.listing.name). Revenue grew \(digits) percent year over year in the quarter ended \(end). Screen checked \(checkedDay)."
            segments.append(Segment(id: "screen:\(idea.listing.id)", text: text, speech: speech, source: idea.source))
        }
        let omitted = entries.count - eventCount
        var closing = omitted > 0 ? "\(omitted) more \(omitted == 1 ? "update is" : "updates are") in the written digest. " : ""
        closing += isSample ? "End of the fictional sample briefing."
            : entries.isEmpty && candidates.isEmpty ? "Source details are in the transcript. End of briefing."
            : "Original sources are linked in the transcript. End of briefing."
        segments.append(Segment(id: "closing", text: closing, speech: closing, source: nil))
        return Self(day: day, isSample: isSample, segments: segments, omitted: omitted)
    }

    /// "USD 57.01B" → "57.01 billion US dollars"; "+62.5%" → "up 62.5 percent"; "+0.52 per share" → "up 0.52 per share".
    static func spoken(_ text: String) -> String {
        var result = text
        let currencies = ["USD": "US dollars", "TWD": "New Taiwan dollars"]
        let scales = ["T": "trillion", "B": "billion", "M": "million", "": ""]
        if let match = result.range(of: #"\b(USD|TWD) (-?[0-9][0-9,]*(?:\.[0-9]+)?)([TBM]?)\b"#, options: .regularExpression) {
            let parts = result[match].split(separator: " ")
            let code = String(parts[0]), body = String(parts[1])
            let suffix = body.last.map { "TBM".contains($0) ? String($0) : "" } ?? ""
            let number = suffix.isEmpty ? body : String(body.dropLast())
            let scale = scales[suffix] ?? ""
            result.replaceSubrange(match, with: [number, scale, currencies[code] ?? code].filter { !$0.isEmpty }.joined(separator: " "))
        }
        // An amount without a proven currency: "57.01B reported" is read "57.01 billion, as reported".
        if let match = result.range(of: #"\b(-?[0-9][0-9,]*(?:\.[0-9]+)?)([TBM]) reported\b"#, options: .regularExpression) {
            let body = result[match].replacingOccurrences(of: " reported", with: "")
            let suffix = String(body.last!)
            result.replaceSubrange(match, with: "\(body.dropLast()) \(scales[suffix] ?? ""), as reported")
        }
        if let match = result.range(of: #"^[+-][0-9][0-9.,]*"#, options: .regularExpression) {
            let value = String(result[match])
            result.replaceSubrange(match, with: (value.hasPrefix("-") ? "down " : "up ") + value.dropFirst())
        }
        return result.replacingOccurrences(of: "%", with: " percent").replacingOccurrences(of: " ·", with: ",")
    }

    private static func spokenPeriod(_ period: String) -> String {
        period.replacingOccurrences(of: " · compared with ", with: ", compared with the period ended ")
    }
}

// MARK: - On-demand filing lookup

/// On-demand filing metadata is separate from the automatic monitor and its baseline.
struct PortfolioFilingLookup {
    struct Outcome {
        let company: ResearchCompany
        let entries: [InvestorDigest.Entry]
        let retrieved: String?
        let acquisition: String?
        let more: Bool
        var failed: Bool
    }
    var issuers: [String: Outcome] = [:]

    /// Held tickers (one per issuer) in batches of 5 for the filing-check route.
    static func batches(_ held: [ResearchCompany]) -> [[String]] {
        var seen = Set<String>()
        let symbols = held.sorted { $0.symbol < $1.symbol }.filter { seen.insert($0.cik).inserted }.map(\.symbol)
        return stride(from: 0, to: symbols.count, by: 5).map { Array(symbols[$0..<min($0 + 5, symbols.count)]) }
    }

    /// Validates a filing-check receipt for the requested tickers and stores each issuer's filings.
    mutating func accept(_ receipt: OwnerFilingCheckReceipt, requested: [String], directory: [ResearchCompany],
                         held: [ResearchCompany], now: Date) throws {
        let eligible = Set(held)
        guard requested.allSatisfy({ symbol in directory.contains { $0.symbol == symbol && eligible.contains($0) } }) else {
            throw OwnerFilingCheckError.invalidSelection
        }
        try OwnerFilingCheckValidator.validate(receipt, symbols: requested, companies: directory, now: now)
        for issuer in receipt.results {
            guard let company = held.first(where: { $0.cik == issuer.companyCik && issuer.symbols.contains($0.symbol) }) else { continue }
            if issuer.status == "failed" { recordFailure(company); continue }
            let entries = issuer.items.compactMap { item -> InvestorDigest.Entry? in
                guard let day = InvestorDigest.publishedDay(item.publishedAt), let url = URL(string: item.primaryUrl) else { return nil }
                return .init(id: item.filingId, day: day, company: company, title: "Form \(item.form)",
                             detail: "SEC filing · on-demand check", priority: 3, filing: nil, source: url)
            }
            issuers[company.cik] = .init(company: company, entries: entries, retrieved: issuer.metadataRetrievedAt,
                                         acquisition: issuer.acquisition, more: issuer.hasMore == true, failed: false)
        }
    }

    mutating func recordFailure(_ company: ResearchCompany) {
        if issuers[company.cik] != nil { issuers[company.cik]?.failed = true }
        else { issuers[company.cik] = .init(company: company, entries: [], retrieved: nil, acquisition: nil, more: false, failed: true) }
    }

    /// The digest plus looked-up filings it doesn't already contain.
    func combined(with digest: InvestorDigest, held: [ResearchCompany]) -> InvestorDigest {
        var seen = Set(digest.entries.map(\.id))
        let additions = Set(held.map(\.cik)).sorted().compactMap { issuers[$0] }.flatMap(\.entries)
            .filter { seen.insert($0.id).inserted }
        return .init(entries: digest.entries + additions)
    }
}

#if os(iOS)
import SwiftUI

extension DigestReportedFigures.Line.Movement {
    var relativePercent: Decimal? {
        switch self {
        case .percent(let change): change
        case .perShare(let change, let prior): ChangeMagnitude.relativePercent(change: change, baseline: prior)
        }
    }

    var tint: Color {
        switch self {
        case .percent(let change): ChangeTint.forPercent(change)
        case .perShare(let change, let prior):
            ChangeTint.forAmount(change, relativePercent: ChangeMagnitude.relativePercent(change: change, baseline: prior))
        }
    }
}

extension DigestReportedFigures.Line {
    func styledChange(locale: Locale) -> Text? {
        if let amountMove {
            let rate = movement?.relativePercent
            return ChangeTint.paired(amount: amountMove.text, percent: rate.map { DigestReportedFigures.percentText($0, locale: locale) },
                                     amountChange: amountMove.value, percentChange: rate)
                + Text(" year over year").foregroundStyle(Palette.muted)
        }
        return change.map { Text($0).foregroundStyle(movement?.tint ?? Palette.muted) }
    }
}

/// Management's own explanation quoted from a filing.
struct FilingManagementExcerpt: View {
    let note: SECListingStatementReceipt.ManagementContext.Note

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Management’s explanation").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            Text(note.quote).font(.kea(.subheadline)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("filing.management.excerpt")
    }
}
import AVFoundation
import MediaPlayer

// MARK: - Spoken briefing playback

/// The app's one spoken-briefing session: a single on-device synthesizer using the shared audio
/// session (.playback / .spokenAudio). Speech starts only from Play, never restarts on its own, and an
/// interruption (a call, Siri) leaves it paused for the reader to resume.
@MainActor final class DigestSpeechSession: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = DigestSpeechSession()
    enum State: Equatable { case idle, speaking, paused, finished }

    @Published private(set) var state = State.idle
    /// The digest scope and day this speech belongs to.
    @Published private(set) var key: String?
    @Published private(set) var script: DigestBriefingScript?
    @Published private(set) var currentSegment: String?
    @Published private(set) var problem: String?

    private let synthesizer = AVSpeechSynthesizer()
    private var segments: [ObjectIdentifier: String] = [:]
    private var last: ObjectIdentifier?
    private var interruption: NSObjectProtocol?
    private var routeChange: NSObjectProtocol?
    private var playbackID: UUID?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []

    override private init() {
        super.init()
        synthesizer.delegate = self
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) == .began
            Task { @MainActor in DigestSpeechSession.shared.interrupted(began: began) }
        }
        routeChange = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            if reason == .oldDeviceUnavailable {
                Task { @MainActor in DigestSpeechSession.shared.interrupted(began: true) }
            }
        }
    }

    func isCurrent(_ key: String) -> Bool { self.key == key && state != .idle }

    var playbackTitle: String { script?.isSample == true ? "Sample briefing" : "Kea briefing" }

    var chapterIndex: Int? {
        guard let currentSegment else { return nil }
        return script?.segments.firstIndex { $0.id == currentSegment }
    }

    var canGoBack: Bool { chapterIndex.map { $0 > 0 } ?? false }
    var canGoForward: Bool {
        guard let chapterIndex, let script else { return false }
        return chapterIndex + 1 < script.segments.count
    }

    var playbackAction: String {
        switch state {
        case .speaking: "Pause briefing"
        case .paused: "Resume briefing"
        case .finished, .idle: "Play briefing"
        }
    }

    func togglePlayback() {
        switch state {
        case .speaking: pause()
        case .paused: resume()
        case .finished, .idle:
            if let script, let key { play(script, key: key) }
        }
    }

    /// Explicit Play only. Replaces anything already speaking.
    func play(_ script: DigestBriefingScript, key: String) {
        stop()
        guard !script.segments.isEmpty, activate() else { return }
        self.script = script
        self.key = key
        problem = nil
        state = .speaking
        currentSegment = script.segments[0].id
        installRemoteControls()
        updateNowPlaying()
        enqueue(script, from: 0)
    }

    func playChapter(_ id: String) {
        guard let index = script?.segments.firstIndex(where: { $0.id == id }) else { return }
        selectChapter(index, play: true)
    }

    func previousChapter() {
        guard canGoBack, let chapterIndex else { return }
        selectChapter(chapterIndex - 1, play: state == .speaking)
    }

    func nextChapter() {
        guard canGoForward, let chapterIndex else { return }
        selectChapter(chapterIndex + 1, play: state == .speaking)
    }

    private func selectChapter(_ index: Int, play: Bool) {
        guard let script, script.segments.indices.contains(index), !play || state == .speaking || activate() else { return }
        cancelUtterances()
        currentSegment = script.segments[index].id
        state = play ? .speaking : .paused
        problem = nil
        if play {
            if playbackID == nil { installRemoteControls() }
            enqueue(script, from: index)
        }
        updateNowPlaying()
    }

    private func enqueue(_ script: DigestBriefingScript, from index: Int) {
        let voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        for segment in script.segments.dropFirst(index) {
            let utterance = AVSpeechUtterance(string: segment.speech)
            utterance.voice = voice
            utterance.postUtteranceDelay = 0.3
            segments[ObjectIdentifier(utterance)] = segment.id
            last = ObjectIdentifier(utterance)
            synthesizer.speak(utterance)
        }
    }

    func pause() {
        guard state == .speaking, synthesizer.pauseSpeaking(at: .word) else { return }
        state = .paused
        updateNowPlaying()
    }

    func resume() {
        guard state == .paused, let script, let chapterIndex, activate() else { return }
        if !synthesizer.isPaused || !synthesizer.continueSpeaking() {
            cancelUtterances()
            enqueue(script, from: chapterIndex)
        }
        state = .speaking
        problem = nil
        if playbackID == nil { installRemoteControls() }
        updateNowPlaying()
    }

    func stop() {
        let hadSession = playbackID != nil
        cancelUtterances()
        currentSegment = nil
        script = nil
        key = nil
        state = .idle
        clearRemoteControls()
        if hadSession { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func cancelUtterances() {
        let queued = !segments.isEmpty
        segments.removeAll()
        last = nil
        if queued || synthesizer.isSpeaking || synthesizer.isPaused { synthesizer.stopSpeaking(at: .immediate) }
    }

    private func activate() -> Bool {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            return true
        } catch {
            problem = "Audio playback isn’t available right now."
            return false
        }
    }

    private func interrupted(began: Bool) {
        // Paused on interruption; resuming is always the reader's choice.
        if began, state == .speaking {
            synthesizer.pauseSpeaking(at: .immediate)
            state = .paused
            updateNowPlaying()
        }
    }

    private func installRemoteControls() {
        let identity = UUID()
        playbackID = identity
        let commands = MPRemoteCommandCenter.shared()
        register(commands.playCommand, session: identity) { $0.resume() }
        register(commands.pauseCommand, session: identity) { $0.pause() }
        register(commands.stopCommand, session: identity) { $0.stop() }
        register(commands.previousTrackCommand, session: identity) { $0.previousChapter() }
        register(commands.nextTrackCommand, session: identity) { $0.nextChapter() }
        register(commands.togglePlayPauseCommand, session: identity) { session in
            if session.state == .speaking { session.pause() } else { session.resume() }
        }
    }

    private func register(_ command: MPRemoteCommand, session: UUID, action: @escaping @MainActor (DigestSpeechSession) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playbackID == session else { return }
                action(self)
            }
            return .success
        }
        remoteTargets.append((command, target))
    }

    private func updateNowPlaying() {
        guard playbackID != nil else { return }
        let commands = MPRemoteCommandCenter.shared()
        commands.previousTrackCommand.isEnabled = canGoBack
        commands.nextTrackCommand.isEnabled = canGoForward
        // System controls carry a generic title, separate from in-app holdings and script text.
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: "Kea briefing",
            MPMediaItemPropertyArtist: "Kea",
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: state == .speaking ? 1.0 : 0.0,
        ]
        if #available(iOS 18.0, *) { info[MPNowPlayingInfoPropertyExcludeFromSuggestions] = true }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func clearRemoteControls() {
        guard playbackID != nil else { return }
        playbackID = nil
        for (command, target) in remoteTargets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        remoteTargets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor [utterance] in
            guard let segment = self.segments[ObjectIdentifier(utterance)] else { return }
            self.currentSegment = segment
            self.updateNowPlaying()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [utterance] in
            let id = ObjectIdentifier(utterance)
            guard self.segments.removeValue(forKey: id) != nil else { return }
            guard id == self.last else { return }
            self.state = .finished
            self.last = nil
            self.clearRemoteControls()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// The briefing text by segment, highlighting the one being spoken; tap to play from a segment.
private struct BriefingTranscript: View {
    let script: DigestBriefingScript
    let currentSegment: String?
    var playFrom: ((String) -> Void)? = nil

    var body: some View {
        ForEach(script.segments) { segment in
            VStack(alignment: .leading, spacing: 4) {
                Text(segment.text).font(.kea(.footnote, weight: currentSegment == segment.id ? .semibold : .regular))
                    .foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                if let playFrom {
                    Button { playFrom(segment.id) } label: {
                        Label("Play from here", systemImage: "play.circle")
                            .font(.kea(.footnote, weight: .medium))
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.focus)
                    .accessibilityIdentifier("briefing.playChapter." + segment.id)
                }
                if let url = segment.source {
                    if segment.id.hasPrefix("sec:") || segment.id.hasPrefix("screen:") {
                        let title = segment.quarterStatementSource == nil ? "Original SEC filing" : "Original SEC earnings exhibit"
                        CompactSECFilingLink(title: title, url: url)
                    } else if segment.id.hasPrefix("upcoming:") {
                        SafariLinkButton(title: "Original issuer schedule", url: url, prominent: false)
                    } else {
                        Link("Read issuer update", destination: url).font(.kea(.footnote))
                    }
                }
                if let url = segment.quarterStatementSource {
                    CompactSECFilingLink(title: "Original Form 10-Q for this quarter", url: url)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(segment.id)
        }
    }
}

/// Compact now-playing bar for the briefing.
struct BriefingMiniPlayer: View {
    @ObservedObject var speech: DigestSpeechSession
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                Label(speech.playbackTitle, systemImage: "waveform")
                    .font(.kea(.subheadline, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("briefing.mini.open")

            Button(action: speech.togglePlayback) {
                Image(systemName: speech.state == .speaking ? "pause.fill" : "play.fill")
                    .font(.kea(.headline))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(speech.playbackAction)
            .accessibilityIdentifier("briefing.mini.playback")
        }
        .padding(.horizontal, 16)
        .foregroundStyle(Palette.ink)
        .buttonStyle(.plain)
    }
}

/// Shows the mini player as a bottom inset before iOS 26.1; on 26.1 and later it leaves the
/// content unchanged.
struct BriefingBarBackport<Bar: View>: ViewModifier {
    let shown: Bool
    let bar: Bar

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if shown {
                    bar.padding(.vertical, 4)
                        .background(Palette.raised)
                        .overlay(alignment: .top) { Hairline() }
                }
            }
        }
    }
}

/// Full-screen briefing with transcript and playback controls.
struct PlayingBriefingView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var speech: DigestSpeechSession

    var body: some View {
        NavigationStack {
            ScrollView {
                if let script = speech.script {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(ResearchDate.display(script.day))
                                .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                            Text("~\(script.estimatedMinutes) min")
                                .font(.display(.largeTitle, weight: .light)).foregroundStyle(Palette.ink)
                                .accessibilityLabel("About \(script.estimatedMinutes) minutes")
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 16) { playbackControls }
                                VStack(alignment: .leading, spacing: 8) { playbackControls }
                            }
                            chapterControls(total: script.segments.count)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .keaFluidField()

                        if let problem = speech.problem {
                            Text(problem).font(.kea(.footnote)).foregroundStyle(Palette.caution)
                        }
                        SectionHeader(title: "Transcript")
                        BriefingTranscript(script: script, currentSegment: speech.currentSegment, playFrom: speech.playChapter)
                    }
                    .padding(20).readableWidth()
                }
            }
            .canvasBackground()
            .navigationTitle(speech.playbackTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .onChange(of: speech.key) { _, key in if key == nil { dismiss() } }
        }
    }

    @ViewBuilder private var playbackControls: some View {
        Button(speech.playbackAction, action: speech.togglePlayback).buttonStyle(PrimaryButtonStyle())
        Button("Stop briefing", role: .destructive) {
            speech.stop()
            dismiss()
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private func chapterControls(total: Int) -> some View {
        HStack(spacing: 8) {
            Button(action: speech.previousChapter) {
                Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
            }
            .disabled(!speech.canGoBack)
            .accessibilityLabel("Previous chapter")
            .accessibilityIdentifier("briefing.previousChapter")
            if let index = speech.chapterIndex {
                Text("Chapter \(index + 1) of \(total)")
                    .font(.mono(.footnote, weight: .medium))
                    .accessibilityIdentifier("briefing.chapterNumber")
            }
            Button(action: speech.nextChapter) {
                Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
            }
            .disabled(!speech.canGoForward)
            .accessibilityLabel("Next chapter")
            .accessibilityIdentifier("briefing.nextChapter")
        }
        .buttonStyle(.bordered)
        .tint(KeaField.onField)
    }
}

// MARK: - Digest screen

/// The digest screen for Updates or a portfolio scope.
struct InvestorDigestView: View {
    private let openingPortfolio: PortfolioDigestScope?
    var openHolding: ((String) -> Void)?
    let origin: AppTab
    @State private var openingFilingDate: Date?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var linkedFilingStore: LinkedHoldingsFilingStore
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()
    @AppStorage(IncludedListingWatchlist.storageKey) private var includedListings = Data()
    @State private var focusedIssuer: String?
    @State private var selectedDates: [String?: Date] = [:]
    @State private var load: (session: UUID, watch: OwnerFilingWatch?)?
    @State private var issuerRequestID = UUID()
    @State private var headlineRequestID = UUID()
    @State private var failed = false
    @State private var headlines: (session: UUID, receipt: IssuerHeadlineReceipt)?
    @State private var headlinesFailed = false
    @State private var brokerageRefreshFailed = false
    @State private var refreshingBrokerage = false
    @State private var workspace: OwnerWorkspaceStart?
    @ObservedObject private var speech = DigestSpeechSession.shared
    @State private var marketRead: (scope: MarketReadScope, moves: [DigestBriefingScript.MarketMove])?
    @State private var includeScreenIdeas = false
    @State private var screenRead: (scope: LiveDayScope, screen: ReportedStockScreenReceipt?)?
    @State private var showBriefingOptions = false
    @State private var showSourceCoverage = false
    @State private var archive: (scope: ArchiveScope, timeline: InvestorDigest)?
    /// Opt-in upcoming reports from first-party issuer calendars. The preference holds no holdings or accounts.
    @AppStorage("kea.digest.upcomingReports.v1") private var includeUpcoming = false
    private struct CalendarScope: Equatable {
        let session: UUID
        let companies: [ResearchCompany]
        let listings: [SECListing]
        let day: String
        let selectionID: String?
        var isEmpty: Bool { companies.isEmpty && listings.isEmpty }
    }

    private struct ArchiveScope: Equatable {
        let companies: [ResearchCompany]
        let listings: [SECListing]
        let day: String

        nonisolated func read(now: Date) -> InvestorDigest {
            InvestorDigest.includedTimeline(companies: companies, listings: listings, now: now)
        }
    }
    @State private var calendarRead: (scope: CalendarScope, receipt: IssuerCalendarReceipt?)?

    private struct CheckScope: Hashable { let session: UUID; let symbols: [String] }
    @State private var lookup: (scope: CheckScope, result: PortfolioFilingLookup)?
    @State private var requested: CheckScope?
    private struct ListedScope: Equatable {
        let session: UUID
        let listings: [HeldSECListing]
        let expectedIssuers: [String: String]

        var holdings: PortfolioChangesScope {
            .init(companies: [], listings: listings, expectedIssuers: expectedIssuers)
        }
    }
    private struct FilingRefreshScope: Equatable {
        let session: UUID
        let selectionID: String?
        let listed: ListedScope?
        let hasWatchedIssuers: Bool
    }
    private struct LiveDayScope: Equatable {
        let session: UUID
        let day: String
    }
    private struct MarketReadScope: Equatable {
        let live: LiveDayScope
        let companies: [ResearchCompany]
        let listed: ListedScope?
    }
    @State private var listedLookup: (scope: ListedScope, results: [HeldSECFilingReceipt.Entry])?
    @State private var listedRequestID = UUID()
    @State private var listedWatchChecked: UUID?
    @State private var listedEarnings: (session: UUID, archive: ListedEarningsArchiveReceipt)?
    private struct PeriodicReadScope: Equatable {
        let session: UUID
        let day: String
        let targets: [InvestorDigest.PeriodicFiling]
    }
    @State private var periodicRead: (session: UUID, results: [SECListingStatementReceipt])?

    init(portfolio: PortfolioDigestScope? = nil, openHolding: ((String) -> Void)? = nil, origin: AppTab? = nil) {
        openingPortfolio = portfolio
        self.openHolding = openHolding
        self.origin = origin ?? (portfolio == nil ? .updates : .portfolio)
        _openingFilingDate = State(initialValue: portfolio?.openingFilingDay.flatMap(InvestorDigest.pickerDate))
    }

    private enum LinkedCoverage {
        case checked(name: String, LinkedHoldingsFilingScope.Snapshot)
        case removed
        case unavailable
    }

    private var linkedCoverage: LinkedCoverage? {
        guard let selection = openingPortfolio?.linkedAccounts else { return nil }
        guard hasLinkedHoldingsAccess, owner.recentBrokeragePortfolio != nil,
              let read = linkedFilingStore.snapshot(in: owner.sessionID) else { return .unavailable }
        switch selection {
        case .all: return .checked(name: "All linked accounts", read.combined)
        case .account(let id):
            guard let account = read.accounts.first(where: { $0.id == id }) else { return .removed }
            return .checked(name: account.name, account.filings)
        }
    }

    private var portfolio: PortfolioDigestScope? {
        guard var scope = openingPortfolio, let linkedCoverage else { return openingPortfolio }
        switch linkedCoverage {
        case .checked(let name, let snapshot):
            scope.name = name
            scope.symbols = Set(snapshot.scope.companies.map(\.symbol))
            scope.extraListings = snapshot.scope.listings
            scope.expectedListedIssuers = snapshot.scope.expectedIssuers
            scope.holdingsNotice = brokerageRefreshFailed ? "Showing filings for the last reported holdings." : snapshot.retentionNote
        case .removed, .unavailable:
            scope.name = scope.linkedAccounts == .all ? "All linked accounts" : "Linked account"
            scope.symbols = []
            scope.extraListings = []
            scope.expectedListedIssuers = [:]
            scope.holdingsNotice = nil
        }
        return scope
    }

    private var listedScope: ListedScope? {
        guard !isSample, owner.isConnected, let listings = portfolio?.extraListings, !listings.isEmpty else { return nil }
        return .init(session: owner.sessionID, listings: listings, expectedIssuers: portfolio?.expectedListedIssuers ?? [:])
    }
    private var filingLookupScope: ListedScope? {
        guard !isSample, owner.isConnected, let portfolio else { return nil }
        let held = PortfolioChangesScope(companies: watched, listings: portfolio.extraListings, expectedIssuers: portfolio.expectedListedIssuers)
        let scope = PortfolioChanges.addingUncoveredDirectoryListings(held, watch: failed ? nil : current,
                                                                      listingWatch: owner.currentListingWatch, now: .now)
        guard !scope.listings.isEmpty else { return nil }
        return .init(session: owner.sessionID, listings: scope.listings, expectedIssuers: scope.expectedIssuers)
    }
    private var listed: [HeldSECFilingReceipt.Entry]? {
        guard let filingLookupScope, listedLookup?.scope == filingLookupScope else { return nil }
        return listedLookup?.results
    }
    private var listedWatchSession: UUID? {
        guard !isSample, owner.isConnected, portfolio == nil || filingLookupScope != nil || !watched.isEmpty else { return nil }
        return owner.sessionID
    }
    private var filingRefreshScope: FilingRefreshScope? {
        guard scenePhase == .active, router.tab == origin, let session = listedWatchSession else { return nil }
        return .init(session: session, selectionID: portfolio?.selectionID, listed: filingLookupScope, hasWatchedIssuers: !watched.isEmpty)
    }
    private var resolvedHoldings: [PortfolioChanges.ResolvedListing] {
        guard let filingLookupScope else { return [] }
        let retained = owner.retainedHeldSECFilings(for: filingLookupScope.listings, expectedIssuers: filingLookupScope.expectedIssuers)
        return PortfolioChanges.resolvedListings(filingLookupScope.holdings, listed: currentListingChecks,
                                                listingWatch: owner.currentListingWatch, retained: retained, now: .now)
    }

    private var rejectedListedHoldings: [HeldSECFilingReceipt.Entry] {
        guard let filingLookupScope else { return [] }
        return owner.rejectedHeldSECFilings(for: filingLookupScope.listings, expectedIssuers: filingLookupScope.expectedIssuers)
    }

    private var currentListingChecks: [HeldSECFilingReceipt.Entry] {
        let rejected = rejectedListedHoldings
        let ids = Set(rejected.map(\.id))
        return rejected + (listed ?? []).filter { !ids.contains($0.id) }
    }

    private var verifiedWatched: [ResearchCompany] {
        let rejected = Set(rejectedListedHoldings.map(\.id))
        guard !rejected.isEmpty else { return watched }
        return watched.filter { company in
            PortfolioChanges.exactHolding(company).map { !rejected.contains($0.id) } ?? true
        }
    }

    private var connectedListings: [HeldSECFilingReceipt.Entry]? {
        if portfolio != nil {
            let sources = resolvedHoldings.map(\.entry)
                + InvestorDigest.explicitlyFollowedFilings(owner.currentListingWatch, holdings: verifiedWatched)
            return listed != nil || !sources.isEmpty ? sources : nil
        }
        return owner.currentListingWatch.map { InvestorDigest.explicitlyFollowedFilings($0) }
    }
    private var hasSelectedCompanies: Bool {
        !watched.isEmpty || !locallyMatchedListings.isEmpty || !(connectedListings?.isEmpty ?? true)
    }
    private var liveDayScope: LiveDayScope? {
        guard !isSample, owner.isConnected, selectedDay == InvestorDigest.day(.now),
              openingPortfolio?.linkedAccounts == nil || hasSelectedCompanies else { return nil }
        return .init(session: owner.sessionID, day: selectedDay)
    }
    private var marketReadScope: MarketReadScope? {
        guard let liveDayScope, !watched.isEmpty || listedScope != nil else { return nil }
        return .init(live: liveDayScope, companies: watched, listed: listedScope)
    }
    private var marketBriefingMoves: [DigestBriefingScript.MarketMove] {
        guard let marketReadScope, marketRead?.scope == marketReadScope else { return [] }
        return marketRead?.moves.filter { $0.day == selectedDay && includesIssuer($0.issuer) } ?? []
    }
    /// Today's live briefing only, for the scope's companies with an issuer calendar. Past and sample briefings never read it.
    private var calendarScope: CalendarScope? {
        guard includeUpcoming, let liveDayScope else { return nil }
        let supported = watched.filter { company in
            includesIssuer(company.cik) && IssuerCalendarReceipt.issuersBySymbol.values.contains(company.cik)
        }
        let checked = (connectedListings ?? []).filter { $0.status == .available }.compactMap(\.listing)
        var seen = Set<String>()
        let listings = (locallyMatchedListings + checked).filter { listing in
            includesIssuer(listing.cik) && IssuerCalendarReceipt.supports(listing) && seen.insert(listing.id).inserted
        }
        return .init(session: liveDayScope.session, companies: supported, listings: listings, day: liveDayScope.day, selectionID: portfolio?.selectionID)
    }
    private var upcomingBlock: DigestBriefingScript.UpcomingReport.Block? {
        guard let calendarScope, !calendarScope.isEmpty, let calendarRead, calendarRead.scope == calendarScope else { return nil }
        return DigestBriefingScript.UpcomingReport.block(calendarRead.receipt, scope: calendarScope.companies,
                                                          listed: calendarScope.listings,
                                                          briefingDay: calendarScope.day, now: .now)
    }
    private func readUpcoming(_ scope: CalendarScope) async {
        guard !scope.isEmpty else { calendarRead = nil; return }
        let symbols = Set(DigestBriefingScript.UpcomingReport.symbols(for: scope.companies))
        let issuers = owner.companies.filter { symbols.contains($0.symbol) && IssuerCalendarReceipt.issuersBySymbol[$0.symbol] == $0.cik }
        let receipt = try? await owner.readReportingCalendar(for: issuers, listed: scope.listings)
        guard !Task.isCancelled, calendarScope == scope else { return }
        calendarRead = (scope, receipt)
    }

    private var screenScope: LiveDayScope? {
        focusedIssuer == nil && includeScreenIdeas ? liveDayScope : nil
    }
    private var briefingIdeas: [DigestBriefingScript.StockIdea] {
        guard let screenScope, screenRead?.scope == screenScope, let screen = screenRead?.screen else { return [] }
        let extra = portfolio?.extraListings.map(\.symbol) ?? []
        let symbols = (portfolio?.symbols ?? Set(watched.map(\.symbol))).union(extra)
        var issuers = Set(watched.map(\.cik))
        issuers.formUnion(portfolio?.expectedListedIssuers.values.map { $0 } ?? [])
        issuers.formUnion((listed ?? []).compactMap(\.listing?.cik))
        return DigestBriefingScript.StockIdea.from(screen: screen, excluding: symbols, issuers: issuers)
            .filter { $0.checkedDay <= screenScope.day }
    }
    private var checkScope: CheckScope? {
        guard portfolio != nil, !isSample, owner.isConnected, !watched.isEmpty else { return nil }
        return .init(session: owner.sessionID, symbols: watched.map(\.symbol).sorted())
    }
    private var checked: PortfolioFilingLookup? {
        guard let checkScope, lookup?.scope == checkScope else { return nil }
        return lookup?.result
    }

    private var isSample: Bool { portfolio?.isSample ?? (store.mode == .demo) }
    private var digestDate: Date {
        if let selected = selectedDates[focusedIssuer] { return selected }
        let now = Date()
        if let openingFilingDate { return min(openingFilingDate, now) }
        let latest = digest?.days.first.flatMap(InvestorDigest.pickerDate)
        return min(latest ?? now, now)
    }
    private var selectedDay: String { InvestorDigest.day(digestDate) }
    private var current: OwnerFilingWatch? {
        guard !isSample, owner.isConnected else { return nil }
        let local = load?.session == owner.sessionID ? load?.watch : nil
        return local ?? owner.currentFilingWatch
    }
    private var watched: [ResearchCompany] {
        if let portfolio { return portfolio.companies(in: isSample || !owner.isConnected ? store.companies : owner.companies) }
        if isSample || !owner.isConnected { return store.companies.filter { store.isFollowing($0.symbol) } }
        return PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
    }
    private var includedListed: [SECListing] {
        !isSample && !owner.isConnected ? locallyMatchedListings : []
    }

    private var locallyMatchedListings: [SECListing] {
        guard !isSample else { return [] }
        guard let portfolio else { return IncludedListingWatchlist.listings(from: includedListings) }
        let rejected = Set(rejectedListedHoldings.map(\.id))
        return portfolio.extraListings.compactMap { holding in
            guard !rejected.contains(holding.id), let cik = portfolio.expectedListedIssuers[holding.id] else { return nil }
            return IncludedReportedScreens.exactListings(symbol: holding.normalizedSymbol).first { $0.cik == cik && $0.exchange == holding.exchange }
        }
    }

    private var scopedEarningsListings: [SECListing] {
        var seen = Set<String>()
        let checked = (connectedListings ?? []).filter { $0.status == .available }.compactMap(\.listing)
        return (checked + locallyMatchedListings).filter { seen.insert($0.id).inserted }
    }

    private var listedEarningsSession: UUID? {
        !isSample && owner.isConnected && !scopedEarningsListings.isEmpty ? owner.sessionID : nil
    }

    private var publishers: [String: ResearchCompany] {
        guard !isSample, owner.isConnected else { return [:] }
        return InvestorDigest.publisherListings(watched: headlineAudience, directory: owner.companies)
    }

    private var headlineAudience: [ResearchCompany] {
        let verified = verifiedWatched
        var selected = Set(verified.map(\.cik))
        selected.formUnion((connectedListings ?? []).compactMap(\.listing?.cik))
        if let portfolio {
            selected.formUnion(portfolio.expectedListedIssuers.values)
        } else {
            selected.formUnion(IncludedListingWatchlist.listings(from: includedListings).map(\.cik))
        }
        return verified + IssuerHeadlineReceipt.listedPublishers.filter { selected.contains($0.cik) && !verified.contains($0) }
    }
    private var hasPublisher: Bool { !publishers.isEmpty }

    private var headlineNotice: String? {
        guard hasPublisher else { return nil }
        if headlinesFailed { return "Issuer headlines couldn’t refresh." }
        guard let headlines, headlines.session == owner.sessionID else { return nil }
        let selected = publishers
        let delayed = headlines.receipt.sources.filter { $0.status != .available }.compactMap { selected[$0.symbol]?.symbol }
        guard !delayed.isEmpty else { return nil }
        return "Current issuer headlines are unavailable for \(Set(delayed).sorted().joined(separator: ", "))."
    }
    private var audience: [ResearchCompany] {
        let listings = locallyMatchedListings + (connectedListings?.compactMap(\.listing) ?? [])
        return verifiedWatched + listings.map { ResearchCompany(symbol: $0.symbol, name: $0.name, cik: $0.cik) }
    }

    private func includesIssuer(_ cik: String) -> Bool { focusedIssuer == nil || focusedIssuer == cik }

    private var archiveScope: ArchiveScope? {
        guard !isSample, hasLinkedHoldingsAccess else { return nil }
        let companies = verifiedWatched
        let listings = scopedEarningsListings
        guard !companies.isEmpty || !listings.isEmpty else { return nil }
        return .init(companies: companies, listings: listings, day: InvestorDigest.day(.now))
    }

    private var archiveLoading: Bool {
        archiveScope.map { $0 != archive?.scope } ?? false
    }

    private var digest: InvestorDigest? {
        guard !archiveLoading else { return nil }
        let base = sourceDigest?.focused(on: focusedIssuer)
        guard !isSample else { return base }
        let selected = audience.filter { includesIssuer($0.cik) }
        var seenListings = Set<String>()
        let curated = watched.compactMap { IncludedReportedScreens.comparisonListing(symbol: $0.symbol, cik: $0.cik) }
        let listings = (scopedEarningsListings + curated).filter { seenListings.insert($0.id).inserted }
        let now = Date.now
        let withNews = (base ?? .init(entries: [])).addingQuarterStatements(listings: listings, watch: owner.currentListingWatch, now: now)
            .identifyingPeriodicFilings(listings, now: now)
            .addingIncludedNews(for: selected, now: now)
        var issuers = Set(selected.map(\.cik))
        if let portfolio { issuers.formUnion(portfolio.expectedListedIssuers.values) }
        else { issuers.formUnion(IncludedListingWatchlist.listings(from: includedListings).map(\.cik)) }
        if let focusedIssuer { issuers.formIntersection([focusedIssuer]) }
        let transactions = CorporateTransaction.included.filter { $0.matches(issuers) }
        if withNews.entries.isEmpty && transactions.isEmpty && base == nil { return nil }
        return transactions.reduce(withNews) { $0.addingTransaction($1, issuers: issuers) }
    }

    private var sourceDigest: InvestorDigest? {
        if isSample {
            let briefs = portfolio.map { ResearchSamples.feed(symbols: $0.symbols, companies: watched) } ?? store.items
            return .sample(briefs: briefs, watched: watched)
        }
        let now = Date()
        let included = archive.flatMap { $0.scope == archiveScope ? $0.timeline : nil } ?? .init(entries: [])
        let available = included.entries.isEmpty ? nil : included
        guard owner.isConnected else { return available }
        if watched.isEmpty && !hasPublisher, portfolio == nil, let listedWatchSession,
           listedWatchSession != listedWatchChecked, owner.currentListingWatch == nil { return available }
        let filings = current.flatMap { try? InvestorDigest.from(receipt: $0, directory: owner.companies, watched: verifiedWatched, now: now) }
        var merged = filings
        if headlines?.session == owner.sessionID, let newsroom = headlines?.receipt {
            merged = (merged ?? .init(entries: [])).addingHeadlines(newsroom, watched: headlineAudience, directory: owner.companies)
        }
        if let checked { merged = checked.combined(with: merged ?? .init(entries: []), held: verifiedWatched) }
        if let connectedListings {
            merged = (merged ?? .init(entries: [])).addingListedFilings(connectedListings, listingWatch: owner.currentListingWatch, now: now)
        }
        if let listedEarningsSession,
           let archive = owner.currentListedEarningsArchive ?? (listedEarnings?.session == listedEarningsSession ? listedEarnings?.archive : nil) {
            merged = (merged ?? .init(entries: [])).addingListedEarnings(archive, for: scopedEarningsListings, now: now)
        }
        if let merged { return merged.addingIncludedTimeline(included, now: now) }
        return available ?? (watched.isEmpty ? .init(entries: []) : nil)
    }

    private var hasLinkedHoldingsAccess: Bool {
        guard let session = openingPortfolio?.linkedHoldingsSession else { return true }
        return owner.isConnected && owner.sessionID == session
    }

    private var activePosition: PortfolioDigestScope.LinkedPosition? {
        guard owner.isConnected, let reference = openingPortfolio?.linkedPosition, reference.session == owner.sessionID else { return nil }
        return reference
    }

    private var brokerageReaderSession: UUID? {
        guard hasLinkedHoldingsAccess, activePosition != nil || openingPortfolio?.linkedAccounts != nil else { return nil }
        return openingPortfolio?.linkedHoldingsSession
    }

    private var foregroundBrokerageSession: UUID? {
        guard scenePhase == .active, router.tab == origin else { return nil }
        return brokerageReaderSession
    }

    var body: some View {
        Group {
            if hasLinkedHoldingsAccess {
                digestPage
            } else {
                RouteUnavailableView(title: "Portfolio updates unavailable", message: "Open Portfolio to choose an account in the current connection.")
            }
        }
        .onChange(of: hasLinkedHoldingsAccess) { _, available in
            if !available {
                workspace = nil
                speech.stop()
            }
        }
        .onChange(of: owner.sessionID) { _, _ in periodicRead = nil }
    }

    private var digestPage: some View {
        let shown = digest
        let archiveRead = archiveScope
        let withheldEvents = Set(shown?.entries.filter(\.earningsWithheld).map(\.id) ?? [])
        let companies = filterCompanies
        let now = Date.now
        let baseGroups = statementGroups(shown?.groups(on: selectedDay) ?? [], using: [], now: now)
        let reportRead = periodicReadScope(for: baseGroups)
        let onDay = periodicRead?.session == owner.sessionID
            ? statementGroups(baseGroups, using: periodicRead?.results ?? [], now: now) : baseGroups
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let portfolio {
                    if portfolio.linkedAccounts != nil {
                        HStack {
                            Text(portfolio.name).font(.kea(.headline))
                            Spacer()
                            brokerageRefreshButton("Refresh holdings")
                        }
                    } else {
                        Text(portfolio.name).font(.kea(.headline))
                    }
                    if let notice = portfolio.holdingsNotice {
                        NoticeView(text: notice, symbol: "clock", tone: .caution)
                            .accessibilityIdentifier("digest.portfolio.priorHoldings")
                    }
                    let symbols = portfolio.symbols.union(portfolio.extraListings.map(\.symbol))
                    if companies.count <= 1, !symbols.isEmpty {
                        Text(symbols.sorted().joined(separator: " · ")).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                    if let position = activePosition {
                        linkedPositionSummary(position.read(owner.recentBrokeragePortfolio, previous: owner.lastReportedBrokerageDetails,
                                                            session: owner.sessionID))
                    }
                }
                companyFilter(companies)
                DatePicker("Update day", selection: Binding(get: { digestDate }, set: { selectedDates[focusedIssuer] = $0 }),
                           in: ...Date(), displayedComponents: .date)
                    .environment(\.timeZone, InvestorDigest.zone)
                quickDates(shown)
                if isSample {
                    Text("Sample digest · fictional events").font(.kea(.subheadline, weight: .semibold))
                } else if owner.isConnected, !onDay.isEmpty {
                    coverageDisclosure(shown, now: now)
                }
                if let portfolio, portfolio.symbols.isEmpty && portfolio.extraListings.isEmpty {
                    if let linkedCoverage {
                        Text(linkedEmptyMessage(linkedCoverage))
                            .accessibilityIdentifier("digest.linkedHoldings.empty")
                    } else {
                        Text("Add a holding to see this portfolio’s updates.")
                    }
                    managePositions
                } else if archiveRead != nil, archiveRead != archive?.scope {
                    ProgressView("Reading included SEC updates").font(.kea(.footnote))
                        .accessibilityIdentifier("digest.archive.loading")
                } else if let digest = shown, listedScope == nil || listed != nil || !watched.isEmpty || !digest.entries.isEmpty {
                    let groups = onDay
                    if groups.isEmpty {
                        Text(emptyDayMessage).font(.kea(.headline))
                        if let earlier = digest.earlier(than: selectedDay) {
                            dayButton("Previous update day", earlier)
                        } else if let newest = digest.days.first, newest != selectedDay {
                            dayButton("Most recent update day", newest)
                        } else if portfolio != nil {
                            managePositions
                        } else if !isSample && !hasSelectedCompanies {
                            Button("Open Today watchlist") { router.today = []; router.show(.today) }
                                .buttonStyle(SecondaryButtonStyle())
                        } else {
                            Button("Open earnings calendar") { router.push(.earningsCalendar, in: .updates) }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                    } else {
                        let count = groups.reduce(0) { $0 + $1.entries.count }
                        let updates = "\(count) \(count == 1 ? "update" : "updates")"
                        Text(focusedIssuer == nil ? "\(updates) · \(groups.count) \(groups.count == 1 ? "company" : "companies")" : updates)
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 9) {
                                companyLink(group.company)
                                ForEach(group.entries) { row in disclosure(row) }
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("digest.company.\(group.company.cik)")
                            Hairline()
                            if group.id == groups.first?.id { briefingTools(groups) }
                        }
                        if let earlier = digest.earlier(than: selectedDay) {
                            dayButton("Previous update day", earlier)
                        }
                    }
                } else if !owner.isConnected {
                    Text(portfolio == nil ? "Connect your private desk for filings and issuer headlines from your watchlist." : "Connect your private desk for updates on your holdings.").foregroundStyle(Palette.muted)
                    if portfolio != nil { managePositions }
                    else {
                        Button("Connection settings") { router.showSettings = true }
                        Button("Browse earnings dates") { router.push(.earningsCalendar, in: .updates) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                } else if failed || load?.session == owner.sessionID {
                    Text("The filing monitor is unavailable.").foregroundStyle(Palette.muted)
                    Button("Try again") { Task { await refresh() } }
                } else if listedScope == nil { ProgressView("Reading company updates") }
                if onDay.isEmpty {
                    if !isSample { coverageDetails(shown, now: now) }
                    briefingTools(onDay)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle(portfolio?.positionSymbol.map { "\($0) updates" } ?? (portfolio == nil ? "Watchlist digest" : "Portfolio updates"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: archiveRead) {
            guard let archiveRead, archive?.scope != archiveRead else { return }
            let timeline = await Task.detached(priority: .userInitiated) { archiveRead.read(now: now) }.value
            guard !Task.isCancelled, archiveRead == archiveScope else { return }
            archive = (archiveRead, timeline)
        }
        .refreshable {
            await refreshBrokerage(force: true)
            await refresh()
            if let filingLookupScope { await readListedHoldings(filingLookupScope) }
            else if let session = listedWatchSession { await readExactFilingWatch(session) }
            if let marketReadScope { await readBriefingMoves(marketReadScope) }
            if let screenScope { await readBriefingIdeas(screenScope) }
            if let calendarScope { await readUpcoming(calendarScope) }
            if let reportRead { await readPeriodicStatements(reportRead, retryMissingFigures: true) }
            await readRetainedEarnings(listedEarningsSession)
        }
        .task(id: foregroundBrokerageSession) {
            guard let session = foregroundBrokerageSession else { return }
            while !Task.isCancelled, session == foregroundBrokerageSession {
                await refreshBrokerage(force: false)
                do { try await Task.sleep(for: .seconds(OwnerResearchStore.brokerageRefreshInterval)) }
                catch { return }
            }
        }
        .onReceive(owner.brokeragePortfolioUpdates) { read in
            if read.session == brokerageReaderSession { brokerageRefreshFailed = false }
        }
        .task(id: "\(owner.sessionID)|\(owner.isConnected)|\(isSample)|\(publishers.keys.sorted().joined(separator: ","))|\(watched.isEmpty)") {
            if load?.session != owner.sessionID || isSample { load = nil; failed = false }
            if headlines?.session != owner.sessionID || !hasPublisher { headlines = nil; headlinesFailed = false }
            workspace = nil
            if !watched.isEmpty || hasPublisher { await refresh() }
        }
        .task(id: requested) {
            if let scope = requested, scope == checkScope { await checkHoldings(scope) }
        }
        .task(id: filingRefreshScope) {
            guard let scope = filingRefreshScope else { return }
            if let listed = scope.listed { await readListedHoldings(listed) }
            else {
                listedLookup = nil
                await readExactFilingWatch(scope.session)
            }
            // Reread retained results without rerunning the wider SEC lookup or refreshing issuer news.
            while !Task.isCancelled, scope == filingRefreshScope, scope.hasWatchedIssuers || !owner.listingWatchUnsupported {
                do { try await Task.sleep(for: .seconds(TodayFilingReadPolicy.spacing)) }
                catch { return }
                guard scope == filingRefreshScope else { return }
                async let issuer: Void = refreshIssuerWatch(session: scope.session)
                await readExactFilingWatch(scope.session)
                await issuer
            }
        }
        .task(id: listedEarningsSession) {
            await readRetainedEarnings(listedEarningsSession)
        }
        .task(id: marketReadScope) {
            if let marketReadScope { await readBriefingMoves(marketReadScope) }
            else { marketRead = nil }
        }
        .task(id: screenScope) {
            if let screenScope { await readBriefingIdeas(screenScope) }
            else { screenRead = nil }
        }
        .task(id: calendarScope) {
            if let calendarScope { await readUpcoming(calendarScope) }
            else { calendarRead = nil }
        }
        .task(id: reportRead) {
            if let reportRead { await readPeriodicStatements(reportRead) }
        }
        .onChange(of: checkScope) { _, _ in requested = nil; lookup = nil }
        .onChange(of: portfolio?.selectionID) { _, _ in
            focusedIssuer = nil
            selectedDates = [:]
        }
        .onChange(of: companies.map(\.cik)) { _, available in
            guard openingPortfolio?.linkedAccounts != nil, let issuer = focusedIssuer, !available.contains(issuer) else { return }
            if let date = selectedDates[issuer] { selectedDates[nil] = date }
            focusedIssuer = nil
        }
        .onChange(of: speechKey) { previous, _ in
            if speech.isCurrent(previous) { speech.stop() }
        }
        .onChange(of: withheldEvents, initial: true) { _, events in
            if speech.script?.containsEarningsFigures(for: events) == true { speech.stop() }
        }
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
    }

    @ViewBuilder private func briefingTools(_ groups: [InvestorDigest.Group]) -> some View {
        if liveDayScope == nil, !isSample, owner.isConnected, hasSelectedCompanies {
            Button("Open today’s briefing") { selectDay(InvestorDigest.day(.now)) }
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.focus)
                .accessibilityIdentifier("digest.upcoming.today")
        }
        if speech.isCurrent(speechKey) || !groups.isEmpty || !marketBriefingMoves.isEmpty || !briefingIdeas.isEmpty || upcomingBlock != nil {
            listen(groups)
        }
        if liveDayScope != nil { briefingOptions }
    }

    private var missingFilingLookups: [String] {
        guard portfolio != nil, !isSample, owner.isConnected else { return [] }
        if filingLookupScope != nil && listed == nil { return [] }
        if filingLookupScope == nil && load?.session != owner.sessionID && !failed { return [] }
        let scope = PortfolioChangesScope(companies: watched, listings: filingLookupScope?.listings ?? [],
                                          expectedIssuers: filingLookupScope?.expectedIssuers ?? [:])
        return PortfolioChanges.filingCoverage(watch: failed ? nil : current, scope: scope, listed: currentListingChecks,
                                                 listingWatch: owner.currentListingWatch).missingSymbols
    }

    private func monitoringIsOutOfDate(_ now: Date) -> Bool {
        guard let current else { return false }
        return failed || current.status != .active || current.checkIsOverdue(at: now)
    }

    private func coverageDisclosure(_ shown: InvestorDigest?, now: Date) -> some View {
        let incomplete = failed || monitoringIsOutOfDate(now) || headlineNotice != nil
            || !missingFilingLookups.isEmpty
        return DisclosureGroup(isExpanded: $showSourceCoverage) {
            VStack(alignment: .leading, spacing: 8) {
                coverageDetails(shown, now: now)
            }
            .padding(.top, 6)
        } label: {
            Text(incomplete ? "Sources and coverage · Some checks incomplete" : "Sources and coverage")
                .font(.kea(.footnote, weight: .medium))
                .foregroundStyle(incomplete ? Palette.caution : Palette.muted)
        }
        .accessibilityIdentifier("digest.sourceCoverage")
    }

    @ViewBuilder private func coverageDetails(_ shown: InvestorDigest?, now: Date) -> some View {
        if !owner.isConnected && shown != nil {
            Text("Included filings and company news").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
        } else if let checked = current?.lastCheckedAt {
            Text("SEC monitor last checked \(ownerClock(checked))").font(.kea(.caption)).foregroundStyle(Palette.muted)
        } else if owner.isConnected, !watched.isEmpty, load?.session != owner.sessionID,
                  shown?.entries.contains(where: \.isIncludedReport) == true {
            ProgressView("Checking for newer filings").font(.kea(.caption))
        }
        if monitoringIsOutOfDate(now) {
            Text("Showing earlier filings. Monitoring coverage may be out of date.")
                .font(.kea(.footnote)).foregroundStyle(Palette.caution)
        } else if owner.isConnected, failed, current == nil, shown != nil {
            Text("The issuer monitor couldn’t refresh.")
                .font(.kea(.footnote)).foregroundStyle(Palette.caution)
        }
        if let headlineNotice {
            Text(headlineNotice).font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        if filingLookupScope != nil, listed == nil {
            ProgressView(portfolio?.positionSymbol.map { "Checking \($0) filings" } ?? "Checking recent SEC filings for holdings")
        } else if !missingFilingLookups.isEmpty {
            Text("SEC filing lookup unavailable for \(missingFilingLookups.joined(separator: ", ")).")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("digest.unverifiedFilingChecks")
        }
        if let checkScope {
            let checking = requested == checkScope
            let title = portfolio?.positionSymbol.map { checking ? "Checking \($0) filings…" : "Check \($0) filings" }
                ?? (checking ? "Checking holdings…" : "Check holdings for recent SEC filings")
            Button(title) { requested = checkScope }
                .buttonStyle(SecondaryButtonStyle()).disabled(checking)
            if let result = checked {
                DisclosureGroup("Filing check results (\(result.issuers.count) issuers)") {
                    ForEach(result.issuers.keys.sorted(), id: \.self) { cik in
                        if let item = result.issuers[cik] {
                            let status = item.failed ? "Check unavailable" : item.acquisition == "cached_snapshot" ? "Cached SEC metadata" : item.acquisition == "network" ? "SEC checked" : "SEC metadata"
                            Text("\(item.company.symbol) · \(status)\(item.retrieved.map { " · " + ownerClock($0) } ?? "")\(item.more ? " · first 100 filings" : "")")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.font(.kea(.footnote))
            }
        }
    }

    private var filterCompanies: [ResearchCompany] {
        InvestorDigest.companyChoices(audience)
    }

    private func linkedEmptyMessage(_ coverage: LinkedCoverage) -> String {
        switch coverage {
        case .removed: "This brokerage account is no longer linked."
        case .unavailable: "Kea couldn’t verify the linked holdings."
        case .checked(_, let snapshot):
            snapshot.unreadable > 0 ? "No linked stock holdings could be verified." : "There are no supported stock holdings in this selection."
        }
    }

    @ViewBuilder private func linkedPositionSummary(_ read: PortfolioDigestScope.LinkedPosition.Read) -> some View {
        switch read {
        case .verified(let account, let position, let retained):
            linkedPositionCard(account, position: position, lastReported: retained || brokerageRefreshFailed)
        case .removed:
            NoticeView(text: "This position is no longer reported in the selected account.", symbol: "info.circle", tone: .neutral)
                .accessibilityIdentifier("digest.linkedPosition.removed")
        case .unavailable:
            HStack(spacing: 8) {
                Text("Position details are unavailable.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                Spacer()
                brokerageRefreshButton("Refresh position")
            }
            .accessibilityIdentifier("digest.linkedPosition.unavailable")
        }
    }

    private func linkedPositionCard(_ account: BrokeragePortfolioReceipt.Account, position: BrokeragePortfolioReceipt.Position,
                                    lastReported: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(account.name).font(.kea(.subheadline, weight: .semibold))
                Spacer(minLength: 0)
                brokerageRefreshButton("Refresh position")
            }
            LabeledContent("Shares", value: position.quantity).font(.kea(.footnote)).monospacedDigit()
            if let exposure = BrokerageHoldingsAllocation.make(account)?.position(position.id) {
                LinkedHoldingWeight(weight: exposure.holding.weight, currency: exposure.group.currency)
            }
            if let stamp = account.positionsAsOf {
                let label = lastReported ? "Last reported positions" : "Positions synced"
                Text("SnapTrade · \(label) \(ResearchDate.displayWithTimeZone(stamp))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("digest.linkedPosition.date")
            } else {
                Text("SnapTrade · Sync time unavailable").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("digest.linkedPosition")
        .privacySensitive()
    }

    private func brokerageRefreshButton(_ label: String) -> some View {
        Button {
            Task { await refreshBrokerage(force: true) }
        } label: {
            Label(label, systemImage: "arrow.clockwise")
                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(refreshingBrokerage)
        .accessibilityIdentifier(activePosition == nil ? "digest.linkedHoldings.refresh" : "digest.linkedPosition.refresh")
    }

    @MainActor private func refreshBrokerage(force: Bool) async {
        guard let session = brokerageReaderSession, !Task.isCancelled, !refreshingBrokerage,
              force || owner.brokeragePortfolioReadIsDue else { return }
        refreshingBrokerage = true
        defer { refreshingBrokerage = false }
        do {
            let result = try await owner.readBrokeragePortfolio()
            guard !Task.isCancelled, session == brokerageReaderSession else { return }
            brokerageRefreshFailed = result?.status == .unavailable
        } catch {
            guard !Task.isCancelled, session == brokerageReaderSession else { return }
            brokerageRefreshFailed = true
        }
    }

    @ViewBuilder private func companyFilter(_ options: [ResearchCompany]) -> some View {
        if options.count > 1 || focusedIssuer != nil {
            Picker("Company", selection: $focusedIssuer) {
                Text("All companies").tag(nil as String?)
                ForEach(options, id: \.cik) { company in
                    Text("\(company.symbol) · \(company.displayName)").tag(Optional(company.cik))
                }
                if let focusedIssuer, !options.contains(where: { $0.cik == focusedIssuer }) {
                    Text("Selected company").tag(Optional(focusedIssuer))
                }
            }
            .pickerStyle(.menu)
            .font(.kea(.subheadline, weight: .medium))
            .tint(Palette.focus)
            .accessibilityIdentifier("digest.companyFilter")
        }
    }

    private var emptyDayMessage: String {
        if let company = filterCompanies.first(where: { $0.cik == focusedIssuer }) {
            return "No retained \(company.symbol) updates on this date."
        }
        if let symbol = portfolio?.positionSymbol { return "No retained \(symbol) updates on this date." }
        if portfolio != nil { return "No retained updates for these holdings on this date." }
        return hasSelectedCompanies ? "No retained updates for your watchlist on this date." : "Your watchlist is empty"
    }

    @ViewBuilder private func companyLink(_ company: ResearchCompany) -> some View {
        let title = "\(company.displayName) · \(company.symbol)"
        let scoped = (connectedListings?.compactMap(\.listing) ?? []) + locallyMatchedListings
        let exactListings = portfolio == nil ? scoped + IncludedReportedScreens.exactListings(symbol: company.symbol) : scoped
        let isWatched = watched.contains { $0.symbol == company.symbol && $0.cik == company.cik }
        if let listing = exactListings
            .first(where: { $0.symbol == company.symbol && $0.cik == company.cik }),
           !isWatched {
            NavigationLink { SECListingView(listing: listing, originTab: origin) } label: {
                Text(title).font(.kea(.headline))
            }.foregroundStyle(Palette.focus)
        } else if portfolio?.positionSymbol != nil, isWatched {
            NavigationLink { CompanyView(symbol: company.symbol, originTab: origin) } label: {
                Text(title).font(.kea(.headline))
            }.foregroundStyle(Palette.focus)
        } else if portfolio == nil || openHolding != nil || isWatched {
            Button {
                if let openHolding, portfolio != nil { openHolding(company.symbol) }
                else { router.push(.company(company.symbol), in: origin) }
            } label: { Text(title).font(.kea(.headline)) }
                .foregroundStyle(Palette.focus)
        } else {
            Text(title).font(.kea(.headline))
        }
    }

    @MainActor private func readRetainedEarnings(_ session: UUID?) async {
        guard let session else { listedEarnings = nil; return }
        guard let archive = try? await owner.readListedEarningsArchive(), !Task.isCancelled,
              session == listedEarningsSession else { return }
        listedEarnings = (session, archive)
    }

    @MainActor private func readExactFilingWatch(_ session: UUID) async {
        guard !Task.isCancelled, session == listedWatchSession else { return }
        if !owner.listingWatchUnsupported { _ = try? await owner.readListingWatch() }
        if !Task.isCancelled, session == listedWatchSession { listedWatchChecked = session }
    }

    @MainActor private func readListedHoldings(_ scope: ListedScope) async {
        let requestID = UUID()
        listedRequestID = requestID
        await readExactFilingWatch(scope.session)
        guard !Task.isCancelled, scope == filingLookupScope, listedRequestID == requestID else { return }
        let remaining = PortfolioChanges.holdingsNeedingLookup(scope.holdings, listingWatch: owner.currentListingWatch,
                                                              now: .now, rechecking: Set(rejectedListedHoldings.map(\.id)))
        var entries: [HeldSECFilingReceipt.Entry] = []
        for batch in LinkedAccountPricing.batches(remaining) {
            guard scope == filingLookupScope, listedRequestID == requestID, !Task.isCancelled else { return }
            if let response = try? await owner.readHeldSECFilings(batch) { entries += response.results }
        }
        guard scope == filingLookupScope, listedRequestID == requestID, !Task.isCancelled else { return }
        listedLookup = (scope, entries)
    }

    @MainActor private func checkHoldings(_ scope: CheckScope) async {
        let held = watched
        var result = checked ?? .init()
        for symbols in PortfolioFilingLookup.batches(held) {
            guard !Task.isCancelled, scope == checkScope else { return }
            do {
                let receipt = try await owner.checkFilings(symbols: symbols)
                guard !Task.isCancelled, scope == checkScope else { return }
                try result.accept(receipt, requested: symbols, directory: owner.companies, held: held, now: Date())
            } catch {
                guard !Task.isCancelled, scope == checkScope else { return }
                for company in held where symbols.contains(company.symbol) { result.recordFailure(company) }
            }
            lookup = (scope, result)
        }
        if let newest = result.combined(with: .init(entries: []), held: held).focused(on: focusedIssuer).days.first {
            selectDay(newest)
        }
        requested = nil
    }

    // MARK: Listen

    @MainActor private func readBriefingMoves(_ scope: MarketReadScope) async {
        var companies = Dictionary(uniqueKeysWithValues: scope.companies.map { ($0.symbol, $0) })
        var quotes: [MarketSnapshot] = []
        if !companies.isEmpty, let received = try? await owner.readMarketQuotes(companies.keys.sorted()) { quotes = received }
        guard !Task.isCancelled, scope == marketReadScope else { return }
        if let listed = scope.listed {
            for batch in LinkedAccountPricing.batches(listed.listings) {
                let received = try? await owner.readListingQuotes(batch)
                guard !Task.isCancelled, scope == marketReadScope else { return }
                for row in received?.values.sorted(by: { $0.listing.id < $1.listing.id }) ?? [] {
                    let listing = row.listing
                    if let expected = listed.expectedIssuers[row.held.id], expected != listing.cik { continue }
                    guard companies[listing.symbol] == nil else { continue }
                    companies[listing.symbol] = .init(symbol: listing.symbol, name: listing.name, cik: listing.cik)
                    quotes.append(row.snapshot)
                }
            }
        }
        marketRead = (scope, WatchlistMarketRanking.movers(quotes).compactMap { quote in
            companies[quote.ticker].flatMap { DigestBriefingScript.MarketMove(company: $0, quote: quote) }
        })
    }

    /// The scope and day a briefing belongs to.
    private var speechKey: String {
        let listed = listedScope?.listings.map { listing in
            listing.id + ":" + (listedScope?.expectedIssuers[listing.id] ?? "")
        }.joined(separator: ",") ?? ""
        return "\(owner.sessionID)|\(isSample)|\(portfolio?.selectionID ?? portfolio?.name ?? "watchlist")|\(watched.map(\.symbol).sorted().joined(separator: ","))|\(listed)|\(includedListed.map(\.id).joined(separator: ","))|\(focusedIssuer ?? "all")|\(selectedDay)|\(includeScreenIdeas)|\(includeUpcoming)|\(portfolio?.holdingsNotice ?? "")"
    }

    private func readBriefingIdeas(_ scope: LiveDayScope) async {
        let receipt = try? await owner.readReportedStockScreen(metric: .revenueGrowth, period: .quarterly)
        guard !Task.isCancelled, screenScope == scope else { return }
        screenRead = (scope, receipt)
    }

    private func statementGroups(_ groups: [InvestorDigest.Group], using receipts: [SECListingStatementReceipt],
                                 now: Date) -> [InvestorDigest.Group] {
        groups.map { group in
            InvestorDigest.Group(company: group.company, entries: group.entries.map { entry in
                let receipt = entry.periodicFiling.flatMap { target in
                    receipts.first { $0.listing.id == target.listing.id && $0.filing == target.filing }
                }
                return InvestorDigest.periodicEvidence(for: entry, receipt: receipt, now: now, locale: locale)
            })
        }
    }

    private func periodicReadScope(for groups: [InvestorDigest.Group]) -> PeriodicReadScope? {
        guard !isSample, owner.isConnected, hasLinkedHoldingsAccess, scenePhase == .active else { return nil }
        let targets = groups.flatMap(\.entries).filter { $0.figures == nil }.compactMap(\.periodicFiling)
        guard !targets.isEmpty else { return nil }
        return .init(session: owner.sessionID, day: selectedDay, targets: Array(targets.prefix(2)))
    }

    @MainActor private func readPeriodicStatements(_ scope: PeriodicReadScope, retryMissingFigures: Bool = false) async {
        for target in scope.targets {
            guard !Task.isCancelled, owner.isConnected, owner.sessionID == scope.session, selectedDay == scope.day else { return }
            let results = periodicRead?.session == scope.session ? (periodicRead?.results ?? []) : []
            if results.contains(where: {
                $0.listing.id == target.listing.id && $0.filing == target.filing && (!retryMissingFigures || $0.comparison != nil)
            }) { continue }
            guard let receipt = try? await owner.readListingStatement(target.listing, filing: target.filing),
                  receipt.status != .unavailable || !receipt.verifiedManagementNotes(now: .now).isEmpty else { continue }
            guard !Task.isCancelled, owner.isConnected, owner.sessionID == scope.session, selectedDay == scope.day else { return }
            let current = periodicRead?.session == scope.session ? (periodicRead?.results ?? []) : []
            let unique = current.filter { $0.listing.id != target.listing.id || $0.filing != target.filing }
            periodicRead = (scope.session, Array(unique.suffix(15)) + [receipt])
        }
    }

    private var briefingOptions: some View {
        DisclosureGroup("Briefing options", isExpanded: $showBriefingOptions) {
            VStack(alignment: .leading, spacing: 8) {
                if focusedIssuer == nil {
                    Toggle("Include stock screen ideas", isOn: $includeScreenIdeas)
                        .accessibilityIdentifier("digest.stockIdeas")
                    if let screenScope {
                        if screenRead?.scope != screenScope {
                            ProgressView("Reading the current stock screen")
                        } else if screenRead?.screen == nil {
                            Text("The current stock screen couldn’t be read.").font(.kea(.caption)).foregroundStyle(Palette.muted)
                            Button("Try stock screen again") { Task { await readBriefingIdeas(screenScope) } }.buttonStyle(.borderless)
                        } else if briefingIdeas.isEmpty {
                            Text("No additional rising-revenue companies were available from this screen.")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        } else {
                            Text("Adds up to two stocks outside this list, ranked by reported quarterly revenue growth.")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                    }
                }
                Toggle("Include upcoming reports", isOn: $includeUpcoming)
                    .accessibilityIdentifier("digest.upcoming")
                if let calendarScope {
                    if calendarScope.isEmpty {
                        Text("None of these companies has an issuer reporting calendar in Kea yet.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    } else if calendarRead?.scope != calendarScope {
                        ProgressView("Reading issuer calendars")
                    } else if let block = upcomingBlock, block.reports.isEmpty {
                        Text("No verified upcoming dates in the next \(DigestBriefingScript.UpcomingReport.windowDays) days.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.kea(.subheadline, weight: .medium))
    }

    private var scopeName: String {
        if let focusedIssuer, let company = filterCompanies.first(where: { $0.cik == focusedIssuer }) {
            return company.displayName
        }
        if let portfolio, portfolio.positionSymbol != nil { return portfolio.name }
        if let portfolio { return isSample ? "the fictional sample portfolio \(portfolio.name)" : "your portfolio \(portfolio.name)" }
        return isSample ? "the fictional sample watchlist" : "your watchlist"
    }

    @ViewBuilder private func listen(_ groups: [InvestorDigest.Group]) -> some View {
        let key = speechKey
        let live = speech.isCurrent(key)
        let spokenScope = portfolio?.holdingsNotice == nil ? scopeName : "\(scopeName), using the last reported holdings"
        // The playing briefing keeps its own text; otherwise the script for what's on screen now.
        if let script = live ? speech.script : DigestBriefingScript.make(groups: groups, day: selectedDay, scope: spokenScope, isSample: isSample,
                                                                         market: marketBriefingMoves, ideas: briefingIdeas,
                                                                         upcoming: upcomingBlock) {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(isSample ? "Fictional sample briefing" : "Listen") · \(script.itemCount) \(script.itemCount == 1 ? "item" : "items") · about \(script.estimatedMinutes) min · on-device voice")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                HStack(spacing: 16) {
                    switch live ? speech.state : .idle {
                    case .speaking:
                        Button("Pause") { speech.pause() }
                        Button("Stop", role: .destructive) { speech.stop() }
                    case .paused:
                        Button("Resume") { speech.resume() }
                        Button("Stop", role: .destructive) { speech.stop() }
                    case .idle, .finished:
                        Button(live ? "Play again" : "Play briefing") {
                            selectDay(selectedDay)
                            speech.play(script, key: key)
                        }
                    }
                }
                .font(.kea(.subheadline, weight: .semibold))
                .buttonStyle(.borderless)
                if let problem = speech.problem { Text(problem).font(.kea(.footnote)).foregroundStyle(Palette.caution) }
                DisclosureGroup("Transcript") {
                    VStack(alignment: .leading, spacing: 10) {
                        BriefingTranscript(script: script, currentSegment: live ? speech.currentSegment : nil)
                    }
                    .padding(.top, 6)
                }
                .font(.kea(.footnote, weight: .semibold))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            Text("Nothing to read aloud for this date.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }

    private var managePositions: some View {
        Button("Manage positions") { dismiss() }.buttonStyle(SecondaryButtonStyle())
    }

    private func dayButton(_ text: String, _ day: String) -> some View {
        Button("\(text) · \(ResearchDate.display(day))") { selectDay(day) }.buttonStyle(SecondaryButtonStyle())
    }

    private func selectDay(_ day: String) {
        if let target = InvestorDigest.pickerDate(day) { selectedDates[focusedIssuer] = min(target, .now) }
    }

    @ViewBuilder private func quickDates(_ digest: InvestorDigest?) -> some View {
        if let digest {
            let dates = digest.visibleUpdateDays(selected: selectedDay)
            if dates.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(dates, id: \.self) { day in
                            FilterChip(title: ResearchDate.display(day), isSelected: selectedDay == day) { selectDay(day) }
                                .accessibilityIdentifier("digest.day.\(day)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("digest.dateRail")
            }
        }
    }

    @ViewBuilder private func disclosure(_ row: InvestorDigest.Entry) -> some View {
        Text(row.title).font(.kea(.subheadline, weight: .semibold))
        if row.earningsWithheld {
            Text(InvestorDigest.earningsDisagreement).font(.kea(.footnote)).foregroundStyle(Palette.caution)
                .accessibilityIdentifier("digest.earnings.disagreement.\(row.id)")
        } else if let detail = row.detail { Text(detail).font(.kea(.footnote)).foregroundStyle(Palette.muted) }
        if !isSample, let item = row.filing, let status = briefStatus(item.status) {
            Text(status).font(.kea(.caption)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("digest.briefStatus.\(row.id)")
        }
        if row.isIncludedReport {
            Text("Included SEC report").font(.kea(.caption)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("digest.included.\(row.id)")
        }
        if !isSample, let figures = row.figures {
            VStack(alignment: .leading, spacing: 6) {
                if row.periodicFiling != nil {
                    Text(figures.period).font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                ForEach(figures.lines, id: \.label) { line in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.label).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        Text(line.prior.map { "\(line.current) vs \($0)" } ?? line.current)
                            .font(.kea(.subheadline)).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                        if let change = line.styledChange(locale: locale) {
                            change.font(.kea(.footnote)).monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.leading, 2)
        }
        if !isSample, let note = row.managementNote { FilingManagementExcerpt(note: note) }
        if !isSample, let target = row.periodicFiling, target.matches(row) {
            let report = FilingAlert.ListedReport(listing: target.listing, accession: target.accession, form: target.form,
                                                  filedAt: target.day, documentURL: target.source.absoluteString)
            NavigationLink {
                ListedFilingNotificationPage(report: report, origin: router.tab)
            } label: {
                Text("Read what changed").font(.kea(.footnote, weight: .semibold))
            }
            .accessibilityIdentifier("digest.report.\(row.id)")
        }
        if !isSample, let id = row.transactionID {
            Button("Open transaction") { router.push(.corporateTransaction(id)) }.font(.kea(.footnote, weight: .semibold))
        } else if portfolio != nil, isSample, let brief = ResearchSamples.briefs(for: row.company).first(where: { $0.id == row.id }) {
            NavigationLink("Read sample brief") { BriefReader(brief: brief, context: .preview("Fictional portfolio event")) }
        } else if !isSample, let url = row.source {
            if row.figures?.isEarningsExhibit == true {
                if let earnings = row.earningsReceipt { quarterLink(earnings, company: row.company) }
                CompactSECFilingLink(title: "Original SEC earnings exhibit", url: url)
                    .accessibilityIdentifier("digest.earnings.exhibit.\(row.id)")
                if let statement = row.quarterStatement {
                    NavigationLink {
                        SECListingStatementView(listing: statement.listing, filing: statement.filing,
                                                includedComparison: statement.isIncluded ? statement.report : nil)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Read filed quarter · \(statement.filing.form)").font(.kea(.footnote, weight: .semibold))
                            Text("Filed \(ResearchDate.display(statement.filing.filedAt))").font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                    }
                    .accessibilityIdentifier("digest.filedQuarter.\(row.id)")
                }
            } else if let item = row.filing {
                CompactSECFilingLink(title: "Original filing · \(item.form)", url: url)
                    .accessibilityIdentifier("digest.original.\(row.id)")
            } else if row.id.hasPrefix("sec:") {
                CompactSECFilingLink(title: "Original SEC filing", url: url)
                    .accessibilityIdentifier("digest.original.\(row.id)")
            } else {
                SafariLinkButton(title: "Read original update", url: url, prominent: false)
                    .accessibilityIdentifier("digest.news.original.\(row.id)")
            }
        } else if isSample, row.filing == nil {
            Button("Read sample brief") { router.push(.brief(row.id), in: .updates) }.font(.kea(.footnote, weight: .semibold))
        }
        if !isSample, let item = row.filing, item.status == .ready, let version = item.versionId {
            Button("Open Kea brief") {
                guard current?.items.contains(where: { $0.id == item.id && $0.versionId == version && $0.status == .ready }) == true
                      || current?.retainedMonthlyItem(now: Date()) == item else { return }
                let saved = owner.availableSavedDraft(version).map { item.matches($0, issuer: row.company) } ?? false
                workspace = .init(route: .draft(symbol: item.symbol, versionID: version, preferSaved: saved), filingEventID: item.eventId)
            }
            .font(.kea(.footnote, weight: .semibold))
            .accessibilityIdentifier("digest.brief.\(row.id)")
        }
    }

    private func briefStatus(_ status: OwnerFilingWatch.Item.Status) -> String? {
        switch status {
        case .queued, .running: "Preparing a Kea brief"
        case .budgetExhausted: "The remaining AI balance is too low for this brief."
        default: nil
        }
    }

    private func quarterLink(_ release: OwnerFilingWatch.Item, company: ResearchCompany) -> some View {
        let listed = scopedEarningsListings.first {
            $0.cik == company.cik && $0.symbol == company.symbol && IncludedListedEarnings.supports($0)
        }
        let exact = listed ?? IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik)
        return FlowLayout(spacing: 16) {
            if let listed {
                NavigationLink("Read this quarter") {
                    ListedEarningsHistoryReader(listing: listed, openingReleaseID: release.eventId,
                                                retainedReleases: [release], embedded: true)
                }.accessibilityIdentifier("digest.quarter.\(release.eventId)")
            } else if IssuerEarningsRelease.supports(company) {
                NavigationLink("Read this quarter") {
                    EarningsDocumentReader(company: company, openingReleaseID: release.eventId, embedded: true,
                                           retainedIssuerReleases: [release])
                }.accessibilityIdentifier("digest.quarter.\(release.eventId)")
            }
            if let exact, let quarter = SECPeerComparison.QuarterlyRelease(release, listing: exact, now: .now) {
                NavigationLink("Compare this quarter") {
                    ListedPeerComparison(listing: exact, startingPeriod: .quarterly, openingQuarter: quarter)
                        .id(quarter.id)
                }.accessibilityIdentifier("digest.compareQuarter.\(release.eventId)")
            }
        }
    }

    @MainActor private func refresh() async {
        guard !isSample, owner.isConnected, !watched.isEmpty || hasPublisher else { return }
        let session = owner.sessionID

        // Publish each source as soon as it returns, and preserve the other source on failure.
        async let news: Void = refreshHeadlines(session: session)
        await refreshIssuerWatch(session: session)
        await news
    }

    @MainActor private func refreshIssuerWatch(session: UUID) async {
        guard !watched.isEmpty, accepts(session: session) else { return }
        let request = UUID()
        issuerRequestID = request
        let receipt = try? await owner.readFilingWatch()
        guard accepts(session: session), issuerRequestID == request else { return }
        if receipt != nil || load?.session != session { load = (session, receipt) }
        failed = receipt == nil
    }

    @MainActor private func refreshHeadlines(session: UUID) async {
        guard hasPublisher else { return }
        let request = UUID()
        headlineRequestID = request
        let receipt = try? await owner.readIssuerHeadlines(issuers: Set(headlineAudience.map(\.cik)))
        guard accepts(session: session), headlineRequestID == request, hasPublisher else { return }
        if let receipt { headlines = (session, receipt) }
        headlinesFailed = receipt == nil
    }

    @MainActor private func accepts(session: UUID) -> Bool {
        !Task.isCancelled && !isSample && owner.isConnected && session == owner.sessionID && hasLinkedHoldingsAccess
    }
}
#endif
