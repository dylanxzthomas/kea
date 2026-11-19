import SwiftUI

// Private draft reader and its evidence sheet.
//
// Reading order is fixed: the calculated figure, what the source says (exact quotes), any
// possible interpretation with its qualifier attached, open questions, sources, then the
// folded technical record (every recorded limit verbatim, and how the draft was made). Source text, calculations and
// AI-written text are labeled separately. There is no share or export control.

// MARK: - Route resolution

/// Resolves one private version: the copy saved on this device first (the exact version with
/// its original clocks), otherwise the owner server's stored draft.
struct OwnerDraftRouteView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    let symbol: String
    let versionID: String
    let preferSaved: Bool
    @Binding var showConnection: Bool
    /// Keeps the open draft steady while the store's single detail slot moves on. Bound to the
    /// exact session that supplied it: a disconnect or reconnect is a different session, and
    /// content from an earlier one is never shown under it.
    @State private var pinned: (draft: OwnerDraft, session: UUID)?

    private var pinnedHere: OwnerDraft? {
        guard owner.isConnected, let pinned, pinned.session == owner.sessionID, pinned.draft.versionId == versionID else { return nil }
        return pinned.draft
    }

    private var loadedHere: OwnerDraft? {
        guard owner.requestedDraftID == versionID, owner.detailPhase == .loaded, let draft = owner.selectedDraft, draft.versionId == versionID else { return nil }
        return draft
    }

    var body: some View {
        Group {
            if let draft = owner.availableSavedDraft(versionID) {
                OwnerDraftReader(draft: draft, snapshot: owner.savedSnapshot(versionID))
            } else if owner.isSaved(versionID) {
                unavailable(title: "Your saved version is unavailable",
                            message: "This private version is preserved on this device, but its text can't be shown now, usually because source access has expired. Nothing was deleted.")
            } else if let draft = loadedHere ?? pinnedHere {
                OwnerDraftReader(draft: draft, snapshot: nil)
            } else if !owner.isConnected {
                unavailable(title: "Private workspace not connected",
                            message: "This version isn't saved on this device, so it can only be read while connected.",
                            connect: true)
            } else if owner.requestedDraftID == versionID, case .failed(let message) = owner.detailPhase {
                unavailable(title: "This private draft couldn't be opened",
                            message: "\(message) Nothing was substituted.", retry: true)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Opening the stored draft…").font(.footnote).foregroundStyle(Palette.muted).accessibilityAddTraits(.updatesFrequently)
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
        .task(id: "\(versionID)|\(owner.isConnected)|\(owner.sessionID)") { loadIfNeeded() }
        .onChange(of: loadedHere) { _, draft in if let draft { pinned = (draft, owner.sessionID) } }
        .onChange(of: owner.sessionID) { _, _ in pinned = nil }
        .onAppear { if let loadedHere { pinned = (loadedHere, owner.sessionID) } }
    }

    private func loadIfNeeded() {
        guard owner.availableSavedDraft(versionID) == nil, !owner.isSaved(versionID), owner.isConnected,
              loadedHere == nil, pinnedHere == nil,
              !(owner.requestedDraftID == versionID && owner.detailPhase == .loading) else { return }
        owner.loadDraft(symbol: symbol, versionID: versionID)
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

struct OwnerEvidenceSelection: Identifiable, Equatable {
    let evidenceID: String
    /// The exact quotes the tapped claim or figure takes from this source.
    let quotes: [String]
    var id: String { evidenceID + "|" + String(quotes.joined(separator: "|").hashValue) }
}

// MARK: - Reader

struct OwnerDraftReader: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let draft: OwnerDraft
    /// Non-nil when this is the copy saved on this device.
    let snapshot: OwnerSavedSnapshot?

    @State private var anchor: String?
    @State private var restored = false
    @State private var showResumed = false
    @State private var evidence: OwnerEvidenceSelection?
    @State private var viewed: Set<String> = []
    @State private var showAllFacts = false
    @State private var showStatus = false
    @State private var showProvenance = false
    @State private var showLimits = false
    @State private var saveFailure: String?
    @State private var anchorSave: Task<Void, Never>?
    @ScaledMetric(relativeTo: .footnote) private var indexWidth: CGFloat = 18

    private let factLimit = 6
    private var isSaved: Bool { owner.isSaved(draft.versionId) }
    /// A model can return the required qualifier as the whole "interpretation". That is not analysis.
    private var writtenInterpretations: [OwnerDraftClaim] {
        draft.draft.interpretations.filter { !Self.isOnlyQualifier($0) }
    }

    static func isOnlyQualifier(_ claim: OwnerDraftClaim) -> Bool {
        let strip: (String) -> String = { $0.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)) }
        return strip(claim.text) == strip(claim.qualifier)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    header.id("top")
                    if !draft.comparisons.isEmpty { comparisonSection.id("comparisons") }
                    // Reading position is tracked per top-level section.
                    factsSection.id("facts")
                    interpretationSection.id("interpretation")
                    if !draft.draft.questions.isEmpty { questionsSection.id("questions") }
                    sourcesSection.id("sources")
                    // The long technical record comes last and stays folded.
                    recordSection.id("record")
                    Text("A private draft frames questions; it doesn't tell you what to buy or sell. Check the full original source before deciding anything.")
                        .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true).id("end")
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 40)
                .readableWidth(680)
            }
            .scrollPosition(id: $anchor, anchor: .top)
            .overlay(alignment: .bottom) {
                if showResumed {
                    Button {
                        withMotion(reduceMotion: reduceMotion) { proxy.scrollTo("top", anchor: .top) }
                        withMotion(Motion.fade, reduceMotion: reduceMotion) { showResumed = false }
                    } label: {
                        Label("Resumed where you left off · Back to top", systemImage: "arrow.up")
                            // A transient pill: capped so it never covers the text it sits over.
                            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                            .font(.footnote.weight(.semibold)).foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Palette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { statusStrip }
        .environment(\.evidenceLabels, draft.evidenceLabels)
        .canvasBackground()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleSave) {
                    Image(systemName: isSaved ? "archivebox.fill" : "archivebox")
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(isSaved ? "Remove this private save" : "Save this version privately")
                .accessibilityHint("Private saves stay on this device, apart from Saved research")
                .sensoryFeedback(trigger: isSaved) { _, saved in saved ? .success : .selection }
            }
        }
        .sheet(item: $evidence) { selection in
            OwnerEvidenceSheet(draft: draft, startID: selection.evidenceID, focusQuotes: selection.quotes) { viewed.insert($0) }
        }
        .sheet(isPresented: $showStatus) { OwnerDraftStatusSheet(draft: draft, snapshot: snapshot) }
        .alert("Private save", isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(saveFailure ?? "") }
        .onAppear(perform: appear)
        .onChange(of: anchor) { _, value in
            guard restored else { return }
            if value == "top" { showResumed = false }
            scheduleAnchorSave(value == "top" ? nil : value)
        }
        .onDisappear { flushAnchor() }
    }

    // MARK: Status

    /// Always on screen while a private draft is open.
    private var statusStrip: some View {
        Button { showStatus = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "lock.doc").foregroundStyle(Palette.caution).accessibilityHidden(true)
                Text(typeSize.isAccessibilitySize ? "Private AI draft · not reviewed" : "Private AI draft · review not verified · unpublished")
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "info.circle").foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Palette.ink)
            .padding(.horizontal, 20).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Palette.cautionWash)
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The strip is a persistent label; its full wording is in the sheet at any size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityLabel("Private AI draft. Review not verified. Unpublished.")
        .accessibilityHint("Explains what a private draft is and its limits")
    }

    // MARK: Save and position

    private func toggleSave() {
        let saving = !isSaved
        do {
            if saving { try owner.save(draft) } else {
                flushAnchor(cancelOnly: true)
                try owner.removeSaved(draft.versionId)
            }
            AccessibilityNotification.Announcement(saving ? "Saved this version privately on this device" : "Removed the private save").post()
        } catch {
            saveFailure = (error as? LocalizedError)?.errorDescription ?? "The private save could not be updated."
        }
    }

    private func appear() {
        guard !restored else { return }
        if let saved = snapshot?.anchor, saved != "top" {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                anchor = saved
                showResumed = true
                restored = true
                try? await Task.sleep(for: .seconds(5))
                withMotion(Motion.fade, reduceMotion: reduceMotion) { showResumed = false }
            }
        } else {
            restored = true
        }
    }

    /// The store writes its file on every anchor change, so positions are saved after scrolling settles.
    private func scheduleAnchorSave(_ value: String?) {
        anchorSave?.cancel()
        guard isSaved else { return }
        let versionID = draft.versionId
        anchorSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            try? owner.setAnchor(value, for: versionID)
        }
    }

    private func flushAnchor(cancelOnly: Bool = false) {
        anchorSave?.cancel(); anchorSave = nil
        guard !cancelOnly, restored, isSaved, owner.savedSnapshot(draft.versionId)?.anchor != (anchor == "top" ? nil : anchor) else { return }
        try? owner.setAnchor(anchor == "top" ? nil : anchor, for: draft.versionId)
    }

    private func open(_ evidenceID: String, quotes: [String]) {
        evidence = .init(evidenceID: evidenceID, quotes: quotes)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CompanyMark(symbol: draft.company.symbol, size: 32)
                Text(draft.company.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Text(draft.draft.title).font(.display(.title, weight: .bold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text("Generated \(ownerClock(draft.provenance.completedAt)) · Read from the owner server \(ownerClock(draft.inspectedAt))")
                .font(.footnote).foregroundStyle(Palette.muted).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)

            OwnerSyntheticBanner()

            if let snapshot {
                NoticeView(text: "Saved privately \(snapshot.savedAt.formatted(date: .abbreviated, time: .shortened)). This is the exact version you saved. Reopening it does not refresh the sources or the draft.", symbol: "archivebox.fill")
            }
            newerVersion
        }
    }

    /// A newer stored draft is a different version, offered beside this one, never swapped in.
    @ViewBuilder private var newerVersion: some View {
        if let newest = owner.listings[draft.company.symbol]?.items.first, newest.versionId != draft.versionId,
           let newestDate = ResearchDate.parse(newest.generatedAt), let thisDate = ResearchDate.parse(draft.provenance.completedAt), newestDate > thisDate {
            NavigationLink(value: OwnerRoute.draft(symbol: draft.company.symbol, versionID: newest.versionId, preferSaved: owner.availableSavedDraft(newest.versionId) != nil)) {
                Label("A newer stored draft exists · open it", systemImage: "arrow.triangle.branch")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityHint("Opens the newer version. This version is not changed.")
        }
    }

    // MARK: Sections

    /// Exact supplied strings only. Arithmetic that validates is still not a reviewed figure.
    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(kicker: "Calculated from source figures · not reviewed", title: "Financial comparison",
                          detail: draft.comparisons.count == 1 ? "A selected year-over-year comparison, not complete financial coverage."
                                                                 : "Selected year-over-year comparisons, not complete financial coverage.")
            ForEach(Array(draft.comparisons.enumerated()), id: \.element.id) { index, comparison in
                ComparisonRow(comparison: comparison, viewed: viewed, versionContext: draft.numberContext(snapshot == nil ? "stored" : "saved")) { id in
                    open(id, quotes: (comparison.previous.citations + comparison.current.citations).filter { $0.evidenceId == id }.map(\.quote))
                }
                .id("comparison-\(index)")
                if index < draft.comparisons.count - 1 { Hairline() }
            }
        }
    }

    private var factsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(kicker: "Exact quotes from the acquired excerpt", title: "What the source says",
                          detail: "Quoted as written, including table rows. A quote is the source's statement, not a checked fact.")
            let facts = draft.draft.facts
            let shown = showAllFacts ? facts : Array(facts.prefix(factLimit))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, claim in
                    claimRow(claim, index: index + 1, kind: "Source statement", spoken: "Source statement, exact quote")
                        .id("fact-\(index)")
                    if index < shown.count - 1 { Hairline(inset: 30) }
                }
            }
            if facts.count > factLimit && !showAllFacts {
                Button("Show all \(facts.count) source statements") { withMotion(Motion.disclose, reduceMotion: reduceMotion) { showAllFacts = true } }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    @ViewBuilder private var interpretationSection: some View {
        if writtenInterpretations.isEmpty {
            // Weak output is stated in one line, not dressed up as a section.
            NoticeView(text: draft.draft.interpretations.isEmpty
                        ? "No interpretation in this draft. It contains source statements\(draft.comparisons.isEmpty ? "" : " and calculated figures") only."
                        : "No interpretation was written: the model returned only its required label. Read this draft as extraction\(draft.comparisons.isEmpty ? "" : " and arithmetic"), not analysis.",
                       symbol: "text.badge.xmark", tone: .caution)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(kicker: "AI-written · not reviewed · not a forecast", title: "Possible interpretation")
                ForEach(Array(writtenInterpretations.enumerated()), id: \.offset) { index, claim in
                    claimRow(claim, index: index + 1, kind: "Interpretation", spoken: "Possible interpretation, AI-written, not reviewed")
                        .id("interpretation-\(index)")
                    if index < writtenInterpretations.count - 1 { Hairline(inset: 30) }
                }
            }
        }
    }

    private func claimRow(_ claim: OwnerDraftClaim, index: Int, kind: String, spoken: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(index)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                .frame(minWidth: indexWidth, alignment: .leading).fixedSize().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(claim.text).font(.body).foregroundStyle(Palette.ink).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(spoken): \(claim.text)")
                if !claim.qualifier.isEmpty {
                    Text(claim.qualifier).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                FlowLayout(spacing: 6) {
                    Text(kind).font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                        .frame(minHeight: 44).accessibilityHidden(true)
                    ForEach(claim.evidenceIDs, id: \.self) { id in
                        EvidenceToken(id: id, viewed: viewed.contains(id)) { open(id, quotes: claim.quotes(for: id)) }
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var questionsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(kicker: "AI-written · not reviewed", title: "Open questions")
            ForEach(Array(draft.draft.questions.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                        .frame(minWidth: indexWidth, alignment: .leading).fixedSize().accessibilityHidden(true)
                    Text(text).font(.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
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

    /// Scope in one line; every recorded limit and the generation record verbatim, folded.
    private var recordSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Coverage and record", detail: scopeLine)
            if !draft.unknowns.isEmpty {
                disclosure("Limits recorded with this draft (\(draft.unknowns.count))", isOn: $showLimits) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(draft.unknowns.enumerated()), id: \.offset) { index, text in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "circle.dashed").font(.footnote).foregroundStyle(Palette.muted)
                                    .frame(minWidth: indexWidth, alignment: .leading).accessibilityHidden(true)
                                Text(text).font(.subheadline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 8)
                            .overlay(alignment: .bottom) { if index < draft.unknowns.count - 1 { Hairline(inset: 30) } }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            disclosure("How this draft was made", isOn: $showProvenance) {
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
                    Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Palette.muted)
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
            Text(label).font(.subheadline).foregroundStyle(Palette.muted)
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
                Text(source.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                metaLine([source.ownerLabel, "Published \(ResearchDate.display(source.publishedAt))",
                          "\(quoteCount) \(quoteCount == 1 ? "quote" : "quotes") used"] + (viewed ? ["Viewed"] : []))
                    .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint).padding(.top, 3).accessibilityHidden(true)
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
                        SectionHeader(title: "Times", detail: "Original times. Opening this draft again does not change them or refresh anything.")
                        ForEach(draft.sources) { source in
                            OwnerDetailRow(label: "\(draft.evidenceLabel(source.id)) published", value: ownerClock(source.publishedAt))
                            OwnerDetailRow(label: "\(draft.evidenceLabel(source.id)) retrieved", value: ownerClock(source.retrievedAt))
                        }
                        OwnerDetailRow(label: "Draft generated", value: ownerClock(draft.provenance.completedAt))
                        OwnerDetailRow(label: "Read from owner server", value: ownerClock(draft.inspectedAt))
                        if let snapshot { OwnerDetailRow(label: "Saved privately", value: snapshot.savedAt.formatted(date: .abbreviated, time: .shortened)) }
                    }
                }
                .padding(20)
                .readableWidth(640)
            }
            .canvasBackground()
            .navigationTitle("Private draft")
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let draft: OwnerDraft
    let startID: String
    let focusQuotes: [String]
    let onViewed: (String) -> Void

    @State private var selectedID = ""
    @State private var showFullExcerpt = false

    private var source: OwnerDraftSource? { draft.source(selectedID) }
    /// The tapped claim's quotes on its own source; every quote the draft uses on any other.
    private var quotes: [String] { selectedID == startID && !focusQuotes.isEmpty ? focusQuotes : draft.quotes(from: selectedID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if draft.sources.count > 1 { picker }
                    if let source {
                        content(source)
                    } else {
                        SectionStatusView(status: .unavailable, title: "This citation isn't in this draft", message: "The citation doesn't match an acquired source. No replacement was shown.")
                        Button("Back to the draft") { dismiss() }.buttonStyle(SecondaryButtonStyle())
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
            showFullExcerpt = false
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
            Label(source.ownerLabel, systemImage: "building.columns").font(.footnote).foregroundStyle(Palette.muted)
            Text("Published \(ownerClock(source.publishedAt)) · Retrieved \(ownerClock(source.retrievedAt))")
                .font(.footnote).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }

        if !quotes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(kicker: "Exact text match in the acquired excerpt", title: quotes.count == 1 ? "Quoted passage" : "Quoted passages")
                ForEach(Array(quotes.enumerated()), id: \.offset) { _, quote in
                    OwnerQuoteContext(excerpt: source.excerpt, quote: quote, selectable: source.permissions.excerptDisplay)
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { showFullExcerpt.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(showFullExcerpt ? "Hide the full acquired excerpt" : "Show the full acquired excerpt (\(source.excerpt.count.formatted()) characters)")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(showFullExcerpt ? 180 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showFullExcerpt ? "Expanded" : "Collapsed")
            if showFullExcerpt {
                OwnerExcerptText(text: OwnerQuoteHighlight.attributed(source.excerpt, quotes: draft.quotes(from: source.id)), selectable: source.permissions.excerptDisplay)
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.accent).frame(width: 3) }
                    .surface()
                    .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
            Text("Excerpt only, with whitespace normalized by extraction. Open the original for full context. No page locator is available.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }

        let backlinks = draft.backlinks(citing: source.id)
        if !backlinks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(kicker: "How it's used in this draft", title: "Cited by")
                ForEach(backlinks) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        switch item.kind {
                        case .sourceStatement:
                            Kicker(text: "What the source says · exact quote", tint: Palette.ink)
                            Text(item.text).font(.subheadline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        case .interpretation:
                            Kicker(text: "Possible interpretation · AI-written, not reviewed", tint: Palette.ink)
                            Text(item.text).font(.subheadline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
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
            Text(source.permissions.basis).font(.footnote).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            OwnerDetailRow(label: "Model use", value: source.permissions.modelUse ? "Authorized" : "Not authorized")
            OwnerDetailRow(label: "Public excerpt display", value: source.permissions.excerptDisplay ? "Authorized" : "Not authorized")
            OwnerDetailRow(label: "Public derivative display", value: source.permissions.derivativeDisplay ? "Authorized" : "Not authorized")
            OwnerDetailRow(label: "Access expires", value: source.permissions.expiresAt.map(ownerClock) ?? "No expiry recorded")
            Text("You are reading this as the owner. Private inspection does not make it publishable.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }

        VStack(alignment: .leading, spacing: 10) {
            Kicker(text: "Original")
            if fixture != nil {
                Text("Links are disabled in synthetic fixtures.").font(.subheadline).foregroundStyle(Palette.muted)
            } else if let url = source.originalURL {
                SafariLinkButton(title: "Open original", url: url)
                    .accessibilityLabel("Open original: \(source.title)")
                Text("Opens in an in-app browser. Close it to come back to this sheet and your place in the draft.")
                    .font(.caption).foregroundStyle(Palette.muted)
                Text(source.url).font(.mono(.caption2)).foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                Text("The source link isn't a secure web address, so it isn't opened.").font(.subheadline).foregroundStyle(Palette.muted)
            }
        }
    }

    private func calculation(_ comparison: ResearchComparison, citing evidenceID: String) -> some View {
        let roles = [("previous", comparison.previous), ("current", comparison.current)]
            .filter { $0.1.citations.contains { $0.evidenceId == evidenceID } }.map(\.0)
        let supports = roles.count == 2 ? "Supports both the previous and current figures." : "Supports the \(roles.first ?? "cited") figure."
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(comparison.current.metric): \(comparison.signedResult)% year over year")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            ForEach([("Previous", comparison.previous), ("Current", comparison.current)], id: \.0) { role, figure in
                Text("\(role): \(figure.value) \(figure.scaleLabel), \(ResearchDate.display(figure.periodStart)) – \(ResearchDate.display(figure.periodEnd))")
                    .font(.footnote).foregroundStyle(Palette.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(supports) Calculated from the figures, not quoted.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Excerpt text. Copying is offered only when the source's recorded permissions allow excerpt display.
struct OwnerExcerptText: View {
    let text: AttributedString
    let selectable: Bool
    var body: some View {
        if selectable {
            Text(text).font(.body).foregroundStyle(Palette.ink).lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } else {
            Text(text).font(.body).foregroundStyle(Palette.ink).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One exact quote shown inside a window of the excerpt around its first occurrence.
struct OwnerQuoteContext: View {
    let excerpt: String
    let quote: String
    let selectable: Bool

    var body: some View {
        let window = OwnerQuoteHighlight.window(excerpt, around: quote)
        VStack(alignment: .leading, spacing: 8) {
            OwnerExcerptText(text: OwnerQuoteHighlight.attributed(window.text, quotes: [quote]), selectable: selectable)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(Palette.accent).frame(width: 3) }
            if window.occurrences > 1 {
                Text("This exact text appears \(window.occurrences) times in the excerpt. The draft does not record which occurrence it used; the first is shown.")
                    .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } else if window.occurrences == 0 {
                Text("This quote was not found in the excerpt as supplied.")
                    .font(.caption).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
            }
        }
        .surface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quoted passage: \(quote)")
    }
}

/// Literal matching only. The excerpt and quote are never altered; context outside the window is elided.
enum OwnerQuoteHighlight {
    static func attributed(_ text: String, quotes: [String]) -> AttributedString {
        var result = AttributedString(text)
        for quote in quotes where !quote.isEmpty {
            var start = result.startIndex
            while start < result.endIndex, let range = result[start...].range(of: quote) {
                result[range].backgroundColor = Palette.focus.opacity(0.22)
                result[range].font = .body.weight(.semibold)
                start = range.upperBound
            }
        }
        return result
    }

    static func window(_ excerpt: String, around quote: String, context: Int = 220) -> (text: String, occurrences: Int) {
        guard !quote.isEmpty, let first = excerpt.range(of: quote, options: .literal) else { return (quote, 0) }
        var occurrences = 0
        var search = excerpt.startIndex
        while search < excerpt.endIndex, let found = excerpt.range(of: quote, options: .literal, range: search..<excerpt.endIndex) {
            occurrences += 1
            search = found.upperBound
        }
        let lower = excerpt.index(first.lowerBound, offsetBy: -context, limitedBy: excerpt.startIndex) ?? excerpt.startIndex
        let upper = excerpt.index(first.upperBound, offsetBy: context, limitedBy: excerpt.endIndex) ?? excerpt.endIndex
        let text = (lower > excerpt.startIndex ? "… " : "") + excerpt[lower..<upper] + (upper < excerpt.endIndex ? " …" : "")
        return (String(text), occurrences)
    }
}
