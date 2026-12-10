//
//  OwnerWorkspace.swift
//  Kea
//
//  Entry points, routes and presentation helpers for the private owner workspace: `OwnerRoute` and
//  `OwnerWorkspaceStart` (its own navigation stack), environment keys, `OwnerCoverage` (what can be said
//  about a company's private briefs), `OwnerDraft` display helpers and the desk entry rows. Data comes
//  from OwnerResearchStore; nothing here makes requests or writes files. The FOUNDATION block is
//  extracted by test scripts.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import SwiftUI

// Private owner workspace — entry, routes and presentation helpers.
//
// Binds to the integration owner's `OwnerResearchStore` (docs/OWNER-NATIVE-STORE.md). Nothing
// here performs requests, holds a credential or writes a file itself. Private drafts keep
// their independent `OwnerDraft` wrapper end to end and are never converted to a reviewed
// `ResearchBrief`, placed in Today or Saved, or sent through the reviewed share/export path.

/// Routes inside the workspace's own navigation stack. Deliberately not part of the app's
/// shared `Route`: a private draft cannot be reached from a reviewed-research route.
enum OwnerRoute: Hashable, Codable, Identifiable {
    case company(String)
    /// `preferSaved` opens the copy saved on this device without a request.
    case draft(symbol: String, versionID: String, preferSaved: Bool)

    var id: String {
        switch self {
        case .company(let symbol): "company-\(symbol)"
        case .draft(_, let versionID, _): "draft-\(versionID)"
        }
    }

    /// Change only the company that is still on top of the private stack.
    static func replaceActiveCompany(_ current: String, with symbol: String, in path: inout [Self]) {
        guard current != symbol, path.last == .company(current) else { return }
        path[path.count - 1] = .company(symbol)
    }
}

/// Where the workspace opens. `nil` route opens the desk.
struct OwnerWorkspaceStart: Identifiable, Hashable {
    var route: OwnerRoute?
    var filingEventID: String? = nil
    var id: String { route?.id ?? "desk" }
    static let desk = OwnerWorkspaceStart(route: nil)

    var navigationPath: [OwnerRoute] {
        guard let route else { return [] }
        // A directly opened version keeps its company underneath for Back.
        if case .draft(let symbol, _, _) = route { return [.company(symbol), route] }
        return [route]
    }
}

private struct OwnerSyntheticKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// Non-nil only inside the Debug synthetic gallery: the fixture description. Shown on
    /// every workspace screen, and original-source links are disabled.
    var ownerSyntheticFixture: String? {
        get { self[OwnerSyntheticKey.self] }
        set { self[OwnerSyntheticKey.self] = newValue }
    }
}

private struct OwnerCloseWorkspaceKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct OwnerNavigateKey: EnvironmentKey { static let defaultValue: ((OwnerRoute) -> Void)? = nil }

extension EnvironmentValues {
    /// User-action navigation stays in the private workspace's existing stack.
    var ownerNavigate: ((OwnerRoute) -> Void)? {
        get { self[OwnerNavigateKey.self] }
        set { self[OwnerNavigateKey.self] = newValue }
    }
    /// Leaves the private workspace from any of its screens.
    var ownerCloseWorkspace: (() -> Void)? {
        get { self[OwnerCloseWorkspaceKey.self] }
        set { self[OwnerCloseWorkspaceKey.self] = newValue }
    }
}

/// Close on screens below the desk, so a draft opened straight from Today or a company page
/// can be left in one tap instead of backing out to the desk first.
struct OwnerCloseButton: View {
    @Environment(\.ownerCloseWorkspace) private var close
    var body: some View {
        if let close {
            Button(action: close) {
                Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Close private workspace")
        }
    }
}

/// The private workspace. Presented over the reviewed reader with its own navigation stack,
/// so private drafts never share a back stack, tab or route with reviewed research.
struct OwnerWorkspaceView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [OwnerRoute]
    @State private var showConnection = false
    @StateObject private var figures = OwnerDeskFigures()
    /// One filing baseline for this owner connection, including across desk closes/reopens.
    /// It stays in memory only and the owner clears it synchronously on disconnect.
    private var filings: OwnerFilingCheckStore { owner.filingChecks }
    @Namespace private var hero
    private let start: OwnerWorkspaceStart

    init(start: OwnerWorkspaceStart = .desk) {
        self.start = start
        _path = State(initialValue: start.navigationPath)
    }

    var body: some View {
        NavigationStack(path: $path) {
            OwnerDeskView(showConnection: $showConnection)
                .navigationDestination(for: OwnerRoute.self) { route in
                    switch route {
                    case .company(let symbol):
                        OwnerCompanyPage(symbol: symbol, showConnection: $showConnection)
                            .id(symbol)
                            .toolbar { ToolbarItem(placement: .principal) { companySwitcher(for: symbol) } }
                    case .draft(let symbol, let versionID, let preferSaved):
                        OwnerDraftRouteView(symbol: symbol, versionID: versionID, preferSaved: preferSaved,
                                            expectedEventID: route == start.route ? start.filingEventID : nil,
                                            showConnection: $showConnection)
                            .ownerHeroDestination(versionID, in: hero)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close") { dismiss() }
                    }
                }
        }
        .tint(Palette.accent)
        .environmentObject(figures)
        .environmentObject(filings)
        .onChange(of: owner.sessionID) { _, session in figures.adopt(session); adoptFilings() }
        // Authentication and the registry arrive after the session starts, so adopt on each.
        .onAppear(perform: adoptFilings)
        .onChange(of: owner.isConnected) { _, _ in adoptFilings() }
        .onChange(of: owner.companies) { _, _ in adoptFilings() }
        .environment(\.ownerHeroNamespace, hero)
        .environment(\.ownerCloseWorkspace, { dismiss() })
        .environment(\.ownerNavigate, { path.append($0) })
        .sheet(isPresented: $showConnection) {
            NavigationStack { OwnerConnectionView() }
        }
    }

    private func companySwitcher(for symbol: String) -> some View {
        let priority = owner.priorityCompanies.filter { $0.symbol != symbol }
        let excluded = Set(priority.map(\.symbol) + [symbol])
        let others = owner.companies.filter { !excluded.contains($0.symbol) }
        let name = owner.ownerCompany(symbol)?.name
        let session = owner.sessionID
        let hasAlternatives = !priority.isEmpty || !others.isEmpty

        return Menu {
            if !priority.isEmpty {
                Section("Priority companies") { companyOptions(priority, current: symbol, session: session) }
            }
            if !others.isEmpty {
                Section("Other companies") { companyOptions(others, current: symbol, session: session) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(symbol).font(.mono(.headline, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
                if hasAlternatives {
                    Image(systemName: "chevron.down").font(.kea(.caption2, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Palette.ink)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(!hasAlternatives)
        .accessibilityLabel("Switch company")
        .accessibilityValue(name.map { "\($0), ticker \(symbol)" } ?? symbol)
        .accessibilityIdentifier("owner.company.switch")
    }

    private func companyOptions(_ companies: [ResearchCompany], current: String, session: UUID) -> some View {
        ForEach(companies) { company in
            Button("\(company.symbol) · \(company.displayName)") {
                guard owner.sessionID == session, owner.companies.contains(where: { $0.symbol == company.symbol }) else { return }
                OwnerRoute.replaceActiveCompany(current, with: company.symbol, in: &path)
            }
        }
    }
}

extension OwnerWorkspaceView {
    /// Hands the filing store this session, its registry and, only while connected, the way to
    /// ask. No request is made here.
    fileprivate func adoptFilings() {
        let checker: OwnerFilingCheckStore.Checker? = owner.isConnected ? { [weak owner] symbols in
            guard let owner else { throw OwnerFilingCheckError.unavailable }
            return try await owner.checkFilings(symbols: symbols)
        } : nil
        filings.adopt(sessionID: owner.sessionID, companies: owner.companies, checker: checker)
    }
}

// MARK: - Hero-to-reader continuity

private struct OwnerHeroNamespaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }

extension EnvironmentValues {
    var ownerHeroNamespace: Namespace.ID? {
        get { self[OwnerHeroNamespaceKey.self] }
        set { self[OwnerHeroNamespaceKey.self] = newValue }
    }
}

private struct OwnerHeroSource: ViewModifier {
    @Environment(\.ownerHeroNamespace) private var namespace
    let id: String
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let namespace, !id.isEmpty {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

extension View {
    /// The company page's figure card opens into its draft with the system zoom transition, so
    /// the same exact amount carries from the card to the reader. The system substitutes a
    /// cross-fade under Reduce Motion; before iOS 18 it is an ordinary push.
    func ownerHeroSource(_ id: String) -> some View { modifier(OwnerHeroSource(id: id)) }

    @ViewBuilder func ownerHeroDestination(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}

// MARK: - What can honestly be said about one company

/// The honest availability of private research for one company, from the store's current lists.
enum OwnerCoverage: Equatable {
    /// Newest draft stored on the owner server ("stored", not "latest for the company").
    case stored(OwnerDraftSummary, more: Int, inspectedAt: String, refreshError: String?)
    /// Only a version saved on this device is available right now.
    case savedOnly(OwnerSavedSnapshot, serverHasNone: Bool)
    /// The server answered and holds no unpublished draft for this company.
    case none(inspectedAt: String, refreshError: String?)
    case checking
    case notChecked
    case notConnected
    case failed(String)
}

extension OwnerResearchStore {
    func savedSnapshots(symbol: String) -> [OwnerSavedSnapshot] { saved.filter { $0.draft.company.symbol == symbol } }

    func coverage(_ symbol: String) -> OwnerCoverage {
        let savedHere = savedSnapshots(symbol: symbol).first
        if let response = listings[symbol] {
            if let newest = response.items.first {
                return .stored(newest, more: response.items.count - 1, inspectedAt: response.inspectedAt, refreshError: listErrors[symbol])
            }
            if let savedHere { return .savedOnly(savedHere, serverHasNone: true) }
            return .none(inspectedAt: response.inspectedAt, refreshError: listErrors[symbol])
        }
        if let savedHere { return .savedOnly(savedHere, serverHasNone: false) }
        if loadingSymbols.contains(symbol) { return .checking }
        if let error = listErrors[symbol] { return .failed(error) }
        return isConnected ? .notChecked : .notConnected
    }

    /// Requests lists not yet asked for in this session. Reads stored drafts only.
    func loadMissingLists(_ symbols: [String]) {
        guard isConnected else { return }
        for symbol in symbols where listings[symbol] == nil && !loadingSymbols.contains(symbol) && listErrors[symbol] == nil {
            loadDrafts(symbol: symbol)
        }
    }

    /// The next available route in priority order. Only a readable exact version can name it.
    func nextDeskDraft(after symbol: String, cached: (String, String) -> OwnerDraft?)
        -> (company: ResearchCompany, title: String, route: OwnerRoute)? {
        let list = priorityCompanies
        guard !list.isEmpty else { return nil }
        let start = list.firstIndex { $0.symbol == symbol } ?? -1
        for step in 1...list.count {
            let company = list[(start + step + list.count) % list.count]
            guard company.symbol != symbol else { continue }
            switch coverage(company.symbol) {
            case .stored(let summary, _, _, _):
                let saved = availableSavedDraft(summary.versionId).flatMap { summary.matches($0, company: company) ? $0 : nil }
                guard !summary.isAccessRedacted || saved != nil else { continue }
                let held = cached(company.symbol, summary.versionId).flatMap {
                    summary.matches($0, company: company) ? availableDraft($0) : nil
                }
                return (company, (saved ?? held)?.draft.title ?? "Open \(company.displayName) brief",
                        .draft(symbol: company.symbol, versionID: summary.versionId, preferSaved: saved != nil))
            case .savedOnly(let snapshot, _):
                if let draft = availableSavedDraft(snapshot.id), draft.company.symbol == company.symbol, draft.company.cik == company.cik {
                    return (company, draft.draft.title, .draft(symbol: company.symbol, versionID: snapshot.id, preferSaved: true))
                }
            default: break
            }
        }
        return nil
    }

    /// Registry name when known; the symbol otherwise. Never invents a company.
    func ownerCompany(_ symbol: String) -> ResearchCompany? {
        companies.first { $0.symbol == symbol } ?? saved.first { $0.draft.company.symbol == symbol }?.draft.company.researchCompany
    }
}

// MARK: - Presentation helpers on the private wrapper

extension OwnerDraft {
    /// Local E1/E2 labels, like references in a paper. Durable IDs stay in citations.
    var evidenceLabels: [String: String] {
        Dictionary(sources.enumerated().map { ($0.element.id, "E\($0.offset + 1)") }, uniquingKeysWith: { first, _ in first })
    }

    func evidenceLabel(_ id: String) -> String { evidenceLabels[id] ?? "Source" }
    func source(_ id: String) -> OwnerDraftSource? { sources.first { $0.id == id } }

    /// Which disclosure this draft is built from, in the sources' own titles. Two excerpts of
    /// one filing are one line.
    var sourceLine: String {
        var seen = Set<String>()
        let titles = sources.map(\.title).filter { seen.insert($0).inserted }
        guard let first = titles.first else { return "No source listed" }
        return titles.count == 1 ? first : "\(first) and \(titles.count - 1) more"
    }

    /// Changing company, version or stored copy is a context replacement, never a number tick.
    func numberContext(_ viewing: String) -> String {
        "owner|\(company.symbol)|\(versionId)|\(inspectedAt)|\(viewing)"
    }

    struct Backlink: Identifiable {
        enum Kind { case sourceStatement, interpretation, calculation(ResearchComparison) }
        let id: String
        let kind: Kind
        let text: String
    }

    /// Everything in this draft that cites one source, in reading order.
    func backlinks(citing evidenceID: String) -> [Backlink] {
        var result: [Backlink] = []
        for (index, claim) in draft.facts.enumerated() where claim.citations.contains(where: { $0.evidenceId == evidenceID }) {
            result.append(.init(id: "fact-\(index)", kind: .sourceStatement, text: claim.text))
        }
        for (index, claim) in draft.interpretations.enumerated() where claim.citations.contains(where: { $0.evidenceId == evidenceID }) {
            result.append(.init(id: "interpretation-\(index)", kind: .interpretation, text: claim.text))
        }
        for comparison in comparisons where comparison.evidenceIds.contains(evidenceID) {
            result.append(.init(id: "comparison-\(comparison.id)", kind: .calculation(comparison), text: comparison.explanation))
        }
        return result
    }

    /// Every exact quote this draft takes from one source, in reading order, without repeats.
    func quotes(from evidenceID: String) -> [String] {
        var seen = Set<String>()
        let claimQuotes = (draft.facts + draft.interpretations).flatMap(\.citations).filter { $0.evidenceId == evidenceID }.map(\.quote)
        let figureQuotes = comparisons.flatMap { $0.previous.citations + $0.current.citations }.filter { $0.evidenceId == evidenceID }.map(\.quote)
        return (claimQuotes + figureQuotes).filter { seen.insert($0).inserted }
    }
}

extension OwnerDraftSource {
    var originalURL: URL? {
        guard let value = URL(string: url), value.scheme == "https", value.host != nil else { return nil }
        return value
    }

    var ownerLabel: String {
        guard let host = originalURL?.host?.lowercased() else { return "Unknown source" }
        return host == "sec.gov" || host.hasSuffix(".sec.gov") ? "U.S. SEC · \(host)" : host
    }
}

extension OwnerDraftClaim {
    var evidenceIDs: [String] {
        var seen = Set<String>()
        return citations.map(\.evidenceId).filter { seen.insert($0).inserted }
    }

    func quotes(for evidenceID: String) -> [String] {
        citations.filter { $0.evidenceId == evidenceID }.map(\.quote)
    }
}

func ownerClock(_ value: String) -> String { ResearchDate.displayWithTimeZone(value) }

// MARK: - Status marking

/// Quiet, persistent marking for anything that came from a private draft. The words carry
/// the meaning; the caution tint only colors the icon.
struct OwnerDraftTag: View {
    var text = "Private research · AI-generated"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "lock.doc").imageScale(.small).foregroundStyle(Palette.caution).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.kea(.caption, weight: .semibold))
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Palette.cautionWash, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(text). Review not verified. Unpublished.")
    }
}

/// Shown on every workspace screen inside the Debug synthetic gallery.
struct OwnerSyntheticBanner: View {
    @Environment(\.ownerSyntheticFixture) private var fixture
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        if let fixture {
            // The full description would fill an accessibility-size screen; the marking itself stays.
            NoticeView(text: typeSize.isAccessibilitySize ? "SYNTHETIC FIXTURE. Invented, not company information." : "SYNTHETIC FIXTURE. \(fixture)",
                       symbol: "testtube.2", tone: .sample)
        }
    }
}

// MARK: - Entry points in the reviewed reader

/// One tap into the desk, a saved reading position, or an exact stored brief
/// from this session's existing lists.
struct OwnerDeskEntry: View {
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        OwnerDeskEntryRows(ledger: owner.returnLedger)
    }
}

/// Rows that lead from the reviewed reader into the private desk, marked with read state from the ledger.
private struct OwnerDeskEntryRows: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var ledger: OwnerReturnLedger
    @State private var start: OwnerWorkspaceStart?

    private struct BriefShortcut {
        let company: ResearchCompany
        let summary: OwnerDraftSummary
        let generated: Date
        let title: String
        let status: String
        let priority: Int
    }

    var body: some View {
        let resumable = owner.resumable
        let session = owner.sessionID
        VStack(alignment: .leading, spacing: 0) {
            if let resumable {
                row(symbol: "arrow.uturn.forward", kicker: "Continue · private brief",
                    title: resumable.draft.draft.title,
                    detail: "\(resumable.draft.company.symbol) · saved privately \(ResearchDate.age(resumable.savedAt))") {
                    start = .init(route: .draft(symbol: resumable.draft.company.symbol, versionID: resumable.id, preferSaved: true))
                }
                Hairline(inset: 40)
            }
            if let shortcut = briefShortcut(excluding: resumable?.id) {
                row(symbol: "doc.text", kicker: shortcut.status, title: shortcut.title,
                    detail: "\(shortcut.company.symbol) · Private AI brief prepared \(ResearchDate.display(shortcut.summary.generatedAt))",
                    hint: "Opens this exact private brief. Human review is unverified.") {
                    open(shortcut, session: session)
                }
                .accessibilityIdentifier("today.privateBriefShortcut")
                Hairline(inset: 40)
            }
            row(symbol: "lock.doc", kicker: nil, title: "Private desk", detail: summary) { start = .desk }
        }
        .padding(.horizontal, 12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .fullScreenCover(item: $start) { OwnerWorkspaceView(start: $0) }
    }

    private func briefShortcut(excluding resumedVersion: String?) -> BriefShortcut? {
        guard owner.isConnected, let origin = owner.returnOrigin else { return nil }
        let foreground = owner.detailPhase == .loaded ? owner.availableDraft(owner.selectedDraft) : nil
        return owner.priorityCompanies.compactMap { company -> BriefShortcut? in
            guard owner.listErrors[company.symbol] == nil, !owner.loadingSymbols.contains(company.symbol),
                  let listing = owner.listings[company.symbol],
                  let newest = listing.items.compactMap({ summary in
                      ResearchDate.parse(summary.generatedAt).map { (summary: summary, generated: $0) }
                  }).max(by: { $0.generated < $1.generated }),
                  newest.summary.versionId != resumedVersion, !newest.summary.isAccessRedacted else { return nil }
            let summary = newest.summary
            let saved = matching(owner.availableSavedDraft(summary.versionId), company: company, summary: summary)
            guard !owner.isSaved(summary.versionId) || saved != nil else { return nil }
            let readable = saved ?? matching(foreground, company: company, summary: summary)
            let assessment = ledger.assessment(origin: origin, companyID: company.cik, summary: summary)
            let status: String
            let priority: Int
            switch assessment {
            case .differentFiling: (status, priority) = ("Different filing since your last read", 2)
            case .sameFiling: (status, priority) = ("New brief from the same filing", 2)
            case .firstReady: (status, priority) = ("Research brief available", 1)
            case .seen where readable != nil: (status, priority) = ("Previously opened", 0)
            default: return nil
            }
            return BriefShortcut(company: company, summary: summary, generated: newest.generated,
                                 title: readable?.draft.title ?? company.name, status: status, priority: priority)
        }
        .max { left, right in
            left.priority == right.priority ? left.generated < right.generated : left.priority < right.priority
        }
    }

    private func matching(_ draft: OwnerDraft?, company: ResearchCompany, summary: OwnerDraftSummary) -> OwnerDraft? {
        guard let draft, summary.matches(draft, company: company) else { return nil }
        return draft
    }

    private func open(_ shortcut: BriefShortcut, session: UUID) {
        let symbol = shortcut.company.symbol, version = shortcut.summary.versionId
        guard owner.isConnected, owner.sessionID == session, owner.resumable?.id != version,
              owner.listings[symbol]?.items.contains(shortcut.summary) == true else { return }
        let saved = matching(owner.availableSavedDraft(version), company: shortcut.company, summary: shortcut.summary) != nil
        guard !owner.isSaved(version) || saved else { return }
        start = .init(route: .draft(symbol: symbol, versionID: version, preferSaved: saved))
    }

    private var summary: String {
        let names = owner.priorityCompanies.map(\.symbol).joined(separator: " · ")
        let savedCount = owner.saved.isEmpty ? nil : "\(owner.saved.count) saved privately"
        let state: String = switch owner.connection {
        case .connected: "connected"
        case .connecting: "connecting"
        case .failed: "connection needs attention"
        case .disconnected: "not connected"
        }
        return [names.isEmpty ? nil : names, savedCount, state].compactMap { $0 }.joined(separator: " · ")
    }

    private func row(symbol: String, kicker: String?, title: String, detail: String,
                     hint: String = "Opens your private workspace", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                // Decorative mark at a fixed size, so it never outgrows its circle at accessibility sizes.
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.caution)
                    .frame(width: 28, height: 28).background(Palette.cautionWash, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let kicker { Text(kicker).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted) }
                    // The whole title at accessibility sizes: a clipped draft title says less than none.
                    Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).lineLimit(typeSize.isAccessibilitySize ? nil : 3).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.faint).padding(.top, 8).accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([kicker, title, detail].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint(hint)
    }
}

/// Company-page entry: the exact latest readable private brief for this company, one tap from
/// its exact version. While its title loads the action already works; if the latest brief can't
/// be read, it offers this device's newest saved version, then the company's sources.
struct OwnerCompanyEntry: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var start: OwnerWorkspaceStart?
    /// The exact brief read for one session, company and version; ignored once any of them changes.
    @State private var read: (key: String, draft: OwnerDraft?)?
    /// Bumped when a history title read finishes, so the row redraws. The reads themselves are
    /// held for the session in `OwnerHistoryTitleReads`, which outlives this view.
    @State private var historyRevision = 0
    let company: ResearchCompany
    var showEarlierBriefs = false
    var showSources: (() -> Void)? = nil

    private struct EarlierBrief: Identifiable {
        let id: String
        let title: String
        /// "Generated …" for a listed or readable version; "Saved …" for a save that can no longer be read.
        let detail: String
        let saved: Bool
        let readable: Bool
    }

    private var latest: OwnerDraftSummary? { currentListing.first }

    private var readKey: String? {
        latest.map { "\(owner.sessionID)|\(company.symbol)|\(company.cik)|\($0.versionId)|\(savedBrief(for: $0) != nil)" }
    }

    /// The read result for the current key, re-checked for access at render.
    private var readHere: (done: Bool, draft: OwnerDraft?) {
        guard let readKey, let read, read.key == readKey else { return (false, nil) }
        return (true, owner.availableDraft(read.draft))
    }

    private var choice: OwnerCompanyBriefChoice.Result {
        let savedHere = owner.savedSnapshots(symbol: company.symbol).compactMap { snapshot -> OwnerCompanyBriefChoice.Saved? in
            guard let draft = owner.availableSavedDraft(snapshot.id), draft.company.cik == company.cik else { return nil }
            return .init(versionID: snapshot.id, title: draft.draft.title, savedAt: snapshot.savedAt)
        }.first
        let latestInput = latest.map { summary -> OwnerCompanyBriefChoice.Latest in
            let exactSaved = savedBrief(for: summary)?.draft.title
            let readTitle = readHere.draft.flatMap { draft in
                summary.matches(draft, company: company) ? draft.draft.title : nil
            }
            return .init(versionID: summary.versionId, generatedAt: summary.generatedAt, redacted: summary.isAccessRedacted,
                         title: exactSaved ?? readTitle, savedHere: exactSaved != nil,
                         readFailed: exactSaved == nil && readHere.done && readTitle == nil)
        }
        return OwnerCompanyBriefChoice.resolve(connected: owner.isConnected, coverage: Self.coverageKind(owner.coverage(company.symbol)),
                                               latest: latestInput, saved: savedHere)
    }

    private static func coverageKind(_ coverage: OwnerCoverage) -> OwnerCompanyBriefChoice.Coverage {
        switch coverage {
        case .stored, .savedOnly: .listed
        case .none: .empty
        case .checking, .notChecked: .checking
        case .notConnected: .notConnected
        case .failed: .failed
        }
    }

    var body: some View {
        let choice = self.choice
        return VStack(alignment: .leading, spacing: 10) {
            latestButton(choice)
            if showEarlierBriefs { earlierBriefsSection(excluding: choice.target) }
            if case .company = choice.target, !company.cik.isEmpty, let showSources {
                Button("Original sources", action: showSources).buttonStyle(SecondaryButtonStyle())
            }
        }
        .fullScreenCover(item: $start) { OwnerWorkspaceView(start: $0) }
        .task(id: owner.isConnected) { owner.loadMissingLists([company.symbol]) }
        // Reads the exact listed version through the existing permitted, session-checked read.
        .task(id: readKey) { await readLatest() }
        .task(id: historyPrefetchKey) { await readHistoryTitles() }
    }

    private func latestButton(_ choice: OwnerCompanyBriefChoice.Result) -> some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    OwnerDraftTag()
                    if let title = choice.title {
                        Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(choice.status).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).padding(.top, 6).accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Private research, generated by AI", choice.title, choice.status].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens \(company.symbol) in your private workspace")
        // A replaced element does not inherit the button's role.
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("company.privateBrief")
    }

    private var currentListing: [OwnerDraftSummary] {
        guard owner.isConnected, owner.companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return [] }
        return owner.listings[company.symbol]?.items ?? []
    }

    private func savedBrief(_ versionID: String) -> OwnerDraft? {
        guard let draft = owner.availableSavedDraft(versionID), draft.company.symbol == company.symbol,
              draft.company.cik == company.cik else { return nil }
        return draft
    }

    private func savedBrief(for summary: OwnerDraftSummary) -> OwnerDraft? {
        guard let draft = savedBrief(summary.versionId), summary.matches(draft, company: company) else { return nil }
        return draft
    }

    private func historyKey(_ versionID: String) -> String { "\(company.symbol)|\(company.cik)|\(versionID)" }

    /// Listed earlier versions whose exact detail is read once for a title. The latest is left
    /// to this entry's own read, and the version on the entry is not a history row.
    private var historyPrefetchIDs: [String] {
        guard showEarlierBriefs else { return [] }
        var excluded = Set([latest?.versionId].compactMap { $0 })
        if case .version(let version, _) = choice.target { excluded.insert(version) }
        return OwnerCompanyBriefChoice.historyPrefetch(currentListing.map { summary in
            .init(versionID: summary.versionId, redacted: summary.isAccessRedacted, namedBySave: savedBrief(for: summary) != nil)
        }, excluding: excluded)
    }

    /// Changes only with the session, the company or the set of versions to read.
    private var historyPrefetchKey: String {
        "\(owner.sessionID)|" + historyPrefetchIDs.map(historyKey).joined(separator: ",")
    }

    /// A few exact reads through the store's permitted, session-checked route, once each per
    /// session: returning to this section, another section or another tab requests nothing again.
    /// A failed read is remembered too; its row stays neutral and still opens its exact version.
    private func readHistoryTitles() async {
        let session = owner.sessionID, held = OwnerHistoryTitleReads.shared
        held.bind(to: owner)
        for versionID in historyPrefetchIDs {
            let key = historyKey(versionID)
            guard !held.attempted(key) else { continue }
            let draft: OwnerDraft?
            do { draft = try await owner.readDraftForDesk(symbol: company.symbol, versionID: versionID) }
            catch is CancellationError { return }
            catch { draft = nil }
            held.record(draft, for: key, session: session)
            guard !Task.isCancelled, owner.isConnected, owner.sessionID == session else { return }
            historyRevision &+= 1
        }
    }

    /// The title of this exact version from a detail this session holds and may still display:
    /// the brief open in the reader, this entry's own read, or a history read. Each is matched
    /// on version, filing, completion time and issuer, and re-checked for source access at
    /// render; the store wakes the view when that access ends, so the title leaves at that moment.
    private func heldDetailTitle(_ summary: OwnerDraftSummary) -> String? {
        let foreground = owner.detailPhase == .loaded ? owner.availableDraft(owner.selectedDraft) : nil
        _ = historyRevision
        let history = OwnerHistoryTitleReads.shared.draft(historyKey(summary.versionId), in: owner).flatMap { owner.availableDraft($0) }
        return [foreground, readHere.draft, history].compactMap { $0 }.first { draft in
            summary.matches(draft, company: company)
        }?.draft.title
    }

    private func earlierBriefs(excluding target: OwnerCompanyBriefChoice.Target) -> [EarlierBrief] {
        let listing = currentListing
        let listedIDs = Set(listing.map(\.versionId))
        let currentID: String? = switch target {
        case .version(let version, _): version
        case .company: nil
        }
        let rows = listing.filter { $0.versionId != currentID }.map { summary in
            let saved = savedBrief(for: summary)
            let row = OwnerCompanyBriefChoice.historyRow(redacted: summary.isAccessRedacted, savedTitle: saved?.draft.title,
                                                         detailTitle: heldDetailTitle(summary))
            return EarlierBrief(id: summary.versionId, title: row.title, detail: "Generated \(ownerClock(summary.generatedAt))",
                                saved: row.saved, readable: row.readable)
        }
        let savedOnly = owner.savedSnapshots(symbol: company.symbol).compactMap { snapshot -> EarlierBrief? in
            guard snapshot.id != currentID, !listedIDs.contains(snapshot.id), snapshot.draft.company.cik == company.cik else { return nil }
            guard let draft = savedBrief(snapshot.id) else {
                // A save whose access ended stays stated, as in Privately saved versions: no saved
                // title or text, only when it was saved on this device, and it opens nothing.
                return EarlierBrief(id: snapshot.id, title: "Saved version unavailable",
                                    detail: "Saved \(snapshot.savedAt.formatted(date: .abbreviated, time: .shortened))",
                                    saved: true, readable: false)
            }
            return EarlierBrief(id: snapshot.id, title: draft.draft.title, detail: "Generated \(ownerClock(draft.provenance.completedAt))",
                                saved: true, readable: true)
        }
        return rows + savedOnly
    }

    @ViewBuilder private func earlierBriefsSection(excluding target: OwnerCompanyBriefChoice.Target) -> some View {
        let briefs = earlierBriefs(excluding: target)
        let session = owner.sessionID
        if !briefs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                // A list retained after a failed refresh keeps its original context.
                SectionHeader(title: "Brief history",
                              detail: owner.isConnected && owner.listErrors[company.symbol] != nil ? "From the previous check" : nil)
                ForEach(briefs) { brief in
                    let detail = brief.detail
                    if brief.readable {
                        OwnerVersionRow(route: .draft(symbol: company.symbol, versionID: brief.id, preferSaved: brief.saved),
                                        title: brief.title, detail: detail, marks: brief.saved ? ["Saved on this device"] : []) { _ in
                            guard let current = earlierBriefs(excluding: choice.target).first(where: { $0.id == brief.id }),
                                  current.readable, current.saved || owner.sessionID == session else { return }
                            start = OwnerWorkspaceStart(route: .draft(symbol: company.symbol, versionID: current.id,
                                                                    preferSaved: current.saved))
                        }
                        .accessibilityIdentifier("company.earlierBrief.\(brief.id)")
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(brief.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                    if brief.id != briefs.last?.id { Hairline() }
                }
            }
        }
    }

    private func readLatest() async {
        guard let key = readKey, let summary = latest, !summary.isAccessRedacted,
              savedBrief(for: summary) == nil else { return }
        // This task runs again whenever the entry reappears (another tab or section and back).
        // An exact read that already succeeded in this session is reused; access is still
        // re-checked wherever it is shown. A failed read is not kept, so it can be tried again.
        let session = owner.sessionID, held = OwnerHistoryTitleReads.shared, heldKey = historyKey(summary.versionId)
        held.bind(to: owner)
        if let known = held.draft(heldKey, in: owner) { read = (key, known); return }
        let draft: OwnerDraft?
        do { draft = try await owner.readDraftForDesk(symbol: company.symbol, versionID: summary.versionId) }
        catch is CancellationError { return }
        catch { draft = nil }
        if let draft { held.record(draft, for: heldKey, session: session) }
        guard !Task.isCancelled, key == readKey else { return }
        read = (key, draft)
    }

    /// Re-resolved at the tap: access can end between drawing the row and opening it.
    private func open() {
        switch choice.target {
        case .version(let versionID, let preferSaved):
            if preferSaved, owner.savedOpening(versionID) == nil { start = .init(route: .company(company.symbol)); return }
            start = .init(route: .draft(symbol: company.symbol, versionID: versionID, preferSaved: preferSaved))
        case .company:
            start = .init(route: .company(company.symbol))
        }
    }
}

// BEGIN FOUNDATION COMPANY BRIEF CHOICE
import Combine

/// Exact details read for Company Research history titles. Memory only and never persisted.
/// It serves one connected private session: it empties the moment the store's session changes
/// or the store is no longer connected, and a result from an earlier session is not recorded.
/// Callers still re-check source access on every use; this only avoids asking twice.
@MainActor
final class OwnerHistoryTitleReads {
    static let shared = OwnerHistoryTitleReads()
    static let limit = 12
    private weak var owner: OwnerResearchStore?
    private var observers: Set<AnyCancellable> = []
    private var reads: [String: OwnerDraft?] = [:]
    private var order: [String] = []

    var count: Int { reads.count }

    func bind(to store: OwnerResearchStore) {
        guard owner !== store else { return }
        clear()
        owner = store
        observers = [
            store.$sessionID.dropFirst().sink { [weak self] _ in self?.clear() },
            store.$connection.sink { [weak self] connection in if connection != .connected { self?.clear() } }
        ]
    }

    /// A read for this key already finished in this session, whether or not it succeeded.
    func attempted(_ key: String) -> Bool { reads.index(forKey: key) != nil }

    /// Only for the bound store while it is connected.
    func draft(_ key: String, in store: OwnerResearchStore) -> OwnerDraft? {
        guard owner === store, store.isConnected else { return nil }
        return reads[key] ?? nil
    }

    func record(_ draft: OwnerDraft?, for key: String, session: UUID) {
        guard let owner, owner.isConnected, owner.sessionID == session else { return }
        if reads.index(forKey: key) == nil { order.append(key) }
        reads.updateValue(draft, forKey: key)
        while order.count > Self.limit { reads.removeValue(forKey: order.removeFirst()) }
    }

    private func clear() { reads = [:]; order = [] }
}

/// What the company page's private entry offers. Pure, so each path can be checked off-device.
enum OwnerCompanyBriefChoice {
    enum Coverage: Equatable { case listed, empty, checking, notConnected, failed }

    struct Latest: Equatable {
        let versionID: String
        let generatedAt: String
        let redacted: Bool
        /// The exact version's title, from a saved copy or a validated read of that version.
        let title: String?
        let savedHere: Bool
        let readFailed: Bool
    }

    struct Saved: Equatable {
        let versionID: String
        let title: String
        let savedAt: Date
    }

    enum Target: Equatable {
        case version(String, preferSaved: Bool)
        case company
    }

    struct Result: Equatable {
        let title: String?
        let status: String
        let target: Target
    }

    /// One Brief history row for a listed version.
    struct HistoryRow: Equatable {
        let title: String
        let saved: Bool
        let readable: Bool
    }

    /// Shown with the row's generated date until an exact, still-readable copy names the brief.
    static let untitledHistoryRow = "Private brief"

    /// The listing's own title is deliberately not an input. A listing can be retained after a
    /// failed refresh and carries no source expiry, so it cannot show that its text may still be
    /// displayed. Only an exact save that is still readable, or an exact detail that is still
    /// readable, names the brief. A redacted entry is never named or opened from the listing.
    static func historyRow(redacted: Bool, savedTitle: String?, detailTitle: String?) -> HistoryRow {
        if let savedTitle { return HistoryRow(title: savedTitle, saved: true, readable: true) }
        if redacted { return HistoryRow(title: "Brief unavailable", saved: false, readable: false) }
        return HistoryRow(title: detailTitle ?? untitledHistoryRow, saved: false, readable: true)
    }

    struct HistoryCandidate: Equatable {
        let versionID: String
        let redacted: Bool
        /// An exact, still-readable save already names this row.
        let namedBySave: Bool
    }

    static let historyPrefetchLimit = 3

    /// Listed versions whose exact detail may be read once for a title: listing order, never a
    /// redacted entry, never one an exact save already names, and at most `historyPrefetchLimit`.
    static func historyPrefetch(_ candidates: [HistoryCandidate], excluding: Set<String>) -> [String] {
        Array(candidates.filter { !$0.redacted && !$0.namedBySave && !excluding.contains($0.versionID) }
            .map(\.versionID).prefix(historyPrefetchLimit))
    }

    static func resolve(connected: Bool, coverage: Coverage, latest: Latest?, saved: Saved?, now: Date = .now) -> Result {
        // The exact latest brief, usable immediately; its title appears once it is verified.
        if let latest, connected, !latest.redacted, !latest.readFailed {
            return Result(title: latest.title,
                          status: latest.title == nil ? "Open latest brief · generated \(ResearchDate.age(latest.generatedAt, now: now))"
                                                      : "Latest brief · generated \(ResearchDate.age(latest.generatedAt, now: now))",
                          target: .version(latest.versionID, preferSaved: latest.savedHere))
        }
        // An already permitted saved version, including while disconnected.
        if let saved {
            return Result(title: saved.title, status: "Saved brief · saved \(ResearchDate.age(saved.savedAt, now: now))",
                          target: .version(saved.versionID, preferSaved: true))
        }
        let status: String = switch (connected, coverage) {
        case (false, _), (_, .notConnected): "Open private desk to connect"
        case (_, .checking): "Checking for the latest brief…"
        case (_, .failed): "Briefs couldn't load · open company sources"
        case (_, .listed): "Latest brief unavailable · open company sources"
        case (_, .empty): "No brief yet · open company sources"
        }
        return Result(title: nil, status: status, target: .company)
    }
}
// END FOUNDATION COMPANY BRIEF CHOICE
