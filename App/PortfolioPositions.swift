//
//  PortfolioPositions.swift
//  Kea
//
//  The Portfolio tab and everything behind it. Models: manual positions and the on-device
//  `PositionBook` (`portfolio-positions.json` via ResearchFileStore), holdings CSV import and mapping,
//  imported value history, linked brokerage estimates, exposure and allocation (from the owner server's
//  `owner/v1/brokerage*` routes), and portfolio filing changes and follows. Views: `PortfolioHomeView`
//  (linked accounts, or sample holdings in Sample mode), `LinkedBrokerageAccounts`,
//  `PortfolioPositionsView`, company-page position entries and the brokerage chooser.
//  The FOUNDATION blocks are extracted by test scripts.
//  Design: docs/design/portfolio-and-brokerage.md
//  Design: docs/ui/portfolio.md
//

import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Manual positions and CSV import

/// A position's value as reported by an imported holdings file on a given day, tied to that import.
struct ImportedPositionValue: Codable, Equatable {
    static let maximumAmount: Decimal = 1_000_000_000_000_000
    let amount: Decimal
    let day: String
    let fileID: UUID

    var valid: Bool { amount >= 0 && amount <= Self.maximumAmount && Self.validDay(day) }

    static func day(for date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    static func validDay(_ day: String) -> Bool {
        guard day.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil else { return false }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        guard let date = formatter.date(from: day) else { return false }
        return formatter.string(from: date) == day
    }
}

/// One manually entered or imported holding: symbol, shares, optional average cost and currency, and
/// optionally the exact SEC listing and imported value.
struct PortfolioPosition: Codable, Equatable, Identifiable {
    let symbol: String
    let shares: Decimal
    let averageCost: Decimal?
    let currency: String
    var listing: SECListing? = nil
    var importedValue: ImportedPositionValue? = nil
    var id: String { symbol }
    var quoteID: String { listing?.id ?? symbol }
    var cost: Decimal? { averageCost.map { shares * $0 } }

    var fundOverlapSecurity: FundPortfolioOverlap.Security? {
        guard valid, currency == "USD" else { return nil }
        if let listing {
            guard listing.exchange == "Nasdaq" else { return nil }
            return .init(symbol: listing.symbol, cik: listing.cik)
        }
        return ResearchCompany.initial.first { $0.symbol == symbol }.map { .init(symbol: $0.symbol, cik: $0.cik) }
    }

    var valid: Bool {
        !symbol.isEmpty && symbol.count <= (listing == nil ? 15 : 20) && symbol == symbol.uppercased()
            && (listing.map { $0.valid && $0.symbol == symbol } ?? true)
            && shares > 0 && shares <= 1_000_000_000
            && (averageCost.map { $0 >= 0 && $0 <= 1_000_000_000 } ?? true)
            && Self.currencies.contains(currency)
            && (importedValue?.valid ?? true)
    }

    static let currencies = ["USD", "CAD", "EUR", "GBP", "JPY", "TWD", "CHF", "AUD", "HKD", "MXN"]
    static let samples: [Self] = [
        .init(symbol: "NVDA", shares: 4, averageCost: 100, currency: "USD"),
        .init(symbol: "AAPL", shares: 2.5, averageCost: 120, currency: "USD")
    ]

    func valuation(price: Decimal, currency quoteCurrency: String) -> (market: Decimal, change: Decimal?)? {
        guard quoteCurrency == currency, price > 0 else { return nil }
        let value = shares * price
        guard !value.isNaN else { return nil }
        return (value, cost.map { value - $0 })
    }

    struct ValueChange: Equatable {
        let amount: Decimal
        let fraction: Decimal?

        init?(value: Decimal, savedCost: Decimal) {
            guard !value.isNaN, value >= 0, !savedCost.isNaN, savedCost >= 0 else { return nil }
            let difference = value - savedCost
            guard !difference.isNaN else { return nil }
            amount = difference
            let ratio = savedCost > 0 ? difference / savedCost : nil
            fraction = ratio.flatMap { $0.isNaN ? nil : $0 }
        }
    }

    func changeFromSavedCost(value: Decimal, currency valueCurrency: String) -> ValueChange? {
        guard valid, currency == valueCurrency, let cost else { return nil }
        return .init(value: value, savedCost: cost)
    }

    static func costs(_ positions: [Self]) -> [String: Decimal] {
        Dictionary(grouping: positions, by: \.currency).compactMapValues { group in
            let costs = group.compactMap(\.cost)
            return costs.count == group.count ? costs.reduce(0, +) : nil
        }
    }

    struct CostAllocation: Identifiable {
        let currency: String
        let total: Decimal
        let holdings: [PortfolioPosition]
        var id: String { currency }

        func weight(of holding: PortfolioPosition) -> Decimal? {
            guard holding.currency == currency, total > 0, let cost = holding.cost else { return nil }
            return cost / total
        }
    }

    static func allocations(_ positions: [Self]) -> [CostAllocation] {
        let totals = costs(positions)
        let groups = Dictionary(grouping: positions, by: \.currency)
        return totals.keys.sorted().map { currency in
            let holdings = groups[currency, default: []].sorted { lhs, rhs in
                let left = lhs.cost ?? 0, right = rhs.cost ?? 0
                return left == right ? lhs.symbol < rhs.symbol : left > right
            }
            return CostAllocation(currency: currency, total: totals[currency, default: 0], holdings: holdings)
        }
    }

    /// A complete market value requires a usable quote for every holding in the currency.
    static func marketValues(_ positions: [Self], quotes: [String: (price: Decimal, currency: String)]) -> [String: Decimal] {
        Dictionary(grouping: positions, by: \.currency).compactMapValues { group in
            var total: Decimal = 0
            for position in group {
                guard let quote = quotes[position.quoteID], let result = position.valuation(price: quote.price, currency: quote.currency) else { return nil }
                total += result.market
            }
            return total
        }
    }

    /// Sum only complete groups from one export and valuation day. Never mix these amounts with current quotes.
    static func importedValues(_ positions: [Self]) -> [String: ImportedPositionValue] {
        Dictionary(grouping: positions, by: \.currency).compactMapValues { group in
            guard let first = group.first?.importedValue else { return nil }
            var total: Decimal = 0
            for position in group {
                guard let value = position.importedValue, value.valid, value.day == first.day,
                      value.fileID == first.fileID else { return nil }
                total += value.amount
            }
            return .init(amount: total, day: first.day, fileID: first.fileID)
        }
    }

    struct Allocation: Identifiable {
        enum Basis: String, Identifiable {
            case market = "Market value", imported = "Imported value", cost = "Cost basis"
            var id: Self { self }
        }

        struct Holding: Identifiable {
            let id: String
            let symbol: String
            let exchange: String?
            let amount: Decimal
        }

        let currency: String
        let basis: Basis
        let total: Decimal
        let day: String?
        let holdings: [Holding]
        var id: Basis { basis }

        func weight(of holding: Holding) -> Decimal? {
            guard total > 0 else { return nil }
            return holding.amount / total
        }
    }

    /// Allocation uses complete holdings from a single basis, in their original currency.
    /// The same exact security can occur in more than one manual account.
    static func allocationBases(_ positions: [Self], quotes: [String: (price: Decimal, currency: String)]) -> [String: [Allocation]] {
        let groups = Dictionary(grouping: positions, by: \.currency)
        let markets = marketValues(positions, quotes: quotes)
        let imports = importedValues(positions)
        let cost = allocations(positions)
        return groups.mapValues { group in
            guard let currency = group.first?.currency else { return [] }
            let byListing = Dictionary(grouping: group, by: \.quoteID)
            func allocation(_ basis: Allocation.Basis, total: Decimal, day: String? = nil,
                            amount: (PortfolioPosition) -> Decimal?) -> Allocation? {
                guard !total.isNaN && total >= 0 else { return nil }
                let holdings = byListing.compactMap { id, positions -> Allocation.Holding? in
                    guard let first = positions.first else { return nil }
                    let amounts = positions.compactMap(amount)
                    guard amounts.count == positions.count else { return nil }
                    return .init(id: id, symbol: first.symbol, exchange: first.listing?.exchange, amount: amounts.reduce(0, +))
                }.sorted { lhs, rhs in lhs.amount == rhs.amount ? (lhs.symbol, lhs.id) < (rhs.symbol, rhs.id) : lhs.amount > rhs.amount }
                guard holdings.count == byListing.count && holdings.reduce(Decimal.zero, { $0 + $1.amount }) == total else { return nil }
                return .init(currency: currency, basis: basis, total: total, day: day, holdings: holdings)
            }
            let market = markets[currency].flatMap { total in
                allocation(.market, total: total) { position in
                    guard let quote = quotes[position.quoteID] else { return nil }
                    return position.valuation(price: quote.price, currency: quote.currency)?.market
                }
            }
            let imported = imports[currency].flatMap { imported in
                allocation(.imported, total: imported.amount, day: imported.day) { $0.importedValue?.amount }
            }
            let savedCost = cost.first { $0.currency == currency }.flatMap { total in
                allocation(.cost, total: total.total) { $0.cost }
            }
            return [market, imported, savedCost].compactMap { $0 }
        }.filter { !$0.value.isEmpty }
    }

    /// A strict, locale-aware decimal entry. Grouping and scientific notation are ambiguous in a position form.
    static func input(_ text: String, locale: Locale) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let normalized = trimmed.replacingOccurrences(of: separator, with: ".")
        guard normalized.range(of: #"^[0-9]{1,10}(\.[0-9]{1,8})?$"#, options: .regularExpression) != nil,
              separator == "." || !trimmed.contains(".") else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Kea's own positions CSV (`symbol,shares,average_cost,currency`, optionally `exchange,cik`) for export
/// and re-import; files are capped at 128 KB.
enum PositionsCSV {
    static let header = "symbol,shares,average_cost,currency"
    static let listingHeader = header + ",exchange,cik"
    static let limit = 128 * 1024
    struct Issue: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    private static let posix = Locale(identifier: "en_US_POSIX")
    fileprivate static func canonical(_ value: Decimal) -> String {
        var number = value
        return NSDecimalString(&number, posix)
    }
    fileprivate static func safeSymbol(_ symbol: String) -> Bool {
        symbol.range(of: #"\A[A-Z0-9][A-Z0-9.-]{0,19}\z"#, options: .regularExpression) != nil
    }
    static func encode(_ positions: [PortfolioPosition]) throws -> Data {
        let includesListings = positions.contains { $0.listing != nil }
        var lines = [includesListings ? listingHeader : header]
        for position in positions.sorted(by: { $0.symbol < $1.symbol }) {
            guard position.valid, safeSymbol(position.symbol) else {
                throw Issue(message: "A saved position has an unsupported ticker or value.")
            }
            var fields = [position.symbol, canonical(position.shares), position.averageCost.map(canonical) ?? "", position.currency]
            if includesListings {
                fields += [position.listing?.exchange ?? "", position.listing?.cik ?? ""]
            }
            lines.append(fields.joined(separator: ","))
        }
        let data = Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
        guard data.count <= limit else { throw Issue(message: "This portfolio exceeds the 128 KB file limit.") }
        return data
    }

    fileprivate static func number(_ text: String) -> Decimal? {
        guard text.range(of: #"\A(?:0|[1-9][0-9]{0,9})(?:\.[0-9]{1,128})?\z"#, options: .regularExpression) != nil,
              let value = Decimal(string: text, locale: posix) else { return nil }
        var normalized = text
        if normalized.contains(".") {
            while normalized.last == "0" { normalized.removeLast() }
            if normalized.last == "." { normalized.removeLast() }
        }
        return canonical(value) == normalized ? value : nil
    }
    static func decode(_ data: Data, directory: [ResearchCompany]) throws -> [PortfolioPosition] {
        guard data.count <= limit else { throw Issue(message: "Choose a CSV file no larger than 128 KB.") }
        guard var text = String(data: data, encoding: .utf8) else { throw Issue(message: "Save the CSV as UTF-8 text.") }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        // Every accepted value is comma-free. A spreadsheet may enclose any of the four fields in quotes.
        func fields(_ line: String) -> [String] {
            line.components(separatedBy: ",").map { field in
                guard field.count >= 2, field.first == "\"", field.last == "\"" else { return field }
                return String(field.dropFirst().dropLast())
            }
        }
        guard let first = lines.first, fields(first) == fields(header) else { throw Issue(message: "Row 1 must contain \(header).") }
        guard lines.count > 1 else { throw Issue(message: "Add at least one holding below the header.") }
        let valid = Set(directory.map(\.symbol))
        var seen = Set<String>()
        return try lines.dropFirst().enumerated().map { offset, line in
            let row = offset + 2
            let cells = fields(line)
            guard cells.count == 4 else { throw Issue(message: "Row \(row) needs exactly four columns.") }
            let symbol = cells[0]
            guard safeSymbol(symbol), valid.contains(symbol) else { throw Issue(message: "Row \(row) needs an exact ticker from Kea’s company list.") }
            guard seen.insert(symbol).inserted else { throw Issue(message: "Row \(row) repeats \(symbol). Keep one row per ticker.") }
            guard let shares = number(cells[1]), shares > 0, shares <= 1_000_000_000 else {
                throw Issue(message: "Row \(row) needs a positive share count up to one billion. Use a decimal point.")
            }
            let cost = number(cells[2])
            guard cells[2].isEmpty || cost.map({ $0 <= 1_000_000_000 }) == true else {
                throw Issue(message: "Row \(row) needs an average cost from zero to one billion. Use a decimal point.")
            }
            guard PortfolioPosition.currencies.contains(cells[3]) else { throw Issue(message: "Row \(row) needs a supported currency code.") }
            return PortfolioPosition(symbol: symbol, shares: shares, averageCost: cost, currency: cells[3])
        }
    }
}

/// A holdings export in another header layout, mapped to Kea's columns by the reader. Kea's own
/// `symbol,shares,average_cost,currency` files keep the strict `PositionsCSV` path. Everything stays on the
/// device: names, accounts and quantities are only previewed, and nothing is saved until Confirm import.
enum HoldingsCSVMapping {
    typealias Issue = PositionsCSV.Issue

    /// Parsed CSV: the header row and the data rows after it, with their 1-based line numbers.
    struct Table: Equatable {
        let header: [String]
        let rows: [[String]]
        let lines: [Int]
    }

    enum CostMode: String, CaseIterable, Identifiable, Equatable {
        case perShare = "Average cost per share", totalBasis = "Total cost basis"
        var id: Self { self }
    }

    struct Mapping: Equatable {
        var symbol: Int?
        var quantity: Int?
        var cost: Int?
        var costMode: CostMode = .perShare
        var currency: Int?
        /// Required when there's no currency column; applied to every row of this file.
        var defaultCurrency: String?
        var account: Int?
        var exchange: Int?
        var issuer: Int?
        var marketValue: Int?
        var valuationDay: String?
        var valuationFileID: UUID?
        /// The one source account to import when the file has several.
        var accountFilter: String?
    }

    struct ListingCandidate: Equatable, Identifiable {
        let symbol: String
        let exchange: String?
        let cik: String?
        var id: String { symbol }
    }

    struct Result: Equatable {
        let positions: [PortfolioPosition]
        /// Recognized ticker shapes that aren't in Kea's company list (or the portfolio's saved SEC listings).
        let unknown: [String]
        let listingCandidates: [ListingCandidate]
        /// Blank, total, cash and other non-holding rows that were left out.
        let skipped: Int
        /// Rows from other accounts in the file, left out by the account choice.
        let otherAccounts: Int
    }

    // MARK: Parsing

    /// Standard CSV: UTF-8 with an optional BOM, CRLF or LF, quoted fields with commas and doubled quotes.
    /// Statement preamble lines before the header row are skipped.
    static func parse(_ data: Data, limit: Int = PositionsCSV.limit, matchingHeader: (([String]) -> Bool)? = nil) throws -> Table {
        guard data.count <= limit else { throw Issue(message: "Choose a CSV file no larger than \(limit / 1024) KB.") }
        guard var text = String(data: data, encoding: .utf8) else { throw Issue(message: "Save the CSV as UTF-8 text.") }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        var records: [[String]] = [], field = "", record: [String] = [], quoted = false, line = 1, lines: [Int] = [], start = 1
        var closedQuote = false
        var characters = Array(text.unicodeScalars)
        if characters.last != "\n" && characters.last != "\r" { characters.append("\n") }
        var index = 0
        while index < characters.count {
            let c = characters[index]
            if quoted {
                if c == "\"" {
                    if index + 1 < characters.count && characters[index + 1] == "\"" { field.unicodeScalars.append("\""); index += 1 }
                    else { quoted = false; closedQuote = true }
                } else {
                    if c == "\n" { line += 1 }
                    field.unicodeScalars.append(c)
                }
            } else if c == "," {
                record.append(field); field = ""
                closedQuote = false
            } else if c == "\r" || c == "\n" {
                if c == "\r" && index + 1 < characters.count && characters[index + 1] == "\n" { index += 1 }
                record.append(field); field = ""
                records.append(record); lines.append(start)
                record = []; line += 1; start = line
                closedQuote = false
            } else if closedQuote {
                guard c == " " || c == "\t" else { throw Issue(message: "Line \(line) has text outside a quoted value.") }
            } else if c == "\"" {
                guard field.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw Issue(message: "Line \(line) has an unexpected quote in an unquoted value.")
                }
                field = ""
                quoted = true
            } else {
                field.unicodeScalars.append(c)
            }
            index += 1
        }
        guard !quoted else { throw Issue(message: "A quoted field isn’t closed. Export the file again as CSV.") }
        let trimmed = records.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
        // Earlier rows are the broker's preamble.
        let holdingsHeader: ([String]) -> Bool = { row in
            let mapping = suggest(row)
            return mapping.symbol != nil && mapping.quantity != nil
        }
        let detected = trimmed.firstIndex(where: matchingHeader ?? holdingsHeader)
        let headerIndex = detected ?? (matchingHeader == nil ? trimmed.firstIndex { $0.contains { !$0.isEmpty } } : nil)
        guard let headerIndex else {
            if matchingHeader != nil { throw Issue(message: "Choose a brokerage activity report with activity date, transaction type and amount columns.") }
            throw Issue(message: "The file has no rows.")
        }
        let header = trimmed[headerIndex]
        let named = header.filter { !$0.isEmpty }.map { $0.lowercased() }
        guard header.count >= 2, Set(named).count == named.count else {
            throw Issue(message: "The header row repeats a column name.")
        }
        let body = Array(trimmed[(headerIndex + 1)...]), bodyLines = Array(lines[(headerIndex + 1)...])
        guard !body.isEmpty else { throw Issue(message: matchingHeader == nil ? "Add at least one holding below the header." : "The report has no activity rows.") }
        return Table(header: header, rows: body, lines: bodyLines)
    }

    // MARK: Suggested columns

    private static func normalized(_ name: String) -> String {
        name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// Exact recognizable column names only. A price or market value column is never suggested as cost.
    static func suggest(_ header: [String]) -> Mapping {
        func column(_ names: [String]) -> Int? {
            let wanted = Set(names.map(normalized))
            return header.firstIndex { wanted.contains(normalized($0)) }
        }
        var mapping = Mapping()
        mapping.symbol = column(["Symbol", "Ticker", "Ticker Symbol"])
        mapping.quantity = column(["Quantity", "Shares", "Share Quantity", "Qty"])
        if let average = column(["Average Cost", "Average Cost Basis", "Avg Cost", "Cost Basis Per Share", "Average Cost Per Share", "Cost Per Share"]) {
            mapping.cost = average; mapping.costMode = .perShare
        } else if let total = column(["Total Cost Basis", "Cost Basis Total"]) {
            mapping.cost = total; mapping.costMode = .totalBasis
        }
        mapping.currency = column(["Currency", "Currency Code"])
        mapping.account = column(["Account", "Account Name", "Account Number", "Account Name/Number"])
        mapping.exchange = column(["Exchange", "Listing Exchange", "MIC", "Exchange MIC"])
        mapping.issuer = column(["CIK", "SEC CIK"])
        return mapping
    }

    /// Headers that describe a transaction history rather than holdings.
    private static let transactionHeaders: Set<String> = ["action", "transactiontype", "transcode", "activitytype", "activity",
                                                         "transaction", "tradedate", "settledate", "settlementdate"]
    /// Headers that must never be read as a cost basis.
    private static let priceHeaders: Set<String> = ["lastprice", "currentprice", "price", "marketprice", "closingprice", "quote",
                                                     "marketvalue", "currentvalue", "positionvalue", "marketval", "lastpricechange", "todaysgainlossdollar"]
    private static let nonValueHeaders: Set<String> = ["lastprice", "currentprice", "price", "marketprice", "closingprice", "quote",
                                                        "lastpricechange", "todaysgainlossdollar", "averagecost", "costbasis",
                                                        "averagecostbasis", "avgcost", "costbasispershare", "averagecostpershare",
                                                        "costpershare", "totalcostbasis", "costbasistotal", "totalgainlossdollar"]

    /// Distinct source accounts in the mapped account column, in file order.
    static func accounts(_ table: Table, mapping: Mapping) -> [String] {
        guard let column = mapping.account, table.header.indices.contains(column) else { return [] }
        var seen = Set<String>()
        return table.rows.compactMap { row in
            guard column < row.count, !row[column].isEmpty, seen.insert(row[column]).inserted else { return nil }
            return row[column]
        }
    }

    /// Preserve each source row and its original line number while keeping accounts separate.
    static func groupedAccounts(_ table: Table, mapping: Mapping) throws -> (groups: [(String, Table)], unassigned: Int) {
        guard let column = mapping.account, table.header.indices.contains(column) else {
            throw Issue(message: "Choose the account column to import multiple accounts.")
        }
        let suggested = suggest(table.header)
        if let original = suggested.account, original != column, accounts(table, mapping: suggested).count > 1 {
            throw Issue(message: "Use \(table.header[original]) to keep the file’s accounts separate.")
        }
        var ordered: [String] = []
        var byAccount: [String: [Int]] = [:]
        var unassigned = 0
        for (index, row) in table.rows.enumerated() {
            guard row.indices.contains(column), !row[column].isEmpty else {
                if row.contains(where: { !$0.isEmpty }) { unassigned += 1 }
                continue
            }
            let account = row[column]
            if byAccount[account] == nil { ordered.append(account) }
            byAccount[account, default: []].append(index)
        }
        guard ordered.count > 1 else { throw Issue(message: "Choose a file with multiple accounts.") }
        let groups = ordered.compactMap { account -> (String, Table)? in
            guard let indices = byAccount[account] else { return nil }
            return (account, .init(header: table.header, rows: indices.map { table.rows[$0] },
                                   lines: indices.map { table.lines[$0] }))
        }
        return (groups, unassigned)
    }

    // MARK: Values

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// A plain decimal, optionally with a leading "$" and comma thousands groups ("1,234.5"). A decimal comma,
    /// spaces inside digits, a sign or parentheses are ambiguous or impossible here and are refused.
    static func amount(_ raw: String) -> Decimal? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("$") { text.removeFirst() }
        guard text.range(of: #"\A(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,12})?\z"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: text.replacingOccurrences(of: ",", with: ""), locale: posix)
    }

    /// A row that is a subtotal, cash sweep, pending activity or other non-holding line.
    private static func nonHolding(_ symbol: String) -> Bool {
        let value = symbol.lowercased()
        return value.isEmpty || value.contains("total") || value.contains("pending") || value.contains("cash")
            || value.hasSuffix("**") || value.contains(" ")
    }

    // MARK: Decode

    static func decode(_ table: Table, mapping: Mapping, directory: [ResearchCompany],
                       verified: [String: SECListing] = [:], allowEmpty: Bool = false) throws -> Result {
        let names = table.header.map(normalized)
        let listingExport = table.header.joined(separator: ",") == PositionsCSV.listingHeader
        let numericField = listingExport ? PositionsCSV.number : amount
        if names.contains(where: transactionHeaders.contains) {
            throw Issue(message: "This looks like a transaction history, not a holdings list. Export your current positions instead.")
        }
        guard let symbolColumn = mapping.symbol, let quantityColumn = mapping.quantity else {
            throw Issue(message: "Choose the ticker and quantity columns.")
        }
        let used = [symbolColumn, quantityColumn] + [mapping.cost, mapping.currency, mapping.account, mapping.exchange,
                                                     mapping.issuer, mapping.marketValue].compactMap { $0 }
        guard used.allSatisfy({ $0 >= 0 && $0 < table.header.count }), Set(used).count == used.count else {
            throw Issue(message: "Each Kea field needs a different column.")
        }
        if let costColumn = mapping.cost, priceHeaders.contains(names[costColumn]) {
            throw Issue(message: "\(table.header[costColumn]) is a price or value column. Choose a cost basis column or leave Cost unset.")
        }
        if let valueColumn = mapping.marketValue {
            guard !nonValueHeaders.contains(names[valueColumn]) else {
                throw Issue(message: "Choose a column with the total market value of each position, such as Current Value.")
            }
            guard let day = mapping.valuationDay, ImportedPositionValue.validDay(day), day <= ImportedPositionValue.day(for: .now),
                  mapping.valuationFileID != nil else {
                throw Issue(message: "Choose and confirm the date shown on the report for these market values.")
            }
        }
        if mapping.currency == nil {
            guard let fallback = mapping.defaultCurrency, PortfolioPosition.currencies.contains(fallback) else {
                throw Issue(message: "Choose the currency for this file, since it has no currency column.")
            }
        }
        let suggestedMapping = suggest(table.header)
        if let originalAccount = suggestedMapping.account, accounts(table, mapping: suggestedMapping).count > 1,
           mapping.account != originalAccount {
            throw Issue(message: "Keep \(table.header[originalAccount]) as the account column so you can import one account at a time.")
        }
        if let originalExchange = suggestedMapping.exchange, mapping.exchange == nil,
           table.rows.contains(where: { $0.indices.contains(originalExchange) && !$0[originalExchange].isEmpty }) {
            throw Issue(message: "Map \(table.header[originalExchange]) so Kea can check the listings in this file.")
        }
        let accounts = accounts(table, mapping: mapping)
        if accounts.count > 1 && !(mapping.accountFilter.map(accounts.contains) ?? false) {
            throw Issue(message: "This file has \(accounts.count) accounts. Choose one account to import.")
        }
        let valid = Set(directory.map(\.symbol))
        var positions: [PortfolioPosition] = [], unknown: [String] = [], seen = Set<String>(), skipped = 0, otherAccounts = 0
        var candidates: [ListingCandidate] = []
        var conflictingMarkets = Set<String>()
        for (offset, row) in table.rows.enumerated() {
            let line = table.lines[offset]
            if row.allSatisfy(\.isEmpty) { skipped += 1; continue }
            if let column = mapping.account, let filter = mapping.accountFilter, accounts.count > 1 {
                guard column < row.count, row[column] == filter else { otherAccounts += 1; continue }
            }
            let symbol = symbolColumn < row.count ? row[symbolColumn].uppercased() : ""
            let providedExchange = mapping.exchange.flatMap { row.indices.contains($0) ? row[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            let requestedExchange = providedExchange.flatMap(exchange)
            let requiresExchange = providedExchange.map { !$0.isEmpty } ?? false
            let expectedIssuer = mapping.issuer.flatMap { row.indices.contains($0) && !row[$0].isEmpty ? row[$0] : nil }
            let listing = verified[symbol].flatMap { $0.valid && $0.symbol == symbol ? $0 : nil }
            if !PositionsCSV.safeSymbol(symbol) || (!valid.contains(symbol) && listing == nil && !requiresExchange && nonHolding(symbol)) {
                skipped += 1
                continue
            }
            guard row.count == table.header.count else { throw Issue(message: "Line \(line) has \(row.count) columns; the header has \(table.header.count).") }
            if (requiresExchange && requestedExchange == nil)
                || expectedIssuer.map({ $0.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) == nil }) == true {
                unknown.append(symbol)
                conflictingMarkets.insert(symbol)
                continue
            }
            if let listing, requestedExchange.map({ $0 != listing.exchange }) == true || expectedIssuer.map({ $0 != listing.cik }) == true {
                unknown.append(symbol)
                conflictingMarkets.insert(symbol)
                continue
            }
            guard listing != nil || (valid.contains(symbol) && !requiresExchange && expectedIssuer == nil) else {
                unknown.append(symbol)
                candidates.append(.init(symbol: symbol, exchange: requestedExchange, cik: expectedIssuer))
                continue
            }
            guard seen.insert(symbol).inserted else {
                throw Issue(message: "Line \(line) repeats \(symbol). Choose one account, or keep one row per ticker.")
            }
            guard let shares = numericField(row[quantityColumn]), shares > 0, shares <= 1_000_000_000 else {
                throw Issue(message: "Line \(line) needs a positive share count up to one billion, written with a decimal point.")
            }
            let costField = mapping.cost.map { row[$0] } ?? ""
            let rawCost = numericField(costField)
            guard costField.isEmpty || rawCost != nil else {
                throw Issue(message: "Line \(line) needs a cost written with a decimal point, such as 1,234.56.")
            }
            var cost = rawCost
            if mapping.costMode == .totalBasis, let rawCost {
                var quotient = Decimal(), total = rawCost, units = shares
                let division = NSDecimalDivide(&quotient, &total, &units, .bankers)
                guard division == .noError || division == .lossOfPrecision else {
                    throw Issue(message: "Line \(line) has a cost that can’t be divided by its shares.")
                }
                var rounded = Decimal()
                NSDecimalRound(&rounded, &quotient, 8, .bankers)
                cost = rounded
            }
            guard cost.map({ $0 <= 1_000_000_000 }) ?? true else { throw Issue(message: "Line \(line) needs an average cost from zero to one billion.") }
            let currency = mapping.currency.map { row[$0].uppercased() } ?? mapping.defaultCurrency ?? ""
            guard PortfolioPosition.currencies.contains(currency) else { throw Issue(message: "Line \(line) needs a supported currency code.") }
            var position = PortfolioPosition(symbol: symbol, shares: shares, averageCost: cost, currency: currency, listing: listing)
            if let column = mapping.marketValue, let day = mapping.valuationDay, let file = mapping.valuationFileID, !row[column].isEmpty {
                guard let value = numericField(row[column]), value >= 0, value <= ImportedPositionValue.maximumAmount else {
                    throw Issue(message: "Line \(line) needs a nonnegative market value written with a decimal point, or a blank value.")
                }
                position.importedValue = .init(amount: value, day: day, fileID: file)
            }
            positions.append(position)
        }
        guard allowEmpty || !positions.isEmpty || !unknown.isEmpty else {
            throw Issue(message: "No holdings were found in the chosen columns.")
        }
        let unique = Dictionary(grouping: candidates, by: \.symbol).values.compactMap { rows in
            rows.count == 1 && !conflictingMarkets.contains(rows[0].symbol) ? rows[0] : nil
        }
        return Result(positions: positions, unknown: Array(Set(unknown)).sorted(),
                      listingCandidates: unique.sorted { $0.symbol < $1.symbol }, skipped: skipped, otherAccounts: otherAccounts)
    }

    private static func exchange(_ value: String) -> String? {
        switch value.uppercased() {
        case "NASDAQ": return "Nasdaq"
        case "NYSE": return "NYSE"
        case "NYSE AMERICAN": return "NYSE American"
        default: return HeldSECListing.secExchange(mic: value.uppercased())
        }
    }

    /// True when the file uses Kea's own header, which keeps the strict `PositionsCSV` round trip.
    static func isKeaFormat(_ data: Data) -> Bool {
        guard var text = String(data: data.prefix(256), encoding: .utf8) ?? String(data: data, encoding: .utf8) else { return false }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let first = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map(String.init) ?? ""
        return first.replacingOccurrences(of: "\"", with: "") == PositionsCSV.header
    }
}

// MARK: - Statement balances CSV
extension RecordedBrokerageBalances {
    static func decodeStatementCSV(_ data: Data, now: Date) throws -> [Snapshot] {
        let table = try HoldingsCSVMapping.parse(data)
        guard table.header.map({ $0.lowercased() }) == ["date", "currency", "balance"],
              !table.rows.isEmpty, table.rows.count <= 366, table.rows.allSatisfy({ $0.count == 3 }) else {
            throw StatementIssue(message: "Use a CSV with up to 366 rows and the columns date, currency, balance.")
        }
        var seen = Set<String>()
        return try zip(table.rows, table.lines).map { row, line in
            let balance: Snapshot
            do { balance = try statementBalance(day: row[0], currency: row[1], amount: row[2], now: now) }
            catch { throw StatementIssue(message: "Row \(line). \(error.localizedDescription)") }
            guard seen.insert(balance.day).inserted else {
                throw StatementIssue(message: "Row \(line). Include one closing balance per statement date.")
            }
            return balance
        }.sorted { $0.day < $1.day }
    }
}

// MARK: - Named portfolios and the position book

/// One named manual portfolio with its positions and the value snapshots captured at each import.
struct NamedPortfolio: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var positions: [PortfolioPosition]
    var importedSnapshots: [PortfolioImportSnapshot]? = nil

    mutating func captureImportedValues(from holdings: [PortfolioPosition], fileID: UUID?) {
        guard let fileID else { return }
        let newEntries = PortfolioPosition.importedValues(holdings).compactMap { currency, value -> PortfolioImportSnapshot? in
            guard value.fileID == fileID else { return nil }
            let positions = holdings.filter { $0.currency == currency }
            let positionsAtDate = positions.count <= PortfolioImportSnapshot.maximumDetailedHoldings
                ? positions.compactMap { PortfolioImportSnapshot.Holding(position: $0) } : nil
            return .init(day: value.day, currency: currency, amount: value.amount, holdingsCount: positions.count,
                         holdings: positionsAtDate)
        }
        guard !newEntries.isEmpty else { return }
        let revised = Set(newEntries.map(\.id))
        let prior = importedSnapshots ?? []
        let merged = prior.filter { !revised.contains($0.id) } + newEntries
        let retained = Dictionary(grouping: merged, by: \.currency).values.flatMap { series in
            series.sorted { $0.day < $1.day }.suffix(PortfolioImportSnapshot.maximumPerCurrency)
        }.sorted { ($0.day, $0.currency) > ($1.day, $1.currency) }
        var remaining = PortfolioImportSnapshot.maximumStoredHoldings
        importedSnapshots = retained.map { entry in
            var bounded = entry
            if let count = entry.holdings?.count, count <= remaining { remaining -= count }
            else { bounded.holdings = nil }
            return bounded
        }.sorted { $0.id < $1.id }
    }
}

/// What one holdings import reported (value per currency and holdings), kept for the value-history chart.
struct PortfolioImportSnapshot: Codable, Equatable, Identifiable {
    static let maximumPerCurrency = 240
    static let maximumDetailedHoldings = 500
    static let maximumStoredHoldings = 12_000

    struct Holding: Codable, Equatable, Identifiable {
        let symbol: String
        let shares: Decimal
        let amount: Decimal
        let listing: SECListing?
        var id: String { listing?.id ?? symbol }

        var valid: Bool {
            PositionsCSV.safeSymbol(symbol) && shares > 0 && shares <= 1_000_000_000
                && amount >= 0 && amount <= ImportedPositionValue.maximumAmount
                && (listing.map { $0.valid && $0.symbol == symbol } ?? true)
        }

        init?(position: PortfolioPosition) {
            guard let value = position.importedValue else { return nil }
            symbol = position.symbol
            shares = position.shares
            amount = value.amount
            listing = position.listing
        }
    }

    let day: String
    let currency: String
    let amount: Decimal
    let holdingsCount: Int
    var holdings: [Holding]? = nil
    var id: String { "\(currency)|\(day)" }

    var valid: Bool {
        ImportedPositionValue.validDay(day) && PortfolioPosition.currencies.contains(currency)
            && (1...PositionsCSV.limit).contains(holdingsCount)
            && amount >= 0 && amount <= ImportedPositionValue.maximumAmount * Decimal(holdingsCount)
            && (holdings.map { rows in
                rows.count == holdingsCount && rows.count <= Self.maximumDetailedHoldings
                    && rows.allSatisfy(\.valid) && Set(rows.map(\.symbol)).count == rows.count
                    && rows.reduce(Decimal.zero) { $0 + $1.amount } == amount
            } ?? true)
    }

    static func valid(_ entries: [Self]) -> Bool {
        entries.count <= maximumPerCurrency * PortfolioPosition.currencies.count && entries.allSatisfy(\.valid)
            && Set(entries.map(\.id)).count == entries.count
            && Dictionary(grouping: entries, by: \.currency).values.allSatisfy { $0.count <= maximumPerCurrency }
            && entries.reduce(0) { $0 + ($1.holdings?.count ?? 0) } <= maximumStoredHoldings
    }
}

/// Imported totals use dates all applicable portfolios actually reported, in each currency.
struct CombinedImportedHistory {
    struct Contribution: Identifiable {
        let portfolioID: String
        let name: String
        let report: PortfolioImportSnapshot
        var id: String { portfolioID }
    }

    struct Point: Identifiable {
        let day: String
        let contributions: [Contribution]
        var id: String { day }
        var amount: Decimal { contributions.reduce(0) { $0 + $1.report.amount } }
    }

    struct Group: Identifiable {
        let currency: String
        let portfolios: [String]
        let missingReports: [String]
        let points: [Point]
        var id: String { currency }
    }

    static func groups(for portfolios: [NamedPortfolio]) -> [Group] {
        let currencies = Set(portfolios.flatMap { portfolio in
            portfolio.positions.map(\.currency) + (portfolio.importedSnapshots ?? []).map(\.currency)
        })
        return currencies.sorted().map { currency in
            var names: [String] = []
            var missing: [String] = []
            var byDay: [String: [Contribution]] = [:]
            for portfolio in portfolios {
                let reports = (portfolio.importedSnapshots ?? []).filter { $0.currency == currency }
                guard !reports.isEmpty || portfolio.positions.contains(where: { $0.currency == currency }) else { continue }
                names.append(portfolio.name)
                if reports.isEmpty { missing.append(portfolio.name) }
                for report in reports {
                    byDay[report.day, default: []].append(.init(portfolioID: portfolio.id, name: portfolio.name, report: report))
                }
            }
            let points = byDay.keys.sorted().compactMap { day -> Point? in
                guard let contributors = byDay[day], contributors.count == names.count else { return nil }
                return .init(day: day, contributions: contributors)
            }
            return .init(currency: currency, portfolios: names, missingReports: missing, points: points)
        }
    }
}

/// Changes are checked against the exact file revision before an atomic local write.
/// Version one was a bare list. Reading it makes it the first portfolio without modifying disk.
struct PositionBook {
    private struct Contents: Codable {
        let version: Int
        var active: String
        var portfolios: [NamedPortfolio]
        static func initial(_ positions: [PortfolioPosition] = []) -> Self {
            .init(version: 2, active: "primary", portfolios: [.init(id: "primary", name: "My portfolio", positions: positions)])
        }

        var valid: Bool {
            version == 2 && portfolios.contains { $0.id == active }
            && Set(portfolios.map(\.id)).count == portfolios.count
            && Set(portfolios.map { PositionBook.nameKey($0.name) }).count == portfolios.count
            && portfolios.allSatisfy { portfolio in
                !portfolio.id.isEmpty && PositionBook.cleanName(portfolio.name) == portfolio.name
                && portfolio.positions.allSatisfy(\.valid)
                && Set(portfolio.positions.map(\.symbol)).count == portfolio.positions.count
                && PortfolioImportSnapshot.valid(portfolio.importedSnapshots ?? [])
            }
        }
    }
    enum Failure: Error { case invalid, changed }
    private static let filename = "portfolio-positions.json"
    private static let lock = NSLock()
    private let files: ResearchFileStore
    private var data = Contents.initial()
    private var revision: Data?
    private(set) var loadError = false
    var portfolios: [NamedPortfolio] { data.portfolios }
    var activeID: String { data.active }
    var positions: [PortfolioPosition] { data.portfolios.first { $0.id == activeID }?.positions ?? [] }

    init(files: ResearchFileStore = .standard) {
        self.files = files
        do {
            guard let bytes = try Self.read(files) else { return }
            let decoded: Contents
            if let names = try? ResearchFileStore.decoder.decode(Contents.self, from: bytes) {
                decoded = names
            } else {
                decoded = .initial(try ResearchFileStore.decoder.decode([PortfolioPosition].self, from: bytes))
            }
            guard decoded.valid else { throw Failure.invalid }
            revision = bytes
            data = decoded
        } catch { loadError = true }
    }

    private static func read(_ files: ResearchFileStore) throws -> Data? {
        do { return try Data(contentsOf: files.url(filename)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }
    private static func nameKey(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    static func cleanName(_ value: String) -> String? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 60 && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) ? name : nil
    }
    func nameAvailable(_ value: String, excluding id: String? = nil) -> Bool {
        guard let name = Self.cleanName(value) else { return false }
        return !portfolios.contains { $0.id != id && Self.nameKey($0.name) == Self.nameKey(name) }
    }
    private mutating func write(_ next: Contents) throws {
        guard !loadError, next.valid else { throw Failure.invalid }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard try Self.read(files) == revision else { throw Failure.changed }
        let bytes = try ResearchFileStore.encoder.encode(next)
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        #if os(iOS)
        try bytes.write(to: files.url(Self.filename), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: files.url(Self.filename), options: .atomic)
        #endif
        data = next
        revision = bytes
    }
    mutating func replace(with rows: [PortfolioPosition]) throws {
        try replace(with: rows, capturing: nil)
    }

    private mutating func replace(with rows: [PortfolioPosition], capturing fileID: UUID?) throws {
        var next = data
        guard let index = next.portfolios.firstIndex(where: { $0.id == activeID }) else { throw Failure.invalid }
        next.portfolios[index].positions = rows.sorted { $0.symbol < $1.symbol }
        next.portfolios[index].captureImportedValues(from: rows, fileID: fileID)
        try write(next)
    }
    struct ImportReview: Identifiable {
        let id = UUID()
        let portfolioID: String
        let portfolioName: String
        fileprivate let revision: Data?
        let rows: [PortfolioPosition]
        let previous: [String: PortfolioPosition]
        /// Mapped files only: unsupported tickers, left-out non-holding rows, other accounts, the chosen account.
        var unknown: [String] = []
        var listingCandidates: [HoldingsCSVMapping.ListingCandidate] = []
        var skipped = 0
        var otherAccounts = 0
        var account: String? = nil
        var adds: Int { rows.filter { previous[$0.symbol] == nil }.count }
        var absentSymbols: [String] {
            Set(previous.keys).subtracting(rows.map(\.symbol)).sorted()
        }
        var canReplacePortfolio: Bool { !rows.isEmpty && unknown.isEmpty && !absentSymbols.isEmpty }
        fileprivate var valuationFileID: UUID? { unknown.isEmpty ? rows.compactMap(\.importedValue).first?.fileID : nil }
        var canSaveHistory: Bool { valuationFileID != nil && !PortfolioPosition.importedValues(rows).isEmpty }
    }

    struct AccountsImportReview: Identifiable {
        struct Account: Identifiable {
            /// The original CSV label stays in the preview. Only the chosen name is saved.
            let id: String
            let suggestedName: String
            let result: HoldingsCSVMapping.Result
        }

        let id = UUID()
        fileprivate let revision: Data?
        let allAccounts: [Account]
        let unassigned: Int
        var importable: [Account] { allAccounts.filter { !$0.result.positions.isEmpty } }
    }
    func review(_ bytes: Data, directory: [ResearchCompany]) throws -> ImportReview {
        guard !loadError, let portfolio = portfolios.first(where: { $0.id == activeID }) else { throw Failure.invalid }
        let retained = Dictionary(uniqueKeysWithValues: portfolio.positions.compactMap { row in row.listing.map { (row.symbol, $0) } })
        let known = directory + retained.values.map { ResearchCompany(symbol: $0.symbol, name: $0.name, cik: $0.cik) }
        let rows = try PositionsCSV.decode(bytes, directory: known).map { row in
            var value = row
            value.listing = retained[row.symbol]
            return value
        }
        return ImportReview(portfolioID: activeID, portfolioName: portfolio.name, revision: revision, rows: rows,
                            previous: Dictionary(uniqueKeysWithValues: portfolio.positions.map { ($0.symbol, $0) }))
    }
    /// Opening or rejecting a file changes nothing. A newly verified listing cannot replace a different saved security.
    func review(mapped table: HoldingsCSVMapping.Table, mapping: HoldingsCSVMapping.Mapping, directory: [ResearchCompany],
                verified: [String: SECListing] = [:]) throws -> ImportReview {
        guard !loadError, let portfolio = portfolios.first(where: { $0.id == activeID }) else { throw Failure.invalid }
        var exact = Dictionary(uniqueKeysWithValues: portfolio.positions.compactMap { row in row.listing.map { (row.symbol, $0) } })
        for (ticker, listing) in verified where exact[ticker] == nil && listing.valid && ticker == listing.symbol {
            if let company = directory.first(where: { $0.symbol == ticker }), company.cik != listing.cik { continue }
            exact[ticker] = listing
        }
        let result = try HoldingsCSVMapping.decode(table, mapping: mapping, directory: directory, verified: exact)
        return ImportReview(portfolioID: activeID, portfolioName: portfolio.name, revision: revision, rows: result.positions,
                            previous: Dictionary(uniqueKeysWithValues: portfolio.positions.map { ($0.symbol, $0) }),
                            unknown: result.unknown, listingCandidates: result.listingCandidates,
                            skipped: result.skipped, otherAccounts: result.otherAccounts,
                            account: HoldingsCSVMapping.accounts(table, mapping: mapping).count > 1 ? mapping.accountFilter : nil)
    }

    func reviewAccounts(mapped table: HoldingsCSVMapping.Table, mapping: HoldingsCSVMapping.Mapping,
                        directory: [ResearchCompany], verified: [String: [String: SECListing]]) throws -> AccountsImportReview {
        guard !loadError else { throw Failure.invalid }
        let divided = try HoldingsCSVMapping.groupedAccounts(table, mapping: mapping)
        var groupMapping = mapping
        groupMapping.accountFilter = nil
        var usedNames = Set(portfolios.map { Self.nameKey($0.name) })
        var number = 1
        let reviews = try divided.groups.map { account, rows in
            let confirmed = (verified[account] ?? [:]).filter { ticker, listing in
                listing.valid && ticker == listing.symbol
                    && (directory.first(where: { $0.symbol == ticker }).map { $0.cik == listing.cik } ?? true)
            }
            let positions = try HoldingsCSVMapping.decode(rows, mapping: groupMapping, directory: directory,
                                                          verified: confirmed, allowEmpty: true)
            var name = "Imported portfolio \(number)"
            while !usedNames.insert(Self.nameKey(name)).inserted {
                number += 1
                name = "Imported portfolio \(number)"
            }
            number += 1
            return AccountsImportReview.Account(id: account, suggestedName: name, result: positions)
        }
        return .init(revision: revision, allAccounts: reviews, unassigned: divided.unassigned)
    }

    mutating func confirmAccounts(_ review: AccountsImportReview, names: [String: String]) throws {
        guard revision == review.revision else { throw Failure.changed }
        let accounts = review.importable
        guard !accounts.isEmpty, Set(names.keys) == Set(accounts.map(\.id)) else { throw Failure.invalid }
        var usedNames = Set(portfolios.map { Self.nameKey($0.name) })
        let imported = try accounts.map { account -> NamedPortfolio in
            guard let value = names[account.id], let name = Self.cleanName(value),
                  usedNames.insert(Self.nameKey(name)).inserted else { throw Failure.invalid }
            let sorted = account.result.positions.sorted { $0.symbol < $1.symbol }
            var portfolio = NamedPortfolio(id: UUID().uuidString, name: name, positions: sorted)
            // Unverified stocks may be missing from the selected account's report coverage.
            if account.result.unknown.isEmpty {
                portfolio.captureImportedValues(from: sorted, fileID: sorted.compactMap(\.importedValue).first?.fileID)
            }
            return portfolio
        }
        guard let first = imported.first else { throw Failure.invalid }
        var next = data
        next.portfolios += imported
        next.active = first.id
        try write(next)
    }

    mutating func confirm(_ review: ImportReview, replacingAbsent: Bool = false) throws {
        guard activeID == review.portfolioID, revision == review.revision else { throw Failure.changed }
        let fileID = review.valuationFileID
        if replacingAbsent {
            guard review.canReplacePortfolio else { throw Failure.invalid }
            try replace(with: review.rows, capturing: fileID)
        } else {
            let incoming = Set(review.rows.map(\.symbol))
            try replace(with: positions.filter { !incoming.contains($0.symbol) } + review.rows, capturing: fileID)
        }
    }

    mutating func confirmHistory(_ review: ImportReview) throws {
        guard activeID == review.portfolioID, revision == review.revision else { throw Failure.changed }
        var next = data
        guard review.canSaveHistory, let index = next.portfolios.firstIndex(where: { $0.id == activeID }) else { throw Failure.invalid }
        next.portfolios[index].captureImportedValues(from: review.rows, fileID: review.valuationFileID)
        try write(next)
    }
    mutating func select(_ id: String) throws {
        var next = data
        next.active = id
        try write(next)
    }
    mutating func create(_ value: String) throws {
        guard let name = Self.cleanName(value), nameAvailable(name) else { throw Failure.invalid }
        var next = data
        next.active = UUID().uuidString
        next.portfolios.append(.init(id: next.active, name: name, positions: []))
        try write(next)
    }
    mutating func rename(_ value: String) throws {
        guard let name = Self.cleanName(value), nameAvailable(name, excluding: activeID),
              let index = data.portfolios.firstIndex(where: { $0.id == activeID }) else { throw Failure.invalid }
        var next = data
        next.portfolios[index].name = name
        try write(next)
    }

    /// The saved position for this ticker in one portfolio, if any. Reading never writes.
    func position(_ symbol: String, in portfolioID: String) -> PortfolioPosition? {
        portfolios.first { $0.id == portfolioID }?.positions.first { $0.symbol == symbol }
    }

    /// Records one position in a chosen portfolio and makes that portfolio active, in a single write.
    /// `replacing` is the position the reader saw and chose to edit (nil for a new holding). If the saved
    /// portfolio no longer holds exactly that, nothing is written. Other positions and portfolios are kept.
    mutating func record(_ position: PortfolioPosition, in portfolioID: String, replacing: PortfolioPosition?) throws {
        guard !loadError, position.valid, let index = data.portfolios.firstIndex(where: { $0.id == portfolioID }),
              replacing.map({ $0.symbol == position.symbol }) ?? true else { throw Failure.invalid }
        guard self.position(position.symbol, in: portfolioID) == replacing else { throw Failure.changed }
        if let existing = replacing?.listing, existing.id != position.listing?.id { throw Failure.invalid }
        var next = data
        next.active = portfolioID
        next.portfolios[index].positions = (next.portfolios[index].positions.filter { $0.symbol != position.symbol } + [position])
            .sorted { $0.symbol < $1.symbol }
        try write(next)
    }
}

/// A company page's request to record a position. The ticker and SEC issuer must both match the
/// authorized company directory exactly, when the entry opens and again at save.
struct PositionQuickAdd: Equatable {
    enum Problem: Error, Equatable {
        case unknownCompany, issuerMismatch, connectionChanged
        var message: String {
            switch self {
            case .unknownCompany: "This ticker isn’t in Kea’s current company list, so nothing was opened or saved."
            case .issuerMismatch: "This ticker’s SEC issuer doesn’t match Kea’s current company list, so nothing was saved."
            case .connectionChanged: "The research connection changed while this was open. Nothing was saved. Reopen Add to portfolio from the company page."
            }
        }
    }

    let company: ResearchCompany
    /// Identifies the directory source (mode and server) that authorized the company.
    let connection: String
    var listing: SECListing? = nil

    static func connection(mode: FeedMode?, server: String) -> String { "\(mode?.rawValue ?? "none")|\(server)" }

    static func check(_ company: ResearchCompany, in directory: [ResearchCompany]) -> Problem? {
        guard PositionsCSV.safeSymbol(company.symbol), let listed = directory.first(where: { $0.symbol == company.symbol }) else {
            return .unknownCompany
        }
        guard company.cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil, company.cik != "0000000000",
              listed.cik == company.cik else { return .issuerMismatch }
        return nil
    }

    static func open(_ company: ResearchCompany, directory: [ResearchCompany], connection: String) -> Result<Self, Problem> {
        if let problem = check(company, in: directory) { return .failure(problem) }
        return .success(.init(company: company, connection: connection))
    }

    static func open(_ listing: SECListing, connection: String) -> Result<Self, Problem> {
        guard listing.valid else { return .failure(.issuerMismatch) }
        return .success(.init(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik),
                              connection: connection, listing: listing))
    }

    /// Re-checked at save: a different connection or directory never retargets the selected issuer.
    func problem(directory: [ResearchCompany], connection current: String) -> Problem? {
        guard current == connection else { return .connectionChanged }
        if let listing {
            guard listing.valid, listing.symbol == company.symbol, listing.cik == company.cik else { return .issuerMismatch }
            return nil
        }
        return Self.check(company, in: directory)
    }
}

// MARK: - Linked brokerage estimates, exposure and allocation
/// A fixed, fictional two-account brokerage for exploring Linked accounts without a provider. Every value is
/// invented and dated; nothing is fetched, cached, saved or mixed with real brokerage, quotes, filings or
/// manual positions. It runs through the real receipt, history and pricing validation.
struct BrokerageSample {
    static let asOf = "2026-11-20T21:00:00Z"
    static let feed = "Kea fictional sample"
    static let individual = String(repeating: "a", count: 64)
    static let retirement = String(repeating: "b", count: 64)

    let portfolio: BrokeragePortfolioReceipt
    let quotes: [String: MarketSnapshot]
    let histories: [String: BrokerageValueHistory]

    static var now: Date { OwnerFilingCheckValidator.timestamp(asOf)!.addingTimeInterval(60) }

    func history(_ account: String) -> BrokerageValueHistory? { histories[account] }

    /// Fixed fictional position IDs in the receipt's lowercase UUID form, distinct per account.
    private static func position(_ number: Int, _ ticker: String, _ name: String, _ shares: String, _ cost: String) -> [String: Any] {
        ["id": String(format: "00000000-0000-4000-8000-%012d", number), "kind": "stock", "ticker": ticker, "name": name, "exchange": "XNAS",
         "quantity": shares, "average_cost": cost, "currency": "USD"]
    }

    private static func account(_ id: String, _ name: String, _ positions: [[String: Any]], cash: String) -> [String: Any] {
        ["id": id, "name": name, "positions_as_of": asOf, "cash_as_of": asOf, "positions": positions,
         "cash": [["currency": "USD", "amount": cash]], "unsupported_positions": 0]
    }

    private static func history(_ id: String, _ values: [String]) -> [String: Any] {
        let days = ["2026-11-13", "2026-11-14", "2026-11-17", "2026-11-18", "2026-11-19", "2026-11-20"]
        return ["schema_version": "brokerage-value-history-v1", "account_id": id, "status": "available", "source": "SnapTrade",
                "retrieved_at": asOf, "currency": "USD", "points": zip(days, values).map { ["date": $0, "value": $1] }]
    }

    /// Both accounts hold AAPL; NVDA is only in the first and MSFT only in the second.
    static func make(accounts: [[String: Any]]? = nil, histories rawHistories: [[String: Any]]? = nil) throws -> Self {
        let decoder = ResearchJSON.decoder
        let rows = accounts ?? [
            account(individual, "Sample Individual (fictional)", [position(1, "AAPL", "Apple Inc.", "12", "150"),
                                                                  position(2, "NVDA", "NVIDIA Corporation", "20", "90")], cash: "1250.00"),
            account(retirement, "Sample Retirement (fictional)", [position(3, "AAPL", "Apple Inc.", "5", "170"),
                                                                  position(4, "MSFT", "Microsoft Corporation", "8", "310")], cash: "400.00"),
        ]
        let portfolio = try decoder.decode(BrokeragePortfolioReceipt.self, from: JSONSerialization.data(withJSONObject: [
            "schema_version": "brokerage-portfolio-v1", "status": "available", "source": "SnapTrade", "retrieved_at": asOf, "accounts": rows,
        ]))
        try portfolio.validate(now: now)
        guard portfolio.status == .available, portfolio.accounts.count >= 2 else { throw OwnerResearchError.invalidResponse }
        var quotes: [String: MarketSnapshot] = [:]
        for (ticker, price, change, percent) in [("AAPL", "190.00", "1.25", "0.66"), ("NVDA", "140.00", "-2.10", "-1.48"), ("MSFT", "420.00", "3.40", "0.82")] {
            let wire = try decoder.decode(MarketWire.self, from: JSONSerialization.data(withJSONObject: [
                "ticker": ticker, "currency": "USD", "range": "1D", "status": "available", "feed": feed, "as_of": asOf,
                "session": NSNull(), "price": price, "change": change, "change_percent": percent, "points": [],
            ]))
            quotes[ticker] = try MarketSnapshotValidator.validate(wire, symbol: ticker, range: .day)
        }
        let historyRows = rawHistories ?? [
            history(individual, ["5960.00", "6015.50", "5988.25", "6080.00", "6102.75", "6110.00"]),
            history(retirement, ["4610.00", "4598.40", "4655.10", "4672.00", "4701.30", "4710.00"]),
        ]
        var histories: [String: BrokerageValueHistory] = [:]
        for row in historyRows {
            let value = try decoder.decode(BrokerageValueHistory.self, from: JSONSerialization.data(withJSONObject: row))
            guard portfolio.accounts.contains(where: { $0.id == value.accountId }), histories[value.accountId] == nil else {
                throw OwnerResearchError.invalidResponse
            }
            try value.validate(account: value.accountId, now: now)
            histories[value.accountId] = value
        }
        guard portfolio.accounts.allSatisfy({ histories[$0.id] != nil }) else { throw OwnerResearchError.invalidResponse }
        return Self(portfolio: portfolio, quotes: quotes, histories: histories)
    }

    /// The built-in sample; nil only if its own fixed values ever stop validating.
    static let demo: Self? = try? make()
}

/// A holding value derived from a dated brokerage positions snapshot.
struct BrokerageHoldingEstimate {
    let amount: Decimal
    let synced: Date
    var day: String { synced.formatted(.iso8601.year().month().day().dateSeparator(.dash)) }

    static func syncDate(_ account: BrokeragePortfolioReceipt.Account, now: Date = .now,
                         includeDisconnected: Bool = false) -> Date? {
        guard includeDisconnected || !needsReconnect(account),
              let synced = account.positionsAsOf.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
              synced <= now else { return nil }
        return synced
    }

    static func needsReconnect(_ account: BrokeragePortfolioReceipt.Account) -> Bool {
        account.connectionStatus == .needsReconnect || account.connectionStatus == .disconnected
    }

    /// A disconnected account can still display its dated provider value as last reported.
    static func dated(_ position: BrokeragePortfolioReceipt.Position, account: BrokeragePortfolioReceipt.Account,
                      now: Date = .now) -> Self? {
        dated(position, synced: syncDate(account, now: now, includeDisconnected: true))
    }

    static func dated(_ position: BrokeragePortfolioReceipt.Position, synced: Date?) -> Self? {
        guard let synced, position.currency != nil, let amount = position.brokerageValue, !amount.isNaN else { return nil }
        return .init(amount: amount, synced: synced)
    }

    static func sum(_ estimates: [Self]) -> Self? {
        guard let first = estimates.min(by: { $0.synced < $1.synced }) else { return nil }
        let day = first.day
        guard estimates.allSatisfy({ $0.day == day }) else { return nil }
        let amount = estimates.map(\.amount).reduce(0, +)
        return amount.isNaN ? nil : .init(amount: amount, synced: first.synced)
    }
}

/// Per-currency estimates of linked holdings, with how many holdings were included and unrealized gain
/// where cost basis allows.
struct LinkedBrokerageEstimates {
    struct Group: Identifiable {
        let currency: String
        let estimate: BrokerageHoldingEstimate
        let included: Int
        let unrealized: Decimal?
        let unrealizedCostBasis: Decimal?
        var id: String { currency }
    }

    let groups: [Group]
    let reported: Int
    let unreadableAccounts: Int

    static func make(_ accounts: [BrokeragePortfolioReceipt.Account], now: Date = .now) -> Self? {
        let positions = accounts.flatMap { account in
            let date = BrokerageHoldingEstimate.syncDate(account, now: now)
            return (account.positions ?? []).map { (position: $0, synced: date) }
        }
        let unsupported = accounts.map(\.unsupportedPositions).reduce(0, +)
        let unreadable = accounts.filter { $0.positions == nil }.count
        let byCurrency = Dictionary(grouping: positions) { $0.position.currency }
        let groups = byCurrency.keys.compactMap { $0 }.sorted().compactMap { currency -> Group? in
            let positionsForCurrency = byCurrency[currency] ?? []
            let valued = positionsForCurrency.compactMap { position, synced -> (estimate: BrokerageHoldingEstimate, change: Decimal?, cost: Decimal?)? in
                guard let estimate = BrokerageHoldingEstimate.dated(position, synced: synced) else { return nil }
                return (estimate, position.brokerageCostChange?.amount, position.signedCostBasis.map { abs($0) })
            }
            guard let latest = valued.max(by: { $0.estimate.synced < $1.estimate.synced })?.estimate else { return nil }
            let day = latest.day
            let dated = valued.filter { $0.estimate.day == day }
            guard let estimate = BrokerageHoldingEstimate.sum(dated.map(\.estimate)) else { return nil }
            let changes = dated.compactMap(\.change)
            let complete = unreadable == 0 && unsupported == 0 && byCurrency[nil] == nil && changes.count == positionsForCurrency.count
            let unrealized = complete ? changes.reduce(0, +) : nil
            let cost = dated.compactMap(\.cost).reduce(0, +)
            return .init(currency: currency, estimate: estimate, included: dated.count,
                         unrealized: unrealized.flatMap { $0.isNaN ? nil : $0 },
                         unrealizedCostBasis: complete && !cost.isNaN && cost > 0 ? cost : nil)
        }
        return groups.isEmpty ? nil : .init(groups: groups, reported: positions.count + unsupported, unreadableAccounts: unreadable)
    }
}

/// All accounts → Positions by stock: one row per exact security across the selected accounts. Directory
/// companies keep their ticker and issuer, wider listings their verified held ticker and venue, so share
/// classes and instruments stay distinct. Lots in another currency, funds, unparseable quantities or a
/// security reported with conflicting instrument types stay only in their own accounts.
struct PositionsByStock {
    struct Lot: Identifiable {
        let accountID: String
        let accountName: String
        let position: BrokeragePortfolioReceipt.Position
        let shares: Decimal
        let mark: LinkedPositionMark?
        let brokerage: BrokerageHoldingEstimate?
        var id: String { accountID + "|" + position.id }
    }

    struct Row: Identifiable {
        enum Instrument: Equatable {
            case company(ResearchCompany)
            case listing(HeldSECListing)
        }
        let id: String
        let instrument: Instrument
        let ticker: String
        let name: String
        let lots: [Lot]
        let pricedLots: Int

        /// Signed: long and short lots in the same security net out.
        var netShares: Decimal { lots.map(\.shares).reduce(0, +) }
        var accountCount: Int { Set(lots.map(\.accountID)).count }
        /// USD market value only when every lot in the row has a valid price; never a partial guess.
        let marketValue: Decimal?
        let brokerageValue: BrokerageHoldingEstimate?

        init(id: String, instrument: Instrument, ticker: String, name: String, lots: [Lot]) {
            self.id = id
            self.instrument = instrument
            self.ticker = ticker
            self.name = name
            self.lots = lots
            // Reuse these aggregates in sorting, rows and exposure rather than reducing the same lots again.
            let marks = lots.compactMap(\.mark?.value)
            pricedLots = marks.count
            marketValue = marks.count == lots.count ? marks.reduce(0, +) : nil
            let estimates = lots.compactMap(\.brokerage)
            brokerageValue = estimates.count == lots.count ? BrokerageHoldingEstimate.sum(estimates) : nil
        }
    }

    let rows: [Row]
    /// Positions shown only in their own accounts.
    let separate: Int
    let reportedAccounts: Int
    let totalAccounts: Int

    var hasCompleteHoldings: Bool { reportedAccounts == totalAccounts }

    static func make(accounts: [BrokeragePortfolioReceipt.Account], directory: [ResearchCompany], now: Date = .now,
                     mark: (BrokeragePortfolioReceipt.Position) -> LinkedPositionMark?) -> Self {
        var groups: [String: (instrument: Row.Instrument, ticker: String, name: String, lots: [Lot])] = [:]
        var kinds: [String: Set<String>] = [:]
        var order: [String] = []
        var separate = 0
        for account in accounts {
            let synced = BrokerageHoldingEstimate.syncDate(account, now: now)
            let connected = !BrokerageHoldingEstimate.needsReconnect(account)
            for position in account.positions ?? [] {
                guard let shares = Decimal(string: position.quantity, locale: Locale(identifier: "en_US_POSIX")), !shares.isNaN else {
                    separate += 1; continue
                }
                let key: String, instrument: Row.Instrument
                if let company = position.researchCompany(in: directory) {
                    key = "company:\(company.symbol)|\(company.cik)"; instrument = .company(company)
                } else if let held = position.heldSECListing(outside: directory) {
                    key = "listing:\(held.id)"; instrument = .listing(held)
                } else {
                    separate += 1; continue
                }
                if groups[key] == nil {
                    order.append(key)
                    groups[key] = (instrument, position.ticker, position.name, [])
                }
                kinds[key, default: []].insert("\(position.kind.rawValue)|\(position.currency ?? "")")
                groups[key]?.lots.append(Lot(accountID: account.id, accountName: account.name, position: position,
                                             shares: shares, mark: connected ? mark(position) : nil,
                                             brokerage: BrokerageHoldingEstimate.dated(position, synced: synced)))
            }
        }
        // A ticker that lands under two identities (for example a directory stock and an ADR of the same
        // ticker) is ambiguous, like one ticker reported with two instrument types.
        let tickerKeys = Dictionary(grouping: order) { key in groups[key]?.ticker.replacingOccurrences(of: ".", with: "-") ?? key }
        var rows: [Row] = []
        for key in order {
            guard let group = groups[key] else { continue }
            let ticker = group.ticker.replacingOccurrences(of: ".", with: "-")
            // One ticker reported as different instrument types is ambiguous: keep those lots in their accounts.
            guard kinds[key]?.count == 1, tickerKeys[ticker]?.count == 1 else { separate += group.lots.count; continue }
            rows.append(Row(id: key, instrument: group.instrument, ticker: group.ticker, name: group.name, lots: group.lots))
        }
        rows.sort { left, right in
            switch (left.marketValue, right.marketValue) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                switch (left.brokerageValue, right.brokerageValue) {
                case let (a?, b?) where a.day != b.day: return a.day > b.day
                case let (a?, b?) where a.amount != b.amount: return a.amount > b.amount
                case (_?, nil): return true
                case (nil, _?): return false
                default: return left.ticker < right.ticker
                }
            default: return left.ticker < right.ticker
            }
        }
        return Self(rows: rows, separate: separate, reportedAccounts: accounts.filter { $0.positions != nil }.count,
                    totalAccounts: accounts.count)
    }
}

/// Everything a company page needs to show the reader's positions in that company: manual positions
/// and linked brokerage holdings matched by symbol or exact listing.
struct CompanyPositionContext {
    let company: ResearchCompany
    var listing: SECListing? = nil

    struct Manual: Identifiable {
        struct Value {
            let amount: Decimal
            let imported: ImportedPositionValue?
            let weight: Decimal?
        }

        let portfolioID: String
        let name: String
        let position: PortfolioPosition
        var id: String { portfolioID }

        func value(in portfolios: [NamedPortfolio]) -> Value? {
            guard let holdings = portfolios.first(where: { $0.id == portfolioID })?.positions,
                  holdings.contains(position), let amount = position.importedValue?.amount ?? position.cost else { return nil }
            let imported = position.importedValue
            let options = PortfolioPosition.allocationBases(holdings, quotes: [:])[position.currency] ?? []
            let group = options.first { $0.basis == (imported == nil ? .cost : .imported) }
            let weight = group.flatMap { allocation in
                allocation.holdings.first(where: { $0.id == position.quoteID }).flatMap(allocation.weight(of:))
            }
            return .init(amount: amount, imported: imported, weight: weight)
        }
    }

    func manual(_ portfolios: [NamedPortfolio], directory: [ResearchCompany]) -> [Manual] {
        let confirmed = directory.contains { $0.symbol == company.symbol && $0.cik == company.cik }
        let included = IncludedReportedScreens.exactListings(symbol: company.symbol).filter { $0.cik == company.cik }
        let venueIsKnown = listing.map { exact in included.count == 1 && included.first?.id == exact.id } ?? true
        return portfolios.compactMap { portfolio in
            let position = portfolio.positions.first { row in
                guard row.valid, row.symbol == company.symbol else { return false }
                if let recorded = row.listing {
                    guard recorded.cik == company.cik else { return false }
                    if let listing { return listing.id == recorded.id }
                    return included.isEmpty || included.contains { $0.id == recorded.id }
                }
                return confirmed && venueIsKnown
            }
            return position.map { .init(portfolioID: portfolio.id, name: portfolio.name, position: $0) }
        }
    }

    func linked(_ accounts: [BrokeragePortfolioReceipt.Account], directory: [ResearchCompany]) -> [PositionsByStock.Lot] {
        accounts.flatMap { account in
            (account.positions ?? []).compactMap { position in
                guard matches(position, directory: directory),
                      let shares = Decimal(string: position.quantity, locale: Locale(identifier: "en_US_POSIX")),
                      !shares.isNaN else { return nil }
                return .init(accountID: account.id, accountName: account.name, position: position,
                             shares: shares, mark: nil, brokerage: nil)
            }
        }
    }

    struct BrokerageRead {
        let accounts: [BrokeragePortfolioReceipt.Account]
        let retainedIDs: Set<String>
        let unreadableCount: Int
    }

    /// Use dated holdings only for a still-linked account whose current read lacks positions.
    /// The original accounts still supply connection status and coverage.
    static func brokerageRead(_ accounts: [BrokeragePortfolioReceipt.Account], previous: LinkedPortfolioLastReported) -> BrokerageRead {
        var retained: Set<String> = []
        let display = accounts.map { account -> BrokeragePortfolioReceipt.Account in
            guard let dated = previous.accountWithRetainedHoldings(account) else { return account }
            retained.insert(account.id)
            return dated
        }
        return .init(accounts: display, retainedIDs: retained, unreadableCount: accounts.filter { $0.positions == nil }.count)
    }

    /// What the company's Your positions entry can say about linked holdings before the detail opens.
    /// Built only from the current session's last verified brokerage read; nil when there is none to describe.
    struct LinkedGlance: Equatable {
        struct Account: Equatable {
            let name: String
            /// Signed: a short position is negative.
            let shares: Decimal
            /// From a retained snapshot or an account that needs reconnecting, so not current.
            let lastReported: Bool
        }

        /// One entry per brokerage account holding this exact security, in receipt order.
        let holdings: [Account]
        /// Linked accounts in the read.
        let accounts: Int
        /// Accounts whose holdings weren't read, or that report positions Kea can't identify.
        let incomplete: Int
        /// Accounts shown from a retained earlier holdings snapshot.
        let retained: Int

        var shares: Decimal { holdings.reduce(0) { $0 + $1.shares } }

        /// Up to three short lines for the entry: holdings, then coverage and dating.
        func lines(locale: Locale) -> [String] {
            let digits = Decimal.FormatStyle.number.precision(.fractionLength(0...12)).locale(locale)
            func quantity(_ value: Decimal, net: Bool = false) -> String {
                "\(value.formatted(digits)) \(abs(value) == 1 ? "share" : "shares")\(net ? " net" : "")"
            }
            func accountsText(_ count: Int) -> String { count == 1 ? "1 brokerage account" : "\(count) brokerage accounts" }
            var lines: [String] = []
            if holdings.count == 1, let only = holdings.first {
                lines.append("\(quantity(only.shares)) · \(only.name)")
            } else if holdings.count > 1 {
                let mixed = holdings.contains { $0.shares > 0 } && holdings.contains { $0.shares < 0 }
                lines.append("\(quantity(shares, net: mixed)) across \(accountsText(holdings.count))")
            } else if incomplete == 0 {
                lines.append("No linked position in \(accountsText(accounts))")
            } else {
                lines.append("Not found in the brokerage accounts Kea could read")
            }
            if incomplete > 0 {
                lines.append(incomplete == accounts ? "Holdings check incomplete for every linked account"
                             : "Holdings check incomplete for \(incomplete) of \(accountsText(accounts))")
            }
            if retained > 0 || holdings.contains(where: \.lastReported) {
                lines.append(holdings.allSatisfy(\.lastReported) && !holdings.isEmpty ? "Last reported holdings"
                             : "Includes last reported holdings")
            }
            return lines
        }
    }

    /// `receipt` must be the connected session's current verified read; pass nil in sample mode, after the
    /// session's brokerage access is rejected, or before any read, so no earlier quantity carries forward.
    func linkedGlance(_ receipt: BrokeragePortfolioReceipt?, previous: LinkedPortfolioLastReported,
                      directory: [ResearchCompany]) -> LinkedGlance? {
        guard let receipt, receipt.status == .available, !receipt.accounts.isEmpty else { return nil }
        let read = Self.brokerageRead(receipt.accounts, previous: previous)
        let lots = linked(read.accounts, directory: directory)
        let byAccount = Dictionary(grouping: lots, by: \.accountID)
        let holdings = read.accounts.compactMap { account -> LinkedGlance.Account? in
            guard let held = byAccount[account.id], !held.isEmpty else { return nil }
            let dated = read.retainedIDs.contains(account.id) || BrokerageHoldingEstimate.needsReconnect(account)
            return .init(name: account.name, shares: held.reduce(0) { $0 + $1.shares }, lastReported: dated)
        }
        let incomplete = receipt.accounts.filter {
            $0.positions == nil || $0.unsupportedPositions > 0 || BrokerageHoldingEstimate.needsReconnect($0)
        }.count
        return .init(holdings: holdings, accounts: read.accounts.count, incomplete: incomplete, retained: read.retainedIDs.count)
    }

    private func matches(_ position: BrokeragePortfolioReceipt.Position, directory: [ResearchCompany]) -> Bool {
        if let fund = FundResearch.heldListing(for: position) {
            return listing?.id == fund.id && company.cik == fund.cik
        }
        if let known = position.researchCompany(in: directory) {
            return known.symbol == company.symbol && known.cik == company.cik
                && (listing.map { $0.exchange == position.secExchange } ?? true)
        }
        guard let listing, listing.cik == company.cik,
              let held = position.heldSECListing(outside: directory) else { return false }
        return HeldSECListing(symbol: listing.symbol, exchange: listing.exchange).id == held.id
    }
}

/// Manual positions grouped by stock and currency across portfolios.
struct ManualPositionsByStock {
    struct Row: Identifiable {
        let id: String
        let symbol: String
        let currency: String
        let company: ResearchCompany?
        let listing: SECListing?
        let positions: [CompanyPositionContext.Manual]

        var shares: Decimal { positions.reduce(0) { $0 + $1.position.shares } }
        var cost: Decimal? { PortfolioPosition.costs(positions.map(\.position))[currency] }
        var averageCost: Decimal? { cost.map { $0 / shares } }

        var importedValue: (amount: Decimal, day: String)? {
            let values = positions.compactMap(\.position.importedValue)
            guard values.count == positions.count, let day = values.first?.day,
                  values.allSatisfy({ $0.day == day }) else { return nil }
            return (values.reduce(0) { $0 + $1.amount }, day)
        }
    }

    static func rows(in portfolios: [NamedPortfolio], directory: [ResearchCompany]) -> [Row] {
        struct Security: Hashable {
            let id: String
            let currency: String
        }
        struct Holding {
            let security: Security
            let company: ResearchCompany?
            let listing: SECListing?
            let account: CompanyPositionContext.Manual
        }

        let companies = Dictionary(grouping: directory, by: \.symbol)
        let canonicalListings = companies.compactMapValues { candidates -> SECListing? in
            guard candidates.count == 1, let company = candidates.first else { return nil }
            return IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik)
        }
        let holdings = portfolios.flatMap { portfolio in
            portfolio.positions.filter(\.valid).map { position -> Holding in
                let candidates = companies[position.symbol, default: []]
                let company = candidates.count == 1 ? candidates.first : nil
                let canonical = canonicalListings[position.symbol]
                let listing = position.listing ?? canonical
                let resolvedCompany = position.listing == nil || position.listing?.id == canonical?.id ? company : nil
                // A ticker from the directory can join its one confirmed venue. Unresolved legacy
                // tickers stay with their own portfolios, since there is no shared issuer to prove.
                let identity = listing?.id ?? resolvedCompany.map { "directory:\($0.cik):\($0.symbol)" }
                    ?? "portfolio:\(portfolio.id):\(position.symbol)"
                return .init(security: .init(id: identity, currency: position.currency), company: resolvedCompany,
                             listing: listing, account: .init(portfolioID: portfolio.id, name: portfolio.name, position: position))
            }
        }
        return Dictionary(grouping: holdings, by: \.security).compactMap { key, group -> Row? in
            guard let first = group.first else { return nil }
            return .init(id: "\(key.id)|\(key.currency)", symbol: first.account.position.symbol, currency: key.currency,
                         company: first.company, listing: first.listing, positions: group.map(\.account))
        }.sorted { ($0.symbol, $0.currency, $0.id) < ($1.symbol, $1.currency, $1.id) }
    }
}

/// USD stock exposure from fully priced, exact listings, netted within each ticker.
struct LinkedStockExposure {
    struct Holding: Identifiable {
        let stock: PositionsByStock.Row
        let value: Decimal
        let weight: Decimal
        var id: String { stock.id }
    }

    let holdings: [Holding]
    let long: Decimal
    let short: Decimal
    let priced: Int
    let known: Int
    let brokerageDay: String?

    static func make(_ positions: PositionsByStock) -> Self? {
        guard positions.hasCompleteHoldings else { return nil }
        let priced = positions.rows.compactMap { row -> (stock: PositionsByStock.Row, value: Decimal)? in
            guard let value = row.marketValue, !value.isNaN else { return nil }
            return (row, value)
        }
        return summarize(priced, known: positions.rows.count, brokerageDay: nil)
    }

    static func brokerage(_ positions: PositionsByStock) -> Self? {
        guard positions.hasCompleteHoldings else { return nil }
        let estimated = positions.rows.compactMap { row -> (PositionsByStock.Row, BrokerageHoldingEstimate)? in
            row.brokerageValue.map { (row, $0) }
        }
        guard let day = estimated.map({ $0.1.day }).max() else { return nil }
        let priced = estimated.filter { $0.1.day == day }.map { ($0.0, $0.1.amount) }
        return summarize(priced, known: positions.rows.count, brokerageDay: day)
    }

    private static func summarize(_ priced: [(stock: PositionsByStock.Row, value: Decimal)], known: Int,
                                  brokerageDay: String?) -> Self? {
        let long = priced.filter { $0.value > 0 }.map(\.value).reduce(0, +)
        let short = priced.filter { $0.value < 0 }.map { abs($0.value) }.reduce(0, +)
        let gross = long + short
        guard !gross.isNaN, gross > 0 else { return nil }
        let ordered = priced.filter { $0.value != 0 }.sorted {
            if abs($0.value) != abs($1.value) { return abs($0.value) > abs($1.value) }
            return $0.stock.ticker < $1.stock.ticker
        }
        return Self(holdings: ordered.map { .init(stock: $0.stock, value: $0.value, weight: abs($0.value) / gross) },
                    long: long, short: short, priced: priced.count, known: known, brokerageDay: brokerageDay)
    }
}

/// Combined estimates require a reported balance and report time for every selected account.
struct CombinedBrokerageBalance: Identifiable {
    let currency: String
    let day: String
    let amount: Decimal
    let accountIDs: Set<String>
    var accounts: Int { accountIDs.count }
    var id: String { currency }

    static func totals(_ accounts: [BrokeragePortfolioReceipt.Account], includingSingleCurrencyGroups: Bool = false) -> [Self] {
        guard accounts.count > 1 else { return [] }
        let balances = accounts.compactMap { account -> (id: String, currency: String, day: String, amount: Decimal)? in
            guard account.connectionStatus != .needsReconnect, account.connectionStatus != .disconnected,
                  let balance = account.reportedNetValue,
                  let asOf = balance.asOf.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  let amount = Decimal(string: balance.amount, locale: Locale(identifier: "en_US_POSIX")),
                  !amount.isNaN else { return nil }
            return (account.id, balance.currency, asOf.formatted(.iso8601.year().month().day().dateSeparator(.dash)), amount)
        }
        guard balances.count == accounts.count else { return [] }
        let currencies = Dictionary(grouping: balances, by: \.currency)
        return currencies.keys.sorted().compactMap { currency in
            guard let reports = currencies[currency], includingSingleCurrencyGroups || reports.count > 1, let first = reports.first,
                  reports.allSatisfy({ $0.day == first.day }) else { return nil }
            let amount = reports.map(\.amount).reduce(0, +)
            let accountIDs = Set(reports.map(\.id))
            return amount.isNaN || accountIDs.count != reports.count ? nil
                : .init(currency: currency, day: first.day, amount: amount, accountIDs: accountIDs)
        }
    }
}

/// Gross holding weights from one brokerage positions snapshot. Cash and other currencies are separate.
struct BrokerageHoldingsAllocation {
    struct Holding: Identifiable {
        let position: BrokeragePortfolioReceipt.Position
        let value: Decimal
        let weight: Decimal
        var id: String { position.id }
    }

    struct Group: Identifiable {
        let currency: String
        let holdings: [Holding]
        let long: Decimal
        let short: Decimal
        var id: String { currency }
    }

    let groups: [Group]
    let included: Int
    let reported: Int

    func position(_ id: String) -> (holding: Holding, group: Group)? {
        for group in groups {
            if let holding = group.holdings.first(where: { $0.id == id }) { return (holding, group) }
        }
        return nil
    }

    static func make(_ account: BrokeragePortfolioReceipt.Account, now: Date = .now) -> Self? {
        guard let positions = account.positions, let synced = BrokerageHoldingEstimate.syncDate(account, now: now) else { return nil }
        let estimates = positions.compactMap { position -> (position: BrokeragePortfolioReceipt.Position, currency: String, value: Decimal)? in
            guard let currency = position.currency, let value = BrokerageHoldingEstimate.dated(position, synced: synced) else { return nil }
            return (position, currency, value.amount)
        }
        let currencies = Dictionary(grouping: estimates, by: \.currency)
        let groups = currencies.keys.sorted().compactMap { currency -> Group? in
            guard let rows = currencies[currency] else { return nil }
            let long = rows.filter { $0.value > 0 }.map(\.value).reduce(0, +)
            let short = rows.filter { $0.value < 0 }.map { abs($0.value) }.reduce(0, +)
            let gross = long + short
            guard !gross.isNaN, gross > 0 else { return nil }
            let sorted = rows.filter { $0.value != 0 }.sorted { lhs, rhs in
                if abs(lhs.value) != abs(rhs.value) { return abs(lhs.value) > abs(rhs.value) }
                return (lhs.position.ticker, lhs.position.id) < (rhs.position.ticker, rhs.position.id)
            }
            let holdings = sorted.map { Holding(position: $0.position, value: $0.value, weight: abs($0.value) / gross) }
            return .init(currency: currency, holdings: holdings, long: long, short: short)
        }
        guard !groups.isEmpty else { return nil }
        return .init(groups: groups, included: estimates.count, reported: positions.count + account.unsupportedPositions)
    }
}

#if os(iOS)
// MARK: - Company page positions

/// The "Your positions" row on a company page; opens `CompanyPositionsSheet`.
struct CompanyPositionsEntry: View {
    let context: CompanyPositionContext
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @State private var showPositions = false
    @State private var book: PositionBook?
    /// Bumped to reread the manual file off the main thread, such as after the detail closes.
    @State private var bookRefresh = 0

    private var directory: [ResearchCompany] {
        owner.isConnected && !owner.companies.isEmpty ? owner.companies : store.companies
    }

    /// The current session's verified read only. Sample mode, rejected access or no read yet shows none.
    private var linked: CompanyPositionContext.LinkedGlance? {
        guard store.mode != .demo, owner.isConnected, !owner.brokerageAccessRejected else { return nil }
        return context.linkedGlance(owner.recentBrokeragePortfolio, previous: owner.lastReportedBrokerageDetails, directory: directory)
    }

    var body: some View {
        let manual = [CompanyPositionContext.Manual]()
        let linked = linked
        VStack(alignment: .leading, spacing: 0) {
            if store.mode != .demo && owner.isConnected {
                Button {
                    showPositions = true
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your positions").font(.kea(.headline)).foregroundStyle(Palette.ink)
                            if let linked {
                                let lines = linked.lines(locale: locale)
                                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                    Text(line)
                                        .font(.kea(index == 0 ? .footnote : .caption))
                                        .foregroundStyle(index == 0 ? Palette.ink : Palette.muted)
                                        .monospacedDigit()
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityIdentifier("company.yourPositions.linked")
                            }
                            if manual.count == 1, let holding = manual.first {
                                let position = holding.position
                                let digits = Decimal.FormatStyle.number.precision(.fractionLength(0...12)).locale(locale)
                                let amount = position.shares.formatted(digits)
                                Text("\(amount) \(position.shares == 1 ? "share" : "shares") · \(holding.name)")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                                if let imported = position.importedValue {
                                    let value = imported.amount.formatted(.number.precision(.fractionLength(2)).locale(locale))
                                    Text("\(position.currency) \(value) · CSV \(ResearchDate.display(imported.day))")
                                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                                } else if let cost = position.averageCost {
                                    Text("Avg. cost \(position.currency) \(cost.formatted(digits)) per share")
                                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                                }
                            } else if !manual.isEmpty {
                                Text("Held in \(manual.count) manual portfolios")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            } else if linked == nil {
                                Text("Shares and cost by account").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .privacySensitive()
                .accessibilityIdentifier("company.yourPositions")
                .sheet(isPresented: $showPositions, onDismiss: { bookRefresh += 1 }) {
                    NavigationStack {
                        CompanyPositionsSheet(context: context)
                    }
                }
            }
        }
        .task(id: bookRefresh) { await refreshBook() }
    }

    /// Reads the manual file away from the main thread and keeps the newer result.
    private func refreshBook() async {
        let read = await Task.detached(priority: .userInitiated) { PositionBook() }.value
        guard !Task.isCancelled else { return }
        book = read
    }
}

/// Positions in one company across manual portfolios and linked accounts.
private struct CompanyPositionsSheet: View {
    let context: CompanyPositionContext
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var book = PositionBook()
    @State private var phase = Phase.idle
    @State private var retry = 0

    private enum Phase { case idle, loading, loaded, failed }
    private struct ReadKey: Equatable {
        let session: UUID
        let connected: Bool
        let attempt: Int
    }

    private var directory: [ResearchCompany] {
        owner.isConnected && !owner.companies.isEmpty ? owner.companies : store.companies
    }

    var body: some View {
        // Manual portfolios are no longer part of Kea; only linked holdings appear here.
        let manual = [CompanyPositionContext.Manual]()
        let current = owner.isConnected ? owner.recentBrokeragePortfolio : nil
        let brokerage = CompanyPositionContext.brokerageRead(current?.accounts ?? [], previous: owner.lastReportedBrokerageDetails)
        let linked = context.linked(brokerage.accounts, directory: directory)
        let accountsByID = Dictionary(uniqueKeysWithValues: brokerage.accounts.map { ($0.id, $0) })
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(context.company.name).font(.display(.title2))
                if !linked.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Brokerage accounts", detail: current?.source)
                        ForEach(linked) { lot in
                            let account = accountsByID[lot.accountID]
                            let retained = phase == .failed || brokerage.retainedIDs.contains(lot.accountID)
                            let cost = lot.position.averageCost.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
                            VStack(alignment: .leading, spacing: 7) {
                                position(lot.accountName, shares: lot.shares, cost: cost, currency: lot.position.currency,
                                         date: account?.positionsAsOf, lastReported: retained || account.map(BrokerageHoldingEstimate.needsReconnect) == true)
                                if let account, let snapshot = BrokerageHoldingEstimate.dated(lot.position, account: account),
                                   let currency = lot.position.currency {
                                    let label = retained || BrokerageHoldingEstimate.needsReconnect(account)
                                        ? "Last reported brokerage value" : "Estimated brokerage value"
                                    LabeledContent(label, value: snapshot.amount.formatted(.currency(code: currency).presentation(.isoCode).locale(locale)))
                                        .monospacedDigit()
                                    if let change = HoldingRowAmount.Change.brokerage(lot.position, locale: locale) {
                                        LabeledContent(change.label) { change.styledText.monospacedDigit() }
                                    }
                                }
                                if let account {
                                    if let allocation = BrokerageHoldingsAllocation.make(account), let match = allocation.position(lot.position.id) {
                                        LinkedHoldingWeight(weight: match.holding.weight, currency: match.group.currency)
                                            .accessibilityIdentifier("company.position.linkedWeight")
                                        Text("\(allocation.included) of \(allocation.reported) reported positions valued")
                                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                                    }
                                    LinkedTickerActivityLink(account: account, ticker: lot.position.ticker)
                                }
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("company.position.linked")
                            Hairline()
                        }
                    }
                }
                if !manual.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Manual portfolios", detail: nil)
                        ForEach(manual) { item in
                            manualPosition(item)
                                .accessibilityIdentifier("company.position.manual")
                            Hairline()
                        }
                    }
                }
                if book.loadError {
                    Text("Kea couldn’t read your manual portfolios.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                if brokerage.unreadableCount > 0 {
                    Text(brokerage.unreadableCount == 1 ? "The latest holdings check was incomplete for one brokerage account."
                         : "The latest holdings check was incomplete for \(brokerage.unreadableCount) brokerage accounts.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("company.position.coverage")
                }
                if owner.isConnected {
                    switch phase {
                    case .idle, .loading:
                        ProgressView("Checking brokerage accounts")
                    case .failed:
                        Text(linked.isEmpty ? "Kea couldn’t check brokerage accounts." : "The refresh didn’t finish. These are the last reported positions.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("company.position.refreshFailed")
                    case .loaded:
                        if !brokerage.accounts.isEmpty, linked.isEmpty {
                            if brokerage.unreadableCount < brokerage.accounts.count {
                                Text(brokerage.unreadableCount == 0 ? "No linked position matched this stock."
                                     : "No position matched this stock in the accounts Kea could read.")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            }
                        } else if brokerage.accounts.isEmpty, manual.isEmpty, !book.loadError {
                            Text("Link a brokerage in Portfolio to see your shares here.")
                                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        }
                    }
                    if phase == .failed || (phase == .loaded && brokerage.unreadableCount > 0) {
                        Button("Retry holdings") { retry += 1 }.buttonStyle(SecondaryButtonStyle())
                            .accessibilityIdentifier("company.position.retry")
                    }
                }
                Button("Open Portfolio") {
                    dismiss()
                    router.portfolio.removeAll()
                    router.show(.portfolio)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(20)
            .readableWidth()
        }
        .navigationTitle("\(context.company.symbol) positions")
        .navigationBarTitleDisplayMode(.inline)
        .canvasBackground()
        .privacySensitive()
        .toolbar {
            if owner.isConnected, phase != .failed, brokerage.unreadableCount == 0 {
                ToolbarItem(placement: .topBarLeading) {
                    Button { retry += 1 } label: {
                        Label("Refresh holdings", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .disabled(phase == .loading)
                    .accessibilityIdentifier("company.position.refresh")
                }
            }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .task(id: ReadKey(session: owner.sessionID, connected: owner.isConnected, attempt: retry)) {
            await refreshLinked()
        }
        .onReceive(owner.brokeragePortfolioUpdates) { read in
            if owner.isConnected, read.session == owner.sessionID { phase = .loaded }
        }
    }

    @ViewBuilder private func manualPosition(_ holding: CompanyPositionContext.Manual) -> some View {
        let row = holding.position
        VStack(alignment: .leading, spacing: 7) {
            position(holding.name, shares: row.shares, cost: row.averageCost, currency: row.currency, date: nil)
            if let value = holding.value(in: book.portfolios) {
                let amount = value.amount.formatted(.number.precision(.fractionLength(2)).locale(locale))
                let basis = value.imported == nil ? "Saved cost basis" : "Reported value"
                LabeledContent(basis, value: "\(row.currency) \(amount)").monospacedDigit()
                if let imported = value.imported {
                    Text("From your CSV · \(ResearchDate.display(imported.day))").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    if let change = HoldingRowAmount.Change.make(for: row, value: imported.amount, currency: row.currency, imported: true, locale: locale) {
                        LabeledContent(change.label) { change.styledText.monospacedDigit() }
                    }
                }
                if let weight = value.weight {
                    let label = value.imported == nil ? "Share of \(row.currency) cost basis" : "Share of reported \(row.currency) value"
                    LabeledContent(label, value: weight.formatted(.percent.precision(.fractionLength(0...1)).locale(locale)))
                        .monospacedDigit().accessibilityIdentifier("company.position.weight")
                }
            }
        }
    }

    private func position(_ name: String, shares: Decimal, cost: Decimal?, currency: String?, date: String?,
                          lastReported: Bool = false) -> some View {
        let digits = Decimal.FormatStyle.number.precision(.fractionLength(0...12)).locale(locale)
        return VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.kea(.headline))
            LabeledContent("Shares", value: shares.formatted(digits)).monospacedDigit()
            if let cost, let currency {
                LabeledContent("Average cost per share", value: "\(currency) \(cost.formatted(digits))").monospacedDigit()
            }
            if let date {
                Text("\(lastReported ? "Last reported" : "As of") \(ResearchDate.displayWithTimeZone(date))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            } else if lastReported {
                Text("Last reported · Sync time unavailable").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func refreshLinked() async {
        guard !Task.isCancelled else { return }
        guard owner.isConnected else { phase = .idle; return }
        let session = owner.sessionID
        phase = .loading
        do {
            let loaded = try await owner.readBrokeragePortfolio()
            guard !Task.isCancelled, owner.isConnected, session == owner.sessionID else { return }
            phase = loaded?.status == .unavailable ? .failed : .loaded
        } catch {
            guard !Task.isCancelled, owner.isConnected, session == owner.sessionID else { return }
            phase = .failed
        }
    }
}

// MARK: - Brokerage allocation and stock exposure readers

/// "Share of valued holdings" line for a linked holding.
struct LinkedHoldingWeight: View {
    let weight: Decimal
    let currency: String
    @Environment(\.locale) private var locale

    var body: some View {
        LabeledContent("Share of valued \(currency) holdings", value: weight.formatted(.percent.precision(.fractionLength(1)).locale(locale)))
            .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
    }
}

/// Allocation across linked accounts, re-read per owner session.
private struct BrokerageAllocationReader: View {
    private struct Selection {
        let accountID: String
        let session: UUID
        let focused: PortfolioDigestScope.LinkedPosition?
    }

    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    /// Keep the opened account even if the only account behind this reader changes.
    @State private var selection: Selection
    @State private var showingLastRead: Bool
    @State private var refreshing = false

    init(accountID: String, session: UUID, focused: PortfolioDigestScope.LinkedPosition?, lastReported: Bool) {
        _selection = State(initialValue: Selection(accountID: accountID, session: session, focused: focused))
        _showingLastRead = State(initialValue: lastReported)
    }

    private var connected: Bool { owner.isConnected && owner.sessionID == selection.session }

    private var receipt: BrokeragePortfolioReceipt? {
        guard connected, let receipt = owner.recentBrokeragePortfolio, receipt.status == .available else { return nil }
        return receipt
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let receipt {
                    if let account = receipt.accounts.first(where: { $0.id == selection.accountID }) {
                        accountContent(account, receipt: receipt)
                    } else {
                        SectionStatusView(status: .unavailable, title: "Account no longer linked",
                                          message: "Return to Portfolio to choose an account.")
                    }
                } else {
                    SectionStatusView(status: .unavailable, title: "Holdings unavailable",
                                      message: "Kea couldn’t verify the brokerage holdings for this account.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Holdings allocation").navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .toolbar {
            if connected {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await refresh() } } label: {
                        if refreshing { ProgressView() }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(refreshing)
                    .accessibilityLabel("Refresh allocation")
                    .accessibilityIdentifier("brokerage.allocation.refresh")
                }
            }
        }
        .refreshable { await refresh() }
        .onReceive(owner.brokeragePortfolioUpdates) { update in
            if update.session == selection.session { showingLastRead = false }
        }
    }

    @ViewBuilder private func accountContent(_ account: BrokeragePortfolioReceipt.Account, receipt: BrokeragePortfolioReceipt) -> some View {
        Text(account.name).font(.display(.title2))
        if let allocation = BrokerageHoldingsAllocation.make(account) {
            if showingLastRead {
                Text("Showing the last reported allocation.").font(.kea(.footnote)).foregroundStyle(Palette.caution)
            }
            if let stamp = account.positionsAsOf {
                Text("SnapTrade · Positions synced \(ResearchDate.displayWithTimeZone(stamp))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            Text("\(allocation.included) of \(allocation.reported) reported positions have estimated values. Weights show the share of valued holdings in each currency, using the size of each long and short position. Cash is shown separately.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            let selected = selection.focused.flatMap { focused -> String? in
                if case .verified(_, let position, false) = focused.read(receipt, previous: .init(), session: selection.session) {
                    return position.id
                }
                return nil
            }
            ForEach(allocation.groups) { group in
                SectionHeader(title: group.currency, detail: "Estimated position values")
                LabeledContent("Long exposure", value: amount(group.long, currency: group.currency)).monospacedDigit()
                if group.short > 0 {
                    LabeledContent("Short exposure", value: amount(group.short, currency: group.currency)).monospacedDigit()
                }
                ForEach(group.holdings) { row in
                    holding(row, currency: group.currency, selected: row.id == selected)
                    Hairline()
                }
            }
        } else if BrokerageHoldingEstimate.needsReconnect(account) {
            Text("Reconnect this account from Portfolio to see its allocation.").foregroundStyle(Palette.muted)
        } else if account.positions == nil {
            Text("The latest sync didn’t include holdings.").foregroundStyle(Palette.muted)
        } else if account.positions?.isEmpty == true && account.unsupportedPositions == 0 {
            Text("No positions reported.").foregroundStyle(Palette.muted)
        } else {
            Text("No dated position values are available for this account.").foregroundStyle(Palette.muted)
        }
    }

    private func holding(_ row: BrokerageHoldingsAllocation.Holding, currency: String, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(row.position.ticker) · \(row.position.name)").font(.kea(.subheadline, weight: .semibold))
            let weight = row.weight.formatted(.percent.precision(.fractionLength(1)).locale(locale))
            let side = row.value < 0 ? "Short" : "Long"
            LabeledContent("\(side) · \(amount(abs(row.value), currency: currency))", value: weight).monospacedDigit()
            if selected { Text("Selected position").font(.kea(.caption)).foregroundStyle(Palette.muted) }
            ProgressView(value: NSDecimalNumber(decimal: row.weight).doubleValue)
                .tint(row.value < 0 ? Palette.caution : Palette.focus).accessibilityHidden(true)
        }
    }

    private func amount(_ value: Decimal, currency: String) -> String {
        value.formatted(.currency(code: currency).presentation(currency == "USD" ? .standard : .isoCode).locale(locale))
    }

    @MainActor private func refresh() async {
        guard connected, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let result = try await owner.readBrokeragePortfolio()
            guard connected, !Task.isCancelled else { return }
            showingLastRead = result?.status == .unavailable
        } catch is CancellationError {
            return
        } catch {
            guard connected, !Task.isCancelled else { return }
            showingLastRead = true
        }
    }
}

private struct StockExposureScope: Hashable {
    let accountIDs: Set<String>
    let session: UUID
    let lastReported: Bool
}

private struct BrokerageQuoteLookup {
    let directory: [ResearchCompany]
    let known: [String: MarketSnapshot]
    let listed: [String: SECListingQuoteReceipt.Quote]

    func quote(_ position: BrokeragePortfolioReceipt.Position) -> MarketSnapshot? {
        LinkedAccountPricing.quote(for: position, directory: directory, known: known, listed: listed)
    }

    func mark(_ position: BrokeragePortfolioReceipt.Position) -> LinkedPositionMark? {
        LinkedPositionMark(position: position, quote: quote(position))
    }
}

/// Exposure to each stock across the selected linked accounts, priced with `BrokerageQuoteLookup`.
private struct BrokerageStockExposureReader<StockTitle: View>: View {
    let scope: StockExposureScope
    let sample: BrokerageSample?
    let readQuotes: () -> BrokerageQuoteLookup
    @ViewBuilder let stockTitle: (PositionsByStock.Row) -> StockTitle

    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastReported: Bool
    @State private var refreshing = false

    init(scope: StockExposureScope, sample: BrokerageSample?, readQuotes: @escaping () -> BrokerageQuoteLookup,
         @ViewBuilder stockTitle: @escaping (PositionsByStock.Row) -> StockTitle) {
        self.scope = scope
        self.sample = sample
        self.readQuotes = readQuotes
        self.stockTitle = stockTitle
        _lastReported = State(initialValue: scope.lastReported)
    }

    private var connected: Bool { sample == nil && owner.isConnected && owner.sessionID == scope.session }

    private var receipt: BrokeragePortfolioReceipt? {
        if let sample { return sample.portfolio }
        guard connected, let receipt = owner.recentBrokeragePortfolio, receipt.status == .available else { return nil }
        return receipt
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let receipt {
                    let accounts = receipt.accounts.filter { scope.accountIDs.contains($0.id) }
                    if accounts.count != scope.accountIDs.count {
                        SectionStatusView(status: .unavailable, title: "An account is no longer linked",
                                          message: "Return to Portfolio to see exposure for your current accounts.")
                    } else if accounts.contains(where: { $0.positions == nil || BrokerageHoldingEstimate.needsReconnect($0) }) {
                        SectionStatusView(status: .unavailable, title: "Some holdings are unavailable",
                                          message: "Kea needs holdings from each of these accounts to calculate combined exposure.")
                    } else {
                        exposure(accounts, containsOtherAccounts: accounts.count != receipt.accounts.count)
                    }
                } else {
                    SectionStatusView(status: .unavailable, title: "Stock exposure unavailable",
                                      message: "Kea couldn’t verify the holdings for these accounts.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Stock exposure").navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .toolbar {
            if connected {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await refresh() } } label: {
                        if refreshing { ProgressView() }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(refreshing)
                    .accessibilityLabel("Refresh stock exposure")
                    .accessibilityIdentifier("brokerage.exposure.refresh")
                }
            }
        }
        .refreshable { await refresh() }
        .task(id: scenePhase == .active && connected) {
            if scenePhase == .active, connected, owner.brokeragePortfolioReadIsDue { await refresh() }
        }
        .onReceive(owner.brokeragePortfolioUpdates) { update in
            if update.session == scope.session { lastReported = false }
        }
    }

    @ViewBuilder private func exposure(_ accounts: [BrokeragePortfolioReceipt.Account], containsOtherAccounts: Bool) -> some View {
        let directory = sample == nil ? owner.companies : ResearchCompany.initial
        let quotes = readQuotes()
        let positions = PositionsByStock.make(accounts: accounts, directory: directory) { lastReported ? nil : quotes.mark($0) }
        let exposure = LinkedStockExposure.make(positions) ?? LinkedStockExposure.brokerage(positions)
        let name = accounts.count == 1 ? accounts[0].name : containsOtherAccounts ? "\(accounts.count) selected accounts" : "All accounts"
        if let exposure {
            let source = exposure.brokerageDay.map { "USD · Brokerage estimates · \(ResearchDate.display($0)) UTC" } ?? "USD · priced stocks"
            SectionHeader(title: name, detail: sample == nil ? source : "Fictional sample · " + source)
            if lastReported {
                Text("Showing the last reported exposure.").font(.kea(.footnote)).foregroundStyle(Palette.caution)
            }
            if containsOtherAccounts, accounts.count > 1 {
                Text("Return to Portfolio to include your other linked accounts.").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            LabeledContent("Long exposure", value: dollars(exposure.long)).monospacedDigit()
            if exposure.short > 0 { LabeledContent("Short exposure", value: dollars(exposure.short)).monospacedDigit() }
            let coverage = exposure.brokerageDay == nil ? "fully priced" : "with same-date estimates"
            Text("\(exposure.priced) of \(exposure.known) identified stocks \(coverage). Weights use the size of each stock’s net position. Cash is shown separately in Portfolio.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            if accounts.contains(where: { $0.unsupportedPositions > 0 }) || positions.separate > 0 {
                Text("Some holdings could not be included.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            ForEach(exposure.holdings) { holding in
                holdingRow(holding, dated: exposure.brokerageDay != nil)
                Hairline()
            }
        } else {
            SectionHeader(title: name)
            SectionStatusView(status: .unavailable, title: "No priced stocks",
                              message: lastReported ? "Kea couldn’t refresh these accounts and has no dated estimates to show."
                                  : "Kea couldn’t calculate exposure from the available stock prices or brokerage estimates.")
        }
    }

    private func holdingRow(_ holding: LinkedStockExposure.Holding, dated: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            stockTitle(holding.stock)
            let weight = holding.weight.formatted(.percent.precision(.fractionLength(1)).locale(locale))
            let side = holding.value < 0 ? "Short" : "Long"
            LabeledContent("\(side) · \(dollars(abs(holding.value)))", value: weight).monospacedDigit()
            ProgressView(value: NSDecimalNumber(decimal: holding.weight).doubleValue)
                .tint(holding.value < 0 ? Palette.caution : Palette.focus)
                .accessibilityHidden(true)
            if !dated, let mark = holding.stock.lots.compactMap(\.mark).min(by: { $0.trade < $1.trade }) {
                Text("\(mark.feed) · \(mark.trade.formatted(date: .abbreviated, time: .shortened))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
    }

    private func dollars(_ value: Decimal) -> String { value.formatted(.currency(code: "USD").locale(locale)) }

    @MainActor private func refresh() async {
        guard connected, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let result = try await owner.readBrokeragePortfolio()
            guard connected, !Task.isCancelled else { return }
            lastReported = result?.status == .unavailable
        } catch is CancellationError {
            return
        } catch {
            guard connected, !Task.isCancelled else { return }
            lastReported = true
        }
    }
}

private struct LinkedTickerActivityLink: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    let account: BrokeragePortfolioReceipt.Account
    let ticker: String

    var body: some View {
        if account.positions?.filter({ $0.ticker == ticker }).count == 1 {
            NavigationLink {
                BrokerageActivityView(accountName: account.name, accountID: account.id, session: owner.sessionID,
                                      isSample: false, holdingTicker: ticker)
            } label: {
                Label("\(ticker) activity", systemImage: "clock.arrow.circlepath").frame(minHeight: 44)
            }
            .accessibilityIdentifier("brokerage.holding.activity")
        }
    }
}

// MARK: - Portfolio changes, linked filing scope and brokerage chooser (FOUNDATION)
// BEGIN FOUNDATION PORTFOLIO CHANGES
/// The holdings a "What changed" preview may cover: directory companies and exact wider listings from the
/// selected accounts or the open manual portfolio only. Only tickers, exchanges and issuer CIKs: never an
/// account ID, quantity, cost or balance.
struct PortfolioChangesScope: Equatable, Hashable {
    let companies: [ResearchCompany]
    let listings: [HeldSECListing]
    /// Exact issuer CIK expected for a wider listing, when the holding carried its SEC identity.
    let expectedIssuers: [String: String]

    var isEmpty: Bool { companies.isEmpty && listings.isEmpty }

    /// An exact manual or imported holding still uses the issuer’s financial archive when its
    /// ticker, exchange and saved CIK match the verified directory listing.
    static func manualCompanies(symbols: Set<String>, listings: [HeldSECListing], expectedIssuers: [String: String],
                                directory: [ResearchCompany]) -> [ResearchCompany] {
        directory.filter { company in
            symbols.contains(company.symbol) || listings.contains { holding in
                holding.symbol == company.symbol && expectedIssuers[holding.id] == company.cik
                    && IncludedReportedScreens.comparisonListing(symbol: holding.symbol, cik: company.cik, exchange: holding.exchange) != nil
            }
        }
    }

    /// Directory companies and eligible wider listings held in exactly these accounts.
    static func linked(_ accounts: [BrokeragePortfolioReceipt.Account], directory: [ResearchCompany]) -> Self {
        let held = accounts.flatMap { $0.positions ?? [] }
        let symbols = Set(held.compactMap { $0.researchCompany(in: directory)?.symbol })
        let listings = LinkedAccountPricing.listings(in: accounts, directory: directory)
        let includedIssuers: [(String, String)] = listings.compactMap { holding in
            guard let listing = includedListing(for: holding) else { return nil }
            return (holding.id, listing.cik)
        }
        return .init(companies: directory.filter { symbols.contains($0.symbol) }, listings: listings,
                     expectedIssuers: Dictionary(uniqueKeysWithValues: includedIssuers))
    }

    static func includedListing(for holding: HeldSECListing, issuer: String? = nil) -> SECListing? {
        let matching = IncludedReportedScreens.exactListings(symbol: holding.normalizedSymbol).filter {
            $0.exchange == holding.exchange && (issuer == nil || $0.cik == issuer)
        }
        return matching.count == 1 ? matching.first : nil
    }
}

/// Keep only research identities from earlier reads of still-linked accounts. An empty holdings list,
/// removed account or disabled brokerage replaces the earlier scope immediately.
struct LinkedHoldingsFilingScope {
    struct Snapshot: Equatable {
        let scope: PortfolioChangesScope
        let current: PortfolioChangesScope
        let currentAccountIDs: Set<String>
        let accountCount: Int
        let unreadable: Int
        let retained: Int
        let holdingCount: Int

        var retentionNote: String? {
            guard retained > 0 else { return nil }
            return retained == 1 ? "Showing filings for the last reported holdings in one account."
                : "Showing filings for the last reported holdings in \(retained) accounts."
        }
    }

    struct Account: Identifiable, Equatable {
        let id: String
        let name: String
        let filings: Snapshot
    }

    private var previous: [String: PortfolioChangesScope] = [:]
    private(set) var choices: [Account] = []

    static func canReadHoldings(_ account: BrokeragePortfolioReceipt.Account) -> Bool {
        account.connectionStatus != .disconnected && account.connectionStatus != .needsReconnect && account.positions != nil
    }

    mutating func update(_ accounts: [BrokeragePortfolioReceipt.Account], directory: [ResearchCompany]) -> Snapshot {
        let verified = Self.verifiedScopes(accounts, directory: directory)
        var retained: [String: PortfolioChangesScope] = [:]
        for account in accounts where account.connectionStatus != .disconnected && account.connectionStatus != .needsReconnect {
            let scope = verified[account.id] ?? previous[account.id]
            if let scope, !scope.isEmpty { retained[account.id] = scope }
        }
        previous = retained
        choices = accounts.map { account in
            Account(id: account.id, name: account.name, filings: snapshot([account], directory: directory, verified: verified))
        }
        return snapshot(accounts, directory: directory, verified: verified)
    }

    func snapshot(_ accounts: [BrokeragePortfolioReceipt.Account], directory: [ResearchCompany]) -> Snapshot {
        snapshot(accounts, directory: directory, verified: Self.verifiedScopes(accounts, directory: directory))
    }

    private static func verifiedScopes(_ accounts: [BrokeragePortfolioReceipt.Account],
                                       directory: [ResearchCompany]) -> [String: PortfolioChangesScope] {
        Dictionary(uniqueKeysWithValues: accounts.filter(canReadHoldings).map { account in
            (account.id, PortfolioChangesScope.linked([account], directory: directory))
        })
    }

    private func snapshot(_ accounts: [BrokeragePortfolioReceipt.Account], directory: [ResearchCompany],
                          verified: [String: PortfolioChangesScope]) -> Snapshot {
        let linked = accounts.filter { $0.connectionStatus != .disconnected && $0.connectionStatus != .needsReconnect }
        let readable = accounts.filter { verified[$0.id] != nil }
        let carried = linked.filter { $0.positions == nil }.compactMap { previous[$0.id] }
        let current = Self.combined(readable.compactMap { verified[$0.id] }, directory: directory)
        let scope = carried.isEmpty ? current : Self.combined([current] + carried, directory: directory)
        return .init(scope: scope, current: current, currentAccountIDs: Set(readable.map(\.id)), accountCount: accounts.count,
                     unreadable: accounts.count - readable.count, retained: carried.count,
                     holdingCount: Set(readable.flatMap { $0.positions ?? [] }.map(\.ticker)).count)
    }

    private static func combined(_ scopes: [PortfolioChangesScope], directory: [ResearchCompany]) -> PortfolioChangesScope {
        let companies = Set(scopes.flatMap(\.companies))
        var listings: [String: HeldSECListing] = [:]
        var issuers: [String: String] = [:]
        for scope in scopes {
            for holding in scope.listings where listings[holding.id] == nil { listings[holding.id] = holding }
            issuers.merge(scope.expectedIssuers) { kept, _ in kept }
        }
        return .init(companies: directory.filter { companies.contains($0) },
                     listings: listings.values.sorted { $0.id < $1.id }, expectedIssuers: issuers)
    }
}

/// One disclosure in the preview: a verified filing-watch item for a directory issuer (opens the exact
/// filing route), or a wider listing's original filing (opens the SEC source).
struct PortfolioChange: Identifiable, Equatable {
    enum Source: Equatable {
        case watch(TodayFiling)
        case listing(SECListing, SECListingDetailReceipt.Filing)
    }
    struct ReportedAmount: Equatable, Identifiable {
        let id: String
        let label: String
        let currency: String?
        let current: Decimal
        let prior: Decimal
    }
    struct Periods: Equatable {
        let kind: SECListingDetailReceipt.ReportedChanges.Period
        let currentEnd: String
        let priorEnd: String
    }
    let source: Source
    let issuer: String
    let day: String
    var amounts: [ReportedAmount] = []
    var earningsExhibit: URL? = nil
    var earningsRelease: OwnerFilingWatch.Item? = nil
    var managementNote: SECListingStatementReceipt.ManagementContext.Note? = nil
    var periods: Periods? = nil
    var earningsWithheld = false

    var id: String {
        switch source {
        case .watch(let filing): "watch|\(filing.item.id)"
        case .listing(let listing, let filing): "listing|\(listing.id)|\(filing.accession)"
        }
    }

    var eventID: String {
        switch source {
        case .watch(let filing): filing.item.eventId
        case .listing(let listing, let filing): "sec:\(listing.cik):\(filing.accession)"
        }
    }

    /// A verified reported figure or a ready brief, ahead of a plain filing notice.
    var isVerified: Bool {
        guard case .watch(let filing) = source else { return !amounts.isEmpty || managementNote != nil }
        return filing.figure != nil || filing.item.status == .ready || filing.item.verifiedCurrentEvent(now: filing.readAt)?.shouldLead == true
    }

    var isMaterialListingNotice: Bool {
        guard case .listing(_, let filing) = source else { return false }
        let form = filing.form.replacingOccurrences(of: "/A", with: "")
        return ["10-K", "10-Q", "20-F", "40-F"].contains(form) || filing.noticeKind != nil
    }

    var isPriorityDisclosure: Bool {
        if case .watch(let filing) = source { return isVerified || filing.item.isMaterialDisclosure }
        return isVerified || earningsWithheld || isMaterialListingNotice
    }
}

/// Picks which recent filings the portfolio "changes" preview shows (at most three): verified checks
/// first, then included reports for other held issuers, then bare filing notices.
enum PortfolioChanges {
    static let limit = 3
    /// A wider listing's original filing counts as recent for this many days.
    static let listingWindowDays = 30

    enum PreviewSlot: Equatable {
        case checked(Int)
        case included(Int)
    }

    /// Input is newest first. A supported figure gets the preview slot ahead of a bare
    /// notice from the same issuer. Unclassified forms stay in the full filing history.
    static func includedPreview(_ entries: [(issuer: String, hasFigures: Bool, priority: Int)]) -> [Int] {
        var seen = Set<String>()
        let figures = entries.indices.filter { entries[$0].hasFigures }
        let notices = entries.indices.filter { !entries[$0].hasFigures && entries[$0].priority <= 2 }
        return Array((figures + notices).filter { seen.insert(entries[$0].issuer).inserted }.prefix(limit))
    }

    /// Verified checks lead. Fill remaining space with included reports for other held issuers,
    /// then filing notices. A checked item stays authoritative for its issuer.
    static func previewSlots(checked: [PortfolioChange], includedIssuers: [String]) -> [PreviewSlot] {
        var seen = Set(checked.map(\.issuer))
        let verified = checked.indices.filter { checked[$0].isVerified }.map(PreviewSlot.checked)
        let fallback = includedIssuers.indices.filter { seen.insert(includedIssuers[$0]).inserted }.map(PreviewSlot.included)
        let notices = checked.indices.filter { !checked[$0].isVerified }.map(PreviewSlot.checked)
        return Array((verified + fallback + notices).prefix(limit))
    }

    static func latestSlots(checked: [PortfolioChange], included: [(issuer: String, day: String, hasFigures: Bool)]) -> [PreviewSlot] {
        typealias Candidate = (issuer: String, day: String, rank: Int, slot: PreviewSlot)
        let current: [Candidate] = checked.enumerated().map { index, change in
            (change.issuer, change.day, change.isVerified ? 3 : change.isPriorityDisclosure ? 1 : 0, .checked(index))
        }
        let archive: [Candidate] = included.enumerated().map { index, entry in
            (entry.issuer, entry.day, entry.hasFigures ? 2 : 1, .included(index))
        }
        var seen = Set<String>()
        let ordered = (current + archive).sorted { lhs, rhs in
            (lhs.rank > 0 ? 1 : 0, lhs.day, lhs.rank, lhs.issuer) > (rhs.rank > 0 ? 1 : 0, rhs.day, rhs.rank, rhs.issuer)
        }
        return Array(ordered.filter { seen.insert($0.issuer).inserted }.prefix(limit).map(\.slot))
    }

    private static func followedEntry(_ holding: HeldSECListing, scope: PortfolioChangesScope,
                                      watch: SECListingWatchReceipt?, now: Date) -> SECListingWatchReceipt.Entry? {
        let expected = scope.expectedIssuers[holding.id]
        let matches = watch?.results.filter { entry in
            let listing = entry.listing
            guard listing.symbol.replacingOccurrences(of: ".", with: "-") == holding.normalizedSymbol,
                  listing.exchange == holding.exchange, expected.map({ $0 == listing.cik }) ?? true,
                  entry.lastVerifiedCheck(at: now) != nil else { return false }
            // Without a known CIK, reuse a monitored identity only while its verified check is fresh.
            if expected == nil { return entry.recentVerifiedCheck(at: now) != nil }
            return entry.status == .watching || entry.status == .unavailable
        } ?? []
        return matches.count == 1 ? matches.first : nil
    }

    private static func followedCheck(_ holding: HeldSECListing, scope: PortfolioChangesScope,
                                      watch: SECListingWatchReceipt?, now: Date) -> Date? {
        followedEntry(holding, scope: scope, watch: watch, now: now)?.recentVerifiedCheck(at: now)
    }

    static func holdingsNeedingLookup(_ scope: PortfolioChangesScope, listingWatch: SECListingWatchReceipt?,
                                      now: Date, rechecking: Set<String> = []) -> [HeldSECListing] {
        scope.listings.filter { rechecking.contains($0.id) || followedCheck($0, scope: scope, watch: listingWatch, now: now) == nil }
    }

    struct ResolvedListing {
        let entry: HeldSECFilingReceipt.Entry
        let checkedThrough: Date?
    }

    static func resolvedListings(_ scope: PortfolioChangesScope, listed: [HeldSECFilingReceipt.Entry],
                                 listingWatch: SECListingWatchReceipt?, retained: [HeldSECFilingReceipt.Entry] = [],
                                 now: Date) -> [ResolvedListing] {
        scope.listings.compactMap { holding in
            if let checked = listed.first(where: { $0.requested == holding }), checked.status != .unavailable {
                guard checked.status == .available, let listing = checked.listing,
                      scope.expectedIssuers[holding.id].map({ $0 == listing.cik }) ?? true else { return nil }
                let date = checked.filingsRetrievedAt.flatMap { OwnerFilingCheckValidator.timestamp($0) }
                return .init(entry: checked, checkedThrough: date)
            }
            let followed = followedEntry(holding, scope: scope, watch: listingWatch, now: now)
            let followedRead = followed.map {
                HeldSECFilingReceipt.Entry(requestedSymbol: holding.symbol, exchange: holding.exchange,
                                           status: .available, listing: $0.listing,
                                           filingsRetrievedAt: $0.filingsRetrievedAt, filings: $0.filings)
            }
            if let followedRead, let checked = followed?.recentVerifiedCheck(at: now) {
                return .init(entry: followedRead, checkedThrough: checked)
            }
            let earlier = retained.first { entry in
                entry.requested == holding && entry.status == .available &&
                    entry.listing.map { $0.cik == scope.expectedIssuers[holding.id] } == true
            }
            let priorReads = [followedRead, earlier].compactMap { entry -> (entry: HeldSECFilingReceipt.Entry, checked: Date)? in
                guard let entry,
                      let checked = entry.filingsRetrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                      checked <= now else { return nil }
                return (entry, checked)
            }
            return priorReads.max { $0.checked < $1.checked }.map { .init(entry: $0.entry, checkedThrough: nil) }
        }
    }

    private static func curatedFollowedEntries(_ scope: PortfolioChangesScope, watch: SECListingWatchReceipt?,
                                               now: Date) -> [SECListingWatchReceipt.Entry] {
        scope.companies.compactMap { company in
            guard let entry = watch?.entry(for: company), entry.status == .watching || entry.status == .unavailable,
                  let checked = entry.filingsRetrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  checked <= now else { return nil }
            return entry
        }
    }

    /// The issuer monitor has a fixed roster. Only a uniquely identified directory listing can use
    /// the exact-listed filing endpoint in its place, without following the stock or creating a brief.
    static func addingUncoveredDirectoryListings(_ scope: PortfolioChangesScope, watch: OwnerFilingWatch?,
                                                 listingWatch: SECListingWatchReceipt?, now: Date) -> PortfolioChangesScope {
        let followed = curatedFollowedEntries(scope, watch: listingWatch, now: now)
        var listings = scope.listings
        var issuers = scope.expectedIssuers
        var seen = Set(listings.map(\.id))
        var covered = Set(issuers.values)
        covered.formUnion(followed.filter { $0.recentVerifiedCheck(at: now) != nil }.map(\.listing.cik))
        for company in scope.companies.sorted(by: { $0.symbol < $1.symbol }) {
            guard !covered.contains(company.cik), watch?.recentIssuerCheck(company.cik, at: now) == nil,
                  let holding = exactHolding(company), seen.insert(holding.id).inserted else { continue }
            listings.append(holding)
            issuers[holding.id] = company.cik
            covered.insert(company.cik)
        }
        return .init(companies: scope.companies, listings: listings, expectedIssuers: issuers)
    }

    static func exactHolding(_ company: ResearchCompany) -> HeldSECListing? {
        IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik).map {
            .init(symbol: $0.symbol, exchange: $0.exchange)
        }
    }

    struct FilingCoverage {
        let checkedThrough: Date?
        let missingSymbols: [String]
    }

    static func checkedThrough(watch: OwnerFilingWatch?, scope: PortfolioChangesScope,
                               listed: [HeldSECFilingReceipt.Entry], listingWatch: SECListingWatchReceipt? = nil,
                               now: Date = .now) -> Date? {
        filingCoverage(watch: watch, scope: scope, listed: listed, listingWatch: listingWatch, now: now).checkedThrough
    }

    /// Full scope coverage ends at the oldest successful source check for any held issuer.
    static func filingCoverage(watch: OwnerFilingWatch?, scope: PortfolioChangesScope,
                               listed: [HeldSECFilingReceipt.Entry], listingWatch: SECListingWatchReceipt? = nil,
                               now: Date = .now) -> FilingCoverage {
        let verified = resolvedListings(scope, listed: listed, listingWatch: listingWatch, now: now).compactMap { source
            -> (entry: HeldSECFilingReceipt.Entry, date: Date)? in
            guard let checked = source.checkedThrough, OwnerFilingWatch.isRecentCheck(checked, at: now) else { return nil }
            return (source.entry, checked)
        }
        let byHolding = Dictionary(verified.map { ($0.entry.id, $0.date) }, uniquingKeysWith: max)
        let byIssuer = Dictionary(verified.compactMap { entry, date -> (String, Date)? in
            guard let cik = scope.expectedIssuers[entry.id], entry.listing?.cik == cik else { return nil }
            return (cik, date)
        }, uniquingKeysWith: max)
        let followed = curatedFollowedEntries(scope, watch: listingWatch, now: now)
        var checks: [Date] = []
        var missing = Set<String>()
        for company in scope.companies {
            let exactChecks = followed.compactMap { entry -> Date? in
                guard entry.listing.cik == company.cik else { return nil }
                return entry.recentVerifiedCheck(at: now)
            }
            let sources = exactChecks + [watch?.recentIssuerCheck(company.cik, at: now), byIssuer[company.cik]].compactMap { $0 }
            if let latest = sources.max() { checks.append(latest) }
            else { missing.insert(company.symbol) }
        }
        for holding in scope.listings {
            if let date = byHolding[holding.id] { checks.append(date) }
            else { missing.insert(holding.symbol) }
        }
        return .init(checkedThrough: missing.isEmpty ? checks.min() : nil, missingSymbols: missing.sorted())
    }

    /// Up to three disclosures, at most one per issuer, so two share classes of one company count once.
    /// For each issuer, an identified newer material filing supersedes its older highlight.
    /// The linked Portfolio preview can prioritize the newest material filing across holdings.
    static func select(watch: OwnerFilingWatch?, directory: [ResearchCompany], scope: PortfolioChangesScope,
                       listed: [HeldSECFilingReceipt.Entry], listingWatch: SECListingWatchReceipt? = nil,
                       retained: [HeldSECFilingReceipt.Entry] = [],
                       archive: ListedEarningsArchiveReceipt? = nil, archiveListings: [SECListing] = [],
                       session: UUID, readAt: Date, latestMaterialFirst: Bool = false) -> [PortfolioChange] {
        let rejected = Set(listed.filter { $0.rejectsIssuer(scope.expectedIssuers[$0.id]) }.map(\.id))
        let companies = scope.companies.filter { company in
            exactHolding(company).map { !rejected.contains($0.id) } ?? true
        }
        let highlights = watch.map {
            TodayFiling.highlights(from: $0, companies: directory, followed: companies, session: session, readAt: readAt,
                                  limit: latestMaterialFirst ? companies.count : limit, preferNewestMaterial: latestMaterialFirst)
        } ?? []
        let earliest = Calendar(identifier: .gregorian).date(byAdding: .day, value: -listingWindowDays, to: readAt) ?? readAt
        let watchChanges = highlights.compactMap { filing -> PortfolioChange? in
            guard let day = filing.item.filedDay else { return nil }
            if latestMaterialFirst {
                guard let published = OwnerFilingCheckValidator.timestamp(filing.item.publishedAt, dateAllowed: true),
                      published >= earliest, published <= readAt else { return nil }
            }
            return PortfolioChange(source: .watch(filing), issuer: filing.company.cik, day: day)
        }
        let sources = resolvedListings(scope, listed: listed, listingWatch: listingWatch, retained: retained, now: readAt).compactMap { source in
            source.entry.listing.map { (listing: $0, filings: source.entry.filings) }
        } + curatedFollowedEntries(scope, watch: listingWatch, now: readAt).filter { entry in
            !rejected.contains(HeldSECListing(symbol: entry.listing.symbol, exchange: entry.listing.exchange).id)
        }.map { ($0.listing, $0.filings) }
        let listingChanges = sources.compactMap { listing, filings -> PortfolioChange? in
            let recent = filings.filter { filing in
                guard let day = OwnerFilingCheckValidator.timestamp(filing.filedAt, dateAllowed: true),
                      day >= earliest, day <= readAt else { return false }
                return listing.originalURL(filing.documentUrl, accession: filing.accession) != nil
            }.sorted { ($0.filedAt, $0.accession) > ($1.filedAt, $1.accession) }
            let notices = recent.map { PortfolioChange(source: .listing(listing, $0), issuer: listing.cik, day: $0.filedAt) }
            guard let latestNotice = (latestMaterialFirst ? notices.first(where: \.isMaterialListingNotice) : nil) ?? notices.first else { return nil }
            if let watched = listingWatch?.entry(for: listing) {
                for filing in recent where watched.filings.contains(where: { $0.namesSameDocument(as: filing) }) {
                    if latestNotice.isMaterialListingNotice, filing.filedAt < latestNotice.day { return latestNotice }
                    if let item = watched.verifiedEarningsRelease(for: filing, now: readAt),
                       let change = earningsChange(item, listing: listing, filing: filing, now: readAt) {
                        return change
                    }
                    let report = watched.verifiedStatementPreview(for: filing, now: readAt)
                    let note = watched.verifiedManagementNotes(for: filing, now: readAt).first
                    let amounts: [PortfolioChange.ReportedAmount] = (report?.headlineMetrics ?? []).compactMap { line in
                        guard let figures = line.amounts else { return nil }
                        return .init(id: line.id, label: line.displayLabel, currency: line.unit, current: figures.current, prior: figures.prior)
                    }
                    if !amounts.isEmpty || note != nil {
                        let periods = report.flatMap { report in
                            SECListingStatementReceipt.comparisonPeriod(filing.form).map {
                                PortfolioChange.Periods(kind: $0, currentEnd: report.periodEnd, priorEnd: report.previousEnd)
                            }
                        }
                        return PortfolioChange(source: .listing(listing, filing), issuer: listing.cik, day: filing.filedAt,
                                               amounts: amounts, managementNote: note, periods: periods)
                    }
                }
            }
            return latestNotice
        }
        let archived = archivedChanges(archive, listings: archiveListings, scope: scope, checked: listed, after: earliest, now: readAt)
        let exactChanges = reconcileEarnings(listingChanges + archived, now: readAt)
        if latestMaterialFirst {
            let candidates = watchChanges + exactChanges
            return latestSlots(checked: candidates, included: []).compactMap { slot in
                guard case .checked(let index) = slot else { return nil }
                return candidates[index]
            }
        }
        let exact = exactChanges.filter(\.isVerified).sorted { ($0.day, $0.id) > ($1.day, $1.id) }
        let latestExact = Dictionary(exactChanges.filter(\.isPriorityDisclosure).map { ($0.issuer, $0.day) },
                                     uniquingKeysWith: max)
        let verified = (watchChanges.filter(\.isVerified) + exact).filter { change in
            change.day >= (latestExact[change.issuer] ?? change.day)
        }
        let notices = (watchChanges + exactChanges).filter { !$0.isVerified }.sorted { ($0.day, $0.id) > ($1.day, $1.id) }
        var seen = Set<String>()
        return Array((verified + notices).filter { seen.insert($0.issuer).inserted }.prefix(limit))
    }

    private static func archivedChanges(_ archive: ListedEarningsArchiveReceipt?, listings: [SECListing], scope: PortfolioChangesScope,
                                        checked: [HeldSECFilingReceipt.Entry], after earliest: Date, now: Date) -> [PortfolioChange] {
        let eligible = Set(scope.listings.filter { scope.expectedIssuers[$0.id] != nil })
        return listings.flatMap { listing -> [PortfolioChange] in
            let held = HeldSECListing(symbol: listing.symbol, exchange: listing.exchange)
            guard eligible.contains(held), scope.expectedIssuers[held.id] == listing.cik else { return [] }
            if checked.first(where: { $0.requested == held })?.rejectsIssuer(listing.cik) == true { return [] }
            let retained = archive?.releases(for: listing, now: now) ?? []
            let bundled = IncludedListedEarnings.forListing(listing, now: now)
            return (retained + bundled).compactMap { item in
                guard let filed = OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true),
                      filed >= earliest, filed <= now, let day = item.filedDay else { return nil }
                let filing = SECListingDetailReceipt.Filing(form: item.form, accession: String(item.eventId.suffix(20)),
                                                          filedAt: day, documentUrl: item.sourceUrl,
                                                          noticeKind: .earningsRelease)
                return earningsChange(item, listing: listing, filing: filing, now: now)
            }
        }
    }

    /// Keep one exact release per listing and accession. Compare the current watch and both archives
    /// before promoting any figures. A disagreement keeps the filing link as the fallback.
    private static func reconcileEarnings(_ changes: [PortfolioChange], now: Date) -> [PortfolioChange] {
        let grouped = Dictionary(grouping: changes, by: \.id)
        var seen = Set<String>()
        return changes.compactMap { change in
            guard seen.insert(change.id).inserted, let group = grouped[change.id] else { return nil }
            let copies = group.compactMap { candidate in
                candidate.earningsRelease.flatMap { EarningsCalendarResult.from($0, now: now) }.map { (candidate, $0) }
            }
            guard !copies.isEmpty, case .listing(_, let first) = change.source else { return change }
            let sameDocument = group.allSatisfy { candidate in
                guard case .listing(_, let filing) = candidate.source else { return false }
                return first.namesSameDocument(as: filing)
            }
            if sameDocument, let reconciled = EarningsCalendarResult.reconcile(copies.map(\.1)),
               let matching = copies.first(where: { $0.1 == reconciled }) {
                return matching.0
            }
            return PortfolioChange(source: change.source, issuer: change.issuer, day: change.day, earningsWithheld: true)
        }
    }

    private static func earningsChange(_ item: OwnerFilingWatch.Item, listing: SECListing,
                                       filing: SECListingDetailReceipt.Filing, now: Date) -> PortfolioChange? {
        guard let result = EarningsCalendarResult.from(item, now: now), let revenue = result.revenue else { return nil }
        let currency = revenue.currency
        var amounts: [PortfolioChange.ReportedAmount] = [.init(id: "revenue", label: "Revenue", currency: currency,
            current: revenue.current.amountMillions * 1_000_000, prior: revenue.prior.amountMillions * 1_000_000)]
        if let eps = result.eps {
            amounts.append(.init(id: "diluted_eps", label: "GAAP diluted EPS", currency: currency,
                                 current: eps.current.amount, prior: eps.prior.amount))
        }
        return .init(source: .listing(listing, filing), issuer: listing.cik, day: filing.filedAt,
                     amounts: amounts, earningsExhibit: result.exhibit, earningsRelease: item,
                     periods: .init(kind: .quarterly, currentEnd: result.periodEnd, priorEnd: result.priorEnd))
    }
}
// END FOUNDATION PORTFOLIO CHANGES

// BEGIN FOUNDATION SHARED LINKED FILING SCOPE
/// Shares the filing scope between Portfolio and Updates for one private connection.
/// The snapshot holds account choices and SEC identities, without quantities, costs or balances.
@MainActor final class LinkedHoldingsFilingStore: ObservableObject {
    struct Read: Equatable {
        let session: UUID
        let combined: LinkedHoldingsFilingScope.Snapshot
        let accounts: [LinkedHoldingsFilingScope.Account]
    }

    private var retention = LinkedHoldingsFilingScope()
    @Published private var read: Read?

    func snapshot(in session: UUID) -> Read? { read?.session == session ? read : nil }

    func accept(_ receipt: BrokeragePortfolioReceipt, session: UUID, directory: [ResearchCompany]) {
        guard receipt.status != .unavailable else { return }
        if read?.session != session { retention = .init() }
        let combined = retention.update(receipt.accounts, directory: directory)
        let next = Read(session: session, combined: combined, accounts: retention.choices)
        if read != next { read = next }
    }

    func reset(for session: UUID) {
        guard read?.session != session else { return }
        read = nil
        retention = .init()
    }

    func discard(in session: UUID) {
        guard read?.session == session else { return }
        read = nil
        retention = .init()
    }
}
// END FOUNDATION SHARED LINKED FILING SCOPE

// BEGIN FOUNDATION PORTFOLIO FILING FOLLOW
/// Follow portfolio filings: the exact SEC listings behind the holdings in one `PortfolioChangesScope`, reviewed
/// before an explicit follow. Only public listing identities are involved: never an account ID, balance, cost or quantity.
enum PortfolioFilingFollow {
    /// How one held row resolved to an SEC listing.
    enum Lookup: Equatable {
        case identified(SECListing)
        /// No exact listing, more than one, or a different issuer than the holding carried.
        case unidentified
        /// This private desk has no route to identify it.
        case unsupported
        /// The check couldn't be read right now.
        case unchecked
    }

    enum Check: Equatable {
        case starting, current(Date), due(Date?), unavailable(Date?), unconfirmed(Date?)

        init(_ entry: SECListingWatchReceipt.Entry, now: Date) {
            let previous = entry.lastVerifiedCheck(at: now)
            switch entry.status {
            case .starting: self = .starting
            case .watching: self = entry.recentVerifiedCheck(at: now).map(Self.current) ?? .due(previous)
            case .unavailable: self = .unavailable(previous)
            case .unconfirmed: self = .unconfirmed(previous)
            }
        }

        var title: String {
            switch self {
            case .starting: "Awaiting first check"
            case .current: "Checked"
            case .due: "New check due"
            case .unavailable: "Latest check unavailable"
            case .unconfirmed: "Listing needs verification"
            }
        }

        var checkedAt: Date? {
            switch self {
            case .starting: nil
            case .current(let date): date
            case .due(let date), .unavailable(let date), .unconfirmed(let date): date
            }
        }

        var needsCheck: Bool {
            switch self {
            case .current, .starting: false
            case .due, .unavailable, .unconfirmed: true
            }
        }
    }

    struct Row: Identifiable, Equatable {
        let listing: SECListing
        let check: Check?
        var followed: Bool { check != nil }
        var id: String { listing.id }
    }

    struct Plan: Equatable {
        let rows: [Row]
        /// Distinct held rows in view, including any outside the scope.
        let holdings: Int
        let identified: Int
        let unidentified: Int
        let unsupported: Int
        let unchecked: Int
        /// Companies the whole watch already follows, and how many more fit.
        let watched: Int
        var room: Int { max(0, SECListingWatchReceipt.listingLimit - watched) }
        var followable: [Row] { rows.filter { !$0.followed } }
    }

    enum Failure: Equatable {
        case olderService, capacity, retry, mismatch, holdingsUnavailable

        var message: String {
            switch self {
            case .olderService: "This private desk can’t follow several companies at once yet. Follow each from its company page."
            case .capacity: "The desk’s follow limit (\(SECListingWatchReceipt.listingLimit)) has been reached. Unfollow a company in Updates, then try again."
            case .retry: "Kea couldn’t confirm the follow right now. Try again; companies already followed will be marked."
            case .mismatch: SECListingWatchError.mismatch.message
            case .holdingsUnavailable: "Kea couldn’t verify the linked holdings. Try again to check your selection."
            }
        }
    }

    /// A curated company: exactly one listing with its exact symbol and known CIK.
    static func curated(_ company: ResearchCompany, search: SECListingSearchReceipt?) -> Lookup {
        guard let search else { return .unsupported }
        guard search.status == .available else { return .unchecked }
        let exact = Set(search.listings.filter { $0.valid && $0.symbol == company.symbol && $0.cik == company.cik })
        guard exact.count == 1, let listing = exact.first else { return .unidentified }
        return .identified(listing)
    }

    /// A wider holding: its own available listing, matching the issuer the holding carried when known.
    static func listed(_ held: HeldSECListing, receipt: HeldSECFilingReceipt?, expectedIssuer: String?) -> Lookup {
        guard let receipt else { return .unsupported }
        let entries = receipt.results.filter { $0.requested == held }
        guard entries.count == 1, let entry = entries.first else { return .unchecked }
        switch entry.status {
        case .unavailable: return .unchecked
        case .unconfirmed: return .unidentified
        case .available:
            guard let listing = entry.listing, listing.valid, listing.exchange == held.exchange,
                  expectedIssuer.map({ $0 == listing.cik }) ?? true else { return .unidentified }
            return .identified(listing)
        }
    }

    /// An existing subscription can establish identity when the holding carries the exact expected issuer.
    static func existingFollow(_ held: HeldSECListing, expectedIssuer: String?, watch: SECListingWatchReceipt) -> SECListingWatchReceipt.Entry? {
        guard let expectedIssuer else { return nil }
        return held.exactListing(in: watch.results.map(\.listing).filter { $0.cik == expectedIssuer }).flatMap { watch.entry(for: $0) }
    }

    /// One row per exact ticker, CIK and venue, marked when the whole watch already follows it.
    static func plan(_ lookups: [Lookup], holdings: Int, watch: SECListingWatchReceipt, now: Date = .now) -> Plan {
        var seen = Set<String>()
        let listings = lookups.compactMap { lookup -> SECListing? in
            guard case .identified(let listing) = lookup else { return nil }
            return listing
        }
        let rows = listings.filter { seen.insert($0.id).inserted }
            .sorted { ($0.symbol, $0.id) < ($1.symbol, $1.id) }
            .map { listing in Row(listing: listing, check: watch.entry(for: listing).map { Check($0, now: now) }) }
        func count(_ kind: Lookup) -> Int { lookups.filter { $0 == kind }.count }
        return Plan(rows: rows, holdings: max(holdings, lookups.count), identified: listings.count,
                    unidentified: count(.unidentified), unsupported: count(.unsupported), unchecked: count(.unchecked),
                    watched: watch.results.count)
    }

    /// The explicit selection still to follow, in row order; nil when empty or beyond the remaining room.
    static func submission(_ selected: Set<String>, plan: Plan) -> [SECListing]? {
        let picks = plan.followable.filter { selected.contains($0.id) }.map(\.listing)
        guard !picks.isEmpty, picks.count <= plan.room else { return nil }
        return picks
    }

    /// Only offer bulk selection when all eligible rows fit. No stock is chosen on load.
    static func selectAll(in plan: Plan) -> Set<String>? {
        let ids = Set(plan.followable.map(\.id))
        return ids.count > 1 && ids.count <= plan.room ? ids : nil
    }

    static func selectUnmonitored(in plan: Plan, issuerWatch: OwnerFilingWatch?) -> Set<String>? {
        guard let issuerWatch else { return nil }
        let covered = Set(issuerWatch.issuers.map(\.cik))
        let eligible = plan.followable
        let ids = Set(eligible.filter { !covered.contains($0.listing.cik) }.map(\.id))
        // Keep the ordinary select-all action when all eligible holdings use the same path.
        guard !ids.isEmpty, ids.count < eligible.count, ids.count <= plan.room else { return nil }
        return ids
    }

    /// A receipt may include companies from other portfolios and listing variants of the same issuer.
    static func followedHoldings(companies: [ResearchCompany], listings: [HeldSECListing], expectedIssuers: [String: String],
                                 watch: SECListingWatchReceipt) -> [SECListingWatchReceipt.Entry] {
        let candidates = watch.results.map(\.listing)
        let curated = companies.compactMap { watch.entry(for: $0)?.listing }
        let wider = listings.compactMap { held in
            let issuer = expectedIssuers[held.id]
            return held.exactListing(in: candidates.filter { issuer == nil || $0.cik == issuer })
        }
        let ids = Set((curated + wider).map(\.id))
        return watch.results.filter { ids.contains($0.id) }
    }

    /// The issuer monitor works at CIK level, including multiple share classes of one held company.
    struct IssuerCoverage: Equatable {
        let scheduled: Int
        let current: Int
    }

    static func issuerCoverage(companies: [ResearchCompany], watch: OwnerFilingWatch?, now: Date = .now) -> IssuerCoverage {
        guard let watch else { return .init(scheduled: 0, current: 0) }
        let held = Set(companies.map(\.cik))
        let scheduled = watch.issuers.filter { held.contains($0.cik) }
        let current = scheduled.filter { watch.recentIssuerCheck($0.cik, at: now) != nil }.count
        return .init(scheduled: scheduled.count, current: current)
    }

    /// How much of the book could be identified, and why the rest isn't included.
    static func coverage(_ plan: Plan) -> [String] {
        func holdings(_ n: Int) -> String { n == 1 ? "1 holding" : "\(n) holdings" }
        var lines = ["Identified \(plan.identified) of \(holdings(plan.holdings)) as exact SEC listings."]
        let unmatched = plan.holdings - plan.identified - plan.unsupported - plan.unchecked
        if unmatched > 0 { lines.append("\(holdings(unmatched).capitalizedFirst) couldn’t be matched to one exact listing, so \(unmatched == 1 ? "it isn’t" : "they aren’t") included.") }
        if plan.unsupported > 0 { lines.append("\(holdings(plan.unsupported).capitalizedFirst) can’t be identified on this private desk yet.") }
        if plan.unchecked > 0 { lines.append("\(holdings(plan.unchecked).capitalizedFirst) couldn’t be checked right now. Try again to include \(plan.unchecked == 1 ? "it" : "them").") }
        return lines
    }

    static func room(_ plan: Plan) -> String {
        plan.room == 0 ? "The desk already follows the most companies it allows (\(SECListingWatchReceipt.listingLimit))."
                       : "Room for \(plan.room) more · \(plan.watched) of \(SECListingWatchReceipt.listingLimit) followed"
    }

    static func failure(_ error: Error) -> Failure {
        switch error as? SECListingWatchError {
        case .unsupported?: .olderService
        case .limitReached?: .capacity
        case .mismatch?: .mismatch
        default: .retry
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
// END FOUNDATION PORTFOLIO FILING FOLLOW

// BEGIN FOUNDATION LINKED CALENDAR SCOPE
extension EarningsCalendarLinkedScope {
    /// The selected linked accounts' holdings for the reporting calendar, bound with the same exact identity
    /// rules as Positions by stock. Unreadable and empty accounts are counted, never filled in.
    static func linked(_ accounts: [BrokeragePortfolioReceipt.Account], title: String, directory: [ResearchCompany],
                       wider: [SECListing] = []) -> Self {
        let readable = accounts.filter { $0.positions != nil && !BrokerageHoldingEstimate.needsReconnect($0) }
        let grouped = PositionsByStock.make(accounts: readable, directory: directory, mark: { _ in nil })
        let known = Array(Dictionary(wider.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values)
        var held: [ResearchCompany] = [], listings: [SECListing] = []
        for row in grouped.rows {
            switch row.instrument {
            case .company(let company): held.append(company)
            case .listing(let holding):
                if let exact = holding.exactListing(in: known) { listings.append(exact) }
            }
        }
        let heldSymbols = Set(held.map(\.symbol) + listings.map(\.symbol))
        let unbound = Set(readable.flatMap { $0.positions ?? [] }.map(\.ticker)).subtracting(heldSymbols).sorted()
        return .init(title: title, held: held, listings: listings, unbound: unbound, accounts: accounts.count,
                     unreadableAccounts: accounts.count - readable.count,
                     emptyAccounts: readable.filter { $0.positions?.isEmpty == true && $0.unsupportedPositions == 0 }.count)
    }
}
// END FOUNDATION LINKED CALENDAR SCOPE

// BEGIN FOUNDATION BROKERAGE CHOOSER
/// The first step of Connect a brokerage: the reader's three brokerages in priority order, then every other
/// supported brokerage through SnapTrade's own picker. Built on root's `BrokerageConnectionOptions`; nothing about
/// the reader's accounts or holdings is involved in choosing.
enum BrokerageChooser {
    static let priority: [BrokerageConnectionOptions.Broker] = [.robinhood, .schwab, .fidelity]

    struct Row: Identifiable {
        let broker: BrokerageConnectionOptions.Broker
        let title: String
        let available: Bool
        /// Why the row can't be chosen, or a known freshness caveat.
        let note: String?
        var id: String { title }
    }

    static func title(_ broker: BrokerageConnectionOptions.Broker) -> String {
        if broker == .robinhood { return "Robinhood" }
        if broker == .schwab { return "Charles Schwab" }
        return "Fidelity"
    }

    /// The three rows. A documented integration doesn't make a broker available: only `allowed` does.
    static func rows(_ options: BrokerageConnectionOptions?) -> [Row] {
        priority.map { broker in
            let open = options.map { $0.status == .available && $0.allowed.contains(broker) } ?? false
            let note: String?
            if options?.status == .available && !open {
                note = "Not available for this account configuration."
            } else if broker == .fidelity {
                note = "Fidelity holdings can be up to one day behind."
            } else {
                note = nil
            }
            return Row(broker: broker, title: title(broker), available: open, note: note)
        }
    }

    /// The desk-level status line, or nil when the options were read and are usable.
    static func status(_ options: BrokerageConnectionOptions?, readFailed: Bool) -> String? {
        if readFailed { return "Kea couldn’t read which brokerages are available. Try again." }
        guard let options else { return "This private desk can’t list brokerages yet. Use See all supported brokerages." }
        switch options.status {
        case .available: return options.allowed.isEmpty ? "None of these three brokerages is available for this account configuration." : nil
        case .notConfigured: return "Brokerage access hasn’t been set up on this private desk."
        case .unavailable: return "SnapTrade couldn’t report which brokerages are available right now. Try again."
        }
    }

    /// See all supported brokerages keeps the existing SnapTrade picker (`broker: nil`), except on an unconfigured desk.
    static func canSeeAll(_ options: BrokerageConnectionOptions?) -> Bool { options?.status != .notConfigured }
    static func canRetry(_ options: BrokerageConnectionOptions?, readFailed: Bool) -> Bool { readFailed || options?.status == .unavailable }
}
// END FOUNDATION BROKERAGE CHOOSER

// MARK: - Portfolio changes and filing-follow views
/// "What changed" for the holdings in view: up to three disclosures, one per issuer. It reads the private
/// filing watch and exact held-listing filings for this session and scope when the Portfolio root is on
/// screen, then at most every two minutes, on its own schedule apart from price polling.
struct PortfolioChangesSection: View {
    let scope: PortfolioChangesScope
    var unreadableAccounts = 0
    var lastReadAccounts = 0
    var origin: AppTab = .portfolio
    var linkedDigest: PortfolioDigestScope? = nil
    var followEntry: PortfolioFilingFollowEntry? = nil
    var openHolding: ((String) -> Void)? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @State private var result: (key: Key, changes: [PortfolioChange], checkedThrough: Date?, checkingWider: Bool,
                                showingEarlierMonitor: Bool, rejectedHoldings: Set<String>, missingSymbols: [String])?
    @State private var includedResult: (request: IncludedRequest, entries: [InvestorDigest.Entry])?
    @State private var policy = TodayFilingReadPolicy()
    @State private var showOtherFilings = false
    @State private var refreshAttempt = 0
    @State private var handledRefresh = 0
    @State private var activeRead: UUID?
    @State private var resolvedReads: ResolvedReads?

    private struct Key: Equatable, Hashable {
        let session: UUID
        let scope: PortfolioChangesScope
    }

    private struct Trigger: Equatable, Hashable {
        let key: Key
        let visible: Bool
        let attempt: Int
    }

    private struct ResolvedReads {
        let key: Key
        let holdings: PortfolioChangesScope
        let listed: [HeldSECFilingReceipt.Entry]
        let archiveListings: [SECListing]
        let issuerWasRead: Bool
        let displayedIssuer: OwnerFilingWatch?
    }

    private var newerVisibleIssuer: OwnerFilingWatch? {
        guard visible, owner.isConnected, activeRead == nil, let resolvedReads, resolvedReads.key == key,
              let latest = owner.currentFilingWatch, latest != resolvedReads.displayedIssuer else { return nil }
        return latest
    }

    private struct IncludedRequest: Equatable {
        let key: Key
        let companies: [ResearchCompany]
        let listings: [SECListing]
        let newestFirst: Bool
        let day: String

        nonisolated func entries(now: Date) -> [InvestorDigest.Entry] {
            let curated = companies.compactMap { company in
                IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik)
            }
            let entries = InvestorDigest.recentIncluded(companies: companies, listings: listings + curated, now: now)
            if newestFirst { return entries.filter { $0.figures != nil || $0.priority <= 2 } }
            return PortfolioChanges.includedPreview(entries.map { ($0.company.cik, $0.figures != nil, $0.priority) })
                .map { entries[$0] }
        }
    }

    private var key: Key { .init(session: owner.sessionID, scope: scope) }
    private var visible: Bool { router.tab == origin && router.currentRoute(in: origin) == nil && scenePhase == .active }
    private var linkedFilingsNewestFirst: Bool { linkedDigest != nil || origin == .updates }
    private var collapsesOlderFilings: Bool { origin == .portfolio && linkedDigest != nil }
    private func includedListings(in holdings: PortfolioChangesScope) -> [SECListing] {
        holdings.listings.compactMap { holding in
            guard let cik = holdings.expectedIssuers[holding.id] else { return nil }
            return IncludedReportedScreens.exactListings(symbol: holding.symbol).first {
                $0.exchange == holding.exchange && $0.cik == cik
            }
        }
    }

    private var verifiedIncludedListings: [SECListing] {
        let listings = includedListings(in: scope)
        guard owner.isConnected, let result, result.key == key else { return listings }
        return listings.filter {
            !result.rejectedHoldings.contains(HeldSECListing(symbol: $0.symbol, exchange: $0.exchange).id)
        }
    }

    private var verifiedCompanies: [ResearchCompany] {
        guard owner.isConnected, let result, result.key == key, !result.rejectedHoldings.isEmpty else { return scope.companies }
        return scope.companies.filter { company in
            PortfolioChanges.exactHolding(company).map { !result.rejectedHoldings.contains($0.id) } ?? true
        }
    }

    private var newsSymbols: Set<String> {
        let checkedListings: [String]
        if let result, result.key == key {
            checkedListings = result.changes.compactMap { change in
                if case .listing(let listing, _) = change.source { return listing.symbol }
                return nil
            }
        } else {
            checkedListings = []
        }
        return Set(verifiedCompanies.map(\.symbol) + verifiedIncludedListings.map(\.symbol) + checkedListings)
    }

    private var transactionIssuers: Set<String> {
        var issuers = Set(verifiedCompanies.map(\.cik) + verifiedIncludedListings.map(\.cik))
        if let result, result.key == key {
            issuers.formUnion(result.changes.compactMap { change in
                if case .listing(let listing, _) = change.source { return listing.cik }
                return nil
            })
        }
        return issuers
    }

    var body: some View {
        let now = Date.now
        let preview = IncludedRequest(key: key, companies: verifiedCompanies, listings: verifiedIncludedListings,
                                      newestFirst: linkedFilingsNewestFirst, day: InvestorDigest.day(now))
        let transactions = CorporateTransaction.recent(in: transactionIssuers)
        let current = owner.isConnected ? result.flatMap { $0.key == key ? $0 : nil } : nil
        let checked = current?.changes ?? []
        let withheldEvents = Set(checked.filter(\.earningsWithheld).map(\.eventID))
        let archived = includedResult.flatMap { $0.request == preview ? $0.entries : nil }
        let included = (archived ?? []).filter { !withheldEvents.contains($0.id) }
        let slots = if linkedFilingsNewestFirst {
            PortfolioChanges.latestSlots(checked: checked, included: included.map { ($0.company.cik, $0.day, $0.figures != nil) })
        } else {
            PortfolioChanges.previewSlots(checked: checked, includedIssuers: included.map(\.company.cik))
        }
        VStack(alignment: .leading, spacing: 8) {
            if let linkedDigest, !scope.isEmpty {
                if origin == .updates {
                    digestLink(linkedDigest)
                } else {
                    linkedHeader(linkedDigest)
                }
                if let followEntry {
                    followEntry
                    Hairline()
                }
            }
            if !owner.isConnected, !scope.isEmpty {
                if !included.isEmpty || !transactions.isEmpty {
                    if linkedDigest == nil { SectionHeader(title: "What changed", detail: "Recent reports from Kea’s included SEC archive.") }
                    CorporateTransactionEntry(issuers: transactionIssuers)
                    previewRows(slots, checked: checked, included: included)
                } else if archived == nil && (!preview.companies.isEmpty || !preview.listings.isEmpty) {
                    ProgressView("Reading included filings").font(.kea(.footnote))
                }
            } else if owner.isConnected, !scope.isEmpty, visible || current != nil {
                if origin == .portfolio, linkedDigest == nil { SectionHeader(title: "What changed") }
                CorporateTransactionEntry(issuers: transactionIssuers)
                if let result = current {
                    if slots.isEmpty && !result.checkingWider {
                        Text(result.checkedThrough == nil || unreadableAccounts > 0 ? "Complete filing coverage is unavailable."
                                                                                     : "No recent filings from these holdings.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("portfolio.changes.quiet")
                    } else {
                        previewRows(slots, checked: checked, included: included)
                    }
                    let excludedAccounts = unreadableAccounts - lastReadAccounts
                    if excludedAccounts > 0 {
                        Text(excludedAccounts == 1 ? "Holdings from one account are unavailable."
                                                   : "Holdings from \(excludedAccounts) accounts are unavailable.")
                            .font(.kea(.caption)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                    }
                    if result.checkingWider {
                        ProgressView("Checking holdings filings").font(.kea(.caption))
                            .accessibilityIdentifier("portfolio.changes.checking")
                    } else {
                        coverageDetails(result.checkedThrough, missing: result.missingSymbols, earlierMonitor: result.showingEarlierMonitor)
                    }
                } else {
                    previewRows(slots, checked: checked, included: included)
                    ProgressView("Reading holdings filings").font(.kea(.footnote))
                }
            }
            RecentIssuerNews(symbols: newsSymbols, detail: "From issuers in this portfolio", issuers: transactionIssuers,
                             excludingTransactions: Set(transactions.map(\.id)), collapsedByDefault: collapsesOlderFilings)
                .accessibilityIdentifier("portfolio.includedHeadlines")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("portfolio.changes")
        .task(id: visible ? preview : nil) {
            guard visible, includedResult?.request != preview else { return }
            guard !preview.companies.isEmpty || !preview.listings.isEmpty else { return }
            let work = Task.detached(priority: .userInitiated) { preview.entries(now: now) }
            let entries = await work.value
            guard !Task.isCancelled else { return }
            includedResult = (preview, entries)
        }
        .task(id: Trigger(key: key, visible: visible && owner.isConnected, attempt: refreshAttempt)) {
            let requested = key
            guard visible, owner.isConnected, !scope.isEmpty else { return }
            let explicit = refreshAttempt != handledRefresh
            handledRefresh = refreshAttempt
            await read(explicit: explicit)
            while !Task.isCancelled, requested == key, visible, owner.isConnected, !scope.isEmpty {
                let delay = policy.delay(session: requested.session, now: .now)
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
                await read()
            }
        }
        .task(id: newerVisibleIssuer) {
            guard newerVisibleIssuer != nil, let resolvedReads else { return }
            await showResolvedFilings(resolvedReads, readID: nil)
        }
        .onChange(of: owner.sessionID) { _, _ in resolvedReads = nil }
    }

    @ViewBuilder private func coverageDetails(_ checked: Date?, missing: [String], earlierMonitor: Bool) -> some View {
        if earlierMonitor {
            Text("The filing monitor couldn’t refresh. Showing earlier verified filings.")
                .font(.kea(.caption)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("portfolio.changes.earlierMonitor")
        }
        if let checked, unreadableAccounts == 0 {
            Text("SEC coverage checked through \(checked.formatted(date: .abbreviated, time: .shortened))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("portfolio.changes.checkedThrough")
        } else if !missing.isEmpty {
            let names = missing.prefix(5).joined(separator: ", ") + (missing.count > 5 ? " and \(missing.count - 5) more" : "")
            Text("Filing checks couldn’t be verified for \(names).")
                .font(.kea(.caption)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("portfolio.changes.incomplete")
        }
        if !missing.isEmpty || earlierMonitor {
            Button(activeRead == nil ? "Retry filing checks" : "Checking filings…") { refreshAttempt += 1 }
                .buttonStyle(SecondaryButtonStyle()).disabled(activeRead != nil)
                .accessibilityIdentifier("portfolio.changes.retry")
        }
    }

    private func linkedHeader(_ digest: PortfolioDigestScope) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                SectionHeader(title: "What changed")
                Spacer(minLength: 8)
                digestLink(digest).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "What changed")
                digestLink(digest)
            }
        }
    }

    private func digestLink(_ digest: PortfolioDigestScope) -> some View {
        NavigationLink {
            InvestorDigestView(portfolio: digest, openHolding: openHolding, origin: origin)
        } label: {
            Label("Portfolio updates", systemImage: "arrow.right")
                .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("brokerage.updates")
    }

    @ViewBuilder private func previewRows(_ slots: [PortfolioChanges.PreviewSlot], checked: [PortfolioChange],
                                          included: [InvestorDigest.Entry]) -> some View {
        if let first = slots.first {
            preview(first, checked: checked, included: included, featured: true)
            let others = slots.dropFirst().map { slot -> (String, PortfolioChanges.PreviewSlot) in
                switch slot {
                case .checked(let index): (checked[index].id, slot)
                case .included(let index): (included[index].id, slot)
                }
            }
            if collapsesOlderFilings, !others.isEmpty {
                DisclosureGroup("More filing updates (\(others.count))", isExpanded: $showOtherFilings) {
                    ForEach(others, id: \.0) { preview($0.1, checked: checked, included: included, featured: false) }
                }
                .font(.kea(.footnote, weight: .semibold)).accessibilityIdentifier("portfolio.changes.more")
            } else {
                ForEach(others, id: \.0) { preview($0.1, checked: checked, included: included, featured: false) }
            }
        }
    }

    @ViewBuilder private func preview(_ slot: PortfolioChanges.PreviewSlot, checked: [PortfolioChange],
                                      included: [InvestorDigest.Entry], featured: Bool) -> some View {
        switch slot {
        case .checked(let index): row(checked[index], compact: !featured)
        case .included(let index): includedRow(included[index], featured: featured)
        }
    }

    private func includedRow(_ entry: InvestorDigest.Entry, featured: Bool) -> some View {
        let listing = verifiedIncludedListings.first { $0.symbol == entry.company.symbol && $0.cik == entry.company.cik }
        let destination = listing.map(Route.includedSECListing) ?? .company(entry.company.symbol)
        return VStack(alignment: .leading, spacing: 5) {
            NavigationLink(value: destination) {
                HStack {
                    Text("\(entry.company.symbol) · \(entry.title)")
                        .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("portfolio.includedChange.company.\(entry.company.symbol)")
            Text("Included SEC report · Filed \(ResearchDate.display(entry.day))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let figures = entry.figures {
                if let line = figures.lines.first {
                    Text(line.label).font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    reportedAmount(line.current, change: line.change, movement: line.movement, featured: featured, amountMove: line.amountMove)
                }
                if let eps = figures.lines.first(where: { $0.label == "GAAP diluted EPS" }) {
                    Text("\(eps.label) · \(eps.current)")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).monospacedDigit()
                }
                Text(figures.period).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if entry.figures?.isEarningsExhibit == true {
                if let listing, let release = IncludedListedEarnings.forListing(listing, now: .now).first(where: { $0.eventId == entry.id }) {
                    quarterButton(listing, release)
                } else if IssuerEarningsRelease.supports(entry.company),
                          IncludedFinancialHistory.recent(for: entry.company)?.earningsReleases?.contains(where: { $0.eventId == entry.id }) == true {
                    quarterButton(entry.company.symbol) {
                        EarningsDocumentReader(company: entry.company, openingReleaseID: entry.id, embedded: true)
                    }
                }
            }
            if let source = entry.source {
                CompactSECFilingLink(title: "Original SEC report", url: source)
                    .accessibilityIdentifier("portfolio.includedChange.source.\(entry.company.symbol)")
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background { FilingPreviewSurface(featured: featured, color: Palette.raised) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("portfolio.includedChange.\(entry.company.symbol)")
    }

    @ViewBuilder private func row(_ change: PortfolioChange, compact: Bool) -> some View {
        let featured = !compact && change.isVerified
        switch change.source {
        case .watch(let filing):
            VStack(alignment: .leading, spacing: 4) {
                TodayFilingCard(filing: filing, briefTitle: nil, notRefreshed: false, compact: compact,
                                eyebrow: change.isVerified ? "Reported change" : "Holding filing",
                                featured: featured) {
                    if linkedFilingsNewestFirst,
                       let listing = IncludedReportedScreens.comparisonListing(symbol: filing.company.symbol, cik: filing.company.cik),
                       let report = FilingAlert.periodicReport(for: filing.item, listing: listing) {
                        router.push(.listedFilingNotice(report), in: origin)
                    } else {
                        router.push(.filingUpdate(symbol: filing.item.symbol, eventID: filing.item.id, original: filing.original), in: origin)
                    }
                }
                if case .quarter? = filing.figure, IssuerEarningsRelease.supports(filing.company) {
                    quarterButton(filing.company.symbol) {
                        EarningsDocumentReader(company: filing.company, openingReleaseID: filing.item.eventId,
                                               embedded: true, retainedIssuerReleases: [filing.item])
                    }
                }
            }
        case .listing(let listing, let filing):
            let report = FilingAlert.ListedReport(listing: listing, accession: filing.accession, form: filing.form,
                                                  filedAt: filing.filedAt, documentURL: filing.documentUrl)
            let opensFiling = change.isMaterialListingNotice && !change.isVerified && !change.earningsWithheld && report.canOpen
            VStack(alignment: .leading, spacing: 3) {
                if !compact {
                    Text(featured ? "Reported change" : "Holding filing").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                }
                Button {
                    router.push(linkedFilingsNewestFirst && opensFiling ? .listedFilingNotice(report) : .secListing(listing), in: origin)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(listing.name) \(SECListingWatchText.label(filing).lowercased())")
                                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text("\(listing.symbol) · \(listing.exchange) · Form \(filing.form) · Filed \(ResearchDate.display(filing.filedAt))")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                    }
                    .multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("portfolio.change.company.\(listing.id)")
                if let periods = change.periods {
                    let label = periods.kind == .quarterly ? "Quarter ended" : "Fiscal year ended"
                    Text("\(label) \(ResearchDate.display(periods.currentEnd)) · Prior year ended \(ResearchDate.display(periods.priorEnd))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("portfolio.change.periods.\(listing.id)")
                }
                if change.earningsWithheld {
                    Text("Available records disagree on this release. Check the original SEC filing for the figures.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                        .accessibilityIdentifier("portfolio.change.disagreement.\(listing.id)")
                }
                ForEach(change.amounts) { amount in
                    let primary = featured && amount.id == change.amounts.first?.id
                    let perShare = amount.id == "diluted_eps"
                    let value = perShare ? DigestReportedFigures.perShare(amount.current, currency: amount.currency, locale: .current)
                        : ReportedAmountText.compact(amount.current, currency: amount.currency, locale: .current)
                    let prior = perShare ? DigestReportedFigures.perShare(amount.prior, currency: amount.currency, locale: .current)
                        : ReportedAmountText.compact(amount.prior, currency: amount.currency, locale: .current)
                    let difference = amount.current - amount.prior
                    let percent = ChangeMagnitude.relativePercent(change: difference, baseline: amount.prior)
                    let changeText = percent.map { DigestReportedFigures.percentText($0, locale: .current) + " year over year" }
                    let moneyChange = DigestReportedFigures.signedAmount(difference, currency: amount.currency, perShare: perShare)
                    Text(amount.label).font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    reportedAmount(value, change: changeText, movement: percent.map { .percent($0) }, featured: primary, amountMove: moneyChange)
                    Text("\(prior) a year earlier").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                if let note = change.managementNote { FilingManagementExcerpt(note: note) }
                if let exhibit = change.earningsExhibit {
                    if let release = change.earningsRelease { quarterButton(listing, release) }
                    CompactSECFilingLink(title: "Original SEC earnings exhibit", url: exhibit)
                        .accessibilityIdentifier("portfolio.checkedEarnings.\(listing.symbol)")
                } else if change.isVerified {
                    NavigationLink {
                        SECListingStatementView(listing: listing, filing: filing)
                    } label: {
                        Text("Read what changed").font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("portfolio.change.statement.\(listing.id)")
                } else if opensFiling && !linkedFilingsNewestFirst {
                    Button("Read filing update") { router.push(.listedFilingNotice(report), in: origin) }
                        .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                        .accessibilityIdentifier("portfolio.change.readFiling.\(listing.id)")
                }
                if let url = listing.originalURL(filing.documentUrl, accession: filing.accession) {
                    CompactSECFilingLink(title: "Original \(filing.form)", url: url)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background { FilingPreviewSurface(featured: featured, color: Palette.raised) }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func reportedAmount(_ value: String, change: String?, movement: DigestReportedFigures.Line.Movement?,
                                             featured: Bool, amountMove: DigestReportedFigures.AmountMove? = nil) -> some View {
        let amount = Text(value).font(featured ? .display(size: 34, weight: .light) : .kea(.subheadline, weight: .semibold))
            .monospacedDigit()
        if let amountMove {
            let percent: Decimal? = if case .percent(let rate)? = movement { rate } else { nil }
            let badge = KeaChangePill(change: amountMove.value, text: amountMove.text, measure: .amount,
                                      percentText: change.flatMap(UpdatesWhy.pill)?.text, relativePercent: percent)
            filedAmountLayout(amount) {
                HStack(spacing: 5) {
                    badge
                    Text("YoY").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                .accessibilityElement(children: .combine)
            }
        } else if case .percent(let percent)? = movement, let change, let pill = UpdatesWhy.pill(change) {
            let delta = HStack(spacing: 5) {
                KeaChangePill(change: percent, text: pill.text)
                Text("YoY").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(change)
            filedAmountLayout(amount) { delta }
        } else {
            amount
            if let change { Text(change).font(.kea(.footnote)).foregroundStyle(movement?.tint ?? Palette.muted) }
        }
    }

    private func filedAmountLayout<Amount: View, Change: View>(_ amount: Amount, @ViewBuilder change: () -> Change) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                amount.fixedSize(horizontal: true, vertical: false)
                change()
            }
            VStack(alignment: .leading, spacing: 4) {
                amount
                change()
            }
        }
    }

    private func quarterButton(_ listing: SECListing, _ release: OwnerFilingWatch.Item) -> some View {
        quarterButton(listing.symbol) {
            ListedEarningsHistoryReader(listing: listing, openingReleaseID: release.eventId,
                                       retainedReleases: [release], embedded: true)
        }
    }

    private func quarterButton<Destination: View>(_ symbol: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            Label("Read this quarter", systemImage: "chart.bar.xaxis")
                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }
        .buttonStyle(SecondaryButtonStyle())
        .accessibilityIdentifier("portfolio.change.quarter.\(symbol)")
    }

    @MainActor private func showPreviouslyVerifiedFilings(for requested: Key, readID: UUID) async {
        let watch = owner.currentFilingWatch
        let listingWatch = owner.currentListingWatch
        let archive = owner.currentListedEarningsArchive
        let at = Date.now
        let holdings = PortfolioChanges.addingUncoveredDirectoryListings(requested.scope, watch: watch,
                                                                       listingWatch: listingWatch, now: at)
        let retained = owner.retainedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers)
        let rejected = owner.rejectedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers)
        guard watch != nil || listingWatch != nil || archive != nil || !retained.isEmpty || !rejected.isEmpty else { return }
        let archiveListings = includedListings(in: holdings).filter(IncludedListedEarnings.supports)
        let directory = owner.companies
        let newestFirst = linkedFilingsNewestFirst
        let changes = await Task.detached(priority: .userInitiated) {
            PortfolioChanges.select(watch: watch, directory: directory, scope: holdings, listed: rejected,
                                    listingWatch: listingWatch, retained: retained, archive: archive,
                                    archiveListings: archiveListings, session: requested.session, readAt: at,
                                    latestMaterialFirst: newestFirst)
        }.value
        let rejectedIDs = Set(rejected.map(\.id))
        guard !Task.isCancelled, owner.isConnected, requested == key, activeRead == readID,
              !changes.isEmpty || !rejectedIDs.isEmpty,
              rejectedIDs == Set(owner.rejectedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers).map(\.id))
        else { return }
        // The first rows may come from checked records, but the fresh coverage date waits for the new read.
        result = (requested, changes, nil, true, false, rejectedIDs, [])
    }

    /// Only while the originating tab root is visible and connected; a new session or scope always reads once.
    @MainActor private func read(explicit: Bool = false) async {
        let requested = key
        guard !Task.isCancelled, visible, owner.isConnected, !scope.isEmpty else { return }
        let newScope = result?.key != requested
        guard newScope || result?.checkingWider == true
                || policy.shouldRead(visible: true, connected: true, session: requested.session, now: Date(), explicit: explicit) else { return }
        let readID = UUID()
        activeRead = readID
        defer { if activeRead == readID { activeRead = nil } }
        policy.began(session: requested.session, at: Date())
        async let companyRead: OwnerFilingWatch? = requested.scope.companies.isEmpty ? nil : try? owner.readFilingWatch()
        async let followedRead: SECListingWatchReceipt? = owner.listingWatchUnsupported ? nil : try? owner.readListingWatch()
        if newScope { await showPreviouslyVerifiedFilings(for: requested, readID: readID) }
        _ = await followedRead
        let listingWatch = owner.currentListingWatch
        let freshWatch = await companyRead
        guard !Task.isCancelled, owner.isConnected, requested == key else { return }
        let watch = freshWatch ?? owner.currentFilingWatch
        let holdings = PortfolioChanges.addingUncoveredDirectoryListings(requested.scope, watch: freshWatch,
                                                                       listingWatch: listingWatch, now: .now)
        let archiveListings = includedListings(in: holdings).filter(IncludedListedEarnings.supports)
        async let archiveRead: ListedEarningsArchiveReceipt? = archiveListings.isEmpty ? nil : try? owner.readListedEarningsArchive()
        let earlierRejections = owner.rejectedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers)
        let remaining = PortfolioChanges.holdingsNeedingLookup(holdings, listingWatch: listingWatch, now: .now,
                                                              rechecking: Set(earlierRejections.map(\.id)))
        if newScope, !remaining.isEmpty || !archiveListings.isEmpty {
            let changes = PortfolioChanges.select(watch: watch, directory: owner.companies, scope: holdings,
                                                  listed: earlierRejections, listingWatch: listingWatch,
                                                  archive: owner.currentListedEarningsArchive, archiveListings: archiveListings,
                                                  session: requested.session, readAt: .now,
                                                  latestMaterialFirst: linkedFilingsNewestFirst)
            if !changes.isEmpty || !earlierRejections.isEmpty {
                result = (requested, changes, nil, true, false, Set(earlierRejections.map(\.id)), [])
            }
        }
        var listed: [HeldSECFilingReceipt.Entry] = []
        for batch in LinkedAccountPricing.batches(remaining) {
            do {
                if let receipt = try await owner.readHeldSECFilings(batch) { listed += receipt.results }
            } catch is CancellationError {
                return
            } catch { }
        }
        let freshArchive = await archiveRead
        guard !Task.isCancelled, owner.isConnected, requested == key else { return }
        await showResolvedFilings(.init(key: requested, holdings: holdings, listed: listed, archiveListings: archiveListings,
                                        issuerWasRead: freshWatch != nil, displayedIssuer: owner.currentFilingWatch),
                                  readID: readID, freshArchive: freshArchive)
    }

    /// An issuer receipt already verified elsewhere can update the open feed without another holdings lookup.
    @MainActor private func showResolvedFilings(_ reads: ResolvedReads, readID: UUID?,
                                              freshArchive: ListedEarningsArchiveReceipt? = nil) async {
        let requested = reads.key
        let holdings = reads.holdings
        let directory = owner.companies
        let newestFirst = linkedFilingsNewestFirst
        // A follow change or newer monitor read can arrive while a projection is being prepared.
        while !Task.isCancelled, visible, owner.isConnected, requested == key, activeRead == readID {
            let latestWatch = owner.currentListingWatch
            let currentWatch = owner.currentFilingWatch
            let issuerWasRead = reads.issuerWasRead || (currentWatch != nil && currentWatch != reads.displayedIssuer)
            let listingReadID = owner.listingWatchState?.readID
            let archive = freshArchive ?? owner.currentListedEarningsArchive
            let at = Date.now
            let retained = owner.retainedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers)
            let rejected = owner.rejectedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers)
            let rejectedIDs = Set(rejected.map(\.id))
            let listingReads = rejected + reads.listed.filter { !rejectedIDs.contains($0.id) }
            let (changes, coverage) = await Task.detached(priority: .userInitiated) {
                let changes = PortfolioChanges.select(watch: currentWatch, directory: directory, scope: holdings,
                                                      listed: listingReads, listingWatch: latestWatch, retained: retained, archive: archive,
                                                      archiveListings: reads.archiveListings, session: requested.session, readAt: at,
                                                      latestMaterialFirst: newestFirst)
                let coverage = PortfolioChanges.filingCoverage(watch: issuerWasRead ? currentWatch : nil, scope: holdings,
                                                               listed: listingReads, listingWatch: latestWatch, now: at)
                return (changes, coverage)
            }.value
            guard !Task.isCancelled, visible, owner.isConnected, requested == key, activeRead == readID else { return }
            guard owner.currentFilingWatch == currentWatch, owner.listingWatchState?.readID == listingReadID,
                  Set(owner.rejectedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers).map(\.id)) == rejectedIDs
            else { continue }
            let showingEarlierMonitor = !issuerWasRead && changes.contains {
                if case .watch = $0.source { return true }
                return false
            }
            result = (requested, changes, coverage.checkedThrough, false, showingEarlierMonitor, rejectedIDs, coverage.missingSymbols)
            resolvedReads = .init(key: requested, holdings: holdings, listed: reads.listed, archiveListings: reads.archiveListings,
                                  issuerWasRead: issuerWasRead, displayedIssuer: currentWatch)
            return
        }
    }
}

/// Follow portfolio filings, beside Portfolio updates: the exact listed stocks in this scope, reviewed in a picker
/// and followed only on an explicit choice. A private session switch closes the picker and drops its selection.
enum LinkedFilingFollowScope: Equatable {
    case accounts(Set<String>)
    case position(PortfolioDigestScope.LinkedPosition)

    enum Verification { case current, changed, unavailable }

    func verify(_ receipt: BrokeragePortfolioReceipt?, scope: PortfolioChangesScope, directory: [ResearchCompany],
                session: UUID) -> Verification {
        guard let receipt, receipt.status != .unavailable else { return .unavailable }
        guard receipt.status == .available else { return .changed }
        switch self {
        case .accounts(let ids):
            let accounts = receipt.accounts.filter { ids.contains($0.id) }
            guard !ids.isEmpty, accounts.count == ids.count else { return .changed }
            guard accounts.allSatisfy(LinkedHoldingsFilingScope.canReadHoldings) else { return .unavailable }
            return PortfolioChangesScope.linked(accounts, directory: directory) == scope ? .current : .changed
        case .position(let position):
            switch position.read(receipt, previous: .init(), session: session) {
            case .verified(_, _, retained: false): return .current
            case .removed: return .changed
            case .verified, .unavailable: return .unavailable
            }
        }
    }
}

/// Row that opens the sheet for following filings of held companies.
struct PortfolioFilingFollowEntry: View {
    let scope: PortfolioChangesScope
    /// Distinct held rows in view, so coverage can say how many were identified.
    let holdings: Int
    var symbol: String? = nil
    var portfolioName: String? = nil
    var linkedHoldings: LinkedFilingFollowScope? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var presented = false

    var body: some View {
        if owner.isConnected, !scope.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                if owner.listingWatchUnsupported {
                    if let issuerCoverageLabel {
                        Text(issuerCoverageLabel).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                    Text("Following individual listings is unavailable on this connection.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                } else if let symbol {
                    NavigationLink {
                        PortfolioFilingFollowSheet(scope: scope, holdings: holdings, symbol: symbol, linkedHoldings: linkedHoldings)
                    } label: { row("Follow \(symbol) filings") }
                        .buttonStyle(RowPressStyle())
                        .accessibilityIdentifier("portfolio.holding.followFilings.\(symbol)")
                } else {
                    Button { presented = true } label: { row("Follow portfolio filings") }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("portfolio.followFilings")
                }
            }
            .padding(.vertical, 5)
            .sheet(isPresented: $presented) {
                PortfolioFilingFollowSheet(scope: scope, holdings: holdings, portfolioName: portfolioName,
                                           linkedHoldings: linkedHoldings).id(owner.sessionID)
            }
            .onChange(of: owner.sessionID) { presented = false }
            .onChange(of: scope) { presented = false }
            .onChange(of: linkedHoldings) { presented = false }
        }
    }

    private func row(_ title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "bell").font(.kea(.subheadline, weight: .semibold))
                .foregroundStyle(Palette.focus).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.kea(.subheadline, weight: .semibold))
                Text(coverage).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold))
                .foregroundStyle(Palette.muted).accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private var coverage: String {
        guard let watch = owner.currentListingWatch else {
            return issuerCoverageLabel ?? (symbol == nil ? "Choose holdings for automatic SEC filing checks." : "Automatic SEC filing checks")
        }
        if symbol != nil {
            let knownCompanies = scope.companies.compactMap { company in
                IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik).flatMap { watch.entry(for: $0) }
            }
            let knownHoldings = scope.listings.compactMap { holding in
                PortfolioFilingFollow.existingFollow(holding, expectedIssuer: scope.expectedIssuers[holding.id], watch: watch)
            }
            guard let entry = (knownCompanies + knownHoldings).first else {
                return issuerCoverageLabel ?? "Automatic SEC filing checks"
            }
            return "Following · \(PortfolioFilingFollow.Check(entry, now: .now).title)"
        }
        let followed = PortfolioFilingFollow.followedHoldings(companies: scope.companies, listings: scope.listings,
                                                            expectedIssuers: scope.expectedIssuers, watch: watch)
        guard !followed.isEmpty else {
            return issuerCoverageLabel ?? "No holdings followed for automatic SEC filings."
        }
        let checks = followed.map { PortfolioFilingFollow.Check($0, now: .now) }
        let waiting = checks.filter { $0 == .starting }.count
        let issues = checks.filter(\.needsCheck).count
        var parts = [followed.count == 1 ? "1 held stock followed" : "\(followed.count) held stocks followed"]
        if waiting > 0 { parts.append("\(waiting) awaiting the first check") }
        if issues > 0 { parts.append("\(issues) need a new verified check") }
        if let issuerCoverageLabel { parts.append(issuerCoverageLabel) }
        return parts.joined(separator: " · ")
    }

    private var issuerCoverageLabel: String? {
        let coverage = PortfolioFilingFollow.issuerCoverage(companies: scope.companies, watch: owner.currentFilingWatch)
        guard coverage.scheduled > 0 else { return nil }
        if symbol != nil {
            return coverage.current > 0 ? "Issuer monitored by Kea" : "Issuer monitor needs a new check"
        }
        let companies = coverage.scheduled == 1 ? "1 held company" : "\(coverage.scheduled) held companies"
        let due = coverage.scheduled - coverage.current
        return "Kea monitors \(companies) by issuer" + (due > 0 ? " · \(due) due for a verified check" : "")
    }
}

private struct PortfolioFilingFollowSheet: View {
    let scope: PortfolioChangesScope
    let holdings: Int
    var symbol: String? = nil
    var portfolioName: String? = nil
    var linkedHoldings: LinkedFilingFollowScope? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable { case reading, unsupported, readFailed, ready, holdingsChanged }
    @State private var phase: Phase = .reading
    @State private var session: UUID?
    @State private var lookups: [PortfolioFilingFollow.Lookup] = []
    @State private var plan: PortfolioFilingFollow.Plan?
    @State private var selected: Set<String> = []
    @State private var submitting = false
    @State private var failure: PortfolioFilingFollow.Failure?
    @State private var added: Int?
    @State private var readingChecks = false
    @State private var checksFailed = false

    var body: some View {
        Group {
            if symbol != nil { page }
            else { NavigationStack { page } }
        }
        .task(id: owner.sessionID) {
            let requested = owner.sessionID
            await load()
            while !Task.isCancelled, requested == owner.sessionID {
                do { try await Task.sleep(for: .seconds(TodayFilingReadPolicy.spacing)) }
                catch { return }
                await refreshChecks()
            }
        }
        .task(id: submitting) {
            if submitting { await submit() }
        }
        .onChange(of: owner.sessionID) { reset(nil) }
        .onDisappear { submitting = false }
    }

    private var page: some View {
        List { content }
            .listStyle(.plain).scrollContentBackground(.hidden).canvasBackground()
            .navigationTitle(symbol.map { "Follow \($0) filings" } ?? "Follow portfolio filings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if symbol == nil { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if phase == .ready, let plan, session == owner.sessionID, !plan.followable.isEmpty, plan.room > 0 { confirm(plan) }
            }
    }

    @ViewBuilder private var content: some View {
        Section {
            if let portfolioName {
                Text(portfolioName).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("portfolio.followFilings.account")
            }
            Text(symbol.map { "Follow \($0) to see its SEC filings in Updates. Kea checks filings while your private server is running." }
                ?? "Choose the stocks you want Kea to watch for SEC filings. The watch uses each stock’s ticker, issuer and exchange.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        switch phase {
        case .reading:
            ProgressView("Identifying listed holdings").accessibilityIdentifier("portfolio.followFilings.reading")
        case .unsupported:
            Text("Following filings isn’t available on this private desk yet.").foregroundStyle(Palette.muted)
                .accessibilityIdentifier("portfolio.followFilings.unsupported")
        case .readFailed:
            Section {
                Text("Kea couldn’t read which companies you already follow.").foregroundStyle(Palette.muted)
                Button("Try again") { Task { await load() } }.accessibilityIdentifier("portfolio.followFilings.retry")
            }
        case .ready:
            if let plan, session == owner.sessionID { ready(plan) }
        case .holdingsChanged:
            Text("Linked holdings changed. Go back and reopen the picker to review the current holdings.")
                .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                .accessibilityIdentifier("portfolio.followFilings.holdingsChanged")
        }
    }

    @ViewBuilder private func ready(_ plan: PortfolioFilingFollow.Plan) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(PortfolioFilingFollow.coverage(plan), id: \.self) { line in
                    Text(line).font(.kea(.footnote)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("portfolio.followFilings.coverage")
            if plan.unchecked > 0 {
                Button("Check again") { Task { await load() } }
                    .disabled(readingChecks || submitting)
                    .accessibilityIdentifier("portfolio.followFilings.recheck")
            }
            if plan.rows.contains(where: \.followed) {
                Button("Refresh check status") { Task { await refreshChecks() } }
                    .disabled(readingChecks || submitting)
                    .accessibilityIdentifier("portfolio.followFilings.refreshChecks")
                if checksFailed {
                    Text("Check status couldn’t refresh. Showing the last response.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                }
            }
        }
        if !plan.rows.isEmpty {
            Section {
                if let uncovered = PortfolioFilingFollow.selectUnmonitored(in: plan, issuerWatch: owner.currentFilingWatch) {
                    let included = uncovered.isSubset(of: selected)
                    let label = uncovered.count == 1 ? "Select 1 unmonitored stock" : "Select \(uncovered.count) unmonitored stocks"
                    Button(included ? "Deselect unmonitored stocks" : label) {
                        if included { selected.subtract(uncovered) }
                        else { selected.formUnion(uncovered) }
                    }
                    .disabled(submitting || (!included && selected.union(uncovered).count > plan.room))
                    .accessibilityIdentifier("portfolio.followFilings.selectUnmonitored")
                } else if let all = PortfolioFilingFollow.selectAll(in: plan) {
                    Button(selected == all ? "Clear selection" : "Select all \(all.count) eligible stocks") {
                        selected = selected == all ? [] : all
                    }
                    .disabled(submitting)
                    .accessibilityIdentifier("portfolio.followFilings.selectAll")
                }
                ForEach(plan.rows) { row in rowView(row, plan: plan) }
            } header: {
                Text(PortfolioFilingFollow.room(plan))
            }
        }
        Section {
            if let added {
                Text(added == 1 ? "Now following 1 more company. Its SEC filings appear in Updates under Followed stock filings."
                                : "Now following \(added) more companies. Their SEC filings appear in Updates under Followed stock filings.")
                    .font(.kea(.subheadline)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("portfolio.followFilings.done")
                NavigationLink("See followed filings") { FollowedListingFilingsView(inFollowSheet: symbol == nil) }
                    .accessibilityIdentifier("portfolio.followFilings.seeFollowed")
                if symbol == nil {
                    Button("Open Updates") {
                        dismiss()
                        router.tab = .updates
                    }
                }
            }
            if let failure, failure != .holdingsUnavailable {
                Text(failure.message).font(.kea(.footnote)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("portfolio.followFilings.failure")
            }
            if plan.followable.isEmpty {
                if !plan.rows.isEmpty && added == nil {
                    Text("Every identified holding is already followed.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private func confirm(_ plan: PortfolioFilingFollow.Plan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if failure == .holdingsUnavailable {
                Text(PortfolioFilingFollow.Failure.holdingsUnavailable.message)
                    .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                    .accessibilityIdentifier("portfolio.followFilings.failure")
            }
            Button {
                submitting = true
            } label: {
                if submitting { ProgressView() } else { Text(selected.isEmpty ? "Follow selected" : "Follow \(selected.count) selected") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(PortfolioFilingFollow.submission(selected, plan: plan) == nil || submitting)
            .accessibilityIdentifier("portfolio.followFilings.submit")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Palette.canvas)
    }

    private func rowView(_ row: PortfolioFilingFollow.Row, plan: PortfolioFilingFollow.Plan) -> some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            Text(row.listing.name).font(.kea(.subheadline, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text("\(row.listing.symbol) · \(row.listing.exchange)").font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let watch = owner.currentFilingWatch, watch.issuers.contains(where: { $0.cik == row.listing.cik }) {
                let verified = watch.recentIssuerCheck(row.listing.cik, at: .now) != nil
                Text(verified ? "Issuer monitored by Kea" : "Issuer monitor needs a new check")
                    .font(.kea(.caption)).foregroundStyle(verified ? Palette.muted : Palette.caution)
            }
        }
        return Group {
            if let check = row.check {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        label
                        Text(check.title).font(.kea(.footnote, weight: .semibold))
                            .foregroundStyle(check.needsCheck ? Palette.caution : Palette.muted)
                        if let checked = check.checkedAt {
                            Text("Last check \(checked.formatted(date: .abbreviated, time: .shortened))")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer()
                    Image(systemName: "checkmark").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        .accessibilityLabel("Following")
                }
                .accessibilityElement(children: .combine)
            } else {
                let isSelected = selected.contains(row.id)
                Button {
                    if isSelected { selected.remove(row.id) } else { selected.insert(row.id) }
                } label: {
                    HStack {
                        label
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.kea(.body, weight: .semibold))
                            .foregroundStyle(isSelected ? Palette.focus : Palette.muted)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .disabled(submitting || (!isSelected && selected.count >= plan.room))
            }
        }
        .accessibilityIdentifier("portfolio.followFilings.row.\(row.id)")
    }

    private func reset(_ next: UUID?) {
        session = next
        phase = .reading
        lookups = []
        plan = nil
        selected = []
        failure = nil
        added = nil
        submitting = false
        readingChecks = false
        checksFailed = false
    }

    @MainActor private func refreshChecks() async {
        let requested = owner.sessionID
        guard session == requested, phase == .ready, !submitting, !readingChecks,
              plan?.rows.contains(where: \.followed) == true else { return }
        readingChecks = true
        defer { if requested == owner.sessionID { readingChecks = false } }
        do {
            let response = try await owner.readListingWatch()
            guard !Task.isCancelled, requested == owner.sessionID, session == requested, phase == .ready, !submitting else { return }
            guard let response else { checksFailed = true; return }
            let updated = PortfolioFilingFollow.plan(lookups, holdings: holdings, watch: owner.currentListingWatch ?? response)
            plan = updated
            selected.formIntersection(updated.followable.map(\.id))
            checksFailed = false
        } catch is CancellationError {
            return
        } catch {
            if requested == owner.sessionID, session == requested, phase == .ready { checksFailed = true }
        }
    }

    /// Keep exact subscriptions from the server's watch. Check unmatched holdings in the SEC directory.
    @MainActor private func load() async {
        let requested = owner.sessionID
        reset(requested)
        let watch: SECListingWatchReceipt?
        do { watch = try await owner.readListingWatch() }
        catch is CancellationError { return }
        catch {
            if requested == owner.sessionID { phase = .readFailed }
            return
        }
        guard requested == owner.sessionID else { return }
        guard let watch else { phase = .unsupported; return }
        var found: [PortfolioFilingFollow.Lookup] = []
        for company in scope.companies {
            if let listing = IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik),
               let existing = watch.entry(for: listing) {
                found.append(.identified(existing.listing))
                continue
            }
            do { found.append(PortfolioFilingFollow.curated(company, search: try await owner.searchSECListings(company.symbol))) }
            catch is CancellationError { return }
            catch { found.append(.unchecked) }
        }
        var unverified: [HeldSECListing] = []
        for holding in scope.listings {
            if let existing = PortfolioFilingFollow.existingFollow(holding, expectedIssuer: scope.expectedIssuers[holding.id], watch: watch) {
                found.append(.identified(existing.listing))
            } else {
                unverified.append(holding)
            }
        }
        for batch in LinkedAccountPricing.batches(unverified) {
            do {
                let receipt = try await owner.readHeldSECFilings(batch)
                found += batch.map { PortfolioFilingFollow.listed($0, receipt: receipt, expectedIssuer: scope.expectedIssuers[$0.id]) }
            }
            catch is CancellationError { return }
            catch { found += batch.map { _ in .unchecked } }
        }
        guard !Task.isCancelled, requested == owner.sessionID else { return }
        lookups = found
        plan = PortfolioFilingFollow.plan(found, holdings: holdings, watch: owner.currentListingWatch ?? watch)
        phase = .ready
    }

    /// One atomic follow of the explicit selection; the returned watch marks what is now followed.
    @MainActor private func submit() async {
        let requested = owner.sessionID
        defer { if requested == owner.sessionID { submitting = false } }
        guard !Task.isCancelled, let plan, let picks = PortfolioFilingFollow.submission(selected, plan: plan),
              session == requested else { return }
        failure = nil
        added = nil
        if let linkedHoldings {
            let receipt = try? await owner.readBrokeragePortfolio()
            guard !Task.isCancelled, owner.isConnected, requested == owner.sessionID else { return }
            switch linkedHoldings.verify(receipt, scope: scope, directory: owner.companies, session: requested) {
            case .current: break
            case .changed:
                selected = []
                phase = .holdingsChanged
                return
            case .unavailable:
                failure = .holdingsUnavailable
                return
            }
        }
        do {
            let receipt = try await owner.followSECListings(picks)
            guard requested == owner.sessionID else { return }
            self.plan = PortfolioFilingFollow.plan(lookups, holdings: holdings, watch: receipt)
            selected = []
            added = picks.count
        } catch is CancellationError {
        } catch {
            guard requested == owner.sessionID else { return }
            let kind = PortfolioFilingFollow.failure(error)
            failure = kind
            // Refresh the room after a capacity answer, so the count shown is the desk's.
            if kind == .capacity, let latest = try? await owner.readListingWatch(), requested == owner.sessionID {
                self.plan = PortfolioFilingFollow.plan(lookups, holdings: holdings, watch: latest)
                selected = selected.filter { id in self.plan?.followable.contains { $0.id == id } == true }
            }
        }
    }
}

import UniformTypeIdentifiers

// MARK: - Portfolio tab
private struct PositionsCSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, data.count <= PositionsCSV.limit else { throw CocoaError(.fileReadTooLarge) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { .init(regularFileWithContents: data) }
}

/// Root of the Portfolio tab. Outside Sample mode it always shows linked brokerage accounts; in Sample
/// mode it shows the sample positions. Note: `savedSource` is written but no longer read by `source`,
/// and the non-demo branch of `sourceSelector` ("Manual portfolios") cannot be reached.
struct PortfolioHomeView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @SceneStorage("portfolio.homeSource") private var savedSource: String?
    @State private var importRequested = false
    @State private var hidesLinkedSources = false
    @State private var linkedAccountScope = "all"
    @State private var showsPortfolioConnection = false
    @State private var portfolioConnectionCoversContent = false

    private enum Source: String { case linked, manual }

    /// Kea has two modes: a linked brokerage portfolio, or the analyst alone. Manual portfolios are
    /// no longer offered; only fictional Sample mode still shows its sample holdings here.
    private var source: Source { store.mode == .demo ? .manual : .linked }

    var body: some View {
        VStack(spacing: 0) {
            if store.mode == .demo { sourceSelector }
            switch source {
            #if DEBUG
            case .linked where UserDefaults.standard.bool(forKey: "kea.portfolioSample") && BrokerageSample.demo != nil:
                LinkedBrokerageAccounts(embedded: true, openCompany: nil, sample: BrokerageSample.demo)
            #endif
            case .linked:
                LinkedBrokerageAccounts(embedded: true, openCompany: openCompany,
                                        portfolioCoverageChanged: { hidesLinkedSources = $0 }, portfolioScope: $linkedAccountScope,
                                        openPortfolioConnection: {
                                            portfolioConnectionCoversContent = true
                                            showsPortfolioConnection = true
                                        })
                    .id(owner.sessionID)
            case .manual:
                PortfolioPositionsView(embedded: true, importRequested: $importRequested, openCompany: openCompany, openLinked: nil)
            }
        }
        .task(id: store.mode) {
            if store.mode != .demo && !owner.isConnected { await owner.loadRememberedConnection() }
        }
        .onChange(of: owner.sessionID) { _, _ in linkedAccountScope = "all" }
        .overviewBackground()
        .keaTabTitle("Portfolio")
        .trackScreen("portfolio")
        .toolbar(portfolioConnectionCoversContent || hidesLinkedSources ? .hidden : .automatic, for: .navigationBar, .tabBar)
        // This panel lives above the account subtree, which is replaced as soon as authentication begins.
        .keaSidePanel(isPresented: $showsPortfolioConnection, onDismiss: { portfolioConnectionCoversContent = false }) { close in
            OwnerConnectionView(closePortfolioSetup: close)
        }
    }

    private var sourceSelector: some View {
        Group {
            if store.mode == .demo {
                HStack {
                    Text("Sample mode").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    Spacer()
                    Button("Open linked accounts") {
                        savedSource = Source.linked.rawValue
                        store.exitSamples()
                    }
                    .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                    .accessibilityHint("Exits Sample mode and opens your linked brokerage accounts")
                    .accessibilityIdentifier("portfolio.openLinkedFromSamples")
                }
            } else {
                HStack(spacing: 22) {
                    sourceLink("Linked accounts", .linked)
                    sourceLink("Manual portfolios", .manual)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("portfolio.home.source")
            }
        }
        .padding(.horizontal, 20).readableWidth()
    }

    private func sourceLink(_ title: String, _ target: Source) -> some View {
        let selected = source == target
        return Button { savedSource = target.rawValue } label: {
            Text(title).font(.kea(.subheadline, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Palette.ink : Palette.muted)
                .frame(minHeight: 44)
                .overlay(alignment: .bottom) {
                    if selected {
                        Capsule().fill(Palette.focus).frame(height: 2).padding(.bottom, 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func openCompany(_ ticker: String) { router.push(.company(ticker), in: .portfolio) }
}

// MARK: - Holding entries and comparisons
private struct HoldingUpdatesEntry: View {
    let symbol: String
    var company: ResearchCompany? = nil
    var holding: HeldSECListing? = nil
    var issuer: String? = nil
    var linkedPosition: PortfolioDigestScope.LinkedPosition? = nil
    var openUpdates: ((PortfolioDigestScope) -> Void)? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var monitor: (session: UUID, receipt: OwnerFilingWatch)?
    @State private var includedPreview: (scope: PreviewScope, timeline: InvestorDigest)?

    private struct PreviewScope: Equatable {
        let company: ResearchCompany?
        let listing: SECListing?
        let day: String

        nonisolated func read(now: Date) -> InvestorDigest {
            InvestorDigest.includedTimeline(companies: company.map { [$0] } ?? [], listings: listing.map { [$0] } ?? [], now: now)
        }
    }

    private var monitorSession: UUID? { company != nil && owner.isConnected ? owner.sessionID : nil }

    var body: some View {
        let now = Date.now
        let listing = holding.flatMap { PortfolioChangesScope.includedListing(for: $0, issuer: issuer) }
        let scope = PreviewScope(company: company, listing: listing, day: InvestorDigest.day(now))
        let timeline = includedPreview.flatMap { $0.scope == scope ? $0.timeline : nil }
        if company != nil || listing != nil || (owner.isConnected && holding != nil) {
            updates(listing: listing, included: timeline ?? .init(entries: []), now: now)
                .task(id: scope) {
                    guard (scope.company != nil || scope.listing != nil), includedPreview?.scope != scope else { return }
                    let timeline = await Task.detached(priority: .userInitiated) { scope.read(now: now) }.value
                    guard !Task.isCancelled else { return }
                    includedPreview = (scope, timeline)
                }
                .task(id: monitorSession) {
                    guard let session = monitorSession, owner.currentFilingWatch == nil,
                          let receipt = try? await owner.readFilingWatch(), !Task.isCancelled,
                          monitorSession == session else { return }
                    monitor = (session, receipt)
                }
        }
    }

    private func updates(listing: SECListing?, included: InvestorDigest, now: Date) -> some View {
        let issuers: [String: String] = if let holding, let resolved = issuer ?? listing?.cik { [holding.id: resolved] } else { [:] }
        let companies = company.map { [$0] } ?? []
        let watch = owner.currentListingWatch
        let holdings = PortfolioChangesScope(companies: companies, listings: holding.map { [$0] } ?? [], expectedIssuers: issuers)
        let retained = owner.retainedHeldSECFilings(for: holdings.listings, expectedIssuers: holdings.expectedIssuers)
        let followed = InvestorDigest.explicitlyFollowedFilings(watch, holdings: companies, now: now)
            + PortfolioChanges.resolvedListings(holdings, listed: [], listingWatch: watch, retained: retained, now: now).map(\.entry)
        let currentMonitor = monitorSession.flatMap { session in
            owner.currentFilingWatch ?? (monitor?.session == session ? monitor?.receipt : nil)
        }
        let monitored = currentMonitor.flatMap {
            try? InvestorDigest.from(receipt: $0, directory: owner.companies, watched: companies, now: now)
        }
        let report = InvestorDigest.holdingFilingPreview(included: included,
                                                         followed: followed, watch: watch, monitored: monitored, now: now)
        let scope = PortfolioDigestScope(name: company?.displayName ?? listing?.name ?? symbol,
                                         symbols: company.map { [$0.symbol] } ?? [], isSample: false,
                                         extraListings: holding.map { [$0] } ?? [], expectedListedIssuers: issuers,
                                         selectionID: linkedPosition?.scopeID ?? "holding:\(listing?.id ?? holding?.id ?? company?.cik ?? symbol)",
                                         positionSymbol: symbol, openingFilingDay: report?.day, linkedPosition: linkedPosition,
                                         linkedHoldingsSession: linkedPosition?.session)

        let label = VStack(alignment: .leading, spacing: 5) {
            Text("\(symbol) updates").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            if let report {
                Text(report.title).font(.kea(.footnote)).foregroundStyle(Palette.ink)
                if let figure = report.figures?.lines.first {
                    Text("\(figure.label) · \(figure.current)").font(.kea(.footnote)).foregroundStyle(Palette.ink)
                    if let change = figure.styledChange(locale: .current) {
                        change.font(.kea(.caption)).monospacedDigit()
                    }
                }
                Text("\(report.isIncludedReport ? "Included SEC report" : "SEC") · Filed \(ResearchDate.display(report.day))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 44, alignment: .leading)
        return Section("Company updates") {
            Group {
                if let openUpdates {
                    Button { openUpdates(scope) } label: { label }.buttonStyle(RowPressStyle())
                } else {
                    NavigationLink { InvestorDigestView(portfolio: scope) } label: { label }
                }
            }
            .accessibilityIdentifier("portfolio.holding.updates.\(symbol)")
            PortfolioFilingFollowEntry(scope: holdings, holdings: 1, symbol: symbol, linkedHoldings: linkedPosition.map { .position($0) })
        }
    }
}

private enum PortfolioComparisonListing {
    static func company(_ company: ResearchCompany) -> SECListing? {
        IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik)
    }

    static func held(_ holding: HeldSECListing) -> SECListing? {
        IncludedReportedScreens.comparisonListing(symbol: holding.normalizedSymbol, exchange: holding.exchange)
    }

    static func manual(_ position: PortfolioPosition, directory: [ResearchCompany]) -> SECListing? {
        if let listing = position.listing { return IncludedSECComparisonPage.canonicalListing(listing) }
        let companies = directory.filter { $0.symbol == position.symbol }
        return companies.count == 1 ? company(companies[0]) : nil
    }
}

private struct HoldingComparisonEntry: View {
    let listing: SECListing?
    var company: ResearchCompany? = nil
    var holding: HeldSECListing? = nil
    var scoped: PortfolioComparisonEntry.AnchoredScope? = nil
    var openLinkedPicker: (() -> Void)? = nil
    @EnvironmentObject private var owner: OwnerResearchStore

    private var includedPeriod: ReportedScreenPeriod? {
        HoldingGeneralComparison.includedPeriod(listing)
    }

    var body: some View {
        if let symbol = listing?.symbol ?? company?.symbol ?? holding?.symbol, owner.isConnected || includedPeriod != nil {
            Group {
                if let openLinkedPicker {
                    Button(action: openLinkedPicker) { label(symbol) }
                } else {
                    NavigationLink {
                        if let scoped {
                            PortfolioComparisonEntry.Picker(scope: scoped.name, holdings: scoped.peers,
                                                            usesConnection: scoped.usesConnection, anchor: scoped.anchor) {
                                generalComparison
                            }
                        } else {
                            generalComparison
                        }
                    } label: {
                        label(symbol)
                    }
                }
            }
            .accessibilityIdentifier("portfolio.holding.compare.\(symbol)")
        }
    }

    private func label(_ symbol: String) -> some View {
        Label("Compare \(symbol)", systemImage: "rectangle.split.2x1")
            .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
    }

    private var generalComparison: some View {
        HoldingGeneralComparison(listing: listing, company: company, holding: holding)
    }
}

private struct HoldingGeneralComparison: View {
    let listing: SECListing?
    let company: ResearchCompany?
    let holding: HeldSECListing?
    @EnvironmentObject private var owner: OwnerResearchStore

    static func includedPeriod(_ listing: SECListing?) -> ReportedScreenPeriod? {
        guard let listing else { return nil }
        return [ReportedScreenPeriod.quarterly, .annual].first { period in
            SECListingSeries.includedMetrics(listing, period: period).contains { SECPeerComparison.metricOrder.contains($0.id) }
        }
    }

    var body: some View {
        let includedPeriod = Self.includedPeriod(listing)
        if owner.isConnected {
            let period = includedPeriod ?? .quarterly
            if let listing {
                ListedPeerComparison(listing: listing, startingPeriod: period)
            } else if let company {
                ListedPeerComparison(company: company, startingPeriod: period)
            } else if let holding {
                BrokerageListingDestination(holding: holding, purpose: .comparison)
            }
        } else if let listing, let period = includedPeriod {
            IncludedSECComparisonPage(listing: listing, startingPeriod: period)
        }
    }
}

private struct PortfolioComparisonEntry: View, Equatable {
    let scope: String
    let listings: [SECListing]
    @State private var checked: (listings: [SECListing], holdings: [Holding])?

    nonisolated static func == (left: Self, right: Self) -> Bool {
        left.scope == right.scope && left.listings == right.listings
    }

    struct Holding: Identifiable, Hashable {
        let identity: HeldSECListing
        let expectedIssuer: String?
        let name: String
        let included: SECListing?
        let metrics: [ReportedScreenPeriod: Set<String>]
        var id: String { included?.id ?? identity.id }

        init(identity: HeldSECListing, expectedIssuer: String?, name: String, included: SECListing?, loadIncludedMetrics: Bool = false) {
            self.identity = identity
            self.expectedIssuer = expectedIssuer
            self.name = name
            self.included = included
            metrics = (loadIncludedMetrics ? included : nil).map { listing in
                Dictionary(uniqueKeysWithValues: ReportedScreenPeriod.allCases.map { period in
                    let ids = SECListingSeries.includedMetrics(listing, period: period).map(\.id)
                    return (period, Set(ids).intersection(SECPeerComparison.metricOrder))
                })
            } ?? [:]
        }

        init(_ listing: SECListing) {
            self.init(identity: .init(symbol: listing.symbol, exchange: listing.exchange), expectedIssuer: listing.cik,
                      name: listing.name, included: listing, loadIncludedMetrics: true)
        }

        init?(_ row: PositionsByStock.Row) {
            switch row.instrument {
            case .company(let company):
                guard let venue = row.lots.first?.position.secExchange else { return nil }
                let included = IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik, exchange: venue)
                self.init(identity: .init(symbol: company.symbol, exchange: venue), expectedIssuer: company.cik,
                          name: company.name, included: included)
            case .listing(let holding):
                let included = PortfolioComparisonListing.held(holding)
                self.init(identity: holding, expectedIssuer: included?.cik, name: row.name, included: included)
            }
        }

        func canPair(with other: Holding) -> Bool {
            identity.id != other.identity.id && (expectedIssuer == nil || expectedIssuer != other.expectedIssuer)
        }

        func period(with other: Holding) -> ReportedScreenPeriod? {
            guard canPair(with: other) else { return nil }
            return [ReportedScreenPeriod.quarterly, .annual].first { period in
                !metrics[period, default: []].isDisjoint(with: other.metrics[period, default: []])
            }
        }
    }

    struct AnchoredScope {
        let name: String
        let anchor: Holding
        let peers: [Holding]
        let usesConnection: Bool

        init?(name: String, anchor: Holding, holdings: [Holding], usesConnection: Bool) {
            var seen = Set<String>()
            let peers = holdings.filter { canPair(anchor, $0, usesConnection: usesConnection) && seen.insert($0.id).inserted }
            guard !peers.isEmpty else { return nil }
            self.name = name
            self.anchor = anchor
            self.peers = peers.sorted { ($0.identity.symbol, $0.id) < ($1.identity.symbol, $1.id) }
            self.usesConnection = usesConnection
        }
    }

    struct LinkedScope: Hashable {
        let accountIDs: Set<String>
        let session: UUID
        let lastReadFailed: Bool
        var anchorPosition: PortfolioDigestScope.LinkedPosition? = nil

        enum Read {
            case ready(name: String, holdings: [Holding])
            case unavailable(title: String, detail: String)
        }

        @MainActor func read(_ owner: OwnerResearchStore) -> Read {
            guard owner.isConnected, owner.sessionID == session, let receipt = owner.recentBrokeragePortfolio,
                  receipt.status == .available else {
                return .unavailable(title: "Linked holdings unavailable", detail: "Kea couldn’t verify holdings for this comparison.")
            }
            let accounts = receipt.accounts.filter { accountIDs.contains($0.id) }
            guard accounts.count == accountIDs.count else {
                return .unavailable(title: "An account is no longer linked", detail: "Return to Portfolio to compare stocks in the accounts still linked.")
            }
            guard accounts.allSatisfy({ $0.positions != nil && !BrokerageHoldingEstimate.needsReconnect($0) }) else {
                return .unavailable(title: "Some holdings are unavailable", detail: "Refresh to read the holdings in each selected account.")
            }
            if let anchorPosition {
                guard case .verified = anchorPosition.read(receipt, previous: .init(), session: session) else {
                    return .unavailable(title: "This position is no longer in the selected account",
                                        detail: "You can still research the company in a general comparison.")
                }
            }
            let holdings = PositionsByStock.make(accounts: accounts, directory: owner.companies) { _ in nil }
                .rows.filter { $0.lots.contains { $0.shares != 0 } }.compactMap(Holding.init)
            let name = accounts.count == 1 ? accounts[0].name
                : accounts.count == receipt.accounts.count ? "All linked accounts" : "\(accounts.count) selected accounts"
            return .ready(name: name, holdings: distinct(holdings))
        }
    }

    struct Pair: Hashable {
        let first: Holding
        let second: Holding
    }

    enum LinkedDestination: Hashable {
        case picker(LinkedScope)
        case pair(Pair)

        @ViewBuilder var reader: some View {
            switch self {
            case .picker(let scope):
                Picker(scope: "Linked accounts", holdings: [], usesConnection: true, linkedScope: scope) { EmptyView() }
            case .pair(let pair):
                ConnectedPair(first: pair.first, second: pair.second)
            }
        }
    }

    struct LinkedAnchor: Hashable {
        let scope: LinkedScope
        let holding: Holding
        let company: ResearchCompany?
        let listing: HeldSECListing?

        var reader: some View {
            Picker(scope: "Linked account", holdings: [], usesConnection: true, anchor: holding, linkedScope: scope) {
                HoldingGeneralComparison(listing: holding.included, company: company, holding: listing)
            }
        }
    }

    var body: some View {
        Group {
            if let checked, checked.listings == listings, checked.holdings.count >= 2 {
                NavigationLink {
                    let holdings = checked.holdings
                    if holdings.count == 2 {
                        Self.comparison(holdings[0], holdings[1], usesConnection: false)
                    } else {
                        Picker(scope: scope, holdings: holdings, usesConnection: false) { EmptyView() }
                    }
                } label: {
                    Label("Compare holdings", systemImage: "rectangle.split.2x1")
                        .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("portfolio.compare")
            } else if Set(listings.map(\.cik)).count >= 2, checked?.listings != listings {
                ProgressView("Checking comparable holdings").font(.kea(.footnote))
            }
        }
        .task(id: listings) {
            let requested = listings
            guard checked?.listings != requested, Set(requested.map(\.cik)).count >= 2 else { return }
            let holdings = await Task.detached(priority: .userInitiated) {
                Self.comparable(requested.map(Holding.init), usesConnection: false)
            }.value
            guard !Task.isCancelled else { return }
            checked = (requested, holdings)
        }
    }

    nonisolated static func comparable(_ candidates: [Holding], usesConnection: Bool) -> [Holding] {
        let holdings = distinct(candidates)
        return holdings.filter { first in holdings.contains { Self.canPair(first, $0, usesConnection: usesConnection) } }
    }

    nonisolated private static func distinct(_ candidates: [Holding]) -> [Holding] {
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.id).inserted }
            .sorted { ($0.identity.symbol, $0.id) < ($1.identity.symbol, $1.id) }
    }

    nonisolated private static func canPair(_ first: Holding, _ second: Holding, usesConnection: Bool) -> Bool {
        usesConnection ? first.canPair(with: second) : first.period(with: second) != nil
    }

    @ViewBuilder private static func comparison(_ first: Holding, _ second: Holding, usesConnection: Bool) -> some View {
        if usesConnection {
            ConnectedPair(first: first, second: second)
        } else if let anchor = first.included, let peer = second.included, let period = first.period(with: second) {
            IncludedSECComparisonPage(listing: anchor, suggestedPeer: peer, startingPeriod: period)
        }
    }

    struct Picker<GeneralComparison: View>: View {
        let scope: String
        let holdings: [Holding]
        let usesConnection: Bool
        var anchor: Holding? = nil
        var linkedScope: LinkedScope? = nil
        @ViewBuilder var generalComparison: () -> GeneralComparison
        @EnvironmentObject private var owner: OwnerResearchStore
        @Environment(\.scenePhase) private var scenePhase
        @State private var selectedFirst: Holding?
        @State private var selectedPair: Pair?
        @State private var firstRemoved = false
        @State private var refreshing = false
        @State private var refreshFailed: Bool?

        private var connected: Bool { owner.isConnected && linkedScope?.session == owner.sessionID }
        private var lastReported: Bool { refreshFailed ?? linkedScope?.lastReadFailed ?? false }

        var body: some View {
            let read = linkedScope?.read(owner) ?? .ready(name: scope, holdings: holdings)
            let visible: [Holding]? = if case .ready(_, let holdings) = read { holdings } else { nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch read {
                    case .ready(let name, let holdings):
                        choices(name: name, holdings: holdings)
                    case .unavailable(let title, let detail):
                        SectionStatusView(status: .unavailable, title: title, message: detail)
                    }
                    if anchor != nil {
                        NavigationLink {
                            generalComparison()
                        } label: {
                            Label("Compare with any stock", systemImage: "magnifyingglass")
                                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("portfolio.compare.anyStock")
                    }
                }
                .padding(20).readableWidth()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .canvasBackground()
            .navigationTitle(anchor.map { "Compare \($0.identity.symbol)" } ?? "Compare holdings")
            .navigationBarTitleDisplayMode(.inline)
            .privacySensitive()
            .navigationDestination(item: $selectedPair) { pair in
                comparison(pair.first, pair.second, usesConnection: usesConnection)
            }
            .toolbar {
                if connected {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { Task { await refresh() } } label: {
                            if refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                        .disabled(refreshing)
                        .accessibilityLabel("Refresh holdings")
                        .accessibilityIdentifier("portfolio.compare.refresh")
                    }
                }
            }
            .refreshable { await refresh() }
            .task(id: scenePhase == .active && connected) {
                if scenePhase == .active, connected, owner.brokeragePortfolioReadIsDue { await refresh() }
            }
            .onReceive(owner.brokeragePortfolioUpdates) { read in
                if read.session == linkedScope?.session { refreshFailed = false }
            }
            .onChange(of: visible) { _, verified in
                if let verified, let selectedFirst, !verified.contains(where: { $0.identity == selectedFirst.identity }) {
                    self.selectedFirst = nil
                    firstRemoved = true
                }
            }
        }

        @ViewBuilder private func choices(name: String, holdings: [Holding]) -> some View {
            let first = anchor ?? selectedFirst.flatMap { selection in holdings.first { $0.identity == selection.identity } }
            SectionHeader(title: name, detail: first.map { "Compare \($0.identity.symbol) with a second holding." } ?? "Choose the first stock.")
            if lastReported {
                Text("Showing the last reported holdings.").font(.kea(.footnote)).foregroundStyle(Palette.caution)
            }
            if firstRemoved {
                Text("The first stock is no longer available in these holdings. Choose another.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            if selectedFirst != nil {
                Button("Change first stock") { selectedFirst = nil }
                    .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
            }
            let candidates = first.map { selected in holdings.filter { canPair(selected, $0, usesConnection: usesConnection) } }
                ?? comparable(holdings, usesConnection: usesConnection)
            if candidates.isEmpty {
                Text("These holdings have no eligible stocks to compare.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            ForEach(candidates) { holding in
                if let first {
                    Button { selectedPair = Pair(first: first, second: holding) } label: {
                        row(holding, note: usesConnection ? holding.identity.exchange
                            : first.period(with: holding) == .quarterly ? "Quarterly figures" : "Annual figures")
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("portfolio.compare.peer.\(holding.id)")
                } else {
                    Button {
                        selectedFirst = holding
                        firstRemoved = false
                    } label: { row(holding, note: holding.identity.exchange) }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("portfolio.compare.first.\(holding.id)")
                }
                Hairline()
            }
        }

        @MainActor private func refresh() async {
            guard connected, !refreshing else { return }
            refreshing = true
            defer { refreshing = false }
            do {
                let receipt = try await owner.readBrokeragePortfolio()
                guard connected, !Task.isCancelled else { return }
                refreshFailed = receipt?.status == .unavailable
            } catch is CancellationError {
                return
            } catch {
                guard connected, !Task.isCancelled else { return }
                refreshFailed = true
            }
        }

        private func row(_ held: Holding, note: String) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(held.identity.symbol).font(.mono(.subheadline, weight: .semibold))
                    Text(held.name).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                Text(note).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    private struct ConnectedPair: View {
        let first: Holding
        let second: Holding
        let includedPeriod: ReportedScreenPeriod?
        @EnvironmentObject private var owner: OwnerResearchStore
        @State private var result: (request: Request, outcome: Outcome)?
        @State private var attempt = 0

        init(first: Holding, second: Holding) {
            self.first = first
            self.second = second
            if let a = first.included, let b = second.included {
                includedPeriod = Holding(a).period(with: Holding(b))
            } else {
                includedPeriod = nil
            }
        }

        private struct Request: Equatable {
            let session: UUID
            let connected: Bool
            let first, second: Holding
            let attempt: Int
        }

        private enum Outcome {
            case pair(SECListing, SECListing)
            case unavailable(String, retry: Bool)
        }

        private var request: Request {
            .init(session: owner.sessionID, connected: owner.isConnected, first: first, second: second, attempt: attempt)
        }

        var body: some View {
            let key = request
            let current = result?.request == key ? result?.outcome : nil
            Group {
                if case .pair(let a, let b)? = current {
                    ListedPeerComparison(listing: a, suggestedPeer: b, startingPeriod: includedPeriod ?? .quarterly)
                } else if !owner.isConnected, let includedPeriod, let a = first.included, let b = second.included {
                    IncludedSECComparisonPage(listing: a, suggestedPeer: b, startingPeriod: includedPeriod)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        if !owner.isConnected {
                            Text("Connect Kea to verify both held stocks.")
                        } else if case .unavailable(let issue, let retry)? = current {
                            Text(issue).accessibilityIdentifier("portfolio.compare.unavailable")
                            if retry { Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle()) }
                        } else {
                            ProgressView("Checking both SEC listings")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(20).readableWidth().canvasBackground()
                    .navigationTitle("Compare holdings").navigationBarTitleDisplayMode(.inline)
                }
            }
            .task(id: key) { await resolve(key) }
        }

        private func resolve(_ key: Request) async {
            guard key.connected, key == request, !Task.isCancelled else { return }
            do {
                async let firstRead = resolve(key.first)
                async let secondRead = resolve(key.second)
                let (a, b) = try await (firstRead, secondRead)
                try Task.checkCancellation()
                guard key == request else { return }
                guard let a, let b else {
                    let missing = a == nil ? key.first.identity : key.second.identity
                    result = (key, .unavailable("Kea couldn’t confirm \(missing.symbol) on \(missing.exchange) in SEC records.", retry: false))
                    return
                }
                if let rejection = SECPeerComparison.rejection(first: a, candidate: b) {
                    result = (key, .unavailable(rejection.message, retry: false))
                    return
                }
                result = (key, .pair(a, b))
            } catch is CancellationError { return }
            catch {
                if !Task.isCancelled, key == request { result = (key, .unavailable("The SEC listings couldn’t be checked.", retry: true)) }
            }
        }

        private func resolve(_ held: Holding) async throws -> SECListing? {
            if let included = held.included { return included }
            guard let receipt = try await owner.searchSECListings(held.identity.symbol), receipt.status == .available else {
                throw OwnerResearchError.offline
            }
            return held.identity.exactListing(in: receipt.listings.filter { held.expectedIssuer == nil || $0.cik == held.expectedIssuer })
        }
    }
}

// MARK: - Manual and sample positions screen

/// The manual/sample positions screen: portfolios, positions, allocation, value history, CSV import and
/// export, and the position editor. Also used embedded by company and fund pages for quick-add.
struct PortfolioPositionsView: View {
    /// A company page's quick-add: opens the position editor with this exact company, once, after a directory check.
    let addingCompany: ResearchCompany?
    let addingListing: SECListing?
    var openCompany: ((String) -> Void)? = nil
    /// Portfolio home's switch to Linked accounts, offered from the empty first view.
    var openLinked: (() -> Void)? = nil
    let embedded: Bool
    private let importRequested: Binding<Bool>?
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.companyMarketSource) private var market
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var book = PositionBook()
    @State private var isSample = false
    @State private var samplePositions = PortfolioPosition.samples
    @State private var editor: Editor?
    @State private var detailedPosition: PortfolioPosition?
    @State private var error: String?
    private enum NameAction: String, Identifiable { case create, rename; var id: Self { self } }
    @State private var nameAction: NameAction?
    @State private var proposedName = ""
    @State private var csvTarget: PositionBook?
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument: PositionsCSVDocument?
    @State private var importReview: PositionBook.ImportReview?
    @State private var confirmingReplacement = false
    /// A holdings export in another layout, waiting for the reader's column choices. Nothing is saved meanwhile.
    @State private var mappingDraft: MappingDraft?
    @State private var reviewedMapping: PositionBook.ImportReview?
    @State private var reviewedAccounts: PositionBook.AccountsImportReview?
    @State private var accountsImportReview: PositionBook.AccountsImportReview?

    private struct MappingDraft: Identifiable {
        let id = UUID()
        let table: HoldingsCSVMapping.Table
        let book: PositionBook
    }
    @State private var formatVisible = false
    @State private var transferMessage: String?
    @State private var deleting: PortfolioPosition?
    @State private var quotes: [String: MarketSnapshot] = [:]
    @State private var quotedSession: String?
    @State private var refresh = 0
    @State private var quickAddOpened = false
    @State private var quickAddMessage: String?
    @AppStorage("portfolio.showAll") private var showAll = false
    private struct Editor: Identifiable { let id = UUID(); let existing: PortfolioPosition?; var placement: PositionQuickAdd? = nil }
    private var showsAll: Bool { showAll && !isSample && addingCompany == nil && addingListing == nil && book.portfolios.count > 1 }
    private var portfolioName: String { book.portfolios.first { $0.id == book.activeID }?.name ?? "Portfolio" }
    private var positions: [PortfolioPosition] {
        if isSample { return samplePositions }
        return showsAll ? book.portfolios.flatMap(\.positions) : book.positions
    }
    private var quoteSymbols: [String] { Set(positions.filter { $0.listing == nil }.map(\.symbol)).sorted() }
    private var quoteListings: [SECListing] {
        var seen = Set<String>()
        return positions.filter { $0.currency == "USD" }.compactMap(\.listing).filter { seen.insert($0.id).inserted }.sorted { $0.id < $1.id }
    }
    private var scopeName: String {
        if isSample { return "Sample portfolio" }
        return showsAll ? "All portfolios" : portfolioName
    }

    init(addingCompany: ResearchCompany? = nil, addingListing: SECListing? = nil, embedded: Bool = false,
         importRequested: Binding<Bool>? = nil, openCompany: ((String) -> Void)? = nil, openLinked: (() -> Void)? = nil) {
        self.addingCompany = addingCompany
        self.addingListing = addingListing
        self.openCompany = openCompany
        self.openLinked = openLinked
        self.embedded = embedded
        self.importRequested = importRequested
    }

    private var connection: String {
        let reader = PositionQuickAdd.connection(mode: store.mode, server: store.server)
        return owner.isConnected ? "\(reader)|\(owner.sessionID)" : reader
    }

    private var quickAddDirectory: [ResearchCompany] {
        owner.isConnected && store.mode != .demo ? owner.companies : store.companies
    }

    /// Never writes: a cancelled quick-add leaves the saved file and the active portfolio as they were.
    private func openQuickAdd() {
        guard !quickAddOpened, addingCompany != nil || addingListing != nil else { return }
        quickAddOpened = true
        isSample = false
        guard !book.loadError else { return }
        let opened: Result<PositionQuickAdd, PositionQuickAdd.Problem>
        if let addingListing {
            let included = IncludedReportedScreens.exactListings(symbol: addingListing.symbol)
            guard store.mode != .demo, owner.isConnected || included.contains(where: { $0.id == addingListing.id }) else {
                quickAddMessage = "Connect Kea to confirm this listing before adding it."
                return
            }
            opened = PositionQuickAdd.open(addingListing, connection: connection)
        } else if let addingCompany {
            opened = PositionQuickAdd.open(addingCompany, directory: quickAddDirectory, connection: connection)
        } else { return }
        switch opened {
        case .success(let request): editor = Editor(existing: nil, placement: request)
        case .failure(let problem): quickAddMessage = problem.message
        }
    }

    private func recordQuickAdd(_ request: PositionQuickAdd, _ position: PortfolioPosition, in portfolioID: String,
                                replacing: PortfolioPosition?) throws {
        if let problem = request.problem(directory: quickAddDirectory, connection: connection) {
            quickAddMessage = problem.message
            throw problem
        }
        guard position.symbol == request.company.symbol, position.listing?.id == request.listing?.id else { throw PositionQuickAdd.Problem.issuerMismatch }
        do { try book.record(position, in: portfolioID, replacing: replacing) }
        catch {
            self.error = "Couldn’t save this position. Reload portfolios to see the latest saved version."
            throw error
        }
        isSample = false
        error = nil
        quickAddMessage = nil
        transferMessage = confirmation(position, in: book.portfolios.first { $0.id == portfolioID }?.name ?? "Portfolio",
                                       updated: replacing != nil)
        editor = nil
    }

    /// What a save just did, in the portfolio it changed: shares, average cost and cost basis when known.
    private func confirmation(_ position: PortfolioPosition, in name: String, updated: Bool) -> String {
        let verb = updated ? "Updated" : "Added"
        let shares = "\(position.shares.formatted()) \(position.shares == 1 ? "share" : "shares")"
        if let average = position.averageCost, let cost = position.cost {
            return "\(verb) \(position.symbol) in \(name): \(shares) at \(money(average, position.currency)) average cost, \(money(cost, position.currency)) cost basis."
        }
        return "\(verb) \(position.symbol) in \(name): \(shares). Average cost is unknown."
    }

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !embedded || isSample {
                    Picker("Portfolio", selection: $isSample) {
                        Text("My positions").tag(false)
                        Text("Sample").tag(true)
                    }.pickerStyle(.segmented)
                }
                if isSample { SampleBanner(text: "Fictional holdings and prices. Changes here last until you close Portfolio.") }
                if !embedded && !isSample && store.mode != .demo {
                    NavigationLink {
                        LinkedBrokerageAccounts(openCompany: openCompany)
                            .id(owner.sessionID)
                    } label: {
                        Label("Linked accounts", systemImage: "link").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("portfolio.brokerage")
                }
                if let quickAddMessage, !isSample { Text(quickAddMessage).font(.kea(.footnote)).foregroundStyle(Palette.muted) }
                if book.loadError && !isSample {
                    Text("Kea couldn’t read the saved positions on this device. Reopen Portfolio to try again.")
                } else {
                    if !isSample { portfolioSelector }
                    if !positions.isEmpty { portfolioHeadline }
                    if embedded && !isSample && !positions.isEmpty && addingCompany == nil && addingListing == nil {
                        homeValueHistory
                    }
                    // The first add or import is confirmed beside the holdings it changed, not at the page end.
                    if let transferMessage, !isSample, !positions.isEmpty {
                        NoticeView(text: transferMessage, symbol: "checkmark.circle").accessibilityIdentifier("portfolio.confirmation")
                    }
                    if showsAll && !positions.isEmpty { combinedStockEntry }
                    if !positions.isEmpty { allocationLinks }
                    importedHistoryEntry
                    if showsAll {
                        combinedPositions
                    } else if !positions.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            SectionHeader(title: "Holdings").padding(.bottom, 4)
                            ForEach(positions) { position in
                                holdingRow(position, scope: isSample ? "sample" : book.activeID)
                                Hairline()
                            }
                        }
                        .accessibilityIdentifier("portfolio.holdings")
                    } else if !isSample && !showsAll && addingCompany == nil && addingListing == nil {
                        emptyFirstView
                    }
                    if !showsAll && (!availableCompanies.isEmpty || canSearchListings) && !(positions.isEmpty && !isSample && addingCompany == nil && addingListing == nil) {
                        addPositionButton.accessibilityIdentifier("portfolio.add")
                    }
                    if !isSample {
                        let directory = owner.isConnected ? owner.companies : store.companies
                        let listed = listedPortfolioScope(positions.compactMap(\.listing))
                        let companies = PortfolioChangesScope.manualCompanies(symbols: Set(quoteSymbols), listings: listed.holdings,
                            expectedIssuers: listed.issuers, directory: directory)
                        PortfolioChangesSection(scope: .init(companies: companies, listings: listed.holdings, expectedIssuers: listed.issuers))
                        if store.mode != .demo, addingListing == nil, addingCompany == nil {
                            let held = positions.compactMap { PortfolioComparisonListing.manual($0, directory: directory) }
                            PortfolioComparisonEntry(scope: scopeName, listings: held).equatable()
                        }
                        if !positions.isEmpty && store.mode != .demo && addingCompany == nil && addingListing == nil {
                            NavigationLink {
                                let portfolios = showsAll ? book.portfolios : book.portfolios.filter { $0.id == book.activeID }
                                EarningsCalendarView(manual: .init(name: scopeName, portfolios: portfolios.map {
                                    .init(id: $0.id, name: $0.name, symbols: $0.positions.map(\.symbol), exactListings: $0.positions.compactMap(\.listing))
                                }))
                            } label: {
                                Label("Upcoming reports", systemImage: "calendar").frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("portfolio.calendar")
                        }
                    }
                    if !isSample && owner.isConnected && store.mode != .demo {
                        let listed = listedPortfolioScope(positions.compactMap(\.listing))
                        PortfolioFilingFollowEntry(scope: .init(companies: owner.companies.filter { quoteSymbols.contains($0.symbol) },
                                                                listings: listed.holdings, expectedIssuers: listed.issuers),
                                                   holdings: Set(positions.map(\.quoteID)).count)
                    }
                    // Portfolio updates reads as a route once there are holdings to report on.
                    if !positions.isEmpty {
                    NavigationLink {
                        let listed = listedPortfolioScope(positions.compactMap(\.listing))
                        let directory = owner.isConnected ? owner.companies : store.companies
                        let companies = PortfolioChangesScope.manualCompanies(symbols: Set(quoteSymbols), listings: listed.holdings,
                            expectedIssuers: listed.issuers, directory: directory)
                        let scope = PortfolioDigestScope(name: scopeName, symbols: Set(quoteSymbols + companies.map(\.symbol)), isSample: isSample,
                                                         extraListings: listed.holdings, expectedListedIssuers: listed.issuers,
                                                         selectionID: showsAll ? "local:all" : "local:\(book.activeID)")
                        InvestorDigestView(portfolio: scope, openHolding: openCompany)
                    } label: {
                        Label("Portfolio updates", systemImage: "newspaper").frame(minHeight: 44)
                    }.accessibilityIdentifier("portfolio.updates")
                    }
                    if !isSample && !showsAll && addingCompany == nil && addingListing == nil {
                        NavigationLink {
                            ImportedBrokerageActivityView(portfolioID: book.activeID, portfolioName: portfolioName)
                                .id(book.activeID)
                        } label: {
                            Label("Imported activity", systemImage: "clock.arrow.circlepath").frame(minHeight: 44)
                        }.accessibilityIdentifier("portfolio.importedActivity")
                    }
                    priceChanges
                    if !isSample, let fund = FundResearch.included,
                       let overlap = FundPortfolioOverlap.make(fund: fund, issuer: FundIssuerHoldings.included,
                                                               securities: Set(positions.compactMap(\.fundOverlapSecurity))) {
                        FundPortfolioOverlapCard(overlap: overlap)
                    }
                    if embedded && !isSample && !positions.isEmpty {
                        Button("Try sample portfolio") { isSample = true }
                            .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.focus)
                            .frame(minHeight: 44, alignment: .leading)
                            .accessibilityIdentifier("portfolio.openSample")
                    }
                }
                if let transferMessage, !isSample, positions.isEmpty { Text(transferMessage).font(.kea(.footnote)).foregroundStyle(Palette.muted) }
                if let error {
                    Text(error).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    Button("Reload portfolios") { book = PositionBook(); self.error = nil }
                }
            }.padding(20).readableWidth()
        }
        .id(isSample)
        .background {
            if !embedded || addingListing != nil { Palette.canvas.ignoresSafeArea() }
        }
        // Embedded in the Portfolio tab, the tab's own large title stands; only the standalone sheet titles itself.
        .modifier(StandalonePortfolioTitle(active: !embedded))
        .toolbar {
            if !embedded { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheet(item: $detailedPosition) { position in
            holdingDetails(position)
        }
        .sheet(item: $editor) { form in
            PositionEditor(existing: form.existing, choices: availableCompanies, placement: form.placement,
                           portfolios: book.portfolios, initialPortfolio: book.activeID, canSearchListings: canSearchListings,
                           heldSymbols: Set(positions.map(\.symbol))) { updated, target, replacing in
                if let request = form.placement, let target {
                    try recordQuickAdd(request, updated, in: target, replacing: replacing)
                    return
                }
                guard positions.first(where: { $0.symbol == updated.symbol }) == form.existing else {
                    throw PositionBook.Failure.changed
                }
                let rows = positions.filter { $0.symbol != updated.symbol } + [updated]
                if save(rows) {
                    editor = nil
                    transferMessage = confirmation(updated, in: portfolioName, updated: form.existing != nil)
                }
                else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        .onAppear {
            book = PositionBook()
            openQuickAdd()
        }
        .onChange(of: importRequested?.wrappedValue, initial: true) { _, requested in
            guard requested == true else { return }
            importRequested?.wrappedValue = false
            openCSVImport()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText]) { response in
            defer { csvTarget = nil }
            guard !isSample, let csvTarget else { return }
            do {
                let url = try response.get()
                let bytes = try Self.readCSV(url)
                if HoldingsCSVMapping.isKeaFormat(bytes) {
                    importReview = try csvTarget.review(bytes, directory: store.companies)
                } else {
                    // Another layout: map its columns first. The strict Kea round trip is unchanged.
                    mappingDraft = MappingDraft(table: try HoldingsCSVMapping.parse(bytes), book: csvTarget)
                }
                transferMessage = nil
            } catch let failure as PositionsCSV.Issue { transferMessage = failure.message }
            catch let failure as CocoaError where failure.code == .userCancelled { }
            catch { transferMessage = "Couldn’t open the CSV file. Choose a readable CSV in Files." }
        }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .commaSeparatedText,
                      defaultFilename: "Kea-positions.csv") { result in
            exportDocument = nil
            if case let .failure(failure) = result, (failure as NSError).code != NSUserCancelledError {
                transferMessage = "Couldn’t export positions. Choose another location in Files."
            }
        }
        .sheet(item: $mappingDraft, onDismiss: {
            importReview = reviewedMapping
            accountsImportReview = reviewedAccounts
            reviewedMapping = nil
            reviewedAccounts = nil
        }) { draft in
            HoldingsMappingSheet(table: draft.table, book: draft.book, directory: store.companies, onReview: { review in
                reviewedMapping = review
                mappingDraft = nil
            }, onReviewAccounts: { review in
                reviewedAccounts = review
                mappingDraft = nil
            })
        }
        .sheet(item: $accountsImportReview) { review in
            HoldingsAccountsReview(review: review) { names in
                try book.confirmAccounts(review, names: names)
                showAll = false
                accountsImportReview = nil
                refresh += 1
                transferMessage = "Imported \(names.count) portfolios."
            }
        }
        .sheet(item: $importReview) { review in
            NavigationStack {
                List {
                    Section {
                        Text("\(review.adds) additions · \(review.rows.count - review.adds) replacements")
                        Text("Confirm import keeps positions absent from the file.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        if let account = review.account {
                            Text("From account \(account) only.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                        if !review.unknown.isEmpty {
                            Text("Left out until the listing is verified: \(review.unknown.joined(separator: ", ")).")
                                .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                        }
                        if review.skipped > 0 {
                            Text("\(review.skipped) total, cash or blank \(review.skipped == 1 ? "row was" : "rows were") left out.")
                                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                        if review.otherAccounts > 0 {
                            Text("\(review.otherAccounts) \(review.otherAccounts == 1 ? "row" : "rows") from other accounts \(review.otherAccounts == 1 ? "was" : "were") left out.")
                                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                    } header: { Text(review.portfolioName) }
                    if review.canSaveHistory {
                        Section {
                            Button("Save historical values only") { confirmImportHistory(review) }
                                .accessibilityIdentifier("portfolio.csv.historyOnly")
                        } footer: {
                            Text("Add the report to this portfolio’s value history and keep today’s saved holdings.")
                        }
                    }
                    if review.canReplacePortfolio {
                        Section("Missing from this file") {
                            Text(review.absentSymbols.joined(separator: ", "))
                                .font(.kea(.subheadline)).monospacedDigit()
                            Button("Replace portfolio from file", role: .destructive) { confirmingReplacement = true }
                                .accessibilityIdentifier("portfolio.csv.replace")
                        }
                    }
                    ForEach(review.rows) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(row.symbol) · \(review.previous[row.symbol] == nil ? "Add" : "Replace")").font(.kea(.headline))
                            if let listing = row.listing {
                                Text("\(listing.name) · \(listing.exchange)").font(.kea(.caption)).foregroundStyle(Palette.muted)
                            }
                            if let old = review.previous[row.symbol] {
                                Text("Current · \(importSummary(old))").font(.kea(.footnote))
                            }
                            Text("Import · \(importSummary(row))").font(.kea(.footnote))
                            ImportedHoldingValue(position: row)
                        }
                    }
                }.navigationTitle("Review positions").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { importReview = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Confirm import") { confirmImport(review) }
                    }
                }
                .confirmationDialog("Replace positions in \(review.portfolioName)?", isPresented: $confirmingReplacement,
                                    titleVisibility: .visible) {
                    Button("Replace and remove \(review.absentSymbols.count)", role: .destructive) {
                        confirmImport(review, replacingAbsent: true)
                    }
                } message: {
                    Text("Remove \(review.absentSymbols.joined(separator: ", ")) from this portfolio and save the \(review.rows.count) positions in the file.")
                }
            }
        }
        .alert("Positions CSV format", isPresented: $formatVisible) {
            Button("OK") {}
        } message: {
            Text("Use this header in a UTF-8 CSV file:\n\(PositionsCSV.header)\n\nExample: AAPL,2.5,125.40,USD\nAdd a stock from SEC search before updating its position by CSV. Use one row per ticker, uppercase currency codes, and decimal points. Maximum file size is 128 KB.")
        }
        .sheet(item: $nameAction) { action in
            NavigationStack {
                Form {
                    TextField("Portfolio name", text: $proposedName).textInputAutocapitalization(.words)
                    if !proposedName.isEmpty && !book.nameAvailable(proposedName, excluding: action == .rename ? book.activeID : nil) {
                        Text("Use a unique name of up to 60 characters.").font(.kea(.footnote))
                    }
                }
                .navigationTitle(action == .create ? "New portfolio" : "Rename portfolio")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { nameAction = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            do {
                                if action == .create {
                                    try book.create(proposedName)
                                    showAll = false
                                } else {
                                    try book.rename(proposedName)
                                }
                                error = nil
                            } catch { self.error = "Couldn’t save this change. Reload portfolios to see the latest saved version." }
                            nameAction = nil
                        }.disabled(!book.nameAvailable(proposedName, excluding: action == .rename ? book.activeID : nil))
                    }
                }
            }.presentationDetents([.medium, .large])
        }
        .confirmationDialog("Remove \(deleting?.symbol ?? "") from this portfolio?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            if let deleting {
                Button("Remove position", role: .destructive) { _ = save(positions.filter { $0.symbol != deleting.symbol }) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task(id: QuoteRequest(sample: isSample, session: market?.id, symbols: quoteSymbols, listings: quoteListings, refresh: refresh)) { await fetchQuotes() }
        .refreshable { refresh += 1 }
    }

    static func readCSV(_ url: URL, limit: Int = PositionsCSV.limit) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw PositionsCSV.Issue(message: "Choose a regular CSV file.") }
        let tooLarge = PositionsCSV.Issue(message: "Choose a CSV file no larger than \(limit / 1024) KB.")
        guard (values.fileSize ?? 0) <= limit else { throw tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let part = try handle.read(upToCount: limit + 1 - data.count), !part.isEmpty {
            data.append(part)
            guard data.count <= limit else { throw tooLarge }
        }
        return data
    }

    private var portfolioSelector: some View {
        let selection = Menu {
            if book.portfolios.count > 1 && addingCompany == nil {
                Button { showAll = true } label: {
                    if showsAll { Label("All portfolios", systemImage: "checkmark") }
                    else { Text("All portfolios") }
                }
                Divider()
            }
            ForEach(book.portfolios) { portfolio in
                Button {
                    do { try book.select(portfolio.id); showAll = false; error = nil }
                    catch { self.error = "Couldn’t switch portfolio. Reload portfolios and try again." }
                } label: {
                    if !showsAll && portfolio.id == book.activeID { Label(portfolio.name, systemImage: "checkmark") }
                    else { Text(portfolio.name) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(scopeName).font(.kea(.headline)).multilineTextAlignment(.leading)
                Image(systemName: "chevron.down").font(.kea(.caption)).accessibilityHidden(true)
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        let manage = Menu {
            Button("Import positions from CSV", action: openCSVImport).disabled(showsAll)
            Button("Export positions to CSV") {
                do {
                    exportDocument = .init(data: try PositionsCSV.encode(book.positions))
                    transferMessage = nil
                    exporting = true
                } catch { transferMessage = error.localizedDescription }
            }.disabled(showsAll || book.positions.isEmpty)
            Button("CSV format") { formatVisible = true }
            Divider()
            Button("New portfolio") { proposedName = ""; nameAction = .create }
            Button("Rename current portfolio") {
                proposedName = book.portfolios.first { $0.id == book.activeID }?.name ?? ""
                nameAction = .rename
            }
            .disabled(showsAll)
        } label: {
            Text("Manage portfolios").font(.kea(.footnote)).multilineTextAlignment(.leading)
                .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        return ViewThatFits(in: .horizontal) {
            HStack {
                selection.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 12)
                manage.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 0) {
                selection
                manage
            }
        }
    }

    private func openCSVImport() {
        guard !isSample, !showsAll else { return }
        csvTarget = book
        transferMessage = nil
        importing = true
    }

    private func confirmImport(_ review: PositionBook.ImportReview, replacingAbsent: Bool = false) {
        defer { importReview = nil }
        guard !isSample, !review.rows.isEmpty else { return }
        do {
            try book.confirm(review, replacingAbsent: replacingAbsent)
            transferMessage = replacingAbsent
                ? "Updated \(review.portfolioName) to the \(review.rows.count) positions in the file."
                : "Imported \(review.rows.count) positions into \(review.portfolioName)."
        } catch {
            self.error = "The saved portfolio could not be updated. Reload portfolios and review the file again."
        }
    }

    private func confirmImportHistory(_ review: PositionBook.ImportReview) {
        do {
            try book.confirmHistory(review)
            transferMessage = "Saved the dated values in \(review.portfolioName)."
            importReview = nil
            error = nil
        } catch {
            importReview = nil
            self.error = "Couldn’t save this report. Reload portfolios and open the file again."
        }
    }

    private var availableCompanies: [ResearchCompany] {
        store.companies.filter { company in !positions.contains { $0.symbol == company.symbol } }
    }

    private var canSearchListings: Bool { !isSample && store.mode != .demo }

    private func save(_ rows: [PortfolioPosition]) -> Bool {
        if isSample { samplePositions = rows.sorted { $0.symbol < $1.symbol }; return true }
        do { try book.replace(with: rows); error = nil; return true }
        catch { self.error = "Couldn’t save this change. Reopen Portfolio to reload the saved positions."; return false }
    }

    private var combinedStockEntry: some View {
        let rows = ManualPositionsByStock.rows(in: book.portfolios, directory: ResearchCompany.initial)
        return NavigationLink {
            List(rows) { stock in
                NavigationLink {
                    combinedStockDetails(stock)
                } label: {
                    let name = stock.company?.displayName ?? stock.listing?.name ?? stock.positions.first?.name
                    HoldingRowLabel(ticker: stock.symbol,
                                    subtitle: [name, stock.listing?.exchange, stock.currency].compactMap { $0 }.joined(separator: " · "),
                                    amount: .init(basis: "Shares", text: shareCount(stock.shares), value: stock.shares,
                                                  context: stock.id))
                }
                .accessibilityIdentifier("portfolio.combinedStock.\(stock.id)")
            }
            .navigationTitle("Positions by stock").navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack {
                Label("Positions by stock", systemImage: "square.stack")
                    .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier("portfolio.combinedStocks")
    }

    private func combinedStockDetails(_ stock: ManualPositionsByStock.Row) -> some View {
        List {
            Section {
                LabeledContent("Total shares", value: shareCount(stock.shares))
                    .font(.kea(.headline))
                    .accessibilityIdentifier("portfolio.combinedStock.shares")
                LabeledContent("Average cost", value: stock.averageCost.map { money($0, stock.currency) } ?? "Incomplete")
                if let cost = stock.cost { LabeledContent("Cost basis", value: money(cost, stock.currency)) }
                if let imported = stock.importedValue {
                    LabeledContent("Imported value", value: money(imported.amount, stock.currency))
                    Text("Shares valued in your CSV reports for \(ResearchDate.display(imported.day))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            } header: {
                Text([stock.listing?.exchange, stock.currency].compactMap { $0 }.joined(separator: " · "))
            }
            Section("Portfolios") {
                ForEach(stock.positions) { account in
                    NavigationLink {
                        holdingDetailList(account.position, heading: account.name)
                    } label: {
                        let shares = "\(shareCount(account.position.shares)) \(account.position.shares == 1 ? "share" : "shares")"
                        HoldingRowLabel(ticker: account.name, subtitle: shares,
                                        amount: holdingAmount(account.position, scope: account.portfolioID))
                    }
                    .accessibilityIdentifier("portfolio.combinedStock.account.\(account.portfolioID)")
                }
            }
            if let listing = stock.listing {
                NavigationLink("Open \(stock.symbol) research") { SECListingView(listing: listing) }
            } else if let company = stock.company, let openCompany {
                Button("Open \(stock.symbol) research") { openCompany(company.symbol) }
            } else if let company = stock.company, embedded {
                NavigationLink("Open \(stock.symbol) research") {
                    CompanyHub(company: company, originTab: .portfolio, startingSection: .overview, startingFinancials: .init())
                }
            }
        }
        .monospacedDigit()
        .navigationTitle("\(stock.symbol) positions").navigationBarTitleDisplayMode(.inline)
    }

    private func shareCount(_ shares: Decimal) -> String {
        shares.formatted(.number.precision(.fractionLength(0...8)))
    }

    private var combinedPositions: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(book.portfolios) { portfolio in
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeader(title: portfolio.name).padding(.bottom, 4)
                    ForEach(portfolio.positions) { position in
                        holdingRow(position, scope: portfolio.id, canEdit: false)
                        Hairline()
                    }
                    if portfolio.positions.isEmpty {
                        Text("No positions").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .accessibilityIdentifier("portfolio.allPositions")
    }

    private var quotedPrices: [String: (price: Decimal, currency: String)] {
        let expected = isSample ? "sample" : market?.id
        guard let expected, quotedSession == expected else { return [:] }
        return quotes.compactMapValues { snapshot in
            guard let price = snapshot.price?.value, snapshot.feed != nil, snapshot.asOf != nil else { return nil }
            return (price: price, currency: snapshot.currency)
        }
    }

    @ViewBuilder private var priceChanges: some View {
        let expected = isSample ? "sample" : market?.id
        let selected = showsAll ? book.portfolios.flatMap(\.positions) : positions
        if let expected, quotedSession == expected {
            let rows = selected.map { position in
                PortfolioPriceChanges.Holding(id: position.listing?.id ?? position.symbol, symbol: position.symbol,
                    shares: position.shares, quote: position.currency == "USD" ? quotes[position.listing?.id ?? position.symbol] : nil)
            }
            if let change = PortfolioPriceChanges.estimate(rows) {
                PortfolioPriceChangesOverview(change: change, reportedCount: selected.count)
            }
        }
    }

    private var portfolioHeadline: some View {
        let holdings = Dictionary(grouping: positions, by: \.currency)
        let costs = PortfolioPosition.costs(positions)
        let values = PortfolioPosition.marketValues(positions, quotes: quotedPrices)
        let imported = PortfolioPosition.importedValues(positions)
        let context = isSample ? "sample" : (showsAll ? "all" : book.activeID)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(holdings.keys.sorted(), id: \.self) { currency in
                VStack(alignment: .leading, spacing: 4) {
                    let cost = costs[currency]
                    if let value = values[currency] {
                        PortfolioHeadlineValue(label: "Market value", text: money(value, currency), value: value,
                                               context: "manual|\(context)|\(currency)|market|\(quotedSession ?? "")",
                                               change: cost.flatMap { headlineChange(value, cost: $0, currency: currency, imported: false) })
                        if let cost {
                            Text("Cost basis  \(money(cost, currency))").font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        }
                    } else if let value = imported[currency] {
                        PortfolioHeadlineValue(label: "Imported holdings value", text: money(value.amount, currency), value: value.amount,
                                               context: "manual|\(context)|\(currency)|imported|\(value.fileID)",
                                               change: cost.flatMap { headlineChange(value.amount, cost: $0, currency: currency, imported: true) })
                        Text("From your CSV · \(ResearchDate.display(value.day))")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("portfolio.importedValue.\(currency)")
                        if let cost {
                            Text("Cost basis  \(money(cost, currency))").font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        }
                    } else if let cost, showsAll {
                        FinancialNumberText(text: "Cost basis  \(money(cost, currency))", value: cost,
                                            contextID: "manual|\(context)|\(currency)|cost")
                            .font(.display(.title2, weight: .regular)).monospacedDigit()
                    } else if let cost {
                        PortfolioHeadlineValue(label: "Total cost basis", text: money(cost, currency), value: cost,
                                               context: "manual|\(context)|\(currency)|cost")
                    } else if let count = holdings[currency]?.count {
                        Text("\(count) \(currency) \(count == 1 ? "holding" : "holdings")")
                            .font(.display(.title2, weight: .regular))
                    }
                    if cost == nil {
                        Text("Add the missing average costs to see \(currency) cost basis.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
            }
            if !isSample && holdings.keys.contains(where: { values[$0] == nil && imported[$0] == nil }) {
                Text("Market value needs checked prices for all holdings in a currency.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("portfolio.headline")
    }

    private func headlineChange(_ value: Decimal, cost: Decimal, currency: String, imported: Bool) -> HoldingRowAmount.Change? {
        guard let change = PortfolioPosition.ValueChange(value: value, savedCost: cost) else { return nil }
        return .formatted(change, currency: currency, imported: imported, locale: locale)
    }

    @ViewBuilder private var homeValueHistory: some View {
        let selected = showsAll ? book.portfolios : book.portfolios.filter { $0.id == book.activeID }
        let groups = CombinedImportedHistory.groups(for: selected).filter { !$0.points.isEmpty }
        if groups.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("Value over time").font(.kea(.subheadline, weight: .semibold))
                Text(showsAll ? "Import reports with shared dates to chart the combined value."
                     : "Import dated holdings reports to chart value over time.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if !showsAll {
                    Button("Import a holdings report", action: openCSVImport)
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                }
            }
        } else {
            ManualPortfolioHomeHistory(groups: groups, scope: showsAll ? "all" : book.activeID)
                .id(showsAll ? "all" : book.activeID)
        }
    }

    @ViewBuilder private var importedHistoryEntry: some View {
        if showsAll && book.portfolios.contains(where: { !($0.importedSnapshots ?? []).isEmpty }) {
            let groups = CombinedImportedHistory.groups(for: book.portfolios)
            NavigationLink {
                CombinedImportedPortfolioHistory(portfolios: book.portfolios, groups: groups)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Imported value history", systemImage: "chart.xyaxis.line")
                        .font(.kea(.subheadline, weight: .semibold))
                    Text("Shared report dates across portfolios")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("portfolio.combinedImportedHistory")
        } else if !isSample && !showsAll && addingCompany == nil && addingListing == nil,
           let history = book.portfolios.first(where: { $0.id == book.activeID })?.importedSnapshots,
           let latest = history.max(by: { $0.day < $1.day }) {
            let currencies = Set(history.map(\.currency))
            let earlier = currencies.count == 1 ? history.filter { $0.day < latest.day }.max(by: { $0.day < $1.day }) : nil
            NavigationLink {
                ImportedPortfolioHistory(portfolioID: book.activeID, name: portfolioName, history: history).id(book.activeID)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Imported value history", systemImage: "chart.xyaxis.line")
                            .font(.kea(.subheadline, weight: .semibold))
                        if let earlier, let difference = PortfolioValueDifference(amount: latest.amount, date: latest.day,
                                                                                    baseline: earlier.amount, baselineDate: earlier.day) {
                            let parts = difference.formattedParts(currency: latest.currency, locale: locale)
                            ChangeTint.paired(amount: parts.amount, percent: parts.percent, amountChange: difference.amount,
                                              percentChange: difference.fraction.map { $0 * 100 })
                                .font(.kea(.headline)).monospacedDigit()
                            Text("Change in reported value · \(ResearchDate.display(earlier.day)) to \(ResearchDate.display(latest.day))")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        } else {
                            Text(currencies.count > 1 ? "Separate histories for \(currencies.count) currencies"
                                 : "Latest report · \(ResearchDate.display(latest.day))")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.kea(.caption2)).foregroundStyle(Palette.muted)
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("portfolio.importedHistory")
        }
    }

    private var allocationLinks: some View {
        let options = PortfolioPosition.allocationBases(positions, quotes: quotedPrices)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(options.keys.sorted(), id: \.self) { currency in
                if let allocations = options[currency], let selected = allocations.first {
                    NavigationLink {
                        PositionAllocationView(scope: scopeName, allocations: allocations, isSample: isSample)
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Holdings allocation").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                Text("\(currency) · \(selected.basis.rawValue)")
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                                if let largest = selected.holdings.first, let weight = selected.weight(of: largest) {
                                    Text("\(largest.symbol) · \(weight.formatted(.percent.precision(.fractionLength(0...1)).locale(locale))) of holdings")
                                        .font(.kea(.footnote)).foregroundStyle(Palette.ink).monospacedDigit()
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("portfolio.allocation.\(currency)")
                }
            }
        }
    }

    private func money(_ value: Decimal, _ currency: String) -> String {
        "\(currency) \(value.formatted(.number.precision(.fractionLength(2...4))))"
    }

    private func importSummary(_ position: PortfolioPosition) -> String {
        let shares = "\(PositionsCSV.canonical(position.shares)) shares"
        guard let average = position.averageCost else { return "\(shares) · \(position.currency) · cost unknown" }
        return "\(shares) at \(position.currency) \(PositionsCSV.canonical(average))"
    }

    private func quote(_ position: PortfolioPosition) -> (price: Decimal, currency: String, feed: String, attribution: String)? {
        let expected = isSample ? "sample" : market?.id
        guard let expected, quotedSession == expected, let snapshot = quotes[position.quoteID],
              let price = snapshot.price?.value, let feed = snapshot.feed, let date = snapshot.asOf else { return nil }
        return (price, snapshot.currency, feed, "\(feed) · \(date.formatted(date: .abbreviated, time: .shortened))")
    }

    /// Empty manual portfolio: an immediate choice of a stock or a holdings report on the brand field,
    /// then a linked brokerage and the labeled sample. Nothing is saved until the reader confirms.
    private var emptyFirstView: some View {
        let canAdd = !availableCompanies.isEmpty || canSearchListings
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Manual portfolio · \(portfolioName)")
                    .font(.mono(.caption, weight: .semibold)).tracking(0.6).textCase(.uppercase)
                    .foregroundStyle(Palette.muted)
                Text("Start with what you own").font(.display(.title2)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Kept on this iPhone. Kea then shows each holding’s filed results, news and changes.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 10) { firstChoices(canAdd: canAdd) }
                    VStack(alignment: .leading, spacing: 10) { firstChoices(canAdd: canAdd) }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 18))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("portfolio.first")

            VStack(alignment: .leading, spacing: 4) {
                if let openLinked {
                    Button(action: openLinked) {
                        Label("Link a brokerage account (read-only)", systemImage: "link")
                            .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("portfolio.first.linked")
                    Hairline()
                }
                Button { isSample = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "flask").foregroundStyle(Palette.sample).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Try the sample portfolio").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text("Fictional holdings and prices, labeled as samples").font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("portfolio.openSample")
            }
        }
    }

    @ViewBuilder private func firstChoices(canAdd: Bool) -> some View {
        if canAdd {
            firstChoice("Add a stock", detail: "Search a ticker, then enter shares and average cost.", symbol: "plus.circle",
                        identifier: "portfolio.add") { editor = Editor(existing: nil) }
        }
        firstChoice("Import a holdings report", detail: "A CSV from your broker. You review every row before anything is saved.",
                    symbol: "doc.text", identifier: "portfolio.importEmpty", action: openCSVImport)
    }

    private func firstChoice(_ title: String, detail: String, symbol: String, identifier: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.kea(.title3)).foregroundStyle(Self.choiceInk).accessibilityHidden(true)
                Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Self.choiceInk)
                Text(detail).font(.kea(.caption)).foregroundStyle(Self.choiceInk.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(KeaField.onField, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private static let choiceInk = Color(red: 0x04 / 255, green: 0x05 / 255, blue: 0x25 / 255)

    @ViewBuilder private var addPositionButton: some View {
        let button = Button("Add position") { editor = Editor(existing: nil) }
        if positions.isEmpty { button.buttonStyle(PrimaryButtonStyle()) }
        else { button.buttonStyle(SecondaryButtonStyle()) }
    }

    private func holdingRow(_ position: PortfolioPosition, scope: String, canEdit: Bool = true) -> some View {
        let connected = PrivateWatchlistSelection.isActive(connected: owner.isConnected, mode: store.mode)
        let company = connected ? owner.companies.first { $0.symbol == position.symbol } : store.company(position.symbol)
        let canOpenCompany = company != nil && (openCompany != nil || embedded)
        let shares = "\(position.shares.formatted()) \(position.shares == 1 ? "share" : "shares")"
        let amount = holdingAmount(position, scope: scope)
        let summary = HoldingRowLabel(ticker: position.symbol, subtitle: shares, amount: amount)
        return HStack(spacing: 4) {
            Group {
                if let listing = position.listing {
                    NavigationLink { SECListingView(listing: listing) } label: { summary }
                } else if canOpenCompany, let openCompany {
                    Button { openCompany(position.symbol) } label: { summary }
                } else if canOpenCompany {
                    NavigationLink(value: Route.company(position.symbol)) { summary }
                } else {
                    Button { detailedPosition = position } label: { summary }
                }
            }
            .buttonStyle(RowPressStyle())
            .foregroundStyle(Palette.ink)
            .accessibilityLabel(position.listing != nil || canOpenCompany
                                ? "Open \(position.symbol) research" : "\(position.symbol) details")
            .accessibilityValue([shares, amount?.accessibilityValue].compactMap { $0 }.joined(separator: ", "))
            Menu {
                Button("Position details") { detailedPosition = position }
                if embedded && !isSample && store.mode != .demo && position.currency == "USD" {
                    if let listing = position.listing {
                        Button("Price alerts") { router.push(.listingPriceAlerts(listing), in: .portfolio) }
                    } else if company != nil {
                        Button("Price alerts") { router.push(.priceAlerts(symbol: position.symbol), in: .portfolio) }
                    }
                }
                if canEdit {
                    Button("Edit position") { editor = Editor(existing: position) }
                    Button("Remove position", role: .destructive) { deleting = position }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.kea(.body, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Manage \(position.symbol)")
        }
    }

    private func holdingAmount(_ position: PortfolioPosition, scope: String) -> HoldingRowAmount? {
        let context = "\(scope)|\(position.quoteID)|\(position.currency)"
        if let quote = quote(position), let value = position.valuation(price: quote.price, currency: quote.currency) {
            return .init(basis: "Market value", text: money(value.market, position.currency), value: value.market,
                         context: "\(context)|market|\(quotedSession ?? "")|\(quote.feed)",
                         change: .make(for: position, value: value.market, currency: quote.currency, imported: false))
        }
        if let reported = position.importedValue {
            return .init(basis: "CSV · \(ResearchDate.display(reported.day))", text: money(reported.amount, position.currency),
                         value: reported.amount, context: "\(context)|imported|\(reported.fileID)",
                         change: .make(for: position, value: reported.amount, currency: position.currency, imported: true))
        }
        if let cost = position.cost {
            return .init(basis: "Cost basis", text: money(cost, position.currency), value: cost, context: "\(context)|cost")
        }
        return nil
    }

    private func holdingDetails(_ position: PortfolioPosition) -> some View {
        NavigationStack {
            holdingDetailList(position, heading: "Position")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { detailedPosition = nil } }
                }
        }
    }

    private func holdingDetailList(_ position: PortfolioPosition, heading: String) -> some View {
        List {
            Section(heading) {
                LabeledContent("Shares", value: position.shares.formatted())
                LabeledContent("Average cost", value: position.averageCost.map { money($0, position.currency) } ?? "Unknown")
                if let cost = position.cost {
                    LabeledContent("Cost basis", value: money(cost, position.currency))
                }
            }
            if let quote = quote(position), let value = position.valuation(price: quote.price, currency: quote.currency) {
                Section {
                    LabeledContent("Market value", value: money(value.market, position.currency))
                    LabeledContent("Price per share", value: money(quote.price, position.currency))
                    if let change = HoldingRowAmount.Change.make(for: position, value: value.market, currency: quote.currency, imported: false) {
                        LabeledContent(change.label) { change.styledText.monospacedDigit() }
                    }
                } footer: { Text(quote.attribution) }
            } else if let imported = position.importedValue {
                Section {
                    LabeledContent("Reported value", value: money(imported.amount, position.currency))
                    if let change = HoldingRowAmount.Change.make(for: position, value: imported.amount, currency: position.currency, imported: true) {
                        LabeledContent(change.label) { change.styledText.monospacedDigit() }
                    }
                } header: { Text("Last imported value") } footer: {
                    Text("From your CSV · \(ResearchDate.display(imported.day))")
                }
            } else {
                Section("Market value") {
                    Text("Awaiting a \(position.currency) quote").foregroundStyle(Palette.muted)
                }
            }
            if !isSample && store.mode != .demo {
                if let listing = position.listing {
                    HoldingUpdatesEntry(symbol: listing.symbol, holding: .init(symbol: listing.symbol, exchange: listing.exchange),
                                        issuer: listing.cik)
                } else if let company = store.company(position.symbol) ?? owner.companies.first(where: { $0.symbol == position.symbol }) {
                    HoldingUpdatesEntry(symbol: company.symbol, company: company)
                }
                let directory = owner.isConnected ? owner.companies : store.companies
                let listing = PortfolioComparisonListing.manual(position, directory: directory)
                let peers = positions.compactMap { PortfolioComparisonListing.manual($0, directory: directory) }
                let scoped = listing.flatMap {
                    PortfolioComparisonEntry.AnchoredScope(name: scopeName, anchor: .init($0), holdings: peers.map(PortfolioComparisonEntry.Holding.init),
                                                           usesConnection: owner.isConnected)
                }
                HoldingComparisonEntry(listing: listing, scoped: scoped)
            }
        }
        .monospacedDigit()
        .navigationTitle("\(position.symbol) position").navigationBarTitleDisplayMode(.inline)
    }

    private struct QuoteRequest: Hashable {
        let sample: Bool
        let session: String?
        let symbols: [String]
        let listings: [SECListing]
        let refresh: Int
    }

    @MainActor private func fetchQuotes() async {
        if isSample {
            quotedSession = "sample"
            quotes = Dictionary(uniqueKeysWithValues: positions.map {
                ($0.symbol, SampleMarketSeries.snapshot(symbol: $0.symbol, range: .day))
            })
            return
        }
        guard let market else { quotes = [:]; quotedSession = nil; return }
        if quotedSession != market.id {
            quotes = [:]
            quotedSession = market.id
        }
        let symbols = quoteSymbols
        let listed = quoteListings
        // Preserve checked values during a refresh of the same session. Every result below is
        // accumulated for this selection before it replaces the prior selection's quote cache.
        var refreshed: [String: MarketSnapshot] = [:]
        for symbol in symbols {
            let snapshot = try? await market.load(symbol, .day)
            guard !Task.isCancelled, quotedSession == market.id else { return }
            if let snapshot, snapshot.ticker == symbol, snapshot.availability == .available {
                refreshed[symbol] = snapshot
            }
        }
        let expected = Set(listed.map(\.id))
        for batch in LinkedAccountPricing.batches(listedPortfolioScope(listed).holdings) {
            let returned = try? await owner.readListingQuotes(batch)
            guard !Task.isCancelled, quotedSession == market.id else { return }
            guard let returned else { continue }
            for response in returned.values where expected.contains(response.listing.id) && response.snapshot.availability == .available {
                refreshed[response.listing.id] = response.snapshot
            }
        }
        guard !Task.isCancelled, quotedSession == market.id, symbols == quoteSymbols, listed == quoteListings else { return }
        quotes = refreshed
    }

    private func listedPortfolioScope(_ listings: [SECListing]) -> (holdings: [HeldSECListing], issuers: [String: String]) {
        let groups = Dictionary(grouping: listings, by: { HeldSECListing(symbol: $0.symbol, exchange: $0.exchange).id })
        let matches = groups.compactMapValues { rows -> SECListing? in
            guard Set(rows.map(\.cik)).count == 1 else { return nil }
            return rows.min { $0.id < $1.id }
        }
        let holdings = matches.values.map { HeldSECListing(symbol: $0.symbol, exchange: $0.exchange) }.sorted { $0.id < $1.id }
        return (holdings, matches.mapValues(\.cik))
    }
}

/// Map another holdings export's columns to Kea's ticker, quantity, cost and currency. Suggestions come only from
/// exact recognizable names; every choice is editable. Cancel commits nothing.
private struct HoldingsMappingSheet: View {
    let table: HoldingsCSVMapping.Table
    let book: PositionBook
    let directory: [ResearchCompany]
    let onReview: (PositionBook.ImportReview) -> Void
    let onReviewAccounts: (PositionBook.AccountsImportReview) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var mapping: HoldingsCSVMapping.Mapping
    @State private var allAccounts = false
    @State private var issue: String?
    @State private var valuationDate = Date.now
    @State private var valuationDateConfirmed = false
    @State private var valuationFileID = UUID()
    @State private var choices: [MatchID: [SECListing]]? = nil
    @State private var verified: [MatchID: SECListing] = [:]
    @State private var lookup: Task<Void, Never>?

    private struct MatchID: Hashable {
        let account: String?
        let symbol: String
    }

    private struct MatchRequest {
        let account: String?
        let candidate: HoldingsCSVMapping.ListingCandidate
        var id: MatchID { .init(account: account, symbol: candidate.symbol) }
    }

    init(table: HoldingsCSVMapping.Table, book: PositionBook, directory: [ResearchCompany],
         onReview: @escaping (PositionBook.ImportReview) -> Void, onReviewAccounts: @escaping (PositionBook.AccountsImportReview) -> Void) {
        self.table = table
        self.book = book
        self.directory = directory
        self.onReview = onReview
        self.onReviewAccounts = onReviewAccounts
        _mapping = State(initialValue: HoldingsCSVMapping.suggest(table.header))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                mappingForm
                    .onChange(of: issue) { _, issue in
                        if issue != nil { proxy.scrollTo("holdingsMappingIssue", anchor: .top) }
                    }
            }
            .navigationTitle(isMatching ? "Match stocks" : "Map columns").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isMatching { Button("Back", action: resetLookup) }
                    else { Button("Cancel") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Review") { review() }
                    .disabled(lookup != nil)
                    .accessibilityIdentifier("portfolio.csv.mapping.review")
                }
            }
            .onChange(of: mapping) { _, _ in resetLookup() }
            .onChange(of: allAccounts) { _, _ in resetLookup() }
            .onChange(of: valuationDate) { _, _ in resetLookup() }
            .onChange(of: valuationDateConfirmed) { _, _ in resetLookup() }
            .onChange(of: owner.sessionID) { _, _ in resetLookup() }
            .onDisappear { lookup?.cancel() }
        }
    }

    private var mappingForm: some View {
        Form {
            if let issue {
                Section { Text(issue).foregroundStyle(Palette.caution) }
                    .id("holdingsMappingIssue")
            }
            if let choices, !choices.isEmpty {
                Section {
                    ForEach(choices.keys.sorted(by: { ($0.account ?? "", $0.symbol) < ($1.account ?? "", $1.symbol) }), id: \.self) { id in
                        Picker(id.account.map { "\(id.symbol) · \($0)" } ?? id.symbol,
                               selection: Binding(get: { verified[id] }, set: { verified[id] = $0 })) {
                            Text("Leave out").tag(SECListing?.none)
                            ForEach(choices[id] ?? []) { listing in
                                Text("\(listing.name) · \(listing.exchange)").tag(SECListing?.some(listing))
                            }
                        }
                        .accessibilityIdentifier("portfolio.csv.listing.\(id.symbol)")
                    }
                } header: {
                    Text("Match listings")
                } footer: {
                    Text(owner.isConnected ? "Choose the exact listing for each stock you want to include."
                         : "Choose the exact listing from Kea’s included SEC archive for each stock you want to include.")
                }
            } else {
                mappingFields
                if lookup != nil { ProgressView("Checking stock listings") }
            }
        }
    }

    private var isMatching: Bool { choices?.isEmpty == false }

    @ViewBuilder private var mappingFields: some View {
        let accounts = HoldingsCSVMapping.accounts(table, mapping: mapping)
        Section {
            column("Ticker", selection: $mapping.symbol, optional: false)
            column("Quantity", selection: $mapping.quantity, optional: false)
            column("Cost", selection: $mapping.cost, optional: true)
            if mapping.cost != nil {
                Picker("Cost means", selection: $mapping.costMode) {
                    ForEach(HoldingsCSVMapping.CostMode.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            column("Currency", selection: $mapping.currency, optional: true)
            column("Account", selection: $mapping.account, optional: true)
            column("Exchange", selection: $mapping.exchange, optional: true)
            if HoldingsCSVMapping.suggest(table.header).issuer != nil {
                column("SEC issuer", selection: $mapping.issuer, optional: true)
            }
        } header: { Text("Columns in this file") } footer: {
            Text("Ticker and quantity are required. Average cost is optional. Kea can look up tickers to verify listings. Account names and financial values stay on this device.")
        }
        Section("Dated market values") {
            column("Market value", selection: $mapping.marketValue, optional: true)
                .accessibilityIdentifier("portfolio.csv.marketValue")
            if mapping.marketValue != nil {
                DatePicker("Date on report", selection: $valuationDate, in: ...Date.now, displayedComponents: .date)
                    .accessibilityIdentifier("portfolio.csv.valueDate")
                    .onChange(of: valuationDate) { _, _ in valuationDateConfirmed = false }
                Toggle("This date matches the report", isOn: $valuationDateConfirmed)
                    .accessibilityIdentifier("portfolio.csv.valueDateConfirmed")
            }
        }
        if mapping.currency == nil {
            Section("Currency for this file") {
                Picker("Currency", selection: $mapping.defaultCurrency) {
                    Text("Choose").tag(String?.none)
                    ForEach(PortfolioPosition.currencies, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
        }
        if accounts.count > 1 {
            Section("Accounts to import") {
                Picker("Accounts to import", selection: $allAccounts) {
                    Text("One account").tag(false)
                    Text("All accounts").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("portfolio.csv.accounts")
                if allAccounts {
                    Text("Review and name a separate portfolio for each account.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                } else {
                    Picker("Account", selection: $mapping.accountFilter) {
                        Text("Choose one").tag(String?.none)
                        ForEach(accounts, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                }
            }
        }
    }

    private func resetLookup() {
        lookup?.cancel()
        lookup = nil
        choices = nil
        verified = [:]
        issue = nil
    }

    private func review() {
        var mapping = self.mapping
        if valuationDateConfirmed {
            mapping.valuationDay = ImportedPositionValue.day(for: valuationDate)
            mapping.valuationFileID = valuationFileID
        }
        do {
            if allAccounts && HoldingsCSVMapping.accounts(table, mapping: mapping).count > 1 {
                var byAccount: [String: [String: SECListing]] = [:]
                for (id, listing) in verified {
                    if let account = id.account { byAccount[account, default: [:]][id.symbol] = listing }
                }
                let draft = try book.reviewAccounts(mapped: table, mapping: mapping, directory: directory, verified: byAccount)
                let requests = draft.allAccounts.flatMap { account in
                    account.result.listingCandidates.map { MatchRequest(account: account.id, candidate: $0) }
                }
                if choices == nil, !requests.isEmpty {
                    startLookup(requests)
                } else {
                    onReviewAccounts(draft)
                }
            } else {
                let single = verified.reduce(into: [String: SECListing]()) { listings, item in
                    if item.key.account == nil { listings[item.key.symbol] = item.value }
                }
                let draft = try book.review(mapped: table, mapping: mapping, directory: directory, verified: single)
                let requests = draft.listingCandidates.map { MatchRequest(account: nil, candidate: $0) }
                if choices == nil, !requests.isEmpty {
                    startLookup(requests)
                } else {
                    onReview(draft)
                }
            }
        } catch let failure as PositionsCSV.Issue {
            issue = failure.message
        } catch {
            issue = "The portfolio couldn’t be read. Reopen Portfolio and try again."
        }
    }

    private func startLookup(_ requests: [MatchRequest]) {
        let session = owner.sessionID
        let connected = owner.isConnected
        let requestMapping = mapping
        let requestAllAccounts = allAccounts
        lookup = Task { @MainActor in
            var needsChoice: [MatchID: [SECListing]] = [:]
            var automatic: [MatchID: SECListing] = [:]
            var received: [String: [SECListing]] = [:]
            for request in requests {
                guard !Task.isCancelled, owner.sessionID == session, mapping == requestMapping, allAccounts == requestAllAccounts else { return }
                let candidate = request.candidate
                let listings: [SECListing]
                if let cached = received[candidate.symbol] {
                    listings = cached
                } else {
                    guard received.count < 30 else { continue }
                    listings = connected
                        ? (try? await owner.searchSECListings(candidate.symbol))?.listings ?? []
                        : IncludedReportedScreens.exactListings(symbol: candidate.symbol)
                    received[candidate.symbol] = listings
                }
                let knownIssuer = directory.first(where: { $0.symbol == candidate.symbol })?.cik
                let matches = listings.filter {
                    $0.symbol == candidate.symbol && (candidate.exchange == nil || $0.exchange == candidate.exchange)
                        && (candidate.cik == nil || $0.cik == candidate.cik)
                        && (knownIssuer == nil || $0.cik == knownIssuer)
                }
                if candidate.exchange != nil, matches.count == 1, let listing = matches.first {
                    automatic[request.id] = listing
                } else if !matches.isEmpty {
                    needsChoice[request.id] = matches
                }
            }
            guard !Task.isCancelled, owner.sessionID == session, mapping == requestMapping, allAccounts == requestAllAccounts else { return }
            choices = needsChoice
            verified = automatic
            lookup = nil
            if needsChoice.isEmpty { review() }
        }
    }

    private func column(_ title: String, selection: Binding<Int?>, optional: Bool) -> some View {
        Picker(title, selection: selection) {
            Text(optional ? "None" : "Choose").tag(Int?.none)
            ForEach(Array(table.header.enumerated()), id: \.offset) { index, name in
                Text(name.isEmpty ? "Column \(index + 1)" : name).tag(Int?.some(index))
            }
        }
    }
}

private struct HoldingsAccountsReview: View {
    let review: PositionBook.AccountsImportReview
    let confirm: ([String: String]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var names: [String: String]
    @State private var issue: String?

    init(review: PositionBook.AccountsImportReview, confirm: @escaping ([String: String]) throws -> Void) {
        self.review = review
        self.confirm = confirm
        _names = State(initialValue: Dictionary(uniqueKeysWithValues: review.importable.map { ($0.id, $0.suggestedName) }))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if review.unassigned > 0 {
                        Text("\(review.unassigned) of the file’s rows have no account and were skipped.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    if let issue { Text(issue).foregroundStyle(Palette.caution) }
                } header: {
                    Text("\(review.importable.count) new portfolios")
                }
                ForEach(review.allAccounts) { account in
                    Section {
                        if !account.result.positions.isEmpty {
                            TextField("Portfolio name", text: Binding(get: { names[account.id] ?? "" }, set: { names[account.id] = $0 }))
                                .font(.kea(.headline))
                            ForEach(account.result.positions) { position in
                                VStack(alignment: .leading, spacing: 3) {
                                    LabeledContent(position.symbol, value: "\(PositionsCSV.canonical(position.shares)) shares")
                                        .font(.kea(.subheadline)).monospacedDigit()
                                    if let cost = position.averageCost {
                                        Text("\(cost.formatted(.currency(code: position.currency))) average cost")
                                            .font(.kea(.footnote)).monospacedDigit().foregroundStyle(Palette.muted)
                                    }
                                    ImportedHoldingValue(position: position)
                                }
                            }
                        } else {
                            Text("No stock positions ready to import.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                        if !account.result.unknown.isEmpty {
                            Text("\(account.result.unknown.joined(separator: ", ")) need listing verification and will be skipped.")
                                .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                        }
                    } header: {
                        Text("From \(account.id)")
                    }
                }
            }
            .navigationTitle("Review accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import portfolios") {
                        do { try confirm(names) }
                        catch PositionBook.Failure.changed { issue = "Your portfolios changed during the review. Open the file again." }
                        catch PositionBook.Failure.invalid { issue = "Choose a different name for each portfolio. Use up to 60 characters." }
                        catch { issue = "Kea couldn’t save the portfolios. Try again." }
                    }
                    .disabled(names.isEmpty || names.values.contains { PositionBook.cleanName($0) == nil })
                    .accessibilityIdentifier("portfolio.csv.confirmAll")
                }
            }
        }
    }
}

/// Add or edit one manual position.
private struct PositionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let existing: PortfolioPosition?
    let choices: [ResearchCompany]
    /// Company-page entry: the stock is fixed and the reader picks a portfolio.
    var placement: PositionQuickAdd? = nil
    var portfolios: [NamedPortfolio] = []
    var initialPortfolio = ""
    var canSearchListings = false
    var heldSymbols: Set<String> = []
    /// (position, target portfolio for a placement, the saved position the reader chose to edit)
    let commit: (PortfolioPosition, String?, PortfolioPosition?) throws -> Void
    @State private var started = false
    @State private var portfolioID = ""
    @State private var editingSaved = false
    @State private var ticker = ""
    @State private var selectedListing: SECListing?
    @State private var shares = ""
    @State private var price = ""
    @State private var currency = "USD"
    @State private var error: String?

    private var result: PortfolioPosition? {
        guard let units = PortfolioPosition.input(shares, locale: locale) else { return nil }
        let cost = PortfolioPosition.input(price, locale: locale)
        guard price.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cost != nil else { return nil }
        let previous = placement != nil ? saved : existing
        let imported = previous.flatMap { $0.shares == units && $0.currency == currency ? $0.importedValue : nil }
        let position = PortfolioPosition(symbol: ticker, shares: units, averageCost: cost, currency: currency,
                                         listing: placement?.listing ?? existing?.listing ?? selectedListing, importedValue: imported)
        return position.valid ? position : nil
    }

    /// The position already saved for the fixed stock in the chosen portfolio.
    private var saved: PortfolioPosition? {
        guard let placement else { return nil }
        return portfolios.first { $0.id == portfolioID }?.positions.first { $0.symbol == placement.company.symbol }
    }
    private var blocked: Bool { saved != nil && !editingSaved }
    private var savedDifferentListing: Bool {
        guard let retained = saved?.listing, let placement else { return false }
        return retained.id != placement.listing?.id
    }
    private var title: String {
        if placement != nil { return editingSaved ? "Edit position" : "Add to portfolio" }
        return existing == nil ? "Add position" : "Edit position"
    }

    private func load(_ position: PortfolioPosition) {
        let format = Decimal.FormatStyle.number.grouping(.never).precision(.fractionLength(0...8)).locale(locale)
        shares = position.shares.formatted(format)
        price = position.averageCost?.formatted(format) ?? ""
        currency = position.currency
    }

    var body: some View {
        NavigationStack {
            Form {
                if let placement {
                    Section {
                        LabeledContent("Stock", value: "\(placement.company.symbol) · \(placement.company.displayName)")
                        LabeledContent("SEC issuer", value: "CIK \(placement.company.cik)")
                        if let listing = placement.listing { LabeledContent("Exchange", value: listing.exchange) }
                        Picker("Portfolio", selection: $portfolioID) {
                            ForEach(portfolios) { portfolio in Text(portfolio.name).tag(portfolio.id) }
                        }
                    } footer: {
                        Text("Stored on this device. The same stock in another portfolio stays a separate position.")
                    }
                    if let saved, !editingSaved {
                        Section("Already in this portfolio") {
                            if let average = saved.averageCost, let cost = saved.cost {
                                Text("\(saved.symbol) · \(saved.shares.formatted()) shares at \(saved.currency) \(average.formatted()) average cost")
                                Text("Cost basis \(saved.currency) \(cost.formatted())").foregroundStyle(Palette.muted)
                            } else {
                                Text("\(saved.symbol) · \(saved.shares.formatted()) shares · cost unknown")
                            }
                            if savedDifferentListing {
                                Text("This ticker is saved under a different listing. Choose another portfolio.").foregroundStyle(Palette.muted)
                            } else {
                                Button("Edit this position") { load(saved); editingSaved = true }
                            }
                        }
                    }
                } else if let existing { LabeledContent("Stock", value: existing.symbol) }
                else {
                    if let selectedListing {
                        LabeledContent("Stock", value: "\(selectedListing.symbol) · \(selectedListing.name)")
                        LabeledContent("Exchange", value: selectedListing.exchange)
                    } else if !choices.isEmpty {
                        Picker("Stock", selection: $ticker) {
                            ForEach(choices) { company in Text("\(company.symbol) · \(company.displayName)").tag(company.symbol) }
                        }
                    }
                    if canSearchListings {
                        NavigationLink {
                            PositionStockSearch(heldSymbols: heldSymbols) { listing in
                                selectedListing = listing
                                ticker = listing.symbol
                            }
                        } label: {
                            Label(selectedListing == nil ? "Find a stock" : "Choose a different stock", systemImage: "magnifyingglass")
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("portfolio.add.findStock")
                    }
                }
                if !blocked {
                    Section {
                        TextField("Number of shares", text: $shares).keyboardType(.decimalPad)
                        TextField("Average cost per share", text: $price).keyboardType(.decimalPad)
                        Picker("Currency", selection: $currency) {
                            ForEach(PortfolioPosition.currencies, id: \.self) { Text($0).tag($0) }
                        }
                        if let result, let cost = result.cost {
                            LabeledContent("Cost basis", value: "\(result.currency) \(cost.formatted())")
                        }
                    } footer: {
                        Text("Average cost is optional. Add it to see cost basis and gains.")
                    }
                }
                if let error { Text(error) }
            }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let result, !blocked else { return }
                        do { try commit(result, placement == nil ? nil : portfolioID, editingSaved ? saved : nil) }
                        catch let problem as PositionQuickAdd.Problem { self.error = problem.message }
                        catch PositionBook.Failure.changed { self.error = "This portfolio changed since you opened it. Nothing was saved. Cancel and reopen to see the latest version." }
                        catch { self.error = "Couldn’t save this position. Try again." }
                    }.disabled(result == nil || blocked)
                }
            }
            .onChange(of: portfolioID) {
                // A loaded saved position belongs to the previous portfolio; start blank again.
                guard editingSaved else { return }
                editingSaved = false
                shares = ""; price = ""; currency = "USD"
            }
            .onAppear {
                guard !started else { return }
                started = true
                ticker = placement?.company.symbol ?? existing?.symbol ?? choices.first?.symbol ?? ""
                if placement != nil { portfolioID = initialPortfolio }
                if let existing { load(existing) }
            }
        }
    }
}

/// Search for a stock to add, using SEC listing search on the owner server.
private struct PositionStockSearch: View {
    let heldSymbols: Set<String>
    let select: (SECListing) -> Void
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var response: (request: Query, listings: [SECListing], available: Bool)?
    @State private var includedSearch: IncludedListingSearch.Prepared?

    private struct Query: Hashable {
        let text: String
        let session: UUID
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var request: Query? {
        guard owner.isConnected, SECListing.validQuery(query) else { return nil }
        return Query(text: query, session: owner.sessionID)
    }
    private var matchingResponse: (request: Query, listings: [SECListing], available: Bool)? {
        response.flatMap { $0.request == request ? $0 : nil }
    }
    private func results(included: [SECListing], query: String) -> [SECListing] {
        var seen = Set<String>()
        let exact = query.uppercased()
        let merged = (included + (matchingResponse?.listings ?? []))
            .filter { seen.insert($0.id).inserted }
        return Array(merged.sorted { left, right in
            if (left.symbol == exact) != (right.symbol == exact) { return left.symbol == exact }
            return (left.symbol, left.exchange, left.cik) < (right.symbol, right.exchange, right.cik)
        }.prefix(12))
    }

    var body: some View {
        let query = query
        let valid = SECListing.validQuery(query)
        let phase = valid ? IncludedListingSearch.phase(for: query, prepared: includedSearch) : .ready([])
        let included: [SECListing] = if case .ready(let matches) = phase { matches } else { [] }
        let results = results(included: included, query: query)
        let preparingQuery = phase == .preparing ? query : nil
        List {
            TextField("Ticker or company name", text: $text)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focused).accessibilityIdentifier("portfolio.add.stockQuery")
            ForEach(results) { listing in
                let held = heldSymbols.contains(listing.symbol)
                Button {
                    select(listing)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(listing.symbol).font(.mono(.subheadline, weight: .semibold))
                        Text(listing.name).font(.kea(.subheadline))
                        Text(held ? "\(listing.exchange) · Already in this portfolio" : listing.exchange)
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .disabled(held)
                .accessibilityIdentifier("portfolio.add.stock.\(listing.id)")
            }
            if !query.isEmpty {
                if !valid {
                    Text("Enter a ticker or company name using up to 96 characters.").foregroundStyle(Palette.muted)
                } else if request != nil && matchingResponse == nil {
                    ProgressView("Checking SEC listings")
                } else if preparingQuery != nil && results.isEmpty {
                    ProgressView("Searching included SEC listings")
                } else if results.isEmpty {
                    Text(matchingResponse?.available == true ? "No SEC listings match your search."
                         : "No listings in the included archive match your search.")
                        .foregroundStyle(Palette.muted)
                }
            }
        }
        .navigationTitle("Find a stock").navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
        .task(id: preparingQuery) {
            guard let preparingQuery else { return }
            let result = await IncludedListingSearch.prepare(preparingQuery)
            guard !Task.isCancelled, result.query == self.query else { return }
            includedSearch = result
        }
        .task(id: request) {
            guard let key = request else { response = nil; return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                let receipt = try await owner.searchSECListings(key.text)
                try Task.checkCancellation()
                guard key == request else { return }
                response = (key, receipt?.listings ?? [], receipt?.status == .available)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, key == request else { return }
                response = (key, [], false)
            }
        }
    }
}

// MARK: - Value history charts
private func importedChartSamples(_ groups: [CombinedImportedHistory.Group]) -> [String: [ValueHistorySample]] {
    Dictionary(uniqueKeysWithValues: groups.map { group in
        (group.currency, group.points.compactMap { ValueHistorySample.imported(date: $0.day, amount: $0.amount) })
    })
}

private struct ManualPortfolioHomeHistory: View {
    let groups: [CombinedImportedHistory.Group]
    let scope: String
    private let samples: [String: [ValueHistorySample]]
    @Environment(\.locale) private var locale
    @State private var currency: String?
    @State private var picked: Date?

    init(groups: [CombinedImportedHistory.Group], scope: String) {
        self.groups = groups
        self.scope = scope
        samples = importedChartSamples(groups)
    }

    var body: some View {
        if let group = groups.first(where: { $0.currency == currency }) ?? groups.first {
            let values = samples[group.currency, default: []]
            let index = picked.flatMap { ValueHistorySample.nearestIndex(to: $0, in: values) }
            if let selected = index.map({ values[$0] }) ?? values.last {
                let change = selected.change(from: values.first)
                VStack(alignment: .leading, spacing: 9) {
                    Text("Value over time").font(.kea(.subheadline, weight: .semibold))
                    if groups.count > 1 {
                        Picker("History currency", selection: Binding(get: { group.currency }, set: { currency = $0; picked = nil })) {
                            ForEach(groups) { Text($0.currency).tag($0.currency) }
                        }.font(.kea(.subheadline)).accessibilityIdentifier("portfolio.home.historyCurrency")
                    }
                    PortfolioValueReadout(value: selected, change: change, currency: group.currency,
                                          formattedValue: selected.amount.formatted(.currency(code: group.currency).locale(locale)),
                                          context: "portfolio-home|\(scope)|\(group.currency)", firstValueLabel: "First imported value")
                    Text("CSV report · \(ResearchDate.display(selected.date)) · \(group.currency)")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    ValueHistoryChart(values: values, selected: selected, change: change, picked: $picked,
                                      accessibilityText: "Imported holdings value in \(group.currency) by report date",
                                      amountLabel: "Imported value", pointsOnly: true)
                    if values.count > 1 {
                        Picker("Report date", selection: Binding(get: { selected.day }, set: { picked = $0 })) {
                            ForEach(values.reversed()) { Text(ResearchDate.display($0.date)).tag($0.day) }
                        }
                        .accessibilityIdentifier("portfolio.home.historyDate")
                    } else {
                        Text("Import another dated report to see a change in value.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).keaFluidField()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("portfolio.home.manualHistory")
            }
        }
    }
}

private struct CombinedImportedPortfolioHistory: View {
    let portfolios: [NamedPortfolio]
    let groups: [CombinedImportedHistory.Group]
    private let samples: [String: [ValueHistorySample]]
    @Environment(\.locale) private var locale
    @State private var currency: String?
    @State private var picked: Date?

    init(portfolios: [NamedPortfolio], groups: [CombinedImportedHistory.Group]) {
        self.portfolios = portfolios
        self.groups = groups
        samples = importedChartSamples(groups)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let group = groups.first(where: { $0.currency == currency })
                    ?? groups.first(where: { !$0.points.isEmpty }) ?? groups.first {
                    if groups.count > 1 {
                        Picker("Currency", selection: Binding(get: { group.currency }, set: { currency = $0; picked = nil })) {
                            ForEach(groups) { Text($0.currency).tag($0.currency) }
                        }
                        .accessibilityIdentifier("portfolio.combinedHistory.currency")
                    }
                    valueHistory(group)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("All portfolios history").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func valueHistory(_ group: CombinedImportedHistory.Group) -> some View {
        let samples = self.samples[group.currency, default: []]
        let index = picked.flatMap { ValueHistorySample.nearestIndex(to: $0, in: samples) }
        let selected = index.map { samples[$0] } ?? samples.last
        if let selected, let point = group.points.first(where: { $0.day == selected.date }) {
            let change = selected.change(from: samples.last { $0.day < selected.day })
            VStack(alignment: .leading, spacing: 7) {
                Text("Imported holdings value").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                PortfolioValueReadout(value: selected, change: change,
                                      currency: group.currency, formattedValue: money(selected.amount, group.currency),
                                      context: "combined-import|\(group.currency)", firstValueLabel: "First shared report")
                Text("\(ResearchDate.display(point.day)) · \(point.contributions.count) \(point.contributions.count == 1 ? "portfolio" : "portfolios")")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).keaFluidField()
            if samples.count > 1 {
                ValueHistoryChart(values: samples, selected: selected, change: change, picked: $picked,
                                  accessibilityText: "Combined \(group.currency) holdings value on shared report dates",
                                  amountLabel: "Imported value", pointsOnly: true)
                Picker("Report date", selection: Binding(get: { selected.day }, set: { picked = $0 })) {
                    ForEach(samples.reversed()) { Text(ResearchDate.display($0.date)).tag($0.day) }
                }
                .accessibilityIdentifier("portfolio.combinedHistory.datePicker")
            }
            SectionHeader(title: "Portfolios on \(ResearchDate.display(point.day))")
            ForEach(point.contributions) { entry in
                if let book = portfolios.first(where: { $0.id == entry.portfolioID }) {
                    NavigationLink {
                        ImportedPortfolioHistory(portfolioID: book.id, name: book.name,
                                                 history: book.importedSnapshots ?? [], currency: group.currency, day: selected.day)
                    } label: {
                        HStack(spacing: 10) {
                            Text(entry.name).font(.kea(.subheadline, weight: .medium))
                            Spacer()
                            Text(money(entry.report.amount, group.currency)).font(.kea(.subheadline)).monospacedDigit()
                            Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("portfolio.combinedHistory.contribution.\(entry.portfolioID)")
                    Hairline()
                }
            }
            Text("Changes in imported holdings value can reflect trades and market moves.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        } else {
            Text("No shared \(group.currency) report dates").font(.display(.title2))
            Text("Import holdings reports with the same date for each of these portfolios.")
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            ForEach(group.portfolios, id: \.self) { name in
                LabeledContent(name, value: group.missingReports.contains(name) ? "No dated report" : "Reports available")
                    .font(.kea(.footnote))
            }
        }
    }

    private func money(_ value: Decimal, _ currency: String) -> String {
        "\(currency) \(value.formatted(.number.precision(.fractionLength(2...4)).locale(locale)))"
    }
}

private struct ImportedPortfolioHistory: View {
    let portfolioID: String
    let name: String
    private let history: [String: (reports: [PortfolioImportSnapshot], samples: [ValueHistorySample])]
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.locale) private var locale
    @State private var activity = BrokerageActivityBook()
    @State private var currency: String?
    @State private var picked: Date?

    init(portfolioID: String, name: String, history: [PortfolioImportSnapshot], currency: String? = nil, day: Date? = nil) {
        self.portfolioID = portfolioID
        self.name = name
        self.history = Dictionary(grouping: history, by: \.currency).mapValues { entries in
            let reports = entries.sorted { $0.day < $1.day }
            return (reports, reports.compactMap { ValueHistorySample.imported(date: $0.day, amount: $0.amount) })
        }
        _currency = State(initialValue: currency)
        _picked = State(initialValue: day)
    }

    var body: some View {
        let currencies = history.keys.sorted()
        let active = currency ?? currencies.first ?? "USD"
        let entries = history[active]?.reports ?? []
        let samples = history[active]?.samples ?? []
        let index = picked.flatMap { ValueHistorySample.nearestIndex(to: $0, in: samples) }
        let selected = index.map { samples[$0] } ?? samples.last
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let selected, let entry = entries.first(where: { $0.day == selected.date }) {
                    let earlier = entries.last { $0.day < entry.day }
                    let change = selected.change(from: samples.last { $0.day < selected.day })
                    VStack(alignment: .leading, spacing: 7) {
                        Text(name).font(.kea(.headline)).foregroundStyle(Palette.muted)
                        Text("Imported holdings value").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        PortfolioValueReadout(value: selected, change: change, currency: active,
                                              formattedValue: amount(entry), context: "history|\(portfolioID)|\(active)",
                                              firstValueLabel: "First imported value in \(active)")
                        Text("\(ResearchDate.display(entry.day)) · \(entry.holdingsCount) \(entry.holdingsCount == 1 ? "holding" : "holdings")")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("portfolio.history.selectedDate")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).keaFluidField()
                    if currencies.count > 1 {
                        Picker("Currency", selection: Binding(get: { active }, set: { currency = $0; picked = nil })) {
                            ForEach(currencies, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    if samples.count > 1 {
                        ValueHistoryChart(values: samples, selected: selected, change: change, picked: $picked,
                                          accessibilityText: "Imported holdings value in \(active) on report dates",
                                          amountLabel: "Imported value", pointsOnly: true)
                        Picker("Report date", selection: Binding(get: { selected.day }, set: { picked = $0 })) {
                            ForEach(samples.reversed()) { Text(ResearchDate.display($0.date)).tag($0.day) }
                        }
                        .accessibilityIdentifier("portfolio.history.datePicker")
                    } else {
                        Text("Import another dated report to start comparing values across dates.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }
                    if let rows = entry.holdings {
                        breakdown(rows, entry: entry, earlier: earlier)
                    } else {
                        Text("This report has a saved total only.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    if let earlier {
                        intervalActivity(.init(after: earlier.day, through: entry.day, currency: entry.currency))
                    }
                }
                Text("Each point comes from one report of your securities. Changes can reflect trades as well as market moves.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Imported value history").navigationBarTitleDisplayMode(.inline)
        .onAppear { activity = BrokerageActivityBook() }
    }

    private func amount(_ entry: PortfolioImportSnapshot) -> String {
        money(entry.amount, currency: entry.currency)
    }

    private func money(_ value: Decimal, currency: String, signed: Bool = false) -> String {
        let style = Decimal.FormatStyle.number.precision(.fractionLength(2...4)).locale(locale)
        return "\(currency) \(value.formatted(signed ? style.sign(strategy: .always(includingZero: false)) : style))"
    }

    private func breakdown(_ rows: [PortfolioImportSnapshot.Holding], entry: PortfolioImportSnapshot,
                           earlier: PortfolioImportSnapshot?) -> some View {
        let previousRows = earlier?.holdings
        let previous = Dictionary(uniqueKeysWithValues: (previousRows ?? []).map { ($0.id, $0) })
        let current = Set(rows.map(\.id))
        let missing = (previousRows ?? []).filter { !current.contains($0.id) }
        return LazyVStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Holdings on \(ResearchDate.display(entry.day))")
                .padding(.bottom, 7)
            ForEach(rows.sorted { ($0.amount, $0.symbol) > ($1.amount, $1.symbol) }) { holding in
                holdingRow(holding, currency: entry.currency, previous: previous[holding.id], hasEarlier: previousRows != nil)
                Divider()
            }
            if !missing.isEmpty {
                SectionHeader(title: "Absent from this report").padding(.vertical, 12)
                ForEach(missing.sorted { $0.symbol < $1.symbol }) { holding in
                    HStack {
                        Text(holding.symbol).font(.mono(.subheadline, weight: .medium))
                        Spacer()
                        Text("Previously \(money(holding.amount, currency: entry.currency))").font(.kea(.caption)).monospacedDigit()
                    }.foregroundStyle(Palette.muted).padding(.vertical, 8)
                }
            }
        }
    }

    private func intervalActivity(_ interval: ImportedActivityInterval) -> some View {
        let rows = interval.records(in: activity.rows(in: portfolioID))
        let trades = rows.filter { $0.matches(.trades) }.count
        let dividends = rows.filter { $0.matches(.dividends) }.count
        let cash = rows.filter { $0.matches(.cash) }.count
        return VStack(alignment: .leading, spacing: 9) {
            SectionHeader(title: "Activity between reports")
            if !activity.canRead {
                Text("Kea couldn’t read the saved activity.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            } else if rows.isEmpty {
                Text("No matching activity imported.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            } else {
                Text("\(trades) \(trades == 1 ? "trade" : "trades") · \(dividends) \(dividends == 1 ? "dividend" : "dividends") · \(cash) \(cash == 1 ? "cash entry" : "cash entries")")
                    .font(.mono(.caption)).foregroundStyle(Palette.muted).accessibilityIdentifier("portfolio.history.intervalActivity")
            }
            NavigationLink {
                ImportedBrokerageActivityView(portfolioID: portfolioID, portfolioName: name, interval: interval)
            } label: {
                Text(rows.isEmpty ? "Open imported activity" : "View activity between reports")
            }.buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("portfolio.history.openActivity")
        }
    }

    @ViewBuilder private func holdingRow(_ item: PortfolioImportSnapshot.Holding, currency: String,
                                         previous: PortfolioImportSnapshot.Holding?, hasEarlier: Bool) -> some View {
        let route = item.listing.map(Route.secListing)
            ?? (store.companies.contains { $0.symbol == item.symbol } ? .company(item.symbol) : nil)
        let content = HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.symbol).font(.mono(.subheadline, weight: .medium))
                Text("\(item.shares.formatted()) \(item.shares == 1 ? "share" : "shares")")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(money(item.amount, currency: currency)).font(.kea(.subheadline, weight: .medium)).monospacedDigit()
                if let previous {
                    let change = item.amount - previous.amount
                    let relative = ChangeMagnitude.relativePercent(change: change, baseline: previous.amount)
                    ChangeTint.paired(amount: money(change, currency: currency, signed: true),
                                      percent: relative.map { MarketFormat.percent($0, locale: locale) },
                                      amountChange: change, percentChange: relative)
                        .font(.kea(.caption)).monospacedDigit()
                } else if hasEarlier {
                    Text("New in this report").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
        }.padding(.vertical, 10).contentShape(Rectangle())
        if let route {
            NavigationLink(value: route) { content }
                .buttonStyle(RowPressStyle()).accessibilityIdentifier("portfolio.history.holding.\(item.symbol)")
        } else {
            content.accessibilityElement(children: .combine).accessibilityIdentifier("portfolio.history.holding.\(item.symbol)")
        }
    }
}

// MARK: - Holding rows and change chips

/// The value and change shown on a holding row, and which basis (import, quote or brokerage snapshot) it came from.
private struct HoldingRowAmount {
    struct Change {
        private enum Basis { case imported, quote, brokerageSnapshot }

        let amount: Decimal
        let amountText: String
        let displayCurrencyAmount: String
        let percentText: String?
        let relativePercent: Decimal?
        let currency: String
        private let basis: Basis

        var label: String {
            switch basis {
            case .imported: "Compared with saved cost"
            case .quote: "Unrealized change"
            case .brokerageSnapshot: "Estimated unrealized change"
            }
        }
        var shortLabel: String {
            switch basis {
            case .imported: "vs saved cost"
            case .quote: "Unrealized"
            case .brokerageSnapshot: "Est. gain/loss"
            }
        }
        var fullText: String {
            percentText.map { "\(currency) \(amountText) (\($0))" } ?? "\(currency) \(amountText)"
        }
        var styledText: Text {
            ChangeTint.paired(amount: displayCurrencyAmount, percent: percentText, amountChange: amount, percentChange: relativePercent)
        }
        var pill: KeaChangePill {
            KeaChangePill(change: amount, text: displayCurrencyAmount, measure: .amount, percentText: percentText, relativePercent: relativePercent)
        }

        static func make(for position: PortfolioPosition, value: Decimal, currency: String, imported: Bool,
                         locale: Locale = .current) -> Self? {
            guard let change = position.changeFromSavedCost(value: value, currency: currency) else { return nil }
            return formatted(change, currency: currency, imported: imported, locale: locale)
        }

        static func formatted(_ change: PortfolioPosition.ValueChange, currency: String, imported: Bool,
                              locale: Locale) -> Self {
            formatted(amount: change.amount, fraction: change.fraction, currency: currency,
                      basis: imported ? .imported : .quote, locale: locale)
        }

        static func brokerage(_ position: BrokeragePortfolioReceipt.Position, locale: Locale) -> Self? {
            guard let currency = position.currency, let change = position.brokerageCostChange else { return nil }
            return formatted(amount: change.amount, fraction: change.fraction,
                             currency: currency, basis: .brokerageSnapshot, locale: locale)
        }

        static func quoted(_ position: BrokeragePortfolioReceipt.Position, mark: LinkedPositionMark, locale: Locale) -> Self? {
            guard let amount = mark.change, !amount.isNaN else { return nil }
            return formatted(amount: amount, fraction: position.costChange(at: mark.value)?.fraction,
                             currency: "USD", basis: .quote, locale: locale)
        }

        private static func formatted(amount: Decimal, fraction: Decimal?, currency: String,
                                      basis: Basis, locale: Locale) -> Self {
            let amountFormat = Decimal.FormatStyle.number.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false)).locale(locale)
            let percentFormat = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale)
            let formattedAmount = amount.formatted(amountFormat)
            let currencyFormat = Decimal.FormatStyle.Currency.currency(code: currency).locale(locale)
                .presentation(currency == "USD" ? .standard : .isoCode)
                .precision(.fractionLength(2)).sign(strategy: .always(showZero: false))
            return .init(amount: amount, amountText: formattedAmount, displayCurrencyAmount: amount.formatted(currencyFormat),
                         percentText: fraction?.formatted(percentFormat), relativePercent: fraction.map { $0 * 100 },
                         currency: currency, basis: basis)
        }
    }

    let basis: String
    let text: String
    let value: Decimal
    let context: String
    var change: Change? = nil

    var accessibilityValue: String {
        ["\(basis) \(text)", change.map { "\($0.label) \($0.fullText)" }].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct HoldingRowLabel: View {
    let ticker: String
    let subtitle: String
    let amount: HoldingRowAmount?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let amount {
                if typeSize.isAccessibilitySize {
                    stacked(amount)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            identity.fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                            valuation(amount, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
                        }
                        stacked(amount)
                    }
                }
            } else {
                identity
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ticker).font(.mono(.subheadline, weight: .semibold))
            Text(subtitle).font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }

    private func stacked(_ amount: HoldingRowAmount) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            identity
            valuation(amount, alignment: .leading)
        }
    }

    private func valuation(_ amount: HoldingRowAmount, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            FinancialNumberText(text: amount.text, value: amount.value, contextID: amount.context)
                .font(.kea(.subheadline, weight: .medium))
            Text(amount.basis).font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let change = amount.change {
                let label = Text(change.shortLabel).font(.kea(.caption)).foregroundStyle(Palette.muted)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        label.fixedSize()
                        change.pill.fixedSize()
                    }
                    VStack(alignment: alignment, spacing: 4) {
                        label
                        change.pill
                    }
                }
            }
        }
    }
}

/// Which change every linked holding row shows. Kept across launches and shared by all rows.
enum HoldingChangePeriod: String, CaseIterable {
    case day, total
    var title: String { self == .day ? "Today" : "Total" }
    var spoken: String { self == .day ? "since the previous close" : "since purchase, against cost" }
}

enum HoldingChangeMeasure: String { case percent, amount }

/// One holding's figures, only as far as the data supports them. Missing is nil, never zero.
struct LinkedHoldingFigures: Equatable {
    var value: Decimal?
    var valueText: String?
    var context: String
    /// Percent units: 1.5 means 1.5 percent.
    var dayPercent: Decimal?
    var dayAmount: Decimal?
    var totalAmount: Decimal?
    var totalPercent: Decimal?
    var currency = "USD"

    static func make(position: BrokeragePortfolioReceipt.Position, mark: LinkedPositionMark?,
                     brokerage: (amount: Decimal, currency: String)?, context: String, locale: Locale) -> Self {
        if let mark {
            var figures = Self(value: mark.value, valueText: money(mark.value, "USD", locale), context: context + "|USD|market")
            if let percent = mark.dailyPercent, percent != -100, !percent.isNaN {
                figures.dayPercent = percent
                figures.dayAmount = mark.value * percent / (100 + percent)
            }
            if let change = mark.change, !change.isNaN {
                figures.totalAmount = change
                if let basis = mark.costBasisMagnitude, basis > 0 { figures.totalPercent = change / basis * 100 }
            }
            return figures
        }
        if let brokerage {
            var figures = Self(value: brokerage.amount, valueText: money(brokerage.amount, brokerage.currency, locale),
                               context: context + "|\(brokerage.currency)|brokerage", currency: brokerage.currency)
            if let change = position.brokerageCostChange {
                figures.totalAmount = change.amount
                figures.totalPercent = change.fraction * 100
            }
            return figures
        }
        return Self(context: context)
    }

    /// The sum of several lots of one stock; a figure appears only when every lot has it.
    static func combine(_ lots: [Self], context: String, locale: Locale) -> Self {
        guard !lots.isEmpty else { return Self(context: context) }
        let values = lots.compactMap(\.value)
        let sameCurrency = Set(lots.map(\.currency)).count == 1
        var combined = Self(context: context, currency: lots[0].currency)
        if values.count == lots.count, sameCurrency {
            let total = values.reduce(0, +)
            combined.value = total
            combined.valueText = money(total, lots[0].currency, locale)
            combined.context = context + "|\(lots[0].currency)"
        }
        let days = lots.compactMap(\.dayAmount)
        if days.count == lots.count, let value = combined.value {
            let day = days.reduce(0, +)
            combined.dayAmount = day
            let opening = value - day
            if opening != 0 { combined.dayPercent = day / abs(opening) * 100 }
        }
        let totals = lots.compactMap(\.totalAmount)
        if totals.count == lots.count, let value = combined.value {
            let total = totals.reduce(0, +)
            combined.totalAmount = total
            let basis = value - total
            if basis != 0 { combined.totalPercent = total / abs(basis) * 100 }
        }
        return combined
    }

    func change(_ period: HoldingChangePeriod) -> (amount: Decimal?, percent: Decimal?) {
        period == .day ? (dayAmount, dayPercent) : (totalAmount, totalPercent)
    }

    static func money(_ value: Decimal, _ currency: String, _ locale: Locale) -> String {
        value.formatted(.currency(code: currency).locale(locale).presentation(currency == "USD" ? .standard : .isoCode)
            .precision(.fractionLength(2)))
    }
}

/// The holding's one change pill. A tap switches every row between percent and dollars.
struct HoldingChangeChip: View {
    let figures: LinkedHoldingFigures
    @AppStorage("portfolio.holdingChange.period") private var periodRaw = HoldingChangePeriod.day.rawValue
    @AppStorage("portfolio.holdingChange.measure") private var measureRaw = HoldingChangeMeasure.percent.rawValue
    @Environment(\.locale) private var locale

    private var period: HoldingChangePeriod { HoldingChangePeriod(rawValue: periodRaw) ?? .day }
    private var measure: HoldingChangeMeasure { HoldingChangeMeasure(rawValue: measureRaw) ?? .percent }

    var body: some View {
        Button {
            measureRaw = measure == .percent ? HoldingChangeMeasure.amount.rawValue : HoldingChangeMeasure.percent.rawValue
        } label: { chip }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
        .accessibilityHint("Switches every holding between percent and dollars")
    }

    @ViewBuilder private var chip: some View {
        let change = figures.change(period)
        if measure == .percent, let percent = change.percent {
            KeaChangePill(change: percent, text: MarketFormat.percent(percent, locale: locale), measure: .percent)
        } else if measure == .amount, let amount = change.amount {
            KeaChangePill(change: amount, text: amount.formatted(.currency(code: figures.currency).locale(locale)
                .presentation(figures.currency == "USD" ? .standard : .isoCode).precision(.fractionLength(2))
                .sign(strategy: .always(showZero: false))), measure: .amount, relativePercent: change.percent)
        } else {
            Text("—").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(Palette.surface))
        }
    }

    private var accessibility: String {
        let change = figures.change(period)
        let unavailable = "\(period.title) change unavailable"
        if measure == .percent { return change.percent.map { "\(MarketFormat.percent($0, locale: locale)) \(period.spoken)" } ?? unavailable }
        return change.amount.map { "\(LinkedHoldingFigures.money($0, figures.currency, locale)) \(period.spoken)" } ?? unavailable
    }
}

/// Today or Total for every holding row, with a reminder that the chips switch units.
struct HoldingChangePeriodControl: View {
    @AppStorage("portfolio.holdingChange.period") private var periodRaw = HoldingChangePeriod.day.rawValue
    @AppStorage("portfolio.holdingChange.measure") private var measureRaw = HoldingChangeMeasure.percent.rawValue

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(HoldingChangePeriod.allCases, id: \.self) { option in
                    let selected = periodRaw == option.rawValue
                    Button { periodRaw = option.rawValue } label: {
                        Text(option.title).font(.kea(.caption, weight: .semibold))
                            .foregroundStyle(selected ? Palette.canvas : Palette.muted)
                            .padding(.horizontal, 12).frame(minHeight: 30)
                            .background { if selected { Capsule().fill(Palette.ink) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Palette.surface, in: Capsule())
            Spacer(minLength: 4)
            Text(measureRaw == HoldingChangeMeasure.percent.rawValue ? "Tap a chip for $" : "Tap a chip for %")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("portfolio.holdingChange.period")
    }
}

/// One linked holding: who, what it's worth, how it moved. Every row has the same shape.
struct LinkedHoldingRowLabel: View {
    @EnvironmentObject private var analystDesk: AnalystDeskStore
    let ticker: String
    let name: String
    let figures: LinkedHoldingFigures

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ticker).font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    // Kea's call beside the holding, when it has one.
                    if let call = analystDesk.desk?.company(ticker) {
                        Text(call.label).font(.kea(.caption2, weight: .semibold)).foregroundStyle(KeaSignal.rating(call.label))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(KeaSignal.rating(call.label).opacity(0.12), in: Capsule())
                            .accessibilityLabel("Kea rates it \(call.label)")
                    }
                }
                Text(name).font(.kea(.footnote)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let text = figures.valueText, let value = figures.value {
                    FinancialNumberText(text: text, value: value, contextID: figures.context)
                } else {
                    Text("—").foregroundStyle(Palette.muted)
                }
            }
            .font(.mono(.subheadline, weight: .medium))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .fixedSize()
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Mode chooser and headline figures
/// The two ways to use Kea, offered whenever no brokerage is linked.
struct PortfolioModeChooser: View {
    var linking = false
    let link: () -> Void
    let useAnalyst: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("How do you want to use Kea?").font(.display(.title2)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Link your brokerage to see your holdings with Kea's research beside them, or skip it and work with Kea, your analyst.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Button(action: link) {
                card(symbol: "link", title: linking ? "Opening SnapTrade…" : "Link your brokerage",
                     detail: "Read-only through SnapTrade. Kea sees holdings and balances; it can't trade or move money.", featured: true)
            }
            .buttonStyle(RowPressStyle())
            .disabled(linking)
            .accessibilityIdentifier("portfolio.mode.link")
            Button(action: useAnalyst) {
                card(symbol: "kea.bird", title: "Just use Kea, the analyst",
                     detail: "No portfolio needed. Ask for a call on any company and get the reasoning behind it.", featured: false)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("portfolio.mode.analyst")
        }
    }

    private func card(symbol: String, title: String, detail: String, featured: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            KeaSymbol(name: symbol, size: 20)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(featured ? KeaBrand.ice : Palette.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(featured ? Color.white.opacity(0.12) : Palette.raised))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.kea(.headline)).foregroundStyle(featured ? KeaBrand.ice : Palette.ink)
                Text(detail).font(.kea(.footnote)).foregroundStyle(featured ? KeaBrand.welcomeMuted : Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold))
                .foregroundStyle(featured ? KeaBrand.welcomeMuted : Palette.faint).padding(.top, 14)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PortfolioModeCardBackground(featured: featured))
        .multilineTextAlignment(.leading)
    }
}

private struct PortfolioModeCardBackground: ViewModifier {
    let featured: Bool
    func body(content: Content) -> some View {
        if featured { content.keaFluidField(cornerRadius: 20) }
        else { content.background(Palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
    }
}

/// The analyst-only mode as a single line, beside a reconnect prompt.
struct PortfolioAnalystOnlyLink: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label { Text("Or just use Kea, the analyst") } icon: { KeaSymbol(name: "kea.bird", size: 15) }
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("portfolio.mode.analystLink")
    }
}

private struct ImportedHoldingValue: View {
    let position: PortfolioPosition

    var body: some View {
        if let value = position.importedValue {
            let amount = value.amount.formatted(.number.precision(.fractionLength(2...4)))
            Text("Imported value · \(position.currency) \(amount) · \(ResearchDate.display(value.day))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
        }
    }
}

private struct PositionAllocationView: View {
    let scope: String
    let allocations: [PortfolioPosition.Allocation]
    let isSample: Bool
    @Environment(\.locale) private var locale
    @State private var basis: PortfolioPosition.Allocation.Basis?

    var body: some View {
        ScrollView {
            if let active = allocations.first(where: { $0.basis == basis }) ?? allocations.first {
                VStack(alignment: .leading, spacing: 16) {
                    headline(active)
                    if allocations.count > 1 {
                        Picker("Allocation basis", selection: Binding(get: { active.basis }, set: { basis = $0 })) {
                            ForEach(allocations) { option in Text(option.basis.rawValue).tag(option.basis) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("portfolio.allocation.basis")
                    }
                    if active.total == 0 {
                        Text("The holdings on this basis total zero, so there are no percentage weights.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    ForEach(active.holdings) { holding in
                        allocationRow(holding, in: active)
                        Hairline()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).readableWidth()
            }
        }
        .canvasBackground()
        .navigationTitle("Holdings allocation")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func headline(_ allocation: PortfolioPosition.Allocation) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(scope).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            PortfolioHeadlineValue(label: allocation.basis.rawValue, text: money(allocation.total, allocation.currency),
                                   value: allocation.total, context: "allocation|\(scope)|\(allocation.currency)|\(allocation.basis.rawValue)|\(allocation.day ?? "")")
            if let day = allocation.day {
                Text("From your CSV · \(ResearchDate.display(day))").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            } else {
                Text(attribution(allocation.basis)).font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField()
        .accessibilityIdentifier("portfolio.allocation.summary")
    }

    private func attribution(_ basis: PortfolioPosition.Allocation.Basis) -> String {
        if isSample { return "Fictional sample holdings." }
        if basis == .market { return "Based on checked prices for every holding shown." }
        return "Based on the average costs you saved."
    }

    private func allocationRow(_ holding: PortfolioPosition.Allocation.Holding, in allocation: PortfolioPosition.Allocation) -> some View {
        let weight = allocation.weight(of: holding)
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    ticker(holding)
                    Spacer(minLength: 4)
                    figures(holding, allocation: allocation, weight: weight)
                }
                VStack(alignment: .leading, spacing: 4) {
                    ticker(holding)
                    figures(holding, allocation: allocation, weight: weight)
                }
            }
            if let weight {
                ProgressView(value: NSDecimalNumber(decimal: weight).doubleValue)
                    .tint(Palette.focus).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("portfolio.allocation.holding.\(holding.id)")
    }

    private func ticker(_ holding: PortfolioPosition.Allocation.Holding) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(holding.symbol).font(.mono(.headline, weight: .semibold))
            if let exchange = holding.exchange {
                Text(exchange).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
    }

    private func figures(_ holding: PortfolioPosition.Allocation.Holding, allocation: PortfolioPosition.Allocation,
                         weight: Decimal?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(money(holding.amount, allocation.currency)).font(.mono(.subheadline))
            if let weight {
                Text(weight.formatted(.percent.precision(.fractionLength(0...1)).locale(locale)))
                    .font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.focus)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func money(_ amount: Decimal, _ currency: String) -> String {
        "\(currency) \(amount.formatted(.number.precision(.fractionLength(2...4)).locale(locale)))"
    }
}

private struct PortfolioHeadlineValue: View {
    let label: String
    let text: String
    let value: Decimal
    let context: String
    var change: HoldingRowAmount.Change? = nil

    var body: some View {
        let figure = FinancialNumberText(text: text, value: value, contextID: context)
            .monospacedDigit()
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            if let change {
                let badge = change.pill
                    .accessibilityLabel("\(change.label) \(change.fullText)")
                    .accessibilityIdentifier("portfolio.headline.change.\(change.currency)")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        figure.font(.display(.largeTitle, weight: .light)).fixedSize()
                        badge.fixedSize()
                    }
                    HStack(spacing: 10) {
                        figure.font(.display(.title, weight: .light)).fixedSize()
                        badge.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        figure.font(.display(.largeTitle, weight: .light))
                        badge
                    }
                }
                Text(change.shortLabel).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            } else {
                figure.font(.display(.largeTitle, weight: .light))
            }
        }
    }
}

private struct PortfolioPriceChangesOverview: View {
    @Environment(\.locale) private var locale
    let change: PortfolioPriceChanges
    let reportedCount: Int
    var unreadableAccounts: Int = 0
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(change.drivers.prefix(4)) { driver in
                    VStack(alignment: .leading, spacing: 3) {
                        LabeledContent(driver.symbol) {
                            moveLabel(driver.amount, openingExposure: driver.openingExposure)
                        }
                        Text("\(driver.feed) · \(driver.trade.formatted(date: .abbreviated, time: .shortened))")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
                if change.drivers.count > 4 {
                    Text("Showing the four largest price effects.").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                Text("Estimated from your recorded shares and prices since the previous close. Percentages use the prior value of the covered positions, including the absolute value of any shorts. Cash, transfers and trades are separate.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Since previous close").font(.kea(.subheadline, weight: .semibold))
                moveLabel(change.impact, openingExposure: change.openingExposure).font(.display(.title2))
                    .contentTransition(.numericText())
                let missing = unreadableAccounts > 0 ? " · Some accounts unavailable" : ""
                Text("\(ResearchDate.display(change.marketDay)) · \(change.included) of \(reportedCount) reported positions\(missing)")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .accessibilityIdentifier("portfolio.priceChanges")
    }

    private func moveLabel(_ value: Decimal, openingExposure: Decimal) -> Text {
        let amount = value.formatted(.currency(code: "USD").precision(.fractionLength(2))
            .sign(strategy: .always(showZero: false)).locale(locale))
        let percent = ChangeMagnitude.relativePercent(change: value, baseline: openingExposure)
        return ChangeTint.paired(amount: amount, percent: percent.map { MarketFormat.percent($0, locale: locale) },
                                 amountChange: value, percentChange: percent).monospacedDigit()
    }
}

// MARK: - Linked brokerage accounts
/// Only lives inside the explicitly opened private Portfolio destination.
private struct LinkedBrokerageAccounts: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var linkedFilingStore: LinkedHoldingsFilingStore
    @Environment(\.locale) private var locale
    @Environment(\.companyMarketSource) private var market
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var embedded = false
    let openCompany: ((String) -> Void)?
    var openManual: (() -> Void)? = nil
    var openManualImport: (() -> Void)? = nil
    /// An explicit local presentation of fictional accounts. Nothing is read, saved or sent while it's set.
    var sample: BrokerageSample? = nil
    var portfolioCoverageChanged: ((Bool) -> Void)? = nil
    var portfolioScope: Binding<String>? = nil
    var openPortfolioConnection: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    /// Expanded Positions by stock rows; view state only, never saved.
    @State private var expandedStocks: Set<String> = []
    @State private var openedExposure: StockExposureScope?
    @State private var openedComparison: PortfolioComparisonEntry.LinkedDestination?
    @State private var state: LoadState = .loading
    @State private var accountRefreshFailed = false
    @State private var checkingAccountAccess = false
    @State private var localScope = "all"
    private var scopeSelection: Binding<String> { portfolioScope ?? $localScope }
    private var scope: String {
        get { scopeSelection.wrappedValue }
        nonmutating set { scopeSelection.wrappedValue = newValue }
    }
    @State private var pass = 0
    @State private var detailedHolding: HoldingSelection?
    @State private var showsHoldingDetails = false
    @State private var refreshingHolding = false
    /// Match the containing Portfolio stack's route type when SwiftUI restores it on dismissal.
    @State private var holdingPath: [Route] = []
    @State private var holdingUpdateScope: PortfolioDigestScope?
    @State private var holdingComparison: PortfolioComparisonEntry.LinkedAnchor?
    /// Rereads the account snapshot after the SnapTrade portal closes, without bumping the quote refresh.
    @State private var snapshotPass = 0
    @State private var previousAccountRead: (request: AccountRead, at: Date)?
    @State private var connect: ConnectState = .idle
    @State private var portalAttempt: UUID?
    /// The chooser keeps its session until the panel finishes closing.
    @State private var choosingBroker = false
    @State private var chooserSession: UUID?
    @State private var chosen: (broker: BrokerageConnectionOptions.Broker?, picked: Bool) = (nil, false)
    @State private var attemptBroker: BrokerageConnectionOptions.Broker?
    @State private var reconnectingAccount: String?
    @State private var portalSession: UUID?
    /// The short-lived portal link, held only in memory while the browser is open.
    @State private var portal: PortalLink?

    private struct PortalLink: Identifiable { let id = UUID(); let url: URL }
    private typealias HoldingSelection = PortfolioDigestScope.LinkedPosition

    private enum ConnectState: Equatable {
        case idle, opening, returned, tryAgain, unavailable, failed, notConfigured, unsupported
    }

    @State private var quotes: [String: MarketSnapshot] = [:]
    @State private var quotedRequest: QuoteRequest?
    /// Quotes for held listings outside the directory, kept with the exact request they answer.
    @State private var listedQuotes: (request: ListedQuoteRequest, quotes: [String: SECListingQuoteReceipt.Quote])?

    private struct QuoteRequest: Equatable {
        let sourceID: String
        let tickers: [String]
        let refresh: Int

        func covers(_ other: Self) -> Bool { sourceID == other.sourceID && tickers == other.tickers }
    }

    /// One batch per distinct exact share class in the current account selection.
    private struct ListedQuoteRequest: Equatable, Hashable {
        let session: UUID
        let listings: [HeldSECListing]
        let refresh: Int

        func covers(_ other: Self) -> Bool { session == other.session && listings == other.listings }
    }

    private var listedQuoteRequest: ListedQuoteRequest? {
        guard sample == nil, !accountRefreshFailed, owner.isConnected, owner.recentBrokeragePortfolio != nil,
              case .received(let session, let receipt) = state, session == owner.sessionID else { return nil }
        let visible = receipt.accounts.filter { scope == "all" || $0.id == scope }
        let listings = LinkedAccountPricing.listings(in: visible, directory: owner.companies)
        guard !listings.isEmpty else { return nil }
        return ListedQuoteRequest(session: owner.sessionID, listings: listings, refresh: pass)
    }

    private var quoteRequest: QuoteRequest? {
        guard sample == nil, !accountRefreshFailed, owner.isConnected, owner.recentBrokeragePortfolio != nil, let market,
              case .received(let session, let receipt) = state, session == owner.sessionID else { return nil }
        let visible = receipt.accounts.filter { scope == "all" || $0.id == scope }
        return QuoteRequest(sourceID: market.id, tickers: coveredSymbols(in: visible).sorted(), refresh: pass)
    }

    private func coveredSymbols(in accounts: [BrokeragePortfolioReceipt.Account]) -> Set<String> {
        Set(accounts.flatMap { $0.positions ?? [] }.compactMap { $0.researchCompany(in: owner.companies)?.symbol })
    }

    private enum LoadState {
        case loading, notConfigured, failed
        case received(UUID, BrokeragePortfolioReceipt)
    }

    private var visibleAccounts: LoadState {
        if case .loading = state, sample == nil, owner.isConnected, let previous = owner.recentBrokeragePortfolio {
            return .received(owner.sessionID, previous)
        }
        return state
    }

    private struct AccountRead: Equatable {
        let session: UUID
        let refresh: Int
        let afterPortal: Int
    }

    private var accountRead: AccountRead? {
        let visible = !embedded || (router.tab == .portfolio && router.portfolio.isEmpty)
        guard sample != nil || (owner.isConnected && visible && scenePhase == .active) else { return nil }
        return .init(session: owner.sessionID, refresh: pass, afterPortal: snapshotPass)
    }
    private var automaticAccountRead: AccountRead? {
        sample == nil && owner.brokerageAccessRejected ? nil : accountRead
    }

    private var quotesVisible: Bool { scenePhase == .active && (!embedded || router.tab == .portfolio) }

    var body: some View {
        let quoteRead = quoteRequest
        let listingRead = listedQuoteRequest
        let pricing = quoteLookup(known: quoteRead, listed: listingRead)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if sample != nil {
                    SampleBanner(text: "Fictional sample accounts, positions, prices and balances.")
                }
                if sample == nil && (!owner.isConnected || owner.brokerageAccessRejected) {
                    if embedded && !owner.brokerageAccessRejected && owner.rememberedConnectionOrigin == nil && owner.connection != .connecting {
                        PortfolioModeChooser(link: { openPortfolioConnection?() }, useAnalyst: { router.show(.analyst) })
                    } else {
                    UpdatesConnectionPrompt(portfolio: true, openConnection: openPortfolioConnection)
                        .accessibilityIdentifier("brokerage.privateConnection")
                    if embedded { PortfolioAnalystOnlyLink { router.show(.analyst) } }
                    }
                    if owner.brokerageAccessRejected {
                        Button(checkingAccountAccess ? "Checking access…" : "Check access again") {
                            checkingAccountAccess = true
                            Task {
                                await refreshAccounts(force: true)
                                checkingAccountAccess = false
                            }
                        }
                        .disabled(checkingAccountAccess)
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("brokerage.retryAccess")
                    }
                    if !embedded {
                        manualEntry
                        sampleEntry
                    }
                } else {
                    switch visibleAccounts {
                    case .loading:
                        ProgressView(sample == nil ? "Reading linked accounts" : "Opening sample accounts")
                    case .notConfigured:
                        SectionStatusView(status: .empty, title: "SnapTrade setup required",
                                          message: "Finish setting up SnapTrade on your private Kea server, then refresh here.")
                        Link("See SnapTrade setup options", destination: URL(string: "https://docs.snaptrade.com/docs/authentication-methods")!)
                            .buttonStyle(SecondaryButtonStyle())
                        if embedded {
                            PortfolioAnalystOnlyLink { router.show(.analyst) }
                        } else {
                            manualEntry
                            watchlistRoute
                            sampleEntry
                        }
                    case .failed:
                        accountReadFailure
                    case .received(let session, _) where sample == nil && session == owner.sessionID && owner.recentBrokeragePortfolio == nil:
                        accountReadFailure
                    case .received(let session, let receipt) where session == owner.sessionID:
                        if accountRefreshFailed {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Showing your last account read").font(.kea(.footnote, weight: .semibold))
                                    if let stamp = receipt.retrievedAt {
                                        Text("Checked \(displayTime(stamp))").font(.kea(.caption)).foregroundStyle(Palette.muted)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("brokerage.retainedSnapshot")
                                Spacer(minLength: 8)
                                Button("Retry accounts") { pass += 1 }
                                    .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                            }
                        }
                        accounts(receipt, pricing: pricing)
                    case .received:
                        ProgressView("Reading linked accounts")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .background {
            if !embedded { Palette.canvas.ignoresSafeArea() }
        }
        .navigationTitle(sample != nil ? "Sample accounts" : embedded ? "Portfolio" : "Linked accounts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if sample != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Exit sample") { dismiss() }.accessibilityIdentifier("brokerage.sample.exit")
                }
            } else if owner.isConnected {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { pass += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh")
                }
            }
        }
        // The provider's own pages handle consent; Kea's bearer never goes to the browser. Closing it never
        // counts as success: the accounts are simply read again.
        .fullScreenCover(item: $portal, onDismiss: {
            defer { portalSession = nil }
            guard owner.isConnected, portalSession == owner.sessionID else { connect = .idle; return }
            connect = .returned
            snapshotPass += 1
        }) { link in SafariView(url: link.url).ignoresSafeArea() }
        .onChange(of: owner.sessionID) { _, _ in
            localScope = "all"
            portalAttempt = nil
            portal = nil
            connect = .idle
            reconnectingAccount = nil
            choosingBroker = false
            chosen = (nil, false)
            showsHoldingDetails = false
            detailedHolding = nil
        }
        // Choose first; the portal opens only after the chooser has closed, so the two never overlap.
        .toolbar(coversPortfolio ? .hidden : .automatic, for: .navigationBar, .tabBar)
        .keaSidePanel(isPresented: $showsHoldingDetails, onDismiss: {
            detailedHolding = nil
            holdingUpdateScope = nil
            holdingComparison = nil
        }) { close in
            if let selection = detailedHolding {
                linkedHoldingDetails(selection, pricing: pricing, close: close)
            }
        }
        .keaSidePanel(isPresented: $choosingBroker, onDismiss: {
            defer { chooserSession = nil; chosen = (nil, false) }
            guard chosen.picked, owner.isConnected, chooserSession == owner.sessionID, portalAttempt == nil else { return }
            attemptBroker = chosen.broker
            reconnectingAccount = nil
            portalAttempt = UUID()
        }) { close in
            BrokerageChooserPanel(close: close) { broker in
                guard choosingBroker else { return }
                chosen = (broker, true)
                close()
            }
        }
        .onChange(of: coversPortfolio, initial: true) { _, covered in portfolioCoverageChanged?(covered) }
        .onDisappear {
            portfolioCoverageChanged?(false)
            if portal == nil { portalAttempt = nil }
        }
        .privacySensitive()
        .navigationDestination(item: $openedExposure) { scope in
            BrokerageStockExposureReader(scope: scope, sample: sample, readQuotes: {
                quoteLookup(known: quoteRequest, listed: listedQuoteRequest)
            }, stockTitle: stockTitle)
        }
        .navigationDestination(item: $openedComparison) { $0.reader }
        .task(id: automaticAccountRead) { await refreshAccountsWhileVisible() }
        .refreshable { if sample == nil { await refreshAccounts(force: true) } }
        .onReceive(owner.brokeragePortfolioUpdates) { result in
            guard sample == nil, owner.isConnected, result.session == owner.sessionID,
                  accountRead != nil || previousAccountRead?.request.session == result.session else { return }
            acceptAccountRead(result.receipt, session: result.session)
        }
        .task(id: portalAttempt) {
            guard let attempt = portalAttempt else { return }
            await openPortal()
            if portalAttempt == attempt { portalAttempt = nil }
        }
        .task(id: quotesVisible ? quoteRead : nil) {
            guard quotesVisible, let request = quoteRead else { return }
            await trackPrices { await readQuotes(for: request) }
        }
        .task(id: quotesVisible ? listingRead : nil) {
            guard quotesVisible, let request = listingRead else { return }
            await trackPrices { await readListedQuotes(for: request) }
        }
    }

    private var coversPortfolio: Bool { chooserSession != nil || detailedHolding != nil }

    private var accountReadFailure: some View {
        Group {
            SectionStatusView(status: .unavailable, title: "Linked accounts couldn’t be read",
                              message: "Refresh to check your brokerage connection again.")
            Button("Try again") { pass += 1 }.buttonStyle(SecondaryButtonStyle())
            Link("Open SnapTrade dashboard", destination: URL(string: "https://dashboard.snaptrade.com/")!)
            manualEntry
        }
    }

    /// Explore fictional accounts before linking a brokerage; offered only from the live view's unlinked states.
    @ViewBuilder private var sampleEntry: some View {
        if sample == nil, let demo = BrokerageSample.demo {
            NavigationLink {
                LinkedBrokerageAccounts(openCompany: nil, sample: demo)
            } label: { Text("Try sample accounts") }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("brokerage.sample")
        }
    }

    /// With no linked accounts, something real to do now: the watchlist's own filings on Today.
    private var watchlistRoute: some View {
        Button { router.show(.today) } label: {
            Label("See what changed in your watchlist", systemImage: "list.bullet").frame(minHeight: 44)
        }
        .accessibilityIdentifier("portfolio.watchlistRoute")
    }

    @MainActor private func trackPrices(read: () async -> Bool) async {
        // An unconfigured source gets one check. Active prices refresh without rereading quantities or cash.
        while !Task.isCancelled, await read() {
            do { try await Task.sleep(for: .seconds(15)) }
            catch { return }
        }
    }

    @MainActor private func readQuotes(for request: QuoteRequest) async -> Bool {
        guard let market, market.id == request.sourceID, quoteRequest == request, !request.tickers.isEmpty else { return false }
        if quotedRequest?.covers(request) != true { quotes = [:] }
        if quotedRequest != request { quotedRequest = request }
        do {
            if let batch = try await owner.readMarketQuotes(request.tickers) {
                guard !Task.isCancelled, quoteRequest == request else { return false }
                var next = quotes
                for snapshot in batch {
                    if snapshot.availability == .available, snapshot.price != nil {
                        next[snapshot.ticker] = snapshot
                    } else if snapshot.availability == .notConfigured {
                        next.removeValue(forKey: snapshot.ticker)
                    }
                }
                if next != quotes { quotes = next }
                return !next.isEmpty
            }
        } catch { return !Task.isCancelled && quoteRequest == request && !quotes.isEmpty }
        for ticker in request.tickers {
            let snapshot = try? await market.load(ticker, .day)
            guard !Task.isCancelled, quoteRequest == request else { return false }
            if let snapshot, snapshot.ticker == ticker, snapshot.currency == "USD", snapshot.range == .day,
               snapshot.availability == .available, snapshot.price != nil, snapshot.asOf != nil, snapshot.feed != nil {
                if quotes[ticker] != snapshot { quotes[ticker] = snapshot }
            } else if snapshot?.availability == .notConfigured, quotes[ticker] != nil {
                quotes.removeValue(forKey: ticker)
            }
        }
        return !quotes.isEmpty
    }

    /// Batches of ten. A failed batch leaves only its own holdings unpriced; a desk without the route
    /// leaves every listed holding unpriced, exactly as before.
    @MainActor private func readListedQuotes(for request: ListedQuoteRequest) async -> Bool {
        guard listedQuoteRequest == request else { return false }
        if listedQuotes?.request.covers(request) != true { listedQuotes = nil }
        var received = listedQuotes?.quotes ?? [:]
        for batch in LinkedAccountPricing.batches(request.listings) {
            for listing in batch { received.removeValue(forKey: listing.id) }
            do {
                guard let quotes = try await owner.readListingQuotes(batch) else {
                    if !Task.isCancelled, listedQuoteRequest == request { listedQuotes = nil }
                    return false
                }
                received.merge(quotes.filter { $0.value.snapshot.availability == .available && $0.value.snapshot.price != nil }) { _, latest in latest }
            } catch {
                if Task.isCancelled || error is CancellationError { return false }
            }
            guard !Task.isCancelled, listedQuoteRequest == request else { return false }
        }
        guard !Task.isCancelled, listedQuoteRequest == request else { return false }
        if listedQuotes?.request != request || listedQuotes?.quotes != received {
            listedQuotes = (request, received)
        }
        return !received.isEmpty
    }

    @MainActor private func load() async {
        if let sample {
            accountRefreshFailed = false
            state = .received(owner.sessionID, sample.portfolio)
            return
        }
        guard owner.isConnected else { return }
        let session = owner.sessionID
        // Keep the account selector and current quotes visible during a reload.
        switch state {
        case .received(let prior, _) where prior == session: break
        default: state = .loading
        }
        do {
            let receipt = try await owner.readBrokeragePortfolio()
            try Task.checkCancellation()
            guard owner.isConnected, session == owner.sessionID else { return }
            acceptAccountRead(receipt, session: session)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, owner.isConnected, owner.sessionID == session else { return }
            retainAccountsOnFailure(in: session)
        }
    }

    @MainActor private func refreshAccounts(force: Bool = false) async {
        guard let request = accountRead else { return }
        if !force, !accountRefreshFailed, let previousAccountRead, previousAccountRead.request == request,
           Date.now.timeIntervalSince(previousAccountRead.at) < OwnerResearchStore.brokerageRefreshInterval {
            switch state {
            case .received, .notConfigured: return
            case .loading, .failed: break
            }
        }
        previousAccountRead = (request, .now)
        await load()
    }

    @MainActor private func refreshAccountsWhileVisible() async {
        guard let request = automaticAccountRead else { return }
        await refreshAccounts()
        guard embedded, sample == nil else { return }
        while !Task.isCancelled, request == automaticAccountRead {
            if case .notConfigured = state { return }
            let delay = owner.brokeragePortfolioReadDelay
            if delay > 0 {
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
            } else {
                await refreshAccounts(force: true)
            }
        }
    }

    private func acceptAccountRead(_ receipt: BrokeragePortfolioReceipt?, session: UUID) {
        switch receipt?.status {
        case .available:
            if let receipt {
                if case .received(let active, let displayed) = state, active == session, displayed == receipt {
                    if accountRefreshFailed { accountRefreshFailed = false }
                    return
                }
                state = .received(session, receipt)
            }
            if accountRefreshFailed { accountRefreshFailed = false }
        case .notConfigured, nil:
            state = .notConfigured
            accountRefreshFailed = false
        case .unavailable:
            retainAccountsOnFailure(in: session)
        }
    }

    private func retainAccountsOnFailure(in session: UUID) {
        if owner.isConnected, owner.sessionID == session,
           let previous = owner.recentBrokeragePortfolio, !previous.accounts.isEmpty {
            state = .received(session, previous)
            accountRefreshFailed = true
        } else {
            state = .failed
            accountRefreshFailed = false
        }
    }

    @ViewBuilder private func accounts(_ receipt: BrokeragePortfolioReceipt, pricing: BrokerageQuoteLookup) -> some View {
        if sample != nil, let retrieved = receipt.retrievedAt {
            Text("Fictional sample as of " + displayTime(retrieved))
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        if receipt.accounts.isEmpty {
            if embedded && sample == nil {
                PortfolioModeChooser(linking: connect == .opening, link: {
                    guard portalAttempt == nil, chooserSession == nil else { return }
                    chooserSession = owner.sessionID
                    choosingBroker = true
                }, useAnalyst: { router.show(.analyst) })
                if let note = connectNote {
                    Text(note).font(.kea(.footnote)).foregroundStyle(connect == .returned ? Palette.muted : Palette.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                SectionStatusView(status: .empty, title: "Ready to link a brokerage",
                                  message: "Choose a brokerage and approve read-only access through SnapTrade.")
                connectSection(title: "Connect a brokerage", dashboard: false)
                manualEntry
                watchlistRoute
                sampleEntry
            }
        } else {
            if !embedded || receipt.accounts.count > 1 || scope != "all" {
                Picker("Account", selection: scopeSelection) {
                    Text("All accounts").tag("all")
                    ForEach(receipt.accounts) { account in Text(account.name).tag(account.id) }
                    if scope != "all" && !receipt.accounts.contains(where: { $0.id == scope }) {
                        Text("Previously selected account").tag(scope)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("brokerage.scope")
            }
            let selected = receipt.accounts.filter { scope == "all" || $0.id == scope }
            if selected.isEmpty {
                Text("The selected account is no longer in this response.")
                Button("Show all accounts") { scope = "all" }
            }
            if sample == nil {
                ForEach(selected.filter { $0.connectionStatus == .needsReconnect || $0.connectionStatus == .disconnected }) { account in
                    connectionWarning(account)
                }
            }
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "kea.portfolioHoldingsFirst") {
                let preview = PositionsByStock.make(accounts: selected, directory: pricing.directory, mark: pricing.mark)
                positionsByStock(preview)
                if let account = selected.first { accountHoldings(account, pricing: pricing) }
            }
            #endif
            if embedded, !selected.isEmpty {
                CombinedBrokerageHistoryView(accounts: selected.map { .init(id: $0.id, name: $0.name) },
                                             sampleRead: sample.map { sample in { sample.history($0) } }, presentation: .inline,
                                             portfolioRefresh: pass, recordedAccounts: selected, selectAccount: { scope = $0 })
                    .id(scope)
                if selected.count > 1 {
                    DisclosureGroup("Balances by account") { reportedAccountValues(selected, includesCombinedTotals: false) }
                        .font(.kea(.subheadline))
                }
            } else {
                reportedAccountValues(selected)
            }
            if sample == nil && !accountRefreshFailed { syncCoverage(selected) }
            let stockPositions = PositionsByStock.make(accounts: selected, directory: pricing.directory, mark: pricing.mark)
            let allocated = sample == nil && selected.count == 1
                ? selected.first.flatMap { BrokerageHoldingsAllocation.make($0) } : nil
            if scope == "all" && receipt.accounts.count > 1 {
                positionsByStock(stockPositions)
            } else if let account = selected.first {
                accountHoldings(account, pricing: pricing)
            }
            if sample == nil {
                filingUpdates(for: selected)
            }
            if (scope != "all" || receipt.accounts.count == 1), let account = selected.first {
                accountActivity(account)
                if allocated != nil { holdingsAllocation(account: account) }
            }
            if !embedded {
                if scope == "all" && receipt.accounts.count > 1 {
                    NavigationLink {
                        CombinedBrokerageHistoryView(accounts: selected.map { .init(id: $0.id, name: $0.name) },
                                                     sampleRead: sample.map { sample in { sample.history($0) } },
                                                     recordedAccounts: selected, session: owner.sessionID)
                    } label: {
                        Label("Total value over time", systemImage: "chart.line.uptrend.xyaxis")
                            .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("brokerage.history.all")
                } else if let account = selected.first {
                    accountHistory(account)
                }
            }
            if sample == nil, !selected.isEmpty {
                NavigationLink {
                    EarningsCalendarView(linkedSelection: scope == "all" ? .all : .account(scope))
                } label: {
                    Label("Upcoming reports", systemImage: "calendar").frame(minHeight: 44)
                }
                .accessibilityIdentifier("brokerage.calendar")
            }
            if sample == nil && stockPositions.hasCompleteHoldings {
                linkedComparison(selected, positions: stockPositions)
            }
            marketSummary(selected, pricing: pricing)
            if allocated == nil, (LinkedStockExposure.make(stockPositions) ?? LinkedStockExposure.brokerage(stockPositions)) != nil {
                stockExposure(selected)
            }
            if sample == nil, let fund = FundResearch.included,
               let overlap = FundPortfolioOverlap.make(fund: fund, issuer: FundIssuerHoldings.included,
                                                       securities: FundPortfolioOverlap.linked(selected)) {
                FundPortfolioOverlapCard(overlap: overlap)
            }
            ForEach(selected) { account in
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: account.name)
                    if scope == "all" && receipt.accounts.count > 1 {
                        accountHoldings(account, pricing: pricing)
                        accountHistory(account)
                        accountActivity(account)
                    }
                    accountCash(account)
                }
                Hairline()
            }
            if sample == nil { connectSection(title: "Link another brokerage", dashboard: true) }
        }
    }

    @ViewBuilder private func filingUpdates(for selected: [BrokeragePortfolioReceipt.Account]) -> some View {
        let read = linkedFilingStore.snapshot(in: owner.sessionID)
        let scoped = scope == "all" ? read?.combined : read?.accounts.first { $0.id == scope }?.filings
        let snapshot = scoped ?? LinkedHoldingsFilingScope().snapshot(selected, directory: owner.companies)
        let name = scope == "all" ? "All linked accounts" : (selected.first?.name ?? "Linked account")
        let holdingsNotice = accountRefreshFailed ? "Showing filings for the last reported holdings." : snapshot.retentionNote
        let digest = PortfolioDigestScope(name: name, symbols: Set(snapshot.scope.companies.map(\.symbol)), isSample: false,
            extraListings: snapshot.scope.listings, expectedListedIssuers: snapshot.scope.expectedIssuers,
            selectionID: "linked:\(scope)", linkedAccounts: scope == "all" ? .all : .account(scope),
            linkedHoldingsSession: owner.sessionID, holdingsNotice: holdingsNotice)
        let follow = accountRefreshFailed || snapshot.current.isEmpty ? nil
            : PortfolioFilingFollowEntry(scope: snapshot.current, holdings: snapshot.holdingCount, portfolioName: name,
                                         linkedHoldings: .accounts(snapshot.currentAccountIDs))
        if !accountRefreshFailed, let notice = snapshot.retentionNote {
            NoticeView(text: notice, symbol: "clock", tone: .caution)
                .accessibilityIdentifier("portfolio.changes.priorHoldings")
        }
        PortfolioChangesSection(scope: snapshot.scope, unreadableAccounts: snapshot.unreadable, lastReadAccounts: snapshot.retained,
                                linkedDigest: digest, followEntry: follow, openHolding: openCompany)
            .id(scope)
    }

    @ViewBuilder private var manualEntry: some View {
        if let openManual {
            Button("Track holdings manually", action: openManual)
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("portfolio.openManual")
        }
        if let openManualImport {
            Button(action: openManualImport) {
                Label("Import positions from CSV", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("portfolio.openManualImport")
        }
    }

    /// An explicit Connect action. Opening or refreshing Portfolio never starts one.
    /// `dashboard` adds the SnapTrade dashboard link when this desk can't open the portal and the setup help isn't already shown.
    @ViewBuilder private func connectSection(title: String, dashboard: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if connect == .opening {
                ProgressView("Opening SnapTrade").frame(minHeight: 44)
            } else {
                Button(title) {
                    guard portalAttempt == nil, chooserSession == nil else { return }
                    chooserSession = owner.sessionID
                    choosingBroker = true
                }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(portal != nil || portalAttempt != nil)
                    .accessibilityIdentifier("brokerage.connect")
            }
            Text("Opens SnapTrade, where you choose a brokerage and grant read-only access. Kea can read holdings and balances but can’t place trades or move money.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if reconnectingAccount == nil, let note = connectNote {
                Text(note).font(.kea(.footnote)).foregroundStyle(connect == .returned ? Palette.muted : Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if dashboard && reconnectingAccount == nil && (connect == .unsupported || connect == .notConfigured) {
                Link("Open SnapTrade dashboard", destination: URL(string: "https://dashboard.snaptrade.com/")!)
                    .font(.kea(.footnote, weight: .semibold))
            }
        }
        .padding(.top, 4)
    }

    private func connectionWarning(_ account: BrokeragePortfolioReceipt.Account) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionStatusView(status: .unavailable, title: "\(account.name) needs to reconnect",
                              message: "SnapTrade reported a disconnected brokerage login. Holdings and cash show the last available sync times.")
                .accessibilityIdentifier("brokerage.connectionNeedsAttention.\(account.id)")
            if account.connectionStatus == .needsReconnect {
                if reconnectingAccount == account.id && connect == .opening {
                    ProgressView("Opening SnapTrade")
                } else {
                    Button("Reconnect through SnapTrade") {
                        guard owner.isConnected, portalAttempt == nil, chooserSession == nil else { return }
                        attemptBroker = nil
                        reconnectingAccount = account.id
                        portalAttempt = UUID()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(portal != nil || portalAttempt != nil || chooserSession != nil)
                    .accessibilityIdentifier("brokerage.reconnect.\(account.id)")
                }
                if reconnectingAccount == account.id, let note = connectNote {
                    Text(note).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private var connectNote: String? {
        switch connect {
        case .idle, .opening: nil
        case .returned: "Kea is checking your accounts again. If the change hasn’t appeared yet, refresh in a moment."
        case .tryAgain: "SnapTrade is already opening a connection. Try again in a few seconds."
        case .unavailable: "SnapTrade couldn’t open a connection. Try again."
        case .failed: "The connection couldn’t be opened. Try again."
        case .notConfigured: "Brokerage access hasn’t been configured for Kea."
        case .unsupported: "This version of Kea’s server can’t open SnapTrade."
        }
    }

    @MainActor private func openPortal() async {
        guard connect != .opening, portal == nil, owner.isConnected else { return }
        let session = owner.sessionID
        connect = .opening
        do {
            let outcome = try await owner.openBrokerageConnection(broker: attemptBroker, reconnectingAccount: reconnectingAccount)
            guard owner.isConnected, session == owner.sessionID else { connect = .idle; return }
            switch outcome {
            case .portal(let url):
                connect = .idle
                portalSession = session
                portal = PortalLink(url: url)
            case .inProgress: connect = .tryAgain
            case .tryAgain: connect = .tryAgain
            case .unavailable: connect = .unavailable
            case .notConfigured: connect = .notConfigured
            case .unsupported: connect = .unsupported
            }
        } catch is CancellationError {
            connect = .idle
        } catch {
            connect = owner.isConnected && session == owner.sessionID ? .failed : .idle
        }
    }

    @ViewBuilder private func marketSummary(_ accounts: [BrokeragePortfolioReceipt.Account], pricing: BrokerageQuoteLookup) -> some View {
        let holdings = accounts.flatMap { $0.positions ?? [] }
        let connectedHoldings = accounts.filter { !BrokerageHoldingEstimate.needsReconnect($0) }.flatMap { $0.positions ?? [] }
        let unsupported = accounts.map(\.unsupportedPositions).reduce(0, +)
        let excluded = holdings.count - connectedHoldings.count + unsupported
        let unreadableAccounts = accounts.filter { $0.positions == nil }.count
        if !holdings.isEmpty || unsupported > 0 {
            if let summary = LinkedAccountPricing.summary(positions: connectedHoldings, unsupported: excluded, mark: pricing.mark) {
                if !summary.total.isNaN {
                    if embedded || accounts.contains(where: { $0.reportedNetValue != nil }) {
                        LabeledContent("Value of priced holdings", value: markAmount(summary.total)).monospacedDigit()
                    } else {
                        PortfolioHeadlineValue(label: "Value of priced holdings", text: markAmount(summary.total), value: summary.total,
                                               context: "linked|\(scope)|\(owner.sessionID)|\(sample != nil)|USD|market")
                    }
                    Text("\(summary.priced) of \(summary.reported) reported positions priced\(unreadableAccounts > 0 ? " · Some accounts unavailable" : "")")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                if unreadableAccounts == 0, let gain = summary.gain, !gain.isNaN {
                    LabeledContent("Unrealized change") {
                        unrealizedMove(gain, costBasis: summary.gainCostBasis, currency: "USD")
                    }
                    .accessibilityIdentifier("brokerage.priced.unrealized")
                    .accessibilityHint("Based on the cost of priced positions")
                }
                let rows = connectedHoldings.compactMap { position -> PortfolioPriceChanges.Holding? in
                    guard let shares = Decimal(string: position.quantity, locale: Locale(identifier: "en_US_POSIX")),
                          let exchange = secExchange(for: position) else { return nil }
                    let identity = HeldSECListing(symbol: position.ticker, exchange: exchange).id
                    return .init(id: identity, symbol: position.ticker, shares: shares, quote: pricing.quote(position))
                }
                if let change = PortfolioPriceChanges.estimate(rows) {
                    PortfolioPriceChangesOverview(change: change, reportedCount: summary.reported,
                                                  unreadableAccounts: unreadableAccounts)
                }
            } else {
                if let estimates = LinkedBrokerageEstimates.make(accounts) {
                    brokerageEstimates(estimates)
                }
                if !connectedHoldings.isEmpty {
                    Text("Live market quotes unavailable").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private func brokerageEstimates(_ estimates: LinkedBrokerageEstimates) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Brokerage holdings estimates").font(.kea(.subheadline, weight: .semibold))
            ForEach(estimates.groups) { group in
                LabeledContent("Value of covered holdings", value: markAmount(group.estimate.amount, currency: group.currency))
                    .font(.kea(.subheadline)).monospacedDigit()
                if let change = group.unrealized {
                    LabeledContent("Estimated unrealized change") {
                        unrealizedMove(change, costBasis: group.unrealizedCostBasis, currency: group.currency)
                    }
                    .font(.kea(.subheadline))
                    .accessibilityIdentifier("brokerage.estimate.unrealized.\(group.currency)")
                }
                let positions = group.included == 1 ? "1 position" : "\(group.included) positions"
                Text("SnapTrade · \(positions) · Holdings synced \(ResearchDate.display(group.estimate.day)) UTC")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            let included = estimates.groups.map(\.included).reduce(0, +)
            if included < estimates.reported || estimates.unreadableAccounts > 0 {
                let unavailable = estimates.unreadableAccounts > 0 ? " · Some accounts unavailable" : ""
                Text("\(included) of \(estimates.reported) reported positions included\(unavailable)")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brokerage.holdingsEstimates")
    }

    private func unrealizedMove(_ change: Decimal, costBasis: Decimal?, currency: String) -> Text {
        let percent = costBasis.flatMap { ChangeMagnitude.relativePercent(change: change, baseline: $0) }
        return ChangeTint.paired(amount: markAmount(change, currency: currency, signed: true),
                                 percent: percent.map { MarketFormat.percent($0, locale: locale) },
                                 amountChange: change, percentChange: percent).monospacedDigit()
    }

    /// Directory quotes count only for the market source that read them; listing quotes only for the
    /// exact current request, so nothing from an earlier session or response is priced.
    private func quoteLookup(known request: QuoteRequest?, listed listingRequest: ListedQuoteRequest?) -> BrokerageQuoteLookup {
        if let sample {
            return .init(directory: ResearchCompany.initial, known: sample.quotes, listed: [:])
        }
        let known = request.map { quotedRequest?.covers($0) == true ? quotes : [:] } ?? [:]
        let listed = listedQuotes.flatMap { result in
            listingRequest.map { result.request.covers($0) ? result.quotes : [:] }
        } ?? [:]
        return .init(directory: owner.companies, known: known, listed: listed)
    }

    private func holdingsAllocation(account: BrokeragePortfolioReceipt.Account,
                                    focused: HoldingSelection? = nil) -> some View {
        NavigationLink {
            BrokerageAllocationReader(accountID: account.id, session: owner.sessionID, focused: focused,
                                      lastReported: accountRefreshFailed)
        } label: {
            Label("Holdings allocation", systemImage: "chart.bar.xaxis")
                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("brokerage.holdingsAllocation")
    }

    private func stockExposure(_ accounts: [BrokeragePortfolioReceipt.Account]) -> some View {
        Button {
            openedExposure = StockExposureScope(accountIDs: Set(accounts.map(\.id)), session: owner.sessionID,
                                                lastReported: accountRefreshFailed)
        } label: {
            Label("Stock exposure", systemImage: "chart.bar.xaxis")
                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("brokerage.exposure")
    }

    @ViewBuilder private func linkedComparison(_ accounts: [BrokeragePortfolioReceipt.Account], positions: PositionsByStock) -> some View {
        let holdings = positions.rows.filter { $0.lots.contains { $0.shares != 0 } }.compactMap(PortfolioComparisonEntry.Holding.init)
        let comparable = PortfolioComparisonEntry.comparable(holdings, usesConnection: true)
        if comparable.count >= 2 {
            Button {
                let selection = PortfolioComparisonEntry.LinkedScope(accountIDs: Set(accounts.map(\.id)), session: owner.sessionID,
                                                                     lastReadFailed: accountRefreshFailed)
                if !accountRefreshFailed, case .ready(_, let holdings) = selection.read(owner),
                   case let current = PortfolioComparisonEntry.comparable(holdings, usesConnection: true), current.count == 2 {
                    openedComparison = .pair(.init(first: current[0], second: current[1]))
                } else {
                    openedComparison = .picker(selection)
                }
            } label: {
                Label("Compare holdings", systemImage: "rectangle.split.2x1")
                    .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
            }
            .accessibilityIdentifier("portfolio.compare")
        }
    }

    /// One row per exact security across All accounts, from the reported shares and the prices already loaded.
    @ViewBuilder private func positionsByStock(_ summary: PositionsByStock) -> some View {
        if !summary.rows.isEmpty {
            LazyVStack(alignment: .leading, spacing: 10) {
                let title = accountRefreshFailed ? "Last reported positions by stock" : "Positions by stock"
                let coverage = summary.hasCompleteHoldings ? "Across all accounts"
                    : "Holdings reported by \(summary.reportedAccounts) of \(summary.totalAccounts) accounts"
                SectionHeader(title: title, detail: sample == nil ? coverage : "Fictional sample · " + coverage)
                HoldingChangePeriodControl()
                ForEach(summary.rows) { row in
                    stockRow(row)
                    Hairline()
                }
                if summary.separate > 0 {
                    Text(summary.separate == 1 ? "1 position appears only in its own account below."
                                               : "\(summary.separate) positions appear only in their own accounts below.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("brokerage.byStock")
        }
    }

    @ViewBuilder private func stockRow(_ row: PositionsByStock.Row) -> some View {
        let figures = LinkedHoldingFigures.combine(row.lots.map { lot in
            LinkedHoldingFigures.make(position: lot.position, mark: lot.mark,
                                      brokerage: lot.brokerage.flatMap { estimate in lot.position.currency.map { (amount: estimate.amount, currency: $0) } },
                                      context: "lot", locale: locale)
        }, context: "linked|\(owner.sessionID)|stock|\(row.id)", locale: locale)
        let expanded = expandedStocks.contains(row.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                stockLink(row) { LinkedHoldingRowLabel(ticker: row.ticker, name: row.name, figures: figures) }
                HoldingChangeChip(figures: figures)
                    .frame(minWidth: 84, alignment: .trailing)
                Button {
                    if row.lots.count == 1, sample == nil, let lot = row.lots.first {
                        openHoldingDetails(HoldingSelection(session: owner.sessionID, accountID: lot.accountID, position: lot.position))
                    } else {
                        withMotion(Motion.disclose, reduceMotion: reduceMotion) { expandedStocks.formSymmetricDifference([row.id]) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.kea(.body, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.lots.count > 1 ? "\(row.ticker) by account" : "\(row.ticker) position details")
            }
            if expanded && row.lots.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(row.lots) { lot in stockLot(lot, showQuote: row.marketValue != nil || row.brokerageValue == nil) }
                }
                .padding(.leading, 12).padding(.bottom, 8)
                .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brokerage.byStock.row.\(row.id)")
    }

    /// The row's way into research; fictional sample rows never open research.
    @ViewBuilder private func stockLink<Label: View>(_ row: PositionsByStock.Row, @ViewBuilder label: () -> Label) -> some View {
        switch row.instrument {
        case .company(let company) where sample == nil && openCompany != nil:
            Button { openCompany?(company.symbol) } label: { label() }
                .buttonStyle(RowPressStyle()).foregroundStyle(Palette.ink)
                .accessibilityHint("Open company research")
        case .listing(let held) where sample == nil:
            NavigationLink { BrokerageListingDestination(holding: held) } label: { label() }
                .buttonStyle(RowPressStyle()).foregroundStyle(Palette.ink)
                .accessibilityHint("Find SEC research for this holding")
        default:
            label()
        }
    }

    private func stockAccounts(_ row: PositionsByStock.Row, showQuote: Bool) -> some View {
        let expanded = expandedStocks.contains(row.id)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                withMotion(Motion.disclose, reduceMotion: reduceMotion) {
                    expandedStocks.formSymmetricDifference([row.id])
                }
            } label: {
                HStack {
                    Text("Accounts").font(.kea(.footnote, weight: .semibold))
                    Spacer(minLength: 8)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.kea(.caption)).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("brokerage.byStock.\(row.id).accounts")
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(row.lots) { lot in stockLot(lot, showQuote: showQuote) }
                }
                .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
    }

    private func stockLot(_ lot: PositionsByStock.Lot, showQuote: Bool) -> some View {
        let details = VStack(alignment: .leading, spacing: 2) {
            Text(lot.accountName).font(.kea(.subheadline, weight: .semibold))
            LabeledContent("Quantity", value: lot.position.quantity).monospacedDigit()
            if let mark = lot.mark, showQuote {
                LabeledContent("Market value", value: markAmount(mark.value)).monospacedDigit()
                Text("\(mark.feed) · \(mark.trade.formatted(.dateTime.month().day().year().hour().minute().timeZone()))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            } else if let estimate = lot.brokerage {
                LabeledContent("Brokerage estimate", value: markAmount(estimate.amount)).monospacedDigit()
                Text("Holdings synced \(estimate.synced.formatted(.dateTime.month().day().year().hour().minute().timeZone()))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            } else {
                Text("No dated value for this account’s position.").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        return Group {
            if sample == nil {
                stockLotButton(lot) { details }
            } else {
                details
            }
        }
        .padding(.vertical, 2)
    }

    private func stockLotButton<Label: View>(_ lot: PositionsByStock.Lot, @ViewBuilder label: () -> Label) -> some View {
        Button {
            openHoldingDetails(HoldingSelection(session: owner.sessionID, accountID: lot.accountID, position: lot.position))
        } label: {
            HStack(spacing: 10) {
                label().frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .foregroundStyle(Palette.ink)
        .accessibilityHint("Open \(lot.position.ticker) position details for this account")
        .accessibilityIdentifier("brokerage.byStock.position.\(lot.id)")
    }

    private func aggregateHoldingAvailability(_ row: PositionsByStock.Row) -> String {
        let snapshots = row.lots.compactMap(\.brokerage)
        if Set(snapshots.map(\.day)).count > 1 { return "Brokerage estimates have different report dates." }
        if !snapshots.isEmpty { return "Brokerage estimates are incomplete · \(snapshots.count) of \(row.lots.count) positions." }
        return row.pricedLots == 0 ? "No price for this stock yet." : "Market value unavailable · \(row.pricedLots) of \(row.lots.count) positions priced"
    }

    /// One tap into the stock's research; fictional sample rows never open research.
    @ViewBuilder private func stockTitle(_ row: PositionsByStock.Row) -> some View {
        let caption = "\(row.ticker) · \(row.name)"
        switch row.instrument {
        case .company(let company) where sample == nil && openCompany != nil:
            Button { openCompany?(company.symbol) } label: {
                HStack {
                    Text(caption).font(.kea(.headline)).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.kea(.caption)).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityHint("Open company research")
        case .listing(let held) where sample == nil:
            NavigationLink {
                BrokerageListingDestination(holding: held)
            } label: {
                HStack {
                    Text(caption).font(.kea(.headline)).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.kea(.caption)).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityHint("Find SEC research for this holding")
        default:
            Text(caption).font(.kea(.headline))
        }
    }

    private func markAmount(_ value: Decimal, currency: String = "USD", signed: Bool = false) -> String {
        let style = Decimal.FormatStyle.Currency(code: currency, locale: locale)
            .presentation(currency == "USD" ? .standard : .isoCode)
        return value.formatted(signed ? style.sign(strategy: .always(showZero: false)) : style)
    }

    @ViewBuilder private func reportedAccountValues(_ accounts: [BrokeragePortfolioReceipt.Account], includesCombinedTotals: Bool = true) -> some View {
        if accounts.count == 1, let account = accounts.first, let reported = account.reportedNetValue,
           let value = Decimal(string: reported.amount, locale: Locale(identifier: "en_US_POSIX")) {
            VStack(alignment: .leading, spacing: 5) {
                PortfolioHeadlineValue(label: "Account value", text: markAmount(value, currency: reported.currency), value: value,
                                       context: "linked|\(account.id)|\(owner.sessionID)|\(reported.currency)|account-snapshot")
                Text(balanceSource(reported.asOf)).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("brokerage.accountValue")
        } else if accounts.contains(where: { $0.reportedNetValue != nil }) {
            VStack(alignment: .leading, spacing: 10) {
                if includesCombinedTotals {
                    SectionHeader(title: "Reported account values")
                    ForEach(CombinedBrokerageBalance.totals(accounts)) { total in
                        PortfolioHeadlineValue(label: "Combined \(total.currency) balance", text: markAmount(total.amount, currency: total.currency),
                                               value: total.amount, context: "linked|\(owner.sessionID)|all|\(total.currency)|\(total.day)")
                            .accessibilityIdentifier("brokerage.combinedBalance.\(total.currency)")
                        Text("SnapTrade · \(total.accounts) accounts reporting \(ResearchDate.display(total.day)) (UTC)")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        Hairline()
                    }
                }
                ForEach(accounts) { account in
                    if let reported = account.reportedNetValue,
                       let value = Decimal(string: reported.amount, locale: Locale(identifier: "en_US_POSIX")) {
                        VStack(alignment: .leading, spacing: 3) {
                            LabeledContent(account.name, value: markAmount(value, currency: reported.currency))
                                .monospacedDigit()
                            Text(balanceSource(reported.asOf)).font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                    } else {
                        LabeledContent(account.name, value: "Value unavailable")
                    }
                }
            }
            .accessibilityIdentifier("brokerage.accountValues")
        }
    }

    private func balanceSource(_ stamp: String?) -> String {
        stamp.map { "SnapTrade · Balance synced \(displayTime($0))" } ?? "SnapTrade · Balance sync time unavailable"
    }

    @ViewBuilder private func syncCoverage(_ accounts: [BrokeragePortfolioReceipt.Account]) -> some View {
        let missing = accounts.filter { !LinkedPortfolioLastReported.unavailable($0).isEmpty }
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Incomplete brokerage sync")
                ForEach(missing) { account in
                    let fields = LinkedPortfolioLastReported.unavailable(account).joined(separator: " · ")
                    Text("\(account.name) · \(fields) unavailable")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Button("Retry brokerage sync") { snapshotPass += 1 }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("brokerage.sync.retry")
            }
        }
    }

    private func accountHoldings(_ account: BrokeragePortfolioReceipt.Account, pricing: BrokerageQuoteLookup) -> some View {
        let previous = account.positions == nil && sample == nil ? owner.lastReportedBrokerageDetails.holdings[account.id] : nil
        let datedAccount = sample == nil ? owner.lastReportedBrokerageDetails.accountWithRetainedHoldings(account) : nil
        let synced = BrokerageHoldingEstimate.syncDate(datedAccount ?? account, includeDisconnected: true)
        let count = previous?.unsupported ?? account.unsupportedPositions
        return LazyVStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: previous == nil && !accountRefreshFailed ? "Holdings" : "Last reported holdings",
                          detail: asOf(previous?.asOf ?? account.positionsAsOf)).padding(.bottom, 4)
            if account.positions?.isEmpty == false || datedAccount?.positions?.isEmpty == false {
                HoldingChangePeriodControl().padding(.bottom, 4)
            }
            if let positions = account.positions {
                if positions.isEmpty && count == 0 { Text("No positions reported.") }
                ForEach(positions) { position in
                    linkedHolding(position, account: account, pricing: pricing, synced: synced, lastReported: accountRefreshFailed)
                    Hairline()
                }
            } else if let datedAccount, let positions = datedAccount.positions {
                ForEach(positions) { position in
                    linkedHolding(position, account: datedAccount, pricing: pricing, synced: synced, lastReported: true)
                    Hairline()
                }
            } else if let previous {
                if previous.positions.isEmpty && count == 0 { Text("No positions reported at the last sync.") }
                ForEach(previous.positions) { position in
                    let shares = Decimal(string: position.quantity, locale: Locale(identifier: "en_US_POSIX"))
                    let number = shares?.formatted(.number.locale(locale)) ?? position.quantity
                    LabeledContent(position.ticker, value: "\(number) \(shares == 1 ? "share" : "shares")")
                        .font(.kea(.subheadline)).monospacedDigit().padding(.vertical, 10)
                    Hairline()
                }
            } else {
                Text("Positions unavailable.")
            }
            if count > 0 {
                Text(count == 1 ? "1 position has an unsupported security type." :
                        "\(count) positions have unsupported security types.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).padding(.top, 8)
            }
        }
    }

    private func accountCash(_ account: BrokeragePortfolioReceipt.Account) -> some View {
        let previous = account.cash == nil && sample == nil ? owner.lastReportedBrokerageDetails.cash[account.id] : nil
        return VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: previous == nil && !accountRefreshFailed ? "Cash" : "Last reported cash",
                          detail: asOf(previous?.asOf ?? account.cashAsOf)).padding(.bottom, 4)
            if let balances = account.cash ?? previous?.balances {
                if balances.isEmpty { Text("No cash balances reported.") }
                ForEach(balances, id: \.currency) { balance in
                    LabeledContent(balance.currency, value: balance.amount ?? "Amount unavailable").monospacedDigit()
                }
            } else {
                Text("Cash balances unavailable.")
            }
        }
    }

    private func accountHistory(_ account: BrokeragePortfolioReceipt.Account) -> some View {
        NavigationLink {
            CombinedBrokerageHistoryView(accounts: [.init(id: account.id, name: account.name)],
                                         sampleRead: sample.map { sample in { sample.history($0) } },
                                         presentation: .account, recordedAccounts: [account], session: owner.sessionID)
        } label: {
            Label("Account value over time", systemImage: "chart.line.uptrend.xyaxis")
                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("brokerage.history.\(account.id)")
    }

    private func accountActivity(_ account: BrokeragePortfolioReceipt.Account) -> some View {
        NavigationLink {
            BrokerageActivityView(accountName: account.name, accountID: account.id, session: owner.sessionID, isSample: sample != nil)
        } label: {
            Label("Activity", systemImage: "clock.arrow.circlepath")
                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("brokerage.activity.\(account.id)")
    }

    private func linkedHolding(_ position: BrokeragePortfolioReceipt.Position, account: BrokeragePortfolioReceipt.Account,
                               pricing: BrokerageQuoteLookup, synced: Date?, lastReported: Bool) -> some View {
        let selection = HoldingSelection(session: owner.sessionID, accountID: account.id, position: position)
        let company = sample == nil ? position.researchCompany(in: owner.companies) : nil
        let exchange = sample == nil ? secExchange(for: position) : nil
        let fund = sample == nil ? FundResearch.heldListing(for: position).flatMap(FundResearch.matches) : nil
        let canOpenResearch = fund != nil || exchange != nil || (openCompany != nil && company != nil)
        let shares = "\(position.quantity) \(position.quantity == "1" ? "share" : "shares")"
        let figures = linkedFigures(position, account: account, selection: selection, pricing: pricing, synced: synced, lastReported: lastReported)
        let summary = LinkedHoldingRowLabel(ticker: position.ticker, name: position.name, figures: figures)
        return HStack(spacing: 8) {
            Group {
                if let fund {
                    NavigationLink {
                        FundResearchView(fund: fund)
                    } label: { summary }
                } else if let openCompany, let company {
                    Button { openCompany(company.symbol) } label: { summary }
                } else if let exchange {
                    NavigationLink {
                        BrokerageListingDestination(holding: .init(symbol: position.ticker, exchange: exchange))
                    } label: { summary }
                } else {
                    Button { openHoldingDetails(selection) } label: { summary }
                }
            }
            .buttonStyle(RowPressStyle())
            .foregroundStyle(Palette.ink)
            .accessibilityLabel("\(position.ticker) · \(position.name)")
            .accessibilityValue([shares, figures.valueText].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(canOpenResearch ? "Open research" : "Show position details")
            HoldingChangeChip(figures: figures)
                .frame(minWidth: 84, alignment: .trailing)
            Button { openHoldingDetails(selection) } label: {
                Image(systemName: "ellipsis")
                    .font(.kea(.body, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(position.ticker) position details")
        }
    }

    private func linkedFigures(_ position: BrokeragePortfolioReceipt.Position, account: BrokeragePortfolioReceipt.Account,
                               selection: HoldingSelection, pricing: BrokerageQuoteLookup, synced: Date?, lastReported: Bool) -> LinkedHoldingFigures {
        let datedOnly = lastReported || BrokerageHoldingEstimate.needsReconnect(account)
        let mark = datedOnly ? nil : pricing.mark(position)
        let brokerage = BrokerageHoldingEstimate.dated(position, synced: synced).flatMap { snapshot in
            position.currency.map { (amount: snapshot.amount, currency: $0) }
        }
        return .make(position: position, mark: mark, brokerage: brokerage,
                     context: "linked|\(selection.session)|\(selection.scopeID)", locale: locale)
    }

    private func linkedAmount(_ position: BrokeragePortfolioReceipt.Position, account: BrokeragePortfolioReceipt.Account,
                              selection: HoldingSelection, pricing: BrokerageQuoteLookup, synced: Date?, lastReported: Bool) -> HoldingRowAmount? {
        let context = "linked|\(selection.session)|\(selection.scopeID)"
        let datedOnly = lastReported || BrokerageHoldingEstimate.needsReconnect(account)
        if !datedOnly, let mark = pricing.mark(position) {
            return .init(basis: "Market value", text: markAmount(mark.value), value: mark.value,
                         context: "\(context)|USD|\(mark.feed)",
                         change: HoldingRowAmount.Change.quoted(position, mark: mark, locale: locale))
        }
        if let snapshot = BrokerageHoldingEstimate.dated(position, synced: synced), let currency = position.currency {
            return .init(basis: datedOnly ? "Last brokerage value" : "Est. brokerage value",
                         text: markAmount(snapshot.amount, currency: currency), value: snapshot.amount,
                         context: "\(context)|\(currency)|brokerage-snapshot",
                         change: HoldingRowAmount.Change.brokerage(position, locale: locale))
        }
        if let cost = position.averageCost, let currency = position.currency,
           let amount = Decimal(string: cost, locale: Locale(identifier: "en_US_POSIX")) {
            return .init(basis: "Average cost / share", text: "\(currency) \(cost)", value: amount,
                         context: "\(context)|\(currency)|average")
        }
        return nil
    }

    private func openHoldingDetails(_ selection: HoldingSelection) {
        holdingPath = []
        holdingUpdateScope = nil
        holdingComparison = nil
        detailedHolding = selection
        showsHoldingDetails = true
    }

    private func linkedHoldingDetails(_ selection: HoldingSelection, pricing: BrokerageQuoteLookup, close: @escaping () -> Void) -> some View {
        let receipt = sample?.portfolio ?? owner.recentBrokeragePortfolio
        let read = selection.read(receipt, previous: owner.lastReportedBrokerageDetails, session: owner.sessionID)
        return NavigationStack(path: $holdingPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if case .verified(let account, let position, let retained) = read {
                        let datedOnly = retained || accountRefreshFailed
                        let allocation = sample == nil && !datedOnly ? BrokerageHoldingsAllocation.make(account) : nil
                        let exposure = allocation?.position(position.id)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 8) {
                                Text(position.name).font(.display(.largeTitle))
                                    .accessibilityAddTraits(.isHeader)
                                Spacer(minLength: 0)
                                positionRefreshButton
                            }
                            Text("\(position.ticker) · \(account.name)")
                                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                            if datedOnly {
                                Text("Last reported holding · \(asOf(account.positionsAsOf))")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.caution)
                                    .accessibilityIdentifier("brokerage.holding.lastReported")
                            }
                            LabeledContent("Shares", value: position.quantity)
                            if let cost = position.averageCost {
                                LabeledContent("Average cost", value: position.currency.map { "\($0) \(cost)" } ?? "\(cost) · currency unavailable")
                            } else {
                                LabeledContent("Average cost", value: "Unavailable")
                            }
                        }
                        Hairline()
                        if !datedOnly, let mark = pricing.mark(position) {
                            VStack(alignment: .leading, spacing: 8) {
                                LabeledContent("Market value", value: markAmount(mark.value))
                                LabeledContent("Last trade", value: mark.price.formatted(.currency(code: "USD").locale(locale)
                                    .precision(.fractionLength(2...8))))
                                if let percent = mark.dailyPercent {
                                    LabeledContent("Stock move since previous close") {
                                        Text((percent / 100).formatted(.percent.precision(.fractionLength(2))
                                            .sign(strategy: .always(includingZero: false)).locale(locale)))
                                            .foregroundStyle(ChangeTint.forPercent(percent)).monospacedDigit()
                                    }
                                }
                                if let change = HoldingRowAmount.Change.quoted(position, mark: mark, locale: locale) {
                                    LabeledContent(change.label) { change.styledText.monospacedDigit() }
                                }
                                Text("\(mark.feed) · \(mark.trade.formatted(.dateTime.month().day().year().hour().minute().timeZone()))")
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                                if exposure == nil { holdingsSync(account) }
                            }
                        } else if let snapshot = BrokerageHoldingEstimate.dated(position, account: account), let currency = position.currency {
                            VStack(alignment: .leading, spacing: 8) {
                                LabeledContent(datedOnly ? "Last reported brokerage value" : "Estimated brokerage value",
                                               value: markAmount(snapshot.amount, currency: currency))
                                if let change = HoldingRowAmount.Change.brokerage(position, locale: locale) {
                                    LabeledContent(change.label) {
                                        change.styledText.monospacedDigit()
                                    }
                                }
                                if exposure == nil { holdingsSync(account) }
                            }
                        } else {
                            LabeledContent("Market value", value: "Price unavailable")
                        }
                        if let allocation, let exposure {
                            holdingExposure(exposure.holding, in: exposure.group, allocation: allocation,
                                            account: account, focused: selection)
                        }
                        if sample == nil {
                            if let company = position.researchCompany(in: owner.companies) {
                                Button {
                                    holdingPath.append(.company(company.symbol))
                                } label: {
                                    holdingResearchLabel(company.symbol)
                                }
                                .accessibilityIdentifier("portfolio.holding.research.\(company.symbol)")
                                HoldingUpdatesEntry(symbol: company.symbol, company: company, linkedPosition: selection,
                                                    openUpdates: { holdingUpdateScope = $0 })
                                Button {
                                    holdingPath.append(.companyFinancials(symbol: company.symbol, selection: .init()))
                                } label: {
                                    holdingFinancialsLabel(company.symbol)
                                }
                                .accessibilityIdentifier("portfolio.holding.financials.\(company.symbol)")
                                let anchored = datedOnly ? nil : holdingComparisonScope(selection, account: account, company: company)
                                HoldingComparisonEntry(listing: PortfolioComparisonListing.company(company), company: company,
                                                       openLinkedPicker: linkedComparisonAction(anchored))
                            } else if let held = position.heldSECListing(outside: owner.companies) {
                                NavigationLink {
                                    BrokerageListingDestination(holding: held)
                                } label: {
                                    holdingResearchLabel(held.symbol)
                                }
                                .accessibilityIdentifier("portfolio.holding.research.\(held.symbol)")
                                HoldingUpdatesEntry(symbol: held.symbol, holding: held, linkedPosition: selection,
                                                    openUpdates: { holdingUpdateScope = $0 })
                                let listed = PortfolioComparisonListing.held(held)
                                NavigationLink {
                                    if let listed {
                                        ListedCompanyStatementPage(listing: listed, statement: .income, originTab: .portfolio)
                                    } else {
                                        BrokerageListingDestination(holding: held, purpose: .financials)
                                    }
                                } label: { holdingFinancialsLabel(held.symbol) }
                                .accessibilityIdentifier("portfolio.holding.financials.\(held.symbol)")
                                let anchored = datedOnly ? nil : holdingComparisonScope(selection, account: account, listing: held)
                                HoldingComparisonEntry(listing: listed, holding: held, openLinkedPicker: linkedComparisonAction(anchored))
                            }
                            LinkedTickerActivityLink(account: account, ticker: position.ticker)
                        }
                        holdingAlertLink(position)
                    } else if case .removed = read {
                        Text("This position is no longer available in the selected account.")
                    } else {
                        HStack {
                            Text("Position details are unavailable.").foregroundStyle(Palette.muted)
                            Spacer(minLength: 0)
                            positionRefreshButton
                        }
                    }
                }
                .padding(20)
                .readableWidth()
            }
            .withRouteDestinations(in: .portfolio, localCompanyNavigation: $holdingPath)
            .navigationDestination(isPresented: Binding(
                get: { holdingUpdateScope != nil },
                set: { if !$0 { holdingUpdateScope = nil } }
            )) {
                if let holdingUpdateScope { InvestorDigestView(portfolio: holdingUpdateScope) }
            }
            .navigationDestination(item: $holdingComparison) { $0.reader }
            .monospacedDigit()
            .privacySensitive()
            .overviewBackground()
            .accessibilityIdentifier("brokerage.holding.panel")
            .safeAreaInset(edge: .top, spacing: 0) { KeaPanelBar(title: "Position details", close: close) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .environment(\.localCompanyNavigation, $holdingPath)
    }

    private func holdingResearchLabel(_ symbol: String) -> some View {
        Label("\(symbol) research", systemImage: "text.magnifyingglass")
            .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
    }

    @ViewBuilder private var positionRefreshButton: some View {
        if sample == nil && owner.isConnected {
            Button {
                Task {
                    guard !refreshingHolding else { return }
                    refreshingHolding = true
                    defer { refreshingHolding = false }
                    await refreshAccounts(force: true)
                }
            } label: {
                Group {
                    if refreshingHolding { ProgressView() }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(refreshingHolding)
            .accessibilityLabel("Refresh position")
            .accessibilityIdentifier("brokerage.holding.refresh")
        }
    }

    private func holdingComparisonScope(_ selection: HoldingSelection, account: BrokeragePortfolioReceipt.Account,
                                        company: ResearchCompany? = nil, listing: HeldSECListing? = nil) -> PortfolioComparisonEntry.LinkedAnchor? {
        let rows = PositionsByStock.make(accounts: [account], directory: owner.companies) { _ in nil }.rows
        guard let row = rows.first(where: { $0.lots.contains(where: { $0.position.id == selection.positionID }) }),
              let anchor = PortfolioComparisonEntry.Holding(row),
              rows.compactMap(PortfolioComparisonEntry.Holding.init).contains(where: { anchor.canPair(with: $0) }) else { return nil }
        let scope = PortfolioComparisonEntry.LinkedScope(accountIDs: [account.id], session: selection.session,
                                                         lastReadFailed: false, anchorPosition: selection)
        return .init(scope: scope, holding: anchor, company: company, listing: listing)
    }

    private func linkedComparisonAction(_ anchor: PortfolioComparisonEntry.LinkedAnchor?) -> (() -> Void)? {
        guard let anchor else { return nil }
        return { holdingComparison = anchor }
    }

    private func holdingsSync(_ account: BrokeragePortfolioReceipt.Account) -> some View {
        Text(account.positionsAsOf.map { "SnapTrade · Positions synced \(displayTime($0))" }
             ?? "SnapTrade · Positions sync time unavailable")
            .font(.kea(.caption)).foregroundStyle(Palette.muted)
    }

    private func holdingExposure(_ position: BrokerageHoldingsAllocation.Holding, in group: BrokerageHoldingsAllocation.Group,
                                 allocation: BrokerageHoldingsAllocation, account: BrokeragePortfolioReceipt.Account,
                                 focused: HoldingSelection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LinkedHoldingWeight(weight: position.weight, currency: group.currency)
                .accessibilityIdentifier("brokerage.holding.exposureWeight")
            Text("\(position.value < 0 ? "Short" : "Long") · \(allocation.included) of \(allocation.reported) reported positions valued")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            holdingsSync(account)
            holdingsAllocation(account: account, focused: focused)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brokerage.holding.exposure")
    }

    private func holdingFinancialsLabel(_ symbol: String) -> some View {
        Label("\(symbol) financials", systemImage: "tablecells")
            .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
    }

    @ViewBuilder private func holdingAlertLink(_ position: BrokeragePortfolioReceipt.Position) -> some View {
        if sample == nil && owner.isConnected {
            if let company = position.researchCompany(in: owner.companies) {
                NavigationLink {
                    PriceAlertsView(initialSymbol: company.symbol, localHoldingNavigation: true)
                } label: { Label("Price alerts", systemImage: "bell") }
                .accessibilityIdentifier("brokerage.holding.priceAlerts")
            } else if let held = position.heldSECListing(outside: owner.companies) {
                NavigationLink {
                    BrokerageListingDestination(holding: held, purpose: .priceAlerts)
                } label: { Label("Price alerts", systemImage: "bell") }
                .accessibilityIdentifier("brokerage.holding.priceAlerts")
            }
        }
    }

    private func asOf(_ stamp: String?) -> String {
        stamp.map { "As of " + displayTime($0) } ?? "As-of time unavailable"
    }

    private func secExchange(for position: BrokeragePortfolioReceipt.Position) -> String? {
        position.secExchange
    }

    private func displayTime(_ stamp: String) -> String {
        ResearchDate.displayWithTimeZone(stamp)
    }
}

// MARK: - Brokerage chooser and listing destinations
/// Robinhood, Charles Schwab and Fidelity first, then every supported brokerage. Choosing only opens SnapTrade's
/// read-only flow, where the reader signs in to the broker and approves access; no account data is sent here.
private struct BrokerageChooserPanel: View {
    let close: () -> Void
    let choose: (BrokerageConnectionOptions.Broker?) -> Void
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var read: (key: String, options: BrokerageConnectionOptions?, failed: Bool)?
    @State private var attempt = 0

    private var key: String { "\(owner.sessionID)|\(owner.isConnected)|\(attempt)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Approve read-only access through SnapTrade. Kea can receive holdings, balances, and available account history. Your brokerage sign-in stays outside Kea.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Link("How SnapTrade handles your data", destination: URL(string: "https://snaptrade.com/personal-security")!)
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44, alignment: .leading)
                }
                if let read, read.key == key {
                    brokerageChoices(read.options, failed: read.failed)
                } else {
                    ProgressView("Checking available brokerages").frame(minHeight: 44)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .safeAreaInset(edge: .top, spacing: 0) { KeaPanelBar(title: "Connect a brokerage", close: close) }
        .task(id: key) { await load(key) }
    }

    private func brokerageChoices(_ options: BrokerageConnectionOptions?, failed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let status = BrokerageChooser.status(options, readFailed: failed) {
                Text(status).font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if BrokerageChooser.canRetry(options, readFailed: failed) {
                    Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                }
            }
            Text("Your brokerages").font(.display(.title3, weight: .semibold)).accessibilityAddTraits(.isHeader)
            ForEach(BrokerageChooser.rows(options)) { row in
                Button { choose(row.broker) } label: {
                    choice(row.title, note: row.note, available: row.available)
                }
                .buttonStyle(RowPressStyle())
                .disabled(!row.available)
                .accessibilityIdentifier("brokerage.choose.\(row.title)")
                Hairline()
            }
            if BrokerageChooser.canSeeAll(options) {
                Button { choose(nil) } label: {
                    choice("See all supported brokerages", note: "Opens SnapTrade’s list.", available: true)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("brokerage.choose.all")
            }
        }
    }

    private func choice(_ title: String, note: String?, available: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.kea(.body, weight: .semibold))
                    .foregroundStyle(available ? Palette.ink : Palette.muted)
                if let note {
                    Text(note).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if available {
                Image(systemName: "chevron.right").foregroundStyle(Palette.faint).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 6).frame(minHeight: 48).contentShape(Rectangle())
    }

    @MainActor private func load(_ requested: String) async {
        guard owner.isConnected else { read = (requested, nil, true); return }
        do {
            let options = try await owner.readBrokerageOptions()
            guard !Task.isCancelled, requested == key else { return }
            read = (requested, options, false)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, requested == key else { return }
            read = (requested, nil, true)
        }
    }
}

/// Resolves a held ticker to a verified SEC listing on the owner server, then opens research, price
/// alerts, financials or a comparison for it.
private struct BrokerageListingDestination: View {
    let holding: HeldSECListing
    var purpose: Purpose = .research
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var status: Status = .loading
    @State private var attempt = 0

    enum Purpose { case research, priceAlerts, financials, comparison }
    private enum Status {
        case loading, unavailable, unmatched
        case verified(request: Request, listing: SECListing)
    }
    private struct Request: Equatable {
        let session: UUID
        let holding: HeldSECListing
        let attempt: Int
    }

    private var request: Request { .init(session: owner.sessionID, holding: holding, attempt: attempt) }

    var body: some View {
        let key = request
        Group {
            if case .verified(let completed, let listing) = status, owner.isConnected, completed == key {
                switch purpose {
                case .research: SECListingView(listing: listing)
                case .priceAlerts: PriceAlertsView(initialListing: listing, localHoldingNavigation: true)
                case .financials: ListedCompanyStatementPage(listing: listing, statement: .income, originTab: .portfolio)
                case .comparison: ListedPeerComparison(listing: listing, startingPeriod: .quarterly)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    switch status {
                    case .loading, .verified: ProgressView("Finding SEC records")
                    case .unavailable:
                        Text("The SEC listing could not be checked.")
                        if owner.isConnected { Button("Try again") { attempt += 1 } }
                    case .unmatched:
                        Text("Kea couldn’t confirm \(holding.symbol) on \(holding.exchange) in SEC records.")
                            .accessibilityIdentifier("brokerage.holding.unconfirmedListing")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(20).readableWidth().canvasBackground()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task(id: key) { await resolve(key) }
    }

    private var title: String {
        switch purpose {
        case .research: holding.symbol
        case .priceAlerts: "Price alerts"
        case .financials: "\(holding.symbol) income statement"
        case .comparison: "Compare \(holding.symbol)"
        }
    }

    private func resolve(_ key: Request) async {
        guard key == request, !Task.isCancelled else { return }
        guard owner.isConnected else { status = .unavailable; return }
        if case .verified(let completed, _) = status, completed == key { return }
        status = .loading
        do {
            let receipt = try await owner.searchSECListings(key.holding.symbol)
            try Task.checkCancellation()
            guard key == request else { return }
            guard let receipt, receipt.status == .available else { status = .unavailable; return }
            guard let listing = key.holding.exactListing(in: receipt.listings) else { status = .unmatched; return }
            status = .verified(request: key, listing: listing)
        } catch is CancellationError { return }
        catch { if !Task.isCancelled, key == request { status = .unavailable } }
    }
}
#endif


private struct StandalonePortfolioTitle: ViewModifier {
    let active: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if active { content.navigationTitle("Portfolio").navigationBarTitleDisplayMode(.inline) } else { content }
    }
}
