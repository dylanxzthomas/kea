//
//  OwnerFilingWatch.swift
//  Kea
//
//  The owner server's continuous filing monitor feed (`owner-filing-watch-v1`, route
//  `owner/v1/filing-watch`). `OwnerFilingWatch` lists watched issuers and recent filing items, each with
//  optional reported figures (revenue, EPS, operating income, monthly revenue, outlook, cash distribution,
//  current-report facts). Raw wire figures are only shown through the `verified...(now:)` accessors,
//  which check schema, source URL/hash and dates. Used by filing alerts, Today/Updates, news, the
//  earnings calendar (`EarningsCalendarResult`) and company pages.
//  Design: docs/design/monitoring-and-alerts.md
//

import Foundation

/// Revenue and EPS are paired only when they share that exhibit, currency and both quarter ends; any
/// year-over-year figure compares only those two same-exhibit quarters. No estimate, surprise or price.
struct EarningsCalendarResult: Equatable {
    let periodEnd: String
    let priorEnd: String
    let revenue: OwnerFilingWatch.VerifiedRevenue?
    let eps: OwnerFilingWatch.VerifiedEPS?
    let exhibit: URL
    /// EPS was present but didn't match the revenue's exhibit or quarters, so it isn't shown.
    let epsWithheld: Bool

    static func pair(revenue: OwnerFilingWatch.VerifiedRevenue?, eps: OwnerFilingWatch.VerifiedEPS?) -> Self? {
        switch (revenue, eps) {
        case (nil, nil):
            return nil
        case (let revenue?, nil):
            return .init(periodEnd: revenue.current.periodEnd, priorEnd: revenue.prior.periodEnd, revenue: revenue, eps: nil,
                         exhibit: revenue.exhibit, epsWithheld: false)
        case (nil, let eps?):
            return .init(periodEnd: eps.current.end, priorEnd: eps.prior.end, revenue: nil, eps: eps, exhibit: eps.exhibit, epsWithheld: false)
        case (let revenue?, let eps?):
            let matches = eps.exhibit == revenue.exhibit && eps.currency == revenue.currency
                && eps.current.end == revenue.current.periodEnd && eps.prior.end == revenue.prior.periodEnd
            return .init(periodEnd: revenue.current.periodEnd, priorEnd: revenue.prior.periodEnd, revenue: revenue,
                         eps: matches ? eps : nil, exhibit: revenue.exhibit, epsWithheld: !matches)
        }
    }

    /// Only this filing item's own verified figures; nothing is joined from another filing.
    static func from(_ item: OwnerFilingWatch.Item, now: Date) -> Self? {
        pair(revenue: item.verifiedRevenue(now: now), eps: item.verifiedDilutedEPS(now: now))
    }

    /// A complete receipt can supply fields absent from other entries for the same filing.
    /// Return one existing result so each displayed pair stays bound to its original receipt.
    static func reconcile(_ results: [Self]) -> Self? {
        guard let best = results.first(where: { $0.revenue != nil && $0.eps != nil }) ?? results.first,
              results.allSatisfy({ candidate in
                  candidate.periodEnd == best.periodEnd && candidate.priorEnd == best.priorEnd
                      && candidate.exhibit == best.exhibit
                      && (candidate.revenue == nil || candidate.revenue == best.revenue)
                      && (candidate.eps == nil || candidate.eps == best.eps)
                      && (!candidate.epsWithheld || best.eps == nil)
              }) else { return nil }
        return best
    }

    /// Per-share change between the two same-exhibit quarters.
    var epsChange: Decimal? { eps.map { $0.current.amount - $0.prior.amount } }
}

// MARK: - Filing watch feed

/// The decoded feed. Optional TSM monthly-revenue fields decode leniently (a bad value becomes nil);
/// call `validate(companies:now:)` before trusting items or links.
struct OwnerFilingWatch: Decodable, Equatable {
    enum Status: String, Decodable {
        case starting, active
        case checkFailed = "check_failed"
    }

    struct Issuer: Decodable, Equatable, Identifiable {
        let cik: String
        let symbols: [String]
        let state: String
        let checkedAt: String?

        var id: String { cik }
    }

    struct Item: Decodable, Equatable, Identifiable {
        enum Status: String, Decodable {
            case queued, running, ready, failed
            case needsSourceSelection = "needs_source_selection"
            case budgetExhausted = "budget_exhausted"
            case filingAvailable = "filing_available"
        }

        enum NoticeKind: String, Decodable {
            case earningsRelease = "earnings_release"
            case financialStatementNotice = "financial_statement_notice"
            case acquisitionOrDisposition = "acquisition_or_disposition"
            case materialAgreement = "material_agreement"
            case directorOrOfficerNotice = "director_or_officer_notice"
        }

        let symbol: String
        let eventId: String
        let form: String
        let publishedAt: String
        let sourceUrl: String
        let status: Status
        let versionId: String?
        let noticeKind: NoticeKind?
        /// Optional `reported_revenue` (sec-earnings-revenue-v1). Decoded leniently: malformed data
        /// drops only this figure, never the filing notice or its brief route. Use
        /// `verifiedRevenue(now:)`, never this raw value, for display.
        let reportedRevenue: ReportedRevenueWire?
        let reportedOperatingIncome: OperatingIncomeWire?
        let reportedEps: ReportedEPSWire?
        let reportedMonthlyRevenue: MonthlyRevenueWire?
        let reportedOutlook: OutlookWire?
        let reportedGuidance: BroadcomGuidanceWire?
        let reportedCashDistribution: CashDistributionWire?
        let reportedCurrentEvent: CurrentEventWire?

        var id: String { eventId }

        var filedDay: String? {
            guard let accepted = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true) else { return nil }
            if publishedAt.count == 10 { return publishedAt }
            return accepted.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "America/New_York") ?? .gmt)
                .year().month().day().dateSeparator(.dash))
        }

        var isMaterialDisclosure: Bool {
            ["10-K", "10-Q", "20-F", "40-F"].contains(form.replacingOccurrences(of: "/A", with: "")) || noticeKind != nil
                || verifiedCurrentEvent(now: .now)?.shouldLead == true
        }

        private enum CodingKeys: String, CodingKey {
            case symbol, eventId, form, publishedAt, sourceUrl, status, versionId, noticeKind
            case reportedRevenue, reportedOperatingIncome, reportedEps, reportedMonthlyRevenue, reportedOutlook, reportedGuidance, reportedCashDistribution
            case reportedCurrentEvent
        }

        init(symbol: String, eventId: String, form: String, publishedAt: String, sourceUrl: String,
             status: Status, versionId: String?, reportedRevenue: ReportedRevenueWire? = nil, reportedMonthlyRevenue: MonthlyRevenueWire? = nil,
             noticeKind: NoticeKind? = nil, reportedEps: ReportedEPSWire? = nil, reportedOutlook: OutlookWire? = nil,
             reportedCashDistribution: CashDistributionWire? = nil, reportedGuidance: BroadcomGuidanceWire? = nil,
             reportedOperatingIncome: OperatingIncomeWire? = nil, reportedCurrentEvent: CurrentEventWire? = nil) {
            self.symbol = symbol; self.eventId = eventId; self.form = form; self.publishedAt = publishedAt
            self.sourceUrl = sourceUrl; self.status = status; self.versionId = versionId; self.reportedRevenue = reportedRevenue
            self.reportedMonthlyRevenue = reportedMonthlyRevenue
            self.noticeKind = noticeKind
            self.reportedEps = reportedEps
            self.reportedOutlook = reportedOutlook
            self.reportedGuidance = reportedGuidance
            self.reportedCashDistribution = reportedCashDistribution
            self.reportedOperatingIncome = reportedOperatingIncome
            self.reportedCurrentEvent = reportedCurrentEvent
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            symbol = try values.decode(String.self, forKey: .symbol)
            eventId = try values.decode(String.self, forKey: .eventId)
            form = try values.decode(String.self, forKey: .form)
            publishedAt = try values.decode(String.self, forKey: .publishedAt)
            sourceUrl = try values.decode(String.self, forKey: .sourceUrl)
            status = try values.decode(Status.self, forKey: .status)
            versionId = try values.decodeIfPresent(String.self, forKey: .versionId)
            noticeKind = ["8-K", "8-K/A"].contains(form) ? (try? values.decodeIfPresent(NoticeKind.self, forKey: .noticeKind)) ?? nil : nil
            reportedRevenue = (try? values.decodeIfPresent(ReportedRevenueWire.self, forKey: .reportedRevenue)) ?? nil
            reportedOperatingIncome = (try? values.decodeIfPresent(OperatingIncomeWire.self, forKey: .reportedOperatingIncome)) ?? nil
            reportedEps = (try? values.decodeIfPresent(ReportedEPSWire.self, forKey: .reportedEps)) ?? nil
            reportedMonthlyRevenue = (try? values.decodeIfPresent(MonthlyRevenueWire.self, forKey: .reportedMonthlyRevenue)) ?? nil
            reportedOutlook = (try? values.decodeIfPresent(OutlookWire.self, forKey: .reportedOutlook)) ?? nil
            reportedGuidance = (try? values.decodeIfPresent(BroadcomGuidanceWire.self, forKey: .reportedGuidance)) ?? nil
            reportedCashDistribution = (try? values.decodeIfPresent(CashDistributionWire.self, forKey: .reportedCashDistribution)) ?? nil
            reportedCurrentEvent = (try? values.decodeIfPresent(CurrentEventWire.self, forKey: .reportedCurrentEvent)) ?? nil
        }

        func matches(_ draft: OwnerDraft, issuer: ResearchCompany?) -> Bool {
            draft.versionId == versionId && draft.eventId == eventId && draft.company.symbol == symbol &&
                draft.company.cik == issuer?.cik
        }
    }

    struct CurrentEventWire: Decodable, Equatable {
        struct EquityPlacement: Decodable, Equatable {
            let privateShares: String
            let pricePerShare: String
            let publicShares: String
            let issuerPublicShares: String
            let sellerPublicShares: String
            let combinedGross: String
        }

        struct Leadership: Decodable, Equatable {
            let chiefExecutive: String
            let chiefFinancialOfficer: String
        }

        let schemaVersion: String
        let kind: String
        let sourceUrl: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String?
        let amount: String?
        let activityDate: String?
        let previousAmount: String?
        let period: String?
        let equityPlacement: EquityPlacement?
        let leadership: Leadership?
    }

    enum VerifiedCurrentEvent: Equatable {
        struct EquityPlacement: Equatable {
            let date: String
            let privateProceeds: Decimal
            let privateShares: Int
            let pricePerShare: Decimal
            let publicShares: Int
            let issuerPublicShares: Int
            let sellerPublicShares: Int
            let combinedGross: Decimal
        }

        case debtOffering(amount: Decimal, date: String)
        case dividendAdjustment(amount: Decimal, previous: Decimal, fiscalPeriod: String, payment: String)
        case buildingAcquisitions(amount: Decimal, month: String)
        case equityPlacement(EquityPlacement)
        case ceoReinstatement(name: String, continuingCFO: String, date: String)

        var title: String {
            switch self {
            case .debtOffering: "Canadian-dollar debt offering"
            case .dividendAdjustment: "Cash dividend adjustment"
            case .buildingAcquisitions: "Buildings and facilities acquisitions"
            case .equityPlacement: "IPO and private placement"
            case .ceoReinstatement: "CEO reinstatement"
            }
        }

        var shouldLead: Bool {
            if case .dividendAdjustment = self { return false }
            return true
        }
    }

    struct CashDistributionWire: Decodable, Equatable {
        let schemaVersion: String
        let exhibitUrl: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String
        let reportedPeriodEnd: String
        let amountPerShare: String
        let recordDate: String
        let paymentDate: String
    }

    struct OperatingIncomeWire: Decodable, Equatable {
        struct Period: Decodable, Equatable {
            let periodEnd: String
            let operatingMillions: String
            let otherMillions: String
            let pretaxMillions: String
        }
        let schemaVersion: String
        let exhibitUrl: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String?
        let current: Period
        let prior: Period
    }

    struct VerifiedOperatingIncome: Equatable {
        struct Period: Equatable {
            let operating: Decimal
            let other: Decimal
            let pretax: Decimal
        }
        let current: Period
        let prior: Period
        let currency: String?
    }

    struct VerifiedCashDistribution: Equatable {
        let amountPerShare: Decimal
        let currency: String
        let recordDay: String
        let paymentDay: String
        let publishedAt: String
        let retrievedAt: String
        let exhibit: URL
    }

    struct OutlookWire: Decodable, Equatable {
        let schemaVersion: String
        let exhibitUrl: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String?
        let fiscalYear: Int
        let fiscalQuarter: Int
        let reportedFiscalYear: Int?
        let reportedFiscalQuarter: Int?
        let reportedPeriodEnd: String
        let revenueMidpointMillions: String
        let revenueTolerancePercent: String
        let grossMarginLow: String?
        let grossMarginHigh: String?
        let additionalWeek: Bool
        let excludesChinaDataCenterCompute: Bool
    }

    struct VerifiedOutlook: Equatable {
        struct FiscalPeriod: Equatable {
            let year: Int
            let quarter: Int
            var next: Self { quarter == 4 ? .init(year: year + 1, quarter: 1) : .init(year: year, quarter: quarter + 1) }
        }

        let fiscalYear: Int
        let fiscalQuarter: Int
        let reportedFiscalPeriod: FiscalPeriod?
        let currency: String?
        let revenueMillions: ClosedRange<Decimal>
        let grossMargin: ClosedRange<Decimal>?
        let additionalWeek: Bool
        let excludesChinaDataCenterCompute: Bool
        let exhibit: URL
    }

    struct BroadcomGuidanceWire: Decodable, Equatable {
        let schemaVersion: String
        let exhibitUrl: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String
        let reportedPeriodEnd: String
        let fiscalYear: Int
        let fiscalQuarter: Int
        let targetPeriodEnd: String
        let approximateRevenueMillions: String
        let nonGaapOperatingMargin: String?
    }

    struct VerifiedBroadcomGuidance: Equatable {
        let fiscalYear: Int
        let fiscalQuarter: Int
        let targetPeriodEnd: String
        let approximateRevenueMillions: Decimal
        let nonGAAPOperatingMargin: Decimal?
        let publishedAt: String
        let exhibit: URL
    }

    struct ReportedEPSWire: Decodable, Equatable {
        struct Period: Decodable, Equatable {
            let periodEnd: String
            let amountPerShare: String
        }
        let schemaVersion: String
        let exhibitUrl: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String?
        let unitLabel: String
        let current: Period
        let prior: Period
    }

    struct VerifiedEPS: Equatable {
        struct Period: Equatable {
            let end: String
            let amount: Decimal
        }
        let current: Period
        let prior: Period
        let currency: String?
        let exhibit: URL
    }

    /// Wire shape of `reported_revenue`. Field names follow ResearchJSON's snake_case conversion.
    struct ReportedRevenueWire: Decodable, Equatable {
        struct Period: Decodable, Equatable {
            let periodEnd: String
            let amountMillions: String
            var grossProfitMillions: String? = nil
            var costOfRevenueMillions: String? = nil
        }
        let schemaVersion: String
        let exhibitUrl: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String?
        let current: Period
        let prior: Period
    }

    /// A reported-revenue comparison that passed every check against its own filing item.
    struct VerifiedRevenue: Equatable {
        struct Period: Equatable {
            let periodEnd: String
            let amountMillions: Decimal
        }
        struct GrossMargin: Equatable {
            let current: Decimal
            let prior: Decimal
            var changePoints: Decimal { (current - prior) * 100 }
        }
        let current: Period
        let prior: Period
        /// Year over year in percent, computed from the exact Decimal amounts.
        let changePercent: Decimal
        /// "USD" only when the original text proved it; otherwise nil ("reported millions").
        let currency: String?
        let exhibit: URL
        let sourceSHA256: String
        var grossMargin: GrossMargin? = nil
    }

    struct MonthlyRevenueWire: Decodable, Equatable {
        struct Period: Decodable, Equatable {
            let periodEnd: String
            let amountThousands: String
        }
        let schemaVersion: String
        let sourceSha256: String
        let retrievedAt: String
        let currency: String
        let current: Period
        let prior: Period
    }

    struct VerifiedMonthlyRevenue: Equatable {
        let eventID: String
        let currentEnd: String
        let priorEnd: String
        let currentTWD: Decimal
        let priorTWD: Decimal
        /// Year-over-year ratio. A zero prior period has no comparable percentage.
        let change: Decimal?
        let filing: URL
    }

    let schemaVersion: String
    let lastCheckedAt: String?
    let nextCheckAt: String?
    let status: Status
    let issuers: [Issuer]
    let items: [Item]
    let budgetStatus: String?
    private let tsmMonthlyRevenue: Item?
    private let tsmMonthlyRevenueHistory: [Item]?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, lastCheckedAt, nextCheckAt, status, issuers, items, budgetStatus, tsmMonthlyRevenue, tsmMonthlyRevenueHistory
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        lastCheckedAt = try values.decodeIfPresent(String.self, forKey: .lastCheckedAt)
        nextCheckAt = try values.decodeIfPresent(String.self, forKey: .nextCheckAt)
        status = try values.decode(Status.self, forKey: .status)
        issuers = try values.decode([Issuer].self, forKey: .issuers)
        items = try values.decode([Item].self, forKey: .items)
        budgetStatus = try values.decodeIfPresent(String.self, forKey: .budgetStatus)
        tsmMonthlyRevenue = (try? values.decodeIfPresent(Item.self, forKey: .tsmMonthlyRevenue)) ?? nil
        tsmMonthlyRevenueHistory = (try? values.decodeIfPresent([Item].self, forKey: .tsmMonthlyRevenueHistory)) ?? nil
    }

    func latestTSMMonthlyRevenue(now: Date) -> VerifiedMonthlyRevenue? {
        guard issuers.contains(where: { $0.cik == "0001046179" && $0.symbols.contains("TSM") }) else { return nil }
        return tsmMonthlyRevenue?.verifiedMonthlyRevenue(now: now)
    }

    func tsmMonthlyRevenueSeries(now: Date) -> [VerifiedMonthlyRevenue] {
        guard issuers.contains(where: { $0.cik == "0001046179" && $0.symbols.contains("TSM") }) else { return [] }
        let latest = latestTSMMonthlyRevenue(now: now)
        guard let history = tsmMonthlyRevenueHistory, history.count <= 12 else { return latest.map { [$0] } ?? [] }
        var reports: [String: VerifiedMonthlyRevenue] = [:]
        var ambiguousMonths = Set<String>()
        let verified = history.compactMap { $0.verifiedMonthlyRevenue(now: now) } + (latest.map { [$0] } ?? [])
        for report in verified {
            if let previous = reports[report.currentEnd], previous != report { ambiguousMonths.insert(report.currentEnd) }
            reports[report.currentEnd] = report
        }
        let newestFirst = reports.values.filter { !ambiguousMonths.contains($0.currentEnd) }
            .sorted { $0.currentEnd > $1.currentEnd }
        return Array(newestFirst.prefix(12))
    }

    /// The feed can include a retained monthly filing outside the monitor's rolling event list.
    func retainedMonthlyItem(now: Date) -> Item? {
        guard latestTSMMonthlyRevenue(now: now) != nil, let item = tsmMonthlyRevenue,
              (item.status == .ready) == (item.versionId != nil),
              item.versionId.map(OwnerResearchValidator.versionID) ?? true else { return nil }
        return item
    }

    /// The most recently published item whose brief is ready.
    var newestReady: Item? {
        items.lazy.filter { $0.status == .ready }.max { Self.published($0) < Self.published($1) }
    }

    /// True when the last active check found every issuer quiet.
    var latestCheckWasQuiet: Bool {
        status == .active && !issuers.isEmpty && issuers.allSatisfy {
            $0.state == "quiet" && $0.checkedAt != nil
        }
    }

    /// The monitor missed its schedule: more than 5 minutes past `nextCheckAt`.
    func checkIsOverdue(at now: Date) -> Bool {
        nextCheckAt.flatMap { OwnerFilingCheckValidator.timestamp($0) }
            .map { $0.addingTimeInterval(5 * 60) < now } ?? false
    }

    /// An active batch can still contain missed checks for individual issuers.
    func recentIssuerCheck(_ cik: String, at now: Date) -> Date? {
        guard status == .active, !checkIsOverdue(at: now),
              let issuer = issuers.first(where: { $0.cik == cik }),
              Self.verifiedIssuerStates.contains(issuer.state),
              let checked = issuer.checkedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
              Self.isRecentCheck(checked, at: now) else { return nil }
        return checked
    }

    /// A check counts as recent for 45 minutes.
    static func isRecentCheck(_ checked: Date, at now: Date) -> Bool {
        checked <= now && now.timeIntervalSince(checked) <= 45 * 60
    }

    private static let verifiedIssuerStates: Set<String> = [
        "baseline", "checked", "quiet", "policy_unavailable", "no_eligible_filing", "requires_source_verification"
    ]

    /// Checks schema version, size caps (16 issuers, 100 items), uniqueness and timestamps, then binds
    /// each issuer and item link to the authenticated company registry. Throws `invalidResponse`.
    func validate(companies: [ResearchCompany], now: Date) throws {
        let deadline = now.addingTimeInterval(5 * 60)
        guard schemaVersion == "owner-filing-watch-v1", issuers.count <= 16, items.count <= 100,
              Set(issuers.map(\.cik)).count == issuers.count,
              Set(items.map(\.eventId)).count == items.count,
              (status != .active || lastCheckedAt != nil),
              lastCheckedAt.map({ Self.date($0, by: deadline) }) ?? true,
              nextCheckAt.map({ OwnerFilingCheckValidator.timestamp($0) != nil }) ?? true else {
            throw OwnerResearchError.invalidResponse
        }
        // The authenticated company registry also binds each external source link
        // to its expected issuer and accession rather than trusting a returned URL.
        var watched: [String: String] = [:]
        for issuer in issuers {
            guard (1...16).contains(issuer.symbols.count), Self.matches(issuer.cik, #"\A[0-9]{10}\z"#),
                  Self.matches(issuer.state, #"\A[a-z_]{1,50}\z"#),
                  issuer.checkedAt.map({ Self.date($0, by: deadline) }) ?? true else {
                throw OwnerResearchError.invalidResponse
            }
            for symbol in issuer.symbols {
                guard watched[symbol] == nil, companies.contains(where: { $0.symbol == symbol && $0.cik == issuer.cik }) else {
                    throw OwnerResearchError.invalidResponse
                }
                watched[symbol] = issuer.cik
            }
        }
        for item in items {
            guard let cik = watched[item.symbol], let issuer = UInt64(cik), issuer > 0,
                  Self.forms.contains(item.form), Self.date(item.publishedAt, by: deadline, calendarDay: true),
                  Self.matches(item.eventId, "\\Asec:" + cik + #":[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#),
                  (item.status == .ready) == (item.versionId != nil),
                  item.versionId.map(OwnerResearchValidator.versionID) ?? true else {
                throw OwnerResearchError.invalidResponse
            }
            let accession = item.eventId.suffix(20).replacingOccurrences(of: "-", with: "")
            let prefix = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession)/"
            let filename = String(item.sourceUrl.dropFirst(prefix.count))
            guard item.sourceUrl.hasPrefix(prefix), Self.matches(filename, #"\A[A-Za-z0-9_.-]{1,200}\z"#),
                  filename != ".", filename != ".." else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }

    /// Issuers whose exact 8-K item may carry a reported-revenue figure.
    static let reportedRevenueIssuers: [String: String] = [
        "AAPL": "0000320193", "GOOG": "0001652044", "NVDA": "0001045810", "AMD": "0000002488", "AVGO": "0001730168",
        "ADI": "0000006281", "ADSK": "0000769397", "ALAB": "0001736297", "AMAT": "0000006951", "ANET": "0001596532", "CLS": "0001030894", "CRWD": "0001535527",
        "DELL": "0001571996", "HPE": "0001645590", "LRCX": "0000707549", "MSFT": "0000789019", "PLTR": "0001321655",
        "RKLB": "0001819994", "WDAY": "0001327811", "ZS": "0001713683"
    ]

    private static let forms: Set<String> = [
        "8-K", "8-K/A", "10-Q", "10-Q/A", "10-K", "10-K/A", "20-F", "6-K", "S-1", "S-1/A", "424B4", "FWP", "8-A12B"
    ]

    private static func date(_ value: String, by deadline: Date, calendarDay: Bool = false) -> Bool {
        OwnerFilingCheckValidator.timestamp(value, dateAllowed: calendarDay).map { $0 <= deadline } == true
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}

// MARK: - Verified figures
extension OwnerFilingWatch.Item {
    func verifiedCurrentEvent(now: Date) -> OwnerFilingWatch.VerifiedCurrentEvent? {
        guard let wire = reportedCurrentEvent, wire.schemaVersion == "sec-current-report-facts-v1",
              wire.sourceUrl == sourceUrl, Self.matches(wire.sourceSha256, #"\A[0-9a-f]{64}\z"#),
              let published = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true),
              let retrieved = OwnerFilingCheckValidator.timestamp(wire.retrievedAt),
              retrieved >= published, retrieved <= now.addingTimeInterval(5 * 60),
              let filedDay, let filed = OwnerFilingCheckValidator.timestamp(filedDay, dateAllowed: true) else { return nil }
        let issuer = switch (symbol, form, wire.currency) {
        case ("GOOG", "8-K", "CAD"): "0001652044"
        case ("TSM", "6-K", "TWD"): "0001046179"
        case ("ANT", "8-K", "USD"): "0002130357"
        case ("NVDA", "8-K", nil): "0001045810"
        default: ""
        }
        guard let cik = UInt64(issuer), Self.matches(eventId, "\\Asec:" + issuer + #":[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#) else { return nil }
        let accession = eventId.suffix(20).replacingOccurrences(of: "-", with: "")
        let prefix = "https://www.sec.gov/Archives/edgar/data/\(cik)/\(accession)/"
        let filename = String(sourceUrl.dropFirst(prefix.count))
        guard sourceUrl.hasPrefix(prefix), Self.matches(filename, #"\A[A-Za-z0-9][A-Za-z0-9_.-]{0,194}\.html?\z"#),
              !filename.contains("..") else { return nil }
        if symbol == "NVDA" {
            guard wire.kind == "ceo_reinstatement", noticeKind == .directorOrOfficerNotice,
                  wire.amount == nil, wire.previousAmount == nil, wire.period == nil, wire.equityPlacement == nil,
                  let leadership = wire.leadership, leadership.chiefExecutive == "Jen-Hsun Huang",
                  leadership.chiefFinancialOfficer == "Colette M. Kress",
                  let day = wire.activityDate, day.count == 10,
                  filename == "nvda-\(day.replacingOccurrences(of: "-", with: "")).htm",
                  let effective = OwnerFilingCheckValidator.timestamp(day, dateAllowed: true),
                  (0...(7 * 86_400)).contains(filed.timeIntervalSince(effective)) else { return nil }
            return .ceoReinstatement(name: leadership.chiefExecutive, continuingCFO: leadership.chiefFinancialOfficer, date: day)
        }
        guard wire.leadership == nil, let amount = wire.amount.flatMap(Self.currentEventAmount) else { return nil }
        if symbol != "ANT", noticeKind != nil || wire.equityPlacement != nil { return nil }

        switch (symbol, wire.kind) {
        case ("GOOG", "debt_offering_closed"):
            guard wire.activityDate == filedDay, wire.previousAmount == nil, wire.period == nil, amount >= 1_000_000 else { return nil }
            return .debtOffering(amount: amount, date: filedDay)
        case ("TSM", "dividend_adjustment"):
            guard Self.matches(filename, #"\Atsm-dividendadjustment[a-z0-9-]{1,48}\.htm\z"#),
                  let period = wire.period, Self.matches(period, #"\A[0-9]{4}-Q[1-4]\z"#),
                  let fiscal = Int(period.prefix(4)), let year = Int(filedDay.prefix(4)), (year - 1...year).contains(fiscal),
                  let old = wire.previousAmount.flatMap(Self.currentEventAmount), old != amount,
                  let payment = wire.activityDate, payment.count == 10,
                  let paymentDate = OwnerFilingCheckValidator.timestamp(payment, dateAllowed: true),
                  (0...(365 * 86_400)).contains(paymentDate.timeIntervalSince(filed)) else { return nil }
            return .dividendAdjustment(amount: amount, previous: old, fiscalPeriod: period, payment: payment)
        case ("TSM", "monthly_building_acquisitions"):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            guard Self.matches(filename, #"\Atsm-monthend6k[a-z0-9-]{1,48}\.htm\z"#),
                  let month = wire.period, Self.matches(month, #"\A[0-9]{4}-(?:0[1-9]|1[0-2])\z"#),
                  wire.activityDate == nil, wire.previousAmount == nil, amount >= 1_000_000,
                  let first = OwnerFilingCheckValidator.timestamp(month + "-01", dateAllowed: true),
                  let end = calendar.dateInterval(of: .month, for: first)?.end.addingTimeInterval(-86_400),
                  (0...(62 * 86_400)).contains(filed.timeIntervalSince(end)) else { return nil }
            return .buildingAcquisitions(amount: amount, month: month)
        case ("ANT", "ipo_private_placement_closed"):
            guard noticeKind == nil || noticeKind == .materialAgreement,
                  Self.matches(filename, #"\Aant-[0-9]{8}\.htm\z"#), wire.previousAmount == nil, wire.period == nil,
                  let day = wire.activityDate, day.count == 10,
                  let closed = OwnerFilingCheckValidator.timestamp(day, dateAllowed: true),
                  (0...(14 * 86_400)).contains(filed.timeIntervalSince(closed)),
                  let placement = wire.equityPlacement,
                  let privateShares = Self.placementShareCount(placement.privateShares),
                  let publicShares = Self.placementShareCount(placement.publicShares),
                  let issuerShares = Self.placementShareCount(placement.issuerPublicShares),
                  let sellerShares = Self.placementShareCount(placement.sellerPublicShares),
                  issuerShares + sellerShares == publicShares,
                  let price = Self.currentEventAmount(placement.pricePerShare),
                  let gross = Self.currentEventAmount(placement.combinedGross), amount >= 1_000_000, amount < gross,
                  abs(Decimal(privateShares) * price - amount) <= 50_000_000,
                  abs(Decimal(publicShares + privateShares) * price - gross) <= 50_000_000 else { return nil }
            return .equityPlacement(.init(date: day, privateProceeds: amount, privateShares: privateShares,
                                          pricePerShare: price, publicShares: publicShares, issuerPublicShares: issuerShares,
                                          sellerPublicShares: sellerShares, combinedGross: gross))
        default:
            return nil
        }
    }

    private static func currentEventAmount(_ raw: String) -> Decimal? {
        guard matches(raw, #"\A(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,8})?\z"#),
              let amount = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")), amount > 0 else { return nil }
        return amount
    }

    private static func placementShareCount(_ raw: String) -> Int? {
        matches(raw, #"\A[1-9][0-9]{0,10}\z"#) ? Int(raw) : nil
    }

    /// TSMC monthly revenue (`sec-tsm-monthly-revenue-v1`, TWD): only for a TSM 6-K whose source file is
    /// that day's `tsm-revenue<YYYYMMDD>.htm` and whose periods are the month before filing and a year earlier.
    func verifiedMonthlyRevenue(now: Date) -> OwnerFilingWatch.VerifiedMonthlyRevenue? {
        guard symbol == "TSM", form == "6-K", matchesMonthlyReportID,
              let wire = reportedMonthlyRevenue, wire.schemaVersion == "sec-tsm-monthly-revenue-v1", wire.currency == "TWD",
              Self.matches(wire.sourceSha256, #"\A[0-9a-f]{64}\z"#),
              let published = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true),
              let retrieved = OwnerFilingCheckValidator.timestamp(wire.retrievedAt),
              retrieved >= published, retrieved <= now.addingTimeInterval(5 * 60) else { return nil }

        let accession = eventId.suffix(20).replacingOccurrences(of: "-", with: "")
        let prefix = "https://www.sec.gov/Archives/edgar/data/1046179/\(accession)/"
        let filename = String(sourceUrl.dropFirst(prefix.count))
        guard sourceUrl.hasPrefix(prefix), Self.matches(filename, #"\Atsm-revenue[0-9]{8}\.htm\z"#),
              let filing = URL(string: sourceUrl) else { return nil }
        var archiveCalendar = Calendar(identifier: .gregorian)
        archiveCalendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let filingDay = publishedAt.count == 10 ? publishedAt : Self.day(published, calendar: archiveCalendar)
        guard filename == "tsm-revenue\(filingDay.replacingOccurrences(of: "-", with: "")).htm" else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let filingDate = OwnerFilingCheckValidator.timestamp(filingDay, dateAllowed: true),
              let filingMonth = calendar.dateInterval(of: .month, for: filingDate),
              let currentEnd = calendar.date(byAdding: .day, value: -1, to: filingMonth.start),
              let priorMonth = calendar.date(byAdding: .year, value: -1, to: filingMonth.start),
              let priorEnd = calendar.date(byAdding: .day, value: -1, to: priorMonth),
              wire.current.periodEnd == Self.day(currentEnd, calendar: calendar),
              wire.prior.periodEnd == Self.day(priorEnd, calendar: calendar),
              let current = Self.monthlyAmount(wire.current.amountThousands),
              let prior = Self.monthlyAmount(wire.prior.amountThousands) else { return nil }
        return .init(eventID: eventId, currentEnd: wire.current.periodEnd, priorEnd: wire.prior.periodEnd,
                     currentTWD: current, priorTWD: prior, change: prior == 0 ? nil : (current - prior) / prior, filing: filing)
    }

    private var matchesMonthlyReportID: Bool {
        Self.matches(eventId, #"\Asec:0001046179:[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#)
    }

    private static func day(_ value: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: value)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private static func monthlyAmount(_ value: String) -> Decimal? {
        guard matches(value, #"\A(?:0|[1-9][0-9]{0,14})\z"#),
              let amount = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return amount * 1000
    }

    /// The release's comparable-quarter revenue, or nil when any check fails. Checks it against this
    /// item (issuer, accession, exact 8-K form, publication) and against `now`.
    func verifiedRevenue(now: Date) -> OwnerFilingWatch.VerifiedRevenue? {
        guard let wire = reportedRevenue, wire.schemaVersion == "sec-earnings-revenue-v1",
              form == "8-K", let cik = OwnerFilingWatch.reportedRevenueIssuers[symbol],
              eventId.hasPrefix("sec:\(cik):"), let issuer = UInt64(cik) else { return nil }
        // One direct HTML exhibit inside this exact filing's archive folder.
        let accession = eventId.suffix(20).replacingOccurrences(of: "-", with: "")
        let prefix = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession)/"
        let filename = String(wire.exhibitUrl.dropFirst(prefix.count))
        guard wire.exhibitUrl.hasPrefix(prefix), Self.matches(filename, #"\A[A-Za-z0-9_.-]{1,200}\.html?\z"#),
              !filename.hasPrefix("."), let exhibit = URL(string: wire.exhibitUrl),
              Self.matches(wire.sourceSha256, #"\A[0-9a-f]{64}\z"#),
              wire.currency == nil || wire.currency == "USD" else { return nil }
        // Acquired no earlier than the filing's publication and not in the future.
        guard let retrieved = OwnerFilingCheckValidator.timestamp(wire.retrievedAt),
              let published = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true),
              retrieved >= published, retrieved <= now.addingTimeInterval(5 * 60) else { return nil }
        // Comparable quarters: current ends on or before the publication day, one year after prior.
        guard let current = Self.period(wire.current), let prior = Self.period(wire.prior),
              let currentEnd = OwnerFilingCheckValidator.timestamp(current.periodEnd, dateAllowed: true),
              let priorEnd = OwnerFilingCheckValidator.timestamp(prior.periodEnd, dateAllowed: true),
              current.periodEnd <= String(publishedAt.prefix(10)) else { return nil }
        let days = Int((currentEnd.timeIntervalSince(priorEnd) / 86_400).rounded())
        guard (350...380).contains(days) else { return nil }
        let change = (current.amountMillions - prior.amountMillions) / prior.amountMillions * 100
        guard !change.isNaN else { return nil }
        let margin: OwnerFilingWatch.VerifiedRevenue.GrossMargin?
        if ["NVDA", "AAPL", "RKLB"].contains(symbol),
           let currentProfit = Self.grossProfit(wire.current, revenue: current.amountMillions),
           let priorProfit = Self.grossProfit(wire.prior, revenue: prior.amountMillions) {
            margin = .init(current: currentProfit / current.amountMillions, prior: priorProfit / prior.amountMillions)
        } else {
            margin = nil
        }
        return .init(current: current, prior: prior, changePercent: change, currency: wire.currency,
                     exhibit: exhibit, sourceSHA256: wire.sourceSha256, grossMargin: margin)
    }

    func verifiedOperatingIncome(now: Date) -> OwnerFilingWatch.VerifiedOperatingIncome? {
        guard symbol == "GOOG", let wire = reportedOperatingIncome, wire.schemaVersion == "sec-earnings-operating-income-v1",
              let revenue = verifiedRevenue(now: now), wire.exhibitUrl == revenue.exhibit.absoluteString,
              wire.sourceSha256 == revenue.sourceSHA256, wire.currency == revenue.currency,
              wire.current.periodEnd == revenue.current.periodEnd, wire.prior.periodEnd == revenue.prior.periodEnd,
              let retrieved = OwnerFilingCheckValidator.timestamp(wire.retrievedAt),
              let published = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true), retrieved >= published,
              retrieved <= now.addingTimeInterval(5 * 60),
              let current = Self.incomePeriod(wire.current), let prior = Self.incomePeriod(wire.prior) else { return nil }
        return .init(current: current, prior: prior, currency: wire.currency)
    }

    private static func incomePeriod(_ wire: OwnerFilingWatch.OperatingIncomeWire.Period) -> OwnerFilingWatch.VerifiedOperatingIncome.Period? {
        func value(_ raw: String) -> Decimal? {
            guard Self.matches(raw, #"\A-?(?:0|[1-9][0-9]{0,13})\z"#) else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard let operating = value(wire.operatingMillions), let other = value(wire.otherMillions),
              let pretax = value(wire.pretaxMillions), operating + other == pretax else { return nil }
        return .init(operating: operating, other: other, pretax: pretax)
    }

    /// Binds EPS to the exact already-verified exhibit and quarter columns.
    func verifiedDilutedEPS(now: Date) -> OwnerFilingWatch.VerifiedEPS? {
        guard let wire = reportedEps, wire.schemaVersion == "sec-earnings-diluted-eps-v1",
              let revenue = verifiedRevenue(now: now),
              wire.exhibitUrl == revenue.exhibit.absoluteString, wire.sourceSha256 == revenue.sourceSHA256,
              wire.retrievedAt == reportedRevenue?.retrievedAt, wire.currency == revenue.currency,
              wire.unitLabel == "reported dollars per diluted share",
              wire.current.periodEnd == revenue.current.periodEnd, wire.prior.periodEnd == revenue.prior.periodEnd else { return nil }
        func period(_ entry: OwnerFilingWatch.ReportedEPSWire.Period) -> OwnerFilingWatch.VerifiedEPS.Period? {
            guard Self.matches(entry.amountPerShare, #"\A-?(?:0|[1-9][0-9]{0,9})(?:\.[0-9]{1,8})?\z"#),
                  let value = Decimal(string: entry.amountPerShare, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            return .init(end: entry.periodEnd, amount: value)
        }
        guard let current = period(wire.current), let prior = period(wire.prior) else { return nil }
        return .init(current: current, prior: prior, currency: wire.currency, exhibit: revenue.exhibit)
    }

    func verifiedOutlook(now: Date) -> OwnerFilingWatch.VerifiedOutlook? {
        func amount(_ raw: String) -> Decimal? {
            guard Self.matches(raw, #"\A(?:0|[1-9][0-9]{0,7})(?:\.[0-9]{1,4})?\z"#) else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard symbol == "NVDA", let wire = reportedOutlook, wire.schemaVersion == "sec-nvidia-quarterly-outlook-v1",
              let revenue = verifiedRevenue(now: now), wire.currency == revenue.currency,
              wire.exhibitUrl == revenue.exhibit.absoluteString,
              wire.reportedPeriodEnd == revenue.current.periodEnd, Self.matches(wire.sourceSha256, #"\A[0-9a-f]{64}\z"#),
              let issued = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true),
              let observed = OwnerFilingCheckValidator.timestamp(wire.retrievedAt), issued <= observed,
              observed <= now.addingTimeInterval(60), let year = Int(publishedAt.prefix(4)),
              (year...(year + 1)).contains(wire.fiscalYear), (1...4).contains(wire.fiscalQuarter),
              let midpoint = amount(wire.revenueMidpointMillions), midpoint > 0,
              let tolerance = amount(wire.revenueTolerancePercent), tolerance > 0, tolerance <= 25 else { return nil }
        let margin: ClosedRange<Decimal>?
        if wire.grossMarginLow == nil, wire.grossMarginHigh == nil {
            margin = nil
        } else {
            guard let low = wire.grossMarginLow.flatMap(amount), let high = wire.grossMarginHigh.flatMap(amount),
                  low > 0, high >= low, high <= 100 else { return nil }
            margin = low...high
        }
        let reportedFiscalPeriod: OwnerFilingWatch.VerifiedOutlook.FiscalPeriod?
        switch (wire.reportedFiscalYear, wire.reportedFiscalQuarter) {
        case (nil, nil): reportedFiscalPeriod = nil
        case let (year?, quarter?):
            guard (2000...2100).contains(year), (1...4).contains(quarter) else { return nil }
            let period = OwnerFilingWatch.VerifiedOutlook.FiscalPeriod(year: year, quarter: quarter)
            guard period.next == .init(year: wire.fiscalYear, quarter: wire.fiscalQuarter) else { return nil }
            reportedFiscalPeriod = period
        default: return nil
        }
        let delta = midpoint * tolerance / 100
        return .init(fiscalYear: wire.fiscalYear, fiscalQuarter: wire.fiscalQuarter, reportedFiscalPeriod: reportedFiscalPeriod, currency: wire.currency,
                     revenueMillions: (midpoint - delta)...(midpoint + delta), grossMargin: margin,
                     additionalWeek: wire.additionalWeek, excludesChinaDataCenterCompute: wire.excludesChinaDataCenterCompute,
                     exhibit: revenue.exhibit)
    }

    func verifiedBroadcomGuidance(now: Date) -> OwnerFilingWatch.VerifiedBroadcomGuidance? {
        func amount(_ raw: String, pattern: String) -> Decimal? {
            guard Self.matches(raw, pattern) else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard symbol == "AVGO", let wire = reportedGuidance, wire.schemaVersion == "sec-broadcom-quarterly-guidance-v1",
              let revenue = verifiedRevenue(now: now), revenue.currency == "USD", wire.currency == "USD",
              wire.exhibitUrl == revenue.exhibit.absoluteString, wire.reportedPeriodEnd == revenue.current.periodEnd,
              Self.matches(wire.sourceSha256, #"\A[0-9a-f]{64}\z"#),
              let issued = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true),
              let observed = OwnerFilingCheckValidator.timestamp(wire.retrievedAt), issued <= observed, observed <= now.addingTimeInterval(60),
              let current = OwnerFinancialHistory.calendarDay(wire.reportedPeriodEnd),
              let target = OwnerFinancialHistory.calendarDay(wire.targetPeriodEnd), issued < target,
              (77...105).contains(Int(target.timeIntervalSince(current) / 86_400)), (1...4).contains(wire.fiscalQuarter),
              let year = Int(wire.targetPeriodEnd.prefix(4)), (year...(year + 1)).contains(wire.fiscalYear),
              let projected = amount(wire.approximateRevenueMillions, pattern: #"\A[1-9][0-9]{0,6}(?:\.[0-9]{1,3})?\z"#) else { return nil }
        let margin: Decimal?
        if let raw = wire.nonGaapOperatingMargin {
            guard let value = amount(raw, pattern: #"\A[0-9]{1,3}(?:\.[0-9]{1,3})?\z"#), 0 < value, value <= 100 else { return nil }
            margin = value
        } else {
            margin = nil
        }
        return .init(fiscalYear: wire.fiscalYear, fiscalQuarter: wire.fiscalQuarter, targetPeriodEnd: wire.targetPeriodEnd,
                     approximateRevenueMillions: projected, nonGAAPOperatingMargin: margin,
                     publishedAt: publishedAt, exhibit: revenue.exhibit)
    }

    func verifiedCashDistribution(now: Date) -> OwnerFilingWatch.VerifiedCashDistribution? {
        guard symbol == "NVDA", let wire = reportedCashDistribution,
              wire.schemaVersion == "sec-quarterly-cash-distribution-v1", wire.currency == "USD",
              let revenue = verifiedRevenue(now: now), wire.exhibitUrl == revenue.exhibit.absoluteString,
              wire.reportedPeriodEnd == revenue.current.periodEnd, Self.matches(wire.sourceSha256, #"\A[0-9a-f]{64}\z"#),
              let issued = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true),
              let issuedDay = OwnerFinancialHistory.calendarDay(String(publishedAt.prefix(10))),
              let observed = OwnerFilingCheckValidator.timestamp(wire.retrievedAt), issued <= observed,
              observed <= now.addingTimeInterval(60),
              let record = OwnerFinancialHistory.calendarDay(wire.recordDate),
              let payment = OwnerFinancialHistory.calendarDay(wire.paymentDate),
              issuedDay <= record, record <= payment, payment.timeIntervalSince(issuedDay) <= 120 * 86_400,
              Self.matches(wire.amountPerShare, #"\A(?:0|[1-9][0-9]{0,2})(?:\.[0-9]{1,6})?\z"#),
              let amount = Decimal(string: wire.amountPerShare, locale: Locale(identifier: "en_US_POSIX")),
              0 < amount, amount <= 100 else { return nil }
        return .init(amountPerShare: amount, currency: wire.currency, recordDay: wire.recordDate,
                     paymentDay: wire.paymentDate, publishedAt: publishedAt, retrievedAt: wire.retrievedAt, exhibit: revenue.exhibit)
    }

    /// An ISO calendar date and a positive decimal: 1–14 digits, no leading zero, up to 4 decimals.
    private static func period(_ wire: OwnerFilingWatch.ReportedRevenueWire.Period) -> OwnerFilingWatch.VerifiedRevenue.Period? {
        guard matches(wire.periodEnd, #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#),
              let amount = millions(wire.amountMillions),
              amount > 0 else { return nil }
        return .init(periodEnd: wire.periodEnd, amountMillions: amount)
    }

    private static func grossProfit(_ wire: OwnerFilingWatch.ReportedRevenueWire.Period, revenue: Decimal) -> Decimal? {
        guard let gross = wire.grossProfitMillions.flatMap(millions),
              let cost = wire.costOfRevenueMillions.flatMap(millions), gross + cost == revenue else { return nil }
        return gross
    }

    private static func millions(_ raw: String) -> Decimal? {
        guard matches(raw, #"\A(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,4})?\z"#) else { return nil }
        return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}

// MARK: - Lead and recent filings
extension OwnerFilingWatch {
    /// The What changed card's filing. The newest ready brief, unless a more recently published
    /// filing already carries a verified reported figure (sec-earnings-revenue-v1), even while its
    /// own brief is queued, running or failed. A filing without that figure never displaces a ready
    /// brief. Equal publication times keep the ready brief.
    func lead(now: Date, matching include: (Item) -> Bool = { _ in true }, allowingNotice: Bool = false,
              preferNewestMaterial: Bool = false) -> Item? {
        let eligible = items.filter(include)
        let ready = eligible.filter { $0.status == .ready && $0.versionId != nil }.max { Self.published($0) < Self.published($1) }
        let verified = eligible.filter { $0.id != ready?.id && ($0.verifiedRevenue(now: now) != nil
            || $0.verifiedMonthlyRevenue(now: now) != nil || $0.verifiedCurrentEvent(now: now)?.shouldLead == true) }
        let featured = ([ready].compactMap { $0 } + verified).max { Self.published($0) < Self.published($1) }
        if preferNewestMaterial,
           let newest = eligible.filter(\.isMaterialDisclosure).max(by: { Self.published($0) < Self.published($1) }),
           featured.map({ Self.published(newest) > Self.published($0) }) ?? true {
            return newest
        }
        return featured ?? (allowingNotice ? eligible.max { Self.published($0) < Self.published($1) } : nil)
    }

    func filingUpdate(symbol: String, eventID: String, now: Date) -> Item? {
        let matches: (Item) -> Bool = { $0.symbol == symbol && $0.id == eventID }
        return items.first(where: matches) ?? retainedMonthlyItem(now: now).flatMap { matches($0) ? $0 : nil }
    }

    private static func published(_ item: Item) -> Date {
        OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true) ?? .distantPast
    }
}

extension OwnerFilingWatch {
    /// Filings the monitor has checked for one issuer, for the company page's Sources.
    struct RecentFilings: Equatable {
        /// Newest first, at most the requested limit.
        let items: [Item]
        let checkedAt: String
    }

    /// How far back a filing still counts as recent on a company page.
    static let recentFilingWindow: TimeInterval = 180 * 86_400

    /// Recent filings for `company`'s issuer, or nil when there are none to show. The receipt
    /// must already have passed `validate`, which binds every item and link to its issuer.
    ///
    /// The issuer is the canonical CIK: `company` must be a registered symbol with that CIK, so a
    /// second share class of the same issuer gets the same official filings and another issuer
    /// never does. Items older than `recentFilingWindow` or dated after `now` are left out; the
    /// SEC index stays the way to older filings.
    func recentFilings(for company: ResearchCompany, companies: [ResearchCompany], now: Date, limit: Int = 3) -> RecentFilings? {
        guard status == .active, !checkIsOverdue(at: now), limit > 0, !company.cik.isEmpty,
              companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }),
              let issuer = issuers.first(where: { $0.cik == company.cik }),
              let checkedAt = issuer.checkedAt else { return nil }
        let earliest = now.addingTimeInterval(-Self.recentFilingWindow), latest = now.addingTimeInterval(5 * 60)
        let dated = items.compactMap { item -> (item: Item, published: Date)? in
            guard issuer.symbols.contains(item.symbol), item.eventId.hasPrefix("sec:\(issuer.cik):"),
                  let published = OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true),
                  published >= earliest, published <= latest else { return nil }
            return (item, published)
        }
        // Publication order, newest first; the accession breaks a tie the same way every time.
        let ordered = dated.sorted { $0.published == $1.published ? $0.item.eventId > $1.item.eventId : $0.published > $1.published }
        guard !ordered.isEmpty else { return nil }
        return RecentFilings(items: ordered.prefix(limit).map(\.item), checkedAt: checkedAt)
    }
}
