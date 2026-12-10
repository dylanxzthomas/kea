//
//  OwnerWorkspaceViews.swift
//  Kea
//
//  Views of the private owner workspace: the desk (`OwnerDeskView`), the private company page, version
//  rows, the anchored hero figure, the connection flow (session file import, remote review, remember
//  on this device), the Settings entry and the "return to privately read research" card. Data comes
//  from OwnerResearchStore, OwnerReturnLedger and OwnerFilingCheckStore.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import SwiftUI
import UniformTypeIdentifiers

// Private research desk: the owner's own companies, their stored private AI drafts and the
// way back to original sources when there is no draft. Everything here is unpublished and
// its review is not verified; it says so persistently and stays out of Today, Saved and export.

// MARK: - Desk

/// The owner's priority companies with what is honestly available for each: the newest stored
/// private draft, a version saved on this device, or the route to original filings.
struct OwnerDeskView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var showConnection: Bool
    @State private var showRegistry = false
    @EnvironmentObject private var figures: OwnerDeskFigures

    private var priority: [ResearchCompany] { owner.priorityCompanies }
    private var prioritySymbols: [String] { priority.map(\.symbol) }
    /// Registry companies outside the priority list. Listed on request; checked when opened.
    private var others: [ResearchCompany] { owner.companies.filter { !prioritySymbols.contains($0.symbol) } }
    /// Saved versions for companies outside the priority list still need a way back.
    private var savedElsewhere: [ResearchCompany] {
        var seen = Set(prioritySymbols)
        return owner.saved.map(\.draft.company.researchCompany).filter { seen.insert($0.symbol).inserted }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    OwnerDraftTag(text: "Private research · AI-generated · review not verified")
                    // At accessibility sizes the first company row matters more than the preamble.
                    if !typeSize.isAccessibilitySize {
                        Text("Your own companies. Each row shows what is actually stored or saved for it, or where its original filings are.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                OwnerSyntheticBanner()
                if let warning = owner.persistenceWarning {
                    NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark", tone: .caution)
                }
                // Not connected means nothing below has been checked: say so before the rows.
                if !owner.isConnected { connectionLine }
                refreshFailureNotice
                if let resumable = owner.resumable { OwnerResumeRow(snapshot: resumable) }
                OwnerReturnSection(ledger: owner.returnLedger, companies: priority)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(priority + savedElsewhere) { company in
                        OwnerDeskRow(item: deskItem(company))
                        Hairline(inset: 54)
                    }
                    if priority.isEmpty && savedElsewhere.isEmpty {
                        SectionStatusView(status: .unavailable, title: "No companies listed",
                                          message: "The owner registry returned none of your priority companies. Open another registry company below.")
                    }
                }

                if owner.isConnected { connectionLine }
                // A separate explicit action; never started by connecting, rendering or reloading drafts.
                OwnerFilingCheckSection(companies: priority)
                if !others.isEmpty { registry }
                Text("Use the briefs to check a filing, ask a question, or pick up where you left off. Updates shows the latest filing check.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 32)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Private desk")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showConnection = true } label: {
                    Image(systemName: owner.isConnected ? "lock.open" : "lock").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(owner.isConnected ? "Private workspace connected" : "Connect private workspace")
            }
        }
        // The spinner stays until the reads this pull started or joined have finished or failed.
        // A failed refresh keeps the earlier list with its original read time; nothing is retried.
        .refreshable { await owner.refreshDrafts(symbols: prioritySymbols) }
        .task(id: "\(owner.isConnected)|\(prioritySymbols.joined(separator: ","))") { owner.loadMissingLists(prioritySymbols) }
        .task(id: figureKey) { await loadFigures() }
    }

    // MARK: Lead figures on the desk

    /// The newest stored version per priority company, in order: changes as lists arrive.
    private var figureKey: String {
        "\(owner.sessionID)|" + priority.map { company in
            guard let newest = owner.listings[company.symbol]?.items.first, !newest.isAccessRedacted else { return "-" }
            return newest.versionId
        }.joined(separator: ",")
    }

    /// Everything a desk row shows, resolved once per render. Each draft is validated at most
    /// twice here (saved copy, then this session's read), not once per label.
    private func deskItem(_ company: ResearchCompany) -> OwnerDeskItem {
        let coverage = owner.coverage(company.symbol)
        if case .stored(let summary, _, _, _) = coverage {
            if let saved = owner.availableSavedDraft(summary.versionId), summary.matches(saved, company: company) {
                return OwnerDeskItem(company: company, coverage: coverage, readable: saved, savedReadable: true)
            }
            let read = figures.readable(company.symbol, summary.versionId, in: owner)
            return OwnerDeskItem(company: company, coverage: coverage,
                                 readable: read.flatMap { summary.matches($0, company: company) ? $0 : nil },
                                 savedReadable: false)
        }
        if case .savedOnly(let snapshot, _) = coverage, let saved = owner.availableSavedDraft(snapshot.id),
           saved.company.symbol == company.symbol, saved.company.cik == company.cik {
            return OwnerDeskItem(company: company, coverage: coverage, readable: saved, savedReadable: true)
        }
        return OwnerDeskItem(company: company, coverage: coverage, readable: nil, savedReadable: false)
    }

    /// Reads each priority company's newest stored draft once, one at a time, so its row can show
    /// the same exact figure the company page leads with. Uses the store's desk read, which is
    /// separate from the foreground reader's detail request and never cancels or replaces it.
    /// Reads stored drafts only; nothing is retried. Stops on cancellation or a session change,
    /// and everything it holds is dropped when the session changes.
    private func loadFigures() async {
        guard owner.isConnected else { return }
        let session = owner.sessionID
        figures.adopt(session)
        for company in priority {
            guard !Task.isCancelled, owner.isConnected, owner.sessionID == session else { return }
            // Readable, not merely present: an entry that has expired is read again once, and
            // a request that already failed is left alone.
            guard let summary = owner.listings[company.symbol]?.items.first, !summary.isAccessRedacted else { continue }
            let id = summary.versionId
            let saved = owner.availableSavedDraft(id).map { summary.matches($0, company: company) } == true
            let cached = figures.readable(company.symbol, id, in: owner).map { summary.matches($0, company: company) } == true
            guard !saved, !cached, !figures.hasFailed(company.symbol, id) else { continue }
            do {
                let draft = try await owner.readDraftForDesk(symbol: company.symbol, versionID: id)
                // A result from an earlier session, or one that arrives after leaving, is discarded.
                guard !Task.isCancelled, owner.sessionID == session, figures.session == session else { return }
                if summary.matches(draft, company: company) {
                    figures.store(draft, requestedSymbol: company.symbol, session: session)
                } else {
                    figures.noteFailure(company.symbol, id, session: session)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, owner.sessionID == session, figures.session == session else { return }
                // A failed read is not retried; the row simply shows no figure.
                figures.noteFailure(company.symbol, id, session: session)
            }
        }
    }

    /// When the lists on screen were read from the owner server, to the second, so a refresh
    /// that worked is visible and one that failed leaves the earlier time standing.
    private var readLine: String? {
        let times = prioritySymbols.compactMap { owner.listings[$0]?.inspectedAt }.compactMap { ResearchDate.parse($0) }
        guard let oldest = times.min(), let newest = times.max() else { return nil }
        let clock: (Date) -> String = { $0.formatted(date: .omitted, time: .standard) }
        let checking = prioritySymbols.contains { owner.loadingSymbols.contains($0) } ? " Checking again…" : ""
        return (newest.timeIntervalSince(oldest) < 2 ? "Private briefs checked at \(clock(newest))."
                : "Private briefs checked between \(clock(oldest)) and \(clock(newest)).") + checking
    }

    /// A refresh that failed is stated once, above the rows it affects. What is shown is what
    /// was read earlier, with that time; nothing is retried or substituted.
    @ViewBuilder private var refreshFailureNotice: some View {
        let failed = prioritySymbols.filter { owner.listErrors[$0] != nil }
        if owner.isConnected, !failed.isEmpty {
            let messages: [String] = {
                var seen = Set<String>()
                return failed.compactMap { owner.listErrors[$0] }.filter { seen.insert($0).inserted }
            }()
            let retained = failed.compactMap { owner.listings[$0]?.inspectedAt }.min()
            let scope = failed.count == prioritySymbols.count ? "your companies" : failed.joined(separator: ", ")
            let kept = retained.flatMap { ResearchDate.parse($0) }.map { " Showing what was read at \($0.formatted(date: .omitted, time: .standard))." }
                ?? " Nothing had been read for \(failed.count == 1 ? "it" : "them") yet."
            NoticeView(text: "Couldn't refresh \(scope).\(kept) \(messages.joined(separator: " ")) Pull down to try again.",
                       symbol: "exclamationmark.triangle", tone: .caution)
        }
    }

    @ViewBuilder private var connectionLine: some View {
        switch owner.connection {
        case .connected:
            VStack(alignment: .leading, spacing: 3) {
                // The original read time of what is on screen. It changes only when a read succeeds.
                if let readLine {
                    Text(readLine).font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.ink).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Pull down to reload your stored research. Use Check SEC filings for filing notices.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        case .connecting:
            Label("Connecting to the owner server…", systemImage: "arrow.triangle.2.circlepath")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        case .disconnected:
            connectPrompt(owner.saved.isEmpty ? "Connect to see your companies' briefs. The original filings are available now."
                                             : "Read your saved versions now, or reconnect for more research.",
                          button: "Connect")
        case .failed(let message):
            connectPrompt("\(message) Nothing was substituted.", button: "Reconnect", caution: true)
        }
    }

    private func connectPrompt(_ text: String, button: String, caution: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NoticeView(text: text, symbol: caution ? "exclamationmark.triangle" : "lock", tone: caution ? .caution : .neutral)
            Button(button) { showConnection = true }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private var registry: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { showRegistry.toggle() } } label: {
                HStack(spacing: 8) {
                    Text("Other companies (\(others.count))").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.down").font(.kea(.caption2, weight: .bold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(showRegistry ? 180 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showRegistry ? "Expanded" : "Collapsed")
            if showRegistry {
                VStack(alignment: .leading, spacing: 0) {
                    Text(owner.isConnected ? "Listed by the owner server. A listing is not coverage; each is checked when you open it."
                                           : "The built-in list. Nothing has been checked for these.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 4)
                    ForEach(others.filter { company in !savedElsewhere.contains { $0.symbol == company.symbol } }) { company in
                        OwnerDeskRow(item: OwnerDeskItem(company: company, coverage: owner.coverage(company.symbol), readable: nil, savedReadable: false))
                        Hairline(inset: 54)
                    }
                }
                .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
    }
}

/// One-tap return to the saved version being read.
struct OwnerResumeRow: View {
    let snapshot: OwnerSavedSnapshot

    var body: some View {
        NavigationLink(value: OwnerRoute.draft(symbol: snapshot.draft.company.symbol, versionID: snapshot.id, preferSaved: true)) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.uturn.forward").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    .frame(width: 28, height: 28).background(Palette.raised, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Continue reading").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    Text(snapshot.draft.draft.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text("\(snapshot.draft.company.symbol) · saved privately \(ResearchDate.age(snapshot.savedAt))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).padding(.top, 8).accessibilityHidden(true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Continue reading. \(snapshot.draft.draft.title). \(snapshot.draft.company.name), private brief, review not verified.")
        .accessibilityHint("Opens the version saved on this device at your last position")
    }
}

/// Drafts this workspace has already read in the current owner session, so the desk row,
/// the company card and the reader can show the same held draft without asking again.
///
/// - Keyed by the *requested* symbol and version. The owner API projects the requested symbol
///   into `company`, so one version read as GOOGL is a different wrapper from the same version
///   read as GOOG; a hit must match the company it was asked for. The DTO is kept unchanged.
/// - Presence is never readability: callers use `readable`, which applies the store's current
///   validation and expiry on every use. A hit is not a new validation receipt.
/// - Bounded: a fixed number of entries, a byte budget measured on the encoded DTO, and a
///   fixed number of remembered failures. Oldest entries go first. Screens that are showing a
///   held draft pin their own copy, so eviction cannot take a draft from under a reader.
/// - Memory only, for the lifetime of the open workspace; dropped when the session changes.
@MainActor
final class OwnerDeskFigures: ObservableObject {
    struct Key: Hashable {
        let symbol: String
        let versionID: String
    }

    static let maxEntries = 12
    static let maxBytes = 1_500_000
    static let maxFailures = 48

    @Published private(set) var drafts: [Key: OwnerDraft] = [:]
    private var order: [Key] = []
    private var sizes: [Key: Int] = [:]
    private var failures: [Key] = []
    private(set) var session: UUID?

    /// Starts over when the session is not the one these drafts came from.
    func adopt(_ session: UUID) {
        guard self.session != session else { return }
        self.session = session
        drafts = [:]; order = []; sizes = [:]; failures = []
    }

    /// Keeps a draft exactly as read, only under the symbol and version it was requested for.
    func store(_ draft: OwnerDraft, requestedSymbol: String, session: UUID) {
        adopt(session)
        guard draft.company.symbol == requestedSymbol, let bytes = try? JSONEncoder().encode(draft).count,
              bytes <= Self.maxBytes else { return }
        let key = Key(symbol: requestedSymbol, versionID: draft.versionId)
        var kept = drafts
        kept[key] = draft
        sizes[key] = bytes
        order.removeAll { $0 == key }
        order.append(key)
        failures.removeAll { $0 == key }
        while order.count > Self.maxEntries || order.reduce(0, { $0 + (sizes[$1] ?? 0) }) > Self.maxBytes, let oldest = order.first {
            order.removeFirst()
            kept[oldest] = nil
            sizes[oldest] = nil
        }
        drafts = kept
    }

    /// A held draft that may be shown right now: connected, same session, the requested company,
    /// and accepted by the store's current validation and expiry. Does not change the cache.
    func readable(_ symbol: String, _ versionID: String, in owner: OwnerResearchStore) -> OwnerDraft? {
        guard owner.isConnected, session == owner.sessionID,
              let draft = drafts[Key(symbol: symbol, versionID: versionID)],
              draft.company.symbol == symbol, draft.versionId == versionID else { return nil }
        return owner.availableDraft(draft)
    }

    /// Remembers that a read for this request failed, so the desk does not ask again by itself.
    func noteFailure(_ symbol: String, _ versionID: String, session: UUID) {
        adopt(session)
        let key = Key(symbol: symbol, versionID: versionID)
        failures.removeAll { $0 == key }
        failures.append(key)
        if failures.count > Self.maxFailures { failures.removeFirst(failures.count - Self.maxFailures) }
        // An entry that failed to refresh or is no longer readable is not worth holding.
        if drafts[key] != nil {
            var kept = drafts
            kept[key] = nil
            drafts = kept
            sizes[key] = nil
            order.removeAll { $0 == key }
        }
    }

    func hasFailed(_ symbol: String, _ versionID: String) -> Bool {
        failures.contains(Key(symbol: symbol, versionID: versionID))
    }
}

/// One desk row's resolved content.
struct OwnerDeskItem {
    let company: ResearchCompany
    let coverage: OwnerCoverage
    /// The row's draft when its text may be shown now: the saved copy, else this session's read.
    let readable: OwnerDraft?
    /// True when `readable` is the copy saved on this device.
    let savedReadable: Bool
}

/// A company on the desk. Opens its newest available private draft directly, else its page.
struct OwnerDeskRow: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: OwnerDeskItem
    private var company: ResearchCompany { item.company }
    private var coverage: OwnerCoverage { item.coverage }
    /// The draft's exact lead comparison, when it has one and has been read.
    private var figure: (comparison: ResearchComparison, context: String)? {
        guard let draft = item.readable, let comparison = draft.comparisons.first else { return nil }
        return (comparison, draft.numberContext("desk"))
    }
    @ScaledMetric(relativeTo: .title2) private var figureSize: CGFloat = 24

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            primaryRow
            if draftID != nil {
                NavigationLink(value: OwnerRoute.company(company.symbol)) {
                    Text("Company & financials")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityLabel("Company page and financials for \(company.name)")
            }
        }
    }

    private var primaryRow: some View {
        NavigationLink(value: destination) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    // Name and title share the line with the figure; the status runs full width beneath.
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                            Text(company.name).font(.kea(.headline)).foregroundStyle(Palette.ink)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            if let headline {
                                Text(headline).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                                    .multilineTextAlignment(.leading).lineLimit(typeSize.isAccessibilitySize ? 4 : 3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if !typeSize.isAccessibilitySize {
                            Spacer(minLength: 4)
                            if let figure {
                                figureView(figure, alignment: .trailing)
                            } else {
                                Image(systemName: "chevron.right").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.faint)
                                    .padding(.top, 4).accessibilityHidden(true)
                            }
                        }
                    }
                    if typeSize.isAccessibilitySize, let figure { figureView(figure, alignment: .leading) }
                    Text(status).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        // The row's figure is the same exact amount the reader leads with; the row opens into it.
        .ownerHeroSource(draftID ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([company.name, "ticker \(company.symbol)", headline.map { "Private brief, review not verified. \($0)" },
                             figure.map { "Calculated, not reviewed. \($0.comparison.explanation)" }, status].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint(draftID == nil ? "Opens this company's research and original filings" : "Opens the private brief")
    }

    /// The exact signed result with its metric and comparison named beside it. Monochrome:
    /// the sign is in the string, and nothing is colored as good or bad.
    private func figureView(_ figure: (comparison: ResearchComparison, context: String), alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            FinancialNumberText(text: "\(figure.comparison.signedResult)%", value: Decimal(string: figure.comparison.result),
                                contextID: "\(figure.context)|\(figure.comparison.id)|result")
                .font(.display(size: min(figureSize, 44), weight: .light)).foregroundStyle(Palette.ink)
            Text("\(figure.comparison.current.metricLabel) · YoY").font(.kea(.caption)).foregroundStyle(Palette.muted)
                .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
            // The named period is part of the number.
            Text("\(figure.comparison.current.periodType == "year" ? "Year" : "Quarter") to \(ResearchDate.display(figure.comparison.current.periodEnd))")
                .font(.kea(.caption2)).foregroundStyle(Palette.muted).monospacedDigit()
                .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: alignment == .trailing ? 132 : .infinity, alignment: alignment == .trailing ? .trailing : .leading)
        .padding(.top, 2)
    }

    /// The version this row opens, when it opens a draft.
    private var draftID: String? {
        if case .draft(_, let versionID, _) = destination { versionID } else { nil }
    }

    private var destination: OwnerRoute {
        switch coverage {
        case .stored(let summary, _, _, _) where !summary.isAccessRedacted || item.savedReadable:
            return .draft(symbol: company.symbol, versionID: summary.versionId, preferSaved: item.savedReadable)
        case .savedOnly(let snapshot, _) where item.savedReadable:
            return .draft(symbol: company.symbol, versionID: snapshot.id, preferSaved: true)
        default:
            return .company(company.symbol)
        }
    }

    private var headline: String? { item.readable?.draft.title }

    private var status: String {
        switch coverage {
        case .stored(let summary, let more, _, _):
            // A failed refresh is stated once above the rows, with the time of what is shown.
            let saved = owner.isSaved(summary.versionId) ? " · saved privately" : ""
            let extra = more > 0 ? " · \(more) more stored" : ""
            return "Brief generated \(ResearchDate.age(summary.generatedAt))\(saved)\(extra)"
        case .savedOnly(let snapshot, let serverHasNone):
            guard item.savedReadable else { return "Saved copy unavailable · original filings" }
            return "Saved privately \(ResearchDate.age(snapshot.savedAt))" + (serverHasNone ? " · none stored on the server now" : "")
        case .none:
            return "No brief yet · original filings"
        case .checking: return "Loading research briefs…"
        case .notChecked: return "Not checked yet · original filings"
        case .notConnected: return "Not checked · original filings"
        case .failed: return "Couldn't check · original filings"
        }
    }
}

// MARK: - Company page (real content only)

/// One company inside the workspace: its newest available private draft led by an anchored
/// figure, the stored and saved versions, and the issuer's original filings. With no draft it
/// says exactly what is missing. Never samples, zeroes or a claimed update.
struct OwnerCompanyPage: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ownerSyntheticFixture) private var fixture
    let symbol: String
    @Binding var showConnection: Bool

    private var company: ResearchCompany? { owner.ownerCompany(symbol) }
    private var list: OwnerDraftListResponse? { owner.listings[symbol] }
    private var stored: [OwnerDraftSummary] { list?.items ?? [] }
    private var savedHere: [OwnerSavedSnapshot] { owner.savedSnapshots(symbol: symbol) }
    private var savedNotListed: [OwnerSavedSnapshot] { savedHere.filter { snapshot in !stored.contains { $0.versionId == snapshot.id } } }

    @EnvironmentObject private var figures: OwnerDeskFigures
    /// This page's own copy of the draft it is showing, with the session that supplied it, so
    /// the shared cache can evict without blanking the card.
    @State private var hero: (draft: OwnerDraft, session: UUID)?
    @State private var heroFailure: (versionID: String, message: String)?
    @State private var heroLoading = false
    @State private var heroAttempt = 0

    /// The newest stored draft as this page may show it now: its own pinned copy, else the
    /// shared one. Both must be for this company and version and pass current validation.
    private func heldNewest(_ versionID: String) -> OwnerDraft? {
        if owner.isConnected, let hero, hero.session == owner.sessionID, hero.draft.versionId == versionID,
           hero.draft.company.symbol == symbol, let draft = owner.availableDraft(hero.draft) { return draft }
        return figures.readable(symbol, versionID, in: owner)
    }

    /// The best complete draft available without another tap.
    private var lead: (draft: OwnerDraft, saved: OwnerSavedSnapshot?)? {
        guard let company else { return nil }
        if let newest = stored.first {
            if let draft = owner.availableSavedDraft(newest.versionId), newest.matches(draft, company: company) {
                return (draft, owner.savedSnapshot(newest.versionId))
            }
            if let draft = heldNewest(newest.versionId), newest.matches(draft, company: company) { return (draft, nil) }
            return nil
        }
        for snapshot in savedHere {
            if let draft = owner.availableSavedDraft(snapshot.id), draft.company.cik == company.cik {
                return (draft, snapshot)
            }
        }
        return nil
    }

    var body: some View {
        ScrollView {
            // Resolved once per render: each use would otherwise validate the draft again.
            let lead = self.lead
            VStack(alignment: .leading, spacing: 22) {
                if let company {
                    identity(company)
                    OwnerSyntheticBanner()
                    if fixture == nil { CompanyMarketSection(company: company) }
                    if !company.cik.isEmpty { financials(company) }
                    if fixture == nil { CompanyAboutSection(company: company) }
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Research briefs",
                                      trailing: owner.isConnected && !owner.loadingSymbols.contains(symbol) ? ("Check again", { owner.loadDrafts(symbol: symbol) }) : nil)
                        OwnerDraftTag(text: "AI-generated · review not verified")
                        content(company, lead: lead)
                    }
                    if owner.isConnected {
                        if let newest = stored.first,
                           OwnerResearchJobStore.key(company: company, filingID: newest.eventId, previousVersionID: newest.versionId) != nil {
                            let source = lead?.draft.eventId == newest.eventId ? lead?.draft.sources.first : nil
                            OwnerFilingResearchAction(company: company, filingID: newest.eventId,
                                sourceLabel: source?.title ?? "Filing behind the newest brief",
                                filedAt: source?.publishedAt, originalURL: source?.originalURL)
                        }
                        OwnerFilingCheckSection(companies: [company])
                    }
                    originals(company, hasLead: lead != nil)
                } else {
                    SectionStatusView(status: .unavailable, title: "\(symbol) isn't in the owner registry",
                                      message: "No company with this ticker is listed, so nothing can be shown for it.")
                }
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 32)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle(symbol)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { OwnerCloseButton() } }
        .task(id: "\(owner.isConnected)|\(symbol)") { owner.loadMissingLists([symbol]) }
        .task(id: "\(owner.sessionID)|\(stored.first?.versionId ?? "-")|\(heroAttempt)") { await loadHero() }
        .onChange(of: owner.sessionID) { _, _ in hero = nil; heroFailure = nil }
        // If what was showing stops being readable (source access ended, or the session's copy
        // is gone), ask once. A failure then is stated; it is never left as "Opening…".
        .onChange(of: needsHero) { _, needed in if needed, !heroLoading, heroFailure == nil { heroAttempt += 1 } }
    }

    /// Connected, a newest stored version is listed, and nothing readable is held for it.
    private var needsHero: Bool {
        owner.isConnected && stored.first?.isAccessRedacted == false && lead == nil
    }

    /// One read of the newest stored draft for this page's figure. Not retried on its own.
    private func loadHero() async {
        guard owner.isConnected, let newest = stored.first, !newest.isAccessRedacted, let company else { return }
        if let saved = owner.availableSavedDraft(newest.versionId), newest.matches(saved, company: company) { return }
        let session = owner.sessionID
        if let draft = heldNewest(newest.versionId), newest.matches(draft, company: company) {
            // Pin what is about to be shown, before the shared cache can evict it.
            hero = (draft, session)
            return
        }
        heroFailure = nil
        heroLoading = true
        defer { heroLoading = false }
        do {
            let draft = try await owner.readDraftForDesk(symbol: symbol, versionID: newest.versionId)
            guard !Task.isCancelled, owner.sessionID == session else { return }
            guard newest.matches(draft, company: company) else {
                heroFailure = (newest.versionId, "The private desk returned a different brief than the one requested.")
                return
            }
            hero = (draft, session)
            figures.store(draft, requestedSymbol: symbol, session: session)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, owner.sessionID == session else { return }
            figures.noteFailure(symbol, newest.versionId, session: session)
            heroFailure = (newest.versionId, (error as? LocalizedError)?.errorDescription ?? "Private research could not be loaded.")
        }
    }

    private func identity(_ company: ResearchCompany) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            Text(company.displayName).font(.display(.title, weight: .bold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("\(company.name), ticker \(company.symbol)")
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func financials(_ company: ResearchCompany) -> some View {
        NavigationLink {
            OwnerFinancialHistoryView(company: company)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Financials").font(.kea(.headline)).foregroundStyle(Palette.ink)
                    Text("Reported annual and quarterly figures").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func content(_ company: ResearchCompany, lead: (draft: OwnerDraft, saved: OwnerSavedSnapshot?)?) -> some View {
        if let lead {
            OwnerDraftHero(draft: lead.draft, saved: lead.saved)
            staleNote
            versions(company, hasLead: true)
        } else if let newest = stored.first {
            // The list answered; the newest detail is on its way or failed.
            if let heroFailure, heroFailure.versionID == newest.versionId {
                problem(title: "The latest brief couldn't be opened", message: heroFailure.message) { heroAttempt += 1 }
            } else if heroLoading || !owner.isConnected {
                loading("Opening the latest brief…")
            } else {
                // Nothing in flight and nothing readable: say so, with the way forward.
                problem(title: "The latest brief can't be shown now",
                        message: "Its text is not available at the moment, usually because source access has ended.") { heroAttempt += 1 }
            }
            versions(company, hasLead: false)
        } else {
            switch owner.coverage(symbol) {
            case .none(let inspectedAt, let refreshError):
                SectionStatusView(status: .empty, title: "No brief for \(symbol) yet",
                                  message: "Checked \(ownerClock(inspectedAt)). Open the original filings below to keep researching \(company.name).")
                if let refreshError {
                    NoticeView(text: "A later check failed, so this answer is from \(ownerClock(inspectedAt)). \(refreshError)", symbol: "exclamationmark.triangle", tone: .caution)
                }
                actions { checkAgain }
                if let notes = list?.warnings, !notes.isEmpty { OwnerLimitsDisclosure(title: "About Kea’s briefs", notes: notes) }
            case .notConnected:
                SectionStatusView(status: .unavailable, title: "Private workspace not connected",
                                  message: "Connect to open briefs for \(company.name), or read the original filings below.")
                actions { Button("Connect") { showConnection = true }.buttonStyle(SecondaryButtonStyle()) }
            case .failed(let message):
                problem(title: "Couldn't load research briefs", message: message) { owner.loadDrafts(symbol: symbol) }
            case .savedOnly:
                // A saved copy exists but can no longer be shown (for example, source access expired).
                SectionStatusView(status: .unavailable, title: "Your saved version is unavailable",
                                  message: "A private version for \(symbol) is preserved on this device, but its text can't be shown now, usually because source access has expired. Nothing was deleted. The original filings are below.")
                savedUnavailableRows
            case .checking, .notChecked, .stored:
                loading("Checking research for \(symbol)…")
            }
        }
    }

    private func loading(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text).font(.kea(.footnote)).foregroundStyle(Palette.muted).accessibilityAddTraits(.updatesFrequently)
            SkeletonCard()
        }
    }

    /// A failure is stated as a failure, with the next real thing to do. Nothing is substituted.
    @ViewBuilder private func problem(title: String, message: String, retry: @escaping () -> Void) -> some View {
        SectionStatusView(status: .unavailable, title: title, message: message)
        actions {
            Button("Try again", action: retry).buttonStyle(SecondaryButtonStyle())
            Button("Connection") { showConnection = true }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func actions<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let buttons = content()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(alignment: .leading, spacing: 10) { buttons }
        }
    }

    private var checkAgain: some View {
        Button("Check again") { owner.loadDrafts(symbol: symbol) }.buttonStyle(SecondaryButtonStyle())
    }

    /// When the figure shown is not from a current server answer, say so beside it.
    @ViewBuilder private var staleNote: some View {
        if let error = owner.listErrors[symbol], let list {
            NoticeView(text: "Couldn’t refresh private briefs. Showing the list from \(ownerClock(list.inspectedAt)). \(error)",
                       symbol: "exclamationmark.triangle", tone: .caution)
        } else if list == nil, let error = owner.listErrors[symbol] {
            NoticeView(text: "Showing the version saved on this device. Couldn’t check private briefs. \(error)",
                       symbol: "exclamationmark.triangle", tone: .caution)
        } else if list == nil, !owner.isConnected {
            NoticeView(text: "Showing your saved version. Connect to check for newer research.", symbol: "lock")
        } else if let list, list.items.isEmpty {
            NoticeView(text: "Showing your saved brief. The server has no additional briefs for \(symbol).", symbol: "archivebox")
        }
    }

    @ViewBuilder private func versions(_ company: ResearchCompany, hasLead: Bool) -> some View {
        let newestFiling = stored.first.flatMap { newest in
            OwnerResearchJobStore.key(company: company, filingID: newest.eventId, previousVersionID: newest.versionId)?.filingID
        }
        let rows = stored.count + savedNotListed.count
        if rows > 1 || (!hasLead && rows > 0) || list?.hasMore == true {
            VStack(alignment: .leading, spacing: 0) {
                Text("Versions").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    .padding(.top, 4).accessibilityAddTraits(.isHeader)
                ForEach(Array(stored.enumerated()), id: \.element.id) { index, summary in
                    let saved = owner.availableSavedDraft(summary.versionId).flatMap { summary.matches($0, company: company) ? $0 : nil }
                    let connected = heldNewest(summary.versionId).flatMap { summary.matches($0, company: company) ? $0 : nil }
                    let filingMarks = index > 0 && summary.eventId == newestFiling ? ["Same SEC filing as latest brief"] : []
                    let date = "Generated \(ownerClock(summary.generatedAt))"
                    if summary.isAccessRedacted, saved == nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Brief unavailable").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text(date).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    } else {
                        OwnerVersionRow(route: .draft(symbol: symbol, versionID: summary.versionId, preferSaved: saved != nil),
                                        title: (saved ?? connected)?.draft.title ?? "Private brief", detail: date,
                                        marks: (index == 0 ? ["Newest stored"] : []) + filingMarks + (saved != nil ? ["Saved privately"] : []))
                    }
                    Hairline()
                }
                ForEach(savedNotListed) { snapshot in
                    if let draft = owner.availableSavedDraft(snapshot.id) {
                        OwnerVersionRow(route: .draft(symbol: symbol, versionID: snapshot.id, preferSaved: true),
                                        title: draft.draft.title, detail: "Generated \(ownerClock(draft.provenance.completedAt))",
                                        marks: ["Saved privately \(ResearchDate.age(snapshot.savedAt))", "On this device"])
                        Hairline()
                    }
                }
                savedUnavailableRows
                if list?.hasMore == true {
                    Text("Showing the three newest briefs. Your saved versions are also available.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).padding(.top, 8)
                }
                Text("Your saves reopen the exact version you read.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).padding(.top, 8)
            }
        }
    }

    /// Saved copies whose text can no longer be shown: metadata only, never the saved title or text.
    @ViewBuilder private var savedUnavailableRows: some View {
        ForEach(savedHere.filter { owner.availableSavedDraft($0.id) == nil }) { snapshot in
            VStack(alignment: .leading, spacing: 4) {
                Text("Saved version unavailable").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Text("Saved privately \(snapshot.savedAt.formatted(date: .abbreviated, time: .shortened)). Preserved on this device; its text can't be shown now.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
            Hairline()
        }
    }

    private func originals(_ company: ResearchCompany, hasLead: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Original sources", detail: "SEC filings and the issuer's own materials.")
            if company.edgarURL != nil, !company.cik.isEmpty {
                // With no readable draft, the originals are the main thing this page offers.
                OwnerOriginalLink(title: "Filing index on SEC EDGAR", company: company, prominent: !hasLead)
                Text("SEC issuer (CIK) \(company.cik)").font(.mono(.caption)).foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                Text("No SEC issuer identifier is listed for \(company.symbol).").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            OwnerInvestorRelationsLink(company: company)
        }
    }
}

/// Link to the company's investor relations site; hidden inside the synthetic gallery.
struct OwnerInvestorRelationsLink: View {
    @Environment(\.ownerSyntheticFixture) private var fixture
    let company: ResearchCompany

    var body: some View {
        if fixture == nil, let url = company.investorRelationsURL {
            SafariLinkButton(title: "Company investor relations", url: url, prominent: false)
        }
    }
}

/// Link to an issuer's SEC filing index. Disabled, and says so, inside the synthetic gallery.
struct OwnerOriginalLink: View {
    @Environment(\.ownerSyntheticFixture) private var fixture
    let title: String
    let company: ResearchCompany
    let prominent: Bool

    var body: some View {
        if fixture != nil {
            Text("Links are disabled in synthetic fixtures.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
        } else if let url = company.edgarURL, !company.cik.isEmpty {
            SafariLinkButton(title: title, url: url, prominent: prominent)
        }
    }
}

/// One brief version row with its title, detail and status marks; opens an `OwnerRoute`.
struct OwnerVersionRow: View {
    let route: OwnerRoute
    let title: String
    let detail: String
    let marks: [String]
    var open: ((OwnerRoute) -> Void)? = nil

    var body: some View {
        Group {
            if let open {
                Button { open(route) } label: { label }
            } else {
                NavigationLink(value: route) { label }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(open == nil ? [] : [.isButton])
        .accessibilityLabel(([title, detail] + marks).joined(separator: ". ") + ". Private brief, review not verified.")
        .accessibilityHint("Opens this version")
    }

    private var label: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                metaLine([detail] + marks).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint)
                .padding(.top, 4).accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// Server-supplied limitations, verbatim, one disclosure away.
struct OwnerLimitsDisclosure: View {
    let title: String
    let notes: [String]
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(title).font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.down").font(.kea(.caption2, weight: .bold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(expanded ? 180 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(notes, id: \.self) { NoticeView(text: $0, symbol: "info.circle") }
                }
                .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
    }
}

// MARK: - Hero: the anchored figure

/// The first screen of value: an exact calculated figure when available, then a qualified
/// explanation or a short source statement. Full tables stay in the exact-version reader.
struct OwnerDraftHero: View {
    let draft: OwnerDraft
    let saved: OwnerSavedSnapshot?

    private var content: OwnerBriefPresentation.HeroContent {
        OwnerBriefPresentation.heroContent(draft, summaryIsTable: OwnerQuotedText.isTableRow(draft.draft.summary))
    }

    var body: some View {
        NavigationLink(value: OwnerRoute.draft(symbol: draft.company.symbol, versionID: draft.versionId, preferSaved: saved != nil)) {
            VStack(alignment: .leading, spacing: 14) {
                Text(draft.draft.title).font(.display(.title3)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if let comparison = draft.comparisons.first {
                    OwnerLeadFigure(comparison: comparison, context: draft.numberContext(saved == nil ? "hero" : "hero-saved"))
                    Hairline()
                }
                switch content {
                case .interpretation(let claim):
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Possible interpretation · AI-written · not reviewed")
                            .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(claim.text).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text(claim.qualifier).font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .sourceStatement(let statement):
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Source statement").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        OwnerQuotedText(text: statement, font: .subheadline)
                    }
                case .sourceOverview:
                    if draft.comparisons.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Selected source brief").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                            Text("\(draft.sources.count) acquired \(draft.sources.count == 1 ? "excerpt" : "excerpts") · source statements only")
                                .font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                            Text("Open the brief for quotations, source context and limits.")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                metaLine(meta).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(saved?.anchor == nil ? "Read brief" : "Continue reading")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            }
            .surface()
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .ownerHeroSource(draft.versionId)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint("Opens the brief and its sources")
        .accessibilityAddTraits(.isButton)
    }

    /// The disclosure it covers first; when the draft was written second.
    private var meta: [String] {
        ["From \(draft.sourceLine)", "generated \(ResearchDate.age(draft.provenance.completedAt))"]
        + (saved.map { ["saved privately \(ResearchDate.age($0.savedAt))"] } ?? [])
    }

    private var spoken: String {
        var parts = ["AI-generated private brief, review not verified", draft.draft.title]
        if let comparison = draft.comparisons.first { parts.append(comparison.explanation) }
        switch content {
        case .interpretation(let claim):
            parts.append("Possible interpretation, AI-written, not reviewed: \(claim.text)")
            parts.append(claim.qualifier)
        case .sourceStatement(let statement): parts.append("Source statement: \(statement)")
        case .sourceOverview:
            if draft.comparisons.isEmpty { parts.append("Selected source brief. \(draft.sources.count) acquired excerpts, source statements only. Open for quotations.") }
        }
        parts.append(contentsOf: meta)
        return parts.joined(separator: ". ")
    }
}

/// One exact year-over-year result, large and light, with its two dated inputs aligned beneath.
/// Supplied strings only: nothing is recomputed, rounded, regrouped or colored good/bad.
struct OwnerLeadFigure: View {
    let comparison: ResearchComparison
    let context: String
    @ScaledMetric(relativeTo: .largeTitle) private var resultSize: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(comparison.current.metricLabel) · year over year")
                    .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                FinancialNumberText(text: "\(comparison.signedResult)%", value: Decimal(string: comparison.result),
                                    contextID: "\(context)|\(comparison.id)|result")
                    .font(.display(size: min(resultSize, 84), weight: .light)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                input("Current", comparison.current)
                Hairline()
                input("Previous", comparison.previous)
            }
            Text("Calculated from two cited figures · \(comparison.current.accountingBasis == "not_applicable" ? "basis not applicable" : comparison.current.accountingBasis) · not reviewed")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func input(_ role: String, _ figure: ResearchComparisonFigure) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 1) {
                Text(role).font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.ink)
                // The named period is part of the number.
                Text("\(ResearchDate.display(figure.periodStart)) – \(ResearchDate.display(figure.periodEnd))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            // Scale stays with the value: 5052 at scale 1,000,000 is not 5,052 dollars.
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                Text(figure.value).font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(figure.scaleLabel).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            .fixedSize()
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(role): \(figure.value) \(figure.scaleLabel), \(ResearchDate.display(figure.periodStart)) to \(ResearchDate.display(figure.periodEnd))")
    }
}

// MARK: - Connection

/// Explicit session entry. Remembering is opt-in and never reconnects by itself.
/// Tokens stay out of published state, ordinary persistence and reading-data exports.
struct OwnerConnectionView: View {
    var closePortfolioSetup: (() -> Void)? = nil
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var submitted = false
    @State private var entryError: String?
    @State private var showImporter = false
    @State private var stagedImport: OwnerConnectionImport?
    @State private var rememberConnection = false

    private var tokenLooksValid: Bool {
        token.count == 64 && token.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }
    }

    /// Classifies the already selected connection for recovery copy only; never grants an origin.
    private var usesRemoteHTTPS: Bool {
        guard let origin = OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: owner.server),
              origin.hasPrefix("https://"), let host = URL(string: origin)?.host else { return false }
        return host != "localhost" && host != "127.0.0.1"
    }

    var body: some View {
        Group {
            if let closePortfolioSetup { portfolioSetup(close: closePortfolioSetup) }
            else { connectionForm }
        }
        .canvasBackground()
        .onAppear {
            if address.isEmpty { address = owner.server }
        }
        .task { await owner.loadRememberedConnection() }
        .onDisappear { clearForm() }
        .onChange(of: owner.connection) { _, state in
            if submitted, state == .connected, owner.rememberedConnectionWarning == nil {
                if let closePortfolioSetup { closePortfolioSetup() } else { dismiss() }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { connect(sessionFile: url) }
            case .failure: entryError = "No connection file was read."
            }
        }
    }

    private var connectionForm: some View {
        Form {
            Section {
                Text("Research your companies").font(.display(.title2))
                Text("Read source-backed briefs, ask cited questions and save useful research on this device. These AI-generated briefs are private.")
                    .font(.kea(.subheadline)).foregroundStyle(.secondary)
            }
            Section("Status") {
                statusRow
                if owner.isConnected || owner.connection == .connecting {
                    Button(owner.canRememberConnection ? "Disconnect and forget connection" : "Disconnect", role: .destructive) { owner.disconnect() }
                }
            }
            if owner.canRememberConnection {
                rememberedConnection
                retentionChoice
            }
            if let warning = owner.rememberedConnectionWarning {
                Section {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                    Button("Forget remembered connection", role: .destructive) { owner.forgetRememberedConnection() }
                }
            }
            if let stagedImport {
                remoteReview(stagedImport)
            } else {
                Section {
                    Button(action: chooseFile) {
                        Label("Choose session file", systemImage: "doc.badge.gearshape")
                    }
                    .fontWeight(.semibold)
                } header: {
                    Text("Connect with a session file")
                } footer: {
                    Text(owner.canRememberConnection
                         ? "Choose your private owner session file. Local files connect directly; an HTTPS server is shown for review before its token is sent. The file is not copied. Remembering its verified connection is optional."
                         : "Choose your private owner session file. Local files connect directly; an HTTPS server is shown for review before its token is sent. The file is not copied. On this device the connection is kept in memory only: after the app restarts, choose the file again.")
                }
            }
            if let entryError {
                Section { Label(entryError, systemImage: "exclamationmark.triangle").font(.kea(.subheadline)).foregroundStyle(Palette.caution) }
            }
            if !owner.isConnected && owner.connection != .connecting && stagedImport == nil {
                Section {
                    TextField("http://127.0.0.1:8788", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.mono(.body, weight: .regular))
                        .accessibilityLabel("Owner server address")
                } header: {
                    Text("Or enter it manually · owner server")
                } footer: {
                    Text("Manual entry is local only: 127.0.0.1 or localhost. A physical iPhone needs a reachable HTTPS server and a session file reviewed above.")
                }
                Section {
                    SecureField("Session token", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.mono(.body, weight: .regular))
                        .accessibilityLabel("Session token")
                    Text(token.isEmpty ? "64 hexadecimal characters." : "\(token.count) of 64 characters\(token.count == 64 && !tokenLooksValid ? " · not hexadecimal" : "").")
                        .font(.kea(.caption)).foregroundStyle(tokenLooksValid || token.isEmpty ? Color.secondary : Palette.caution).monospacedDigit()
                } header: {
                    Text("Session token")
                } footer: {
                    Text(owner.canRememberConnection
                         ? "Memory-only unless you explicitly choose Remember above. The token is never shown again or included in reading-data export. Use the separate owner session token, never a model-provider key."
                         : "Kept in memory only on this device; after the app restarts, connect again. The token is never shown again or included in reading-data export. Use the separate owner session token, never a model-provider key.")
                }
                Section {
                    Button("Connect", action: connect).fontWeight(.semibold).disabled(!tokenLooksValid)
                } footer: {
                    Text("Connecting opens research already available to your private desk.")
                }
            }
            Section("What stays separate") {
                Label("Your private research stays separate from the public feed", systemImage: "rectangle.split.2x1")
                Label("Versions you save privately are stored apart from saved research and the reading-data export", systemImage: "archivebox")
                Label("Your owner session opens unpublished research", systemImage: "lock")
            }
            .font(.kea(.subheadline)).foregroundStyle(.secondary)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Connection")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") {
            clearForm()
            dismiss()
        }.fontWeight(.semibold) } }
    }

    private func portfolioSetup(close: @escaping () -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if owner.isConnected && !owner.brokerageAccessRejected {
                    Text("Kea is connected").font(.display(.title2))
                    if let warning = owner.rememberedConnectionWarning {
                        Text(warning).font(.kea(.subheadline)).foregroundStyle(Palette.caution)
                    }
                    Button("Show my portfolio", action: close).buttonStyle(PrimaryButtonStyle())
                } else if owner.connection == .connecting {
                    ProgressView("Connecting to Kea…").tint(Palette.focus)
                } else if let stagedImport {
                    Text("Review your connection").font(.display(.title2))
                    Text(stagedImport.displayOrigin).font(.mono(.subheadline, weight: .semibold))
                        .textSelection(.enabled).accessibilityLabel("Server origin: " + stagedImport.displayOrigin)
                    Text("Kea sends the connection credential only to this server. Continue if you recognize it.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    if owner.canRememberConnection {
                        Toggle("Remember connection on this iPhone", isOn: $rememberConnection)
                            .font(.kea(.body)).tint(Palette.focus)
                        Text("Save it to this iPhone’s Keychain for one-tap access next time.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    Button("Connect and show my portfolio") { confirmRemote(stagedImport) }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Choose a different file") { clearStagedImport(); chooseFile() }
                        .buttonStyle(SecondaryButtonStyle())
                } else {
                    Text("Get back to your holdings").font(.display(.title2))
                    Text("Choose your Kea connection file in Files. Accounts you already linked will appear after Kea connects.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    if case .failed(let message) = owner.connection {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.caution)
                    }
                    if let entryError {
                        Label(entryError, systemImage: "exclamationmark.triangle")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.caution)
                    }
                    Button(action: chooseFile) {
                        Label("Choose Kea connection file", systemImage: "doc.badge.gearshape")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("portfolio.connection.chooseFile")
                    Text("If you use Tailscale to reach Kea, turn it on first. The Mac hosting Kea needs to be awake.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            KeaPanelBar(title: "Restore linked accounts") { clearForm(); close() }
        }
        .privacySensitive()
    }

    private func chooseFile() {
        entryError = nil
        submitted = false
        showImporter = true
    }

    private func clearForm() {
        clearStagedImport()
        token = ""
        rememberConnection = false
        owner.cancelPendingConnectionRemembering()
    }

    /// Bounded, one-time read through the security-scoped URL the owner picked. The bytes are
    /// handed to the store and cleared here; nothing is copied, cached or echoed.
    private func connect(sessionFile url: URL) {
        entryError = nil
        submitted = false
        token = ""
        clearStagedImport()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var data = Data()
        defer { data.resetBytes(in: 0..<data.count); data.removeAll(keepingCapacity: false) }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            // One byte over the store's 4 KB limit is enough to refuse a larger file unread.
            data = try handle.read(upToCount: 4_097) ?? Data()
            guard !data.isEmpty, data.count <= 4_096 else {
                entryError = "That isn't a private owner session file. Nothing was sent."
                return
            }
            let choice = try OwnerConnectionImport(data: data)
            if choice.requiresReview {
                stagedImport = choice
            } else {
                defer { choice.discard() }
                try owner.connect(imported: choice, remember: rememberConnection)
                submitted = true
            }
        } catch let error as OwnerResearchError {
            entryError = "\(error.localizedDescription) Nothing was sent."
        } catch {
            entryError = "The session file couldn't be read. Nothing was sent."
        }
    }

    private func clearStagedImport() {
        stagedImport?.discard()
        stagedImport = nil
    }

    private func remoteReview(_ choice: OwnerConnectionImport) -> some View {
        Section {
            Text(choice.displayOrigin).font(.mono(.body, weight: .semibold))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Server origin: " + choice.displayOrigin)
            Text("Connecting sends this private session token to this exact HTTPS origin. Continue only for your intended owner server. System certificate validation stays enabled and redirects are refused.")
                .font(.kea(.subheadline)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Connect") { confirmRemote(choice) }
            .fontWeight(.semibold)
            .accessibilityHint("Sends the session token only to the exact server origin shown above")
            Button("Cancel", role: .cancel) { clearStagedImport() }
                .accessibilityHint("Discards the staged token and keeps the existing connection")
        } header: {
            Text("Review HTTPS server")
        } footer: {
            Text(owner.canRememberConnection
                 ? "Nothing has been sent by this import. Connecting reads the company directory; it does not start research, source checks or AI. Remember applies only after this exact connection is verified."
                 : "Nothing has been sent by this import. Connecting reads the company directory; it does not start research, source checks or AI. This connection is kept in memory only on this device.")
        }
    }

    private func confirmRemote(_ choice: OwnerConnectionImport) {
        entryError = nil
        stagedImport = nil
        defer { choice.discard() }
        do {
            try owner.connectRemote(approved: choice, remember: rememberConnection)
            submitted = true
        } catch {
            entryError = "The reviewed connection could not be started. Choose the connection file again."
        }
    }

    private func connect() {
        entryError = nil
        let submittedToken = token
        // Clear the field; optional Keychain storage still waits for verified opt-in authentication.
        token = ""
        do {
            try owner.connect(address: address.trimmingCharacters(in: .whitespacesAndNewlines), sessionToken: submittedToken, remember: rememberConnection)
            submitted = true
        } catch {
            entryError = (error as? LocalizedError)?.errorDescription ?? "The connection details aren't valid. Nothing was sent."
        }
    }

    private var retentionChoice: some View {
        Section {
            Toggle("Remember new connection on this iPhone", isOn: $rememberConnection)
                .accessibilityHint("Applies to a new file or manual connection. Reconnecting above keeps the existing remembered choice.")
        } header: {
            Text("New connection")
        } footer: {
            Text("Applies to new file or manual connections after verification. Requires a passcode; this Keychain item is not backed up or synced. A new connection with Remember off forgets the previous connection. Reconnect above keeps it. Your original file is unchanged.")
        }
    }

    @ViewBuilder private var rememberedConnection: some View {
        if let origin = owner.rememberedConnectionOrigin {
            Section {
                Text(origin).font(.mono(.body, weight: .semibold)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Remembered server origin: " + origin)
                if !owner.isConnected, owner.connection != .connecting {
                    Button {
                        clearStagedImport(); token = ""; entryError = nil
                        Task {
                            do {
                                try await owner.reconnectRemembered(expectedOrigin: origin)
                                submitted = true
                            } catch is CancellationError {
                            } catch {
                                entryError = "The remembered connection could not be started. Nothing was sent to a different origin. Unlock this iPhone, check the origin above, or choose a current session file."
                            }
                        }
                    } label: {
                        if owner.isReadingRememberedConnection { ProgressView("Opening saved connection…") }
                        else { Text("Reconnect to " + origin) }
                    }
                    .fontWeight(.semibold)
                    .disabled(owner.isReadingRememberedConnection)
                    .accessibilityHint("Sends the remembered session token only to the exact origin shown. It reads the directory and does not start AI.")
                }
                Button("Forget remembered connection", role: .destructive) { owner.forgetRememberedConnection() }
            } header: {
                Text("Remembered connection")
            } footer: {
                Text("Reconnect is explicit. HTTPS and no-redirect safeguards stay enabled. Forget keeps your live session and research; Disconnect also closes the session. Reading-data export and reset exclude this remembered connection.")
            }
        }
    }

    @ViewBuilder private var statusRow: some View {
        switch owner.connection {
        case .disconnected:
            Label("Not connected", systemImage: "lock").foregroundStyle(.secondary)
        case .connecting:
            Label("Connecting…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
        case .connected:
            Label("Connected to \(owner.server)", systemImage: "lock.open")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.caution)
            if usesRemoteHTTPS {
                Text("Check that your research server is online and its computer is awake. If you use a private network, make sure this device and the server are both connected. Then try connecting again below.")
                    .font(.kea(.subheadline)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Settings entry

/// Settings › Private owner workspace. Opening the workspace here also turns on its Today entry.
struct OwnerSettingsSection: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @AppStorage("owner.showOnToday") private var showOnToday = false
    @State private var start: OwnerWorkspaceStart?

    var body: some View {
        SettingsSection(title: "Private desk",
                        footer: "Your private, AI-generated briefs are stored separately on this device. Review is not verified.") {
            Button {
                showOnToday = true
                start = .desk
            } label: {
                SettingsRow(title: "Open private desk", symbol: "lock.doc", trailing: .value(status))
            }
            .buttonStyle(RowPressStyle())
            .fullScreenCover(item: $start) { OwnerWorkspaceView(start: $0) }
            Toggle(isOn: $showOnToday) {
                Text("Show on Today and company pages").font(.kea(.body)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The app accent is ink; a switch needs a color its knob can be seen against.
            .tint(Palette.focus)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .overlay(alignment: .bottom) { Hairline() }
            NavigationLink { OwnerSavedList() } label: {
                SettingsRow(title: "Privately saved versions", symbol: "archivebox", trailing: .value("\(owner.saved.count) of 20"))
            }
            .buttonStyle(RowPressStyle())
        }
    }

    private var status: String {
        switch owner.connection {
        case .disconnected: "Not connected"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .failed: "Needs attention"
        }
    }
}

// BEGIN FOUNDATION SAVED OPENING
/// The exact saved version a Privately saved row opens. Decided only from this device's copy and
/// the store's established access guard: nil while that copy can't be shown (for example, source
/// access has expired). Making it starts no request, generation or read marker.
struct OwnerSavedOpening: Equatable {
    let symbol: String
    let versionID: String
}

extension OwnerResearchStore {
    func savedOpening(_ versionID: String) -> OwnerSavedOpening? {
        guard let snapshot = savedSnapshot(versionID), availableSavedDraft(versionID) != nil else { return nil }
        return OwnerSavedOpening(symbol: snapshot.draft.company.symbol, versionID: snapshot.id)
    }
}
// END FOUNDATION SAVED OPENING

/// Review, open and remove private versions saved on this device.
struct OwnerSavedList: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var confirmRemoveAll = false
    @State private var failure: String?
    /// The saved version being read. The workspace is presented over this list, so closing it
    /// lands back here.
    @State private var start: OwnerWorkspaceStart?

    var body: some View {
        Form {
            if let warning = owner.persistenceWarning {
                Section { Label(warning, systemImage: "externaldrive.badge.exclamationmark").font(.kea(.subheadline)).foregroundStyle(Palette.caution) }
            }
            Section {
                if owner.saved.isEmpty {
                    Text("No private versions are saved on this device.").foregroundStyle(.secondary)
                }
                ForEach(owner.saved) { snapshot in
                    if let opening = owner.savedOpening(snapshot.id), let title = owner.availableSavedDraft(snapshot.id)?.draft.title {
                        Button { open(snapshot.id) } label: {
                            HStack(alignment: .center, spacing: 8) {
                                details(title: title, snapshot: snapshot)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .tint(Palette.ink)
                        .swipeActions { Button("Remove", role: .destructive) { remove([snapshot.id]) } }
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("Opens this exact saved version of \(opening.symbol) in your private workspace, also when not connected")
                        .accessibilityAction(named: "Remove") { remove([snapshot.id]) }
                    } else {
                        // An unavailable copy exposes no saved title or text and opens nothing.
                        details(title: "Saved version unavailable", snapshot: snapshot)
                            .swipeActions { Button("Remove", role: .destructive) { remove([snapshot.id]) } }
                            .accessibilityElement(children: .combine)
                            .accessibilityAction(named: "Remove") { remove([snapshot.id]) }
                    }
                }
            } footer: {
                Text("Each is the exact version you saved, with its original source and generation times. Opening one does not refresh it. Up to 20 are kept; nothing is removed automatically.")
            }
            if let failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle").font(.kea(.subheadline)).foregroundStyle(Palette.caution) }
            }
            if !owner.saved.isEmpty {
                Section {
                    Button("Remove all privately saved versions", role: .destructive) { confirmRemoveAll = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .navigationTitle("Privately saved")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Remove all privately saved versions?", isPresented: $confirmRemoveAll) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { remove(owner.saved.map(\.id)) }
        } message: {
            Text("This removes your saved copies from this device. Kea keeps the original briefs on your private desk.")
        }
        // The same isolated private reader as Continue. The reader applies the access guard again
        // and reads the saved copy, so nothing is requested or substituted.
        .fullScreenCover(item: $start) { OwnerWorkspaceView(start: $0) }
    }

    private func details(title: String, snapshot: OwnerSavedSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
            Text("\(snapshot.draft.company.symbol) · private brief · review not verified").font(.kea(.caption)).foregroundStyle(.secondary)
            Text("Saved \(snapshot.savedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.kea(.caption)).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    /// Checked again at the tap: access can end between drawing the row and opening it.
    private func open(_ versionID: String) {
        start = Self.start(versionID, in: owner)
    }

    /// The exact saved version, read from this device's copy in the isolated private reader. Saved
    /// search opens private results through this same rule.
    @MainActor static func start(_ versionID: String, in owner: OwnerResearchStore) -> OwnerWorkspaceStart? {
        guard let opening = owner.savedOpening(versionID) else { return nil }
        return .init(route: .draft(symbol: opening.symbol, versionID: opening.versionID, preferSaved: true))
    }

    private func remove(_ ids: [String]) {
        failure = nil
        do { for id in ids { try owner.removeSaved(id) } }
        catch { failure = (error as? LocalizedError)?.errorDescription ?? "The saved versions could not be updated." }
    }
}

// MARK: - Return to privately read research

/// Only compares successfully loaded stored research with actual reader opens.
/// A failed/partial refresh never becomes a statement that nothing has changed.
private struct OwnerReturnSection: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var figures: OwnerDeskFigures
    @ObservedObject var ledger: OwnerReturnLedger
    let companies: [ResearchCompany]
    private struct Item: Identifiable {
        let company: ResearchCompany
        let summary: OwnerDraftSummary
        let status: OwnerReturnLedger.Assessment
        var id: String { company.symbol + "|" + summary.versionId }
    }
    private var items: [Item] {
        guard owner.isConnected, let origin = owner.returnOrigin else { return [] }
        var seen = Set<String>(), changed: [Item] = [], ready: [Item] = []
        for company in companies {
            guard seen.insert(company.cik).inserted,
                  owner.listErrors[company.symbol] == nil, !owner.loadingSymbols.contains(company.symbol),
                  let list = owner.listings[company.symbol],
                  let summary = list.items.max(by: {
                      (ResearchDate.parse($0.generatedAt) ?? .distantPast) < (ResearchDate.parse($1.generatedAt) ?? .distantPast)
                  }), !summary.isAccessRedacted else { continue }
            let status = ledger.assessment(origin: origin, companyID: company.cik, summary: summary)
            let item = Item(company: company, summary: summary, status: status)
            switch status {
            case .differentFiling, .sameFiling: changed.append(item)
            case .firstReady: ready.append(item)
            default: break
            }
        }
        return changed + ready
    }
    var body: some View {
        let available = items
        let rows = Array(available.prefix(3))
        let additionalCount = available.count - rows.count
        if !rows.isEmpty || ledger.warning != nil {
            VStack(alignment: .leading, spacing: 10) {
                if let warning = ledger.warning { NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark", tone: .caution) }
                if !rows.isEmpty {
                    Text(rows.contains { $0.status == .differentFiling || $0.status == .sameFiling } ? "Since your last read" : "Research ready")
                        .font(.kea(.headline)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                    Text("Compares available briefs with the versions you opened on this device.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { item in
                            let saved = owner.availableSavedDraft(item.summary.versionId)
                                .flatMap { item.summary.matches($0, company: item.company) ? $0 : nil }
                            let cached = figures.readable(item.company.symbol, item.summary.versionId, in: owner)
                                .flatMap { item.summary.matches($0, company: item.company) ? $0 : nil }
                            NavigationLink(value: OwnerRoute.draft(symbol: item.company.symbol, versionID: item.summary.versionId,
                                                                  preferSaved: saved != nil)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(item.company.symbol) · \(label(item.status))")
                                        .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let title = (saved ?? cached)?.draft.title {
                                        Text(title).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                                            .multilineTextAlignment(.leading).lineLimit(2)
                                    }
                                    Text("AI brief generated \(ownerClock(item.summary.generatedAt))")
                                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.vertical, 9).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens this exact brief and its source quotations")
                            if item.id != rows.last?.id { Hairline() }
                        }
                    }
                    if additionalCount > 0 {
                        Text("\(additionalCount) more \(additionalCount == 1 ? "company has" : "companies have") stored research in the company list below.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Private read markers stay on this device when you disconnect. Public reading-data export and reset do not include them.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func label(_ status: OwnerReturnLedger.Assessment) -> String {
        switch status {
        case .differentFiling: "Research from a different filing"
        case .sameFiling: "New brief from the same filing"
        default: "Research ready"
        }
    }
}
