import Foundation

// Authored contract values only. This check neither creates a brief nor calls the SEC.
@main struct OwnerFinancialHistoryCheck {
    static let company = ResearchCompany(symbol: "TSM", name: "TSMC", cik: "0001046179")
    static let attempt = "2026-07-01T12:00:00Z"

    static func point(_ value: String, start: String, end: String, filed: String, form: String) -> [String: String] {
        let accession = "0001046179-26-000002"
        return ["value": value, "period_start": start, "period_end": end, "filed_at": filed, "form": form,
                "accession": accession, "filing_url": "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000002/\(accession)-index.html"]
    }

    static func response(currency: String = "TWD", prior: String = "100.20", priorEnd: String = "2024-12-31") -> [String: Any] {
        let current = point("130.26", start: "2025-01-01", end: "2025-12-31", filed: "2026-04-27", form: "20-F")
        let previous = point(prior, start: "2024-01-01", end: priorEnd, filed: "2026-04-27", form: "20-F")
        let metrics: [[String: Any]] = OwnerFinancialHistory.Metric.ID.core.map { metric in
            let available = metric == .revenue
            return ["id": metric.rawValue, "label": metric.label, "status": available ? "available" : "unavailable",
                    "accounting_basis": available ? "IFRS" : NSNull(), "taxonomy": available ? "ifrs-full" : NSNull(),
                    "concept": available ? "Revenue" : NSNull(), "unit": available ? currency : NSNull(),
                    "annual": available ? [current, previous] : [], "quarterly": []]
        }
        return ["schema_version": "financial-history-v1", "symbol": "TSM", "cik": company.cik, "status": "available",
                "source_url": "https://data.sec.gov/api/xbrl/companyfacts/CIK\(company.cik).json", "retrieved_at": attempt, "metrics": metrics]
    }

    static func validated(_ object: [String: Any], issuer: ResearchCompany = company,
                          depth: FinancialHistoryDepth = .recent, checkedAt: String = attempt) throws -> OwnerFinancialHistory {
        let history = try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: JSONSerialization.data(withJSONObject: object))
        try history.validate(for: issuer, now: ISO8601DateFormatter().date(from: checkedAt)!, depth: depth)
        return history
    }

    static func mustReject(_ object: [String: Any], issuer: ResearchCompany = company,
                           depth: FinancialHistoryDepth = .recent, checkedAt: String = attempt) throws {
        do {
            _ = try validated(object, issuer: issuer, depth: depth, checkedAt: checkedAt)
            preconditionFailure("Unsafe history receipt accepted")
        } catch OwnerResearchError.invalidResponse { }
    }

    @MainActor static func main() async throws {
        let history = try validated(response())
        let revenue = history.metrics[0]
        precondition(revenue.unit == "TWD" && revenue.annual[0].value == "130.26")
        precondition(revenue.yearOverYear(quarterly: false)?.percent == 30)
        precondition(revenue.yearOverYear(quarterly: true) == nil)
        try verifyBalanceSheets()
        try verifyCashFlowStatements()
        try verifyOriginalTSMCashFlow()
        try verifyIssuerCashFlow()
        try verifyEarningsArchive()
        try verifyAnnualRevenueMix()
        try verifyTSMPlatformMix()
        try verifySupplementalStatement()
        try verifyExtendedHistory()
        try verifyFeaturedFigure(history)
        try verifyUpdateFinding()
        let negative = try validated(response(prior: "-100"))
        precondition(negative.metrics[0].yearOverYear(quarterly: false) == nil)
        let differentPeriod = try validated(response(priorEnd: "2024-12-22"))
        precondition(differentPeriod.metrics[0].yearOverYear(quarterly: false) == nil)
        try mustReject(response(currency: "USD"))
        try mustReject(response(priorEnd: "2024-02-30"))
        try mustReject(response(), issuer: .init(symbol: "AAPL", name: "Apple", cik: "0000320193"))
        var untrusted = response()
        untrusted["source_url"] = "https://data.sec.gov.example.org/history"
        try mustReject(untrusted)
        try verifyFiledQuarter()
        try verifyAnnualProspectus()
        try verifyIncludedFinancials()
        try verifyProfitMarginMatch()
        try verifyStatementSelection()
        try await verifySessionCache(history)
        print("Native Financials receipt and comparison checks passed.")
    }

    private static func verifyStatementSelection() throws {
        func search(_ query: String) -> (companies: [ResearchCompany], statement: FinancialHistorySelection.Statement)? {
            FinancialHistorySelection.Statement.search(query, companies: ResearchCompany.initial)
        }
        let apple = search("  aapl   CASH FLOW statement  ")
        precondition(apple?.companies.map(\.symbol) == ["AAPL"] && apple?.statement == .cashFlow)
        precondition(search("GOOGL balance sheet")?.statement == .balance)
        precondition(search("NVDA income statement")?.statement == .income)
        precondition(search("invalid/ticker income statement") == nil)
        precondition(search("Apple Inc") == nil)
        let selection = FinancialHistorySelection(period: .quarterly, statement: .balance)
        let saved = try JSONEncoder().encode(selection)
        let reopened = try JSONDecoder().decode(FinancialHistorySelection.self, from: saved)
        precondition(reopened == selection)
        let older = try JSONDecoder().decode(FinancialHistorySelection.self, from: Data(#"{"period":"Annual","metric":"revenue"}"#.utf8))
        precondition(older.period == .annual && older.metric == .revenue && older.statement == nil)
    }

    private static func verifyIncludedFinancials() throws {
        let root = URL(fileURLWithPath: "App/IncludedFinancials", isDirectory: true)
        let now = ISO8601DateFormatter().date(from: "2026-11-25T18:30:00Z")!
        let beforeAcquisition = ISO8601DateFormatter().date(from: "2026-11-23T08:40:00Z")!
        let coverage = ["AAPL": (10, 27), "AMD": (10, 29), "AMZN": (10, 28), "AVGO": (9, 27),
                        "COST": (10, 27), "GOOG": (10, 26), "GOOGL": (10, 26), "META": (10, 30),
                        "MSFT": (10, 28), "NVDA": (10, 40), "TSLA": (6, 16), "TSM": (10, 0)]
        for (symbol, (years, quarters)) in coverage {
            let company = ResearchCompany.initial.first { $0.symbol == symbol }!
            let bytes = try Data(contentsOf: root.appendingPathComponent("\(symbol).json"))
            let history = IncludedFinancialHistory.validatedHistory(for: company, data: bytes, now: now)
            precondition(history?.metrics.first?.annual.count == years, symbol)
            precondition(history?.metrics.first?.quarterly.count == quarters, symbol)
            if let history, let revenue = history.metrics.first {
                let displayedYears = history.chartMetric(revenue, depth: .recent, period: .annual).annual.count
                // TSM's original 20-F uses a separate IFRS revenue concept with a shorter series.
                precondition(symbol == "TSM" ? (1...5).contains(displayedYears) : displayedYears == 5, symbol)
                precondition(history.chartMetric(revenue, depth: .recent, period: .quarterly).quarterly.count == min(8, quarters), symbol)
            }

            if symbol == "NVDA" {
                precondition(history?.earningsReleases?.first?.verifiedRevenue(now: now)?.current.periodEnd == "2026-10-25")
                let annual = history?.profitMargins(period: .annual, depth: .extended)
                let quarterly = history?.profitMargins(period: .quarterly, depth: .extended)
                precondition(annual?.map(\.points.count) == [7, 7, 7])
                precondition(quarterly?.map(\.points.count) == [40, 40, 40])
                let operating = annual?.first { $0.kind == .operating }?.points.first
                precondition(operating?.revenue.accession == "0001045810-26-000021")
                precondition(operating.map { abs($0.rate - Decimal(string: "0.60382")!) < Decimal(string: "0.00001")! } == true)
            }
            if symbol == "MSFT", let annual = history?.metrics.first?.annual {
                let growth = ReportedRevenueGrowth.windows(annual)
                precondition(growth.map(\.years) == [3, 5])
                precondition(growth.map(\.earlier.periodEnd) == ["2023-06-30", "2021-06-30"])
                precondition(abs(growth[0].annualRate - 0.16123979) < 0.000001)
                precondition(abs(growth[1].annualRate - 0.14571907) < 0.000001)
                precondition(ReportedRevenueGrowth.windows(Array(annual.prefix(5))).map(\.years) == [3])
                precondition(ReportedRevenueGrowth.windows(annual.filter { $0.periodEnd != "2023-06-30" }).map(\.years) == [5])
                precondition(ReportedRevenueGrowth.windows(annual + [annual[3]]).map(\.years) == [5])
            }
            let incorrectIssuer = ResearchCompany(symbol: symbol, name: company.name, cik: "0000000001")
            precondition(IncludedFinancialHistory.validatedHistory(for: incorrectIssuer, data: bytes, now: now) == nil)
            precondition(IncludedFinancialHistory.validatedHistory(for: company, data: bytes, now: beforeAcquisition) == nil)
        }
        let tsm = try ResearchJSON.decoder.decode(OwnerTSMQuarterReport.self,
                                                  from: Data(contentsOf: root.appendingPathComponent("TSM-quarter-report.json")))
        try tsm.validate(now: now)
        precondition(tsm.report?.current.periodEnd == "2026-09-30" && tsm.historyPoints(now: now).count >= 4)
        let ant = try ResearchJSON.decoder.decode(OwnerProspectusFinancials.self,
                                                  from: Data(contentsOf: root.appendingPathComponent("ANT-prospectus-financials.json")))
        try ant.validate(now: now)
        precondition(ant.report?.quarterly.last?.periodEnd == "2026-09-30")

        let listed = IncludedListedFinancialHistory.decode(try Data(contentsOf: root.appendingPathComponent("Listed-histories.json")))
        let historyCheckTime = ISO8601DateFormatter().date(from: "2026-11-26T18:00:00Z")!
        precondition(listed.count >= 66)
        for id in ["0001811074:TPL:NYSE", "0002104882:EROK:NYSE", "0001121404:SNY:Nasdaq", "0001104506:INSM:Nasdaq",
                   "0000006951:AMAT:Nasdaq", "0000319201:KLAC:Nasdaq"] {
            precondition(listed[id] != nil, id)
        }
        for receipt in listed.values {
            precondition(IncludedListedFinancialHistory.valid(receipt, for: receipt.listing, now: historyCheckTime), receipt.listing.id)
            precondition(!receipt.validatedBalanceSheets(now: historyCheckTime).isEmpty, receipt.listing.id)
            precondition(!receipt.validatedCashFlows(now: historyCheckTime).isEmpty, receipt.listing.id)
            precondition(receipt.validatedProfile(now: historyCheckTime)?.industry != nil && !receipt.filings.isEmpty, receipt.listing.id)
        }
        let capitalOne = listed["0000927628:COF:NYSE"]!
        let bankRevenue = capitalOne.annualMetrics.first { $0.id == "revenue" }!
        precondition(bankRevenue.displayLabel == "Net revenue" && bankRevenue.isNetRevenue
                     && bankRevenue.points.first?.decimal == 53_434_000_000)
        let oscar = listed["0001568651:OSCR:NYSE"]!
        let oscarRevenue = oscar.validatedQuarterlyMetrics(now: historyCheckTime).first { $0.id == "revenue" }!
        precondition(oscarRevenue.displayLabel == "Revenue" && !oscarRevenue.isNetRevenue
                     && oscarRevenue.points.first?.decimal == 5_139_298_000)
        precondition(listed["0001050446:MSTR:Nasdaq"]?.validatedQuarterlyMetrics(now: historyCheckTime)
            .first { $0.id == "operating_income" }?.points.first?.decimal == 20_909_792_000)
        let workday = listed["0001327811:WDAY:Nasdaq"]!
        let workdayRevenue = workday.validatedQuarterlyMetrics(now: historyCheckTime).first { $0.id == "revenue" }!
        precondition(workdayRevenue.unit == "USD" && workdayRevenue.points.first?.decimal == 2_705_000_000
            && workdayRevenue.points.first?.accession == "0001327811-26-000058")
        let autodesk = listed["0000769397:ADSK:Nasdaq"]!
        let autodeskRevenue = autodesk.validatedQuarterlyMetrics(now: historyCheckTime).first { $0.id == "revenue" }!
        precondition(autodeskRevenue.unit == "USD" && autodeskRevenue.points.first?.periodEnd == "2026-07-31"
            && autodeskRevenue.points.first?.decimal == 2_046_000_000)
        precondition(listed["0002115436:XOM:NYSE"]?.validatedProfile(now: now)?.businessReport == nil)
        let analog = listed["0000006281:ADI:Nasdaq"]!
        let analogYear = analog.annualMetrics.first { $0.id == "revenue" }!.points[0]
        precondition(analogYear.periodEnd == "2026-10-31" && analogYear.decimal == 15_179_047_000
                     && analogYear.accession == "0000006281-26-000089")
        precondition(analog.validatedPassages(now: now)?.report.accession == analogYear.accession)
        precondition(analog.filings.first?.documentUrl.hasSuffix("/adi-20261031.htm") == true)
        precondition(listed["0001571996:DELL:NYSE"]?.filings.first?.accession == "0001571996-26-000050")
        let kla = listed["0000319201:KLAC:Nasdaq"]!
        let splitEPS = kla.validatedQuarterlyMetrics(now: now).first { $0.id == "diluted_eps" }!
        precondition(splitEPS.points.map(\.value) == ["1.18", "0.85"] && splitEPS.points.allSatisfy { $0.filedAt >= "2026-06-11" })
        precondition(listed["0001321655:PLTR:Nasdaq"]?.validatedPassages(now: now)?.cik == "0001321655")
        let uiPath = listed["0001734722:PATH:NYSE"]!
        let uiPathRevenue = uiPath.validatedQuarterlyMetrics(now: now).first { $0.id == "revenue" }!
        precondition(uiPathRevenue.points.count == 20 && uiPathRevenue.points.first?.decimal == 410_256_000
                     && uiPathRevenue.points.first?.filingUrl == "https://www.sec.gov/Archives/edgar/data/1734722/000173472226000050/0001734722-26-000050-index.html")
        let spotify = listed["0001639920:SPOT:NYSE"]!
        precondition(spotify.annualMetrics.first { $0.id == "revenue" }?.points.count == 10)
        let spotifyInterim = spotify.validatedQuarterlyMetrics(now: now)
        precondition(spotifyInterim.count == 5 && spotifyInterim.allSatisfy { $0.points.count == 6 && $0.accountingBasis == "IFRS" })
        let spotifyRevenue = spotifyInterim.first { $0.id == "revenue" }!
        precondition(spotifyRevenue.unit == "EUR" && spotifyRevenue.points.first?.decimal == 4_969_000_000
                     && spotifyRevenue.points[3].decimal == 4_272_000_000
                     && spotifyRevenue.points[3].sourceSha256 == spotifyRevenue.points.first?.sourceSha256)
        let spotifyEPS = spotifyInterim.first { $0.id == "diluted_eps" }!
        precondition(spotifyEPS.unit == "EUR/shares" && spotifyEPS.points[4].decimal == Decimal(string: "-0.42"))
        var wrongSpotify = spotify
        let badQuarter = OwnerFinancialHistory.Point(value: "14279000000", periodStart: "2026-01-01", periodEnd: "2026-09-30", form: "6-K",
            filedAt: spotifyRevenue.points[0].filedAt, accession: spotifyRevenue.points[0].accession, filingUrl: spotifyRevenue.points[0].filingUrl,
            sourceSha256: spotifyRevenue.points[0].sourceSha256, sourceRetrievedAt: spotifyRevenue.points[0].sourceRetrievedAt)
        wrongSpotify.quarterlyMetrics = .init([.init(id: "revenue", label: "Revenue", unit: "EUR", accountingBasis: "IFRS", points: [badQuarter])])
        precondition(wrongSpotify.validatedQuarterlyMetrics(now: now).isEmpty)
        let asml = listed[SECListingDetailReceipt.asmlListingID]!
        let asmlQuarters = asml.validatedQuarterlyMetrics(now: now)
        precondition(asmlQuarters.count == 5 && asmlQuarters.allSatisfy { $0.points.count == 8 && $0.accountingBasis == "US GAAP" })
        let asmlRevenue = asmlQuarters.first { $0.id == "revenue" }!
        let latestASML = asmlRevenue.points[0]
        precondition(latestASML.decimal == 11_662_000_000 && latestASML.periodStart == "2026-06-29" && latestASML.periodEnd == "2026-09-27")
        precondition(asmlRevenue.points[4].decimal == 7_516_000_000 && asmlRevenue.points[4].periodStart == "2025-06-30"
                     && asmlRevenue.points[4].periodEnd == "2025-09-28" && asmlRevenue.points[4].sourceSha256 == latestASML.sourceSha256)
        var wrongASML = asml
        let asmlCover = OwnerFinancialHistory.Point(value: latestASML.value, periodStart: latestASML.periodStart,
            periodEnd: latestASML.periodEnd, form: latestASML.form, filedAt: latestASML.filedAt, accession: latestASML.accession,
            filingUrl: latestASML.filingUrl.replacingOccurrences(of: "financial_statementsxusx.htm", with: "form6-kquarterlyfilings.htm"),
            sourceSha256: latestASML.sourceSha256, sourceRetrievedAt: latestASML.sourceRetrievedAt)
        wrongASML.quarterlyMetrics = .init([.init(id: "revenue", label: "Revenue", unit: "EUR", accountingBasis: "US GAAP", points: [asmlCover])])
        precondition(wrongASML.validatedQuarterlyMetrics(now: now).isEmpty)
        let sofi = listed["0001818874:SOFI:Nasdaq"]!
        let sofiRevenue = sofi.validatedQuarterlyMetrics(now: now).first { $0.id == "revenue" }!
        precondition(sofiRevenue.isNetRevenue && sofiRevenue.displayLabel == "Net revenue"
                     && sofiRevenue.points.first?.decimal == 1_385_099_000
                     && sofiRevenue.points.first?.accession == "0001818874-26-000070")
        let crowdStrike = listed["0001535527:CRWD:Nasdaq"]!
        let crowdStrikeRevenue = crowdStrike.validatedQuarterlyMetrics(now: now).first { $0.id == "revenue" }!
        precondition(crowdStrikeRevenue.revenueConcept == .includingAssessedTax
                     && crowdStrikeRevenue.points.first?.decimal == 1_583_419_000
                     && crowdStrikeRevenue.points.first?.accession == "0001535527-26-000038")
        let astera = listed["0001736297:ALAB:Nasdaq"]!
        precondition(astera.validatedQuarterlyMetrics(now: now).first { $0.id == "revenue" }?.points.first?.decimal == 584_899_000)
        let iren = listed["0001878848:IREN:Nasdaq"]!
        let irenRevenue = iren.validatedQuarterlyMetrics(now: now).first { $0.id == "revenue" }!
        precondition(irenRevenue.revenueConcept == .consolidatedTotal && irenRevenue.points.first?.decimal == 228_000_000
                     && irenRevenue.points.first?.accession == "0001878848-26-000066")
        let micron = listed["0000723125:MU:Nasdaq"]!
        precondition(micron.validatedProfile(now: now)?.businessReport?.documentUrl
            == "https://www.sec.gov/Archives/edgar/data/723125/000072312526000023/mu-20260903.htm")
        let mixes = try Data(contentsOf: root.appendingPathComponent("Listed-revenue-mix.json"))
        let workdayMix = IncludedListedRevenueMix.verified(mixes, for: workday.listing, now: historyCheckTime)!
        precondition(workdayMix.annual?.periods.count == 3 && workdayMix.annual?.periods.first?.value(.subscriptionServices) == 8_833_000_000)
        precondition(workdayMix.quarterly?.periods.first?.value(.subscriptionServices) == 2_532_000_000
            && workdayMix.quarterly?.periods.first?.value(.professionalServices) == 173_000_000
            && workdayMix.quarterly?.periods.last?.revenue == 2_432_000_000)
        let autodeskMix = IncludedListedRevenueMix.verified(mixes, for: autodesk.listing, now: historyCheckTime)!
        precondition(autodeskMix.annual?.periods.first?.value(.architectureEngineeringConstruction) == 3_583_000_000
            && autodeskMix.annual?.periods.last?.revenue == 5_497_000_000 && autodeskMix.quarterly == nil)
        let lam = listed["0000707549:LRCX:Nasdaq"]!.listing
        let lamMix = IncludedListedRevenueMix.verified(mixes, for: lam, now: now)!
        precondition(lamMix.annual?.periods.map(\.fiscalYear) == [2026, 2025, 2024])
        precondition(lamMix.annual?.periods.first?.value(.customerSupportAndOther) == 8_347_202_000)
        precondition(lamMix.quarterly?.periods.first?.revenue == 8_219_418_000)
        precondition(lamMix.quarterly?.periods.first?.value(.systemSales) == 5_732_907_000)
        precondition(lamMix.quarterly?.periods.last?.value(.systemSales) == 3_547_565_000)
        let damagedLam = Data(String(decoding: mixes, as: UTF8.self).replacingOccurrences(of: "5732907000", with: "5732907001").utf8)
        precondition(IncludedListedRevenueMix.verified(damagedLam, for: lam, now: now)?.quarterly == nil)
        let micronMix = IncludedListedRevenueMix.verified(mixes, for: micron.listing, now: now)
        precondition(micronMix?.annual?.periods.first?.value(.cloudMemory) == 43_085_000_000)
        precondition(micronMix?.annual?.periods.count == 3 && micronMix?.quarterly == nil)
        let palantir = listed["0001321655:PLTR:Nasdaq"]!.listing
        let palantirMix = IncludedListedRevenueMix.verified(mixes, for: palantir, now: now)
        precondition(palantirMix?.annual?.periods.first?.value(.government) == 2_402_287_000)
        precondition(palantirMix?.quarterly?.periods.first?.value(.commercial) == 1_167_871_000)
        precondition(palantirMix?.quarterly?.periods.first?.revenue == 2_313_411_000)
        let damaged = Data(String(decoding: mixes, as: UTF8.self).replacingOccurrences(of: "2402287000", with: "2402287001").utf8)
        precondition(IncludedListedRevenueMix.verified(damaged, for: palantir, now: now)?.annual == nil)
        precondition(IncludedListedRevenueMix.verified(damaged, for: palantir, now: now)?.quarterly != nil)
        let irenMix = IncludedListedRevenueMix.verified(mixes, for: iren.listing, now: now)!
        precondition(irenMix.annual?.periods.first?.value(.bitcoinMining) == 578_212_000)
        let irenQuarter = irenMix.quarterly?.periods.first
        precondition(irenQuarter?.revenue == 228_000_000 && irenQuarter?.value(.aiCloudLease) == 65_000_000
                     && irenQuarter?.value(.aiCloudServices) == 135_000_000 && irenQuarter?.value(.bitcoinMining) == 28_000_000)
        let crowdStrikeMix = IncludedListedRevenueMix.verified(mixes, for: crowdStrike.listing, now: now)!
        precondition(crowdStrikeMix.annual?.periods.first?.value(.subscriptions) == 4_564_683_000)
        precondition(crowdStrikeMix.quarterly?.periods.first?.value(.subscriptions) == 1_502_926_000)
        let wrongExchange = SECListing(symbol: "MU", name: micron.listing.name, cik: micron.listing.cik, exchange: "NYSE")
        precondition(!IncludedListedFinancialHistory.valid(micron, for: wrongExchange, now: now))
        precondition(IncludedListedRevenueMix.verified(mixes, for: wrongExchange, now: now) == nil)
        precondition(micron.annualMetrics.first { $0.id == "revenue" }?.points.count == 10)
        precondition(micron.validatedQuarterlyMetrics(now: now).first { $0.id == "revenue" }?.points.count == 27)
        let reference = micron.dcfReference(now: now)
        precondition(reference?.periodEnd == "2026-09-03" && reference?.unit == "USD" && reference?.freeCashFlow == 58_963_000_000)
        let interim = micron.validatedCashFlows(now: now).interim.first
        precondition(interim?.periodStart == "2025-08-29" && interim?.periodEnd == "2026-05-28")
        let micronOperating = micron.profitMargins(quarterly: false, now: now).first { $0.kind == .operating }
        precondition(micronOperating?.points.first?.revenue.periodEnd == "2026-09-03")
    }

    private static func verifyProfitMarginMatch() throws {
        let revenue = point("100", start: "2025-01-01", end: "2025-12-31", filed: "2026-04-27", form: "20-F")
        let loss = revenue.merging(["value": "-15"]) { _, new in new }
        let first = try ResearchJSON.decoder.decode(OwnerFinancialHistory.Point.self, from: JSONSerialization.data(withJSONObject: revenue))
        let valid = try ResearchJSON.decoder.decode(OwnerFinancialHistory.Point.self, from: JSONSerialization.data(withJSONObject: loss))
        precondition(ReportedMarginSeries.match(revenue: first, amounts: [valid])?.rate == Decimal(string: "-0.15"))
        precondition(ReportedMarginSeries.match(revenue: first, amounts: [valid, valid]) == nil)
        for key in ["period_start", "period_end", "accession", "filed_at", "form", "filing_url"] {
            let mismatched = loss.merging([key: "other"]) { _, new in new }
            let invalid = try ResearchJSON.decoder.decode(OwnerFinancialHistory.Point.self, from: JSONSerialization.data(withJSONObject: mismatched))
            precondition(ReportedMarginSeries.match(revenue: first, amounts: [invalid]) == nil, key)
        }
    }

    private static func verifyTSMPlatformMix() throws {
        let later = "2026-11-23T12:00:00Z"
        let current: [String: Any] = ["fiscal_year": 2026, "period_start": "2026-07-01", "period_end": "2026-09-30", "total": "1398000",
                                      "components": ["hpc": "800000", "smartphone": "300000", "iot": "100000", "automotive": "100000",
                                                       "consumer_electronics": "50000", "other_platforms": "48000"]]
        let prior: [String: Any] = ["fiscal_year": 2025, "period_start": "2025-07-01", "period_end": "2025-09-30", "total": "1077000",
                                    "components": ["hpc": "550000", "smartphone": "300000", "iot": "80000", "automotive": "75000",
                                                     "consumer_electronics": "40000", "other_platforms": "32000"]]
        let report: [String: Any] = ["kind": "sales_platforms", "source_url": "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/a2026q3consolidatedreport-.htm",
                                     "accession": "0001046179-26-000801", "filed_at": "2026-11-13", "retrieved_at": later,
                                     "unit": "TWD", "fiscal_quarter": 3, "periods": [current, prior]]
        var object = response()
        object["quarterly_revenue_mix"] = report
        let history = try validated(object, checkedAt: later)
        let mix = history.quarterlyRevenueMix!
        precondition(OwnerFinancialHistory.RevenueMix.supports(cik: company.cik))
        precondition(mix.kind.components.count == 6 && mix.unit == "TWD" && mix.fiscalQuarter == 3)
        precondition(mix.sourceTitle == "Original Form 6-K financial statements")
        let leader = mix.largestPlatformIncrease(for: mix.periods[0])
        precondition(leader?.component == .hpc && leader?.value == 250000)
        precondition(mix.largestPlatformIncrease(for: mix.periods[1]) == nil)
        for change in [
            ["unit": "USD"], ["periods": [current]],
            ["periods": [current.merging(["total": "1398001"]) { _, new in new }, prior]],
            ["source_url": "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000801/tsm-fsx20261113x6k.htm"],
        ] as [[String: Any]] {
            object["quarterly_revenue_mix"] = report.merging(change) { _, new in new }
            try mustReject(object, checkedAt: later)
        }
    }

    private static func verifyAnnualRevenueMix() throws {
        let alphabet = ResearchCompany(symbol: "GOOGL", name: "Alphabet Class A", cik: "0001652044")
        let accession = "0001652044-26-000018"
        let uri = "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000018/goog-20251231.htm"
        let first: [String: Any] = ["fiscal_year": 2025, "period_start": "2025-01-01", "period_end": "2025-12-31", "total": "150",
                                     "components": ["google_services": "100", "google_cloud": "50", "other_bets": "5", "hedging": "-5"]]
        let prior: [String: Any] = ["fiscal_year": 2024, "period_start": "2024-01-01", "period_end": "2024-12-31", "total": "100",
                                     "components": ["google_services": "75", "google_cloud": "20", "other_bets": "5", "hedging": "0"]]
        let report: [String: Any] = ["kind": "business_segments", "source_url": uri, "accession": accession,
                                      "filed_at": "2026-02-05", "retrieved_at": attempt, "unit": "USD", "periods": [first, prior]]
        var object = response()
        object["symbol"] = alphabet.symbol
        object["cik"] = alphabet.cik
        object["source_url"] = "https://data.sec.gov/api/xbrl/companyfacts/CIK\(alphabet.cik).json"
        object["status"] = "unavailable"
        object["metrics"] = OwnerFinancialHistory.Metric.ID.core.map { metric in
            ["id": metric.rawValue, "label": metric.label, "status": "unavailable", "accounting_basis": NSNull(),
             "taxonomy": NSNull(), "concept": NSNull(), "unit": NSNull(), "annual": [], "quarterly": []] as [String: Any]
        }
        object["annual_revenue_mix"] = report
        let accepted = try validated(object, issuer: alphabet).annualRevenueMix!
        precondition(accepted.periods.map(\.fiscalYear) == [2025, 2024] && accepted.periods[0].value(.hedging) == -5)
        precondition(accepted.growth(for: .googleCloud, period: accepted.periods[0]) == Decimal(3) / 2)
        precondition(accepted.growth(for: .hedging, period: accepted.periods[0]) == nil)
        precondition(accepted.growth(for: .googleCloud, period: accepted.periods[1]) == nil)
        for (key, value) in [("source_url", "https://sec.gov.example/false.htm"), ("unit", "TWD"), ("filed_at", "2026-02-04")] {
            object["annual_revenue_mix"] = report.merging([key: value]) { _, new in new }
            try mustReject(object, issuer: alphabet)
        }
        let wrongTotal = first.merging(["total": "155"]) { _, new in new }
        object["annual_revenue_mix"] = report.merging(["periods": [wrongTotal, prior]]) { _, new in new }
        try mustReject(object, issuer: alphabet)
        object["annual_revenue_mix"] = report.merging(["periods": [prior, first]]) { _, new in new }
        try mustReject(object, issuer: alphabet)

        object["annual_revenue_mix"] = report
        let later = "2026-11-23T16:00:00Z"
        let q3 = first.merging(["fiscal_year": 2026, "period_start": "2026-07-01", "period_end": "2026-09-30"]) { _, new in new }
        let priorQ3 = prior.merging(["fiscal_year": 2025, "period_start": "2025-07-01", "period_end": "2025-09-30"]) { _, new in new }
        let quarter = report.merging(["fiscal_quarter": 3, "source_url": "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm",
                                      "accession": "0001652044-26-000084", "filed_at": "2026-10-29",
                                      "retrieved_at": later, "periods": [q3, priorQ3]]) { _, new in new }
        object["quarterly_revenue_mix"] = quarter
        let both = try validated(object, issuer: alphabet, checkedAt: later)
        precondition(both.annualRevenueMix?.fiscalQuarter == nil && both.quarterlyRevenueMix?.fiscalQuarter == 3)
        precondition(both.quarterlyRevenueMix?.periods.first?.periodEnd == "2026-09-30")
        for badQuarter in [report, quarter.merging(["fiscal_quarter": 4]) { _, new in new },
                           quarter.merging(["periods": [first, prior]]) { _, new in new }] {
            object["quarterly_revenue_mix"] = badQuarter
            try mustReject(object, issuer: alphabet, checkedAt: later)
        }

        let nvidia = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
        object["symbol"] = nvidia.symbol
        object["cik"] = nvidia.cik
        object["source_url"] = "https://data.sec.gov/api/xbrl/companyfacts/CIK\(nvidia.cik).json"
        object.removeValue(forKey: "annual_revenue_mix")
        let platforms: [String: String] = ["data_center": "40000000000", "hyperscale": "27000000000",
                                          "ai_clouds_industrial_enterprise": "13000000000", "edge_computing": "6000000000"]
        let reported: [String: Any] = ["fiscal_year": 2027, "period_start": "2026-07-27", "period_end": "2026-10-25",
                                       "total": "46000000000", "components": platforms,
                                       "reported_growth_percent": ["data_center": "100", "hyperscale": "69",
                                                                   "ai_clouds_industrial_enterprise": "225", "edge_computing": "21"]]
        let past: [String: Any] = ["fiscal_year": 2026, "period_start": "2025-07-28", "period_end": "2025-10-26",
                                   "total": "25000000000", "components": ["data_center": "20000000000", "hyperscale": "16000000000",
                                                                           "ai_clouds_industrial_enterprise": "4000000000", "edge_computing": "5000000000"]]
        let reportURL = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27cfocommentary.htm"
        let nvda = quarter.merging(["kind": "market_platforms", "source_url": reportURL, "accession": "0001045810-26-000088",
                                    "filed_at": "2026-11-17", "periods": [reported, past]]) { _, new in new }
        object["quarterly_revenue_mix"] = nvda
        let platformQuarter = try validated(object, issuer: nvidia, checkedAt: later).quarterlyRevenueMix!
        precondition(platformQuarter.sourceTitle == "Original CFO commentary")
        precondition(platformQuarter.growth(for: .edgeComputing, period: platformQuarter.periods[0]) == Decimal(21) / 100)
        precondition(platformQuarter.growth(for: .edgeComputing, period: platformQuarter.periods[1]) == nil)
        let badDetail = reported.merging(["components": platforms.merging(["hyperscale": "28000000000"]) { _, new in new }]) { _, new in new }
        let inventedPrecision = reported.merging(["components": platforms.merging(["hyperscale": "27000000001", "ai_clouds_industrial_enterprise": "12999999999"]) { _, new in new }]) { _, new in new }
        for periods in [[reported], [badDetail, past], [inventedPrecision, past]] {
            object["quarterly_revenue_mix"] = nvda.merging(["periods": periods]) { _, new in new }
            try mustReject(object, issuer: nvidia, checkedAt: later)
        }
    }

    private static func verifyEarningsArchive() throws {
        let alphabet = ResearchCompany(symbol: "GOOGL", name: "Alphabet Class A", cik: "0001652044")
        let accession = "0001652044-26-000012"
        let archive = "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000012/"
        let source: [String: Any] = ["exhibit_url": archive + "results.htm", "retrieved_at": attempt,
                                     "source_sha256": String(repeating: "a", count: 64), "currency": NSNull()]
        let revenue: [String: Any] = source.merging(["schema_version": "sec-earnings-revenue-v1",
                                                       "current": ["period_end": "2025-12-31", "amount_millions": "500"],
                                                       "prior": ["period_end": "2024-12-31", "amount_millions": "250"]]) { _, new in new }
        let eps: [String: Any] = source.merging(["schema_version": "sec-earnings-diluted-eps-v1",
                                                  "unit_label": "reported dollars per diluted share",
                                                  "current": ["period_end": "2025-12-31", "amount_per_share": "2.00"],
                                                  "prior": ["period_end": "2024-12-31", "amount_per_share": "1.00"]]) { _, new in new }
        let report: [String: Any] = ["symbol": "GOOG", "event_id": "sec:\(alphabet.cik):\(accession)", "form": "8-K",
                                     "published_at": "2026-01-29T21:00:00Z", "source_url": archive + "parent.htm",
                                     "status": "filing_available", "version_id": NSNull(), "notice_kind": "earnings_release",
                                     "reported_revenue": revenue, "reported_eps": eps]
        var object = response()
        object["symbol"] = alphabet.symbol
        object["cik"] = alphabet.cik
        object["source_url"] = "https://data.sec.gov/api/xbrl/companyfacts/CIK\(alphabet.cik).json"
        object["status"] = "unavailable"
        object["metrics"] = OwnerFinancialHistory.Metric.ID.core.map { metric in
            ["id": metric.rawValue, "label": metric.label, "status": "unavailable", "accounting_basis": NSNull(),
             "taxonomy": NSNull(), "concept": NSNull(), "unit": NSNull(), "annual": [], "quarterly": []] as [String: Any]
        }
        object["earnings_releases"] = [report]
        let now = ISO8601DateFormatter().date(from: attempt)!
        let accepted = try validated(object, issuer: alphabet).earningsReleases?.first
        precondition(accepted?.verifiedRevenue(now: now)?.current.amountMillions == 500)
        precondition(accepted?.verifiedDilutedEPS(now: now)?.current.amount == 2)
        for (key, value) in [("symbol", "NVDA"), ("status", "ready"), ("source_url", "https://example.org/file.htm"),
                             ("event_id", "sec:0001652044:bad")] {
            object["earnings_releases"] = [report.merging([key: value]) { _, new in new }]
            try mustReject(object, issuer: alphabet)
        }
        object["earnings_releases"] = [report, report]
        try mustReject(object, issuer: alphabet)
    }

    private static func verifyIssuerCashFlow() throws {
        let nvidia = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
        let figures = ["revenue": "500", "operating_cash_flow": "200",
                       "purchases_of_property_equipment_and_intangible_assets": "35", "financed_asset_principal": "5"]
        let filing = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm"
        let report: [String: Any] = ["period_start": "2025-01-27", "period_end": "2026-01-25",
                                     "form": "10-K", "filed_at": "2026-02-25", "accession": "0001045810-26-000021",
                                     "source_url": filing, "retrieved_at": attempt, "unit": "USD",
                                     "method": "nvidia-free-cash-flow-fy2026", "values": figures]
        var object = response()
        object["symbol"] = nvidia.symbol
        object["cik"] = nvidia.cik
        object["source_url"] = "https://data.sec.gov/api/xbrl/companyfacts/CIK\(nvidia.cik).json"
        object["status"] = "unavailable"
        object["metrics"] = OwnerFinancialHistory.Metric.ID.core.map { metric in
            ["id": metric.rawValue, "label": metric.label, "status": "unavailable", "accounting_basis": NSNull(),
             "taxonomy": NSNull(), "concept": NSNull(), "unit": NSNull(), "annual": [], "quarterly": []] as [String: Any]
        }
        object["issuer_free_cash_flow"] = [report]
        let validatedReport = try validated(object, issuer: nvidia).issuerFreeCashFlow?.first
        precondition(validatedReport?.freeCash == 160 && validatedReport?.margin == Decimal(32) / 100)
        precondition(validatedReport?.sourceUrl == filing)
        for (key, value) in [("unit", "CAD"), ("period_start", "2025-10-27"), ("retrieved_at", "2027-01-01T12:00:00Z"),
                             ("source_url", "https://example.org/"), ("method", "standardized")] {
            object["issuer_free_cash_flow"] = [report.merging([key: value]) { _, replacement in replacement }]
            try mustReject(object, issuer: nvidia)
        }
        for (line, value) in [("financed_asset_principal", "-5"), ("revenue", "0"), ("operating_cash_flow", "2e4"), ("extra", "1")] {
            let changed = figures.merging([line: value]) { _, replacement in replacement }
            object["issuer_free_cash_flow"] = [report.merging(["values": changed]) { _, replacement in replacement }]
            try mustReject(object, issuer: nvidia)
        }
        object["issuer_free_cash_flow"] = [report, report]
        try mustReject(object, issuer: nvidia)
        var other = response()
        other["issuer_free_cash_flow"] = [report]
        try mustReject(other)
    }

    private static func verifyExtendedHistory() throws {
        var object = response()
        var metrics = object["metrics"] as! [[String: Any]]
        let history = (2015...2025).reversed().map { year in
            point("112.10", start: "\(year)-01-01", end: "\(year)-12-31", filed: "2026-04-27", form: "20-F")
        }
        metrics[0]["annual"] = Array(history.prefix(10))
        object["metrics"] = metrics
        try mustReject(object)
        let extended = try validated(object, depth: .extended)
        precondition(extended.metrics.first?.annual.count == 10)
        precondition(extended.metrics.first?.annual.last?.periodEnd == "2016-12-31")
        metrics[0]["annual"] = history
        object["metrics"] = metrics
        try mustReject(object, depth: .extended)
    }

    private static func verifyBalanceSheets() throws {
        let filing = point("0", start: "2025-01-01", end: "2025-12-31", filed: "2026-04-27", form: "20-F")
        var balance: [String: Any] = ["as_of": "2025-12-31", "form": "20-F", "filed_at": filing["filed_at"]!,
                                      "accession": filing["accession"]!, "filing_url": filing["filing_url"]!,
                                      "unit": "TWD", "accounting_basis": "IFRS", "values": ["assets": "130000", "parent_equity": "-10"]]
        var object = response()
        object["balance_sheets"] = ["annual": [balance], "quarterly": []]
        let history = try validated(object)
        precondition(history.balanceSheets?.annual.first?.values["parent_equity"] == "-10")
        let revenueOnly = try validated(response())
        precondition(revenueOnly.archiveForMissingStatement(.balance, period: .annual, archive: history)?
            .balanceSheets?.annual.first?.asOf == "2025-12-31")
        precondition(revenueOnly.archiveForMissingStatement(.balance, period: .quarterly, archive: history) == nil)
        precondition(history.archiveForMissingStatement(.balance, period: .annual, archive: history) == nil)
        object["symbol"] = "WRONG"
        let wrongTicker = try ResearchJSON.decoder.decode(OwnerFinancialHistory.self, from: JSONSerialization.data(withJSONObject: object))
        precondition(revenueOnly.archiveForMissingStatement(.balance, period: .annual, archive: wrongTicker) == nil)
        object["symbol"] = history.symbol
        object["balance_sheets"] = ["annual": [], "quarterly": [balance]]
        try mustReject(object)
        balance["filing_url"] = "https://www.example.com/filing"
        object["balance_sheets"] = ["annual": [balance], "quarterly": []]
        try mustReject(object)
    }

    private static func verifyCashFlowStatements() throws {
        let filing = point("0", start: "2025-01-01", end: "2025-12-31", filed: "2026-04-27", form: "20-F")
        var annual: [String: Any] = ["period_start": "2025-01-01", "period_end": "2025-12-31", "form": "20-F",
                                    "filed_at": filing["filed_at"]!, "accession": filing["accession"]!,
                                    "filing_url": filing["filing_url"]!, "unit": "TWD", "accounting_basis": "IFRS",
                                    "values": ["operating": "120.25", "financing": "-12.5"]]
        var interim = annual.merging(["period_start": "2026-01-01", "period_end": "2026-06-30", "form": "10-Q",
                                      "filed_at": "2026-07-01", "accounting_basis": "US GAAP",
                                      "values": ["operating": "30.25", "capital_expenditure": "44.00"]]) { _, new in new }
        var object = response()
        object["cash_flow_statements"] = ["annual": [annual], "quarterly": [interim]]
        let history = try validated(object)
        precondition(history.cashFlowStatements?.annual.first?.amount(.financing) == Decimal(string: "-12.5"))
        precondition(history.cashFlowStatements?.annual.first?.freeCashFlow == nil)
        precondition(history.cashFlowStatements?.quarterly.first?.freeCashFlow == Decimal(string: "-13.75"))
        let revenueOnly = try validated(response())
        precondition(revenueOnly.archiveForMissingStatement(.cashFlow, period: .quarterly, archive: history)?
            .cashFlows(for: .quarterly, depth: .recent).first?.freeCashFlow == Decimal(string: "-13.75"))
        precondition(history.archiveForMissingStatement(.cashFlow, period: .quarterly, archive: history) == nil)
        object["cash_flow_statements"] = ["annual": [annual.merging(["annual_revenue": "300"]) { _, new in new }], "quarterly": [interim]]
        try mustReject(object)
        object["cash_flow_statements"] = ["annual": [annual], "quarterly": [interim, interim]]
        try mustReject(object)
        annual["values"] = ["operating": "120.25", "repurchases": "10"]
        object["cash_flow_statements"] = ["annual": [annual], "quarterly": [interim]]
        try mustReject(object)
        annual["values"] = ["operating": "120.25"]
        interim["values"] = ["operating": "30.25", "capital_expenditure": "-44.00"]
        object["cash_flow_statements"] = ["annual": [annual], "quarterly": [interim]]
        try mustReject(object)
        interim["values"] = ["operating": "30.25", "capital_expenditure": "44.00"]
        interim["period_start"] = "2026-02-01"
        object["cash_flow_statements"] = ["annual": [annual], "quarterly": [interim]]
        try mustReject(object)
        annual["filing_url"] = "https://www.sec.gov.example.org/wrong"
        object["cash_flow_statements"] = ["annual": [annual], "quarterly": []]
        try mustReject(object)
    }

    private static func verifySupplementalStatement() throws {
        var object = response()
        let current = point("40.32", start: "2025-01-01", end: "2025-12-31", filed: "2026-04-27", form: "20-F")
        var differentFiling = point("30", start: "2024-01-01", end: "2024-12-31", filed: "2026-04-27", form: "20-F")
        for key in ["accession", "filing_url"] {
            differentFiling[key] = differentFiling[key]?.replacingOccurrences(of: "000002", with: "000003")
        }
        let gross: [String: Any] = ["id": "gross_profit", "label": "Gross profit", "status": "available",
                                    "accounting_basis": "IFRS", "taxonomy": "ifrs-full", "concept": "GrossProfit",
                                    "unit": "TWD", "annual": [current, differentFiling], "quarterly": []]
        object["supplemental_metrics"] = [gross]
        let updated = try validated(object)
        let statements = updated.statements(for: .annual)
        precondition(statements.count == 1 && statements.first?.revenue.periodEnd == "2025-12-31")
        precondition(statements.first?.rows.last?.metric == .grossProfit)
        precondition(statements.first?.rows.last?.amount == Decimal(string: "40.32"))
        let revenueOnly = try validated(response())
        precondition(revenueOnly.archiveForMissingStatement(.income, period: .annual, archive: updated)?
            .statements(for: .annual).first?.revenue.periodEnd == "2025-12-31")
        precondition(revenueOnly.archiveForMissingStatement(.income, period: .quarterly, archive: updated) == nil)
        object["supplemental_metrics"] = [gross, gross]
        try mustReject(object)
        object["supplemental_metrics"] = [gross.merging(["unit": "TWD/shares"]) { _, value in value }]
        try mustReject(object)
    }

    private static func verifyOriginalTSMCashFlow() throws {
        let accession = "0001628280-26-025362"
        let directory = "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/"
        let report: [String: Any] = ["period_start": "2025-01-01", "period_end": "2025-12-31", "form": "20-F",
                                     "filed_at": "2026-04-16", "accession": accession, "unit": "TWD", "accounting_basis": "IFRS",
                                     "filing_url": directory + "\(accession)-index.htm", "document_url": directory + "tsm-20251231.htm",
                                     "retrieved_at": "2026-05-01T12:30:00Z",
                                     "values": ["operating": "110.25", "investing": "-12", "financing": "-9", "capital_expenditure": "44"]]
        let prior = report.merging(["period_start": "2024-01-01", "period_end": "2024-12-31"]) { _, new in new }
        let older = report.merging(["period_start": "2023-01-01", "period_end": "2023-12-31"]) { _, new in new }
        let viaFacts: [String: Any] = ["period_start": "2024-01-01", "period_end": "2024-12-31", "form": "20-F",
                                       "filed_at": "2025-04-01", "accession": "0001046179-25-000001", "unit": "TWD",
                                       "accounting_basis": "IFRS", "values": ["operating": "77"],
                                       "filing_url": "https://www.sec.gov/Archives/edgar/data/1046179/000104617925000001/0001046179-25-000001-index.html"]
        var object = response()
        object["filed_cash_flow_statements"] = [report, prior, older]
        object["cash_flow_statements"] = ["annual": [viaFacts], "quarterly": []]
        let current = try validated(object)
        let rows = current.cashFlows(for: .annual, depth: .recent)
        precondition(rows.map(\.periodEnd) == ["2025-12-31", "2024-12-31", "2023-12-31"])
        precondition(rows[0].freeCashFlow == Decimal(string: "66.25") && rows[1].documentUrl != nil)
        precondition(current.cashFlows(for: .quarterly, depth: .recent).isEmpty)
        let operating = current.metrics.first { $0.id == .cashFlow }!
        let chart = current.chartMetric(operating, depth: .extended)
        precondition(chart.status == .available && chart.unit == "TWD" && chart.accountingBasis == "IFRS")
        precondition(chart.annual.map(\.periodEnd) == rows.map(\.periodEnd) && chart.quarterly.isEmpty)
        precondition(chart.annual.first?.filingUrl == directory + "tsm-20251231.htm")
        precondition(chart.annual.first?.decimal == Decimal(string: "110.25"))
        precondition(current.reportedRevenue(period: .annual)?.concept == "Revenue")

        var withAudited = object
        withAudited["filed_cash_flow_statements"] = [
            report.merging(["annual_revenue": "200"]) { _, new in new },
            prior.merging(["annual_revenue": "160"]) { _, new in new },
            older.merging(["annual_revenue": "100"]) { _, new in new },
        ]
        var authoredMetrics = withAudited["metrics"] as! [[String: Any]]
        let previousFacts = point("50", start: "2022-01-01", end: "2022-12-31", filed: "2026-04-27", form: "20-F")
        let facts = (authoredMetrics[0]["annual"] as! [[String: String]]) + [previousFacts]
        authoredMetrics[0]["annual"] = facts
        withAudited["metrics"] = authoredMetrics
        let audited = try validated(withAudited)
        let auditedRevenue = audited.reportedRevenue(period: .annual)!
        precondition(auditedRevenue.annual.map(\.value) == ["200", "160", "100"])
        precondition(auditedRevenue.concept == OwnerFinancialHistory.auditedRevenueConcept && auditedRevenue.yearOverYear(quarterly: false)?.percent == 25)
        precondition(auditedRevenue.annual.first?.filingUrl == report["document_url"] as? String)
        precondition(audited.earlierCompanyFactsRevenue(before: auditedRevenue, depth: .recent)?.annual.map(\.value) == ["50"])
        precondition(audited.reportedRevenue(period: .quarterly)?.concept == "Revenue")

        var metrics = object["metrics"] as! [[String: Any]]
        let index = metrics.firstIndex { ($0["id"] as? String) == "operating_cash_flow" }!
        let newer = point("150", start: "2024-01-01", end: "2024-12-31", filed: "2026-04-27", form: "20-F")
        metrics[index] = metrics[index].merging(["status": "available", "accounting_basis": "IFRS", "taxonomy": "ifrs-full",
            "unit": "TWD", "concept": "CashFlowsFromUsedInOperatingActivities", "annual": [newer]]) { _, new in new }
        object["metrics"] = metrics
        let mergedHistory = try validated(object)
        let mergedChart = mergedHistory.chartMetric(mergedHistory.metrics[index], depth: .recent)
        precondition(mergedChart.annual.map(\.periodEnd) == rows.map(\.periodEnd))
        precondition(mergedChart.annual[1].value == "150" && mergedChart.annual[1].filingUrl == newer["filing_url"])

        let laterFacts = viaFacts.merging(["filed_at": "2026-04-27"]) { _, new in new }
        object["cash_flow_statements"] = ["annual": [laterFacts], "quarterly": []]
        let later = try validated(object)
        precondition(later.cashFlows(for: .annual, depth: .recent)[1].documentUrl == nil)

        for (key, value): (String, Any) in [("document_url", "https://example.com/report.htm"), ("unit", "USD"),
            ("filing_url", directory + "\(accession)-index.html"),
            ("retrieved_at", "2026-09-01T12:30:00Z"), ("period_start", "2025-02-01"),
            ("annual_revenue", "0"), ("annual_revenue", "-50"), ("annual_revenue", "5e2"),
            ("values", ["operating": "1", "investing": "2", "financing": "3", "repurchases": "4"])] {
            object["filed_cash_flow_statements"] = [report.merging([key: value]) { _, new in new }]
            try mustReject(object)
        }
        object["filed_cash_flow_statements"] = [report, prior, prior]
        try mustReject(object)
        object["filed_cash_flow_statements"] = [prior]
        try mustReject(object)
    }

    private static func verifyUpdateFinding() throws {
        let concise = "The filing reports higher operating expenses in the current period."
        let table = "Consolidated Statements of Operations\n\nYears Ended December 31\n\n2024\n\n2025\n\nRevenue"
        func content(summary: String, facts: [[String: Any]] = []) throws -> OwnerDraftContent {
            let object: [String: Any] = ["title": "Filing brief", "summary": summary, "facts": facts,
                                        "interpretations": [], "questions": []]
            return try ResearchJSON.decoder.decode(OwnerDraftContent.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let single = try content(summary: concise)
        let raw = try content(summary: table)
        let fact = ["text": concise, "citations": [], "qualifier": "Reported"] as [String: Any]
        let fallback = try content(summary: table, facts: [fact])
        precondition(single.updateFinding == concise)
        precondition(raw.updateFinding == nil)
        precondition(fallback.updateFinding == concise)
    }

    private static func request(company: ResearchCompany, form: String, accession: String,
                                filename: String = "fixture.htm") -> AutomatedFilingFigure.Request? {
        let issuer = String(Int(company.cik)!)
        let archive = accession.replacingOccurrences(of: "-", with: "")
        let item = OwnerFilingWatch.Item(symbol: company.symbol, eventId: "sec:\(company.cik):\(accession)", form: form,
                                        publishedAt: attempt, sourceUrl: "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(archive)/\(filename)",
                                        status: .ready, versionId: "research:" + String(repeating: "f", count: 64))
        return .init(item: item, company: company, session: UUID())
    }

    private static func verifyFeaturedFigure(_ history: OwnerFinancialHistory) throws {
        let accession = "0001046179-26-000002"
        let exact = request(company: company, form: "20-F", accession: accession)!
        let figure = exact.figure(from: history)!
        precondition(figure.change == Decimal(string: "0.3") && figure.basis == "IFRS" && figure.currency == "TWD")
        precondition(figure.current.start == "2025-01-01" && figure.prior.end == "2024-12-31")
        precondition(figure.currentSource == figure.priorSource)
        precondition(request(company: company, form: "10-K", accession: accession)?.figure(from: history) == nil)
        precondition(request(company: company, form: "20-F", accession: "0001046179-26-000999")?.figure(from: history) == nil)
        precondition(request(company: company, form: "8-K", accession: accession) == nil)
        let wrongIssuer = ResearchCompany(symbol: "TSM", name: "Fixture", cik: "0000320193")
        precondition(request(company: wrongIssuer, form: "20-F", accession: accession)?.figure(from: history) == nil)

        var distributed = response()
        var metrics = distributed["metrics"] as! [[String: Any]]
        var annual = metrics[0]["annual"] as! [[String: String]]
        let priorAccession = "0001046179-25-000001"
        annual[1]["accession"] = priorAccession
        annual[1]["filing_url"] = "https://www.sec.gov/Archives/edgar/data/1046179/000104617925000001/\(priorAccession)-index.html"
        annual[1]["filed_at"] = "2025-04-27"
        metrics[0]["annual"] = annual
        distributed["metrics"] = metrics
        let otherFilingFigure = exact.figure(from: try validated(distributed))
        precondition(otherFilingFigure?.priorSource.lastPathComponent == "\(priorAccession)-index.html")
        annual[1]["filed_at"] = "2026-05-27"
        metrics[0]["annual"] = annual
        distributed["metrics"] = metrics
        let futureBaseline = try validated(distributed)
        precondition(exact.figure(from: futureBaseline) == nil)
    }

    private static func verifyAnnualProspectus() throws {
        let current = ["period_start": "2025-01-01", "period_end": "2025-12-31", "value": "130000000"]
        let prior = ["period_start": "2024-01-01", "period_end": "2024-12-31", "value": "100000000"]
        var report: [String: Any] = ["accession": "0002130357-26-000002", "filed_at": "2026-07-01",
                                     "original_url": "https://www.sec.gov/Archives/edgar/data/2130357/000213035726000002/fixture.htm",
                                     "retrieved_at": attempt, "currency": "USD", "accounting_basis": "US GAAP", "current": current, "prior": prior]

        func validate(_ report: [String: Any]) throws -> OwnerANTAnnualReport {
            let object: [String: Any] = ["schema_version": "ant-prospectus-annual-v1", "symbol": "ANT", "cik": "0002130357",
                                         "status": "available", "report": report]
            let receipt = try ResearchJSON.decoder.decode(OwnerANTAnnualReport.self, from: JSONSerialization.data(withJSONObject: object))
            try receipt.validate(now: ISO8601DateFormatter().date(from: attempt)!)
            return receipt
        }

        let receipt = try validate(report)
        guard let annual = receipt.report else { preconditionFailure("A verified annual pair is required") }
        precondition(annual.current.change(from: annual.prior) == Decimal(string: "0.3"))
        let company = ResearchCompany(symbol: "ANT", name: "Anthropic", cik: receipt.cik)
        let exact = request(company: company, form: "424B4", accession: annual.accession)!
        precondition(exact.figure(from: receipt)?.change == Decimal(string: "0.3"))
        precondition(request(company: company, form: "424B4", accession: annual.accession, filename: "another.htm")?.figure(from: receipt) == nil)
        precondition(request(company: company, form: "424B4", accession: "0002130357-26-000999")?.figure(from: receipt) == nil)
        report["current"] = current.merging(["period_end": "2025-09-30"]) { _, replacement in replacement }
        do {
            _ = try validate(report)
            preconditionFailure("Interim period accepted as an audited year")
        } catch OwnerResearchError.invalidResponse { }
        report["current"] = current
        report["original_url"] = "https://www.sec.gov/Archives/edgar/data/1046179/000213035726000002/fixture.htm"
        do {
            _ = try validate(report)
            preconditionFailure("A different issuer's report was accepted")
        } catch OwnerResearchError.invalidResponse { }
    }

    private static func verifyFiledQuarter() throws {
        let accession = "0001046179-26-000002"
        let archive = "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000002/"
        let current = ["period_start": "2026-04-01", "period_end": "2026-06-30", "value": "130260000"]
        let prior = ["period_start": "2025-04-01", "period_end": "2025-06-30", "value": "100200000"]
        var report: [String: Any] = ["accession": accession, "filing_url": archive + accession + "-index.htm",
                                     "exhibit_url": archive + "fixture.htm", "filed_at": "2026-07-01", "retrieved_at": attempt,
                                     "currency": "TWD", "accounting_basis": "Taiwan-endorsed IAS 34", "current": current, "prior": prior]

        func validate(_ report: [String: Any], history: [Any]? = nil) throws -> OwnerTSMQuarterReport {
            var object: [String: Any] = ["schema_version": "tsm-quarter-report-v1", "symbol": "TSM", "cik": company.cik,
                                         "status": "available", "report": report]
            if let history { object["quarter_history"] = history }
            let receipt = try ResearchJSON.decoder.decode(OwnerTSMQuarterReport.self, from: JSONSerialization.data(withJSONObject: object))
            try receipt.validate(now: ISO8601DateFormatter().date(from: attempt)!)
            return receipt
        }

        let receipt = try validate(report)
        precondition(receipt.report?.yearOverYear == Decimal(string: "0.3"))
        precondition(receipt.report?.verifiedDilutedEPS == nil)
        let eps = ["unit": "TWD per diluted ordinary share", "current": "27.25", "prior": "15.36",
                   "source_sha256": String(repeating: "a", count: 64)]
        let withEPS = try validate(report.merging(["diluted_eps": eps]) { _, new in new })
        precondition(withEPS.report?.verifiedDilutedEPS?.currency == "TWD")
        precondition(withEPS.report?.verifiedDilutedEPS?.current.amount == Decimal(string: "27.25"))
        precondition(withEPS.report?.verifiedDilutedEPS?.prior.end == "2025-06-30")
        for change in [["unit": "USD per ADR"], ["prior": "15.3"], ["source_sha256": "invented"]] {
            let invalid = eps.merging(change) { _, new in new }
            do {
                _ = try validate(report.merging(["diluted_eps": invalid]) { _, new in new })
                preconditionFailure("Invalid per-share data accepted")
            } catch OwnerResearchError.invalidResponse { }
        }
        let now = ISO8601DateFormatter().date(from: attempt)!
        precondition(receipt.historyPoints(now: now).count == 2)
        let earlyID = "0001046179-26-000001"
        let earlyArchive = "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000001/"
        let earlier: [String: Any] = ["accession": earlyID, "filing_url": earlyArchive + earlyID + "-index.htm",
                                      "exhibit_url": earlyArchive + "previous.htm", "filed_at": "2026-05-02", "retrieved_at": attempt,
                                      "currency": "TWD", "accounting_basis": "Taiwan-endorsed IAS 34",
                                      "current": ["period_start": "2026-01-01", "period_end": "2026-03-31", "value": "110000000"],
                                      "prior": ["period_start": "2025-01-01", "period_end": "2025-03-31", "value": "90000000"]]
        let mixed = try validate(report, history: ["unreadable", earlier]).historyPoints(now: now)
        precondition(mixed.map(\.periodEnd) == ["2026-06-30", "2026-03-31", "2025-06-30", "2025-03-31"])
        precondition(mixed[1].decimal == 110_000_000 && mixed[1].filingUrl == earlyArchive + "previous.htm")
        let repeated = try validate(report, history: [earlier, earlier]).historyPoints(now: now)
        precondition(repeated.count == 4)
        let unsupported = try validate(report, history: [earlier, earlier, earlier]).historyPoints(now: now)
        precondition(unsupported.count == 2)
        let invalidEarlier = earlier.merging(["currency": "USD"]) { _, replacement in replacement }
        let isolated = try validate(report, history: [invalidEarlier]).historyPoints(now: now)
        precondition(isolated.count == 2)
        let exact = request(company: company, form: "6-K", accession: accession)!
        precondition(exact.figure(from: receipt)?.change == Decimal(string: "0.3"))
        precondition(exact.figure(from: receipt)?.currentSource == exact.figure(from: receipt)?.priorSource)
        precondition(request(company: company, form: "6-K", accession: "0001046179-26-000999")?.figure(from: receipt) == nil)
        report["current"] = current.merging(["period_start": "2026-01-01"]) { _, replacement in replacement }
        do {
            _ = try validate(report)
            preconditionFailure("A half-year statement was accepted as a quarter")
        } catch OwnerResearchError.invalidResponse { }
        report["current"] = current
        report["exhibit_url"] = archive + "fixture.htm?url=https://example.org"
        do {
            _ = try validate(report)
            preconditionFailure("An unbound exhibit was accepted")
        } catch OwnerResearchError.invalidResponse { }
    }

    @MainActor private static func verifySessionCache(_ history: OwnerFinancialHistory) async throws {
        let instant = ISO8601DateFormatter().date(from: attempt)!
        var clock = instant
        var reads = 0
        var extendedReads = 0
        var holdReads = false
        var pending: [CheckedContinuation<OwnerFinancialHistory, Error>] = []
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = OwnerResearchStore(files: ResearchFileStore(directory: directory), now: { clock }, factory: { _, _ in
            OwnerResearchLoaders(companies: { ResearchCompany.initial },
                                 drafts: { _ in throw OwnerResearchError.offline },
                                 draft: { _, _ in throw OwnerResearchError.offline },
                                 financialHistory: { _ in
                                     reads += 1
                                     guard holdReads else { return history }
                                     return try await withCheckedThrowingContinuation { pending.append($0) }
                                 },
                                 extendedFinancialHistory: { _ in extendedReads += 1; return history })
        })

        func connect() async throws {
            try owner.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "f", count: 64))
            for _ in 0..<100 {
                if owner.isConnected { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            preconditionFailure("Could not connect the local fixture transport")
        }

        func waitForPendingRead(_ count: Int) async throws {
            for _ in 0..<100 {
                if pending.count >= count { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            preconditionFailure("The shared history read did not reach the fixture")
        }

        try await connect()
        _ = try await owner.readFinancialHistory(for: company)
        _ = try await owner.readFinancialHistory(for: company)
        precondition(reads == 1)
        _ = try await owner.readFinancialHistory(for: company, depth: .extended)
        _ = try await owner.readFinancialHistory(for: company, depth: .extended)
        precondition(reads == 1 && extendedReads == 1)
        try await connect()
        _ = try await owner.readFinancialHistory(for: company)
        precondition(reads == 2)
        _ = try await owner.readFinancialHistory(for: company, depth: .extended)
        precondition(extendedReads == 2)
        clock = instant.addingTimeInterval(301)
        _ = try await owner.readFinancialHistory(for: company)
        precondition(reads == 3)

        holdReads = true
        let first = Task { try await owner.readFinancialHistory(for: company) }
        try await waitForPendingRead(1)
        let second = Task { try await owner.readFinancialHistory(for: company) }
        try await Task.sleep(for: .milliseconds(15))
        precondition(reads == 4 && pending.count == 1, "Overview loads share the same pending read")
        first.cancel()
        pending[0].resume(returning: history)
        guard case .failure(let cancelled) = await first.result, cancelled is CancellationError else {
            preconditionFailure("A canceled screen received shared history")
        }
        let shared = try await second.value
        precondition(shared.symbol == company.symbol && reads == 4, "The other screen still receives the shared receipt")

        let previousSession = Task { try await owner.readFinancialHistory(for: company) }
        try await waitForPendingRead(2)
        clock = instant
        try await connect()
        let newSession = Task { try await owner.readFinancialHistory(for: company) }
        try await waitForPendingRead(3)
        pending[1].resume(returning: history)
        guard case .failure(let cancelled) = await previousSession.result, cancelled is CancellationError else {
            preconditionFailure("The earlier session completed after replacement")
        }
        let sameNewSession = Task { try await owner.readFinancialHistory(for: company) }
        try await Task.sleep(for: .milliseconds(15))
        precondition(reads == 6 && pending.count == 3, "An expired session did not disturb the replacement read")
        pending[2].resume(returning: history)
        _ = try await newSession.value
        _ = try await sameNewSession.value
    }
}
