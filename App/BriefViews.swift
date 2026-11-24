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
            RouteUnavailableView(title: "This brief isn't here anymore", message: "It's not in the current feed and wasn't saved on this device. Refresh Today or open the company to find newer research.")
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
    @State private var showCoverage = false
    /// Watch-next number column grows with Dynamic Type, matching ClaimRow.
    @ScaledMetric(relativeTo: .footnote) private var questionIndexWidth: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let factLimit = 4
    private let sourceLimit = 3

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    header.id("top")
                    if case .saved(let snapshot) = context { savedNote(snapshot).id("saved") }
                    if case .preview(let description) = context {
                        NoticeView(text: "Synthetic contract fixture. \(description)", symbol: "testtube.2", tone: .sample).id("preview")
                    }
                    lead.id("lead")
                    factsSection
                    // Only reviewed, typed comparisons; legacy and metadata briefs carry none, so no empty section.
                    if !brief.comparisons.isEmpty && !brief.isMetadataOnly { comparisonSection.id("comparisons") }
                    if !brief.analysis.isEmpty { analysisSection.id("analysis") }
                    if brief.analysis.isEmpty || !brief.bullCase.isEmpty || !brief.bearCase.isEmpty {
                        readingsSection.id("readings")
                    }
                    if !brief.watchNext.isEmpty { questionsSection.id("questions") }
                    if let url = brief.filingURL, !brief.isDemo { originalFiling(url).id("filing") }
                    sourcesSection.id("sources")
                    Text("Kea frames questions; it doesn't tell you what to buy or sell. Check the full original source before deciding anything.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).id("end")
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 40)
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
                            .font(.kea(.footnote, weight: .semibold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Palette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                }
            }
        }
        // Opaque durable evidence IDs are shown as this brief's local E1/E2 labels.
        .environment(\.evidenceLabels, brief.evidenceLabels)
        .canvasBackground()
        .navigationTitle(brief.symbol)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !context.isPreview {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: toggleSave) {
                        Image(systemName: store.isSaved(brief.id) ? "bookmark.fill" : "bookmark")
                            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(store.isSaved(brief.id) ? "Remove from Saved" : "Save this version")
                    .sensoryFeedback(trigger: store.isSaved(brief.id)) { _, saved in saved ? .success : .selection }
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

    /// Save is acknowledged three ways: the bookmark symbol, a haptic, and a VoiceOver announcement.
    private func toggleSave() {
        let saving = !store.isSaved(brief.id)
        withMotion(reduceMotion: reduceMotion) { store.toggleSaved(brief) }
        AccessibilityNotification.Announcement(saving ? "Saved this version to this device" : "Removed from Saved").post()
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
                withMotion(Motion.fade, reduceMotion: reduceMotion) { showResumed = false }
            }
        } else {
            restored = true
        }
    }

    private var viewed: Set<String> { context.isPreview ? [] : store.viewedEvidence(brief.id) }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { router.push(.company(brief.symbol)) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(brief.companyName).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text(brief.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(context.isPreview)
            .accessibilityLabel("Open \(brief.companyName), \(brief.symbol)")

            Text(brief.title).font(.display(.title)).tracking(-0.5).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 8) {
                Text("\(brief.kindLabel) · Published \(ResearchDate.displayWithTime(brief.publishedAt)) · Retrieved \(ResearchDate.displayWithTime(brief.retrievedAt))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if !brief.isDemo { CoverageBadge(brief: brief) }
            }

            if brief.isDemo {
                SampleBanner(text: "This scenario describes an imaginary company, not \(brief.companyName). It isn't a report on actual performance, and no real document is cited.")
            } else {
                coverageDisclosure
            }
        }
    }

    /// Coverage explained on demand rather than as a permanent panel.
    private var coverageDisclosure: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { showCoverage.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: brief.coverageSymbol).foregroundStyle(Palette.muted).accessibilityHidden(true)
                    Text("What this covers").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.down").font(.kea(.caption2, weight: .bold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(showCoverage ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showCoverage ? "Expanded" : "Collapsed")
            if showCoverage {
                Text(brief.coverageExplanation).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func savedNote(_ snapshot: SavedSnapshot) -> some View {
        let current = store.currentBrief(brief.id)
        let differs = current != nil && current != snapshot.brief
        return VStack(alignment: .leading, spacing: 6) {
            NoticeView(text: snapshot.savedAt.map { "Saved \($0.formatted(date: .abbreviated, time: .shortened)). This is the version you kept; later versions never overwrite it." } ?? "Saved before save times were recorded. This is the version you kept.", symbol: "bookmark.fill")
            if differs {
                Button { router.push(.brief(brief.id)) } label: {
                    Label("Today has a different version — open it", systemImage: "arrow.triangle.branch")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    // MARK: Body

    private var lead: some View {
        VStack(alignment: .leading, spacing: 8) {
            // A lead that quotes a cited fact is labeled as such. A paraphrased lead (legacy
            // payloads) is labeled "Summary" so it is never mistaken for a quotation or for
            // AI interpretation. Samples already carry the Sample banner directly above.
            if brief.facts.contains(where: { $0.text == brief.summary }) {
                Text(brief.isMetadataOnly ? "Filing field" : "Source statement")
                    .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            } else if !brief.isDemo {
                Text("Summary").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    .accessibilityHint("Summary of this brief. Source statements are listed below with their citations.")
            }
            Text(brief.summary).font(.kea(.title3)).foregroundStyle(Palette.ink).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            let cited = Set(brief.facts.filter { $0.text == brief.summary }.flatMap(\.evidenceIds))
            let sourceIDs = brief.sources.map(\.id).filter(cited.contains) + cited.subtracting(brief.sources.map(\.id)).sorted()
            if !sourceIDs.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(sourceIDs, id: \.self) { id in
                        EvidenceToken(id: id, viewed: viewed.contains(id)) { evidence = .init(evidenceID: id) }
                    }
                }
            } else if let firstSource = brief.sources.first {
                Button { evidence = .init(evidenceID: firstSource.id) } label: {
                    Label("Sources in this brief", systemImage: "doc.text.magnifyingglass")
                        .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.focus)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the source material included with this brief")
            }
        }
    }

    private var factsSection: some View {
        VStack(alignment: .leading, spacing: 6) { factsContent }
    }

    @ViewBuilder private var factsContent: some View {
        SectionHeader(kicker: brief.isDemo ? "Fictional inputs" : "Source statements", title: "What the source says",
                      detail: brief.isMetadataOnly ? "Filing metadata fields. The document itself hasn't been read." : nil)
            .id("facts")
        if brief.facts.isEmpty {
            SectionStatusView(status: .empty, title: "No source facts", message: "This item carries no fact claims.")
        }
        let shown = showAllFacts ? brief.facts : Array(brief.facts.prefix(factLimit))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, claim in
                ClaimRow(claim: claim, label: brief.isMetadataOnly ? "Filing field" : "Source statement", index: index + 1, factLabel: brief.isMetadataOnly ? "Filing field" : "Source statement", viewed: viewed) { evidence = .init(evidenceID: $0) }
                    .id("fact-\(index)")
                if index < shown.count - 1 { Hairline(inset: 30) }
            }
        }
        if brief.facts.count > factLimit && !showAllFacts {
            Button("Show all \(brief.facts.count) facts") { withMotion(Motion.disclose, reduceMotion: reduceMotion) { showAllFacts = true } }.buttonStyle(SecondaryButtonStyle())
        }
    }

    /// Exact supplied strings only: the result, values and scale are never recomputed, rounded,
    /// regrouped or colored as good/bad. Labeled as a calculation, distinct from source quotes and AI analysis.
    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(kicker: "Calculated from source figures", title: "Financial comparison",
                          detail: brief.comparisons.count == 1 ? "A selected year-over-year comparison, not complete financial coverage."
                                                                 : "Selected year-over-year comparisons, not complete financial coverage.")
            ForEach(Array(brief.comparisons.enumerated()), id: \.element.id) { index, comparison in
                ComparisonRow(comparison: comparison, viewed: viewed, versionContext: numberVersionContext) { evidence = .init(evidenceID: $0) }
                    .id("comparison-\(index)")
                if index < brief.comparisons.count - 1 { Hairline() }
            }
        }
    }

    /// The viewed version: a different brief, version or saved/current/preview copy is a context
    /// replacement, so reopening or switching versions never replays a number change.
    private var numberVersionContext: String {
        let viewing: String = switch context {
        case .current: "current"
        case .saved(let snapshot): "saved-\(snapshot.savedAt?.timeIntervalSince1970 ?? 0)"
        case .preview(let description): "preview-\(description.hashValue)"
        }
        return "\(brief.isDemo ? "sample" : "live")|\(brief.symbol)|\(brief.id)|\(brief.retrievedAt)|\(viewing)"
    }

    private var analysisSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(kicker: "AI-assisted interpretation", title: "Our analysis",
                          detail: "Reasoning from the cited excerpts. Check the supporting evidence and its limits.")
            ForEach(Array(brief.analysis.enumerated()), id: \.offset) { index, claim in
                ClaimRow(claim: claim, label: "Our analysis, AI-assisted interpretation", index: index + 1, viewed: viewed) {
                    evidence = .init(evidenceID: $0)
                }
                .id("analysis-\(index)")
                if index < brief.analysis.count - 1 { Hairline(inset: 30) }
            }
        }
    }

    @ViewBuilder private var readingsSection: some View {
        let hasBull = !brief.bullCase.isEmpty, hasBear = !brief.bearCase.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Interpretation, not a forecast",
                          title: hasBull && hasBear ? "Two readings" : (hasBull || hasBear ? "One supported reading" : "Readings"),
                          detail: hasBull && hasBear ? "Side by side so you can see where they disagree." : nil)
            if !hasBull && !hasBear {
                SectionStatusView(status: .empty, title: brief.isMetadataOnly ? "No reading for a filing notice" : "No interpretations supported",
                                  message: brief.isMetadataOnly ? "The document hasn't been read, so there's no constructive or cautious reading. Open the original filing to form your own." : "The cited sources don't support an interpretation yet.")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) { readingBlocks }.frame(minWidth: 620)
                    VStack(alignment: .leading, spacing: 12) { readingBlocks }
                }
            }
        }
    }

    @ViewBuilder private var readingBlocks: some View {
        ReadingBlock(title: "Constructive", symbol: "arrow.up.right", claims: brief.bullCase,
                     emptyMessage: "These sources don't support a constructive reading. That's about the evidence here, not the company.",
                     viewed: viewed, idPrefix: "bull") { evidence = .init(evidenceID: $0) }
        ReadingBlock(title: "Cautious", symbol: "arrow.down.right", claims: brief.bearCase,
                     emptyMessage: "These sources don't support a cautious reading. That doesn't mean there are no risks.",
                     viewed: viewed, idPrefix: "bear") { evidence = .init(evidenceID: $0) }
    }

    private var questionsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "What to watch next")
            ForEach(Array(brief.watchNext.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted).frame(minWidth: questionIndexWidth, alignment: .leading).fixedSize().accessibilityHidden(true)
                    Text(text).font(.kea(.body)).foregroundStyle(Palette.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { if index < brief.watchNext.count - 1 { Hairline(inset: 28) } }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Question \(index + 1): \(text)")
            }
        }
    }

    private func originalFiling(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Original filing", detail: "Not fetched or analyzed by the app.")
            if context.isPreview {
                Text("Links in synthetic fixtures are disabled.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            } else {
                SafariLinkButton(title: "Open on sec.gov", url: url, prominent: false)
            }
            Text(url.absoluteString).font(.mono(.caption2)).foregroundStyle(Palette.muted).textSelection(.enabled).lineLimit(2)
        }
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 6) { sourcesContent }
    }

    @ViewBuilder private var sourcesContent: some View {
        SectionHeader(title: "Sources", detail: "\(brief.sources.count) cited · tap to inspect")
        let shown = showAllSources ? brief.sources : Array(brief.sources.prefix(sourceLimit))
        VStack(spacing: 0) {
            ForEach(shown) { source in
                Button { evidence = .init(evidenceID: source.id) } label: {
                    SourceRow(source: source, viewed: viewed.contains(source.id), isDemo: brief.isDemo)
                }
                .buttonStyle(.plain)
                .id("source-\(source.id)")
                .accessibilityHint("Opens the evidence sheet")
                if source.id != shown.last?.id { Hairline() }
            }
        }
        if brief.sources.count > sourceLimit && !showAllSources {
            Button("Show all \(brief.sources.count) sources") { withMotion(Motion.disclose, reduceMotion: reduceMotion) { showAllSources = true } }.buttonStyle(SecondaryButtonStyle())
        }
    }
}

struct ClaimRow: View {
    let claim: ResearchClaim
    let label: String
    var index: Int?
    /// Visible kind for source-backed claims. A cited claim is what the source states,
    /// not a fact the app independently verified.
    var factLabel = "Source statement"
    /// Number column grows with Dynamic Type (a fixed 18 pt pressed the number into the text at AX5).
    @ScaledMetric(relativeTo: .footnote) private var indexWidth: CGFloat = 18
    let viewed: Set<String>
    let open: (String) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let index {
                Text("\(index)").font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.muted).frame(minWidth: indexWidth, alignment: .leading).fixedSize().accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(claim.text).font(.kea(.body)).foregroundStyle(Palette.ink).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityLabel("\(label): \(claim.text)")
                FlowLayout(spacing: 6) {
                    Text(claim.isFact ? factLabel : "Interpretation")
                        .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                        .frame(minHeight: 44)
                        .accessibilityHidden(true)
                    ForEach(claim.evidenceIds, id: \.self) { id in
                        EvidenceToken(id: id, viewed: viewed.contains(id)) { open(id) }
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }
}

extension ResearchComparisonFigure {
    /// Display form of the metric. A machine identifier such as `operating_income` is shown as
    /// "Operating income"; anything already written for people is left exactly as supplied.
    var metricLabel: String {
        guard metric.range(of: #"\A[a-z0-9]+(_[a-z0-9]+)+\z"#, options: .regularExpression) != nil else { return metric }
        let words = metric.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// One calculated year-over-year comparison: metric and signed result first, then both source
/// figures with their own period, scale and citations, and the method one disclosure away.
struct ComparisonRow: View {
    let comparison: ResearchComparison
    let viewed: Set<String>
    var versionContext = ""
    /// Private briefs can foreground the result; reviewed-reader inputs stay visible by default.
    var collapsesInputs = false
    let open: (String) -> Void
    @State private var showMethod = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Reference hierarchy: a large, light primary number under a quiet label; figures lighter and smaller.
    @ScaledMetric(relativeTo: .largeTitle) private var resultSize: CGFloat = 52
    @ScaledMetric(relativeTo: .title) private var figureSize: CGFloat = 30

    init(comparison: ResearchComparison, viewed: Set<String>, versionContext: String = "",
         collapsesInputs: Bool = false, detailsInitiallyExpanded: Bool = false,
         open: @escaping (String) -> Void) {
        self.comparison = comparison; self.viewed = viewed; self.versionContext = versionContext
        self.collapsesInputs = collapsesInputs; self.open = open
        _showMethod = State(initialValue: detailsInitiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(comparison.current.metricLabel) · year over year")
                    .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                // The supplied string, whole and exact; it wraps at large sizes rather than shrinking.
                FinancialNumberText(text: "\(comparison.signedResult)%", value: Decimal(string: comparison.result),
                                    contextID: "\(numberContext)|result|\(comparison.resultUnit)")
                    .font(.display(size: min(resultSize, 84), weight: .light)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if collapsesInputs {
                    Text("Fiscal \(comparison.current.fiscalPeriod) · \(period(comparison.current))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Compared with \(period(comparison.previous))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Source figures: \(comparison.current.scaleLabel) · \(basisLabel(comparison.current.accountingBasis))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Calculated from the two figures below").font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(resultAccessibilityLabel)
            .accessibilityAddTraits(.isHeader)

            if !collapsesInputs { sourceFigures }

            Button { withMotion(Motion.disclose, reduceMotion: reduceMotion) { showMethod.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(collapsesInputs ? "Source figures and method" : "Definition and method")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.down").font(.kea(.caption2, weight: .bold)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(showMethod ? 180 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showMethod ? "Expanded" : "Collapsed")
            .accessibilityHint(collapsesInputs ? "Shows both source figures, their periods and citations, and the calculation method" : "Shows the definition and calculation method")
            if showMethod {
                VStack(alignment: .leading, spacing: 12) {
                    if collapsesInputs { sourceFigures }
                    methodDetails
                }
                .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
        }
        .padding(.vertical, 10)
    }

    private var sourceFigures: some View {
        VStack(alignment: .leading, spacing: 0) {
            figure("Previous", comparison.previous)
            Hairline()
            figure("Current", comparison.current)
        }
    }

    private var methodDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            detail("Definition", comparison.current.definition)
            detail("Accounting basis", basisLabel(comparison.current.accountingBasis))
            detail("Scope", comparison.current.scope)
            detail("Unit and scale", "\(comparison.current.scaleLabel), as reported in both periods")
            detail("Formula", comparison.formula, mono: true)
            detail("Rounding", comparison.rounding == "half_even_2dp" ? "Two decimal places, half-even" : comparison.rounding)
            Text("Calculated from the cited figures, not quoted from the source and not AI-written. The sources are the record; check their definitions before comparing elsewhere.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var resultAccessibilityLabel: String {
        let result = "\(comparison.current.metricLabel): \(spokenResult) year over year."
        guard collapsesInputs else { return result + " Calculated from the source figures below." }
        return result + " Current fiscal \(comparison.current.fiscalPeriod), \(period(comparison.current)). Previous fiscal \(comparison.previous.fiscalPeriod), \(period(comparison.previous)). Source figures in \(comparison.current.scaleLabel), \(basisLabel(comparison.current.accountingBasis)). Calculated, not reviewed."
    }

    private func figure(_ role: String, _ figure: ResearchComparisonFigure) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(role) · Fiscal \(figure.fiscalPeriod) · \(period(figure))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                // Scale sits beside every value: 112 at scale 1,000,000 is not 112 dollars.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { figureValue(figure); figureScale(figure) }
                    VStack(alignment: .leading, spacing: 0) { figureValue(figure); figureScale(figure) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(role): \(figure.value) \(figure.scaleLabel), fiscal \(figure.fiscalPeriod), \(period(figure)). \(basisLabel(figure.accountingBasis)).")
            FlowLayout(spacing: 6) {
                Text("Source figure").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    .frame(minHeight: 44).accessibilityHidden(true)
                ForEach(uniqueIDs(figure), id: \.self) { id in
                    EvidenceToken(id: id, viewed: viewed.contains(id)) { open(id) }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func figureValue(_ figure: ResearchComparisonFigure) -> some View {
        FinancialNumberText(text: figure.value, value: Decimal(string: figure.value),
                            contextID: "\(numberContext)|figure|\(figure.id)")
            .font(.display(size: figureSize, weight: .light)).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    /// Full financial identity of this comparison inside the viewed version: both figures' complete
    /// semantic identity, so the result also resets if any meaning changes under the same version ID.
    private var numberContext: String {
        ([versionContext, comparison.id, comparison.kind, comparison.comparisonBasis, comparison.resultUnit,
          comparison.formula, comparison.rounding] + figureIdentity(comparison.previous) + figureIdentity(comparison.current))
            .joined(separator: "|")
    }

    private func figureIdentity(_ f: ResearchComparisonFigure) -> [String] {
        [f.id, f.entity, f.metric, f.definition, f.unit, f.currency ?? "-", f.scale, f.periodStart, f.periodEnd,
         f.periodType, f.fiscalPeriod, f.accountingBasis, f.scope, f.factKind]
    }

    private func figureScale(_ figure: ResearchComparisonFigure) -> some View {
        Text(figure.scaleLabel).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ title: String, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            Text(value).font(mono ? .mono(.footnote) : .footnote).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func period(_ figure: ResearchComparisonFigure) -> String {
        "\(ResearchDate.display(figure.periodStart)) – \(ResearchDate.display(figure.periodEnd))"
    }

    private func uniqueIDs(_ figure: ResearchComparisonFigure) -> [String] {
        var seen = Set<String>()
        return figure.citations.map(\.evidenceId).filter { seen.insert($0).inserted }
    }

    private func basisLabel(_ basis: String) -> String {
        ["GAAP": "GAAP", "non-GAAP": "Non-GAAP", "IFRS": "IFRS", "not_applicable": "Accounting basis not applicable"][basis] ?? basis
    }

    /// "+12.00" is read as "plus 12.00 percent", not "12.00".
    private var spokenResult: String {
        let r = comparison.signedResult
        if r.hasPrefix("+") { return "plus \(r.dropFirst()) percent" }
        if r.hasPrefix("-") { return "minus \(r.dropFirst()) percent" }
        return "\(r) percent"
    }
}

struct ReadingBlock: View {
    let title: String
    let symbol: String
    let claims: [ResearchClaim]
    let emptyMessage: String
    let viewed: Set<String>
    let idPrefix: String
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if claims.isEmpty {
                Text(emptyMessage).font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(claims.enumerated()), id: \.offset) { index, claim in
                ClaimRow(claim: claim, label: "\(title) reading", viewed: viewed, open: open)
                    .id("\(idPrefix)-\(index)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .surface(padding: 16, fill: claims.isEmpty ? Palette.canvas : Palette.surface)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(claims.isEmpty ? Palette.hairline : .clear, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

struct SourceRow: View {
    @Environment(\.evidenceLabels) private var labels
    let source: ResearchEvidence
    let viewed: Bool
    let isDemo: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Local label (E1); a durable ID can be a 73-character hash.
            Text(labels[source.id] ?? (source.id.unicodeScalars.count <= 8 ? source.id : "Source"))
                .font(.mono(.footnote, weight: .semibold)).foregroundStyle(viewed ? Palette.muted : Palette.focus)
                .frame(minWidth: 28, alignment: .leading)
                .fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                Text(source.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                Text(source.excerpt).font(.kea(.footnote)).foregroundStyle(Palette.muted).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Text(isDemo ? "No real source" : source.ownerLabel)
                    Text("·")
                    Text(ResearchDate.display(source.publishedAt)).monospacedDigit()
                    if viewed { Text("· Viewed") }
                }
                .font(.kea(.caption)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).padding(.top, 3).accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
