//
//  ImportedBrokerageActivity.swift
//  Kea
//
//  Brokerage activity the user imports from a CSV export, for a manual (unlinked) portfolio.
//  `BrokerageActivityCSV` parses common broker export layouts; `BrokerageActivityBook` stores rows
//  per portfolio in `portfolio-activity.json` on this iPhone (at most 4,000 rows and 6 MB);
//  `ImportedCashActivity` totals dividends, interest and transfers. The SwiftUI view lists,
//  filters and imports activity.
//  Design: docs/design/portfolio-and-brokerage.md
//  Design: docs/ui/portfolio.md
//

import Foundation

/// One imported row: date, action code (BUY, SELL, DIVIDEND, ACH…), optional ticker, signed cash
/// amount, units and price, currency and the original description.
struct ImportedBrokerageActivity: Codable, Hashable {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", trades = "Trades", dividends = "Dividends", cash = "Cash"
        var id: Self { self }
    }

    let date: String
    let code: String
    let symbol: String?
    let amount: Decimal?
    let currency: String
    let units: Decimal?
    var price: Decimal? = nil
    let detail: String?

    var title: String {
        switch code {
        case "BUY": "Buy"
        case "SELL": "Sell"
        case "CDIV", "DIVIDEND": "Dividend"
        case "ACH": "Cash transfer"
        case "DEPOSIT": "Deposit"
        case "WITHDRAWAL": "Withdrawal"
        case "INT", "INTEREST": "Interest"
        case "REINVEST": "Reinvestment"
        case "OTHER": "Other activity"
        default: code
        }
    }

    /// Which list filter a row belongs to, by action code.
    func matches(_ filter: Filter) -> Bool {
        switch filter {
        case .all: true
        case .trades: ["BUY", "SELL"].contains(code)
        case .dividends: ["CDIV", "DIVIDEND"].contains(code)
        case .cash: ["ACH", "DEPOSIT", "WITHDRAWAL", "INT", "INTEREST"].contains(code)
        }
    }

    /// Field checks applied on import and when loading the saved file.
    var valid: Bool {
        date.count == 10 && OwnerFilingCheckValidator.timestamp(date, dateAllowed: true) != nil
            && code.range(of: #"\A[A-Z0-9][A-Z0-9 -]{0,39}\z"#, options: .regularExpression) != nil
            && (symbol.map(ResearchCompanyValidator.validSymbol) ?? true)
            && PortfolioPosition.currencies.contains(currency)
            && (amount.map(Self.validNumber) ?? true) && (units.map(Self.validNumber) ?? true)
            && (price.map { $0 >= 0 && Self.validNumber($0) } ?? true)
            && (detail.map { value in
                !value.isEmpty && value.count <= 600
                    && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t" }
            } ?? true)
    }

    private static func validNumber(_ value: Decimal) -> Bool {
        !value.isNaN && abs(value) <= 999_999_999_999_999
    }

    /// The earlier saved format recorded the signed cash amount and quantity without a fill price.
    fileprivate var overlapIdentity: Self {
        var key = self
        key.price = nil
        return key
    }
}

/// A chart interval (after `after`, through `through`) in one currency.
struct ImportedActivityInterval {
    let after: String
    let through: String
    let currency: String

    func records(in activity: [ImportedBrokerageActivity]) -> [ImportedBrokerageActivity] {
        activity.filter { $0.date > after && $0.date <= through && $0.currency == currency }
    }
}

/// Cash totals over a period (last 30 days, year to date, or everything), per currency.
enum ImportedCashActivity {
    enum Period: String, CaseIterable, Identifiable {
        case month = "30 days", year = "Year to date", all = "All imported"
        var id: Self { self }
    }

    struct CurrencyTotals: Identifiable, Equatable {
        let currency: String
        var dividends: Decimal? = nil
        var interest: Decimal? = nil
        var transfers: Decimal? = nil
        var id: String { currency }
    }

    struct Summary {
        let firstRecord: String
        let latestRecord: String
        let currencies: [CurrencyTotals]
    }

    /// Sums dividends, interest and transfers per currency for rows in the period, using New York
    /// calendar days. Nil when no rows fall in the period.
    static func summary(_ transactions: [ImportedBrokerageActivity], period: Period, now: Date = .now) -> Summary? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func day(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let end = day(now)
        let start: String
        switch period {
        case .all: start = ""
        case .month: start = day(calendar.date(byAdding: .day, value: -29, to: now) ?? now)
        case .year: start = String(end.prefix(4)) + "-01-01"
        }
        let records = transactions.filter { $0.date >= start && $0.date <= end }
        guard let first = records.map(\.date).min(), let last = records.map(\.date).max() else { return nil }
        var totals: [String: CurrencyTotals] = [:]
        for transaction in records {
            guard let amount = transaction.amount else { continue }
            let currency = transaction.currency
            switch transaction.code {
            case "CDIV", "DIVIDEND":
                let existing = totals[currency]?.dividends ?? 0
                totals[currency, default: .init(currency: currency)].dividends = existing + amount
            case "INT", "INTEREST":
                let existing = totals[currency]?.interest ?? 0
                totals[currency, default: .init(currency: currency)].interest = existing + amount
            case "ACH", "DEPOSIT", "WITHDRAWAL":
                let existing = totals[currency]?.transfers ?? 0
                totals[currency, default: .init(currency: currency)].transfers = existing + amount
            default: continue
            }
        }
        return Summary(firstRecord: first, latestRecord: last, currencies: totals.values.sorted { $0.currency < $1.currency })
    }
}

/// Parses activity CSVs (up to 1 MB). Columns are found by header name aliases; files with an
/// "Action" column instead of a transaction code are mapped to Kea's codes.
enum BrokerageActivityCSV {
    static let limit = 1024 * 1024

    private struct Columns {
        let date: Int
        let code: Int
        let amount: Int
        let symbol: Int?
        let units: Int?
        let price: Int?
        let detail: Int?
        let currency: Int?
        let account: Int?
        let usesAction: Bool

        init?(_ header: [String]) {
            let names = header.map { $0.lowercased().filter(\.isLetter) }
            func column(_ aliases: String...) -> Int? {
                for name in aliases {
                    if let index = names.firstIndex(of: name) { return index }
                }
                return nil
            }
            let coded = column("transcode", "transactiontype", "activitytype")
            guard let date = column("activitydate", "transactiondate", "rundate", "date"),
                  let code = coded ?? column("action"),
                  let amount = column("amount", "netamount", "amountusd") else { return nil }
            self.date = date
            self.code = code
            self.amount = amount
            usesAction = coded == nil
            symbol = column("instrument", "symbol", "ticker")
            units = column("quantity", "shares")
            price = column("price", "fillprice", "pricepershare")
            detail = column("description", "details")
            currency = column("currency", "currencycode")
            account = column("accountnumber", "account", "accountname")
        }
    }

    /// Parses every row or throws a `PositionsCSV.Issue` naming the bad line. Rejects files that mix
    /// accounts, and ignores a trailing one-cell disclaimer line.
    static func decode(_ data: Data) throws -> [ImportedBrokerageActivity] {
        let table = try HoldingsCSVMapping.parse(data, limit: limit, matchingHeader: { Columns($0) != nil })
        guard let columns = Columns(table.header) else { throw PositionsCSV.Issue(message: "The report is missing required columns.") }
        func value(_ row: [String], _ index: Int?) -> String {
            guard let index, row.indices.contains(index) else { return "" }
            return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // A trailing single-cell note cannot contain a dated event, code or financial value.
        let last = table.rows.lastIndex { row in
            let entries = row.filter { !$0.isEmpty }
            if entries.isEmpty { return false }
            let hasFields = [columns.code, columns.amount, columns.units, columns.price].contains { !value(row, $0).isEmpty }
            let dateText = value(row, columns.date)
            return entries.count != 1 || hasFields || date(dateText) != nil
                || !entries[0].contains(where: \.isWhitespace) || entries[0].count < 24
        }
        var transactions: [ImportedBrokerageActivity] = []
        var sourceAccount: String?
        var sawUnassignedAction = false
        for (row, line) in zip(table.rows.prefix((last ?? -1) + 1), table.lines) {
            if row.allSatisfy(\.isEmpty) { continue }
            func cell(_ index: Int?) -> String { value(row, index) }
            func invalid(_ field: String) -> PositionsCSV.Issue {
                .init(message: "Line \(line) has an unreadable \(field). Check the original report.")
            }

            guard row.count == table.header.count else { throw invalid("column count") }
            guard let day = date(cell(columns.date)) else { throw invalid("activity date") }
            let account = cell(columns.account)
            if columns.usesAction && columns.account != nil && account.isEmpty { sawUnassignedAction = true }
            if !account.isEmpty {
                guard sourceAccount == nil || sourceAccount == account else {
                    throw PositionsCSV.Issue(message: "Choose a report for one brokerage account at a time.")
                }
                sourceAccount = account
            }
            if sawUnassignedAction && sourceAccount != nil {
                throw PositionsCSV.Issue(message: "Some rows do not name their brokerage account. Export one account and try again.")
            }
            let amount = cell(columns.amount), quantity = cell(columns.units), quotedPrice = cell(columns.price)
            let currency = columns.currency == nil ? "USD" : cell(columns.currency).uppercased()
            let amountValue = decimal(amount, allowsDollar: currency == "USD")
            let units = decimal(quantity)
            let price = decimal(quotedPrice, allowsDollar: currency == "USD")
            func absent(_ field: String) -> Bool {
                field.isEmpty || (columns.usesAction && ["-", "--", "—", "N/A"].contains(field.uppercased()))
            }
            guard absent(amount) || amountValue != nil else { throw invalid("amount") }
            guard absent(quantity) || units != nil else { throw invalid("quantity") }
            guard absent(quotedPrice) || price != nil else { throw invalid("price") }
            let instrument = cell(columns.symbol).uppercased()
            let detail = cell(columns.detail)
            let normalizedDetail = detail.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            let symbol = ResearchCompanyValidator.validSymbol(instrument) && instrument != "0" ? instrument : nil
            let originalAction = cell(columns.code)
            var code = originalAction.uppercased()
            var description = normalizedDetail
            if columns.usesAction {
                guard !originalAction.isEmpty || (!description.isEmpty && amountValue != nil) else { throw invalid("action") }
                code = actionCode(originalAction, hasSymbol: symbol != nil)
                // Keep the original wording so stock, cash and unclassified events are distinguishable in review.
                if !originalAction.isEmpty && originalAction != description {
                    description = [originalAction, description].filter { !$0.isEmpty }.joined(separator: "\n")
                }
            }
            let transaction = ImportedBrokerageActivity(date: day, code: code, symbol: symbol, amount: amountValue,
                currency: currency, units: units, price: price, detail: description.isEmpty ? nil : description)
            guard transaction.valid else { throw invalid("transaction type, currency or description") }
            transactions.append(transaction)
        }
        guard !transactions.isEmpty else { throw PositionsCSV.Issue(message: "The report has no activity rows.") }
        return transactions
    }

    /// Maps a broker's free-text action to a Kea code; anything unrecognized becomes "OTHER".
    private static func actionCode(_ value: String, hasSymbol: Bool) -> String {
        let action = value.split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
        switch action {
        case "BUY" where hasSymbol: return "BUY"
        case "SELL" where hasSymbol: return "SELL"
        case "CASH DIVIDEND", "QUALIFIED DIVIDEND", "NON-QUALIFIED DIVIDEND", "DIVIDEND": return "DIVIDEND"
        case "INTEREST", "BANK INTEREST", "CREDIT INTEREST": return "INTEREST"
        case "CASH DEPOSIT", "DEPOSIT": return "DEPOSIT"
        case "CASH WITHDRAWAL", "WITHDRAWAL": return "WITHDRAWAL"
        case "MONEYLINK TRANSFER", "BANK TRANSFER", "ELECTRONIC FUNDS TRANSFER": return "ACH"
        case "REINVEST SHARES", "REINVEST DIVIDEND", "REINVESTMENT": return "REINVEST"
        default:
            if hasSymbol && action.hasPrefix("YOU BOUGHT ") { return "BUY" }
            if hasSymbol && action.hasPrefix("YOU SOLD ") { return "SELL" }
            if action.hasPrefix("DIVIDEND RECEIVED ") { return "DIVIDEND" }
            if action.hasPrefix("INTEREST EARNED ") { return "INTEREST" }
            if action.hasPrefix("ELECTRONIC FUNDS TRANSFER ") { return "ACH" }
            return "OTHER"
        }
    }

    /// Accepts "yyyy-MM-dd" or "M/d/yyyy" and returns "yyyy-MM-dd".
    private static func date(_ raw: String) -> String? {
        var iso = raw
        if raw.contains("/") {
            let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, (1...2).contains(parts[0].count), (1...2).contains(parts[1].count), parts[2].count == 4,
                  let month = Int(parts[0]), let day = Int(parts[1]), let year = Int(parts[2]) else { return nil }
            iso = String(format: "%04d-%02d-%02d", year, month, day)
        }
        guard iso.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil,
              OwnerFilingCheckValidator.timestamp(iso, dateAllowed: true) != nil else { return nil }
        return iso
    }

    /// Parses "-1,234.56", "(1,234.56)" or "$1234.56" (dollar sign only for USD).
    private static func decimal(_ raw: String, allowsDollar: Bool = false) -> Decimal? {
        var text = raw
        let negative = text.hasPrefix("-") || (text.hasPrefix("(") && text.hasSuffix(")"))
        if text.hasPrefix("-") || text.hasPrefix("+") { text.removeFirst() }
        else if negative { text = String(text.dropFirst().dropLast()) }
        if allowsDollar && text.hasPrefix("$") { text.removeFirst() }
        guard text.range(of: #"\A(?:[0-9]{1,15}|[0-9]{1,3}(?:,[0-9]{3}){1,4})(?:\.[0-9]{1,12})?\z"#, options: .regularExpression) != nil,
              let value = Decimal(string: text.replacingOccurrences(of: ",", with: ""), locale: .init(identifier: "en_US_POSIX")) else { return nil }
        return negative ? -value : value
    }
}

/// The saved activity for every manual portfolio. Writes check that the file hasn't changed
/// since it was read (`revision`) and are serialized with a lock.
struct BrokerageActivityBook {
    private struct Contents: Codable {
        let version: Int
        var portfolios: [String: [ImportedBrokerageActivity]]
    }

    enum Failure: LocalizedError {
        case unreadable, changed, capacity
        var errorDescription: String? {
            switch self {
            case .unreadable: "Kea couldn’t read the saved activity."
            case .changed: "The saved activity changed. Reopen Activity and import the file again."
            case .capacity: "This portfolio has reached the local activity limit of 4,000 transactions."
            }
        }
    }

    private static let filename = "portfolio-activity.json"
    private static let maximumBytes = 6_000_000
    private static let limit = 4_000
    private static let lock = NSLock()
    private let files: ResearchFileStore
    private var contents = Contents(version: 1, portfolios: [:])
    private var revision: Data?
    private(set) var canRead = true

    init(files: ResearchFileStore = .standard) {
        self.files = files
        do {
            guard let bytes = try Self.read(files) else { return }
            let decoded = try ResearchFileStore.decoder.decode(Contents.self, from: bytes)
            guard decoded.version == 1, decoded.portfolios.allSatisfy({ id, rows in
                Self.valid(id) && rows.count <= Self.limit && rows.allSatisfy(\.valid)
            }) else { throw Failure.unreadable }
            contents = decoded
            revision = bytes
        } catch { canRead = false }
    }

    func rows(in portfolio: String) -> [ImportedBrokerageActivity] { contents.portfolios[portfolio, default: []] }

    /// Compare occurrence counts so two identical fills in one report are preserved and reimporting that report does not duplicate them.
    func newRows(_ report: [ImportedBrokerageActivity], in portfolio: String) -> [ImportedBrokerageActivity] {
        var available: [ImportedBrokerageActivity: Int] = [:]
        for saved in rows(in: portfolio) { available[saved.overlapIdentity, default: 0] += 1 }
        return report.filter { row in
            let key = row.overlapIdentity
            guard let count = available[key], count > 0 else { return true }
            available[key] = count - 1
            return false
        }
    }

    /// Adds the rows not already saved and returns how many were added.
    mutating func merge(_ report: [ImportedBrokerageActivity], in portfolio: String) throws -> Int {
        guard canRead, Self.valid(portfolio), report.allSatisfy(\.valid) else { throw Failure.unreadable }
        let additions = newRows(report, in: portfolio)
        guard !additions.isEmpty else { return 0 }
        let combined = rows(in: portfolio) + additions
        guard combined.count <= Self.limit else { throw Failure.capacity }
        var next = contents
        next.portfolios[portfolio] = combined
        try write(next)
        return additions.count
    }

    mutating func clear(_ portfolio: String) throws {
        guard canRead else { throw Failure.unreadable }
        var next = contents
        next.portfolios[portfolio] = nil
        try write(next)
    }

    private static func valid(_ portfolio: String) -> Bool {
        portfolio.range(of: #"\A[A-Za-z0-9-]{1,60}\z"#, options: .regularExpression) != nil
    }

    private static func read(_ files: ResearchFileStore) throws -> Data? {
        let url = files.url(filename)
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size <= maximumBytes else { throw Failure.unreadable }
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private mutating func write(_ next: Contents) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard try Self.read(files) == revision else { throw Failure.changed }
        let bytes = try ResearchFileStore.encoder.encode(next)
        guard bytes.count <= Self.maximumBytes else { throw Failure.capacity }
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        #if os(iOS)
        try bytes.write(to: files.url(Self.filename), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: files.url(Self.filename), options: .atomic)
        #endif
        contents = next
        revision = bytes
    }
}

#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

/// Imported activity for one manual portfolio: cash summary, filter, list and CSV import.
struct ImportedBrokerageActivityView: View {
    let portfolioID: String
    let portfolioName: String
    var interval: ImportedActivityInterval? = nil
    @State private var book = BrokerageActivityBook()
    @State private var filter: ImportedBrokerageActivity.Filter = .all
    @State private var summaryPeriod: ImportedCashActivity.Period = .year
    @State private var limit = 50
    @State private var importing = false
    @State private var review: Review?
    @State private var clearing = false
    @State private var status: String?

    private struct Review: Identifiable {
        let id = UUID()
        let transactions: [ImportedBrokerageActivity]
        let additions: Int
    }

    private var transactions: [ImportedBrokerageActivity] {
        let rows = book.rows(in: portfolioID)
        return interval?.records(in: rows) ?? rows
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(portfolioName).font(.display(.largeTitle, weight: .light))
                if let interval {
                    Text("After \(ResearchDate.display(interval.after)) through \(ResearchDate.display(interval.through)) · \(interval.currency)")
                        .font(.mono(.caption)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("activity.valuationInterval")
                }
                if !book.canRead {
                    Text("Kea couldn’t read the saved activity on this device.").foregroundStyle(Palette.muted)
                } else {
                    if transactions.isEmpty {
                        Text(interval == nil
                             ? "Import a transaction history CSV from one brokerage account to see trades, dividends and cash movements. Kea stores it on this device."
                             : "There are no imported activity records for these dates and currency.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        Button("Import activity CSV") { importing = true }
                            .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("activity.import")
                    } else {
                        Button { importing = true } label: {
                            Label("Import activity CSV", systemImage: "square.and.arrow.down")
                                .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                        }.accessibilityIdentifier("activity.import")
                    }
                    if let status { Text(status).font(.kea(.footnote)).foregroundStyle(Palette.muted) }
                    if !transactions.isEmpty {
                        cashSummary
                        Text(period(transactions)).font(.mono(.caption)).foregroundStyle(Palette.muted)
                        Picker("Activity type", selection: $filter) {
                            ForEach(ImportedBrokerageActivity.Filter.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        activityRows
                    }
                }
            }
            .padding(20).readableWidth()
        }
        .overviewBackground()
        .navigationTitle("Activity").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if interval == nil && !transactions.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Manage activity", systemImage: "ellipsis.circle") {
                        Button("Clear imported activity", role: .destructive) { clearing = true }
                    }.tint(Palette.focus)
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText]) { result in
            do {
                let report = try BrokerageActivityCSV.decode(PortfolioPositionsView.readCSV(result.get(), limit: BrokerageActivityCSV.limit))
                status = nil
                review = .init(transactions: report, additions: book.newRows(report, in: portfolioID).count)
            } catch { status = error.localizedDescription }
        }
        .sheet(item: $review) { snapshot in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(portfolioName).font(.display(.title, weight: .light))
                        Text(period(snapshot.transactions)).font(.kea(.subheadline))
                        Text("\(snapshot.additions) new · \(snapshot.transactions.count - snapshot.additions) already imported")
                            .font(.kea(.headline))
                        Text("Activity is saved separately from your current holdings.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        ForEach(Array(snapshot.transactions.prefix(5).enumerated()), id: \.offset) { _, row in
                            transactionRow(row)
                        }
                    }.padding(20).readableWidth()
                }
                .overviewBackground()
                .navigationTitle("Review import").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { review = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(snapshot.additions == 0 ? "Done" : "Import") {
                            do {
                                let inserted = try book.merge(snapshot.transactions, in: portfolioID)
                                status = inserted == 0 ? "This report was already imported." : "Imported \(inserted) \(inserted == 1 ? "transaction" : "transactions")."
                            } catch { status = error.localizedDescription }
                            review = nil
                        }.accessibilityIdentifier("activity.confirmImport")
                    }
                }
            }
        }
        .confirmationDialog("Clear activity for \(portfolioName)?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Clear this portfolio’s activity", role: .destructive) {
                do { try book.clear(portfolioID); status = "Cleared this portfolio’s imported activity." }
                catch { status = error.localizedDescription }
            }
        }
        .onChange(of: filter) { _, _ in limit = 50 }
    }

    @ViewBuilder private var cashSummary: some View {
        if transactions.contains(where: { ($0.matches(.cash) || $0.matches(.dividends)) && $0.amount != nil }) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Cash activity", detail: "From your imported statements")
                if interval == nil {
                    Picker("Cash activity period", selection: $summaryPeriod) {
                        ForEach(ImportedCashActivity.Period.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
                let summary = ImportedCashActivity.summary(transactions, period: interval == nil ? summaryPeriod : .all)
                if let summary, !summary.currencies.isEmpty {
                    Text("Imported rows \(ResearchDate.display(summary.firstRecord)) – \(ResearchDate.display(summary.latestRecord))")
                        .font(.mono(.caption2)).foregroundStyle(Palette.muted)
                    ForEach(summary.currencies) { row in
                        if summary.currencies.count > 1 {
                            Text(row.currency).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        }
                        cashLine("Net dividends", amount: row.dividends, currency: row.currency)
                        cashLine("Interest", amount: row.interest, currency: row.currency)
                        cashLine("Net transfers", amount: row.transfers, currency: row.currency)
                    }
                } else {
                    Text("No imported dividends, interest or transfers in this period.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            }
            .padding(14)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 13))
        }
    }

    @ViewBuilder private func cashLine(_ title: String, amount: Decimal?, currency: String) -> some View {
        if let amount {
            LabeledContent(title, value: amount.formatted(.currency(code: currency)))
                .font(.kea(.subheadline)).monospacedDigit()
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var activityRows: some View {
        let shown = transactions.filter { $0.matches(filter) }.sorted { $0.date > $1.date }
        if shown.isEmpty {
            Text("No imported \(filter.rawValue.lowercased()) activity.").foregroundStyle(Palette.muted)
        }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.prefix(limit).enumerated()), id: \.offset) { _, row in
                transactionRow(row)
                Hairline()
            }
        }
        if shown.count > limit {
            Button("Show more activity") { limit += 50 }.frame(minHeight: 44)
        }
    }

    private func transactionRow(_ row: ImportedBrokerageActivity) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text([row.symbol, row.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.kea(.subheadline, weight: .semibold))
                Spacer(minLength: 6)
                if let amount = row.amount {
                    Text(amount.formatted(.currency(code: row.currency)))
                        .monospacedDigit().font(.kea(.subheadline))
                }
            }
            let details = [ResearchDate.display(row.date),
                           row.units.map { "\($0.formatted()) units" },
                           row.price.map { $0.formatted(.currency(code: row.currency)) }].compactMap { $0 }
            Text(details.joined(separator: " · "))
                .font(.mono(.caption2)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = row.detail {
                Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted).textSelection(.enabled)
            }
        }.padding(.vertical, 11)
    }

    private func period(_ rows: [ImportedBrokerageActivity]) -> String {
        let dates = rows.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return "" }
        return first == last ? ResearchDate.display(first) : "\(ResearchDate.display(first)) – \(ResearchDate.display(last))"
    }
}
#endif
