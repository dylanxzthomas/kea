//
//  OwnerFinancialHistoryView.swift
//  Kea
//
//  The Financials section of a company page. `OwnerFinancialHistorySection` loads `OwnerFinancialHistory`
//  from the owner server (falling back to bundled IncludedFinancials data when disconnected) and shows
//  metric charts, full statements, margins, growth, revenue mix and issuer-specific cards (Apple
//  profitability, TSM filed quarters, ANT quarters). Also holds the trailing-12-month view and peer
//  comparison (`owner/v1/trailing-financials`). FOUNDATION blocks are extracted by test scripts.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Charts
import SwiftUI

// MARK: - Shared labels and statement presentation

/// Caption marking figures as bundled ("Included SEC figures"), with the date they were last checked.
struct IncludedSECSourceLabel: View {
    var retrievedAt: String? = nil

    var body: some View {
        let date = retrievedAt.flatMap(ResearchDate.parse)
        Text(date.map { "Included SEC figures · checked \($0.formatted(.dateTime.year().month(.abbreviated).day()))" }
            ?? "Included SEC figures")
            .font(.kea(.caption)).foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("financials.includedSource")
    }
}

// BEGIN FOUNDATION STATEMENT PRESENTATION
/// Wording and display scale for one reported statement. Every amount stays the filed value:
/// scaling only moves the decimal point for reading, and the exact figure is one tap away.
enum StatementPresentation {
    enum Scale: Equatable {
        case billions, millions, units
        var divisor: Decimal { self == .billions ? 1_000_000_000 : self == .millions ? 1_000_000 : 1 }
        var word: String? { self == .billions ? "billions" : self == .millions ? "millions" : nil }
    }

    /// The largest magnitude decides, so every row in one statement shares one scale.
    static func scale(for values: [Decimal]) -> Scale {
        let largest = values.map { $0 < 0 ? -$0 : $0 }.max() ?? 0
        return largest >= 1_000_000_000 ? .billions : largest >= 1_000_000 ? .millions : .units
    }

    /// "145.10" in billions, "-17.28" for a negative; exact mode or unscaled values keep full grouping.
    static func amount(_ value: Decimal, scale: Scale, exact: Bool, locale: Locale) -> String {
        if exact || scale == .units {
            return exactAmount(value, locale: locale)
        }
        return (value / scale.divisor).formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    static func exactAmount(_ value: Decimal, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...38)).locale(locale))
    }

    /// Names the filed interval from its own dates. Interim cash flows can cover several quarters.
    static func periodTitle(start: String?, end: String) -> String {
        let shown = ResearchDate.display(end)
        guard let start, let from = ResearchDate.parse(start), let to = ResearchDate.parse(end) else { return "As of \(shown)" }
        let days = Int((to.timeIntervalSince(from) / 86_400).rounded()) + 1
        switch days {
        case 350...380: return "Year ended \(shown)"
        case 77...105: return "Three months ended \(shown)"
        case 168...196: return "Six months ended \(shown)"
        case 259...287: return "Nine months ended \(shown)"
        default: return "Period ended \(shown)"
        }
    }

    /// The period title after "vs": "vs year ended Jan 31, 2025". Only the first word is lowered.
    static func comparedTitle(start: String?, end: String) -> String {
        let title = periodTitle(start: start, end: end)
        return title.prefix(1).lowercased() + title.dropFirst()
    }

    /// Short chip label for a period end, e.g. "Sep 2026".
    static func chip(_ end: String) -> String {
        guard let date = ResearchDate.parse(end) else { return end }
        return date.formatted(.dateTime.month(.abbreviated).year())
    }

    static func unitLine(currency: String, basis: String, scale: Scale, exact: Bool) -> String {
        let words = exact ? nil : scale.word
        return [currency, basis, words.map { "in \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    static func filedLine(start: String?, end: String, form: String, filed: String) -> String {
        let span = start.map { "\(ResearchDate.display($0)) – \(ResearchDate.display(end))" }
        return [span, "Form \(form) filed \(ResearchDate.display(filed))"].compactMap { $0 }.joined(separator: " · ")
    }
}
/// Percent-change wording shared by statement rows and period cards.
enum ReportedChange {
    /// "+6.4%", "-3.0%", "0.0%": one decimal, an explicit plus for a rise.
    static func percentText(_ percent: Decimal, locale: Locale) -> String {
        let readable = (percent / 100).formatted(.percent.precision(.fractionLength(1)).locale(locale))
        let zero = Decimal.zero.formatted(.percent.precision(.fractionLength(1)).locale(locale))
        return percent > 0 && readable != zero ? "+" + readable : readable
    }
}
// END FOUNDATION STATEMENT PRESENTATION

/// One year-over-year change line for a reported point, worded with the prior period end.
struct ReportedPeriodChange: View {
    let current: OwnerFinancialHistory.Point
    let prior: OwnerFinancialHistory.Point
    let percent: Decimal
    let unit: String
    @Environment(\.locale) private var locale

    var body: some View {
        let rate = ReportedChange.percentText(percent, locale: locale)
        let comparison = "year over year, compared with the period ended \(ResearchDate.display(prior.periodEnd))"
        let currency = String(unit.prefix(3))
        if let currentAmount = current.decimal, let priorAmount = prior.decimal,
           currency.count == 3, unit == currency || unit == currency + "/shares" {
            let difference = currentAmount - priorAmount
            let perShare = unit.hasSuffix("/shares")
            let amount = ReportedAmountText.signedChange(difference, currency: currency, perShare: perShare, locale: locale)
            KeaChangePill(change: difference, text: amount, measure: .amount, percentText: rate, relativePercent: percent)
                .accessibilityLabel("\(amount)\(perShare ? " per diluted share" : "") (\(rate)) \(comparison)")
        } else {
            KeaChangePill(change: percent, text: rate)
                .accessibilityLabel("\(rate) \(comparison)")
        }
    }
}

/// One filed statement, readable at a glance: which period and filing, its unit, the original
/// document, then each line with its amount in one scale. Shared by every statement view.
private struct StatementTable: View {
    struct Period: Identifiable {
        let id: String
        let start: String?
        let end: String
    }
    struct Row: Identifiable {
        let label: String
        let value: Decimal
        var perShare = false
        var id: String { label }
    }

    let statement: String
    let periods: [Period]
    let selected: String
    let select: (String) -> Void
    let form: String
    let filed: String
    let currency: String
    let basis: String
    let original: (title: String, url: URL)?
    let rows: [Row]
    var notes: [String] = []

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("kea.financials.exactAmounts") private var exact = false

    private var current: Period? { periods.first { $0.id == selected } ?? periods.first }
    private var scale: StatementPresentation.Scale {
        StatementPresentation.scale(for: rows.filter { !$0.perShare }.map(\.value))
    }

    var body: some View {
        if let current {
            VStack(alignment: .leading, spacing: 14) {
                if periods.count > 1 { periodChips }
                header(current)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        line(row, lead: index == 0)
                        if index < rows.count - 1 { Hairline() }
                    }
                }
                ForEach(notes, id: \.self) { note in
                    Text(note).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Every filed period as a chip: one tap changes the period, the selected one is filled.
    private var periodChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(periods) { period in
                        let isOn = period.id == current?.id
                        Button { select(period.id) } label: {
                            Text(StatementPresentation.chip(period.end))
                                .font(.mono(.footnote, weight: isOn ? .semibold : .regular))
                                .foregroundStyle(isOn ? Palette.ink : Palette.muted)
                                .padding(.horizontal, 12).frame(minHeight: 36)
                                .background(isOn ? Palette.focus.opacity(0.16) : Palette.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(isOn ? Palette.focus.opacity(0.6) : Palette.hairline, lineWidth: 1))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(period.id)
                        .accessibilityLabel(StatementPresentation.periodTitle(start: period.start, end: period.end))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("financials.period.\(period.end)")
                    }
                }
            }
            .scrollClipDisabled()
            .onAppear { if let id = current?.id { proxy.scrollTo(id) } }
            .accessibilityLabel("\(statement) periods")
        }
    }

    /// Which period, which filing, which unit, and the original document, before any number.
    private func header(_ period: Period) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(StatementPresentation.periodTitle(start: period.start, end: period.end))
                .font(.display(.title3)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("financials.statement.period")
            Text(StatementPresentation.filedLine(start: period.start, end: period.end, form: form, filed: filed))
                .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { unitLabel; Spacer(minLength: 8); exactToggle }
                VStack(alignment: .leading, spacing: 4) { unitLabel; exactToggle }
            }
            if let original {
                // The app's shared original-document link, as before this layout.
                CompactSECFilingLink(title: original.title, url: original.url)
                    .accessibilityIdentifier("financials.statement.original")
            }
        }
    }

    private var unitLabel: some View {
        Text(StatementPresentation.unitLine(currency: currency, basis: basis, scale: scale, exact: exact))
            .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            .accessibilityIdentifier("financials.statement.unit")
    }

    @ViewBuilder private var exactToggle: some View {
        if scale != .units {
            Button(exact ? "Show in \(scale.word ?? "")" : "Show exact amounts") { exact.toggle() }
                .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                .frame(minHeight: 44)
                .accessibilityIdentifier("financials.statement.exact")
        }
    }

    private func line(_ row: Row, lead: Bool) -> some View {
        let shown = row.perShare ? StatementPresentation.exactAmount(row.value, locale: locale)
            : StatementPresentation.amount(row.value, scale: scale, exact: exact, locale: locale)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(row.label).font(.kea(lead ? .body : .subheadline, weight: lead ? .semibold : .regular)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text(row.perShare ? "\(shown) per share" : shown)
                .font(.mono(lead ? .title3 : .subheadline, weight: lead ? .medium : .regular)).foregroundStyle(Palette.ink)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.vertical, lead ? 10 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.label), \(StatementPresentation.exactAmount(row.value, locale: locale)) \(row.perShare ? "\(currency) per share" : currency)")
    }
}

// MARK: - Financials section

/// A standalone Financials page for one company that hosts `OwnerFinancialHistorySection`.
struct OwnerFinancialHistoryView: View {
    let company: ResearchCompany
    @State private var selection = FinancialHistorySelection()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.accent)
                    Text(company.name).font(.display(.title2, weight: .bold)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                }
                OwnerFinancialHistorySection(company: company, selection: $selection)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Financials")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { OwnerCloseButton() } }
    }
}

/// A company's reported history, separate from AI-written analysis and share prices.
struct OwnerFinancialHistorySection: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    let company: ResearchCompany
    @Binding var selection: FinancialHistorySelection

    private enum Phase {
        case loading, loaded(OwnerFinancialHistory, recentOnly: Bool), failed
    }

    private struct Request: Equatable {
        let session: UUID
        let company: ResearchCompany
        let depth: FinancialHistoryDepth
        let attempt: Int
    }

    @State private var result: (request: Request, phase: Phase)?
    @State private var attempt = 0
    @AppStorage("kea.financials.historyDepth") private var depthRaw = FinancialHistoryDepth.recent.rawValue
    @State private var showConnection = false
    @State private var selectedFiling: FilingLink?

    private struct FilingLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var period: FinancialHistorySelection.Period { selection.period }
    private var depth: FinancialHistoryDepth { FinancialHistoryDepth(rawValue: depthRaw) ?? .recent }
    private var request: Request? {
        guard owner.isConnected else { return nil }
        return Request(session: owner.sessionID, company: company, depth: depth, attempt: attempt)
    }

    private var quarterlyWatchSession: UUID? {
        guard owner.isConnected, period == .quarterly, IssuerEarningsRelease.supports(company) else { return nil }
        let showsResults = selection.statement == .income || (selection.statement == nil
            && (selection.metric == nil || selection.metric == .revenue || selection.metric == .dilutedEPS))
        return showsResults ? owner.sessionID : nil
    }

    private var phase: Phase {
        guard let result, result.request == request else { return .loading }
        return result.phase
    }

    private var included: OwnerFinancialHistory? { IncludedFinancialHistory.recent(for: company) }

    private var includedAnthropic: OwnerProspectusFinancials? {
        guard company.symbol == "ANT", company.cik == "0002130357" else { return nil }
        return IncludedFinancialHistory.antQuarter
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let statement = selection.statement { statementSwitcher(statement) }
            if !owner.isConnected {
                if let included {
                    includedContent(included)
                    Button("Connect for updated financials") { showConnection = true }.buttonStyle(SecondaryButtonStyle())
                } else if let includedAnthropic {
                    IncludedSECSourceLabel(retrievedAt: includedAnthropic.report?.retrievedAt)
                    if selection.statement == nil || selection.statement == .income {
                        OwnerANTQuarterlyView(included: includedAnthropic)
                    } else {
                        unavailableStatement(selection.statement ?? .balance)
                    }
                    Button("Connect for updated financials") { showConnection = true }.buttonStyle(SecondaryButtonStyle())
                } else {
                    SectionStatusView(status: .unavailable, title: "Connect for reported financials",
                                      message: "Your private desk can load SEC history for \(company.symbol).")
                    Button("Connect private desk") { showConnection = true }.buttonStyle(SecondaryButtonStyle())
                    originalLink
                }
            } else {
                if company.symbol == "ANT", selection.statement == nil || selection.statement == .income {
                    // The latest unaudited quarters lead; the audited annual path stays for older or failed servers.
                    OwnerANTQuarterlyView(included: includedAnthropic, refreshFromPrivate: true).id(owner.sessionID)
                    OwnerANTFiledAnnualView().id(owner.sessionID)
                }
                switch phase {
                case .loading:
                    if let included {
                        ProgressView("Checking for newer SEC financials")
                            .tint(Palette.accent).foregroundStyle(Palette.muted).font(.kea(.footnote))
                        includedContent(included)
                    } else {
                        if selection.statement == nil { historyDepthPicker }
                        ProgressView("Loading SEC financials").tint(Palette.accent).foregroundStyle(Palette.muted)
                        SkeletonCard()
                        originalLink
                    }
                case .failed:
                    if let included {
                        includedContent(included)
                    } else {
                        if selection.statement == nil { historyDepthPicker }
                        SectionStatusView(status: .unavailable, title: "Financials couldn't load",
                                          message: "Try the SEC history again or open the issuer's filing index.")
                        originalLink
                    }
                    Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                case .loaded(let history, let recentOnly):
                    if recentOnly {
                        Text("The connected service returned recent history.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    if let included, history.status == .unavailable || (recentOnly && depth == .extended && supportsLongTerm(included)) {
                        includedContent(included)
                    } else if let statement = selection.statement,
                              let archive = history.archiveForMissingStatement(statement, period: period, archive: included) {
                        includedContent(archive)
                    } else {
                        content(history, depth: recentOnly ? .recent : depth)
                    }
                }
                if selection.statement == nil { CompanyTrailingFinancialsLink(company: company) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showConnection) { NavigationStack { OwnerConnectionView() } }
        .fullScreenCover(item: $selectedFiling) { link in SafariView(url: link.url).ignoresSafeArea() }
        .task(id: request) { if let request { await load(request) } }
        .task(id: quarterlyWatchSession) {
            if quarterlyWatchSession != nil, owner.currentFilingWatch == nil { _ = try? await owner.readFilingWatch() }
        }
    }

    /// The three statements side by side, like a statement family on a financials page; the
    /// company and the selected fiscal period stay as they are when switching.
    private func statementSwitcher(_ statement: FinancialHistorySelection.Statement) -> some View {
        let binding = Binding(get: { statement }, set: { selection.statement = $0 })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Statements").font(.mono(.caption, weight: .semibold)).tracking(0.6).textCase(.uppercase)
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 8)
                Button("All financials") { selection.statement = nil }
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("financials.statement.all")
            }
            Group {
                if typeSize.isAccessibilitySize {
                    Picker("Statement", selection: binding) {
                        ForEach(FinancialHistorySelection.Statement.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu).tint(Palette.accent)
                } else {
                    Picker("Statement", selection: binding) {
                        ForEach(FinancialHistorySelection.Statement.allCases) { Text(shortName($0)).tag($0) }
                    }.pickerStyle(.segmented)
                }
            }
            .accessibilityIdentifier("financials.statement.selector")
        }
    }

    private func shortName(_ statement: FinancialHistorySelection.Statement) -> String {
        switch statement {
        case .income: "Income"
        case .balance: "Balance sheet"
        case .cashFlow: "Cash flow"
        }
    }

    private var historyDepthPicker: some View {
        Picker("History range", selection: Binding(get: { depth }, set: { depthRaw = $0.rawValue })) {
            ForEach(FinancialHistoryDepth.allCases) { option in Text(option.title).tag(option) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("financials.historyDepth")
    }

    private func supportsLongTerm(_ history: OwnerFinancialHistory) -> Bool {
        history.allMetrics.contains {
            $0.annual.count > FinancialHistoryDepth.recent.limit(quarterly: false)
                || $0.quarterly.count > FinancialHistoryDepth.recent.limit(quarterly: true)
        }
    }

    private func includedContent(_ history: OwnerFinancialHistory) -> some View {
        Group {
            IncludedSECSourceLabel(retrievedAt: history.retrievedAt)
            content(history, depth: supportsLongTerm(history) ? depth : .recent, isIncluded: true)
        }
    }

    @ViewBuilder private func content(_ history: OwnerFinancialHistory, depth: FinancialHistoryDepth, isIncluded: Bool = false) -> some View {
        let metrics = history.allMetrics.map { history.chartMetric($0, depth: depth, period: period) }
        let currentID = selection.metric ?? metrics.first(where: { $0.status == .available })?.id ?? .revenue
        if let statement = selection.statement {
            periodPicker
            switch statement {
            case .income:
                latestQuarterlyEarnings(history)
                statementSummary(history, inline: true)
                ReportedMarginTrend(series: history.profitMargins(period: period, depth: depth), quarterly: period == .quarterly)
                appleProfitability(history)
            case .balance: balanceSheet(history, inline: true)
            case .cashFlow: cashFlowSections(history, depth: depth, inline: true)
            }
            // How many past periods to load sits below the statement it changes.
            if !isIncluded || supportsLongTerm(history) { historyDepthPicker }
        } else if let metric = metrics.first(where: { $0.id == currentID }) ?? metrics.first(where: { $0.status == .available }),
           metrics.contains(where: { $0.status == .available }) {
            let metricControl = metricPicker(metrics, selected: metric.id)
            if !isIncluded || supportsLongTerm(history) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 12) {
                        metricControl.fixedSize(horizontal: true, vertical: false)
                        historyDepthPicker.frame(minWidth: 156)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        metricControl
                        historyDepthPicker
                    }
                }
            } else {
                metricControl
            }
            periodPicker
            latestQuarterlyEarnings(history, metric: metric.id)
            // The chosen metric's figures sit directly under the controls that choose them.
            let original = history.filedCashFlowStatements?.first
            let showsOriginal = period == .annual && original?.documentUrl.map { url in
                metric.annual.contains { $0.filingUrl == url }
            } == true
            series(metric, originalRetrievedAt: showsOriginal ? original?.retrievedAt : nil, isIncluded: isIncluded)
            if showsOriginal, let earlier = history.earlierCompanyFactsRevenue(before: metric, depth: depth) {
                DisclosureGroup("Earlier SEC Company Facts revenue") {
                    series(earlier, originalRetrievedAt: nil)
                }.tint(Palette.focus)
            }
            ReportedMarginTrend(series: history.profitMargins(period: period, depth: depth), quarterly: period == .quarterly)
            appleProfitability(history)
            if period == .annual, metric.id == .revenue, let unit = metric.unit, let basis = metric.accountingBasis {
                ReportedRevenueGrowthView(windows: ReportedRevenueGrowth.windows(metric.annual), unit: unit, basis: basis)
            }
            let archive = isIncluded ? nil : included
            let balanceArchive = history.archiveForMissingStatement(.balance, period: period, archive: archive)
            let incomeArchive = history.archiveForMissingStatement(.income, period: period, archive: archive)
            let cashArchive = history.archiveForMissingStatement(.cashFlow, period: period, archive: archive)
            balanceSheet(balanceArchive ?? history, archiveDate: balanceArchive?.retrievedAt)
            statementSummary(incomeArchive ?? history, archiveDate: incomeArchive?.retrievedAt)
            cashFlowSections(cashArchive ?? history, depth: depth, archiveDate: cashArchive?.retrievedAt)
            if period == .annual, let reports = history.issuerFreeCashFlow { issuerCashFlowSection(reports) }
            revenueMix(history)
        } else {
            if !isIncluded || supportsLongTerm(history) { historyDepthPicker }
            if history.filedCashFlowStatements != nil || history.annualRevenueMix != nil || history.quarterlyRevenueMix != nil
                || IssuerEarningsRelease.supports(company) {
                periodPicker
            }
            latestQuarterlyEarnings(history, metric: currentID)
            if history.filedCashFlowStatements != nil {
                cashFlowSections(history, depth: depth)
            }
            if period == .annual, let reports = history.issuerFreeCashFlow { issuerCashFlowSection(reports) }
            revenueMix(history)
            SectionStatusView(status: .empty, title: "SEC Company Facts history unavailable",
                              message: "SEC Company Facts has no compatible reported series for \(company.symbol). Other figures may appear in individual filings.")
            originalLink
        }
        if let retrievedAt = history.retrievedAt, let url = URL(string: history.sourceUrl) {
            VStack(alignment: .leading, spacing: 6) {
                Hairline()
                SafariLinkButton(title: "SEC Company Facts", url: url, prominent: false)
                Text("Retrieved \(ownerClock(retrievedAt))").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            .padding(.top, 5)
        }
    }

    @ViewBuilder private func latestQuarterlyEarnings(_ history: OwnerFinancialHistory, metric: OwnerFinancialHistory.Metric.ID? = nil) -> some View {
        if period == .quarterly, metric == nil || metric == .revenue || metric == .dilutedEPS,
           IssuerEarningsRelease.supports(company) {
            let now = Date.now
            let archive = included
            let releases = (archive?.earningsReleases ?? []) + IncludedListedEarnings.history(for: company, now: now)
            let watch = owner.isConnected ? owner.currentFilingWatch : nil
            if let latest = IssuerEarningsRelease.recent(for: company, history: history, watch: watch, now: now,
                                                        listedArchive: releases, displayLimit: 1).first {
                let end = latest.revenue.current.periodEnd
                let series = history.allMetrics + (archive?.allMetrics ?? [])
                let upToDate = Set(series.filter {
                    $0.status == .available && ($0.quarterly.first?.periodEnd ?? "") >= end
                }.map(\.id))
                let figures = DigestReportedFigures.release(latest.revenue, eps: latest.eps, locale: locale,
                                                            dilutedEPSLabel: "GAAP diluted EPS")
                let lines = figures.lines.enumerated().compactMap { index, line in
                    let id: OwnerFinancialHistory.Metric.ID = index == 0 ? .revenue : .dilutedEPS
                    return (metric == nil || metric == id) && !upToDate.contains(id) ? line : nil
                }
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        SectionHeader(title: "Latest quarterly earnings", detail: figures.period)
                        ForEach(lines, id: \.label) { line in
                            (Text("\(line.label) ").foregroundStyle(Palette.muted) + Text(line.current).fontWeight(.semibold))
                                .font(.kea(.subheadline)).monospacedDigit()
                            if let change = line.styledChange(locale: locale) {
                                change.font(.kea(.footnote)).monospacedDigit()
                            }
                        }
                        Text("From the SEC earnings exhibit. The chart and filed statements use their own reporting periods.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        FlowLayout(spacing: 12) {
                            NavigationLink {
                                EarningsDocumentReader(company: company, openingReleaseID: latest.id, embedded: true,
                                                       retainedIssuerReleases: [latest.item])
                            } label: {
                                Label("Read release", systemImage: "doc.text")
                                    .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Palette.focus)
                            .accessibilityIdentifier("financials.earningsRelease.read")
                            CompactSECFilingLink(title: "Original SEC exhibit", url: figures.source)
                                .accessibilityIdentifier("financials.earningsRelease.source")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("financials.earningsRelease")
                }
            }
        }
    }

    @ViewBuilder private func appleProfitability(_ history: OwnerFinancialHistory) -> some View {
        let mix = period == .annual ? history.annualRevenueMix : history.quarterlyRevenueMix
        let rows = IncludedFinancialHistory.appleProfitability(for: company, matching: mix)
        if let mix, let source = URL(string: mix.sourceUrl), !rows.isEmpty {
            DisclosureGroup("Products and Services margins") {
                AppleProfitabilitySection(periods: rows, source: source, quarter: mix.fiscalQuarter, sourceTitle: mix.sourceTitle)
                    .id(mix.accession)
            }
            .tint(Palette.focus)
            .accessibilityIdentifier("financials.appleProfitability")
        }
    }

    @ViewBuilder private func revenueMix(_ history: OwnerFinancialHistory) -> some View {
        let filed = period == .annual ? history.annualRevenueMix : history.quarterlyRevenueMix
        if let mix = filed {
            DisclosureGroup("Revenue breakdown") {
                RevenueMixSection(report: mix).id(mix.accession)
            }.tint(Palette.focus)
        }
        if period == .quarterly,
           let products = IncludedFinancialHistory.productRevenue(for: company, matching: history.quarterlyRevenueMix) {
            DisclosureGroup("Revenue by product and service") {
                IncludedSECSourceLabel(retrievedAt: products.retrievedAt)
                RevenueMixSection(report: products).id(products.accession)
            }.tint(Palette.focus)
        }
        if let geography = IncludedFinancialHistory.geographicRevenue(for: company, matching: filed) {
            DisclosureGroup("Net sales by region") {
                IncludedSECSourceLabel(retrievedAt: geography.retrievedAt)
                RevenueMixSection(report: geography).id(geography.accession)
            }.tint(Palette.focus)
        }
    }

    @State private var balanceEnd: String?

    @ViewBuilder private func statementPanel<Content: View>(_ title: String, inline: Bool,
                                                            @ViewBuilder content: @escaping () -> Content) -> some View {
        if inline { content() }
        else { DisclosureGroup(title, content: content).tint(Palette.focus) }
    }

    /// Says which statement and period kind is missing here, and where the filed documents are.
    private func unavailableStatement(_ statement: FinancialHistorySelection.Statement) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No \(statement.rawValue.lowercased()) for \(period.rawValue.lowercased()) periods in these SEC figures.")
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("financials.statement.unavailable")
            Text("Kea shows only statements whose figures match the original filing. The filed documents are linked below.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            originalLink
        }
    }

    @ViewBuilder private func balanceSheet(_ history: OwnerFinancialHistory, inline: Bool = false, archiveDate: String? = nil) -> some View {
        let reports = (period == .annual ? history.balanceSheets?.annual : history.balanceSheets?.quarterly) ?? []
        if let report = reports.first(where: { $0.asOf == balanceEnd }) ?? reports.first {
            statementPanel("Balance sheet", inline: inline) {
                if let archiveDate { IncludedSECSourceLabel(retrievedAt: archiveDate) }
                StatementTable(
                    statement: "Balance sheet",
                    periods: reports.map { .init(id: $0.asOf, start: nil, end: $0.asOf) },
                    selected: report.asOf, select: { balanceEnd = $0 },
                    form: report.form, filed: report.filedAt, currency: report.unit, basis: report.accountingBasis,
                    original: URL(string: report.filingUrl).map { ("Original Form \(report.form)", $0) },
                    rows: OwnerFinancialHistory.BalanceSheets.Balance.Field.allCases.compactMap { field in
                        report.values[field.rawValue].flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
                            .map { StatementTable.Row(label: field.label, value: $0) }
                    })
            }
        } else if inline {
            unavailableStatement(.balance)
        }
    }

    @State private var statementEnd: String?

    @ViewBuilder private func statementSummary(_ history: OwnerFinancialHistory, inline: Bool = false, archiveDate: String? = nil) -> some View {
        let reports = history.statements(for: period)
        if let report = reports.first(where: { $0.revenue.periodEnd == statementEnd }) ?? reports.first {
            statementPanel("Financial statement summary", inline: inline) {
                if let archiveDate { IncludedSECSourceLabel(retrievedAt: archiveDate) }
                let incomeMetrics: Set<OwnerFinancialHistory.Metric.ID> = [.revenue, .grossProfit, .operatingIncome, .netIncome, .dilutedEPS]
                StatementTable(
                    statement: "Income statement",
                    periods: reports.map { .init(id: $0.revenue.periodEnd, start: $0.revenue.periodStart, end: $0.revenue.periodEnd) },
                    selected: report.revenue.periodEnd, select: { statementEnd = $0 },
                    form: report.revenue.form, filed: report.revenue.filedAt, currency: report.currency, basis: report.basis,
                    original: URL(string: report.revenue.filingUrl).map { ("Original Form \(report.revenue.form)", $0) },
                    rows: report.rows.filter { !inline || incomeMetrics.contains($0.metric) }.map {
                        StatementTable.Row(label: $0.metric.label, value: $0.amount, perShare: $0.metric == .dilutedEPS)
                    })
            }
        } else if inline {
            unavailableStatement(.income)
        }
    }

    @State private var cashFlowEnd: String?
    @State private var issuerCashFlowEnd: String?

    @ViewBuilder private func issuerCashFlowSection(_ reports: [OwnerFinancialHistory.IssuerCashFlow]) -> some View {
        if let report = reports.first(where: { $0.periodEnd == issuerCashFlowEnd }) ?? reports.first,
           let freeCash = report.freeCash, let margin = report.margin {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "NVIDIA free cash flow", detail: "Calculated using NVIDIA’s FY2026 non-GAAP definition")
                if reports.count > 1 {
                    Picker("Fiscal year ended", selection: Binding(get: { report.periodEnd }, set: { issuerCashFlowEnd = $0 })) {
                        ForEach(reports) { Text(ResearchDate.display($0.periodEnd)).tag($0.periodEnd) }
                    }.pickerStyle(.menu).tint(Palette.focus)
                }
                let amount = freeCash.formatted(.currency(code: report.unit).precision(.fractionLength(0)).locale(locale))
                let percent = margin.formatted(.percent.precision(.fractionLength(2)).locale(locale))
                FinancialNumberText(text: amount, value: freeCash, contextID: "nvda-free-cash-flow|\(report.periodEnd)")
                    .font(.display(.title2, weight: .semibold)).foregroundStyle(Palette.ink)
                Text("\(percent) of revenue · fiscal year ended \(ResearchDate.display(report.periodEnd))")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                DisclosureGroup("See calculation") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Operating cash flow less purchases of property, equipment and intangible assets and principal payments on those financed assets.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        ForEach(OwnerFinancialHistory.IssuerCashFlow.Line.allCases, id: \.self) { line in
                            if let value = report.amount(line) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.label).font(.kea(.caption)).foregroundStyle(Palette.muted)
                                    Text(value.formatted(.currency(code: report.unit).precision(.fractionLength(0)).locale(locale)))
                                        .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
                                }
                            }
                        }
                        Text("Filed \(ResearchDate.display(report.filedAt)) · Retrieved \(ownerClock(report.retrievedAt))")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }.padding(.top, 8)
                }.tint(Palette.focus)
                if let url = URL(string: report.sourceUrl) {
                    CompactSECFilingLink(title: "Original NVIDIA 10-K", url: url)
                }
            }
            .padding(.vertical, 8)
        }
    }


    @ViewBuilder private func cashFlowSections(_ history: OwnerFinancialHistory, depth: FinancialHistoryDepth, inline: Bool = false,
                                               archiveDate: String? = nil) -> some View {
        let reports = history.cashFlows(for: period, depth: depth)
        if let report = reports.first(where: { $0.periodEnd == cashFlowEnd }) ?? reports.first {
            if let archiveDate { IncludedSECSourceLabel(retrievedAt: archiveDate) }
            statementPanel("Cash flow statement", inline: inline) {
                var rows = OwnerFinancialHistory.CashFlowStatements.Report.Field.allCases.compactMap { field in
                    report.amount(field).map { StatementTable.Row(label: field.label, value: $0) }
                }
                if let value = report.freeCashFlow { rows.append(.init(label: "Free cash flow · calculated", value: value)) }
                let notes = [
                    report.freeCashFlow == nil ? nil : "Free cash flow is operating cash flow less capital expenditure from this filing.",
                    period == .quarterly ? "As filed for this interval. Interim statements can cover several quarters." : nil,
                    report.retrievedAt.map { "Retrieved \(ownerClock($0))" }
                ].compactMap { $0 }
                return StatementTable(
                    statement: "Cash flow",
                    periods: reports.map { .init(id: $0.periodEnd, start: $0.periodStart, end: $0.periodEnd) },
                    selected: report.periodEnd, select: { cashFlowEnd = $0 },
                    form: report.form, filed: report.filedAt, currency: report.unit, basis: report.accountingBasis,
                    original: URL(string: report.documentUrl ?? report.filingUrl).map { ("Original Form \(report.form)", $0) },
                    rows: rows, notes: notes)
            }
            CashFlowComparisonSection(reports: reports, period: period).id(owner.sessionID)
        } else if inline {
            unavailableStatement(.cashFlow)
        }
    }

    private func metricPicker(_ metrics: [OwnerFinancialHistory.Metric], selected: OwnerFinancialHistory.Metric.ID) -> some View {
        let binding = Binding(get: { selected }, set: { selection.metric = $0 })
        return VStack(alignment: .leading, spacing: 6) {
            Text("Metric").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            Menu {
                Picker("Metric", selection: binding) {
                    ForEach(metrics) { metric in Text(metric.label).tag(metric.id) }
                }
            } label: {
                HStack(spacing: 9) {
                    Text(selected.label).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.chevron.down").font(.kea(.caption, weight: .semibold))
                }
                .frame(minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityIdentifier("financials.metric")
            .accessibilityLabel("Metric")
            .accessibilityValue(Text(selected.label))
            .tint(Palette.accent)
        }
    }

    @ViewBuilder private var periodPicker: some View {
        let picker = Picker("Fiscal period", selection: $selection.period) {
            ForEach(FinancialHistorySelection.Period.allCases) { period in Text(period.rawValue).tag(period) }
        }
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu).tint(Palette.accent)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    @ViewBuilder private func series(_ metric: OwnerFinancialHistory.Metric, originalRetrievedAt: String?, isIncluded: Bool = false) -> some View {
        let points = period == .annual ? metric.annual : metric.quarterly
        if points.isEmpty, period == .quarterly, metric.id == .revenue, company.symbol == "TSM" {
            if !isIncluded || IncludedFinancialHistory.tsmQuarter != nil {
                OwnerTSMFiledQuarterView(included: isIncluded ? IncludedFinancialHistory.tsmQuarter : nil).id(owner.sessionID)
            } else {
                originalLink
            }
        } else if points.isEmpty {
            SectionStatusView(status: .empty, title: "No \(period.rawValue.lowercased()) figures for \(metric.label.lowercased())",
                              message: "This view shows only comparable periods reported by the issuer. See the original filings for other figures.")
            originalLink
        } else if let currency = metric.unit, let basis = metric.accountingBasis {
            VStack(alignment: .leading, spacing: 0) {
                // A new metric, period kind or range is a new chart, so no selection carries over.
                ReportedHistoryChart(points: points, metricLabel: metric.label, currency: currency, basis: basis,
                                     quarterly: period == .quarterly, showsPlot: !typeSize.isAccessibilitySize,
                                     context: "\(company.cik)|\(metric.id.rawValue)|\(period.rawValue)|\(depthRaw)")
                    .id("\(company.cik)|\(metric.id.rawValue)|\(period.rawValue)|\(depthRaw)")
                if let originalRetrievedAt {
                    Text("Original 20-F retrieved \(ownerClock(originalRetrievedAt))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).padding(.bottom, 8)
                }
                if let newest = points.first, let oldest = points.last, points.count > 1 {
                    Text("\(points.count) reported periods · \(ResearchDate.display(oldest.periodEnd)) to \(ResearchDate.display(newest.periodEnd))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).padding(.bottom, 8)
                }
                Hairline()
                ForEach(points) { point in
                    if let url = URL(string: point.filingUrl) {
                        Button { selectedFiling = FilingLink(url: url) } label: {
                            pointRow(point, metric: metric, currency: currency, basis: basis)
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityHint("Opens the original SEC filing in Kea")
                        Hairline()
                    }
                }
            }
        }
    }

    private func pointRow(_ point: OwnerFinancialHistory.Point, metric: OwnerFinancialHistory.Metric,
                          currency: String, basis: String) -> some View {
        let decimal = point.decimal
        let precision = point.value.split(separator: ".").dropFirst().first?.count ?? 0
        let amount = decimal?.formatted(.number.precision(.fractionLength(precision)).locale(locale)) ?? point.value
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(ResearchDate.display(point.periodEnd)).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Text("\(point.form) · filed \(ResearchDate.display(point.filedAt))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                FinancialNumberText(text: amount, value: decimal,
                                    contextID: "financials|\(company.cik)|\(metric.id)|\(period)|\(point.periodStart)|\(point.periodEnd)|\(currency)|\(basis)")
                    .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(currency).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if !typeSize.isAccessibilitySize {
                Image(systemName: "arrow.up.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var originalLink: some View {
        VStack(alignment: .leading, spacing: 10) {
            OwnerOriginalLink(title: "Filing index on SEC EDGAR", company: company, prominent: false)
            OwnerInvestorRelationsLink(company: company)
        }
    }

    /// Loads history for the current session/company/depth. If a Long term request is rejected (HTTP 400
    /// or draft unavailable), retries at Recent depth and marks the result `recentOnly`. Results for a
    /// request that is no longer current are dropped.
    private func load(_ current: Request) async {
        guard current == request else { return }
        result = (current, .loading)
        do {
            let history: OwnerFinancialHistory
            let recentOnly: Bool
            do {
                history = try await owner.readFinancialHistory(for: current.company, depth: current.depth)
                recentOnly = false
            } catch let error as OwnerResearchError where current.depth == .extended
                && (error == .serverStatus(400) || error == .draftUnavailable) {
                history = try await owner.readFinancialHistory(for: current.company)
                recentOnly = true
            }
            guard current == request, !Task.isCancelled else { return }
            result = (current, .loaded(history, recentOnly: recentOnly))
        } catch {
            guard current == request, !Task.isCancelled, !(error is CancellationError) else { return }
            result = (current, .failed)
        }
    }
}

// MARK: - Trailing twelve months

/// Row that opens the trailing-12-month figures page for a company or listing.
struct CompanyTrailingFinancialsLink: View {
    let company: ResearchCompany
    var listing: SECListing?

    var body: some View {
        NavigationLink {
            CompanyTrailingFinancialsView(company: company, listing: listing)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Trailing 12 months").font(.kea(.headline)).foregroundStyle(Palette.ink)
                    Text("Revenue, profit and cash flow from filed results")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.kea(.footnote)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier("company.financials.trailing")
    }
}

/// Trailing-12-month revenue, profit and cash flow from filed results, loaded from the owner server.
private struct CompanyTrailingFinancialsView: View {
    let company: ResearchCompany
    let listing: SECListing?
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @State private var attempt = 0
    @State private var loaded: (session: UUID, report: SECTrailingFinancials.Report?)?
    @State private var failedSession: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                SectionHeader(title: company.name)
                if !owner.isConnected {
                    Text("Connect Kea to load the latest filed financials.").foregroundStyle(Palette.muted)
                } else if failedSession == owner.sessionID {
                    Text("Trailing financials couldn’t load.").foregroundStyle(Palette.muted)
                    Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                } else if let loaded, loaded.session == owner.sessionID {
                    if let report = loaded.report {
                        figures(report)
                    } else {
                        Text("A comparable 12-month period is unavailable from the retained filings.").foregroundStyle(Palette.muted)
                    }
                } else {
                    ProgressView("Reading stated results")
                }
                if let source = company.edgarURL {
                    SafariLinkButton(title: "Open SEC company filings", url: source, prominent: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Trailing 12 months").navigationBarTitleDisplayMode(.inline)
        .task(id: "\(owner.sessionID)|\(attempt)") {
            let session = owner.sessionID
            guard owner.isConnected else { return }
            loaded = nil
            failedSession = nil
            do {
                let receipt = try await owner.readTrailingFinancials(for: company, listing: listing)
                guard !Task.isCancelled, session == owner.sessionID else { return }
                loaded = (session, receipt?.report)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, session == owner.sessionID else { return }
                failedSession = session
            }
        }
    }

    private func figures(_ report: SECTrailingFinancials.Report) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("\(ResearchDate.display(report.periodStart)) to \(ResearchDate.display(report.periodEnd))")
                .font(.kea(.subheadline, weight: .semibold))
            Text("\(report.unit) billions · \(report.accountingBasis)")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            ForEach(report.metrics) { metric in
                if let value = metric.value {
                    LabeledContent(metric.label, value: number(value / 1_000_000_000))
                        .font(.kea(.subheadline)).monospacedDigit()
                }
            }
            if let operating = report.value(for: .operatingCashFlow), let outlays = report.value(for: .capitalExpenditure) {
                LabeledContent("Free cash flow proxy", value: number((operating - outlays) / 1_000_000_000))
                    .font(.kea(.subheadline)).monospacedDigit()
            }
            NavigationLink {
                CompanyTrailingComparisonView(company: company, report: report, session: owner.sessionID)
            } label: {
                Label("Compare trailing financials", systemImage: "chart.bar.xaxis")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("company.financials.trailing.compare")
            Hairline()
            Text(report.method == .annual ? "The latest compatible fiscal year is shown as reported." :
                    "Kea adds the current year to date to the last fiscal year and subtracts the same months from the prior year.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            DisclosureGroup("Exact figures and calculation") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(report.unit).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    ForEach(report.metrics) { metric in
                        Text(exact(metric)).font(.kea(.caption)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.vertical, 8)
            }.tint(Palette.focus)
            original(report.annualFiling, title: "Annual")
            if let interim = report.interimFiling {
                original(interim, title: "Interim")
            }
            Text("Source checked \(ownerClock(report.retrievedAt))").font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    private func number(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)).locale(locale))
    }

    private func exact(_ metric: SECTrailingFinancials.Report.Metric) -> String {
        let decimal = { (raw: String) in
            SECTrailingFinancials.Report.Metric.amount(raw)?
                .formatted(.number.precision(.fractionLength(0...8)).locale(locale)) ?? raw
        }
        if let current = metric.currentYtd, let previous = metric.priorYtd {
            return "\(metric.label)  \(decimal(metric.annual)) + \(decimal(current)) − \(decimal(previous)) = \(decimal(metric.trailing))"
        }
        return "\(metric.label)  \(decimal(metric.trailing))"
    }

    @ViewBuilder private func original(_ filing: SECTrailingFinancials.Report.Filing, title: String) -> some View {
        if let url = filing.url {
            CompactSECFilingLink(title: "\(title) Form \(filing.form) · \(ResearchDate.display(filing.filedAt))", url: url)
        }
    }
}

/// Side-by-side trailing-12-month comparison with a peer from the owner registry (different CIK only).
private struct CompanyTrailingComparisonView: View {
    let company: ResearchCompany
    let report: SECTrailingFinancials.Report
    let session: UUID
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    @State private var selection: ResearchCompany?
    @State private var loaded: (peer: ResearchCompany, report: SECTrailingFinancials.Report?)?

    private var peers: [ResearchCompany] { owner.companies.filter { $0.cik != company.cik } }
    private var isCurrent: Bool { owner.isConnected && owner.sessionID == session }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "\(company.symbol) · trailing 12 months")
                if !isCurrent {
                    Text("Reopen the company’s financials to refresh this comparison.")
                        .foregroundStyle(Palette.muted)
                } else {
                    Picker("Compare with", selection: $selection) {
                        Text("Choose a company").tag(Optional<ResearchCompany>.none)
                        ForEach(peers) { candidate in
                            Text("\(candidate.symbol) · \(candidate.name)").tag(Optional(candidate))
                        }
                    }
                    .pickerStyle(.menu).tint(Palette.focus)
                    .accessibilityIdentifier("company.financials.trailing.peer")
                    if let selection {
                        if let loaded, loaded.peer == selection {
                            if let other = loaded.report {
                                comparison(first: report, second: other, symbol: selection.symbol)
                            } else {
                                Text("No comparable filing data for \(selection.symbol).")
                                    .foregroundStyle(Palette.muted)
                            }
                        } else {
                            ProgressView("Reading \(selection.symbol) financials")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Trailing comparison").navigationBarTitleDisplayMode(.inline)
        .task(id: isCurrent ? selection : nil) {
            guard isCurrent, let candidate = selection else { return }
            let receipt = try? await owner.readTrailingFinancials(for: candidate, listing: nil)
            guard !Task.isCancelled, isCurrent, selection == candidate else { return }
            loaded = (candidate, receipt?.report)
        }
    }

    private func comparison(first: SECTrailingFinancials.Report, second: SECTrailingFinancials.Report, symbol: String) -> some View {
        let aligned = first.alignsForComparison(with: second)
        return VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Financials")
                    columnTitle(company.symbol, report: first)
                    columnTitle(symbol, report: second)
                }
                ForEach(first.metrics.filter { metric in second.value(for: metric.id) != nil }) { metric in
                    GridRow {
                        Text(metric.id.label)
                        Text(amount(metric.value))
                        Text(amount(second.value(for: metric.id)))
                    }
                    .font(.kea(.subheadline)).monospacedDigit()
                }
                if aligned, let primary = operatingMargin(first), let peer = operatingMargin(second) {
                    GridRow {
                        Text("Operating margin")
                        Text(primary)
                        Text(peer)
                    }
                    .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
                }
            }
            if !aligned {
                Text("The reporting dates, currencies or accounting bases differ.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            Hairline()
            sources(first, symbol: company.symbol)
            sources(second, symbol: symbol)
        }
    }

    private func operatingMargin(_ report: SECTrailingFinancials.Report) -> String? {
        guard let revenue = report.value(for: .revenue), revenue > 0,
              let income = report.value(for: .operatingIncome) else { return nil }
        return (income / revenue).formatted(.percent.precision(.fractionLength(1)).locale(locale))
    }

    private func columnTitle(_ symbol: String, report: SECTrailingFinancials.Report) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(symbol).font(.kea(.subheadline, weight: .semibold))
            Text(ResearchDate.display(report.periodEnd))
            Text("\(report.unit) B · \(report.accountingBasis)")
        }
        .font(.kea(.caption))
    }

    @ViewBuilder private func sources(_ report: SECTrailingFinancials.Report, symbol: String) -> some View {
        if let annual = report.annualFiling.url {
            CompactSECFilingLink(title: "\(symbol) annual filing", url: annual)
        }
        if let interim = report.interimFiling?.url {
            CompactSECFilingLink(title: "\(symbol) interim filing", url: interim)
        }
    }

    private func amount(_ value: Decimal?) -> String {
        value.map { ($0 / 1_000_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(locale)) } ?? "—"
    }
}

// MARK: - Issuer and derived-series cards

/// Apple product and services gross margin by year from the same 10-K or earnings exhibit.
private struct AppleProfitabilitySection: View {
    let periods: [AppleProfitability.Period]
    let source: URL
    let quarter: Int?
    let sourceTitle: String
    @State private var selectedYear: Int?
    @Environment(\.locale) private var locale

    var body: some View {
        if let position = periods.firstIndex(where: { $0.id == selectedYear }) ?? periods.indices.first {
            let report = periods[position]
            let earlier = periods.indices.contains(position + 1) ? periods[position + 1] : nil
            VStack(alignment: .leading, spacing: 12) {
                Text("\(quarter.map { "Q\($0)" } ?? "Fiscal year") ended \(ResearchDate.display(report.filingPeriod.periodEnd))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                if periods.count > 1 {
                    Picker("Filed period", selection: Binding(get: { report.id }, set: { selectedYear = $0 })) {
                        ForEach(periods) { Text("FY\(String($0.id))").tag($0.id) }
                    }.pickerStyle(.menu)
                }
                let share = percent(report.shareOfProfit)
                FinancialNumberText(text: share, value: report.shareOfProfit,
                                    contextID: "apple-profit|\(report.filingPeriod.periodEnd)|\(quarter ?? 0)")
                    .font(.display(.largeTitle, weight: .light))
                    .accessibilityLabel("\(share) of gross profit from Services")
                Text("Share of gross profit from Services")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                CompactSECFilingLink(title: sourceTitle, url: source)
                Hairline()
                segment("Products", current: report.products, previous: earlier?.products)
                Hairline()
                segment("Services", current: report.services, previous: earlier?.services)
            }
            .padding(.vertical, 8)
        }
    }

    private func segment(_ name: String, current: AppleProfitability.Segment, previous: AppleProfitability.Segment?) -> some View {
        let profit = (current.profit / 1_000_000_000).formatted(.number.precision(.fractionLength(2)).locale(locale))
        let margin = percent(current.margin)
        return VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.kea(.subheadline, weight: .semibold))
            Text("USD \(profit)B gross profit").font(.kea(.footnote)).monospacedDigit()
            if let previous {
                let points = (current.margin - previous.margin) * 100
                let change = points.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                (Text("\(margin) gross margin · ")
                 + Text("\(change) pp").foregroundStyle(ChangeTint.forPercent(points))
                 + Text(" YoY")).font(.kea(.footnote)).monospacedDigit()
                    .accessibilityLabel("\(margin) gross margin, \(change) percentage points year over year")
            } else {
                Text("\(margin) gross margin").font(.kea(.footnote)).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func percent(_ fraction: Decimal) -> String {
        fraction.formatted(.percent.precision(.fractionLength(1)).locale(locale))
    }
}

/// Revenue split by segment, product or region for a chosen fiscal year, with growth drivers.
struct RevenueMixSection: View {
    let report: OwnerFinancialHistory.RevenueMix
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fiscalYear: Int?

    var body: some View {
        if let period = report.periods.first(where: { $0.fiscalYear == fiscalYear }) ?? report.periods.first,
           let total = period.revenue {
            VStack(alignment: .leading, spacing: 12) {
                let prefix = report.fiscalQuarter.map { "Q\($0) ended" } ?? "Fiscal year ended"
                SectionHeader(title: report.kind.title, detail: "\(prefix) \(ResearchDate.display(period.periodEnd)) · \(report.unit)")
                if report.periods.count > 1 {
                    Picker(report.fiscalQuarter == nil ? "Revenue mix fiscal year" : "Revenue mix quarter",
                           selection: Binding(get: { period.fiscalYear }, set: { fiscalYear = $0 })) {
                        ForEach(report.periods) { year in Text(periodLabel(year.fiscalYear)).tag(year.fiscalYear) }
                    }.pickerStyle(.menu).tint(Palette.focus)
                        .accessibilityIdentifier("financials.revenueMix.year")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Consolidated revenue").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    Text(format(total)).font(.display(.title2, weight: .semibold)).monospacedDigit()
                }
                if let driver = report.largestPlatformIncrease(for: period) {
                    let group = switch report.kind {
                    case .salesPlatforms: "platform"
                    case .hpeSegments, .spotifySegments: "segment"
                    case .asmlNetSales: "category"
                    case .microsoftProducts: "product or service"
                    case .appleGeography: "region"
                    default: "end-market"
                    }
                    Text("\(driver.component.label) added \(format(driver.value)), the largest \(group) increase year over year.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                if report.kind == .marketPlatforms {
                    Text("NVIDIA’s current platform categories. Amounts are rounded to $100 million.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                if let note = report.kind.basisNote {
                    Text(note).font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("financials.revenueMix.basis")
                }
                if let source = URL(string: report.sourceUrl) {
                    CompactSECFilingLink(title: report.sourceTitle, url: source)
                }
                growthDrivers(period)
                ForEach(report.kind.components) { component in
                    if let value = period.value(component) {
                        Hairline()
                        row(component, value: value, total: total, period: period)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func periodLabel(_ fiscalYear: Int) -> String {
        if let quarter = report.fiscalQuarter { return "Q\(quarter) FY\(String(fiscalYear))" }
        return "FY\(String(fiscalYear))"
    }

    @ViewBuilder private func growthDrivers(_ period: OwnerFinancialHistory.RevenueMix.Period) -> some View {
        let changes = report.growthContributions(for: period)
        if let largest = changes.first {
            let net = changes.reduce(Decimal.zero) { $0 + $1.difference }
            let prior = report.periods.first { $0.fiscalYear == period.fiscalYear - 1 }
            let netPercent = prior?.revenue.flatMap { ChangeMagnitude.relativePercent(change: net, baseline: $0) }
            DisclosureGroup("What drove the change") {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledContent("Consolidated change") {
                        ChangeTint.amountAndRate(signedAmount(net), change: net, relativePercent: netPercent, locale: locale)
                    }
                    .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
                    Text("Compared with the same period last year")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    ForEach(changes) { row in
                        let percent = prior?.value(row.component).flatMap {
                            ChangeMagnitude.relativePercent(change: row.difference, baseline: $0)
                        }
                        let tint = ChangeTint.forAmount(row.difference, relativePercent: percent)
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(row.component.label) {
                                ChangeTint.amountAndRate(signedAmount(row.difference), change: row.difference, relativePercent: percent, locale: locale)
                            }
                            .font(.kea(.footnote)).monospacedDigit()
                            GeometryReader { geometry in
                                let fraction = NSDecimalNumber(decimal: abs(row.difference) / abs(largest.difference)).doubleValue
                                let width = geometry.size.width * fraction / 2
                                Capsule().fill(Palette.raised)
                                    .overlay {
                                        Capsule().fill(tint)
                                            .frame(width: width)
                                            .offset(x: row.difference > 0 ? width / 2 : -width / 2)
                                    }
                            }
                            .frame(height: 3)
                            .accessibilityHidden(true)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("financials.revenueContribution.\(row.id.rawValue)")
                    }
                }
                .padding(.vertical, 8)
            }
            .tint(Palette.focus)
        }
    }

    private func signedAmount(_ value: Decimal) -> String {
        let amount = format(value)
        return value > 0 ? "+" + amount : amount
    }

    private func row(_ component: OwnerFinancialHistory.RevenueMix.Component, value: Decimal, total: Decimal,
                     period: OwnerFinancialHistory.RevenueMix.Period) -> some View {
        let share = value / total
        return VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    label(component)
                    Spacer(minLength: 4)
                    reportedReadout(value, component, period)
                }
                VStack(alignment: .leading, spacing: 3) {
                    label(component)
                    reportedReadout(value, component, period)
                }
            }
            if component != .hedging {
                GeometryReader { geometry in
                    let fraction = min(1, max(0, NSDecimalNumber(decimal: share).doubleValue))
                    Capsule()
                        .fill(Palette.raised)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Palette.focus).frame(width: geometry.size.width * fraction)
                        }
                }.frame(height: 4)
                    .accessibilityHidden(true)
                    .animation(Motion.animation(Motion.select, reduceMotion: reduceMotion), value: period.fiscalYear)
                Text("\(percent(share)) of total")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            } else {
                Text("Consolidated revenue adjustment")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.leading, report.kind == .marketPlatforms && component.isDataCenterDetail ? 16 : 0)
        .accessibilityElement(children: .combine)
    }

    private func label(_ component: OwnerFinancialHistory.RevenueMix.Component) -> some View {
        Text(component.label).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            .accessibilityLabel(component.isDataCenterDetail ? "\(component.label), within Data Center" : component.label)
    }

    private func figure(_ value: Decimal, _ component: OwnerFinancialHistory.RevenueMix.Component,
                        _ period: OwnerFinancialHistory.RevenueMix.Period) -> some View {
        FinancialNumberText(text: format(value), value: value,
                            contextID: "\(report.accession)|\(period.periodEnd)|\(component.rawValue)|\(report.unit)")
            .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
    }

    @ViewBuilder private func reportedReadout(_ value: Decimal, _ component: OwnerFinancialHistory.RevenueMix.Component,
                                             _ period: OwnerFinancialHistory.RevenueMix.Period) -> some View {
        if let growth = report.growth(for: component, period: period) {
            let change = percent(growth, signed: true, fractionDigits: report.kind == .marketPlatforms ? 0 : 1)
            let delta = Text("\(change) YoY").font(.kea(.caption)).foregroundStyle(ChangeTint.forFraction(growth))
                .accessibilityLabel("\(change) year over year")
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    figure(value, component, period).fixedSize()
                    delta.fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    figure(value, component, period)
                    delta
                }
            }
        } else {
            figure(value, component, period)
        }
    }

    private func percent(_ value: Decimal, signed: Bool = false, fractionDigits: Int = 1) -> String {
        let style = Decimal.FormatStyle.Percent().precision(.fractionLength(fractionDigits)).locale(locale)
        return signed ? value.formatted(style.sign(strategy: .always(includingZero: false))) : value.formatted(style)
    }

    private func format(_ value: Decimal) -> String {
        let inBillions = abs(value) >= 1_000_000_000
        let scaled = value / (inBillions ? 1_000_000_000 : 1_000_000)
        let amount = scaled.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        return "\(amount)\(inBillions ? "B" : "M") \(report.unit)"
    }
}

/// Compact 3- and 5-year compound growth figures that open the growth reader.
struct ReportedRevenueGrowthView: View {
    let windows: [ReportedRevenueGrowth]
    let unit: String
    let basis: String

    var body: some View {
        if !windows.isEmpty {
            NavigationLink {
                ReportedRevenueGrowthReader(windows: windows, unit: unit, basis: basis)
            } label: { FinancialHistoryDetailLink(title: "Long-term revenue growth") }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("financials.revenueGrowth.open")
        }
    }
}

private struct ReportedRevenueGrowthReader: View {
    let windows: [ReportedRevenueGrowth]
    let unit: String
    let basis: String
    @Environment(\.locale) private var locale
    @State private var source: Source?

    private struct Source: Identifiable { let url: URL; var id: URL { url } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Annualized growth from two reported fiscal years · \(basis)")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                ForEach(windows) { window in
                    let formatted = window.annualRate.formatted(
                        .percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(window.years) years").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                        Text(formatted).font(.display(size: 42, weight: .light)).monospacedDigit()
                            .foregroundStyle(ChangeTint.forFraction(Decimal(window.annualRate)))
                            .accessibilityIdentifier("financials.revenueGrowth.\(window.years)")
                        if window.current.filingUrl == window.earlier.filingUrl {
                            Text(figures(window.earlier) + " → " + figures(window.current))
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                            filedValue(window.current, label: "Original \(window.current.form)")
                        } else {
                            filedValue(window.earlier, label: figures(window.earlier))
                            filedValue(window.current, label: figures(window.current))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).surface(padding: 16)
                }
            }.padding(20).readableWidth()
        }
        .overviewBackground()
        .navigationTitle("Revenue growth").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $source) { SafariView(url: $0.url).ignoresSafeArea() }
    }

    private func figures(_ point: OwnerFinancialHistory.Point) -> String {
        let amount = point.decimal?.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)) ?? point.value
        return "\(ResearchDate.display(point.periodEnd)) · \(unit) \(amount)"
    }

    @ViewBuilder private func filedValue(_ point: OwnerFinancialHistory.Point, label: String) -> some View {
        if let url = URL(string: point.filingUrl) {
            Button { source = Source(url: url) } label: {
                Label(label, systemImage: "arrow.up.right")
                    .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Palette.focus)
            .accessibilityHint("Opens the original SEC filing")
        }
    }
}

/// Gross/operating/net margin summary that opens `ReportedMarginReader`.
struct ReportedMarginTrend: View {
    let series: [ReportedMarginSeries]
    let quarterly: Bool

    var body: some View {
        if !series.isEmpty {
            NavigationLink {
                ReportedMarginReader(series: series, quarterly: quarterly)
            } label: { FinancialHistoryDetailLink(title: "Profit margins") }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("financials.marginTrend")
        }
    }
}

private struct FinancialHistoryDetailLink: View {
    let title: String

    var body: some View {
        HStack {
            Text(title).font(.kea(.subheadline, weight: .semibold))
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold))
                .foregroundStyle(Palette.muted).accessibilityHidden(true)
        }.frame(minHeight: 44).contentShape(Rectangle())
    }
}

private struct ReportedMarginReader: View {
    let series: [ReportedMarginSeries]
    let quarterly: Bool
    @Environment(\.locale) private var locale
    @State private var selectedKind: ReportedMarginSeries.Kind = .operating
    @State private var periodEnd: String?
    @State private var scrubDate: Date?
    @State private var source: Source?

    private struct Source: Identifiable { let url: URL; var id: URL { url } }
    private struct Bar: Identifiable {
        let point: ReportedMarginSeries.Point
        let date: Date
        let ratio: Double
        var id: String { point.id }
    }

    var body: some View {
        ScrollView {
            if let active = series.first(where: { $0.kind == selectedKind }) ?? series.first,
               let point = active.points.first(where: { $0.id == periodEnd }) ?? active.points.first {
                    detail(active, point: point)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20).readableWidth()
            }
        }
        .overviewBackground()
        .navigationTitle("Profit margins").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $source) { SafariView(url: $0.url).ignoresSafeArea() }
    }

    private func detail(_ active: ReportedMarginSeries, point: ReportedMarginSeries.Point) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if series.count > 1 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { metricButtons(selected: active.kind) }
                    VStack(alignment: .leading, spacing: 4) { metricButtons(selected: active.kind) }
                }
            } else {
                Text(active.kind.rawValue).font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
            }
            FinancialNumberText(text: point.rate.formatted(.percent.precision(.fractionLength(1...2)).locale(locale)),
                                value: point.rate, contextID: active.kind.rawValue)
                .font(.display(size: 37, weight: .light))
                .accessibilityIdentifier("financials.marginValue")
            chart(active, selected: point)
            if active.points.count > 1 {
                let index = active.points.firstIndex { $0.id == point.id } ?? 0
                HStack(spacing: 3) {
                    movePeriod(active.points, to: index + 1, title: "Earlier fiscal period", icon: "chevron.left")
                    Picker("Fiscal period", selection: Binding(get: { point.id }, set: { periodEnd = $0 })) {
                        ForEach(active.points) { item in Text(ResearchDate.display(item.id)).tag(item.id) }
                    }
                    .pickerStyle(.menu).tint(Palette.focus)
                    .accessibilityIdentifier("financials.marginPeriod")
                    movePeriod(active.points, to: index - 1, title: "Later fiscal period", icon: "chevron.right")
                }
            }
            Text("\(ResearchDate.display(point.revenue.periodStart)) – \(ResearchDate.display(point.id)) · \(active.basis)")
                .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            if let revenue = point.revenue.decimal {
                Text("\(active.kind.metric.label) \(amount(point.income, unit: active.unit)) ÷ revenue \(amount(revenue, unit: active.unit))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("financials.marginInputs")
            }
            if let url = URL(string: point.revenue.filingUrl) {
                Button { source = Source(url: url) } label: {
                    Label("Original \(point.revenue.form)", systemImage: "arrow.up.right")
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Palette.focus)
                .accessibilityIdentifier("financials.marginSource")
            }
        }
    }

    private func metricButtons(selected: ReportedMarginSeries.Kind) -> some View {
        ForEach(series) { item in
            FilterChip(title: item.kind.shortLabel, isSelected: item.kind == selected) { selectedKind = item.kind }
                .accessibilityLabel(item.kind.rawValue)
        }
    }

    private func movePeriod(_ points: [ReportedMarginSeries.Point], to index: Int, title: String, icon: String) -> some View {
        Button {
            guard points.indices.contains(index) else { return }
            periodEnd = points[index].id
        } label: {
            Image(systemName: icon).font(.kea(.footnote, weight: .semibold)).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(points.indices.contains(index) ? Palette.focus : Palette.faint)
        .accessibilityLabel(title)
        .disabled(!points.indices.contains(index))
    }

    @ViewBuilder private func chart(_ active: ReportedMarginSeries, selected: ReportedMarginSeries.Point) -> some View {
        let bars = active.points.reversed().compactMap { point -> Bar? in
            guard let date = OwnerFinancialHistory.calendarDay(point.id) else { return nil }
            let ratio = NSDecimalNumber(decimal: point.rate).doubleValue
            return ratio.isFinite ? Bar(point: point, date: date, ratio: ratio) : nil
        }
        if bars.count > 1, bars.contains(where: { $0.ratio != 0 }) {
            let dateFormat = Date.FormatStyle(locale: locale, timeZone: TimeZone(secondsFromGMT: 0)!)
            Chart(bars) { bar in
                BarMark(x: .value("Fiscal period ended", bar.date), y: .value(active.kind.rawValue, bar.ratio),
                        width: .fixed(bars.count > 12 ? 7 : 14))
                    .foregroundStyle(bar.id == selected.id ? Palette.accent : Palette.focus.opacity(0.56))
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Palette.hairline)
                    AxisValueLabel(format: quarterly ? dateFormat.month(.abbreviated).year(.twoDigits) : dateFormat.year())
                        .foregroundStyle(Palette.muted)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                    AxisGridLine().foregroundStyle(Palette.hairline)
                    AxisValueLabel {
                        if let ratio = mark.as(Double.self) { Text(ratio.formatted(.percent.precision(.fractionLength(0)).locale(locale))) }
                    }.foregroundStyle(Palette.muted)
                }
            }
            .chartXSelection(value: $scrubDate)
            .onChange(of: scrubDate) { _, next in
                guard let next else { return }
                periodEnd = bars.min { abs($0.date.timeIntervalSince(next)) < abs($1.date.timeIntervalSince(next)) }?.id
            }
            .frame(height: 117).accessibilityHidden(true)
        }
    }

    private func amount(_ value: Decimal, unit: String) -> String {
        "\(unit) \(value.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))"
    }
}

// MARK: - Charts

/// The main metric chart with tap/scrub period selection (`keaChartDateSelection`).
private struct ReportedHistoryChart: View {
    @Environment(\.locale) private var locale
    @State private var scrubDate: Date?
    @State private var selectedPeriod: String?
    let points: [OwnerFinancialHistory.Point]
    let metricLabel: String
    let currency: String
    let basis: String
    let quarterly: Bool
    var showsPlot = true
    let context: String

    private var selected: OwnerFinancialHistory.Point? {
        points.first { $0.periodEnd == selectedPeriod } ?? points.first
    }

    var body: some View {
        if let selected {
            VStack(alignment: .leading, spacing: 12) {
                readout(selected)
                if points.count > 1 { periodChips(selected) }
                if showsPlot { plot(selected) }
            }
            .padding(.bottom, 12)
        }
    }

    /// Robinhood-style readout: what was reported for the selected period, how it compares, and where it was filed.
    private func readout(_ point: OwnerFinancialHistory.Point) -> some View {
        let change = OwnerFinancialHistory.Metric.yearOverYear(for: point, in: points)
        let amount = point.decimal.map { value in
            let scale = StatementPresentation.scale(for: [value])
            let suffix = scale == .billions ? "B" : scale == .millions ? "M" : ""
            return "\(currency) \(StatementPresentation.amount(value, scale: scale, exact: false, locale: locale))\(suffix)"
        } ?? "\(currency) \(point.value)"
        let figure = FinancialNumberText(text: amount, value: point.decimal, contextID: "\(context)|\(point.periodStart)|\(point.periodEnd)")
            .font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("financials.chartAmount")
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(metricLabel) · \(StatementPresentation.periodTitle(start: point.periodStart, end: point.periodEnd))")
                .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("financials.chartPeriodTitle")
            if let change {
                let badge = ReportedPeriodChange(current: point, prior: change.prior, percent: change.percent, unit: currency)
                    .accessibilityIdentifier("financials.chartChange")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        figure.fixedSize()
                        badge
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        figure
                        badge
                    }
                }
                Text("vs \(StatementPresentation.comparedTitle(start: change.prior.periodStart, end: change.prior.periodEnd))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            } else {
                figure
                Text("No verified year-over-year comparison for this period")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("financials.chartChange")
            }
            Text("\(basis) · Form \(point.form) filed \(ResearchDate.display(point.filedAt))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let source = URL(string: point.filingUrl) {
                CompactSECFilingLink(title: "Original Form \(point.form)", url: source)
                    .accessibilityIdentifier("financials.chartSource")
            }
        }
    }

    /// One chip per reported period, newest first: the keyboard and VoiceOver way to choose a period.
    private func periodChips(_ current: OwnerFinancialHistory.Point) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(points) { point in
                        let isOn = point.periodEnd == current.periodEnd
                        Button { selectedPeriod = point.periodEnd } label: {
                            Text(StatementPresentation.chip(point.periodEnd))
                                .font(.mono(.footnote, weight: isOn ? .semibold : .regular))
                                .foregroundStyle(isOn ? Palette.ink : Palette.muted)
                                .padding(.horizontal, 12).frame(minHeight: 36)
                                .background(isOn ? Palette.focus.opacity(0.16) : Palette.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(isOn ? Palette.focus.opacity(0.6) : Palette.hairline, lineWidth: 1))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(point.periodEnd)
                        .accessibilityLabel(StatementPresentation.periodTitle(start: point.periodStart, end: point.periodEnd))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("financials.chartPeriod.\(point.periodEnd)")
                    }
                }
            }
            .scrollClipDisabled()
            .onChange(of: current.periodEnd) { _, end in proxy.scrollTo(end) }
            .accessibilityIdentifier("financials.chartPeriod")
        }
    }

    /// The existing understated bars: elapsed calendar time (gaps stay gaps), zero baseline for
    /// negative figures, the selected period highlighted. Scrubbing selects the nearest period.
    @ViewBuilder private func plot(_ current: OwnerFinancialHistory.Point) -> some View {
        let samples = points.reversed().compactMap(ReportedHistoryBar.init)
        if samples.count >= 2, let first = samples.first, let last = samples.last,
           samples.contains(where: { $0.amount != 0 }) {
            let tickCount = min(quarterly ? 3 : 4, samples.count)
            let ticks = (0..<tickCount).map { samples[$0 * (samples.count - 1) / (tickCount - 1)].date }
            let dateFormat = Date.FormatStyle(locale: locale, timeZone: TimeZone(secondsFromGMT: 0)!)
            let minimum = min(0, samples.map(\.amount).min() ?? 0)
            let maximum = max(0, samples.map(\.amount).max() ?? 0)
            let margin = last.date.timeIntervalSince(first.date) * 0.06
            Chart(samples) { sample in
                BarMark(x: .value("Fiscal period ended", sample.date),
                        y: .value("\(metricLabel) in \(currency)", sample.amount),
                        width: .fixed(samples.count > 12 ? 8 : 16))
                    .foregroundStyle(sample.point.periodEnd == current.periodEnd ? Palette.accent : Palette.focus.opacity(0.62))
            }
            .chartXScale(domain: first.date.addingTimeInterval(-margin)...last.date.addingTimeInterval(margin))
            .chartYScale(domain: minimum...maximum)
            .chartXAxis(.hidden)
            .chartOverlay { chart in
                GeometryReader { geometry in
                    if let plot = chart.plotFrame {
                        let bounds = geometry[plot]
                        ForEach(ticks, id: \.self) { date in
                            if let x = chart.position(forX: date) {
                                Text(date, format: quarterly ? dateFormat.month(.abbreviated).year(.twoDigits) : dateFormat.year())
                                    .font(.kea(.caption2)).foregroundStyle(Palette.muted).fixedSize()
                                    .position(x: bounds.minX + x, y: bounds.maxY + 11)
                            }
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Palette.hairline)
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(amount, format: .number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
                        }
                    }
                    .foregroundStyle(Palette.muted)
                }
            }
            .chartXSelection(value: $scrubDate)
            .onChange(of: scrubDate) { _, date in
                guard let date else { return }
                selectedPeriod = samples.min {
                    abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                }?.point.periodEnd
            }
            .frame(height: 124)
            .padding(.bottom, 25)
            // The chips and the readout carry the same selection for VoiceOver and the keyboard.
            .accessibilityHidden(true)
        }
    }

    private struct ReportedHistoryBar: Identifiable {
        let date: Date
        let amount: Double
        let point: OwnerFinancialHistory.Point
        var id: Date { date }

        init?(_ point: OwnerFinancialHistory.Point) {
            guard let date = OwnerFilingCheckValidator.timestamp(point.periodEnd, dateAllowed: true),
                  let decimal = point.decimal else { return nil }
            let amount = NSDecimalNumber(decimal: decimal).doubleValue
            guard amount.isFinite else { return nil }
            self.date = date
            self.amount = amount
            self.point = point
        }
    }

}

// MARK: - TSM and ANT filed reports

/// TSMC's latest filed quarter (`owner/v1/quarter-report`), or the bundled report when given.
private struct OwnerTSMFiledQuarterView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    var included: OwnerTSMQuarterReport? = nil

    private enum Phase { case loading, loaded(OwnerTSMQuarterReport), failed }
    @State private var phase = Phase.loading
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Filed quarterly revenue", detail: "TSMC’s consolidated interim reports filed with the SEC.")
            switch included.map(Phase.loaded) ?? phase {
            case .loading:
                ProgressView("Checking the filed report").tint(Palette.accent).foregroundStyle(Palette.muted)
            case .failed:
                SectionStatusView(status: .unavailable, title: "Filed quarter couldn’t load",
                                  message: "Retry the SEC report or open TSM’s investor site.")
                Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
            case .loaded(let value):
                if let report = value.report {
                    OwnerReportedRevenueCard(accession: report.accession, currency: report.currency, basis: report.accountingBasis,
                                             filedAt: report.filedAt, current: report.current, prior: report.prior,
                                             periodLabel: "Three months to", sourceTitle: "Open the consolidated report", sourceURL: report.exhibitUrl)
                    if let eps = report.verifiedDilutedEPS { TSMFiledEPSComparison(eps: eps) }
                    let points = value.historyPoints()
                    if points.count > 2 {
                        quarterHistory(points, latest: report)
                    }
                } else {
                    SectionStatusView(status: .empty, title: "No supported filed quarter",
                                      message: "TSM’s investor site has its published financial reports.")
                }
            }
            if let company = owner.ownerCompany("TSM") { OwnerInvestorRelationsLink(company: company) }
        }
        .task(id: attempt) {
            guard included == nil else { return }
            phase = .loading
            do {
                let value = try await owner.readTSMQuarterReport()
                guard !Task.isCancelled else { return }
                phase = .loaded(value)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed
            }
        }
    }

    private func quarterHistory(_ points: [OwnerFinancialHistory.Point], latest: OwnerTSMQuarterReport.Report) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Quarterly revenue history", detail: "TWD · Taiwan-endorsed IAS 34")
            ReportedHistoryChart(points: points, metricLabel: "Revenue", currency: "TWD", basis: "Taiwan-endorsed IAS 34",
                                 quarterly: true, showsPlot: !typeSize.isAccessibilitySize, context: "tsm|quarters")
            ForEach(points.filter { $0.periodEnd != latest.current.periodEnd && $0.periodEnd != latest.prior.periodEnd }) { point in
                if let url = URL(string: point.filingUrl), let amount = point.decimal {
                    let value = amount.formatted(.number.locale(locale))
                    SafariLinkButton(title: "\(ResearchDate.display(point.periodEnd)) · \(value) TWD", url: url, prominent: false)
                        .accessibilityHint("Opens the SEC report for this quarter")
                }
            }
        }
    }
}

/// TSM diluted EPS for the current quarter against the year-earlier quarter from the same exhibit.
struct TSMFiledEPSComparison: View {
    let eps: OwnerFilingWatch.VerifiedEPS
    @Environment(\.locale) private var locale

    var body: some View {
        let amount = eps.current.amount.formatted(.number.precision(.fractionLength(2)).locale(locale))
        let prior = eps.prior.amount.formatted(.number.precision(.fractionLength(2)).locale(locale))
        VStack(alignment: .leading, spacing: 3) {
            Text("Diluted EPS · TWD per ordinary share").font(.kea(.caption)).foregroundStyle(Palette.muted)
            FinancialNumberText(text: amount, value: eps.current.amount, contextID: eps.exhibit.absoluteString + "|" + eps.current.end)
                .font(.kea(.headline)).monospacedDigit()
            Text("\(prior) for the quarter ended \(ResearchDate.display(eps.prior.end))")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

// BEGIN FOUNDATION ANT QUARTERS
/// Anthropic's seven validated prospectus quarters for reading one at a time: dates, the same quarter a year
/// earlier when the filing has it, and signed changes. Values are the filing's own USD amounts; nothing is derived
/// beyond a difference of two reported values.
struct ANTQuarterReading {
    struct Line: Identifiable, Equatable {
        enum Kind: String { case revenue, operating, net, fairValue }
        let kind: Kind
        let title: String
        let value: Int64
        let prior: Int64?
        var change: Int64? { prior.map { value - $0 } }
        var id: Kind { kind }
    }

    let quarters: [OwnerProspectusFinancials.Quarter]

    init?(_ financials: OwnerProspectusFinancials?) {
        guard let report = financials?.report, !report.quarterly.isEmpty else { return nil }
        quarters = report.quarterly
    }

    /// The latest reported quarter leads.
    var latest: OwnerProspectusFinancials.Quarter { quarters[quarters.count - 1] }

    func quarter(_ id: String?) -> OwnerProspectusFinancials.Quarter { quarters.first { $0.id == id } ?? latest }

    /// "Q3 2026" from the calendar quarter of the period end.
    static func label(_ quarter: OwnerProspectusFinancials.Quarter) -> String {
        let parts = quarter.periodEnd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return quarter.periodEnd }
        return "Q\((parts[1] - 1) / 3 + 1) \(parts[0])"
    }

    /// The same quarter one year earlier, only when this filing reports it.
    func priorYear(of quarter: OwnerProspectusFinancials.Quarter) -> OwnerProspectusFinancials.Quarter? {
        quarter.priorYear(in: quarters)
    }

    /// Reported operating results, then the financing revaluation kept apart from them.
    func lines(for quarter: OwnerProspectusFinancials.Quarter) -> (results: [Line], financing: Line)? {
        typealias Q = OwnerProspectusFinancials.Quarter
        let prior = priorYear(of: quarter)
        func line(_ kind: Line.Kind, _ title: String, _ value: (Q) -> String) -> Line? {
            guard let current = Q.dollars(value(quarter)) else { return nil }
            return Line(kind: kind, title: title, value: current, prior: prior.flatMap { Q.dollars(value($0)) })
        }
        guard let revenue = line(.revenue, "Revenue", \.revenue),
              let operating = line(.operating, "Operating income (loss)", \.operatingIncome),
              let net = line(.net, "Net income (loss)", \.netIncome),
              let fair = line(.fairValue, "Change in fair value of convertible notes, derivative liabilities and SAFEs", \.convertibleFairValueChange)
        else { return nil }
        return ([revenue, operating, net], fair)
    }

    /// "$16.956B", "-$567M": USD as filed, in billions or millions.
    static func usd(_ dollars: Int64, signed: Bool = false) -> String {
        let magnitude = Decimal(dollars.magnitude)
        let billions = magnitude >= 1_000_000_000
        let scaled = magnitude / (billions ? 1_000_000_000 : 1_000_000)
        let digits = scaled.formatted(.number.precision(.fractionLength(0...3)).locale(Locale(identifier: "en_US_POSIX")).grouping(.never))
        let sign = dollars < 0 ? "-" : signed && dollars > 0 ? "+" : ""
        return "\(sign)$\(digits)\(billions ? "B" : "M")"
    }
}
// END FOUNDATION ANT QUARTERS

/// Anthropic Company → Financials: the prospectus’s unaudited quarters, latest first.
private struct OwnerANTQuarterlyView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale
    var included: OwnerProspectusFinancials? = nil
    var refreshFromPrivate = false
    private enum Phase { case loading, loaded(OwnerProspectusFinancials?), failed }
    @State private var phase = Phase.loading
    @State private var attempt = 0
    @State private var selected: String?

    var body: some View {
        Group {
            if case .loaded(let financials) = phase, let reading = ANTQuarterReading(financials), let report = financials?.report {
                content(reading, report: report)
            } else if let included, let reading = ANTQuarterReading(included), let report = included.report {
                if refreshFromPrivate { IncludedSECSourceLabel(retrievedAt: report.retrievedAt) }
                content(reading, report: report)
                if case .failed = phase {
                    Button("Refresh quarterly figures") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                }
            } else if case .loading = phase {
                ProgressView("Opening quarterly figures").tint(Palette.accent).foregroundStyle(Palette.muted)
            } else if case .failed = phase {
                SectionStatusView(status: .unavailable, title: "Quarterly figures couldn’t load",
                                  message: "The audited annual revenue below is still available.")
                Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .task(id: attempt) {
            guard refreshFromPrivate else { return }
            phase = .loading
            do {
                let value = try await owner.readANTQuarterlyProspectus()
                guard !Task.isCancelled else { return }
                phase = .loaded(value)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed
            }
        }
    }

    @ViewBuilder private func content(_ reading: ANTQuarterReading, report: OwnerProspectusFinancials.Report) -> some View {
        let quarter = reading.quarter(selected)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Quarterly results", detail: "Unaudited · consolidated · US GAAP · USD")
            Chart(reading.quarters) { item in
                BarMark(x: .value("Quarter", ANTQuarterReading.label(item)),
                        y: .value("Revenue (USD billions)", Double(OwnerProspectusFinancials.Quarter.dollars(item.revenue) ?? 0) / 1_000_000_000))
                    .foregroundStyle(item.id == quarter.id ? Palette.focus : Palette.focus.opacity(0.3))
            }
            .chartXSelection(value: Binding(get: { ANTQuarterReading.label(quarter) }, set: { label in
                if let label, let match = reading.quarters.first(where: { ANTQuarterReading.label($0) == label }) { selected = match.id }
            }))
            .chartYAxisLabel("Revenue, USD billions")
            .frame(height: 160)
            .accessibilityLabel("Quarterly revenue, \(reading.quarters.count) quarters")
            .accessibilityIdentifier("financials.ant.revenueChart")
            Picker("Quarter", selection: Binding(get: { quarter.id }, set: { selected = $0 })) {
                ForEach(reading.quarters.reversed()) { Text(ANTQuarterReading.label($0)).tag($0.id) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("financials.ant.quarter")
            Text("\(ANTQuarterReading.label(quarter)) · \(ResearchDate.display(quarter.periodStart)) to \(ResearchDate.display(quarter.periodEnd))")
                .font(.kea(.subheadline, weight: .semibold))
            if let lines = reading.lines(for: quarter) {
                let prior = reading.priorYear(of: quarter)
                ForEach(lines.results) { line in lineView(line, quarter: quarter, prior: prior) }
                if prior == nil {
                    Text("This filing has no same quarter a year earlier to compare.").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                Hairline()
                Text("Financing revaluation, separate from operating results").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                lineView(lines.financing, quarter: quarter, prior: prior)
            }
            Text("From the final prospectus filed \(ResearchDate.display(report.filedAt)) · unaudited quarterly figures, consolidated, USD")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let url = URL(string: report.originalUrl) {
                SafariLinkButton(title: "Open the original prospectus", url: url, prominent: false)
            }
        }
        .surface(padding: 14)
    }

    private func lineView(_ line: ANTQuarterReading.Line, quarter: OwnerProspectusFinancials.Quarter,
                          prior: OwnerProspectusFinancials.Quarter?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.title).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            FinancialNumberText(text: ANTQuarterReading.usd(line.value), value: Decimal(line.value),
                                contextID: "ant-quarter|\(quarter.periodEnd)|\(line.kind.rawValue)")
                .font(.kea(.headline)).monospacedDigit().foregroundStyle(Palette.ink)
            if let change = line.change, let priorValue = line.prior, let prior {
                let amount = Decimal(change)
                let relative = ChangeMagnitude.relativePercent(change: amount, baseline: Decimal(priorValue))
                (ChangeTint.amountAndRate(ANTQuarterReading.usd(change, signed: true), change: amount, relativePercent: relative, locale: locale)
                 + Text(" vs \(ANTQuarterReading.label(prior)) (\(ANTQuarterReading.usd(priorValue)))").foregroundStyle(Palette.muted))
                    .font(.kea(.caption)).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Anthropic's filed annual figures (`owner/v1/annual-report`).
private struct OwnerANTFiledAnnualView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    private enum Phase { case loading, loaded(OwnerANTAnnualReport), failed }
    @State private var phase = Phase.loading
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Audited annual revenue", detail: "Anthropic’s final SEC prospectus reports these figures in USD millions.")
            switch phase {
            case .loading:
                ProgressView("Opening prospectus figures").tint(Palette.accent).foregroundStyle(Palette.muted)
            case .failed:
                SectionStatusView(status: .unavailable, title: "Prospectus figures couldn’t load",
                                  message: "Retry the figures or open Anthropic’s investor site.")
                Button("Try again") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
            case .loaded(let value):
                if let report = value.report {
                    OwnerReportedRevenueCard(accession: report.accession, currency: report.currency, basis: report.accountingBasis,
                                             filedAt: report.filedAt, current: report.current, prior: report.prior,
                                             periodLabel: "Fiscal year to", sourceTitle: "Open the final prospectus", sourceURL: report.originalUrl)
                } else {
                    SectionStatusView(status: .empty, title: "Prospectus figures unavailable",
                                      message: "Open Anthropic’s investor site for its originals.")
                }
            }
        }
        .task(id: attempt) {
            phase = .loading
            do {
                let value = try await owner.readANTAnnualReport()
                guard !Task.isCancelled else { return }
                phase = .loaded(value)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed
            }
        }
    }
}

/// A single filed revenue period compared with its prior period, with the accession it came from.
private struct OwnerReportedRevenueCard: View {
    @Environment(\.locale) private var locale
    let accession: String
    let currency: String
    let basis: String
    let filedAt: String
    let current: OwnerReportedRevenuePeriod
    let prior: OwnerReportedRevenuePeriod
    let periodLabel: String
    let sourceTitle: String
    let sourceURL: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let change = current.change(from: prior) {
                let percent = change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                FinancialNumberText(text: "\(percent) YoY", value: change,
                                    contextID: "filed-revenue|\(accession)|\(current.periodEnd)|yoy")
                    .font(.display(.title2, weight: .semibold)).foregroundStyle(ChangeTint.forFraction(change))
                    .accessibilityLabel(Text("\(percent) year over year"))
            }
            Text("\(currency) · \(basis)")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            Hairline()
            amount(current)
            amount(prior)
            Text("Filed \(ResearchDate.display(filedAt))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let url = URL(string: sourceURL) {
                SafariLinkButton(title: sourceTitle, url: url, prominent: false)
            }
        }
        .surface(padding: 14)
    }

    private func amount(_ period: OwnerReportedRevenuePeriod) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(periodLabel) \(ResearchDate.display(period.periodEnd))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            let readable = period.amount?.formatted(.number.precision(.fractionLength(0)).locale(locale)) ?? period.value
            FinancialNumberText(text: readable, value: period.amount, contextID: "filed-revenue|\(accession)|\(period.periodEnd)|\(currency)")
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                .accessibilityLabel(Text("\(readable) \(currency)"))
        }
        .accessibilityElement(children: .combine)
    }
}
