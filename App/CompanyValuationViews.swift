import Foundation

// Foundation-only math. All inputs describe one traded share, in the same currency.
struct PerShareValuation {
    let price: Decimal
    let earnings: Decimal?
    let dividends: Decimal?

    var priceEarnings: Decimal? {
        guard price > 0, let earnings, earnings > 0 else { return nil }
        return price / earnings
    }

    var dividendYield: Decimal? {
        guard price > 0, let dividends, dividends >= 0 else { return nil }
        return dividends / price
    }

    var payout: Decimal? {
        guard let earnings, earnings > 0, let dividends, dividends >= 0 else { return nil }
        return dividends / earnings
    }
}

/// Dividends declared per share exactly as each original filing reported them.
///
/// Company Facts keeps the latest filing for each period. One annual report restates its
/// comparative years on that report's share basis, so amounts from the *same* filing compare.
/// Amounts from different filings may sit on different split bases, so they're listed as filed
/// and never turned into a growth figure. An absent year is a gap, never a zero.
struct DividendDeclarationHistory: Equatable {
    struct Filing: Hashable {
        let form: String
        let filedAt: String
        let accession: String
        /// Original SEC filing index. Nil only for the fictional sample.
        let url: String?
    }

    struct Entry: Identifiable, Equatable {
        /// The value text exactly as received.
        let asFiled: String
        let amount: Decimal
        let periodStart: String
        let periodEnd: String
        let filing: Filing
        var id: String { periodEnd }
    }

    enum Change: Equatable {
        /// Percent change from the year before, both read from this same filing.
        case percent(Decimal, priorEnd: String)
        /// The year before exists but came from a different filing.
        case differentFiling(priorEnd: String)
        /// The year before was reported as zero or negative.
        case noBaseline(priorEnd: String)
        /// No period one fiscal year earlier in this history.
        case noPrior
    }

    enum Payout: Equatable {
        /// Declared dividends / diluted EPS for the same period, unit, basis and filing.
        case ratio(Decimal)
        case earningsNotPositive
        /// No diluted EPS for this exact period in the same filing.
        case unmatched
    }

    struct Year: Identifiable, Equatable {
        let declared: Entry
        let earnings: Entry?
        let change: Change
        let payout: Payout
        var id: String { declared.id }
    }

    enum Row: Identifiable, Equatable {
        case year(Year)
        /// Fiscal years between two reported years with no declared amount in this source.
        case gap(newerEnd: String, olderEnd: String, missing: Int)
        var id: String {
            switch self {
            case .year(let year): return year.id
            case .gap(let newer, let older, _): return "gap|\(newer)|\(older)"
            }
        }
    }

    /// The newest run of consecutive years that all come from one filing.
    struct Span: Equatable {
        let newest: Entry
        let oldest: Entry
        let years: Int
        /// Percent change from oldest to newest.
        let total: Decimal
        /// Compound yearly rate in percent, for three or more years.
        let perYear: Double?
    }

    struct FilingGroup: Identifiable, Equatable {
        let filing: Filing
        let periodEnds: [String]
        var id: String { filing.accession }
    }

    let unit: String
    let accountingBasis: String
    let rows: [Row]

    var years: [Year] { rows.compactMap { if case .year(let year) = $0 { return year }; return nil } }

    /// Builds the history from annual points. EPS is used only where it matches the declared
    /// amount's period, unit, accounting basis and filing.
    init(declared: [Entry], earnings: [Entry] = [], unit: String, accountingBasis: String,
         earningsUnit: String? = nil, earningsBasis: String? = nil) {
        self.unit = unit
        self.accountingBasis = accountingBasis
        let entries = declared.sorted { $0.periodEnd > $1.periodEnd }
        let matchingEPS = earningsUnit == unit && earningsBasis == accountingBasis ? earnings : []
        var rows: [Row] = []
        for (index, entry) in entries.enumerated() {
            let older = index + 1 < entries.count ? entries[index + 1] : nil
            let change: Change
            if let older, Self.isYearBefore(older, entry) {
                if older.filing.accession != entry.filing.accession { change = .differentFiling(priorEnd: older.periodEnd) }
                else if older.amount <= 0 { change = .noBaseline(priorEnd: older.periodEnd) }
                else { change = .percent((entry.amount - older.amount) / older.amount * 100, priorEnd: older.periodEnd) }
            } else {
                change = .noPrior
            }
            let eps = matchingEPS.first {
                $0.periodStart == entry.periodStart && $0.periodEnd == entry.periodEnd && $0.filing.accession == entry.filing.accession
            }
            let payout: Payout
            if let eps {
                payout = eps.amount > 0 && entry.amount >= 0 ? .ratio(entry.amount / eps.amount) : .earningsNotPositive
            } else {
                payout = .unmatched
            }
            rows.append(.year(Year(declared: entry, earnings: eps, change: change, payout: payout)))
            if let older, !Self.isYearBefore(older, entry), let missing = Self.missingYears(between: older, and: entry) {
                rows.append(.gap(newerEnd: entry.periodEnd, olderEnd: older.periodEnd, missing: missing))
            }
        }
        self.rows = rows
    }

    var span: Span? {
        let years = self.years
        guard let newest = years.first?.declared else { return nil }
        var oldest = newest
        var count = 1
        for year in years.dropFirst() {
            guard year.declared.filing.accession == newest.filing.accession, Self.isYearBefore(year.declared, oldest) else { break }
            oldest = year.declared
            count += 1
        }
        guard count >= 2, oldest.amount > 0, newest.amount >= 0 else { return nil }
        let ratio = newest.amount / oldest.amount
        let perYear: Double? = count >= 3 && newest.amount > 0
            ? (pow(NSDecimalNumber(decimal: ratio).doubleValue, 1 / Double(count - 1)) - 1) * 100 : nil
        return Span(newest: newest, oldest: oldest, years: count, total: (ratio - 1) * 100, perYear: perYear)
    }

    /// True when every listed year shares one filing, so the whole table is on one share basis.
    var singleFiling: Bool { Set(years.map(\.declared.filing.accession)).count <= 1 }

    var filings: [FilingGroup] {
        var order: [Filing] = []
        var periods: [String: [String]] = [:]
        for year in years {
            let filing = year.declared.filing
            if periods[filing.accession] == nil { order.append(filing) }
            periods[filing.accession, default: []].append(year.declared.periodEnd)
        }
        return order.map { FilingGroup(filing: $0, periodEnds: periods[$0.accession] ?? []) }
            .sorted { $0.filing.filedAt != $1.filing.filedAt ? $0.filing.filedAt > $1.filing.filedAt : $0.filing.accession > $1.filing.accession }
    }

    // MARK: Quarters

    /// A declared quarterly amount with its same-filing year-earlier quarter, when there is one.
    struct Quarter: Identifiable, Equatable {
        let declared: Entry
        let change: Change
        var id: String { declared.id }
    }

    /// Quarterly declarations newest first. Year-over-year change only within one filing,
    /// since a 10-Q restates its prior-year quarter on its own share basis.
    static func quarters(_ entries: [Entry]) -> [Quarter] {
        let sorted = entries.sorted { $0.periodEnd > $1.periodEnd }
        return sorted.map { entry in
            guard let prior = sorted.first(where: { isYearBefore($0, entry) }) else { return Quarter(declared: entry, change: .noPrior) }
            if prior.filing.accession != entry.filing.accession { return Quarter(declared: entry, change: .differentFiling(priorEnd: prior.periodEnd)) }
            if prior.amount <= 0 { return Quarter(declared: entry, change: .noBaseline(priorEnd: prior.periodEnd)) }
            return Quarter(declared: entry, change: .percent((entry.amount - prior.amount) / prior.amount * 100, priorEnd: prior.periodEnd))
        }
    }

    // MARK: Calendar

    static func day(_ text: String) -> Date? {
        guard text.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil else { return nil }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let check = utc.dateComponents([.year, .month, .day], from: date)
        return check.year == parts[0] && check.month == parts[1] && check.day == parts[2] ? date : nil
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static let week: TimeInterval = 7 * 86_400

    /// One fiscal year earlier with a matching length, allowing for 52/53-week calendars.
    static func isYearBefore(_ older: Entry, _ newer: Entry) -> Bool {
        guard let end = day(newer.periodEnd), let start = day(newer.periodStart),
              let otherEnd = day(older.periodEnd), let otherStart = day(older.periodStart),
              let expected = utc.date(byAdding: .year, value: -1, to: end) else { return false }
        return abs(otherEnd.timeIntervalSince(expected)) <= week
            && abs(otherEnd.timeIntervalSince(otherStart) - end.timeIntervalSince(start)) <= week
    }

    /// Whole fiscal years with no row between two annual entries, if at least one is missing.
    static func missingYears(between older: Entry, and newer: Entry) -> Int? {
        guard let end = day(newer.periodEnd), let otherEnd = day(older.periodEnd) else { return nil }
        let years = Int((end.timeIntervalSince(otherEnd) / (365.2425 * 86_400)).rounded())
        return years >= 2 ? years - 1 : nil
    }
}

extension DividendDeclarationHistory.Entry {
    init?(_ point: OwnerFinancialHistory.Point) {
        guard let amount = point.decimal else { return nil }
        self.init(asFiled: point.value, amount: amount, periodStart: point.periodStart, periodEnd: point.periodEnd,
                  filing: .init(form: point.form, filedAt: point.filedAt, accession: point.accession, url: point.filingUrl))
    }
}

extension DividendDeclarationHistory {
    /// Annual history from verified Company Facts. Nil when no declared amount was reported.
    init?(dividends: OwnerFinancialHistory.Metric?, earnings: OwnerFinancialHistory.Metric?) {
        guard let dividends, dividends.status == .available, let unit = dividends.unit, let basis = dividends.accountingBasis,
              !dividends.annual.isEmpty else { return nil }
        let usableEPS = earnings.flatMap { $0.status == .available ? $0 : nil }
        self.init(declared: dividends.annual.compactMap(Entry.init), earnings: usableEPS?.annual.compactMap(Entry.init) ?? [],
                  unit: unit, accountingBasis: basis, earningsUnit: usableEPS?.unit, earningsBasis: usableEPS?.accountingBasis)
    }
}

struct SampleDividendYear {
    let earnings: Decimal
    let payments: [Decimal]
    let periods = ["Q1 2024", "Q2 2024", "Q3 2024", "Q4 2024"]
    var dividends: Decimal { payments.reduce(0, +) }

    init(symbol: String) {
        let seed = symbol.utf8.reduce(7) { ($0 * 31 + Int($1)) % 10_007 }
        earnings = symbol == "ANT" ? -1.2 : Decimal(120 + seed % 440) / 100
        let first = symbol == "ANT" ? 0 : 5 + seed % 30
        payments = [first, first, first, first == 0 ? 0 : first + 2].map { Decimal($0) / 100 }
    }

    /// A fictional five-year declared history: three years restated in one sample annual report and
    /// two older years from an earlier report on a pre-split basis, so the table shows both cases.
    var history: DividendDeclarationHistory? {
        guard dividends > 0 else { return nil }
        let current = DividendDeclarationHistory.Filing(form: "Sample 10-K", filedAt: "2025-02-14", accession: "sample-2024", url: nil)
        let older = DividendDeclarationHistory.Filing(form: "Sample 10-K", filedAt: "2022-02-11", accession: "sample-2021", url: nil)
        func entry(_ year: Int, _ amount: Decimal, _ filing: DividendDeclarationHistory.Filing) -> DividendDeclarationHistory.Entry {
            .init(asFiled: "\(amount)", amount: amount, periodStart: "\(year)-01-01", periodEnd: "\(year)-12-31", filing: filing)
        }
        let step = Decimal(2) / 100
        let declared = [entry(2024, dividends, current), entry(2023, dividends - step, current), entry(2022, dividends - 2 * step, current),
                        entry(2021, (dividends - 3 * step) * 2, older), entry(2020, (dividends - 4 * step) * 2, older)]
        let eps = [entry(2024, earnings, current), entry(2023, earnings - step * 5, current)]
        return .init(declared: declared, earnings: eps, unit: "USD/shares", accountingBasis: "US GAAP",
                     earningsUnit: "USD/shares", earningsBasis: "US GAAP")
    }
}

#if os(iOS)
import SwiftUI

struct CompanyValuationEntry: View {
    let company: ResearchCompany
    let isSample: Bool
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Valuation and dividends").font(.headline)
                    Text(isSample ? "Sample P/E, yield and dividend history" : "Declared dividend history, per-share earnings and price scenarios")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) {
            CompanyValuationReader(company: company, isSample: isSample)
                .id("\(company.symbol)-\(isSample)")
        }
        .onChange(of: company.symbol) { _, _ in isOpen = false }
        .onChange(of: isSample) { _, _ in isOpen = false }
    }
}

private struct CompanyValuationReader: View {
    private struct Reported {
        let key: String
        let history: OwnerFinancialHistory?
        /// Long-term history was requested but only the recent read is available.
        let recentOnly: Bool
    }

    let company: ResearchCompany
    let isSample: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.companyMarketSource) private var market
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var published: (key: String, quote: MarketSnapshot)?
    @State private var reported: Reported?
    @State private var depth = FinancialHistoryDepth.recent
    @State private var scenario = false
    @State private var price = ""
    @State private var earnings = ""
    @State private var dividends = ""
    @State private var currency = "USD"

    private var sample: SampleDividendYear { SampleDividendYear(symbol: company.symbol) }
    private var key: String { "\(owner.sessionID)|\(market?.id ?? "")|\(company.symbol)|\(isSample)" }
    private var historyKey: String { "\(key)|\(depth.rawValue)" }
    private var quote: MarketSnapshot? { published.flatMap { $0.key == key ? $0.quote : nil } }
    private var current: Reported? { reported.flatMap { $0.key == historyKey ? $0 : nil } }
    private var history: OwnerFinancialHistory? { current?.history }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("View", selection: $scenario) {
                        Text(isSample ? "Sample figures" : "Company figures").tag(false)
                        Text("What if").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if scenario {
                        scenarioSection
                    } else if isSample, let value = quote?.price?.value {
                        sampleSection(value)
                    } else if isSample {
                        ProgressView("Loading sample")
                    } else {
                        liveSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .canvasBackground()
            .navigationTitle("\(company.symbol) valuation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: key) {
                let current = key
                let result: MarketSnapshot?
                if isSample {
                    result = SampleMarketSeries.snapshot(symbol: company.symbol, range: .day)
                } else {
                    result = try? await market?.load(company.symbol, .day)
                }
                guard !Task.isCancelled, current == key, let result, result.availability == .available,
                      result.ticker == company.symbol, result.price != nil, result.asOf != nil,
                      result.feed != nil else { return }
                published = (current, result)
            }
            .task(id: historyKey) {
                guard !isSample, owner.isConnected else { return }
                let requested = historyKey
                let wanted = depth
                var recentOnly = false
                var value: OwnerFinancialHistory?
                do {
                    value = try await owner.readFinancialHistory(for: company, depth: wanted)
                } catch let error as OwnerResearchError where wanted == .extended
                    && (error == .serverStatus(400) || error == .draftUnavailable) {
                    value = try? await owner.readFinancialHistory(for: company)
                    recentOnly = value != nil
                } catch {
                    value = nil
                }
                guard !Task.isCancelled, requested == historyKey, owner.isConnected else { return }
                reported = Reported(key: requested, history: value, recentOnly: recentOnly)
            }
        }
    }

    // MARK: Sample

    @ViewBuilder private func sampleSection(_ value: Decimal) -> some View {
        Text("Fictional sample · FY 2024 · USD per share").font(.subheadline.weight(.semibold))
        ratios(.init(price: value, earnings: sample.earnings, dividends: sample.dividends), year: "FY 2024", declared: true)
        Group {
            SectionHeader(title: "Calculation inputs")
            quoteLine
            line("Diluted EPS", money(sample.earnings, currency: "USD"))
            line("Dividends declared per share", money(sample.dividends, currency: "USD"))
            SectionHeader(title: "Quarterly declarations")
            ForEach(sample.periods.indices, id: \.self) { index in
                line(sample.periods[index], money(sample.payments[index], currency: "USD"))
            }
        }
        if let history = sample.history {
            SectionHeader(title: "Declared per share by fiscal year")
            Text("Fictional amounts and sample filings. No real company figures.").font(.footnote).foregroundStyle(Palette.muted)
            historyBody(history)
        }
        Button("Try a different price") {
            currency = "USD"
            price = inputText(value)
            earnings = inputText(sample.earnings)
            dividends = inputText(sample.dividends)
            scenario = true
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    // MARK: Live

    @ViewBuilder private var liveSection: some View {
        if quote != nil { quoteLine }
        let earnings = history?.supplementalMetrics?.first { $0.id == .dilutedEPS }
        let dividends = history?.supplementalMetrics?.first { $0.id == .dividendPerShare }
        let annual = DividendDeclarationHistory(dividends: dividends, earnings: earnings)
        if owner.isConnected {
            Picker("History range", selection: $depth) {
                ForEach(FinancialHistoryDepth.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityHint("Recent reads up to five fiscal years; long term up to ten")
        }
        if owner.isConnected, current == nil {
            ProgressView(depth == .extended ? "Reading long-term filed figures" : "Checking reported figures")
        } else if earnings?.annual.isEmpty != false && dividends?.annual.isEmpty != false {
            Text(owner.isConnected && history == nil
                 ? "Reported figures couldn’t be read. You can open the filings or enter your own figures below."
                 : "Annual per-share figures are unavailable. You can open the filings or enter your own figures below.")
                .font(.subheadline).foregroundStyle(Palette.muted)
        } else {
            latestYear(earnings: earnings, dividends: dividends, annual: annual)
        }
        if current?.recentOnly == true {
            Text("Long-term history isn’t available from this desk yet. Showing recent filings.")
                .font(.footnote).foregroundStyle(Palette.caution)
        }
        if current != nil, let dividends, !dividends.annual.isEmpty || !dividends.quarterly.isEmpty {
            SectionHeader(title: "Declared per share by fiscal year")
            if let annual { historyBody(annual) }
            else { Text("No annual declared amount was reported in this range.").font(.subheadline).foregroundStyle(Palette.muted) }
            if !dividends.quarterly.isEmpty { quarterly(dividends) }
        } else if current != nil, dividends == nil, earnings != nil {
            Text("No dividends declared per share were reported in Company Facts. That isn’t the same as no dividend; open the filings to check.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }
        if let index = company.edgarURL {
            Link("Open issuer filings", destination: index)
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.focus)
        }
        Button("Calculate with my inputs") {
            if let quote, let value = quote.price?.value {
                currency = quote.currency
                price = inputText(value)
            }
            scenario = true
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    /// The newest annual EPS and declared amount, with ratios only when everything lines up.
    @ViewBuilder private func latestYear(earnings: OwnerFinancialHistory.Metric?, dividends: OwnerFinancialHistory.Metric?,
                                         annual: DividendDeclarationHistory?) -> some View {
        if let earnings, let point = earnings.annual.first { reportedFigure(point, metric: earnings) }
        if let dividends, let point = dividends.annual.first { reportedFigure(point, metric: dividends) }
        if let quote, let value = quote.price?.value,
           ["0000320193", "0001045810"].contains(company.cik),
           let earnings, earnings.unit == "\(quote.currency)/shares", let year = earnings.annual.first {
            // A declared amount counts only from the same period and filing as the EPS.
            let declared = annual?.years.first {
                $0.declared.periodStart == year.periodStart && $0.declared.periodEnd == year.periodEnd
                    && $0.earnings?.filing.accession == year.accession
            }?.declared.amount
            ratios(.init(price: value, earnings: year.decimal, dividends: declared),
                   year: "year ended \(ResearchDate.display(year.periodEnd))", declared: true)
            Text("Uses the share basis of the latest annual filing. A stock split after that filing would change these ratios.")
                .font(.caption).foregroundStyle(Palette.muted)
        } else if quote == nil {
            Text("Price ratios require a connected quote and compatible figures for the same traded share.")
                .font(.footnote).foregroundStyle(Palette.muted)
        } else {
            Text("A current yield can’t be verified for this share: the quoted share and the filed per-share basis aren’t confirmed to match.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }
    }

    // MARK: History

    @ViewBuilder private func historyBody(_ history: DividendDeclarationHistory) -> some View {
        let unit = unitText(history.unit)
        VStack(alignment: .leading, spacing: 6) {
            if let span = history.span {
                Text("\(fiscalYear(span.oldest.periodEnd)) to \(fiscalYear(span.newest.periodEnd)), as restated in one \(span.newest.filing.form)")
                    .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text(spanText(span)).font(.subheadline).monospacedDigit()
            }
            if !history.singleFiling {
                Text("Older years come from earlier filings, which may use a different share basis (for example before a stock split). Those years are listed as filed, without a growth figure.")
                    .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(history.rows) { row in
                Hairline()
                switch row {
                case .year(let year): yearRow(year, unit: unit)
                case .gap(_, let older, let missing):
                    Text(missing == 1
                         ? "1 fiscal year after \(fiscalYear(older)) has no declared amount in Company Facts. Not reported or not tagged; not a zero."
                         : "\(missing) fiscal years after \(fiscalYear(older)) have no declared amount in Company Facts. Not reported or not tagged; not zeros.")
                        .font(.footnote).foregroundStyle(Palette.caution).padding(.vertical, 8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        Text("Dividends declared per share, as filed in each annual report (\(history.accountingBasis)). These are not amounts paid, ex-dividend or payment dates, a market yield, or split-adjusted figures.")
            .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        let groups = history.filings
        if groups.count > 1 || groups.first?.filing.url != nil {
            SectionHeader(title: "Filings in this history")
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(group.filing.form) · filed \(dateText(group.filing.filedAt))").font(.subheadline.weight(.semibold))
                    Text("Supplies \(group.periodEnds.map(fiscalYear).joined(separator: ", "))")
                        .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    receiptLink(group.filing)
                }
            }
        }
    }

    private func yearRow(_ year: DividendDeclarationHistory.Year, unit: String) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                receiptLine("Period", "\(dateText(year.declared.periodStart)) to \(dateText(year.declared.periodEnd))")
                receiptLine("As filed", "\(year.declared.asFiled) \(unit)")
                receiptLine("Filing", "\(year.declared.filing.form) · filed \(dateText(year.declared.filing.filedAt))")
                receiptLine("Accession", year.declared.filing.accession)
                if let eps = year.earnings {
                    receiptLine("Diluted EPS, same filing", "\(eps.asFiled) \(unit)")
                }
                receiptLink(year.declared.filing)
            }
            .padding(.top, 4)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                LabeledContent {
                    Text(amountText(year.declared.amount, unit: unit)).fontWeight(.semibold).monospacedDigit()
                } label: { Text(fiscalYear(year.declared.periodEnd)) }
                .font(.subheadline)
                Text(changeText(year.change) + " · " + payoutText(year.payout))
                    .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.vertical, 6)
        .tint(Palette.ink)
    }

    @ViewBuilder private func quarterly(_ metric: OwnerFinancialHistory.Metric) -> some View {
        let unit = unitText(metric.unit ?? "")
        SectionHeader(title: "Quarterly declarations")
        Text("Quarters filed in 10-Q reports. Fourth quarters are usually reported only within the annual total.")
            .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        ForEach(DividendDeclarationHistory.quarters(metric.quarterly.compactMap(DividendDeclarationHistory.Entry.init))) { quarter in
            VStack(alignment: .leading, spacing: 3) {
                line("Quarter ended \(dateText(quarter.declared.periodEnd))", amountText(quarter.declared.amount, unit: unit))
                Text(changeText(quarter.change, quarterly: true)).font(.caption).foregroundStyle(Palette.muted)
                receiptLink(quarter.declared.filing)
            }
        }
    }

    @ViewBuilder private func receiptLink(_ filing: DividendDeclarationHistory.Filing) -> some View {
        if let text = filing.url, let url = URL(string: text) {
            CompactSECFilingLink(title: "Original SEC filing · \(filing.form)", url: url)
        } else if filing.url == nil {
            Text("Fictional sample filing").font(.caption).foregroundStyle(Palette.muted)
        }
    }

    private func receiptLine(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(Palette.muted)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.caption).monospacedDigit()
    }

    private func spanText(_ span: DividendDeclarationHistory.Span) -> String {
        let total = "\(signed(span.total)) total"
        guard let perYear = span.perYear else { return total }
        return "\(total) · \(signed(Decimal(perYear))) a year, compounded"
    }

    private func changeText(_ change: DividendDeclarationHistory.Change, quarterly: Bool = false) -> String {
        let prior = quarterly ? "year-earlier quarter" : "prior year"
        switch change {
        case .percent(let value, _): return "\(signed(value)) vs \(prior), same filing"
        case .differentFiling: return "Not compared: \(prior) is from a different filing"
        case .noBaseline: return "Not compared: \(prior) was zero"
        case .noPrior: return quarterly ? "No year-earlier quarter in this range" : "No prior year in this range"
        }
    }

    private func payoutText(_ payout: DividendDeclarationHistory.Payout) -> String {
        switch payout {
        case .ratio(let value): return "\(percent(value)) of diluted EPS"
        case .earningsNotPositive: return "Diluted EPS not positive"
        case .unmatched: return "No same-filing EPS"
        }
    }

    private func signed(_ value: Decimal) -> String {
        let text = (value / 100).formatted(.percent.precision(.fractionLength(1)).locale(locale))
        return value > 0 ? "+\(text)" : text
    }

    private func fiscalYear(_ periodEnd: String) -> String { "FY ended \(dateText(periodEnd))" }

    private func dateText(_ value: String) -> String { ResearchDate.display(value) }

    private func unitText(_ unit: String) -> String { unit.replacingOccurrences(of: "/shares", with: " per share") }

    private func amountText(_ amount: Decimal, unit: String) -> String {
        "\(amount.formatted(.number.grouping(.never).precision(.fractionLength(2...6)).locale(locale))) \(unit)"
    }

    private func reportedFigure(_ point: OwnerFinancialHistory.Point, metric: OwnerFinancialHistory.Metric,
                                showTitle: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let periodEnd = ResearchDate.display(point.periodEnd)
            let amount = point.decimal.map(inputText) ?? point.value
            let unit = metric.unit?.replacingOccurrences(of: "/shares", with: " per share") ?? ""
            if showTitle {
                line(metric.label, "\(amount) \(unit)")
                Text("Fiscal year ended \(periodEnd)").font(.footnote).foregroundStyle(Palette.muted)
            } else {
                line(periodEnd, "\(amount) \(unit)")
            }
            if let original = URL(string: point.filingUrl) {
                CompactSECFilingLink(title: "Original SEC filing · \(point.form)", url: original)
            }
        }
    }

    @ViewBuilder private var quoteLine: some View {
        if let quote, let value = quote.price?.value, let date = quote.asOf {
            line(isSample ? "Sample price" : "Last trade", money(value, currency: quote.currency))
            Text("\(MarketFormat.instant(date, range: .day)) · \(quote.feed ?? "")")
                .font(.caption).foregroundStyle(Palette.muted)
        }
    }

    // MARK: What if

    private var scenarioSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Use the same 12-month period and currency per traded share for earnings and dividends.")
                .font(.footnote).foregroundStyle(Palette.muted)
            Picker("Currency per share", selection: Binding(get: { currency }, set: { selected in
                if selected != currency { price = ""; earnings = ""; dividends = ""; currency = selected }
            })) {
                ForEach(Array(Set(["USD", "TWD", "EUR", "GBP", currency])).sorted(), id: \.self) {
                    Text($0).tag($0)
                }
            }
            field("Share price", value: $price, signed: false)
            field("Diluted earnings per share", value: $earnings, signed: true)
            field("Dividends per share", value: $dividends, signed: false)
            if let p = decimal(price), p > 0 {
                ratios(.init(price: p, earnings: decimal(earnings), dividends: decimal(dividends)), year: "input period")
            } else {
                Text("Enter a positive share price to calculate the ratios.").font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    private func field(_ title: String, value: Binding<String>, signed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline)
            TextField(title, text: value)
                .keyboardType(signed ? .numbersAndPunctuation : .decimalPad)
                .textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }

    private func ratios(_ numbers: PerShareValuation, year: String, declared: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            line("Price / earnings", numbers.priceEarnings.map { "\($0.formatted(.number.precision(.fractionLength(1))))×" }
                 ?? (numbers.earnings.map { $0 <= 0 } == true ? "Nonpositive EPS" : "—"))
            line(declared ? "Declared dividends / price · \(year)" : "Dividend yield · \(year)", percent(numbers.dividendYield))
            line(declared ? "Declared dividends / EPS" : "Dividend payout ratio", percent(numbers.payout))
        }
    }

    private func line(_ name: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).fontWeight(.semibold).monospacedDigit().multilineTextAlignment(.trailing)
        } label: { Text(name) }
        .font(.subheadline)
    }

    private func decimal(_ value: String) -> Decimal? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let canonical = text.replacingOccurrences(of: separator, with: ".")
        guard canonical.range(of: #"^-?[0-9]{1,12}(\.[0-9]{1,8})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: canonical, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func inputText(_ value: Decimal) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...8)).locale(locale))
    }

    private func percent(_ value: Decimal?) -> String {
        value?.formatted(.percent.precision(.fractionLength(2)).locale(locale)) ?? "—"
    }

    private func money(_ amount: Decimal, currency: String) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(2)).locale(locale))
    }
}
#endif
