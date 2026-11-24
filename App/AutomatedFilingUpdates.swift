import SwiftUI

struct FilingUpdatePage: View {
    let symbol: String
    let eventID: String
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var workspace: OwnerWorkspaceStart?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if owner.isConnected {
                    AutomatedFilingUpdates(focus: .init(symbol: symbol, eventID: eventID)) {
                        workspace = .init(route: $0)
                    }.id(owner.sessionID)
                } else {
                    UpdatesConnectionPrompt(filingSymbol: symbol)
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

struct AutomatedFilingUpdates: View {
    struct Focus {
        let symbol: String
        let eventID: String
    }
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @State private var phase = Phase.loading
    @State private var receipt: OwnerFilingWatch?
    @State private var receiptReadAt = Date.distantPast
    @State private var lead: OwnerDraft?
    @State private var reportedFigure: (request: AutomatedFilingFigure.Request, value: AutomatedFilingFigure)?
    @State private var showAllFilings = false
    /// The featured change's one focal figure: large and light, after the Cosmos board.
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 56

    var focus: Focus? = nil
    let open: (OwnerRoute) -> Void

    private enum Phase { case loading, loaded, unavailable, failed }
    private var isVisible: Bool {
        guard router.tab == .updates, scenePhase == .active else { return false }
        if let focus { return router.updates.last == .filingUpdate(symbol: focus.symbol, eventID: focus.eventID) }
        return router.updates.isEmpty
    }

    private var figureRequest: AutomatedFilingFigure.Request? {
        guard isVisible, owner.isConnected, let receipt, let item = featured(in: receipt), item.status == .ready,
              let company = owner.ownerCompany(item.symbol), let draft = owner.availableDraft(lead),
              item.matches(draft, issuer: company), draft.comparisons.isEmpty else { return nil }
        return .init(item: item, company: company, session: owner.sessionID)
    }

    var body: some View {
        let request = figureRequest
        return VStack(alignment: .leading, spacing: 12) {
            if let receipt {
                let selected = featured(in: receipt)
                if phase == .failed {
                    NoticeView(text: "Couldn’t refresh automatic updates. Showing the previous result.",
                               symbol: "exclamationmark.triangle", tone: .caution)
                }
                if focus == nil { monitorWarnings(receipt) }
                if let selected {
                    featuredBrief(selected, figureRequest: request)
                } else if focus != nil {
                    note("This filing has left the recent Updates list.")
                    Button("Browse recent filings") { router.updates = [] }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if focus == nil {
                    monitorStatus(receipt)
                    recentFilings(receipt, excluding: selected?.id)
                    coverage(receipt)
                }
            } else {
                switch phase {
                case .loading:
                    ProgressView("Loading automatic updates…")
                        .font(.footnote).foregroundStyle(Palette.muted)
                        .accessibilityAddTraits(.updatesFrequently)
                case .unavailable:
                    note("Automatic updates aren’t available on this private desk yet.")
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
        .task(id: request) {
            guard let request, reportedFigure?.request != request,
                  let figure = try? await request.read(using: owner),
                  !Task.isCancelled, figureRequest == request else { return }
            reportedFigure = (request, figure)
        }
    }

    private func featured(in receipt: OwnerFilingWatch) -> OwnerFilingWatch.Item? {
        if let focus { return receipt.filingUpdate(symbol: focus.symbol, eventID: focus.eventID, now: receiptReadAt) }
        return receipt.lead(now: receiptReadAt)
    }

    /// Problems with the check come before the featured change, so a stale figure is never read as current.
    @ViewBuilder private func monitorWarnings(_ receipt: OwnerFilingWatch) -> some View {
        let unchecked = receipt.issuers.filter { $0.checkedAt == nil }.flatMap(\.symbols)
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
        let healthy = receipt.status != .checkFailed && receipt.status != .starting && !receipt.checkIsOverdue(at: receiptReadAt)
            && !receipt.issuers.contains(where: { $0.checkedAt == nil })
        let state: FilingHero.MonitorState = !healthy ? .other
            : phase == .loaded && receipt.latestCheckWasQuiet ? .quiet
            : !receipt.items.isEmpty ? .other
            : receipt.issuers.isEmpty ? .noCompanies
            : receipt.issuers.contains(where: { $0.state == "baseline" }) ? .building : .noFilings
        if let line = FilingHero.statusLine(state, lastChecked: receipt.lastCheckedAt.map(ownerClock)) {
            Label {
                Text(line).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: state == .quiet ? "checkmark.circle" : "clock")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("updates.automatic.status")
        }
    }

    private func featuredBrief(_ item: OwnerFilingWatch.Item, figureRequest: AutomatedFilingFigure.Request?) -> some View {
        let company = owner.ownerCompany(item.symbol)
        let readable = lead.flatMap { item.matches($0, issuer: company) ? owner.availableDraft($0) : nil }
        let monthly = item.verifiedMonthlyRevenue(now: receiptReadAt)
        let release = item.verifiedRevenue(now: receiptReadAt)
        let description = monthly == nil ? item.filingTitle : "Form 6-K"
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
                } else {
                    let kind = item.filingTitle == item.form ? "Form \(item.form)" : item.filingTitle.lowercased()
                    Text("\(company?.displayName ?? item.symbol) \(kind)")
                }
            }
            .font(.display(.title3)).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            // The source date and the filing's own state, always beside the headline.
            note("Filed \(ownerClock(item.publishedAt))" + (readable == nil && item.status != .ready && monthly == nil ? " · \(label(for: item.status))" : ""))
            switch hero {
            case .monthlyRevenue: if let monthly { monthlyHero(monthly) }
            case .briefComparison: if let readable, let comparison { comparisonHero(comparison, version: readable.versionId) }
            case .reportedFigure: if let readable, let figure { reportedRevenue(figure, version: readable.versionId) }
            case .releaseRevenue: if let release { releaseRevenue(release, item: item) }
            case .none: EmptyView()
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
            if let readable {
                if let finding = readable.draft.updateFinding {
                    Text(finding)
                        .font(.subheadline).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label("AI-generated Kea brief · review not verified", systemImage: "sparkles")
                    .font(.caption.weight(.medium)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("updates.automatic.reviewState")
            } else if hero != .none {
                Label("Reported figures from the SEC filing · no AI interpretation", systemImage: "checkmark.seal")
                    .font(.caption.weight(.medium)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("updates.automatic.reviewState")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updates.automatic.featured")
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
    private func heroNumber(_ text: String, value: Decimal?, contextID: String, accessibility: String) -> some View {
        FinancialNumberText(text: text, value: value, contextID: contextID)
            .font(.system(size: heroSize, weight: .thin))
            .foregroundStyle(Palette.ink)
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
                let percent = change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
                Text("\(percent) year over year").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
            }
            DisclosureGroup("Exact reported amounts") {
                VStack(alignment: .leading, spacing: 6) {
                    exactTWD(report.currentTWD, end: report.currentEnd)
                    exactTWD(report.priorTWD, end: report.priorEnd)
                }
                .padding(.top, 6)
            }
            .font(.footnote).foregroundStyle(Palette.ink).tint(Palette.focus)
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
        VStack(alignment: .leading, spacing: 4) {
            heroNumber("\(comparison.signedResult)%", value: Decimal(string: comparison.result),
                       contextID: "\(version)|\(comparison.id)",
                       accessibility: "\(comparison.signedResult) percent, \(comparison.current.metricLabel) year over year")
            note("\(comparison.current.metricLabel) · year over year")
            note("\(ResearchDate.display(comparison.current.periodEnd)) vs. \(ResearchDate.display(comparison.previous.periodEnd))")
        }
    }

    private func reportedRevenue(_ figure: AutomatedFilingFigure, version: String) -> some View {
        let percent = figure.change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
        return VStack(alignment: .leading, spacing: 5) {
            heroNumber(percent, value: figure.change,
                       contextID: "\(version)|reported-revenue|\(figure.current.end)|\(figure.currency)|\(figure.basis)",
                       accessibility: "\(percent) reported revenue year over year")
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
            .font(.footnote).foregroundStyle(Palette.ink).tint(Palette.focus)
        }
    }

    // MARK: Earnings-release revenue (sec-earnings-revenue-v1)

    private func percentText(_ value: Decimal) -> String {
        value.formatted(.percent.scale(1).precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
    }

    /// "94,930 million USD" or, when the release text didn't prove a currency, "94,930 reported millions".
    private func millions(_ amount: Decimal, currency: String?) -> String {
        let number = amount.formatted(.number.precision(.fractionLength(0...4)).locale(locale))
        return currency.map { "\(number) million \($0)" } ?? "\(number) reported millions"
    }

    /// Context for the numeric typography: same filing, same source bytes and same periods.
    private func revenueContext(_ revenue: OwnerFilingWatch.VerifiedRevenue, item: OwnerFilingWatch.Item) -> String {
        "\(item.eventId)|release-revenue|\(revenue.sourceSHA256)|\(revenue.current.periodEnd)|\(revenue.prior.periodEnd)|\(revenue.currency ?? "reported")"
    }

    private func releaseRevenue(_ revenue: OwnerFilingWatch.VerifiedRevenue, item: OwnerFilingWatch.Item) -> some View {
        let percent = percentText(revenue.changePercent)
        return VStack(alignment: .leading, spacing: 5) {
            heroNumber(percent, value: revenue.changePercent, contextID: revenueContext(revenue, item: item),
                       accessibility: "\(percent) reported revenue year over year")
            note("Reported revenue · year over year")
            note("Quarter ended \(ResearchDate.display(revenue.current.periodEnd)) vs. quarter ended \(ResearchDate.display(revenue.prior.periodEnd))")
            VStack(alignment: .leading, spacing: 2) {
                Text(millions(revenue.current.amountMillions, currency: revenue.currency))
                    .font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                note("vs. \(millions(revenue.prior.amountMillions, currency: revenue.currency))")
            }
            .accessibilityElement(children: .combine)
        }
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
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if showPeriods {
                note("Quarter ended \(ResearchDate.display(eps.current.end)) vs. quarter ended \(ResearchDate.display(eps.prior.end))")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("updates.release.dilutedEPS")
    }

    @ViewBuilder private func compactRevenueParts(_ revenue: OwnerFilingWatch.VerifiedRevenue, item: OwnerFilingWatch.Item, percent: String) -> some View {
        FinancialNumberText(text: percent, value: revenue.changePercent, contextID: revenueContext(revenue, item: item))
            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
        Text("revenue year over year · quarter ended \(ResearchDate.display(revenue.current.periodEnd))")
            .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func compactRevenue(_ revenue: OwnerFilingWatch.VerifiedRevenue, item: OwnerFilingWatch.Item) -> some View {
        let percent = percentText(revenue.changePercent)
        return VStack(alignment: .leading, spacing: 0) {
            // Side by side when it fits; stacked (never clipped) at large text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { compactRevenueParts(revenue, item: item, percent: percent) }
                VStack(alignment: .leading, spacing: 2) { compactRevenueParts(revenue, item: item, percent: percent) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Reported revenue \(percent) year over year, quarter ended \(ResearchDate.display(revenue.current.periodEnd)) versus \(ResearchDate.display(revenue.prior.periodEnd))")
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
            Text("\(amount) \(currency)").font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func recentFilings(_ receipt: OwnerFilingWatch, excluding featuredID: String?) -> some View {
        let rows = receipt.items.filter { $0.id != featuredID }
        if !rows.isEmpty {
            SectionHeader(title: "Recent filings")
            ForEach(rows.prefix(showAllFilings ? rows.count : 4)) { item in
                let monthly = item.verifiedMonthlyRevenue(now: receiptReadAt)
                VStack(alignment: .leading, spacing: 4) {
                    Button { router.push(.company(item.symbol), in: .updates) } label: {
                        HStack(spacing: 8) {
                            Text("\(item.symbol) · \(monthly == nil ? item.filingTitle : "Monthly revenue")")
                                .font(.headline).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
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
        if !receipt.issuers.isEmpty {
            DisclosureGroup("Monitoring coverage") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(receipt.issuers) { issuer in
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
            .font(.footnote).foregroundStyle(Palette.muted).tint(Palette.focus)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Palette.muted)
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

    @MainActor private func watchWhileVisible(session: UUID) async {
        while !Task.isCancelled && owner.sessionID == session && owner.isConnected {
            do {
                guard let value = try await owner.readFilingWatch() else {
                    receipt = nil
                    lead = nil
                    phase = .unavailable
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
                phase = .failed
            }
            let inProgress = receipt?.items.contains { $0.status == .queued || $0.status == .running } == true
            do { try await Task.sleep(for: .seconds(inProgress ? 30 : 120)) }
            catch { return }
        }
    }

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

/// Kea's brand field as a living surface: the blue-shadow center, ultramarine light and ice-cyan edge light
/// from the brand kit, drifting slowly. Content inside always reads in the dark palette, so text and source
/// links keep their contrast in Light mode. Reduce Motion holds the field still. Decoration only: it never
/// encodes data or implies market activity.
struct KeaFluidField: ViewModifier {
    var cornerRadius: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    static let shadow = Color(red: 0x04 / 255, green: 0x05 / 255, blue: 0x25 / 255)
    static let ultramarine = Color(red: 0x12 / 255, green: 0x1F / 255, blue: 0x9B / 255)
    static let ice = Color(red: 0x24 / 255, green: 0xC5 / 255, blue: 0xFA / 255)

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .environment(\.colorScheme, .dark)
            .background {
                ZStack {
                    shape.fill(Self.shadow)
                    // As on the board: ice-cyan light along the leading edge, ultramarine through the
                    // middle, falling to the blue shadow in the far corner.
                    GeometryReader { geo in
                        let size = geo.size
                        let moving = drift && !reduceMotion
                        Ellipse().fill(Self.ultramarine)
                            .frame(width: size.width * 1.2, height: size.height * 1.3)
                            .blur(radius: 55)
                            .offset(x: size.width * (moving ? -0.02 : -0.12), y: size.height * (moving ? -0.18 : -0.08))
                        Ellipse().fill(Self.ice.opacity(0.75))
                            .frame(width: size.width * 0.55, height: size.height * 0.95)
                            .blur(radius: 50)
                            .offset(x: size.width * (moving ? -0.30 : -0.38), y: size.height * (moving ? -0.32 : -0.22))
                    }
                    shape.fill(LinearGradient(colors: [.clear, .clear, Self.shadow.opacity(0.85)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.strokeBorder(Self.ice.opacity(0.22), lineWidth: 1)
                }
                .clipShape(shape)
                .accessibilityHidden(true)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
            }
            .onChange(of: reduceMotion) { _, reduced in
                if reduced { drift = false }
            }
    }
}

extension View {
    func keaFluidField(cornerRadius: CGFloat = 22) -> some View { modifier(KeaFluidField(cornerRadius: cornerRadius)) }
}

// BEGIN FOUNDATION FILING HERO
/// Which verified figure leads the featured change, and the monitor's one-line status. Pure, so it can be checked off-device.
enum FilingHero {
    enum Kind: Equatable { case monthlyRevenue, briefComparison, reportedFigure, releaseRevenue, none }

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
        if form == "8-K", let kind = noticeKind {
            switch kind {
            case .earningsRelease: return "Earnings release"
            case .financialStatementNotice: return "Financial statement notice"
            case .acquisitionOrDisposition: return "Acquisition or disposition report"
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
