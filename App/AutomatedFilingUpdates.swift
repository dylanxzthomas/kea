import SwiftUI

struct AutomatedFilingUpdates: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase = Phase.loading
    @State private var receipt: OwnerFilingWatch?
    @State private var lead: OwnerDraft?
    @State private var showAllFilings = false

    let open: (OwnerRoute) -> Void

    private enum Phase { case loading, loaded, unavailable, failed }
    private var isVisible: Bool { router.tab == .updates && router.updates.isEmpty && scenePhase == .active }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let receipt {
                if phase == .failed {
                    NoticeView(text: "Couldn’t refresh automatic updates. Showing the previous result.",
                               symbol: "exclamationmark.triangle", tone: .caution)
                }
                monitorStatus(receipt)
                if let newest = receipt.newestReady {
                    featuredBrief(newest)
                }
                recentFilings(receipt)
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
    }

    @ViewBuilder private func monitorStatus(_ receipt: OwnerFilingWatch) -> some View {
        if receipt.status == .checkFailed {
            NoticeView(text: "The last automatic SEC check could not finish.", symbol: "exclamationmark.triangle", tone: .caution)
        } else if receipt.status == .starting {
            note("Kea is preparing the first automatic check.")
        } else if receipt.items.isEmpty {
            if receipt.issuers.isEmpty {
                note("No companies are set up for automatic filing checks.")
            } else if receipt.issuers.contains(where: { ["baseline", "check_failed", "unverified_observation"].contains($0.state) }) {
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

    private func featuredBrief(_ item: OwnerFilingWatch.Item) -> some View {
        let company = owner.ownerCompany(item.symbol)
        let readable = lead.flatMap { item.matches($0, issuer: company) ? owner.availableDraft($0) : nil }
        return VStack(alignment: .leading, spacing: 9) {
            note("\(item.symbol) · \(item.form) · Filed \(ownerClock(item.publishedAt))")
            if let readable {
                Text(readable.draft.title)
                    .font(.display(.title3)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(readable.draft.summary)
                    .font(.subheadline).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let comparison = readable.comparisons.first {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        FinancialNumberText(text: "\(comparison.signedResult)%", value: Decimal(string: comparison.result),
                                            contextID: "\(readable.versionId)|\(comparison.id)")
                            .font(.display(.title3)).foregroundStyle(Palette.ink)
                        note("\(comparison.current.metricLabel) year over year")
                    }
                    .accessibilityElement(children: .combine)
                }
                note("AI-generated Kea brief · review not verified")
            } else {
                Text("\(company?.name ?? item.symbol) filing brief")
                    .font(.display(.title3)).foregroundStyle(Palette.ink)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    briefButton(item)
                    originalLink(item)
                }
                VStack(alignment: .leading, spacing: 2) {
                    briefButton(item)
                    originalLink(item)
                }
            }
        }
        .surface()
        .accessibilityIdentifier("updates.automatic.featured")
    }

    @ViewBuilder private func recentFilings(_ receipt: OwnerFilingWatch) -> some View {
        let rows = receipt.items.filter { $0.id != receipt.newestReady?.id }
        if !rows.isEmpty {
            SectionHeader(title: "Recent filings")
            ForEach(rows.prefix(showAllFilings ? rows.count : 4)) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(item.symbol) · \(item.form)")
                        .font(.headline).foregroundStyle(Palette.ink)
                    note("Filed \(ownerClock(item.publishedAt)) · \(label(for: item.status))")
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
            guard owner.isConnected, owner.sessionID == session, receipt?.items.contains(item) == true,
                  let version = item.versionId else { return }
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
        guard let item = value.newestReady, let version = item.versionId else { lead = nil; return }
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
