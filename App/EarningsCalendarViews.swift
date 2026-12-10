//
//  EarningsCalendarViews.swift
//  Kea
//
//  The earnings calendar. Foundation part: page state and scopes (all, following, a saved
//  portfolio, linked brokerage accounts), declared dividends, and `EarningsCalendarEvent`, which
//  merges issuer schedules (`owner/v1/reporting-calendar` plus a few bundled dates), verified
//  earnings releases and filed results (`owner/v1/filing-watch`, `owner/v1/financials`, listing
//  watch and listed-earnings archive) and bundled history. SwiftUI part: `EarningsCalendarView`
//  (month grid of upcoming and reported events) and `ReportingEventPage` (the page a reporting
//  reminder opens).
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/tools.md
//

import Foundation

/// The calendar's saved page state (scene storage): scope filter ("all", "following", a ticker
/// or `portfolio:<id>`), month, upcoming vs. reported, and the selected report day.
struct EarningsCalendarPage: Codable, Equatable {
    var filter: String = "all"
    var month: Date
    var upcoming: Bool
    var reportedDay: Date? = nil

    /// Covered companies for the filter. Portfolio filters return none here; they are resolved by
    /// `EarningsCalendarPortfolioScope`.
    func companies(covered: [ResearchCompany], following: [ResearchCompany]) -> [ResearchCompany] {
        if filter == "all" { return covered }
        if filter == "following" {
            let issuers = Set(following.map(\.cik))
            return covered.filter { issuers.contains($0.cik) }
        }
        // A portfolio scope is resolved separately against the local book; never read as a ticker.
        if portfolioID != nil { return [] }
        return covered.filter { $0.symbol == filter }
    }

    /// Portfolio scopes are stored as `portfolio:<book id>`, a prefix no ticker can have, so saved
    /// ticker, All and Following selections keep their meaning.
    static let portfolioPrefix = "portfolio:"
    static func portfolioFilter(_ id: String) -> String { portfolioPrefix + id }
    var portfolioID: String? {
        guard filter.hasPrefix(Self.portfolioPrefix), filter.count > Self.portfolioPrefix.count else { return nil }
        return String(filter.dropFirst(Self.portfolioPrefix.count))
    }
}

/// A locally saved portfolio as the calendar needs it: its id, name and held tickers.
struct CalendarPortfolio: Equatable, Identifiable {
    let id: String
    let name: String
    let symbols: [String]
    var exactListings: [SECListing] = []
}

/// A calendar opened for one or more saved portfolios (from the portfolio screen). Each book is
/// resolved separately, then the companies are merged without duplicates.
struct EarningsCalendarManualScope {
    let name: String
    let portfolios: [CalendarPortfolio]

    func resolve(directory: [ResearchCompany], covered: [ResearchCompany], exactCoverage: [SECListing], sample: Bool) -> EarningsCalendarPortfolioScope {
        if sample { return .init(state: .sample, companies: [], uncovered: [], unknown: []) }
        let members = portfolios.filter { !$0.symbols.isEmpty }
        guard !members.isEmpty else { return .init(state: .empty(name: name), companies: [], uncovered: [], unknown: []) }
        // Resolve each book separately so an exact listing cannot reinterpret a same-ticker holding in another book.
        let scopes = members.map { book in
            EarningsCalendarPortfolioScope.resolve(id: book.id, portfolios: [book], directory: directory, covered: covered,
                                                    sample: false, exactCoverage: exactCoverage)
        }
        var seen = Set<PrivateWatchlistSelection.CompanyID>()
        let companies = scopes.flatMap(\.companies).filter { seen.insert(.init($0)).inserted }
        return .init(state: .ready(name: name), companies: companies, uncovered: Set(scopes.flatMap(\.uncovered)).sorted(),
                     unknown: Set(scopes.flatMap(\.unknown)).sorted())
    }
}

/// Which covered companies a named portfolio puts in the calendar. Holdings bind to the validated
/// directory by exact ticker, then to calendar coverage by SEC issuer, so a holding in either share
/// class finds the issuer's events. Nothing widens silently: an unusable book lists nothing.
struct EarningsCalendarPortfolioScope: Equatable {
    enum State: Equatable {
        case ready(name: String)
        case empty(name: String)
        /// The saved book id is gone (removed, or another device's book).
        case missing
        /// The local portfolio file couldn't be read.
        case unreadable
        /// Still reading the local file; nothing listed meanwhile.
        case loading
        /// Private holdings never scope the fictional sample calendar.
        case sample
    }

    let state: State
    /// Covered calendar companies held by the book, in covered order.
    let companies: [ResearchCompany]
    /// Held tickers in the directory whose issuer has no calendar coverage.
    let uncovered: [String]
    /// Held tickers that aren't exactly one listing in the validated directory.
    let unknown: [String]

    static func resolve(id: String, portfolios: [CalendarPortfolio]?, loading: Bool = false, directory: [ResearchCompany],
                        covered: [ResearchCompany], sample: Bool, exactCoverage: [SECListing] = []) -> Self {
        if sample { return .init(state: .sample, companies: [], uncovered: [], unknown: []) }
        if loading { return .init(state: .loading, companies: [], uncovered: [], unknown: []) }
        guard let portfolios else { return .init(state: .unreadable, companies: [], uncovered: [], unknown: []) }
        guard let book = portfolios.first(where: { $0.id == id }) else { return .init(state: .missing, companies: [], uncovered: [], unknown: []) }
        var seen = Set<String>()
        let held = book.symbols.filter { seen.insert($0).inserted }
        guard !held.isEmpty else { return .init(state: .empty(name: book.name), companies: [], uncovered: [], unknown: []) }
        var issuers = Set<String>(), uncovered: [String] = [], unknown: [String] = []
        var heldListings: [ResearchCompany] = []
        let coveredIssuers = Set(covered.map(\.cik))
        for symbol in held {
            if let exact = book.exactListings.first(where: { $0.symbol == symbol }), exactCoverage.contains(where: { $0.id == exact.id }) {
                heldListings.append(ResearchCompany(symbol: exact.symbol, name: exact.name, cik: exact.cik))
                continue
            }
            let exact = book.exactListings.first { $0.symbol == symbol }
            let listings = directory.filter { $0.symbol == symbol && (exact == nil || exact?.cik == $0.cik) }
            guard listings.count == 1, !listings[0].cik.isEmpty else { unknown.append(symbol); continue }
            let cik = listings[0].cik
            if coveredIssuers.contains(cik) { issuers.insert(cik) } else { uncovered.append(symbol) }
        }
        return .init(state: .ready(name: book.name), companies: covered.filter { issuers.contains($0.cik) } + heldListings,
                     uncovered: uncovered.sorted(), unknown: unknown.sorted())
    }

    /// A short, honest explanation when the scope lists nothing, or nil.
    var emptyMessage: String? {
        switch state {
        case .loading: return nil
        case .sample: return "Portfolio scopes use your own holdings, so they aren't used in the sample calendar."
        case .unreadable: return "Saved portfolios couldn't be read on this device, so this scope can't be applied."
        case .missing: return "This portfolio is no longer saved on this device."
        case .empty(let name): return "\(name) has no holdings yet."
        case .ready(let name):
            guard companies.isEmpty else { return nil }
            return "None of \(name)'s holdings have calendar coverage."
        }
    }

    /// e.g. "Without calendar coverage: SPY, VOO."
    var coverageNote: String? {
        let outside = (uncovered + unknown).sorted()
        guard !outside.isEmpty else { return nil }
        return "Without calendar coverage: \(outside.joined(separator: ", "))."
    }

    /// One row per event even when several held share classes reach the same issuer.
    static func scoped(_ events: [EarningsCalendarEvent], to companies: [ResearchCompany]) -> [EarningsCalendarEvent] {
        let symbols = Set(companies.map(\.symbol))
        var ids = Set<String>()
        return events.filter { symbols.contains($0.symbol) && ids.insert($0.id).inserted }
    }
}

/// The holdings of the linked accounts in view, as the calendar needs them. Built by Portfolio from exact,
/// already validated identities and passed in memory only: no account ID, name, amount or position is saved
/// in calendar preferences. Events bind by SEC issuer, so either held share class finds the issuer's dates.
struct EarningsCalendarLinkedScope: Equatable, Hashable {
    enum Selection: Equatable {
        case all
        case account(String)

        func accounts(in all: [BrokeragePortfolioReceipt.Account]) -> [BrokeragePortfolioReceipt.Account] {
            switch self {
            case .all: all
            case .account(let id): all.filter { $0.id == id }
            }
        }
    }

    /// "All linked accounts" or the selected account's name, shown on screen only.
    let title: String
    /// Directory companies held, bound by exact ticker and issuer.
    let held: [ResearchCompany]
    /// Wider held listings matched to both the ticker and venue of a known issuer.
    let listings: [SECListing]
    /// Held tickers with no supported identity (including funds, other currencies and ambiguous positions).
    let unbound: [String]
    let accounts: Int
    let unreadableAccounts: Int
    let emptyAccounts: Int

    /// Covered calendar companies whose issuer is held, in covered order.
    func companies(covered: [ResearchCompany]) -> [ResearchCompany] {
        let issuers = Set(held.map(\.cik))
        return covered.filter { issuers.contains($0.cik) }
    }

    func includes(_ listing: SECListing) -> Bool {
        listings.contains { $0.id == listing.id }
            || held.contains { $0.symbol == listing.symbol && $0.cik == listing.cik }
    }

    /// Held companies whose issuer has no calendar coverage.
    func uncovered(covered: [ResearchCompany]) -> [String] {
        let issuers = Set(covered.map(\.cik))
        return held.filter { !issuers.contains($0.cik) }.map(\.symbol)
    }

    /// e.g. "Without calendar coverage: PLTR, SPY."
    func coverageNote(covered: [ResearchCompany]) -> String? {
        let wider = listings.filter { listing in
            !covered.contains { $0.symbol == listing.symbol && $0.cik == listing.cik }
        }.map(\.symbol)
        let outside = Set(uncovered(covered: covered) + wider + unbound).sorted()
        return outside.isEmpty ? nil : "Without calendar coverage: \(outside.joined(separator: ", "))."
    }

    /// Accounts that couldn't contribute, stated rather than hidden.
    var accountNote: String? {
        guard unreadableAccounts > 0, unreadableAccounts < accounts else { return nil }
        return unreadableAccounts == 1 ? "1 account couldn’t be read, so its holdings aren’t included."
            : "\(unreadableAccounts) accounts couldn’t be read, so their holdings aren’t included."
    }

    /// Why nothing can be listed, or nil when covered companies are in scope.
    func emptyMessage(covered: [ResearchCompany], sample: Bool) -> String? {
        if sample { return "Linked holdings don’t scope the fictional sample calendar." }
        if accounts == 0 { return "The selected brokerage account is unavailable." }
        if unreadableAccounts == accounts {
            return accounts == 1 ? "This account couldn’t be read, so no holdings are in scope."
                : "These accounts couldn’t be read, so no holdings are in scope."
        }
        if emptyAccounts == accounts - unreadableAccounts {
            return accounts == 1 ? "This account has no holdings." : "The readable accounts have no holdings."
        }
        let coveredWider = covered.contains { issue in listings.contains { $0.cik == issue.cik && $0.symbol == issue.symbol } }
        if companies(covered: covered).isEmpty && !coveredWider { return "None of these holdings have calendar coverage yet." }
        return nil
    }
}

/// An upcoming declared cash distribution for a held issuer, from that issuer's own source. Per-share or per-ADS
/// amounts only: Kea never computes portfolio cash or entitlement.
struct EarningsCalendarDividend: Identifiable, Equatable {
    enum Unit: String { case perADS = "per ADS", perShare = "per share" }

    /// One source's state for this read.
    enum SourceState: Equatable {
        case checked(at: String)
        case stale(at: String)
        case unavailable
        case failed
    }

    static let tsm = ResearchCompany(symbol: "TSM", name: "TSMC", cik: "0001046179")
    static let nvidia = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")

    let id: String
    let company: ResearchCompany
    let amount: Decimal
    let currency: String
    let estimated: Bool
    let unit: Unit
    let recordDay: String
    let paymentDay: String
    let exDividendDay: String?
    let publishedAt: String?
    let stale: Bool
    let source: URL

    /// Held companies with an exact dividend source: TSM's NYSE ADS and NVIDIA common stock, by ticker and issuer.
    static func supported(_ held: [ResearchCompany]) -> [ResearchCompany] {
        [tsm, nvidia].filter { source in held.contains { $0.symbol == source.symbol && $0.cik == source.cik } }
    }

    /// Held tickers without a dividend source in Kea.
    static func uncovered(_ held: [ResearchCompany]) -> [String] {
        let covered = supported(held)
        return Array(Set(held.filter { issue in !covered.contains { $0.symbol == issue.symbol && $0.cik == issue.cik } }.map(\.symbol))).sorted()
    }

    private static func upcoming(_ day: String, today: Date) -> Bool {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let payment = OwnerFinancialHistory.calendarDay(day) else { return false }
        return payment >= utc.startOfDay(for: today)
    }

    /// TSM ADS rows from a validated schedule: estimated USD per ADS with the issuer's record and payment dates.
    static func tsmRows(_ schedule: IssuerDividendSchedule?, company: ResearchCompany, now: Date) -> (rows: [Self], state: SourceState) {
        guard company.symbol == tsm.symbol, company.cik == tsm.cik, let schedule, (try? schedule.validate(company: company, now: now)) != nil else {
            return ([], .failed)
        }
        guard schedule.status != .unavailable, let checked = schedule.checkedAt else { return ([], .unavailable) }
        let stale = schedule.status == .stale
        let rows = schedule.payments.compactMap { payment -> Self? in
            guard let amount = payment.ads.cash, let source = payment.original, upcoming(payment.ads.paymentDate, today: now) else { return nil }
            return Self(id: "tsm-\(payment.fiscalYear)q\(payment.fiscalQuarter)", company: company, amount: amount, currency: payment.ads.currency,
                        estimated: payment.ads.estimated, unit: .perADS, recordDay: payment.ads.recordDate, paymentDay: payment.ads.paymentDate,
                        exDividendDay: payment.exDividendDate, publishedAt: nil, stale: stale, source: source)
        }
        return (rows, stale ? .stale(at: checked) : .checked(at: checked))
    }

    /// NVIDIA rows from the Financials earnings releases' verified declared distributions: USD per common share,
    /// Its published date and exhibit remain distinct from the disclosure’s acquisition time.
    static func nvidiaRows(_ history: OwnerFinancialHistory?, company: ResearchCompany, now: Date) -> (rows: [Self], state: SourceState) {
        guard company.symbol == nvidia.symbol, company.cik == nvidia.cik, let history,
              history.symbol == company.symbol, history.cik == company.cik else { return ([], .failed) }
        let distributions = (history.earningsReleases ?? []).compactMap { item in
            item.symbol == company.symbol ? item.verifiedCashDistribution(now: now) : nil
        }
        guard let checked = distributions.first?.retrievedAt else { return ([], .unavailable) }
        var seen = Set<String>()
        let rows = distributions.compactMap { paid -> Self? in
            guard upcoming(paid.paymentDay, today: now), seen.insert(paid.paymentDay).inserted else { return nil }
            return Self(id: "nvda-\(paid.paymentDay)", company: company, amount: paid.amountPerShare, currency: paid.currency, estimated: false,
                        unit: .perShare, recordDay: paid.recordDay, paymentDay: paid.paymentDay, exDividendDay: nil,
                        publishedAt: paid.publishedAt, stale: false, source: paid.exhibit)
        }
        return (rows, .checked(at: checked))
    }

    /// Upcoming rows by scheduled payment day, then company.
    static func ordered(_ rows: [Self]) -> [Self] {
        rows.sorted { ($0.paymentDay, $0.company.symbol, $0.id) < ($1.paymentDay, $1.company.symbol, $1.id) }
    }

    /// "USD 0.10 per ADS · estimated"; never a portfolio amount.
    func amountText(locale: Locale = .current) -> String {
        let value = amount.formatted(.number.precision(.fractionLength(2...8)).locale(locale))
        return "\(currency) \(value) \(unit.rawValue)\(estimated ? " · estimated" : "")"
    }
}

/// One row on the calendar: a scheduled date (sales release, call, investor event) or a reported
/// result (release, filed statement, monthly revenue), with its source and any verified figures.
struct EarningsCalendarEvent: Identifiable {
    enum Kind: String, Codable {
        case scheduled = "Scheduled", monthlySales = "Monthly sales release", earningsCall = "Earnings call", investorEvent = "Investor event"
        case release = "Earnings release", filing = "Results filed", monthlyResults = "Monthly revenue reported"

        var hasIssuerTime: Bool { self == .monthlySales || self == .earningsCall || self == .investorEvent }
        var isUpcoming: Bool { self == .scheduled || hasIssuerTime }
    }

    let id: String
    let symbol: String
    let date: Date
    let kind: Kind
    let periodEnd: String?
    let source: URL?
    var monthlyReport: OwnerFilingWatch.VerifiedMonthlyRevenue? = nil

    var fiscalPeriod: String? = nil
    var name: String? = nil
    var title: String { name ?? kind.rawValue }
    var scheduleIsCurrent = true
    var scheduleCheckedAt: Date? = nil
    var includedScheduleDay: String? = nil
    var exactListing: SECListing? = nil
    var statementFiling: SECListingDetailReceipt.Filing? = nil
    /// Verified reported revenue and/or diluted EPS from this release's own SEC exhibit.
    var result: EarningsCalendarResult? = nil
    /// Two records of this filing carried different verified figures, so none are shown.
    var resultWithheld = false
    var includedReport = false
    var filedFigures: FiledFigures? = nil
    var dilutedEPSLabel: String { exactListing != nil && kind == .release ? "GAAP diluted EPS" : "Diluted EPS" }

    private static let broadcomCIK = "0001730168"

    static let micron = SECListing(symbol: "MU", name: "MICRON TECHNOLOGY INC", cik: "0000723125", exchange: "Nasdaq")
    private static let dell = SECListing(symbol: "DELL", name: "Dell Technologies Inc.", cik: "0001571996", exchange: "NYSE")

    /// Bundled upcoming dates for wider SEC listings (Micron, Dell), used when no fresher schedule
    /// was read.
    static func widerIncludedSchedule(now: Date, for listings: [SECListing]? = nil) -> [Self] {
        let pressReleases = "https://investors.micron.com/news/press-release/2026/"
        var rows: [(listing: SECListing, id: String, date: String, kind: Kind, period: String?, name: String?, url: String)] = [
            (IssuerCalendarReceipt.analog, "adi-fy2026-q4-call", "2026-11-24T10:00:00-05:00", .earningsCall, "Fiscal 2026 Q4", nil,
             "https://investor.analog.com/events/event-details/q4-2026-analog-devices-inc-earnings-conference-call"),
            (dell, "dell-fy2027-q3-call", "2026-11-24T15:30:00-06:00", .earningsCall, "Fiscal 2027 Q3", nil,
             "https://investors.delltechnologies.com/news-events/press-releases/detail/1661/dell-technologies-to-hold-conference-call-nov-24-to-discuss-third-quarter-fiscal-2027-financial-results"),
            (micron, "mu-ubs-conference-2026", "2026-12-01T08:15:00-07:00", .investorEvent, nil, "UBS technology conference",
             pressReleases + "Micron-Announces-Participation-in-Investor-Events/default.aspx"),
            (IssuerCalendarReceipt.analog, "adi-event-30961", "2026-12-01T15:35:00-05:00", .investorEvent, nil, "UBS Global Technology and AI Conference",
             "https://investor.analog.com/events/event-details/ubs-global-technology-and-ai-conference"),
            (IssuerCalendarReceipt.mongoDB, "mdb-fy2027-q3-call", "2026-12-01T17:00:00-05:00", .earningsCall, "Fiscal 2027 Q3", nil,
             "https://investors.mongodb.com/news-releases/news-release-details/mongodb-inc-announces-date-third-quarter-fiscal-2027-earnings"),
            (micron, "mu-fy2027-q1-call", "2026-12-17T14:30:00-07:00", .earningsCall, "Fiscal first quarter", nil,
             pressReleases + "Micron-Technology-to-Report-Fiscal-First-Quarter-Results-on-December-17-2026/default.aspx"),
        ]
        let verifiedAutodesk = ResearchDate.parse("2026-11-25T13:00:00Z")!
        if now >= verifiedAutodesk || now == .distantPast {
            let events = "https://investors.autodesk.com/events/event-details/"
            rows += [
                (IssuerCalendarReceipt.autodesk, "adsk-event-36291", "2026-12-01T17:15:00Z", .investorEvent, nil,
                 "UBS Global Technology and AI Conference 2026", events + "ubs-global-technology-and-ai-conference-2026"),
                (IssuerCalendarReceipt.autodesk, "adsk-event-36296", "2026-12-09T21:25:00Z", .investorEvent, nil,
                 "Barclays 2026 Global Technology Conference", events + "barclays-2026-global-technology-conference"),
            ]
        }
        let wanted = listings.map { Set($0.map(\.id)) }
        return rows.compactMap { row -> Self? in
            guard wanted?.contains(row.listing.id) != false, let date = ResearchDate.parse(row.date), date >= now,
                  let source = URL(string: row.url) else { return nil }
            return Self(id: row.id, symbol: row.listing.symbol, date: date, kind: row.kind,
                        periodEnd: nil, source: source, fiscalPeriod: row.period, name: row.name,
                        scheduleIsCurrent: false, includedScheduleDay: row.listing.id == IssuerCalendarReceipt.autodesk.id
                            ? "2026-11-25" : "2026-11-24", exactListing: row.listing)
        }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    /// The calendar's covered companies: `priority` plus AMD, Broadcom and Microsoft when present in
    /// the directory.
    static func coveredCompanies(priority: [ResearchCompany], directory: [ResearchCompany]) -> [ResearchCompany] {
        let peers = [("AMD", "0000002488"), ("AVGO", broadcomCIK),
                     (IssuerCalendarReceipt.microsoft.symbol, IssuerCalendarReceipt.microsoft.cik)]
        return priority + peers.compactMap { symbol, cik in
            guard !priority.contains(where: { $0.symbol == symbol }) else { return nil }
            return directory.first { $0.symbol == symbol && $0.cik == cik }
        }
    }

    /// Adds Microsoft when the user follows its exact listing and it isn't already in `companies`.
    static func followedScheduleCompanies(_ companies: [ResearchCompany], exactListings: [SECListing]) -> [ResearchCompany] {
        let microsoft = IssuerCalendarReceipt.microsoft
        guard exactListings.contains(where: { $0.id == microsoft.id }),
              !companies.contains(where: { $0.symbol == microsoft.symbol && $0.cik == microsoft.cik }) else { return companies }
        return companies + [.init(symbol: microsoft.symbol, name: microsoft.name, cik: microsoft.cik)]
    }

    /// Included issuer schedules. Each source can publish revisions.
    static func issuerSchedule(companies: [ResearchCompany], now: Date) -> [Self] {
        var events: [Self] = []
        if companies.contains(where: { $0.symbol == "TSM" && $0.cik == "0001046179" }) {
            let source = URL(string: "https://investor.tsmc.com/english/financial-calendar")
            let releases = [("2026-12-10T13:30:00+08:00", "2026-11-30"), ("2027-01-08T13:30:00+08:00", "2026-12-31")]
            for (timestamp, periodEnd) in releases {
                if let date = ResearchDate.parse(timestamp), date >= now {
                    events.append(Self(id: "tsm-sales-\(timestamp)", symbol: "TSM", date: date, kind: .monthlySales,
                                       periodEnd: periodEnd, source: source))
                }
            }
        }
        if companies.contains(where: { $0.symbol == "AVGO" && $0.cik == broadcomCIK }),
           let date = ResearchDate.parse("2026-12-09T14:00:00-08:00"), date >= now {
            let source = URL(string: "https://investors.broadcom.com/news-releases/news-release-details/broadcom-inc-announce-fourth-quarter-and-fiscal-year-2026")
            events.append(Self(id: "avgo-fy2026-q4-call", symbol: "AVGO", date: date, kind: .earningsCall,
                               periodEnd: nil, source: source, fiscalPeriod: "Fourth quarter and fiscal year 2026"))
        }
        let microsoft = IssuerCalendarReceipt.microsoft
        if companies.contains(where: { $0.symbol == microsoft.symbol && $0.cik == microsoft.cik }),
           let verified = ResearchDate.parse("2026-11-25T15:33:00Z"), now >= verified || now == .distantPast,
           let date = ResearchDate.parse("2026-12-08T08:30:00-08:00"), date >= now {
            let source = IssuerCalendarReceipt.sourcesBySymbol[microsoft.symbol].flatMap(URL.init(string:))
            events.append(Self(id: "msft-annual-meeting-2026", symbol: microsoft.symbol, date: date,
                               kind: .investorEvent, periodEnd: nil, source: source, name: "Annual shareholders meeting",
                               includedScheduleDay: "2026-11-25"))
        }
        return events.sorted { $0.date < $1.date }
    }

    /// The bundled issuer schedule, marked as not current and dated to when it was bundled.
    static func includedSchedule(companies: [ResearchCompany], now: Date) -> [Self] {
        issuerSchedule(companies: companies, now: now).map { item in
            var snapshot = item
            snapshot.scheduleIsCurrent = false
            snapshot.includedScheduleDay = item.includedScheduleDay ?? "2026-11-23"
            return snapshot
        }
    }

    /// Events from a reporting-calendar receipt. Sources checked more than 24 hours ago are ignored;
    /// an event counts as current only if its source was checked within 31 minutes and the last
    /// refresh didn't fail. Old monthly-sales ids are kept so scheduled reminders still match.
    static func refreshedSchedule(_ receipt: IssuerCalendarReceipt, companies: [ResearchCompany],
                                  listings: [SECListing] = [], now: Date, refreshFailed: Bool = false) -> [Self] {
        let legacy = issuerSchedule(companies: companies, now: .distantPast)
        return receipt.events.compactMap { event in
            let listing = listings.first { $0.symbol == event.symbol && IssuerCalendarReceipt.supports($0) }
            let curated = companies.contains { $0.symbol == event.symbol && $0.cik == IssuerCalendarReceipt.issuersBySymbol[event.symbol] }
            guard listing != nil || curated,
                  let source = receipt.sources.first(where: { $0.symbol == event.symbol && $0.status != .unavailable }),
                  let checked = source.checkedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  now.timeIntervalSince(checked) <= 24 * 3600,
                  let date = OwnerFilingCheckValidator.timestamp(event.startsAt), date >= now else { return nil }
            let kind: Kind = switch event.kind {
            case .monthlySales: .monthlySales
            case .earningsCall: .earningsCall
            case .investorEvent: .investorEvent
            }
            // A reminder scheduled by an older build keeps its identity when an issuer moves its time.
            let legacyID = kind == .monthlySales ? legacy.first(where: { $0.periodEnd == event.periodEnd })?.id : nil
            return Self(id: legacyID ?? event.id, symbol: event.symbol, date: date, kind: kind,
                        periodEnd: event.periodEnd, source: event.sourceUrl, fiscalPeriod: event.fiscalPeriod, name: event.name,
                        scheduleIsCurrent: source.status == .checked && !refreshFailed && now.timeIntervalSince(checked) < 31 * 60,
                        scheduleCheckedAt: checked, exactListing: listing)
        }
    }

    /// Verified wider-listing events from the receipt, plus bundled dates for issuers the receipt has
    /// no usable source for.
    static func widerSchedule(_ receipt: IssuerCalendarReceipt?, now: Date, for listings: [SECListing]? = nil,
                              refreshFailed: Bool = false) -> [Self] {
        let included = widerIncludedSchedule(now: now, for: listings)
        guard let receipt else { return included }
        let verified = refreshedSchedule(receipt, companies: [], listings: listings ?? IssuerCalendarReceipt.listedIssuers,
                                         now: now, refreshFailed: refreshFailed)
        let usable = Set(receipt.sources.filter { source in
            source.status != .unavailable && source.checkedAt.flatMap { OwnerFilingCheckValidator.timestamp($0) }
                .map { now.timeIntervalSince($0) <= 24 * 3600 } == true
        }.map(\.symbol))
        return (verified + included.filter { !usable.contains($0.symbol) }).sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    /// The month-end a TSMC monthly-sales reminder id refers to.
    static func monthlyPeriod(reminderID: String, company: ResearchCompany) -> String? {
        guard company.symbol == "TSM", company.cik == IssuerCalendarReceipt.issuersBySymbol["TSM"] else { return nil }
        if let legacy = issuerSchedule(companies: [company], now: .distantPast).first(where: { $0.id == reminderID }) {
            return legacy.periodEnd
        }
        let prefix = "tsm-sales-"
        guard reminderID.hasPrefix(prefix) else { return nil }
        let period = String(reminderID.dropFirst(prefix.count))
        return period.count == 10 && OwnerFilingCheckValidator.timestamp(period, dateAllowed: true) != nil ? period : nil
    }

    /// TSMC monthly revenue reports from the filing monitor, one per event.
    static func monthlyResults(_ watch: OwnerFilingWatch?, companies: [ResearchCompany], now: Date) -> [Self] {
        guard let watch, companies.contains(where: { $0.symbol == "TSM" && $0.cik == "0001046179" }) else { return [] }
        let retained = watch.retainedMonthlyItem(now: now).map { [$0] } ?? []
        var seen = Set<String>()
        return (retained + watch.items).compactMap { item in
            guard let report = item.verifiedMonthlyRevenue(now: now),
                  let published = ResearchDate.parse(item.publishedAt), published <= now,
                  seen.insert(report.eventID).inserted else { return nil }
            return Self(id: report.eventID, symbol: "TSM", date: published, kind: .monthlyResults,
                        periodEnd: report.currentEnd, source: report.filing, monthlyReport: report)
        }
    }

    /// The filing monitor and the archived releases in each company's financial history are already
    /// validated against the connected directory. One event per filing; its verified result (if any)
    /// comes only from that filing's own exhibit, and records that disagree about it show no figures.
    static func releases(_ watch: OwnerFilingWatch?, archived: [OwnerFilingWatch.Item] = [], bundled: [OwnerFilingWatch.Item] = [],
                         companies: [ResearchCompany], now: Date) -> [Self] {
        let companiesBySymbol = Dictionary(uniqueKeysWithValues: companies.map { ($0.symbol, $0.cik) })
        var order: [String] = []
        var records: [String: [(item: OwnerFilingWatch.Item, included: Bool)]] = [:]
        let checked = ((watch?.items ?? []) + archived).map { (item: $0, included: false) }
        for entry in checked + bundled.map({ (item: $0, included: true) }) {
            let item = entry.item
            guard let cik = companiesBySymbol[item.symbol], item.eventId.hasPrefix("sec:\(cik):") else { continue }
            if records[item.eventId] == nil { order.append(item.eventId) }
            records[item.eventId, default: []].append(entry)
        }
        return order.compactMap { id in
            guard let candidates = records[id], let item = candidates.first?.item,
                  let date = ResearchDate.parse(item.publishedAt), date <= now else { return nil }
            // Same filing seen twice must agree on its identity before any figure is shown.
            let sameFiling = candidates.allSatisfy { entry in
                let candidate = entry.item
                return candidate.symbol == item.symbol && candidate.form == item.form && candidate.sourceUrl == item.sourceUrl
                    && candidate.publishedAt.prefix(10) == item.publishedAt.prefix(10)
            }
            let results = candidates.compactMap { entry in
                EarningsCalendarResult.from(entry.item, now: now).map { (result: $0, included: entry.included) }
            }
            let result = sameFiling ? EarningsCalendarResult.reconcile(results.map(\.result)) : nil
            let included = result.map { resolved in
                !results.contains { !$0.included && $0.result == resolved }
            } ?? candidates.allSatisfy(\.included)
            guard result != nil || candidates.contains(where: { $0.item.noticeKind == .earningsRelease || $0.item.verifiedRevenue(now: now) != nil }),
                  let url = URL(string: item.sourceUrl) ?? result?.exhibit, url.scheme == "https", url.host == "www.sec.gov" else {
                return nil
            }
            return Self(id: id, symbol: item.symbol, date: date, kind: .release, periodEnd: result?.periodEnd,
                        source: url, result: result, resultWithheld: result == nil && !results.isEmpty, includedReport: included)
        }
    }

    /// Each reporting date is the actual SEC filing date. A 10-Q does not imply a call or release.
    static func filings(_ history: OwnerFinancialHistory, for company: ResearchCompany) -> [Self] {
        guard history.symbol == company.symbol, history.cik == company.cik,
              let metric = history.metrics.first(where: { $0.id == .revenue && $0.status == .available }) else { return [] }
        return (metric.annual + metric.quarterly).compactMap { point in
            guard let date = ResearchDate.parse(point.filedAt), let url = URL(string: point.filingUrl) else { return nil }
            return Self(id: "sec:\(company.cik):\(point.accession)", symbol: company.symbol, date: date, kind: .filing,
                        periodEnd: point.periodEnd, source: url)
        }
    }

    static func filedResults(_ filing: OwnerTSMQuarterReport?, now: Date = Date()) -> [Self] {
        guard let filing else { return [] }
        return filing.verifiedReports(now: now).compactMap { report in
            guard let date = ResearchDate.parse(report.filedAt), let source = URL(string: report.exhibitUrl) else { return nil }
            let result: EarningsCalendarResult?
            if let eps = report.verifiedDilutedEPS, let hash = report.dilutedEps?.sourceSha256,
               let current = report.current.amount, let prior = report.prior.amount, let growth = report.yearOverYear {
                result = .pair(revenue: .init(current: .init(periodEnd: report.current.periodEnd, amountMillions: current / 1_000_000),
                                             prior: .init(periodEnd: report.prior.periodEnd, amountMillions: prior / 1_000_000),
                                             changePercent: growth * 100, currency: report.currency, exhibit: source, sourceSHA256: hash), eps: eps)
            } else {
                result = nil
            }
            return Self(id: "sec:\(filing.cik):\(report.accession)", symbol: filing.symbol, date: date,
                        kind: .filing, periodEnd: report.current.periodEnd,
                        source: result == nil ? source : URL(string: report.filingUrl), result: result)
        }
    }

    /// De-duplicates by id and sorts newest first.
    static func merge(releases: [Self], filings: [Self]) -> [Self] {
        var seen = Set<String>()
        return (releases + filings).filter { seen.insert($0.id).inserted }.sorted { lhs, rhs in
            lhs.date == rhs.date ? lhs.id < rhs.id : lhs.date > rhs.date
        }
    }

    /// A statement can lead Last reported while its exact same-quarter earnings exhibit stays available.
    static func companionRelease(for statement: Self, in reports: [OwnerFilingWatch.Item], now: Date) -> Self? {
        guard statement.kind == .filing, statement.fiscalPeriod == "Fiscal quarter", let end = statement.periodEnd,
              let listing = statement.exactListing, listing.symbol == statement.symbol else { return nil }
        let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
        let matchingIDs = Set(reports.filter { $0.verifiedRevenue(now: now)?.current.periodEnd == end }.map(\.eventId))
        let matching = reports.filter { matchingIDs.contains($0.eventId) }
        let latest = releases(nil, archived: matching, companies: [company], now: now)
            .max { ($0.date, $0.id) < ($1.date, $1.id) }
        guard let latest, latest.result?.revenue?.current.periodEnd == end else { return nil }
        return latest
    }

    /// Every reported result for `companies`: releases from the monitor, archive and bundled
    /// history, monthly revenue, and filed statements.
    static func reports(_ watch: OwnerFilingWatch? = nil, archived: [OwnerFilingWatch.Item] = [], filings: [Self] = [],
                        companies: [ResearchCompany], now: Date) -> [Self] {
        let bundled = companies.flatMap { IncludedFinancialHistory.recent(for: $0)?.earningsReleases ?? [] }
        let earnings = releases(watch, archived: archived, bundled: bundled, companies: companies, now: now)
        let monthly = monthlyResults(watch, companies: companies, now: now)
        let includedTSM = companies.contains { $0.symbol == "TSM" && $0.cik == "0001046179" }
            ? filedResults(IncludedFinancialHistory.tsmQuarter, now: now) : []
        let tsm = includedTSM.map { event in
            var snapshot = event
            snapshot.includedReport = true
            return snapshot
        }
        return merge(releases: monthly + earnings, filings: filings + tsm)
    }

    private static let includedFiledResults = IncludedReceiptChecks<Self?>()
    private static let includedFiledResultsReadAt = Date()

    private static func latestIncludedReport(for listing: SECListing) -> Self? {
        includedFiledResults.value(for: listing.id) {
            let now = includedFiledResultsReadAt
            let filing = includedFiledResult(for: listing, now: now)
            let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
            guard let archive = IncludedListedEarnings.newest(for: listing, after: filing?.periodEnd, now: now),
                  var laterRelease = releases(nil, archived: [archive.item], companies: [company], now: now).first else { return filing }
            laterRelease.exactListing = listing
            laterRelease.includedReport = true
            return laterRelease
        }
    }

    /// One latest included period per exact listing, dated by the original SEC filing.
    static func widerIncludedReports(now: Date, for listings: [SECListing] = IncludedListedFinancialHistory.listings,
                                     excluding companies: [ResearchCompany] = []) -> [Self] {
        guard !listings.isEmpty else { return [] }
        let covered = Set(companies.map { "\($0.cik):\($0.symbol)" })
        let selected = Set(listings.map(\.id))
        let day = exchangeDay(now)
        return IncludedListedFinancialHistory.listings.compactMap { listing -> Self? in
            guard selected.contains(listing.id), !covered.contains("\(listing.cik):\(listing.symbol)"),
                  let event = latestIncludedReport(for: listing) else { return nil }
            let published = event.filedFigures.map { $0.filedAt <= day } ?? (event.date <= now)
            return published ? event : nil
        }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    static func retainedListedReports(_ archive: ListedEarningsArchiveReceipt?, now: Date,
                                      for listings: [SECListing], excluding companies: [ResearchCompany]) -> [Self] {
        guard let archive else { return [] }
        return listedReleases(for: listings, excluding: companies, now: now, included: false) {
            archive.releases(for: $0, now: now)
        }
    }

    static func includedListedReleaseHistory(now: Date, for listings: [SECListing] = IncludedListedFinancialHistory.listings,
                                            excluding companies: [ResearchCompany]) -> [Self] {
        listedReleases(for: listings, excluding: companies, now: now, included: true) {
            IncludedListedEarnings.forListing($0, now: now)
        }
    }

    private static func listedReleases(for listings: [SECListing], excluding companies: [ResearchCompany], now: Date,
                                       included: Bool, archive: (SECListing) -> [OwnerFilingWatch.Item]) -> [Self] {
        let covered = Set(companies.map { "\($0.cik):\($0.symbol)" })
        return listings.flatMap { listing -> [Self] in
            guard !covered.contains("\(listing.cik):\(listing.symbol)") else { return [] }
            let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
            return releases(nil, archived: archive(listing), companies: [company], now: now).map { event in
                var exact = event
                exact.exactListing = listing
                exact.includedReport = included
                return exact
            }
        }
    }

    /// The latest result for each followed listing: its verified earnings exhibit, or a newer filed
    /// statement when that covers a later period.
    static func watchedListedReports(_ watch: SECListingWatchReceipt?, now: Date) -> [Self] {
        (watch?.results ?? []).compactMap { entry in
            let listing = entry.listing
            let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
            var exhibit = entry.verifiedEarningsRelease(now: now).flatMap {
                releases(nil, archived: [$0], companies: [company], now: now).first
            }
            exhibit?.exactListing = listing
            let statement = entry.filings.lazy.compactMap { filing in
                watchedStatement(for: entry, filing: filing, now: now)
            }.first
            guard let exhibit else { return statement }
            if let statement, (statement.periodEnd ?? "") > (exhibit.periodEnd ?? "") { return statement }
            return exhibit
        }
    }

    private static func watchedStatement(for entry: SECListingWatchReceipt.Entry,
                                         filing: SECListingDetailReceipt.Filing, now: Date) -> Self? {
        guard let report = entry.verifiedStatementPreview(for: filing, now: now),
              let revenue = report.metrics.first(where: { $0.id == "revenue" }), let amounts = revenue.amounts,
              let date = ResearchDate.parse(filing.filedAt), date <= now,
              let source = entry.listing.originalURL(filing.documentUrl, accession: filing.accession) else { return nil }
        let eps = report.metrics.first { $0.id == "diluted_eps" && $0.unit == "\(revenue.unit)/shares"
            && $0.accountingBasis == revenue.accountingBasis }?.amounts?.current
        return Self(id: "filed:\(entry.listing.id):\(filing.accession)", symbol: entry.listing.symbol, date: date, kind: .filing,
                    periodEnd: report.periodEnd, source: source, fiscalPeriod: report.form.hasPrefix("10-Q") ? "Fiscal quarter" : "Fiscal year",
                    exactListing: entry.listing, statementFiling: filing,
                    filedFigures: .init(filedAt: filing.filedAt, label: revenue.displayLabel, revenue: amounts.current, currency: revenue.unit,
                                        changePercent: amounts.prior > 0 ? (amounts.current - amounts.prior) / amounts.prior * 100 : nil,
                                        dilutedEPS: eps, basis: revenue.accountingBasis))
    }

    /// The latest report per listing across checked and bundled results.
    static func newerListedReports(checked: [Self], included: [Self]) -> [Self] {
        var latest: [String: Self] = [:]
        for candidate in included + checked {
            guard let listing = candidate.exactListing else { continue }
            if let previous = latest[listing.id], (candidate.periodEnd ?? "", candidate.date) < (previous.periodEnd ?? "", previous.date) {
                continue
            }
            latest[listing.id] = candidate
        }
        return merge(releases: [], filings: Array(latest.values))
    }

    /// Keep earlier quarters on the months in which they were filed. On a repeated quarter, prefer
    /// the original earnings exhibit over a statement preview, while keeping the full fiscal year distinct.
    static func listedCalendarHistory(checked: [Self], included: [Self]) -> [Self] {
        var reports: [String: Self] = [:]
        for candidate in included + checked {
            guard let listing = candidate.exactListing, !candidate.kind.isUpcoming else { continue }
            let interval = candidate.fiscalPeriod == "Fiscal year" ? "annual" : "quarterly"
            let key = "\(listing.id)|\(interval)|\(candidate.periodEnd ?? candidate.id)"
            if let previous = reports[key] {
                let previousExhibit = previous.result != nil && previous.kind == .release
                let candidateExhibit = candidate.result != nil && candidate.kind == .release
                if previousExhibit && !candidateExhibit { continue }
                if previousExhibit == candidateExhibit && previous.date > candidate.date { continue }
            }
            reports[key] = candidate
        }
        return merge(releases: [], filings: Array(reports.values))
    }

    /// The New York calendar day of `date`, as "yyyy-MM-dd".
    static func exchangeDay(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "America/New_York")!)
            .year().month().day().dateSeparator(.dash))
    }

    static func includedFiledResult(for listing: SECListing, endingOn: String? = nil, now: Date) -> Self? {
        guard let receipt = IncludedListedFinancialHistory.history(for: listing) else { return nil }
        return latestFiledResult(receipt, endingOn: endingOn, now: now) { period in
            IncludedReportedScreens.facts(for: listing, period: period)
                .first(where: { $0.metric == .revenueGrowth })?.result
        }
    }

    static func latestFiledResult(_ receipt: SECListingDetailReceipt, endingOn: String? = nil, now: Date,
                                  growth: (ReportedScreenPeriod) -> ReportedStockScreenReceipt.Result?) -> Self? {
        let listing = receipt.listing
        guard (try? receipt.validate(expected: listing, now: now)) != nil else { return nil }
        let exchangeDay = exchangeDay(now)
        let levels: [(ReportedScreenPeriod, [SECListingDetailReceipt.Metric])] = [
            (.quarterly, receipt.validatedQuarterlyMetrics(now: now)), (.annual, receipt.annualMetrics),
        ]
        let events = levels.compactMap { period, metrics -> Self? in
            guard let revenue = metrics.first(where: { $0.id == OwnerFinancialHistory.Metric.ID.revenue.rawValue }),
                  let point = revenue.points.filter({ $0.filedAt <= exchangeDay && !$0.form.hasSuffix("/A")
                      && (endingOn == nil || $0.periodEnd == endingOn) }).max(by: {
                      ($0.periodEnd, $0.filedAt, $0.accession) < ($1.periodEnd, $1.filedAt, $1.accession)
                  }), let amount = Decimal(string: point.value, locale: Locale(identifier: "en_US_POSIX")),
                  amount > 0, let date = ResearchDate.parse(point.filedAt) else { return nil }
            let filing = receipt.filings.first { $0.accession == point.accession && $0.filedAt == point.filedAt && $0.form == point.form }
            let sourceText = point.form == "6-K" ? point.filingUrl : filing?.documentUrl ?? point.filingUrl
            guard let source = listing.originalURL(sourceText, accession: point.accession) else { return nil }
            let screenedChange = growth(period).flatMap { candidate -> Decimal? in
                guard candidate.listing.id == listing.id, candidate.accession == point.accession,
                      candidate.filedAt == point.filedAt, candidate.form == point.form,
                      candidate.periodStart == point.periodStart, candidate.periodEnd == point.periodEnd,
                      candidate.unit == revenue.unit, candidate.basis == revenue.accountingBasis,
                      candidate.revenueConcept == revenue.revenueConcept, candidate.revenueNetOfInterest == revenue.revenueNetOfInterest,
                      candidate.reportedRevenue == amount else { return nil }
                return candidate.signedRate
            }
            // The foreign interim receipt already bound each column to the same original 6-K.
            let interimPrior = receipt.priorInterimColumn(for: point, in: revenue)?.decimal
            let change = screenedChange ?? interimPrior.flatMap { $0 > 0 ? (amount - $0) / $0 * 100 : nil }
            let eps = metrics.first(where: { $0.id == OwnerFinancialHistory.Metric.ID.dilutedEPS.rawValue
                && $0.unit == "\(revenue.unit)/shares" && $0.accountingBasis == revenue.accountingBasis })?
                .points.first { $0.accession == point.accession && $0.periodStart == point.periodStart && $0.periodEnd == point.periodEnd }
                .flatMap { Decimal(string: $0.value, locale: Locale(identifier: "en_US_POSIX")) }
            return Self(id: "filed:\(listing.id):\(point.accession)", symbol: listing.symbol, date: date, kind: .filing,
                        periodEnd: point.periodEnd, source: source, fiscalPeriod: period == .quarterly ? "Fiscal quarter" : "Fiscal year",
                        exactListing: listing, includedReport: true,
                        filedFigures: .init(filedAt: point.filedAt, label: revenue.displayLabel, revenue: amount, currency: revenue.unit,
                                            changePercent: change, dilutedEPS: eps, basis: revenue.accountingBasis))
        }
        return events.max { ($0.periodEnd ?? "", $0.date) < ($1.periodEnd ?? "", $1.date) }
    }

    struct FiledFigures {
        let filedAt: String
        let label: String
        let revenue: Decimal
        let currency: String
        let changePercent: Decimal?
        let dilutedEPS: Decimal?
        let basis: String

        func summaryParts(locale: Locale) -> [EarningsSummaryPart] {
            let amount = EarningsCalendarResult.revenueText(revenue / 1_000_000, currency: currency, locale: locale)
            return [.init("\(label) \(amount)")] + detailParts(locale: locale)
        }

        func summary(locale: Locale) -> String {
            summaryParts(locale: locale).map(\.text).joined(separator: " · ")
        }

        func detailParts(locale: Locale) -> [EarningsSummaryPart] {
            var items: [EarningsSummaryPart] = []
            if let changePercent {
                items.append(.init(EarningsCalendarResult.percentText(changePercent, locale: locale),
                                   percent: changePercent, suffix: " YoY"))
            }
            if let dilutedEPS {
                let amount = dilutedEPS.formatted(.number.precision(.fractionLength(2...4)).locale(locale))
                items.append(.init("\(basis) diluted EPS \(amount) \(currency)"))
            }
            return items
        }
    }

    /// Events in one month, upcoming ascending or reported descending, optionally for one ticker.
    static func inMonth(_ events: [Self], month: Date, symbol: String?, upcoming: Bool, calendar: Calendar) -> [Self] {
        events.filter {
            $0.kind.isUpcoming == upcoming && (symbol == nil || $0.symbol == symbol)
                && calendar.isDate($0.date, equalTo: month, toGranularity: .month)
        }.sorted { lhs, rhs in
            if lhs.date == rhs.date { return (lhs.symbol, lhs.id) < (rhs.symbol, rhs.id) }
            return upcoming ? lhs.date < rhs.date : lhs.date > rhs.date
        }
    }

    static func reportDays(_ events: [Self], calendar: Calendar) -> [Date] {
        Set(events.lazy.filter { !$0.kind.isUpcoming }.map { calendar.startOfDay(for: $0.date) }).sorted(by: >)
    }

    /// Events on the selected day; all events if nothing is selected or that day is empty.
    static func onReportDay(_ selection: Date?, in events: [Self], calendar: Calendar) -> [Self] {
        guard let selection else { return events }
        let scoped = events.filter { calendar.isDate($0.date, inSameDayAs: selection) }
        return scoped.isEmpty ? events : scoped
    }

    struct DayGroup: Identifiable {
        let day: Date
        var events: [EarningsCalendarEvent]
        var id: Date { day }
    }

    /// The caller supplies the display order. Preserve it within each day as well.
    static func dayGroups(_ events: [Self], calendar: Calendar) -> [DayGroup] {
        var groups: [DayGroup] = []
        var indexByDay: [Date: Int] = [:]
        for event in events {
            let day = calendar.startOfDay(for: event.date)
            if let index = indexByDay[day] {
                groups[index].events.append(event)
            } else {
                indexByDay[day] = groups.count
                groups.append(.init(day: day, events: [event]))
            }
        }
        return groups
    }

    /// Fictional sample events for up to 8 companies, one upcoming and one reported each.
    static func examples(companies: [ResearchCompany], today: Date, calendar: Calendar) -> [Self] {
        companies.prefix(8).enumerated().flatMap { index, company in
            [2 + index * 4, -3 - index * 6].compactMap { day in
                guard let date = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: today)) else { return nil }
                return Self(id: "sample-\(company.symbol)-\(day)", symbol: company.symbol, date: date,
                            kind: day > 0 ? .scheduled : .release, periodEnd: nil, source: nil)
            }
        }
    }
}

/// A release's verified result: reported revenue and/or diluted EPS read from one SEC earnings exhibit.
struct EarningsSummaryPart: Hashable {
    let figure: String
    let percent: Decimal?
    let suffix: String

    init(_ figure: String, percent: Decimal? = nil, suffix: String = "") {
        self.figure = figure
        self.percent = percent
        self.suffix = suffix
    }

    var text: String { figure + suffix }
}

extension EarningsCalendarResult {
    // MARK: Text

    static func revenueText(_ amountMillions: Decimal, currency: String?, locale: Locale) -> String {
        guard let currency else {
            return "\(amountMillions.formatted(.number.precision(.fractionLength(0...1)).locale(locale)))M reported"
        }
        if amountMillions >= 1000 {
            return "\(currency) \((amountMillions / 1000).formatted(.number.precision(.fractionLength(0...2)).locale(locale)))B"
        }
        return "\(currency) \(amountMillions.formatted(.number.precision(.fractionLength(0...1)).locale(locale)))M"
    }

    static func epsText(_ amount: Decimal, currency: String?, locale: Locale) -> String {
        let number = amount.formatted(.number.precision(.fractionLength(2...4)).locale(locale))
        return currency.map { "\($0) \(number)" } ?? "\(number) reported"
    }

    static func percentText(_ percent: Decimal, locale: Locale) -> String {
        let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
        let text = (percent / 100).formatted(style)
        return percent > 0 && text != Decimal.zero.formatted(style) ? "+" + text : text
    }

    /// The terse row line, e.g. "Revenue USD 57.01B, +62.5% YoY · Diluted EPS USD 1.30".
    func summaryParts(locale: Locale, dilutedEPSLabel: String = "Diluted EPS") -> [EarningsSummaryPart] {
        var parts: [EarningsSummaryPart] = []
        if let revenue {
            parts.append(.init("Revenue \(Self.revenueText(revenue.current.amountMillions, currency: revenue.currency, locale: locale)), "))
            parts.append(.init(Self.percentText(revenue.changePercent, locale: locale), percent: revenue.changePercent, suffix: " YoY"))
        }
        if let eps {
            let separator = parts.isEmpty ? "" : " · "
            parts.append(.init("\(separator)\(dilutedEPSLabel) \(Self.epsText(eps.current.amount, currency: eps.currency, locale: locale))"))
        }
        return parts
    }

    func summary(locale: Locale, dilutedEPSLabel: String = "Diluted EPS") -> String {
        summaryParts(locale: locale, dilutedEPSLabel: dilutedEPSLabel).map(\.text).joined()
    }
}

#if canImport(UIKit)
import SwiftUI

/// One choice in the scope panel.
private struct CalendarScopeOption: Identifiable {
    let id: String
    let title: String
    var detail: String? = nil

    static let all = Self(id: "all", title: "All covered companies")
    static let following = Self(id: "following", title: "Following")
}

/// Sheet for choosing which companies the calendar shows.
private struct CalendarScopePanel: View {
    let selected: String
    let defaults: [CalendarScopeOption]
    let portfolios: [CalendarScopeOption]
    let companies: [CalendarScopeOption]
    let close: () -> Void
    let select: (String) -> Void
    @State private var query = ""

    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [CalendarScopeOption] {
        guard !search.isEmpty else { return companies }
        let ticker = search.uppercased()
        func rank(_ option: CalendarScopeOption) -> Int {
            if option.title == ticker { return 0 }
            return option.title.hasPrefix(ticker) ? 1 : 2
        }
        return companies.filter { $0.title.localizedStandardContains(search) || $0.detail?.localizedStandardContains(search) == true }
            .sorted { (rank($0), $0.title, $0.id) < (rank($1), $1.title, $1.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            KeaPanelBar(title: "Calendar scope", close: close)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted).accessibilityHidden(true)
                TextField("Search ticker or company", text: $query)
                    .font(.kea(.body)).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityIdentifier("calendar.scope.search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 20).padding(.vertical, 12).readableWidth()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if search.isEmpty {
                        ForEach(defaults) { option in row(option) }
                        if !portfolios.isEmpty {
                            SectionHeader(title: "Portfolios").padding(.top, 18)
                            ForEach(portfolios) { option in row(option) }
                        }
                        if !companies.isEmpty { SectionHeader(title: "Companies").padding(.top, 18) }
                    }
                    ForEach(matches) { option in row(option) }
                    if !search.isEmpty && matches.isEmpty {
                        Text("No covered companies match this search.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            .padding(.vertical, 16)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 24).readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Palette.ink)
    }

    @ViewBuilder private func row(_ option: CalendarScopeOption) -> some View {
        Button {
            select(option.id)
            close()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.title).font(.kea(.subheadline, weight: .semibold))
                    if let detail = option.detail {
                        Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selected == option.id {
                    Image(systemName: "checkmark").foregroundStyle(Palette.focus).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 48, alignment: .leading).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(selected == option.id ? .isSelected : [])
        .accessibilityIdentifier("calendar.scope.option.\(option.id)")
        Hairline()
    }
}

extension EarningsSummaryPart {
    var styled: Text {
        guard let percent else { return Text(text) }
        return Text(figure).foregroundStyle(ChangeTint.forPercent(percent)) + Text(suffix)
    }
}

extension Array where Element == EarningsSummaryPart {
    func styledSummary(separatedBy separator: String = "") -> Text {
        guard let first else { return Text("") }
        return dropFirst().reduce(first.styled) { $0 + Text(separator) + $1.styled }
    }
}

/// The calendar screen. Reads run as separate `.task`s keyed by request (reported results,
/// bundled reports, schedule, listed archive, dividends), so changing scope or session cancels
/// stale reads. Pull to refresh re-reads everything.
struct EarningsCalendarView: View {
    /// Account scope stays in memory. Its holdings always come from the current private brokerage read.
    var linkedSelection: EarningsCalendarLinkedScope.Selection? = nil
    /// The manual portfolio the reader opened. It does not change the general calendar’s filter.
    var manual: EarningsCalendarManualScope? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var today = Date()
    @SceneStorage("kea.calendar.live.page.v1") private var livePage = Data()
    @SceneStorage("kea.calendar.sample.page.v1") private var samplePage = Data()
    @State private var scopedPage = EarningsCalendarPage(month: .now, upcoming: true)
    @State private var pickedScopedMonth = false
    @State private var brokerageRefreshFailed = false
    @State private var refreshingCalendar = false
    @State private var choosingScope = false
    @State private var coveringCalendar = false
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()
    @AppStorage(IncludedListingWatchlist.storageKey) private var includedWatchlist = Data()
    @State private var preview = false
    @State private var attempt = 0
    @State private var report: Report?
    @State private var schedule: Schedule?
    @State private var includedReports: IncludedReports?
    @State private var listedArchive: (session: UUID, receipt: ListedEarningsArchiveReceipt)?
    @State private var selectedSource: SourceLink?
    @State private var selectedQuarter: QuarterSelection?
    @State private var expandedResults: Set<String> = []
    @Environment(\.locale) private var locale
    private enum PortfolioRead { case loading, loaded([CalendarPortfolio]), unreadable }
    private enum Mode: Hashable { case reports, dividends }
    @State private var mode = Mode.reports
    @State private var dividendAttempt = 0
    private struct DividendRequest: Equatable {
        let session: UUID
        let companies: [ResearchCompany]
        let attempt: Int
    }
    @State private var dividendRead: (request: DividendRequest, rows: [EarningsCalendarDividend],
                                      states: [String: EarningsCalendarDividend.SourceState])?
    private var dividendsShown: Bool { linked != nil && mode == .dividends }
    /// One source read per exact held dividend issuer, for the live linked scope only. Nothing about the account is sent.
    private var dividendRequest: DividendRequest? {
        guard dividendsShown, let linked, !sample, owner.isConnected else { return nil }
        return .init(session: owner.sessionID, companies: EarningsCalendarDividend.supported(linked.held), attempt: dividendAttempt)
    }
    @State private var portfolioRead = PortfolioRead.loading

    private struct SourceLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct Request: Equatable {
        let session: UUID
        let companies: [ResearchCompany]
        let attempt: Int
    }
    private struct Report {
        let request: Request
        let events: [EarningsCalendarEvent]
        let retainedReleases: [OwnerFilingWatch.Item]
        let unavailable: Bool
    }
    private struct IncludedReportsRequest: Equatable {
        let companies: [ResearchCompany]
        let issuers: [ResearchCompany]
        let listings: [SECListing]
        let day: String
    }
    private struct IncludedReports {
        let request: IncludedReportsRequest
        let issuerEvents: [EarningsCalendarEvent]
        let listedEvents: [EarningsCalendarEvent]
    }
    private struct QuarterSelection: Identifiable {
        enum Issuer { case listing(SECListing), company(ResearchCompany) }
        let id: String
        let issuer: Issuer
        let releases: [OwnerFilingWatch.Item]
    }
    private struct ScheduleRequest: Equatable {
        let session: UUID
        let companies: [ResearchCompany]
        let listings: [SECListing]
        let attempt: Int
    }
    private struct Schedule {
        let request: ScheduleRequest
        let receipt: IssuerCalendarReceipt?
        let failed: Bool
    }

    private var sample: Bool { preview || store.mode == .demo }
    private var fixedScope: Bool { linkedSelection != nil || manual != nil }
    private var linked: EarningsCalendarLinkedScope? {
        guard let linkedSelection else { return nil }
        let accounts = linkedSelection.accounts(in: owner.recentBrokeragePortfolio?.accounts ?? [])
        let title = linkedSelection == .all ? "All linked accounts" : accounts.first?.name ?? "Linked account"
        let wider = IssuerCalendarReceipt.listedIssuers + IncludedListedFinancialHistory.listings
            + [EarningsCalendarEvent.micron]
        return .linked(accounts, title: title, directory: owner.companies, wider: wider)
    }
    private var companies: [ResearchCompany] {
        if sample { return Array(store.companies.prefix(8)) }
        let directory = owner.isConnected ? owner.companies : store.companies
        let priority = OwnerResearchStore.prioritySymbols.compactMap { symbol in directory.first { $0.symbol == symbol } }
        return EarningsCalendarEvent.coveredCompanies(priority: priority, directory: directory)
    }
    private var page: EarningsCalendarPage {
        get {
            if fixedScope { return scopedPage }
            return (try? JSONDecoder().decode(EarningsCalendarPage.self, from: sample ? samplePage : livePage))
                ?? .init(month: today, upcoming: sample || !owner.isConnected)
        }
        nonmutating set {
            if fixedScope { scopedPage = newValue; return }
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            if sample { samplePage = data } else { livePage = data }
        }
    }
    private var month: Date {
        get { page.month }
        nonmutating set {
            var next = page
            next.month = newValue
            next.reportedDay = nil
            page = next
        }
    }
    private var upcoming: Bool { page.upcoming }
    private var followed: [ResearchCompany] {
        let local = store.companies.filter { store.isFollowing($0.symbol) }
        if sample { return local }
        let companies = owner.isConnected
            ? PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies) : local
        let listings = IncludedListingWatchlist.listings(from: includedWatchlist)
        let monitored = owner.isConnected ? (owner.currentListingWatch?.results ?? []) : []
        return EarningsCalendarEvent.followedScheduleCompanies(companies,
            exactListings: listings + monitored.filter { $0.status != .unconfirmed }.map(\.listing))
    }
    private var missingCompany: Bool {
        !fixedScope && page.filter != "all" && page.filter != "following" && page.portfolioID == nil
            && !companies.contains { $0.symbol == page.filter } && !widerCompanies.contains { $0.id == page.filter }
    }
    private var savedPortfolios: [CalendarPortfolio] {
        if case .loaded(let books) = portfolioRead { return books }
        return []
    }
    /// The named portfolio scope, when one is selected. Uses the local book and the validated directory only.
    private var portfolioScope: EarningsCalendarPortfolioScope? {
        guard linked == nil else { return nil }
        let directory = owner.isConnected ? owner.companies : store.companies
        if let manual {
            // Keep scope resolution independent of the calendar read it selects.
            let exactCoverage = upcoming
                ? IssuerCalendarReceipt.listedIssuers + EarningsCalendarEvent.widerIncludedSchedule(now: .distantPast).compactMap(\.exactListing)
                : IncludedListedFinancialHistory.listings + (owner.currentListingWatch?.results ?? [])
                    .filter { $0.status != .unconfirmed }.map(\.listing)
            return manual.resolve(directory: directory, covered: companies, exactCoverage: exactCoverage, sample: sample)
        }
        guard let id = page.portfolioID else { return nil }
        let books: [CalendarPortfolio]?
        switch portfolioRead {
        case .loaded(let saved): books = saved
        case .unreadable: books = nil
        case .loading: books = []
        }
        let loading: Bool = { if case .loading = portfolioRead { return true } else { return false } }()
        return .resolve(id: id, portfolios: books, loading: loading, directory: directory, covered: companies,
                        sample: sample, exactCoverage: widerCompanies)
    }
    private var scopedCompanies: [ResearchCompany] {
        if let linked { return sample ? [] : linked.companies(covered: companies) }
        if let portfolioScope {
            let held = Set(portfolioScope.companies.map(PrivateWatchlistSelection.CompanyID.init))
            // Exact-listed calendar rows enter separately through scopedWiderEvents.
            return companies.filter { held.contains(.init($0)) }
        }
        return page.companies(covered: companies, following: followed)
    }
    private var scopedEvents: [EarningsCalendarEvent] {
        let covered = EarningsCalendarPortfolioScope.scoped(events, to: scopedCompanies)
        return covered + scopedWiderEvents
    }

    private var firstUpcomingScopedDate: Date? {
        guard fixedScope, !sample, upcoming, !dividendsShown, !pickedScopedMonth else { return nil }
        return scopedEvents.lazy.filter { $0.kind.isUpcoming }.map(\.date).min()
    }

    private var scopedWiderEvents: [EarningsCalendarEvent] {
        let includes = widerScope
        return widerEvents.filter { $0.exactListing.map(includes) == true }
    }

    private var widerScope: (SECListing) -> Bool {
        if let linked { return linked.includes }
        if let manual {
            let ids = Set(manual.portfolios.flatMap(\.exactListings).map(\.id))
            return { ids.contains($0.id) }
        }
        let selection = page
        if let id = selection.portfolioID {
            let ids = Set(savedPortfolios.first { $0.id == id }?.exactListings.map(\.id) ?? [])
            return { ids.contains($0.id) }
        }
        if selection.filter == "following" {
            let local = Set(IncludedListingWatchlist.listings(from: includedWatchlist).map(\.id))
            let followed = owner.currentListingWatch
            return { local.contains($0.id) || followed?.isFollowing($0) == true }
        }
        return { selection.filter == "all" || selection.filter == $0.id }
    }

    private var widerEvents: [EarningsCalendarEvent] {
        guard !sample else { return [] }
        if upcoming {
            return EarningsCalendarEvent.widerSchedule(currentSchedule?.receipt, now: today,
                                                       refreshFailed: currentSchedule?.failed == true)
        }
        let included = currentIncludedReports?.listedEvents ?? []
        let watched = EarningsCalendarEvent.watchedListedReports(owner.currentListingWatch, now: today)
        let retained = EarningsCalendarEvent.retainedListedReports(
            activeListedArchive, now: today,
            for: IncludedListedFinancialHistory.listings, excluding: companies
        )
        return EarningsCalendarEvent.listedCalendarHistory(checked: retained + watched, included: included)
    }
    private var includedReportsRequest: IncludedReportsRequest? {
        guard !sample, !upcoming, !dividendsShown else { return nil }
        // Fixed scopes resolve exact holding identities independently of the wider report preview.
        let archiveListings = IncludedListedFinancialHistory.listings
        let listings = fixedScope ? archiveListings.filter(widerScope) : archiveListings
        return .init(companies: companies, issuers: fixedScope ? scopedCompanies : companies,
                     listings: listings, day: EarningsCalendarEvent.exchangeDay(today))
    }
    private var currentIncludedReports: IncludedReports? {
        includedReports?.request == includedReportsRequest ? includedReports : nil
    }
    private var listedArchiveSession: UUID? {
        owner.isConnected && !sample ? owner.sessionID : nil
    }
    private var activeListedArchive: ListedEarningsArchiveReceipt? {
        listedArchiveSession == listedArchive?.session ? listedArchive?.receipt : nil
    }
    private var widerCompanies: [SECListing] {
        var seen = Set<String>()
        let monitored = upcoming && !sample ? IssuerCalendarReceipt.listedIssuers : []
        return (widerEvents.compactMap(\.exactListing) + monitored).filter { seen.insert($0.id).inserted }
            .sorted { ($0.symbol, $0.id) < ($1.symbol, $1.id) }
    }
    private var coverageCompanies: [ResearchCompany] {
        companies + widerCompanies.map { .init(symbol: $0.symbol, name: $0.name, cik: $0.cik) }
    }

    /// Reads the locally saved portfolios once; held tickers only.
    private func readPortfolios() {
        let book = PositionBook()
        portfolioRead = book.loadError ? .unreadable
            : .loaded(book.portfolios.map {
                CalendarPortfolio(id: $0.id, name: $0.name, symbols: $0.positions.map(\.symbol),
                                  exactListings: $0.positions.compactMap(\.listing))
            })
    }
    private var request: Request? {
        guard owner.isConnected, !sample else { return nil }
        let requested = fixedScope ? scopedCompanies : companies
        guard !requested.isEmpty else { return nil }
        return Request(session: owner.sessionID, companies: requested, attempt: attempt)
    }
    private var currentReport: Report? {
        guard let request, report?.request == request else { return nil }
        return report
    }
    private var scheduleRequest: ScheduleRequest? {
        guard owner.isConnected, !sample else { return nil }
        let requested = fixedScope ? scopedCompanies : companies
        let listed = fixedScope ? IssuerCalendarReceipt.listedIssuers.filter(widerScope) : IssuerCalendarReceipt.listedIssuers
        guard !requested.isEmpty || !listed.isEmpty else { return nil }
        return ScheduleRequest(session: owner.sessionID, companies: requested, listings: listed, attempt: attempt)
    }
    private var currentSchedule: Schedule? {
        guard let scheduleRequest, let schedule, schedule.request.session == scheduleRequest.session,
              schedule.request.companies == scheduleRequest.companies,
              schedule.request.listings == scheduleRequest.listings else { return nil }
        return schedule
    }
    private var scopedCalendarSources: [IssuerCalendarReceipt.Source] {
        let listed = IssuerCalendarReceipt.listedIssuers.filter(widerScope)
        let wanted = Set(scopedCompanies.map(\.symbol) + listed.map(\.symbol))
        return currentSchedule?.receipt?.sources.filter { wanted.contains($0.symbol) } ?? []
    }
    private var upcomingSchedule: [EarningsCalendarEvent] {
        guard let currentSchedule, let receipt = currentSchedule.receipt else {
            return EarningsCalendarEvent.includedSchedule(companies: companies, now: today)
        }
        let readSymbols = Set(receipt.sources.filter { $0.status != .unavailable }.map(\.symbol))
        let checked = EarningsCalendarEvent.refreshedSchedule(receipt, companies: companies, now: today,
                                                              refreshFailed: currentSchedule.failed)
        return checked + EarningsCalendarEvent.includedSchedule(companies: companies.filter { !readSymbols.contains($0.symbol) }, now: today)
    }
    private var events: [EarningsCalendarEvent] {
        if sample { return EarningsCalendarEvent.examples(companies: companies, today: today, calendar: calendar) }
        if !upcoming { return currentReport?.events ?? currentIncludedReports?.issuerEvents ?? [] }
        let monthsReported = Set((currentReport?.events ?? []).lazy.filter { $0.kind == .monthlyResults }.compactMap(\.periodEnd))
        return upcomingSchedule.filter { event in
            event.kind != .monthlySales || (event.periodEnd.map { !monthsReported.contains($0) } ?? true)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if sample {
                    SampleBanner(text: "Fictional reporting dates. Usable for exploring the calendar.")
                    if preview && store.mode != .demo { Button("Return to reported dates") { preview = false } }
                }
                if !dividendsShown { dateControls }
                if let linked {
                    // The linked scope is fixed for this screen and never saved as a calendar filter.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Holdings in \(linked.title)").font(.kea(.subheadline, weight: .semibold))
                        if let note = linked.coverageNote(covered: coverageCompanies) {
                            Text(note).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                        if let note = linked.accountNote {
                            Text(note).font(.kea(.footnote)).foregroundStyle(Palette.caution)
                        }
                        if brokerageRefreshFailed {
                            Text(linked.accounts > 0 ? "Showing the last reported holdings." : "Couldn’t check holdings.")
                                .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                                .accessibilityIdentifier("calendar.linkedHoldings.lastRead")
                            Button("Retry holdings") { Task { await refreshCalendar() } }
                                .font(.kea(.footnote))
                                .disabled(refreshingCalendar)
                        }
                    }
                    .accessibilityIdentifier("calendar.linkedScope")
                    // Reports stays the default; the choice is view state only.
                    Picker("Calendar view", selection: $mode) {
                        Text("Reports").tag(Mode.reports)
                        Text("Dividends").tag(Mode.dividends)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("calendar.linkedMode")
                } else if let manual {
                    Text("Holdings in \(manual.name)").font(.kea(.subheadline, weight: .semibold))
                        .accessibilityIdentifier("calendar.manualScope")
                } else {
                    companyScopePicker
                }
                if dividendsShown, let linked {
                    dividends(linked)
                } else {
                    reports
                }
                if !sample && !fixedScope { Button("Explore sample calendar") { preview = true }.buttonStyle(SecondaryButtonStyle()) }
            }.padding(20).readableWidth()
        }
        .canvasBackground()
        .task(id: dividendRequest) {
            if let dividendRequest { await loadDividends(dividendRequest) } else { dividendRead = nil }
        }
        .navigationTitle("Earnings calendar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(coveringCalendar ? .hidden : .automatic, for: .navigationBar, .tabBar)
        .toolbar {
            if linkedSelection != nil && owner.isConnected && !sample {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await refreshCalendar() } } label: {
                        Label("Refresh calendar", systemImage: "arrow.clockwise")
                    }
                    .accessibilityIdentifier("calendar.refresh")
                    .disabled(refreshingCalendar)
                }
            }
        }
        .keaSidePanel(isPresented: $choosingScope, onDismiss: { coveringCalendar = false }) { close in
            scopePanel(close: close)
        }
        .fullScreenCover(item: $selectedSource) { source in
            SafariView(url: source.url).ignoresSafeArea()
        }
        .sheet(item: $selectedQuarter) { report in
            switch report.issuer {
            case .listing(let listing):
                ListedEarningsHistoryReader(listing: listing, openingReleaseID: report.id, retainedReleases: report.releases)
            case .company(let company):
                EarningsDocumentReader(company: company, openingReleaseID: report.id, retainedIssuerReleases: report.releases)
            }
        }
        .onChange(of: sample) { _, _ in selectedSource = nil; selectedQuarter = nil; choosingScope = false }
        .onChange(of: owner.sessionID) { _, _ in selectedSource = nil; selectedQuarter = nil; choosingScope = false; dividendRead = nil }
        .onChange(of: owner.sessionID) { _, _ in if linkedSelection != nil { dismiss() } }
        .onReceive(owner.brokeragePortfolioUpdates) { update in
            if linkedSelection != nil, update.session == owner.sessionID, update.receipt.status == .available {
                brokerageRefreshFailed = false
            }
        }
        .task(id: request) { await load(request) }
        .task(id: includedReportsRequest) { await prepareIncludedReports(includedReportsRequest) }
        .task(id: scheduleRequest) { await loadSchedule(scheduleRequest) }
        .task(id: listedArchiveSession) { await loadListedArchive(listedArchiveSession) }
        .task(id: owner.sessionID) {
            if !sample, owner.isConnected, owner.currentListingWatch == nil { _ = try? await owner.readListingWatch() }
        }
        .task { if !fixedScope, case .loading = portfolioRead { readPortfolios() } }
        .onChange(of: firstUpcomingScopedDate, initial: true) { _, date in
            if let date { showMonth(date) }
        }
        .refreshable { await refreshCalendar() }
    }

    /// Pull to refresh: refreshes linked holdings first when scoped to accounts, then reads the
    /// listing watch, results, archive and schedule together.
    @MainActor private func refreshCalendar() async {
        guard owner.isConnected, !sample, !refreshingCalendar else { return }
        refreshingCalendar = true
        defer { refreshingCalendar = false }
        let activeRequests = (request, scheduleRequest)
        if linkedSelection != nil {
            await refreshLinkedHoldings()
            guard owner.isConnected, activeRequests.0 == request, activeRequests.1 == scheduleRequest else { return }
        }
        async let followed = try? await owner.readListingWatch()
        async let reported: Void = load(request)
        async let retained: Void = loadListedArchive(listedArchiveSession)
        await loadSchedule(scheduleRequest)
        await reported
        await retained
        _ = await followed
    }

    @MainActor private func refreshLinkedHoldings() async {
        let session = owner.sessionID
        let receipt = try? await owner.readBrokeragePortfolio()
        guard !Task.isCancelled, session == owner.sessionID else { return }
        brokerageRefreshFailed = receipt?.status != .available
    }

    private func showMonth(_ date: Date) {
        if fixedScope { pickedScopedMonth = true }
        month = date
    }

    private var dateControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Earnings period", selection: Binding(get: { upcoming }, set: {
                if fixedScope { pickedScopedMonth = true }
                page.upcoming = $0
            })) {
                Text("Upcoming").tag(true)
                Text("Reported").tag(false)
            }
            .pickerStyle(.segmented)
            HStack {
                Button { move(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel("Previous month")
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.display(.title3, weight: .semibold))
                    .multilineTextAlignment(.center)
                Spacer()
                Button { move(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.accessibilityLabel("Next month")
            }
            if !calendar.isDate(month, equalTo: today, toGranularity: .month) {
                Button("Back to current month") { showMonth(today) }
                    .font(.kea(.footnote, weight: .semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("calendar.currentMonth")
            }
        }
    }

    private var companyScopePicker: some View {
        let selection = selectedScopeOption
        return Button {
            coveringCalendar = true
            choosingScope = true
        } label: {
            HStack(spacing: 8) {
                Text(selection.title).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down").font(.kea(.caption, weight: .semibold)).accessibilityHidden(true)
            }
            .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("Calendar scope, \(selection.title)")
        .accessibilityHint("Choose companies or a portfolio")
        .accessibilityIdentifier("earnings.company.scope")
    }

    private var scopePortfolios: [CalendarScopeOption] {
        sample ? [] : savedPortfolios.map { .init(id: EarningsCalendarPage.portfolioFilter($0.id), title: $0.name) }
    }

    private var scopeCompanies: [CalendarScopeOption] {
        let directory = companies.map { CalendarScopeOption(id: $0.symbol, title: $0.symbol, detail: $0.displayName) }
        let exact = widerCompanies.map { CalendarScopeOption(id: $0.id, title: $0.symbol, detail: "\($0.name) · \($0.exchange)") }
        return (directory + exact).sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    private var selectedScopeOption: CalendarScopeOption {
        let id = page.filter
        if id == "all" { return .all }
        if id == "following" { return .following }
        if page.portfolioID != nil {
            return scopePortfolios.first { $0.id == id } ?? .init(id: id, title: "Unavailable portfolio")
        }
        return scopeCompanies.first { $0.id == id } ?? .init(id: id, title: "\(id) · outside coverage")
    }

    private func scopePanel(close: @escaping () -> Void) -> some View {
        let portfolios = scopePortfolios
        let companies = scopeCompanies
        var defaults: [CalendarScopeOption] = [.all, .following]
        let selection = page.filter
        if !(defaults + portfolios + companies).contains(where: { $0.id == selection }) {
            let title = page.portfolioID == nil ? "\(selection) · outside coverage" : "Unavailable portfolio"
            defaults.append(.init(id: selection, title: title))
        }
        return CalendarScopePanel(selected: selection, defaults: defaults, portfolios: portfolios,
                                  companies: companies, close: close) { page.filter = $0 }
    }

    @ViewBuilder private var reports: some View {
        if !sample, upcoming, !fixedScope, let schedule = currentSchedule, !schedule.failed,
           schedule.receipt?.sources.allSatisfy({ $0.status == .checked }) == true {
            ReportingReminderCleanup(events: events + widerEvents, sample: false)
        }
        let visible = EarningsCalendarEvent.inMonth(scopedEvents, month: month, symbol: nil, upcoming: upcoming, calendar: calendar)
        let days = upcoming ? [] : EarningsCalendarEvent.reportDays(visible, calendar: calendar)
        let selectedDay = page.reportedDay.flatMap { selection in days.first { calendar.isDate($0, inSameDayAs: selection) } }
        if days.count > 1 { reportDayPicker(days, selected: selectedDay) }
        if visible.isEmpty {
            emptyState
        } else {
            eventDays(EarningsCalendarEvent.onReportDay(selectedDay, in: visible, calendar: calendar))
        }
        if let note = portfolioScope?.coverageNote {
            Text(note).font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        if !fixedScope && page.filter == "following" && !followed.isEmpty {
            let issuers = Set(companies.map(\.cik))
            let uncovered = followed.filter { !issuers.contains($0.cik) }.map(\.symbol)
            if !uncovered.isEmpty {
                Text("Outside calendar coverage: \(uncovered.joined(separator: ", ")).").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
        if !sample {
            if upcoming { scheduleStatus }
            if !owner.isConnected {
                Text(upcoming ? "Dates from published issuer schedules included with Kea. Connect to check for changes."
                     : "Dates and figures from SEC filings and original releases included with Kea.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
    }

    private func eventDays(_ events: [EarningsCalendarEvent]) -> some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(EarningsCalendarEvent.dayGroups(events, calendar: calendar)) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.kea(.headline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("calendar.eventDay")
                    ForEach(group.events) { event in
                        Hairline()
                        eventRow(event)
                    }
                }
            }
        }
    }

    private func reportDayPicker(_ dates: [Date], selected: Date?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                FilterChip(title: "All dates", isSelected: selected == nil) { page.reportedDay = nil }
                    .accessibilityIdentifier("earnings.reportDay.all")
                ForEach(dates, id: \.self) { day in
                    let date = day.formatted(.dateTime.month(.abbreviated).day())
                    FilterChip(title: date, isSelected: day == selected) { page.reportedDay = day }
                        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        .accessibilityIdentifier("earnings.reportDay.\(calendar.component(.day, from: day))")
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filing date")
        .sensoryFeedback(.selection, trigger: selected)
    }

    @ViewBuilder private var scheduleStatus: some View {
        if currentSchedule?.failed == true {
            Text("Couldn’t refresh issuer schedules. Check the original for changes.")
                .font(.kea(.caption)).foregroundStyle(Palette.caution)
            Button("Retry issuer schedules") { attempt += 1 }.font(.kea(.footnote))
        } else if let schedule = currentSchedule, schedule.receipt != nil {
            let missing = scopedCalendarSources.filter { $0.status == .unavailable }.map(\.symbol)
            let stale = scopedCalendarSources.filter { $0.status == .stale }.map(\.symbol)
            if !missing.isEmpty {
                Text("Schedule unavailable: \(missing.joined(separator: ", ")).")
                    .font(.kea(.caption)).foregroundStyle(Palette.caution)
            }
            if !stale.isEmpty {
                Text("Showing earlier schedule checks for \(stale.joined(separator: ", ")).")
                    .font(.kea(.caption)).foregroundStyle(Palette.caution)
            }
        }
    }

    @MainActor private func loadDividends(_ request: DividendRequest) async {
        if dividendRead?.request != request { dividendRead = nil }
        var rows: [EarningsCalendarDividend] = [], states: [String: EarningsCalendarDividend.SourceState] = [:]
        for company in request.companies {
            do {
                let now = Date()
                if company.cik == EarningsCalendarDividend.tsm.cik {
                    let schedule = try await owner.readIssuerDividends(for: company)
                    let read = schedule == nil ? ([], .unavailable) : EarningsCalendarDividend.tsmRows(schedule, company: company, now: now)
                    rows += read.rows; states[company.symbol] = read.state
                } else {
                    let history = try await owner.readFinancialHistory(for: company)
                    let read = EarningsCalendarDividend.nvidiaRows(history, company: company, now: now)
                    rows += read.rows; states[company.symbol] = read.state
                }
            } catch is CancellationError {
                return
            } catch {
                states[company.symbol] = .failed
            }
            guard !Task.isCancelled, dividendRequest == request else { return }
        }
        guard !Task.isCancelled, dividendRequest == request else { return }
        dividendRead = (request, EarningsCalendarDividend.ordered(rows), states)
    }

    /// Declared per-share or per-ADS cash distributions for the held issuers, grouped by payment day.
    @ViewBuilder private func dividends(_ linked: EarningsCalendarLinkedScope) -> some View {
        let uncovered = Set(EarningsCalendarDividend.uncovered(linked.held) + linked.listings.map(\.symbol) + linked.unbound).sorted()
        if sample {
            Text("Linked holdings don’t scope the fictional sample calendar.").foregroundStyle(Palette.muted)
        } else if !owner.isConnected {
            Text("Connect your private desk to read declared dividends.").foregroundStyle(Palette.muted)
        } else if let message = linked.emptyMessage(covered: companies, sample: false), linked.held.isEmpty {
            Text(message).foregroundStyle(Palette.muted)
        } else if EarningsCalendarDividend.supported(linked.held).isEmpty {
            Text("None of these holdings has a dividend source in Kea yet.").foregroundStyle(Palette.muted)
        } else if let read = dividendRead, read.request == dividendRequest {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(read.request.companies, id: \.symbol) { company in
                    if let state = read.states[company.symbol] {
                        Text(dividendStatus(company, state)).font(.kea(.caption))
                            .foregroundStyle({ if case .checked = state { return Palette.muted } else { return Palette.caution } }())
                    }
                }
                if !uncovered.isEmpty {
                    Text("No dividend source in Kea: \(uncovered.joined(separator: ", ")).").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                Text("Issuer-declared amounts are shown per share or ADS. The payment you receive depends on your broker and eligibility.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("calendar.dividendCoverage")
            if read.rows.isEmpty {
                Text("No upcoming declared dividends for these holdings.").foregroundStyle(Palette.muted)
                if read.states.values.contains(.failed) { Button("Try again") { dividendAttempt += 1 } }
            }
            ForEach(Dictionary(grouping: read.rows, by: \.paymentDay).keys.sorted(), id: \.self) { day in
                Hairline()
                Text("Scheduled for \(ResearchDate.display(day))").font(.kea(.subheadline, weight: .semibold))
                ForEach(read.rows.filter { $0.paymentDay == day }) { row in dividendRow(row) }
            }
        } else {
            ProgressView("Reading declared dividends")
        }
    }

    private func dividendStatus(_ company: ResearchCompany, _ state: EarningsCalendarDividend.SourceState) -> String {
        switch state {
        case .checked(let at): "\(company.symbol) · source checked \(ResearchDate.displayWithTimeZone(at))"
        case .stale(let at): "\(company.symbol) · source last checked \(ResearchDate.displayWithTimeZone(at)) and may be out of date"
        case .unavailable: "\(company.symbol) · dividend source unavailable"
        case .failed: "\(company.symbol) · couldn’t be read"
        }
    }

    private func dividendRow(_ row: EarningsCalendarDividend) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(row.company.displayName) · \(row.amountText(locale: locale))").font(.kea(.headline))
            Text(["Record \(ResearchDate.display(row.recordDay))", row.exDividendDay.map { "Ex-dividend \(ResearchDate.display($0))" },
                  row.publishedAt.map { "Declared \(ResearchDate.display(String($0.prefix(10))))" }].compactMap { $0 }.joined(separator: " · "))
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            if row.stale { Text("From a source that may be out of date.").font(.kea(.caption)).foregroundStyle(Palette.caution) }
            Button("Open original source") { selectedSource = SourceLink(url: row.source) }.font(.kea(.footnote, weight: .semibold))
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var emptyState: some View {
        if let includedReportsRequest, includedReports?.request != includedReportsRequest {
            ProgressView("Reading included earnings reports")
        } else if let linked, let message = linked.emptyMessage(covered: coverageCompanies, sample: sample) {
            Text(message).foregroundStyle(Palette.muted)
        } else if let portfolioScope, let message = portfolioScope.emptyMessage {
            Text(message).foregroundStyle(Palette.muted)
            if manual == nil { Button("Show all covered companies") { page.filter = "all" } }
        } else if portfolioScope?.state == .loading {
            ProgressView("Reading portfolios")
        } else if missingCompany {
            Text("This company is outside calendar coverage.").foregroundStyle(Palette.muted)
            Button("Show all covered companies") { page.filter = "all" }
        } else if page.filter == "following" && page.companies(covered: companies, following: followed).isEmpty
                    && scopedWiderEvents.isEmpty {
            Text(followed.isEmpty ? "Your following list is empty." : "No covered companies in your following list.")
                .foregroundStyle(Palette.muted)
            Button("Show all covered companies") { page.filter = "all" }
        } else if !sample && !upcoming && request != nil && currentReport == nil {
            ProgressView("Reading earnings dates")
        } else if !upcoming && currentReport?.unavailable == true {
            Text("Earnings dates couldn't load.").foregroundStyle(Palette.muted)
            Button("Try again") { attempt += 1 }
        } else if !sample && upcoming && scheduleRequest != nil && currentSchedule == nil {
            ProgressView("Checking issuer calendars")
        } else if !sample && upcoming && (currentSchedule?.failed == true || scopedCalendarSources.contains(where: { $0.status != .checked })) {
            Text("Some issuer schedules couldn’t be confirmed.").foregroundStyle(Palette.muted)
        } else {
            Text(fixedScope && !sample && upcoming ? "No confirmed reporting dates for these holdings this month."
                 : !sample && upcoming ? "No confirmed reporting dates this month."
                 : !sample && !owner.isConnected ? "No included reports for this month."
                 : "No \(upcoming ? "scheduled" : "reported") events this month.")
                .foregroundStyle(Palette.muted)
            if let date = scopedEvents.first(where: { $0.kind.isUpcoming == upcoming })?.date, !calendar.isDate(month, equalTo: date, toGranularity: .month) {
                Button("Go to available events") { showMonth(date) }
            }
        }
    }

    private func eventRow(_ event: EarningsCalendarEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !sample || store.mode == .demo {
                Group {
                    if fixedScope {
                        // The portfolio calendar is pushed as a view. A value link here can skip its stack entry.
                        NavigationLink {
                            if let listing = event.exactListing {
                                SECListingView(listing: listing, originTab: .portfolio).id(listing)
                            } else {
                                CompanyView(symbol: event.symbol, originTab: .portfolio, startingSection: .research).id(event.symbol)
                            }
                        } label: { eventCompanyLabel(event) }
                    } else {
                        NavigationLink(value: event.exactListing.map(Route.secListing) ?? .companySection(symbol: event.symbol, section: .research)) {
                            eventCompanyLabel(event)
                        }
                    }
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint("Open company research")
            } else {
                eventLabel(event)
            }
            if let source = event.source {
                if event.kind.hasIssuerTime {
                    Button { selectedSource = SourceLink(url: source) } label: {
                        let title = switch event.kind {
                        case .monthlySales: "TSMC investor calendar"
                        case .earningsCall where event.symbol == "AMD": "AMD earnings event"
                        case .earningsCall where event.symbol == "AVGO": "Broadcom call announcement"
                        case .earningsCall: "\(event.symbol) call announcement"
                        default: "Original investor event"
                        }
                        Label(title, systemImage: "safari")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("calendar.original." + event.id)
                    .accessibilityHint("Opens the original investor relations announcement")
                } else {
                    Button { selectedSource = SourceLink(url: source) } label: {
                        Label("Original SEC document", systemImage: "arrow.up.right")
                            .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the original SEC document")
                }
            }
            if let result = event.result {
                if let quarter = quarterSelection(for: event) {
                    Button("Read this quarter") { selectedQuarter = quarter }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("calendar.openQuarter.\(event.id)")
                }
                resultDetail(event, result)
            }
            if let company = event.exactListing, let filing = event.statementFiling, !sample {
                NavigationLink("Read what changed") { SECListingStatementView(listing: company, filing: filing) }
                    .font(.kea(.footnote, weight: .semibold))
            }
            if !sample && event.kind.isUpcoming {
                ReportingReminderControl(event: event, sample: false, showsSource: false)
            }
        }
    }

    private func eventCompanyLabel(_ event: EarningsCalendarEvent) -> some View {
        HStack {
            eventLabel(event)
            Spacer()
            Image(systemName: "chevron.right").font(.kea(.footnote)).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func quarterSelection(for event: EarningsCalendarEvent) -> QuarterSelection? {
        guard !sample, event.kind == .release, event.result?.revenue != nil else { return nil }
        if let listing = event.exactListing {
            let now = Date()
            var releases = activeListedArchive?.releases(for: listing, now: now) ?? []
            if let checked = owner.currentListingWatch?.entry(for: listing)?.verifiedEarningsRelease(now: now) {
                releases.append(checked)
            }
            return .init(id: event.id, issuer: .listing(listing), releases: releases)
        }
        guard let company = companies.first(where: {
            $0.symbol == event.symbol && event.id.hasPrefix("sec:\($0.cik):") && IssuerEarningsRelease.supports($0)
        }) else { return nil }
        let prefix = "sec:\(company.cik):"
        let releases = currentReport?.retainedReleases.filter { $0.eventId.hasPrefix(prefix) } ?? []
        return .init(id: event.id, issuer: .company(company), releases: releases)
    }

    private func eventLabel(_ event: EarningsCalendarEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(event.symbol) · \(event.title)")
                .font(.kea(.headline)).foregroundStyle(Palette.ink)
            if event.kind.hasIssuerTime {
                Text(event.date.formatted(.dateTime.hour().minute().timeZone(.specificName(.short))))
                    .font(.mono(.caption)).foregroundStyle(Palette.muted)
            }
            if event.includedReport {
                Text("Included SEC figures").font(.mono(.caption2, weight: .medium)).foregroundStyle(Palette.muted)
            }
            if let period = event.fiscalPeriod { Text(period).font(.kea(.footnote)).foregroundStyle(Palette.muted) }
            if let checked = event.scheduleCheckedAt, !event.scheduleIsCurrent {
                Text("Last confirmed \(checked.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                    .font(.kea(.caption)).foregroundStyle(Palette.caution)
            }
            if let includedDay = event.includedScheduleDay {
                Text("Included schedule · checked \(ResearchDate.display(includedDay))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if let end = event.periodEnd {
                Text("Period ended \(ResearchDate.display(end))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            if let result = event.result {
                result.summaryParts(locale: locale, dilutedEPSLabel: event.dilutedEPSLabel).styledSummary()
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            } else if let figures = event.filedFigures {
                figures.summaryParts(locale: locale).styledSummary(separatedBy: " · ")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            } else if event.resultWithheld {
                Text("The available records for this filing report different figures.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The event detail: verified figures, fiscal quarter ends and the original earnings exhibit.
    private func resultDetail(_ event: EarningsCalendarEvent, _ result: EarningsCalendarResult) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { expandedResults.contains(event.id) }, set: { open in
            if open { expandedResults.insert(event.id) } else { expandedResults.remove(event.id) }
        })) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Quarter ended \(ResearchDate.display(result.periodEnd)), compared with the quarter ended \(ResearchDate.display(result.priorEnd)) in the same exhibit")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if let revenue = result.revenue {
                    resultLine("Revenue",
                               current: EarningsCalendarResult.revenueText(revenue.current.amountMillions, currency: revenue.currency, locale: locale),
                               change: revenueMovement(revenue),
                               baseline: EarningsCalendarResult.revenueText(revenue.prior.amountMillions, currency: revenue.currency, locale: locale))
                } else {
                    Text("Revenue isn't verified in this exhibit.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                if let eps = result.eps, let change = result.epsChange {
                    let signed = change.formatted(.number.precision(.fractionLength(2...4)).sign(strategy: .always(includingZero: false)).locale(locale))
                    let unit = eps.currency == "TWD" ? "per ordinary share" : "per share"
                    let relative = ChangeMagnitude.relativePercent(change: change, baseline: eps.prior.amount)
                    let movement = ChangeTint.amountAndRate(signed, change: change, relativePercent: relative, locale: locale)
                    resultLine(event.dilutedEPSLabel, current: EarningsCalendarResult.epsText(eps.current.amount, currency: eps.currency, locale: locale),
                               change: movement + Text(" \(unit)").foregroundStyle(Palette.muted),
                               baseline: EarningsCalendarResult.epsText(eps.prior.amount, currency: eps.currency, locale: locale))
                } else {
                    Text(result.epsWithheld ? "Diluted EPS in this exhibit doesn't match these quarters, so it isn't shown."
                                            : "Diluted EPS isn't verified in this exhibit.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                CompactSECFilingLink(title: event.symbol == "TSM" ? "Original Form 6-K financial statements" : "Original earnings exhibit", url: result.exhibit)
            }
            .padding(.top, 6)
        } label: {
            Text("Reported results").font(.kea(.footnote, weight: .semibold))
        }
        .tint(Palette.focus)
        .accessibilityIdentifier("calendar.results.\(event.id)")
    }

    private func revenueMovement(_ revenue: OwnerFilingWatch.VerifiedRevenue) -> Text {
        let rate = EarningsCalendarResult.percentText(revenue.changePercent, locale: locale)
        guard let currency = revenue.currency else {
            return Text(rate).foregroundStyle(ChangeTint.forPercent(revenue.changePercent))
        }
        let amount = revenue.current.amountMillions - revenue.prior.amountMillions
        let magnitude = EarningsCalendarResult.revenueText(abs(amount), currency: currency, locale: locale)
        let sign = amount > 0 ? "+" : amount < 0 ? "−" : ""
        return ChangeTint.paired(amount: sign + magnitude, percent: rate, amountChange: amount, percentChange: revenue.changePercent)
    }

    private func resultLine(_ title: String, current: String, change: Text, baseline: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            Text(current).font(.kea(.headline)).foregroundStyle(Palette.ink).monospacedDigit()
            (change + Text(" from \(baseline)").foregroundStyle(Palette.ink))
                .font(.kea(.footnote)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func move(_ months: Int) {
        if let next = calendar.date(byAdding: .month, value: months, to: month) { showMonth(next) }
    }

    /// Builds bundled report events off the main thread.
    @MainActor private func prepareIncludedReports(_ request: IncludedReportsRequest?) async {
        guard let request, includedReports?.request != request else { return }
        let now = today
        let prepared = await Task.detached(priority: .userInitiated) {
            let archive = EarningsCalendarEvent.widerIncludedReports(now: now, for: request.listings, excluding: request.companies)
            let history = EarningsCalendarEvent.includedListedReleaseHistory(now: now, for: request.listings, excluding: request.companies)
            let issuerEvents = EarningsCalendarEvent.reports(companies: request.issuers, now: now)
            return IncludedReports(request: request, issuerEvents: issuerEvents, listedEvents: archive + history)
        }.value
        guard !Task.isCancelled, request == includedReportsRequest else { return }
        includedReports = prepared
    }

    @MainActor private func loadListedArchive(_ session: UUID?) async {
        guard !Task.isCancelled, session == listedArchiveSession else { return }
        guard let session else { listedArchive = nil; return }
        guard let receipt = try? await owner.readListedEarningsArchive(),
              session == listedArchiveSession, !Task.isCancelled else { return }
        listedArchive = (session, receipt)
    }

    /// Reads the reporting calendar. On failure keeps the last receipt and marks it failed.
    @MainActor private func loadSchedule(_ current: ScheduleRequest?) async {
        guard let current, current == scheduleRequest else { return }
        do {
            let receipt = try await owner.readReportingCalendar(for: current.companies, listed: current.listings)
            guard !Task.isCancelled, current == scheduleRequest else { return }
            today = Date()
            schedule = Schedule(request: current, receipt: receipt, failed: receipt == nil)
        } catch {
            guard !Task.isCancelled, current == scheduleRequest else { return }
            today = Date()
            schedule = Schedule(request: current, receipt: currentSchedule?.receipt, failed: true)
        }
    }

    /// Reads the filing monitor, TSMC's quarter report and every company's financial history in
    /// parallel, then builds reported events off the main thread.
    @MainActor private func load(_ current: Request?) async {
        guard let current, current == request else { return }
        async let watch = try? owner.readFilingWatch()
        async let tsm = current.companies.contains(where: { $0.symbol == "TSM" }) ? try? owner.readTSMQuarterReport() : nil
        typealias Read = (filings: [EarningsCalendarEvent], archived: [OwnerFilingWatch.Item])
        let reads = await withTaskGroup(of: Read?.self) { group in
            for company in current.companies {
                group.addTask { @MainActor in
                    guard let history = try? await owner.readFinancialHistory(for: company) else { return nil }
                    // Archived releases from the same read, bound to this exact listing.
                    let archived = history.symbol == company.symbol && history.cik == company.cik ? history.earningsReleases ?? [] : []
                    return (EarningsCalendarEvent.filings(history, for: company), archived)
                }
            }
            return await group.reduce(into: [Read]()) { results, next in
                if let next { results.append(next) }
            }
        }
        let (watchData, tsmData) = await (watch, tsm)
        guard !Task.isCancelled, current == request else { return }
        let now = Date()
        let filed = reads.map(\.filings)
        let archived = reads.flatMap(\.archived)
        let prepared = await Task.detached(priority: .userInitiated) {
            let tsmResults = EarningsCalendarEvent.filedResults(tsmData, now: now)
            let combined = EarningsCalendarEvent.reports(watchData, archived: archived,
                filings: tsmResults + filed.flatMap { $0 }, companies: current.companies, now: now)
            return Report(request: current, events: combined, retainedReleases: (watchData?.items ?? []) + archived,
                          unavailable: watchData == nil && filed.isEmpty && tsmResults.isEmpty)
        }.value
        guard !Task.isCancelled, current == request else { return }
        report = prepared
    }
}

/// The exact scheduled event remains reachable after the reminder fires.
struct ReportingEventPage: View {
    let symbol: String
    let eventID: String
    let origin: AppTab
    var reminder: ReportingReminder.Snapshot? = nil

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var result: (request: Request, report: OwnerFilingWatch.VerifiedMonthlyRevenue)?
    @State private var schedule: (request: Request, event: EarningsCalendarEvent?, received: Bool)?

    private struct Request: Equatable {
        let session: UUID
        let connected: Bool
        let sample: Bool
    }

    private var request: Request { .init(session: owner.sessionID, connected: owner.isConnected, sample: store.mode == .demo) }

    private var company: ResearchCompany? {
        owner.companies.first { $0.symbol == symbol } ?? store.company(symbol)
    }

    private var listing: SECListing? {
        IssuerCalendarReceipt.listedIssuers.first { $0.symbol == symbol }
    }

    private var refreshedEvent: EarningsCalendarEvent? {
        guard let schedule, schedule.request == request, let event = schedule.event,
              reminder == nil || event.scheduleIsCurrent else { return nil }
        return event
    }

    private var event: EarningsCalendarEvent? {
        guard !request.sample else { return nil }
        if let refreshedEvent { return refreshedEvent }
        if let reminder { return reminder.event }
        if let schedule, schedule.request == request, schedule.received { return nil }
        if let listing {
            return EarningsCalendarEvent.widerIncludedSchedule(now: .distantPast, for: [listing]).first { $0.id == eventID }
        }
        guard let company else { return nil }
        guard var retained = EarningsCalendarEvent.issuerSchedule(companies: [company], now: .distantPast)
            .first(where: { $0.symbol == symbol && $0.id == eventID }) else { return nil }
        retained.scheduleIsCurrent = false
        return retained
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let result, result.request == request {
                    let report = result.report
                    SectionHeader(title: "TSM · Monthly revenue reported", detail: "Period ended \(ResearchDate.display(report.currentEnd))")
                    TSMMonthlyRevenueFigure(report: report)
                    CompactSECFilingLink(title: "Read original results", url: report.filing)
                } else if let event {
                    SectionHeader(title: "\(event.symbol) · \(event.title)",
                                  detail: event.date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().timeZone(.specificName(.short))))
                    if let period = event.fiscalPeriod { Text(period).font(.kea(.subheadline)).foregroundStyle(Palette.muted) }
                    if reminder != nil && refreshedEvent == nil {
                        Text("Schedule saved with your reminder").font(.kea(.caption)).foregroundStyle(Palette.muted)
                        if event.date > Date(), schedule?.request == request, schedule?.received == true {
                            Text("This event is absent from the latest issuer schedule.")
                                .font(.kea(.caption)).foregroundStyle(Palette.caution)
                        }
                    }
                    if let source = event.source {
                        SafariLinkButton(title: "Check the issuer schedule", url: source, prominent: false)
                    }
                    if event.date > Date() {
                        ReportingReminderControl(event: event, sample: false, showsSource: false)
                    }
                } else {
                    SectionHeader(title: "Reporting event unavailable", detail: "Check the current calendar for confirmed dates.")
                    if !request.sample, let source = IssuerCalendarReceipt.sourcesBySymbol[symbol].flatMap(URL.init(string:)) {
                        SafariLinkButton(title: "Check the issuer schedule", url: source, prominent: false)
                    }
                }
                if !request.sample, let listing {
                    Button("Open \(listing.symbol) research") { router.push(.secListing(listing), in: origin) }
                        .buttonStyle(PrimaryButtonStyle())
                } else if !request.sample, let company {
                    Button("Open \(company.symbol) research") {
                        router.push(.companySection(symbol: company.symbol, section: .research), in: origin)
                    }.buttonStyle(PrimaryButtonStyle())
                }
                Button("Earnings calendar") { router.push(.earningsCalendar, in: origin) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(20).readableWidth()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .canvasBackground()
        .navigationTitle("Reporting event")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            let expected = request
            let companies = company.map { [$0] } ?? []
            let listings = listing.map { [$0] } ?? []
            guard expected.connected, !expected.sample, !companies.isEmpty || !listings.isEmpty else { return }
            do {
                let receipt = try await owner.readReportingCalendar(for: companies, listed: listings)
                guard !Task.isCancelled, expected == request else { return }
                let now = Date()
                let match = receipt.flatMap {
                    EarningsCalendarEvent.refreshedSchedule($0, companies: companies, listings: listings, now: now)
                        .first(where: { $0.id == eventID })
                }
                let checked = receipt?.sources.contains { source in
                    guard source.symbol == symbol, source.status == .checked,
                          let date = source.checkedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }) else { return false }
                    return now.timeIntervalSince(date) < 31 * 60
                } == true
                schedule = (expected, match, checked)
            } catch {
                guard !Task.isCancelled, expected == request else { return }
                schedule = (expected, nil, false)
            }
        }
        .task(id: request) {
            let expected = request
            result = nil
            guard expected.connected, !expected.sample, let company,
                  let month = EarningsCalendarEvent.monthlyPeriod(reminderID: eventID, company: company) else { return }
            let watch = try? await owner.readFilingWatch()
            guard !Task.isCancelled, expected == request else { return }
            let now = Date()
            if let match = watch?.tsmMonthlyRevenueSeries(now: now).first(where: { $0.currentEnd == month })
                ?? EarningsCalendarEvent.monthlyResults(watch, companies: [company], now: now)
                    .first(where: { $0.periodEnd == month })?.monthlyReport {
                result = (expected, match)
            }
        }
    }
}
#endif
