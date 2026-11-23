import Foundation

@main enum PortfolioPositionsCheck {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = ResearchFileStore(directory: dir)
        var book = PositionBook(files: files)
        precondition(book.positions.isEmpty && !book.loadError)
        let fractional = PortfolioPosition(symbol: "AAPL", shares: 2.5, averageCost: 100, currency: "USD")
        let foreign = PortfolioPosition(symbol: "TSM", shares: 1, averageCost: 90, currency: "EUR")
        try book.replace(with: [fractional, foreign])
        var reopened = PositionBook(files: files)
        precondition(reopened.positions == [fractional, foreign])
        precondition(PortfolioPosition.costs(reopened.positions) == ["USD": 250, "EUR": 90])
        precondition(fractional.valuation(price: 95, currency: "USD")?.change == -12.5)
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
        precondition(PortfolioPosition.gains([fractional, foreign], quotes: ["AAPL": (90, "USD"), "TSM": (100, "EUR")]) == ["USD": -25, "EUR": 10])
        precondition(PortfolioPosition.gains([fractional, foreign], quotes: ["AAPL": (90, "USD"), "TSM": (100, "USD")]) == ["USD": -25])
        let other = PortfolioPosition(symbol: "NVDA", shares: 1, averageCost: 1, currency: "USD")
        precondition(PortfolioPosition.gains([fractional, other], quotes: ["AAPL": (110, "USD")]).isEmpty)
        let half = PortfolioPosition(symbol: "GOOG", shares: 0.5, averageCost: 500, currency: "USD")
        let zero = PortfolioPosition(symbol: "XYZ", shares: 1, averageCost: 0, currency: "USD")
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
        print("Portfolio migrations, separate positions, selection/rename, stale writes, unreadable data and currency-isolated valuation passed.")
    }
}
