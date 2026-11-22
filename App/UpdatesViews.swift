import SwiftUI

struct UpdatesView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @State private var workspace: OwnerWorkspaceStart?

    private var feedItems: [ResearchBrief] {
        guard store.mode == .live else { return [] }
        return store.items.filter { !$0.isDemo && store.isFollowing($0.symbol) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                filingsSection
                if store.mode == .live {
                    Hairline()
                    researchSection
                }
                Hairline()
                SectionHeader(title: "News", detail: "A news source is pending. Open a company to see available research and original filings.")
                Button("Open Companies") { router.show(.companies) }
                    .buttonStyle(SecondaryButtonStyle())
                Hairline()
                SectionHeader(title: "Alerts", detail: "Notifications are pending. Check SEC filings here when you want an update.")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
    }

    private var filingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "SEC filings")
            switch owner.connection {
            case .connected:
                UpdatesFilings(
                    companies: owner.priorityCompanies,
                    openCompany: { workspace = OwnerWorkspaceStart(route: .company($0)) }
                )
                .environmentObject(owner.filingChecks)
            case .connecting:
                Label("Connecting to the private desk…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .accessibilityAddTraits(.updatesFrequently)
            case .disconnected, .failed:
                Text("Connect your private desk to check recent filings and open the originals.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Private desk") { workspace = .desk }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var researchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Research feed")
            if let retained = store.retained, !feedItems.isEmpty {
                RetainedNotice(retained: retained)
            }
            switch store.phase {
            case .loading:
                ProgressView("Refreshing research…").font(.footnote).foregroundStyle(Palette.muted)
            case .failed(let message):
                NoticeView(text: message, symbol: "exclamationmark.triangle", tone: .caution)
            default:
                if feedItems.isEmpty {
                    Text(store.symbols.isEmpty
                        ? "Follow companies to see their research here."
                        : "There are no research items in the current response.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(feedItems.prefix(8)) { brief in
                BriefCard(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id),
                          openBrief: { router.push(.brief(brief.id), in: .updates) },
                          openCompany: { router.push(.company(brief.symbol), in: .updates) })
                Hairline()
            }
            if store.phase != .loading {
                if store.symbols.isEmpty {
                    Button("Follow companies") { router.show(.companies) }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Button("Refresh research") { store.refresh() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            if feedItems.count > 8 {
                Button("Open Today") { router.show(.today) }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}

private struct UpdatesFilings: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var filings: OwnerFilingCheckStore
    let companies: [ResearchCompany]
    let openCompany: (String) -> Void
    private var symbols: [String] { Array(companies.prefix(5).map(\.symbol)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if symbols.isEmpty {
                Text("There are no companies to check on the private desk.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            } else {
                Text("On demand · \(symbols.joined(separator: " · "))")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let snapshot = filings.snapshot(for: owner.sessionID) {
                    results(snapshot)
                }
            }
        }
        .onChange(of: owner.sessionID, initial: true) { _, _ in adoptSession() }
        .onChange(of: owner.companies) { _, _ in adoptSession() }
    }

    private func adoptSession() {
        filings.adopt(sessionID: owner.sessionID, companies: owner.companies) { [weak owner] symbols in
            guard let owner else { throw OwnerFilingCheckError.unavailable }
            return try await owner.checkFilings(symbols: symbols)
        }
    }

    @ViewBuilder private func results(_ snapshot: OwnerFilingCheckStore.Snapshot) -> some View {
        if snapshot.phase == .checking {
            ProgressView("Checking SEC filings…")
                .font(.footnote).foregroundStyle(Palette.muted)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
        } else {
            Button(snapshot.latestReceipt == nil ? "Check SEC filings" : "Check again") {
                filings.check(symbols: symbols)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        if case .failed(let message) = snapshot.phase {
            NoticeView(text: message, symbol: "exclamationmark.triangle", tone: .caution)
        }
        let observations = snapshot.observations.filter { !Set(symbols).isDisjoint(with: $0.symbols) }
        ForEach(observations) { observation in
            ForEach(companies.filter { observation.symbols.contains($0.symbol) }.prefix(1)) { company in
                UpdatesFilingCompany(observation: observation, company: company) { openCompany(company.symbol) }
                Hairline()
            }
        }
        if let receipt = snapshot.latestReceipt, !observations.isEmpty {
            OwnerLimitsDisclosure(title: "What this check covers",
                                  notes: ["Up to 100 recent supported SEC filings for each checked company."] + receipt.warnings)
        }
    }
}

private struct UpdatesFilingCompany: View {
    let observation: OwnerFilingObservation
    let company: ResearchCompany
    let openCompany: () -> Void

    private var status: String {
        switch observation.state {
        case .firstSnapshot: observation.items.isEmpty ? "No supported filings in the checked window" : "Recent filings · first check"
        case .newToLastCheck: "New since your last check"
        case .noNewWithinCheckedWindow: "Nothing new in the checked window"
        case .failed: observation.previousSuccessful == nil ? "Couldn’t check filings" : "Couldn’t check · showing the earlier result"
        }
    }

    private var items: [OwnerFilingDescriptor] {
        switch observation.state {
        case .firstSnapshot, .newToLastCheck: observation.items
        case .noNewWithinCheckedWindow: observation.receipt.items
        case .failed: observation.previousSuccessful?.items ?? []
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: openCompany) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        Text(company.name).font(.headline).foregroundStyle(Palette.ink)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.faint).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Open \(company.name), ticker \(company.symbol)")

            Text(status).font(.footnote).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(items.prefix(observation.state == .newToLastCheck ? 3 : 1), id: \.filingId) { item in
                OwnerFilingLinkRow(item: item, isNew: observation.state == .newToLastCheck, draft: nil, company: company)
            }
            if let clock = OwnerFilingCompanyRow.clock(observation) {
                Text(clock).font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }
}
