import SwiftUI

/// Resolves `brief(id)` / `savedBrief(id)` independently of Today's filters.
struct BriefRouteView: View {
    @EnvironmentObject private var store: ResearchStore
    let id: String
    let preferSaved: Bool

    var body: some View {
        if preferSaved, let snapshot = store.savedSnapshot(id) {
            BriefReader(brief: snapshot.brief, context: .saved(snapshot))
        } else if let brief = store.currentBrief(id) {
            BriefReader(brief: brief, context: .current)
        } else if let snapshot = store.savedSnapshot(id) {
            BriefReader(brief: snapshot.brief, context: .saved(snapshot))
        } else {
            RouteUnavailableView(title: "This brief isn't available", message: "It's no longer in the loaded feed and wasn't saved on this device. Refresh Today or open the company to look for it.")
        }
    }
}

enum BriefContext: Equatable {
    case current
    case saved(SavedSnapshot)
    /// Synthetic contract-fixture preview: not saved, not tracked, links disabled.
    case preview(String)

    var isPreview: Bool { if case .preview = self { true } else { false } }
}

struct EvidenceSelection: Identifiable, Equatable {
    var evidenceID: String
    var id: String { evidenceID }
}

struct BriefReader: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    let brief: ResearchBrief
    let context: BriefContext

    @State private var anchor: String?
    @State private var restored = false
    @State private var showResumed = false
    @State private var evidence: EvidenceSelection?
    @State private var showAllFacts = false
    @State private var showAllSources = false
    @State private var showSourceDetails = false

    private let factLimit = 4
    private let sourceLimit = 3

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    header.id("top")
                    if case .saved(let snapshot) = context { savedBanner(snapshot).id("saved") }
                    if case .preview(let description) = context {
                        NoticeView(text: "Synthetic contract fixture. \(description)", symbol: "testtube.2", tone: .sample).id("preview")
                    }
                    lead.id("lead")
                    sourceDetails.id("coverage")
                    factsSection
                    readingsSection.id("readings")
                    if !brief.watchNext.isEmpty { questionsSection.id("questions") }
                    if let url = brief.filingURL, !brief.isDemo { originalFilingCard(url).id("filing") }
                    sourcesSection.id("sources")
                    Text("Research frames questions; it doesn't tell you what to buy or sell. Check the complete original source before making decisions.")
                        .font(.caption).foregroundStyle(Palette.muted).id("end")
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .readableWidth(680)
            }
            .scrollPosition(id: $anchor, anchor: .top)
            .overlay(alignment: .bottom) {
                if showResumed {
                    Button {
                        withAnimation { proxy.scrollTo("top", anchor: .top) }
                        showResumed = false
                    } label: {
                        Label("Resumed where you left off · Top", systemImage: "arrow.up")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                }
            }
        }
        .canvasBackground()
        .navigationTitle(brief.symbol)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !context.isPreview {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { store.toggleSaved(brief) } label: {
                        Image(systemName: store.isSaved(brief.id) ? "bookmark.fill" : "bookmark").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(store.isSaved(brief.id) ? "Remove from Saved" : "Save this version")
                }
            }
        }
        .sheet(item: $evidence) { selection in
            EvidenceSheet(brief: brief, startID: selection.evidenceID, linksEnabled: !context.isPreview && !brief.isDemo) { viewed in
                if !context.isPreview { store.markEvidenceViewed(viewed, in: brief.id) }
            }
        }
        .onAppear(perform: appear)
        .onChange(of: anchor) { _, newValue in
            guard restored, !context.isPreview else { return }
            store.setAnchor(newValue == "top" ? nil : newValue, for: brief.id)
            if newValue == "top" { showResumed = false }
        }
    }

    private func appear() {
        guard !restored else { return }
        if context.isPreview { restored = true; return }
        let saved = store.anchor(for: brief.id)
        store.markOpened(brief.id)
        if let saved, saved != "top" {
            // Expand progressive sections the anchor lives in so it can be reached.
            if saved.hasPrefix("fact-") { showAllFacts = true }
            if saved.hasPrefix("source-") { showAllSources = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                anchor = saved
                showResumed = true
                restored = true
                try? await Task.sleep(for: .seconds(5))
                withAnimation { showResumed = false }
            }
        } else {
            restored = true
        }
    }

    private var viewed: Set<String> { context.isPreview ? [] : store.viewedEvidence(brief.id) }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Badge(text: brief.kindLabel, symbol: brief.kindSymbol, tint: Palette.accent)
                CoverageBadge(brief: brief)
            }
            Button { router.push(.company(brief.symbol)) } label: {
                HStack(spacing: 8) {
                    TickerChip(symbol: brief.symbol, prominent: true)
                    Text(brief.companyName).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(context.isPreview)
            .accessibilityLabel("\(brief.companyName), open company")

            Text(brief.title).font(.serif(.title)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text("Published \(ResearchDate.displayWithTime(brief.publishedAt))")
                .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()

            if brief.isDemo {
                SampleModeLabel(detail: "Invented company scenario and evidence. This does not describe \(brief.companyName) or its actual performance.")
            } else if brief.isMetadataOnly {
                Text("Filing notice only · Document not analyzed")
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            }
        }
    }

    private var sourceDetails: some View {
        DisclosureGroup(isExpanded: $showSourceDetails) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Retrieved \(ResearchDate.displayWithTime(brief.retrievedAt))")
                    .font(.caption).monospacedDigit()
                Text(brief.coverageExplanation).font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Palette.muted).padding(.top, 8)
        } label: {
            Text("Source dates & coverage").font(.footnote).foregroundStyle(Palette.muted)
                .frame(minHeight: 44, alignment: .leading)
        }.tint(Palette.muted)
    }

    private func savedBanner(_ snapshot: SavedSnapshot) -> some View {
        let current = store.currentBrief(brief.id)
        let differs = current != nil && current != snapshot.brief
        return VStack(alignment: .leading, spacing: 10) {
            NoticeView(text: snapshot.savedAt.map { "Saved snapshot from \($0.formatted(date: .abbreviated, time: .shortened)). This is the version you kept; later versions never overwrite it." } ?? "Saved snapshot (saved before save times were recorded). This is the version you kept.", symbol: "bookmark.fill")
            if differs {
                Button { router.push(.brief(brief.id)) } label: {
                    Label("The feed has a different version · Open it", systemImage: "arrow.triangle.branch")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    // MARK: Body sections

    private var lead: some View {
        VStack(alignment: .leading, spacing: 8) {
            Kicker(text: "In brief", tint: Palette.muted)
            Text(brief.summary).font(.body).foregroundStyle(Palette.ink).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            let sourceIDs = Array(Set(brief.facts.filter { $0.text == brief.summary }.flatMap(\.evidenceIds))).sorted()
            if !sourceIDs.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(sourceIDs, id: \.self) { id in
                        EvidenceToken(id: id, viewed: viewed.contains(id)) { evidence = .init(evidenceID: id) }
                    }
                }
            } else if let firstSource = brief.sources.first {
                Button { evidence = .init(evidenceID: firstSource.id) } label: {
                    Label("Sources in this brief", systemImage: "doc.text.magnifyingglass")
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.focus)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the supplied sources without claiming an exact summary quotation")
            }
        }
    }

    @ViewBuilder private var factsSection: some View {
        SectionHeader(kicker: brief.isDemo ? "Facts · fictional inputs" : "Facts · from cited sources", title: "What the source says", detail: brief.isMetadataOnly ? "Filing metadata fields — the document itself wasn't read." : nil)
            .id("facts")
        if brief.facts.isEmpty {
            SectionStatusView(status: .empty, title: "No source facts", message: "This item carries no fact claims.")
        }
        let shown = showAllFacts ? brief.facts : Array(brief.facts.prefix(factLimit))
        ForEach(Array(shown.enumerated()), id: \.offset) { index, claim in
            ClaimRow(claim: claim, label: brief.isMetadataOnly ? "Filing field" : "Source statement", tint: Palette.ink, viewed: viewed) { evidence = .init(evidenceID: $0) }
                .id("fact-\(index)")
        }
        if brief.facts.count > factLimit && !showAllFacts {
            Button("Show all \(brief.facts.count) facts") { showAllFacts = true }.buttonStyle(SecondaryButtonStyle())
        }
    }

    @ViewBuilder private var readingsSection: some View {
        let hasBull = !brief.bullCase.isEmpty, hasBear = !brief.bearCase.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Interpretation · not a forecast",
                          title: hasBull && hasBear ? "Two readings" : (hasBull || hasBear ? "One supported reading" : "Readings"),
                          detail: hasBull && hasBear ? "Shown side by side so you can see where they disagree. Each cites the evidence it rests on." : nil)
            if !hasBull && !hasBear {
                SectionStatusView(status: .empty, title: brief.isMetadataOnly ? "No interpretation for a filing notice" : "No interpretations supported",
                                  message: brief.isMetadataOnly ? "The document hasn't been read, so the app offers no constructive or cautious reading. Open the original filing to form your own." : "The cited sources don't support an interpretation yet.")
            } else {
                ReadingBlock(title: "Constructive reading", symbol: "arrow.up.forward", tint: Palette.accent, wash: Palette.accentWash, claims: brief.bullCase,
                             emptyMessage: "These sources don't support a constructive reading. That is a statement about the evidence here, not about the company.",
                             viewed: viewed, idPrefix: "bull") { evidence = .init(evidenceID: $0) }
                ReadingBlock(title: "Cautious reading", symbol: "exclamationmark.triangle", tint: Palette.caution, wash: Palette.cautionWash, claims: brief.bearCase,
                             emptyMessage: "These sources don't support a cautious reading. That doesn't mean there are no risks.",
                             viewed: viewed, idPrefix: "bear") { evidence = .init(evidenceID: $0) }
            }
        }
    }

    private var questionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Open questions", title: "What to watch next")
            ForEach(Array(brief.watchNext.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(String(format: "%02d", index + 1)).font(.mono(.footnote, weight: .bold)).foregroundStyle(Palette.accent).accessibilityHidden(true)
                    Text(text).font(.body).foregroundStyle(Palette.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Question \(index + 1): \(text)")
            }
        }
    }

    private func originalFilingCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Kicker(text: "Original filing", tint: Palette.accent)
            Text("The app has not fetched or analyzed this document.").font(.subheadline).foregroundStyle(Palette.ink)
            if context.isPreview {
                Text("Links in synthetic fixtures are disabled.").font(.footnote).foregroundStyle(Palette.muted)
            } else {
                SafariLinkButton(title: "Open on sec.gov", url: url)
            }
            Text(url.absoluteString).font(.mono(.caption2)).foregroundStyle(Palette.muted).textSelection(.enabled).lineLimit(2)
        }
        .surface()
    }

    @ViewBuilder private var sourcesSection: some View {
        SectionHeader(kicker: "Evidence", title: "Sources", detail: "\(brief.sources.count) cited · tap to inspect")
        let shown = showAllSources ? brief.sources : Array(brief.sources.prefix(sourceLimit))
        ForEach(shown) { source in
            Button { evidence = .init(evidenceID: source.id) } label: {
                SourceRow(source: source, viewed: viewed.contains(source.id), isDemo: brief.isDemo)
            }
            .buttonStyle(.plain)
            .id("source-\(source.id)")
            .accessibilityHint("Opens the evidence sheet")
        }
        if brief.sources.count > sourceLimit && !showAllSources {
            Button("Show all \(brief.sources.count) sources") { showAllSources = true }.buttonStyle(SecondaryButtonStyle())
        }
    }
}

struct ClaimRow: View {
    let claim: ResearchClaim
    let label: String
    let tint: Color
    let viewed: Set<String>
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(claim.text).font(.body).foregroundStyle(Palette.ink).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("\(label): \(claim.text)")
            FlowLayout(spacing: 6) {
                Kicker(text: claim.isFact ? "Fact" : "Interpretation", tint: tint)
                    .padding(.trailing, 4)
                    .frame(minHeight: 32)
                    .accessibilityHidden(true)
                ForEach(claim.evidenceIds, id: \.self) { id in
                    EvidenceToken(id: id, viewed: viewed.contains(id)) { open(id) }
                }
            }
        }
        .padding(.leading, 14)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
    }
}

struct ReadingBlock: View {
    let title: String
    let symbol: String
    let tint: Color
    let wash: Color
    let claims: [ResearchClaim]
    let emptyMessage: String
    let viewed: Set<String>
    let idPrefix: String
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(tint)
                .accessibilityAddTraits(.isHeader)
            if claims.isEmpty {
                Text(emptyMessage).font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(claims.enumerated()), id: \.offset) { index, claim in
                ClaimRow(claim: claim, label: title, tint: tint, viewed: viewed, open: open)
                    .id("\(idPrefix)-\(index)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wash.opacity(claims.isEmpty ? 0.45 : 1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct SourceRow: View {
    let source: ResearchEvidence
    let viewed: Bool
    let isDemo: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(source.id).font(.mono(.footnote, weight: .bold)).foregroundStyle(Palette.accent)
                .frame(minWidth: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(source.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                Text(source.excerpt).font(.footnote).foregroundStyle(Palette.muted).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text(isDemo ? "No real source" : source.ownerLabel).font(.caption2)
                    Text("·").accessibilityHidden(true)
                    Text(ResearchDate.display(source.publishedAt)).font(.caption2).monospacedDigit()
                    if viewed { Badge(text: "Viewed", symbol: "checkmark", tint: Palette.muted) }
                }
                .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
        }
        .surface(padding: 14)
        .accessibilityElement(children: .combine)
    }
}
