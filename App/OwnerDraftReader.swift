//
//  OwnerDraftReader.swift
//  Kea
//
//  The reader for one private research brief (`OwnerDraft`) from the owner server or a copy saved on
//  this device. `OwnerDraftRouteView` resolves the route to a version, `OwnerDraftReader` lays out the
//  brief (lead figure or interpretation, quotes, open questions, sources, technical record) and the
//  status and evidence sheets show the exact source excerpts behind each claim. The FOUNDATION blocks
//  (`OwnerBriefPresentation`, `OwnerDraftRouteIdentity`) are extracted by test scripts.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import SwiftUI

// Private draft reader and its evidence sheet.
//
// A comparison brief leads with its calculated figure, then any qualified interpretation,
// before the supporting exact quotes. A written interpretation also precedes long source
// tables when no calculated comparison is present; source-only versions stay labeled as such.
// Open questions, sources and the folded technical record follow in both cases. Every
// recorded limit is retained verbatim. Source text, calculations and AI-written text are
// labeled separately. There is no share or export control.

// BEGIN FOUNDATION BRIEF PRESENTATION
/// Presentation selection only. Exact claims, quotations, figures and version data stay intact.
enum OwnerBriefPresentation {
    enum HeroContent: Equatable {
        case interpretation(OwnerDraftClaim)
        case sourceStatement(String)
        case sourceOverview
    }

    static func writtenInterpretations(_ draft: OwnerDraft) -> [OwnerDraftClaim] {
        draft.draft.interpretations.filter { claim in
            let strip: (String) -> String = {
                $0.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            }
            return strip(claim.text) != strip(claim.qualifier)
        }
    }

    static func interpretationLeads(_ draft: OwnerDraft) -> Bool {
        !draft.comparisons.isEmpty || !writtenInterpretations(draft).isEmpty
    }

    static func askNearHeader(_ draft: OwnerDraft) -> Bool {
        draft.comparisons.isEmpty && writtenInterpretations(draft).isEmpty
    }

    static func heroContent(_ draft: OwnerDraft, summaryIsTable: Bool) -> HeroContent {
        if let claim = writtenInterpretations(draft).first { return .interpretation(claim) }
        return summaryIsTable ? .sourceOverview : .sourceStatement(draft.draft.summary)
    }

    static func sectionOrder(_ draft: OwnerDraft) -> [String] {
        var ids = ["top"] + draft.comparisons.indices.map { $0 == 0 ? "comparisons" : "comparison-\($0)" }
        ids += interpretationLeads(draft) ? ["interpretation", "facts"] : ["facts", "interpretation"]
        if !draft.draft.questions.isEmpty { ids.append("questions") }
        return ids + ["sources", "next", "record", "end"]
    }

    // First view: the note on the brand field. Selection and counting only.

    /// Same words as the desk hero, so the card a reader taps and the reader it opens agree.
    static func findingLabel(_ hero: HeroContent) -> String {
        switch hero {
        case .interpretation: "Possible interpretation · AI-written · not reviewed"
        case .sourceStatement: "Source statement"
        case .sourceOverview: "Selected source brief"
        }
    }

    /// An honest overview for a source-only table, never a shortened or invented summary.
    static func overview(_ draft: OwnerDraft) -> String {
        "\(count(draft.sources.count, "acquired excerpt")) · source statements only"
    }

    static func kicker(_ draft: OwnerDraft) -> String { "Private brief · \(draft.company.symbol)" }

    /// The disclosure's own publication date (its first source), not when the brief was written.
    static func originalPublication(_ draft: OwnerDraft) -> String? { draft.sources.first?.publishedAt }

    /// Counts of what this version carries: "3 source statements · 1 calculated comparison · 2 acquired excerpts".
    static func evidenceLine(_ draft: OwnerDraft) -> String {
        [draft.draft.facts.isEmpty ? nil : count(draft.draft.facts.count, "source statement"),
         draft.comparisons.isEmpty ? nil : count(draft.comparisons.count, "calculated comparison"),
         count(draft.sources.count, "acquired excerpt")].compactMap { $0 }.joined(separator: " · ")
    }

    /// The one source opened beside the finding, with the exact quotes the sheet focuses on.
    struct SourceRoute: Equatable {
        let evidenceID: String
        let quotes: [String]
    }

    /// The finding's own first citation; for a source statement, the quoted fact's; otherwise
    /// the first comparison's current figure; otherwise the first acquired excerpt.
    static func sourceRoute(_ draft: OwnerDraft, hero: HeroContent) -> SourceRoute? {
        func route(_ pairs: [(id: String, quote: String)]) -> SourceRoute? {
            guard let id = pairs.first?.id else { return nil }
            var seen = Set<String>()
            return SourceRoute(evidenceID: id, quotes: pairs.filter { $0.id == id }.map(\.quote).filter { seen.insert($0).inserted })
        }
        let claimPairs: ([OwnerDraftCitation]) -> [(id: String, quote: String)] = { $0.map { ($0.evidenceId, $0.quote) } }
        switch hero {
        case .interpretation(let claim):
            if let found = route(claimPairs(claim.citations)) { return found }
        case .sourceStatement(let statement):
            if let fact = draft.draft.facts.first(where: { $0.text == statement }), let found = route(claimPairs(fact.citations)) { return found }
        case .sourceOverview:
            break
        }
        if let comparison = draft.comparisons.first,
           let found = route((comparison.current.citations + comparison.previous.citations).map { ($0.evidenceId, $0.quote) }) {
            return found
        }
        guard let first = draft.sources.first?.id else { return nil }
        let claimQuotes: [String] = (draft.draft.facts + draft.draft.interpretations)
            .flatMap { $0.citations }.filter { $0.evidenceId == first }.map { $0.quote }
        let figureQuotes: [String] = draft.comparisons
            .flatMap { $0.current.citations + $0.previous.citations }.filter { $0.evidenceId == first }.map { $0.quote }
        var seen = Set<String>()
        return SourceRoute(evidenceID: first, quotes: (claimQuotes + figureQuotes).filter { seen.insert($0).inserted })
    }

    private static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
}
// END FOUNDATION BRIEF PRESENTATION

// MARK: Contained quotation display (pure)

/// Display indices only: never edits claims or their source record. Call with the actual
/// visible window so an offscreen quote cannot hide a statement that is being shown.
private enum OwnerContainedQuoteDisplay {
    static func retainedIndices(_ facts: [OwnerDraftClaim]) -> [Int] {
        let text = facts.map { Data($0.text.utf8) }
        return facts.indices.filter { index in
            guard !text[index].isEmpty, !facts[index].citations.isEmpty else { return true }
            return !facts.indices.contains { other in
                guard other != index, text[other].count >= text[index].count,
                      // Equal-text duplicates keep their first occurrence. A later equal
                      // text with additional citations is retained as well, not relabeled.
                      text[other].count > text[index].count || other < index,
                      text[other].range(of: text[index]) != nil,
                      Data(facts[other].qualifier.utf8) == Data(facts[index].qualifier.utf8) else { return false }
                return facts[index].citations.allSatisfy { citation in
                    guard !citation.quote.isEmpty else { return false }
                    return facts[other].citations.contains { covering in
                        Data(covering.evidenceId.utf8) == Data(citation.evidenceId.utf8) &&
                        Data(covering.sourceVersion.utf8) == Data(citation.sourceVersion.utf8) &&
                        Data(covering.quote.utf8).range(of: Data(citation.quote.utf8)) != nil
                    }
                }
            }
        }
    }
}

// MARK: - Route resolution

// BEGIN FOUNDATION DRAFT ROUTE
/// The server can wrap one issuer-level version under several tickers. A reader opens the
/// wrapper for its own route, including when a different wrapper has been saved on this device.
struct OwnerDraftRouteIdentity {
    let symbol: String
    let versionID: String
    let cik: String?
    var eventID: String? = nil

    func matches(_ draft: OwnerDraft) -> Bool {
        draft.versionId == versionID && draft.company.symbol == symbol && (cik == nil || draft.company.cik == cik)
            && (eventID == nil || draft.eventId == eventID)
    }

    @MainActor func savedSnapshot(in owner: OwnerResearchStore) -> OwnerSavedSnapshot? {
        guard let saved = owner.savedSnapshot(versionID), matches(saved.draft) else { return nil }
        return saved
    }

    @MainActor func loadIfNeeded(in owner: OwnerResearchStore, hasReadableDraft: Bool) {
        guard owner.isConnected, savedSnapshot(in: owner) == nil, !hasReadableDraft,
              !(owner.requestedDraftSymbol == symbol && owner.requestedDraftID == versionID && owner.detailPhase == .loading) else { return }
        owner.loadDraft(symbol: symbol, versionID: versionID)
    }
}
// END FOUNDATION DRAFT ROUTE

/// Resolves one private version: the copy saved on this device first (the exact version with
/// its original clocks), otherwise the owner server's stored draft.
struct OwnerDraftRouteView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    let symbol: String
    let versionID: String
    let preferSaved: Bool
    var expectedEventID: String? = nil
    @Binding var showConnection: Bool
    /// Keeps the open draft steady while the store's single detail slot moves on. Bound to the
    /// exact session that supplied it: a disconnect or reconnect is a different session, and
    /// content from an earlier one is never shown under it.
    @State private var pinned: (draft: OwnerDraft, session: UUID)?
    @State private var visible = false
    /// Drafts the open workspace already read in this session (for a desk row or company card).
    @EnvironmentObject private var figures: OwnerDeskFigures

    private var identity: OwnerDraftRouteIdentity {
        let cik = owner.companies.first { $0.symbol == symbol }?.cik ?? ResearchCompany.initial.first { $0.symbol == symbol }?.cik
        return OwnerDraftRouteIdentity(symbol: symbol, versionID: versionID, cik: cik, eventID: expectedEventID)
    }

    private var savedHere: OwnerSavedSnapshot? { identity.savedSnapshot(in: owner) }

    /// The same draft the row or card was showing, so opening it needs no second request and
    /// the transition lands on content, not a placeholder.
    /// Held for this requested company and version, and readable now.
    private var heldHere: OwnerDraft? {
        guard let draft = figures.readable(symbol, versionID, in: owner), identity.matches(draft) else { return nil }
        return draft
    }

    /// A draft opened from the shared cache is pinned here at once, with its session, so the
    /// cache's eviction cannot remove the only copy an open reader has.
    private func pinHeldIfNeeded() {
        guard pinnedHere == nil, loadedHere == nil, let held = heldHere else { return }
        pinned = (held, owner.sessionID)
    }

    private var pinnedHere: OwnerDraft? {
        guard owner.isConnected, let pinned, pinned.session == owner.sessionID, identity.matches(pinned.draft) else { return nil }
        return owner.availableDraft(pinned.draft)
    }

    /// The store's single foreground request is this screen's only when it is for this company
    /// *and* this version. One version can be requested under two symbols (GOOG and GOOGL); a
    /// request for the other must not suppress this one or be shown here.
    private var foregroundIsHere: Bool {
        owner.requestedDraftSymbol == symbol && owner.requestedDraftID == versionID
    }

    private var loadedHere: OwnerDraft? {
        guard foregroundIsHere, owner.detailPhase == .loaded, let draft = owner.selectedDraft,
              identity.matches(draft) else { return nil }
        // Revalidated on every use: source access can expire while a draft is open.
        return owner.availableDraft(draft)
    }

    /// The saved copy when one is readable, otherwise this session's loaded draft.
    private var resolved: (draft: OwnerDraft, snapshot: OwnerSavedSnapshot?)? {
        if let saved = savedHere { return owner.availableDraft(saved.draft).map { ($0, saved) } }
        return (loadedHere ?? pinnedHere ?? heldHere).map { ($0, nil) }
    }

    var body: some View {
        Group {
            // One reader for both cases: saving must not rebuild it and lose the reading
            // position, the viewed-source marks or an open sheet.
            if let resolved {
                OwnerDraftReader(draft: resolved.draft, snapshot: resolved.snapshot)
            } else if savedHere != nil {
                unavailable(title: "Your saved version is unavailable",
                            message: "This private version is preserved on this device, but its text can't be shown now, usually because source access has expired. Nothing was deleted.")
            } else if !owner.isConnected {
                unavailable(title: "Private workspace not connected",
                            message: "This version isn't saved on this device, so it can only be read while connected.",
                            connect: true)
            } else if foregroundIsHere, case .failed(let message) = owner.detailPhase {
                unavailable(title: "Couldn't open this research brief",
                            message: "\(message) Nothing was substituted.", retry: true)
            } else if foregroundIsHere, owner.detailPhase == .loaded, let draft = owner.selectedDraft, !identity.matches(draft) {
                unavailable(title: "Couldn't open this research brief",
                            message: expectedEventID == nil ? "The response didn't match this company and version."
                                : "The response didn't match this filing and version.", retry: true)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Opening the research brief…").font(.kea(.footnote)).foregroundStyle(Palette.muted).accessibilityAddTraits(.updatesFrequently)
                    SkeletonCard(); SkeletonCard()
                    Spacer()
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .canvasBackground()
            }
        }
        .navigationTitle(symbol)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { OwnerCloseButton() } }
        .task(id: "\(symbol)|\(identity.cik ?? "")|\(versionID)|\(owner.isConnected)|\(owner.sessionID)") { loadIfNeeded() }
        .onChange(of: loadedHere) { _, draft in
            guard let draft else { return }
            pinned = (draft, owner.sessionID)
            // The desk row and company card can show this draft's figure without their own read.
            figures.store(draft, requestedSymbol: symbol, session: owner.sessionID)
        }
        .onChange(of: heldHere) { _, _ in pinHeldIfNeeded() }
        // If what was showing stops being readable while this screen is in front (source access
        // ended), ask the server once. Its answer is shown; the screen never sits on "Opening…".
        .onChange(of: resolved == nil) { _, missing in if missing, visible { loadIfNeeded() } }
        .onChange(of: owner.sessionID) { _, _ in pinned = nil }
        // Removing the private save of a version that was opened from disk leaves nothing loaded:
        // read it from the server if a session is open, rather than waiting indefinitely.
        .onChange(of: savedHere == nil) { _, missing in if missing { loadIfNeeded() } }
        .onAppear {
            visible = true
            if let loadedHere { pinned = (loadedHere, owner.sessionID) } else { pinHeldIfNeeded() }
        }
        .onDisappear { visible = false }
        // The store has one foreground detail request. If something else takes it while this
        // screen is in front with nothing to show, ask again instead of waiting on a skeleton.
        .onChange(of: foregroundIsHere) { _, here in
            if visible, !here, resolved == nil { loadIfNeeded() }
        }
    }

    private func loadIfNeeded() {
        identity.loadIfNeeded(in: owner, hasReadableDraft: loadedHere != nil || pinnedHere != nil || heldHere != nil)
    }

    private func unavailable(title: String, message: String, connect: Bool = false, retry: Bool = false) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                OwnerSyntheticBanner()
                SectionStatusView(status: .unavailable, title: title, message: message)
                if retry { Button("Try again") { owner.loadDraft(symbol: symbol, versionID: versionID) }.buttonStyle(SecondaryButtonStyle()) }
                if connect || retry { Button("Connection") { showConnection = true }.buttonStyle(SecondaryButtonStyle()) }
                if let company = owner.ownerCompany(symbol) {
                    SectionHeader(title: "Original sources", detail: "The issuer's own filings are available either way.")
                    OwnerOriginalLink(title: "Filing index on SEC EDGAR", company: company, prominent: true)
                }
            }
            .padding(20)
            .readableWidth(680)
        }
        .canvasBackground()
    }
}

/// What the evidence sheet opens on: one source and the quotes the tapped claim drew from it.
struct OwnerEvidenceSelection: Identifiable, Equatable {
    let evidenceID: String
    /// The exact quotes the tapped claim or figure takes from this source.
    let quotes: [String]
    var id: String { evidenceID + "|" + String(quotes.joined(separator: "|").hashValue) }
}

// MARK: - Reading position

/// Coordinate spaces for reading-position measurements. `reader` moves with the whole screen,
/// so presenting or dismissing it changes nothing measured in it. `content` is the scrolled
/// column: a section's top inside it does not change while scrolling.
private enum OwnerReaderSpace {
    static let reader = "ownerDraftReader"
    static let content = "ownerDraftReaderContent"
}

/// Measurements and bookkeeping for one open reader's reading position. A plain reference, so
/// scrolling updates it without re-rendering the draft. Used on the main actor only.
///
/// The saved position is a section checkpoint: the section spanning a line just under the
/// pinned status strip, taken from measured frames. It is not the scroll view's own notion of
/// its target, which names the next heading while the previous section still fills the screen.
private final class OwnerReaderLayout {
    /// Each section's top edge inside the scrolled content.
    var tops: [String: CGFloat] = [:]
    /// The scrolled content's top and bottom edges, in the reader's space.
    var contentTop: CGFloat?
    var contentBottom: CGFloat?
    /// The bottom edge of the pinned status strip, in the reader's space: where reading starts.
    var viewportTop: CGFloat?
    /// The bottom edge of the scroll view, in the reader's space.
    var viewportBottom: CGFloat?

    /// The version these positions belong to. Another version starts from nothing.
    var version: String?
    /// The saved section still to be shown; nil once restoration has finished or was not needed.
    var restoreTarget: String?
    var restored = false
    /// The last section measured at the reading line while this reader was in front.
    var current = "top"
    /// The section this opening resumed, until this reader has recorded a position of its own.
    /// Being at it again is where the stored position already is, and writes nothing.
    var resumed: String?
    /// Set by the explicit Back to top action until the top is reached.
    var returningToTop = false

    var visible = false
    var foreground = true
    /// A sheet is over the reader: its position is not being changed by reading.
    var covered = false

    var pendingAnchor: String?
    var pendingSave: Task<Void, Never>?

    private var signal: AsyncStream<Void>.Continuation?

    /// The reader is the thing in front: on screen, in an active app, with no sheet over it.
    var inFront: Bool { visible && foreground && !covered }
    /// Positions are only taken from a reader that is in front and not being restored.
    var tracking: Bool { version != nil && restored && inFront }

    /// Starts over for a version. Measurements stay: they are of the screen, and are reported
    /// again only when they change.
    func begin(_ version: String, restoring target: String?) {
        pendingSave?.cancel()
        pendingSave = nil
        pendingAnchor = nil
        self.version = version
        restoreTarget = target
        restored = target == nil
        current = "top"
        resumed = nil
        returningToTop = false
    }

    /// A new stream of layout changes for one appearance. Changes in one layout pass arrive as
    /// one event, after the pass, so every measurement read for it is from the same layout.
    /// An earlier appearance's stream ends here.
    func listen() -> AsyncStream<Void> {
        signal?.finish()
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        signal = continuation
        continuation.yield()
        return changes
    }

    func changed() { signal?.yield() }

    /// How far a section's top is below the reading start. Negative once it has scrolled past.
    func offset(of id: String) -> CGFloat? {
        guard let top = tops[id], let contentTop, let viewportTop else { return nil }
        return contentTop + top - viewportTop
    }

    /// The content cannot scroll further: its end is on screen. A section near the end of a
    /// draft that has become shorter (a disclosure that was open is closed again) cannot reach
    /// the top, and scrolling to it stops here. The allowance covers the padding under the
    /// content and the home-indicator area.
    var atEnd: Bool {
        guard let contentBottom, let viewportBottom else { return false }
        return contentBottom <= viewportBottom - 38
    }

    /// The section spanning the reading line, or the nearest one above it in a gap between
    /// sections. Nil until the layout has been measured. The line sits a little under the
    /// strip, so a section scrolled exactly to the top is that section and not the one before.
    func section(in order: [String]) -> String? {
        guard contentTop != nil, viewportTop != nil, !tops.isEmpty else { return nil }
        var found: String?
        for id in order { if let offset = offset(of: id), offset <= 24 { found = id } }
        return found ?? order.first
    }
}

private extension View {
    /// A reading-position section: a scroll destination that reports its top edge.
    func readingSection(_ id: String, _ layout: OwnerReaderLayout) -> some View {
        self.id(id)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(OwnerReaderSpace.content)).minY } action: { top in
                layout.tops[id] = top
                layout.changed()
            }
    }
}

// MARK: - Reader

/// The brief itself. Remembers the reading position (`OwnerReaderLayout`), which sources were opened,
/// and which quote/comparison disclosures are expanded; offers the status, ask, provenance and limits sheets.
struct OwnerDraftReader: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var figures: OwnerDeskFigures
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ownerSyntheticFixture) private var fixture
    let draft: OwnerDraft
    /// Non-nil when this is the copy saved on this device.
    let snapshot: OwnerSavedSnapshot?

    @State private var layout = OwnerReaderLayout()
    @State private var showResumed = false
    @State private var evidence: OwnerEvidenceSelection?
    @State private var viewed: Set<String> = []
    @State private var showAllFacts = false
    /// Claims whose full supporting quotes are open, by row key.
    @State private var expandedQuotes: Set<String> = []
    @State private var showStatus = false
    @State private var showAsk = false
    @State private var showProvenance = false
    @State private var showLimits = false
    /// Later comparisons open on demand; each result keeps inputs/method one disclosure away.
    @State private var expandedComparisons: Set<String> = []
    @ScaledMetric(relativeTo: .title2) private var compactFigureSize: CGFloat = 26
    /// The note's one strong figure: Light, growing with Dynamic Type up to a cap.
    @ScaledMetric(relativeTo: .largeTitle) private var leadFigureSize: CGFloat = 52
    @State private var saveFailure: String?
    @ScaledMetric(relativeTo: .footnote) private var indexWidth: CGFloat = 18

    private let factLimit = 6
    private var isSaved: Bool { owner.isSaved(draft.versionId) }
    private var anchorIdentity: OwnerDraftRouteIdentity {
        OwnerDraftRouteIdentity(symbol: draft.company.symbol, versionID: draft.versionId, cik: draft.company.cik)
    }
    private var saveLabel: String {
        if let saved = owner.savedSnapshot(draft.versionId), saved.draft.company.symbol != draft.company.symbol {
            return "Remove private save under \(saved.draft.company.symbol)"
        }
        return isSaved ? "Remove this private save" : "Save this version privately"
    }
    /// A model can return the required qualifier as the whole "interpretation". That is not analysis.
    private var writtenInterpretations: [OwnerDraftClaim] { OwnerBriefPresentation.writtenInterpretations(draft) }
    /// Source-only briefs are labeled as such under the note.
    private var askNearHeader: Bool { OwnerBriefPresentation.askNearHeader(draft) }
    private var hero: OwnerBriefPresentation.HeroContent {
        OwnerBriefPresentation.heroContent(draft, summaryIsTable: OwnerQuotedText.isTableRow(draft.draft.summary))
    }
    private var interpretationLeads: Bool { OwnerBriefPresentation.interpretationLeads(draft) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Every section is laid out, not built lazily: a saved section is scrolled to
                // exactly and each section's measured position is real, not estimated. The
                // scroll view holds its offset when a row opens, so the row grows downward from
                // where it was tapped. The ids here are the ones in `sectionOrder`, and they are
                // the stored section checkpoints: keep both in step and do not rename them.
                VStack(alignment: .leading, spacing: 30) {
                    firstView(proxy).readingSection("top", layout)
                    ForEach(Array(draft.comparisons.enumerated()), id: \.element.id) { index, comparison in
                        comparisonItem(index, comparison).readingSection(index == 0 ? "comparisons" : "comparison-\(index)", layout)
                    }
                    // Grounded figures remain first. Written explanations and their source chips
                    // are reachable before long source tables, including no-comparison briefs.
                    if interpretationLeads { interpretationSection.readingSection("interpretation", layout) }
                    factsSection.readingSection("facts", layout)
                    if !interpretationLeads { interpretationSection.readingSection("interpretation", layout) }
                    if !draft.draft.questions.isEmpty { questionsSection.readingSection("questions", layout) }
                    // The note offers Ask beside its finding; this keeps the question thread.
                    askEntry
                    sourcesSection.readingSection("sources", layout)
                    nextSection.readingSection("next", layout)
                    // The long technical record comes last and stays folded.
                    recordSection.readingSection("record", layout)
                    Text("Use the linked originals to check the full context before making an investment decision.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        .readingSection("end", layout)
                }
                .coordinateSpace(.named(OwnerReaderSpace.content))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OwnerReaderSpace.reader)) } action: { frame in
                    layout.contentTop = frame.minY
                    layout.contentBottom = frame.maxY
                    layout.changed()
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 40)
                .readableWidth(680)
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(OwnerReaderSpace.reader)).maxY } action: { bottom in
                layout.viewportBottom = bottom
                layout.changed()
            }
            .overlay(alignment: .bottom) {
                if showResumed {
                    Button { backToTop(proxy) } label: {
                        // A section is stored, not a pixel offset, and the label says so.
                        Label("Resumed this section · Back to top", systemImage: "arrow.up")
                            // A transient pill: capped so it never covers the text it sits over.
                            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                            .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Palette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                statusStrip
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(OwnerReaderSpace.reader)).maxY } action: { bottom in
                        layout.viewportTop = bottom
                        layout.changed()
                    }
            }
            // One structured task per appearance of this version restores the saved section and
            // then follows the reading position. Leaving the screen cancels it.
            .task(id: draft.versionId) { await followPosition(proxy) }
        }
        .coordinateSpace(.named(OwnerReaderSpace.reader))
        .environment(\.evidenceLabels, draft.evidenceLabels)
        .canvasBackground()
        .toolbar {
            if canOpenQuestions {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAsk = true } label: {
                        Text("Ask")
                            .font(.kea(.subheadline, weight: .semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityIdentifier("owner.reader.ask")
                    .accessibilityLabel("Ask about this brief")
                    .accessibilityHint("Opens questions about this version. Nothing is sent until you tap Ask in the question panel.")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleSave) {
                    Image(systemName: isSaved ? "archivebox.fill" : "archivebox")
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(saveLabel)
                .accessibilityHint("Private saves stay on this device, apart from Saved research")
                .sensoryFeedback(trigger: isSaved) { _, saved in saved ? .success : .selection }
            }
        }
        .sheet(item: $evidence) { selection in
            OwnerEvidenceSheet(draft: draft, startID: selection.evidenceID, focusQuotes: selection.quotes) { viewed.insert($0) }
        }
        .sheet(isPresented: $showStatus) { OwnerDraftStatusSheet(draft: draft, snapshot: snapshot) }
        .sheet(isPresented: $showAsk) {
            OwnerAskSheet(questions: owner.questions, draft: draft, viewed: viewed) { viewed.insert($0) }
        }
        .alert("Private save", isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(saveFailure ?? "") }
        .onAppear(perform: appear)
        .onChange(of: draft.versionId) { _, _ in markReturnReadIfVisible() }
        .onDisappear {
            layout.visible = false
            flushAnchor()
        }
        // Leaving the app does not run onDisappear; keep the position before a possible
        // termination. Layout made while the app is not active (snapshots) is not reading.
        .onChange(of: scenePhase) { _, phase in
            layout.foreground = phase == .active
            if phase == .active { markReturnReadIfVisible() }
            if phase != .active { flushAnchor() }
            // A restoration that waited for the app to be active continues now, not at the
            // reader's next scroll.
            layout.changed()
        }
        .onChange(of: evidence != nil || showStatus || showAsk) { _, covered in
            layout.covered = covered
            if !covered { markReturnReadIfVisible() }
            layout.changed()
        }
        // The resume notice leaves by itself; the wait is cancelled with the screen.
        .task(id: showResumed) {
            guard showResumed else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withMotion(Motion.fade, reduceMotion: reduceMotion) { showResumed = false }
        }
    }

    /// Not a reading section: connection-bound controls must never become saved checkpoints.
    /// Both reader placements and the top-bar action share this exact session/transport gate.
    private var canOpenQuestions: Bool {
        owner.isConnected && owner.questions.hasTransport(for: owner.sessionID)
    }

    @ViewBuilder private var askEntry: some View {
        if canOpenQuestions {
            OwnerAskEntry(questions: owner.questions, draft: draft) { showAsk = true }
        }
    }

    // MARK: Status

    /// Always on screen while a private draft is open.
    private var statusStrip: some View {
        Button { showStatus = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "lock.doc").foregroundStyle(Palette.caution).accessibilityHidden(true)
                Text("Private brief · AI-generated · review unverified")
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "info.circle").foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.ink)
            .padding(.horizontal, 20).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Palette.cautionWash)
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The strip is a persistent label; its full wording is in the sheet at any size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityLabel("Private research brief, AI-generated. Human review is unverified.")
        .accessibilityHint("Shows review status, research limits and source dates")
    }

    // MARK: Save and position

    private func toggleSave() {
        let saving = !isSaved
        // A new save stores its own position; nothing is assumed to be stored already.
        layout.resumed = nil
        do {
            if saving {
                try owner.save(draft)
                // Keep the section the save was made at, without waiting for the next scroll.
                if layout.restored, layout.current != "top" { try? owner.setAnchor(layout.current, for: draft.versionId) }
            } else {
                flushAnchor(cancelOnly: true)
                try owner.removeSaved(draft.versionId)
            }
            AccessibilityNotification.Announcement(saving ? "Saved this version privately on this device" : "Removed the private save").post()
        } catch {
            saveFailure = (error as? LocalizedError)?.errorDescription ?? "The private save could not be updated."
        }
    }

    /// Section ids in reading order: the same ids the body gives its sections.
    private var sectionOrder: [String] { OwnerBriefPresentation.sectionOrder(draft) }

    private func appear() {
        layout.visible = true
        layout.foreground = scenePhase == .active
        markReturnReadIfVisible()
        beginIfNeeded()
        layout.changed()
    }

    private func markReturnReadIfVisible() {
        guard layout.visible, layout.foreground, !layout.covered else { return }
        owner.markReturnRead(draft)
    }

    /// Positions belong to one version. Opening, or being handed a different version, starts
    /// from that version's own saved section and nothing carried from another draft.
    private func beginIfNeeded() {
        guard layout.version != draft.versionId else { return }
        layout.begin(draft.versionId, restoring: restoreDestination)
    }

    /// Where a saved position is shown on this screen. The stored string is kept as it is: it
    /// is not a list of allowed values. An older save can hold a marker inside a section, which
    /// resumes that section. One this draft has no section for opens at the top. Either way the
    /// stored string is only replaced once the reader has moved to another section.
    private var restoreDestination: String? {
        guard let raw = snapshot?.anchor, raw != "top" else { return nil }
        let order = sectionOrder
        if order.contains(raw) { return raw }
        let parent = raw.hasPrefix("fact-") ? "facts"
            : raw.hasPrefix("interpretation-") ? "interpretation"
            : raw.hasPrefix("source-") || raw.hasPrefix("source:") ? "sources" : nil
        return parent.flatMap { order.contains($0) ? $0 : nil }
    }

    /// Runs for as long as this version is on screen. Each layout change is one event.
    ///
    /// While a saved section is still to be shown, the first event that has its measured
    /// position scrolls to it, and the next one confirms where the content went: at the
    /// section, or at the end of the draft if the section can no longer reach the top. Nothing
    /// waits on a timer, and an unrelated layout change is not taken as having arrived. A
    /// scroll that has not been confirmed is repeated on the next layout change, three times at
    /// most. It is never made behind a sheet or while the app is not active. Only an arrival
    /// is announced as resumed. Until restoration ends no position is recorded, and ending it
    /// records none either: the stored position changes when the reader moves to another section.
    @MainActor private func followPosition(_ proxy: ScrollViewProxy) async {
        beginIfNeeded()
        let changes = layout.listen()
        var attempts = 0
        for await _ in changes {
            guard !Task.isCancelled else { return }
            guard let target = layout.restoreTarget else { noteReading(); continue }
            // Wait for the reader to be in front and its sections measured. "end" is always
            // present, so a target still unmeasured beside it is not in this layout at all.
            guard layout.inFront, layout.offset(of: "end") != nil else { continue }
            let arrived = layout.section(in: sectionOrder) == target
            if arrived || layout.offset(of: target) == nil || (attempts > 0 && layout.atEnd) || attempts >= 3 {
                layout.restoreTarget = nil
                layout.restored = true
                layout.current = layout.section(in: sectionOrder) ?? "top"
                layout.resumed = target
                if arrived { showResumed = true }
            } else {
                attempts += 1
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    /// Records the section now at the reading line. Reaching the top by scrolling does not
    /// clear a stored section: only the explicit Back to top action does. A reading of "top"
    /// can also come from a layout that is going away, and must not erase where the reader was.
    private func noteReading() {
        let order = sectionOrder
        guard layout.tracking, let section = layout.section(in: order), section != layout.current else { return }
        let movedDown = (order.firstIndex(of: section) ?? 0) > (order.firstIndex(of: layout.current) ?? 0)
        layout.current = section
        if section == "top" {
            layout.returningToTop = false
            showResumed = false
            return
        }
        // Sections passed on the way back to the top are not where the reader stopped.
        if layout.returningToTop {
            guard movedDown else { return }
            layout.returningToTop = false
        }
        // The resumed section is what is stored already, in the save's own words.
        if section == layout.resumed { cancelPendingSave(); return }
        scheduleAnchorSave(section)
    }

    private func backToTop(_ proxy: ScrollViewProxy) {
        layout.returningToTop = true
        layout.resumed = nil
        cancelPendingSave()
        if anchorIdentity.savedSnapshot(in: owner)?.anchor != nil { try? owner.setAnchor(nil, for: draft.versionId) }
        withMotion(reduceMotion: reduceMotion) { proxy.scrollTo("top", anchor: .top) }
        withMotion(Motion.fade, reduceMotion: reduceMotion) { showResumed = false }
    }

    /// The store writes its file on every change, so a section is saved after scrolling settles.
    private func scheduleAnchorSave(_ section: String) {
        cancelPendingSave()
        let identity = anchorIdentity
        guard identity.savedSnapshot(in: owner) != nil else { return }
        layout.resumed = nil
        layout.pendingAnchor = section
        layout.pendingSave = Task { @MainActor [layout, owner] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, layout.pendingAnchor == section else { return }
            layout.pendingAnchor = nil
            layout.pendingSave = nil
            if let saved = identity.savedSnapshot(in: owner), saved.anchor != section {
                try? owner.setAnchor(section, for: identity.versionID)
            }
        }
    }

    private func cancelPendingSave() {
        layout.pendingSave?.cancel()
        layout.pendingSave = nil
        layout.pendingAnchor = nil
    }

    /// Writes a section that was waiting for scrolling to settle. It never derives a position
    /// from the layout at this moment, which may already be coming apart.
    private func flushAnchor(cancelOnly: Bool = false) {
        let waiting = layout.pendingAnchor
        cancelPendingSave()
        guard !cancelOnly, let waiting, let saved = anchorIdentity.savedSnapshot(in: owner), saved.anchor != waiting else { return }
        try? owner.setAnchor(waiting, for: draft.versionId)
    }

    private func open(_ evidenceID: String, quotes: [String]) {
        // Previous and current figures often cite the same row: one passage, shown once.
        var seen = Set<String>()
        evidence = .init(evidenceID: evidenceID, quotes: quotes.filter { seen.insert($0).inserted })
    }

    // MARK: First view

    /// The note on the brand field, then where the brief comes from and which copy this is.
    private func firstView(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            // A synthetic fixture says so before anything is read.
            OwnerSyntheticBanner()
            note(proxy)
            provenance
        }
    }

    /// Company and original publication date, the headline, the verified comparison as one
    /// strong figure when there is one, the finding with its exact label, and its first source
    /// beside it, with Ask next to it while questions are permitted on this connection.
    private func note(_ proxy: ScrollViewProxy) -> some View {
        let hero = hero
        return VStack(alignment: .leading, spacing: 14) {
            kickerLine

            NavigationLink(value: OwnerRoute.company(draft.company.symbol)) {
                HStack(spacing: 6) {
                    Text(draft.company.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Self.fieldSecondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Open \(draft.company.name), \(draft.company.symbol)")
            .accessibilityHint("Opens the company page and financials. Back returns to this brief.")

            Text(draft.draft.title).font(.display(.title3)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            if let comparison = draft.comparisons.first { leadFigure(comparison, proxy) }

            finding(hero, leads: draft.comparisons.isEmpty)

            actions(hero)

            Text(OwnerBriefPresentation.evidenceLine(draft))
                .font(.kea(.caption)).foregroundStyle(Self.fieldSecondary).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField()
        // A group, so the controls inside keep their own identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("owner.reader.note")
    }

    private var kickerLine: some View {
        let date = OwnerBriefPresentation.originalPublication(draft).map(ResearchDate.display)
        // Side by side when it fits; stacked at large text sizes rather than squeezed.
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(OwnerBriefPresentation.kicker(draft)).fixedSize()
                Spacer(minLength: 8)
                if let date { Text(date).monospacedDigit().fixedSize() }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(OwnerBriefPresentation.kicker(draft))
                if let date { Text(date).monospacedDigit() }
            }
        }
        .font(.mono(.caption, weight: .semibold)).tracking(0.6).textCase(.uppercase)
        .foregroundStyle(Self.fieldSecondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Private brief, \(draft.company.symbol)\(date.map { ", source published \($0)" } ?? "")")
    }

    /// The exact supplied result, whole. Inputs, periods and method are one tap away below.
    private func leadFigure(_ comparison: ResearchComparison, _ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(comparison.current.metricLabel) · year over year")
                    .font(.kea(.footnote, weight: .medium)).foregroundStyle(Self.fieldSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                FinancialNumberText(text: "\(comparison.signedResult)%", value: Decimal(string: comparison.result),
                                    contextID: "\(draft.numberContext(snapshot == nil ? "stored" : "saved"))|\(comparison.id)|lead")
                    .font(.display(size: min(leadFigureSize, 84), weight: .light))
                    .foregroundStyle(Decimal(string: comparison.result).map(ChangeTint.forPercent) ?? Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Fiscal \(comparison.current.fiscalPeriod) · ended \(ResearchDate.display(comparison.current.periodEnd)) against \(ResearchDate.display(comparison.previous.periodEnd)) · calculated from cited figures, not reviewed")
                    .font(.kea(.caption)).foregroundStyle(Self.fieldSecondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Calculated, not reviewed. \(comparison.explanation)")
            Button {
                withMotion(Motion.disclose, reduceMotion: reduceMotion) { _ = expandedComparisons.insert(comparison.id) }
                withMotion(reduceMotion: reduceMotion) { proxy.scrollTo("comparisons", anchor: .top) }
            } label: {
                Label("Source figures and method", systemImage: "arrow.down")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(KeaField.onField)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows both source figures, their periods and citations, and the calculation")
        }
    }

    /// The finding, labeled as what it is. A full source table is described, never shortened.
    @ViewBuilder private func finding(_ hero: OwnerBriefPresentation.HeroContent, leads: Bool) -> some View {
        let label = OwnerBriefPresentation.findingLabel(hero)
        let size: Font = leads ? .display(.title2, weight: .regular) : .kea(.body)
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.kea(.caption, weight: .semibold)).foregroundStyle(Self.fieldSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            switch hero {
            case .interpretation(let claim):
                Text(claim.text).font(size).foregroundStyle(Palette.ink).lineSpacing(leads ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(label): \(claim.text)")
                Text(claim.qualifier).font(.kea(.footnote)).foregroundStyle(Self.fieldSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .sourceStatement(let statement):
                OwnerQuotedText(text: statement, font: size, spokenPrefix: label)
            case .sourceOverview:
                Text(OwnerBriefPresentation.overview(draft)).font(size).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(label): \(OwnerBriefPresentation.overview(draft))")
                Text("The quoted statements and tables follow below, exactly as written.")
                    .font(.kea(.footnote)).foregroundStyle(Self.fieldSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// One route to the finding's first source, and Ask beside it while it is permitted.
    @ViewBuilder private func actions(_ hero: OwnerBriefPresentation.HeroContent) -> some View {
        let route = OwnerBriefPresentation.sourceRoute(draft, hero: hero)
        if route != nil || canOpenQuestions {
            // Side by side, the source title truncating; stacked at accessibility sizes.
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                      : AnyLayout(HStackLayout(spacing: 10))
            layout { sourcePill(route); askPill }
        }
    }

    @ViewBuilder private func sourcePill(_ route: OwnerBriefPresentation.SourceRoute?) -> some View {
        if let route {
            let label = draft.evidenceLabel(route.evidenceID)
            let title = draft.source(route.evidenceID)?.title ?? "Source not included in this version"
            let seen = viewed.contains(route.evidenceID)
            Button { open(route.evidenceID, quotes: route.quotes) } label: {
                HStack(spacing: 10) {
                    Text(label).font(.mono(.footnote, weight: .semibold))
                    Text(title).font(.kea(.footnote, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: seen ? "checkmark" : "arrow.up.right").font(.kea(.caption, weight: .bold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Self.pillInk)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(KeaField.onField, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Open source \(label), \(title)\(seen ? ", viewed" : "")")
            .accessibilityHint("Opens the acquired excerpt with the quoted lines")
            .accessibilityIdentifier("owner.reader.firstSource")
        }
    }

    /// The same permission gate as the toolbar Ask and the question entry below.
    @ViewBuilder private var askPill: some View {
        if canOpenQuestions {
            Button { showAsk = true } label: {
                Label("Ask", systemImage: "text.bubble")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(KeaField.onField)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .overlay(Capsule().strokeBorder(KeaField.onField.opacity(0.55), lineWidth: 1))
                    .contentShape(Capsule())
                    .fixedSize()
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Ask about this brief")
            .accessibilityHint("Opens questions about this version. Nothing is sent until you tap Ask in the question panel.")
            .accessibilityIdentifier("owner.reader.noteAsk")
        }
    }

    /// Secondary text on the field: light ink stays legible over the ice-cyan corner.
    private static let fieldSecondary = KeaField.onField.opacity(0.78)
    private static let pillInk = Color(red: 0x04 / 255, green: 0x05 / 255, blue: 0x25 / 255)

    /// Which disclosure, when this version was prepared, and which copy is open.
    private var provenance: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("From \(draft.sourceLine)")
                    .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Prepared \(ownerClock(draft.provenance.completedAt))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if askNearHeader {
                Kicker(text: "Source statements only · no interpretation")
            }
            if let snapshot {
                NoticeView(text: "Saved privately \(snapshot.savedAt.formatted(date: .abbreviated, time: .shortened)).", symbol: "archivebox.fill")
            }
            newerVersion
        }
    }

    /// A newer stored draft is a different version, offered beside this one, never swapped in.
    @ViewBuilder private var newerVersion: some View {
        if let newest = owner.listings[draft.company.symbol]?.items.first, newest.versionId != draft.versionId,
           let newestDate = ResearchDate.parse(newest.generatedAt), let thisDate = ResearchDate.parse(draft.provenance.completedAt), newestDate > thisDate {
            let identity = OwnerDraftRouteIdentity(symbol: draft.company.symbol, versionID: newest.versionId, cik: draft.company.cik)
            let saved = owner.availableDraft(identity.savedSnapshot(in: owner)?.draft) != nil
            NavigationLink(value: OwnerRoute.draft(symbol: draft.company.symbol, versionID: newest.versionId, preferSaved: saved)) {
                Label("Read a newer version", systemImage: "arrow.triangle.branch")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityHint("Opens the newer version. This version is not changed.")
        }
    }

    // MARK: Sections

    /// Exact supplied strings only. Arithmetic that validates is still not a reviewed figure.
    /// The first comparison carries the section heading and its exact result. Source figures
    /// and method open together; later comparisons keep their compact result until opened.
    @ViewBuilder private func comparisonItem(_ index: Int, _ comparison: ResearchComparison) -> some View {
        let opensEvidence: (String) -> Void = { id in
            open(id, quotes: (comparison.previous.citations + comparison.current.citations).filter { $0.evidenceId == id }.map(\.quote))
        }
        VStack(alignment: .leading, spacing: 6) {
            if index == 0 {
                SectionHeader(kicker: "Calculated from source figures · not reviewed", title: "Financial comparison",
                              detail: draft.comparisons.count == 1 ? "A selected year-over-year comparison, not complete financial coverage."
                                                                     : "Selected year-over-year comparisons, not complete financial coverage.")
            }
            // The note above carries the first result as the one strong figure; here every result
            // stays compact until opened for its source figures and method.
            if expandedComparisons.contains(comparison.id) {
                ComparisonRow(comparison: comparison, viewed: viewed,
                              versionContext: draft.numberContext(snapshot == nil ? "stored" : "saved"),
                              collapsesInputs: true, detailsInitiallyExpanded: true, open: opensEvidence)
                Button("Show less") { withMotion(Motion.disclose, reduceMotion: reduceMotion) { _ = expandedComparisons.remove(comparison.id) } }
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).frame(minHeight: 44)
            } else {
                compactComparison(comparison)
            }
        }
        // Later rows sit close under the one before, separated by a rule, not a section gap.
        .padding(.top, index == 0 ? 0 : -18)
        .overlay(alignment: .top) { if index > 0 { Hairline().offset(y: -18) } }
    }

    private func compactComparison(_ comparison: ResearchComparison) -> some View {
        Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { _ = expandedComparisons.insert(comparison.id) } } label: {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(comparison.current.metricLabel).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text("Year over year · \(comparison.current.periodType == "year" ? "year" : "quarter") to \(ResearchDate.display(comparison.current.periodEnd))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                FinancialNumberText(text: "\(comparison.signedResult)%", value: Decimal(string: comparison.result),
                                    contextID: "\(draft.numberContext(snapshot == nil ? "stored" : "saved"))|\(comparison.id)|compact")
                    .font(.display(size: min(compactFigureSize, 48), weight: .light))
                    .foregroundStyle(Decimal(string: comparison.result).map(ChangeTint.forPercent) ?? Palette.muted)
                Image(systemName: "chevron.down").font(.kea(.caption2, weight: .bold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Calculated, not reviewed. \(comparison.explanation)")
        .accessibilityHint("Shows both source figures, their sources and the method")
    }

    private var factsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(kicker: "Exact quotes from the acquired excerpt", title: "What the source says",
                          detail: "Quoted as written, including table rows. A quote is the source's statement, not a checked fact.")
            let facts = draft.draft.facts
            let shown = showAllFacts ? facts : Array(facts.prefix(factLimit))
            let indices = draft.comparisons.isEmpty ? Array(shown.indices) : OwnerContainedQuoteDisplay.retainedIndices(shown)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(indices.enumerated()), id: \.element) { position, index in
                    claimRow(shown[index], index: position + 1, key: "fact-\(index)", kind: "Source statement", spoken: "Source statement, exact quote")
                        .id("fact-\(index)")
                    if position < indices.count - 1 { Hairline(inset: 30) }
                }
            }
            if facts.count > factLimit && !showAllFacts {
                Button(draft.comparisons.isEmpty ? "Show all \(facts.count) source statements" : "Show all source context") {
                    withMotion(Motion.disclose, reduceMotion: reduceMotion) { showAllFacts = true }
                }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    @ViewBuilder private var interpretationSection: some View {
        if writtenInterpretations.isEmpty {
            // Weak output is stated in one line, not dressed up as a section.
            NoticeView(text: draft.draft.interpretations.isEmpty
                        ? "This brief covers source statements\(draft.comparisons.isEmpty ? "" : " and calculated figures")."
                        : "The model returned no interpretation. This brief covers source statements\(draft.comparisons.isEmpty ? "" : " and calculated figures").",
                       symbol: "text.badge.xmark", tone: .caution)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(kicker: "AI-written · not reviewed · not a forecast", title: "Possible interpretation")
                ForEach(Array(writtenInterpretations.enumerated()), id: \.offset) { index, claim in
                    claimRow(claim, index: index + 1, key: "interpretation-\(index)", kind: "Interpretation", spoken: "Possible interpretation, AI-written, not reviewed")
                        .id("interpretation-\(index)")
                    if index < writtenInterpretations.count - 1 { Hairline(inset: 30) }
                }
            }
        }
    }

    /// The statement, its qualifier and its source chips come first. The full quoted lines an
    /// interpretation rests on follow behind their own disclosure, so a long quoted table never
    /// sits between a sentence and the way to check it.
    private func claimRow(_ claim: OwnerDraftClaim, index: Int, key: String, kind: String, spoken: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(index)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                .frame(minWidth: indexWidth, alignment: .leading).fixedSize().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                // Only quoted source text can be a table row; AI-written prose is always prose.
                OwnerQuotedText(text: claim.text, spokenPrefix: spoken, tableAware: claim.qualifier.isEmpty)
                if !claim.qualifier.isEmpty {
                    Text(claim.qualifier).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                FlowLayout(spacing: 6) {
                    Text(claim.qualifier.isEmpty && OwnerQuotedText.isTableRow(claim.text) ? "\(kind) · table excerpt" : kind)
                        .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        .frame(minHeight: 44).accessibilityHidden(true)
                    ForEach(claim.evidenceIDs, id: \.self) { id in
                        EvidenceToken(id: id, viewed: viewed.contains(id)) { open(id, quotes: claim.quotes(for: id)) }
                    }
                }
                if !claim.qualifier.isEmpty { restsOn(claim, key: key) }
            }
        }
        .padding(.vertical, 8)
    }

    /// An interpretation is only as good as the lines it cites. Every one is here in full,
    /// exactly as quoted and named by its source, one tap away under the source chips.
    @ViewBuilder private func restsOn(_ claim: OwnerDraftClaim, key: String) -> some View {
        let quotes: [String] = {
            var seen = Set<String>()
            return claim.citations.map(\.quote).filter { seen.insert($0).inserted }
        }()
        if !quotes.isEmpty {
            let isOpen = expandedQuotes.contains(key)
            let lines = quotes.count == 1 ? "quoted line" : "\(quotes.count) quoted lines"
            VStack(alignment: .leading, spacing: 2) {
                // Opens and closes in one step. The quotes can be screens tall: sliding or
                // resizing them through this row displaced the sentence and chips above while
                // it ran. The chevron and label still say which state it is in.
                Button {
                    if isOpen { expandedQuotes.remove(key) } else { expandedQuotes.insert(key) }
                } label: {
                    HStack(spacing: 8) {
                        Text(isOpen ? "Hide the \(lines) it rests on" : "Show the \(lines) it rests on")
                            .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.kea(.caption2, weight: .bold))
                            .foregroundStyle(Palette.muted).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows the exact quoted source text, unchanged")
                if isOpen {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(quotes.enumerated()), id: \.offset) { _, quote in
                            // Which acquired source each line is from, and whether it was opened.
                            let ids: [String] = {
                                var seen = Set<String>()
                                return claim.citations.filter { $0.quote == quote }.map(\.evidenceId).filter { seen.insert($0).inserted }
                            }()
                            let from = ids.map { draft.evidenceLabel($0) + (viewed.contains($0) ? " · viewed" : "") }.joined(separator: ", ")
                            VStack(alignment: .leading, spacing: 4) {
                                Text("From \(from)").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                                    .fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
                                OwnerQuotedText(text: quote, font: .footnote, spokenPrefix: "Quoted source line from \(from)")
                            }
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
                        }
                    }
                    .padding(.bottom, 4)
                }
                Text(quotes.count == 1 ? "If this line doesn't support it, the interpretation doesn't hold."
                                       : "If these lines don't support it, the interpretation doesn't hold.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var questionsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(kicker: "AI-written · not reviewed", title: "Open questions")
            ForEach(Array(draft.draft.questions.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                        .frame(minWidth: indexWidth, alignment: .leading).fixedSize().accessibilityHidden(true)
                    Text(text).font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { if index < draft.draft.questions.count - 1 { Hairline(inset: 30) } }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Question \(index + 1), AI-written: \(text)")
            }
        }
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Sources", detail: "\(draft.sources.count) acquired \(draft.sources.count == 1 ? "excerpt" : "excerpts") · tap to inspect")
            VStack(spacing: 0) {
                ForEach(draft.sources) { source in
                    Button { open(source.id, quotes: draft.quotes(from: source.id)) } label: {
                        OwnerSourceRow(label: draft.evidenceLabel(source.id), source: source, viewed: viewed.contains(source.id),
                                       quoteCount: draft.quotes(from: source.id).count)
                    }
                    .buttonStyle(.plain)
                    .id("source-\(source.id)")
                    .accessibilityHint("Opens the evidence sheet")
                    if source.id != draft.sources.last?.id { Hairline() }
                }
            }
        }
    }

    /// The end of a draft leads somewhere real: its original filing, then the next company
    /// on the desk that has something to read.
    @ViewBuilder private var nextSection: some View {
        let original = fixture == nil ? draft.sources.first?.originalURL : nil
        let next = owner.nextDeskDraft(after: draft.company.symbol) { symbol, versionID in
            figures.readable(symbol, versionID, in: owner)
        }
        if original != nil || next != nil {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Next")
                if let original {
                    SafariLinkButton(title: "Read the original filing", url: original, prominent: false)
                }
                if let next {
                    NavigationLink(value: next.route) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Next on your desk · \(next.company.symbol)").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                            Text(next.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityLabel("Next on your desk. \(next.company.name). \(next.title). Private AI-generated brief, review unverified.")
                }
            }
        }
    }

    /// Scope in one line; every recorded limit and the generation record verbatim, folded.
    private var recordSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Coverage and record", detail: scopeLine)
            if !draft.unknowns.isEmpty {
                disclosure("Research limits (\(draft.unknowns.count))", isOn: $showLimits) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(draft.unknowns.enumerated()), id: \.offset) { index, text in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "circle.dashed").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                                    .frame(minWidth: indexWidth, alignment: .leading).accessibilityHidden(true)
                                Text(text).font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 8)
                            .overlay(alignment: .bottom) { if index < draft.unknowns.count - 1 { Hairline(inset: 30) } }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            disclosure("How this brief was made", isOn: $showProvenance) {
                VStack(spacing: 0) {
                    OwnerDetailRow(label: "Model", value: "\(draft.provenance.provider) · \(draft.provenance.model)")
                    OwnerDetailRow(label: "Policy", value: draft.provenance.policyVersion, mono: true)
                    OwnerDetailRow(label: "Started", value: ownerClock(draft.provenance.startedAt))
                    OwnerDetailRow(label: "Completed", value: ownerClock(draft.provenance.completedAt))
                    OwnerDetailRow(label: "Tokens", value: "\(draft.provenance.inputTokens) in · \(draft.provenance.outputTokens) out")
                    // The exact measured string, not a rounded or estimated amount.
                    OwnerDetailRow(label: "Measured cost", value: "\(draft.provenance.measuredCostUsd) USD", mono: true)
                    OwnerDetailRow(label: "Source event", value: draft.eventId, mono: true)
                    OwnerDetailRow(label: "Version", value: draft.versionId, mono: true)
                    OwnerDetailRow(label: "Packet", value: draft.packetHash, mono: true)
                }
            }
        }
    }

    private var scopeLine: String {
        let excerpts = "\(draft.sources.count) acquired \(draft.sources.count == 1 ? "excerpt" : "excerpts")"
        let figures = draft.comparisons.isEmpty ? "" : " and \(draft.comparisons.count) calculated \(draft.comparisons.count == 1 ? "comparison" : "comparisons")"
        return "Covers \(excerpts)\(figures), not the full filing or the company as a whole."
    }

    private func disclosure<Content: View>(_ title: String, isOn: Binding<Bool>, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { isOn.wrappedValue.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(title).font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.kea(.caption2, weight: .bold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(isOn.wrappedValue ? 180 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOn.wrappedValue ? "Expanded" : "Collapsed")
            if isOn.wrappedValue { content().transition(Motion.disclosure(reduceMotion: reduceMotion)) }
        }
    }
}

/// Label left, value right; stacked at accessibility sizes. Long identifiers wrap and stay selectable.
struct OwnerDetailRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let label: String
    let value: String
    var mono = false

    var body: some View {
        let stacked = typeSize.isAccessibilitySize || value.count > 36
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(label).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            if !stacked { Spacer(minLength: 8) }
            Text(value).font(mono ? .mono(.footnote, weight: .regular) : .subheadline).foregroundStyle(Palette.ink).monospacedDigit()
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

/// One source line in the brief's source list, dimmed once the reader has opened it.
struct OwnerSourceRow: View {
    let label: String
    let source: OwnerDraftSource
    let viewed: Bool
    let quoteCount: Int

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).font(.mono(.footnote, weight: .semibold)).foregroundStyle(viewed ? Palette.muted : Palette.focus)
                .frame(minWidth: 28, alignment: .leading).fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                Text(source.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                metaLine([source.ownerLabel, "Published \(ResearchDate.display(source.publishedAt))",
                          "\(quoteCount) \(quoteCount == 1 ? "quote" : "quotes") used"] + (viewed ? ["Viewed"] : []))
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).padding(.top, 3).accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Status sheet

/// What a private draft is, in the server's own fixed wording, plus this version's clocks.
struct OwnerDraftStatusSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: OwnerDraft
    let snapshot: OwnerSavedSnapshot?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 0) {
                        OwnerDetailRow(label: "Access", value: "Private, owner only")
                        OwnerDetailRow(label: "Review", value: "Not verified")
                        OwnerDetailRow(label: "Publication", value: "Unpublished")
                        OwnerDetailRow(label: "Written by", value: "AI · \(draft.provenance.model)")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "Limits")
                        ForEach(draft.warnings, id: \.self) { NoticeView(text: $0, symbol: "exclamationmark.triangle", tone: .caution) }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        SectionHeader(title: "Source and research dates", detail: "These dates belong to this exact research version.")
                        ForEach(draft.sources) { source in
                            OwnerDetailRow(label: "\(draft.evidenceLabel(source.id)) published", value: ownerClock(source.publishedAt))
                            OwnerDetailRow(label: "\(draft.evidenceLabel(source.id)) retrieved", value: ownerClock(source.retrievedAt))
                        }
                        OwnerDetailRow(label: "Brief prepared", value: ownerClock(draft.provenance.completedAt))
                        OwnerDetailRow(label: "Read from owner server", value: ownerClock(draft.inspectedAt))
                        if let snapshot { OwnerDetailRow(label: "Saved privately", value: snapshot.savedAt.formatted(date: .abbreviated, time: .shortened)) }
                    }
                }
                .padding(20)
                .readableWidth(640)
            }
            .canvasBackground()
            .navigationTitle("Research details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Evidence

/// One acquired source: the exact quoted text highlighted in its surrounding context, where it
/// was published and retrieved, its recorded permissions, what cites it, and the original.
/// Only supplied text is shown; no page numbers or anchors are invented.
struct OwnerEvidenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ownerSyntheticFixture) private var fixture
    @EnvironmentObject private var owner: OwnerResearchStore
    let draft: OwnerDraft
    let startID: String
    let focusQuotes: [String]
    let onViewed: (String) -> Void

    @State private var selectedID = ""

    private var source: OwnerDraftSource? { draft.source(selectedID) }
    /// The tapped claim's quotes on its own source; every quote the draft uses on any other.
    private var quotes: [String] { selectedID == startID && !focusQuotes.isEmpty ? focusQuotes : draft.quotes(from: selectedID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if owner.availableDraft(draft) == nil {
                        // Source access ended while this sheet was open: the text is no longer shown.
                        SectionStatusView(status: .unavailable, title: "This source text is no longer available",
                                          message: "Access to the acquired excerpt has ended. Nothing was deleted from your private saves. Open the original filing instead.")
                        Button("Back to the brief") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                    } else if let source {
                        if draft.sources.count > 1 { picker }
                        content(source)
                    } else {
                        SectionStatusView(status: .unavailable, title: "Citation unavailable", message: "This citation doesn't match a source excerpt in this brief.")
                        Button("Back to the brief") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(20)
                .readableWidth(640)
            }
            .canvasBackground()
            .navigationTitle("Evidence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { if selectedID.isEmpty { selectedID = startID } }
        .onChange(of: selectedID) { _, id in
            if draft.source(id) != nil { onViewed(id) }
        }
    }

    private var picker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(draft.sources) { item in
                    FilterChip(title: draft.evidenceLabel(item.id), isSelected: item.id == selectedID) { selectedID = item.id }
                        .accessibilityLabel("Source \(draft.evidenceLabel(item.id)): \(item.title)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Evidence sources")
    }

    @ViewBuilder private func content(_ source: OwnerDraftSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Kicker(text: "Source \(draft.evidenceLabel(source.id)) · acquired excerpt")
            Text(source.title).font(.display(.title2)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Label(source.ownerLabel, systemImage: "doc.text").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            Text("Published \(ownerClock(source.publishedAt)) · Retrieved \(ownerClock(source.retrievedAt))")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            // The title is shown as stored. Its filing date is a calendar day; the times are instants.
            if source.title.range(of: #"filed \d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil {
                Text("The filed date in the title is the filing's calendar date. Published is the recorded publication time on your clock, so its day can differ.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }

        OwnerExcerptView(excerpt: source.excerpt, focus: quotes, others: draft.quotes(from: source.id),
                         selectable: source.permissions.excerptDisplay)

        let backlinks = draft.backlinks(citing: source.id)
        if !backlinks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Cited in this brief")
                ForEach(backlinks) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        switch item.kind {
                        case .sourceStatement:
                            Kicker(text: "What the source says · exact quote", tint: Palette.ink)
                            OwnerQuotedText(text: item.text, font: .subheadline)
                        case .interpretation:
                            Kicker(text: "Possible interpretation · AI-written, not reviewed", tint: Palette.ink)
                            Text(item.text).font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        case .calculation(let comparison):
                            Kicker(text: "Financial comparison · calculated, not reviewed", tint: Palette.ink)
                            calculation(comparison, citing: source.id)
                        }
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
                    .accessibilityElement(children: .combine)
                }
            }
        }

        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(kicker: "As recorded with this source", title: "Permitted use")
            Text(source.permissions.basis).font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            OwnerDetailRow(label: "Model use", value: source.permissions.modelUse ? "Authorized" : "Not authorized")
            OwnerDetailRow(label: "Public excerpt display", value: source.permissions.excerptDisplay ? "Authorized" : "Not authorized")
            OwnerDetailRow(label: "Public derivative display", value: source.permissions.derivativeDisplay ? "Authorized" : "Not authorized")
            OwnerDetailRow(label: "Access expires", value: source.permissions.expiresAt.map(ownerClock) ?? "No expiry recorded")
            Text("You are reading this as the owner. Private inspection does not make it publishable.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }

        VStack(alignment: .leading, spacing: 10) {
            Kicker(text: "Original")
            if fixture != nil {
                Text("Links are disabled in synthetic fixtures.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            } else if let url = source.originalURL {
                SafariLinkButton(title: "Open original", url: url)
                    .accessibilityLabel("Open original: \(source.title)")
                Text("Close the in-app browser to return to this excerpt.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                Text(source.url).font(.mono(.caption2)).foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                Text("The source link isn't a secure web address, so it isn't opened.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            }
        }
    }

    private func calculation(_ comparison: ResearchComparison, citing evidenceID: String) -> some View {
        let roles = [("previous", comparison.previous), ("current", comparison.current)]
            .filter { $0.1.citations.contains { $0.evidenceId == evidenceID } }.map(\.0)
        let supports = roles.count == 2 ? "Supports both the previous and current figures." : "Supports the \(roles.first ?? "cited") figure."
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(comparison.current.metric): \(comparison.signedResult)% year over year")
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            ForEach([("Previous", comparison.previous), ("Current", comparison.current)], id: \.0) { role, figure in
                Text("\(role): \(figure.value) \(figure.scaleLabel), \(ResearchDate.display(figure.periodStart)) – \(ResearchDate.display(figure.periodEnd))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(supports) Calculated from the figures, not quoted.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The whole acquired excerpt, line by line, with every exact quote highlighted in place so a
/// table row keeps its period, unit and column headers. Literal matching only: the excerpt and
/// quotes are never altered. Long excerpts sit in a bounded box that opens at the first match.
struct OwnerExcerptView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let excerpt: String
    /// The quotes the tapped claim or figure uses.
    let focus: [String]
    /// Every quote this draft takes from the source.
    let others: [String]
    /// Copying is offered only when the source's recorded permissions allow excerpt display.
    let selectable: Bool
    @State private var step = 0

    var body: some View {
        let layout = OwnerExcerptLayout(excerpt: excerpt, focus: focus, others: others)
        let boxed = excerpt.count > 2_400
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(kicker: "As acquired, with whitespace normalized by extraction", title: "Acquired excerpt")
            VStack(alignment: .leading, spacing: 4) {
                Text(summary(layout)).font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                ForEach(layout.warnings, id: \.self) {
                    Text($0).font(.kea(.caption)).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            ScrollViewReader { proxy in
                Group {
                    if boxed {
                        ScrollView { lines(layout) }
                            .frame(height: typeSize.isAccessibilitySize ? 520 : 360)
                    } else {
                        lines(layout)
                    }
                }
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(Palette.accent).frame(width: 3) }
                .surface()
                .onAppear { if boxed, let first = layout.focusStarts.first { proxy.scrollTo(first, anchor: .center) } }
                if boxed, layout.focusStarts.count > 1 {
                    Button("Next highlighted passage (\(step % layout.focusStarts.count + 1) of \(layout.focusStarts.count))") {
                        step += 1
                        withMotion(reduceMotion: reduceMotion) { proxy.scrollTo(layout.focusStarts[step % layout.focusStarts.count], anchor: .center) }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            Text("Excerpt only. Open the original for everything around it. No page locator is available.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func lines(_ layout: OwnerExcerptLayout) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(layout.lines) { line in
                lineText(line)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(line.id)
                    // Surrounding lines stay readable in order; quoted lines say that they are quoted.
                    .accessibilityLabel((line.quoted ? "Quoted passage. " : "") + OwnerQuotedText.cells(line.plain).joined(separator: ", "))
            }
        }
    }

    @ViewBuilder private func lineText(_ line: OwnerExcerptLayout.Line) -> some View {
        if line.cells.count > 1 {
            // A table row: each cell wraps as a unit, so no figure is clipped at the edge.
            FlowLayout(spacing: 12) {
                ForEach(Array(line.cells.enumerated()), id: \.offset) { _, cell in
                    Text(cell).font(.mono(.footnote, weight: .regular)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
        } else {
            let text = Text(line.text).font(.kea(.body)).foregroundStyle(Palette.ink).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if selectable { text.textSelection(.enabled) } else { text }
        }
    }

    private func summary(_ layout: OwnerExcerptLayout) -> String {
        let count = layout.focusStarts.count
        if focus.isEmpty { return "No passage is highlighted." }
        if count == 0 { return "The quoted text was not found in this excerpt as supplied." }
        return count == 1 ? "The quoted passage is highlighted in place, with the lines around it."
                          : "\(count) quoted passages are highlighted in place, with the lines around them."
    }
}

/// Line model for an excerpt: which characters are quoted, without changing any of them.
struct OwnerExcerptLayout {
    struct Line: Identifiable {
        let id: Int
        let text: AttributedString
        /// Tab-separated table cells, when the line has any. Empty cells are dropped.
        let cells: [AttributedString]
        let plain: String
        let quoted: Bool
    }

    let lines: [Line]
    /// Line indices where a focused quote begins, in order.
    let focusStarts: [Int]
    let warnings: [String]

    init(excerpt: String, focus: [String], others: [String]) {
        let characters = Array(excerpt)
        var strong = [Bool](repeating: false, count: characters.count)
        var light = [Bool](repeating: false, count: characters.count)
        var starts: [Int] = []
        var notes: [String] = []

        func offsets(of quote: String) -> [Range<Int>] {
            guard !quote.isEmpty else { return [] }
            var found: [Range<Int>] = []
            var search = excerpt.startIndex
            while search < excerpt.endIndex, let range = excerpt.range(of: quote, options: .literal, range: search..<excerpt.endIndex) {
                let lower = excerpt.distance(from: excerpt.startIndex, to: range.lowerBound)
                found.append(lower..<(lower + excerpt.distance(from: range.lowerBound, to: range.upperBound)))
                search = range.upperBound
            }
            return found
        }
        func label(_ quote: String) -> String {
            let flat = quote.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return flat.count > 48 ? String(flat.prefix(48)) + "…" : flat
        }

        var seen = Set<String>()
        for quote in focus where seen.insert(quote).inserted {
            let ranges = offsets(of: quote)
            if ranges.isEmpty { notes.append("“\(label(quote))” was not found in this excerpt as supplied.") }
            if ranges.count > 1 { notes.append("“\(label(quote))” appears \(ranges.count) times. All matches are highlighted.") }
            for range in ranges { starts.append(range.lowerBound); for index in range { strong[index] = true } }
        }
        for quote in others where seen.insert(quote).inserted {
            for range in offsets(of: quote) { for index in range where !strong[index] { light[index] = true } }
        }

        var built: [Line] = []
        var lineStartOffsets: [Int] = []
        var cursor = 0
        while cursor <= characters.count {
            var end = cursor
            while end < characters.count, !characters[end].isNewline { end += 1 }
            var text = AttributedString()
            var cells: [AttributedString] = []
            var cell = AttributedString()
            var index = cursor, quoted = false
            while index < end {
                var run = index
                // A run shares one highlight state and never crosses a tab.
                while run < end, strong[run] == strong[index], light[run] == light[index],
                      (characters[run] == "\t") == (characters[index] == "\t") { run += 1 }
                let raw = String(characters[index..<run])
                var piece = AttributedString(raw)
                // Whitespace inside a quote is part of it, but an empty highlighted bar says nothing.
                let visible = !raw.allSatisfy(\.isWhitespace)
                if strong[index] {
                    if visible {
                        piece.backgroundColor = Palette.focus.opacity(0.24)
                        piece.inlinePresentationIntent = .stronglyEmphasized
                        quoted = true
                    }
                } else if light[index], visible {
                    piece.backgroundColor = Palette.raised
                }
                text.append(piece)
                if characters[index] == "\t" {
                    if !String(cell.characters).trimmingCharacters(in: .whitespaces).isEmpty { cells.append(cell) }
                    cell = AttributedString()
                } else {
                    cell.append(piece)
                }
                index = run
            }
            if !String(cell.characters).trimmingCharacters(in: .whitespaces).isEmpty { cells.append(cell) }
            lineStartOffsets.append(cursor)
            let plain = String(characters[cursor..<end])
            built.append(Line(id: built.count, text: text, cells: plain.contains("\t") ? cells : [], plain: plain, quoted: quoted))
            if end >= characters.count { break }
            cursor = end + 1
        }
        lines = built
        warnings = notes
        // Map each quote's first character to its line.
        focusStarts = Array(Set(starts.map { offset in (lineStartOffsets.lastIndex { $0 <= offset }) ?? 0 })).sorted()
    }
}

/// Quoted source text. Prose is shown as written. A quoted table row keeps its cells: tabs and
/// line breaks are cell boundaries, each cell wraps as a unit, and nothing is clipped, regrouped
/// or reformatted. Column headers are not part of a quoted row; they are in the excerpt.
struct OwnerQuotedText: View {
    let text: String
    var font: Font = .body
    var spokenPrefix: String?
    var tableAware = true

    static func cells(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "\t" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// A tab always separates table cells. Line breaks alone do so only when the pieces look
    /// like a row extracted one cell per line: short, and mostly figures after the label.
    /// Prose that extraction wrapped across lines is prose.
    static func isTableRow(_ text: String) -> Bool {
        let cells = cells(text)
        guard cells.count > 1 else { return false }
        if text.contains("\t") { return true }
        let figures = cells.dropFirst().filter { $0.range(of: #"\A[\s$€£¥()+\-–—%.,0-9]+\z"#, options: .regularExpression) != nil }.count
        return cells.allSatisfy { $0.count <= 48 } && figures * 2 >= cells.count - 1
    }

    /// Table rows for display. Without tabs, the line-separated pieces are one row. With tabs,
    /// a line holding several tab-separated cells is its own row, and runs of single-cell lines
    /// (headings, or cells that extraction put one per line) flow together as one row, so a
    /// quoted table neither loses its rows nor becomes one figure per line.
    static func rows(_ text: String) -> [[String]] {
        guard text.contains("\t") else { return [cells(text)] }
        var result: [[String]] = []
        var run: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let lineCells = cells(String(line))
            if lineCells.count >= 2 {
                if !run.isEmpty { result.append(run); run = [] }
                result.append(lineCells)
            } else {
                run.append(contentsOf: lineCells)
            }
        }
        if !run.isEmpty { result.append(run) }
        return result
    }

    /// Prose as written, except that a single line break inside a paragraph (an artifact of
    /// extraction) is shown as a space. Blank-line paragraph breaks are kept.
    static func prose(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<![\n\r])\r?\n(?![\n\r])"#, with: " ", options: .regularExpression)
    }

    var body: some View {
        let table = tableAware && Self.isTableRow(text)
        let shown = tableAware ? Self.prose(text) : text
        let cells = table ? Self.cells(text) : [shown]
        Group {
            if table {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(Self.rows(text).enumerated()), id: \.offset) { _, row in
                        FlowLayout(spacing: 14) {
                            ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                                Text(cell).font(index == 0 ? font : font.monospacedDigit()).foregroundStyle(Palette.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            } else {
                Text(shown).font(font).foregroundStyle(Palette.ink).lineSpacing(2)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((spokenPrefix.map { "\($0): " } ?? "") + cells.joined(separator: ", "))
    }
}
