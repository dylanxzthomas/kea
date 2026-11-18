import SwiftUI

// MARK: - Directory

struct CompaniesView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @State private var search = ""

    private func matches(_ c: ResearchCompany) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || c.symbol.localizedCaseInsensitiveContains(q) || c.name.localizedCaseInsensitiveContains(q)
    }
    private var following: [ResearchCompany] { store.companies.filter { store.isFollowing($0.symbol) && matches($0) } }
    private var others: [ResearchCompany] { store.companies.filter { !store.isFollowing($0.symbol) && matches($0) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Text("Open a company to research it, or follow it for Today. Following isn't owning — no brokerage needed.")
                    .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)

                directoryStatus

                if following.isEmpty && others.isEmpty {
                    SectionStatusView(status: .empty, title: "“\(search)” isn't currently supported",
                                      message: "This build covers a small, curated set of US companies. It doesn't search the whole market or create companies it can't source.")
                    if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Show supported companies") { search = "" }.buttonStyle(SecondaryButtonStyle())
                    }
                }
                if !following.isEmpty {
                    Kicker(text: "Following · \(following.count)", tint: Palette.accent).padding(.top, 8).accessibilityAddTraits(.isHeader)
                    ForEach(following) { CompanyRow(company: $0) }
                }
                if !others.isEmpty {
                    Kicker(text: "Supported · \(others.count)").padding(.top, 8).accessibilityAddTraits(.isHeader)
                    ForEach(others) { CompanyRow(company: $0) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .canvasBackground()
        .searchable(text: $search, prompt: "Search supported companies")
        .navigationTitle("Companies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() } }
    }

    @ViewBuilder private var directoryStatus: some View {
        switch store.directoryState {
        case .bundled:
            Text("\(store.companies.count) supported companies · bounded directory").font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
        case .loading:
            Label("Loading the supported directory…", systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(Palette.muted)
        case .loaded(let date):
            Text("\(store.companies.count) supported · directory loaded \(date.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                NoticeView(text: "The supported directory couldn't be loaded, so the built-in list is shown. \(message)", symbol: "exclamationmark.triangle", tone: .caution)
                Button("Try again") { store.loadDirectory() }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}

struct CompanyRow: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let company: ResearchCompany

    var body: some View {
        HStack(spacing: 12) {
            Button { router.push(.company(company.symbol)) } label: {
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    Text(company.symbol)
                        .font(.mono(.subheadline, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 58, minHeight: 52)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(company.name).font(.headline).foregroundStyle(Palette.ink)
                        Text("CIK \(company.cik)").font(.mono(.caption2)).foregroundStyle(Palette.muted)
                    }
                    if !dynamicTypeSize.isAccessibilitySize {
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(company.name), ticker \(company.symbol)\(store.isFollowing(company.symbol) ? ", following" : "")")
            .accessibilityHint("Opens company research")

            FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name, compact: true) { store.toggleCompany(company) }
        }
        .surface(padding: 12)
    }
}

// MARK: - Company hub

struct CompanyView: View {
    @EnvironmentObject private var store: ResearchStore
    let symbol: String

    var body: some View {
        if let company = store.company(symbol) {
            CompanyHub(company: company)
        } else {
            RouteUnavailableView(title: "\(symbol) isn't supported", message: "This build covers a small, curated set of companies. Choose one from Companies.")
        }
    }
}

private enum HubSection: String, CaseIterable {
    case business, latest, financials, readings, sources
}

struct CompanyHub: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let company: ResearchCompany

    @State private var comparison = SampleCompanyProfile.Comparison.quarter
    @State private var metric: SampleCompanyProfile.Metric?
    @State private var evidence: (brief: ResearchBrief, id: String)?
    @State private var evidenceShown = false
    @State private var coverageExpanded = false
    @State private var showAllLatest = false

    private var isDemo: Bool { store.mode == .demo }
    private var briefs: [ResearchBrief] { store.briefsFor(symbol: company.symbol).filter { isDemo ? $0.isDemo : !$0.isDemo || store.mode == nil } }
    private var sourceCount: Int { briefs.reduce(0) { $0 + $1.sources.count } }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    identity
                    // Understanding the business comes first. In connected mode the overview isn't
                    // available yet, so the actual loaded research leads instead of an empty section.
                    if isDemo || store.mode == nil {
                        businessSection.id(HubSection.business)
                        latestSection.id(HubSection.latest)
                    } else {
                        latestSection.id(HubSection.latest)
                        businessSection.id(HubSection.business)
                    }
                    coveragePanel(proxy)
                    financialSection.id(HubSection.financials)
                    readingsSection.id(HubSection.readings)
                    sourceHistory.id(HubSection.sources)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 32)
                .readableWidth()
            }
        }
        .canvasBackground()
        .navigationTitle(company.symbol)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { metric.map { MetricBox(metric: $0) } }, set: { metric = $0?.metric })) { box in
            MetricSheet(metric: box.metric, comparison: comparison)
        }
        .sheet(isPresented: $evidenceShown) {
            if let evidence {
                EvidenceSheet(brief: evidence.brief, startID: evidence.id, linksEnabled: !evidence.brief.isDemo) { store.markEvidenceViewed($0, in: evidence.brief.id) }
            }
        }
    }

    // MARK: Identity

    private var identity: some View {
        VStack(alignment: .leading, spacing: 10) {
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                TickerChip(symbol: company.symbol, prominent: true)
                if !company.cik.isEmpty { Text("CIK \(company.cik)").font(.mono(.caption2)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name) { store.toggleCompany(company) }
            }
            Text(company.name).font(.serif(.largeTitle, weight: .medium)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            if isDemo {
                SampleModeLabel(detail: "The business profile, figures and readings on this page describe an imaginary company placed under \(company.symbol) to show planned coverage. Nothing here is about \(company.name).")
            }
        }
        .padding(.top, 4)
    }

    // MARK: Coverage (compact, expandable)

    private struct CoverageLine: Identifiable {
        let label: String
        let status: String
        let symbol: String
        let available: Bool
        let section: HubSection
        var id: String { label }
    }

    private var coverageLines: [CoverageLine] {
        [
            .init(label: "Research loaded", status: briefs.isEmpty ? "None loaded" : "\(briefs.count) items · not a full history", symbol: "doc.text", available: !briefs.isEmpty, section: .latest),
            .init(label: "Sources cited", status: "\(sourceCount)\(isDemo ? " · fictional" : " in loaded items")", symbol: "text.quote", available: sourceCount > 0, section: .sources),
            .init(label: "Business overview", status: isDemo ? "Fictional example" : "Not available yet", symbol: isDemo ? "flask" : "square.dashed", available: isDemo, section: .business),
            .init(label: "Financial evidence", status: isDemo ? "Fictional example" : "Not available yet", symbol: isDemo ? "flask" : "square.dashed", available: isDemo, section: .financials),
            .init(label: "Transcripts, estimates, prices", status: "No permitted source", symbol: "square.dashed", available: false, section: .financials)
        ]
    }

    private func coveragePanel(_ proxy: ScrollViewProxy) -> some View {
        let missing = coverageLines.filter { !$0.available }.count
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { coverageExpanded.toggle() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.grid.2x2").foregroundStyle(Palette.muted).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Kicker(text: "Coverage")
                        Text("\(briefs.count) loaded · \(missing) \(missing == 1 ? "section" : "sections") not available")
                            .font(.footnote).foregroundStyle(Palette.ink).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    Image(systemName: coverageExpanded ? "chevron.up" : "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Coverage: \(briefs.count) items loaded, \(missing) sections not available")
            .accessibilityValue(coverageExpanded ? "Expanded" : "Collapsed")
            if coverageExpanded {
                Divider().overlay(Palette.hairline)
                ForEach(coverageLines) { line in
                    Button { jump(proxy, line.section) } label: {
                        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
                        layout {
                            Image(systemName: line.symbol).frame(width: 22)
                                .foregroundStyle(line.symbol == "flask" ? Palette.sample : (line.available ? Palette.accent : Palette.muted))
                                .accessibilityHidden(true)
                            Text(line.label).font(.subheadline).foregroundStyle(Palette.ink)
                            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                            Text(line.status).font(.caption).foregroundStyle(Palette.muted)
                                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing).monospacedDigit()
                        }
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(line.label): \(line.status)")
                    .accessibilityHint("Jumps to this section")
                }
                .padding(.bottom, 6)
            }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
    }

    private func jump(_ proxy: ScrollViewProxy, _ section: HubSection) {
        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(section, anchor: .top) }
    }

    // MARK: Business

    @ViewBuilder private var businessSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: isDemo ? "Orientation · fictional example" : "Orientation", title: "The business")
            if isDemo {
                let profile = SampleCompanyProfile.shared
                Text(profile.businessSummary).font(.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 12) {
                    Kicker(text: "Revenue mix · fictional")
                    ForEach(profile.segments) { segment in
                        SegmentBar(segment: segment)
                    }
                }
                .surface()
                VStack(alignment: .leading, spacing: 10) {
                    Kicker(text: "Key operating questions · fictional", tint: Palette.accent)
                    ForEach(Array(profile.questions.enumerated()), id: \.offset) { i, q in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(String(format: "%02d", i + 1)).font(.mono(.footnote, weight: .bold)).foregroundStyle(Palette.accent).accessibilityHidden(true)
                            Text(q).font(.subheadline).foregroundStyle(Palette.ink)
                        }
                    }
                }
            } else {
                SectionStatusView(status: .unavailable, title: "Business overview not available yet",
                                  message: "Segments, drivers and risks will appear here once a sourced overview exists. Missing coverage isn't a statement that there are none.")
                edgarButton
            }
        }
    }

    @ViewBuilder private var edgarButton: some View {
        if let url = company.edgarURL, !company.cik.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SafariLinkButton(title: "Original filings on SEC EDGAR", url: url, prominent: false)
                Text("Opens the SEC's filing index. The app hasn't analyzed these documents.").font(.caption).foregroundStyle(Palette.muted)
            }
        }
    }

    // MARK: Latest research

    @ViewBuilder private var latestSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Research", title: "Latest research", detail: briefs.isEmpty ? nil : "Loaded and saved items — not a complete history.")
            if briefs.isEmpty {
                if store.mode == nil {
                    SectionStatusView(status: .empty, title: "No research source chosen", message: "Pick sample mode or a connected server in Settings to load research.")
                    Button("Choose a research source") { router.showSettings = true }.buttonStyle(SecondaryButtonStyle())
                } else if !store.isFollowing(company.symbol) {
                    SectionStatusView(status: .empty, title: "Nothing loaded for \(company.symbol)", message: "Follow \(company.name) to load its items. A company-specific history that doesn't depend on following is planned.")
                    FollowButton(isFollowing: false, name: company.name) { store.toggleCompany(company) }
                } else if store.isLoading {
                    SkeletonCard()
                } else if case .failed(let message) = store.phase {
                    SectionStatusView(status: .unavailable, title: "Couldn't refresh research", message: "\(message) Nothing is shown for \(company.symbol) until a refresh succeeds; this isn't the same as no new filings.")
                    Button("Try again") { store.refresh() }.buttonStyle(SecondaryButtonStyle())
                } else {
                    SectionStatusView(status: .empty, title: "No items in the last refresh", message: "The connected service returned nothing for \(company.symbol). Pull to refresh in Today to check again.")
                    Button("Refresh research") { store.refresh() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            VStack(spacing: 0) {
                let shown = showAllLatest ? briefs : Array(briefs.prefix(3))
                ForEach(shown) { brief in
                    Button { router.push(store.currentBrief(brief.id) != nil ? .brief(brief.id) : .savedBrief(brief.id)) } label: {
                        CompactBriefRow(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id))
                    }
                    .buttonStyle(.plain)
                    if brief.id != shown.last?.id { Divider().overlay(Palette.hairline).padding(.leading, 14) }
                }
            }
            .background(briefs.isEmpty ? Color.clear : Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(briefs.isEmpty ? Color.clear : Palette.hairline, lineWidth: 1))
            if briefs.count > 3 && !showAllLatest {
                Button("Show all \(briefs.count)") { showAllLatest = true }.buttonStyle(SecondaryButtonStyle())
                    .accessibilityLabel("Show all \(briefs.count) research items")
            }
        }
    }

    // MARK: Financial evidence

    @ViewBuilder private var financialSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Evidence", title: "Financials & earnings")
            if isDemo {
                SampleModeLabel(title: "Fictional figures", detail: "Invented numbers in an imaginary currency, demonstrating how period, unit, basis and calculation travel with every figure. Not \(company.name)'s results.")
                Picker("Comparison", selection: $comparison) {
                    ForEach(SampleCompanyProfile.Comparison.allCases) { Text($0 == .quarter ? "Quarter" : "Year").tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Comparison period")
                Text(comparison.rawValue + ". Quarters are never compared with full years.").font(.caption).foregroundStyle(Palette.muted)
                VStack(spacing: 0) {
                    ForEach(SampleCompanyProfile.metrics(comparison)) { m in
                        Button { metric = m } label: { MetricRow(metric: m) }.buttonStyle(.plain)
                        if m.id != SampleCompanyProfile.metrics(comparison).last?.id { Divider().overlay(Palette.hairline) }
                    }
                }
                .surface(padding: 4)
            } else {
                SectionStatusView(status: .unavailable, title: "Financial evidence not available yet",
                                  message: "Verified metrics with period, unit and accounting basis need the planned financial-facts resource. No figures are estimated in the meantime.")
                SectionStatusView(status: .unavailable, title: "Earnings calls, estimates and prices",
                                  message: "Not shown. This build has no permitted source for transcripts, consensus estimates or market prices.")
            }
        }
    }

    // MARK: Interpretations

    @ViewBuilder private var readingsSection: some View {
        let bull = briefs.flatMap { b in b.bullCase.map { (b, $0) } }
        let bear = briefs.flatMap { b in b.bearCase.map { (b, $0) } }
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Interpretation · not a forecast", title: "Where readings disagree", detail: bull.isEmpty && bear.isEmpty ? nil : "Collected from loaded items, each linked to its brief.")
            if bull.isEmpty && bear.isEmpty {
                SectionStatusView(status: .empty, title: "No supported interpretations loaded",
                                  message: "Filing notices don't produce arguments. An empty list here doesn't mean there are no opportunities or risks.")
            } else {
                AggregatedReadings(title: "Constructive", symbol: "arrow.up.forward", tint: Palette.accent, items: bull)
                AggregatedReadings(title: "Cautious", symbol: "exclamationmark.triangle", tint: Palette.caution, items: bear)
            }
        }
    }

    // MARK: Sources

    @ViewBuilder private var sourceHistory: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Evidence", title: "Source history", detail: briefs.isEmpty ? nil : "Every source cited by loaded items. Tap to inspect.")
            if briefs.isEmpty {
                SectionStatusView(status: .empty, title: "No sources loaded", message: "Sources appear here once items for \(company.symbol) are loaded.")
            }
            ForEach(briefs) { brief in
                ForEach(brief.sources) { source in
                    Button {
                        evidence = (brief, source.id)
                        evidenceShown = true
                    } label: {
                        SourceRow(source: source, viewed: store.viewedEvidence(brief.id).contains(source.id), isDemo: brief.isDemo)
                    }
                    .buttonStyle(.plain)
                }
            }
            if !isDemo { edgarButton }
        }
    }
}

private struct MetricBox: Identifiable { var metric: SampleCompanyProfile.Metric; var id: String { metric.id } }

struct SegmentBar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let segment: SampleCompanyProfile.Segment
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
            layout {
                Text(segment.name).font(.subheadline.weight(.semibold))
                Text(segment.description).font(.caption).foregroundStyle(Palette.muted)
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                Text("\(ResearchNumber.format(segment.share, digits: 0))%").font(.mono(.subheadline, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(Palette.ink)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.raised)
                    Capsule().fill(Palette.sample.opacity(0.75)).frame(width: geo.size.width * CGFloat(truncating: segment.share as NSNumber) / 100)
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(segment.name), \(segment.description), \(ResearchNumber.format(segment.share, digits: 0)) percent of revenue, fictional")
    }
}

struct MetricRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let metric: SampleCompanyProfile.Metric
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(metric.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                values
                Image(systemName: "info.circle").foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(metric.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Spacer()
                    Image(systemName: "info.circle").foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                values
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.name), fictional. Unit: \(metric.unit). \(metric.currentPeriod): \(display(metric.current)). \(metric.priorPeriod): \(display(metric.prior)). \(changeAccessibilityText).")
        .accessibilityHint("Opens definition and calculation")
        .accessibilityAddTraits(.isButton)
    }

    private var values: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            VStack(alignment: .trailing, spacing: 2) {
                Text(display(metric.current)).font(.mono(.body, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(metric.currentPeriod).font(.caption2).foregroundStyle(Palette.muted)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(display(metric.prior)).font(.mono(.body)).foregroundStyle(Palette.muted)
                Text(metric.priorPeriod).font(.caption2).foregroundStyle(Palette.muted)
            }
            Text(changeText).font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Palette.raised, in: Capsule())
        }
        .monospacedDigit()
    }

    private func display(_ v: Decimal) -> String { metric.isPercent ? "\(ResearchNumber.format(v))%" : ResearchNumber.format(v, digits: 0) }
    private var changeText: String {
        if metric.isPercent { return "\(ResearchNumber.signed(metric.pointChange)) pts" }
        guard let change = metric.change else { return "n/a" }
        return "\(ResearchNumber.signed(change))%"
    }
    private var changeAccessibilityText: String {
        if metric.isPercent { return "Change: \(ResearchNumber.signed(metric.pointChange)) percentage points" }
        guard let change = metric.change else { return "Percentage change not available" }
        return "Change: \(ResearchNumber.signed(change)) percent"
    }
}

struct MetricSheet: View {
    let metric: SampleCompanyProfile.Metric
    let comparison: SampleCompanyProfile.Comparison
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var numeral: CGFloat = 56

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SampleBanner(text: "Fictional metric from an imaginary company. It demonstrates how a verified figure will carry its period, unit, basis and calculation.")
                    Kicker(text: metric.name, tint: Palette.accent)
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    layout {
                        Text(metric.isPercent ? "\(ResearchNumber.format(metric.current))%" : ResearchNumber.format(metric.current, digits: 0))
                            .font(.system(size: numeral, weight: .thin)).monospacedDigit().foregroundStyle(Palette.ink)
                        Text(metric.currentPeriod).font(.mono(.footnote)).foregroundStyle(Palette.muted)
                    }
                    .accessibilityElement(children: .combine)
                    Text(metric.definition).font(.body).foregroundStyle(Palette.ink)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        row("Period", "\(metric.currentPeriod) vs \(metric.priorPeriod)")
                        row("Comparison", comparison.rawValue)
                        row("Unit", metric.unit)
                        row("Basis", metric.basis)
                        row("Formula", metric.formula)
                        ForEach(metric.inputs, id: \.label) { input in row("Input · \(input.label)", input.value) }
                        row("Source", "Fictional sample — no document")
                    }
                    .surface()
                }
                .padding(20)
                .readableWidth(640)
            }
            .canvasBackground()
            .navigationTitle("Metric")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func row(_ label: String, _ value: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Kicker(text: label)
                Text(value).font(.subheadline).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            GridRow(alignment: .firstTextBaseline) {
                Kicker(text: label)
                Text(value).font(.subheadline).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct AggregatedReadings: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: ResearchStore
    let title: String
    let symbol: String
    let tint: Color
    let items: [(ResearchBrief, ResearchClaim)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(tint).accessibilityAddTraits(.isHeader)
            if items.isEmpty {
                Text("None supported in loaded items.").font(.subheadline).foregroundStyle(Palette.muted)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Button { router.push(store.currentBrief(item.0.id) != nil ? .brief(item.0.id) : .savedBrief(item.0.id)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.1.text).font(.subheadline).foregroundStyle(Palette.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text("From “\(item.0.title)” · \(item.1.evidenceIds.joined(separator: ", "))").font(.caption).foregroundStyle(Palette.muted).multilineTextAlignment(.leading)
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(tint.opacity(0.6)).frame(width: 2) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.0.isDemo ? "Fictional sample. " : "")\(title) interpretation, not a forecast. \(item.1.text). From \(item.0.title). Evidence: \(item.1.evidenceIds.joined(separator: ", ")).")
                .accessibilityHint("Opens the brief")
            }
        }
        .surface()
    }
}

/// Dense research row for the company hub: kind, age, title, coverage — one tap to the brief.
struct CompactBriefRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let brief: ResearchBrief
    var isRead = false
    var isSaved = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Badge(text: brief.kindLabel, symbol: brief.kindSymbol, tint: Palette.accent)
                    Text(ResearchDate.age(brief.publishedAt)).font(.caption).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    if isRead { Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(Palette.muted) }
                    if isSaved { Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(Palette.accent) }
                }
                Text(brief.title).font(.serif(.headline, weight: .medium))
                    .foregroundStyle(isRead ? Palette.muted : Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                CoverageBadge(brief: brief)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted).padding(.top, 4).accessibilityHidden(true)
        }
        .padding(14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([brief.isDemo ? "Fictional sample" : brief.coverageLabel, brief.kindLabel, brief.title, "Published \(ResearchDate.display(brief.publishedAt))", isRead ? "Read" : nil, isSaved ? "Saved" : nil].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the brief")
        .accessibilityAddTraits(.isButton)
    }
}
