//
//  CompanyValuationViews.swift
//  Kea
//
//  Valuation tools for a company: per-share ratios (`PerShareValuation`), a five-year discounted
//  cash flow model with saved cases (`DiscountedCashFlow`, `DCFScenario`, `DCFCaseComparison`),
//  declared dividend history and, on iOS, the valuation reader sheet with TSMC's dividend schedule
//  and the Treasury discount-rate reference (`owner/v1/treasury-reference`).
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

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

/// A five-year firm cash-flow model. Rates are fractions and financial inputs are in millions.
struct DiscountedCashFlow: Codable, Equatable {
    struct Year: Identifiable {
        let id: Int
        let cashFlow: Decimal
        let presentValue: Decimal
    }

    struct Result {
        let years: [Year]
        let terminalPresentValue: Decimal
        let enterpriseValue: Decimal
        let equityValue: Decimal?
        let valuePerShare: Decimal?
    }

    let startingCashFlow: Decimal
    let annualGrowth: Decimal
    var discountRate: Decimal
    var terminalGrowth: Decimal
    let netDebt: Decimal?
    let shares: Decimal?

    func calculate() -> Result? {
        guard startingCashFlow > 0, annualGrowth > -1, terminalGrowth > -1,
              discountRate > 0, terminalGrowth < discountRate,
              shares.map({ $0 > 0 }) ?? true else { return nil }

        var projected = startingCashFlow
        var discountFactor: Decimal = 1
        var years: [Year] = []
        for year in 1...5 {
            projected *= 1 + annualGrowth
            discountFactor *= 1 + discountRate
            years.append(Year(id: year, cashFlow: projected, presentValue: projected / discountFactor))
        }
        let terminal = projected * (1 + terminalGrowth) / (discountRate - terminalGrowth) / discountFactor
        let enterprise = years.reduce(terminal) { $0 + $1.presentValue }
        let equity = netDebt.map { enterprise - $0 }
        let perShare = equity.flatMap { equity in shares.map { equity / $0 } }
        guard !enterprise.isNaN, enterprise > 0, equity?.isNaN != true, perShare?.isNaN != true else { return nil }
        return Result(years: years, terminalPresentValue: terminal, enterpriseValue: enterprise,
                      equityValue: equity, valuePerShare: perShare)
    }
}

/// One saved DCF case (base, downside, upside) with its currency. `read(_:)` drops stored cases
/// whose currency isn't a 3-letter code or whose model no longer calculates.
struct DCFScenario: Codable, Equatable {
    enum Case: String, CaseIterable, Identifiable, Codable {
        case base = "Base", downside = "Downside", upside = "Upside"
        var id: Self { self }
    }

    let assumptions: DiscountedCashFlow
    let currency: String
    let cashProxyPeriod: String?
    var usesADS: Bool? = nil

    static func read(_ data: Data) -> [Case: Self] {
        guard let stored = try? JSONDecoder().decode([Case: Self].self, from: data) else { return [:] }
        return stored.filter { _, value in
            value.currency.count == 3 && value.currency.allSatisfy { $0.isASCII && $0.isUppercase } &&
                value.assumptions.calculate() != nil
        }
    }
}

/// Two or more saved cases for one stock, side by side. Uses only the saved values and the same `calculate()`
/// engine; nothing is seeded, defaulted, priced or saved here. Values are compared only on a shared basis.
struct DCFCaseComparison {
    struct Column: Identifiable {
        let slot: DCFScenario.Case
        let scenario: DCFScenario
        let result: DiscountedCashFlow.Result
        /// Per ADS only for TSM's saved ADS cases, matching how the editor restores them.
        let perADS: Bool
        var id: DCFScenario.Case { slot }
        var unit: String { perADS ? "ADS" : "share" }
    }

    /// What changed in one case against the reference case, in reading order.
    enum Difference: Equatable {
        /// Percentage points, case minus reference.
        case growth(Decimal), discount(Decimal), terminal(Decimal)
        case startingCash, netDebt, shares
        /// Same currency only.
        case enterprise(Decimal)
        /// Same currency and the same share or ADS basis only.
        case perUnit(Decimal)
        case currency(String, reference: String)
        case basis(String, reference: String)
    }

    struct Change: Identifiable {
        let slot: DCFScenario.Case
        let reference: DCFScenario.Case
        let differences: [Difference]
        var id: DCFScenario.Case { slot }
    }

    let columns: [Column]

    /// Valid saved cases in Base, Downside, Upside order; nil with fewer than two.
    static func make(_ saved: [DCFScenario.Case: DCFScenario], symbol: String) -> Self? {
        let columns = DCFScenario.Case.allCases.compactMap { slot -> Column? in
            guard let scenario = saved[slot], let result = scenario.assumptions.calculate() else { return nil }
            return Column(slot: slot, scenario: scenario, result: result, perADS: symbol == "TSM" && scenario.usesADS == true)
        }
        return columns.count >= 2 ? Self(columns: columns) : nil
    }

    /// Each case against Base when it's saved, otherwise against the first saved case.
    var changes: [Change] {
        guard let reference = columns.first(where: { $0.slot == .base }) ?? columns.first else { return [] }
        return columns.filter { $0.slot != reference.slot }.map { column in
            let a = column.scenario.assumptions, b = reference.scenario.assumptions
            var differences: [Difference] = []
            if a.annualGrowth != b.annualGrowth { differences.append(.growth((a.annualGrowth - b.annualGrowth) * 100)) }
            if a.discountRate != b.discountRate { differences.append(.discount((a.discountRate - b.discountRate) * 100)) }
            if a.terminalGrowth != b.terminalGrowth { differences.append(.terminal((a.terminalGrowth - b.terminalGrowth) * 100)) }
            if a.startingCashFlow != b.startingCashFlow { differences.append(.startingCash) }
            if a.netDebt != b.netDebt { differences.append(.netDebt) }
            if a.shares != b.shares { differences.append(.shares) }
            if column.scenario.currency != reference.scenario.currency {
                differences.append(.currency(column.scenario.currency, reference: reference.scenario.currency))
            } else {
                differences.append(.enterprise(column.result.enterpriseValue - reference.result.enterpriseValue))
                if column.perADS != reference.perADS {
                    differences.append(.basis(column.unit, reference: reference.unit))
                } else if let mine = column.result.valuePerShare, let theirs = reference.result.valuePerShare {
                    differences.append(.perUnit(mine - theirs))
                }
            }
            return Change(slot: column.slot, reference: reference.slot, differences: differences)
        }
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

/// Fictional per-share earnings and dividends for sample mode, seeded from the ticker.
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
import Charts
import SwiftUI

/// The "Valuation" button that opens the valuation reader sheet.
struct CompanyValuationEntry: View {
    let company: ResearchCompany
    let isSample: Bool
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            Text("Valuation").font(.kea(.footnote, weight: .semibold))
        }
        .buttonStyle(SecondaryButtonStyle())
        .accessibilityLabel("Valuation and dividends")
        .accessibilityIdentifier("financials.valuation")
        .sheet(isPresented: $isOpen) {
            CompanyValuationReader(company: company, isSample: isSample)
                .id("\(company.symbol)-\(isSample)")
        }
        .onChange(of: company.symbol) { _, _ in isOpen = false }
        .onChange(of: isSample) { _, _ in isOpen = false }
    }
}

/// The valuation sheet: price ratios, dividends, DCF cases and reference rates for one company.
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
                    NavigationLink {
                        CompanyDiscountedCashFlowView(company: company, isSample: isSample, referenceSession: owner.sessionID,
                            reference: history?.cashFlows(for: .annual, depth: depth).first { $0.freeCashFlow != nil })
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Discounted cash flow").font(.kea(.headline))
                                Text("Estimate value and test your assumptions")
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("company.valuation.dcf")
                    Hairline()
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
        Text("Fictional sample · FY 2024 · USD per share").font(.kea(.subheadline, weight: .semibold))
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
            Text("Fictional amounts and sample filings. No real company figures.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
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
        if company.symbol == "TSM" && company.cik == "0001046179" {
            TSMDividendScheduleSection(company: company)
            Hairline()
        }
        if company.symbol == "NVDA", history?.cik == company.cik,
           let dividend = history?.earningsReleases?.lazy.compactMap({ $0.verifiedCashDistribution(now: .now) }).first {
            SectionHeader(title: "Latest verified dividend", detail: "Declared \(ResearchDate.display(dividend.publishedAt))")
            line("Cash per share", "\(dividend.currency) " + dividend.amountPerShare.formatted(.number.precision(.fractionLength(2...6)).locale(locale)))
            line("Record date", ResearchDate.display(dividend.recordDay))
            line("Scheduled payment", ResearchDate.display(dividend.paymentDay))
            SafariLinkButton(title: "Original NVIDIA announcement", url: dividend.exhibit, prominent: false)
            Hairline()
        }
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
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
        } else {
            latestYear(earnings: earnings, dividends: dividends, annual: annual)
        }
        if current?.recentOnly == true {
            Text("Long-term history isn’t available from this desk yet. Showing recent filings.")
                .font(.kea(.footnote)).foregroundStyle(Palette.caution)
        }
        if current != nil, let dividends, !dividends.annual.isEmpty || !dividends.quarterly.isEmpty {
            SectionHeader(title: "Declared per share by fiscal year")
            if let annual { historyBody(annual) }
            else { Text("No annual declared amount was reported in this range.").font(.kea(.subheadline)).foregroundStyle(Palette.muted) }
            if !dividends.quarterly.isEmpty { quarterly(dividends) }
        } else if current != nil, dividends == nil, earnings != nil {
            Text("No dividends declared per share were reported in Company Facts. That isn’t the same as no dividend; open the filings to check.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        if let index = company.edgarURL {
            Link("Open issuer filings", destination: index)
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.focus)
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
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        } else if quote == nil {
            Text("Price ratios require a connected quote and compatible figures for the same traded share.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        } else {
            Text("A current yield can’t be verified for this share: the quoted share and the filed per-share basis aren’t confirmed to match.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }

    // MARK: History

    @ViewBuilder private func historyBody(_ history: DividendDeclarationHistory) -> some View {
        let unit = unitText(history.unit)
        VStack(alignment: .leading, spacing: 6) {
            if let span = history.span {
                Text("\(fiscalYear(span.oldest.periodEnd)) to \(fiscalYear(span.newest.periodEnd)), as restated in one \(span.newest.filing.form)")
                    .font(.kea(.subheadline, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                spanText(span).font(.kea(.subheadline)).monospacedDigit()
            }
            if !history.singleFiling {
                Text("Older years come from earlier filings, which may use a different share basis (for example before a stock split). Those years are listed as filed, without a growth figure.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
                        .font(.kea(.footnote)).foregroundStyle(Palette.caution).padding(.vertical, 8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        Text("Dividends declared per share, as filed in each annual report (\(history.accountingBasis)). These are not amounts paid, ex-dividend or payment dates, a market yield, or split-adjusted figures.")
            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        let groups = history.filings
        if groups.count > 1 || groups.first?.filing.url != nil {
            SectionHeader(title: "Filings in this history")
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(group.filing.form) · filed \(dateText(group.filing.filedAt))").font(.kea(.subheadline, weight: .semibold))
                    Text("Supplies \(group.periodEnds.map(fiscalYear).joined(separator: ", "))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
                .font(.kea(.subheadline))
                (changeText(year.change) + Text(" · " + payoutText(year.payout)).foregroundStyle(Palette.muted))
                    .font(.kea(.caption)).monospacedDigit()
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
            .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        ForEach(DividendDeclarationHistory.quarters(metric.quarterly.compactMap(DividendDeclarationHistory.Entry.init))) { quarter in
            VStack(alignment: .leading, spacing: 3) {
                line("Quarter ended \(dateText(quarter.declared.periodEnd))", amountText(quarter.declared.amount, unit: unit))
                changeText(quarter.change, quarterly: true).font(.kea(.caption)).monospacedDigit()
                receiptLink(quarter.declared.filing)
            }
        }
    }

    @ViewBuilder private func receiptLink(_ filing: DividendDeclarationHistory.Filing) -> some View {
        if let text = filing.url, let url = URL(string: text) {
            CompactSECFilingLink(title: "Original SEC filing · \(filing.form)", url: url)
        } else if filing.url == nil {
            Text("Fictional sample filing").font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    private func receiptLine(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(Palette.muted)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.kea(.caption)).monospacedDigit()
    }

    private func spanText(_ span: DividendDeclarationHistory.Span) -> Text {
        let total = Text(signed(span.total)).foregroundStyle(ChangeTint.forPercent(span.total)) + Text(" total")
        guard let perYear = span.perYear else { return total }
        let annual = Decimal(perYear)
        return total + Text(" · ") + Text(signed(annual)).foregroundStyle(ChangeTint.forPercent(annual))
            + Text(" a year, compounded")
    }

    private func changeText(_ change: DividendDeclarationHistory.Change, quarterly: Bool = false) -> Text {
        let prior = quarterly ? "year-earlier quarter" : "prior year"
        let detail: String
        switch change {
        case .percent(let value, _):
            return Text(signed(value)).foregroundStyle(ChangeTint.forPercent(value))
                + Text(" vs \(prior), same filing").foregroundStyle(Palette.muted)
        case .differentFiling: detail = "Not compared: \(prior) is from a different filing"
        case .noBaseline: detail = "Not compared: \(prior) was zero"
        case .noPrior: detail = quarterly ? "No year-earlier quarter in this range" : "No prior year in this range"
        }
        return Text(detail).foregroundStyle(Palette.muted)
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
                Text("Fiscal year ended \(periodEnd)").font(.kea(.footnote)).foregroundStyle(Palette.muted)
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
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    // MARK: What if

    private var scenarioSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Use the same 12-month period and currency per traded share for earnings and dividends.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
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
                Text("Enter a positive share price to calculate the ratios.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
    }

    private func field(_ title: String, value: Binding<String>, signed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.kea(.subheadline))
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
        .font(.kea(.subheadline))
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

/// TSMC's declared dividend schedule, read from `owner/v1/dividend-schedule`.
private struct TSMDividendScheduleSection: View {
    let company: ResearchCompany
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @State private var received: (session: UUID, schedule: IssuerDividendSchedule?)?
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Declared dividends", detail: "TSMC’s NYSE-listed ADSs")
            if owner.isConnected {
                if let received, received.session == owner.sessionID {
                    if let schedule = received.schedule, schedule.status != .unavailable {
                        if let checked = schedule.checkedAt {
                            Text("\(schedule.status == .stale ? "Last confirmed" : "Checked") \(ResearchDate.display(checked))")
                                .font(.kea(.caption)).foregroundStyle(schedule.status == .stale ? Palette.caution : Palette.muted)
                        }
                        ForEach(schedule.payments.sorted { $0.ads.paymentDate < $1.ads.paymentDate }) { payment in
                            distribution(payment)
                        }
                    } else {
                        Text("Current dividend dates couldn’t be read. The issuer keeps the original schedule below.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        Button("Check again") { retry += 1 }
                    }
                } else {
                    ProgressView("Checking TSMC’s dividend schedule")
                }
            }
            SafariLinkButton(title: "TSMC’s original dividend schedule", url: IssuerDividendSchedule.source, prominent: false)
        }
        .task(id: "\(owner.sessionID)|\(owner.isConnected)|\(retry)") {
            guard owner.isConnected else { received = nil; return }
            let session = owner.sessionID
            let schedule = try? await owner.readIssuerDividends(for: company)
            guard !Task.isCancelled, owner.isConnected, session == owner.sessionID else { return }
            received = (session, schedule)
        }
    }

    private func distribution(_ payment: IssuerDividendSchedule.Payment) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(payment.id.label).font(.kea(.subheadline, weight: .semibold))
            LabeledContent(payment.ads.estimated ? "Estimated cash per ADS" : "Cash per ADS", value: display(payment.ads))
            LabeledContent("Ex-dividend", value: ResearchDate.display(payment.exDividendDate))
            LabeledContent("ADS record date", value: ResearchDate.display(payment.ads.recordDate))
            LabeledContent("Scheduled payment", value: ResearchDate.display(payment.ads.paymentDate))
            DisclosureGroup("Taiwan common shares") {
                LabeledContent("Cash per common share", value: display(payment.common))
                LabeledContent("Common-share record date", value: ResearchDate.display(payment.common.recordDate))
                LabeledContent("Scheduled payment", value: ResearchDate.display(payment.common.paymentDate))
            }
            if let original = payment.original {
                SafariLinkButton(title: "\(payment.id.label) issuer announcement", url: original, prominent: false)
            }
        }
        .font(.kea(.subheadline))
        .accessibilityIdentifier("company.tsm.dividend.\(payment.id.label)")
    }

    private func display(_ security: IssuerDividendSchedule.Payment.Security) -> String {
        guard let cash = security.cash else { return "Unavailable" }
        return "\(security.currency) " + cash.formatted(.number.precision(.fractionLength(2...8)).locale(locale))
    }
}

/// Shared with the SEC listing page, which seeds it only from a validated annual cash-flow report.
struct CompanyDiscountedCashFlowView: View {
    let company: ResearchCompany
    let isSample: Bool
    let referenceSession: UUID
    let reference: OwnerFinancialHistory.CashFlowStatements.Report?
    let includedReference: OwnerFinancialHistory.CashFlowStatements.Report?
    @Environment(\.locale) private var locale
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var cashFlow: String
    @State private var growth = "5"
    @State private var discount = "10"
    @State private var terminal = "2"
    @State private var netDebt: String
    @State private var shares: String
    @State private var currency: String
    @State private var proxyPeriod: String?
    @State private var loadedReference: (session: UUID, report: OwnerFinancialHistory.CashFlowStatements.Report)?
    @State private var filedInputs: (session: UUID, report: SECValuationReference.Report)?
    @State private var usesADS = false
    @State private var selectedYear: Int?
    @State private var scenarioChange: (slot: DCFScenario.Case, remove: Bool)?
    @ScaledMetric(relativeTo: .largeTitle) private var estimateSize: CGFloat = 42
    @FocusState private var focusedInput: String?
    @AppStorage private var savedScenariosData: Data

    init(company: ResearchCompany, isSample: Bool, referenceSession: UUID,
         reference: OwnerFinancialHistory.CashFlowStatements.Report?,
         includedReference: OwnerFinancialHistory.CashFlowStatements.Report? = nil) {
        self.company = company
        self.isSample = isSample
        self.referenceSession = referenceSession
        self.reference = reference
        self.includedReference = includedReference
        _cashFlow = State(initialValue: isSample ? "1000" : "")
        _netDebt = State(initialValue: isSample ? "1500" : "")
        _shares = State(initialValue: isSample ? "250" : "")
        _currency = State(initialValue: reference?.unit ?? includedReference?.unit ?? "USD")
        _savedScenariosData = AppStorage(wrappedValue: Data(), "kea.dcf.v1.\(company.symbol).\(company.cik)")
    }

    private var assumptions: DiscountedCashFlow? {
        guard let initial = decimal(cashFlow), let growth = decimal(growth),
              let discount = decimal(discount), let terminal = decimal(terminal) else { return nil }
        let debt = decimal(netDebt), outstanding = decimal(shares)
        guard (netDebt.isEmpty || debt != nil), (shares.isEmpty || outstanding != nil) else { return nil }
        return .init(startingCashFlow: initial, annualGrowth: growth / 100, discountRate: discount / 100,
                     terminalGrowth: terminal / 100, netDebt: debt, shares: outstanding)
    }

    private var connectedReference: OwnerFinancialHistory.CashFlowStatements.Report? {
        guard owner.isConnected else { return nil }
        let initial = referenceSession == owner.sessionID ? reference : nil
        return initial ?? loadedReference.flatMap { $0.session == owner.sessionID ? $0.report : nil }
    }

    private var displayedReference: OwnerFinancialHistory.CashFlowStatements.Report? {
        guard !isSample else { return nil }
        return connectedReference ?? includedReference ?? IncludedFinancialHistory.recent(for: company)?
            .cashFlows(for: .annual, depth: .recent).first { $0.freeCashFlow != nil }
    }

    private var annualInputs: (report: SECValuationReference.Report, included: Bool)? {
        guard !isSample else { return nil }
        let bundled = IncludedFinancialHistory.valuationReference(for: company)
        if owner.isConnected, let filedInputs, filedInputs.session == owner.sessionID,
           filedInputs.report.periodEnd >= (bundled?.periodEnd ?? "") {
            return (filedInputs.report, false)
        }
        return bundled.map { ($0, true) }
    }

    private var savedScenarios: [DCFScenario.Case: DCFScenario] {
        DCFScenario.read(savedScenariosData).filter { PortfolioPosition.currencies.contains($0.value.currency) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isSample { SampleBanner(text: "Fictional inputs. This example does not value \(company.symbol).") }
                Text("Estimate the value of a business from its future cash flow.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                if let inputs = annualInputs { reportedInputs(inputs.report, included: inputs.included) }
                if !isSample, ResearchCompanyValidator.validSymbol(company.symbol), !company.cik.isEmpty {
                    scenarios
                }
                inputSection
                if annualInputs == nil, let report = displayedReference, let cash = report.freeCashFlow { reportedCash(report, cash: cash) }
                if let assumptions, let result = assumptions.calculate() {
                    results(result)
                    forecast(result)
                    sensitivity(assumptions, hasShareValue: result.valuePerShare != nil)
                }
                DisclosureGroup("How this is calculated") {
                    Text("The model grows annual free cash flow to the firm for five years and discounts it at the weighted average cost of capital. The terminal value uses the sixth year’s cash flow divided by the discount rate less long-term growth. Subtract net debt from enterprise value to get equity value, then divide by shares outstanding.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).padding(.vertical, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .canvasBackground()
        .navigationTitle("\(company.symbol) DCF")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedInput = nil }
            }
        }
        .confirmationDialog("Edit saved scenario", isPresented: Binding(
            get: { scenarioChange != nil }, set: { if !$0 { scenarioChange = nil } }
        ), titleVisibility: .visible, presenting: scenarioChange) { change in
            if change.remove {
                Button("Remove \(change.slot.rawValue)", role: .destructive) { remove(change.slot) }
            } else {
                Button("Replace \(change.slot.rawValue)") { save(change.slot) }
            }
        }
        .task(id: owner.sessionID) {
            let session = owner.sessionID
            guard !isSample, owner.isConnected else { return }
            if let receipt = try? await owner.readValuationReference(for: company), let report = receipt.report,
               !Task.isCancelled, owner.isConnected, owner.sessionID == session {
                filedInputs = (session, report)
                return
            }
            guard !Task.isCancelled, owner.isConnected, owner.sessionID == session, connectedReference == nil,
                  let history = try? await owner.readFinancialHistory(for: company),
                  let report = history.cashFlows(for: .annual, depth: .recent).first(where: { $0.freeCashFlow != nil }),
                  !Task.isCancelled, owner.isConnected, owner.sessionID == session else { return }
            loadedReference = (session, report)
        }
    }

    private var scenarios: some View {
        let saved = savedScenarios
        let canSave = assumptions?.calculate() != nil
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Your scenarios")
            if saved.isEmpty {
                Text("Save assumptions for a base, downside or upside case.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            ForEach(DCFScenario.Case.allCases) { slot in
                if let scenario = saved[slot], let estimate = scenario.assumptions.calculate() {
                    Button { restore(scenario) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(slot.rawValue).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                Text(scenarioSummary(estimate, currency: scenario.currency, usesADS: scenario.usesADS == true))
                                    .font(.kea(.caption)).monospacedDigit().foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Text("Load").font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.focus)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("company.dcf.scenario.\(slot.rawValue.lowercased())")
                }
            }
            Menu {
                ForEach(DCFScenario.Case.allCases) { slot in
                    Button("Save as \(slot.rawValue)") {
                        if saved[slot] == nil { save(slot) } else { scenarioChange = (slot, false) }
                    }.disabled(!canSave)
                }
                if !saved.isEmpty {
                    Section {
                        ForEach(DCFScenario.Case.allCases.filter { saved[$0] != nil }) { slot in
                            Button("Remove \(slot.rawValue)", role: .destructive) { scenarioChange = (slot, true) }
                        }
                    }
                }
            } label: {
                Label(saved.isEmpty ? "Save current assumptions" : "Manage scenarios", systemImage: "bookmark")
                    .font(.kea(.footnote, weight: .semibold))
                    .frame(minHeight: 44)
            }
            .foregroundStyle(Palette.focus)
            .disabled(!canSave && saved.isEmpty)
            .accessibilityIdentifier("company.dcf.scenarios.save")
            if let comparison = DCFCaseComparison.make(saved, symbol: company.symbol) {
                NavigationLink {
                    DCFCaseComparisonView(symbol: company.symbol, comparison: comparison)
                } label: {
                    Label("Compare cases", systemImage: "rectangle.split.3x1")
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                }
                .foregroundStyle(Palette.focus)
                .accessibilityIdentifier("company.dcf.scenarios.compare")
            }
        }
    }

    private func scenarioSummary(_ value: DiscountedCashFlow.Result, currency: String, usesADS: Bool) -> String {
        if let price = value.valuePerShare {
            return "\(shareValue(price, currencyCode: currency)) per \(usesADS ? "ADS" : "share") · \(currency)"
        }
        return "\(amount(value.enterpriseValue, currencyCode: currency)) enterprise value · \(currency)"
    }

    private func save(_ slot: DCFScenario.Case) {
        guard !isSample, let assumptions, assumptions.calculate() != nil else { return }
        var saved = savedScenarios
        saved[slot] = .init(assumptions: assumptions, currency: currency, cashProxyPeriod: proxyPeriod,
                            usesADS: usesADS ? true : nil)
        store(scenarios: saved)
    }

    private func remove(_ slot: DCFScenario.Case) {
        guard !isSample else { return }
        var saved = savedScenarios
        saved.removeValue(forKey: slot)
        store(scenarios: saved)
    }

    private func store(scenarios saved: [DCFScenario.Case: DCFScenario]) {
        if let encoded = try? JSONEncoder().encode(saved) { savedScenariosData = encoded }
        scenarioChange = nil
    }

    private func restore(_ scenario: DCFScenario) {
        let inputs = scenario.assumptions
        cashFlow = inputText(inputs.startingCashFlow)
        netDebt = inputs.netDebt.map(inputText) ?? ""
        shares = inputs.shares.map(inputText) ?? ""
        growth = inputText(inputs.annualGrowth * 100)
        discount = inputText(inputs.discountRate * 100)
        terminal = inputText(inputs.terminalGrowth * 100)
        currency = scenario.currency
        proxyPeriod = scenario.cashProxyPeriod
        usesADS = company.symbol == "TSM" && scenario.usesADS == true
        selectedYear = nil
    }

    private func reportedInputs(_ report: SECValuationReference.Report, included: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Reported DCF inputs", detail: "Fiscal year ended \(ResearchDate.display(report.periodEnd)) · \(report.unit)")
            if included {
                Text("Included SEC figures").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            }
            if let cash = report.startingCash, let debt = report.netDebt, let shares = report.valuationShares {
                LabeledContent("Annual cash-flow proxy", value: amount(cash / 1_000_000, currencyCode: report.unit))
                LabeledContent("Net debt proxy", value: amount(debt / 1_000_000, currencyCode: report.unit))
                LabeledContent(report.ordinarySharesPerAds != nil ? "ADS-equivalent share count" :
                                company.cik == "0001652044" ? "Shares across Classes A, B and C" : "Common shares outstanding",
                               value: "\(inputMillions(shares))M")
                if cash > 0 {
                    Button("Use these reported inputs") {
                        currency = report.unit
                        cashFlow = inputMillions(cash)
                        netDebt = inputMillions(debt)
                        self.shares = inputMillions(shares)
                        usesADS = report.ordinarySharesPerAds != nil
                        proxyPeriod = report.periodEnd
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("company.dcf.useAllReported")
                }
            }
            DisclosureGroup("Reported figures and source") {
                VStack(alignment: .leading, spacing: 8) {
                    filedFigure("Operating cash flow", report.operatingCashFlow, code: report.unit)
                    filedFigure(report.outlayBasis.title, report.capitalExpenditure, code: report.unit)
                    if let borrowings = report.borrowings, let ordinary = report.shares, let ratio = report.ordinarySharesPerAds {
                        filedFigure("Current bonds", borrowings.currentBonds, code: report.unit)
                        filedFigure("Noncurrent bonds", borrowings.noncurrentBonds, code: report.unit)
                        filedFigure("Current bank loans", borrowings.currentBankLoans, code: report.unit)
                        filedFigure("Noncurrent bank loans", borrowings.noncurrentBankLoans, code: report.unit)
                        Text("\(ordinary.formatted(.number.precision(.fractionLength(0)).locale(locale))) common shares · \(ratio) common shares per ADS. The reference uses TWD.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    } else {
                        filedFigure("Current term debt", report.termDebtCurrent, code: report.unit)
                        filedFigure("Noncurrent term debt", report.termDebtNoncurrent, code: report.unit)
                    }
                    if let adjustment = report.termDebtAdjustment {
                        filedFigure("Face value of term debt", report.termDebt, code: report.unit)
                        filedFigure("Unamortized discount and issuance costs", adjustment, code: report.unit)
                    }
                    if let paper = report.commercialPaper { filedFigure("Commercial paper", paper, code: report.unit) }
                    filedFigure("Cash and equivalents", report.cashEquivalents, code: report.unit)
                    Text("The cash-flow proxy deducts the reported purchases above. The debt proxy uses the debt lines above less cash and equivalents. Adjust both for the valuation assumptions you use.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    if let source = report.original { CompactSECFilingLink(title: "Original Form \(report.form)", url: source) }
                }.padding(.vertical, 8)
            }
        }.font(.kea(.subheadline))
    }

    @ViewBuilder private func filedFigure(_ title: String, _ text: String, code: String) -> some View {
        if let value = SECValuationReference.Report.amount(text) {
            LabeledContent(title, value: amount(value / 1_000_000, currencyCode: code))
        }
    }

    private func inputMillions(_ value: Decimal) -> String {
        inputText(value / 1_000_000)
    }

    private func inputText(_ value: Decimal) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...8)).locale(locale))
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Assumptions")
            Text("The starting rates are editable examples. Use one currency for cash flow and net debt.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            Picker("Currency", selection: Binding(get: { currency }, set: { choice in
                guard currency != choice else { return }
                currency = choice
                cashFlow = ""
                netDebt = ""
                proxyPeriod = nil
            })) {
                ForEach(PortfolioPosition.currencies, id: \.self) { Text($0).tag($0) }
            }
            input("Starting annual firm cash flow (millions)", text: Binding(get: { cashFlow }, set: {
                cashFlow = $0
                proxyPeriod = nil
            }))
            if let proxyPeriod {
                Text("Using the filed cash-flow proxy for the year ended \(ResearchDate.display(proxyPeriod)).")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            input("Annual cash flow growth (%)", text: $growth)
            input("Discount rate / WACC (%)", text: $discount)
            if !isSample && currency == "USD" && owner.isConnected { TreasuryDiscountReference() }
            input("Long-term growth (%)", text: $terminal)
            input("Net debt (millions)", text: $netDebt)
            Text("Enter a negative amount for net cash. Leave blank to show enterprise value only.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            if company.symbol == "TSM" {
                Picker("Share basis", selection: Binding(get: { usesADS }, set: { next in
                    guard usesADS != next else { return }
                    usesADS = next
                    shares = ""
                })) {
                    Text("Common shares").tag(false)
                    Text("NYSE ADSs").tag(true)
                }
                .pickerStyle(.segmented)
                Text("One TSMC ADS represents five Taiwan-listed shares.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            input(usesADS ? "ADS-equivalent share count (millions)" : "Shares outstanding (millions)", text: $shares)
            if let message = inputMessage {
                Text(message).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("company.dcf.inputMessage")
            }
        }
    }

    private var inputMessage: String? {
        if cashFlow.isEmpty { return "Enter a positive annual cash flow to start." }
        guard let discountRate = decimal(discount), let terminalRate = decimal(terminal), assumptions != nil else {
            return "Check the numbers in your assumptions."
        }
        if discountRate <= terminalRate { return "The discount rate must exceed long-term growth." }
        if assumptions?.calculate() == nil { return "Use positive starting cash flow and discount rate, growth above −100%, and a positive share count if entered." }
        if netDebt.isEmpty || shares.isEmpty { return "Enter net debt and a share count to see value per \(usesADS ? "ADS" : "share")." }
        return nil
    }

    private func reportedCash(_ report: OwnerFinancialHistory.CashFlowStatements.Report, cash: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Reported cash flow")
            LabeledContent("Operating cash flow less capital expenditure",
                           value: amount(cash / 1_000_000, currencyCode: report.unit))
            Text("Fiscal year ended \(ResearchDate.display(report.periodEnd)). This is a starting reference. A firm cash-flow forecast may need adjustments for financing and nonrecurring items.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            if let url = URL(string: report.documentUrl ?? report.filingUrl) {
                Link("Open original \(report.form)", destination: url)
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus).frame(minHeight: 44)
            }
            if cash > 0 {
                Button("Use as a cash-flow proxy") {
                    if currency != report.unit {
                        currency = report.unit
                        netDebt = ""
                    }
                    cashFlow = inputMillions(cash)
                    proxyPeriod = report.periodEnd
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("company.dcf.useReportedCash")
            }
        }
    }

    private func results(_ value: DiscountedCashFlow.Result) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Scenario estimate")
            let subtitle = value.valuePerShare == nil ? "Enterprise value" : (usesADS ? "Value per ADS" : "Value per share")
            Text(subtitle).font(.kea(.footnote)).foregroundStyle(Palette.muted)
            FinancialNumberText(text: value.valuePerShare.map { shareValue($0) } ?? amount(value.enterpriseValue),
                                value: value.valuePerShare ?? value.enterpriseValue,
                                contextID: "\(currency)|\(subtitle)|\(proxyPeriod ?? "manual")")
                .font(.display(size: estimateSize, weight: .light)).monospacedDigit()
                .minimumScaleFactor(0.62).lineLimit(1)
                .accessibilityIdentifier("company.dcf.result")
            if value.valuePerShare != nil {
                LabeledContent("Enterprise value", value: amount(value.enterpriseValue))
            }
            if let equity = value.equityValue { LabeledContent("Equity value", value: amount(equity)) }
            LabeledContent("Present value after year five", value: amount(value.terminalPresentValue))
        }
        .font(.kea(.subheadline))
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
    }

    private func forecast(_ result: DiscountedCashFlow.Result) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Projected cash flow")
            Text("\(currency) millions").font(.kea(.caption)).foregroundStyle(Palette.muted)
            Chart(result.years) { year in
                BarMark(x: .value("Year", year.id),
                        y: .value("Firm cash flow", NSDecimalNumber(decimal: year.cashFlow).doubleValue))
                    .foregroundStyle(selectedYear == nil || selectedYear == year.id ? Palette.focus : Palette.faint)
            }
            .chartXAxis {
                AxisMarks(values: [1, 2, 3, 4, 5]) { value in
                    AxisValueLabel { if let year = value.as(Int.self) { Text("Y\(year)") } }
                }
            }
            .chartXSelection(value: $selectedYear)
            .frame(height: 154)
            if let year = result.years.first(where: { $0.id == selectedYear }) {
                LabeledContent("Year \(year.id) projected", value: amount(year.cashFlow))
            }
            DisclosureGroup("Year-by-year values") {
                ForEach(result.years) { year in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Year \(year.id)", value: amount(year.cashFlow))
                        Text("Present value \(amount(year.presentValue))").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }.padding(.vertical, 4)
                }
            }
        }.font(.kea(.subheadline))
    }

    private func sensitivity(_ assumptions: DiscountedCashFlow, hasShareValue: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Sensitivity to assumptions")
            Text(hasShareValue ? "Modeled value per \(usesADS ? "ADS" : "share")" : "Modeled enterprise value")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            ForEach([-1, 0, 1], id: \.self) { offset in
                let testedDiscount = assumptions.discountRate + Decimal(offset) / 100
                DisclosureGroup("Discount rate \(rate(testedDiscount))") {
                    ForEach([-1, 0, 1], id: \.self) { change in
                        let otherGrowth = assumptions.terminalGrowth + Decimal(change) / 200
                        LabeledContent("Long-term growth \(rate(otherGrowth))",
                                       value: sensitivityValue(assumptions, discount: testedDiscount, growth: otherGrowth))
                            .padding(.vertical, 4)
                    }
                }
            }
        }.font(.kea(.subheadline))
    }

    private func sensitivityValue(_ assumptions: DiscountedCashFlow, discount: Decimal, growth: Decimal) -> String {
        var tested = assumptions
        tested.discountRate = discount
        tested.terminalGrowth = growth
        guard let value = tested.calculate() else { return "Unavailable" }
        return value.valuePerShare.map { shareValue($0) } ?? amount(value.enterpriseValue)
    }

    private func input(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.kea(.subheadline))
            TextField(title, text: text).keyboardType(.numbersAndPunctuation)
                .focused($focusedInput, equals: title)
                .textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }

    private func decimal(_ text: String) -> Decimal? {
        let canonical = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard canonical.range(of: #"^-?[0-9]{1,14}(\.[0-9]{1,8})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: canonical, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func rate(_ value: Decimal) -> String {
        value.formatted(.percent.precision(.fractionLength(0...2)).locale(locale))
    }

    private func amount(_ value: Decimal, currencyCode: String? = nil) -> String {
        value.formatted(.currency(code: currencyCode ?? currency).precision(.fractionLength(2)).locale(locale)) + "M"
    }

    private func shareValue(_ value: Decimal, currencyCode: String? = nil) -> String {
        value.formatted(.currency(code: currencyCode ?? currency).precision(.fractionLength(2)).locale(locale))
    }
}

/// Read-only side-by-side reading of saved cases. Back returns to the editor with its inputs and saves untouched.
private struct DCFCaseComparisonView: View {
    let symbol: String
    let comparison: DCFCaseComparison
    @Environment(\.locale) private var locale

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Your saved cases, calculated with the same model. Nothing here changes your inputs.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(comparison.columns) { column in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(column.slot.rawValue) · \(column.scenario.currency) · per \(column.unit)").font(.kea(.headline))
                        row("Annual growth", percent(column.scenario.assumptions.annualGrowth))
                        row("Discount rate (WACC)", percent(column.scenario.assumptions.discountRate))
                        row("Terminal growth", percent(column.scenario.assumptions.terminalGrowth))
                        row("Enterprise value", millions(column.result.enterpriseValue, column.scenario.currency))
                        if let equity = column.result.equityValue {
                            row("Equity value", millions(equity, column.scenario.currency))
                        }
                        if let value = column.result.valuePerShare {
                            row("Value per \(column.unit)", money(value, column.scenario.currency))
                        } else {
                            Text("Add net debt and \(column.unit == "ADS" ? "ADS count" : "share count") to see equity and per-\(column.unit) value.")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .contain)
                    Hairline()
                }
                let changes = comparison.changes
                if !changes.isEmpty {
                    SectionHeader(title: "What changed")
                    ForEach(changes) { change in
                        explanation(change).font(.kea(.subheadline))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("\(symbol) cases").navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title, value: value).font(.kea(.subheadline)).monospacedDigit()
    }

    private func percent(_ value: Decimal) -> String { value.formatted(.percent.precision(.fractionLength(0...2)).locale(locale)) }
    private func money(_ value: Decimal, _ code: String) -> String { value.formatted(.currency(code: code).precision(.fractionLength(2)).locale(locale)) }
    private func millions(_ value: Decimal, _ code: String) -> String { money(value, code) + "M" }

    private func points(_ value: Decimal) -> String {
        let magnitude = abs(value).formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        return "\(magnitude) \(abs(value) == 1 ? "point" : "points") \(value > 0 ? "higher" : "lower")"
    }

    /// One plain sentence per case. Values are compared only on the same currency and share or ADS basis.
    private func explanation(_ change: DCFCaseComparison.Change) -> Text {
        let reference = change.reference.rawValue
        var inputs: [String] = []
        var outcomes: [Text] = []
        let currency = comparison.columns.first { $0.slot == change.slot }?.scenario.currency ?? ""
        let prior = comparison.columns.first { $0.slot == change.reference }?.result
        for difference in change.differences {
            switch difference {
            case .growth(let value): inputs.append("annual growth \(points(value))")
            case .discount(let value): inputs.append("discount rate \(points(value))")
            case .terminal(let value): inputs.append("terminal growth \(points(value))")
            case .startingCash: inputs.append("a different starting cash flow")
            case .netDebt: inputs.append("different net debt")
            case .shares: inputs.append("a different share count")
            case .enterprise(let delta):
                outcomes.append(delta == 0 ? Text("the same enterprise value") : Text("an enterprise value change of ")
                    + outcomeMove(delta, baseline: prior?.enterpriseValue, currency: currency, inMillions: true))
            case .perUnit(let delta):
                outcomes.append(delta == 0 ? Text("the same value per unit") : Text("a change per unit of ")
                    + outcomeMove(delta, baseline: prior?.valuePerShare, currency: currency, inMillions: false))
            case .currency(let mine, let theirs):
                outcomes.append(Text("values in \(mine), with \(reference) in \(theirs)"))
            case .basis(let mine, let theirs):
                outcomes.append(Text("value per \(mine), with \(reference) per \(theirs)"))
            }
        }
        let uses = inputs.isEmpty ? "the same inputs" : inputs.joined(separator: ", ")
        let description = Text("\(change.slot.rawValue) uses \(uses) compared with \(reference)")
        guard let firstOutcome = outcomes.first else { return description + Text(".") }
        let result = outcomes.dropFirst().reduce(firstOutcome) { $0 + Text(" and ") + $1 }
        return description + Text(", giving ") + result + Text(".")
    }

    private func outcomeMove(_ delta: Decimal, baseline: Decimal?, currency: String, inMillions: Bool) -> Text {
        let percent = baseline.flatMap { ChangeMagnitude.relativePercent(change: delta, baseline: $0) }
        let format = Decimal.FormatStyle.Currency(code: currency, locale: locale)
            .precision(.fractionLength(2)).sign(strategy: .always(showZero: false))
        let amount = delta.formatted(format) + (inMillions ? "M" : "")
        return ChangeTint.paired(amount: amount, percent: percent.map { MarketFormat.percent($0, locale: locale) },
                                 amountChange: delta, percentChange: percent)
    }
}

/// U.S. Treasury yields as a reference for the DCF discount rate.
private struct TreasuryDiscountReference: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @State private var expanded = false
    @State private var result: (session: UUID, receipt: TreasuryReference?)?
    @State private var selectedDay: Date?
    @State private var retry = 0

    var body: some View {
        DisclosureGroup("USD Treasury reference", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                if let result, result.session == owner.sessionID {
                    if let reference = result.receipt, reference.status != .unavailable {
                        observationChart(reference)
                    } else {
                        Text("The latest yield couldn’t be read. The Federal Reserve publishes the source below.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        Button("Check again") { retry += 1 }
                    }
                } else {
                    ProgressView("Reading the Federal Reserve yield")
                }
                Text("The 10-year yield is a benchmark for USD cash flows. Your discount rate also reflects business risk and financing.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                SafariLinkButton(title: "Federal Reserve DGS10 series", url: TreasuryReference.originalSource, prominent: false)
            }
            .padding(.top, 8)
        }
        .font(.kea(.subheadline, weight: .medium))
        .task(id: "\(owner.sessionID)|\(expanded)|\(retry)") {
            guard expanded else { return }
            let session = owner.sessionID
            let receipt = try? await owner.readTreasuryReference()
            guard !Task.isCancelled, owner.isConnected, owner.sessionID == session else { return }
            result = (session, receipt)
            selectedDay = nil
        }
    }

    @ViewBuilder private func observationChart(_ reference: TreasuryReference) -> some View {
        let points = reference.observations.compactMap { row -> YieldPoint? in
            guard let day = row.day, let value = row.value else { return nil }
            return YieldPoint(day: day, label: row.date, value: value)
        }
        let active = selectedDay.flatMap { selection in
            points.min { abs($0.day.timeIntervalSince(selection)) < abs($1.day.timeIntervalSince(selection)) }
        } ?? points.last
        if let active {
            LabeledContent("10-year yield", value: (active.value / 100).formatted(.percent.precision(.fractionLength(2...4)).locale(locale)))
                .monospacedDigit()
            Text("\(reference.status == .stale ? "Last available · " : "")\(ResearchDate.display(active.label))")
                .font(.kea(.caption)).foregroundStyle(reference.status == .stale ? Palette.caution : Palette.muted)
            if points.count > 1, let low = points.map(\.percent).min(), let high = points.map(\.percent).max() {
                Chart {
                    ForEach(points) { point in
                        LineMark(x: .value("Date", point.day), y: .value("Yield (%)", point.percent))
                            .foregroundStyle(Palette.focus)
                    }
                    PointMark(x: .value("Selected date", active.day), y: .value("Yield (%)", active.percent))
                        .foregroundStyle(Palette.focus)
                }
                .chartYScale(domain: max(0, low - 0.1)...(high + 0.1))
                .chartXAxis(.hidden)
                .chartXSelection(value: $selectedDay)
                .frame(height: 112)
                .accessibilityLabel("Recent daily ten-year Treasury yields")
            }
        }
    }

    private struct YieldPoint: Identifiable {
        let day: Date
        let label: String
        let value: Decimal
        var id: Date { day }
        var percent: Double { NSDecimalNumber(decimal: value).doubleValue }
    }
}
#endif
