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
                VStack(alignment: .leading, spacing: 8) {
                    Text("Companies").font(.serif(.largeTitle)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                    Text("Research a company for the first time, or follow it to bring its updates into Today. Following isn't owning — no holdings or brokerage needed.")
                        .font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 6)

                directoryStatus

                if following.isEmpty && others.isEmpty {
                    SectionStatusView(status: .empty, title: "“\(search)” isn't currently supported",
                                      message: "This build covers a small, curated set of US companies. It doesn't search the whole market or create companies it can't source.")
                }
                if !following.isEmpty {
                    Kicker(text: "Following · \(following.count)", tint: Palette.accent).padding(.top, 8)
                    ForEach(following) { CompanyRow(company: $0) }
                }
                if !others.isEmpty {
                    Kicker(text: "Supported · \(others.count)").padding(.top, 8)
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
    let company: ResearchCompany

    var body: some View {
        HStack(spacing: 12) {
            Button { router.push(.company(company.symbol)) } label: {
                HStack(spacing: 14) {
                    Text(company.symbol)
                        .font(.mono(.subheadline, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .frame(width: 58, height: 52)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(company.name).font(.headline).foregroundStyle(Palette.ink)
                        Text("CIK \(company.cik)").font(.mono(.caption2)).foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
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
    let company: ResearchCompany

    @State private var comparison = SampleCompanyProfile.Comparison.quarter
    @State private var metric: SampleCompanyProfile.Metric?
    @State private var evidence: (brief: ResearchBrief, id: String)?
    @State private var evidenceShown = false
    @State private var coverageExpanded = false

    private var isDemo: Bool { store.mode == .demo }
    private var briefs: [ResearchBrief] { store.briefsFor(symbol: company.symbol).filter { isDemo ? $0.isDemo : !$0.isDemo || store.mode == nil } }
    private var sourceCount: Int { briefs.reduce(0) { $0 + $1.sources.count } }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    identity
                    if isDemo {
                        businessSection.id(HubSection.business)
                        latestSection.id(HubSection.latest)
                    } else {
                        latestSection.id(HubSection.latest)
                        businessSection.id(HubSection.business)
                    }
                    coverageMap(proxy)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TickerChip(symbol: company.symbol, prominent: true)

            }
            Text(company.name).font(.serif(.largeTitle)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name) { store.toggleCompany(company) }
                if isDemo { Badge(text: "Sample mode", symbol: "flask", tint: Palette.sample, fill: Palette.sampleWash) }
            }
            Text(store.isFollowing(company.symbol) ? "Research updates appear in Today." : "Follow for research updates in Today.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }
        .padding(.top, 6)
    }

    // MARK: Coverage map (bento)

    private func coverageMap(_ proxy: ScrollViewProxy) -> some View {
        DisclosureGroup(isExpanded: $coverageExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Loaded research is not a complete company history. Each item identifies its sources and coverage.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(title: "Latest research", isSelected: false) { jump(proxy, .latest) }
                        FilterChip(title: "Financial evidence", isSelected: false) { jump(proxy, .financials) }
                        FilterChip(title: "Sources", isSelected: false) { jump(proxy, .sources) }
                    }
                }
                Text(isDemo ? "Business and financial examples are fictional. Transcripts and estimates are unavailable."
                            : "Business overview, financial comparisons, transcripts and estimates are not available yet.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                if !company.cik.isEmpty {
                    Text("SEC company identifier · \(company.cik)").font(.mono(.caption2)).foregroundStyle(Palette.muted)
                }
            }.padding(.top, 10)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Coverage & sources").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text("\(briefs.count) loaded items · \(sourceCount) cited sources")
                    .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
            }.frame(minHeight: 44, alignment: .leading)
        }
        .tint(Palette.accent)
        .padding(14)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 16))
    }

    private func jump(_ proxy: ScrollViewProxy, _ section: HubSection) {
        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(section, anchor: .top) }
    }

    // MARK: Business

    @ViewBuilder private var businessSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Orientation", title: "The business")
            if isDemo {
                let profile = SampleCompanyProfile.shared
                CompactSampleNotice(text: "This imaginary company uses the \(company.symbol) ticker only as a sample label. Segments and figures are invented; they do not describe \(company.name).")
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
                                  message: "A business overview has not been published for this company. You can read its original SEC filings below.")
                edgarButton
            }
        }
    }

    @ViewBuilder private var edgarButton: some View {
        if let url = company.edgarURL, !company.cik.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SafariLinkButton(title: "Browse original filings on SEC EDGAR", url: url)
                Text("Opens the SEC's filing index. The app hasn't analyzed these documents.").font(.caption).foregroundStyle(Palette.muted)
            }
        }
    }

    // MARK: Latest research

    @ViewBuilder private var latestSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Research", title: "Latest for \(company.name)", detail: briefs.isEmpty ? nil : "From your loaded feed and saved items — not a complete history.")
            if briefs.isEmpty {
                if store.mode == nil {
                    SectionStatusView(status: .empty, title: "No research source chosen", message: "Pick sample mode or a connected server in Settings to load research.")
                } else if !store.isFollowing(company.symbol) {
                    SectionStatusView(status: .empty, title: "Nothing loaded for \(company.symbol)", message: "Follow \(company.name) to load its items. A company-specific history that doesn't depend on following is planned.")
                } else if store.isLoading {
                    SkeletonCard()
                } else {
                    SectionStatusView(status: .empty, title: "No items in the last refresh", message: "The connected service returned nothing for \(company.symbol). Pull to refresh in Today to check again.")
                }
            }
            ForEach(briefs) { brief in
                BriefCard(brief: brief, isRead: store.isRead(brief.id), isSaved: store.isSaved(brief.id), openBrief: {
                    router.push(store.currentBrief(brief.id) != nil ? .brief(brief.id) : .savedBrief(brief.id))
                })
            }
        }
    }

    // MARK: Financial evidence

    @ViewBuilder private var financialSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(kicker: "Evidence", title: "Financials & earnings")
            if isDemo {
                SampleBanner(text: "Fictional figures in an imaginary currency, demonstrating how period, unit and basis travel with every number.")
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

struct CoverageTile: View {
    var value: String?
    var symbol: String?
    let label: String
    let status: String
    var dim = false
    let action: () -> Void

    @ScaledMetric(relativeTo: .title) private var numeral: CGFloat = 34

    init(value: String, label: String, status: String, action: @escaping () -> Void) {
        self.value = value; self.label = label; self.status = status; self.action = action
    }
    init(symbol: String, label: String, status: String, dim: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.status = status; self.dim = dim; self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                if let value {
                    Text(value).font(.system(size: numeral, weight: .light)).monospacedDigit().foregroundStyle(Palette.ink)
                        .lineLimit(1).minimumScaleFactor(0.5)
                } else if let symbol {
                    Image(systemName: symbol).font(.title2).foregroundStyle(symbol == "flask" ? Palette.sample : Palette.muted)
                        .frame(height: numeral, alignment: .leading)
                }
                Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text(status).font(.caption).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .padding(14)
            .background(dim ? Palette.raised.opacity(0.5) : Palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: dim ? [5, 4] : [])))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value ?? status)\(value != nil ? ", \(status)" : "")")
        .accessibilityHint("Jumps to this section")
        .accessibilityAddTraits(.isButton)
    }
}

struct SegmentBar: View {
    let segment: SampleCompanyProfile.Segment
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(segment.name).font(.subheadline.weight(.semibold))
                Text(segment.description).font(.caption).foregroundStyle(Palette.muted)
                Spacer()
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
        .accessibilityLabel("\(metric.name), fictional. \(metric.currentPeriod): \(display(metric.current)). \(metric.priorPeriod): \(display(metric.prior)). \(changeText).")
        .accessibilityHint("Opens definition and calculation")
        .accessibilityAddTraits(.isButton)
    }

    private var values: some View {
        HStack(spacing: 14) {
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
}

struct MetricSheet: View {
    let metric: SampleCompanyProfile.Metric
    let comparison: SampleCompanyProfile.Comparison
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var numeral: CGFloat = 56

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SampleBanner(text: "Fictional metric from an imaginary company. It demonstrates how a verified figure will carry its period, unit, basis and calculation.")
                    Kicker(text: metric.name, tint: Palette.accent)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(metric.isPercent ? "\(ResearchNumber.format(metric.current))%" : ResearchNumber.format(metric.current, digits: 0))
                            .font(.system(size: numeral, weight: .thin)).monospacedDigit().foregroundStyle(Palette.ink)
                        Text(metric.currentPeriod).font(.mono(.footnote)).foregroundStyle(Palette.muted)
                    }
                    .accessibilityElement(children: .combine)
                    Text(metric.definition).font(.serif(.body)).foregroundStyle(Palette.ink)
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

    private func row(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Kicker(text: label)
            Text(value).font(.subheadline).foregroundStyle(Palette.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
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
                .accessibilityHint("Opens the brief")
            }
        }
        .surface()
    }
}
