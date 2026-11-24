import SwiftUI

struct ReportedStockScreenView: View {
    let originTab: AppTab
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @AppStorage("reportedStockScreen.metric") private var metric = ReportedScreenMetric.revenueGrowth
    @AppStorage("reportedStockScreen.period") private var period = ReportedScreenPeriod.quarterly
    @AppStorage("reportedStockScreen.filterGrowthAndMargin") private var useCriteria = false
    @AppStorage("reportedStockScreen.minimumGrowth") private var minimumGrowth = 10
    @AppStorage("reportedStockScreen.minimumMargin") private var minimumMargin = 10
    @State private var retry = 0
    @State private var shown: (Request, Phase)?

    private struct Request: Equatable {
        let session: UUID
        let connected: Bool
        let metric: ReportedScreenMetric
        let period: ReportedScreenPeriod
        let criteria: ReportedScreenCriteria?
        let retry: Int
    }

    private enum Phase {
        case available(ReportedStockScreenReceipt)
        case unsupported
        case failed
    }

    private var request: Request {
        .init(session: owner.sessionID, connected: owner.isConnected, metric: metric, period: effectivePeriod,
              criteria: criteria, retry: retry)
    }

    private var effectivePeriod: ReportedScreenPeriod { metric.annualOnly ? .annual : period }
    private var criteria: ReportedScreenCriteria? {
        guard useCriteria, metric.supportsGrowthAndMargin else { return nil }
        return .init(minimumGrowth: minimumGrowth, minimumMargin: minimumMargin)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("Rank by", selection: $metric) {
                    ForEach(ReportedScreenMetric.allCases) { item in Text(item.label).tag(item) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("screen.metric")
                if !metric.annualOnly {
                    Picker("Fiscal period", selection: $period) {
                        ForEach(ReportedScreenPeriod.allCases) { item in Text(item.label).tag(item) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("screen.period")
                }
                Text(metric.explanation).font(.footnote).foregroundStyle(Palette.muted)
                if metric.supportsGrowthAndMargin {
                    Toggle("Filter growth and margin together", isOn: $useCriteria)
                        .accessibilityIdentifier("screen.growthAndMargin")
                    if useCriteria {
                        threshold("Minimum revenue growth", value: $minimumGrowth, choices: [-25, -10, 0, 5, 10, 15, 20, 30, 50, 100])
                            .accessibilityIdentifier("screen.minimumGrowth")
                        threshold("Minimum operating margin", value: $minimumMargin, choices: [-25, -10, 0, 5, 10, 15, 20, 30, 50])
                            .accessibilityIdentifier("screen.minimumMargin")
                    }
                }
                if !owner.isConnected {
                    SectionHeader(title: "Connect for reported figures", detail: "Kea ranks companies from its retained SEC archive.")
                    Button("Open connection settings") { router.showSettings = true }.buttonStyle(SecondaryButtonStyle())
                } else if let shown, shown.0 == request {
                    switch shown.1 {
                    case .available(let receipt): results(receipt)
                    case .unsupported:
                        SectionHeader(title: "Screen unavailable", detail: "This connection does not support the selected SEC screen.")
                        if useCriteria { Button("Clear filters") { useCriteria = false }.buttonStyle(SecondaryButtonStyle()) }
                    case .failed:
                        SectionHeader(title: "The SEC archive couldn’t be read.")
                        Button("Try again") { retry += 1 }.buttonStyle(SecondaryButtonStyle())
                    }
                } else {
                    ProgressView("Reading reported financials…")
                }
            }
            .padding(20)
            .readableWidth()
        }
        .navigationTitle("Stock screener")
        .navigationBarTitleDisplayMode(.inline)
        .canvasBackground()
        .refreshable { await fetch(request) }
        .task(id: request) { await fetch(request) }
    }

    private func threshold(_ label: String, value: Binding<Int>, choices: [Int]) -> some View {
        Picker(label, selection: value) {
            ForEach(choices, id: \.self) { level in Text("\(level)%").tag(level) }
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder private func results(_ receipt: ReportedStockScreenReceipt) -> some View {
        SectionHeader(title: metric.label,
                      detail: "\(receipt.matched) ranked · \(receipt.evaluatedListed) with recent facts · \(receipt.archivedIssuers) in the archive")
        Text("Periods vary by company. Latest eligible \(receipt.period == .quarterly ? "standalone quarter" : "fiscal year") ending on or after \(ResearchDate.display(receipt.oldestPeriodEnd)).")
            .font(.caption).foregroundStyle(Palette.muted)
        if receipt.consideredIssuers < receipt.archivedIssuers {
            Text("The screen checked the \(receipt.consideredIssuers) most recently archived companies.")
                .font(.caption).foregroundStyle(Palette.muted)
        }
        if receipt.results.isEmpty {
            if receipt.criteria != nil {
                Text("No companies with comparable archived figures meet both filters.").font(.subheadline)
                Button("Clear filters") { useCriteria = false }.buttonStyle(SecondaryButtonStyle())
            } else {
                Text("No recent filings supplied comparable figures for this screen.").font(.subheadline)
            }
        }
        ForEach(receipt.results) { row in
            Hairline()
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    router.push(.secListing(row.listing), in: originTab)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) { issuer(row); Spacer(minLength: 16); score(row) }
                        VStack(alignment: .leading, spacing: 5) { issuer(row); score(row) }
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("screen.company.\(row.listing.id)")
                if let growth = row.growthRate, let margin = row.operatingMarginRate {
                    Text("\(rateText(growth)) revenue growth · \(rateText(margin)) operating margin")
                        .font(.footnote).foregroundStyle(Palette.ink).monospacedDigit()
                }
                Text("Ended \(ResearchDate.display(row.periodEnd)) · \(row.basis) · \(row.unit)")
                    .font(.caption).foregroundStyle(Palette.muted)
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        figure("Revenue", row.reportedRevenue, unit: row.unit)
                        if let before = row.previousEnd {
                            figure("Revenue through \(ResearchDate.display(before))", row.priorRevenue, unit: row.unit)
                        }
                        figure("Operating income", row.reportedOperatingIncome, unit: row.unit)
                        if row.reportedOperatingCashFlow != nil {
                            figure("Operating cash flow", row.reportedOperatingCashFlow, unit: row.unit)
                            figure("Property and equipment purchases", row.reportedCapitalExpenditure, unit: row.unit)
                            figure("Free cash flow proxy", row.reportedFreeCashFlow, unit: row.unit)
                        }
                        Text("\(ResearchDate.display(row.periodStart)) to \(ResearchDate.display(row.periodEnd)) · Filed \(ResearchDate.display(row.filedAt))")
                            .font(.caption).foregroundStyle(Palette.muted)
                        if let source = row.filing {
                            CompactSECFilingLink(title: "Original \(row.form)", url: source)
                                .accessibilityIdentifier("screen.filing.\(row.accession)")
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Figures and source")
                }
                .font(.footnote.weight(.medium))
            }
        }
        if receipt.results.count < receipt.matched {
            Text("Showing the highest \(receipt.results.count) of \(receipt.matched) ranked companies.")
                .font(.caption).foregroundStyle(Palette.muted)
        }
    }

    private func issuer(_ row: ReportedStockScreenReceipt.Result) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.listing.symbol).font(.headline)
            Text(row.listing.name).font(.subheadline).foregroundStyle(Palette.muted)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func score(_ row: ReportedStockScreenReceipt.Result) -> some View {
        HStack(spacing: 8) {
            if let rate = row.signedRate {
                Text(rateText(rate))
                    .font(.display(.title3, weight: .semibold)).monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.muted).accessibilityHidden(true)
        }.fixedSize()
    }

    private func rateText(_ value: Decimal) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(1)).locale(locale))
    }

    @ViewBuilder private func figure(_ label: String, _ value: Decimal?, unit: String) -> some View {
        if let value {
            Text("\(label) · \(unit) \(value.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale)))")
                .font(.subheadline).monospacedDigit()
        }
    }

    private func fetch(_ key: Request) async {
        guard key.connected, key == request else { return }
        do {
            let result = try await owner.readReportedStockScreen(metric: key.metric, period: key.period, criteria: key.criteria)
            guard !Task.isCancelled, key == request else { return }
            shown = (key, result.map(Phase.available) ?? .unsupported)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, key == request else { return }
            shown = (key, .failed)
        }
    }
}
