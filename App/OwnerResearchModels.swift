//
//  OwnerResearchModels.swift
//  Kea
//
//  Decodable receipts for most owner-server reads, each with a `validate` method that checks its
//  `schemaVersion` and binds it to the request (symbol, CIK, listing): trailing financials, valuation
//  reference, reported stock screen, SEC listing search/detail/peers/report/watch, insider history,
//  listing analyst data and market prices, brokerage options/portfolio, holdings filings, issuer
//  calendar and headlines, and the private brief records (`OwnerDraft`, `OwnerDraftSummary`,
//  `OwnerCompaniesResponse`) checked by `OwnerResearchValidator`. Fetched by OwnerResearchAPIClient.
//  Design: docs/design/ios-app.md
//  Design: docs/design/company-research.md
//

import Foundation

// MARK: - Revenue concept overrides

/// Issuers whose reported revenue uses a non-default XBRL concept (keyed by CIK), and the matching label.
enum ReportedRevenueConcept: String, Decodable {
    case includingAssessedTax = "RevenueFromContractWithCustomerIncludingAssessedTax"
    case netOfInterest = "RevenuesNetOfInterestExpense"
    case consolidatedTotal = "Revenues"

    static func required(for cik: String, metric: String = "revenue") -> Self? {
        guard metric == "revenue" else { return nil }
        switch cik {
        case "0001535527": return .includingAssessedTax
        case "0001818874": return .netOfInterest
        case "0001878848", "0001568651", "0000927628": return .consolidatedTotal
        default: return nil
        }
    }

    static func validNetInterestMarker(_ marker: Bool?, for cik: String, metric: String = "revenue") -> Bool {
        cik == "0000927628" && metric == "revenue" ? marker == true : marker == nil
    }

    static func label(_ base: String, concept: Self?, netOfInterest: Bool? = nil) -> String {
        concept == .netOfInterest || netOfInterest == true ? "Net revenue" : base
    }
}

// MARK: - Company reference receipts

/// Trailing-12-month figures (`sec-trailing-financials-v1`, `owner/v1/trailing-financials`), built from
/// the latest annual report or annual plus year-to-date filings.
struct SECTrailingFinancials: Decodable {
    enum Status: String, Decodable { case available, unavailable }

    struct Report: Decodable {
        enum Method: String, Decodable { case annual, annualPlusYtd = "annual_plus_ytd" }

        struct Filing: Decodable {
            let accession: String
            let form: String
            let filedAt: String
            let periodStart: String
            let periodEnd: String
            let filingUrl: String

            var url: URL? { URL(string: filingUrl) }

            func valid(issuer: Int, observed: Date, annual: Bool) -> Bool {
                guard let start = Report.day(periodStart), let end = Report.day(periodEnd), let filed = Report.day(filedAt),
                      start < end, end <= filed, filed <= observed,
                      accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                      filingUrl == "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)-index.html" else { return false }
                if annual {
                    return ["10-K", "20-F", "40-F"].contains(form) && (350...380).contains(Report.days(from: start, through: end))
                }
                return form == "10-Q" && Report.interimLengths.contains { $0.contains(Report.days(from: start, through: end)) }
            }
        }

        struct Metric: Decodable, Identifiable {
            enum ID: String, Decodable {
                case revenue, operatingIncome = "operating_income", netIncome = "net_income"
                case operatingCashFlow = "operating_cash_flow", grossProfit = "gross_profit", capitalExpenditure = "capital_expenditure"

                var label: String {
                    switch self {
                    case .revenue: "Revenue"
                    case .operatingIncome: "Operating income"
                    case .netIncome: "Net income"
                    case .operatingCashFlow: "Operating cash flow"
                    case .grossProfit: "Gross profit"
                    case .capitalExpenditure: "Capital expenditure"
                    }
                }

                var usGaap: Set<String> {
                    switch self {
                    case .revenue: ["RevenueFromContractWithCustomerExcludingAssessedTax", "SalesRevenueNet", "Revenues"]
                    case .operatingIncome: ["OperatingIncomeLoss"]
                    case .netIncome: ["NetIncomeLoss", "ProfitLoss"]
                    case .operatingCashFlow: ["NetCashProvidedByUsedInOperatingActivities"]
                    case .grossProfit: ["GrossProfit"]
                    case .capitalExpenditure: ["PaymentsToAcquirePropertyPlantAndEquipment"]
                    }
                }

                var ifrs: Set<String> {
                    switch self {
                    case .revenue: ["Revenue"]
                    case .operatingIncome: ["ProfitLossFromOperatingActivities"]
                    case .netIncome: ["ProfitLoss"]
                    case .operatingCashFlow: ["CashFlowsFromUsedInOperatingActivities"]
                    case .grossProfit: ["GrossProfit"]
                    case .capitalExpenditure: []
                    }
                }
            }

            let id: ID
            let concept: String
            let annual: String
            let currentYtd: String?
            let priorYtd: String?
            let trailing: String
            var revenueNetOfInterest: Bool? = nil

            var value: Decimal? { Self.amount(trailing) }
            var label: String { ReportedRevenueConcept.label(id.label, concept: ReportedRevenueConcept(rawValue: concept), netOfInterest: revenueNetOfInterest) }
            var isNetRevenue: Bool { id == .revenue && (concept == ReportedRevenueConcept.netOfInterest.rawValue || revenueNetOfInterest == true) }

            static func amount(_ string: String) -> Decimal? {
                guard string.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil else { return nil }
                return Decimal(string: string, locale: Locale(identifier: "en_US_POSIX"))
            }

            func valid(basis: String, interim: Bool, cik: String) -> Bool {
                let permitted: Set<String> = ReportedRevenueConcept.required(for: cik, metric: id.rawValue).map {
                    basis == "US GAAP" ? [$0.rawValue] : []
                } ?? (basis == "US GAAP" ? id.usGaap : id.ifrs)
                guard permitted.contains(concept), ReportedRevenueConcept.validNetInterestMarker(revenueNetOfInterest, for: cik, metric: id.rawValue),
                      let annual = Self.amount(annual), let value else { return false }
                var amounts = [annual, value]
                if interim {
                    guard let current = currentYtd.flatMap(Self.amount), let previous = priorYtd.flatMap(Self.amount),
                          value == annual + current - previous else { return false }
                    amounts += [current, previous]
                } else if currentYtd != nil || priorYtd != nil || value != annual {
                    return false
                }
                if id == .revenue { return amounts.allSatisfy { $0 > 0 } }
                if id == .capitalExpenditure { return amounts.allSatisfy { $0 >= 0 } }
                return true
            }
        }

        let periodStart: String
        let periodEnd: String
        let unit: String
        let accountingBasis: String
        let method: Method
        let retrievedAt: String
        let sourceSha256: String
        let annualFiling: Filing
        let interimFiling: Filing?
        let priorYtdEnd: String?
        let metrics: [Metric]

        private static let interimLengths = [77...105, 168...196, 259...287]
        private static func day(_ value: String) -> Date? {
            guard value.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
        }
        private static func days(from start: Date, through end: Date) -> Int {
            Int(end.timeIntervalSince(start) / 86_400) + 1
        }

        func value(for metric: Metric.ID) -> Decimal? {
            metrics.first(where: { $0.id == metric })?.value
        }

        func alignsForComparison(with other: Self) -> Bool {
            guard unit == other.unit, accountingBasis == other.accountingBasis,
                  metrics.first?.isNetRevenue == other.metrics.first?.isNetRevenue,
                  let start = Self.day(periodStart), let end = Self.day(periodEnd),
                  let otherStart = Self.day(other.periodStart), let otherEnd = Self.day(other.periodEnd) else { return false }
            return abs(start.timeIntervalSince(otherStart)) <= 7 * 86_400 &&
                abs(end.timeIntervalSince(otherEnd)) <= 7 * 86_400
        }

        func valid(cik: String, now: Date) -> Bool {
            guard let issuer = Int(cik), issuer > 0, unit == (cik == "0001046179" ? "TWD" : "USD"),
                  ["US GAAP", "IFRS"].contains(accountingBasis),
                  sourceSha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
                  let observed = OwnerFilingCheckValidator.timestamp(retrievedAt), observed <= now.addingTimeInterval(60),
                  let start = Self.day(periodStart), let end = Self.day(periodEnd),
                  (350...380).contains(Self.days(from: start, through: end)), now.timeIntervalSince(end) < 551 * 86_400,
                  annualFiling.valid(issuer: issuer, observed: observed, annual: true),
                  metrics.first?.id == .revenue, metrics.count <= 6, Set(metrics.map(\.id)).count == metrics.count,
                  metrics.allSatisfy({ $0.valid(basis: accountingBasis, interim: method == .annualPlusYtd, cik: cik) }) else { return false }
            if method == .annual {
                return interimFiling == nil && priorYtdEnd == nil && periodStart == annualFiling.periodStart && periodEnd == annualFiling.periodEnd
            }
            guard let interim = interimFiling, interim.valid(issuer: issuer, observed: observed, annual: false),
                  interim.accession != annualFiling.accession, interim.periodEnd == periodEnd,
                  let interimStart = Self.day(interim.periodStart), let annualEnd = Self.day(annualFiling.periodEnd),
                  let annualStart = Self.day(annualFiling.periodStart), let priorEnd = priorYtdEnd.flatMap(Self.day),
                  interimStart == annualEnd.addingTimeInterval(86_400), start == priorEnd.addingTimeInterval(86_400),
                  annualStart < priorEnd, priorEnd < annualEnd else { return false }
            return abs(Self.days(from: interimStart, through: end) - Self.days(from: annualStart, through: priorEnd)) <= 7
        }
    }

    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: Status
    let report: Report?

    func validate(company: ResearchCompany, now: Date) throws {
        guard schemaVersion == "sec-trailing-financials-v1", company.symbol == symbol, company.cik == cik,
              status == .available ? report?.valid(cik: cik, now: now) == true : report == nil else {
            throw OwnerResearchError.invalidResponse
        }
    }
}

/// Reported inputs for valuation (`sec-valuation-reference-v1`, `owner/v1/valuation-reference`);
/// `not_covered` means the issuer is outside the server's coverage.
struct SECValuationReference: Decodable {
    enum Status: String, Decodable { case available, unavailable, notCovered = "not_covered" }

    struct Report: Decodable {
        enum OutlayBasis: String, Decodable {
            case propertyAndEquipment = "property_and_equipment", productiveAssets = "productive_assets"
            var title: String { self == .propertyAndEquipment ? "Property and equipment purchases" : "Purchases of productive assets" }
        }

        struct Borrowings: Decodable {
            let currentBonds: String
            let noncurrentBonds: String
            let currentBankLoans: String
            let noncurrentBankLoans: String

            func matches(current: Decimal, noncurrent: Decimal) -> Bool {
                let amounts = [currentBonds, noncurrentBonds, currentBankLoans, noncurrentBankLoans].compactMap(Report.amount)
                return amounts.count == 4 && amounts.allSatisfy { $0 >= 0 }
                    && amounts[0] + amounts[2] == current && amounts[1] + amounts[3] == noncurrent
            }
        }

        let form: String
        let periodStart: String
        let periodEnd: String
        let filedAt: String
        let accession: String
        let filingUrl: String
        let unit: String
        let accountingBasis: String
        let retrievedAt: String
        let sourceSha256: String
        let operatingCashFlow: String
        let capitalExpenditure: String
        let outlayBasis: OutlayBasis
        let cashEquivalents: String
        let termDebtCurrent: String
        let termDebtNoncurrent: String
        let termDebt: String
        let termDebtAdjustment: String?
        let commercialPaper: String?
        let commonShares: String
        let netDebtProxy: String
        let freeCashFlowProxy: String
        let ordinarySharesPerAds: Int?
        let borrowings: Borrowings?

        var startingCash: Decimal? { Self.amount(freeCashFlowProxy) }
        var netDebt: Decimal? { Self.amount(netDebtProxy) }
        var shares: Decimal? { Self.amount(commonShares) }
        var valuationShares: Decimal? {
            guard let shares else { return nil }
            if let ordinarySharesPerAds, ordinarySharesPerAds > 0 { return shares / Decimal(ordinarySharesPerAds) }
            return shares
        }
        var original: URL? { URL(string: filingUrl) }

        static func amount(_ text: String) -> Decimal? {
            guard text.range(of: #"\A-?(?:0|[1-9][0-9]{0,23})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        }

        func valid(cik: String, now: Date) -> Bool {
            let isTSM = cik == "0001046179"
            let sourceSuffix = isTSM ? "-index.htm" : "-index.html"
            guard let issuer = Int(cik), issuer > 0, form == (isTSM ? "20-F" : "10-K"),
                  unit == (isTSM ? "TWD" : "USD"), accountingBasis == (isTSM ? "IFRS" : "US GAAP"),
                  accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                  filingUrl == "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)\(sourceSuffix)",
                  sourceSha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
                  let start = Self.date(periodStart), let end = Self.date(periodEnd), let filed = Self.date(filedAt),
                  let checked = OwnerFilingCheckValidator.timestamp(retrievedAt),
                  (350...380).contains(Int(end.timeIntervalSince(start) / 86_400) + 1),
                  end <= filed, filed <= checked, checked <= now.addingTimeInterval(60), now.timeIntervalSince(end) < 551 * 86_400,
                  let cfo = Self.amount(operatingCashFlow), let outlay = Self.amount(capitalExpenditure), outlay >= 0,
                  let cash = Self.amount(cashEquivalents), cash >= 0,
                  let current = Self.amount(termDebtCurrent), current >= 0,
                  let noncurrent = Self.amount(termDebtNoncurrent), noncurrent >= 0,
                  let term = Self.amount(termDebt), term >= 0,
                  let shares, shares > 0, commonShares.range(of: #"\A[0-9]+\z"#, options: .regularExpression) != nil,
                  let netDebt, let startingCash, startingCash == cfo - outlay else { return false }
            if isTSM {
                guard accession == "0001628280-26-025362", periodStart == "2025-01-01", periodEnd == "2025-12-31",
                      filedAt == "2026-04-16", ordinarySharesPerAds == 5,
                      borrowings?.matches(current: current, noncurrent: noncurrent) == true else { return false }
            } else if ordinarySharesPerAds != nil || borrowings != nil {
                return false
            }
            let paper: Decimal
            if cik == "0000320193" || cik == "0001652044" {
                guard let value = commercialPaper.flatMap(Self.amount), value >= 0 else { return false }
                paper = value
            } else {
                guard commercialPaper == nil else { return false }
                paper = 0
            }
            let debtAdjustment: Decimal
            if cik == "0001652044" {
                guard let value = termDebtAdjustment.flatMap(Self.amount) else { return false }
                debtAdjustment = value
            } else {
                guard termDebtAdjustment == nil else { return false }
                debtAdjustment = 0
            }
            let expectedBasis: OutlayBasis = cik == "0001045810" ? .productiveAssets : .propertyAndEquipment
            return term + debtAdjustment == current + noncurrent &&
                netDebt == current + noncurrent + paper - cash && outlayBasis == expectedBasis
        }

        private static func date(_ value: String) -> Date? {
            guard value.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
        }
    }

    static let issuers = ["AAPL": "0000320193", "NVDA": "0001045810", "MSFT": "0000789019",
                          "GOOG": "0001652044", "GOOGL": "0001652044", "TSM": "0001046179"]
    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: Status
    let report: Report?

    func validate(company: ResearchCompany, now: Date) throws {
        guard schemaVersion == "sec-valuation-reference-v1", symbol == company.symbol, cik == company.cik else {
            throw OwnerResearchError.invalidResponse
        }
        if status == .available {
            guard Self.issuers[symbol] == cik, report?.valid(cik: cik, now: now) == true else { throw OwnerResearchError.invalidResponse }
        } else if report != nil {
            throw OwnerResearchError.invalidResponse
        }
    }
}

// MARK: - Reported stock screen

/// The figure a reported stock screen ranks by (growth, margins, leverage, cash-flow margins).
enum ReportedScreenMetric: String, Codable, CaseIterable, Identifiable {
    case revenueGrowth = "revenue_growth", operatingMargin = "operating_margin"
    case grossMargin = "gross_margin", netMargin = "net_margin"
    case operatingMarginChange = "operating_margin_change"
    case liabilitiesToAssets = "liabilities_to_assets"
    case cashFlowMargin = "cash_flow_margin", freeCashFlowMargin = "free_cash_flow_margin"
    var id: Self { self }
    var annualOnly: Bool { self == .cashFlowMargin || self == .freeCashFlowMargin }
    var supportsGrowthAndMargin: Bool { self == .revenueGrowth || self == .operatingMargin }
    var screenVersion: String? {
        switch self {
        case .operatingMarginChange: "5"
        case .liabilitiesToAssets: "6"
        case .grossMargin, .netMargin: "7"
        default: nil
        }
    }
    var label: String {
        switch self {
        case .revenueGrowth: "Revenue growth"
        case .operatingMargin: "Operating margin"
        case .grossMargin: "Gross margin"
        case .netMargin: "Net margin"
        case .operatingMarginChange: "Operating margin change"
        case .liabilitiesToAssets: "Liabilities / assets"
        case .cashFlowMargin: "Operating cash flow margin"
        case .freeCashFlowMargin: "Free cash flow margin"
        }
    }
    var explanation: String {
        switch self {
        case .revenueGrowth: "Revenue compared with the matching period a year earlier, using both figures in one filing."
        case .operatingMargin: "Operating income as a share of revenue for the same reported period."
        case .grossMargin: "Reported gross profit divided by revenue for the same fiscal period and filing."
        case .netMargin: "Reported net income divided by revenue. It can reflect gains and losses outside operations."
        case .operatingMarginChange: "Change in operating margin from a year earlier, in percentage points. Both periods come from one filing."
        case .liabilitiesToAssets: "Total liabilities as a share of total assets at the same balance-sheet date. Lower ratios appear first."
        case .cashFlowMargin: "Annual operating cash flow as a share of revenue from the same filing."
        case .freeCashFlowMargin: "Annual operating cash flow less reported property and equipment purchases, as a share of revenue."
        }
    }
}

/// Annual or quarterly basis for a screen.
enum ReportedScreenPeriod: String, Codable, CaseIterable, Identifiable {
    case quarterly, annual
    var id: Self { self }
    var label: String { self == .quarterly ? "Quarterly" : "Annual" }
    var window: ClosedRange<Int> { self == .quarterly ? 77...105 : 350...380 }
}

/// Minimum growth and margin filters, in whole percent, bounded by `growthRange` / `marginRange`.
struct ReportedScreenCriteria: Decodable, Equatable {
    static let growthRange = -100...1000
    static let marginRange = -1000...100
    let minimumGrowth: Int
    let minimumMargin: Int
    var valid: Bool { Self.growthRange.contains(minimumGrowth) && Self.marginRange.contains(minimumMargin) }
}

/// Industry choices for the screen (`sec-reported-screen-industries-v1`, `owner/v1/screen-industries`).
struct ReportedScreenIndustries: Decodable {
    struct Option: Decodable, Identifiable {
        let code: String
        let name: String
        let archivedListings: Int
        var id: String { code }
        var displayName: String { name.localizedCapitalized }
        var valid: Bool { SECIndustryPeers.validCode(code) && SECIndustryPeers.validName(name) && (1...100_000).contains(archivedListings) }
    }

    let schemaVersion: String
    let asOf: String
    let sourceUrl: String
    let industries: [Option]

    func validate(now: Date) throws {
        guard schemaVersion == "sec-reported-screen-industries-v1", sourceUrl == SECIndustryPeers.source.absoluteString,
              let checked = OwnerFilingCheckValidator.timestamp(asOf), checked <= now.addingTimeInterval(300),
              industries.count <= 1_000, Set(industries.map(\.code)).count == industries.count,
              industries.allSatisfy(\.valid) else { throw OwnerResearchError.invalidResponse }
    }
}

/// Screen results (`owner/v1/stock-screen`). Accepts schema v1 through v4; later versions add the
/// extended universe, filters and industry scope, and validation checks the features match the request.
struct ReportedStockScreenReceipt: Decodable {
    struct Result: Decodable, Identifiable {
        let listing: SECListing
        let basis: String
        let unit: String
        let percent: String
        let revenue: String
        let operatingIncome: String?
        let previousRevenue: String?
        let previousStart: String?
        let previousEnd: String?
        let periodStart: String
        let periodEnd: String
        let form: String
        let accession: String
        let filedAt: String
        let sourceUrl: String
        let observedAt: String
        let operatingCashFlow: String?
        let capitalExpenditure: String?
        let freeCashFlow: String?
        var revenueGrowthPercent: String? = nil
        var operatingMarginPercent: String? = nil
        var industryAssignment: SECIndustryPeers.Assignment? = nil
        var previousOperatingIncome: String? = nil
        var reportedAssets: String? = nil
        var reportedLiabilities: String? = nil
        var reportedGrossProfit: String? = nil
        var reportedNetIncome: String? = nil
        var revenueConcept: ReportedRevenueConcept? = nil
        var revenueNetOfInterest: Bool? = nil

        var id: String { listing.id }
        var revenueLabel: String { ReportedRevenueConcept.label("Revenue", concept: revenueConcept, netOfInterest: revenueNetOfInterest) }
        var filing: URL? { listing.originalURL(sourceUrl, accession: accession) }
        var signedRate: Decimal? { Self.amount(percent) }
        var reportedRevenue: Decimal? { Self.amount(revenue) }
        var reportedOperatingIncome: Decimal? { operatingIncome.flatMap(Self.amount) }
        var grossProfit: Decimal? { reportedGrossProfit.flatMap(Self.amount) }
        var netIncome: Decimal? { reportedNetIncome.flatMap(Self.amount) }
        var priorOperatingIncome: Decimal? { previousOperatingIncome.flatMap(Self.amount) }
        var priorRevenue: Decimal? { previousRevenue.flatMap(Self.amount) }
        var reportedOperatingCashFlow: Decimal? { operatingCashFlow.flatMap(Self.amount) }
        var reportedCapitalExpenditure: Decimal? { capitalExpenditure.flatMap(Self.amount) }
        var reportedFreeCashFlow: Decimal? { freeCashFlow.flatMap(Self.amount) }
        var totalAssets: Decimal? { reportedAssets.flatMap(Self.amount) }
        var totalLiabilities: Decimal? { reportedLiabilities.flatMap(Self.amount) }
        var growthRate: Decimal? { revenueGrowthPercent.flatMap(Self.amount) }
        var operatingMarginRate: Decimal? { operatingMarginPercent.flatMap(Self.amount) }

        func meets(_ criteria: ReportedScreenCriteria) -> Bool {
            guard let revenue = reportedRevenue, revenue > 0, let prior = priorRevenue, prior > 0,
                  let income = reportedOperatingIncome else { return false }
            return (revenue - prior) * 100 >= Decimal(criteria.minimumGrowth) * prior
                && income * 100 >= Decimal(criteria.minimumMargin) * revenue
        }

        private static func amount(_ raw: String) -> Decimal? {
            guard raw.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }

        func validate(metric: ReportedScreenMetric, period: ReportedScreenPeriod, minimumDay: Date, asOf: Date,
                      criteria: ReportedScreenCriteria?) -> Bool {
            guard listing.valid, revenueConcept == ReportedRevenueConcept.required(for: listing.cik),
                  ReportedRevenueConcept.validNetInterestMarker(revenueNetOfInterest, for: listing.cik),
                  revenueConcept == nil || basis == "US GAAP", ["US GAAP", "IFRS"].contains(basis), unit.count == 3,
                  unit.allSatisfy({ $0.isASCII && $0.isUppercase }),
                  filing?.lastPathComponent == accession + "-index.html",
                  let start = Self.day(periodStart), let end = Self.day(periodEnd), let filed = Self.day(filedAt),
                  let obtained = OwnerFilingCheckValidator.timestamp(observedAt),
                  minimumDay <= end, end <= filed, filed <= obtained, obtained <= asOf,
                  let rate = signedRate, let amount = reportedRevenue, amount > 0 else { return false }
            let forms = period == .annual ? ["10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"] : ["10-Q", "10-Q/A"]
            let length = Self.days(from: start, to: end) + 1
            guard forms.contains(form), period.window.contains(length),
                  metric == .operatingMarginChange || previousOperatingIncome == nil,
                  metric == .grossMargin || reportedGrossProfit == nil,
                  metric == .netMargin || reportedNetIncome == nil,
                  metric == .liabilitiesToAssets || (reportedAssets == nil && reportedLiabilities == nil) else { return false }
            func comparablePriorRevenue() -> Decimal? {
                guard let prior = priorRevenue, prior > 0,
                      let previousStart, let beforeStart = Self.day(previousStart),
                      let previousEnd, let beforeEnd = Self.day(previousEnd),
                      (349...381).contains(Self.days(from: beforeStart, to: start)),
                      (349...381).contains(Self.days(from: beforeEnd, to: end)) else { return nil }
                let priorLength = Self.days(from: beforeStart, to: beforeEnd) + 1
                return abs(length - priorLength) <= 7 && period.window.contains(priorLength) ? prior : nil
            }
            let noPrior = previousRevenue == nil && previousStart == nil && previousEnd == nil
            let noCash = operatingCashFlow == nil && capitalExpenditure == nil && freeCashFlow == nil
            let tolerance = Decimal(string: "0.000001")!
            let calculated: Decimal
            switch criteria == nil ? metric : .revenueGrowth {
            case .revenueGrowth:
                guard noCash, criteria != nil || operatingIncome == nil, let prior = comparablePriorRevenue() else { return false }
                calculated = (amount - prior) / prior * 100
                if let criteria {
                    guard let income = reportedOperatingIncome, let growth = growthRate, let margin = operatingMarginRate,
                          rate == (metric == .revenueGrowth ? growth : margin),
                          abs(calculated - growth) <= tolerance, abs(income / amount * 100 - margin) <= tolerance,
                          meets(criteria) else { return false }
                    return true
                }
            case .operatingMargin:
                guard noPrior, noCash, let income = reportedOperatingIncome else { return false }
                calculated = income / amount * 100
            case .grossMargin, .netMargin:
                guard noPrior, noCash, operatingIncome == nil,
                      let income = metric == .grossMargin ? grossProfit : netIncome else { return false }
                calculated = income / amount * 100
            case .operatingMarginChange:
                guard noCash, let prior = comparablePriorRevenue(),
                      let income = reportedOperatingIncome, let priorIncome = priorOperatingIncome else { return false }
                calculated = (income / amount - priorIncome / prior) * 100
            case .liabilitiesToAssets:
                guard noPrior, noCash, operatingIncome == nil, let assets = totalAssets, let liabilities = totalLiabilities,
                      let percent = OwnerFinancialHistory.BalanceSheets.Balance.liabilitiesAsPercentOfAssets(liabilities: liabilities, assets: assets)
                else { return false }
                calculated = percent
            case .cashFlowMargin:
                guard period == .annual, noPrior, operatingIncome == nil, capitalExpenditure == nil, freeCashFlow == nil,
                      let cash = reportedOperatingCashFlow else { return false }
                calculated = cash / amount * 100
            case .freeCashFlowMargin:
                guard period == .annual, noPrior, operatingIncome == nil, let cash = reportedOperatingCashFlow,
                      let capex = reportedCapitalExpenditure, capex >= 0, let free = reportedFreeCashFlow,
                      free == cash - capex else { return false }
                calculated = free / amount * 100
            }
            return revenueGrowthPercent == nil && operatingMarginPercent == nil
                && !calculated.isNaN && abs(calculated - rate) <= tolerance
        }

        private static func day(_ value: String) -> Date? {
            guard value.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
        }

        private static func days(from lower: Date, to upper: Date) -> Int {
            Int(upper.timeIntervalSince(lower) / 86_400)
        }
    }

    let schemaVersion: String
    let metric: ReportedScreenMetric
    let period: ReportedScreenPeriod
    let catalogRetrievedAt: String
    let asOf: String
    let oldestPeriodEnd: String
    let archivedIssuers: Int
    let consideredIssuers: Int
    let evaluatedListed: Int
    let matched: Int
    let results: [Result]
    var criteria: ReportedScreenCriteria? = nil
    var industryCode: String? = nil

    func validate(metric requested: ReportedScreenMetric, period requestedPeriod: ReportedScreenPeriod, now: Date,
                  criteria requestedCriteria: ReportedScreenCriteria? = nil, industry requestedIndustry: String? = nil,
                  includesAllResults: Bool = false) throws {
        let extended = ["sec-reported-screen-v5", "sec-reported-screen-v6", "sec-reported-screen-v7"].contains(schemaVersion)
        let expectedVersion = requested.screenVersion.map { "sec-reported-screen-v\($0)" }
        let scoped = schemaVersion == "sec-reported-screen-v4" || (extended && industryCode != nil)
        let filtered = schemaVersion == "sec-reported-screen-v3" || (scoped && criteria != nil)
        let wide = extended || scoped || filtered || schemaVersion == "sec-reported-screen-v2"
        guard (wide || schemaVersion == "sec-reported-screen-v1"), metric == requested, period == requestedPeriod,
              expectedVersion.map({ $0 == schemaVersion }) ?? !extended,
              criteria == requestedCriteria, filtered == (criteria != nil),
              industryCode == requestedIndustry, scoped == (industryCode != nil),
              industryCode.map(SECIndustryPeers.validCode) ?? true,
              criteria == nil || (criteria?.valid == true && metric.supportsGrowthAndMargin),
              !metric.annualOnly || (wide && period == .annual),
              let checked = OwnerFilingCheckValidator.timestamp(asOf), checked <= now.addingTimeInterval(300),
              let catalog = OwnerFilingCheckValidator.timestamp(catalogRetrievedAt), catalog <= checked,
              oldestPeriodEnd.count == 10, let lower = OwnerFilingCheckValidator.timestamp(oldestPeriodEnd, dateAllowed: true), lower <= checked,
              archivedIssuers >= 0, consideredIssuers == min(archivedIssuers, wide ? 350 : 150),
              (0...consideredIssuers).contains(evaluatedListed), (0...evaluatedListed).contains(matched),
              results.count == (includesAllResults ? matched : min(matched, 50)),
              Set(results.map(\.listing.cik)).count == results.count,
              results.allSatisfy({ row in
                  guard row.validate(metric: metric, period: period, minimumDay: lower, asOf: checked, criteria: criteria) else { return false }
                  if let industryCode, let assignment = row.industryAssignment {
                      return assignment.code == industryCode && assignment.valid(issuer: row.listing.cik, now: checked)
                  }
                  return industryCode == nil && row.industryAssignment == nil
              }) else {
            throw OwnerResearchError.invalidResponse
        }
        let ranked = results.compactMap(\.signedRate)
        guard zip(ranked, ranked.dropFirst()).allSatisfy({ metric == .liabilitiesToAssets ? $0.0 <= $0.1 : $0.0 >= $0.1 }) else {
            throw OwnerResearchError.invalidResponse
        }
    }
}

/// Routing stores a listing identity, never a caller-supplied filing link.
struct SECListing: Codable, Hashable, Identifiable {
    let symbol: String
    let name: String
    let cik: String
    let exchange: String
    var id: String { "\(cik):\(symbol):\(exchange)" }

    var valid: Bool {
        symbol.range(of: #"\A[A-Z0-9][A-Z0-9.-]{0,19}\z"#, options: .regularExpression) != nil
        && cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil && (UInt64(cik) ?? 0) > 0
        && ["NYSE", "Nasdaq", "NYSE American"].contains(exchange)
        && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 200
        && !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    static func validQuery(_ query: String) -> Bool {
        query.count <= 96 && query.contains(where: { $0.isLetter || $0.isNumber }) && query == query.trimmingCharacters(in: .whitespacesAndNewlines)
            && !query.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    /// The direct SEC earnings exhibit for an original 8-K earnings notice: an HTML document in this exact
    /// issuer's folder for this exact accession, other than the primary document and the filing index.
    /// Nil for any other form, an amendment, a missing or unreadable link, or a link that fails these
    /// bounds, so the original filing stays the route.
    func earningsExhibitURL(for filing: SECListingDetailReceipt.Filing) -> URL? {
        guard filing.form == "8-K", filing.noticeKind == .earningsRelease, let raw = filing.earningsExhibitUrl?.value,
              raw != filing.documentUrl, let url = originalURL(raw, accession: filing.accession),
              originalURL(filing.documentUrl, accession: filing.accession)?.lastPathComponent != url.lastPathComponent
        else { return nil }
        let file = url.lastPathComponent.lowercased()
        guard file.hasSuffix(".htm") || file.hasSuffix(".html"), !file.contains("index") else { return nil }
        return url
    }

    /// SEC accessions can have a submitting agent's prefix. The archive directory must still
    /// belong to this exact issuer, and its second component must be this exact accession.
    func originalURL(_ text: String, accession: String) -> URL? {
        guard valid, accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
              let issuer = UInt64(cik) else { return nil }
        let prefix = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/"
        guard text.hasPrefix(prefix) else { return nil }
        let file = String(text.dropFirst(prefix.count))
        guard file != ".", file != "..", file.range(of: #"\A[A-Za-z0-9_.-]{1,200}\z"#, options: .regularExpression) != nil else { return nil }
        return URL(string: text)
    }

    /// Company Facts cites the accession's index. Submissions names its primary document.
    func matchesStatementSource(_ text: String, filing: SECListingDetailReceipt.Filing) -> Bool {
        guard let original = originalURL(filing.documentUrl, accession: filing.accession),
              let source = originalURL(text, accession: filing.accession) else { return false }
        return source == original || source.lastPathComponent == "\(filing.accession)-index.html"
            || source.lastPathComponent == "\(filing.accession)-index.htm"
    }
}

/// Selected income-statement figures that share an exact SEC filing, interval, currency and basis.
struct ListedIncomeStatement: Identifiable {
    struct Figure: Identifiable {
        let id: OwnerFinancialHistory.Metric.ID
        let label: String
        let unit: String
        let point: OwnerFinancialHistory.Point
    }

    struct Period: Hashable {
        let start: String
        let end: String
        let accession: String
        let form: String
        let filed: String
        let currency: String
        let basis: String
    }

    let period: Period
    let figures: [Figure]
    let source: URL
    var id: Period { period }

    static func reports(in receipt: SECListingDetailReceipt, quarterly: Bool, now: Date) -> [Self] {
        let series = quarterly ? receipt.validatedQuarterlyMetrics(now: now) : receipt.annualMetrics
        let fields: [OwnerFinancialHistory.Metric.ID] = [.revenue, .grossProfit, .operatingIncome, .netIncome, .dilutedEPS]
        var grouped: [Period: [Figure]] = [:]
        for field in fields {
            guard let metric = series.first(where: { $0.id == field.rawValue }) else { continue }
            let currency = field == .dilutedEPS ? String(metric.unit.dropLast("/shares".count)) : metric.unit
            for point in metric.points {
                guard point.decimal != nil, receipt.listing.originalURL(point.filingUrl, accession: point.accession) != nil else { continue }
                let key = Period(start: point.periodStart, end: point.periodEnd, accession: point.accession, form: point.form,
                                 filed: point.filedAt, currency: currency, basis: metric.accountingBasis)
                grouped[key, default: []].append(.init(id: field, label: metric.displayLabel, unit: metric.unit, point: point))
            }
        }
        return grouped.compactMap { key, figures -> Self? in
            let primary = receipt.filings.first { $0.accession == key.accession && $0.form == key.form && $0.filedAt == key.filed }
            let original = primary?.documentUrl ?? figures[0].point.filingUrl
            guard let url = receipt.listing.originalURL(original, accession: key.accession) else { return nil }
            return .init(period: key, figures: figures, source: url)
        }.sorted { ($0.period.end, $0.period.filed, $0.figures.count, $0.period.accession, $0.period.basis)
                 > ($1.period.end, $1.period.filed, $1.figures.count, $1.period.accession, $1.period.basis) }
    }
}

// MARK: - SEC listing search, peers and detail

/// Listing search results (`sec-listing-search-v1`, `owner/v1/listings`), at most 12 listings.
struct SECListingSearchReceipt: Decodable {
    enum Status: String, Decodable { case available, unavailable }
    let schemaVersion: String
    let status: Status
    let retrievedAt: String?
    let listings: [SECListing]

    func validate(now: Date) throws {
        guard schemaVersion == "sec-listing-search-v1", listings.count <= 12,
              listings.allSatisfy(\.valid), Set(listings.map(\.id)).count == listings.count,
              retrievedAt.map({ OwnerFilingCheckValidator.timestamp($0).map { $0 <= now.addingTimeInterval(300) } == true }) ?? true,
              status == .available ? retrievedAt != nil : listings.isEmpty else { throw OwnerResearchError.invalidResponse }
    }
}

/// A listing's industry assignment and peer listings (`sec-industry-peers-v1`, `owner/v1/industry-peers`).
struct SECIndustryPeers: Decodable {
    enum Status: String, Decodable { case available, unclassified, unavailable }

    struct Assignment: Decodable {
        let code: String
        let name: String
        let checkedAt: String
        let sourceUrl: String

        func valid(issuer: String, now: Date) -> Bool {
            SECIndustryPeers.validCode(code) && SECIndustryPeers.validName(name)
                && sourceUrl == "https://data.sec.gov/submissions/CIK\(issuer).json"
                && OwnerFilingCheckValidator.timestamp(checkedAt).map { $0 <= now.addingTimeInterval(300) && now.timeIntervalSince($0) <= 180 * 86_400 + 300 } == true
        }
    }

    static func validCode(_ code: String) -> Bool {
        code != "0000" && code.range(of: #"\A[0-9]{4}\z"#, options: .regularExpression) != nil
    }

    static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 160
            && !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    struct Candidate: Decodable, Identifiable {
        let listing: SECListing
        let assignment: Assignment
        var id: String { listing.id }
    }

    static let source = URL(string: "https://www.sec.gov/search-filings/standard-industrial-classification-sic-code-list")!
    let schemaVersion: String
    let listing: SECListing
    let status: Status
    let classification: Assignment?
    let classificationSourceUrl: String
    let candidates: [Candidate]

    func validate(expected: SECListing, now: Date) throws {
        guard schemaVersion == "sec-industry-peers-v1", listing.id == expected.id, listing.valid,
              classificationSourceUrl == Self.source.absoluteString else { throw OwnerResearchError.invalidResponse }
        if status != .available {
            guard classification == nil, candidates.isEmpty else { throw OwnerResearchError.invalidResponse }
            return
        }
        guard let classification, classification.valid(issuer: listing.cik, now: now), candidates.count <= 6,
              Set(candidates.map(\.listing.cik)).count == candidates.count,
              candidates.allSatisfy({ entry in
                  entry.listing.valid && entry.listing.cik != listing.cik && entry.assignment.code == classification.code
                      && entry.assignment.valid(issuer: entry.listing.cik, now: now)
              }) else { throw OwnerResearchError.invalidResponse }
    }
}

/// Everything the listing page shows for a wider SEC listing (`sec-listing-detail-v1`, `owner/v1/listing`):
/// filings, reported figures and business passages. Spotify and ASML get interim-report handling.
struct SECListingDetailReceipt: Decodable {
    static let spotifyListingID = "0001639920:SPOT:NYSE"
    static let asmlListingID = "0000937966:ASML:Nasdaq"
    static let reportedInterimListingIDs: Set<String> = [spotifyListingID, asmlListingID]
    enum FinancialsDepth: String, Decodable { case extended }
    struct Filing: Decodable, Identifiable, Equatable {
        let form: String
        let accession: String
        let filedAt: String
        let documentUrl: String
        var noticeKind: OwnerFilingWatch.Item.NoticeKind? = nil
        /// Optional `earnings_exhibit_url` on a watched original 8-K earnings notice. Absent from older
        /// servers and from reports still waiting on the exhibit check; an unreadable value is ignored so
        /// the receipt and its original filing link stay usable. Use `SECListing.earningsExhibitURL(for:)`.
        var earningsExhibitUrl: LossyText? = nil
        var id: String { accession }

        /// The filing's identity only. The optional exhibit enrichment never changes whether two
        /// receipts name the same report, so exact report comparison is unaffected.
        static func == (left: Filing, right: Filing) -> Bool {
            left.namesSameDocument(as: right) && left.noticeKind == right.noticeKind
        }

        func namesSameDocument(as other: Self) -> Bool {
            form == other.form && accession == other.accession && filedAt == other.filedAt && documentUrl == other.documentUrl
        }
    }

    /// A string field that is optional enrichment: any other JSON type reads as absent.
    struct LossyText: Decodable, Equatable {
        let value: String?
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(String.self) }
        init(_ value: String?) { self.value = value }
    }
    struct Metric: Decodable, Identifiable {
        let id: String
        let label: String
        let unit: String
        let accountingBasis: String
        let points: [OwnerFinancialHistory.Point]
        var revenueConcept: ReportedRevenueConcept? = nil
        var revenueNetOfInterest: Bool? = nil
        var displayLabel: String { unit == "%" ? label : ReportedRevenueConcept.label(label, concept: revenueConcept, netOfInterest: revenueNetOfInterest) }
        var isNetRevenue: Bool { revenueConcept == .netOfInterest || revenueNetOfInterest == true }
    }
    let schemaVersion: String
    let listing: SECListing
    let filingsRetrievedAt: String?
    let financialsRetrievedAt: String?
    let filings: [Filing]
    let annualMetrics: [Metric]
    var financialsDepth: FinancialsDepth? = nil
    var annualLimit: Int { financialsDepth == .extended ? 10 : 5 }
    var quarterlyLimit: Int { financialsDepth == .extended ? 40 : 12 }
    /// Optional `company_profile`. Absent or null from older servers; an unreadable value is ignored
    /// rather than failing the receipt, so financials and filings always remain usable.
    var companyProfile: LossyCompanyProfile? = nil
    /// Optional standalone quarterly metrics. US issuers use 10-Q; selected explicitly
    /// verified foreign issuer statements use 6-K with an original source receipt.
    var quarterlyMetrics: LossyMetrics? = nil
    /// Optional as-filed statements in the Company Financials shapes. Each section is independent and
    /// unreadable values are ignored, so annual, quarterly and About stay usable.
    var balanceSheets: LossyStatements<OwnerFinancialHistory.BalanceSheets>? = nil
    var cashFlowStatements: LossyStatements<OwnerFinancialHistory.CashFlowStatements>? = nil
    var reportedChanges: LossyStatements<ReportedChanges>? = nil
    var earningsReleases: LossyStatements<[OwnerFilingWatch.Item]>? = nil

    func validatedEarningsReleases(now: Date) -> [OwnerFilingWatch.Item] {
        IncludedListedEarnings.verified(earningsReleases?.value ?? [], for: listing, now: now)
    }

    func profitMargins(quarterly: Bool, now: Date) -> [ReportedMarginSeries] {
        let metrics = quarterly ? validatedQuarterlyMetrics(now: now) : annualMetrics
        guard let revenue = metrics.first(where: { $0.id == OwnerFinancialHistory.Metric.ID.revenue.rawValue }) else { return [] }
        return ReportedMarginSeries.Kind.allCases.compactMap { kind in
            guard let income = metrics.first(where: {
                $0.id == kind.metric.rawValue && $0.unit == revenue.unit && $0.accountingBasis == revenue.accountingBasis
            }) else { return nil }
            return ReportedMarginSeries(kind: kind, unit: revenue.unit, basis: revenue.accountingBasis,
                                        revenues: revenue.points, amounts: income.points)
        }
    }

    struct LossyStatements<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
        init(_ value: Value?) { self.value = value }
    }

    /// Statement reports that pass every check, newest first. Invalid reports are left out individually;
    /// a period reported twice is left out entirely.
    struct ValidatedStatements<Report> {
        var annual: [Report] = []
        var interim: [Report] = []
        var isEmpty: Bool { annual.isEmpty && interim.isEmpty }
    }

    struct ReportedChanges: Decodable {
        enum Period: String, CaseIterable, Identifiable {
            case annual, quarterly
            var id: Self { self }
            var title: String { rawValue.capitalized }
        }

        struct Report: Decodable {
            struct OperatingMargins: Equatable {
                let current: Decimal
                let previous: Decimal
                var percentagePointChange: Decimal { (current - previous) * 100 }
            }

            struct Metric: Decodable, Identifiable {
                let id: String
                let label: String
                let unit: String
                let accountingBasis: String
                let current: String
                let previous: String
                var revenueConcept: ReportedRevenueConcept? = nil
                var revenueNetOfInterest: Bool? = nil
                var displayLabel: String { ReportedRevenueConcept.label(label, concept: revenueConcept, netOfInterest: revenueNetOfInterest) }

                var amounts: (current: Decimal, prior: Decimal)? {
                    let locale = Locale(identifier: "en_US_POSIX")
                    guard [current, previous].allSatisfy({ $0.range(of: SECListingDetailReceipt.amountPattern, options: .regularExpression) != nil }),
                          let current = Decimal(string: current, locale: locale),
                          let prior = Decimal(string: previous, locale: locale) else { return nil }
                    return (current, prior)
                }
            }

            let periodStart: String
            let periodEnd: String
            let previousStart: String
            let previousEnd: String
            let filedAt: String
            let accession: String
            let form: String
            let filingUrl: String
            let metrics: [Metric]

            func namesSameFiling(as filing: Filing, listing: SECListing) -> Bool {
                accession == filing.accession && filedAt == filing.filedAt && form == filing.form
                    && listing.matchesStatementSource(filingUrl, filing: filing)
            }

            var headlineMetrics: [Metric] {
                let operating = metrics.filter { ["revenue", "operating_income"].contains($0.id) }
                return operating.isEmpty ? metrics.filter { $0.id == "net_income" } : operating
            }

            var operatingMargins: OperatingMargins? {
                guard let revenue = metrics.first(where: { $0.id == "revenue" }),
                      let income = metrics.first(where: { $0.id == "operating_income" }),
                      revenue.accountingBasis == income.accountingBasis, revenue.unit == income.unit,
                      let sales = revenue.amounts, let profit = income.amounts, sales.current > 0, sales.prior > 0 else { return nil }
                return .init(current: profit.current / sales.current, previous: profit.prior / sales.prior)
            }
        }

        let annual: LossyStatements<Report>?
        let quarterly: LossyStatements<Report>?

        subscript(period: Period) -> Report? { (period == .annual ? annual : quarterly)?.value }
    }

    func reportedChange(for period: ReportedChanges.Period, now: Date) -> ReportedChanges.Report? {
        guard let report = reportedChanges?.value?[period], let checked = statementClock(now: now),
              Self.validReportedChange(report, period: period, listing: listing, checked: checked) else { return nil }
        return report
    }

    /// Rebuild comparable columns only from figures that the included archive attributes to the selected filing.
    func archivedReportedChange(for requested: Filing, now: Date) -> ReportedChanges.Report? {
        archivedReportedChanges(for: [requested], now: now)[requested.accession]
    }

    func archivedReportedChanges(for requested: [Filing], now: Date) -> [String: ReportedChanges.Report] {
        guard let checked = statementClock(now: now) else { return [:] }
        let periods = Set(requested.compactMap { SECListingStatementReceipt.comparisonPeriod($0.form) })
        let quarters = periods.contains(.quarterly) ? validatedQuarterlyMetrics(now: now) : []
        var reports: [String: ReportedChanges.Report] = [:]
        for filing in requested {
            guard let period = SECListingStatementReceipt.comparisonPeriod(filing.form),
                  filings.contains(where: { $0.namesSameDocument(as: filing) }) else { continue }
            reports[filing.accession] = archivedReportedChange(for: filing, period: period,
                metrics: period == .quarterly ? quarters : annualMetrics, checked: checked)
        }
        return reports
    }

    private func archivedReportedChange(for requested: Filing, period: ReportedChanges.Period,
                                        metrics: [Metric], checked: Date) -> ReportedChanges.Report? {
        let supported = OwnerFinancialHistory.Metric.ID.core + [.dilutedEPS]
        let columns = metrics.map { metric in
            (metric: metric, points: metric.points.filter { point in
                point.accession == requested.accession && point.form == requested.form && point.filedAt == requested.filedAt
                    && listing.matchesStatementSource(point.filingUrl, filing: requested)
            })
        }
        guard let latestEnd = columns.flatMap(\.points).map(\.periodEnd).max() else { return nil }
        let pairs = supported.compactMap { definition -> ReportedChanges.Report? in
            guard let column = columns.first(where: { $0.metric.id == definition.rawValue }),
                  let current = column.points.first(where: { $0.periodEnd == latestEnd }) else { return nil }
            let metric = column.metric
            let matching = column.points.compactMap { previous -> ReportedChanges.Report? in
                guard previous.filingUrl == current.filingUrl, previous.periodEnd < current.periodEnd else { return nil }
                let line = ReportedChanges.Report.Metric(id: metric.id, label: metric.label, unit: metric.unit,
                    accountingBasis: metric.accountingBasis, current: current.value, previous: previous.value,
                    revenueConcept: metric.revenueConcept, revenueNetOfInterest: metric.revenueNetOfInterest)
                let pair = ReportedChanges.Report(periodStart: current.periodStart, periodEnd: current.periodEnd,
                    previousStart: previous.periodStart, previousEnd: previous.periodEnd, filedAt: requested.filedAt,
                    accession: requested.accession, form: requested.form, filingUrl: current.filingUrl, metrics: [line])
                return Self.validReportedChange(pair, period: period, listing: listing, checked: checked) ? pair : nil
            }
            return matching.count == 1 ? matching.first : nil
        }
        guard let reference = pairs.first, let head = reference.metrics.first else { return nil }
        let aligned = pairs.filter { pair in
            pair.periodStart == reference.periodStart && pair.periodEnd == reference.periodEnd
                && pair.previousStart == reference.previousStart && pair.previousEnd == reference.previousEnd
                && pair.filingUrl == reference.filingUrl && pair.metrics.first?.unit.prefix(3) == head.unit.prefix(3)
                && pair.metrics.first?.accountingBasis == head.accountingBasis
        }
        return .init(periodStart: reference.periodStart, periodEnd: reference.periodEnd, previousStart: reference.previousStart,
                     previousEnd: reference.previousEnd, filedAt: reference.filedAt, accession: reference.accession,
                     form: reference.form, filingUrl: reference.filingUrl, metrics: aligned.flatMap(\.metrics))
    }

    static func validReportedChange(_ report: ReportedChanges.Report, period: ReportedChanges.Period, listing: SECListing, checked: Date) -> Bool {
        guard
              let filed = Self.statementDay(report.filedAt), filed <= checked,
              let start = Self.statementDay(report.periodStart), let end = Self.statementDay(report.periodEnd), end <= filed,
              let previousStart = Self.statementDay(report.previousStart), let previousEnd = Self.statementDay(report.previousEnd),
              (period == .annual ? Self.annualForms : Self.interimForms).contains(report.form),
              listing.originalURL(report.filingUrl, accession: report.accession) != nil else { return false }
        let currentMonths = Self.cashFlowMonths(start: start, end: end, interim: period == .quarterly)
        let previousMonths = Self.cashFlowMonths(start: previousStart, end: previousEnd, interim: period == .quarterly)
        let expectedMonths = period == .annual ? 12 : 3
        let startGap = (start.timeIntervalSince(previousStart) / 86_400).rounded()
        let endGap = (end.timeIntervalSince(previousEnd) / 86_400).rounded()
        guard currentMonths == expectedMonths, previousMonths == expectedMonths, abs(endGap - startGap) <= 7,
              (349...381).contains(startGap), (349...381).contains(endGap),
              (1...5).contains(report.metrics.count), Set(report.metrics.map(\.id)).count == report.metrics.count,
              Set(report.metrics.map { $0.unit.prefix(3) }).count == 1 else { return false }
        let allowed = OwnerFinancialHistory.Metric.ID.core + [.dilutedEPS]
        return report.metrics.allSatisfy { metric in
            guard let definition = allowed.first(where: { $0.rawValue == metric.id }) else { return false }
            return metric.label == definition.label && validFinancialUnit(metric.unit, perShare: definition == .dilutedEPS)
                && metric.revenueConcept == ReportedRevenueConcept.required(for: listing.cik, metric: metric.id)
                && ReportedRevenueConcept.validNetInterestMarker(metric.revenueNetOfInterest, for: listing.cik, metric: metric.id)
                && (metric.revenueConcept == nil || metric.accountingBasis == "US GAAP")
                && ["US GAAP", "IFRS"].contains(metric.accountingBasis) && metric.amounts != nil
        }
    }

    private func statementClock(now: Date) -> Date? {
        guard let raw = financialsRetrievedAt, let clock = OwnerFilingCheckValidator.timestamp(raw),
              clock <= now.addingTimeInterval(300) else { return nil }
        return clock
    }

    private static func statementDay(_ text: String) -> Date? {
        guard text.count == 10 else { return nil }
        return OwnerFilingCheckValidator.timestamp(text, dateAllowed: true)
    }

    private static let amountPattern = #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#
    private static func validFinancialUnit(_ value: String, perShare: Bool) -> Bool {
        let pattern = perShare ? #"\A[A-Z]{3}/shares\z"# : #"\A[A-Z]{3}\z"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }
    private static let annualForms = ["10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"]
    private static let interimForms = ["10-Q", "10-Q/A"]

    private func statementBasics(form: String, interim: Bool, unit: String, basis: String, accession: String,
                                 filingUrl: String, documentUrl: String? = nil) -> Bool {
        (interim ? Self.interimForms : Self.annualForms).contains(form)
            && unit.count == 3 && unit.allSatisfy({ $0.isASCII && $0.isUppercase })
            && ["US GAAP", "IFRS"].contains(basis)
            && listing.originalURL(filingUrl, accession: accession) != nil
            && (documentUrl.map { listing.originalURL($0, accession: accession) != nil } ?? true)
    }

    func validatedBalanceSheets(now: Date) -> ValidatedStatements<OwnerFinancialHistory.BalanceSheets.Balance> {
        guard let sheets = balanceSheets?.value, let clock = statementClock(now: now),
              sheets.annual.count <= 5, sheets.quarterly.count <= 12 else { return .init() }
        func valid(_ list: [OwnerFinancialHistory.BalanceSheets.Balance], interim: Bool) -> [OwnerFinancialHistory.BalanceSheets.Balance] {
            let counts = Dictionary(grouping: list, by: \.asOf).mapValues(\.count)
            return list.filter { report in
                guard counts[report.asOf] == 1,
                      statementBasics(form: report.form, interim: interim, unit: report.unit, basis: report.accountingBasis,
                                      accession: report.accession, filingUrl: report.filingUrl),
                      let asOf = Self.statementDay(report.asOf), let filed = Self.statementDay(report.filedAt), asOf <= filed, filed <= clock,
                      !report.values.isEmpty else { return false }
                return report.values.allSatisfy { field, value in
                    OwnerFinancialHistory.BalanceSheets.Balance.Field(rawValue: field) != nil
                        && value.range(of: Self.amountPattern, options: .regularExpression) != nil
                }
            }.sorted { $0.asOf > $1.asOf }
        }
        return .init(annual: valid(sheets.annual, interim: false), interim: valid(sheets.quarterly, interim: true))
    }

    func validatedCashFlows(now: Date) -> ValidatedStatements<OwnerFinancialHistory.CashFlowStatements.Report> {
        guard let flows = cashFlowStatements?.value, let clock = statementClock(now: now),
              flows.annual.count <= 5, flows.quarterly.count <= 12 else { return .init() }
        typealias Report = OwnerFinancialHistory.CashFlowStatements.Report
        func valid(_ list: [Report], interim: Bool) -> [Report] {
            let counts = Dictionary(grouping: list, by: { $0.periodStart + "|" + $0.periodEnd }).mapValues(\.count)
            return list.filter { report in
                guard counts[report.periodStart + "|" + report.periodEnd] == 1,
                      statementBasics(form: report.form, interim: interim, unit: report.unit, basis: report.accountingBasis,
                                      accession: report.accession, filingUrl: report.filingUrl, documentUrl: report.documentUrl),
                      let start = Self.statementDay(report.periodStart), let end = Self.statementDay(report.periodEnd),
                      let filed = Self.statementDay(report.filedAt), end <= filed, filed <= clock,
                      SECListingDetailReceipt.cashFlowMonths(start: start, end: end, interim: interim) != nil,
                      !report.values.isEmpty else { return false }
                return report.values.allSatisfy { field, value in
                    guard let kind = Report.Field(rawValue: field), value.range(of: Self.amountPattern, options: .regularExpression) != nil else { return false }
                    return !kind.isOutlay || (report.amount(kind) ?? -1) >= 0
                }
            }.sorted { ($0.periodEnd, $0.periodStart) > ($1.periodEnd, $1.periodStart) }
        }
        return .init(annual: valid(flows.annual, interim: false), interim: valid(flows.quarterly, interim: true))
    }

    /// The length of a cash-flow period by its complete date range: 12 for a fiscal year; 3, 6 or 9 for an
    /// interim report's quarter or year-to-date cumulative period. Anything else isn't a reported period.
    static func cashFlowMonths(start: Date, end: Date, interim: Bool) -> Int? {
        let days = Int((end.timeIntervalSince(start) / 86_400).rounded()) + 1
        if !interim { return (350...380).contains(days) ? 12 : nil }
        switch days {
        case 77...105: return 3
        case 168...196: return 6
        case 259...287: return 9
        default: return nil
        }
    }

    /// The latest validated annual cash flow with both operating cash flow and capital expenditure, for the DCF.
    func dcfReference(now: Date) -> OwnerFinancialHistory.CashFlowStatements.Report? {
        validatedCashFlows(now: now).annual.first { $0.freeCashFlow != nil }
    }

    /// Passages only when they quote the exact current business report of this issuer.
    func validatedPassages(now: Date) -> BusinessPassages? {
        guard let profile = validatedProfile(now: now), let report = profile.businessReport,
              let passages = profile.businessPassages?.value,
              passages.schemaVersion == "sec-business-passages-v1", passages.cik == listing.cik, passages.report == report,
              let retrieved = OwnerFilingCheckValidator.timestamp(passages.retrievedAt), retrieved <= now.addingTimeInterval(300),
              let filed = Self.statementDay(report.filedAt), filed <= retrieved,
              passages.sourceSha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil else { return nil }
        func readable(_ passage: BusinessPassages.Passage) -> Bool {
            let text = passage.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !text.isEmpty && passage.text.count <= 1_200
                && !passage.text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) && $0 != "\n" }
        }
        guard readable(passages.passages.business), passages.passages.revenue.map(readable) ?? true else { return nil }
        return passages
    }

    struct LossyMetrics: Decodable {
        let value: [Metric]?
        init(from decoder: Decoder) throws { value = try? [Metric](from: decoder) }
        init(_ value: [Metric]?) { self.value = value }
    }

    /// Quarterly series that pass every check, in their received order. An invalid series is left out on
    /// its own; a metric id that appears twice is left out entirely. Annual figures are never affected.
    func validatedQuarterlyMetrics(now: Date) -> [Metric] {
        guard let metrics = quarterlyMetrics?.value, metrics.count <= 5, let raw = financialsRetrievedAt,
              let clock = OwnerFilingCheckValidator.timestamp(raw), clock <= now.addingTimeInterval(300) else { return [] }
        func date(_ text: String) -> Date? {
            guard text.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(text, dateAllowed: true)
        }
        let supported = OwnerFinancialHistory.Metric.ID.core + [.dilutedEPS]
            + (Self.reportedInterimListingIDs.contains(listing.id) ? [.grossProfit] : [])
        let counts = Dictionary(grouping: metrics, by: \.id).mapValues(\.count)
        return metrics.filter { metric in
            guard counts[metric.id] == 1, let kind = supported.first(where: { $0.rawValue == metric.id }), metric.label == kind.label,
                  metric.revenueConcept == ReportedRevenueConcept.required(for: listing.cik, metric: metric.id),
                  ReportedRevenueConcept.validNetInterestMarker(metric.revenueNetOfInterest, for: listing.cik, metric: metric.id),
                  metric.revenueConcept == nil || metric.accountingBasis == "US GAAP",
                  Self.validFinancialUnit(metric.unit, perShare: kind == .dilutedEPS), ["US GAAP", "IFRS"].contains(metric.accountingBasis),
                  (1...quarterlyLimit).contains(metric.points.count), Set(metric.points.map(\.periodEnd)).count == metric.points.count,
                  Set(metric.points.map(\.periodStart)).count == metric.points.count else { return false }
            return metric.points.allSatisfy { point in
                guard let start = date(point.periodStart), let end = date(point.periodEnd), let filed = date(point.filedAt),
                      (77...105).contains(Int((end.timeIntervalSince(start) / 86_400).rounded()) + 1),
                      end <= filed, filed <= clock,
                      point.value.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil,
                      point.decimal != nil, let source = listing.originalURL(point.filingUrl, accession: point.accession) else { return false }
                if Self.interimForms.contains(point.form) { return true }
                guard Self.reportedInterimListingIDs.contains(listing.id), point.form == "6-K",
                      metric.id != OwnerFinancialHistory.Metric.ID.cashFlow.rawValue,
                      metric.unit == (kind == .dilutedEPS ? "EUR/shares" : "EUR"),
                      point.sourceSha256?.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
                      let acquired = point.sourceRetrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                      filed <= acquired, acquired <= clock else { return false }
                if listing.id == Self.spotifyListingID {
                    return metric.accountingBasis == "IFRS" && verifiedSpotifyQuarter(point, source: source, filed: filed)
                }
                return metric.accountingBasis == "US GAAP" && verifiedASMLQuarter(point, source: source)
            }
        }
    }

    private func verifiedSpotifyQuarter(_ point: OwnerFinancialHistory.Point, source: URL, filed: Date) -> Bool {
        let monthDay = String(point.periodEnd.suffix(5))
        let starts = ["03-31": "01-01", "06-30": "04-01", "09-30": "07-01"]
        let periodYear = Int(point.periodEnd.prefix(4))
        let filename = source.lastPathComponent
        let fileYear = Int(filename.dropFirst(5).prefix(4))
        guard let periodYear, let fileYear, fileYear == periodYear || fileYear == periodYear + 1,
              let start = starts[monthDay], point.periodStart == "\(periodYear)-\(start)",
              filename == "spot-\(fileYear)\(monthDay.replacingOccurrences(of: "-", with: ""))x6xk.htm",
              let reportEnd = OwnerFilingCheckValidator.timestamp("\(fileYear)-\(monthDay)", dateAllowed: true),
              (0...90 * 86_400).contains(filed.timeIntervalSince(reportEnd)) else { return false }
        return true
    }

    private func verifiedASMLQuarter(_ point: OwnerFinancialHistory.Point, source: URL) -> Bool {
        guard let periodYear = Int(point.periodEnd.prefix(4)), let filedYear = Int(point.filedAt.prefix(4)),
              let month = Int(point.periodEnd.dropFirst(5).prefix(2)), [3, 6, 9, 12].contains(month),
              let filedMonth = Int(point.filedAt.dropFirst(5).prefix(2)), filedMonth == month % 12 + 1,
              let periodDay = Int(point.periodEnd.suffix(2)), (24...31).contains(periodDay),
              ["financialstatementsusgaa.htm", "financial_statementsxusx.htm"].contains(source.lastPathComponent),
              filings.contains(where: { filing in
                  filing.form == "6-K" && filing.accession == point.accession && filing.filedAt == point.filedAt
                      && listing.originalURL(filing.documentUrl, accession: point.accession)?.lastPathComponent == "form6-kquarterlyfilings.htm"
              }) else { return false }
        let reportYear = filedYear - (month == 12 ? 1 : 0)
        return reportYear == periodYear || reportYear == periodYear + 1
    }

    /// A same-filing prior-year column in a validated standalone Form 6-K chart series.
    func priorInterimColumn(for current: OwnerFinancialHistory.Point, in metric: Metric) -> OwnerFinancialHistory.Point? {
        guard Self.reportedInterimListingIDs.contains(listing.id), current.form == "6-K", current.sourceSha256 != nil,
              let year = Int(current.periodEnd.prefix(4)) else { return nil }
        return metric.points.first { point in
            guard point.form == current.form, point.accession == current.accession, point.filingUrl == current.filingUrl,
                  point.sourceSha256 == current.sourceSha256, point.filedAt == current.filedAt else { return false }
            if listing.id == Self.asmlListingID {
                return point.periodEnd.prefix(7) == "\(year - 1)\(current.periodEnd.dropFirst(4).prefix(3))"
            }
            return point.periodEnd == "\(year - 1)\(current.periodEnd.dropFirst(4))"
                && point.periodStart == "\(year - 1)\(current.periodStart.dropFirst(4))"
        }
    }

    /// Project the newest original Form 6-K income statement and its comparable same-filing columns for Updates.
    func latestFiledInterimComparison(now: Date) -> ReportedChanges.Report? {
        guard Self.reportedInterimListingIDs.contains(listing.id) else { return nil }
        let validated = validatedQuarterlyMetrics(now: now)
        guard let revenue = validated.first(where: { $0.id == "revenue" }),
              let current = revenue.points.filter({ $0.form == "6-K" }).max(by: { $0.periodEnd < $1.periodEnd }),
              let prior = priorInterimColumn(for: current, in: revenue) else { return nil }
        let metrics = validated.compactMap { metric -> ReportedChanges.Report.Metric? in
            guard let point = metric.points.first(where: {
                $0.periodStart == current.periodStart && $0.periodEnd == current.periodEnd && $0.form == current.form
                    && $0.accession == current.accession && $0.filingUrl == current.filingUrl
                    && $0.filedAt == current.filedAt && $0.sourceSha256 == current.sourceSha256
            }), let previous = priorInterimColumn(for: point, in: metric), previous.periodEnd == prior.periodEnd,
                  previous.periodStart == prior.periodStart else { return nil }
            return .init(id: metric.id, label: metric.label, unit: metric.unit, accountingBasis: metric.accountingBasis,
                         current: point.value, previous: previous.value, revenueConcept: metric.revenueConcept,
                         revenueNetOfInterest: metric.revenueNetOfInterest)
        }
        return .init(periodStart: current.periodStart, periodEnd: current.periodEnd, previousStart: prior.periodStart,
                     previousEnd: prior.periodEnd, filedAt: current.filedAt, accession: current.accession,
                     form: current.form, filingUrl: current.filingUrl, metrics: metrics)
    }

    /// Official SEC EDGAR company record fields. It inherits `filingsRetrievedAt` as its retrieval time.
    struct CompanyProfile: Decodable, Equatable {
        struct Industry: Decodable, Equatable {
            /// The SEC's four-digit Standard Industrial Classification code.
            let code: String
            let name: String
        }
        struct FormerName: Decodable, Equatable {
            let name: String
            let from: String?
            let to: String?
        }
        let industry: Industry?
        let formerNames: [FormerName]
        /// The latest original 10-K, 20-F or 40-F.
        let businessReport: Filing?
        /// Optional short excerpts from that report. Unreadable values are ignored; the profile stays.
        var businessPassages: LossyPassages? = nil
    }

    /// `sec-business-passages-v1`: short, possibly clipped quotes from the current business report.
    struct BusinessPassages: Decodable, Equatable {
        struct Passage: Decodable, Equatable {
            let text: String
            let truncated: Bool
        }
        struct Passages: Decodable, Equatable {
            let business: Passage
            let revenue: Passage?
        }
        let schemaVersion: String
        let cik: String
        let report: Filing
        let retrievedAt: String
        let sourceSha256: String
        let passages: Passages
    }

    struct LossyPassages: Decodable, Equatable {
        let value: BusinessPassages?
        init(from decoder: Decoder) throws { value = try? BusinessPassages(from: decoder) }
        init(_ value: BusinessPassages?) { self.value = value }
    }

    struct LossyCompanyProfile: Decodable {
        let value: CompanyProfile?
        init(from decoder: Decoder) throws { value = try? CompanyProfile(from: decoder) }
        init(_ value: CompanyProfile?) { self.value = value }
    }

    /// The profile only when every field passes; otherwise nil, without affecting the rest of the receipt.
    func validatedProfile(now: Date) -> CompanyProfile? {
        guard let profile = companyProfile?.value, let raw = filingsRetrievedAt,
              let retrieved = OwnerFilingCheckValidator.timestamp(raw), retrieved <= now.addingTimeInterval(300) else { return nil }
        func text(_ value: String, limit: Int) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= limit
                && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        }
        func day(_ value: String?) -> Date?? {
            guard let value else { return .some(nil) }
            guard value.count == 10, let date = OwnerFilingCheckValidator.timestamp(value, dateAllowed: true), date <= retrieved else { return nil }
            return .some(date)
        }
        if let industry = profile.industry {
            guard industry.code.range(of: #"\A[0-9]{4}\z"#, options: .regularExpression) != nil, text(industry.name, limit: 160) else { return nil }
        }
        guard profile.formerNames.count <= 8,
              Set(profile.formerNames.map { "\($0.name)|\($0.from ?? "")|\($0.to ?? "")" }).count == profile.formerNames.count else { return nil }
        for former in profile.formerNames {
            guard text(former.name, limit: 200), let from = day(former.from), let to = day(former.to) else { return nil }
            if let from, let to, from > to { return nil }
        }
        if let report = profile.businessReport {
            guard ["10-K", "20-F", "40-F"].contains(report.form),
                  let filed = day(report.filedAt), filed != nil,
                  listing.originalURL(report.documentUrl, accession: report.accession) != nil else { return nil }
        }
        return profile
    }

    func validate(expected: SECListing, now: Date) throws {
        func date(_ text: String) -> Date? {
            guard text.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(text, dateAllowed: true)
        }
        func clock(_ raw: String?) throws -> Date? {
            guard let raw else { return nil }
            guard let observed = OwnerFilingCheckValidator.timestamp(raw), observed <= now.addingTimeInterval(300) else {
                throw OwnerResearchError.invalidResponse
            }
            return observed
        }
        let filingClock = try clock(filingsRetrievedAt), figureClock = try clock(financialsRetrievedAt)
        guard schemaVersion == "sec-listing-detail-v1", listing.valid, listing == expected,
              filings.count <= 12, annualMetrics.count <= 5, Set(filings.map(\.id)).count == filings.count,
              Set(annualMetrics.map(\.id)).count == annualMetrics.count else { throw OwnerResearchError.invalidResponse }
        for filing in filings {
            guard let filingClock, let filed = date(filing.filedAt), filed <= filingClock,
                  ["10-K", "10-K/A", "10-Q", "10-Q/A", "20-F", "20-F/A", "40-F", "40-F/A", "8-K", "8-K/A", "6-K", "6-K/A"].contains(filing.form),
                  filing.noticeKind == nil || ["8-K", "8-K/A"].contains(filing.form),
                  listing.originalURL(filing.documentUrl, accession: filing.accession) != nil else { throw OwnerResearchError.invalidResponse }
        }
        let supported = OwnerFinancialHistory.Metric.ID.core + [.dilutedEPS]
        for metric in annualMetrics {
            guard let figureClock, let kind = supported.first(where: { $0.rawValue == metric.id }), metric.label == kind.label,
                  metric.revenueConcept == ReportedRevenueConcept.required(for: listing.cik, metric: metric.id),
                  ReportedRevenueConcept.validNetInterestMarker(metric.revenueNetOfInterest, for: listing.cik, metric: metric.id),
                  metric.revenueConcept == nil || metric.accountingBasis == "US GAAP",
                  Self.validFinancialUnit(metric.unit, perShare: kind == .dilutedEPS), ["US GAAP", "IFRS"].contains(metric.accountingBasis),
                  !metric.points.isEmpty, metric.points.count <= annualLimit, Set(metric.points.map(\.periodEnd)).count == metric.points.count else {
                throw OwnerResearchError.invalidResponse
            }
            for point in metric.points {
                guard let start = date(point.periodStart), let end = date(point.periodEnd), let filed = date(point.filedAt),
                      (350...380).contains(Int(end.timeIntervalSince(start) / 86400) + 1), end <= filed, filed <= figureClock,
                      ["10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"].contains(point.form),
                      point.value.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil,
                      point.decimal != nil, listing.originalURL(point.filingUrl, accession: point.accession) != nil else {
                    throw OwnerResearchError.invalidResponse
                }
            }
        }
    }
}


/// A read-only brokerage snapshot. Only the open Linked accounts screen retains this response.
struct AnalystWireSnapshot: Decodable {
    enum Status: String, Decodable { case available, notConfigured = "not_configured", unsupported, unavailable }
    struct Provider: Decodable {
        let name: String
        let estimatesReference: String
        let ratingsReference: String
    }
    struct EstimateRange: Decodable {
        let low: String
        let average: String
        let high: String
        let contributors: Int

        var valid: Bool {
            let values = [low, average, high].compactMap { value -> Decimal? in
                guard value.range(of: #"\A-?[0-9]{1,26}(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil else { return nil }
                return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
            }
            return values.count == 3 && values[0] <= values[1] && values[1] <= values[2] && (1...500).contains(contributors)
        }
    }
    struct Estimate: Decodable, Identifiable {
        let periodEnd: String
        let revenue: EstimateRange?
        let eps: EstimateRange?
        var id: String { periodEnd }
    }
    struct Rating: Decodable, Hashable {
        let date: String
        let firm: String
        let newGrade: String
        let previousGrade: String?
        let action: String
    }
    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: Status
    let provider: Provider?
    let estimatesRetrievedAt: String?
    let ratingsRetrievedAt: String?
    let annualEstimates: [Estimate]
    let ratingActions: [Rating]

    func validate(expected: ResearchCompany, now: Date) throws {
        try validate(symbol: expected.symbol, cik: expected.cik, now: now)
    }

    /// The same rules for a curated company and for an exact SEC listing: the snapshot must name this
    /// exact ticker and issuer.
    func validate(symbol expectedSymbol: String, cik expectedCIK: String, now: Date) throws {
        func validStamp(_ value: String?) -> Bool {
            guard let value else { return true }
            return OwnerFilingCheckValidator.timestamp(value).map { $0 <= now.addingTimeInterval(300) } ?? false
        }
        func validDay(_ value: String) -> Bool {
            value.count == 10 && OwnerFilingCheckValidator.timestamp(value, dateAllowed: true) != nil
        }
        func readable(_ value: String, max: Int) -> Bool {
            !value.isEmpty && value.count <= max && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
                && value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }

        guard schemaVersion == "analyst-snapshot-v1", symbol == expectedSymbol, cik == expectedCIK,
              validStamp(estimatesRetrievedAt), validStamp(ratingsRetrievedAt),
              (estimatesRetrievedAt != nil || annualEstimates.isEmpty), (ratingsRetrievedAt != nil || ratingActions.isEmpty),
              annualEstimates.count <= 5, Set(annualEstimates.map(\.id)).count == annualEstimates.count,
              ratingActions.count <= 12, Set(ratingActions).count == ratingActions.count else { throw OwnerResearchError.invalidResponse }
        let hasRead = estimatesRetrievedAt != nil || ratingsRetrievedAt != nil
        switch status {
        case .notConfigured, .unsupported:
            guard provider == nil && !hasRead else { throw OwnerResearchError.invalidResponse }
        case .available, .unavailable:
            guard let provider, provider.name == "Financial Modeling Prep",
                  provider.estimatesReference == "https://site.financialmodelingprep.com/developer/docs/stable/financial-estimates",
                  provider.ratingsReference == "https://site.financialmodelingprep.com/developer/docs/stable/grades",
                  (status == .available) == hasRead else { throw OwnerResearchError.invalidResponse }
        }
        for estimate in annualEstimates {
            guard let estimatesRetrievedAt, validDay(estimate.periodEnd), estimate.periodEnd >= String(estimatesRetrievedAt.prefix(10)),
                  estimate.revenue != nil || estimate.eps != nil, estimate.revenue?.valid ?? true, estimate.eps?.valid ?? true,
                  estimate.revenue.map({ Decimal(string: $0.low, locale: Locale(identifier: "en_US_POSIX")).map { $0 >= 0 } ?? false }) ?? true
            else { throw OwnerResearchError.invalidResponse }
        }
        for rating in ratingActions {
            guard let ratingsRetrievedAt, validDay(rating.date), rating.date <= String(ratingsRetrievedAt.prefix(10)),
                  readable(rating.firm, max: 120), readable(rating.newGrade, max: 48), readable(rating.action, max: 32),
                  rating.previousGrade.map({ readable($0, max: 48) }) ?? true else { throw OwnerResearchError.invalidResponse }
        }
    }
}

/// `brokerage-connect-v1`: a short-lived SnapTrade Connection Portal link opened only by an explicit tap.
/// The link grants nothing by itself: the reader gives read-only consent in SnapTrade's own pages. It is
/// never logged, stored or shown as text, and it carries no Kea credential.
struct BrokerageConnectReceipt: Decodable {
    enum Status: String, Decodable { case available, notConfigured = "not_configured", tryAgain = "try_again", unavailable }

    let schemaVersion: String
    let status: Status
    let portalUrl: String?

    /// The portal for `available`; nil for every other status. Throws when the receipt breaks either rule.
    func portal() throws -> URL? {
        guard schemaVersion == "brokerage-connect-v1" else { throw OwnerResearchError.invalidResponse }
        guard status == .available else {
            guard portalUrl == nil else { throw OwnerResearchError.invalidResponse }
            return nil
        }
        guard let raw = portalUrl, let url = Self.portalURL(raw) else { throw OwnerResearchError.invalidResponse }
        return url
    }

    static let portalPrefix = "https://app.snaptrade.com/snapTrade/redeemToken?"
    static let optionalKeys: Set<String> = ["clientId", "broker", "connectionPortalVersion", "sessionId", "connectionType"]

    /// Only the provider's exact token-redemption page: HTTPS `app.snaptrade.com` with no credentials or port,
    /// path `/snapTrade/redeemToken`, no fragment, one nonempty base64 or base64url `token` of at most 2,048
    /// characters, and only distinct known optional keys. An explicit connection type must be read-only.
    /// A raw `+` in a value is a literal `+`.
    static func portalURL(_ text: String) -> URL? {
        guard (1...3072).contains(text.utf8.count), text.utf8.allSatisfy({ (0x21...0x7E).contains($0) }),
              !text.contains("#"), text.hasPrefix(portalPrefix) else { return nil }
        let query = text.dropFirst(portalPrefix.count)
        let fields = query.split(separator: "&", omittingEmptySubsequences: false)
        guard (1...6).contains(fields.count) else { return nil }
        var seen = Set<String>()
        var token: String?
        for field in fields {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            // Percent-decoding leaves a raw "+" as a literal "+", as the server requires; it is never a space.
            guard parts.count == 2, let value = String(parts[1]).removingPercentEncoding,
                  !value.isEmpty, value.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { return nil }
            let key = String(parts[0])
            guard seen.insert(key).inserted else { return nil }
            if key == "token" {
                guard value.utf8.count <= 2048,
                      value.range(of: #"\A[A-Za-z0-9+/=_-]+\z"#, options: .regularExpression) != nil else { return nil }
                token = value
            } else {
                guard optionalKeys.contains(key), value.utf8.count <= 512,
                      key != "connectionType" || value == "read" else { return nil }
            }
        }
        guard token != nil, let url = URL(string: text), url.scheme == "https", url.host == "app.snaptrade.com",
              url.port == nil, url.user == nil, url.password == nil, url.path == "/snapTrade/redeemToken", url.fragment == nil
        else { return nil }
        return url
    }
}

/// What a Connect tap produced for the session that asked.
enum BrokerageConnectOutcome: Equatable {
    case portal(URL)
    /// An older server without the route (404, 405 or 501).
    case unsupported
    case notConfigured
    case tryAgain
    case unavailable
    /// A connection request is already opening for this session.
    case inProgress
}

// MARK: - Brokerage

/// Which brokers the server can connect (`brokerage-options-v1`, `owner/v1/brokerage-options`).
struct BrokerageConnectionOptions: Decodable {
    enum Broker: String, CaseIterable, Codable, Identifiable {
        case robinhood, schwab, fidelity
        var id: Self { self }
    }

    enum Status: String, Decodable { case available, notConfigured = "not_configured", unavailable }
    let schemaVersion: String
    let status: Status
    let allowed: [Broker]

    func validate() throws {
        guard schemaVersion == "brokerage-options-v1", Set(allowed).count == allowed.count,
              status == .available || allowed.isEmpty else { throw OwnerResearchError.invalidResponse }
    }
}

/// Linked brokerage accounts and positions (`brokerage-portfolio-v1`, `owner/v1/brokerage`), sourced
/// through SnapTrade on the server. `not_configured` means the server has no brokerage link set up.
struct BrokeragePortfolioReceipt: Decodable, Equatable {
    enum Status: String, Decodable { case available, notConfigured = "not_configured", unavailable }
    struct Account: Decodable, Equatable, Identifiable {
        enum ConnectionStatus: String, Decodable { case active, disconnected, needsReconnect = "needs_reconnect" }
        let id: String
        let name: String
        let positionsAsOf: String?
        let cashAsOf: String?
        let positions: [Position]?
        let cash: [Cash]?
        let unsupportedPositions: Int
        var reportedNetValue: ReportedNetValue? = nil
        var connectionStatus: ConnectionStatus? = nil
    }
    struct ReportedNetValue: Decodable, Equatable {
        let amount: String
        let currency: String
        let asOf: String?
    }
    struct Position: Decodable, Equatable, Identifiable {
        enum Kind: String, Decodable { case stock, adr, etf }
        let id: String
        let kind: Kind
        let ticker: String
        let name: String
        let exchange: String?
        let quantity: String
        let averageCost: String?
        let currency: String?
        /// Derived from SnapTrade's position snapshot, independently from live quotes.
        var reportedMarketValue: String? = nil

        var brokerageValue: Decimal? {
            reportedMarketValue.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        }

        var signedCostBasis: Decimal? {
            let locale = Locale(identifier: "en_US_POSIX")
            guard let averageCost, var cost = Decimal(string: averageCost, locale: locale),
                  var shares = Decimal(string: quantity, locale: locale) else { return nil }
            var basis = Decimal()
            return NSDecimalMultiply(&basis, &shares, &cost, .plain) == .noError ? basis : nil
        }

        /// Unrealized change on this position at the brokerage's holdings snapshot.
        var brokerageCostChange: (amount: Decimal, fraction: Decimal)? {
            brokerageValue.flatMap(costChange(at:))
        }

        /// Short-position gains divide by the magnitude of the cost basis.
        func costChange(at value: Decimal) -> (amount: Decimal, fraction: Decimal)? {
            guard let basis = signedCostBasis, basis != 0 else { return nil }
            let change = value - basis
            let fraction = change / abs(basis)
            guard !change.isNaN, !fraction.isNaN else { return nil }
            return (change, fraction)
        }

        func marketValue(at price: Decimal) -> Decimal? {
            guard currency == "USD", !price.isNaN, price > 0,
                  var units = Decimal(string: quantity, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            var trade = price, result = Decimal()
            guard NSDecimalMultiply(&result, &units, &trade, .plain) == .noError else { return nil }
            return result
        }

        /// Bind to the security's listing and SEC issuer. Share-class aliases stay distinct.
        func researchCompany(in directory: [ResearchCompany]) -> ResearchCompany? {
            guard currency == "USD", let exchange,
                  let known = ResearchCompany.initial.first(where: { $0.symbol == ticker }),
                  let listing = directory.first(where: { $0.symbol == ticker && $0.cik == known.cik }) else { return nil }
            switch ticker {
            case "TSM":
                guard kind == .adr, exchange == "XNYS" else { return nil }
            case "AAPL", "AMD", "AMZN", "ANT", "AVGO", "COST", "GOOG", "GOOGL", "META", "MSFT", "NVDA", "TSLA":
                guard kind == .stock, ["XNAS", "XNGS", "XNMS", "XNCM"].contains(exchange) else { return nil }
            default: return nil
            }
            return listing
        }
    }
    struct Cash: Decodable, Equatable {
        let currency: String
        let amount: String?
    }
    let schemaVersion: String
    let status: Status
    let source: String?
    let retrievedAt: String?
    let accounts: [Account]

    func validate(now: Date) throws {
        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }
        func readable(_ value: String) -> Bool {
            value.count <= 160 && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }
        func decimal(_ value: String, signed: Bool) -> Bool {
            guard matches(value, #"\A-?(?:0|[1-9][0-9]{0,18})(?:\.[0-9]{1,12})?\z"#) else { return false }
            return signed || !value.hasPrefix("-") || value.allSatisfy { "-0.".contains($0) }
        }
        func validTime(_ stamp: String?) -> Bool {
            guard let stamp else { return true }
            guard let parsed = OwnerFilingCheckValidator.timestamp(stamp) else { return false }
            return parsed <= now.addingTimeInterval(300)
        }
        guard schemaVersion == "brokerage-portfolio-v1", source == nil || source == "SnapTrade",
              validTime(retrievedAt), Set(accounts.map(\.id)).count == accounts.count else {
            throw OwnerResearchError.invalidResponse
        }
        guard status == .available else {
            guard accounts.isEmpty else { throw OwnerResearchError.invalidResponse }
            return
        }
        guard source == "SnapTrade", retrievedAt != nil else { throw OwnerResearchError.invalidResponse }
        for account in accounts {
            guard matches(account.id, #"\A[0-9a-f]{64}\z"#), readable(account.name), (0...1_000_000).contains(account.unsupportedPositions),
                  validTime(account.positionsAsOf), validTime(account.cashAsOf) else { throw OwnerResearchError.invalidResponse }
            if let value = account.reportedNetValue {
                guard matches(value.currency, #"\A[A-Z]{3}\z"#), decimal(value.amount, signed: true), validTime(value.asOf) else {
                    throw OwnerResearchError.invalidResponse
                }
            }
            let positions = account.positions ?? []
            guard Set(positions.map { $0.id.lowercased() }).count == positions.count else { throw OwnerResearchError.invalidResponse }
            for position in positions {
                guard let uuid = UUID(uuidString: position.id), uuid.uuidString.lowercased() == position.id,
                      matches(position.ticker, #"\A[A-Z0-9][A-Z0-9.\-]{0,19}\z"#), readable(position.name), decimal(position.quantity, signed: true),
                      position.averageCost.map({ decimal($0, signed: false) }) ?? true,
                      position.reportedMarketValue.map({ position.currency != nil && decimal($0, signed: true) }) ?? true,
                      position.exchange.map({ matches($0, #"\A[A-Z0-9]{4}\z"#) }) ?? true,
                      position.currency.map({ matches($0, #"\A[A-Z]{3}\z"#) }) ?? true else { throw OwnerResearchError.invalidResponse }
            }
            let cash = account.cash ?? []
            guard Set(cash.map(\.currency)).count == cash.count,
                  cash.allSatisfy({ matches($0.currency, #"\A[A-Z]{3}\z"#) && ($0.amount.map { decimal($0, signed: true) } ?? true) })
            else { throw OwnerResearchError.invalidResponse }
        }
    }
}


/// Dated account details kept in memory for the active private connection for display during a partial read.
/// The current receipt still supplies all totals, charts, and research scopes.
struct LinkedPortfolioLastReported {
    struct Holdings {
        let positions: [BrokeragePortfolioReceipt.Position]
        let asOf: String
        let unsupported: Int
    }

    struct Cash {
        let balances: [BrokeragePortfolioReceipt.Cash]
        let asOf: String
    }

    private(set) var holdings: [String: Holdings] = [:]
    private(set) var cash: [String: Cash] = [:]

    mutating func update(_ accounts: [BrokeragePortfolioReceipt.Account]) {
        let ids = Set(accounts.map(\.id))
        holdings = holdings.filter { ids.contains($0.key) }
        cash = cash.filter { ids.contains($0.key) }
        for account in accounts {
            if let positions = account.positions {
                holdings[account.id] = account.positionsAsOf.map { .init(positions: positions, asOf: $0, unsupported: account.unsupportedPositions) }
            }
            if let balances = account.cash {
                cash[account.id] = account.cashAsOf.map { .init(balances: balances, asOf: $0) }
            }
        }
    }

    /// A display-only copy of a still-linked account using one dated holdings snapshot.
    func accountWithRetainedHoldings(_ account: BrokeragePortfolioReceipt.Account) -> BrokeragePortfolioReceipt.Account? {
        guard account.positions == nil, account.connectionStatus != .disconnected,
              account.connectionStatus != .needsReconnect, let last = holdings[account.id], !last.positions.isEmpty else { return nil }
        return .init(id: account.id, name: account.name, positionsAsOf: last.asOf, cashAsOf: account.cashAsOf,
                     positions: last.positions, cash: account.cash, unsupportedPositions: last.unsupported,
                     reportedNetValue: account.reportedNetValue, connectionStatus: account.connectionStatus)
    }

    static func unavailable(_ account: BrokeragePortfolioReceipt.Account) -> [String] {
        var fields: [String] = []
        if account.positions == nil { fields.append("Holdings") }
        if account.cash?.contains(where: { $0.amount == nil }) != false { fields.append("Cash") }
        if account.reportedNetValue == nil { fields.append("Account value") }
        return fields
    }
}

// MARK: - Holdings outside the directory

/// A held ticker and SEC venue outside Kea's company directory, used to look up its filings and prices.
struct HeldSECListing: Hashable, Identifiable {
    let symbol: String
    let exchange: String
    var id: String { normalizedSymbol + "@" + exchange }
    var normalizedSymbol: String { symbol.replacingOccurrences(of: ".", with: "-") }
    var valid: Bool {
        symbol.range(of: #"\A[A-Z0-9][A-Z0-9.-]{0,19}\z"#, options: .regularExpression) != nil
            && ["Nasdaq", "NYSE", "NYSE American"].contains(exchange)
    }

    /// An exact ticker and venue match after the SEC's share-class separator is normalized.
    /// Ambiguous issuer results must be reviewed before they can become a saved identity.
    func exactListing(in listings: [SECListing]) -> SECListing? {
        guard valid else { return nil }
        let matches = listings.filter {
            $0.valid && $0.exchange == exchange && $0.symbol.replacingOccurrences(of: ".", with: "-") == normalizedSymbol
        }
        return matches.count == 1 ? matches.first : nil
    }
}

/// Recent filings for up to 10 held listings (`sec-holdings-filings-v1`, `owner/v1/holdings-filings`).
struct HeldSECFilingReceipt: Decodable {
    struct Entry: Decodable, Identifiable {
        enum Status: String, Decodable { case available, unconfirmed, unavailable }
        let requestedSymbol: String
        let exchange: String
        let status: Status
        let listing: SECListing?
        let filingsRetrievedAt: String?
        let filings: [SECListingDetailReceipt.Filing]
        var requested: HeldSECListing { .init(symbol: requestedSymbol, exchange: exchange) }
        var id: String { requested.id }

        func rejectsIssuer(_ expected: String?) -> Bool {
            if status == .unconfirmed { return true }
            return status == .available && expected.map { listing?.cik != $0 } == true
        }
    }
    let schemaVersion: String
    let results: [Entry]

    func validate(expected: [HeldSECListing], now: Date) throws {
        let forms = Set(["10-K", "10-K/A", "10-Q", "10-Q/A", "20-F", "20-F/A", "40-F", "40-F/A", "6-K", "6-K/A", "8-K", "8-K/A"])
        guard schemaVersion == "sec-holdings-filings-v1", results.map(\.requested) == expected,
              (1...10).contains(expected.count), Set(expected.map(\.id)).count == expected.count, expected.allSatisfy(\.valid)
        else { throw OwnerResearchError.invalidResponse }
        for result in results {
            guard result.status == .available else {
                guard result.listing == nil && result.filingsRetrievedAt == nil && result.filings.isEmpty else { throw OwnerResearchError.invalidResponse }
                continue
            }
            guard let listing = result.listing, listing.valid, listing.exchange == result.exchange,
                  listing.symbol.replacingOccurrences(of: ".", with: "-") == result.requested.normalizedSymbol,
                  let stamp = result.filingsRetrievedAt, let clock = OwnerFilingCheckValidator.timestamp(stamp),
                  clock <= now.addingTimeInterval(300), result.filings.count <= 3,
                  Set(result.filings.map(\.accession)).count == result.filings.count else { throw OwnerResearchError.invalidResponse }
            for filing in result.filings {
                guard forms.contains(filing.form), filing.filedAt.count == 10, filing.filedAt <= String(stamp.prefix(10)),
                      filing.noticeKind == nil || ["8-K", "8-K/A"].contains(filing.form),
                      OwnerFilingCheckValidator.timestamp(filing.filedAt, dateAllowed: true) != nil,
                      listing.originalURL(filing.documentUrl, accession: filing.accession) != nil else { throw OwnerResearchError.invalidResponse }
            }
        }
    }
}

// MARK: - SEC insider transactions by issuer (sec-insider-history-v1)

/// As-filed Form 4 open-market or private purchases (`P`) and sales (`S`) for one exact SEC listing, from the
/// SEC's quarterly ownership data sets and, after the newest archive, original Form 4 XML. A research record,
/// not a trading signal. Reported prices carry no normalized currency, and an issuer can report several
/// share classes, so a row's security title is shown as filed rather than tied to the listed class.
struct SECInsiderHistory: Decodable {
    enum Status: String, Decodable { case available, unavailable }

    struct Archive: Decodable, Equatable {
        let quarter: String
        let sourceUrl: String
        let sha256: String
        let retrievedAt: String
    }

    struct Owner: Decodable, Equatable {
        let name: String
        let roles: [String]
        let title: String?
    }

    struct Filing: Decodable, Equatable {
        let accession: String
        let filedAt: String
        let form: String
        let originalFilingDate: String?
        let scheduledPlan: Bool?
        let sourceUrl: String
    }

    struct Document: Decodable, Equatable {
        let sourceUrl: String
        let sha256: String
        let retrievedAt: String
    }

    struct Transaction: Decodable, Identifiable, Equatable {
        enum Code: String, Decodable { case purchase = "P", sale = "S" }
        let id: String
        let transactionDate: String
        let code: Code
        let securityTitle: String
        let shares: String
        let pricePerShare: String?
        let sharesAfter: String?
        let ownership: String?
        let hasFootnotes: Bool
        let reportingOwners: [Owner]
        let filing: Filing
        let document: Document?

        /// Parsed from the original Form 4 XML (`<accession>:xml-<row>`) rather than a quarterly data set.
        var isDirect: Bool { id.range(of: #":xml-[0-9]+\z"#, options: .regularExpression) != nil }
    }

    struct RecentCheck: Decodable, Equatable {
        let checkedAt: String
        let since: String
        let examinedFilings: Int
        let hasUnreadReports: Bool
    }

    static let transactionLimit = 40
    static let archiveLimit = 12
    static let roles: Set<String> = ["Director", "Officer", "TenPercentOwner", "Other"]

    let schemaVersion: String
    let listing: SECListing
    let status: Status
    let archives: [Archive]
    let transactions: [Transaction]
    let hasMore: Bool
    let recentCheck: RecentCheck?

    /// Day after a quarter, as the backend computes it: the first day of the next quarter.
    static func quarterEnd(_ quarter: String) -> String? {
        guard quarter.range(of: #"\A20[0-9]{2}q[1-4]\z"#, options: .regularExpression) != nil,
              let year = Int(quarter.prefix(4)), let number = Int(quarter.suffix(1)) else { return nil }
        return number == 4 ? String(format: "%04d-01-01", year + 1) : String(format: "%04d-%02d-01", year, 3 * number + 1)
    }

    /// Throws rather than repair: another listing, an unofficial source, an unbound filing link or document,
    /// an unsorted or oversized page, or an unknown value rejects the whole response.
    func validate(expected: SECListing, now: Date) throws {
        func fail() -> OwnerResearchError { .invalidResponse }
        func matches(_ value: String, _ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
        func day(_ value: String) -> Date? {
            guard value.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
        }
        func clock(_ value: String) -> Date? {
            OwnerFilingCheckValidator.timestamp(value).flatMap { $0 <= now.addingTimeInterval(300) ? $0 : nil }
        }
        func text(_ value: String, _ limit: Int) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= limit
                && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        }
        let decimal = #"\A[0-9]{1,18}(?:\.[0-9]{1,12})?\z"#
        let digest = #"\A[0-9a-f]{64}\z"#
        guard schemaVersion == "sec-insider-history-v1", expected.valid, listing == expected else { throw fail() }
        guard status == .available else {
            guard archives.isEmpty, transactions.isEmpty, !hasMore, recentCheck == nil else { throw fail() }
            return
        }
        guard (1...Self.archiveLimit).contains(archives.count), transactions.count <= Self.transactionLimit,
              Set(archives.map(\.quarter)).count == archives.count,
              zip(archives, archives.dropFirst()).allSatisfy({ $0.quarter > $1.quarter }) else { throw fail() }
        for archive in archives {
            let official = ["datastandardsinnovation", "structureddata"].map {
                "https://www.sec.gov/files/\($0)/data/insider-transactions-data-sets/\(archive.quarter)_form345.zip"
            }
            guard let end = Self.quarterEnd(archive.quarter), official.contains(archive.sourceUrl), matches(archive.sha256, digest),
                  let retrieved = clock(archive.retrievedAt), let ended = day(end), retrieved >= ended else { throw fail() }
        }
        if let recentCheck {
            guard recentCheck.since == Self.quarterEnd(archives[0].quarter), let since = day(recentCheck.since),
                  let checked = clock(recentCheck.checkedAt), checked >= since,
                  (0...50_000).contains(recentCheck.examinedFilings) else { throw fail() }
        }
        guard Set(transactions.map(\.id)).count == transactions.count,
              zip(transactions, transactions.dropFirst()).allSatisfy({
                  ($0.filing.filedAt, $0.transactionDate, $0.id) > ($1.filing.filedAt, $1.transactionDate, $1.id)
              }) else { throw fail() }
        var filings: [String: Filing] = [:]
        var documents: [String: Document?] = [:]
        var hashes: [String: String] = [:]
        for row in transactions {
            let filing = row.filing
            let suffix = row.id.hasPrefix(filing.accession + ":") ? String(row.id.dropFirst(filing.accession.count + 1)) : ""
            let direct = matches(suffix, #"\Axml-[1-9][0-9]{0,3}\z"#)
            guard direct || matches(suffix, #"\A[0-9]{1,38}\z"#),
                  matches(filing.accession, #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#), ["4", "4/A"].contains(filing.form),
                  let filed = day(filing.filedAt), filed <= now, let traded = day(row.transactionDate), traded <= filed,
                  listing.originalURL(filing.sourceUrl, accession: filing.accession)?.lastPathComponent == filing.accession + "-index.htm",
                  text(row.securityTitle, 120), matches(row.shares, decimal), Decimal(string: row.shares).map({ $0 > 0 }) ?? false,
                  row.pricePerShare.map({ matches($0, decimal) }) ?? true, row.sharesAfter.map({ matches($0, decimal) }) ?? true,
                  row.ownership.map({ ["D", "I"].contains($0) }) ?? true,
                  (1...20).contains(row.reportingOwners.count),
                  row.reportingOwners.allSatisfy({ owner in
                      text(owner.name, 160) && Set(owner.roles).count == owner.roles.count && Set(owner.roles).isSubset(of: Self.roles)
                          && (owner.title.map { text($0, 160) } ?? true)
                  }) else { throw fail() }
            if let original = filing.originalFilingDate {
                guard filing.form == "4/A", let previous = day(original), previous <= filed else { throw fail() }
            }
            // One filing per accession, read from one source.
            guard filings.updateValue(filing, forKey: filing.accession).map({ $0 == filing }) ?? true else { throw fail() }
            if let document = row.document {
                guard direct, let url = listing.originalURL(document.sourceUrl, accession: filing.accession),
                      url.pathExtension == "xml", matches(document.sha256, digest),
                      let read = clock(document.retrievedAt), read >= filed else { throw fail() }
                if let other = hashes[document.sha256], other != filing.accession { throw fail() }
                hashes[document.sha256] = filing.accession
            } else if direct {
                throw fail()
            }
            if let previous = documents.updateValue(row.document, forKey: filing.accession), previous != row.document { throw fail() }
        }
    }
}

/// Plain wording for the insider reader. Foundation only, so it can be checked off-device.
enum SECInsiderText {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", purchases = "Purchases", sales = "Sales"
        var id: Self { self }
        func includes(_ row: SECInsiderHistory.Transaction) -> Bool {
            switch self {
            case .all: true
            case .purchases: row.code == .purchase
            case .sales: row.code == .sale
            }
        }
    }

    static func kind(_ row: SECInsiderHistory.Transaction) -> String { row.code == .purchase ? "Purchase" : "Sale" }

    /// "Director", "Officer · Chief Financial Officer", "10% owner"; the SEC's roles only.
    static func role(_ owner: SECInsiderHistory.Owner) -> String? {
        let names = owner.roles.map { role -> String in
            switch role {
            case "TenPercentOwner": "10% owner"
            case "Officer": owner.title.map { "Officer · \($0)" } ?? "Officer"
            default: role
            }
        }
        return names.isEmpty ? owner.title : names.joined(separator: ", ")
    }

    static func reporters(_ row: SECInsiderHistory.Transaction) -> String {
        row.reportingOwners.map(\.name).joined(separator: ", ")
    }

    /// The price as reported, with no currency symbol: the SEC data has no normalized currency.
    static func price(_ row: SECInsiderHistory.Transaction) -> String? {
        row.pricePerShare.map { "\($0) per share as reported" }
    }

    static func ownership(_ row: SECInsiderHistory.Transaction) -> String? {
        switch row.ownership {
        case "D": "Direct ownership"
        case "I": "Indirect ownership"
        default: nil
        }
    }

    /// Plain labels for an amendment and a checked Rule 10b5-1 box.
    static func flags(_ row: SECInsiderHistory.Transaction) -> [String] {
        var labels: [String] = []
        if row.filing.form == "4/A" {
            labels.append(row.filing.originalFilingDate.map { "Amended (Form 4/A) · original filed \($0)" } ?? "Amended (Form 4/A)")
        }
        if row.filing.scheduledPlan == true { labels.append("Rule 10b5-1 plan box checked") }
        return labels
    }

    static func source(_ row: SECInsiderHistory.Transaction) -> String {
        row.document != nil ? "Read from the original Form 4" : "SEC quarterly data set"
    }

    /// "Q3 2026" for "2026q3".
    static func quarter(_ value: String) -> String { "Q\(value.suffix(1)) \(value.prefix(4))" }

    /// Coverage lines: quarterly archives, the recently checked originals, and the honest page bound.
    static func coverage(_ history: SECInsiderHistory, clock: (String) -> String) -> [String] {
        guard let latest = history.archives.first, let oldest = history.archives.last else { return [] }
        var lines = [history.archives.count == 1
            ? "SEC quarterly data set for \(quarter(latest.quarter)), retrieved \(clock(latest.retrievedAt))."
            : "SEC quarterly data sets \(quarter(oldest.quarter)) to \(quarter(latest.quarter)), latest retrieved \(clock(latest.retrievedAt))."]
        if let recent = history.recentCheck {
            lines.append("Original Form 4 filings since \(recent.since) checked \(clock(recent.checkedAt)).")
            if recent.hasUnreadReports {
                lines.append("Some newer filings haven’t been read yet, so recent coverage is incomplete.")
            }
        } else if let since = SECInsiderHistory.quarterEnd(latest.quarter) {
            lines.append("Filings since \(since) haven’t been checked yet, so the newest reports may be missing.")
        }
        if history.hasMore {
            lines.append("Showing the latest \(SECInsiderHistory.transactionLimit) qualifying transactions. Older ones in these data sets aren’t shown.")
        }
        return lines
    }
}

// MARK: - Attributed analyst data for wider SEC listings (sec-listing-analyst-v1)

/// One exact SEC listing's third-party estimates and firm rating actions, in the existing
/// `analyst-snapshot-v1` shape. Projections, never SEC-reported figures or a Kea recommendation.
struct SECListingAnalystReceipt: Decodable {
    let schemaVersion: String
    let listing: SECListing
    let analyst: AnalystWireSnapshot

    /// Throws rather than repair: a receipt for another issuer, venue or share class (even a similar
    /// ticker such as BRK.B for BRK-B) is never shown under this listing.
    func snapshot(expected: SECListing, now: Date) throws -> AnalystWireSnapshot {
        guard schemaVersion == "sec-listing-analyst-v1", expected.valid, listing == expected,
              analyst.status != .unsupported else { throw OwnerResearchError.invalidResponse }
        try analyst.validate(symbol: expected.symbol, cik: expected.cik, now: now)
        return analyst
    }
}

/// Wording shared by the curated and listing analyst screens. Foundation only, so it can be checked off-device.
enum AnalystAttributionText {
    /// Upcoming annual periods, earliest first. Only periods the source returned; none are filled in.
    static func periods(_ snapshot: AnalystWireSnapshot) -> [AnalystWireSnapshot.Estimate] {
        snapshot.annualEstimates.sorted { $0.periodEnd < $1.periodEnd }
    }

    static func range(_ range: AnalystWireSnapshot.EstimateRange, amount: (String) -> String) -> String {
        "Low \(amount(range.low)) · High \(amount(range.high)) · \(range.contributors) \(range.contributors == 1 ? "estimate" : "estimates")"
    }

    static func change(_ rating: AnalystWireSnapshot.Rating) -> String {
        rating.previousGrade.map { "\($0) → \(rating.newGrade)" } ?? rating.newGrade
    }

    /// The state of a listing's analyst read when no figures can be shown. Never a fabricated fallback.
    static func unavailable(_ snapshot: AnalystWireSnapshot?) -> String {
        switch snapshot?.status {
        case nil: "Analyst data isn’t available from this private desk."
        case .notConfigured?: "No analyst data source is connected to this private desk."
        case .unavailable?: "The analyst source couldn’t be read at the latest check."
        case .unsupported?, .available?: "Analyst coverage is unavailable for this listing."
        }
    }
}

// MARK: - Market prices for wider SEC listings (sec-listing-market-v1, sec-listing-quotes-v1)

extension HeldSECListing {
    /// The SEC venue for a brokerage market identifier code. Only these venues are SEC listings here.
    static func secExchange(mic: String?) -> String? {
        switch mic {
        case "XNAS", "XNGS", "XNMS", "XNCM": "Nasdaq"
        case "XNYS": "NYSE"
        case "XASE": "NYSE American"
        default: nil
        }
    }
}

extension BrokeragePortfolioReceipt.Position {
    /// The SEC venue for a USD stock or ADR. ETFs and other venues aren't SEC company listings.
    var secExchange: String? {
        guard currency == "USD", kind != .etf else { return nil }
        return HeldSECListing.secExchange(mic: exchange)
    }

    /// The exact held ticker and venue of a holding outside Kea's company directory. It carries no
    /// account, quantity or cost: these two values are all a listing read ever sends.
    func heldSECListing(outside directory: [ResearchCompany]) -> HeldSECListing? {
        guard researchCompany(in: directory) == nil, let exchange = secExchange else { return nil }
        let held = HeldSECListing(symbol: ticker, exchange: exchange)
        return held.valid ? held : nil
    }
}

/// `sec-listing-market-v1`: one wider listing's chart and latest trade, bound to the exact listing asked for.
struct SECListingMarketReceipt: Decodable {
    let schemaVersion: String
    let listing: SECListing
    let market: MarketWire

    /// Throws rather than repair: another issuer, venue, ticker or range is never drawn under this listing.
    func snapshot(expected: SECListing, range: MarketRange, now: Date) throws -> MarketSnapshot {
        guard schemaVersion == "sec-listing-market-v1", expected.valid, listing == expected else { throw OwnerResearchError.invalidResponse }
        guard market.ticker == expected.symbol else { throw MarketDataError.mismatchedTicker }
        guard market.range == range.rawValue else { throw MarketDataError.mismatchedRange }
        let snapshot = try MarketSnapshotValidator.validate(market, symbol: expected.symbol, range: range)
        if let asOf = snapshot.asOf, asOf > now.addingTimeInterval(300) { throw MarketDataError.invalidTimestamp }
        return snapshot
    }
}

/// `sec-listing-quotes-v1`: latest trades for held listings outside Kea's directory, one row for each
/// exact requested ticker and venue, in the order requested.
struct SECListingQuoteReceipt: Decodable {
    struct Row: Decodable {
        enum Status: String, Decodable { case confirmed, unconfirmed, unavailable }
        let requestedSymbol: String
        let exchange: String
        let status: Status
        let listing: SECListing?
        let market: MarketWire?
        var requested: HeldSECListing { .init(symbol: requestedSymbol, exchange: exchange) }
    }

    struct Quote: Equatable {
        let held: HeldSECListing
        let listing: SECListing
        let snapshot: MarketSnapshot
    }

    static let limit = 10
    let schemaVersion: String
    let results: [Row]

    /// Every row is checked before any is used: one malformed or crossed row rejects the whole receipt.
    /// Confirmed rows only, keyed by the normalized held identity, priced or not.
    func quotes(expected: [HeldSECListing], now: Date) throws -> [String: Quote] {
        guard schemaVersion == "sec-listing-quotes-v1", (1...Self.limit).contains(expected.count),
              Set(expected.map(\.id)).count == expected.count, expected.allSatisfy(\.valid),
              results.map(\.requested) == expected else { throw OwnerResearchError.invalidResponse }
        var quotes: [String: Quote] = [:]
        for row in results {
            guard row.status == .confirmed else {
                guard row.listing == nil, row.market == nil else { throw OwnerResearchError.invalidResponse }
                continue
            }
            // The ticker is compared case-sensitively once a class separator is written the SEC's way.
            guard let listing = row.listing, let wire = row.market, listing.valid, listing.exchange == row.exchange,
                  listing.symbol.replacingOccurrences(of: ".", with: "-") == row.requested.normalizedSymbol,
                  wire.ticker == listing.symbol, wire.range == MarketRange.day.rawValue, wire.currency == "USD",
                  wire.points?.isEmpty ?? true, !quotes.values.contains(where: { $0.listing.id == listing.id })
            else { throw OwnerResearchError.invalidResponse }
            let snapshot: MarketSnapshot
            do { snapshot = try MarketSnapshotValidator.validate(wire, symbol: listing.symbol, range: .day) }
            catch { throw OwnerResearchError.invalidResponse }
            if snapshot.availability == .available {
                guard snapshot.price != nil, let asOf = snapshot.asOf, asOf <= now.addingTimeInterval(300) else {
                    throw OwnerResearchError.invalidResponse
                }
            }
            quotes[row.requested.id] = Quote(held: row.requested, listing: listing, snapshot: snapshot)
        }
        return quotes
    }
}

/// One linked-account holding valued at a validated latest USD trade. A holding without one has no
/// mark and stays out of every sum; nothing is estimated or carried over.
struct LinkedPositionMark: Equatable {
    let value: Decimal
    let change: Decimal?
    let costBasisMagnitude: Decimal?
    let price: Decimal
    let dailyPercent: Decimal?
    let feed: String
    let trade: Date

    init?(position: BrokeragePortfolioReceipt.Position, quote: MarketSnapshot?) {
        guard let quote, quote.availability == .available, quote.currency == "USD", quote.range == .day,
              let price = quote.price?.value, let feed = quote.feed, let trade = quote.asOf,
              let value = position.marketValue(at: price) else { return nil }
        let costBasis = position.signedCostBasis
        change = costBasis.map { value - $0 }
        costBasisMagnitude = costBasis.map { abs($0) }
        self.value = value
        self.price = price
        self.dailyPercent = quote.changePercent?.value
        self.feed = feed
        self.trade = trade
    }
}

/// Totals linked-account holdings priced from validated quotes (`LinkedPositionMark`); a gain is given
/// only when every priced holding has a cost basis.
enum LinkedAccountPricing {
    struct Summary: Equatable {
        let total: Decimal
        let priced: Int
        let reported: Int
        /// Only when every priced holding has a cost basis.
        let gain: Decimal?
        let gainCostBasis: Decimal?
    }

    /// Distinct eligible holdings outside the directory across the given accounts, one per normalized
    /// ticker and venue, so the same security in several accounts is read once.
    static func listings(in accounts: [BrokeragePortfolioReceipt.Account], directory: [ResearchCompany]) -> [HeldSECListing] {
        var matched: [String: HeldSECListing] = [:]
        for position in accounts.flatMap({ $0.positions ?? [] }) {
            guard let held = position.heldSECListing(outside: directory), matched[held.id] == nil else { continue }
            matched[held.id] = held
        }
        return matched.values.sorted { $0.id < $1.id }
    }

    static func batches(_ listings: [HeldSECListing]) -> [[HeldSECListing]] {
        stride(from: 0, to: listings.count, by: SECListingQuoteReceipt.limit).map {
            Array(listings[$0..<min($0 + SECListingQuoteReceipt.limit, listings.count)])
        }
    }

    /// A known company keeps its exact directory quote; any other eligible holding uses only its own
    /// confirmed listing quote.
    static func quote(for position: BrokeragePortfolioReceipt.Position, directory: [ResearchCompany],
                      known: [String: MarketSnapshot], listed: [String: SECListingQuoteReceipt.Quote]) -> MarketSnapshot? {
        if let company = position.researchCompany(in: directory) { return known[company.symbol] }
        guard let held = position.heldSECListing(outside: directory), let quote = listed[held.id],
              quote.held.id == held.id else { return nil }
        return quote.snapshot
    }

    static func summary(positions: [BrokeragePortfolioReceipt.Position], unsupported: Int,
                        mark: (BrokeragePortfolioReceipt.Position) -> LinkedPositionMark?) -> Summary? {
        let marks = positions.compactMap(mark)
        guard !marks.isEmpty else { return nil }
        let gains = marks.compactMap(\.change)
        let gain = gains.count == marks.count ? gains.reduce(0, +) : nil
        let cost = marks.compactMap(\.costBasisMagnitude).reduce(0, +)
        return Summary(total: marks.map(\.value).reduce(0, +), priced: marks.count, reported: positions.count + unsupported,
                       gain: gain, gainCostBasis: gain == nil || cost.isNaN || cost <= 0 ? nil : cost)
    }
}

/// `sec-listing-watch-v1`: SEC listings the reader explicitly follows, and the filings Kea's server
/// last checked for each. Monitoring is server-side only; nothing here is a notification or research.
struct SECListingWatchReceipt: Decodable {
    enum Status: String, Decodable {
        /// Followed; the first check hasn't produced a result yet.
        case starting
        /// Verified at `filingsRetrievedAt`.
        case watching
        /// The latest refresh couldn't verify filings; dated prior results may remain.
        case unavailable
        /// The listing is no longer verified; dated prior results may remain.
        case unconfirmed
    }

    struct Entry: Decodable, Identifiable {
        let listing: SECListing
        let followedAt: String
        let filingsRetrievedAt: String?
        let status: Status
        let filings: [SECListingDetailReceipt.Filing]
        var statementPreview: SECListingDetailReceipt.LossyStatements<StatementPreview>? = nil
        var earningsRelease: SECListingDetailReceipt.LossyStatements<OwnerFilingWatch.Item>? = nil
        var managementContext: SECListingStatementReceipt.OptionalManagementContext? = nil
        var id: String { listing.id }

        func lastVerifiedCheck(at now: Date) -> Date? {
            guard let check = filingsRetrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }), check <= now else { return nil }
            return check
        }

        func recentVerifiedCheck(at now: Date) -> Date? {
            guard status == .watching, let check = lastVerifiedCheck(at: now), OwnerFilingWatch.isRecentCheck(check, at: now) else { return nil }
            return check
        }

        func verifiedStatementPreview(for filing: SECListingDetailReceipt.Filing, now: Date) -> SECListingDetailReceipt.ReportedChanges.Report? {
            guard status != .unconfirmed, let preview = statementPreview?.value, let period = SECListingStatementReceipt.comparisonPeriod(filing.form),
                  filings.contains(where: { $0.namesSameDocument(as: filing) }),
                  let retrieved = OwnerFilingCheckValidator.timestamp(preview.financialsRetrievedAt), retrieved <= now.addingTimeInterval(60),
                  preview.comparison.namesSameFiling(as: filing, listing: listing),
                  SECListingDetailReceipt.validReportedChange(preview.comparison, period: period, listing: listing, checked: retrieved) else { return nil }
            return preview.comparison
        }

        func verifiedEarningsRelease(for requested: SECListingDetailReceipt.Filing? = nil, now: Date) -> OwnerFilingWatch.Item? {
            guard status != .unconfirmed, filingsRetrievedAt != nil, let item = earningsRelease?.value,
                  IncludedListedEarnings.verified([item], for: listing, now: now).count == 1,
                  let filing = filings.first(where: { item.eventId == "sec:\(listing.cik):\($0.accession)" }),
                  requested.map({ $0.namesSameDocument(as: filing) }) ?? true,
                  filing.filedAt == item.publishedAt, filing.documentUrl == item.sourceUrl,
                  let exhibit = listing.earningsExhibitURL(for: filing),
                  exhibit.absoluteString == item.reportedRevenue?.exhibitUrl else { return nil }
            return item
        }

        func verifiedManagementNotes(for filing: SECListingDetailReceipt.Filing, now: Date) -> [SECListingStatementReceipt.ManagementContext.Note] {
            guard status != .unconfirmed, filingsRetrievedAt != nil,
                  filings.contains(where: { $0.namesSameDocument(as: filing) }) else { return [] }
            return managementContext?.value?.verifiedNotes(listing: listing, filing: filing, now: now) ?? []
        }
    }

    struct StatementPreview: Decodable {
        let financialsRetrievedAt: String
        let comparison: SECListingDetailReceipt.ReportedChanges.Report
    }

    let schemaVersion: String
    let results: [Entry]

    static let listingLimit = 20
    static let filingLimit = 12
    static let forms: Set<String> = ["10-K", "10-K/A", "10-Q", "10-Q/A", "20-F", "20-F/A", "40-F", "40-F/A", "6-K", "6-K/A", "8-K", "8-K/A"]

    func entry(for listing: SECListing) -> Entry? { results.first { $0.listing.id == listing.id } }
    func entry(for company: ResearchCompany) -> Entry? {
        let matches = results.filter { $0.listing.symbol == company.symbol && $0.listing.cik == company.cik }
        return matches.count == 1 ? matches.first : nil
    }
    func isFollowing(_ listing: SECListing) -> Bool { entry(for: listing) != nil }

    func validate(now: Date) throws {
        let latest = now.addingTimeInterval(300)
        guard schemaVersion == "sec-listing-watch-v1", results.count <= Self.listingLimit,
              Set(results.map(\.listing.id)).count == results.count else { throw OwnerResearchError.invalidResponse }
        for result in results {
            guard result.listing.valid, let followed = OwnerFilingCheckValidator.timestamp(result.followedAt), followed <= latest,
                  result.filings.count <= Self.filingLimit, Set(result.filings.map(\.accession)).count == result.filings.count else {
                throw OwnerResearchError.invalidResponse
            }
            guard let stamp = result.filingsRetrievedAt else {
                // No completed check yet (or the first one failed): nothing to show, and never "watching".
                guard result.filings.isEmpty, result.status != .watching else { throw OwnerResearchError.invalidResponse }
                continue
            }
            guard result.status != .starting, let retrieved = OwnerFilingCheckValidator.timestamp(stamp),
                  retrieved <= latest, retrieved >= followed else { throw OwnerResearchError.invalidResponse }
            for filing in result.filings {
                guard Self.forms.contains(filing.form), filing.filedAt.count == 10,
                      let filed = OwnerFilingCheckValidator.timestamp(filing.filedAt, dateAllowed: true), filed <= retrieved,
                      filing.noticeKind == nil || ["8-K", "8-K/A"].contains(filing.form),
                      result.listing.originalURL(filing.documentUrl, accession: filing.accession) != nil else {
                    throw OwnerResearchError.invalidResponse
                }
            }
        }
    }
}

// MARK: - Listing reports and watch

/// One filing's statement comparison for a listing (`sec-listing-report-v1`, `owner/v1/listing-report`).
struct SECListingStatementReceipt: Decodable {
    enum Status: String, Decodable { case available, noComparablePeriod = "no_comparable_period", unavailable }

    let schemaVersion: String
    let listing: SECListing
    let filing: SECListingDetailReceipt.Filing
    let financialsRetrievedAt: String?
    let comparison: SECListingDetailReceipt.ReportedChanges.Report?
    let status: Status
    var managementContext: OptionalManagementContext? = nil

    struct OptionalManagementContext: Decodable {
        let value: ManagementContext?
        init(from decoder: Decoder) throws { value = try? ManagementContext(from: decoder) }
    }

    struct ManagementContext: Decodable {
        struct Note: Decodable, Identifiable, Equatable {
            enum Topic: String, Decodable { case revenue, operatingIncome = "operating_income" }
            let topic: Topic
            let text: String
            let truncated: Bool
            let leadingOmitted: Bool
            var id: Topic { topic }
            var heading: String { topic == .revenue ? "Revenue" : "Operating income" }
            var quote: String { "“" + (leadingOmitted ? "…" : "") + text + (truncated ? "…" : "") + "”" }

            var valid: Bool {
                text == text.trimmingCharacters(in: .whitespacesAndNewlines)
                    && (5...25).contains(text.split(whereSeparator: { $0.isWhitespace }).count)
                    && text.count <= 420 && text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
            }
        }

        let schemaVersion: String
        let parserVersion: String
        let cik: String
        let filing: SECListingDetailReceipt.Filing
        let retrievedAt: String
        let sourceSha256: String
        let notes: [Note]

        func verifiedNotes(listing: SECListing, filing requested: SECListingDetailReceipt.Filing, now: Date) -> [Note] {
            guard schemaVersion == "sec-report-management-v1", parserVersion == "sec-mda-quoted-reasons/1",
                  cik == listing.cik, filing == requested, ["10-K", "10-Q"].contains(filing.form),
                  listing.originalURL(filing.documentUrl, accession: filing.accession) != nil,
                  sourceSha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
                  let checked = OwnerFilingCheckValidator.timestamp(retrievedAt), checked <= now.addingTimeInterval(60),
                  let filed = OwnerFilingCheckValidator.timestamp(filing.filedAt, dateAllowed: true), filed <= checked,
                  (1...2).contains(notes.count), Set(notes.map(\.id)).count == notes.count,
                  notes.allSatisfy(\.valid) else { return [] }
            return notes
        }
    }

    func verifiedManagementNotes(now: Date) -> [ManagementContext.Note] {
        managementContext?.value?.verifiedNotes(listing: listing, filing: filing, now: now) ?? []
    }

    static func comparisonPeriod(_ form: String) -> SECListingDetailReceipt.ReportedChanges.Period? {
        switch form {
        case "10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A": .annual
        case "10-Q", "10-Q/A": .quarterly
        default: nil
        }
    }

    func validate(listing expected: SECListing, filing requested: SECListingDetailReceipt.Filing, now: Date) throws {
        guard schemaVersion == "sec-listing-report-v1", expected.valid, listing.valid, listing.id == expected.id,
              filing == requested, let period = Self.comparisonPeriod(filing.form),
              listing.originalURL(filing.documentUrl, accession: filing.accession) != nil,
              filing.filedAt.count == 10, let date = OwnerFilingCheckValidator.timestamp(filing.filedAt, dateAllowed: true), date <= now else {
            throw OwnerResearchError.invalidResponse
        }
        if status == .unavailable {
            guard comparison == nil, financialsRetrievedAt == nil else { throw OwnerResearchError.invalidResponse }
            return
        }
        guard let retrieved = financialsRetrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
              retrieved <= now.addingTimeInterval(300) else { throw OwnerResearchError.invalidResponse }
        if status == .noComparablePeriod {
            guard comparison == nil else { throw OwnerResearchError.invalidResponse }
            return
        }
        guard let comparison, comparison.namesSameFiling(as: filing, listing: listing),
              SECListingDetailReceipt.validReportedChange(comparison, period: period, listing: listing, checked: retrieved) else {
            throw OwnerResearchError.invalidResponse
        }
    }
}

enum SECListingWatchError: Error, Equatable {
    /// An older server, or a listing the server can't follow (404).
    case unsupported
    /// The follow limit was reached (409).
    case limitReached
    /// The server couldn't update or verify right now (503).
    case unavailable
    /// The returned receipt didn't add or remove exactly the requested listing.
    case mismatch

    var message: String {
        switch self {
        case .unsupported: "Following filings isn’t available for this listing on this private desk."
        case .limitReached: "You’re following the most companies this desk allows (\(SECListingWatchReceipt.listingLimit)). Unfollow one to add another."
        case .unavailable: "The private desk couldn’t update following right now. Try again."
        case .mismatch: "The private desk didn’t confirm this change, so nothing was changed here."
        }
    }
}

/// Plain-language text for followed listings. Prior results are always dated, never called current.
enum SECListingWatchText {
    enum Relation: Equatable { case before, sameDay, after }

    /// A date-only filing on the follow day can't be shown to come after the follow.
    static func relation(filedAt: String, followedAt: String) -> Relation? {
        guard filedAt.count == 10, OwnerFilingCheckValidator.timestamp(filedAt, dateAllowed: true) != nil,
              let followed = OwnerFilingCheckValidator.timestamp(followedAt) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let parts = calendar.dateComponents([.year, .month, .day], from: followed)
        let followDay = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        return filedAt < followDay ? .before : filedAt == followDay ? .sameDay : .after
    }

    static func relationText(_ relation: SECListingWatchText.Relation) -> String {
        switch relation {
        case .before: "Filed before you followed"
        case .sameDay: "Filed the day you followed"
        case .after: "Filed after you followed"
        }
    }

    static func label(_ filing: SECListingDetailReceipt.Filing) -> String {
        let amended = filing.form.hasSuffix("/A")
        let base: String
        switch (filing.form.replacingOccurrences(of: "/A", with: ""), filing.noticeKind) {
        case ("8-K", .earningsRelease?): base = "Earnings release"
        case ("8-K", .financialStatementNotice?): base = "Financial statement notice"
        case ("8-K", .acquisitionOrDisposition?): base = "Acquisition or disposition"
        case ("8-K", .materialAgreement?): base = "Material agreement"
        case ("8-K", .directorOrOfficerNotice?): base = "Director or officer change"
        case ("8-K", _): base = "Current report"
        case ("10-K", _), ("20-F", _), ("40-F", _): base = "Annual report"
        case ("10-Q", _): base = "Quarterly report"
        case ("6-K", _): base = "Foreign issuer report"
        default: base = "SEC filing"
        }
        return amended ? "Amended \(base.prefix(1).lowercased() + base.dropFirst())" : base
    }

    /// One honest line for each state, with the time of any prior result.
    static func status(_ entry: SECListingWatchReceipt.Entry, clock: (String) -> String) -> String {
        let prior = entry.filingsRetrievedAt.map { " Showing the check from \(clock($0))." } ?? ""
        switch entry.status {
        case .starting: return "Following. The server’s first filing check hasn’t finished yet."
        case .watching: return "Checked \(entry.filingsRetrievedAt.map(clock) ?? "")."
        case .unavailable: return "The latest filing check couldn’t be verified.\(prior.isEmpty ? " No earlier result is available." : prior)"
        case .unconfirmed: return "This listing couldn’t be confirmed at the latest check.\(prior.isEmpty ? " No earlier result is available." : prior)"
        }
    }
}

// MARK: - Issuer calendar and headlines

/// Upcoming reporting dates per issuer (`issuer-calendar-v1`, `owner/v1/reporting-calendar`) with each
/// source's checked/stale/unavailable status.
struct IssuerCalendarReceipt: Decodable {
    struct Source: Decodable {
        enum Status: String, Decodable { case checked, stale, unavailable }
        let symbol: String
        let sourceUrl: String
        let status: Status
        let checkedAt: String?
    }

    struct Event: Decodable {
        enum Kind: String, Decodable {
            case monthlySales = "monthly_sales", earningsCall = "earnings_call", investorEvent = "investor_event"
        }
        let id: String
        let symbol: String
        let kind: Kind
        let startsAt: String
        let periodEnd: String?
        let fiscalPeriod: String?
        let sourceUrl: URL
        let name: String?
    }

    static let sourcesBySymbol = [
        "TSM": "https://investor.tsmc.com/english/financial-calendar",
        "AVGO": "https://investors.broadcom.com/company-information/events-presentations",
        "AMD": "https://ir.amd.com/news-events/ir-calendar",
        "NVDA": "https://investor.nvidia.com/events-and-presentations/events-and-presentations/default.aspx",
        "MDB": "https://investors.mongodb.com/news-events/events",
        "ADI": "https://investor.analog.com/events",
        "ADSK": "https://investors.autodesk.com/news-events/events",
        "MSFT": "https://www.microsoft.com/en-us/investor/annual-meeting",
    ]
    static let issuersBySymbol = ["TSM": "0001046179", "AVGO": "0001730168", "AMD": "0000002488",
                                  "NVDA": "0001045810", "MSFT": "0000789019"]
    static let mongoDB = SECListing(symbol: "MDB", name: "MongoDB, Inc.", cik: "0001441816", exchange: "Nasdaq")
    static let analog = SECListing(symbol: "ADI", name: "ANALOG DEVICES INC", cik: "0000006281", exchange: "Nasdaq")
    static let autodesk = SECListing(symbol: "ADSK", name: "Autodesk, Inc.", cik: "0000769397", exchange: "Nasdaq")
    static let microsoft = SECListing(symbol: "MSFT", name: "Microsoft", cik: "0000789019", exchange: "Nasdaq")
    static let listedIssuers = [analog, autodesk, mongoDB]

    static func supports(_ listing: SECListing) -> Bool {
        listing.valid && listedIssuers.contains { $0.id == listing.id }
    }
    let schemaVersion: String
    let sources: [Source]
    let events: [Event]

    func validate(requested: Set<String>, now: Date) throws {
        let margin: TimeInterval = 300
        guard schemaVersion == "issuer-calendar-v1", !requested.isEmpty,
              requested == Set(sources.map(\.symbol)), sources.count == requested.count,
              events.count <= 20 * sources.count, Set(events.map(\.id)).count == events.count,
              events.allSatisfy({ requested.contains($0.symbol) }) else { throw OwnerResearchError.invalidResponse }
        for source in sources {
            guard source.sourceUrl == Self.sourcesBySymbol[source.symbol] else { throw OwnerResearchError.invalidResponse }
            let events = events.filter { $0.symbol == source.symbol }
            let checked = source.checkedAt.flatMap { OwnerFilingCheckValidator.timestamp($0) }
            if source.checkedAt != nil, checked.map({ $0 <= now.addingTimeInterval(margin) }) != true {
                throw OwnerResearchError.invalidResponse
            }
            if source.status == .unavailable {
                guard events.isEmpty else { throw OwnerResearchError.invalidResponse }
                continue
            }
            guard let checked, now.timeIntervalSince(checked) <= 24 * 3600 + margin, events.count <= 20 else {
                throw OwnerResearchError.invalidResponse
            }
            for event in events {
                guard let start = OwnerFilingCheckValidator.timestamp(event.startsAt), start >= checked,
                      start >= now.addingTimeInterval(-margin), start <= now.addingTimeInterval(400 * 86_400 + margin),
                      Self.valid(event) else { throw OwnerResearchError.invalidResponse }
            }
        }
    }

    private static let analogEventURL = #"\Ahttps://investor\.analog\.com/events/event-details/[a-z0-9-]{1,180}\z"#

    private static let autodeskEventURL = #"\Ahttps://investors\.autodesk\.com/events/event-details/[a-z0-9-]{1,180}\z"#

    private static func valid(_ event: Event) -> Bool {
        let url = event.sourceUrl.absoluteString
        switch (event.symbol, event.kind) {
        case ("MSFT", .investorEvent):
            guard let date = OwnerFilingCheckValidator.timestamp(event.startsAt) else { return false }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            let year = calendar.component(.year, from: date)
            return event.id == "msft-annual-meeting-\(year)" && url == sourcesBySymbol["MSFT"]
                && event.name == "Annual shareholders meeting" && event.periodEnd == nil && event.fiscalPeriod == nil
        case ("NVDA", .investorEvent), ("ADI", .investorEvent), ("ADSK", .investorEvent):
            guard let name = event.name, (1...120).contains(name.count),
                  name == name.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                  name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                  event.periodEnd == nil, event.fiscalPeriod == nil else { return false }
            if event.symbol == "ADI" {
                return event.id.range(of: #"\Aadi-event-[1-9][0-9]{0,8}\z"#, options: .regularExpression) != nil
                    && url.range(of: Self.analogEventURL, options: .regularExpression) != nil
            }
            if event.symbol == "ADSK" {
                return event.id.range(of: #"\Aadsk-event-[1-9][0-9]{0,8}\z"#, options: .regularExpression) != nil
                    && url.range(of: Self.autodeskEventURL, options: .regularExpression) != nil
            }
            return event.id.range(of: #"\Anvda-event-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z"#, options: .regularExpression) != nil
                && url.range(of: #"\Ahttps://investor\.nvidia\.com/events-and-presentations/events-and-presentations/event-details/[0-9]{4}/[A-Za-z0-9-]{1,135}/default\.aspx\z"#, options: .regularExpression) != nil
        case ("TSM", .monthlySales):
            guard let period = event.periodEnd, period.count == 10,
                  OwnerFilingCheckValidator.timestamp(period, dateAllowed: true) != nil else { return false }
            return url == sourcesBySymbol["TSM"] && event.fiscalPeriod == nil && event.id == "tsm-sales-\(period)"
        case ("AVGO", .earningsCall), ("AMD", .earningsCall), ("MDB", .earningsCall), ("ADI", .earningsCall), ("ADSK", .earningsCall):
            let fields = event.id.split(separator: "-")
            guard fields.count == 4, fields[0] == event.symbol.lowercased(), fields[3] == "call",
                  fields[1].range(of: #"\Afy[0-9]{4}\z"#, options: .regularExpression) != nil,
                  fields[2].range(of: #"\Aq[1-4]\z"#, options: .regularExpression) != nil,
                  event.fiscalPeriod == "Fiscal \(fields[1].dropFirst(2)) · Q\(fields[2].dropFirst())",
                  event.periodEnd == nil else { return false }
            if event.symbol == "ADI" { return url.range(of: Self.analogEventURL, options: .regularExpression) != nil }
            if event.symbol == "ADSK" { return url.range(of: Self.autodeskEventURL, options: .regularExpression) != nil }
            let path = switch event.symbol {
            case "AVGO": #"\Ahttps://investors\.broadcom\.com/events/event-details/"#
            case "AMD": #"\Ahttps://ir\.amd\.com/news-events/ir-calendar/detail/"#
            default: #"\Ahttps://investors\.mongodb\.com/events/event-details/"#
            }
            return url.range(of: path + #"[a-z0-9-]{1,180}\z"#, options: .regularExpression) != nil
        default: return false
        }
    }
}

/// Issuer newsroom headlines (`issuer-news-v1`, `owner/v1/issuer-news`) for supported publishers only.
struct IssuerHeadlineReceipt: Decodable {
    struct Source: Decodable {
        enum Status: String, Decodable { case available, stale, unavailable }
        let symbol: String
        let publisher: String
        let feedUrl: String
        let status: Status
        let retrievedAt: String?
    }

    struct Headline: Decodable {
        enum TimestampKind: String, Decodable { case published, updated }
        let symbol: String
        let publisher: String
        let title: String
        let url: URL
        let timestamp: String
        let timestampKind: TimestampKind
    }

    private static let publishers = [
        "AAPL": (name: "Apple Newsroom Australia", feed: "https://www.apple.com/au/newsroom/rss-feed.rss",
                 article: #"\Ahttps://www\.apple\.com/au/newsroom/[0-9]{4}/(?:0[1-9]|1[0-2])/[a-z0-9-]{1,300}/\z"#),
        "NVDA": (name: "NVIDIA Newsroom", feed: "https://nvidianews.nvidia.com/cats/press_release.xml",
                 article: #"\Ahttps://nvidianews\.nvidia\.com/news/[a-zA-Z0-9-]{1,300}/?\z"#),
        "AMD": (name: "AMD Investor Relations", feed: "https://ir.amd.com/news-events/press-releases/rss",
                article: #"\Ahttps://ir\.amd\.com/news-events/press-releases/detail/[1-9][0-9]{0,8}/[a-z0-9-]{1,300}/?\z"#),
        "AVGO": (name: "Broadcom Investor Relations", feed: "https://investors.broadcom.com/rss/news-releases.xml",
                 article: #"\Ahttps://investors\.broadcom\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?\z"#),
        "GOOG": (name: "News from Google", feed: "https://blog.google/rss/",
                 article: #"\Ahttps://blog\.google/(?:company-news|innovation-and-ai|products-and-platforms|products)(?:/[a-z0-9-]{1,160}){2,5}/\z"#),
        "MSFT": (name: "Microsoft Source", feed: "https://news.microsoft.com/source/feed/",
                 article: #"\Ahttps://(?:news\.microsoft\.com/source/(?:features/[a-z0-9-]{1,100}/)?|blogs\.microsoft\.com/(?:blog|on-the-issues)/|blogs\.windows\.com/(?:windowsexperience|windowsdeveloper)/|www\.microsoft\.com/en-us/security/blog/)[0-9]{4}/(?:0[1-9]|1[0-2])/(?:0[1-9]|[12][0-9]|3[01])/[a-z0-9-]{1,300}/\z"#),
        "META": (name: "Meta Newsroom", feed: "https://about.fb.com/news/feed/",
                 article: #"\Ahttps://about\.fb\.com/news/[0-9]{4}/(?:0[1-9]|1[0-2])/[a-z0-9-]{1,300}/\z"#),
        "CRWD": (name: "CrowdStrike Investor Relations", feed: "https://ir.crowdstrike.com/rss/news-releases.xml",
                 article: #"\Ahttps://ir\.crowdstrike\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?\z"#),
        "CRDO": (name: "Credo Investor Relations", feed: "https://investors.credosemi.com/rss/pressrelease.aspx",
                 article: #"\Ahttps://investors\.credosemi\.com/news-events/news/news-details/[0-9]{4}/[A-Za-z0-9-]{1,300}/default\.aspx\z"#),
        "DELL": (name: "Dell Technologies Investor Relations", feed: "https://investors.delltechnologies.com/news-events/press-releases/rss",
                 article: #"\Ahttps://investors\.delltechnologies\.com/news-events/press-releases/detail/[1-9][0-9]{0,8}/[a-z0-9-]{1,300}/?\z"#),
        "IREN": (name: "IREN Investor Relations", feed: "https://iren.gcs-web.com/rss/news-releases.xml",
                 article: #"\Ahttps://iren\.gcs-web\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?\z"#),
        "ZS": (name: "Zscaler Investor Relations", feed: "https://ir.zscaler.com/rss/news-releases.xml",
               article: #"\Ahttps://ir\.zscaler\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?\z"#),
        "ADSK": (name: "Autodesk Investor Relations", feed: "https://investors.autodesk.com/rss/news-releases.xml",
                 article: #"\Ahttps://investors\.autodesk\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?\z"#),
        "WDAY": (name: "Workday Newsroom", feed: "https://newsroom.workday.com/press-releases?pagetemplate=rss",
                 article: #"\Ahttps://newsroom\.workday\.com/[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])-[A-Za-z0-9,-]{1,300}\z"#),
    ]

    static let listedPublishers: [ResearchCompany] = [
        .init(symbol: "ADSK", name: "Autodesk", cik: "0000769397"),
        .init(symbol: "CRDO", name: "Credo Technology Group", cik: "0001807794"),
        .init(symbol: "CRWD", name: "CrowdStrike", cik: "0001535527"),
        .init(symbol: "DELL", name: "Dell Technologies", cik: "0001571996"),
        .init(symbol: "IREN", name: "IREN", cik: "0001878848"),
        .init(symbol: "WDAY", name: "Workday", cik: "0001327811"),
        .init(symbol: "ZS", name: "Zscaler", cik: "0001713683"),
    ]

    static var supportedSymbols: Set<String> { Set(publishers.keys) }
    static let originalSymbols: Set<String> = ["AAPL", "NVDA"]
    static let earlierPublisherSets: [Set<String>] = [
        ["AAPL", "ADSK", "AMD", "AVGO", "CRDO", "CRWD", "DELL", "GOOG", "META", "MSFT", "NVDA", "WDAY", "ZS"],
        ["AAPL", "AMD", "AVGO", "CRDO", "CRWD", "DELL", "GOOG", "META", "MSFT", "NVDA", "ZS"],
        ["AAPL", "AMD", "AVGO", "CRWD", "DELL", "GOOG", "META", "MSFT", "NVDA", "ZS"],
        ["AAPL", "AMD", "AVGO", "GOOG", "META", "MSFT", "NVDA"],
        ["AAPL", "AMD", "AVGO", "GOOG", "NVDA"], ["AAPL", "AMD", "AVGO", "NVDA"],
        ["AAPL", "AMD", "NVDA"], originalSymbols
    ]

    static func publisherDirectory(_ directory: [ResearchCompany]) -> [ResearchCompany] {
        let listedSymbols = Set(listedPublishers.map(\.symbol))
        return directory.filter { !listedSymbols.contains($0.symbol) } + listedPublishers
    }

    static func publisherSymbol(for company: ResearchCompany, in directory: [ResearchCompany]) -> String? {
        let directory = publisherDirectory(directory)
        guard directory.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        let symbol = company.symbol == "GOOGL" ? "GOOG" : company.symbol
        guard publishers[symbol] != nil,
              directory.contains(where: { $0.symbol == symbol && $0.cik == company.cik }) else { return nil }
        return symbol
    }

    let schemaVersion: String
    let sources: [Source]
    let items: [Headline]

    func includingUnavailableSources(_ symbols: Set<String>) -> Self {
        let missing = symbols.subtracting(sources.map(\.symbol)).sorted().compactMap { symbol -> Source? in
            guard let publisher = Self.publishers[symbol] else { return nil }
            return Source(symbol: symbol, publisher: publisher.name, feedUrl: publisher.feed, status: .unavailable, retrievedAt: nil)
        }
        return Self(schemaVersion: schemaVersion, sources: sources + missing, items: items)
    }

    func validate(requested: Set<String>, now: Date) throws {
        let deadline = now.addingTimeInterval(300)
        guard schemaVersion == "issuer-news-v1", !requested.isEmpty, requested.isSubset(of: Self.supportedSymbols),
              Set(sources.map(\.symbol)) == requested, sources.count == requested.count,
              items.count <= 12 * sources.count, Set(items.map(\.url)).count == items.count else {
            throw OwnerResearchError.invalidResponse
        }
        for source in sources {
            guard let known = Self.publishers[source.symbol], source.publisher == known.name, source.feedUrl == known.feed else {
                throw OwnerResearchError.invalidResponse
            }
            let headlines = items.filter { $0.symbol == source.symbol }
            let retrieved = source.retrievedAt.flatMap { OwnerFilingCheckValidator.timestamp($0) }
            if source.retrievedAt != nil, retrieved.map({ $0 <= deadline }) != true {
                throw OwnerResearchError.invalidResponse
            }
            if source.status == .unavailable {
                guard headlines.isEmpty else { throw OwnerResearchError.invalidResponse }
                continue
            }
            guard let retrieved, headlines.count <= 12 else { throw OwnerResearchError.invalidResponse }
            for headline in headlines {
                guard headline.publisher == known.name, !headline.title.isEmpty, headline.title.count <= 500,
                      source.symbol == "AAPL" || headline.timestampKind == .published,
                      headline.url.absoluteString.range(of: known.article, options: .regularExpression) != nil,
                      let date = OwnerFilingCheckValidator.timestamp(headline.timestamp),
                      date <= deadline, date <= retrieved.addingTimeInterval(300) else { throw OwnerResearchError.invalidResponse }
            }
        }
        guard items.allSatisfy({ requested.contains($0.symbol) }) else { throw OwnerResearchError.invalidResponse }
    }
}

// Independent private-owner DTOs. They never convert to reviewed ResearchBrief.
// Decode with ResearchJSON.decoder (wire snake_case) or JSONDecoder (local camelCase),
// then call OwnerResearchValidator before presenting or restoring a snapshot.
// MARK: - Private briefs (closed records)
private struct OwnerFieldKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
private func ownerFields(_ decoder: Decoder, _ fields: Set<String>) throws {
    let values = try decoder.container(keyedBy: OwnerFieldKey.self)
    guard Set(values.allKeys.map(\.stringValue)) == fields else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A complete closed private owner record is required."))
    }
}

struct OwnerDraftCitation: Codable, Hashable {
    let evidenceId: String
    let sourceVersion: String
    let quote: String
    private enum CodingKeys: String, CodingKey { case evidenceId, sourceVersion, quote }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["evidenceId", "sourceVersion", "quote"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        evidenceId = try values.decode(String.self, forKey: .evidenceId)
        sourceVersion = try values.decode(String.self, forKey: .sourceVersion)
        quote = try values.decode(String.self, forKey: .quote)
    }
}

struct OwnerDraftClaim: Codable, Hashable {
    let text: String
    let citations: [OwnerDraftCitation]
    let qualifier: String
    private enum CodingKeys: String, CodingKey { case text, citations, qualifier }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["text", "citations", "qualifier"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        citations = try values.decode([OwnerDraftCitation].self, forKey: .citations)
        qualifier = try values.decode(String.self, forKey: .qualifier)
    }
}

struct OwnerSourcePermissions: Codable, Hashable {
    let basis: String
    let modelUse: Bool
    let excerptDisplay: Bool
    let derivativeDisplay: Bool
    let expiresAt: String?
    private enum CodingKeys: String, CodingKey { case basis, modelUse, excerptDisplay, derivativeDisplay, expiresAt }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["basis", "modelUse", "excerptDisplay", "derivativeDisplay", "expiresAt"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        basis = try values.decode(String.self, forKey: .basis)
        modelUse = try values.decode(Bool.self, forKey: .modelUse)
        excerptDisplay = try values.decode(Bool.self, forKey: .excerptDisplay)
        derivativeDisplay = try values.decode(Bool.self, forKey: .derivativeDisplay)
        expiresAt = try values.decodeIfPresent(String.self, forKey: .expiresAt)
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(basis, forKey: .basis)
        try values.encode(modelUse, forKey: .modelUse)
        try values.encode(excerptDisplay, forKey: .excerptDisplay)
        try values.encode(derivativeDisplay, forKey: .derivativeDisplay)
        try values.encode(expiresAt, forKey: .expiresAt)
    }
}

struct OwnerDraftSource: Codable, Hashable, Identifiable {
    let id: String
    let sourceVersion: String
    let title: String
    let url: String
    let publishedAt: String
    let retrievedAt: String
    let excerpt: String
    let acquisition: String
    let permissions: OwnerSourcePermissions
    private enum CodingKeys: String, CodingKey { case id, sourceVersion, title, url, publishedAt, retrievedAt, excerpt, acquisition, permissions }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["id", "sourceVersion", "title", "url", "publishedAt", "retrievedAt", "excerpt", "acquisition", "permissions"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        sourceVersion = try values.decode(String.self, forKey: .sourceVersion)
        title = try values.decode(String.self, forKey: .title)
        url = try values.decode(String.self, forKey: .url)
        publishedAt = try values.decode(String.self, forKey: .publishedAt)
        retrievedAt = try values.decode(String.self, forKey: .retrievedAt)
        excerpt = try values.decode(String.self, forKey: .excerpt)
        acquisition = try values.decode(String.self, forKey: .acquisition)
        permissions = try values.decode(OwnerSourcePermissions.self, forKey: .permissions)
    }
}

struct OwnerGenerationProvenance: Codable, Hashable {
    let provider: String
    let model: String
    let policyVersion: String
    let packetHash: String
    let startedAt: String
    let completedAt: String
    let inputTokens: Int
    let outputTokens: Int
    let measuredCostUsd: String
    private enum CodingKeys: String, CodingKey { case provider, model, policyVersion, packetHash, startedAt, completedAt, inputTokens, outputTokens, measuredCostUsd }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["provider", "model", "policyVersion", "packetHash", "startedAt", "completedAt", "inputTokens", "outputTokens", "measuredCostUsd"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        provider = try values.decode(String.self, forKey: .provider)
        model = try values.decode(String.self, forKey: .model)
        policyVersion = try values.decode(String.self, forKey: .policyVersion)
        packetHash = try values.decode(String.self, forKey: .packetHash)
        startedAt = try values.decode(String.self, forKey: .startedAt)
        completedAt = try values.decode(String.self, forKey: .completedAt)
        inputTokens = try values.decode(Int.self, forKey: .inputTokens)
        outputTokens = try values.decode(Int.self, forKey: .outputTokens)
        measuredCostUsd = try values.decode(String.self, forKey: .measuredCostUsd)
    }
}

struct OwnerDraftContent: Codable, Hashable {
    let title: String
    let summary: String
    let facts: [OwnerDraftClaim]
    let interpretations: [OwnerDraftClaim]
    let questions: [String]
    private enum CodingKeys: String, CodingKey { case title, summary, facts, interpretations, questions }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["title", "summary", "facts", "interpretations", "questions"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        summary = try values.decode(String.self, forKey: .summary)
        facts = try values.decode([OwnerDraftClaim].self, forKey: .facts)
        interpretations = try values.decode([OwnerDraftClaim].self, forKey: .interpretations)
        questions = try values.decode([String].self, forKey: .questions)
    }
}

/// One private research brief version (`owner-draft-v1`, `owner/v1/draft`). Always `private_owner`
/// access and `review_required` state; validated by `OwnerResearchValidator.validate(_:now:)`.
struct OwnerDraft: Codable, Hashable, Identifiable {
    let schemaVersion: String
    let inspectedAt: String
    let access: String
    let state: String
    let reviewStatus: String
    let publicationStatus: String
    let versionId: String
    let eventId: String
    let packetHash: String
    let company: OwnerResearchCompany
    let draft: OwnerDraftContent
    let sources: [OwnerDraftSource]
    let comparisons: [ResearchComparison]
    let unknowns: [String]
    let provenance: OwnerGenerationProvenance
    let warnings: [String]
    var id: String { versionId }
    private enum CodingKeys: String, CodingKey { case schemaVersion, inspectedAt, access, state, reviewStatus, publicationStatus, versionId, eventId, packetHash, company, draft, sources, comparisons, unknowns, provenance, warnings }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["schemaVersion", "inspectedAt", "access", "state", "reviewStatus", "publicationStatus", "versionId", "eventId", "packetHash", "company", "draft", "sources", "comparisons", "unknowns", "provenance", "warnings"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        inspectedAt = try values.decode(String.self, forKey: .inspectedAt)
        access = try values.decode(String.self, forKey: .access)
        state = try values.decode(String.self, forKey: .state)
        reviewStatus = try values.decode(String.self, forKey: .reviewStatus)
        publicationStatus = try values.decode(String.self, forKey: .publicationStatus)
        versionId = try values.decode(String.self, forKey: .versionId)
        eventId = try values.decode(String.self, forKey: .eventId)
        packetHash = try values.decode(String.self, forKey: .packetHash)
        company = try values.decode(OwnerResearchCompany.self, forKey: .company)
        draft = try values.decode(OwnerDraftContent.self, forKey: .draft)
        sources = try values.decode([OwnerDraftSource].self, forKey: .sources)
        comparisons = try values.decode([ResearchComparison].self, forKey: .comparisons)
        unknowns = try values.decode([String].self, forKey: .unknowns)
        provenance = try values.decode(OwnerGenerationProvenance.self, forKey: .provenance)
        warnings = try values.decode([String].self, forKey: .warnings)
    }
}

/// A list entry for one brief version (`owner-drafts-v1`, `owner/v1/drafts`).
struct OwnerDraftSummary: Codable, Hashable, Identifiable {
    let versionId: String
    let eventId: String
    let title: String
    let generatedAt: String
    let state: String
    var id: String { versionId }
    private enum CodingKeys: String, CodingKey { case versionId, eventId, title, generatedAt, state }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["versionId", "eventId", "title", "generatedAt", "state"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        versionId = try values.decode(String.self, forKey: .versionId)
        eventId = try values.decode(String.self, forKey: .eventId)
        title = try values.decode(String.self, forKey: .title)
        generatedAt = try values.decode(String.self, forKey: .generatedAt)
        state = try values.decode(String.self, forKey: .state)
    }

    func matches(_ draft: OwnerDraft, company: ResearchCompany) -> Bool {
        draft.company.symbol == company.symbol && draft.company.cik == company.cik &&
            draft.versionId == versionId && draft.eventId == eventId && draft.provenance.completedAt == generatedAt
    }
}

struct OwnerDraftListResponse: Codable, Hashable {
    let schemaVersion: String
    let inspectedAt: String
    let symbol: String
    let items: [OwnerDraftSummary]
    let hasMore: Bool
    let warnings: [String]
    private enum CodingKeys: String, CodingKey { case schemaVersion, inspectedAt, symbol, items, hasMore, warnings }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["schemaVersion", "inspectedAt", "symbol", "items", "hasMore", "warnings"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        inspectedAt = try values.decode(String.self, forKey: .inspectedAt)
        symbol = try values.decode(String.self, forKey: .symbol)
        items = try values.decode([OwnerDraftSummary].self, forKey: .items)
        hasMore = try values.decode(Bool.self, forKey: .hasMore)
        warnings = try values.decode([String].self, forKey: .warnings)
    }
}

struct OwnerCompaniesResponse: Codable, Hashable {
    let schemaVersion: String
    let companies: [OwnerResearchCompany]
    private enum CodingKeys: String, CodingKey { case schemaVersion, companies }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["schemaVersion", "companies"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        companies = try values.decode([OwnerResearchCompany].self, forKey: .companies)
    }
}

/// A company in the owner registry (`owner-companies-v1`, `owner/v1/companies`).
struct OwnerResearchCompany: Codable, Hashable, Identifiable {
    let symbol: String
    let name: String
    let cik: String
    var id: String { symbol }
    var researchCompany: ResearchCompany { ResearchCompany(symbol: symbol, name: name, cik: cik) }
    var edgarURL: URL? { researchCompany.edgarURL }
    private enum CodingKeys: String, CodingKey { case symbol, name, cik }
    init(from decoder: Decoder) throws {
        try ownerFields(decoder, ["symbol", "name", "cik"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try values.decode(String.self, forKey: .symbol)
        name = try values.decode(String.self, forKey: .name)
        cik = try values.decode(String.self, forKey: .cik)
    }
}

// Reusable native boundary for both network responses and independently saved
// owner snapshots. This does not prove semantic entailment or hash the omitted
// complete generation packet; it verifies the transmitted identity bindings.
// MARK: - Validation

/// Validation for the owner registry, brief lists and briefs: version ids are `research:` plus a
/// 64-hex digest, text fields are bounded, and strings compare byte-for-byte.
enum OwnerResearchValidator {
    static func versionID(_ value: String) -> Bool { matches(value, #"\Aresearch:[0-9a-f]{64}\z"#) }
    private static func matches(_ value: String, _ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
    private static func nonempty(_ value: String) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private static func text(_ value: String, _ maximum: Int = 300) -> Bool { nonempty(value) && value.unicodeScalars.count <= maximum }
    private static func exact(_ left: String, _ right: String) -> Bool { left.utf8.elementsEqual(right.utf8) }
    private static func warnings(_ values: [String]) -> Bool { (1...20).contains(values.count) && values.allSatisfy { text($0, 2_000) } }
    private static func validCompany(_ company: OwnerResearchCompany) -> Bool {
        ResearchCompanyValidator.validSymbol(company.symbol) && text(company.name) && matches(company.cik, #"\A[0-9]{10}\z"#) && UInt64(company.cik).map { $0 > 0 } == true
    }
    static func validate(_ response: OwnerCompaniesResponse) throws {
        guard response.schemaVersion == "owner-companies-v1", (1...100).contains(response.companies.count),
              response.companies.allSatisfy(validCompany), Set(response.companies.map(\.symbol)).count == response.companies.count else {
            throw OwnerResearchError.invalidResponse
        }
    }
    static func validate(_ response: OwnerDraftListResponse, expectedSymbol: String? = nil, now: Date = Date()) throws {
        guard response.schemaVersion == "owner-drafts-v1", ResearchCompanyValidator.validSymbol(response.symbol),
              expectedSymbol.map({ $0 == response.symbol }) ?? true, let inspected = timestamp(response.inspectedAt), inspected <= now,
              response.items.count <= 3, (!response.hasMore || response.items.count == 3), warnings(response.warnings),
              Set(response.items.map(\.versionId)).count == response.items.count,
              response.items.allSatisfy({ versionID($0.versionId) && text($0.eventId) && text($0.title, 160) && $0.state == "review_required" && timestamp($0.generatedAt).map { $0 <= inspected } == true }) else {
            throw OwnerResearchError.invalidResponse
        }
    }
    static func validate(_ value: OwnerDraft, expectedSymbol: String? = nil, expectedVersionID: String? = nil, now: Date = Date()) throws {
        guard value.schemaVersion == "owner-draft-v1", value.access == "private_owner", value.state == "review_required",
              value.reviewStatus == "not_verified", value.publicationStatus == "unpublished", versionID(value.versionId),
              expectedVersionID.map({ exact($0, value.versionId) }) ?? true,
              expectedSymbol.map({ $0 == value.company.symbol }) ?? true, validCompany(value.company), text(value.eventId),
              matches(value.packetHash, #"\A[0-9a-f]{64}\z"#), exact(value.packetHash, value.provenance.packetHash),
              let inspected = timestamp(value.inspectedAt), inspected <= now,
              let started = timestamp(value.provenance.startedAt), let completed = timestamp(value.provenance.completedAt), started <= completed, completed <= inspected,
              text(value.provenance.provider), text(value.provenance.model), ["research-core-v1", "research-core-v2", "research-core-v3", "research-core-v4"].contains(value.provenance.policyVersion),
              (0...1_000_000).contains(value.provenance.inputTokens), (0...1_000_000).contains(value.provenance.outputTokens),
              value.provenance.measuredCostUsd.count <= 80, matches(value.provenance.measuredCostUsd, #"\A-?[0-9]+(?:\.[0-9]+)?(?:[Ee][+\-]?[0-9]+)?\z"#),
              Decimal(string: value.provenance.measuredCostUsd, locale: Locale(identifier: "en_US_POSIX")).map({ !$0.isNaN && $0 >= 0 }) == true,
              (1...20).contains(value.sources.count), Set(value.sources.map { Data($0.id.utf8) }).count == value.sources.count,
              value.unknowns.count <= 20, value.unknowns.allSatisfy({ text($0, 500) }), warnings(value.warnings) else { throw OwnerResearchError.invalidResponse }
        for source in value.sources {
            guard text(source.id), text(source.sourceVersion), text(source.title), text(source.excerpt, 12_000), source.acquisition == "source_excerpt",
                  sourceIssuer(source.url) == UInt64(value.company.cik), text(source.permissions.basis, 500),
                  let retrieved = timestamp(source.retrievedAt), retrieved <= started,
                  (calendarDate(source.publishedAt).map { $0 <= utcCalendar.startOfDay(for: retrieved) } ?? timestamp(source.publishedAt).map { $0 <= retrieved }) == true,
                  source.permissions.expiresAt.map({ timestamp($0).map { inspected < $0 && now < $0 } ?? false }) ?? true else {
                throw OwnerResearchError.invalidResponse
            }
        }
        let sources = Dictionary(uniqueKeysWithValues: value.sources.map { (Data($0.id.utf8), $0) })
        func validClaim(_ claim: OwnerDraftClaim, fact: Bool) -> Bool {
            guard text(claim.text, 2_000), (1...8).contains(claim.citations.count),
                  fact ? claim.qualifier.isEmpty : (claim.qualifier == "Possible interpretation, not a forecast." && matches(claim.text, #"(?i)\b(may|could|might|possible)\b"#)) else { return false }
            for citation in claim.citations {
                guard text(citation.evidenceId), text(citation.sourceVersion), text(citation.quote, 12_000),
                      let source = sources[Data(citation.evidenceId.utf8)], exact(citation.sourceVersion, source.sourceVersion),
                      source.excerpt.range(of: citation.quote, options: .literal) != nil else { return false }
            }
            return !fact || claim.citations.contains { exact(claim.text, $0.quote) }
        }
        guard text(value.draft.title, 160), text(value.draft.summary, 2_000), (1...12).contains(value.draft.facts.count),
              value.draft.interpretations.count <= 8, value.draft.questions.count <= 8,
              value.draft.facts.allSatisfy({ validClaim($0, fact: true) }), value.draft.interpretations.allSatisfy({ validClaim($0, fact: false) }),
              value.draft.facts.contains(where: { exact($0.text, value.draft.summary) }),
              value.draft.questions.allSatisfy({ text($0, 500) && $0.hasSuffix("?") }),
              validComparisons(value.comparisons, sources: value.sources, companyID: value.company.cik) else { throw OwnerResearchError.invalidResponse }
    }
    private static func sourceIssuer(_ value: String) -> UInt64? {
        let pattern = #"\Ahttps://www\.sec\.gov/Archives/edgar/data/([1-9][0-9]{0,9})/[0-9]{18}/[A-Za-z0-9][A-Za-z0-9_.-]{0,199}\z"#
        guard !value.contains(".."), let expression = try? NSRegularExpression(pattern: pattern),
              let found = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let range = Range(found.range(at: 1), in: value) else { return nil }
        return UInt64(value[range])
    }
    private static func validComparisons(_ comparisons: [ResearchComparison], sources sourceValues: [OwnerDraftSource], companyID issuer: String) -> Bool {
        guard comparisons.count <= 3, Set(comparisons.map { Data($0.id.utf8) }).count == comparisons.count else { return false }
        if comparisons.isEmpty { return true }
        guard let issuerNumber = UInt64(issuer), issuerNumber > 0 else { return false }
        let sources = Dictionary(uniqueKeysWithValues: sourceValues.map { (Data($0.id.utf8), $0) })
        var figures: [Data: Data] = [:]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }
        func bounded(_ value: String) -> Bool { nonempty(value) && value.unicodeScalars.count <= 300 }
        func number(_ value: String, result: Bool = false) -> Decimal? {
            let pattern = result ? #"\A-?(?:0|[1-9][0-9]{0,13})\.[0-9]{2}\z"# : #"\A-?(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,4})?\z"#
            guard matches(value, pattern), let parsed = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
                  !(value.hasPrefix("-") && parsed == 0) else { return nil }
            return parsed
        }
        func sourceIssuer(_ value: String) -> UInt64? {
            let pattern = #"\Ahttps://www\.sec\.gov/Archives/edgar/data/([1-9][0-9]{0,9})/[0-9]{18}/[A-Za-z0-9][A-Za-z0-9_.-]{0,199}\z"#
            guard !value.contains(".."), let expression = try? NSRegularExpression(pattern: pattern),
                  let found = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let range = Range(found.range(at: 1), in: value) else { return nil }
            return UInt64(value[range])
        }
        func quotedValue(_ value: String, occursIn citations: [ResearchComparisonCitation]) -> Bool {
            guard let expected = number(value), let expression = try? NSRegularExpression(pattern: #"(?<!\w)(?:[$€£])?[-+]?\d[\d,]*(?:\.\d+)?(?:%|\b)"#) else { return false }
            return citations.contains { citation in
                expression.matches(in: citation.quote, range: NSRange(citation.quote.startIndex..., in: citation.quote)).contains { match in
                    guard let range = Range(match.range, in: citation.quote) else { return false }
                    var token = String(citation.quote[range]).replacingOccurrences(of: ",", with: "")
                    if token.first.map({ "$€£".contains($0) }) == true { token.removeFirst() }
                    if token.hasSuffix("%") { token.removeLast() }
                    // Python Decimal accepts Unicode decimal digits from the
                    // exact source token. Foundation Decimal expects ASCII;
                    // normalize the parsed token only, never the cited quote.
                    token = token.map { character in character.wholeNumberValue.map(String.init) ?? String(character) }.joined()
                    return Decimal(string: token, locale: Locale(identifier: "en_US_POSIX")) == expected
                }
            }
        }
        func validFigure(_ figure: ResearchComparisonFigure) -> Bool {
            guard [figure.id, figure.metric, figure.definition, figure.fiscalPeriod, figure.scope].allSatisfy(bounded),
                  figure.entity == issuer, UInt64(figure.entity).map({ $0 > 0 }) == true,
                  number(figure.value) != nil, ["1", "1000", "1000000", "1000000000"].contains(figure.scale),
                  ["currency", "count"].contains(figure.unit),
                  figure.unit == "currency" ? (figure.currency.map { matches($0, #"\A[A-Z]{3}\z"#) } ?? false) : figure.currency == nil,
                  ["GAAP", "non-GAAP", "IFRS", "not_applicable"].contains(figure.accountingBasis), figure.factKind == "actual",
                  let start = calendarDate(figure.periodStart), let end = calendarDate(figure.periodEnd), end >= start,
                  let duration = utcCalendar.dateComponents([.day], from: start, to: end).day,
                  (figure.periodType == "quarter" && (70...105).contains(duration)) || (figure.periodType == "year" && (350...380).contains(duration)),
                  (1...4).contains(figure.citations.count), Set(figure.citations).count == figure.citations.count else { return false }
            for citation in figure.citations {
                guard bounded(citation.evidenceId), nonempty(citation.quote), citation.quote.unicodeScalars.count <= 12_000,
                      let source = sources[Data(citation.evidenceId.utf8)], source.excerpt.range(of: citation.quote, options: .literal) != nil,
                      sourceIssuer(source.url) == UInt64(issuer),
                      let sourceDay = calendarDate(source.publishedAt) ?? timestamp(source.publishedAt).map({ utcCalendar.startOfDay(for: $0) }), end <= sourceDay else { return false }
            }
            guard quotedValue(figure.value, occursIn: figure.citations) else { return false }
            guard let content = try? encoder.encode(figure) else { return false }
            let identity = Data(figure.id.utf8)
            if let previous = figures[identity], previous != content { return false }
            figures[identity] = content
            return true
        }
        for comparison in comparisons {
            let previous = comparison.previous, current = comparison.current
            guard bounded(comparison.id), comparison.kind == "relative_percent", comparison.comparisonBasis == "year_over_year",
                  comparison.resultUnit == "percent_change", comparison.formula == "(current - previous) / previous * 100", comparison.rounding == "half_even_2dp",
                  let supplied = number(comparison.result, result: true), !previous.id.utf8.elementsEqual(current.id.utf8),
                  validFigure(previous), validFigure(current),
                  let before = number(previous.value), before > 0, let after = number(current.value),
                  let pstart = calendarDate(previous.periodStart), let pend = calendarDate(previous.periodEnd),
                  let cstart = calendarDate(current.periodStart), let cend = calendarDate(current.periodEnd), cstart > pend,
                  let pdays = utcCalendar.dateComponents([.day], from: pstart, to: pend).day,
                  let cdays = utcCalendar.dateComponents([.day], from: cstart, to: cend).day,
                  abs(pdays - cdays) <= 7,
                  let yearDays = utcCalendar.dateComponents([.day], from: pend, to: cend).day, (350...380).contains(yearDays) else { return false }
            let pIdentity = [previous.entity, previous.metric, previous.definition, previous.unit, previous.currency ?? "", previous.scale, previous.periodType, previous.fiscalPeriod, previous.accountingBasis, previous.scope, previous.factKind]
            let cIdentity = [current.entity, current.metric, current.definition, current.unit, current.currency ?? "", current.scale, current.periodType, current.fiscalPeriod, current.accountingBasis, current.scope, current.factKind]
            guard zip(pIdentity, cIdentity).allSatisfy({ $0.utf8.elementsEqual($1.utf8) }) else { return false }
            // Bounded input precision leaves ample Decimal headroom. Never use
            // Double for figures, division, display results or saved values.
            var numerator = (after - before) * 100
            var denominator = before
            var quotient = Decimal()
            let calculation = NSDecimalDivide(&quotient, &numerator, &denominator, .plain)
            guard calculation == .noError || calculation == .lossOfPrecision else { return false }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &quotient, 2, .bankers)
            guard rounded == supplied else { return false }
        }
        return true
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static func calendarDate(_ value: String) -> Date? {
        guard value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil else { return nil }
        let pieces = value.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3, pieces[0] >= 1,
              let date = utcCalendar.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2])) else { return nil }
        let checked = utcCalendar.dateComponents([.year, .month, .day], from: date)
        guard checked.year == pieces[0], checked.month == pieces[1], checked.day == pieces[2] else { return nil }
        return date
    }

    private static func timestamp(_ value: String) -> Date? {
        guard value.utf8.count <= 40,
              value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+\-][0-9]{2}:[0-9]{2})\z"#, options: .regularExpression) != nil,
              let day = calendarDate(String(value.prefix(10))) else { return nil }
        let time = value.dropFirst(11).prefix(8).split(separator: ":").compactMap { Int($0) }
        guard time.count == 3, time[0] < 24, time[1] < 60, time[2] < 60 else { return nil }
        let suffix = value.dropFirst(19)
        let fraction = suffix.prefix(while: { $0 != "Z" && $0 != "+" && $0 != "-" })
        let seconds = fraction.isEmpty ? 0 : (Double("0" + String(fraction.prefix(17))) ?? 0)
        var offset = 0
        if !value.hasSuffix("Z") {
            let zone = value.suffix(6)
            let hours = Int(zone.dropFirst().prefix(2))!, minutes = Int(zone.suffix(2))!
            guard hours < 24, minutes < 60 else { return nil }
            offset = (hours * 3600 + minutes * 60) * (zone.first == "+" ? 1 : -1)
        }
        return day.addingTimeInterval(Double(time[0] * 3600 + time[1] * 60 + time[2] - offset) + seconds)
    }

}
