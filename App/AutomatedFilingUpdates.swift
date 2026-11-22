import SwiftUI

struct AutomatedFilingUpdates: View {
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

    let open: (OwnerRoute) -> Void

    private enum Phase { case loading, loaded, unavailable, failed }
    private var isVisible: Bool { router.tab == .updates && router.updates.isEmpty && scenePhase == .active }

    private var figureRequest: AutomatedFilingFigure.Request? {
        guard isVisible, owner.isConnected, let item = receipt?.lead(now: receiptReadAt), item.status == .ready,
              let company = owner.ownerCompany(item.symbol), let draft = owner.availableDraft(lead),
              item.matches(draft, issuer: company), draft.comparisons.isEmpty else { return nil }
        return .init(item: item, company: company, session: owner.sessionID)
    }

    var body: some View {
        let request = figureRequest
        return VStack(alignment: .leading, spacing: 12) {
            if let receipt {
                let featured = receipt.lead(now: receiptReadAt)
                if phase == .failed {
                    NoticeView(text: "Couldn’t refresh automatic updates. Showing the previous result.",
                               symbol: "exclamationmark.triangle", tone: .caution)
                }
                monitorStatus(receipt)
                if let featured {
                    featuredBrief(featured, figureRequest: request)
                }
                recentFilings(receipt, excluding: featured?.id)
                coverage(receipt)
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

    @ViewBuilder private func monitorStatus(_ receipt: OwnerFilingWatch) -> some View {
        let unchecked = receipt.issuers.filter { $0.checkedAt == nil }.flatMap(\.symbols)
        if receipt.status == .checkFailed {
            NoticeView(text: "The last automatic SEC check could not finish.", symbol: "exclamationmark.triangle", tone: .caution)
        } else if receipt.status == .starting {
            note("Kea is preparing the first automatic check.")
        } else if let planned = receipt.nextCheckAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  planned.addingTimeInterval(5 * 60) < receiptReadAt {
            NoticeView(text: "The next automatic SEC check is overdue. Earlier updates are still available.",
                       symbol: "exclamationmark.triangle", tone: .caution)
        } else if !unchecked.isEmpty {
            NoticeView(text: "The latest SEC check couldn’t verify \(unchecked.joined(separator: ", ")).",
                       symbol: "exclamationmark.triangle", tone: .caution)
        } else if receipt.items.isEmpty {
            if receipt.issuers.isEmpty {
                note("No companies are set up for automatic filing checks.")
            } else if receipt.issuers.contains(where: { $0.state == "baseline" }) {
                note("The filing monitor is building or refreshing company coverage.")
            } else {
                note("No new filings in the monitored SEC window.")
            }
        }
        if receipt.budgetStatus == "exhausted" {
            NoticeView(text: "The remaining AI balance can’t fund a new brief. New filings will still appear.",
                       symbol: "exclamationmark.triangle", tone: .caution)
        }
        if let last = receipt.lastCheckedAt {
            note("SEC filings · Last checked \(ownerClock(last))")
        }
    }

    private func featuredBrief(_ item: OwnerFilingWatch.Item, figureRequest: AutomatedFilingFigure.Request?) -> some View {
        let company = owner.ownerCompany(item.symbol)
        let readable = lead.flatMap { item.matches($0, issuer: company) ? owner.availableDraft($0) : nil }
        let monthly = item.verifiedMonthlyRevenue(now: receiptReadAt)
        let description = monthly == nil ? item.filingTitle : "Form 6-K"
        return VStack(alignment: .leading, spacing: 9) {
            note("\(item.symbol) · \(description) · Filed \(ownerClock(item.publishedAt))")
            if let monthly {
                Text("TSMC monthly revenue")
                    .font(.display(.title3)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                TSMMonthlyRevenueFigure(report: monthly)
            } else if let readable {
                Text(readable.draft.title)
                    .font(.display(.title3)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                if let comparison = readable.comparisons.first {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        FinancialNumberText(text: "\(comparison.signedResult)%", value: Decimal(string: comparison.result),
                                            contextID: "\(readable.versionId)|\(comparison.id)")
                            .font(.display(.title3)).foregroundStyle(Palette.ink)
                        note("\(comparison.current.metricLabel) year over year")
                    }
                    .accessibilityElement(children: .combine)
                    note("\(ResearchDate.display(comparison.current.periodEnd)) vs. \(ResearchDate.display(comparison.previous.periodEnd))")
                }
                if let reportedFigure, figureRequest == reportedFigure.request {
                    reportedRevenue(reportedFigure.value, version: readable.versionId)
                } else if readable.comparisons.isEmpty, let revenue = item.verifiedRevenue(now: receiptReadAt) {
                    releaseRevenue(revenue, item: item)
                }
            } else if item.status == .ready {
                Text("\(company?.name ?? item.symbol) filing brief")
                    .font(.display(.title3)).foregroundStyle(Palette.ink)
                if let revenue = item.verifiedRevenue(now: receiptReadAt) { releaseRevenue(revenue, item: item) }
            } else {
                // A newer verified release whose Kea brief isn't ready: the reported change leads.
                Text("\(company?.displayName ?? item.symbol) earnings release")
                    .font(.display(.title3)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                note(label(for: item.status))
                if let revenue = item.verifiedRevenue(now: receiptReadAt) { releaseRevenue(revenue, item: item) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    if item.status == .ready { briefButton(item) }
                    originalLink(item)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if item.status == .ready { briefButton(item) }
                    originalLink(item)
                }
            }
            if let readable {
                if let finding = readable.draft.updateFinding {
                    Text(finding)
                        .font(.subheadline).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                note("AI-generated Kea brief · review not verified")
            }
        }
        .surface()
        .accessibilityIdentifier("updates.automatic.featured")
    }

    private func reportedRevenue(_ figure: AutomatedFilingFigure, version: String) -> some View {
        let percent = figure.change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
        return VStack(alignment: .leading, spacing: 5) {
            Hairline()
            note("Reported revenue · year over year")
            FinancialNumberText(text: percent, value: figure.change,
                                contextID: "\(version)|reported-revenue|\(figure.current.end)|\(figure.currency)|\(figure.basis)")
                .font(.display(.title3)).foregroundStyle(Palette.ink)
            note("\(ResearchDate.display(figure.current.end)) vs. \(ResearchDate.display(figure.prior.end))")
            note("\(figure.currency) · \(figure.basis)")
            DisclosureGroup("Periods and SEC sources") {
                reportedPeriod("Current period", figure.current, currency: figure.currency)
                reportedPeriod("Prior-year period", figure.prior, currency: figure.currency)
                if figure.currentSource == figure.priorSource {
                    figureSource("SEC source for both periods", url: figure.currentSource)
                } else {
                    figureSource("Current period SEC source", url: figure.currentSource)
                    figureSource("Prior period SEC source", url: figure.priorSource)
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
            Hairline()
            note("Reported revenue · year over year")
            FinancialNumberText(text: percent, value: revenue.changePercent, contextID: revenueContext(revenue, item: item))
                .font(.display(.title3)).foregroundStyle(Palette.ink)
                .accessibilityLabel(Text("\(percent) year over year"))
            note("Quarter ended \(ResearchDate.display(revenue.current.periodEnd)) vs. quarter ended \(ResearchDate.display(revenue.prior.periodEnd))")
            VStack(alignment: .leading, spacing: 2) {
                Text(millions(revenue.current.amountMillions, currency: revenue.currency))
                    .font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                note("vs. \(millions(revenue.prior.amountMillions, currency: revenue.currency))")
            }
            .accessibilityElement(children: .combine)
            figureSource("Earnings release exhibit on SEC", url: revenue.exhibit)
        }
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
            figureSource("Earnings release exhibit", url: revenue.exhibit)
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

    private func figureSource(_ title: String, url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: "arrow.up.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(Palette.focus)
                .frame(minHeight: 44, alignment: .leading)
        }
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
            Link(destination: url) {
                Label("Original filing", systemImage: "arrow.up.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Palette.focus)
                    .frame(minHeight: 44, alignment: .leading)
            }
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
        case "quiet", "no_eligible_filing": "No new filing in scope"
        case "check_failed": "Couldn’t check this company"
        case "unverified_observation": "Waiting for a verified SEC check"
        case "policy_unavailable": "Filing notices only for this company"
        case "requires_source_verification": "New filing found"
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
        guard let item = value.lead(now: receiptReadAt), item.status == .ready, let version = item.versionId else { lead = nil; return }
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
