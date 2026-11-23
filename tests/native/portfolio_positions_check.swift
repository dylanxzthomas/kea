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
        print("Portfolio add, edit, remove, relaunch, isolated currencies and valuations passed.")
    }
}
