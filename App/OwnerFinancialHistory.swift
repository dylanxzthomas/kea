//
//  OwnerFinancialHistory.swift
//  Kea
//
//  Reported financial history models for company pages. `OwnerFinancialHistory` (`financial-history-v1`)
//  holds SEC XBRL company-facts series (revenue, operating and net income, cash flow, plus supplemental
//  metrics), balance sheets, cash-flow statements and revenue mix; it comes from the owner route
//  `owner/v1/financials` or from bundled JSON in IncludedFinancials (IncludedFinancialHistory.swift).
//  Also defines chart selection (`FinancialHistorySelection`, `FinancialHistoryDepth`), derived series
//  (margins, growth) and issuer-specific receipts (TSM, ANT, Treasury yields, dividends).
//  Design: docs/design/company-research.md
//

import Foundation

/// Reported sales and cost of sales from the same Apple 10-K or earnings exhibit.
struct AppleProfitability: Decodable {
    struct Segment {
        let sales: Decimal
        let cost: Decimal
        var profit: Decimal { sales - cost }
        var margin: Decimal { profit / sales }
    }

    struct Period: Identifiable {
        let filingPeriod: OwnerFinancialHistory.RevenueMix.Period
        let products: Segment
        let services: Segment
        let grossProfit: Decimal
        var shareOfProfit: Decimal { services.profit / grossProfit }
        var id: Int { filingPeriod.fiscalYear }
    }

    struct FiledPeriod: Decodable {
        let periodEnd: String
        let productsSales: String
        let productsCost: String
        let servicesSales: String
        let servicesCost: String
        let sales: String
        let cost: String
        let grossProfit: String

        private func amount(_ raw: String) -> Decimal? {
            guard raw == "0" || raw.range(of: #"\A[1-9][0-9]{0,9}000000\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }

        func period(matching filed: OwnerFinancialHistory.RevenueMix.Period) -> Period? {
            guard periodEnd == filed.periodEnd, let productsSales = amount(productsSales), let productsCost = amount(productsCost),
                  let servicesSales = amount(servicesSales), let servicesCost = amount(servicesCost),
                  let sales = amount(sales), let cost = amount(cost), let profit = amount(grossProfit),
                  productsSales > 0, servicesSales > 0, profit > 0, productsCost <= productsSales, servicesCost <= servicesSales,
                  productsSales + servicesSales == sales, productsCost + servicesCost == cost, sales - cost == profit,
                  sales == filed.revenue, servicesSales == filed.value(.services) else { return nil }
            return .init(filingPeriod: filed, products: .init(sales: productsSales, cost: productsCost),
                         services: .init(sales: servicesSales, cost: servicesCost), grossProfit: profit)
        }
    }

    let sourceSha256: String
    let periods: [FiledPeriod]

    func verified(productMix: OwnerFinancialHistory.RevenueMix,
                  sourceReport: OwnerFinancialHistory.RevenueMix) -> [Period]? {
        guard productMix.kind == .products, sourceReport.kind == .appleGeography,
              productMix.accession == sourceReport.accession, sourceReport.sourceSha256 == sourceSha256,
              !periods.isEmpty, periods.count == productMix.periods.count else { return nil }
        let parsed = zip(periods, productMix.periods).compactMap { $0.period(matching: $1) }
        return parsed.count == periods.count ? parsed : nil
    }
}

// MARK: - Chart selection

/// How many periods a chart shows: Recent (5 years / 8 quarters) or Long term (10 years / 40 quarters).
enum FinancialHistoryDepth: String, CaseIterable, Identifiable {
    case recent, extended
    var id: Self { self }
    var title: String { self == .recent ? "Recent" : "Long term" }

    func limit(quarterly: Bool) -> Int {
        switch (self, quarterly) {
        case (.recent, false): 5
        case (.recent, true): 8
        case (.extended, false): 10
        case (.extended, true): 40
        }
    }
}

/// What the financials view shows: annual or quarterly, which metric, and optionally a full statement.
/// Codable because it is carried in `Route.companyFinancials` and restored with navigation.
struct FinancialHistorySelection: Codable, Hashable {
    enum Period: String, Codable, CaseIterable, Identifiable {
        case annual = "Annual", quarterly = "Quarterly"
        var id: Self { self }
        var label: String { self == .annual ? "Fiscal year" : "Fiscal quarter" }
    }

    enum Statement: String, Codable, CaseIterable, Identifiable {
        case income = "Income statement", balance = "Balance sheet", cashFlow = "Cash flow"
        var id: Self { self }

        /// Parses searches like "nvidia cash flow" into a company query and a statement. A bare trailing
        /// "income" counts only when `allowBareIncome` is true.
        static func parseSearch(_ value: String, allowBareIncome: Bool = true) -> (company: String, statement: Self)? {
            let query = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let lower = query.lowercased()
            let phrases: [(String, Self)] = [
                ("cash flow statement", .cashFlow), ("income statement", .income), ("balance sheet", .balance),
                ("cash flows", .cashFlow), ("cash flow", .cashFlow), ("income", .income),
            ]
            guard let (phrase, statement) = phrases.first(where: { lower.hasSuffix(" " + $0.0) }),
                  allowBareIncome || phrase != "income" else { return nil }
            return (String(query.dropLast(phrase.count + 1)), statement)
        }

        static func search(_ value: String, companies: [ResearchCompany]) -> (companies: [ResearchCompany], statement: Self)? {
            guard let parsed = parseSearch(value) else { return nil }
            let name = parsed.company.lowercased(), statement = parsed.statement
            let directory = companies.filter { !$0.cik.isEmpty }
            if let ticker = directory.first(where: { $0.symbol.lowercased() == name }) { return ([ticker], statement) }
            let names = directory.filter { $0.displayName.lowercased() == name }
            if !names.isEmpty { return (names, statement) }
            let issuers = Set(directory.filter { $0.name.lowercased() == name }.map(\.cik))
            guard !issuers.isEmpty else { return nil }
            return (directory.filter { issuers.contains($0.cik) }, statement)
        }
    }

    var period: Period = .annual
    /// With no explicit metric, prefer reported revenue and then the first available series.
    var metric: OwnerFinancialHistory.Metric.ID? = nil
    var statement: Statement? = nil
}

// MARK: - Derived series

/// Gross, operating or net margin per period. A period is kept only when exactly one income point comes
/// from the same filing and interval as the revenue point (same accession, form, dates, URL and hash).
struct ReportedMarginSeries: Identifiable {
    enum Kind: String, CaseIterable, Identifiable {
        case gross = "Gross margin", operating = "Operating margin", net = "Net margin"

        var id: Self { self }
        var shortLabel: String {
            switch self {
            case .gross: "Gross"
            case .operating: "Operating"
            case .net: "Net"
            }
        }
        var metric: OwnerFinancialHistory.Metric.ID {
            switch self {
            case .gross: .grossProfit
            case .operating: .operatingIncome
            case .net: .netIncome
            }
        }
    }

    struct Point: Identifiable {
        let revenue: OwnerFinancialHistory.Point
        let income: Decimal
        let rate: Decimal
        var id: String { revenue.periodEnd }
    }

    let kind: Kind
    let unit: String
    let basis: String
    let points: [Point]
    var id: Kind { kind }

    init?(kind: Kind, unit: String, basis: String, revenues: [OwnerFinancialHistory.Point], amounts: [OwnerFinancialHistory.Point]) {
        let points = revenues.compactMap { Self.match(revenue: $0, amounts: amounts) }
        guard !points.isEmpty else { return nil }
        self.kind = kind
        self.unit = unit
        self.basis = basis
        self.points = points
    }

    static func match(revenue: OwnerFinancialHistory.Point, amounts: [OwnerFinancialHistory.Point]) -> Point? {
        guard let total = revenue.decimal, total > 0 else { return nil }
        let exact = amounts.filter {
            $0.periodStart == revenue.periodStart && $0.periodEnd == revenue.periodEnd && $0.accession == revenue.accession
                && $0.form == revenue.form && $0.filedAt == revenue.filedAt && $0.filingUrl == revenue.filingUrl
                && $0.sourceSha256 == revenue.sourceSha256
        }
        guard exact.count == 1, let income = exact.first?.decimal else { return nil }
        let rate = income / total
        return rate.isNaN ? nil : Point(revenue: revenue, income: income, rate: rate)
    }
}

/// Compound annual revenue growth over 3 and 5 years. Uses only fiscal years of 350 to 380 days, and a
/// baseline year whose end is within 14 days of exactly N years before the newest year.
struct ReportedRevenueGrowth: Identifiable {
    let years: Int
    let current: OwnerFinancialHistory.Point
    let earlier: OwnerFinancialHistory.Point
    let annualRate: Double
    var id: Int { years }

    static func windows(_ annual: [OwnerFinancialHistory.Point]) -> [Self] {
        let fiscalYears = annual.compactMap { point -> (point: OwnerFinancialHistory.Point, end: Date, amount: Decimal)? in
            guard let start = OwnerFinancialHistory.calendarDay(point.periodStart),
                  let end = OwnerFinancialHistory.calendarDay(point.periodEnd),
                  (350...380).contains(Int(end.timeIntervalSince(start) / 86_400) + 1),
                  let amount = point.decimal, amount > 0, !amount.isNaN else { return nil }
            return (point, end, amount)
        }.sorted { $0.end > $1.end }
        guard let newest = fiscalYears.first, newest.point.periodEnd == annual.map(\.periodEnd).max() else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return [3, 5].compactMap { years in
            guard let target = calendar.date(byAdding: .year, value: -years, to: newest.end) else { return nil }
            let matches = fiscalYears.filter { abs($0.end.timeIntervalSince(target)) <= 14 * 86_400 }
            guard matches.count == 1, let baseline = matches.first else { return nil }
            let ratio = NSDecimalNumber(decimal: newest.amount / baseline.amount).doubleValue
            let rate = pow(ratio, 1.0 / Double(years)) - 1
            guard rate.isFinite else { return nil }
            return Self(years: years, current: newest.point, earlier: baseline.point, annualRate: rate)
        }
    }
}

// MARK: - Financial history receipt

/// The full history for one issuer. Validate with `validate(for:now:depth:)` before display; it binds the
/// receipt to the company's symbol and CIK and to that CIK's SEC company-facts URL.
struct OwnerFinancialHistory: Decodable {
    enum Availability: String, Decodable { case available, unavailable }

    /// One reported value with the filing it came from. `value` is a decimal string parsed with a POSIX locale.
    struct Point: Decodable, Identifiable {
        let value: String
        let periodStart: String
        let periodEnd: String
        let form: String
        let filedAt: String
        let accession: String
        let filingUrl: String
        var sourceSha256: String? = nil
        var sourceRetrievedAt: String? = nil
        var id: String { periodEnd }
        var decimal: Decimal? { Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) }
    }

    /// One metric's annual and quarterly series (newest first), with its unit, accounting basis and XBRL concept.
    struct Metric: Decodable, Identifiable {
        enum ID: String, Codable, CaseIterable {
            case revenue, operatingIncome = "operating_income", netIncome = "net_income", cashFlow = "operating_cash_flow"
            case grossProfit = "gross_profit", capitalExpenditure = "capital_expenditure"
            case dilutedEPS = "diluted_eps", dividendPerShare = "dividend_per_share"

            static let core: [Self] = [.revenue, .operatingIncome, .netIncome, .cashFlow]
            static let supplemental: [Self] = [.grossProfit, .capitalExpenditure, .dilutedEPS, .dividendPerShare]
            var perShare: Bool { self == .dilutedEPS || self == .dividendPerShare }

            var label: String {
                switch self {
                case .revenue: "Revenue"
                case .operatingIncome: "Operating income"
                case .netIncome: "Net income"
                case .cashFlow: "Operating cash flow"
                case .grossProfit: "Gross profit"
                case .capitalExpenditure: "Capital expenditure"
                case .dilutedEPS: "Diluted EPS"
                case .dividendPerShare: "Dividends declared per share"
                }
            }
        }

        let id: ID
        let label: String
        let status: Availability
        let accountingBasis: String?
        let taxonomy: String?
        let concept: String?
        let unit: String?
        let annual: [Point]
        let quarterly: [Point]

        /// Match a reported period one fiscal year earlier, accounting for week-based calendars.
        /// Avoid a growth percentage on negative, zero or otherwise unmatched baselines.
        func yearOverYear(quarterly useQuarterly: Bool) -> (current: Point, prior: Point, percent: Decimal)? {
            let points = useQuarterly ? quarterly : annual
            guard let current = points.first, let change = Self.yearOverYear(for: current, in: points) else { return nil }
            return (current, change.prior, change.percent)
        }

        /// Compare one selected period with its unique year-earlier period of the same duration.
        static func yearOverYear(for current: Point, in points: [Point]) -> (prior: Point, percent: Decimal)? {
            guard let value = current.decimal, value >= 0,
                  let end = OwnerFinancialHistory.calendarDay(current.periodEnd),
                  let start = OwnerFinancialHistory.calendarDay(current.periodStart) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            guard let expected = calendar.date(byAdding: .year, value: -1, to: end) else { return nil }
            let week: TimeInterval = 7 * 86_400
            let matches = points.filter { point in
                guard let otherEnd = OwnerFinancialHistory.calendarDay(point.periodEnd),
                      let otherStart = OwnerFinancialHistory.calendarDay(point.periodStart) else { return false }
                return abs(otherEnd.timeIntervalSince(expected)) <= week
                    && abs(otherEnd.timeIntervalSince(otherStart) - end.timeIntervalSince(start)) <= week
            }
            guard matches.count == 1, let prior = matches.first, let baseline = prior.decimal, baseline > 0 else { return nil }
            let percent = (value - baseline) / baseline * 100
            guard !percent.isNaN else { return nil }
            return (prior, percent)
        }
    }

    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: Availability
    let sourceUrl: String
    let retrievedAt: String?
    let metrics: [Metric]
    var supplementalMetrics: [Metric]? = nil

    var balanceSheets: BalanceSheets? = nil
    var cashFlowStatements: CashFlowStatements? = nil
    var filedCashFlowStatements: [CashFlowStatements.Report]? = nil
    var issuerFreeCashFlow: [IssuerCashFlow]? = nil
    var earningsReleases: [OwnerFilingWatch.Item]? = nil
    var tsmEarningsReleases: TSMEarningsArchive? = nil
    var annualRevenueMix: RevenueMix? = nil
    var quarterlyRevenueMix: RevenueMix? = nil

    /// Reported revenue split by segment, product or geography. `Component` enumerates every split the
    /// backend publishes across supported issuers.
    struct RevenueMix: Decodable {
        enum Component: String, CaseIterable, Identifiable {
            case dataCenter = "data_center", gaming, visualization = "professional_visualization", automotive, oem = "oem_and_other"
            case hyperscale, aiClouds = "ai_clouds_industrial_enterprise", edgeComputing = "edge_computing"
            case iphone, mac, ipad, wearables = "wearables_home_accessories", services
            case americas, europe, greaterChina = "greater_china", japan, restOfAsiaPacific = "rest_of_asia_pacific"
            case googleServices = "google_services", googleCloud = "google_cloud", otherBets = "other_bets", hedging
            case hpc, smartphone, iot, consumerElectronics = "consumer_electronics", otherPlatforms = "other_platforms"
            case onlineStores = "online_stores", physicalStores = "physical_stores", sellerServices = "seller_services"
            case advertisingServices = "advertising_services", subscriptionServices = "subscription_services", aws
            case otherSales = "other_sales"
            case familyOfApps = "family_of_apps", realityLabs = "reality_labs"
            case productivityAndBusinessProcesses = "productivity_and_business_processes", intelligentCloud = "intelligent_cloud"
            case morePersonalComputing = "more_personal_computing"
            case agentsAndInfra = "agents_and_infra", devicesAndConsumer = "devices_and_consumer"
            case azure, microsoft365Cloud = "microsoft_365_cloud", productivityAndServerLicensing = "productivity_and_server_licensing"
            case searchAndAdvertising = "search_and_advertising", xbox, industrySolutions = "industry_solutions"
            case windowsOEMAndDevices = "windows_oem_and_devices", frontierAndSupportServices = "frontier_and_support_services"
            case cloudMemory = "cloud_memory", coreDataCenter = "core_data_center", mobileAndClient = "mobile_and_client"
            case automotiveAndEmbedded = "automotive_and_embedded"
            case industrial, communications, consumer
            case networking, cloudAndAI = "cloud_and_ai", corporateInvestments = "corporate_investments_and_other"
            case government, commercial
            case subscriptions, professionalServices = "professional_services"
            case aiCloudServices = "ai_cloud_services", aiCloudLease = "ai_cloud_lease", bitcoinMining = "bitcoin_mining"
            case systemSales = "system_sales", serviceAndUpgrades = "service_and_upgrades"
            case customerSupportAndOther = "customer_support_and_other"
            case premium, adSupported = "ad_supported"
            case products, communicationsAndOther = "communications_and_other"
            case licenseAndOther = "license_and_other", royalties
            case connectivityAndCloud = "connectivity_and_cloud", advancedTechnology = "advanced_technology"
            case architectureEngineeringConstruction = "architecture_engineering_construction", autocad, manufacturing
            case mediaAndEntertainment = "media_and_entertainment"

            var id: Self { self }
            var isDataCenterDetail: Bool { self == .hyperscale || self == .aiClouds }

            var label: String {
                switch self {
                case .dataCenter: "Data Center"
                case .gaming: "Gaming"
                case .visualization: "Professional Visualization"
                case .automotive: "Automotive"
                case .oem: "OEM and Other"
                case .hyperscale: "Hyperscale"
                case .aiClouds: "AI Clouds, Industrial & Enterprise"
                case .edgeComputing: "Edge Computing"
                case .iphone: "iPhone"
                case .mac: "Mac"
                case .ipad: "iPad"
                case .wearables: "Wearables, Home and Accessories"
                case .services: "Services"
                case .americas: "Americas"
                case .europe: "Europe"
                case .greaterChina: "Greater China"
                case .japan: "Japan"
                case .restOfAsiaPacific: "Rest of Asia Pacific"
                case .googleServices: "Google Services"
                case .googleCloud: "Google Cloud"
                case .otherBets: "Other Bets"
                case .hedging: "Hedging gains or losses"
                case .hpc: "High Performance Computing"
                case .smartphone: "Smartphone"
                case .iot: "Internet of Things"
                case .consumerElectronics: "Digital Consumer Electronics"
                case .otherPlatforms: "Other platforms"
                case .onlineStores: "Online stores"
                case .physicalStores: "Physical stores"
                case .sellerServices: "Third-party seller services"
                case .advertisingServices: "Advertising services"
                case .subscriptionServices: "Subscription services"
                case .aws: "Amazon Web Services (AWS)"
                case .otherSales: "Other"
                case .familyOfApps: "Family of Apps"
                case .realityLabs: "Reality Labs"
                case .productivityAndBusinessProcesses: "Productivity and Business Processes"
                case .intelligentCloud: "Intelligent Cloud"
                case .morePersonalComputing: "More Personal Computing"
                case .agentsAndInfra: "Agents and Infra"
                case .devicesAndConsumer: "Devices and Consumer"
                case .azure: "Azure"
                case .microsoft365Cloud: "Microsoft 365 cloud"
                case .productivityAndServerLicensing: "Productivity and server licensing"
                case .searchAndAdvertising: "Search and advertising"
                case .xbox: "Xbox"
                case .industrySolutions: "Industry solutions"
                case .windowsOEMAndDevices: "Windows OEM and devices"
                case .frontierAndSupportServices: "Frontier and support services"
                case .cloudMemory: "Cloud Memory"
                case .coreDataCenter: "Core Data Center"
                case .mobileAndClient: "Mobile and Client"
                case .automotiveAndEmbedded: "Automotive and Embedded"
                case .industrial: "Industrial"
                case .communications: "Communications"
                case .consumer: "Consumer"
                case .networking: "Networking"
                case .cloudAndAI: "Cloud & AI"
                case .corporateInvestments: "Corporate Investments and Other"
                case .government: "Government"
                case .commercial: "Commercial"
                case .subscriptions: "Subscriptions"
                case .professionalServices: "Professional services"
                case .aiCloudServices: "AI Cloud Services"
                case .aiCloudLease: "AI Cloud Lease"
                case .bitcoinMining: "Bitcoin Mining"
                case .systemSales: "System sales"
                case .serviceAndUpgrades: "Service and upgrades"
                case .customerSupportAndOther: "Customer support and other"
                case .premium: "Premium"
                case .adSupported: "Ad-Supported"
                case .products: "Products"
                case .communicationsAndOther: "Communications and other"
                case .licenseAndOther: "License and other revenue"
                case .royalties: "Royalties"
                case .connectivityAndCloud: "Connectivity and Cloud Solutions"
                case .advancedTechnology: "Advanced Technology Solutions"
                case .architectureEngineeringConstruction: "Architecture, engineering, construction and operations"
                case .autocad: "AutoCAD and AutoCAD LT"
                case .manufacturing: "Manufacturing"
                case .mediaAndEntertainment: "Media and entertainment"
                }
            }
        }

        enum Kind: String, Decodable {
            case endMarkets = "end_markets", marketPlatforms = "market_platforms"
            case products = "products_and_services", businesses = "business_segments"
            case appleGeography = "apple_geographic_segments"
            case salesPlatforms = "sales_platforms"
            case amazonCategories = "amazon_sales_categories", metaSegments = "meta_business_segments"
            /// Microsoft's two filed segment structures never share a view: FY2026 annual from its 10-K,
            /// and the FY2027 structure from its Q1 FY2027 10-Q (both quarters, prior year restated).
            case microsoftFY2026 = "microsoft_fy2026_segments", microsoftFY2027 = "microsoft_fy2027_segments"
            case microsoftProducts = "microsoft_product_offerings"
            case micronSegments = "micron_segments", palantirSegments = "palantir_segments"
            case crowdStrikeServices = "crowdstrike_services"
            case workdayServices = "workday_services", autodeskProductFamilies = "autodesk_product_families"
            case irenAnnual = "iren_annual_revenue", irenQuarterly = "iren_quarterly_revenue"
            case analogDevicesMarkets = "analog_devices_end_markets"
            case hpeSegments = "hpe_segments"
            case asmlNetSales = "asml_net_sales", spotifySegments = "spotify_segments"
            case lamResearchRevenue = "lam_research_revenue"
            case aristaRevenue = "arista_products_and_services", marvellEndMarkets = "marvell_end_markets"
            case armRevenueSources = "arm_revenue_sources", celesticaSegments = "celestica_segments"

            var title: String {
                switch self {
                case .endMarkets, .analogDevicesMarkets, .marvellEndMarkets: "Revenue by end market"
                case .marketPlatforms: "Revenue by market platform"
                case .products: "Net sales by category"
                case .appleGeography: "Net sales by region"
                case .businesses: "Revenue by business"
                case .salesPlatforms: "Net revenue by platform"
                case .amazonCategories: "Net sales by category"
                case .metaSegments, .microsoftFY2026, .microsoftFY2027, .micronSegments, .palantirSegments, .hpeSegments,
                     .spotifySegments, .celesticaSegments:
                    "Revenue by segment"
                case .crowdStrikeServices, .workdayServices, .irenAnnual, .irenQuarterly, .asmlNetSales, .lamResearchRevenue, .aristaRevenue, .armRevenueSources:
                    "Revenue by source"
                case .autodeskProductFamilies: "Revenue by product family"
                case .microsoftProducts: "Revenue by product and service"
                }
            }

            /// A compact note on the filed basis, where a reader could otherwise compare across structures.
            var basisNote: String? {
                switch self {
                case .microsoftFY2026:
                    "Microsoft’s three FY2026 segments as filed in its 10-K. From fiscal 2027 Microsoft reports two different segments, so these aren’t comparable with its quarterly view."
                case .microsoftFY2027:
                    "Microsoft’s FY2027 segments as filed in its Q1 FY2027 10-Q, which restates the prior-year quarter on the same basis. They aren’t comparable with the FY2026 annual segments."
                case .microsoftProducts:
                    "Both quarters use the product categories in the same filing. Products and segments are two views of the same consolidated revenue."
                case .appleGeography:
                    "Apple assigns sales mainly by customer location or the stores where purchases were made. Greater China includes Hong Kong and Taiwan."
                case .irenQuarterly:
                    "IREN reports these quarterly figures to the nearest million and shows lease revenue separately."
                case .hpeSegments:
                    "The earnings release reports both years using its current segment structure."
                case .spotifySegments:
                    "Spotify moved some activities from Ad-Supported to Premium in 2026. The same filing reclassifies the prior-year quarter for comparison."
                case .lamResearchRevenue:
                    "Customer support and other includes service, spare parts, upgrades and equipment for older chipmaking processes."
                case .aristaRevenue:
                    "Product sales primarily come from switches, routers and related software. Services primarily come from initial support contracts and renewals."
                case .armRevenueSources:
                    "Licensing includes support and other revenue. Royalties depend on the terms and volume of licensed chips sold."
                case .autodeskProductFamilies:
                    "These figures use the categories in Autodesk’s fiscal 2026 annual report. Autodesk changed its product families in fiscal 2027."
                default: nil
                }
            }

            var components: [Component] {
                switch self {
                case .endMarkets: [.dataCenter, .gaming, .visualization, .automotive, .oem]
                case .marketPlatforms: [.dataCenter, .hyperscale, .aiClouds, .edgeComputing]
                case .products: [.iphone, .mac, .ipad, .wearables, .services]
                case .appleGeography: [.americas, .europe, .greaterChina, .japan, .restOfAsiaPacific]
                case .businesses: [.googleServices, .googleCloud, .otherBets, .hedging]
                case .salesPlatforms: [.hpc, .smartphone, .iot, .automotive, .consumerElectronics, .otherPlatforms]
                case .amazonCategories: [.onlineStores, .physicalStores, .sellerServices, .advertisingServices, .subscriptionServices, .aws, .otherSales]
                case .metaSegments: [.familyOfApps, .realityLabs]
                case .microsoftFY2026: [.productivityAndBusinessProcesses, .intelligentCloud, .morePersonalComputing]
                case .microsoftFY2027: [.agentsAndInfra, .devicesAndConsumer]
                case .microsoftProducts: [.azure, .microsoft365Cloud, .productivityAndServerLicensing, .searchAndAdvertising,
                                          .xbox, .industrySolutions, .windowsOEMAndDevices, .frontierAndSupportServices]
                case .micronSegments: [.cloudMemory, .coreDataCenter, .mobileAndClient, .automotiveAndEmbedded, .otherSales]
                case .palantirSegments: [.government, .commercial]
                case .crowdStrikeServices: [.subscriptions, .professionalServices]
                case .workdayServices: [.subscriptionServices, .professionalServices]
                case .autodeskProductFamilies: [.architectureEngineeringConstruction, .autocad, .manufacturing, .mediaAndEntertainment, .otherSales]
                case .irenAnnual: [.aiCloudServices, .bitcoinMining]
                case .irenQuarterly: [.aiCloudServices, .aiCloudLease, .bitcoinMining]
                case .analogDevicesMarkets: [.industrial, .automotive, .communications, .consumer]
                case .hpeSegments: [.networking, .cloudAndAI, .corporateInvestments]
                case .asmlNetSales: [.systemSales, .serviceAndUpgrades]
                case .lamResearchRevenue: [.systemSales, .customerSupportAndOther]
                case .spotifySegments: [.premium, .adSupported]
                case .aristaRevenue: [.products, .services]
                case .marvellEndMarkets: [.dataCenter, .communicationsAndOther]
                case .armRevenueSources: [.licenseAndOther, .royalties]
                case .celesticaSegments: [.connectivityAndCloud, .advancedTechnology]
                }
            }
        }

        struct Period: Decodable, Identifiable {
            let fiscalYear: Int
            let periodStart: String
            let periodEnd: String
            let total: String
            let components: [String: String]
            let reportedGrowthPercent: [String: String]?

            var id: Int { fiscalYear }
            var revenue: Decimal? { RevenueMix.amount(total) }
            func value(_ component: Component) -> Decimal? { components[component.rawValue].flatMap(RevenueMix.amount) }
        }

        let kind: Kind
        let sourceUrl: String
        let accession: String
        let filedAt: String
        let retrievedAt: String
        let unit: String
        let periods: [Period]
        let fiscalQuarter: Int?
        var sourceSha256: String? = nil

        var sourceTitle: String {
            if [.analogDevicesMarkets, .hpeSegments].contains(kind) { return "Original earnings exhibit" }
            if kind == .asmlNetSales { return "Original Form 6-K financial statements" }
            if kind == .spotifySegments { return "Original Form 6-K segment note" }
            if kind == .armRevenueSources { return fiscalQuarter == nil ? "Original Form 20-F revenue note" : "Original Form 6-K revenue note" }
            if fiscalQuarter == nil { return "Original 10-K revenue breakdown" }
            switch kind {
            case .products, .appleGeography: return "Original earnings exhibit"
            case .marketPlatforms: return "Original CFO commentary"
            case .salesPlatforms: return "Original Form 6-K financial statements"
            default: return "Original 10-Q revenue breakdown"
            }
        }

        private static func amount(_ raw: String) -> Decimal? {
            guard raw.range(of: #"\A-?(?:0|[1-9][0-9]{0,19})\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }

        func growth(for component: Component, period: Period) -> Decimal? {
            if kind == .irenQuarterly { return nil }
            if kind == .marketPlatforms {
                guard let reported = period.reportedGrowthPercent?[component.rawValue] else { return nil }
                return Self.amount(reported).map { $0 / 100 }
            }
            guard component != .hedging, let reported = period.value(component),
                  let previous = periods.first(where: { $0.fiscalYear == period.fiscalYear - 1 })?.value(component),
                  previous > 0 else { return nil }
            return (reported - previous) / previous
        }

        struct GrowthContribution: Identifiable {
            let component: Component
            let difference: Decimal
            var id: Component { component }
        }

        /// Adds up to the change in consolidated revenue for the same two filed periods.
        func growthContributions(for period: Period) -> [GrowthContribution] {
            guard kind != .irenQuarterly,
                  let prior = periods.first(where: { $0.fiscalYear == period.fiscalYear - 1 }),
                  let total = period.revenue, let previousTotal = prior.revenue else { return [] }
            let categories = kind == .marketPlatforms ? [.dataCenter, .edgeComputing] : kind.components
            let figures = categories.compactMap { component -> GrowthContribution? in
                guard let current = period.value(component), let previous = prior.value(component) else { return nil }
                return .init(component: component, difference: current - previous)
            }
            guard figures.count == categories.count,
                  figures.reduce(0, { $0 + $1.difference }) == total - previousTotal else { return [] }
            return figures.filter { $0.difference != 0 }.sorted {
                let lhs = abs($0.difference), rhs = abs($1.difference)
                return lhs == rhs ? $0.component.label < $1.component.label : lhs > rhs
            }
        }

        func largestPlatformIncrease(for period: Period) -> (component: Component, value: Decimal)? {
            guard [.salesPlatforms, .analogDevicesMarkets, .hpeSegments, .asmlNetSales, .spotifySegments,
                   .lamResearchRevenue, .aristaRevenue, .marvellEndMarkets, .armRevenueSources, .celesticaSegments,
                   .microsoftProducts, .appleGeography].contains(kind),
                  let prior = periods.first(where: { $0.fiscalYear == period.fiscalYear - 1 }) else { return nil }
            return kind.components.compactMap { component -> (component: Component, value: Decimal)? in
                guard let now = period.value(component), let before = prior.value(component), now > before else { return nil }
                return (component, now - before)
            }.max { $0.value < $1.value }
        }

        private struct Filing {
            let kind: Kind
            let accession: String
            let filename: String
            let filedAt: String
            let periods: [(Int, String, String)]
            var fiscalQuarter: Int? = nil
            var unit = "USD"
        }

        private static let filings: [String: Filing] = [
            "0000769397": .init(kind: .autodeskProductFamilies, accession: "0000769397-26-000015", filename: "adsk-20260131.htm",
                                filedAt: "2026-03-03", periods: [(2026, "2025-02-01", "2026-01-31"), (2025, "2024-02-01", "2025-01-31"), (2024, "2023-02-01", "2024-01-31")]),
            "0001327811": .init(kind: .workdayServices, accession: "0001327811-26-000014", filename: "wday-20260131.htm",
                                filedAt: "2026-03-06", periods: [(2026, "2025-02-01", "2026-01-31"), (2025, "2024-02-01", "2025-01-31"), (2024, "2023-02-01", "2024-01-31")]),
            "0001973239": .init(kind: .armRevenueSources, accession: "0001973239-26-000097", filename: "arm-20260331.htm",
                                filedAt: "2026-05-26", periods: [(2026, "2025-04-01", "2026-03-31"), (2025, "2024-04-01", "2025-03-31"), (2024, "2023-04-01", "2024-03-31")]),
            "0001030894": .init(kind: .celesticaSegments, accession: "0001030894-26-000011", filename: "cls-20251231.htm",
                                filedAt: "2026-02-27", periods: [(2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")]),
            "0001596532": .init(kind: .aristaRevenue, accession: "0001596532-26-000013", filename: "anet-20251231.htm",
                                filedAt: "2026-02-17", periods: [(2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")]),
            "0001835632": .init(kind: .marvellEndMarkets, accession: "0001835632-26-000011", filename: "mrvl-20260131.htm",
                                filedAt: "2026-03-11", periods: [(2026, "2025-02-02", "2026-01-31"), (2025, "2024-02-04", "2025-02-01"), (2024, "2023-01-29", "2024-02-03")]),
            "0000937966": .init(kind: .asmlNetSales, accession: "0001628280-26-003701", filename: "financialstatementsusgaa.htm",
                                filedAt: "2026-01-28", periods: [(2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31")], unit: "EUR"),
            "0000006281": .init(kind: .analogDevicesMarkets, accession: "0000006281-26-000087", filename: "adiq426exhibit991.htm", filedAt: "2026-11-24",
                                periods: [(2026, "2025-11-02", "2026-10-31"), (2025, "2024-11-03", "2025-11-01")]),
            "0001645590": .init(kind: .hpeSegments, accession: "0001645590-26-000097", filename: "ex-991x11232026x8k.htm", filedAt: "2026-11-23",
                                periods: [(2026, "2025-11-01", "2026-10-31"), (2025, "2024-11-01", "2025-10-31")]),
            "0001045810": .init(kind: .endMarkets, accession: "0001045810-26-000021", filename: "nvda-20260125.htm", filedAt: "2026-02-25",
                                periods: [(2026, "2025-01-27", "2026-01-25"), (2025, "2024-01-29", "2025-01-26"), (2024, "2023-01-30", "2024-01-28")]),
            "0000320193": .init(kind: .products, accession: "0000320193-26-000026", filename: "aapl-20260926.htm", filedAt: "2026-11-03",
                                periods: [(2026, "2025-09-28", "2026-09-26"), (2025, "2024-09-29", "2025-09-27"), (2024, "2023-10-01", "2024-09-28")]),
            "0001652044": .init(kind: .businesses, accession: "0001652044-26-000018", filename: "goog-20251231.htm", filedAt: "2026-02-05",
                                periods: [(2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")]),
            "0001018724": .init(kind: .amazonCategories, accession: "0001018724-26-000004", filename: "amzn-20251231.htm", filedAt: "2026-02-06",
                                periods: [(2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")]),
            "0001326801": .init(kind: .metaSegments, accession: "0001628280-26-003942", filename: "meta-20251231.htm", filedAt: "2026-01-29",
                                periods: [(2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")]),
            "0000789019": .init(kind: .microsoftFY2026, accession: "0001193125-26-323660", filename: "msft-20260630.htm", filedAt: "2026-07-29",
                                periods: [(2026, "2025-07-01", "2026-06-30"), (2025, "2024-07-01", "2025-06-30"), (2024, "2023-07-01", "2024-06-30")]),
            "0000723125": .init(kind: .micronSegments, accession: "0000723125-26-000023", filename: "mu-20260903.htm", filedAt: "2026-10-09",
                                periods: [(2026, "2025-08-29", "2026-09-03"), (2025, "2024-08-30", "2025-08-28"), (2024, "2023-09-01", "2024-08-29")]),
            "0000707549": .init(kind: .lamResearchRevenue, accession: "0000707549-26-000037", filename: "lrcx-20260628.htm", filedAt: "2026-08-07",
                                periods: [(2026, "2025-06-30", "2026-06-28"), (2025, "2024-07-01", "2025-06-29"), (2024, "2023-06-26", "2024-06-30")]),
            "0001321655": .init(kind: .palantirSegments, accession: "0001321655-26-000011", filename: "pltr-20251231.htm", filedAt: "2026-02-17",
                                periods: [(2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")]),
            "0001535527": .init(kind: .crowdStrikeServices, accession: "0001535527-26-000010", filename: "crwd-20260131.htm", filedAt: "2026-03-05",
                                periods: [(2026, "2025-02-01", "2026-01-31"), (2025, "2024-02-01", "2025-01-31"), (2024, "2023-02-01", "2024-01-31")]),
            "0001878848": .init(kind: .irenAnnual, accession: "0001878848-26-000052", filename: "iren-20260630.htm", filedAt: "2026-08-27",
                                periods: [(2026, "2025-07-01", "2026-06-30"), (2025, "2024-07-01", "2025-06-30"), (2024, "2023-07-01", "2024-06-30")]),
        ]

        private static let quarterlyFilings: [String: Filing] = [
            "0001327811": .init(kind: .workdayServices, accession: "0001327811-26-000058", filename: "wday-20261031.htm",
                                filedAt: "2026-11-24", periods: [(2027, "2026-08-01", "2026-10-31"), (2026, "2025-08-01", "2025-10-31")], fiscalQuarter: 3),
            "0001973239": .init(kind: .armRevenueSources, accession: "0001973239-26-000142", filename: "arm-20260930.htm",
                                filedAt: "2026-11-04", periods: [(2027, "2026-07-01", "2026-09-30"), (2026, "2025-07-01", "2025-09-30")], fiscalQuarter: 2),
            "0001030894": .init(kind: .celesticaSegments, accession: "0001030894-26-000050", filename: "cls-20260930.htm",
                                filedAt: "2026-10-26", periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")], fiscalQuarter: 3),
            "0001596532": .init(kind: .aristaRevenue, accession: "0001596532-26-000254", filename: "anet-20260930.htm",
                                filedAt: "2026-11-04", periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")], fiscalQuarter: 3),
            "0001835632": .init(kind: .marvellEndMarkets, accession: "0001835632-26-000025", filename: "mrvl-20260801.htm",
                                filedAt: "2026-08-28", periods: [(2027, "2026-05-03", "2026-08-01"), (2026, "2025-05-04", "2025-08-02")], fiscalQuarter: 2),
            "0000937966": .init(kind: .asmlNetSales, accession: "0001628280-26-065813", filename: "financial_statementsxusx.htm",
                                filedAt: "2026-10-14", periods: [(2026, "2026-06-29", "2026-09-27"), (2025, "2025-06-30", "2025-09-28")],
                                fiscalQuarter: 3, unit: "EUR"),
            "0001639920": .init(kind: .spotifySegments, accession: "0001628280-26-066889", filename: "spot-20260930x6xk.htm",
                                filedAt: "2026-10-22", periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")],
                                fiscalQuarter: 3, unit: "EUR"),
            "0000707549": .init(kind: .lamResearchRevenue, accession: "0000707549-26-000054", filename: "lrcx-20260927.htm", filedAt: "2026-10-22",
                                periods: [(2027, "2026-06-29", "2026-09-27"), (2026, "2025-06-30", "2025-09-28")], fiscalQuarter: 1),
            "0000006281": .init(kind: .analogDevicesMarkets, accession: "0000006281-26-000087", filename: "adiq426exhibit991.htm", filedAt: "2026-11-24",
                                periods: [(2026, "2026-08-02", "2026-10-31"), (2025, "2025-08-03", "2025-11-01")], fiscalQuarter: 4),
            "0001645590": .init(kind: .hpeSegments, accession: "0001645590-26-000097", filename: "ex-991x11232026x8k.htm", filedAt: "2026-11-23",
                                periods: [(2026, "2026-08-01", "2026-10-31"), (2025, "2025-08-01", "2025-10-31")], fiscalQuarter: 4),
            "0001045810": .init(kind: .marketPlatforms, accession: "0001045810-26-000088", filename: "q3fy27cfocommentary.htm", filedAt: "2026-11-17",
                                periods: [(2027, "2026-07-27", "2026-10-25"), (2026, "2025-07-28", "2025-10-26")], fiscalQuarter: 3),
            "0000320193": .init(kind: .products, accession: "0000320193-26-000024", filename: "a8-kex991q4202609262026.htm", filedAt: "2026-11-02",
                                periods: [(2026, "2026-06-28", "2026-09-26"), (2025, "2025-06-29", "2025-09-27")], fiscalQuarter: 4),
            "0001652044": .init(kind: .businesses, accession: "0001652044-26-000084", filename: "goog-20260930.htm", filedAt: "2026-10-29",
                                periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")], fiscalQuarter: 3),
            "0001046179": .init(kind: .salesPlatforms, accession: "0001046179-26-000801", filename: "a2026q3consolidatedreport-.htm", filedAt: "2026-11-13",
                                periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")], fiscalQuarter: 3, unit: "TWD"),
            "0001018724": .init(kind: .amazonCategories, accession: "0001018724-26-000040", filename: "amzn-20260930.htm", filedAt: "2026-10-30",
                                periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")], fiscalQuarter: 3),
            "0001326801": .init(kind: .metaSegments, accession: "0001628280-26-066773", filename: "meta-20260930.htm", filedAt: "2026-10-22",
                                periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")], fiscalQuarter: 3),
            "0000789019": .init(kind: .microsoftFY2027, accession: "0001193125-26-436133", filename: "msft-20260930.htm", filedAt: "2026-10-28",
                                periods: [(2027, "2026-07-01", "2026-09-30"), (2026, "2025-07-01", "2025-09-30")], fiscalQuarter: 1),
            "0001321655": .init(kind: .palantirSegments, accession: "0001321655-26-000048", filename: "pltr-20260930.htm", filedAt: "2026-11-03",
                                periods: [(2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")], fiscalQuarter: 3),
            "0001535527": .init(kind: .crowdStrikeServices, accession: "0001535527-26-000038", filename: "crwd-20261031.htm", filedAt: "2026-11-23",
                                periods: [(2027, "2026-08-01", "2026-10-31"), (2026, "2025-08-01", "2025-10-31")], fiscalQuarter: 3),
            "0001878848": .init(kind: .irenQuarterly, accession: "0001878848-26-000066", filename: "iren-20260930.htm", filedAt: "2026-11-05",
                                periods: [(2027, "2026-07-01", "2026-09-30"), (2026, "2025-07-01", "2025-09-30")], fiscalQuarter: 1),
        ]

        static func supports(cik: String) -> Bool { filings[cik] != nil || quarterlyFilings[cik] != nil }

        func validate(cik: String, quarterly: Bool, now: Date) throws {
            let files = quarterly ? Self.quarterlyFilings : Self.filings
            guard let proof = files[cik] else { throw OwnerResearchError.invalidResponse }
            try validate(cik: cik, proof: proof, now: now)
        }

        func validateMicrosoftProducts(now: Date) throws {
            let cik = "0000789019"
            guard let segment = Self.quarterlyFilings[cik],
                  sourceSha256 == "80e814eae1b06c623b0070cb5b5a6916949e9c7b6a36798e3cba60f63cc6885b",
                  periods.map(\.total) == ["92279000000", "77673000000"] else {
                throw OwnerResearchError.invalidResponse
            }
            let proof = Filing(kind: .microsoftProducts, accession: segment.accession, filename: segment.filename,
                               filedAt: segment.filedAt, periods: segment.periods, fiscalQuarter: segment.fiscalQuarter)
            try validate(cik: cik, proof: proof, now: now)
        }

        func validateAppleGeography(quarterly: Bool, now: Date) throws {
            let cik = "0000320193"
            let reports = quarterly ? Self.quarterlyFilings : Self.filings
            let digest = quarterly
                ? "3a6c384827aea07f478fe40c8dc850603f8a53c06259c3ac26f9388326a558bd"
                : "c9c840c5f6a74120b625aac55ab757945ceb53c10867f70f076f6783223ecda3"
            guard let filing = reports[cik], sourceSha256 == digest, periods.count == filing.periods.count else {
                throw OwnerResearchError.invalidResponse
            }
            let proof = Filing(kind: .appleGeography, accession: filing.accession, filename: filing.filename,
                               filedAt: filing.filedAt, periods: filing.periods, fiscalQuarter: filing.fiscalQuarter)
            try validate(cik: cik, proof: proof, now: now)
        }

        private func validate(cik: String, proof: Filing, now: Date) throws {
            guard let issuer = UInt64(cik), kind == proof.kind, accession == proof.accession,
                  fiscalQuarter == proof.fiscalQuarter,
                  filedAt == proof.filedAt, unit == proof.unit, periods.first?.fiscalYear == proof.periods.first?.0,
                  (1...proof.periods.count).contains(periods.count),
                  kind != .marketPlatforms || periods.count == proof.periods.count,
                  kind != .salesPlatforms || periods.count == proof.periods.count,
                  ![.analogDevicesMarkets, .hpeSegments, .asmlNetSales, .spotifySegments, .lamResearchRevenue,
                    .aristaRevenue, .marvellEndMarkets, .armRevenueSources, .celesticaSegments,
                    .workdayServices, .autodeskProductFamilies].contains(kind)
                    || (periods.count == proof.periods.count && sourceSha256?
                    .range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil),
                  let acquired = OwnerFilingCheckValidator.timestamp(retrievedAt), acquired <= now.addingTimeInterval(60),
                  let filed = OwnerFilingCheckValidator.timestamp(filedAt, dateAllowed: true), filed <= acquired else {
                throw OwnerResearchError.invalidResponse
            }
            let directory = accession.replacingOccurrences(of: "-", with: "")
            guard sourceUrl == "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(directory)/\(proof.filename)",
                  zip(periods, periods.dropFirst()).allSatisfy({ $0.0.fiscalYear > $0.1.fiscalYear }) else {
                throw OwnerResearchError.invalidResponse
            }
            let expected = Set(kind.components.map(\.rawValue))
            for period in periods {
                let interval = (period.fiscalYear, period.periodStart, period.periodEnd)
                let amounts = kind.components.compactMap { period.value($0) }
                let unsigned = kind.components.filter { $0 != .hedging }.compactMap { period.value($0) }
                guard proof.periods.contains(where: { $0 == interval }), Set(period.components.keys) == expected,
                      let total = period.revenue, total > 0, amounts.count == expected.count,
                      unsigned.allSatisfy({ $0 >= 0 }),
                      ![.salesPlatforms, .analogDevicesMarkets, .asmlNetSales, .lamResearchRevenue].contains(kind)
                        || ([period.total] + period.components.values).allSatisfy({ $0 == "0" || $0.hasSuffix("000") }),
                      ![.hpeSegments, .spotifySegments, .armRevenueSources, .microsoftProducts, .appleGeography].contains(kind)
                        || ([period.total] + period.components.values).allSatisfy({ $0 == "0" || $0.hasSuffix("000000") }),
                      ![.aristaRevenue, .marvellEndMarkets, .celesticaSegments].contains(kind)
                        || ([period.total] + period.components.values).allSatisfy({ $0 == "0" || $0.hasSuffix("00000") }),
                      kind == .marketPlatforms ? validPlatforms(period, total: total) : (amounts.reduce(Decimal.zero, +) == total && period.reportedGrowthPercent == nil) else {
                    throw OwnerResearchError.invalidResponse
                }
            }
        }

        private func validPlatforms(_ period: Period, total: Decimal) -> Bool {
            guard let dataCenter = period.value(.dataCenter), let edge = period.value(.edgeComputing),
                  let hyperscale = period.value(.hyperscale), let clouds = period.value(.aiClouds),
                  hyperscale + clouds == dataCenter, dataCenter + edge == total,
                  period.total.hasSuffix("00000000"),
                  period.components.values.allSatisfy({ $0 == "0" || $0.hasSuffix("00000000") }) else { return false }
            guard period.fiscalYear == periods.first?.fiscalYear else { return period.reportedGrowthPercent == nil }
            guard let rates = period.reportedGrowthPercent, Set(rates.keys) == Set(period.components.keys) else { return false }
            return rates.values.allSatisfy { value in
                value.range(of: #"\A(?:0|[1-9][0-9]{0,2})\z"#, options: .regularExpression) != nil
            }
        }
    }

    /// Issuer-defined free cash flow lines (operating cash flow less purchases and financed principal).
    struct IssuerCashFlow: Decodable, Identifiable {
        enum Line: String, CaseIterable {
            case revenue, operating = "operating_cash_flow"
            case purchases = "purchases_of_property_equipment_and_intangible_assets"
            case principal = "financed_asset_principal"

            var label: String {
                switch self {
                case .revenue: "Revenue"
                case .operating: "Operating cash flow"
                case .purchases: "Property, equipment and intangible asset purchases"
                case .principal: "Principal paid on financed assets"
                }
            }
        }

        let periodStart: String
        let periodEnd: String
        let form: String
        let filedAt: String
        let accession: String
        let sourceUrl: String
        let retrievedAt: String
        let unit: String
        let method: String
        let values: [String: String]

        var id: String { periodEnd }

        func amount(_ line: Line) -> Decimal? {
            guard let raw = values[line.rawValue],
                  raw.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
        }

        var freeCash: Decimal? {
            guard let operating = amount(.operating), let purchases = amount(.purchases), purchases >= 0,
                  let principal = amount(.principal), principal >= 0 else { return nil }
            return operating - purchases - principal
        }

        var margin: Decimal? {
            guard let revenue = amount(.revenue), revenue > 0, let freeCash else { return nil }
            return freeCash / revenue
        }
    }

    /// Full cash-flow statements by period.
    struct CashFlowStatements: Decodable {
        let annual: [Report]
        let quarterly: [Report]

        struct Report: Decodable, Identifiable {
            let periodStart: String
            let periodEnd: String
            let form: String
            let filedAt: String
            let accession: String
            let filingUrl: String
            let unit: String
            let accountingBasis: String
            let values: [String: String]
            var documentUrl: String? = nil
            var retrievedAt: String? = nil
            var annualRevenue: String? = nil

            enum Field: String, CaseIterable {
                case operating, investing, financing
                case capitalExpenditure = "capital_expenditure", dividendsPaid = "dividends_paid", repurchases

                var label: String {
                    switch self {
                    case .operating: "Operating cash flow"
                    case .investing: "Investing cash flow"
                    case .financing: "Financing cash flow"
                    case .capitalExpenditure: "Capital expenditure"
                    case .dividendsPaid: "Dividend payments"
                    case .repurchases: "Common stock repurchases"
                    }
                }

                var isOutlay: Bool { self == .capitalExpenditure || self == .dividendsPaid || self == .repurchases }
            }

            var id: String { periodEnd }

            func amount(_ field: Field) -> Decimal? {
                values[field.rawValue].flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
            }

            var auditedRevenue: Decimal? {
                guard let annualRevenue,
                      annualRevenue.range(of: #"\A(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil,
                      let value = Decimal(string: annualRevenue, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
                return value
            }

            var freeCashFlow: Decimal? {
                guard let operating = amount(.operating), let spending = amount(.capitalExpenditure) else { return nil }
                return operating - spending
            }

            func validCashAmounts(originalTSM: Bool) -> Bool {
                !values.isEmpty && values.allSatisfy { field, value in
                    guard let field = Field(rawValue: field),
                          value.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil else { return false }
                    if !field.isOutlay { return true }
                    return (accountingBasis == "US GAAP" || (originalTSM && field != .repurchases)) && (amount(field) ?? -1) >= 0
                }
            }
        }

        func validate(issuer: UInt64, currency: String, acquired: Date, depth: FinancialHistoryDepth) throws {
            for (reports, isQuarter) in [(annual, false), (quarterly, true)] {
                let forms = isQuarter ? ["10-Q", "10-Q/A"] : ["10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"]
                let durations = isQuarter ? [77...105, 168...196, 259...287] : [350...380]
                guard reports.count <= depth.limit(quarterly: isQuarter),
                      Set(reports.map(\.accession)).count == reports.count,
                      zip(reports, reports.dropFirst()).allSatisfy({ $0.periodEnd > $1.periodEnd }) else {
                    throw OwnerResearchError.invalidResponse
                }
                for report in reports {
                    let path = report.accession.replacingOccurrences(of: "-", with: "")
                    guard forms.contains(report.form), report.unit == currency,
                          ["US GAAP", "IFRS"].contains(report.accountingBasis),
                          let start = OwnerFinancialHistory.calendarDay(report.periodStart),
                          let end = OwnerFinancialHistory.calendarDay(report.periodEnd),
                          let filed = OwnerFinancialHistory.calendarDay(report.filedAt), end <= filed, filed <= acquired,
                          durations.contains(where: { $0.contains(Int(end.timeIntervalSince(start) / 86_400) + 1) }),
                          report.accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                          report.filingUrl == "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(path)/\(report.accession)-index.html",
                          report.documentUrl == nil, report.retrievedAt == nil, report.annualRevenue == nil,
                          report.validCashAmounts(originalTSM: false) else { throw OwnerResearchError.invalidResponse }
                }
            }
        }
    }

    /// Balance sheets by period end.
    struct BalanceSheets: Decodable {
        let annual: [Balance]
        let quarterly: [Balance]

        struct Balance: Decodable, Identifiable {
            let asOf: String
            let form: String
            let filedAt: String
            let accession: String
            let filingUrl: String
            let unit: String
            let accountingBasis: String
            let values: [String: String]
            var id: String { accession }

            var liabilitiesAsPercentOfAssets: Decimal? {
                let locale = Locale(identifier: "en_US_POSIX")
                guard let rawAssets = values[Field.assets.rawValue], let assets = Decimal(string: rawAssets, locale: locale),
                      let rawLiabilities = values[Field.liabilities.rawValue], let liabilities = Decimal(string: rawLiabilities, locale: locale)
                else { return nil }
                return Self.liabilitiesAsPercentOfAssets(liabilities: liabilities, assets: assets)
            }

            static func liabilitiesAsPercentOfAssets(liabilities: Decimal, assets: Decimal) -> Decimal? {
                guard !assets.isNaN, !liabilities.isNaN, assets > 0, liabilities >= 0 else { return nil }
                let percent = liabilities / assets * 100
                return percent.isNaN ? nil : percent
            }

            enum Field: String, CaseIterable {
                case cash, assets, liabilities, equity, parentEquity = "parent_equity"
                var label: String {
                    switch self {
                    case .cash: "Cash and equivalents"
                    case .assets: "Total assets"
                    case .liabilities: "Total liabilities"
                    case .equity: "Total equity"
                    case .parentEquity: "Equity attributable to parent"
                    }
                }
            }
        }

        func validate(issuer: UInt64, currency: String, acquired: Date, depth: FinancialHistoryDepth) throws {
            for (reports, isQuarter) in [(annual, false), (quarterly, true)] {
                let forms = isQuarter ? ["10-Q", "10-Q/A"] : ["10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"]
                guard reports.count <= depth.limit(quarterly: isQuarter),
                      Set(reports.map(\.accession)).count == reports.count,
                      zip(reports, reports.dropFirst()).allSatisfy({ $0.asOf > $1.asOf }) else {
                    throw OwnerResearchError.invalidResponse
                }
                for report in reports {
                    let path = report.accession.replacingOccurrences(of: "-", with: "")
                    guard forms.contains(report.form), report.unit == currency,
                          ["US GAAP", "IFRS"].contains(report.accountingBasis),
                          let end = OwnerFinancialHistory.calendarDay(report.asOf),
                          let date = OwnerFinancialHistory.calendarDay(report.filedAt), end <= date, date <= acquired,
                          report.accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                          report.filingUrl == "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(path)/\(report.accession)-index.html",
                          !report.values.isEmpty, report.values.allSatisfy({ field, value in
                              Balance.Field(rawValue: field) != nil &&
                              value.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil
                          }) else { throw OwnerResearchError.invalidResponse }
                }
            }
        }
    }

    var allMetrics: [Metric] { metrics + (supplementalMetrics ?? []) }
    static let auditedRevenueConcept = "RevenueFromContractsWithCustomers"

    /// The revenue metric trimmed to the chosen depth and period.
    func reportedRevenue(period: FinancialHistorySelection.Period, depth: FinancialHistoryDepth = .recent) -> Metric? {
        metrics.first(where: { $0.id == .revenue }).map { chartMetric($0, depth: depth, period: period) }
    }

    /// Align the numerator with the exact reported revenue interval, accession, and accounting basis.
    func operatingMargin(for revenue: Point, period: FinancialHistorySelection.Period,
                         currency: String, basis: String) -> Decimal? {
        guard let income = metrics.first(where: {
                  $0.id == .operatingIncome && $0.status == .available && $0.unit == currency && $0.accountingBasis == basis
              }) else { return nil }
        return ReportedMarginSeries.match(revenue: revenue, amounts: period == .quarterly ? income.quarterly : income.annual)?.rate
    }

    func profitMargins(period: FinancialHistorySelection.Period, depth: FinancialHistoryDepth) -> [ReportedMarginSeries] {
        guard let reported = metrics.first(where: { $0.id == .revenue && $0.status == .available }),
              let unit = reported.unit, let basis = reported.accountingBasis else { return [] }
        let isQuarterly = period == .quarterly
        let revenues = Array((isQuarterly ? reported.quarterly : reported.annual).prefix(depth.limit(quarterly: isQuarterly)))
        return ReportedMarginSeries.Kind.allCases.compactMap { kind in
            guard let income = allMetrics.first(where: {
                $0.id == kind.metric && $0.status == .available && $0.unit == unit && $0.accountingBasis == basis
            }) else { return nil }
            return ReportedMarginSeries(kind: kind, unit: unit, basis: basis, revenues: revenues,
                                        amounts: isQuarterly ? income.quarterly : income.annual)
        }
    }

    /// The chart and statement share the original filing's annual series. Distinct IFRS concepts retain separate series.
    func chartMetric(_ metric: Metric, depth: FinancialHistoryDepth,
                     period: FinancialHistorySelection.Period = .annual) -> Metric {
        let limited = Metric(id: metric.id, label: metric.label, status: metric.status, accountingBasis: metric.accountingBasis,
                             taxonomy: metric.taxonomy, concept: metric.concept, unit: metric.unit,
                             annual: Array(metric.annual.prefix(depth.limit(quarterly: false))),
                             quarterly: Array(metric.quarterly.prefix(depth.limit(quarterly: true))))
        guard period == .annual, let originals = filedCashFlowStatements, !originals.isEmpty else { return limited }
        let concept: String
        switch metric.id {
        case .revenue: concept = Self.auditedRevenueConcept
        case .cashFlow: concept = "CashFlowsFromUsedInOperatingActivities"
        default: return limited
        }
        let sameConcept = metric.unit == "TWD" && metric.accountingBasis == "IFRS"
            && metric.taxonomy == "ifrs-full" && metric.concept == concept
        guard metric.id == .revenue || sameConcept || metric.status == .unavailable else { return limited }
        var annual = sameConcept ? metric.annual : []
        var usedOriginal = false
        for report in originals {
            let originalRevenue = report.auditedRevenue == nil ? nil : report.annualRevenue
            let value = metric.id == .revenue ? originalRevenue : report.values[CashFlowStatements.Report.Field.operating.rawValue]
            guard let amount = value, let document = report.documentUrl else { continue }
            let point = Point(value: amount, periodStart: report.periodStart, periodEnd: report.periodEnd, form: report.form,
                              filedAt: report.filedAt, accession: report.accession, filingUrl: document)
            if let index = annual.firstIndex(where: { $0.periodEnd == point.periodEnd }) {
                guard annual[index].filedAt <= point.filedAt else { continue }
                annual[index] = point
            } else {
                annual.append(point)
            }
            usedOriginal = true
        }
        guard usedOriginal else { return limited }
        annual.sort { $0.periodEnd > $1.periodEnd }
        return Metric(id: metric.id, label: metric.label, status: .available, accountingBasis: "IFRS", taxonomy: "ifrs-full",
                      concept: concept, unit: "TWD", annual: Array(annual.prefix(depth.limit(quarterly: false))),
                      quarterly: sameConcept ? limited.quarterly : [])
    }

    func earlierCompanyFactsRevenue(before audited: Metric, depth: FinancialHistoryDepth) -> Metric? {
        guard audited.id == .revenue, audited.concept == Self.auditedRevenueConcept,
              let oldest = audited.annual.last?.periodEnd, let prior = metrics.first(where: { $0.id == .revenue }),
              prior.concept != audited.concept, prior.unit == audited.unit, prior.accountingBasis == audited.accountingBasis else { return nil }
        let count = max(0, depth.limit(quarterly: false) - audited.annual.count)
        let earlier = Array(prior.annual.filter { $0.periodEnd < oldest }.prefix(count))
        guard !earlier.isEmpty else { return nil }
        return Metric(id: prior.id, label: prior.label, status: .available, accountingBasis: prior.accountingBasis,
                      taxonomy: prior.taxonomy, concept: prior.concept, unit: prior.unit, annual: earlier, quarterly: [])
    }

    func cashFlows(for period: FinancialHistorySelection.Period, depth: FinancialHistoryDepth) -> [CashFlowStatements.Report] {
        if period == .quarterly { return cashFlowStatements?.quarterly ?? [] }
        var reports = cashFlowStatements?.annual ?? []
        for report in filedCashFlowStatements ?? [] {
            if let index = reports.firstIndex(where: { $0.periodEnd == report.periodEnd }) {
                if reports[index].filedAt <= report.filedAt { reports[index] = report }
            } else {
                reports.append(report)
            }
        }
        return Array(reports.sorted { $0.periodEnd > $1.periodEnd }.prefix(depth.limit(quarterly: false)))
    }

    private func validateFiledCashFlows(_ reports: [CashFlowStatements.Report], now: Date) throws {
        let accession = "0001628280-26-025362"
        let directory = "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/"
        let possibleEnds = ["2025-12-31", "2024-12-31", "2023-12-31"]
        guard cik == "0001046179", symbol == "TSM", reports.first?.periodEnd == possibleEnds.first,
              reports.count <= possibleEnds.count, let retrieved = reports.first?.retrievedAt,
              let acquired = OwnerFilingCheckValidator.timestamp(retrieved), acquired <= now.addingTimeInterval(60),
              let filed = Self.calendarDay("2026-04-16"), filed <= acquired,
              zip(reports, reports.dropFirst()).allSatisfy({ $0.periodEnd > $1.periodEnd }) else {
            throw OwnerResearchError.invalidResponse
        }
        for report in reports {
            guard possibleEnds.contains(report.periodEnd), report.periodStart == "\(report.periodEnd.prefix(4))-01-01",
                  report.accession == accession, report.form == "20-F", report.filedAt == "2026-04-16",
                  report.filingUrl == directory + "\(accession)-index.htm",
                  report.documentUrl == directory + "tsm-20251231.htm", report.retrievedAt == retrieved,
                  report.unit == "TWD", report.accountingBasis == "IFRS",
                  report.annualRevenue == nil || report.auditedRevenue != nil,
                  report.amount(.operating) != nil, report.amount(.investing) != nil, report.amount(.financing) != nil,
                  report.validCashAmounts(originalTSM: true) else { throw OwnerResearchError.invalidResponse }
        }
    }

    private func validateIssuerCashFlow(_ reports: [IssuerCashFlow], now: Date) throws {
        let dates = ["2026-01-25": "2025-01-27", "2025-01-26": "2024-01-29", "2024-01-28": "2023-01-30"]
        guard (symbol, cik) == ("NVDA", "0001045810"), reports.first?.periodEnd == "2026-01-25",
              reports.count <= dates.count, let retrieved = reports.first?.retrievedAt,
              let acquired = OwnerFilingCheckValidator.timestamp(retrieved), acquired <= now.addingTimeInterval(60),
              let filed = Self.calendarDay("2026-02-25"), filed <= acquired,
              zip(reports, reports.dropFirst()).allSatisfy({ $0.0.periodEnd > $0.1.periodEnd }) else {
            throw OwnerResearchError.invalidResponse
        }
        let keys = Set(IssuerCashFlow.Line.allCases.map(\.rawValue))
        for report in reports {
            guard dates[report.periodEnd] == report.periodStart, report.form == "10-K", report.filedAt == "2026-02-25",
                  report.accession == "0001045810-26-000021", report.retrievedAt == retrieved, report.unit == "USD",
                  report.sourceUrl == "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm",
                  report.method == "nvidia-free-cash-flow-fy2026", Set(report.values.keys) == keys, report.margin != nil else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }

    /// Rows from the same filing and period can share a currency and a common-size denominator.
    struct Statement {
        let revenue: Point
        let currency: String
        let basis: String
        let rows: [(metric: Metric.ID, amount: Decimal)]
    }

    /// Income-statement rows that share revenue's currency, basis, accession and dates; periods with only
    /// revenue are dropped.
    func statements(for period: FinancialHistorySelection.Period) -> [Statement] {
        guard let sales = metrics.first(where: { $0.id == .revenue && $0.status == .available }),
              let currency = sales.unit, let basis = sales.accountingBasis else { return [] }
        func points(_ metric: Metric) -> [Point] { period == .annual ? metric.annual : metric.quarterly }
        return points(sales).compactMap { revenue in
            let rows = allMetrics.compactMap { metric -> (Metric.ID, Decimal)? in
                guard metric.status == .available, metric.unit == currency, metric.accountingBasis == basis,
                      let match = points(metric).first(where: {
                          $0.accession == revenue.accession && $0.periodStart == revenue.periodStart
                              && $0.periodEnd == revenue.periodEnd
                      }), let value = match.decimal else { return nil }
                return (metric.id, value)
            }
            guard rows.count > 1 else { return nil }
            return Statement(revenue: revenue, currency: currency, basis: basis, rows: rows)
        }
    }

    /// Returns `archive` (same symbol and CIK) when this history lacks `statement` for `period` but the archive has it.
    func archiveForMissingStatement(_ statement: FinancialHistorySelection.Statement, period: FinancialHistorySelection.Period,
                                    archive: Self?) -> Self? {
        guard let archive, archive.symbol == symbol, archive.cik == cik,
              !hasStatement(statement, period: period), archive.hasStatement(statement, period: period) else { return nil }
        return archive
    }

    private func hasStatement(_ statement: FinancialHistorySelection.Statement, period: FinancialHistorySelection.Period) -> Bool {
        switch statement {
        case .income:
            let income: Set<Metric.ID> = [.grossProfit, .operatingIncome, .netIncome, .dilutedEPS]
            return statements(for: period).contains { report in report.rows.contains { income.contains($0.metric) } }
        case .balance:
            return (period == .annual ? balanceSheets?.annual : balanceSheets?.quarterly)?.isEmpty == false
        case .cashFlow:
            return !cashFlows(for: period, depth: .recent).isEmpty
        }
    }

    func validate(for company: ResearchCompany, now: Date = Date(), depth: FinancialHistoryDepth = .recent) throws {
        let acquired = retrievedAt.flatMap { OwnerFilingCheckValidator.timestamp($0) }
        guard schemaVersion == "financial-history-v1", symbol == company.symbol, cik == company.cik,
              cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil,
              let issuer = UInt64(cik), issuer > 0,
              sourceUrl == "https://data.sec.gov/api/xbrl/companyfacts/CIK\(cik).json",
              retrievedAt == nil || (acquired.map { $0 <= now.addingTimeInterval(60) } ?? false),
              metrics.map(\.id) == Metric.ID.core,
              (status == .available) == metrics.contains(where: { $0.status == .available }),
              status == .unavailable || acquired != nil else { throw OwnerResearchError.invalidResponse }

        let currency = cik == "0001046179" ? "TWD" : "USD"
        if let balanceSheets {
            guard status == .available, let acquired else { throw OwnerResearchError.invalidResponse }
            try balanceSheets.validate(issuer: issuer, currency: currency, acquired: acquired, depth: depth)
        }
        if let cashFlowStatements {
            guard status == .available, let acquired else { throw OwnerResearchError.invalidResponse }
            try cashFlowStatements.validate(issuer: issuer, currency: currency, acquired: acquired, depth: depth)
        }
        if let filedCashFlowStatements { try validateFiledCashFlows(filedCashFlowStatements, now: now) }
        if let issuerFreeCashFlow { try validateIssuerCashFlow(issuerFreeCashFlow, now: now) }
        if let earningsReleases { try validateEarningsReleases(earningsReleases, now: now) }
        if let annualRevenueMix { try annualRevenueMix.validate(cik: cik, quarterly: false, now: now) }
        if let quarterlyRevenueMix { try quarterlyRevenueMix.validate(cik: cik, quarterly: true, now: now) }

        let extras = supplementalMetrics ?? []
        let extraIDs = extras.map(\.id)
        guard extraIDs == Metric.ID.supplemental.filter(extraIDs.contains),
              extras.allSatisfy({ $0.status == .available }) else { throw OwnerResearchError.invalidResponse }

        for metric in allMetrics {
            guard metric.label == metric.id.label else { throw OwnerResearchError.invalidResponse }
            if metric.status == .unavailable {
                guard metric.annual.isEmpty, metric.quarterly.isEmpty, metric.unit == nil,
                      metric.accountingBasis == nil, metric.taxonomy == nil, metric.concept == nil else {
                    throw OwnerResearchError.invalidResponse
                }
                continue
            }
            let unit = metric.id.perShare ? "\(currency)/shares" : currency
            let basis = ["us-gaap": "US GAAP", "ifrs-full": "IFRS"]
            guard let acquired, let taxonomy = metric.taxonomy, let accountingBasis = metric.accountingBasis,
                  let concept = metric.concept, metric.unit == unit, basis[taxonomy] == accountingBasis,
                  concept.range(of: #"\A[A-Za-z][A-Za-z0-9]{0,127}\z"#, options: .regularExpression) != nil,
                  !metric.annual.isEmpty || !metric.quarterly.isEmpty else { throw OwnerResearchError.invalidResponse }
            switch metric.id {
            case .grossProfit where concept != "GrossProfit",
                 .capitalExpenditure where taxonomy != "us-gaap" || concept != "PaymentsToAcquirePropertyPlantAndEquipment",
                 .dilutedEPS where taxonomy != "us-gaap" || concept != "EarningsPerShareDiluted",
                 .dividendPerShare where taxonomy != "us-gaap" || concept != "CommonStockDividendsPerShareDeclared":
                throw OwnerResearchError.invalidResponse
            default:
                break
            }
            try validate(metric.annual, issuer: issuer, acquired: acquired, quarterly: false, depth: depth)
            try validate(metric.quarterly, issuer: issuer, acquired: acquired, quarterly: true, depth: depth)
        }
    }

    private func validateEarningsReleases(_ releases: [OwnerFilingWatch.Item], now: Date) throws {
        guard (1...4).contains(releases.count), let issuer = UInt64(cik), issuer > 0,
              Set(releases.map(\.eventId)).count == releases.count else { throw OwnerResearchError.invalidResponse }
        var previousEnd: String?
        for item in releases {
            let access = String(item.eventId.suffix(20))
            let prefix = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(access.replacingOccurrences(of: "-", with: ""))/"
            let filename = String(item.sourceUrl.dropFirst(prefix.count))
            guard OwnerFilingWatch.reportedRevenueIssuers[item.symbol] == cik,
                  item.eventId == "sec:\(cik):\(access)",
                  access.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                  item.status == .filingAvailable, item.noticeKind == .earningsRelease, item.versionId == nil,
                  item.sourceUrl.hasPrefix(prefix), !filename.hasPrefix("."),
                  filename.range(of: #"\A[A-Za-z0-9_.-]{1,196}\.html?\z"#, options: .regularExpression) != nil,
                  let release = item.verifiedRevenue(now: now), release.exhibit.absoluteString != item.sourceUrl,
                  !release.exhibit.lastPathComponent.hasSuffix("-index.htm"),
                  !release.exhibit.lastPathComponent.hasSuffix("-index.html"),
                  item.reportedEps == nil || item.verifiedDilutedEPS(now: now) != nil,
                  item.reportedOperatingIncome == nil || item.verifiedOperatingIncome(now: now) != nil,
                  previousEnd.map({ $0 > release.current.periodEnd }) ?? true else { throw OwnerResearchError.invalidResponse }
            previousEnd = release.current.periodEnd
        }
    }

    private func validate(_ points: [Point], issuer: UInt64, acquired: Date, quarterly: Bool, depth: FinancialHistoryDepth) throws {
        let forms = quarterly ? ["10-Q", "10-Q/A"] : ["10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"]
        let duration = quarterly ? 77...105 : 350...380
        guard points.count <= depth.limit(quarterly: quarterly),
              zip(points, points.dropFirst()).allSatisfy({ $0.0.periodEnd > $0.1.periodEnd }) else {
            throw OwnerResearchError.invalidResponse
        }
        for point in points {
            let path = point.accession.replacingOccurrences(of: "-", with: "")
            guard point.value.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil,
                  point.accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                  point.filingUrl == "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(path)/\(point.accession)-index.html",
                  forms.contains(point.form),
                  let start = Self.calendarDay(point.periodStart), let end = Self.calendarDay(point.periodEnd),
                  let filed = Self.calendarDay(point.filedAt), end <= filed, filed <= acquired,
                  duration.contains(Int(end.timeIntervalSince(start) / 86_400) + 1) else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }

    /// Parses a YYYY-MM-DD day (UTC); anything else is nil.
    static func calendarDay(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
    }
}

// MARK: - Issuer-specific receipts

/// TSMC quarterly earnings releases (actuals, outlook ranges and the TWD/USD rate) attached to TSM's
/// history. Decodes leniently: more than four entries or a bad payload yields an empty archive.
struct TSMEarningsArchive: Decodable {
    private let releases: [Wire]

    init(from decoder: Decoder) throws {
        let entries = (try? decoder.singleValueContainer().decode([Wire].self)) ?? []
        releases = entries.count <= 4 ? entries : []
    }

    static func reports(in history: OwnerFinancialHistory?, now: Date) -> [Report] {
        guard let history, history.symbol == "TSM", history.cik == "0001046179" else { return [] }
        let entries = (history.tsmEarningsReleases?.releases ?? []).compactMap { $0.report(now: now) }
        guard Set(entries.map(\.id)).count == entries.count else { return [] }
        return entries.sorted { $0.periodEnd > $1.periodEnd }
    }

    struct Quarter: Equatable, Hashable {
        let year: Int
        let quarter: Int
        var label: String { "Q\(quarter) \(year)" }
        var following: Self { quarter == 4 ? .init(year: year + 1, quarter: 1) : .init(year: year, quarter: quarter + 1) }
    }

    enum Measure: String, CaseIterable {
        case revenue = "Revenue"
        case grossMargin = "Gross margin"
        case operatingMargin = "Operating margin"
    }

    struct Report: Identifiable {
        let quarter: Quarter
        let periodEnd: String
        let filedAt: String
        let source: URL
        let actual: [Measure: Decimal]
        let outlook: [Measure: ClosedRange<Decimal>]
        let twdPerUSD: Decimal
        var id: Quarter { quarter }

        func earlierGuidance(in reports: [Self]) -> Self? {
            reports.first { $0.quarter.following == quarter && $0.filedAt < periodEnd }
        }
    }

    private struct Wire: Decodable {
        struct Outlook: Decodable {
            let fiscalYear: Int
            let fiscalQuarter: Int
            let revenueLowBillions: String
            let revenueHighBillions: String
            let grossMarginLow: String
            let grossMarginHigh: String
            let operatingMarginLow: String
            let operatingMarginHigh: String
            let twdPerUsd: String
        }

        let schemaVersion: String
        let fiscalYear: Int
        let fiscalQuarter: Int
        let periodEnd: String
        let filedAt: String
        let sourceUrl: String
        let retrievedAt: String
        let sourceSha256: String
        let currency: String
        let accountingBasis: String
        let revenueBillions: String
        let grossMarginPercent: String
        let operatingMarginPercent: String
        let outlook: Outlook

        func report(now: Date) -> Report? {
            let quarter = Quarter(year: fiscalYear, quarter: fiscalQuarter)
            let release: (end: String, filed: String, accession: String)
            switch (fiscalYear, fiscalQuarter) {
            case (2025, 4): release = ("2025-12-31", "2026-01-15", "000104617926000008")
            case (2026, 1): release = ("2026-03-31", "2026-04-16", "000104617926000199")
            case (2026, 2): release = ("2026-06-30", "2026-07-16", "000104617926000451")
            case (2026, 3): release = ("2026-09-30", "2026-10-15", "000104617926000726")
            default: return nil
            }
            let expectedURL = "https://www.sec.gov/Archives/edgar/data/1046179/\(release.accession)/a\(fiscalQuarter)q\(fiscalYear % 100)e_withguidancexfinal.htm"
            guard schemaVersion == "sec-tsm-quarterly-earnings-v1", currency == "USD", accountingBasis == "TIFRS",
                  periodEnd == release.end, filedAt == release.filed, sourceUrl == expectedURL,
                  let source = URL(string: expectedURL),
                  sourceSha256.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil,
                  let issued = OwnerFinancialHistory.calendarDay(filedAt),
                  let checked = OwnerFilingCheckValidator.timestamp(retrievedAt), issued <= checked, checked <= now,
                  quarter.following == Quarter(year: outlook.fiscalYear, quarter: outlook.fiscalQuarter),
                  let revenue = Self.amount(revenueBillions, maximum: 999),
                  let gross = Self.amount(grossMarginPercent),
                  let operating = Self.amount(operatingMarginPercent),
                  let futureRevenue = Self.range(outlook.revenueLowBillions, outlook.revenueHighBillions, maximum: 999),
                  let futureGross = Self.range(outlook.grossMarginLow, outlook.grossMarginHigh),
                  let futureOperating = Self.range(outlook.operatingMarginLow, outlook.operatingMarginHigh),
                  let fx = Self.amount(outlook.twdPerUsd) else { return nil }
            return .init(quarter: quarter, periodEnd: periodEnd, filedAt: filedAt, source: source,
                         actual: [.revenue: revenue, .grossMargin: gross, .operatingMargin: operating],
                         outlook: [.revenue: futureRevenue, .grossMargin: futureGross, .operatingMargin: futureOperating],
                         twdPerUSD: fx)
        }

        private static func amount(_ value: String, maximum: Decimal = 100) -> Decimal? {
            guard value.range(of: #"\A[0-9]{1,3}(\.[0-9]{1,2})?\z"#, options: .regularExpression) != nil,
                  let number = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
                  number > 0, number <= maximum else { return nil }
            return number
        }

        private static func range(_ low: String, _ high: String, maximum: Decimal = 100) -> ClosedRange<Decimal>? {
            guard let lower = amount(low, maximum: maximum), let upper = amount(high, maximum: maximum),
                  lower <= upper else { return nil }
            return lower...upper
        }
    }
}

/// One reported revenue period with a helper for the fractional change from a prior period.
struct OwnerReportedRevenuePeriod: Decodable {
    let periodStart: String
    let periodEnd: String
    let value: String
    var amount: Decimal? { Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) }

    func change(from prior: Self) -> Decimal? {
        guard let amount, let baseline = prior.amount, baseline > 0 else { return nil }
        return amount / baseline - 1
    }
}

/// A published nominal USD yield series, separate from company valuation inputs.
struct TreasuryReference: Decodable {
    enum Status: String, Decodable { case available, stale, unavailable }

    struct Observation: Decodable, Identifiable {
        let date: String
        let percent: String
        var id: String { date }
        var day: Date? { OwnerFinancialHistory.calendarDay(date) }
        var value: Decimal? {
            guard percent.range(of: #"\A(?:0|[1-9][0-9]?)(?:\.[0-9]{1,4})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: percent, locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    static let originalSource = URL(string: "https://fred.stlouisfed.org/series/DGS10")!
    let schemaVersion: String
    let series: String
    let currency: String
    let unit: String
    let sourceUrl: String
    let status: Status
    let retrievedAt: String?
    let sourceSha256: String?
    let observations: [Observation]

    func validate(now: Date) throws {
        guard schemaVersion == "fred-treasury-reference-v1", series == "DGS10", currency == "USD", unit == "percent",
              sourceUrl == Self.originalSource.absoluteString else { throw OwnerResearchError.invalidResponse }
        if status == .unavailable {
            guard retrievedAt == nil, sourceSha256 == nil, observations.isEmpty else { throw OwnerResearchError.invalidResponse }
            return
        }
        guard let retrievedAt, let retrieved = OwnerFilingCheckValidator.timestamp(retrievedAt), retrieved <= now.addingTimeInterval(300),
              sourceSha256?.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
              (1...22).contains(observations.count) else { throw OwnerResearchError.invalidResponse }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let currentDay = utc.date(from: local.dateComponents([.year, .month, .day], from: now))
        let acquiredDay = utc.date(from: local.dateComponents([.year, .month, .day], from: min(now, retrieved)))
        guard let currentDay, let acquiredDay, let last = observations.last?.day,
              currentDay.timeIntervalSince(last) <= 10 * 86_400,
              status != .available || (currentDay.timeIntervalSince(last) <= 4 * 86_400 && now.timeIntervalSince(retrieved) <= 3900),
              zip(observations, observations.dropFirst()).allSatisfy({ $0.date < $1.date }) else { throw OwnerResearchError.invalidResponse }
        for item in observations {
            guard let day = item.day, day <= acquiredDay, day >= acquiredDay.addingTimeInterval(-52 * 86_400),
                  (2...6).contains(utc.component(.weekday, from: day)), let amount = item.value, (0...50).contains(amount) else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }
}

/// A source-checked distribution schedule for TSMC’s separate securities.
struct IssuerDividendSchedule: Decodable {
    enum Status: String, Decodable { case checked, stale, unavailable }

    struct Payment: Decodable, Identifiable {
        struct Security: Decodable {
            let currency: String
            let amount: String
            let estimated: Bool
            let recordDate: String
            let paymentDate: String
            var cash: Decimal? {
                guard amount.range(of: #"\A[0-9]{1,3}(\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil else { return nil }
                return Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX"))
            }
        }

        let fiscalYear: Int
        let fiscalQuarter: Int
        let exDividendDate: String
        let announcementUrl: String
        let ads: Security
        let common: Security
        var id: TSMEarningsArchive.Quarter { .init(year: fiscalYear, quarter: fiscalQuarter) }
        var original: URL? {
            guard announcementUrl.range(of: #"\Ahttps://pr\.tsmc\.com/english/news/[0-9]{1,8}\z"#,
                                        options: .regularExpression) != nil else { return nil }
            return URL(string: announcementUrl)
        }

        func valid(checked: Date) -> Bool {
            guard (2000...2099).contains(fiscalYear), (1...4).contains(fiscalQuarter), original != nil,
                  ads.currency == "USD", common.currency == "TWD", !common.estimated,
                  let ex = OwnerFinancialHistory.calendarDay(exDividendDate),
                  let adsCash = ads.cash, adsCash > 0, adsCash <= 100,
                  let ordinaryCash = common.cash, ordinaryCash > 0, ordinaryCash <= 100 else { return false }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            guard let start = calendar.date(from: .init(year: fiscalYear, month: fiscalQuarter * 3 - 2, day: 1)),
                  let next = calendar.date(byAdding: .month, value: 3, to: start),
                  let end = calendar.date(byAdding: .day, value: -1, to: next), end < ex, end <= checked else { return false }
            return [ads, common].allSatisfy { security in
                guard let record = OwnerFinancialHistory.calendarDay(security.recordDate),
                      let payout = OwnerFinancialHistory.calendarDay(security.paymentDate) else { return false }
                return ex <= record && record <= payout && payout.timeIntervalSince(end) <= 365 * 86_400
            }
        }
    }

    static let source = URL(string: "https://investor.tsmc.com/english/latest-dividend")!
    let schemaVersion: String
    let symbol: String
    let cik: String
    let sourceUrl: String
    let status: Status
    let checkedAt: String?
    let sourceSha256: String?
    let payments: [Payment]

    func validate(company: ResearchCompany, now: Date) throws {
        guard schemaVersion == "issuer-dividend-schedule-v1", symbol == "TSM", cik == "0001046179",
              symbol == company.symbol, cik == company.cik, sourceUrl == Self.source.absoluteString else {
            throw OwnerResearchError.invalidResponse
        }
        if status == .unavailable {
            guard payments.isEmpty, checkedAt == nil, sourceSha256 == nil else { throw OwnerResearchError.invalidResponse }
            return
        }
        guard let checkedAt, let checked = OwnerFilingCheckValidator.timestamp(checkedAt),
              checked <= now.addingTimeInterval(300), now.timeIntervalSince(checked) <= 24 * 3600 + 300,
              sourceSha256?.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
              (1...4).contains(payments.count), Set(payments.map(\.id)).count == payments.count,
              payments.allSatisfy({ $0.valid(checked: checked) }) else { throw OwnerResearchError.invalidResponse }
    }
}

/// Supplemental filed TSM interim statements. This receipt stays separate from Company Facts.
struct OwnerTSMQuarterReport: Decodable {
    typealias Period = OwnerReportedRevenuePeriod

    struct Report: Decodable {
        struct DilutedEPS: Decodable {
            let unit: String
            let current: String
            let prior: String
            let sourceSha256: String

            static func amount(_ printed: String) -> Decimal? {
                guard printed.range(of: #"\A(?:0|[1-9][0-9]{0,4})\.[0-9]{2}\z"#, options: .regularExpression) != nil else { return nil }
                return Decimal(string: printed, locale: Locale(identifier: "en_US_POSIX"))
            }
        }

        let accession: String
        let filingUrl: String
        let exhibitUrl: String
        let filedAt: String
        let retrievedAt: String
        let currency: String
        let accountingBasis: String
        let current: Period
        let prior: Period
        let dilutedEps: DilutedEPS?

        var yearOverYear: Decimal? { current.change(from: prior) }

        var verifiedDilutedEPS: OwnerFilingWatch.VerifiedEPS? {
            guard let eps = dilutedEps, eps.unit == "TWD per diluted ordinary share",
                  eps.sourceSha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
                  let currentValue = DilutedEPS.amount(eps.current), let priorValue = DilutedEPS.amount(eps.prior),
                  let exhibit = URL(string: exhibitUrl) else { return nil }
            return .init(current: .init(end: current.periodEnd, amount: currentValue), prior: .init(end: prior.periodEnd, amount: priorValue),
                         currency: currency, exhibit: exhibit)
        }
    }

    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: OwnerFinancialHistory.Availability
    let report: Report?
    private let earlierReports: [Report]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, symbol, cik, status, report, quarterHistory
    }

    private struct HistoryEntry: Decodable {
        let report: Report?
        init(from decoder: Decoder) { report = try? Report(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        symbol = try values.decode(String.self, forKey: .symbol)
        cik = try values.decode(String.self, forKey: .cik)
        status = try values.decode(OwnerFinancialHistory.Availability.self, forKey: .status)
        report = try values.decodeIfPresent(Report.self, forKey: .report)
        var history: [Report] = []
        if var records = try? values.nestedUnkeyedContainer(forKey: .quarterHistory), (records.count ?? 3) <= 2 {
            while !records.isAtEnd {
                if let record = try records.decode(HistoryEntry.self).report { history.append(record) }
            }
        }
        earlierReports = history
    }

    func validate(now: Date = Date()) throws {
        guard schemaVersion == "tsm-quarter-report-v1", symbol == "TSM", cik == "0001046179",
              (status == .available) == (report != nil) else { throw OwnerResearchError.invalidResponse }
        if let report, !Self.verified(report, now: now) { throw OwnerResearchError.invalidResponse }
    }

    func verifiedReports(now: Date = Date()) -> [Report] {
        guard let report, Self.verified(report, now: now) else { return [] }
        let earlier = earlierReports.filter {
            $0.current.periodEnd < report.current.periodEnd && Self.verified($0, now: now)
        }.sorted { ($0.current.periodEnd, $0.filedAt, $0.retrievedAt) > ($1.current.periodEnd, $1.filedAt, $1.retrievedAt) }
        var seen = Set<String>()
        return ([report] + earlier).filter { seen.insert($0.current.periodEnd).inserted }
    }

    func historyPoints(now: Date = Date()) -> [OwnerFinancialHistory.Point] {
        var points: [String: OwnerFinancialHistory.Point] = [:]
        for filing in verifiedReports(now: now) {
            for period in [filing.current, filing.prior] where points[period.periodEnd] == nil {
                points[period.periodEnd] = .init(value: period.value, periodStart: period.periodStart, periodEnd: period.periodEnd,
                                                form: "6-K", filedAt: filing.filedAt, accession: filing.accession, filingUrl: filing.exhibitUrl)
            }
        }
        return points.values.sorted { $0.periodEnd > $1.periodEnd }
    }

    private static func verified(_ report: Report, now: Date) -> Bool {
        let archive = "https://www.sec.gov/Archives/edgar/data/1046179/\(report.accession.replacingOccurrences(of: "-", with: ""))/"
        guard report.accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
              report.filingUrl == archive + report.accession + "-index.htm",
              report.exhibitUrl.hasPrefix(archive),
              report.exhibitUrl.dropFirst(archive.count).range(of: #"\A[A-Za-z0-9][A-Za-z0-9_.-]{0,195}\.html?\z"#, options: .regularExpression) != nil,
              !report.exhibitUrl.dropFirst(archive.count).contains(".."), report.currency == "TWD",
              report.accountingBasis == "Taiwan-endorsed IAS 34",
              let current = Self.periodBounds(report.current), let prior = Self.periodBounds(report.prior),
              let filed = OwnerFinancialHistory.calendarDay(report.filedAt),
              let retrieved = OwnerFilingCheckValidator.timestamp(report.retrievedAt),
              current.end <= filed, filed <= retrieved, retrieved <= now.addingTimeInterval(60),
              Self.calendar.date(byAdding: .year, value: -1, to: current.start) == prior.start,
              Self.calendar.date(byAdding: .year, value: -1, to: current.end) == prior.end,
              report.dilutedEps == nil || report.verifiedDilutedEPS != nil else {
            return false
        }
        return true
    }

    private static func periodBounds(_ period: Period) -> (start: Date, end: Date)? {
        guard period.value.range(of: #"\A[1-9][0-9]{0,20}000\z"#, options: .regularExpression) != nil,
              let start = OwnerFinancialHistory.calendarDay(period.periodStart),
              let end = OwnerFinancialHistory.calendarDay(period.periodEnd),
              let endMonth = calendar.dateComponents([.year, .month], from: end).month,
              [3, 6, 9].contains(endMonth), calendar.component(.day, from: start) == 1,
              let followingMonth = calendar.date(byAdding: .month, value: 3, to: start),
              calendar.date(byAdding: .day, value: -1, to: followingMonth) == end else { return nil }
        return (start, end)
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}

/// The audited annual pair in Anthropic's final SEC prospectus.
struct OwnerANTAnnualReport: Decodable {
    struct Report: Decodable {
        let accession: String
        let originalUrl: String
        let filedAt: String
        let retrievedAt: String
        let currency: String
        let accountingBasis: String
        let current: OwnerReportedRevenuePeriod
        let prior: OwnerReportedRevenuePeriod
    }

    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: OwnerFinancialHistory.Availability
    let report: Report?

    func validate(now: Date = Date()) throws {
        guard schemaVersion == "ant-prospectus-annual-v1", symbol == "ANT", cik == "0002130357",
              (status == .available) == (report != nil) else { throw OwnerResearchError.invalidResponse }
        guard let report else { return }
        let archive = "https://www.sec.gov/Archives/edgar/data/2130357/\(report.accession.replacingOccurrences(of: "-", with: ""))/"
        guard report.accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
              report.originalUrl.hasPrefix(archive),
              report.originalUrl.dropFirst(archive.count).range(of: #"\A[A-Za-z0-9][A-Za-z0-9_.-]{0,195}\.html?\z"#, options: .regularExpression) != nil,
              !report.originalUrl.dropFirst(archive.count).contains(".."), report.currency == "USD", report.accountingBasis == "US GAAP",
              let currentYear = Self.year(report.current), let priorYear = Self.year(report.prior), currentYear == priorYear + 1,
              let currentEnd = OwnerFinancialHistory.calendarDay(report.current.periodEnd),
              let filed = OwnerFinancialHistory.calendarDay(report.filedAt), currentEnd <= filed,
              let retrieved = OwnerFilingCheckValidator.timestamp(report.retrievedAt), filed <= retrieved,
              retrieved <= now.addingTimeInterval(60) else { throw OwnerResearchError.invalidResponse }
    }

    private static func year(_ period: OwnerReportedRevenuePeriod) -> Int? {
        guard period.value.range(of: #"\A[1-9][0-9]{0,23}\z"#, options: .regularExpression) != nil,
              period.periodStart.hasSuffix("-01-01"), period.periodEnd.hasSuffix("-12-31"),
              period.periodStart.prefix(4) == period.periodEnd.prefix(4),
              OwnerFinancialHistory.calendarDay(period.periodStart) != nil,
              OwnerFinancialHistory.calendarDay(period.periodEnd) != nil else { return nil }
        return Int(period.periodEnd.prefix(4))
    }
}

/// Standalone, unaudited quarters from the final SEC prospectus.
struct OwnerProspectusFinancials: Decodable {
    struct Quarter: Decodable, Identifiable {
        let periodStart: String
        let periodEnd: String
        let revenue: String
        let computeAndInfrastructure: String
        let operatingExpenses: String
        let operatingIncome: String
        let convertibleFairValueChange: String
        let otherIncomeExpense: String
        let incomeTax: String
        let netIncome: String
        var id: String { periodEnd }

        func priorYear(in quarters: [Self]) -> Self? {
            guard let year = Int(periodEnd.prefix(4)) else { return nil }
            let earlier = String(year - 1) + periodEnd.dropFirst(4)
            return quarters.first { $0.periodEnd == earlier }
        }

        func validate() throws {
            guard let sales = Self.dollars(revenue), sales > 0,
                  let compute = Self.dollars(computeAndInfrastructure), compute >= 0,
                  let expenses = Self.dollars(operatingExpenses), expenses >= compute,
                  let operations = Self.dollars(operatingIncome), operations == sales - expenses,
                  Self.dollars(convertibleFairValueChange) != nil,
                  let other = Self.dollars(otherIncomeExpense), let tax = Self.dollars(incomeTax), tax >= 0,
                  let profit = Self.dollars(netIncome), profit < 0, profit == operations + other - tax else {
                throw OwnerResearchError.invalidResponse
            }
        }

        static func dollars(_ text: String) -> Int64? {
            guard text.range(of: #"\A(?:0|-?[1-9][0-9]{0,8}000000)\z"#, options: .regularExpression) != nil else { return nil }
            return Int64(text)
        }
    }

    struct Report: Decodable {
        let accession: String
        let originalUrl: String
        let filedAt: String
        let retrievedAt: String
        let sourceSha256: String
        let currency: String
        let accountingBasis: String
        let scope: String
        let auditStatus: String
        let quarterly: [Quarter]
    }

    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: OwnerFinancialHistory.Availability
    let report: Report?

    func validate(now: Date = .now) throws {
        guard schemaVersion == "sec-prospectus-financials-v1", symbol == "ANT", cik == "0002130357",
              (status == .available) == (report != nil) else { throw OwnerResearchError.invalidResponse }
        guard let report else { return }
        let root = "https://www.sec.gov/Archives/edgar/data/2130357/\(report.accession.replacingOccurrences(of: "-", with: ""))/"
        let filename = report.originalUrl.dropFirst(root.count)
        let dates = ["2025-01-01", "2025-04-01", "2025-07-01", "2025-10-01", "2026-01-01", "2026-04-01", "2026-07-01"]
        let ends = ["2025-03-31", "2025-06-30", "2025-09-30", "2025-12-31", "2026-03-31", "2026-06-30", "2026-09-30"]
        guard report.accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
              report.originalUrl.hasPrefix(root), !filename.contains(".."),
              filename.range(of: #"\A[A-Za-z0-9][A-Za-z0-9_.-]{0,195}\.html?\z"#, options: .regularExpression) != nil,
              report.sourceSha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
              report.currency == "USD", report.accountingBasis == "US GAAP", report.scope == "consolidated",
              report.auditStatus == "unaudited", report.quarterly.map(\.periodStart) == dates,
              report.quarterly.map(\.periodEnd) == ends, report.filedAt > "2026-09-30",
              let filed = OwnerFinancialHistory.calendarDay(report.filedAt),
              let retrieved = OwnerFilingCheckValidator.timestamp(report.retrievedAt), filed <= retrieved,
              retrieved <= now.addingTimeInterval(60) else { throw OwnerResearchError.invalidResponse }
        for quarter in report.quarterly { try quarter.validate() }
    }
}
