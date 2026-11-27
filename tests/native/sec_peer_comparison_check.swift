/// Focused regression for comparing two SEC listings' annual and quarterly figures. Authored receipts only.
@main enum SECPeerComparisonCheck {
    typealias Point = OwnerFinancialHistory.Point
    typealias Metric = SECListingDetailReceipt.Metric

    static let nvda = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "Nasdaq")
    static let amd = SECListing(symbol: "AMD", name: "ADVANCED MICRO DEVICES INC", cik: "0000002488", exchange: "Nasdaq")
    static let goog = SECListing(symbol: "GOOG", name: "Alphabet Inc.", cik: "0001652044", exchange: "Nasdaq")
    static let googl = SECListing(symbol: "GOOGL", name: "Alphabet Inc.", cik: "0001652044", exchange: "Nasdaq")
    static let tsm = SECListing(symbol: "TSM", name: "TAIWAN SEMICONDUCTOR MANUFACTURING CO LTD", cik: "0001046179", exchange: "NYSE")

    static func point(_ value: String, _ start: String, _ end: String, issuer: String = "1045810", accession: String = "0000000000-25-000001", form: String = "10-K") -> Point {
        .init(value: value, periodStart: start, periodEnd: end, form: form, filedAt: end, accession: accession,
              filingUrl: "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/doc.htm")
    }

    static func metric(_ id: String, basis: String = "US GAAP", unit: String = "USD", _ points: [Point]) -> Metric {
        .init(id: id, label: id == "revenue" ? "Revenue" : id, unit: unit, accountingBasis: basis, points: points)
    }

    static func receipt(_ listing: SECListing, _ metrics: [Metric]) -> SECListingDetailReceipt {
        .init(schemaVersion: "sec-listing-detail-v1", listing: listing, filingsRetrievedAt: nil, financialsRetrievedAt: "2026-11-23T12:00:00Z",
              filings: [], annualMetrics: metrics)
    }

    static func main() {
        // Peers: another issuer only; aliases of the same issuer and the same listing are rejected.
        precondition(SECPeerComparison.rejection(first: nvda, candidate: amd) == nil)
        precondition(SECPeerComparison.rejection(first: nvda, candidate: nvda) == .sameListing)
        let updatedNVIDIA = SECListing(symbol: nvda.symbol, name: "NVIDIA Corporation", cik: nvda.cik, exchange: nvda.exchange)
        precondition(SECPeerComparison.rejection(first: nvda, candidate: updatedNVIDIA) == .sameListing)
        precondition(SECPeerComparison.rejection(first: goog, candidate: googl) == .sameIssuer, "share classes of one issuer aren't peers")
        let otherExchange = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "NYSE")
        precondition(SECPeerComparison.rejection(first: nvda, candidate: otherExchange) == .sameIssuer)
        precondition(SECPeerComparison.rejection(first: nvda, candidate: SECListing(symbol: "x y", name: "Bad", cik: "1", exchange: "OTC")) == .invalid)
        let merged = SECPeerComparison.searchMatches(included: [nvda, googl], verified: [goog, updatedNVIDIA, otherExchange], query: "nvda")
        precondition(merged.map(\.id) == [nvda.id, otherExchange.id, goog.id, googl.id])
        precondition(merged.first?.name == updatedNVIDIA.name)

        let historyBytes = try! Data(contentsOf: URL(filePath: "App/IncludedFinancials/Listed-histories.json"))
        let histories = try! ResearchJSON.decoder.decode([String: SECListingDetailReceipt].self, from: historyBytes)
        let astera = histories["0001736297:ALAB:Nasdaq"]!
        let arista = histories["0001596532:ANET:NYSE"]!
        let credo = histories["0001807794:CRDO:Nasdaq"]!
        let marvell = histories["0001835632:MRVL:Nasdaq"]!
        let analog = histories["0000006281:ADI:Nasdaq"]!
        let workday = histories["0001327811:WDAY:Nasdaq"]!
        let reportPairCheckDate = ResearchDate.parse("2026-11-26T15:00:00Z")!
        let analogCash = analog.validatedCashFlows(now: reportPairCheckDate)
        let annualCash = SECPeerComparison.addingCashStatements(to: [], reports: analogCash.annual + analogCash.interim,
                                                               listing: analog.listing, period: .annual)
        let cashPoint = annualCash.first { $0.id == "free_cash_flow" }?.points.first
        precondition(cashPoint?.decimal == 5_452_635_000 && cashPoint?.periodEnd == "2026-10-31")
        precondition(cashPoint?.filingUrl == (analogCash.annual[0].documentUrl ?? analogCash.annual[0].filingUrl))
        let standaloneCash = SECPeerComparison.addingCashStatements(to: [], reports: analogCash.interim,
                                                                   listing: analog.listing, period: .quarterly)
        let standalonePoints = standaloneCash.first { $0.id == "free_cash_flow" }?.points ?? []
        precondition(standalonePoints.first?.periodEnd == "2026-01-31" && standalonePoints.first?.decimal == 1_259_202_000)
        precondition(!standalonePoints.contains { ["2026-05-02", "2026-08-01"].contains($0.periodEnd) })
        precondition(SECPeerComparison.addingCashStatements(to: [], reports: analogCash.annual,
                                                            listing: workday.listing, period: .annual).isEmpty)
        let disney = histories["0001744489:DIS:NYSE"]!
        let netflix = histories["0001065280:NFLX:Nasdaq"]!
        let disneyCash = disney.validatedCashFlows(now: reportPairCheckDate)
        let existingFlow = disney.annualMetrics.first { $0.id == "operating_cash_flow" }!
        let shorterFlow = metric(existingFlow.id, Array(existingFlow.points.dropFirst()))
        let disneyMetrics = SECPeerComparison.addingCashStatements(to: [shorterFlow], reports: disneyCash.annual,
                                                                    listing: disney.listing, period: .annual)
        let augmented = disneyMetrics.first { $0.id == "operating_cash_flow" }!
        precondition(augmented.points.first?.periodEnd == "2026-10-03" && augmented.points.first?.decimal == 19_270_000_000)
        let originalOperating = disneyCash.annual.first { $0.periodEnd == "2026-10-03" }!
        precondition(augmented.points.first?.filingUrl == (originalOperating.documentUrl ?? originalOperating.filingUrl))
        func cashPointKeys(_ points: [Point]) -> [[String]] {
            points.map { [$0.periodStart, $0.periodEnd, $0.value, $0.accession, $0.filingUrl] }
        }
        precondition(cashPointKeys(Array(augmented.points.dropFirst())) == cashPointKeys(shorterFlow.points))
        let incompatible = metric(existingFlow.id, unit: "EUR", shorterFlow.points)
        let otherBasis = SECPeerComparison.addingCashStatements(to: [incompatible], reports: disneyCash.annual,
                                                                 listing: disney.listing, period: .annual)
        precondition(cashPointKeys(otherBasis.first!.points) == cashPointKeys(incompatible.points))
        let netflixMetrics = SECPeerComparison.addingCashStatements(to: netflix.annualMetrics,
            reports: netflix.validatedCashFlows(now: reportPairCheckDate).annual, listing: netflix.listing, period: .annual)
        let investingID = "investing_cash_flow", financingID = "financing_cash_flow"
        let earlierInvesting = disneyMetrics.first { $0.id == investingID }?.points.first { $0.periodEnd == "2024-09-28" }
        precondition(earlierInvesting?.decimal == -6_881_000_000 && earlierInvesting?.form == "10-K")
        for (id, disAmount, nflxAmount) in [(investingID, -7_893_000_000, 1_041_688_000), (financingID, -10_299_000_000, -10_345_623_000)] {
            let a = disneyMetrics.first { $0.id == id }!, b = netflixMetrics.first { $0.id == id }!
            let row = SECPeerComparison.latestReportedRow(first: a, second: b, firstListing: disney.listing,
                                                          secondListing: netflix.listing, period: .annual)!
            precondition(SECPeerComparison.isCashMetric(id) && SECPeerComparison.sharedMetrics([a], [b]) == [id])
            precondition(row.first?.decimal == Decimal(disAmount) && row.second?.decimal == Decimal(nflxAmount))
            precondition(row.status == .differentClose)
        }
        let cashMarginID = "free_cash_flow_margin"
        func annualCashMargin(_ receipt: SECListingDetailReceipt) -> Metric? {
            let cash = receipt.validatedCashFlows(now: reportPairCheckDate)
            let figures = SECPeerComparison.addingCashStatements(to: receipt.annualMetrics, reports: cash.annual,
                                                                 listing: receipt.listing, period: .annual)
            return SECPeerComparison.includingMargins(figures).first { $0.id == cashMarginID }
        }
        let analogCashMargin = annualCashMargin(analog)!
        let workdayCashMargin = annualCashMargin(workday)!
        let cashMargins = SECPeerComparison.latestReportedRow(first: analogCashMargin, second: workdayCashMargin,
            firstListing: analog.listing, secondListing: workday.listing, period: .annual)!
        precondition(analogCashMargin.unit == "%" && analogCashMargin.displayLabel == "Free cash flow margin"
                     && analogCashMargin.accountingBasis == "US GAAP")
        precondition(cashMargins.first!.decimal! > Decimal(string: "35.92")! && cashMargins.first!.decimal! < Decimal(string: "35.93")!)
        precondition(cashMargins.second!.decimal! > Decimal(string: "29.07")! && cashMargins.second!.decimal! < Decimal(string: "29.08")!)
        precondition(cashMargins.first?.filingUrl == cashPoint?.filingUrl && cashMargins.status == .differentClose)
        precondition(SECPeerComparison.sharedMetrics([analogCashMargin], [workdayCashMargin]) == [cashMarginID])
        precondition(SECPeerComparison.marginFormula(cashMarginID)?.contains("same filing and period") == true)
        let cashProvenance = SECPeerComparison.History(figures: [], includedPeriods: ["free_cash_flow": ["2025-12-31"]])
        precondition(cashProvenance.usesIncluded(cashMarginID, ending: "2025-12-31"))
        precondition(!cashProvenance.usesIncluded(cashMarginID, ending: "2024-12-31"))
        let cashMarginCSV = SECPeerComparison.csv(period: .annual, mode: "Reported", figures: [
            .init(listing: analog.listing, metric: analogCashMargin, current: cashMargins.first),
        ])!
        precondition(cashMarginCSV.contains("\"Free cash flow margin\",\"Annual\",\"Reported\",\"%\"")
                     && cashMarginCSV.contains(cashPoint!.filingUrl))
        let cashBase = metric("revenue", [point("100", "2025-01-01", "2025-12-31")])
        let negative = point("-20", "2025-01-01", "2025-12-31")
        let negativeFlow = metric("free_cash_flow", [negative])
        precondition(SECPeerComparison.includingMargins([cashBase, negativeFlow]).first { $0.id == cashMarginID }?.points.first?.decimal == -20)
        let differentStart = metric("free_cash_flow", [point("20", "2025-07-01", "2025-12-31")])
        let differentDocument = metric("free_cash_flow", [point("20", "2025-01-01", "2025-12-31", issuer: "2488")])
        for badFlow in [differentStart, differentDocument, metric("free_cash_flow", unit: "TWD", [negative]),
                        metric("free_cash_flow", basis: "IFRS", [negative]), metric("free_cash_flow", [negative, negative])] {
            precondition(!SECPeerComparison.includingMargins([cashBase, badFlow]).contains { $0.id == cashMarginID })
        }
        let analogBalances = analog.validatedBalanceSheets(now: reportPairCheckDate).interim
        let workdayBalances = workday.validatedBalanceSheets(now: reportPairCheckDate).interim
        let analogLines = SECPeerComparison.balanceMetrics(analogBalances, listing: analog.listing)
        let workdayLines = SECPeerComparison.balanceMetrics(workdayBalances, listing: workday.listing)
        let analogAssets = analogLines.first { $0.id == "balance_assets" }!
        let workdayAssets = workdayLines.first { $0.id == "balance_assets" }!
        precondition(SECPeerComparison.sharedMetrics(analogLines, workdayLines) == ["balance_cash", "balance_assets", "balance_parent_equity"])
        precondition(SECPeerComparison.balanceMetrics(analogBalances, listing: workday.listing).isEmpty)
        let assetRows = SECPeerComparison.rows(first: analogAssets, second: workdayAssets, firstListing: analog.listing,
                                               secondListing: workday.listing, period: .quarterly)
        let assetPair = SECPeerComparison.latestAlignedRow(in: assetRows, period: .quarterly, asOf: true)!
        precondition(assetPair.first?.decimal == 48_424_417_000 && assetPair.second?.decimal == 15_857_000_000)
        precondition(assetPair.status == .comparable(difference: 32_567_417_000, higher: analog.listing))
        precondition(SECPeerComparison.latestReportedRow(first: analogAssets, second: workdayAssets, firstListing: analog.listing,
                                                         secondListing: workday.listing, period: .quarterly)?.status == .differentClose)
        let assetCSV = SECPeerComparison.csv(period: .quarterly, mode: "Reported", figures: [
            .init(listing: analog.listing, metric: analogAssets, current: assetPair.first),
        ])!
        precondition(assetCSV.contains("\"US GAAP\",\"\",\"2026-08-01\"") && assetCSV.contains(analogBalances[0].filingUrl))
        let ratioID = "balance_liabilities_to_assets"
        let asml = histories["0000937966:ASML:Nasdaq"]!
        let asmlAnnual = asml.validatedBalanceSheets(now: reportPairCheckDate).annual
        let asteraAnnual = astera.validatedBalanceSheets(now: reportPairCheckDate).annual
        let asmlRatio = SECPeerComparison.balanceMetrics(asmlAnnual, listing: asml.listing).first { $0.id == ratioID }!
        let asteraRatio = SECPeerComparison.balanceMetrics(asteraAnnual, listing: astera.listing).first { $0.id == ratioID }!
        precondition(asmlAnnual.first?.unit == "EUR" && asteraAnnual.first?.unit == "USD")
        precondition(SECPeerComparison.sharedMetrics([asmlRatio], [asteraRatio]) == [ratioID])
        let ratios = SECPeerComparison.rows(first: asmlRatio, second: asteraRatio, firstListing: asml.listing,
                                           secondListing: astera.listing)
        let alignedRatios = SECPeerComparison.latestAlignedRow(in: ratios, period: .annual, asOf: true)!
        precondition(alignedRatios.first?.periodEnd == "2025-12-31" && alignedRatios.second?.periodEnd == "2025-12-31")
        precondition(alignedRatios.first?.filingUrl == asmlAnnual[0].filingUrl && alignedRatios.second?.filingUrl == asteraAnnual[0].filingUrl)
        let expectedRatio = alignedRatios.first!.decimal!
        let peerRatio = alignedRatios.second!.decimal!
        precondition(expectedRatio > Decimal(string: "61.21")! && expectedRatio < Decimal(string: "61.22")!)
        precondition(peerRatio > Decimal(string: "10.97")! && peerRatio < Decimal(string: "10.98")!)
        precondition(alignedRatios.status == .comparable(difference: expectedRatio - peerRatio, higher: asml.listing))
        let ratioCSV = SECPeerComparison.csv(period: .annual, mode: "Reported", figures: [
            .init(listing: asml.listing, metric: asmlRatio, current: alignedRatios.first),
            .init(listing: astera.listing, metric: asteraRatio, current: alignedRatios.second),
        ])!
        precondition(ratioCSV.contains("\"Liabilities / assets\",\"Annual\",\"Reported\",\"%\",\"US GAAP\",\"\",\"2025-12-31\""))
        precondition(ratioCSV.contains(asmlAnnual[0].filingUrl) && ratioCSV.contains(asteraAnnual[0].filingUrl))
        let lam = histories["0000707549:LRCX:Nasdaq"]!
        let lamRatios = SECPeerComparison.balanceMetrics(lam.validatedBalanceSheets(now: reportPairCheckDate).annual, listing: lam.listing)
        let lamRatio = lamRatios.first { $0.id == ratioID }!
        precondition(SECPeerComparison.latestReportedRow(first: asmlRatio, second: lamRatio, firstListing: asml.listing,
                                                         secondListing: lam.listing, period: .annual)?.status == .differentClose)
        let spotify = histories["0001639920:SPOT:NYSE"]!
        let spotifyRatio = SECPeerComparison.balanceMetrics(spotify.validatedBalanceSheets(now: reportPairCheckDate).annual,
                                                             listing: spotify.listing).first { $0.id == ratioID }!
        precondition(SECPeerComparison.latestReportedRow(first: asmlRatio, second: spotifyRatio, firstListing: asml.listing,
                                                         secondListing: spotify.listing, period: .annual)?.status == .differentBasis)
        let archivedBalance = asmlAnnual[0]
        func single(_ values: [String: String]) -> OwnerFinancialHistory.BalanceSheets.Balance {
            .init(asOf: archivedBalance.asOf, form: archivedBalance.form, filedAt: archivedBalance.filedAt,
                  accession: archivedBalance.accession, filingUrl: archivedBalance.filingUrl, unit: archivedBalance.unit,
                  accountingBasis: archivedBalance.accountingBasis, values: values)
        }
        for unavailable in [[single(["assets": "100"])], [single(["liabilities": "75"])],
                            [single(["assets": "0", "liabilities": "75"])], [single(["assets": "100", "liabilities": "-1"])],
                            [archivedBalance, archivedBalance]] {
            precondition(!SECPeerComparison.balanceMetrics(unavailable, listing: asml.listing).contains { $0.id == ratioID })
        }
        precondition(single(["assets": "100", "liabilities": "120"]).liabilitiesAsPercentOfAssets == 120)
        precondition(single(["assets": "100", "liabilities": "0"]).liabilitiesAsPercentOfAssets == 0)
        let analogRevenue = analog.validatedQuarterlyMetrics(now: reportPairCheckDate).first { $0.id == "revenue" }!
        let workdayRevenue = workday.validatedQuarterlyMetrics(now: reportPairCheckDate).first { $0.id == "revenue" }!
        let firstQuarter = point("125", "2026-07-01", "2026-09-30", issuer: "1652044",
                                 accession: "0001652044-26-000080", form: "10-Q")
        let priorQuarter = point("100", "2025-07-01", "2025-09-30", issuer: "1652044",
                                 accession: "0001652044-25-000080", form: "10-Q")
        let wrongIssuer = point("900", "2026-10-01", "2026-12-31", form: "10-Q")
        let revenueForGlance = metric("revenue", [priorQuarter, firstQuarter, wrongIssuer])
        let originalEPS = point("2.50", firstQuarter.periodStart, firstQuarter.periodEnd, issuer: "1652044",
                                accession: firstQuarter.accession, form: "10-Q")
        let singleQuarter = SECPeerComparison.latestQuarterlyStatement(
            in: [revenueForGlance, metric("diluted_eps", unit: "USD/shares", [originalEPS])], listing: googl)
        precondition(singleQuarter?.amount == 125 && singleQuarter?.priorRevenue == 100 && singleQuarter?.dilutedEPS == Decimal(2.5))
        precondition(singleQuarter?.point.accession == firstQuarter.accession && singleQuarter?.source.absoluteString == firstQuarter.filingUrl)
        precondition(singleQuarter?.revenueGrowth?.percent == 25
                     && singleQuarter?.revenueGrowth?.prior.filingUrl == priorQuarter.filingUrl)
        let anotherFilingEPS = point("3.75", firstQuarter.periodStart, firstQuarter.periodEnd, issuer: "1652044",
                                     accession: "0001652044-26-000090", form: "10-Q/A")
        precondition(SECPeerComparison.latestQuarterlyStatement(
            in: [revenueForGlance, metric("diluted_eps", unit: "USD/shares", [anotherFilingEPS])], listing: googl)?.dilutedEPS == nil)
        let revisedQuarter = point("132", firstQuarter.periodStart, firstQuarter.periodEnd, issuer: "1652044",
                                  accession: "0001652044-26-000090", form: "10-Q/A")
        let conflictingRevenue = metric("revenue", [priorQuarter, firstQuarter, revisedQuarter])
        let conflictingQuarter = SECPeerComparison.latestQuarterlyStatement(in: [conflictingRevenue], listing: googl)
        precondition(conflictingQuarter?.amount == 125 && conflictingQuarter?.revenueGrowth == nil)
        let fullYear = point("500", "2025-01-01", "2025-12-31", issuer: "1652044")
        precondition(SECPeerComparison.latestQuarterlyStatement(in: [metric("revenue", [fullYear])], listing: goog) == nil)
        let nearby = SECPeerComparison.quarterlyStatement(in: [revenueForGlance], listing: googl, endingNear: "2025-10-15")
        precondition(nearby?.point.periodEnd == priorQuarter.periodEnd && nearby?.source.absoluteString == priorQuarter.filingUrl)
        precondition(SECPeerComparison.quarterlyStatement(in: [revenueForGlance], listing: googl, endingNear: "2026-12-31") == nil)
        precondition(SECPeerComparison.nearbyQuarter(["2026-10-10", "2026-09-30", "bad"], endingNear: "2026-10-05") { $0 } == "2026-09-30")
        precondition(SECPeerComparison.nearbyQuarter(["2026-11-14"], endingNear: "2026-09-30") { $0 } == "2026-11-14")
        precondition(SECPeerComparison.nearbyQuarter(["2026-11-15"], endingNear: "2026-09-30") { $0 } == nil)

        let releases = try! ResearchJSON.decoder.decode([String: [OwnerFilingWatch.Item]].self,
            from: Data(contentsOf: URL(filePath: "App/IncludedFinancials/Listed-earnings-history.json")))
        let releaseCapturedBy = ResearchDate.parse("2026-11-27T16:00:00Z")!
        let oldRelease = releases[lam.listing.id]!.first { $0.verifiedRevenue(now: releaseCapturedBy)?.current.periodEnd == "2022-12-25" }!
        let pinned = SECPeerComparison.QuarterlyRelease(oldRelease, listing: lam.listing, now: releaseCapturedBy)
        precondition(pinned?.id == oldRelease.eventId && pinned?.revenue.current.amountMillions == Decimal(string: "5277.569"))
        precondition(pinned?.revenue.exhibit == oldRelease.verifiedRevenue(now: releaseCapturedBy)?.exhibit)
        precondition(SECPeerComparison.QuarterlyRelease(oldRelease, listing: lam.listing, now: reportPairCheckDate) == nil)
        precondition(SECPeerComparison.QuarterlyRelease(oldRelease, listing: amd, now: releaseCapturedBy) == nil)
        let archiveFallback = SECPeerComparison.addingIncludedHistory(verified: [analogRevenue], included: [analogRevenue, analogAssets],
                                                                    listing: analog.listing, period: .quarterly)
        precondition(archiveFallback.figures.map(\.id) == ["revenue", "balance_assets"])
        precondition(archiveFallback.includedPeriods["revenue"] == nil)
        precondition(archiveFallback.usesIncluded("balance_assets", ending: analogAssets.points[0].periodEnd))
        let short = Metric(id: analogRevenue.id, label: analogRevenue.label, unit: analogRevenue.unit,
                           accountingBasis: analogRevenue.accountingBasis, points: Array(analogRevenue.points.prefix(1)),
                           revenueConcept: analogRevenue.revenueConcept, revenueNetOfInterest: analogRevenue.revenueNetOfInterest)
        let extended = SECPeerComparison.addingIncludedHistory(verified: [short], included: [analogRevenue], listing: analog.listing, period: .quarterly)
        let stitched = extended.figures[0]
        precondition(stitched.points.map(\.periodEnd) == analogRevenue.points.map(\.periodEnd))
        precondition(stitched.points[0].filingUrl == short.points[0].filingUrl && !extended.usesIncluded("revenue", ending: stitched.points[0].periodEnd))
        precondition(extended.usesIncluded("revenue", ending: stitched.points[1].periodEnd)
                     && extended.usesIncluded("operating_margin", ending: stitched.points[1].periodEnd))
        precondition(SECPeerComparison.yearOverYearRevenue(stitched, listing: analog.listing, period: .quarterly)
            .values.contains { extended.usesIncluded("revenue", ending: $0.prior.periodEnd) })
        for incompatible in [metric("revenue", basis: "IFRS", analogRevenue.points), metric("revenue", unit: "TWD", analogRevenue.points)] {
            let rejected = SECPeerComparison.addingIncludedHistory(verified: [short], included: [incompatible],
                                                                 listing: analog.listing, period: .quarterly)
            precondition(rejected.figures[0].points.count == 1 && rejected.includedPeriods.isEmpty)
        }
        var netArchive = metric("revenue", [priorQuarter])
        netArchive.revenueNetOfInterest = true
        let shifted = point("99", "2026-07-03", "2026-10-02", issuer: "1652044", accession: "0001652044-26-000099", form: "10-Q")
        let sparse = SECPeerComparison.addingIncludedHistory(verified: [metric("revenue", [firstQuarter])],
            included: [metric("revenue", [shifted, priorQuarter, wrongIssuer, fullYear])], listing: googl, period: .quarterly)
        precondition(sparse.figures[0].points.map(\.value) == ["125", "100"])
        let changedBasis = SECPeerComparison.addingIncludedHistory(verified: [metric("revenue", [firstQuarter])],
            included: [netArchive], listing: googl, period: .quarterly)
        precondition(changedBasis.figures[0].points.map(\.value) == ["125"] && changedBasis.includedPeriods.isEmpty)
        let mismatchedLatest = SECPeerComparison.rows(first: analogRevenue, second: workdayRevenue,
                                                     firstListing: analog.listing, secondListing: workday.listing, period: .quarterly)
        let alignedADI = SECPeerComparison.latestAlignedRow(in: mismatchedLatest, period: .quarterly)
        let newestADI = SECPeerComparison.latestReportedRow(first: analogRevenue, second: workdayRevenue,
                                                         firstListing: analog.listing, secondListing: workday.listing, period: .quarterly)
        precondition(alignedADI?.first?.periodEnd == "2026-08-01" && alignedADI?.second?.periodEnd == "2026-07-31")
        precondition(newestADI?.first?.periodEnd == "2026-08-01" && newestADI?.second?.periodEnd == "2026-10-31")
        precondition(newestADI?.status == .differentClose, "newest figures keep both sources, without a cross-period difference")
        precondition(newestADI?.second?.accession != alignedADI?.second?.accession)
        let analogRates = SECPeerComparison.yearOverYearRevenue(analogRevenue, listing: analog.listing, period: .quarterly)
        let workdayRates = SECPeerComparison.yearOverYearRevenue(workdayRevenue, listing: workday.listing, period: .quarterly)
        let ratePeriods = SECPeerComparison.yearOverYearPairs(in: mismatchedLatest, first: analogRates, second: workdayRates)
        precondition(ratePeriods.latest?.id == "2026-08-01|2026-10-31" && ratePeriods.latest?.dates.count == 2)
        precondition(ratePeriods.latest?.second?.current.accession == newestADI?.second?.accession)
        precondition(ratePeriods.latest?.second?.prior.periodEnd == "2025-10-31")
        let earlierRates = ratePeriods.history.first { $0.id == "2026-08-01|2026-07-31" }
        precondition(earlierRates?.first?.current.accession == alignedADI?.first?.accession)
        precondition(earlierRates?.second?.current.accession == alignedADI?.second?.accession)
        let workdayRate = ratePeriods.latest!.second!
        let growthCSV = SECPeerComparison.csv(period: .quarterly, mode: "Year over year", figures: [
            .init(listing: analog.listing, metric: analogRevenue, current: nil),
            .init(listing: workday.listing, metric: workdayRevenue, current: workdayRate.current,
                  baseline: workdayRate.prior, change: workdayRate.percent),
        ])!
        let growthLines = growthCSV.components(separatedBy: "\r\n")
        precondition(growthLines.count == 4 && growthLines[0].contains("Baseline filing,Change percent"))
        precondition(growthLines[1].hasPrefix("\"ADI\",\"Nasdaq\",\"0000006281\"") && !growthLines[1].contains("https:"))
        precondition(growthLines[2].contains("\"2026-10-31\"") && growthLines[2].contains("\"2025-10-31\""))
        precondition(growthLines[2].contains(workdayRate.current.filingUrl) && growthLines[2].contains(workdayRate.prior.filingUrl))
        precondition(growthLines[2].hasSuffix("," + ComparisonCSVValue.number(workdayRate.percent)))
        precondition(SECPeerComparison.csv(period: .quarterly, mode: "Reported", figures: [
            .init(listing: analog.listing, metric: workdayRevenue, current: workdayRate.current),
        ]) == nil, "a source from another issuer cannot supply the exported value")
        let noBaseline = SECPeerComparison.csv(period: .quarterly, mode: "Year over year", figures: [
            .init(listing: workday.listing, metric: workdayRevenue, current: workdayRate.current,
                  baseline: ratePeriods.latest?.first?.prior, change: 4321),
        ])!
        precondition(!noBaseline.contains("4321") && !noBaseline.contains(ratePeriods.latest!.first!.prior.filingUrl))
        let cursorDate = OwnerFinancialHistory.calendarDay("2026-07-31")!
        precondition(SECPeerComparison.yearOverYearPair(in: ratePeriods.history, near: cursorDate)?.id == earlierRates?.id)
        let partialRates = SECPeerComparison.yearOverYearPairs(in: mismatchedLatest, first: [:], second: workdayRates)
        precondition(partialRates.latest == nil && partialRates.history.allSatisfy { $0.first == nil && $0.second != nil })
        let directory = histories.values.map(\.listing)
        let suggested = SECPeerComparison.suggestedPeers(for: astera.listing, in: directory)
        precondition(suggested?.title == "AI data-center connectivity")
        precondition(suggested?.listings.map(\.id) == [arista.listing.id, credo.listing.id, marvell.listing.id])
        precondition(SECPeerComparison.suggestedPeers(for: nvda, in: directory) == nil)
        let now = ResearchDate.parse("2026-11-24T21:00:00Z")!
        let anthropic = SECListing(symbol: "ANT", name: "Anthropic, PBC", cik: "0002130357", exchange: "Nasdaq")
        let prospectusBytes = try! Data(contentsOf: URL(filePath: "App/IncludedFinancials/ANT-prospectus-financials.json"))
        let prospectus = try! ResearchJSON.decoder.decode(OwnerProspectusFinancials.self, from: prospectusBytes)
        let ant = SECPeerComparison.prospectusMetrics(prospectus, listing: anthropic, now: now)
        precondition(ant.map(\.id) == ["revenue", "operating_income", "net_income"])
        precondition(ant.allSatisfy { $0.points.count == 7 && $0.unit == "USD" && $0.accountingBasis == "US GAAP" })
        let latestAnt = ant[0].points[0]
        precondition(latestAnt.periodEnd == "2026-09-30" && latestAnt.decimal == 16_956_000_000 && latestAnt.form == "424B4")
        precondition(anthropic.originalURL(latestAnt.filingUrl, accession: latestAnt.accession)?.lastPathComponent == "anthropicpbc-424b4.htm")
        precondition(SECPeerComparison.prospectusMetrics(prospectus, listing: nvda, now: now).isEmpty)
        let tsmBytes = try! Data(contentsOf: URL(filePath: "App/IncludedFinancials/TSM-quarter-report.json"))
        let report = try! ResearchJSON.decoder.decode(OwnerTSMQuarterReport.self, from: tsmBytes)
        let tsmQuarter = SECPeerComparison.tsmQuarterMetrics(report, listing: tsm, now: now)
        precondition(tsmQuarter.map(\.unit) == ["TWD", "TWD/shares"])
        precondition(tsmQuarter[0].points[0].periodEnd == "2026-09-30" && tsmQuarter[0].points[0].decimal == 1_494_243_284_000)
        precondition(tsmQuarter[1].points[0].decimal == Decimal(string: "29.43") && tsmQuarter[1].points[0].form == "6-K")
        let crossCurrency = SECPeerComparison.rows(first: ant[0], second: tsmQuarter[0], firstListing: anthropic, secondListing: tsm, period: .quarterly)
        precondition(crossCurrency.first?.status == .differentUnit)
        precondition(SECPeerComparison.revenueGrowth(crossCurrency).isEmpty)
        let independentGrowth = SECPeerComparison.revenueGrowth(crossCurrency, independentBases: .quarterly)
        precondition(SECPeerComparison.latestAlignedRow(in: crossCurrency, period: .quarterly)?.status == .differentUnit)
        precondition(independentGrowth.count > 1 && independentGrowth[0].firstChange == 0 && independentGrowth[0].secondChange == 0)
        precondition(independentGrowth.last?.first.periodEnd == "2026-09-30" && independentGrowth.last?.second.periodEnd == "2026-09-30")
        precondition(SECPeerComparison.revenueGrowth(crossCurrency, independentBases: .annual).isEmpty)
        let antRates = SECPeerComparison.yearOverYearRevenue(ant[0], listing: anthropic, period: .quarterly)
        let tsmRates = SECPeerComparison.yearOverYearRevenue(tsmQuarter[0], listing: tsm, period: .quarterly)
        precondition(antRates["2026-09-30"]?.current.decimal == 16_956_000_000 && antRates["2026-09-30"]?.prior.decimal == 1_382_000_000)
        precondition(tsmRates["2026-09-30"]?.current.decimal == 1_494_243_284_000 && tsmRates["2026-09-30"]?.prior.decimal == 989_918_318_000)
        precondition((antRates["2026-09-30"]?.percent ?? 0) > 1_126 && (tsmRates["2026-09-30"]?.percent ?? 0) > 50)
        precondition(tsmRates["2026-09-30"]?.current.accession == tsmRates["2026-09-30"]?.prior.accession)
        precondition(SECPeerComparison.yearOverYearRevenue(tsmQuarter[0], listing: tsm, period: .annual).isEmpty)
        precondition(SECPeerComparison.yearOverYearRevenue(tsmQuarter[0], listing: nvda, period: .quarterly).isEmpty)
        precondition(SECPeerComparison.yearOverYearRevenue(tsmQuarter[1], listing: tsm, period: .quarterly).isEmpty)
        func quarterlyRevenue(_ receipt: SECListingDetailReceipt) -> Metric {
            receipt.validatedQuarterlyMetrics(now: now).first { $0.id == "revenue" }!
        }
        let september = SECPeerComparison.rows(first: quarterlyRevenue(astera), second: quarterlyRevenue(arista),
                                              firstListing: astera.listing, secondListing: arista.listing, period: .quarterly)
        precondition(september.first?.first?.periodEnd == "2026-09-30" && september.first?.second?.periodEnd == "2026-09-30")
        precondition(september.first?.status == .comparable(difference: -3_072_701_000, higher: arista.listing))
        let august = SECPeerComparison.rows(first: quarterlyRevenue(credo), second: quarterlyRevenue(marvell),
                                           firstListing: credo.listing, secondListing: marvell.listing, period: .quarterly)
        precondition(august.first?.first?.periodEnd == "2026-08-01" && august.first?.second?.periodEnd == "2026-08-01")
        precondition(august.first?.status == .comparable(difference: -2_260_297_000, higher: marvell.listing))

        // Shared metrics, revenue first; partial coverage stays visible to the caller.
        let first = receipt(nvda, [metric("net_income", []), metric("diluted_eps", unit: "USD/shares", []), metric("revenue", []), metric("operating_cash_flow", [])])
        let second = receipt(amd, [metric("diluted_eps", unit: "USD/shares", []), metric("revenue", []), metric("net_income", []), metric("operating_income", [])])
        precondition(SECPeerComparison.sharedMetrics(first, second) == ["revenue", "net_income", "diluted_eps"])

        // Same calendar year-end and basis: comparable, with difference and the higher company.
        let calendarA = metric("revenue", [point("700", "2025-01-01", "2025-12-31"), point("500", "2024-01-01", "2024-12-31")])
        let calendarB = metric("revenue", [point("400", "2025-01-01", "2025-12-31", issuer: "2488"), point("500", "2024-01-01", "2024-12-31", issuer: "2488")])
        let rows = SECPeerComparison.rows(first: calendarA, second: calendarB, firstListing: nvda, secondListing: amd)
        precondition(rows.map { $0.first?.periodEnd } == ["2025-12-31", "2024-12-31"], "most recent first")
        precondition(rows[0].status == .comparable(difference: 300, higher: nvda) && rows[1].status == .comparable(difference: 0, higher: nil))
        let growth = SECPeerComparison.revenueGrowth(rows)
        precondition(growth.map(\.firstChange) == [0, 40] && growth.map(\.secondChange) == [0, -20])
        precondition(growth.last?.first.filingUrl == calendarA.points[0].filingUrl
                     && growth.last?.second.filingUrl == calendarB.points[0].filingUrl, "exact sources carried to selection")
        let sofi = SECListing(symbol: "SOFI", name: "SoFi Technologies, Inc.", cik: "0001818874", exchange: "Nasdaq")
        var net = metric("revenue", [point("400", "2025-01-01", "2025-12-31", issuer: "1818874")])
        net.revenueConcept = .netOfInterest
        let differentRevenue = SECPeerComparison.rows(first: calendarA, second: net, firstListing: nvda, secondListing: sofi)
        precondition(differentRevenue.first?.status == .differentRevenue && net.displayLabel == "Net revenue")
        precondition(SECPeerComparison.revenueGrowth(differentRevenue + rows).map(\.id) == growth.map(\.id))
        let zero = metric("revenue", [point("400", "2025-01-01", "2025-12-31", issuer: "2488"), point("0", "2024-01-01", "2024-12-31", issuer: "2488")])
        precondition(SECPeerComparison.revenueGrowth(SECPeerComparison.rows(first: calendarA, second: zero, firstListing: nvda, secondListing: amd)).isEmpty)
        precondition(SECPeerComparison.yearOverYearRevenue(calendarA, listing: nvda, period: .annual)["2025-12-31"]?.percent == 40)
        precondition(SECPeerComparison.yearOverYearRevenue(calendarB, listing: amd, period: .annual)["2025-12-31"]?.percent == -20)
        precondition(SECPeerComparison.yearOverYearRevenue(zero, listing: amd, period: .annual).isEmpty)
        let marginA = SECPeerComparison.includingMargins([calendarA, metric("operating_income", [
            point("140", "2025-01-01", "2025-12-31"), point("-50", "2024-01-01", "2024-12-31")
        ])]).first { $0.id == "operating_margin" }!
        let marginB = SECPeerComparison.includingMargins([metric("revenue", unit: "EUR", calendarB.points), metric("operating_income", unit: "EUR", [
            point("40", "2025-01-01", "2025-12-31", issuer: "2488"), point("100", "2024-01-01", "2024-12-31", issuer: "2488")
        ])]).first { $0.id == "operating_margin" }!
        precondition(marginA.points.map(\.decimal) == [20, -10] && marginB.points.map(\.decimal) == [10, 20])
        precondition(marginB.points[0].filingUrl == calendarB.points[0].filingUrl && marginB.unit == "%")
        precondition(SECPeerComparison.sharedMetrics([marginA], [marginB]) == ["operating_margin"])
        let margins = SECPeerComparison.rows(first: marginA, second: marginB, firstListing: nvda, secondListing: amd)
        precondition(margins.map(\.status) == [.comparable(difference: 10, higher: nvda), .comparable(difference: -30, higher: amd)])
        let orphanedIncome = metric("operating_income", [point("140", "2025-01-01", "2025-12-31", accession: "0000000000-25-000002")])
        precondition(!SECPeerComparison.includingMargins([calendarA, orphanedIncome]).contains { $0.unit == "%" })
        let differentBasisIncome = metric("operating_income", basis: "IFRS", [point("140", "2025-01-01", "2025-12-31")])
        precondition(!SECPeerComparison.includingMargins([calendarA, differentBasisIncome]).contains { $0.unit == "%" })
        let netMargin = SECPeerComparison.includingMargins([net, metric("operating_income", [
            point("40", "2025-01-01", "2025-12-31", issuer: "1818874")
        ])]).first { $0.id == "operating_margin" }!
        precondition(netMargin.displayLabel == "Operating margin on net revenue")
        precondition(SECPeerComparison.rows(first: marginA, second: netMargin, firstListing: nvda, secondListing: sofi)[0].status == .differentRevenue)
        // A 52/53-week year closing within a week counts as the same year.
        let weekly = metric("revenue", [point("410", "2024-12-29", "2025-12-27", issuer: "2488")])
        precondition(SECPeerComparison.rows(first: calendarA, second: weekly, firstListing: nvda, secondListing: amd)[0].status
                     == .comparable(difference: 290, higher: nvda))

        // A year label alone isn't enough: different fiscal closes are shown with dates and not compared.
        let january = metric("revenue", [point("130497", "2024-01-29", "2025-01-26")])
        let december = metric("revenue", [point("25785", "2024-01-01", "2024-12-28", issuer: "2488")])
        let offset = SECPeerComparison.rows(first: january, second: december, firstListing: nvda, secondListing: amd)
        precondition(offset.count == 1 && offset[0].status == .differentClose && offset[0].second?.periodEnd == "2024-12-28")
        let reason = SECPeerComparison.explanation(offset[0], first: january, second: december, firstListing: nvda, secondListing: amd)!
        precondition(reason.contains("2025-01-26") && reason.contains("2024-12-28"), "actual dates shown")

        // Different accounting bases or units: never computed jointly.
        let ifrs = metric("revenue", basis: "IFRS", [point("3800000", "2025-01-01", "2025-12-31", issuer: "1046179")])
        precondition(SECPeerComparison.rows(first: calendarA, second: ifrs, firstListing: nvda, secondListing: tsm)[0].status == .differentBasis)
        precondition(SECPeerComparison.explanation(SECPeerComparison.rows(first: calendarA, second: ifrs, firstListing: nvda, secondListing: tsm)[0],
                                                   first: calendarA, second: ifrs, firstListing: nvda, secondListing: tsm)!.contains("US GAAP vs IFRS"))
        let perShare = metric("revenue", unit: "USD/shares", [point("2.1", "2025-01-01", "2025-12-31", issuer: "2488")])
        precondition(SECPeerComparison.rows(first: calendarA, second: perShare, firstListing: nvda, secondListing: amd)[0].status == .differentUnit)
        // Different period lengths (a transition period) aren't compared.
        let transition = metric("revenue", [point("300", "2025-07-01", "2025-12-31", issuer: "2488")])
        precondition(SECPeerComparison.rows(first: calendarA, second: transition, firstListing: nvda, secondListing: amd)[0].status == .differentLength)
        precondition(SECPeerComparison.rows(first: transition, second: transition, firstListing: nvda, secondListing: amd)[0].status == .differentLength)

        // Partial coverage: years only one company reports stay listed, explained.
        let gap = metric("revenue", [point("400", "2025-01-01", "2025-12-31", issuer: "2488"), point("300", "2022-01-01", "2022-12-31", issuer: "2488")])
        let partial = SECPeerComparison.rows(first: calendarA, second: gap, firstListing: nvda, secondListing: amd)
        precondition(partial.map(\.status) == [.comparable(difference: 300, higher: nvda), .onlyFirst, .onlySecond])
        precondition(SECPeerComparison.revenueGrowth(partial).isEmpty)
        precondition(SECPeerComparison.explanation(partial[1], first: calendarA, second: gap, firstListing: nvda, secondListing: amd)
                     == "AMD has no fiscal year near this one in the checked SEC facts.")

        let sameQuarterA = metric("revenue", [point("700", "2026-07-01", "2026-09-30", form: "10-Q")])
        let sameQuarterB = metric("revenue", [point("500", "2026-06-28", "2026-09-26", issuer: "2488", form: "10-Q")])
        let quarter = SECPeerComparison.rows(first: sameQuarterA, second: sameQuarterB, firstListing: nvda, secondListing: amd, period: .quarterly)
        precondition(quarter.first?.status == .comparable(difference: 200, higher: nvda))
        let peerOnly = SECPeerComparison.Row(first: nil, second: quarter[0].first, status: .onlySecond)
        let openedRows = [peerOnly] + quarter
        precondition(SECPeerComparison.valueForOpenedQuarter("2026-09-30", in: openedRows) { $0.first?.periodEnd }?.id == quarter[0].id)
        precondition(SECPeerComparison.valueForOpenedQuarter("2026-09-30", in: [peerOnly]) { $0.first?.periodEnd } == nil)
        precondition(SECPeerComparison.valueForOpenedQuarter("2026-09-26", in: openedRows) { $0.first?.periodEnd } == nil)
        precondition(SECPeerComparison.valueForOpenedQuarter(nil, in: openedRows) { $0.first?.periodEnd } == nil)
        let cumulative = metric("revenue", [point("1600", "2026-01-01", "2026-09-30", issuer: "2488", form: "10-Q")])
        let unmatched = metric("revenue", sameQuarterB.points + [point("250", "2025-01-01", "2025-09-26", issuer: "2488", form: "10-Q")])
        precondition(SECPeerComparison.yearOverYearRevenue(unmatched, listing: amd, period: .quarterly).isEmpty)
        precondition(SECPeerComparison.rows(first: sameQuarterA, second: cumulative, firstListing: nvda, secondListing: amd,
                                             period: .quarterly).first?.status == .differentLength)
        let offsetQuarter = metric("revenue", [point("400", "2026-07-27", "2026-10-25", issuer: "2488", form: "10-Q")])
        let offsetResult = SECPeerComparison.rows(first: sameQuarterA, second: offsetQuarter, firstListing: nvda, secondListing: amd, period: .quarterly)
        precondition(offsetResult.count == 1 && offsetResult[0].status == .differentClose)
        precondition(SECPeerComparison.explanation(offsetResult[0], first: sameQuarterA, second: offsetQuarter,
                                                   firstListing: nvda, secondListing: amd, period: .quarterly)?.contains("Fiscal quarters close on different dates") == true)
        let distant = metric("revenue", [point("300", "2026-01-01", "2026-03-31", issuer: "2488", form: "10-Q")])
        let retained = SECPeerComparison.rows(first: sameQuarterA, second: distant, firstListing: nvda, secondListing: amd, period: .quarterly)
        precondition(retained.map(\.status) == [.onlyFirst, .onlySecond])
        func date(_ text: String) -> Date { OwnerFinancialHistory.calendarDay(text)! }
        precondition(SECPeerComparison.selectedRow(in: [], near: date("2026-03-31")) == nil)
        precondition(SECPeerComparison.selectedRow(in: retained, near: nil)?.id == retained[0].id)
        let earlier = SECPeerComparison.selectedRow(in: retained, near: date("2026-03-30"))
        precondition(earlier?.id == retained[1].id && earlier?.first == nil && earlier?.periodEnd == "2026-03-31")
        let selectedQuarter = SECPeerComparison.selectedRow(in: quarter, near: date("2026-09-26"))
        precondition(selectedQuarter?.first?.periodEnd == "2026-09-30" && selectedQuarter?.second?.periodEnd == "2026-09-26")

        // Selected peers persist per first stock, and a stored same-issuer peer is never used.
        var selection = SECPeerSelection()
        selection.peers[nvda.id] = amd
        selection.peers[goog.id] = googl
        let restored = SECPeerSelection.decode(try! JSONEncoder().encode(selection))
        precondition(restored.peer(for: nvda) == amd && restored.peer(for: goog) == nil && restored.peer(for: amd) == nil)
        precondition(SECPeerSelection.decode(Data("junk".utf8)) == SECPeerSelection())

        print("SEC peer comparison passed annual and quarterly alignment, currency and basis, cumulative-period rejection, partial coverage and exact peer selection.")
    }
}
