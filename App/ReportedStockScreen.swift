import SwiftUI

// BEGIN FOUNDATION SCREEN RESULT PRESENTATION
/// Wording for one ranked result and the screen's source. Labels only: no figure is computed.
enum ScreenResultPresentation {
    enum Source: String {
        case included, connected, previous
    }

    /// Names what the date is: a standalone quarter, a fiscal year, or a balance-sheet date.
    static func dateLine(metric: ReportedScreenMetric, period: ReportedScreenPeriod,
                         periodEnd: String, basis: String, unit: String) -> String {
        let kind = metric == .liabilitiesToAssets ? "As of" : (period == .annual ? "Fiscal year ended" : "Quarter ended")
        return "\(kind) \(ResearchDate.display(periodEnd)) · \(basis) · \(unit)"
    }

    /// The included archive and a connected read are always named apart.
    static func sourceLabel(_ source: Source, asOf: String) -> String {
        let day = ResearchDate.display(String(asOf.prefix(10)))
        switch source {
        case .included: return "Included SEC screen · \(day)"
        case .connected: return "Connected SEC archive · as of \(day)"
        case .previous: return "Last verified SEC screen · as of \(day)"
        }
    }

    static func filingContext(_ row: ReportedStockScreenReceipt.Result, metric: ReportedScreenMetric) -> String? {
        guard row.listing.cik == "0001050446", row.accession == "0001050446-26-000060",
              metric == .operatingMargin || metric == .operatingMarginChange || metric == .netMargin else { return nil }
        return "Reported income includes gains from changes in the value of Bitcoin holdings."
    }

    /// Why a result can't join the comparison, said on the row instead of a silent disabled state.
    static func comparisonNote(symbol: String, cik: String, id: String, chosen: [(id: String, cik: String, symbol: String)],
                               hasFigures: Bool, period: ReportedScreenPeriod) -> String? {
        guard !chosen.contains(where: { $0.id == id }) else { return nil }
        if !hasFigures { return "No included \(period.label.lowercased()) figures to compare" }
        if let same = chosen.first(where: { $0.cik == cik }) { return "Same issuer as \(same.symbol)" }
        return nil
    }

    static func chosenLine(count: Int, period: ReportedScreenPeriod) -> String {
        count == 0 ? "Choose two stocks with \(period.label.lowercased()) figures."
            : "\(count) of 2 chosen · \(period.label.lowercased()) figures"
    }
}

/// Only validated results from the current connection, tied to the exact screen that produced them.
struct ScreenResultHistory {
    struct Selection: Equatable {
        let metric: ReportedScreenMetric
        let period: ReportedScreenPeriod
        let criteria: ReportedScreenCriteria?
        let industry: String?

        func matches(_ receipt: ReportedStockScreenReceipt) -> Bool {
            receipt.metric == metric && receipt.period == period && receipt.criteria == criteria && receipt.industryCode == industry
        }
    }

    private var session: UUID?
    private var results: [ReportedStockScreenReceipt] = []

    mutating func selectSession(_ session: UUID) {
        guard self.session != session else { return }
        self.session = session
        results.removeAll()
    }

    func receipt(for selection: Selection, in session: UUID) -> ReportedStockScreenReceipt? {
        guard self.session == session else { return nil }
        return results.last(where: selection.matches)
    }

    mutating func record(_ receipt: ReportedStockScreenReceipt, for selection: Selection, in session: UUID) -> Bool {
        guard selection.matches(receipt), let newDate = OwnerFilingCheckValidator.timestamp(receipt.asOf) else { return false }
        if let old = self.receipt(for: selection, in: session),
           let oldDate = OwnerFilingCheckValidator.timestamp(old.asOf), oldDate > newDate { return false }
        selectSession(session)
        results.removeAll(where: selection.matches)
        results.append(receipt)
        if results.count > 6 { results.removeFirst() }
        return true
    }
}

/// The screener's named presets, shared by its Presets menu and the Companies screen cards.
enum ReportedScreenPreset: String, CaseIterable, Identifiable {
    case profitableGrowth = "Profitable growth"
    case expandingMargins = "Improving margins"
    case cashGeneration = "Cash generation"
    case lowerLiabilities = "Lower liabilities"

    var id: Self { self }
    var metric: ReportedScreenMetric {
        switch self {
        case .profitableGrowth: .revenueGrowth
        case .expandingMargins: .operatingMarginChange
        case .cashGeneration: .freeCashFlowMargin
        case .lowerLiabilities: .liabilitiesToAssets
        }
    }
    var period: ReportedScreenPeriod { self == .cashGeneration ? .annual : .quarterly }
    var criteria: ReportedScreenCriteria? {
        self == .profitableGrowth ? .init(minimumGrowth: 10, minimumMargin: 10) : nil
    }
    var summary: String {
        switch self {
        case .profitableGrowth: "At least 10% revenue growth and 10% operating margin"
        case .expandingMargins: "Quarterly operating margin change in percentage points"
        case .cashGeneration: "Annual free cash flow as a share of revenue"
        case .lowerLiabilities: "Total liabilities as a share of assets"
        }
    }

    /// The screener's saved settings for this preset, written where its own Presets menu writes them.
    func apply(to defaults: UserDefaults) {
        defaults.set(metric.rawValue, forKey: "reportedStockScreen.metric")
        defaults.set(period.rawValue, forKey: "reportedStockScreen.period")
        defaults.set(criteria != nil, forKey: "reportedStockScreen.filterGrowthAndMargin")
        if let criteria {
            defaults.set(criteria.minimumGrowth, forKey: "reportedStockScreen.minimumGrowth")
            defaults.set(criteria.minimumMargin, forKey: "reportedStockScreen.minimumMargin")
        }
    }

    /// The ranked figure as the screener shows it: percent, or percentage points for margin change.
    static func figureText(_ rate: Decimal, metric: ReportedScreenMetric, locale: Locale) -> String {
        if metric == .operatingMarginChange {
            return rate.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale)) + " pp"
        }
        return (rate / 100).formatted(.percent.precision(.fractionLength(1)).locale(locale))
    }

    /// The first ranked results of a receipt, in its own order.
    static func top(_ receipt: ReportedStockScreenReceipt?, count: Int = 3, locale: Locale) -> [(symbol: String, figure: String)] {
        guard let receipt else { return [] }
        return receipt.results.prefix(count).compactMap { row in
            row.signedRate.map { (row.listing.symbol, figureText($0, metric: receipt.metric, locale: locale)) }
        }
    }
}
// END FOUNDATION SCREEN RESULT PRESENTATION

struct ReportedStockScreenView: View {
    let originTab: AppTab
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @AppStorage("reportedStockScreen.metric") private var metric = ReportedScreenMetric.revenueGrowth
    @AppStorage("reportedStockScreen.period") private var period = ReportedScreenPeriod.quarterly
    @AppStorage("reportedStockScreen.filterGrowthAndMargin") private var useCriteria = false
    @AppStorage("reportedStockScreen.minimumGrowth") private var minimumGrowth = 10
    @AppStorage("reportedStockScreen.minimumMargin") private var minimumMargin = 10
    @AppStorage("reportedStockScreen.industry") private var savedIndustry = ""
    @State private var retry = 0
    @State private var shown: (request: Request, id: UUID, phase: Phase)?
    @State private var previousResults = ScreenResultHistory()
    @State private var industries: (session: UUID, value: ReportedScreenIndustries?)?
    @State private var filterSheet: FilterSheet?
    @State private var scopedIndustry: String?
    @State private var includedFiling: ReportedStockScreenReceipt.Result?
    @State private var choosingComparison = false
    @State private var comparisonListings: [SECListing] = []

    init(originTab: AppTab, startingIndustry: String? = nil) {
        self.originTab = originTab
        _scopedIndustry = State(initialValue: startingIndustry)
    }

    private struct Request: Equatable {
        let session: UUID
        let connected: Bool
        let selection: ScreenResultHistory.Selection
        let industryReady: Bool
        let retry: Int
    }

    private enum Phase {
        case checking
        case available(ReportedStockScreenReceipt)
        case unsupported
        case failed
    }

    private enum FilterSheet: String, Identifiable {
        case industry, growthAndMargin
        var id: Self { self }
    }

    private var request: Request {
        .init(session: owner.sessionID, connected: owner.isConnected,
              selection: .init(metric: metric, period: effectivePeriod, criteria: criteria, industry: industryCode.isEmpty ? nil : industryCode),
              industryReady: industryCode.isEmpty || connectedIndustries.contains { $0.code == industryCode }, retry: retry)
    }

    private var connectedIndustries: [ReportedScreenIndustries.Option] {
        guard owner.isConnected, industries?.session == owner.sessionID else { return [] }
        return industries?.value?.industries ?? []
    }

    private var industryOptions: [ReportedScreenIndustries.Option] {
        let connectedCodes = Set(connectedIndustries.map(\.code))
        return (connectedIndustries + IncludedReportedScreens.industryOptions.filter { !connectedCodes.contains($0.code) })
            .sorted { ($0.name.lowercased(), $0.code) < ($1.name.lowercased(), $1.code) }
    }

    private var industryCode: String { scopedIndustry ?? savedIndustry }
    private var selectedIndustry: ReportedScreenIndustries.Option? { industryOptions.first { $0.code == industryCode } }
    private var resolvingIndustry: Bool { owner.isConnected && !industryCode.isEmpty && industries?.session != owner.sessionID }
    private var effectivePeriod: ReportedScreenPeriod { metric.annualOnly ? .annual : period }
    private var checking: Bool {
        guard let shown, shown.request == request else { return false }
        if case .checking = shown.phase { return true }
        return false
    }
    private var criteria: ReportedScreenCriteria? {
        guard useCriteria, metric.supportsGrowthAndMargin else { return nil }
        return .init(minimumGrowth: minimumGrowth, minimumMargin: minimumMargin)
    }

    var body: some View {
        let key = request
        ScrollView {
            // Not lazy: a connected read replaces the included rows with rows of the same
            // listings, and a lazy stack kept drawing the earlier rows, so compare mode and
            // selection never appeared on connected results. At most 50 rows are shown.
            VStack(alignment: .leading, spacing: 10) {
                screenControls
                if !owner.isConnected {
                    includedResults()
                    Button("Connect for the current archive") { router.showSettings = true }.buttonStyle(SecondaryButtonStyle())
                } else if resolvingIndustry {
                    ProgressView("Checking industry coverage…")
                    previousOrIncluded(key, allowEmptyMessage: false)
                } else if !key.industryReady {
                    previousOrIncluded(key)
                } else {
                    switch shown?.request == key ? shown?.phase ?? .checking : .checking {
                    case .checking:
                        ProgressView("Checking for newer SEC reports").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        previousOrIncluded(key, allowEmptyMessage: false)
                    case .available(let receipt): results(receipt, source: .connected)
                    case .unsupported:
                        if previousResults.receipt(for: key.selection, in: key.session) == nil && includedScreen == nil {
                            SectionHeader(title: "Screen unavailable", detail: "This connection does not support the selected SEC screen.")
                            if useCriteria { Button("Clear filters") { useCriteria = false }.buttonStyle(SecondaryButtonStyle()) }
                        }
                        previousOrIncluded(key)
                    case .failed:
                        SectionHeader(title: "The SEC archive couldn’t refresh.")
                        Button("Try again") { retry += 1 }.buttonStyle(SecondaryButtonStyle())
                        previousOrIncluded(key)
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .navigationTitle("Stock screener")
        .navigationBarTitleDisplayMode(.inline)
        .canvasBackground()
        .toolbar {
            if store.mode != .demo {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if owner.isConnected {
                        Button {
                            Task { await refreshScreen() }
                        } label: {
                            Label("Refresh screen", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                        .disabled(checking)
                        .accessibilityIdentifier("screen.refresh")
                    }
                    Button(choosingComparison ? "Cancel" : "Compare") {
                        if choosingComparison { comparisonListings.removeAll() }
                        choosingComparison.toggle()
                    }
                    .accessibilityIdentifier("screen.compare.toggle")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if choosingComparison { comparisonBar }
        }
        .refreshable { await refreshScreen() }
        .task(id: owner.sessionID) { await loadIndustries(for: owner.sessionID) }
        .task(id: request) { await fetch(request) }
        .sheet(item: $filterSheet) { filter in
            switch filter {
            case .industry:
                StockScreenIndustryPicker(options: industryOptions, selectedCode: selectedIndustry?.code) { code in
                    selectIndustry(code)
                    filterSheet = nil
                }
            case .growthAndMargin:
                thresholdSheet
            }
        }
        .fullScreenCover(item: $includedFiling) { result in
            if let source = result.filing { SafariView(url: source).ignoresSafeArea() }
        }
        .onChange(of: owner.sessionID) { _, session in
            filterSheet = nil
            previousResults.selectSession(session)
        }
        .onChange(of: effectivePeriod) { _, newPeriod in
            comparisonListings.removeAll { !IncludedReportedScreens.hasFigures($0, period: newPeriod) }
        }
    }

    private var screenControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: 8) {
                Picker("Rank by", selection: $metric) {
                    ForEach(ReportedScreenMetric.allCases) { item in Text(item.label).tag(item) }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("screen.metric")

                Menu {
                    ForEach(ReportedScreenPreset.allCases) { preset in
                        Button { apply(preset) } label: {
                            Text(preset.rawValue)
                            Text(preset.summary)
                        }
                        .accessibilityIdentifier("screen.preset.\(preset.metric.rawValue)")
                    }
                } label: { screenControl("Presets", icon: "slider.horizontal.3") }
                .accessibilityIdentifier("screen.presets")
            }

            if !metric.annualOnly {
                Picker("Fiscal period", selection: $period) {
                    ForEach(ReportedScreenPeriod.allCases) { item in Text(item.label).tag(item) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("screen.period")
            }

            FlowLayout(spacing: 8) {
                if !industryOptions.isEmpty || !industryCode.isEmpty {
                    Button { filterSheet = .industry } label: {
                        let label = industryCode.isEmpty ? "All industries" : "Industry"
                        screenControl(label, icon: "line.3.horizontal.decrease", active: !industryCode.isEmpty)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(selectedIndustry?.displayName ?? industryCode)
                    .accessibilityIdentifier("screen.industry")
                }
                if metric.supportsGrowthAndMargin {
                    Button { filterSheet = .growthAndMargin } label: {
                        screenControl(useCriteria ? "2 thresholds" : "Thresholds", icon: "line.3.horizontal.decrease.circle", active: useCriteria)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(useCriteria ? "Growth and margin thresholds, 2 active" : "Growth and margin thresholds")
                    .accessibilityIdentifier("screen.thresholds")
                }
            }
        }
    }

    private func screenControl(_ title: String, icon: String, active: Bool = false) -> some View {
        Label(title, systemImage: icon)
            .font(.kea(.footnote, weight: .semibold))
            .foregroundStyle(active ? Palette.focus : Palette.ink)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(active ? Palette.focus.opacity(0.12) : Palette.surface, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    private var thresholdSheet: some View {
        NavigationStack {
            Form {
                Toggle("Filter growth and margin together", isOn: $useCriteria)
                    .accessibilityIdentifier("screen.growthAndMargin")
                if useCriteria {
                    threshold("Minimum revenue growth", value: $minimumGrowth, choices: [-25, -10, 0, 5, 10, 15, 20, 30, 50, 100])
                        .accessibilityIdentifier("screen.minimumGrowth")
                    threshold("Minimum operating margin", value: $minimumMargin, choices: [-25, -10, 0, 5, 10, 15, 20, 30, 50])
                        .accessibilityIdentifier("screen.minimumMargin")
                }
            }
            .navigationTitle("Growth and margin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { filterSheet = nil } } }
        }
        .tint(Palette.focus)
    }

    private func apply(_ preset: ReportedScreenPreset) {
        metric = preset.metric
        period = preset.period
        useCriteria = preset.criteria != nil
        if let criteria = preset.criteria {
            minimumGrowth = criteria.minimumGrowth
            minimumMargin = criteria.minimumMargin
        }
    }

    private func selectIndustry(_ code: String?) {
        if scopedIndustry == nil { savedIndustry = code ?? "" }
        else { scopedIndustry = code ?? "" }
    }

    private func threshold(_ label: String, value: Binding<Int>, choices: [Int]) -> some View {
        Picker(label, selection: value) {
            ForEach(choices, id: \.self) { level in Text("\(level)%").tag(level) }
        }
        .pickerStyle(.menu)
    }

    private var comparisonBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ScreenResultPresentation.chosenLine(count: comparisonListings.count, period: effectivePeriod))
                .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("screen.compare.chosen")
            if !comparisonListings.isEmpty {
                HStack(spacing: 8) {
                    ForEach(comparisonListings) { listing in
                        Button { toggle(listing) } label: {
                            HStack(spacing: 6) {
                                Text(listing.symbol).font(.mono(.footnote, weight: .semibold))
                                Image(systemName: "xmark").font(.kea(.caption2, weight: .bold)).accessibilityHidden(true)
                            }
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 12).frame(minHeight: 36)
                            .background(Palette.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Palette.focus.opacity(0.5), lineWidth: 1))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(listing.symbol) from comparison")
                    }
                }
            }
            Button("Compare \(effectivePeriod.label.lowercased()) figures") {
                guard canCompareSelection else { return }
                let first = comparisonListings[0], second = comparisonListings[1]
                let route: Route = effectivePeriod == .quarterly ? .includedSECQuarterlyComparisonPair(first: first, second: second)
                    : .includedSECComparisonPair(first: first, second: second)
                router.push(route, in: originTab)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canCompareSelection)
            .accessibilityIdentifier("screen.compare.open")
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.canvas)
    }

    private var canCompareSelection: Bool {
        comparisonListings.count == 2 && comparisonListings.allSatisfy { IncludedReportedScreens.hasFigures($0, period: effectivePeriod) }
    }

    private func isSelected(_ listing: SECListing) -> Bool {
        comparisonListings.contains { $0.id == listing.id }
    }

    private func canSelect(_ listing: SECListing) -> Bool {
        isSelected(listing) || (comparisonListings.count < 2 && IncludedReportedScreens.hasFigures(listing, period: effectivePeriod)
                                && !comparisonListings.contains { $0.cik == listing.cik })
    }

    private func toggle(_ listing: SECListing) {
        if let index = comparisonListings.firstIndex(where: { $0.id == listing.id }) {
            comparisonListings.remove(at: index)
        } else if canSelect(listing), let canonical = IncludedReportedScreens.listing(id: listing.id) {
            comparisonListings.append(canonical)
        }
    }

    private var includedScreen: ReportedStockScreenReceipt? {
        IncludedReportedScreens.screen(metric: metric, period: effectivePeriod, criteria: criteria,
                                       industry: industryCode.isEmpty ? nil : industryCode)
    }

    @ViewBuilder private func previousOrIncluded(_ key: Request, allowEmptyMessage: Bool = true) -> some View {
        if let receipt = previousResults.receipt(for: key.selection, in: key.session) {
            results(receipt, source: .previous)
        } else {
            includedResults(allowEmptyMessage: allowEmptyMessage)
        }
    }

    @ViewBuilder private func includedResults(allowEmptyMessage: Bool = true) -> some View {
        if let receipt = includedScreen {
            results(receipt, source: .included)
        } else if allowEmptyMessage && !industryCode.isEmpty {
            SectionHeader(title: "Industry screen unavailable", detail: "The included archive has no screen for SEC industry \(industryCode).")
            Button("Show all industries") { selectIndustry(nil) }.buttonStyle(SecondaryButtonStyle())
        } else if allowEmptyMessage {
            SectionHeader(title: "No included results for this screen", detail: "Connect to read the current SEC archive.")
        }
    }

    @ViewBuilder private func results(_ receipt: ReportedStockScreenReceipt, source: ScreenResultPresentation.Source) -> some View {
        let coverage = source == .included && receipt.industryCode != nil ? "with comparable figures" : "with recent facts"
        SectionHeader(title: metric.label,
                      detail: "\(receipt.matched) ranked · \(receipt.evaluatedListed) \(coverage) · \(receipt.archivedIssuers) in the archive")
        // Which archive these rows come from, named apart in both cases.
        Text(ScreenResultPresentation.sourceLabel(source, asOf: receipt.asOf))
            .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            .accessibilityIdentifier("screen.\(source.rawValue)Source")
        if let selectedIndustry, receipt.industryCode == selectedIndustry.code {
            Text("SEC industry \(selectedIndustry.code) · \(selectedIndustry.displayName)").font(.kea(.caption)).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("screen.industryScope")
        }
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(metric.explanation)
                Text("Periods vary by company. Latest eligible \(receipt.period == .quarterly ? "standalone quarter" : "fiscal year") ending on or after \(ResearchDate.display(receipt.oldestPeriodEnd)).")
                if receipt.consideredIssuers < receipt.archivedIssuers {
                    Text("The screen checked the \(receipt.consideredIssuers) most recently archived companies.")
                }
            }
            .font(.kea(.caption)).foregroundStyle(Palette.muted)
            .padding(.top, 6)
        } label: {
            Text("How this screen ranks").font(.kea(.footnote, weight: .medium))
        }
        .accessibilityIdentifier("screen.method")
        if receipt.results.isEmpty {
            if receipt.criteria != nil {
                Text("No companies with comparable archived figures meet both filters.").font(.kea(.subheadline))
                Button("Clear filters") { useCriteria = false }.buttonStyle(SecondaryButtonStyle())
            } else {
                Text("No recent filings supplied comparable figures for this screen.").font(.kea(.subheadline))
            }
        }
        ForEach(Array(receipt.results.enumerated()), id: \.element.id) { rank, row in
            Hairline()
            // Its own view with explicit inputs, so compare mode and selection redraw every row.
            ScreenResultRow(row: row, rank: rank + 1, metric: receipt.metric, period: receipt.period,
                            choosing: choosingComparison, selected: isSelected(row.listing), selectable: canSelect(row.listing),
                            note: choosingComparison ? comparisonNote(row.listing) : nil) {
                if choosingComparison { toggle(row.listing) } else { openResult(row, source: source) }
            }
        }
        if receipt.results.count < receipt.matched {
            Text("Showing the \(receipt.metric == .liabilitiesToAssets ? "lowest" : "highest") \(receipt.results.count) of \(receipt.matched) ranked companies.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
    }

    private func openResult(_ row: ReportedStockScreenReceipt.Result, source: ScreenResultPresentation.Source) {
        if source == .connected {
            router.push(.secListing(row.listing), in: originTab)
        } else if store.mode != .demo, let company = ResearchCompany.initial.first(where: {
            $0.symbol == row.listing.symbol && $0.cik == row.listing.cik && IncludedFinancialHistory.recent(for: $0) != nil
        }) {
            router.push(.companySection(symbol: company.symbol, section: .financials), in: originTab)
        } else if store.mode != .demo && (source == .included || IncludedReportedScreens.listing(id: row.listing.id) != nil) {
            router.push(.includedSECListing(row.listing), in: originTab)
        } else if row.filing != nil {
            includedFiling = row
        }
    }

    private func comparisonNote(_ listing: SECListing) -> String? {
        ScreenResultPresentation.comparisonNote(symbol: listing.symbol, cik: listing.cik, id: listing.id,
                                                chosen: comparisonListings.map { ($0.id, $0.cik, $0.symbol) },
                                                hasFigures: IncludedReportedScreens.hasFigures(listing, period: effectivePeriod),
                                                period: effectivePeriod)
    }

    @MainActor private func refreshScreen() async {
        let session = owner.sessionID
        await loadIndustries(for: session)
        guard owner.sessionID == session else { return }
        await fetch(request)
    }

    @MainActor private func fetch(_ key: Request) async {
        guard key.connected, key.industryReady, key == request else { return }
        let id = UUID()
        shown = (key, id, .checking)
        let selection = key.selection
        do {
            let result = try await owner.readReportedStockScreen(metric: selection.metric, period: selection.period,
                                                                 criteria: selection.criteria, industry: selection.industry)
            guard !Task.isCancelled, key == request, shown?.id == id else { return }
            if let result {
                let accepted = previousResults.record(result, for: selection, in: key.session)
                shown = (key, id, accepted ? .available(result) : .failed)
            } else {
                shown = (key, id, .unsupported)
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, key == request, shown?.id == id else { return }
            shown = (key, id, .failed)
        }
    }

    private func loadIndustries(for session: UUID) async {
        guard owner.isConnected, owner.sessionID == session else { return }
        do {
            let receipt = try await owner.readStockScreenIndustries()
            guard !Task.isCancelled, owner.sessionID == session else { return }
            if receipt != nil || industries?.session != session { industries = (session, receipt) }
        } catch {
            guard !Task.isCancelled, owner.sessionID == session, industries?.session != session else { return }
            industries = (session, nil)
        }
    }
}

/// One ranked result: rank, issuer and figure, its period, basis and unit, then the filed
/// figures and original source one disclosure away.
private struct ScreenResultRow: View {
    let row: ReportedStockScreenReceipt.Result
    let rank: Int
    let metric: ReportedScreenMetric
    let period: ReportedScreenPeriod
    let choosing: Bool
    let selected: Bool
    let selectable: Bool
    let note: String?
    let action: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var rankWidth: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: action) {
                // Rank, issuer and figure on one line; long names wrap under the ticker so
                // every figure stays in the same column. Stacked only at accessibility sizes.
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                          : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Text("\(rank)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                        .frame(minWidth: rankWidth, alignment: .leading).fixedSize()
                        .accessibilityLabel("Rank \(rank)")
                    issuer
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 12) }
                    score
                }
                .padding(.vertical, 4).padding(.horizontal, choosing ? 8 : 0)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(choosing && selected ? Palette.focus.opacity(0.1) : .clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(choosing && !selectable)
            .accessibilityAddTraits(choosing && selected ? .isSelected : [])
            .accessibilityIdentifier("screen.company.\(row.listing.id)")
            if let note {
                Label(note, systemImage: "info.circle").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .padding(.leading, rankWidth + 10)
                    .accessibilityIdentifier("screen.compare.note.\(row.listing.id)")
            }
            if let growth = row.growthRate, let margin = row.operatingMarginRate {
                let context = switch metric {
                case .revenueGrowth: "\(rateText(margin)) operating margin"
                case .operatingMargin: "\(rateText(growth)) revenue growth"
                default: "\(rateText(growth)) revenue growth · \(rateText(margin)) operating margin"
                }
                Text(context)
                    .font(.kea(.footnote)).foregroundStyle(Palette.ink).monospacedDigit()
            } else if metric == .operatingMarginChange, let revenue = row.reportedRevenue,
                      let income = row.reportedOperatingIncome, let priorRevenue = row.priorRevenue,
                      let priorIncome = row.priorOperatingIncome {
                Text("\(rateText(income / revenue * 100)) operating margin · \(rateText(priorIncome / priorRevenue * 100)) a year earlier")
                    .font(.kea(.footnote)).foregroundStyle(Palette.ink).monospacedDigit()
            }
            if let filingContext = ScreenResultPresentation.filingContext(row, metric: metric) {
                Text(filingContext).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("screen.filingContext.\(row.listing.id)")
            }
            Text(ScreenResultPresentation.dateLine(metric: metric, period: period,
                                                   periodEnd: row.periodEnd, basis: row.basis, unit: row.unit))
                .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    if metric == .liabilitiesToAssets {
                        figure("Total liabilities", row.totalLiabilities, unit: row.unit)
                        figure("Total assets", row.totalAssets, unit: row.unit)
                    } else {
                        figure(row.revenueLabel, row.reportedRevenue, unit: row.unit)
                        figure("Operating income", row.reportedOperatingIncome, unit: row.unit)
                        figure("Gross profit", row.grossProfit, unit: row.unit)
                        figure("Net income", row.netIncome, unit: row.unit)
                    }
                    if let before = row.previousEnd {
                        figure("\(row.revenueLabel) through \(ResearchDate.display(before))", row.priorRevenue, unit: row.unit)
                        figure("Operating income through \(ResearchDate.display(before))", row.priorOperatingIncome, unit: row.unit)
                    }
                    if row.reportedOperatingCashFlow != nil {
                        figure("Operating cash flow", row.reportedOperatingCashFlow, unit: row.unit)
                        figure("Property and equipment purchases", row.reportedCapitalExpenditure, unit: row.unit)
                        figure("Free cash flow proxy", row.reportedFreeCashFlow, unit: row.unit)
                    }
                    let statementDate = ResearchDate.display(row.periodEnd)
                    let covered = metric == .liabilitiesToAssets ? "As of \(statementDate)"
                        : "\(ResearchDate.display(row.periodStart)) to \(statementDate)"
                    Text("\(covered) · Filed \(ResearchDate.display(row.filedAt))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                    if let source = row.filing {
                        CompactSECFilingLink(title: "Original \(row.form)", url: source)
                            .accessibilityIdentifier("screen.filing.\(row.accession)")
                    }
                    if let industry = row.industryAssignment, let url = URL(string: industry.sourceUrl) {
                        CompactSECFilingLink(title: "Original SEC industry record", url: url)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Figures and source")
                    .accessibilityIdentifier("screen.figures.\(row.listing.id)")
            }
            .font(.kea(.footnote, weight: .medium))
        }
    }

    private var issuer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.listing.symbol).font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(row.listing.name).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var score: some View {
        HStack(spacing: 8) {
            if let rate = row.signedRate {
                let formatted = metric == .operatingMarginChange ? percentagePoints(rate) : rateText(rate)
                Text(formatted)
                    .font(.display(.title2, weight: .regular)).foregroundStyle(Palette.ink).monospacedDigit()
                    .accessibilityLabel("\(metric.label), \(formatted)")
            }
            if choosing {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.kea(.title3)).foregroundStyle(selected ? Palette.focus : Palette.muted)
                    .opacity(selectable ? 1 : 0.4)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
        }.fixedSize()
    }

    private func rateText(_ value: Decimal) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(1)).locale(locale))
    }

    private func percentagePoints(_ value: Decimal) -> String {
        let number = value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
        return "\(number) pp"
    }

    @ViewBuilder private func figure(_ label: String, _ value: Decimal?, unit: String) -> some View {
        if let value {
            Text("\(label) · \(unit) \(value.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))")
                .font(.kea(.subheadline)).monospacedDigit()
        }
    }
}

private struct StockScreenIndustryPicker: View {
    let options: [ReportedScreenIndustries.Option]
    let selectedCode: String?
    let select: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = options.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.code.hasPrefix(query) }
        NavigationStack {
            List {
                Button { select(nil) } label: { choice("All industries", detail: nil, selected: selectedCode == nil) }
                ForEach(matches) { option in
                    Button { select(option.code) } label: {
                        choice(option.displayName, detail: "\(option.archivedListings) archived \(option.archivedListings == 1 ? "listing" : "listings")", selected: selectedCode == option.code)
                    }
                    .accessibilityIdentifier("screen.industry.\(option.code)")
                }
                if matches.isEmpty {
                    Text("No supported industries match this search.").foregroundStyle(Palette.muted)
                }
            }
            .searchable(text: $search, prompt: "Industry name or SEC code")
            .navigationTitle("Industry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(Palette.focus)
    }

    private func choice(_ title: String, detail: String?, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(Palette.ink)
                if let detail { Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted) }
            }
            Spacer()
            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
        }
        .frame(minHeight: 44)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
