import Foundation

@main enum PortfolioPositionsCheck {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = ResearchFileStore(directory: dir)
        try verifyActivity(files: ResearchFileStore(directory: dir.appendingPathComponent("activity")))
        try verifyAccountImport(files: ResearchFileStore(directory: dir.appendingPathComponent("multi-account")))
        try verifyImportedValues(files: ResearchFileStore(directory: dir.appendingPathComponent("imported-values")))
        let statementNow = OwnerFilingCheckValidator.timestamp("2026-11-26T12:00:00Z")!
        let statementCSV = Data("\u{FEFF}date,currency,balance\r\n\"2026-10-30\",USD,-100.50\r\n2026-09-30,USD,200\r\n".utf8)
        let statements = try RecordedBrokerageBalances.decodeStatementCSV(statementCSV, now: statementNow)
        precondition(statements.map(\.day) == ["2026-09-30", "2026-10-30"])
        precondition(statements[1].point.amount == Decimal(string: "-100.50"))
        for invalid in ["date,type,amount\n2026-10-30,BUY,100\n",
                        "date,currency,balance,account\n2026-10-30,USD,100,Other\n",
                        "date,currency,balance\n2026-10-30,USD,100\n2026-10-30,USD,100\n",
                        "date,currency,balance\n2026-10-30,USD,100,unexpected\n"] {
            precondition((try? RecordedBrokerageBalances.decodeStatementCSV(Data(invalid.utf8), now: statementNow)) == nil)
        }
        var book = PositionBook(files: files)
        precondition(book.positions.isEmpty && !book.loadError)
        let fractional = PortfolioPosition(symbol: "AAPL", shares: 2.5, averageCost: 100, currency: "USD")
        let foreign = PortfolioPosition(symbol: "TSM", shares: 1, averageCost: 90, currency: "EUR")
        try book.replace(with: [fractional, foreign])
        var reopened = PositionBook(files: files)
        precondition(reopened.positions == [fractional, foreign])
        precondition(PortfolioPosition.costs(reopened.positions) == ["USD": 250, "EUR": 90])
        precondition(fractional.valuation(price: 95, currency: "USD")?.change == -12.5)
        let loss = fractional.changeFromSavedCost(value: 237.5, currency: "USD")
        precondition(loss?.amount == -12.5 && loss?.fraction == -0.05)
        let gain = fractional.changeFromSavedCost(value: 275, currency: "USD")
        precondition(gain?.amount == 25 && gain?.fraction == 0.1)
        let unchanged = fractional.changeFromSavedCost(value: 250, currency: "USD")
        precondition(unchanged?.amount == 0 && unchanged?.fraction == 0)
        precondition(fractional.changeFromSavedCost(value: 237.5, currency: "EUR") == nil)
        precondition(fractional.changeFromSavedCost(value: -1, currency: "USD") == nil)
        precondition(fractional.valuation(price: 95, currency: "EUR") == nil)
        precondition(fractional.valuation(price: 0, currency: "USD") == nil)
        precondition(PortfolioPosition.input("0,00015", locale: Locale(identifier: "fr_FR")) == Decimal(string: "0.00015"))
        precondition(PortfolioPosition.input("12x", locale: Locale(identifier: "en_US")) == nil)
        let edited = PortfolioPosition(symbol: "AAPL", shares: 3.5, averageCost: 110, currency: "USD")
        try reopened.replace(with: [edited, foreign])
        do { try book.replace(with: [fractional]); fatalError("A stale editor overwrote a newer edit") }
        catch { precondition(book.positions == [fractional, foreign]) }
        do { try reopened.replace(with: [edited, edited]); fatalError("Accepted duplicate symbol") }
        catch { precondition(reopened.positions == [edited, foreign]) }
        try reopened.replace(with: [foreign])
        precondition(PositionBook(files: files).positions == [foreign])
        try reopened.replace(with: [])
        precondition(PositionBook(files: files).positions.isEmpty)
        // Old installations must retain every position even when the first post-upgrade
        // action is creating an empty portfolio. Reading or cancelling makes no write.
        let legacy = ResearchFileStore(directory: dir.appendingPathComponent("legacy"))
        let file = legacy.url("portfolio-positions.json")
        try legacy.save([fractional, foreign], to: "portfolio-positions.json")
        let original = try Data(contentsOf: file)
        var upgraded = PositionBook(files: legacy)
        var oldWindow = upgraded
        let initialID = upgraded.activeID
        precondition(upgraded.portfolios.count == 1 && upgraded.positions == [fractional, foreign])
        let afterRead = try Data(contentsOf: file)
        precondition(afterRead == original)
        try upgraded.create("  Long term  ")
        let secondID = upgraded.activeID
        precondition(secondID != initialID && upgraded.positions.isEmpty)
        precondition(upgraded.portfolios.last?.name == "Long term")
        try upgraded.replace(with: [edited])
        try upgraded.rename("Retirement")
        try upgraded.select(initialID)
        precondition(upgraded.positions == [fractional, foreign])
        do { try oldWindow.rename("Stale"); fatalError("Stale legacy editor overwrote upgraded file") } catch { }
        do { try upgraded.create("rÉTirement"); fatalError("Accepted duplicate name") } catch { }
        do { try upgraded.select("missing"); fatalError("Selected missing portfolio") } catch { }
        do { try upgraded.rename("\n "); fatalError("Accepted empty name") } catch { }
        var restored = PositionBook(files: legacy)
        precondition(!restored.loadError && restored.activeID == initialID && restored.portfolios.count == 2)
        try restored.select(secondID)
        let second = PositionBook(files: legacy)
        precondition(second.activeID == secondID && second.positions == [edited] && second.portfolios.last?.name == "Retirement")
        let combined = second.portfolios.flatMap(\.positions)
        precondition(combined.filter { $0.symbol == "AAPL" } == [fractional, edited])
        precondition(PortfolioPosition.costs(combined) == ["USD": 635, "EUR": 90])
        precondition(PortfolioPosition.marketValues(combined, quotes: ["AAPL": (120, "USD")]) == ["USD": 720])
        precondition(PortfolioPosition.marketValues([fractional, foreign], quotes: ["AAPL": (90, "USD"), "TSM": (100, "EUR")]) == ["USD": 225, "EUR": 100])
        precondition(PortfolioPosition.marketValues([fractional, foreign], quotes: ["AAPL": (90, "USD"), "TSM": (100, "USD")]) == ["USD": 225])
        let other = PortfolioPosition(symbol: "NVDA", shares: 1, averageCost: 1, currency: "USD")
        precondition(PortfolioPosition.marketValues([fractional, other], quotes: ["AAPL": (110, "USD")]).isEmpty)
        let unknown = PortfolioPosition(symbol: "NVDA", shares: 3, averageCost: nil, currency: "USD")
        precondition(unknown.valid && unknown.cost == nil)
        precondition(unknown.valuation(price: 90, currency: "USD")?.market == 270)
        precondition(unknown.valuation(price: 90, currency: "USD")?.change == nil)
        precondition(unknown.changeFromSavedCost(value: 270, currency: "USD") == nil)
        precondition(PortfolioPosition.marketValues([fractional, unknown], quotes: ["AAPL": (90, "USD"), "NVDA": (90, "USD")]) == ["USD": 495])
        precondition(PortfolioPosition.costs([fractional, unknown, foreign]) == ["EUR": 90])
        precondition(PortfolioPosition.allocations([fractional, unknown, foreign]).map(\.currency) == ["EUR"])
        let half = PortfolioPosition(symbol: "GOOG", shares: 0.5, averageCost: 500, currency: "USD")
        let zero = PortfolioPosition(symbol: "XYZ", shares: 1, averageCost: 0, currency: "USD")
        let zeroCost = zero.changeFromSavedCost(value: 10, currency: "USD")
        precondition(zeroCost?.amount == 10 && zeroCost?.fraction == nil)
        let totalChange = PortfolioPosition.ValueChange(value: 2_000, savedCost: 300)
        precondition(totalChange?.amount == 1_700 && totalChange?.fraction == Decimal(1_700) / 300)
        precondition(PortfolioPosition.ValueChange(value: 2_000, savedCost: -1) == nil)
        let breakdown = PortfolioPosition.allocations([zero, foreign, half, fractional])
        precondition(breakdown.map(\.currency) == ["EUR", "USD"])
        precondition(breakdown[0].total == 90 && breakdown[0].weight(of: foreign) == 1)
        precondition(breakdown[1].total == 500 && breakdown[1].holdings.map(\.symbol) == ["AAPL", "GOOG", "XYZ"])
        precondition(breakdown[1].weight(of: half) == 0.5 && breakdown[1].weight(of: zero) == 0)
        precondition(breakdown[1].weight(of: foreign) == nil)
        precondition(PortfolioPosition.allocations([zero])[0].weight(of: zero) == nil)
        precondition(PortfolioPosition.allocations([]).isEmpty)
        precondition(PortfolioPosition.allocations(second.positions)[0].total == edited.cost)
        let sample = PortfolioPosition.allocations(PortfolioPosition.samples)[0]
        precondition(sample.holdings.map(\.symbol) == ["NVDA", "AAPL"] && sample.total == 700)
        let corrupted = Data("truncated".utf8)
        try corrupted.write(to: file)
        var broken = PositionBook(files: legacy)
        precondition(broken.loadError)
        do { try broken.create("Do not overwrite"); fatalError("Corrupted save overwritten") } catch { }
        do { try restored.create("Stale"); fatalError("External corruption overwritten") } catch { }
        let afterFailure = try Data(contentsOf: file)
        precondition(afterFailure == corrupted)
        try verifyCSV(at: dir)
        try verifyMappedCSV(at: dir)
        try verifyCompleteReplacement(at: dir)
        try verifyQuickAdd(at: dir)
        try verifyListedPosition(at: dir)
        verifyCompanyPositions()
        verifyManualPositionsByStock()
        verifyAllocationBases()
        verifyCombinedImportedHistory()
        print("Portfolio migrations, separate positions, exact company matching, selection/rename, stale writes, unreadable data and currency-isolated valuation passed.")
    }

    private static func verifyManualPositionsByStock() {
        let apple = SECListing(symbol: "AAPL", name: "Apple Inc.", cik: "0000320193", exchange: "Nasdaq")
        let otherVenue = SECListing(symbol: "AAPL", name: "Apple Inc.", cik: apple.cik, exchange: "NYSE")
        let day = "2026-11-24"
        let directory = ResearchCompany.initial
        let first = NamedPortfolio(id: "a", name: "Main", positions: [
            .init(symbol: "AAPL", shares: 2.5, averageCost: 120, currency: "USD",
                  importedValue: .init(amount: 550, day: day, fileID: UUID())),
            .init(symbol: "GOOG", shares: 1, averageCost: 100, currency: "USD"),
            .init(symbol: "LOCAL", shares: 2, averageCost: nil, currency: "USD"),
        ])
        let second = NamedPortfolio(id: "b", name: "Retirement", positions: [
            .init(symbol: "AAPL", shares: 1.5, averageCost: 160, currency: "USD", listing: apple,
                  importedValue: .init(amount: 350, day: day, fileID: UUID())),
            .init(symbol: "GOOG", shares: 3, averageCost: nil, currency: "USD"),
            .init(symbol: "GOOGL", shares: 1, averageCost: 70, currency: "USD"),
            .init(symbol: "LOCAL", shares: 4, averageCost: 30, currency: "USD"),
        ])
        let otherBooks = [
            NamedPortfolio(id: "c", name: "Other venue", positions: [
                .init(symbol: "AAPL", shares: 14, averageCost: nil, currency: "USD", listing: otherVenue)]),
            NamedPortfolio(id: "d", name: "International", positions: [
                .init(symbol: "AAPL", shares: 22, averageCost: 120, currency: "CAD", listing: apple)]),
        ]
        let rows = ManualPositionsByStock.rows(in: [first, second] + otherBooks, directory: directory)
        precondition(rows.count == 7)
        let appleUSD = rows.first { $0.id == "\(apple.id)|USD" }!
        precondition(appleUSD.shares == 4 && appleUSD.cost == 540 && appleUSD.averageCost == 135)
        precondition(appleUSD.importedValue?.amount == 900 && appleUSD.importedValue?.day == day)
        precondition(appleUSD.positions.map(\.name) == ["Main", "Retirement"])
        precondition(appleUSD.positions.map(\.position.listing?.id) == [nil, apple.id])
        precondition(rows.first { $0.id == "\(otherVenue.id)|USD" }?.shares == 14)
        precondition(rows.first { $0.id == "\(apple.id)|CAD" }?.shares == 22)
        let google = rows.first { $0.symbol == "GOOG" }!
        precondition(google.shares == 4 && google.cost == nil && google.averageCost == nil && google.importedValue == nil)
        precondition(rows.first { $0.symbol == "GOOGL" }?.shares == 1)
        precondition(rows.filter { $0.symbol == "LOCAL" }.map(\.shares) == [2, 4])

        var stale = second
        stale.positions[0].importedValue = .init(amount: 350, day: "2026-11-23", fileID: UUID())
        let mismatched = ManualPositionsByStock.rows(in: [first, stale], directory: directory).first { $0.symbol == "AAPL" }
        precondition(mismatched?.importedValue == nil && mismatched?.cost == 540)
        let unresolved = ManualPositionsByStock.rows(in: [first, second], directory: []).filter { $0.symbol == "AAPL" }
        precondition(unresolved.count == 2)
    }

    private static func verifyCombinedImportedHistory() {
        let first = "2026-10-30", second = "2026-11-20", unshared = "2026-11-24"
        func snapshot(_ day: String, _ currency: String, _ amount: Decimal) -> PortfolioImportSnapshot {
            .init(day: day, currency: currency, amount: amount, holdingsCount: 2)
        }
        let primary = NamedPortfolio(id: "primary", name: "Main", positions: [],
            importedSnapshots: [snapshot(first, "USD", 1_000), snapshot(second, "USD", 1_100), snapshot(unshared, "USD", 2_000)])
        let secondBook = NamedPortfolio(id: "second", name: "Retirement", positions: [],
            importedSnapshots: [snapshot(first, "USD", 500), snapshot(second, "USD", 400), snapshot(second, "CAD", 900)])
        let emptyBook = NamedPortfolio(id: "empty", name: "Empty", positions: [])
        let pending = NamedPortfolio(id: "pending", name: "Pending import", positions: [
            .init(symbol: "AAPL", shares: 1, averageCost: nil, currency: "USD"),
        ])
        let groups = CombinedImportedHistory.groups(for: [primary, emptyBook, secondBook])
        precondition(groups.map(\.currency) == ["CAD", "USD"])
        precondition(groups[0].portfolios == ["Retirement"] && groups[0].points.map(\.amount) == [900])
        precondition(groups[1].portfolios == ["Main", "Retirement"] && groups[1].missingReports.isEmpty)
        precondition(groups[1].points.map(\.day) == [first, second] && groups[1].points.map(\.amount) == [1_500, 1_500])
        precondition(groups[1].points[1].contributions.map(\.id) == ["primary", "second"])
        precondition(groups[1].points[1].contributions.map { $0.report.amount } == [1_100, 400])
        let withoutFullCoverage = CombinedImportedHistory.groups(for: [primary, secondBook, pending])
        precondition(withoutFullCoverage[0].points.map(\.amount) == [900])
        precondition(withoutFullCoverage[1].points.isEmpty && withoutFullCoverage[1].missingReports == ["Pending import"])
        let noSharedDay = CombinedImportedHistory.groups(for: [
            primary, .init(id: "other", name: "Other", positions: [], importedSnapshots: [snapshot("2026-11-25", "USD", 1_000)]),
        ])
        precondition(noSharedDay.first?.points.isEmpty == true && noSharedDay.first?.missingReports.isEmpty == true)
    }

    private static func verifyAllocationBases() {
        let id = UUID()
        let day = "2026-11-20"
        let aapl = PortfolioPosition(symbol: "AAPL", shares: 2, averageCost: 100, currency: "USD",
                                     importedValue: .init(amount: 400, day: day, fileID: id))
        let nvda = PortfolioPosition(symbol: "NVDA", shares: 1, averageCost: 50, currency: "USD",
                                     importedValue: .init(amount: 100, day: day, fileID: id))
        let extra = PortfolioPosition(symbol: "AAPL", shares: 1, averageCost: 150, currency: "USD",
                                      importedValue: .init(amount: 250, day: day, fileID: id))
        let mixed = PortfolioPosition(symbol: "TSM", shares: 1, averageCost: nil, currency: "TWD")
        let quotes = ["AAPL": (Decimal(80), "USD"), "NVDA": (Decimal(40), "USD"), "TSM": (Decimal(70), "TWD")]
        let bases = PortfolioPosition.allocationBases([aapl, nvda, extra, mixed], quotes: quotes)
        precondition(bases["USD"]?.map(\.basis) == [.market, .imported, .cost])
        precondition(bases["USD"]?.map(\.total) == [280, 750, 400])
        precondition(bases["USD"]?[1].day == day && bases["USD"]?[1].holdings.map(\.amount) == [650, 100])
        precondition(bases["TWD"]?.map(\.basis) == [.market] && bases["TWD"]?.first?.total == 70)
        let imported = bases["USD"]![1]
        precondition(imported.holdings.map(\.id) == ["AAPL", "NVDA"])
        precondition(imported.weight(of: imported.holdings[0]) == Decimal(650) / 750)

        let apple = ResearchCompany.initial.first { $0.symbol == "AAPL" }!
        let company = CompanyPositionContext(company: apple)
        let whole = NamedPortfolio(id: "whole", name: "One report", positions: [aapl, nvda, mixed])
        let lot = company.manual([whole], directory: [apple]).first!
        let reported = lot.value(in: [whole])!
        precondition(reported.amount == 400 && reported.imported?.day == day && reported.weight == 0.8)
        let incomplete = NamedPortfolio(id: whole.id, name: whole.name, positions: [aapl,
            .init(symbol: "NVDA", shares: 1, averageCost: 50, currency: "USD")])
        precondition(lot.value(in: [incomplete])?.amount == 400 && lot.value(in: [incomplete])?.weight == nil)
        precondition(lot.value(in: [NamedPortfolio(id: "another", name: whole.name, positions: [aapl])]) == nil)

        var otherReport = extra
        otherReport.importedValue = .init(amount: 250, day: day, fileID: UUID())
        let partial = PortfolioPosition.allocationBases([aapl, nvda, otherReport], quotes: ["AAPL": (90, "USD")])
        precondition(partial["USD"]?.map(\.basis) == [.cost])
        let mismatched = PortfolioPosition.allocationBases([aapl, nvda], quotes: ["AAPL": (90, "USD"), "NVDA": (40, "CAD")])
        precondition(mismatched["USD"]?.map(\.basis) == [.imported, .cost])

        var otherListing = extra
        otherListing.listing = .init(symbol: "AAPL", name: "Example listing", cik: "0000000001", exchange: "NYSE")
        let sameTicker = PortfolioPosition.allocationBases([aapl, otherListing], quotes: ["AAPL": (90, "USD")])
        precondition(sameTicker["USD"]?.map(\.basis) == [.imported, .cost])
        precondition(sameTicker["USD"]?.first?.holdings.map(\.id) == ["AAPL", "0000000001:AAPL:NYSE"])
        let zero = PortfolioPosition(symbol: "XYZ", shares: 1, averageCost: 0, currency: "USD")
        let flat = PortfolioPosition.allocationBases([zero], quotes: [:])["USD"]!.first!
        precondition(flat.total == 0 && flat.weight(of: flat.holdings[0]) == nil)
    }

    private static func verifyCompanyPositions() {
        let directory = ResearchCompany.initial
        let alphabet = directory.first { $0.symbol == "GOOG" }!
        let google = CompanyPositionContext(company: alphabet)
        let manualA = PortfolioPosition(symbol: "GOOG", shares: 2.75, averageCost: 200, currency: "USD")
        let manualB = PortfolioPosition(symbol: "GOOG", shares: 0.25, averageCost: 212, currency: "USD")
        let otherClass = PortfolioPosition(symbol: "GOOGL", shares: 12, averageCost: 198, currency: "USD")
        let conflictingIssuer = SECListing(symbol: "GOOG", name: "Example issuer", cik: "0000000001", exchange: "Nasdaq")
        let otherIssuer = PortfolioPosition(symbol: "GOOG", shares: 42, averageCost: nil, currency: "USD", listing: conflictingIssuer)
        let portfolios = [NamedPortfolio(id: "a", name: "Manual A", positions: [manualA, otherClass]),
                          NamedPortfolio(id: "b", name: "Manual B", positions: [manualB]),
                          NamedPortfolio(id: "c", name: "Unrelated", positions: [otherIssuer])]
        precondition(google.manual(portfolios, directory: directory).map(\.position) == [manualA, manualB])
        let values = google.manual(portfolios, directory: directory).compactMap { $0.value(in: portfolios) }
        precondition(values.map(\.amount) == [550, 53] && values.map(\.weight) == [Decimal(550) / 2_926, 1])
        precondition(values.allSatisfy { $0.imported == nil })
        precondition(google.manual(portfolios, directory: []).isEmpty)
        let crowd = SECListing(symbol: "CRWD", name: "CrowdStrike", cik: "0001535527", exchange: "Nasdaq")
        let exact = CompanyPositionContext(company: .init(symbol: crowd.symbol, name: crowd.name, cik: crowd.cik), listing: crowd)
        let recorded = PortfolioPosition(symbol: crowd.symbol, shares: 3, averageCost: nil, currency: "USD", listing: crowd)
        let bare = PortfolioPosition(symbol: crowd.symbol, shares: 4, averageCost: nil, currency: "USD")
        let exactBooks = [NamedPortfolio(id: "a", name: "Exact", positions: [recorded]),
                          NamedPortfolio(id: "b", name: "Bare", positions: [bare])]
        precondition(exact.manual(exactBooks, directory: directory).map(\.position) == [recorded])

        func lot(_ id: String, _ symbol: String, _ exchange: String?, _ quantity: String) -> BrokeragePortfolioReceipt.Position {
            .init(id: id, kind: .stock, ticker: symbol, name: symbol, exchange: exchange, quantity: quantity,
                  averageCost: "12.50", currency: "USD")
        }
        func account(_ id: String, _ positions: [BrokeragePortfolioReceipt.Position]?,
                     connection: BrokeragePortfolioReceipt.Account.ConnectionStatus? = nil) -> BrokeragePortfolioReceipt.Account {
            .init(id: id, name: "Brokerage \(id)", positionsAsOf: "2026-11-26T20:00:00Z", cashAsOf: nil,
                  positions: positions, cash: nil, unsupportedPositions: 0, connectionStatus: connection)
        }
        let first = account("a", [lot("ga", "GOOG", "XNAS", "-2.5"), lot("gc", "GOOGL", "XNAS", "7"),
                                  lot("cr", "CRWD", "XNAS", "4.125")])
        let second = account("b", [lot("gb", "GOOG", "XNGS", "3"), lot("gd", "GOOG", nil, "1000")])
        let lots = google.linked([first, second], directory: directory)
        precondition(lots.map(\.accountID) == ["a", "b"] && lots.map(\.shares) == [-2.5, 3])
        precondition(exact.linked([first, second], directory: directory).map(\.shares) == [4.125])
        let otherVenue = SECListing(symbol: crowd.symbol, name: crowd.name, cik: crowd.cik, exchange: "NYSE")
        let other = CompanyPositionContext(company: exact.company, listing: otherVenue)
        precondition(other.linked([first, second], directory: directory).isEmpty)

        var previous = LinkedPortfolioLastReported()
        previous.update([first, second])
        let partial = CompanyPositionContext.brokerageRead([account("a", nil), second], previous: previous)
        precondition(partial.unreadableCount == 1 && partial.retainedIDs == ["a"])
        precondition(partial.accounts.first?.positionsAsOf == first.positionsAsOf)
        precondition(google.linked(partial.accounts, directory: directory).map(\.shares) == [-2.5, 3])
        precondition(other.linked(partial.accounts, directory: directory).isEmpty)
        for revised in [[account("a", []), second], [second], [account("a", nil, connection: .needsReconnect), second]] {
            let current = CompanyPositionContext.brokerageRead(revised, previous: previous)
            precondition(current.retainedIDs.isEmpty && google.linked(current.accounts, directory: directory).map(\.shares) == [3])
        }
        let replaced = account("a", [lot("ga", "GOOGL", "XNAS", "9")])
        let filtered = CompanyPositionContext.brokerageRead([replaced, second], previous: previous)
        precondition(google.linked(filtered.accounts, directory: directory).map(\.shares) == [3])
    }

    private static func verifyCompleteReplacement(at directory: URL) throws {
        let files = ResearchFileStore(directory: directory.appendingPathComponent("replace-holdings"))
        let companies = ResearchCompany.initial
        var book = PositionBook(files: files)
        let first = book.activeID
        let original = PortfolioPosition(symbol: "NVDA", shares: 2, averageCost: nil, currency: "USD")
        try book.replace(with: [original])
        try book.create("Independent portfolio")
        let second = book.activeID
        let untouched = PortfolioPosition(symbol: "TSM", shares: 3, averageCost: nil, currency: "USD")
        try book.replace(with: [untouched])
        try book.select(first)

        let bytes = Data((PositionsCSV.header + "\nAAPL,4,25,USD").utf8)
        let merge = try book.review(bytes, directory: companies)
        precondition(merge.absentSymbols == ["NVDA"] && merge.canReplacePortfolio)
        try book.confirm(merge)
        precondition(book.positions.map(\.symbol) == ["AAPL", "NVDA"])
        do { try book.confirm(merge, replacingAbsent: true); preconditionFailure("An older import erased positions") }
        catch PositionBook.Failure.changed { }

        let incomplete = try HoldingsCSVMapping.parse(Data("Ticker,Quantity,Currency\nAAPL,4,USD\nZZZZ,1,USD".utf8))
        let unresolved = try book.review(mapped: incomplete, mapping: HoldingsCSVMapping.suggest(incomplete.header), directory: companies)
        precondition(unresolved.unknown == ["ZZZZ"] && !unresolved.canReplacePortfolio)
        do { try book.confirm(unresolved, replacingAbsent: true); preconditionFailure("Unresolved holdings replaced a portfolio") }
        catch PositionBook.Failure.invalid { }

        let replace = try book.review(bytes, directory: companies)
        try book.confirm(replace, replacingAbsent: true)
        let reopened = PositionBook(files: files)
        precondition(reopened.positions.map(\.symbol) == ["AAPL"])
        precondition(reopened.portfolios.first { $0.id == second }?.positions == [untouched])
    }

    private static func verifyListedPosition(at directory: URL) throws {
        let listing = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
        let replacement = SECListing(symbol: "PLTR", name: "Different retained issuer", cik: "0000000001", exchange: "Nasdaq")
        let live = PositionQuickAdd.connection(mode: .live, server: "http://127.0.0.1:8787")
        guard case .success(let request) = PositionQuickAdd.open(listing, connection: live) else { preconditionFailure() }
        precondition(request.listing == listing && request.problem(directory: [], connection: live) == nil)
        precondition(request.problem(directory: [], connection: "different") == .connectionChanged)

        let files = ResearchFileStore(directory: directory.appendingPathComponent("listed"))
        var book = PositionBook(files: files)
        let originalID = book.activeID
        try book.create("New listings")
        let position = PortfolioPosition(symbol: listing.symbol, shares: 4, averageCost: 25, currency: "USD", listing: listing)
        try book.record(position, in: book.activeID, replacing: nil)
        precondition(PositionBook(files: files).positions == [position] && book.portfolios.first { $0.id == originalID }?.positions.isEmpty == true)
        precondition(PortfolioPosition.marketValues([position], quotes: ["PLTR": (30,"USD")]).isEmpty)
        precondition(PortfolioPosition.marketValues([position], quotes: [listing.id: (30,"USD")]) == ["USD":120])
        let wrong = PortfolioPosition(symbol: listing.symbol, shares: 5, averageCost: 30, currency: "USD", listing: replacement)
        do { try book.record(wrong, in: book.activeID, replacing: position); preconditionFailure("Reused ticker retargeted its position") }
        catch PositionBook.Failure.invalid { }
        let updated = try book.review(Data((PositionsCSV.header + "\nPLTR,5,30,USD").utf8), directory: [])
        try book.confirm(updated)
        precondition(PositionBook(files: files).positions.first?.listing == listing && book.positions.first?.shares == 5)
    }

    private static func verifyMappedCSV(at directory: URL) throws {
        let registry = ResearchCompany.initial
        let authored = "\u{FEFF}Holdings as of Nov 23, 2026\r\nAccount,Total Cost Basis,Quantity,Symbol,Currency,Last Price\r\n"
            + "\"Family, long-term\",\"$1,234.50\",3,AAPL,usd,210\r\nSecond,900,6,AAPL,USD,210\r\n"
            + "\"Family, long-term\",1,3,NVDA,usd,180\r\n\"Family, long-term\",1,2,ZZZZ,usd,1\r\n"
            + "\"Family, long-term\",390,0,Total,usd,\r\n"
        let bytes = Data(authored.utf8)
        let table = try HoldingsCSVMapping.parse(bytes)
        precondition(!HoldingsCSVMapping.isKeaFormat(bytes) && table.lines == [3, 4, 5, 6, 7])
        var mapping = HoldingsCSVMapping.suggest(table.header)
        precondition(mapping.costMode == .totalBasis && mapping.symbol == 3 && mapping.quantity == 2)
        precondition(HoldingsCSVMapping.accounts(table, mapping: mapping) == ["Family, long-term", "Second"])
        func refuses(_ candidate: HoldingsCSVMapping.Mapping, table candidateTable: HoldingsCSVMapping.Table, _ reason: String) throws {
            do { _ = try HoldingsCSVMapping.decode(candidateTable, mapping: candidate, directory: registry); preconditionFailure("Accepted invalid mapped CSV") }
            catch let error as PositionsCSV.Issue { precondition(error.message.contains(reason)) }
        }
        try refuses(mapping, table: table, "Choose one account")
        mapping.accountFilter = "Family, long-term"
        var bypass = mapping
        bypass.account = nil
        try refuses(bypass, table: table, "account column")
        var price = mapping
        price.cost = 5
        try refuses(price, table: table, "price or value")
        let files = ResearchFileStore(directory: directory.appendingPathComponent("mapped-holdings"))
        var book = PositionBook(files: files)
        try book.rename("Mapped test")
        let original = PortfolioPosition(symbol: "AAPL", shares: 1, averageCost: 10, currency: "USD")
        try book.replace(with: [original])
        let review = try book.review(mapped: table, mapping: mapping, directory: registry)
        precondition(review.rows.count == 2 && review.adds == 1 && review.unknown == ["ZZZZ"])
        precondition(review.skipped == 1 && review.otherAccounts == 1 && review.account == "Family, long-term")
        precondition(review.rows[0].averageCost == Decimal(string: "411.5"))
        precondition(review.rows[1].averageCost == Decimal(string: "0.33333333"))
        precondition(PositionBook(files: files).positions == [original])
        try book.confirm(review)
        precondition(PositionBook(files: files).positions == review.rows)
        let ambiguous = try HoldingsCSVMapping.parse(Data("Ticker,Shares,Cost Basis,Currency\nAAPL,2,1,USD".utf8))
        precondition(HoldingsCSVMapping.suggest(ambiguous.header).cost == nil)
        let transaction = try HoldingsCSVMapping.parse(Data("Ticker,Shares,Total Cost Basis,Currency,Trade Date\nAAPL,2,1,USD,2026-11-23".utf8))
        try refuses(HoldingsCSVMapping.suggest(transaction.header), table: transaction, "transaction history")
        precondition(HoldingsCSVMapping.amount("1,50") == nil)
        do { _ = try HoldingsCSVMapping.parse(Data("Ticker,Shares\nAAPL,\"1\"0".utf8)); preconditionFailure("Accepted trailing unquoted digits") }
        catch is PositionsCSV.Issue { }
        let duplicate = try HoldingsCSVMapping.parse(Data((authored + "\"Family, long-term\",3,4,AAPL,USD,210\r\n").utf8))
        try refuses(mapping, table: duplicate, "repeats AAPL")

        let venues = try HoldingsCSVMapping.parse(Data("""
        Account,Ticker,Quantity,Average Cost,Currency,Exchange
        Brokerage A,PLTR,4,120,USD,XNAS
        Brokerage A,CRWD,2,100,USD,
        Brokerage A,AAPL,1,200,USD,NYSE
        Brokerage A,MSFT,2,20,USD,XNAS
        Brokerage B,BKSY,4,4,USD,XNYS
        """.utf8))
        var venueMapping = HoldingsCSVMapping.suggest(venues.header)
        precondition(venueMapping.exchange == 5)
        venueMapping.accountFilter = "Brokerage A"
        let palantir = SECListing(symbol: "PLTR", name: "Palantir Technologies Inc.", cik: "0001321655", exchange: "Nasdaq")
        let crowdStrike = SECListing(symbol: "CRWD", name: "CrowdStrike Holdings, Inc.", cik: "0001535527", exchange: "Nasdaq")
        let apple = SECListing(symbol: "AAPL", name: "Apple Inc.", cik: "0000320193", exchange: "Nasdaq")
        let incorrectMicrosoft = SECListing(symbol: "MSFT", name: "Different company", cik: "0001321655", exchange: "Nasdaq")
        let beforeLookup = try book.review(mapped: venues, mapping: venueMapping, directory: registry)
        let requests = Dictionary(uniqueKeysWithValues: beforeLookup.listingCandidates.map { ($0.symbol, $0) })
        precondition(Set(requests.keys) == ["PLTR", "CRWD", "AAPL", "MSFT"])
        precondition(requests["PLTR"]?.exchange == "Nasdaq" && requests["CRWD"]?.exchange == nil)
        precondition(beforeLookup.rows.isEmpty && beforeLookup.otherAccounts == 1)
        let resolved = try book.review(mapped: venues, mapping: venueMapping, directory: registry, verified: [
            "PLTR": palantir, "CRWD": crowdStrike, "AAPL": apple, "MSFT": incorrectMicrosoft
        ])
        precondition(resolved.rows.map(\.listing) == [palantir, crowdStrike])
        precondition(resolved.unknown == ["AAPL", "MSFT"])
        precondition(book.positions == review.rows)
        let destination = book.activeID
        try book.create("Another portfolio")
        do { try book.confirm(resolved); preconditionFailure("Imported into a different portfolio") }
        catch PositionBook.Failure.changed { }
        precondition(book.positions.isEmpty)
        try book.select(destination)
        let refreshed = try book.review(mapped: venues, mapping: venueMapping, directory: registry, verified: ["PLTR": palantir, "CRWD": crowdStrike])
        try book.confirm(refreshed)
        precondition(PositionBook(files: files).positions.compactMap(\.listing) == [crowdStrike, palantir])
        let conflictingPalantir = SECListing(symbol: "PLTR", name: "Different company", cik: "0001535527", exchange: "Nasdaq")
        let retained = try book.review(mapped: venues, mapping: venueMapping, directory: registry, verified: ["PLTR": conflictingPalantir])
        precondition(retained.rows.first(where: { $0.symbol == "PLTR" })?.listing == palantir)

        let precise = PortfolioPosition(symbol: "PLTR", shares: Decimal(string: "0.123456789012345")!,
                                        averageCost: 120, currency: "USD", listing: palantir)
        let export = try PositionsCSV.encode([precise, original])
        let exported = try HoldingsCSVMapping.parse(export)
        let exportMapping = HoldingsCSVMapping.suggest(exported.header)
        precondition(exported.header.joined(separator: ",") == PositionsCSV.listingHeader && exportMapping.issuer == 5)
        let imported = try HoldingsCSVMapping.decode(exported, mapping: exportMapping, directory: registry, verified: ["PLTR": palantir])
        precondition(imported.positions == [original, precise])
        let unavailable = try HoldingsCSVMapping.decode(exported, mapping: exportMapping, directory: registry)
        precondition(unavailable.listingCandidates == [.init(symbol: "PLTR", exchange: "Nasdaq", cik: "0001321655")])
        let wrongIssuer = try HoldingsCSVMapping.decode(exported, mapping: exportMapping, directory: registry, verified: ["PLTR": conflictingPalantir])
        precondition(wrongIssuer.positions == [original] && wrongIssuer.unknown == ["PLTR"])
        let withoutCost = try HoldingsCSVMapping.parse(Data("Ticker,Quantity,Currency\nNVDA,2,USD\n".utf8))
        let unknownCost = try book.review(mapped: withoutCost, mapping: HoldingsCSVMapping.suggest(withoutCost.header), directory: registry)
        precondition(unknownCost.rows.count == 1 && unknownCost.rows[0].averageCost == nil)
        try book.confirm(unknownCost)
        let restored = PositionBook(files: files).positions.first { $0.symbol == "NVDA" }
        precondition(restored == unknownCost.rows.first)
        let onlyUnknown = try PositionsCSV.encode(unknownCost.rows)
        let roundTripUnknown = try PositionsCSV.decode(onlyUnknown, directory: registry)
        precondition(roundTripUnknown == unknownCost.rows)
        print("Mapped CSV verified account isolation, cost basis, exact listings and confirmation guards.")
    }
    private static func verifyCSV(at directory: URL) throws {
        let registry = ResearchCompany.initial
        let apple = PortfolioPosition(symbol: "AAPL", shares: Decimal(string: "1.00000001")!, averageCost: Decimal(string: "123.12345678")!, currency: "USD")
        let tsm = PortfolioPosition(symbol: "TSM", shares: Decimal(string: "0.125")!, averageCost: 105, currency: "TWD")
        let nvidia = PortfolioPosition(symbol: "NVDA", shares: 1, averageCost: 2, currency: "JPY")
        let input = try PositionsCSV.encode([tsm, apple])
        precondition(String(decoding: input, as: UTF8.self) == "symbol,shares,average_cost,currency\r\nAAPL,1.00000001,123.12345678,USD\r\nTSM,0.125,105,TWD\r\n")
        let roundTrip = try PositionsCSV.decode(input, directory: registry)
        precondition(roundTrip == [apple, tsm])
        let quoted = Data("\u{FEFF}\"symbol\",shares,average_cost,currency\r\n\"NVDA\",1,2.00,\"JPY\"\r\n".utf8)
        let quotedRows = try PositionsCSV.decode(quoted, directory: registry)
        precondition(quotedRows == [nvidia])
        for bad in ["TSM,1.2,3,TWD\nTSM,9,0,USD", "=AAPL,1,2,USD", "AAPL,=1+1,3,USD", "BAD,1,2,USD", "TSM,1,3,INVALID", "AAPL,1e2,3,USD",
                    "AAPL,0,1,USD", "AAPL,3,-1,USD", "AAPL,1.99999999999999999999999999999999999999999,3,USD", "TSM,1,2,3,TWD"] {
            do { _ = try PositionsCSV.decode(Data((PositionsCSV.header + "\n" + bad).utf8), directory: registry); preconditionFailure("Accepted invalid CSV") }
            catch let failure as PositionsCSV.Issue { precondition(failure.message.contains("Row ")) }
        }
        do { _ = try PositionsCSV.decode(Data(repeating: 32, count: PositionsCSV.limit + 1), directory: registry); preconditionFailure("Large file accepted") } catch is PositionsCSV.Issue {}
        do { _ = try PositionsCSV.encode([.init(symbol: "=1+2", shares: 1, averageCost: 1, currency: "USD")]); preconditionFailure("Formula export") } catch is PositionsCSV.Issue {}
        let files = ResearchFileStore(directory: directory.appendingPathComponent("csv"))
        var book = PositionBook(files: files)
        try book.rename("Long term")
        try book.replace(with: [nvidia, .init(symbol: "TSM", shares: 2, averageCost: 22, currency: "USD")])
        let original = book.positions
        let review = try book.review(input, directory: registry)
        precondition(review.adds == 1 && review.portfolioName == "Long term" && review.previous["TSM"]?.currency == "USD")
        precondition(book.positions == original && PositionBook(files: files).positions == original)
        try book.confirm(review)
        precondition(book.positions == [apple, nvidia, tsm] && PositionBook(files: files).positions == book.positions)
        let stale = try book.review(input, directory: registry)
        var other = PositionBook(files: files)
        try other.rename("New name")
        do { try book.confirm(stale); preconditionFailure("Replaced external edit") } catch PositionBook.Failure.changed {}
        let outdated = try other.review(input, directory: registry)
        try other.create("Another portfolio")
        do { try other.confirm(outdated); preconditionFailure("Wrong target updated") } catch PositionBook.Failure.changed {}
        precondition(PositionBook(files: files).positions.isEmpty)
        print("Local CSV verified exact fictional multicurrency round trip, review/cancel, bounded input, atomic merge and stale target handling.")
    }

    private static func verifyQuickAdd(at directory: URL) throws {
        let registry = ResearchCompany.initial
        let apple = registry.first { $0.symbol == "AAPL" }!
        let live = PositionQuickAdd.connection(mode: .live, server: "http://127.0.0.1:8787")

        // Exact ticker and SEC issuer against the authorized directory.
        guard case .success(let request) = PositionQuickAdd.open(apple, directory: registry, connection: live) else { preconditionFailure("Exact company refused") }
        precondition(request.company == apple && request.problem(directory: registry, connection: live) == nil)
        precondition(PositionQuickAdd.check(.init(symbol: "aapl", name: "Apple", cik: apple.cik), in: registry) == .unknownCompany)
        precondition(PositionQuickAdd.check(.init(symbol: "ZZZZ", name: "Unknown", cik: "0000000001"), in: registry) == .unknownCompany)
        precondition(PositionQuickAdd.check(.init(symbol: "AAPL", name: "Apple", cik: "320193"), in: registry) == .issuerMismatch)
        precondition(PositionQuickAdd.check(.init(symbol: "AAPL", name: "Apple", cik: "0001045810"), in: registry) == .issuerMismatch)
        precondition(PositionQuickAdd.check(.init(symbol: "=AAPL", name: "Apple", cik: apple.cik), in: [.init(symbol: "=AAPL", name: "x", cik: apple.cik)]) == .unknownCompany)
        // GOOG and GOOGL share an issuer but stay distinct tickers.
        let classC = registry.first { $0.symbol == "GOOG" }!
        guard case .success(let alphabet) = PositionQuickAdd.open(classC, directory: registry, connection: live) else { preconditionFailure("GOOG refused") }
        precondition(alphabet.company.symbol == "GOOG")
        precondition(PositionQuickAdd.check(classC, in: registry.filter { $0.symbol != "GOOG" }) == .unknownCompany)

        // A different connection or directory never retargets the selected issuer.
        precondition(request.problem(directory: registry, connection: PositionQuickAdd.connection(mode: .live, server: "http://10.0.0.2:8787")) == .connectionChanged)
        precondition(request.problem(directory: registry, connection: PositionQuickAdd.connection(mode: .demo, server: "http://127.0.0.1:8787")) == .connectionChanged)
        precondition(request.problem(directory: registry.filter { $0.symbol != "AAPL" }, connection: live) == .unknownCompany)
        let reissued = registry.map { $0.symbol == "AAPL" ? ResearchCompany(symbol: "AAPL", name: "Apple", cik: "0000000002") : $0 }
        precondition(request.problem(directory: reissued, connection: live) == .issuerMismatch)

        // Recording into a chosen, non-active portfolio keeps everything else.
        let files = ResearchFileStore(directory: directory.appendingPathComponent("quick-add"))
        let file = files.url("portfolio-positions.json")
        func bytes(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data() }
        var book = PositionBook(files: files)
        let nvidia = PortfolioPosition(symbol: "NVDA", shares: 3, averageCost: 50, currency: "USD")
        let held = PortfolioPosition(symbol: "AAPL", shares: 2, averageCost: 100, currency: "USD")
        try book.replace(with: [nvidia, held])
        let primary = book.activeID
        try book.create("Long term")
        let longTerm = book.activeID
        try book.replace(with: [nvidia])
        try book.select(primary)
        let before = try Data(contentsOf: file)
        // Opening, reading the target and cancelling make no write.
        precondition(book.position("AAPL", in: longTerm) == nil && book.position("AAPL", in: primary) == held)
        precondition(PositionBook(files: files).activeID == primary && bytes(file) == before)

        let added = PortfolioPosition(symbol: "AAPL", shares: Decimal(string: "1.5")!, averageCost: Decimal(string: "180.25")!, currency: "USD")
        try book.record(added, in: longTerm, replacing: nil)
        let reopened = PositionBook(files: files)
        precondition(reopened.activeID == longTerm && reopened.positions == [added, nvidia], "Recorded in the chosen portfolio")
        precondition(reopened.portfolios.first { $0.id == primary }?.positions == [held, nvidia], "Same symbol elsewhere stays separate")
        precondition(reopened.portfolios.map(\.name) == ["My portfolio", "Long term"])

        // An existing position must be identified and explicitly chosen before it is replaced.
        let afterAdd = try Data(contentsOf: file)
        let bigger = PortfolioPosition(symbol: "AAPL", shares: 4, averageCost: 150, currency: "USD")
        do { try book.record(bigger, in: primary, replacing: nil); preconditionFailure("Silently replaced an existing position") }
        catch PositionBook.Failure.changed { precondition(bytes(file) == afterAdd) }
        try book.record(bigger, in: primary, replacing: held)
        precondition(PositionBook(files: files).portfolios.first { $0.id == primary }?.positions == [bigger, nvidia])
        precondition(PositionBook(files: files).portfolios.first { $0.id == longTerm }?.positions == [added, nvidia])

        // A stale view of the saved position, another window's write, or a mismatched ticker writes nothing.
        let settled = try Data(contentsOf: file)
        do { try book.record(bigger, in: primary, replacing: held); preconditionFailure("Replaced a position the reader didn't see") }
        catch PositionBook.Failure.changed {}
        var otherWindow = PositionBook(files: files)
        try otherWindow.rename("Renamed elsewhere")
        let renamed = try Data(contentsOf: file)
        do { try book.record(added, in: longTerm, replacing: added); preconditionFailure("Stale book overwrote another window") }
        catch PositionBook.Failure.changed {}
        do { try otherWindow.record(added, in: primary, replacing: nvidia); preconditionFailure("Replaced a different ticker") }
        catch PositionBook.Failure.invalid {}
        do { try otherWindow.record(added, in: "missing", replacing: nil); preconditionFailure("Wrote a missing portfolio") }
        catch PositionBook.Failure.invalid {}
        do { try otherWindow.record(.init(symbol: "AAPL", shares: 0, averageCost: 1, currency: "USD"), in: primary, replacing: bigger); preconditionFailure("Accepted zero shares") }
        catch PositionBook.Failure.invalid {}
        precondition(settled != renamed && bytes(file) == renamed)

        // Unreadable saved data is never overwritten by a quick-add.
        let corrupted = Data("{".utf8)
        try corrupted.write(to: file)
        var broken = PositionBook(files: files)
        precondition(broken.loadError)
        do { try broken.record(added, in: primary, replacing: nil); preconditionFailure("Overwrote unreadable data") } catch PositionBook.Failure.invalid {}
        precondition(bytes(file) == corrupted)

        // Sample holdings are separate from the saved book.
        precondition(PortfolioPosition.samples.map(\.symbol) == ["NVDA", "AAPL"] && PortfolioPosition.samples[1].shares == 2.5)
        print("Quick-add verified exact ticker and issuer checks, connection changes, chosen-portfolio writes, separate same-symbol positions, explicit edits, stale and unreadable saves, and no write on cancel.")
    }

}

private extension PortfolioPositionsCheck {
    static func verifyImportedValues(files: ResearchFileStore) throws {
        let directory: [ResearchCompany] = [
            .init(symbol: "AAPL", name: "Apple", cik: "0000320193"),
            .init(symbol: "NVDA", name: "NVIDIA", cik: "0001045810"),
            .init(symbol: "TSM", name: "TSMC", cik: "0001046179")
        ]
        let csv = Data("""
        Account,Symbol,Quantity,Average Cost,Current Value,Last Price,Currency
        Taxable,AAPL,9,100,"$1,980.50",220,USD
        Taxable,NVDA,2,50,300,150,USD
        Retirement,AAPL,3,93,660,220,USD
        Retirement,TSM,1,222,,240,USD
        """.utf8)
        let table = try HoldingsCSVMapping.parse(csv)
        var mapping = HoldingsCSVMapping.suggest(table.header)
        precondition(mapping.marketValue == nil && mapping.cost == 3)
        mapping.marketValue = 4
        let filesPerImport = UUID()
        var book = PositionBook(files: files)
        func reject(_ invalid: HoldingsCSVMapping.Mapping) throws {
            do {
                _ = try book.reviewAccounts(mapped: table, mapping: invalid, directory: directory, verified: [:])
                fatalError("Accepted invalid imported market value mapping")
            } catch is PositionsCSV.Issue { }
        }
        try reject(mapping)
        mapping.valuationFileID = filesPerImport
        mapping.valuationDay = "2024-02-30"
        try reject(mapping)
        mapping.valuationDay = "9999-12-31"
        try reject(mapping)
        mapping.valuationDay = "2024-02-29"
        var wrongColumn = mapping
        wrongColumn.marketValue = 5
        try reject(wrongColumn)
        wrongColumn = mapping
        wrongColumn.cost = nil
        wrongColumn.marketValue = 3
        try reject(wrongColumn)
        let review = try book.reviewAccounts(mapped: table, mapping: mapping, directory: directory, verified: [:])
        precondition(book.positions.isEmpty)
        try book.confirmAccounts(review, names: ["Taxable": "Checking valuation", "Retirement": "Other valuation"])
        let saved = PositionBook(files: files)
        precondition(!saved.loadError && saved.positions.count == 2)
        let latest = PortfolioImportSnapshot(day: "2024-02-29", currency: "USD", amount: 2280.50, holdingsCount: 2,
                                             holdings: saved.positions.compactMap(PortfolioImportSnapshot.Holding.init))
        precondition(saved.portfolios.first { $0.name == "Checking valuation" }?.importedSnapshots == [latest])
        precondition(latest.holdings?.map(\.shares) == [9, 2] && latest.holdings?.map(\.amount) == [1980.50, 300])
        var olderFormat = latest
        olderFormat.holdings = nil
        precondition(olderFormat.valid)
        var incompleteBreakdown = latest
        incompleteBreakdown.holdings?.removeLast()
        precondition(!incompleteBreakdown.valid)
        precondition(saved.portfolios.first { $0.name == "Other valuation" }?.importedSnapshots == nil)
        precondition(PortfolioPosition.importedValues(saved.positions)["USD"] == .init(amount: 2280.50, day: "2024-02-29", fileID: filesPerImport))
        precondition(PortfolioPosition.costs(saved.positions)["USD"] == 1000)
        precondition(PortfolioPosition.marketValues(saved.positions, quotes: ["AAPL": (250, "USD")]).isEmpty)
        precondition(PortfolioPosition.importedValues(saved.portfolios.flatMap(\.positions)).isEmpty)
        var changed = saved.positions
        changed[0].importedValue = .init(amount: 1980.50, day: "2024-02-29", fileID: UUID())
        precondition(PortfolioPosition.importedValues(changed).isEmpty)
        changed[0].importedValue = .init(amount: 1980.50, day: "2024-03-01", fileID: filesPerImport)
        precondition(PortfolioPosition.importedValues(changed).isEmpty)
        let export = try PositionsCSV.encode(saved.positions)
        let roundTrip = try PositionsCSV.decode(export, directory: directory)
        precondition(roundTrip.allSatisfy { $0.importedValue == nil })
        let unmarked = try book.review(export, directory: directory)
        try book.confirm(unmarked)
        precondition(PortfolioPosition.importedValues(book.positions).isEmpty)
        precondition(book.portfolios.first { $0.id == book.activeID }?.importedSnapshots == [latest])

        let early = try HoldingsCSVMapping.parse(Data("""
        Ticker,Quantity,Current Value,Currency
        AAPL,2,250,USD
        NVDA,1,50,USD
        """.utf8))
        var historyMapping = HoldingsCSVMapping.suggest(early.header)
        historyMapping.marketValue = 2
        historyMapping.valuationDay = "2023-12-31"
        historyMapping.valuationFileID = UUID()
        let archive = try book.review(mapped: early, mapping: historyMapping, directory: directory)
        precondition(archive.canSaveHistory)
        let positionsBeforeArchive = book.positions
        try book.confirmHistory(archive)
        precondition(book.positions == positionsBeforeArchive)
        let prior = PortfolioImportSnapshot(day: "2023-12-31", currency: "USD", amount: 300, holdingsCount: 2,
                                            holdings: archive.rows.compactMap(PortfolioImportSnapshot.Holding.init))
        precondition(book.portfolios.first { $0.id == book.activeID }?.importedSnapshots == [prior, latest])
        do { try book.confirmHistory(archive); fatalError("An old report review wrote over a newer file revision") }
        catch PositionBook.Failure.changed { }
        let reload = PositionBook(files: files)
        precondition(!reload.loadError && reload.portfolios.first { $0.id == reload.activeID }?.importedSnapshots == [prior, latest])
        let revised = try HoldingsCSVMapping.parse(Data("Ticker,Quantity,Current Value,Currency\nAAPL,2,200,USD\n".utf8))
        let corrected = try book.review(mapped: revised, mapping: historyMapping, directory: directory)
        try book.confirmHistory(corrected)
        let revision = PortfolioImportSnapshot(day: "2023-12-31", currency: "USD", amount: 200, holdingsCount: 1,
                                               holdings: corrected.rows.compactMap(PortfolioImportSnapshot.Holding.init))
        precondition(book.portfolios.first { $0.id == book.activeID }?.importedSnapshots == [revision, latest])
    }

    static func verifyAccountImport(files: ResearchFileStore) throws {
        let directory = ResearchCompany.initial
        let csv = """
        Account Number,Ticker,Quantity,Average Cost,Currency,Exchange
        734011,AAPL,4,100,USD,
        734011,MU,7,89,USD,XNAS
        882090,AAPL,2,93,USD,
        882090,MU,1,90,USD,XNAS
        794009,Cash,,,,
        ,AAPL,8,34,USD,
        """
        let source = try HoldingsCSVMapping.parse(Data(csv.utf8))
        let mapping = HoldingsCSVMapping.suggest(source.header)
        let micron = SECListing(symbol: "MU", name: "Micron Technology", cik: "0000723125", exchange: "Nasdaq")
        var stored = PositionBook(files: files)
        try stored.create("Imported portfolio 1")
        let previous = stored.portfolios
        let plan = try stored.reviewAccounts(mapped: source, mapping: mapping, directory: directory, verified: ["734011": ["MU": micron]])
        precondition(plan.allAccounts.map(\.id) == ["734011", "882090", "794009"] && plan.unassigned == 1)
        precondition(plan.importable.map(\.suggestedName) == ["Imported portfolio 2", "Imported portfolio 3"])
        precondition(plan.importable.map { $0.result.positions.map(\.shares) } == [[4, 7], [2]])
        precondition(plan.allAccounts[1].result.listingCandidates.first?.exchange == "Nasdaq")
        precondition(PositionBook(files: files).portfolios == previous)
        do {
            try stored.confirmAccounts(plan, names: ["734011": "Growth", "882090": "grÓwth"])
            fatalError("A conflicting account name committed the batch")
        } catch PositionBook.Failure.invalid { }
        precondition(PositionBook(files: files).portfolios == previous)
        let verified = try stored.reviewAccounts(mapped: source, mapping: mapping, directory: directory,
                                                verified: ["734011": ["MU": micron], "882090": ["MU": micron]])
        let labels = ["734011": "Taxable stocks", "882090": "Retirement stocks"]
        var stale = stored
        try stored.confirmAccounts(verified, names: labels)
        let persisted = PositionBook(files: files)
        precondition(persisted.portfolios.count == previous.count + 2 && persisted.portfolios.prefix(previous.count).elementsEqual(previous))
        precondition(persisted.portfolios.suffix(2).map(\.name) == ["Taxable stocks", "Retirement stocks"])
        precondition(persisted.portfolios.suffix(2).map { $0.positions.first?.shares } == [4, 2])
        precondition(persisted.portfolios.last?.positions.last?.listing == micron && persisted.positions.first?.shares == 4)
        let payload = try String(contentsOf: files.url("portfolio-positions.json"), encoding: .utf8)
        precondition(!payload.contains("734011") && !payload.contains("882090"))
        do {
            try stale.confirmAccounts(verified, names: ["734011": "Duplicate A", "882090": "Duplicate B"])
            fatalError("A stale preview committed a duplicate import")
        } catch PositionBook.Failure.changed { }
        precondition(PositionBook(files: files).portfolios == persisted.portfolios)
    }

    static func verifyActivity(files: ResearchFileStore) throws {
        let header = "Activity Date,Process Date,Settle Date,Instrument,Description,Trans Code,Quantity,Price,Amount,Account"
        let fill = #"""
        11/24/2026,11/24/2026,11/25/2026,AAPL,"Fractional, fill
        CUSIP: 037833100",Buy,0.25,$200.00,($50.00),1
        """#
        let dividend = #"2026-11-20,,,NVDA,"Dividend ""Q3""",CDIV,,,$1.25,1"#
        let transfer = #"2026-11-19,,,,"Deposit",ACH,,,"$1,200.00",1"#
        let footer = #""Broker report for informational purposes only.""#
        let decoded = try BrokerageActivityCSV.decode(Data("\u{FEFF}Account activity report\r\n\(header)\r\n\(fill)\r\n\(fill)\r\n\(dividend)\r\n\(transfer)\r\n\(footer)\r\n".utf8))
        precondition(decoded.count == 4 && decoded[0] == decoded[1])
        precondition(decoded[0].date == "2026-11-24" && decoded[0].amount == -50 && decoded[0].units == 0.25 && decoded[0].price == 200)
        precondition(decoded[0].symbol == "AAPL" && decoded[0].detail == "Fractional, fill\nCUSIP: 037833100")
        precondition(decoded[2].title == "Dividend" && decoded[2].amount == 1.25)
        precondition(decoded[3].symbol == nil && decoded[3].amount == 1200)
        precondition(decoded.filter { $0.matches(.trades) }.count == 2)
        precondition(decoded.filter { $0.matches(.dividends) }.count == 1)
        let now = ISO8601DateFormatter().date(from: "2026-11-24T01:15:00Z")!
        let extra: [ImportedBrokerageActivity] = [
            .init(date: "2026-11-21", code: "WITHDRAWAL", symbol: nil, amount: -200, currency: "USD", units: nil, detail: nil),
            .init(date: "2026-11-22", code: "CDIV", symbol: "NVDA", amount: -0.25, currency: "USD", units: nil, detail: nil),
            .init(date: "2026-09-01", code: "INT", symbol: nil, amount: 2, currency: "USD", units: nil, detail: nil),
            .init(date: "2025-12-30", code: "DIVIDEND", symbol: nil, amount: 6, currency: "USD", units: nil, detail: nil),
            .init(date: "2026-11-21", code: "DIVIDEND", symbol: nil, amount: 5, currency: "EUR", units: nil, detail: nil),
            .init(date: "2026-11-24", code: "DEPOSIT", symbol: nil, amount: 99, currency: "USD", units: nil, detail: nil),
        ]
        let month = ImportedCashActivity.summary(decoded + extra, period: .month, now: now)
        precondition(month?.firstRecord == "2026-11-19" && month?.latestRecord == "2026-11-22")
        precondition(month?.currencies == [.init(currency: "EUR", dividends: 5), .init(currency: "USD", dividends: 1, transfers: 1_000)])
        let annual = ImportedCashActivity.summary(decoded + extra, period: .year, now: now)
        precondition(annual?.currencies.last?.interest == 2 && annual?.firstRecord == "2026-09-01")
        precondition(ImportedCashActivity.summary(decoded + extra, period: .all, now: now)?.currencies.last?.dividends == 7)
        let snapshotInterval = ImportedActivityInterval(after: "2026-11-19", through: "2026-11-22", currency: "USD")
        precondition(snapshotInterval.records(in: decoded + extra) == [decoded[2], extra[0], extra[1]])
        let nextInterval = ImportedActivityInterval(after: "2026-11-22", through: "2026-11-24", currency: "USD")
        precondition(nextInterval.records(in: decoded + extra) == [decoded[0], decoded[1], extra[5]])
        let fullReport = Data(([header] + Array(repeating: fill, count: 1600)).joined(separator: "\n").utf8)
        precondition(fullReport.count > PositionsCSV.limit && fullReport.count < BrokerageActivityCSV.limit)
        let fullRows = try BrokerageActivityCSV.decode(fullReport)
        precondition(fullRows.count == 1600)

        let fidelityStyle = Data("""
        Run Date,Account,Account Number,Action,Symbol,Description,Quantity,Price,Currency,Amount
        11/20/2026,Taxable,account-a,YOU BOUGHT APPLE INC,AAPL,APPLE INC,2,147.50,USD,-295
        11/18/2026,Taxable,account-a,DIVIDEND RECEIVED APPLE INC,AAPL,APPLE INC,—,N/A,USD,0.54
        11/16/2026,Taxable,account-a,ELECTRONIC FUNDS TRANSFER RECEIVED,,,--,,USD,250
        """.utf8)
        let fidelityRows = try BrokerageActivityCSV.decode(fidelityStyle)
        precondition(fidelityRows.map(\.code) == ["BUY", "DIVIDEND", "ACH"])
        precondition(fidelityRows.map(\.amount) == [-295, 0.54, 250])
        precondition(fidelityRows[0].units == 2 && fidelityRows[0].price == 147.50)
        precondition(fidelityRows.allSatisfy { $0.detail?.contains("account-a") == false })
        let mixedActivity = String(decoding: fidelityStyle, as: UTF8.self)
            .replacingOccurrences(of: "Taxable,account-a,DIVIDEND", with: "Taxable,account-b,DIVIDEND")
        do { _ = try BrokerageActivityCSV.decode(Data(mixedActivity.utf8)); fatalError("Merged two account identifiers under the same display name") }
        catch is PositionsCSV.Issue {}

        let schwabStyle = Data("""
        Date,Action,Symbol,Description,Quantity,Price,Fees & Comm,Amount
        11/20/2026,Sell,AAPL,APPLE INC,1,$220.75,,$220.75
        11/18/2026,Cash Dividend,AAPL,APPLE INC,—,—,,$0.27
        11/16/2026,Reinvest Shares,AAPL,APPLE INC,0.0031,$218.31,,$0
        11/12/2026,Journal,0,Journal transaction,—,$0.00,,$12.00
        11/11/2026,,0,Monetary transaction,—,$0.00,,($15.00)
        """.utf8)
        let schwabRows = try BrokerageActivityCSV.decode(schwabStyle)
        precondition(schwabRows.map(\.code) == ["SELL", "DIVIDEND", "REINVEST", "OTHER", "OTHER"])
        precondition(schwabRows.last?.symbol == nil && schwabRows.last?.amount == -15 && schwabRows.last?.currency == "USD")
        precondition(schwabRows[3].detail?.contains("Journal") == true && !schwabRows[3].matches(.cash))

        for invalid in [
            [header, fill, String(dividend.dropLast()) + "2"].joined(separator: "\n"),
            [header, dividend.replacingOccurrences(of: "2026-11-20", with: "2026-02-30")].joined(separator: "\n"),
            [header, fill.replacingOccurrences(of: "($50.00)", with: "($5x.00)")].joined(separator: "\n"),
            [header, fill.replacingOccurrences(of: "$200.00", with: "$-200.00")].joined(separator: "\n"),
            [header, footer, fill].joined(separator: "\n"),
            "symbol,shares,average_cost,currency\nAAPL,3,100,USD"
        ] {
            do {
                _ = try BrokerageActivityCSV.decode(Data(invalid.utf8))
                fatalError("Imported a malformed or wrong-account activity file")
            } catch is PositionsCSV.Issue {}
        }

        var ledger = BrokerageActivityBook(files: files)
        let stale = ledger
        precondition(ledger.canRead && ledger.rows(in: "primary").isEmpty)
        precondition(ledger.newRows(decoded, in: "primary").count == 4)
        precondition(!FileManager.default.fileExists(atPath: files.url("portfolio-activity.json").path))
        let inserted = try ledger.merge(decoded, in: "primary")
        precondition(inserted == 4 && ledger.rows(in: "primary") == decoded)
        let repeatCount = try ledger.merge(decoded, in: "primary")
        precondition(repeatCount == 0 && ledger.rows(in: "primary").count == 4)
        let overlapping = try ledger.merge([decoded[0], decoded[2]], in: "primary")
        precondition(overlapping == 0)
        var earlier = decoded[0]
        earlier.price = nil
        let olderAppBook = try ledger.merge([earlier], in: "legacy")
        precondition(olderAppBook == 1)
        let updatedImport = try ledger.merge([decoded[0]], in: "legacy")
        precondition(updatedImport == 0)
        let newAccount = try ledger.merge([decoded[2]], in: "second")
        precondition(newAccount == 1)
        var outdated = stale
        do { _ = try outdated.merge([decoded[2]], in: "primary"); fatalError("Overwrote a newer activity file") }
        catch BrokerageActivityBook.Failure.changed {}
        var reopened = BrokerageActivityBook(files: files)
        precondition(reopened.rows(in: "primary") == decoded && reopened.rows(in: "second") == [decoded[2]])
        try reopened.clear("primary")
        let recovered = BrokerageActivityBook(files: files)
        precondition(recovered.rows(in: "primary").isEmpty && recovered.rows(in: "second").count == 1)
        let corruption = Data("bad file".utf8)
        let path = files.url("portfolio-activity.json")
        try corruption.write(to: path, options: .atomic)
        var unreadable = BrokerageActivityBook(files: files)
        precondition(!unreadable.canRead)
        do { _ = try unreadable.merge(decoded, in: "primary"); fatalError("Replaced unreadable data") }
        catch BrokerageActivityBook.Failure.unreadable {}
        let intact = try Data(contentsOf: path)
        precondition(intact == corruption)
    }
}
