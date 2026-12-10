//
//  CompanyLatestReportView.swift
//  Kea
//
//  The latest-report figure on a company Overview (`CompanyLatestReportSection`), linking to the
//  reported series and the original filing. Also TSMC's monthly revenue figure and history reader,
//  and `OwnerResearchStore` helpers that read the TSM and ANT supplemental reports.
//  Design: docs/ui/company.md
//  Design: docs/design/company-research.md
//

import Charts
import SwiftUI

/// A compact company Overview figure with links to the reported series and its original filing.
struct CompanyLatestReportSection: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale

    let company: ResearchCompany
    /// The Overview's lead when no price leads: the brand field and one large Light figure.
    /// Otherwise a compact card under the price, so the screen keeps one focal figure.
    var lead = true
    let openFinancials: (_ quarterly: Bool) -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var leadSize: CGFloat = 48

    private struct Request: Equatable {
        let symbol: String
        let cik: String
        let session: UUID
    }

    private struct IncludedReport {
        let company: ResearchCompany
        let report: CompanyLatestReport?
        let earnings: CompanyLatestReport.Earnings?

        static func read(_ company: ResearchCompany, now: Date) -> Self {
            let history = IncludedFinancialHistory.recent(for: company)
            let report = CompanyLatestReport.includedSupplemental(for: company)
                ?? history.flatMap { CompanyLatestReport.from($0, for: company) }
            let earnings = CompanyLatestReport.latestEarnings(in: history?.earningsReleases ?? [], for: company, now: now)
            return .init(company: company, report: report, earnings: earnings)
        }
    }

    @State private var included: IncludedReport?
    @State private var result: (request: Request, report: CompanyLatestReport, exact: Bool)?
    @State private var release: (request: Request, earnings: CompanyLatestReport.Earnings)?

    private var request: Request? {
        guard owner.isConnected, owner.companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        return .init(symbol: company.symbol, cik: company.cik, session: owner.sessionID)
    }

    var body: some View {
        let current = request
        let liveReport = result?.request == current ? result?.report : nil
        let liveRelease = release?.request == current ? release?.earnings : nil
        let archived = included?.company == company ? included : nil
        let bundled = archived?.report
        let bundledRelease = archived?.earnings
        let useBundledReport = (bundled?.current.end ?? "") > (liveReport?.current.end ?? "")
        let useBundledRelease = bundledRelease.map { bundled in liveRelease.map { bundled.isPreferred(to: $0) } ?? true } ?? false
        let report = useBundledReport ? bundled : liveReport
        let earnings = useBundledRelease ? bundledRelease : liveRelease
        VStack(alignment: .leading, spacing: 0) {
            if let earnings, earnings.revenue.current.periodEnd > (report?.current.end ?? "") {
                earningsRelease(earnings, included: useBundledRelease)
            } else if let report {
                let sameEnd = earnings.flatMap { candidate in
                    report.current.end == candidate.revenue.current.periodEnd ? (candidate, useBundledRelease) : nil
                }
                content(report, included: useBundledReport, earnings: sameEnd)
            } else if archived == nil && !company.cik.isEmpty {
                ProgressView("Reading included reports").font(.kea(.footnote))
            }
        }
        .task(id: company) {
            guard included?.company != company, !company.cik.isEmpty else { return }
            let requested = company
            let archived = await Task.detached(priority: .userInitiated) {
                IncludedReport.read(requested, now: .now)
            }.value
            guard !Task.isCancelled else { return }
            included = archived
        }
        .task(id: current) {
            guard let current else { return }
            await load(current, for: company)
        }
    }

    private var figureFont: Font { lead ? .display(size: leadSize, weight: .light) : .display(.title3, weight: .regular) }

    private func earningsRelease(_ earnings: CompanyLatestReport.Earnings, included: Bool = false) -> some View {
        let figure = earnings.revenue
        let amount = format(figure.current.amountMillions)
        let context = "\(owner.sessionID)|\(company.symbol)|earnings-revenue|\(figure.current.periodEnd)|\(figure.sourceSHA256)"
        let units = figure.currency.map { "\($0) millions" } ?? "Reported millions"
        let movement = revenueMovement(amount: (figure.current.amountMillions - figure.prior.amountMillions) * 1_000_000,
                                       currency: figure.currency, percent: figure.changePercent)
        return VStack(alignment: .leading, spacing: 7) {
            if included { IncludedSECSourceLabel() }
            Text("Earnings release revenue").font(.kea(.headline)).accessibilityAddTraits(.isHeader)
            FinancialNumberText(text: wrappable(amount), value: figure.current.amountMillions, contextID: context)
                .font(figureFont).lineLimit(2).minimumScaleFactor(0.6).accessibilityLabel(Text("\(amount), \(units)"))
            movement.text.font(.kea(.footnote, weight: .medium))
                .monospacedDigit().accessibilityLabel(movement.spoken)
                .accessibilityIdentifier("company.earnings.revenueChange")
            Text("Quarter ended \(ResearchDate.display(figure.current.periodEnd)) · \(units)")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let margin = figure.grossMargin {
                let current = margin.current.formatted(.percent.precision(.fractionLength(1)).locale(locale))
                let previous = margin.prior.formatted(.percent.precision(.fractionLength(1)).locale(locale))
                let points = margin.changePoints.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                VStack(alignment: .leading, spacing: 3) {
                    Text("GAAP gross margin \(current)").font(.kea(.subheadline, weight: .semibold))
                    (Text("\(previous) a year earlier · ").foregroundStyle(Palette.muted)
                     + Text("\(points) pts").foregroundStyle(ChangeTint.forPercent(margin.changePoints)))
                        .font(.kea(.caption))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("company.earnings.grossMargin")
            }
            if let margin = earnings.operatingMargin { operatingMargin(margin, context: context) }
            if let eps = earnings.eps {
                VStack(alignment: .leading, spacing: 3) {
                    Text("GAAP diluted EPS").font(.kea(.subheadline, weight: .semibold))
                    Text(DigestReportedFigures.perShare(eps.current.amount, currency: eps.currency, locale: locale))
                        .font(.kea(.footnote)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("company.earnings.dilutedEPS")
            }
            DisclosureGroup("Prior-year quarter") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quarter ended \(ResearchDate.display(figure.prior.periodEnd))").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    Text("\(format(figure.prior.amountMillions)) · \(units)").monospacedDigit()
                    if let eps = earnings.eps {
                        Text("GAAP diluted EPS · \(DigestReportedFigures.perShare(eps.prior.amount, currency: eps.currency, locale: locale))")
                            .font(.kea(.footnote)).monospacedDigit()
                    }
                }
                .padding(.top, 6)
            }
            .font(.kea(.footnote)).tint(Palette.focus)
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            quarterActions(earnings, included: included)
            CompactSECFilingLink(title: "SEC earnings release", url: figure.exhibit)
        }
        .foregroundStyle(Palette.ink)
        .modifier(ReportSurface(lead: lead))
    }

    private func content(_ report: CompanyLatestReport, included: Bool,
                         earnings: (release: CompanyLatestReport.Earnings, included: Bool)?) -> some View {
        let amount = format(report.current.amount)
        let headline = ReportedAmountText.compact(report.current.amount, currency: report.currency, locale: locale)
        let context = "\(owner.sessionID)|\(company.symbol)|reported-revenue|\(report.current.start)|\(report.current.end)|\(report.currency)|\(report.basis)|\(report.current.filingURL)"
        let movement = report.change.map {
            revenueMovement(amount: report.prior.map { report.current.amount - $0.amount },
                            currency: report.currency, percent: $0 * 100)
        }
        let periodLabel = report.quarterly ? "Fiscal quarter" : "Fiscal year"
        let basis = report.basis + (report.isUnaudited ? " · Unaudited" : "")
        return VStack(alignment: .leading, spacing: 7) {
            if included { IncludedSECSourceLabel() }
            Button {
                openFinancials(report.quarterly)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Reported revenue").font(.kea(.subheadline, weight: .semibold))
                        FinancialNumberText(text: headline, value: report.current.amount, contextID: context)
                            .font(figureFont).lineLimit(1).minimumScaleFactor(0.6).accessibilityLabel(Text("\(amount) \(report.currency)"))
                        if let movement {
                            movement.text.font(.kea(.footnote, weight: .medium)).monospacedDigit()
                        }
                        dateRange(report.current, label: periodLabel)
                        Text(basis).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Reported revenue, \(amount) \(report.currency)"))
            .accessibilityValue(Text(["\(periodLabel) ended \(ResearchDate.display(report.current.end))", movement?.spoken,
                                      report.isUnaudited ? "Unaudited" : nil].compactMap { $0 }.joined(separator: ". ")))
            .accessibilityHint("Opens Financials for \(company.symbol)")
            .accessibilityIdentifier("company.reported-revenue.financials")

            if let margin = report.operatingMargin {
                Hairline()
                operatingMargin(margin, context: context)
            }
            if let eps = report.dilutedEPS { TSMFiledEPSComparison(eps: eps) }
            if let prior = report.prior {
                DisclosureGroup("Prior-year period") {
                    VStack(alignment: .leading, spacing: 4) {
                        dateRange(prior, label: nil)
                        Text("\(format(prior.amount)) \(report.currency)").monospacedDigit()
                        if let margin = report.operatingMargin?.prior {
                            Text("Operating margin \(formattedRate(margin))").monospacedDigit()
                        }
                        if prior.filingURL != report.current.filingURL {
                            CompactSECFilingLink(title: "Prior-year SEC filing", url: prior.filingURL)
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.kea(.footnote)).foregroundStyle(Palette.ink).tint(Palette.focus)
            }
            let sameSource = report.prior?.filingURL == report.current.filingURL
            let title = sameSource ? "SEC \(report.form) · both periods" : "SEC \(report.form) · \(ResearchDate.display(report.filedAt))"
            CompactSECFilingLink(title: title, url: report.current.filingURL)
            if let earnings { quarterActions(earnings.release, included: earnings.included, sameAsHeadline: report.quarterly) }
        }
        .modifier(ReportSurface(lead: lead))
    }

    private func revenueMovement(amount: Decimal?, currency: String?, percent: Decimal) -> (text: Text, spoken: String) {
        let move = amount.flatMap { DigestReportedFigures.signedAmount($0, currency: currency, locale: locale) }
        let rate = DigestReportedFigures.percentText(percent, locale: locale)
        let text = ChangeTint.paired(amount: move?.text, percent: rate, amountChange: move?.value, percentChange: percent)
        let spoken = move.map { "\($0.text) (\(rate))" } ?? rate
        return (text + Text(" year over year").foregroundStyle(Palette.muted), spoken + " year over year")
    }

    private func quarterActions(_ earnings: CompanyLatestReport.Earnings, included: Bool, sameAsHeadline: Bool = true) -> some View {
        FlowLayout {
            NavigationLink {
                EarningsDocumentReader(company: company, openingReleaseID: earnings.item.eventId, embedded: true,
                                       retainedIssuerReleases: included ? [] : [earnings.item])
            } label: {
                Label(sameAsHeadline ? "Read this quarter" : "Read quarterly earnings", systemImage: "doc.text")
                    .font(.kea(.footnote, weight: .semibold))
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("company.earnings.openQuarter")
            if sameAsHeadline, let listing = IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik),
               let quarter = SECPeerComparison.QuarterlyRelease(earnings.item, listing: listing, now: .now) {
                NavigationLink {
                    ListedPeerComparison(listing: listing, startingPeriod: .quarterly, openingQuarter: quarter)
                        .id(quarter.id)
                } label: {
                    Label("Compare quarter", systemImage: "rectangle.split.2x1")
                        .font(.kea(.footnote, weight: .semibold))
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityHint("Opens peer comparison for the quarter ended \(ResearchDate.display(quarter.revenue.current.periodEnd))")
                .accessibilityIdentifier("company.earnings.compareQuarter")
            }
        }
    }

    private func operatingMargin(_ margin: CompanyLatestReport.OperatingMargin, context: String) -> some View {
        let rate = formattedRate(margin.current)
        let change = margin.changePoints.map { points in
            let signed = points.formatted(.number.precision(.fractionLength(0...2))
                .sign(strategy: .always(includingZero: false)).locale(locale))
            return "\(signed) percentage points year over year"
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Operating margin").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            FinancialNumberText(text: rate, value: margin.current, contextID: context + "|operating-margin")
                .font(.display(.title3)).foregroundStyle(Palette.ink)
            if let change, let points = margin.changePoints {
                Text(change).font(.kea(.caption)).foregroundStyle(ChangeTint.forPercent(points))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Operating margin", rate, change].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("company.reported-operating-margin")
    }

    private func formattedRate(_ value: Decimal) -> String {
        value.formatted(.percent.precision(.fractionLength(0...2)).locale(locale))
    }

    private func dateRange(_ period: CompanyLatestReport.Period, label: String?) -> some View {
        let dates = "\(ResearchDate.display(period.start)) – \(ResearchDate.display(period.end))"
        return Text(label.map { "\($0) · \(dates)" } ?? dates)
            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func format(_ amount: Decimal) -> String {
        amount.formatted(.number.precision(.fractionLength(0...8)).locale(locale))
    }

    /// The same exact, locale-formatted amount with an invisible break opportunity after each
    /// grouping separator. A long amount at large text sizes then wraps between digit groups
    /// ("1,077,000," then "000,000") instead of splitting a group. Nothing changes where the
    /// amount fits on one line, and the spoken label uses the unmodified amount.
    private func wrappable(_ amount: String) -> String {
        guard let separator = locale.groupingSeparator, !separator.isEmpty else { return amount }
        return amount.replacingOccurrences(of: separator, with: separator + "\u{200B}")
    }

    @MainActor private func load(_ current: Request, for company: ResearchCompany) async {
        guard current == request else { return }
        async let history: Void = loadHistory(current, for: company)
        async let earnings: Void = loadEarnings(current, for: company)
        if let report = await owner.latestSupplementalReport(for: company) {
            show(report, for: current, exact: true)
        }
        _ = await (history, earnings)
    }

    @MainActor private func loadHistory(_ current: Request, for company: ResearchCompany) async {
        guard let receipt = try? await owner.readFinancialHistory(for: company) else { return }
        let figures = await Task.detached(priority: .userInitiated) {
            let earnings = CompanyLatestReport.latestEarnings(in: receipt.earningsReleases ?? [], for: company, now: .now)
            return (earnings, CompanyLatestReport.from(receipt, for: company))
        }.value
        if let candidate = figures.0 { showEarnings(candidate, for: current) }
        if let report = figures.1 { show(report, for: current, exact: false) }
    }

    @MainActor private func loadEarnings(_ current: Request, for company: ResearchCompany) async {
        guard OwnerFilingWatch.reportedRevenueIssuers[company.symbol] == company.cik,
              let watch = try? await owner.readFilingWatch(), !Task.isCancelled, current == request else { return }
        let candidate = await Task.detached(priority: .userInitiated) {
            CompanyLatestReport.latestEarnings(in: watch.items, for: company, now: .now)
        }.value
        if let candidate { showEarnings(candidate, for: current) }
    }

    @MainActor private func showEarnings(_ candidate: CompanyLatestReport.Earnings, for current: Request) {
        guard !Task.isCancelled, current == request else { return }
        if let release, release.request == current, !candidate.isPreferred(to: release.earnings) { return }
        release = (current, candidate)
    }

    @MainActor private func show(_ report: CompanyLatestReport, for current: Request, exact: Bool) {
        guard !Task.isCancelled, current == request else { return }
        if let existing = result, existing.request == current, existing.exact != exact {
            let preferExact = exact ? report.supersedes(existing.report) : existing.report.supersedes(report)
            guard preferExact == exact else { return }
        }
        result = (current, report, exact)
    }

}

/// Supplemental reports for the two foreign or newly listed issuers that SEC Company Facts
/// doesn't cover well: TSMC (6-K quarter report) and ANT (prospectus).
extension OwnerResearchStore {
    func latestSupplementalReport(for company: ResearchCompany) async -> CompanyLatestReport? {
        if company.symbol == "ANT", company.cik == "0002130357",
           let receipt = try? await readANTQuarterlyProspectus(),
           let quarter = CompanyLatestReport.from(receipt, for: company) {
            return quarter
        }
        return await supplementalReport(for: company)
    }

    func supplementalReport(for company: ResearchCompany) async -> CompanyLatestReport? {
        switch (company.symbol, company.cik) {
        case ("TSM", "0001046179"):
            guard let receipt = try? await readTSMQuarterReport() else { return nil }
            return CompanyLatestReport.from(receipt, for: company)
        case ("ANT", "0002130357"):
            guard let receipt = try? await readANTAnnualReport() else { return nil }
            return CompanyLatestReport.from(receipt, for: company)
        default:
            return nil
        }
    }
}

/// The lead sits on the shared brand field; the compact card on the quiet filing surface.
private struct ReportSurface: ViewModifier {
    let lead: Bool
    func body(content: Content) -> some View {
        if lead {
            content.padding(20).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
        } else {
            content.padding(14).background { FilingPreviewSurface(featured: false) }
        }
    }
}

/// A separate company Overview section for the issuer's same-month sales release.
struct CompanyMonthlyReportSection: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var result: (session: UUID, latest: OwnerFilingWatch.VerifiedMonthlyRevenue, history: [OwnerFilingWatch.VerifiedMonthlyRevenue])?
    @State private var showingHistory = false

    var body: some View {
        let session = owner.sessionID
        VStack(alignment: .leading, spacing: 0) {
            if owner.isConnected, let result, result.session == session {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Monthly revenue").font(.kea(.headline)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    TSMMonthlyRevenueFigure(report: result.latest)
                    if result.history.count > 1 {
                        Button("View monthly history") { showingHistory = true }
                            .font(.kea(.footnote, weight: .semibold)).tint(Palette.focus)
                            .accessibilityIdentifier("company.tsm-monthly-history")
                    }
                    CompactSECFilingLink(title: "SEC Form 6-K", url: result.latest.filing)
                }
                .surface(padding: 14)
                .accessibilityIdentifier("company.tsm-monthly-revenue")
            }
        }
        .task(id: owner.isConnected ? session : nil) {
            guard owner.isConnected,
                  let receipt = try? await owner.readFilingWatch(), !Task.isCancelled, owner.sessionID == session else { return }
            let now = Date()
            let history = receipt.tsmMonthlyRevenueSeries(now: now)
            result = (receipt.latestTSMMonthlyRevenue(now: now) ?? history.first).map { (session, $0, history) }
        }
        .onChange(of: session) { _, _ in showingHistory = false }
        .sheet(isPresented: $showingHistory) {
            if owner.isConnected, let result, result.session == session {
                TSMMonthlyHistoryReader(reports: result.history)
            }
        }
    }
}

/// Sheet listing TSMC's monthly revenue reports, with a selectable month.
private struct TSMMonthlyHistoryReader: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedMonth: String?
    let reports: [OwnerFilingWatch.VerifiedMonthlyRevenue]

    private var labelledMonths: [String] {
        let months = reports.map(\.currentEnd)
        guard months.count > 3, let first = months.first, let last = months.last else { return months }
        return [last, months[months.count / 2], first]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let report = reports.first(where: { $0.currentEnd == selectedMonth }) ?? reports.first {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader(title: "Monthly net revenue", detail: "TSMC · Billions of New Taiwan dollars")
                        Chart(reports.reversed(), id: \.currentEnd) { point in
                            BarMark(x: .value("Month", point.currentEnd),
                                    y: .value("Revenue in billions TWD", NSDecimalNumber(decimal: point.currentTWD / 1_000_000_000).doubleValue))
                                .foregroundStyle(point.currentEnd == report.currentEnd ? Palette.focus : Palette.focus.opacity(0.27))
                                .accessibilityLabel(ResearchDate.display(point.currentEnd))
                        }
                        .chartXAxis {
                            AxisMarks(values: labelledMonths) { tick in
                                if let end = tick.as(String.self), let date = ResearchDate.parse(end) {
                                    AxisValueLabel {
                                        Text(date.formatted(.dateTime.month(.abbreviated).year(.twoDigits).locale(locale)))
                                            .foregroundStyle(Palette.muted)
                                    }
                                }
                            }
                        }
                        .chartXSelection(value: $selectedMonth)
                        .frame(height: 176)
                        .animation(Motion.animation(Motion.select, reduceMotion: reduceMotion), value: report.currentEnd)
                        Picker("Reporting month", selection: Binding(get: { report.currentEnd }, set: { selectedMonth = $0 })) {
                            ForEach(reports, id: \.currentEnd) { month in
                                Text(ResearchDate.display(month.currentEnd)).tag(month.currentEnd)
                            }
                        }
                        .pickerStyle(.menu).tint(Palette.focus)
                        .accessibilityIdentifier("company.tsm-month-picker")
                        Hairline()
                        TSMMonthlyRevenueFigure(report: report)
                        CompactSECFilingLink(title: "Original monthly Form 6-K", url: report.filing)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20).readableWidth()
                }
            }
            .canvasBackground()
            .navigationTitle("Monthly revenue history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// One month of TSMC revenue in billions of NT dollars, with its change.
struct TSMMonthlyRevenueFigure: View {
    @Environment(\.locale) private var locale
    let report: OwnerFilingWatch.VerifiedMonthlyRevenue

    var body: some View {
        let amount = format(report.currentTWD / 1_000_000_000, digits: 2)
        VStack(alignment: .leading, spacing: 5) {
            FinancialNumberText(text: "NT$\(amount)B", value: report.currentTWD, contextID: "\(report.eventID)|month|TWD")
                .font(.display(.title2)).foregroundStyle(Palette.ink)
                .accessibilityLabel(Text("\(amount) billion New Taiwan dollars"))
            Text("Month ended \(ResearchDate.display(report.currentEnd))")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let change = report.change {
                let percent = change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                Text("\(percent) year over year")
                    .font(.kea(.footnote, weight: .medium)).foregroundStyle(ChangeTint.forFraction(change))
            }
            DisclosureGroup("Exact reported amounts") {
                VStack(alignment: .leading, spacing: 6) {
                    amounts(report.currentTWD, end: report.currentEnd)
                    amounts(report.priorTWD, end: report.priorEnd)
                }
                .padding(.top, 6)
            }
            .font(.kea(.footnote)).foregroundStyle(Palette.ink).tint(Palette.focus)
        }
    }

    private func amounts(_ value: Decimal, end: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Month ended \(ResearchDate.display(end))").font(.kea(.caption)).foregroundStyle(Palette.muted)
            Text("\(format(value, digits: 0)) TWD").monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func format(_ amount: Decimal, digits: Int) -> String {
        amount.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    }
}
