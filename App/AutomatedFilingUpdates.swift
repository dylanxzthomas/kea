//
//  AutomatedFilingUpdates.swift
//  Kea
//
//  The automatic filing updates surface on Updates and company pages. `AutomatedFilingUpdates`
//  polls the private server's filing monitor (`owner/v1/filing-watch`), features one filing with
//  its focal figure (monthly revenue, brief comparison, reported revenue or release revenue),
//  lists recent filings and coverage, and folds in followed-stock reports. `FilingUpdatePage` is the
//  route opened from a filing alert. `FilingHero` (a FOUNDATION block) is the pure selection logic.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/today-and-updates.md
//

import SwiftUI

/// The page a filing notification or row opens. With a server connected it shows the focused
/// update; otherwise it shows the retained original filing link and a connect prompt.
struct FilingUpdatePage: View {
    let symbol: String
    let eventID: String
    let origin: AppTab
    var original: FilingAlert.ListedReport? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var workspace: OwnerWorkspaceStart?

    private var source: FilingAlert.ListedReport? {
        guard let original, original.canOpen, original.listing.symbol == symbol, original.eventID == eventID else { return nil }
        return original
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if owner.isConnected {
                    AutomatedFilingUpdates(focus: .init(symbol: symbol, eventID: eventID, origin: origin, original: source)) {
                        workspace = .init(route: $0, filingEventID: eventID)
                    }.id(owner.sessionID)
                } else {
                    if let source { OriginalFilingSource(report: source) }
                    UpdatesConnectionPrompt(filingSymbol: source == nil ? symbol : nil)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Filing update")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
        .onChange(of: owner.sessionID) { _, _ in workspace = nil }
    }
}

/// The original SEC filing kept from a notification, shown when no server is connected.
private struct OriginalFilingSource: View {
    let report: FilingAlert.ListedReport

    var body: some View {
        if let source = report.source {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: report.listing.name, detail: "\(report.listing.symbol) · Form \(report.form)")
                Text("Filed \(ResearchDate.display(report.filedAt))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                CompactSECFilingLink(title: "Open original SEC filing", url: source)
                    .accessibilityIdentifier("updates.automatic.retainedOriginal")
            }
        }
    }
}

/// Monitor-backed filing updates. `focus` pins one filing (from a notification); `issuerScope`
/// limits the list to some CIKs (a company page); the archive inputs add followed companies and
/// listings the monitor doesn't cover.
struct AutomatedFilingUpdates: View {
    /// One filing to feature, by ticker and event id. `item(in:now:)` returns nil if the receipt
    /// no longer holds it or it doesn't match the retained original.
    struct Focus {
        let symbol: String
        let eventID: String
        let origin: AppTab
        let original: FilingAlert.ListedReport?

        func item(in receipt: OwnerFilingWatch, now: Date) -> OwnerFilingWatch.Item? {
            guard let item = receipt.filingUpdate(symbol: symbol, eventID: eventID, now: now),
                  original?.matches(item, now: now) != false else { return nil }
            return item
        }
    }
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var phase = Phase.loading
    @State private var receipt: OwnerFilingWatch?
    @State private var receiptReadAt = Date.distantPast
    @State private var lead: OwnerDraft?
    @State private var reportedFigure: (request: AutomatedFilingFigure.Request, value: AutomatedFilingFigure)?
    @State private var showAllFilings = false
    @State private var followedRows: (query: FollowedRead, entries: [InvestorDigest.Entry])?
    /// The featured change's one focal figure: large and light, after the Cosmos board.
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 56

    var focus: Focus? = nil
    var issuerScope: Set<String>? = nil
    var archiveCompanies: [ResearchCompany] = []
    var archiveListings: [SECListing] = []
    /// Why the archive companies are shown: the desk's monitored companies or the private watchlist.
    var archiveScope: UpdatesWhy.CompanyScope = .none
    var listingReadFailed = false
    let open: (OwnerRoute) -> Void

    private enum Phase { case loading, loaded, unavailable, failed }

    private struct FollowedRead: Equatable {
        let archive: UpdatesArchiveQuery
        let watch: SECListingWatchReceipt?
        let readID: UUID?
        let excluding: Set<String>

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.archive == rhs.archive && lhs.readID == rhs.readID && lhs.excluding == rhs.excluding
        }

        nonisolated func entries(now: Date) -> [InvestorDigest.Entry] {
            archive.read(watch: watch, excluding: excluding, now: now)
        }
    }
    private var isVisible: Bool {
        let tab = focus?.origin ?? .updates
        guard router.tab == tab, scenePhase == .active else { return false }
        if let focus {
            guard case .filingUpdate(let symbol, let eventID, _) = router.currentRoute(in: tab) else { return false }
            return symbol == focus.symbol && eventID == focus.eventID
        }
        return router.currentRoute(in: tab) == nil
    }

    private var figureRequest: AutomatedFilingFigure.Request? {
        guard isVisible, owner.isConnected, let receipt, let item = featured(in: receipt), item.status == .ready,
              let company = owner.ownerCompany(item.symbol), let draft = owner.availableDraft(lead),
              item.matches(draft, issuer: company), draft.comparisons.isEmpty else { return nil }
        return .init(item: item, company: company, session: owner.sessionID)
    }

    var body: some View {
        let request = figureRequest
        let now = Date.now
        let followed = focus == nil ? followedQuery(directory: receipt, now: now) : nil
        return VStack(alignment: .leading, spacing: 12) {
            if let receipt {
                let selected = featured(in: receipt)
                if phase == .failed {
                    NoticeView(text: "Couldn’t refresh automatic updates. Showing the previous result.",
                               symbol: "exclamationmark.triangle", tone: .caution)
                        .accessibilityIdentifier("updates.automatic.earlierReceipt")
                }
                if focus == nil { monitorWarnings(receipt) }
                if let selected {
                    featuredBrief(selected, figureRequest: request)
                } else if let focus {
                    note("This filing is unavailable in the current Updates list.")
                    if let original = focus.original { OriginalFilingSource(report: original) }
                    Button("Back to recent filings") { dismiss() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if focus == nil {
                    followedReports(followed, featuresLead: selected == nil)
                    if issuerScope != nil && coveredIssuers(in: receipt).isEmpty && followedWatch == nil {
                        note("Automatic checks aren’t set up for these companies. Choose All monitored to see the desk’s coverage.")
                    } else {
                        if !coveredIssuers(in: receipt).isEmpty { monitorStatus(receipt) }
                        recentFilings(receipt, excluding: selected?.id)
                    }
                    coverage(receipt)
                }
            } else {
                if focus == nil { followedReports(followed, featuresLead: true) }
                if let original = focus?.original { OriginalFilingSource(report: original) }
                switch phase {
                case .loading:
                    ProgressView("Loading automatic updates…")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        .accessibilityAddTraits(.updatesFrequently)
                case .unavailable:
                    note("The company brief monitor isn’t available on this private desk.")
                case .failed:
                    NoticeView(text: "Couldn’t load automatic updates.", symbol: "exclamationmark.triangle", tone: .caution)
                case .loaded:
                    EmptyView()
                }
            }
        }
        .task(id: isVisible) {
            guard isVisible else { return }
            await watchWhileVisible(session: owner.sessionID)
        }
        .task(id: isVisible ? followed : nil) {
            guard isVisible, let followed, followedRows?.query != followed else { return }
            let entries = await Task.detached(priority: .userInitiated) { followed.entries(now: now) }.value
            guard !Task.isCancelled else { return }
            followedRows = (followed, entries)
        }
        .task(id: request) {
            guard let request, reportedFigure?.request != request,
                  let figure = try? await request.read(using: owner),
                  !Task.isCancelled, figureRequest == request else { return }
            reportedFigure = (request, figure)
        }
    }

    private var followedWatch: SECListingWatchReceipt? {
        guard let watch = owner.currentListingWatch else { return nil }
        let results = watch.results.filter { entry in
            entry.status != .unconfirmed && (issuerScope?.contains(entry.listing.cik) ?? true)
        }
        return results.isEmpty ? nil : .init(schemaVersion: watch.schemaVersion, results: results)
    }

    /// The archive and listing-watch read for followed companies the monitor doesn't cover,
    /// excluding events the monitor already shows.
    private func followedQuery(directory: OwnerFilingWatch?, now: Date) -> FollowedRead? {
        let monitored = Set(directory?.issuers.map(\.cik) ?? [])
        let listings = archiveListings.filter { !monitored.contains($0.cik) }
        // The desk roster is independent of the watchlist. A partial monitor must not hide public reports for other follows.
        let companies = directory != nil && issuerScope == nil ? [] : archiveCompanies.filter { !monitored.contains($0.cik) }
        let events = Set(directory?.items.filter(includes).map(\.eventId) ?? [])
        let watch = followedWatch
        guard !companies.isEmpty || !listings.isEmpty || watch != nil else { return nil }
        return .init(archive: .init(companies: companies, listings: listings, day: InvestorDigest.day(now)),
                     watch: watch, readID: watch == nil ? nil : owner.listingWatchState?.readID, excluding: events)
    }

    @ViewBuilder private func followedReports(_ query: FollowedRead?, featuresLead: Bool) -> some View {
        if let query {
            if listingReadFailed && (query.watch != nil || !query.archive.listings.isEmpty) {
                note("Followed stock filings couldn’t refresh. Earlier reports are still available.")
            }
            if let followedRows, followedRows.query == query {
                IncludedFilingUpdates(entries: followedRows.entries, listings: query.archive.listings, companyScope: archiveScope,
                                      watch: query.watch, featuresLead: featuresLead)
            } else {
                ProgressView("Reading followed filings").font(.kea(.footnote))
            }
        }
    }

    /// The focused filing if there is one, otherwise the receipt's lead item within scope.
    private func featured(in receipt: OwnerFilingWatch) -> OwnerFilingWatch.Item? {
        if let focus { return focus.item(in: receipt, now: receiptReadAt) }
        return receipt.lead(now: receiptReadAt, matching: includes, allowingNotice: true)
    }

    private func includes(_ item: OwnerFilingWatch.Item) -> Bool {
        FilingHero.includes(eventID: item.eventId, issuers: issuerScope)
    }

    private func coveredIssuers(in receipt: OwnerFilingWatch) -> [OwnerFilingWatch.Issuer] {
        guard let issuerScope else { return receipt.issuers }
        return receipt.issuers.filter { issuerScope.contains($0.cik) }
    }

    /// Problems with the check come before the featured change, so a stale figure is never read as current.
    @ViewBuilder private func monitorWarnings(_ receipt: OwnerFilingWatch) -> some View {
        let unchecked = coveredIssuers(in: receipt).filter { $0.checkedAt == nil }.flatMap(\.symbols)
        if receipt.status == .checkFailed {
            NoticeView(text: "The last automatic SEC check could not finish.", symbol: "exclamationmark.triangle", tone: .caution)
        } else if receipt.status == .starting {
            note("Kea is preparing the first automatic check.")
        } else if receipt.checkIsOverdue(at: receiptReadAt) {
            NoticeView(text: "The next automatic SEC check is overdue. Earlier updates are still available.",
                       symbol: "exclamationmark.triangle", tone: .caution)
        } else if !unchecked.isEmpty {
            NoticeView(text: "The latest SEC check couldn’t verify \(unchecked.joined(separator: ", ")).",
                       symbol: "exclamationmark.triangle", tone: .caution)
        }
        if receipt.budgetStatus == "exhausted" {
            NoticeView(text: "The remaining AI balance can’t fund a new brief. New filings will still appear.",
                       symbol: "exclamationmark.triangle", tone: .caution)
        }
    }

    /// The neutral state of the monitor, in one quiet line under the featured change.
    @ViewBuilder private func monitorStatus(_ receipt: OwnerFilingWatch) -> some View {
        let issuers = coveredIssuers(in: receipt)
        let hasFilings = receipt.items.contains(where: includes)
        let healthy = receipt.status != .checkFailed && receipt.status != .starting && !receipt.checkIsOverdue(at: receiptReadAt)
            && issuers.allSatisfy { $0.checkedAt != nil }
        let state: FilingHero.MonitorState = !healthy ? .other
            : phase == .loaded && receipt.latestCheckWasQuiet ? .quiet
            : hasFilings ? .other
            : issuers.isEmpty ? .noCompanies
            : issuers.contains(where: { $0.state == "baseline" }) ? .building : .noFilings
        let scopeClock = issuerScope == nil ? receipt.lastCheckedAt : oldestCheck(issuers)
        if let line = FilingHero.statusLine(state, lastChecked: scopeClock.map(ownerClock)) {
            Label {
                Text(line).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: state == .quiet ? "checkmark.circle" : "clock")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("updates.automatic.status")
        }
    }

    private func oldestCheck(_ issuers: [OwnerFilingWatch.Issuer]) -> String? {
        let checks = issuers.compactMap { issuer -> (raw: String, at: Date)? in
            guard let raw = issuer.checkedAt, let at = OwnerFilingCheckValidator.timestamp(raw) else { return nil }
            return (raw, at)
        }
        guard checks.count == issuers.count else { return nil }
        return checks.min { $0.at < $1.at }?.raw
    }

    private func featuredBrief(_ item: OwnerFilingWatch.Item, figureRequest: AutomatedFilingFigure.Request?) -> some View {
        let company = owner.ownerCompany(item.symbol)
        let readable = lead.flatMap { item.matches($0, issuer: company) ? owner.availableDraft($0) : nil }
        let monthly = item.verifiedMonthlyRevenue(now: receiptReadAt)
        let release = item.verifiedRevenue(now: receiptReadAt)
        let event = item.verifiedCurrentEvent(now: receiptReadAt)
        let description = monthly == nil && event == nil ? item.filingTitle : "Form \(item.form)"
        let figure = reportedFigure.flatMap { figureRequest == $0.request ? $0.value : nil }
        let comparison = readable?.comparisons.first
        let hero = FilingHero.kind(monthly: monthly != nil, briefComparison: comparison != nil,
                                   reportedFigure: readable != nil && figure != nil, releaseRevenue: release != nil)
        return VStack(alignment: .leading, spacing: 12) {
            Text("\(item.symbol) · \(description)")
                .font(.mono(.caption, weight: .semibold)).tracking(0.6).foregroundStyle(Palette.muted)
                .textCase(.uppercase).fixedSize(horizontal: false, vertical: true)
            Group {
                if monthly != nil {
                    Text("TSMC monthly revenue")
                } else if let readable {
                    Text(readable.draft.title)
                } else if item.status == .ready {
                    Text("\(company?.name ?? item.symbol) filing brief")
                } else if case .equityPlacement? = event {
                    Text("\(company?.displayName ?? item.symbol) IPO and private placement")
                } else if case .ceoReinstatement? = event {
                    Text("\(company?.displayName ?? item.symbol) CEO reinstatement")
                } else {
                    let kind = item.filingTitle == item.form ? "Form \(item.form)" : item.filingTitle.lowercased()
                    Text("\(company?.displayName ?? item.symbol) \(kind)")
                }
            }
            .font(.display(.title3)).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            // The source date and the filing's own state, always beside the headline.
            note("Filed \(ownerClock(item.publishedAt))" + (readable == nil && item.status != .ready && monthly == nil && event == nil
                 ? " · \(label(for: item.status))" : ""))
            switch hero {
            case .monthlyRevenue: if let monthly { monthlyHero(monthly) }
            case .briefComparison: if let readable, let comparison { comparisonHero(comparison, version: readable.versionId) }
            case .reportedFigure: if let readable, let figure { reportedRevenue(figure, version: readable.versionId) }
            case .releaseRevenue: if let release { releaseRevenue(release, item: item) }
            case .none: EmptyView()
            }
            if case .equityPlacement(let placement)? = event, hero == .none {
                placementReadout(placement, item: item)
            } else if let event {
                Text(event.detail(locale: locale)).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("updates.currentEvent.details")
                if focus != nil, case .ceoReinstatement = event {
                    NavigationLink(value: Route.company(item.symbol)) {
                        Label("Open NVIDIA research", systemImage: "chart.bar.doc.horizontal")
                            .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("updates.currentEvent.companyResearch")
                }
            }
            if let release {
                if let eps = item.verifiedDilutedEPS(now: receiptReadAt) {
                    releaseEPS(eps, item: item, sourceHash: release.sourceSHA256, showPeriods: hero != .releaseRevenue)
                }
                if focus != nil, let outlook = item.verifiedOutlook(now: receiptReadAt) {
                    IssuerOutlookSection(outlook: outlook, published: item.publishedAt)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions(item, release: release) }
                VStack(alignment: .leading, spacing: 2) { actions(item, release: release) }
            }
            if focus != nil, release != nil, let company, IssuerEarningsRelease.supports(company) {
                NavigationLink {
                    EarningsDocumentReader(company: company, openingReleaseID: item.eventId, embedded: true, retainedIssuerReleases: [item])
                } label: {
                    Label("Read this quarter", systemImage: "chart.bar.xaxis")
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("updates.automatic.quarter")
            }
            if let readable {
                if let finding = readable.draft.updateFinding {
                    Text(finding)
                        .font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label("AI-generated Kea brief · review not verified", systemImage: "sparkles")
                    .font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("updates.automatic.reviewState")
            } else if hero != .none || event != nil {
                Label(event == nil ? "Reported figures from the SEC filing · no AI interpretation" : "Reported in the SEC filing",
                      systemImage: "checkmark.seal")
                    .font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("updates.automatic.reviewState")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFeaturedSurface(hero != .none || event?.shouldLead == true || readable?.draft.updateFinding != nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updates.automatic.featured")
    }

    private func placementReadout(_ placement: OwnerFilingWatch.VerifiedCurrentEvent.EquityPlacement,
                                  item: OwnerFilingWatch.Item) -> some View {
        let amount = ReportedAmountText.compact(placement.privateProceeds, currency: "USD", locale: locale)
        let price = placement.pricePerShare.formatted(.currency(code: "USD").locale(locale))
        let shares = placement.privateShares.formatted(.number.locale(locale))
        let gross = ReportedAmountText.compact(placement.combinedGross, currency: "USD", locale: locale)
        return VStack(alignment: .leading, spacing: 6) {
            heroNumber(amount, value: placement.privateProceeds, contextID: "\(item.eventId)|private-placement",
                       accessibility: "About \(amount) in private placement proceeds")
            note("Approximate private placement proceeds · closed \(ResearchDate.display(placement.date))")
            Text("\(shares) Class N shares at \(price) each")
                .font(.kea(.subheadline, weight: .medium)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("updates.currentEvent.details")
            DisclosureGroup("Public offering and combined proceeds") {
                VStack(alignment: .leading, spacing: 6) {
                    let count = placement.publicShares.formatted(.number.locale(locale))
                    let issuer = placement.issuerPublicShares.formatted(.number.locale(locale))
                    let sellers = placement.sellerPublicShares.formatted(.number.locale(locale))
                    Text("\(count) Class A shares at \(price) each in the public offering. Anthropic sold \(issuer). Selling stockholders sold \(sellers).")
                    Text("About \(gross) in gross proceeds across both transactions, including selling stockholders’ proceeds and before offering costs.")
                        .accessibilityIdentifier("updates.currentEvent.combinedGross")
                }
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            }
            .font(.kea(.footnote, weight: .semibold)).tint(Palette.focus)
            if focus != nil {
                NavigationLink(value: Route.companySection(symbol: item.symbol, section: .financials)) {
                    Label("Read prospectus financials", systemImage: "chart.bar.doc.horizontal")
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("updates.currentEvent.prospectusFinancials")
            }
        }
    }

    @ViewBuilder private func actions(_ item: OwnerFilingWatch.Item, release: OwnerFilingWatch.VerifiedRevenue?) -> some View {
        if item.status == .ready { briefButton(item) }
        if let release, focus == nil || item.verifiedOutlook(now: receiptReadAt) == nil {
            CompactSECFilingLink(title: "Release exhibit", url: release.exhibit)
                .accessibilityIdentifier("updates.automatic.exhibit")
        }
        originalLink(item)
    }

    /// The one focal number: large, light and exact, with what it measures directly under it.
    private func heroNumber(_ text: String, value: Decimal?, contextID: String, accessibility: String, tint: Color = Palette.ink) -> some View {
        FinancialNumberText(text: text, value: value, contextID: contextID)
            .font(.display(size: heroSize, weight: .light))
            .foregroundStyle(tint)
            .lineLimit(1).minimumScaleFactor(0.5)
            .accessibilityLabel(Text(accessibility))
            .accessibilityIdentifier("updates.automatic.heroFigure")
    }

    private func monthlyHero(_ report: OwnerFilingWatch.VerifiedMonthlyRevenue) -> some View {
        let amount = report.currentTWD / 1_000_000_000
        let text = amount.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        return VStack(alignment: .leading, spacing: 4) {
            heroNumber("NT$\(text)B", value: report.currentTWD, contextID: "\(report.eventID)|month|TWD",
                       accessibility: "\(text) billion New Taiwan dollars")
            note("Revenue · month ended \(ResearchDate.display(report.currentEnd))")
            if let change = report.change {
                let move = DigestReportedFigures.signedAmount(report.currentTWD - report.priorTWD, currency: "TWD", locale: locale)
                (movementText(move, change * 100) + Text(" year over year").foregroundStyle(Palette.muted))
                    .font(.kea(.subheadline, weight: .semibold))
            }
            DisclosureGroup("Exact reported amounts") {
                VStack(alignment: .leading, spacing: 6) {
                    exactTWD(report.currentTWD, end: report.currentEnd)
                    exactTWD(report.priorTWD, end: report.priorEnd)
                }
                .padding(.top, 6)
            }
            .font(.kea(.footnote)).foregroundStyle(Palette.ink).tint(Palette.focus)
        }
    }

    private func exactTWD(_ value: Decimal, end: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            note("Month ended \(ResearchDate.display(end))")
            Text("\(value.formatted(.number.precision(.fractionLength(0)).locale(locale))) TWD").monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func comparisonHero(_ comparison: ResearchComparison, version: String) -> some View {
        let change = Decimal(string: comparison.result)
        return VStack(alignment: .leading, spacing: 4) {
            heroNumber("\(comparison.signedResult)%", value: change,
                       contextID: "\(version)|\(comparison.id)",
                       accessibility: "\(comparison.signedResult) percent, \(comparison.current.metricLabel) year over year",
                       tint: change.map(ChangeTint.forPercent) ?? Palette.muted)
            note("\(comparison.current.metricLabel) · year over year")
            note("\(ResearchDate.display(comparison.current.periodEnd)) vs. \(ResearchDate.display(comparison.previous.periodEnd))")
        }
    }

    private func reportedRevenue(_ figure: AutomatedFilingFigure, version: String) -> some View {
        let percent = figure.change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
        return VStack(alignment: .leading, spacing: 5) {
            heroNumber(percent, value: figure.change,
                       contextID: "\(version)|reported-revenue|\(figure.current.end)|\(figure.currency)|\(figure.basis)",
                       accessibility: "\(percent) reported revenue year over year", tint: ChangeTint.forFraction(figure.change))
            note("Reported revenue · year over year")
            note("\(ResearchDate.display(figure.current.end)) vs. \(ResearchDate.display(figure.prior.end))")
            note("\(figure.currency) · \(figure.basis)")
            DisclosureGroup("Periods and SEC sources") {
                reportedPeriod("Current period", figure.current, currency: figure.currency)
                reportedPeriod("Prior-year period", figure.prior, currency: figure.currency)
                if figure.currentSource == figure.priorSource {
                    CompactSECFilingLink(title: "SEC source for both periods", url: figure.currentSource)
                } else {
                    CompactSECFilingLink(title: "Current period SEC source", url: figure.currentSource)
                    CompactSECFilingLink(title: "Prior period SEC source", url: figure.priorSource)
                }
            }
            .font(.kea(.footnote)).foregroundStyle(Palette.ink).tint(Palette.focus)
        }
    }

    // MARK: Earnings-release revenue (sec-earnings-revenue-v1)

    private func percentText(_ value: Decimal) -> String {
        value.formatted(.percent.scale(1).precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
    }

    private func movementText(_ move: DigestReportedFigures.AmountMove?, _ percent: Decimal) -> Text {
        ChangeTint.paired(amount: move?.text, percent: percentText(percent), amountChange: move?.value, percentChange: percent)
    }

    /// "USD 94.93B", or "94.93B reported" when the release text didn't prove a currency.
    private func millions(_ amount: Decimal, currency: String?) -> String {
        ReportedAmountText.compact(amount * 1_000_000, currency: currency, locale: locale)
    }

    /// Context for the numeric typography: same filing, same source bytes and same periods.
    private func revenueContext(_ revenue: OwnerFilingWatch.VerifiedRevenue, item: OwnerFilingWatch.Item) -> String {
        "\(item.eventId)|release-revenue|\(revenue.sourceSHA256)|\(revenue.current.periodEnd)|\(revenue.prior.periodEnd)|\(revenue.currency ?? "reported")"
    }

    private func releaseRevenue(_ revenue: OwnerFilingWatch.VerifiedRevenue, item: OwnerFilingWatch.Item) -> some View {
        let percent = percentText(revenue.changePercent)
        let change = releaseRevenueMove(revenue)
        return VStack(alignment: .leading, spacing: 5) {
            heroNumber(percent, value: revenue.changePercent, contextID: revenueContext(revenue, item: item),
                       accessibility: "\(percent) reported revenue year over year", tint: ChangeTint.forPercent(revenue.changePercent))
            if let change {
                Text(change.text).font(.mono(.subheadline, weight: .semibold))
                    .foregroundStyle(ChangeTint.forAmount(change.value, relativePercent: revenue.changePercent))
                    .accessibilityLabel("\(change.text) reported revenue year over year")
            }
            note("Reported revenue · year over year")
            note("Quarter ended \(ResearchDate.display(revenue.current.periodEnd)) vs. quarter ended \(ResearchDate.display(revenue.prior.periodEnd))")
            VStack(alignment: .leading, spacing: 2) {
                Text(millions(revenue.current.amountMillions, currency: revenue.currency))
                    .font(.kea(.subheadline, weight: .semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                note("vs. \(millions(revenue.prior.amountMillions, currency: revenue.currency))")
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func releaseRevenueMove(_ revenue: OwnerFilingWatch.VerifiedRevenue) -> DigestReportedFigures.AmountMove? {
        DigestReportedFigures.signedAmount((revenue.current.amountMillions - revenue.prior.amountMillions) * 1_000_000,
                                           currency: revenue.currency, locale: locale)
    }

    private func releaseEPS(_ eps: OwnerFilingWatch.VerifiedEPS, item: OwnerFilingWatch.Item, sourceHash: String,
                            showPeriods: Bool) -> some View {
        let format = Decimal.FormatStyle.number.precision(.fractionLength(2...8)).locale(locale)
        let unit = eps.currency ?? "reported dollars"
        let current = eps.current.amount.formatted(format)
        let prior = eps.prior.amount.formatted(format)
        return VStack(alignment: .leading, spacing: 4) {
            note("Diluted EPS · \(unit) per share")
            FinancialNumberText(text: "\(current) vs. \(prior) year over year", value: eps.current.amount,
                                contextID: "\(item.eventId)|release-eps|\(sourceHash)|\(eps.current.end)|\(eps.prior.end)")
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if showPeriods {
                note("Quarter ended \(ResearchDate.display(eps.current.end)) vs. quarter ended \(ResearchDate.display(eps.prior.end))")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("updates.release.dilutedEPS")
    }

    private func compactRevenue(_ revenue: OwnerFilingWatch.VerifiedRevenue, item: OwnerFilingWatch.Item) -> some View {
        let move = releaseRevenueMove(revenue)
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                movementText(move, revenue.changePercent).font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
                Text("Revenue year over year · quarter ended \(ResearchDate.display(revenue.current.periodEnd))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Reported revenue \([move?.text, percentText(revenue.changePercent)].compactMap { $0 }.joined(separator: ", ")) year over year, quarter ended \(ResearchDate.display(revenue.current.periodEnd)) versus \(ResearchDate.display(revenue.prior.periodEnd))")
            .accessibilityIdentifier("updates.release.revenueMovement")
            if let eps = item.verifiedDilutedEPS(now: receiptReadAt) {
                releaseEPS(eps, item: item, sourceHash: revenue.sourceSHA256, showPeriods: false).padding(.top, 5)
            }
            CompactSECFilingLink(title: "Earnings release exhibit", url: revenue.exhibit)
        }
    }

    private func reportedPeriod(_ title: String, _ period: AutomatedFilingFigure.Period, currency: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            note("\(title) · \(ResearchDate.display(period.start)) – \(ResearchDate.display(period.end))")
            let amount = period.amount.formatted(.number.precision(.fractionLength(0...8)).locale(locale))
            Text("\(amount) \(currency)").font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func recentFilings(_ receipt: OwnerFilingWatch, excluding featuredID: String?) -> some View {
        let rows = receipt.items.filter { $0.id != featuredID && includes($0) }
        if !rows.isEmpty {
            SectionHeader(title: "Recent filings")
            ForEach(rows.prefix(showAllFilings ? rows.count : 4)) { item in
                let monthly = item.verifiedMonthlyRevenue(now: receiptReadAt)
                VStack(alignment: .leading, spacing: 4) {
                    Button { router.push(.company(item.symbol), in: .updates) } label: {
                        HStack(spacing: 8) {
                            Text("\(item.symbol) · \(monthly == nil ? item.filingTitle : "Monthly revenue")")
                                .font(.kea(.headline)).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold))
                                .foregroundStyle(Palette.muted).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the company Overview")
                    note("\(item.form) · Filed \(ownerClock(item.publishedAt)) · \(label(for: item.status))")
                    // The release's own reported number, readable before (or without) its Kea brief.
                    if let revenue = item.verifiedRevenue(now: receiptReadAt) { compactRevenue(revenue, item: item) }
                    if let monthly { TSMMonthlyRevenueFigure(report: monthly) }
                    if let event = item.verifiedCurrentEvent(now: receiptReadAt) { note(event.detail(locale: locale)) }
                    if item.status == .ready { briefButton(item) }
                    originalLink(item)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Hairline()
            }
            if rows.count > 4 {
                Button(showAllFilings ? "Show fewer filings" : "Show all \(rows.count) recent filings") {
                    showAllFilings.toggle()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    @ViewBuilder private func originalLink(_ item: OwnerFilingWatch.Item) -> some View {
        if let url = URL(string: item.sourceUrl) {
            CompactSECFilingLink(title: "Original filing", url: url)
                .accessibilityHint("Opens the SEC filing for \(item.symbol)")
        }
    }

    private func briefButton(_ item: OwnerFilingWatch.Item) -> some View {
        let session = owner.sessionID
        return Button("Open brief") {
            guard owner.isConnected, owner.sessionID == session, let version = item.versionId,
                  receipt?.items.contains(where: { $0.id == item.id && $0.versionId == version && $0.status == .ready }) == true else { return }
            let saved = owner.availableSavedDraft(version)
            let preferSaved = saved.map { item.matches($0, issuer: owner.ownerCompany(item.symbol)) } ?? false
            open(.draft(symbol: item.symbol, versionID: version, preferSaved: preferSaved))
        }
        .buttonStyle(SecondaryButtonStyle())
        .accessibilityHint("Opens the Kea brief for the \(item.symbol) \(item.form) filing")
    }

    @ViewBuilder private func coverage(_ receipt: OwnerFilingWatch) -> some View {
        let issuers = coveredIssuers(in: receipt)
        if !issuers.isEmpty {
            DisclosureGroup("Monitoring coverage") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(issuers) { issuer in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(issuer.symbols.joined(separator: " · "))
                                .font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.ink)
                            note(label(for: issuer.state))
                            if let checked = issuer.checkedAt {
                                note("Checked \(ownerClock(checked))")
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let clock = receipt.nextCheckAt,
                       let next = OwnerFilingCheckValidator.timestamp(clock), next > Date() {
                        note("Next check \(ownerClock(clock))")
                    }
                }
                .padding(.top, 8)
            }
            .font(.kea(.footnote)).foregroundStyle(Palette.muted).tint(Palette.focus)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.kea(.footnote)).foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func label(for state: String) -> String {
        switch state {
        case "baseline": "First check recorded"
        case "quiet": "No new filing in scope"
        case "check_failed": "Couldn’t check this company"
        case "unverified_observation": "Waiting for a verified SEC check"
        case "policy_unavailable": "Filing notices only for this company"
        case "no_eligible_filing", "requires_source_verification": "New filing found"
        default: "Check status unavailable"
        }
    }

    private func label(for status: OwnerFilingWatch.Item.Status) -> String {
        switch status {
        case .queued: "Brief queued"
        case .running: "Preparing brief"
        case .ready: "Brief ready"
        case .needsSourceSelection: "Source needs review"
        case .budgetExhausted: "AI budget exhausted"
        case .failed: "Brief couldn’t be created"
        case .filingAvailable: "Filing notice"
        }
    }

    /// Reads the filing monitor while the view is visible and the session is unchanged: every
    /// 30 seconds while an in-scope brief is queued or running, otherwise every 120 seconds.
    @MainActor private func watchWhileVisible(session: UUID) async {
        while !Task.isCancelled && owner.sessionID == session && owner.isConnected {
            showEarlierReceiptIfAvailable()
            do {
                guard let value = try await owner.readFilingWatch() else {
                    phase = receipt == nil ? .unavailable : .failed
                    return
                }
                guard !Task.isCancelled, owner.sessionID == session else { return }
                receipt = value
                receiptReadAt = Date()
                phase = .loaded
                await readLead(value, session: session)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, owner.sessionID == session else { return }
                showEarlierReceiptIfAvailable()
                phase = .failed
            }
            let inProgress = receipt?.items.contains { includes($0) && ($0.status == .queued || $0.status == .running) } == true
            do { try await Task.sleep(for: .seconds(inProgress ? 30 : 120)) }
            catch { return }
        }
    }

    /// Shows the store's last receipt immediately instead of a spinner, if it still holds the focus.
    @MainActor private func showEarlierReceiptIfAvailable() {
        guard receipt == nil, let earlier = owner.currentFilingWatch else { return }
        let at = Date.now
        if let focus, focus.item(in: earlier, now: at) == nil { return }
        receipt = earlier
        receiptReadAt = at
    }

    /// Loads the brief for a ready featured filing: the cached or saved draft first, then the server.
    @MainActor private func readLead(_ value: OwnerFilingWatch, session: UUID) async {
        // Only a ready card has a brief title to read.
        guard let item = featured(in: value), item.status == .ready, let version = item.versionId else { lead = nil; return }
        let issuer = owner.ownerCompany(item.symbol)
        if let lead, item.matches(lead, issuer: issuer), owner.availableDraft(lead) != nil { return }
        lead = nil
        let available = owner.availableSavedDraft(version)
        if let available, item.matches(available, issuer: issuer) { lead = available; return }
        guard let draft = try? await owner.readDraftForDesk(symbol: item.symbol, versionID: version),
              !Task.isCancelled, owner.sessionID == session, item.matches(draft, issuer: issuer) else { return }
        lead = draft
    }
}

// BEGIN FOUNDATION FILING HERO
/// Which verified figure leads the featured change, and the monitor's one-line status. Pure, so it can be checked off-device.
enum FilingHero {
    enum Kind: Equatable { case monthlyRevenue, briefComparison, reportedFigure, releaseRevenue, none }

    /// Whether an event id ("sec:<cik>:<accession>") belongs to one of `issuers`; nil means all.
    static func includes(eventID: String, issuers: Set<String>?) -> Bool {
        guard let issuers else { return true }
        let fields = eventID.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == "sec", !fields[2].isEmpty else { return false }
        return issuers.contains(String(fields[1]))
    }

    /// One focal figure. TSMC's monthly revenue is the filing's own number; a brief's checked comparison
    /// comes next, then the reported-revenue figure read for a brief without one, then the release's revenue.
    static func kind(monthly: Bool, briefComparison: Bool, reportedFigure: Bool, releaseRevenue: Bool) -> Kind {
        if monthly { return .monthlyRevenue }
        if briefComparison { return .briefComparison }
        if reportedFigure { return .reportedFigure }
        if releaseRevenue { return .releaseRevenue }
        return .none
    }

    enum MonitorState: Equatable { case quiet, noCompanies, building, noFilings, other }

    /// The monitor's one-line status, joined with the last SEC check time when known.
    static func statusLine(_ state: MonitorState, lastChecked: String?) -> String? {
        let message: String? = switch state {
        case .quiet: "No new filings in the last SEC check"
        case .noCompanies: "No companies are set up for automatic filing checks"
        case .building: "The filing monitor is building or refreshing company coverage"
        case .noFilings: "No filings are available in Updates yet"
        case .other: nil
        }
        let checked = lastChecked.map { "SEC filings last checked \($0)" }
        let parts = [message, checked].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
// END FOUNDATION FILING HERO

extension OwnerFilingWatch.Item {
    /// Plain-language kind of this filing. Shared by Updates and Today so both name it the same way.
    var filingTitle: String {
        if let event = verifiedCurrentEvent(now: .now) { return event.title }
        if form == "8-K", let kind = noticeKind {
            switch kind {
            case .earningsRelease: return "Earnings release"
            case .financialStatementNotice: return "Financial statement notice"
            case .acquisitionOrDisposition: return "Acquisition or disposition report"
            case .materialAgreement: return "Material agreement"
            case .directorOrOfficerNotice: return "Director or officer notice"
            }
        }
        return switch form {
        case "10-Q": "Quarterly report"
        case "10-Q/A": "Amended quarterly report"
        case "10-K", "20-F": "Annual report"
        case "10-K/A": "Amended annual report"
        case "8-K": "Current report"
        case "8-K/A": "Amended current report"
        case "6-K": "Foreign issuer report"
        case "S-1": "Registration statement"
        case "S-1/A": "Amended registration statement"
        case "424B4": "Prospectus"
        case "FWP": "Offering communication"
        case "8-A12B": "Exchange registration"
        default: form
        }
    }
}
