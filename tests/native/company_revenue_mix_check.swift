import Foundation

/// Authored-byte checks for Amazon, Meta and Microsoft revenue breakdowns (CLAUDE-86): exact original
/// reports, periods, USD and component keys; proportion and same-category growth; older responses; and
/// Microsoft's two segment vocabularies kept apart. Offline; no SEC or provider request is made.
final class RevenueMixStubProtocol: URLProtocol {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main enum CompanyRevenueMixCheck {
    typealias Mix = OwnerFinancialHistory.RevenueMix
    static let amazon = ResearchCompany(symbol: "AMZN", name: "Amazon", cik: "0001018724")
    static let meta = ResearchCompany(symbol: "META", name: "Meta Platforms", cik: "0001326801")
    static let microsoft = ResearchCompany(symbol: "MSFT", name: "Microsoft", cik: "0000789019")
    static let checkedAt = "2026-11-23T16:00:00Z"

    static func history(_ company: ResearchCompany, annual: [String: Any]? = nil, quarterly: [String: Any]? = nil) -> [String: Any] {
        var object: [String: Any] = [
            "schema_version": "financial-history-v1", "symbol": company.symbol, "cik": company.cik, "status": "unavailable",
            "source_url": "https://data.sec.gov/api/xbrl/companyfacts/CIK\(company.cik).json", "retrieved_at": checkedAt,
            "metrics": OwnerFinancialHistory.Metric.ID.core.map { metric in
                ["id": metric.rawValue, "label": metric.label, "status": "unavailable", "accounting_basis": NSNull(),
                 "taxonomy": NSNull(), "concept": NSNull(), "unit": NSNull(), "annual": [], "quarterly": []] as [String: Any]
            },
        ]
        if let annual { object["annual_revenue_mix"] = annual }
        if let quarterly { object["quarterly_revenue_mix"] = quarterly }
        return object
    }

    static func validated(_ object: [String: Any], _ company: ResearchCompany) throws -> OwnerFinancialHistory {
        let decoded = try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: JSONSerialization.data(withJSONObject: object))
        try decoded.validate(for: company, now: ISO8601DateFormatter().date(from: checkedAt)!)
        return decoded
    }

    static func rejected(_ object: [String: Any], _ company: ResearchCompany) -> Bool {
        guard let decoded = try? ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: JSONSerialization.data(withJSONObject: object)) else { return true }
        return (try? decoded.validate(for: company, now: ISO8601DateFormatter().date(from: checkedAt)!)) == nil
    }

    static func period(_ year: Int, _ start: String, _ end: String, _ components: [String: Int64]) -> [String: Any] {
        ["fiscal_year": year, "period_start": start, "period_end": end,
         "total": String(components.values.reduce(0, +)), "components": components.mapValues { String($0) }]
    }

    static func report(_ kind: String, cik: String, accession: String, file: String, filed: String,
                       periods: [[String: Any]], quarter: Int? = nil) -> [String: Any] {
        var value: [String: Any] = [
            "kind": kind, "accession": accession, "filed_at": filed, "retrieved_at": checkedAt, "unit": "USD", "periods": periods,
            "source_url": "https://www.sec.gov/Archives/edgar/data/\(UInt64(cik)!)/\(accession.replacingOccurrences(of: "-", with: ""))/\(file)",
        ]
        if let quarter { value["fiscal_quarter"] = quarter }
        return value
    }

    static func amazonYear(_ year: Int, scale: Int64) -> [String: Any] {
        period(year, "\(year)-01-01", "\(year)-12-31", [
            "online_stores": 240_000_000_000 * scale / 10, "physical_stores": 22_000_000_000 * scale / 10,
            "seller_services": 160_000_000_000 * scale / 10, "advertising_services": 66_000_000_000 * scale / 10,
            "subscription_services": 47_000_000_000 * scale / 10, "aws": 120_000_000_000 * scale / 10,
            "other_sales": 6_000_000_000 * scale / 10,
        ])
    }

    // Q3 FY2026: total $201.944B and AWS $45.984B, as stated in the task; the other lines are authored to reconcile.
    static let amazonQ3: [String: Any] = period(2026, "2026-07-01", "2026-09-30", [
        "online_stores": 66_000_000_000, "physical_stores": 5_800_000_000, "seller_services": 44_000_000_000,
        "advertising_services": 19_000_000_000, "subscription_services": 13_500_000_000, "aws": 45_984_000_000,
        "other_sales": 7_660_000_000,
    ])
    static let amazonPriorQ3: [String: Any] = period(2025, "2025-07-01", "2025-09-30", [
        "online_stores": 61_000_000_000, "physical_stores": 5_500_000_000, "seller_services": 40_000_000_000,
        "advertising_services": 17_000_000_000, "subscription_services": 12_500_000_000, "aws": 33_000_000_000,
        "other_sales": 1_000_000_000,
    ])
    static let amazonAnnual = report("amazon_sales_categories", cik: amazon.cik, accession: "0001018724-26-000004", file: "amzn-20251231.htm",
                                     filed: "2026-02-06", periods: [amazonYear(2025, scale: 12), amazonYear(2024, scale: 11), amazonYear(2023, scale: 10)])
    static let amazonQuarter = report("amazon_sales_categories", cik: amazon.cik, accession: "0001018724-26-000040", file: "amzn-20260930.htm",
                                      filed: "2026-10-30", periods: [amazonQ3, amazonPriorQ3], quarter: 3)

    static let metaAnnual = report("meta_business_segments", cik: meta.cik, accession: "0001628280-26-003942", file: "meta-20251231.htm", filed: "2026-01-29", periods: [
        period(2025, "2025-01-01", "2025-12-31", ["family_of_apps": 196_000_000_000, "reality_labs": 2_200_000_000]),
        period(2024, "2024-01-01", "2024-12-31", ["family_of_apps": 162_000_000_000, "reality_labs": 2_100_000_000]),
        period(2023, "2023-01-01", "2023-12-31", ["family_of_apps": 133_000_000_000, "reality_labs": 1_900_000_000]),
    ])
    // Q3 FY2026 total $64.601B, as stated in the task.
    static let metaQuarter = report("meta_business_segments", cik: meta.cik, accession: "0001628280-26-066773", file: "meta-20260930.htm", filed: "2026-10-22", periods: [
        period(2026, "2026-07-01", "2026-09-30", ["family_of_apps": 64_131_000_000, "reality_labs": 470_000_000]),
        period(2025, "2025-07-01", "2025-09-30", ["family_of_apps": 50_770_000_000, "reality_labs": 470_000_000]),
    ], quarter: 3)

    static let microsoftAnnual = report("microsoft_fy2026_segments", cik: microsoft.cik, accession: "0001193125-26-323660", file: "msft-20260630.htm", filed: "2026-07-29", periods: [
        period(2026, "2025-07-01", "2026-06-30", ["productivity_and_business_processes": 140_000_000_000, "intelligent_cloud": 125_000_000_000, "more_personal_computing": 55_000_000_000]),
        period(2025, "2024-07-01", "2025-06-30", ["productivity_and_business_processes": 120_000_000_000, "intelligent_cloud": 105_000_000_000, "more_personal_computing": 56_000_000_000]),
        period(2024, "2023-07-01", "2024-06-30", ["productivity_and_business_processes": 77_000_000_000, "intelligent_cloud": 105_000_000_000, "more_personal_computing": 63_000_000_000]),
    ])
    // Q1 FY2027 Agents and Infra $76.795B and Devices and Consumer $15.484B, with the restated prior-year quarter.
    static let microsoftQuarter = report("microsoft_fy2027_segments", cik: microsoft.cik, accession: "0001193125-26-436133", file: "msft-20260930.htm", filed: "2026-10-28", periods: [
        period(2027, "2026-07-01", "2026-09-30", ["agents_and_infra": 76_795_000_000, "devices_and_consumer": 15_484_000_000]),
        period(2026, "2025-07-01", "2025-09-30", ["agents_and_infra": 62_000_000_000, "devices_and_consumer": 15_600_000_000]),
    ], quarter: 1)

    static func with(_ base: [String: Any], _ change: [String: Any]) -> [String: Any] { base.merging(change) { _, new in new } }

    @MainActor static func main() async throws {
        // MARK: All six reports validate, with their exact identities.
        for company in [amazon, meta, microsoft] { precondition(Mix.supports(cik: company.cik), "About shows the revenue CTA for \(company.symbol)") }
        let amzn = try validated(history(amazon, annual: amazonAnnual, quarterly: amazonQuarter), amazon)
        let fb = try validated(history(meta, annual: metaAnnual, quarterly: metaQuarter), meta)
        let ms = try validated(history(microsoft, annual: microsoftAnnual, quarterly: microsoftQuarter), microsoft)
        let reports: [(Mix?, Mix.Kind, String, Int?, String)] = [
            (amzn.annualRevenueMix, .amazonCategories, "https://www.sec.gov/Archives/edgar/data/1018724/000101872426000004/amzn-20251231.htm", nil, "Original 10-K revenue breakdown"),
            (amzn.quarterlyRevenueMix, .amazonCategories, "https://www.sec.gov/Archives/edgar/data/1018724/000101872426000040/amzn-20260930.htm", 3, "Original 10-Q revenue breakdown"),
            (fb.annualRevenueMix, .metaSegments, "https://www.sec.gov/Archives/edgar/data/1326801/000162828026003942/meta-20251231.htm", nil, "Original 10-K revenue breakdown"),
            (fb.quarterlyRevenueMix, .metaSegments, "https://www.sec.gov/Archives/edgar/data/1326801/000162828026066773/meta-20260930.htm", 3, "Original 10-Q revenue breakdown"),
            (ms.annualRevenueMix, .microsoftFY2026, "https://www.sec.gov/Archives/edgar/data/789019/000119312526323660/msft-20260630.htm", nil, "Original 10-K revenue breakdown"),
            (ms.quarterlyRevenueMix, .microsoftFY2027, "https://www.sec.gov/Archives/edgar/data/789019/000119312526436133/msft-20260930.htm", 1, "Original 10-Q revenue breakdown"),
        ]
        for (mix, kind, url, quarter, title) in reports {
            precondition(mix?.kind == kind && mix?.sourceUrl == url && mix?.fiscalQuarter == quarter && mix?.unit == "USD" && mix?.sourceTitle == title, url)
        }

        // MARK: Labels as filed, proportion and same-category growth.
        precondition(Mix.Kind.amazonCategories.components.map(\.label) == ["Online stores", "Physical stores", "Third-party seller services",
            "Advertising services", "Subscription services", "Amazon Web Services (AWS)", "Other"])
        precondition(Mix.Kind.metaSegments.components.map(\.label) == ["Family of Apps", "Reality Labs"])
        precondition(Mix.Kind.microsoftFY2026.components.map(\.label) == ["Productivity and Business Processes", "Intelligent Cloud", "More Personal Computing"])
        precondition(Mix.Kind.microsoftFY2027.components.map(\.label) == ["Agents and Infra", "Devices and Consumer"])
        let amazonQ = amzn.quarterlyRevenueMix!
        let latest = amazonQ.periods[0]
        precondition(latest.revenue == 201_944_000_000 && latest.value(.aws) == 45_984_000_000)
        precondition(latest.value(.aws)! / latest.revenue! == Decimal(45_984) / Decimal(201_944), "AWS share of the latest quarter")
        precondition(amazonQ.growth(for: .aws, period: latest) == Decimal(12_984) / Decimal(33_000), "AWS growth against the prior-year quarter in the same 10-Q")
        precondition(amazonQ.growth(for: .aws, period: amazonQ.periods[1]) == nil, "no earlier quarter in this report")
        precondition(fb.quarterlyRevenueMix!.periods[0].revenue == 64_601_000_000)
        precondition(fb.quarterlyRevenueMix!.growth(for: .realityLabs, period: fb.quarterlyRevenueMix!.periods[0]) == 0)
        let msQ = ms.quarterlyRevenueMix!
        precondition(msQ.periods[0].value(.agentsAndInfra) == 76_795_000_000 && msQ.periods[0].value(.devicesAndConsumer) == 15_484_000_000
                     && msQ.periods[0].revenue == 92_279_000_000)
        precondition(msQ.growth(for: .agentsAndInfra, period: msQ.periods[0]) == Decimal(14_795) / Decimal(62_000), "against the restated quarter")
        let productFile = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/MSFT-quarter-products.json"))
        let product = try ResearchJSON.decoder.decode(Mix.self, from: productFile)
        let productReadAt = ISO8601DateFormatter().date(from: "2026-11-24T00:00:00Z")!
        try product.validateMicrosoftProducts(now: productReadAt)
        precondition(product.kind == .microsoftProducts && product.accession == msQ.accession && product.sourceUrl == msQ.sourceUrl)
        precondition(product.periods.map(\.revenue) == [92_279_000_000, 77_673_000_000])
        precondition(product.periods.map { $0.value(.azure) } == [33_165_000_000, 22_384_000_000])
        precondition(product.periods.map { $0.value(.microsoft365Cloud) } == [27_778_000_000, 23_694_000_000])
        precondition(product.growth(for: .azure, period: product.periods[0]) == Decimal(10_781) / Decimal(22_384))
        precondition(product.largestPlatformIncrease(for: product.periods[0])?.component == .azure)
        precondition((try? product.validate(cik: microsoft.cik, quarterly: true, now: productReadAt)) == nil)
        precondition((try? msQ.validateMicrosoftProducts(now: productReadAt)) == nil)

        let appleFile = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/AAPL.json"))
        let apple = try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: appleFile)
        let regionalFile = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/AAPL-geography.json"))
        let regions = try ResearchJSON.decoder.decode(IncludedListedRevenueMix.Reports.self, from: regionalFile)
        let regionalReadAt = ISO8601DateFormatter().date(from: "2026-11-25T20:00:00Z")!
        for (region, products, quarterly) in [(regions.quarterly!, apple.quarterlyRevenueMix!, true),
                                              (regions.annual!, apple.annualRevenueMix!, false)] {
            let verified = IncludedFinancialHistory.verifiedAppleGeography(region, matching: products, now: regionalReadAt)!
            precondition(verified.sourceUrl == products.sourceUrl && verified.sourceTitle == products.sourceTitle)
            precondition(verified.periods.map(\.revenue) == products.periods.map(\.revenue))
            precondition((try? verified.validate(cik: apple.cik, quarterly: quarterly, now: regionalReadAt)) == nil)
            precondition(IncludedFinancialHistory.verifiedAppleGeography(region, matching: msQ, now: regionalReadAt) == nil)
            var altered = region
            altered.sourceSha256 = String(repeating: "f", count: 64)
            precondition(IncludedFinancialHistory.verifiedAppleGeography(altered, matching: products, now: regionalReadAt) == nil)
        }
        let quarterlyRegions = regions.quarterly!
        let annualRegions = regions.annual!
        precondition(quarterlyRegions.periods.map { $0.value(.greaterChina) } == [17_539_000_000, 14_493_000_000])
        precondition(annualRegions.periods.map { $0.value(.greaterChina) } == [82_378_000_000, 64_377_000_000, 66_952_000_000])
        precondition(quarterlyRegions.growth(for: .greaterChina, period: quarterlyRegions.periods[0]) == Decimal(3_046) / Decimal(14_493))
        precondition(annualRegions.largestPlatformIncrease(for: annualRegions.periods[0])?.component == .americas)
        let regionsByGrowth = quarterlyRegions.growthContributions(for: quarterlyRegions.periods[0])
        precondition(regionsByGrowth.first?.component == .americas && regionsByGrowth.first?.difference == 4_488_000_000)
        precondition(regionsByGrowth.last?.component == .japan && regionsByGrowth.last?.difference == -96_000_000)
        precondition(regionsByGrowth.reduce(0) { $0 + $1.difference } == 12_011_000_000)
        precondition(quarterlyRegions.growthContributions(for: quarterlyRegions.periods[1]).isEmpty)
        let nvidiaData = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/NVDA.json"))
        let nvidia = try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: nvidiaData).quarterlyRevenueMix!
        let nvidiaDrivers = nvidia.growthContributions(for: nvidia.periods[0])
        precondition(Set(nvidiaDrivers.map(\.component)) == [.dataCenter, .edgeComputing])
        precondition(nvidiaDrivers.reduce(0) { $0 + $1.difference } == nvidia.periods[0].revenue! - nvidia.periods[1].revenue!)
        let profitFile = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/AAPL-profitability.json"))
        let profits = try ResearchJSON.decoder.decode([String: AppleProfitability].self, from: profitFile)
        let annualProfit = profits["annual"]!.verified(productMix: apple.annualRevenueMix!, sourceReport: annualRegions)!
        let quarterProfit = profits["quarterly"]!.verified(productMix: apple.quarterlyRevenueMix!, sourceReport: quarterlyRegions)!
        precondition(annualProfit[0].products.profit == 139_659_000_000 && annualProfit[0].services.profit == 93_943_000_000)
        precondition(annualProfit[0].shareOfProfit == Decimal(93_943) / Decimal(233_602))
        precondition(quarterProfit[0].products.profit == 30_840_000_000 && quarterProfit[0].services.profit == 23_980_000_000)
        precondition(quarterProfit[0].services.margin == Decimal(23_980) / Decimal(31_573))
        precondition(profits["annual"]!.verified(productMix: apple.quarterlyRevenueMix!, sourceReport: annualRegions) == nil)
        let alteredProfit = try ResearchJSON.decoder.decode([String: AppleProfitability].self, from: Data(
            String(decoding: profitFile, as: UTF8.self).replacingOccurrences(of: "29358000000", with: "29357000000").utf8))
        precondition(alteredProfit["annual"]!.verified(productMix: apple.annualRevenueMix!, sourceReport: annualRegions) == nil)

        // MARK: Older periods remain readable and growth stays inside one report.
        let amazonYears = amzn.annualRevenueMix!
        precondition(amazonYears.periods.map(\.fiscalYear) == [2025, 2024, 2023] && amazonYears.periods.map(\.periodEnd) == ["2025-12-31", "2024-12-31", "2023-12-31"])
        precondition(amazonYears.growth(for: .aws, period: amazonYears.periods[1]) == Decimal(1) / Decimal(10))
        precondition(amazonYears.growth(for: .aws, period: amazonYears.periods[2]) == nil)
        let msYears = ms.annualRevenueMix!
        precondition(msYears.periods.count == 3 && msYears.growth(for: .intelligentCloud, period: msYears.periods[2]) == nil)
        // No growth across Microsoft's restructuring: neither view holds the other structure's segments.
        precondition(msYears.growth(for: .agentsAndInfra, period: msYears.periods[0]) == nil && msYears.periods[0].value(.agentsAndInfra) == nil)
        precondition(msQ.growth(for: .intelligentCloud, period: msQ.periods[0]) == nil && msQ.periods[0].value(.intelligentCloud) == nil)
        precondition(Mix.Kind.microsoftFY2026.basisNote?.contains("FY2026") == true && Mix.Kind.microsoftFY2027.basisNote?.contains("Q1 FY2027 10-Q") == true
                     && Mix.Kind.amazonCategories.basisNote == nil && Mix.Kind.metaSegments.basisNote == nil)

        // MARK: Older responses without the optional fields are still usable.
        for company in [amazon, meta, microsoft] {
            let old = try validated(history(company), company)
            precondition(old.annualRevenueMix == nil && old.quarterlyRevenueMix == nil)
        }
        let annualOnly = try validated(history(microsoft, annual: microsoftAnnual), microsoft)
        precondition(annualOnly.annualRevenueMix != nil && annualOnly.quarterlyRevenueMix == nil)

        // MARK: Microsoft's vocabularies can't be interchanged.
        let fy2026Components = (microsoftAnnual["periods"] as! [[String: Any]])[0]["components"]!
        let fy2027Period = (microsoftQuarter["periods"] as! [[String: Any]])[0]
        let interchanged: [(String, [String: Any])] = [
            ("FY2026 kind on the Q1 FY2027 report", history(microsoft, quarterly: with(microsoftQuarter, ["kind": "microsoft_fy2026_segments"]))),
            ("FY2027 kind on the annual report", history(microsoft, annual: with(microsoftAnnual, ["kind": "microsoft_fy2027_segments"]))),
            ("annual segments in the quarter", history(microsoft, quarterly: with(microsoftQuarter, ["periods": [with(fy2027Period, ["components": fy2026Components])]]))),
            ("quarter segments in the annual", history(microsoft, annual: with(microsoftAnnual, ["periods": [with((microsoftAnnual["periods"] as! [[String: Any]])[0], ["components": fy2027Period["components"]!, "total": fy2027Period["total"]!])]]))),
            ("annual report as quarterly", history(microsoft, quarterly: microsoftAnnual)),
            ("quarterly report as annual", history(microsoft, annual: microsoftQuarter)),
            ("Q1 labelled Q3", history(microsoft, quarterly: with(microsoftQuarter, ["fiscal_quarter": 3]))),
            ("annual dates in the quarter", history(microsoft, quarterly: with(microsoftQuarter, ["periods": microsoftAnnual["periods"]!]))),
        ]
        for (name, object) in interchanged { precondition(rejected(object, microsoft), "Microsoft vocabulary interchanged: \(name)") }

        // MARK: Exact identities: no merging across issuer, report or cadence.
        let wrongTotal = with(amazonQ3, ["total": "201944000001"])
        let missingKey = with(amazonQ3, ["components": (amazonQ3["components"] as! [String: String]).filter { $0.key != "other_sales" }])
        let extraKey = with(amazonQ3, ["components": (amazonQ3["components"] as! [String: String]).merging(["services": "0"]) { _, new in new }])
        let negative = with(amazonQ3, ["components": (amazonQ3["components"] as! [String: String]).merging(["other_sales": "-7660000000", "aws": "61304000000"]) { _, new in new }])
        let identity: [(String, [String: Any], ResearchCompany)] = [
            ("Amazon categories under Meta", history(meta, annual: amazonAnnual), meta),
            ("Meta report under Amazon", history(amazon, quarterly: metaQuarter), amazon),
            ("Meta kind on Amazon's report", history(amazon, annual: with(amazonAnnual, ["kind": "meta_business_segments"])), amazon),
            ("another accession", history(amazon, quarterly: with(amazonQuarter, ["accession": "0001018724-26-000041"])), amazon),
            ("another filed date", history(amazon, quarterly: with(amazonQuarter, ["filed_at": "2026-10-31"])), amazon),
            ("another document", history(amazon, quarterly: with(amazonQuarter, ["source_url": "https://www.sec.gov/Archives/edgar/data/1018724/000101872426000040/amzn-20260930x10q.htm"])), amazon),
            ("foreign host", history(meta, annual: with(metaAnnual, ["source_url": "https://sec.gov.example/meta-20251231.htm"])), meta),
            ("another currency", history(meta, annual: with(metaAnnual, ["unit": "EUR"])), meta),
            ("annual cadence for the quarter", history(amazon, quarterly: with(amazonQuarter, ["fiscal_quarter": NSNull()])), amazon),
            ("unreconciled total", history(amazon, quarterly: with(amazonQuarter, ["periods": [wrongTotal, amazonPriorQ3]])), amazon),
            ("missing category", history(amazon, quarterly: with(amazonQuarter, ["periods": [missingKey, amazonPriorQ3]])), amazon),
            ("extra category", history(amazon, quarterly: with(amazonQuarter, ["periods": [extraKey, amazonPriorQ3]])), amazon),
            ("negative category", history(amazon, quarterly: with(amazonQuarter, ["periods": [negative, amazonPriorQ3]])), amazon),
            ("unordered periods", history(meta, annual: with(metaAnnual, ["periods": Array((metaAnnual["periods"] as! [[String: Any]]).reversed())])), meta),
            ("unfiled period", history(meta, quarterly: with(metaQuarter, ["periods": [period(2026, "2026-04-01", "2026-06-30", ["family_of_apps": 1, "reality_labs": 1])]])), meta),
            ("retrieved before filing", history(meta, quarterly: with(metaQuarter, ["retrieved_at": "2026-10-21T00:00:00Z"])), meta),
        ]
        for (name, object, company) in identity { precondition(rejected(object, company), "accepted: \(name)") }

        // MARK: Financials capability headers: both, on the real request.
        precondition(OwnerResearchAPIClient.financialsHeaders["Kea-Revenue-Breakdown"] == "2"
                     && OwnerResearchAPIClient.financialsHeaders["Kea-Company-Revenue-Mix"] == "3")
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "f", count: 64),
                                                session: OwnerResearchTransport.makeSession(protocolClasses: [RevenueMixStubProtocol.self]))
        // The client validates with the device clock, so this older response (no breakdowns) is retrieved well before now.
        RevenueMixStubProtocol.body = try JSONSerialization.data(withJSONObject: with(history(amazon), ["retrieved_at": "2026-01-02T00:00:00Z"]))
        let older = try await client.financialHistory(company: amazon)
        precondition(older.annualRevenueMix == nil && older.quarterlyRevenueMix == nil)
        let request = RevenueMixStubProtocol.requests.last!
        precondition(request.value(forHTTPHeaderField: "Kea-Revenue-Breakdown") == "2"
                     && request.value(forHTTPHeaderField: "Kea-Company-Revenue-Mix") == "3"
                     && request.value(forHTTPHeaderField: "Kea-Earnings-Archive") == "2"
                     && request.value(forHTTPHeaderField: "Kea-Financial-History") == "2"
                     && request.url?.path == "/owner/v1/financials" && request.url?.query == "symbol=AMZN")

        let bundled = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/Listed-revenue-mix.json"))
        let analog = SECListing(symbol: "ADI", name: "Analog Devices", cik: "0000006281", exchange: "Nasdaq")
        let sourceDay = ISO8601DateFormatter().date(from: "2026-11-24T16:00:00Z")!
        let analogReports = IncludedListedRevenueMix.verified(bundled, for: analog, now: sourceDay)!
        let quarter = analogReports.quarterly!
        let year = analogReports.annual!
        precondition(quarter.kind == .analogDevicesMarkets && quarter.fiscalQuarter == 4 && year.fiscalQuarter == nil)
        precondition(quarter.sourceTitle == "Original earnings exhibit" && year.sourceTitle == quarter.sourceTitle)
        precondition(quarter.periods.first?.revenue == 4_373_420_000 && year.periods.first?.revenue == 15_179_047_000)
        precondition(quarter.periods.first?.value(.industrial) == 2_193_592_000)
        precondition(quarter.growth(for: .communications, period: quarter.periods[0]).map { $0 > Decimal(80) / 100 } == true)
        precondition(quarter.sourceSha256 == year.sourceSha256 && quarter.sourceUrl == year.sourceUrl)

        let hpe = SECListing(symbol: "HPE", name: "Hewlett Packard Enterprise", cik: "0001645590", exchange: "NYSE")
        let hpeReports = IncludedListedRevenueMix.verified(bundled, for: hpe, now: sourceDay)!
        let hpeQuarter = hpeReports.quarterly!
        let hpeYear = hpeReports.annual!
        precondition(hpeQuarter.kind == .hpeSegments && hpeQuarter.fiscalQuarter == 4 && hpeYear.fiscalQuarter == nil)
        precondition(hpeQuarter.periods.map(\.revenue) == [14_547_000_000, 9_679_000_000])
        precondition(hpeYear.periods.map(\.revenue) == [46_739_000_000, 34_296_000_000])
        precondition(hpeQuarter.largestPlatformIncrease(for: hpeQuarter.periods[0])?.component == .cloudAndAI)
        precondition(hpeQuarter.largestPlatformIncrease(for: hpeQuarter.periods[0])?.value == 4_581_000_000)
        precondition(hpeYear.sourceSha256 == hpeQuarter.sourceSha256 && hpeQuarter.sourceTitle == "Original earnings exhibit")
        let wrongListing = SECListing(symbol: hpe.symbol, name: hpe.name, cik: hpe.cik, exchange: "Nasdaq")
        precondition(IncludedListedRevenueMix.verified(bundled, for: wrongListing, now: sourceDay) == nil)
        let wrongAmount = Data(String(decoding: bundled, as: UTF8.self).replacingOccurrences(of: "11257000000", with: "11257000001").utf8)
        precondition(IncludedListedRevenueMix.verified(wrongAmount, for: hpe, now: sourceDay)?.quarterly == nil)

        let asml = SECListing(symbol: "ASML", name: "ASML Holding", cik: "0000937966", exchange: "Nasdaq")
        let asmlReports = IncludedListedRevenueMix.verified(bundled, for: asml, now: sourceDay)!
        precondition(asmlReports.quarterly?.unit == "EUR" && asmlReports.annual?.unit == "EUR")
        precondition(asmlReports.quarterly?.periods[0].value(.systemSales) == 8_373_200_000)
        precondition(asmlReports.annual?.periods[0].value(.serviceAndUpgrades) == 8_193_000_000)
        precondition(asmlReports.quarterly?.sourceUrl.hasSuffix("/financial_statementsxusx.htm") == true)
        precondition(asmlReports.annual?.sourceUrl.hasSuffix("/financialstatementsusgaa.htm") == true)
        let spotify = SECListing(symbol: "SPOT", name: "Spotify", cik: "0001639920", exchange: "NYSE")
        let spotifyReports = IncludedListedRevenueMix.verified(bundled, for: spotify, now: sourceDay)!
        precondition(spotifyReports.annual == nil && spotifyReports.quarterly?.unit == "EUR")
        precondition(spotifyReports.quarterly?.periods.map { $0.value(.premium) } == [4_487_000_000, 3_835_000_000])
        precondition(spotifyReports.quarterly?.periods[0].value(.adSupported) == 482_000_000)
        precondition(spotifyReports.quarterly?.kind.basisNote?.contains("reclassifies") == true)
        let wrongCurrency = Data(String(decoding: bundled, as: UTF8.self).replacingOccurrences(of: "\"EUR\"", with: "\"USD\"").utf8)
        precondition(IncludedListedRevenueMix.verified(wrongCurrency, for: spotify, now: sourceDay) == nil)

        let later = ISO8601DateFormatter().date(from: "2026-11-24T21:00:00Z")!
        let arista = SECListing(symbol: "ANET", name: "Arista Networks", cik: "0001596532", exchange: "NYSE")
        let aristaReports = IncludedListedRevenueMix.verified(bundled, for: arista, now: later)!
        let aristaQuarter = aristaReports.quarterly!
        precondition(aristaQuarter.periods.map(\.revenue) == [3_657_600_000, 2_308_300_000])
        precondition(aristaQuarter.periods[0].value(.products) == 3_190_000_000)
        precondition(aristaQuarter.largestPlatformIncrease(for: aristaQuarter.periods[0])?.value == 1_278_300_000)
        precondition(aristaReports.annual?.periods[0].value(.services) == 1_428_800_000)
        let marvell = SECListing(symbol: "MRVL", name: "Marvell Technology", cik: "0001835632", exchange: "Nasdaq")
        let marvellReports = IncludedListedRevenueMix.verified(bundled, for: marvell, now: later)!
        let marvellQuarter = marvellReports.quarterly!
        precondition(marvellQuarter.periods.map(\.revenue) == [2_739_300_000, 2_006_100_000])
        precondition(marvellQuarter.periods[0].value(.dataCenter) == 2_171_500_000)
        precondition(marvellQuarter.largestPlatformIncrease(for: marvellQuarter.periods[0])?.value == 681_000_000)
        precondition(marvellReports.annual?.periods.map { $0.value(.communicationsAndOther) } == [2_094_300_000, 1_603_100_000, 3_291_000_000])
        let swappedSource = Data(String(decoding: bundled, as: UTF8.self).replacingOccurrences(of: "mrvl-20260801.htm", with: "anet-20260930.htm").utf8)
        precondition(IncludedListedRevenueMix.verified(swappedSource, for: marvell, now: later)?.quarterly == nil)
        let arm = SECListing(symbol: "ARM", name: "Arm Holdings", cik: "0001973239", exchange: "Nasdaq")
        let armReports = IncludedListedRevenueMix.verified(bundled, for: arm, now: later)!
        let armQuarter = armReports.quarterly!
        precondition(armQuarter.fiscalQuarter == 2 && armQuarter.periods.map(\.revenue) == [1_443_000_000, 1_135_000_000])
        precondition(armQuarter.periods[0].value(.licenseAndOther) == 773_000_000 && armQuarter.periods[0].value(.royalties) == 670_000_000)
        precondition(armQuarter.sourceTitle == "Original Form 6-K revenue note" && armReports.annual?.sourceTitle == "Original Form 20-F revenue note")
        let celestica = SECListing(symbol: "CLS", name: "Celestica", cik: "0001030894", exchange: "NYSE")
        let celesticaReports = IncludedListedRevenueMix.verified(bundled, for: celestica, now: later)!
        let celesticaQuarter = celesticaReports.quarterly!
        precondition(celesticaQuarter.periods.map(\.revenue) == [5_829_700_000, 3_194_000_000])
        precondition(celesticaQuarter.periods[0].value(.connectivityAndCloud) == 4_872_300_000)
        precondition(celesticaReports.annual?.periods[0].value(.advancedTechnology) == 3_202_400_000)

        print("Company revenue mix passed the verified reports, currency, request headers and identity rejections.")
    }
}
