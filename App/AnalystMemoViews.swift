import SwiftUI

/// A researched memo: the call first, then the reasons, what could make it wrong and what would
/// change it, with the cases and every source one tap away. All figures come from the memo; the
/// screen only formats them and counts days to a stated date.
struct AnalystMemoView: View {
    let memo: AnalystMemo
    /// Test output is always marked. Published memos will arrive through the research contract.
    var isTestOutput = false

    @State private var years: Int
    @State private var target: Double?
    @State private var selectedCase: String
    @State private var shownSources: SourceList?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(memo: AnalystMemo, isTestOutput: Bool = false) {
        self.memo = memo
        self.isTestOutput = isTestOutput
        _years = State(initialValue: memo.headlineHoldingYears)
        _selectedCase = State(initialValue: memo.cases.first { $0.name == "base" }?.name ?? memo.cases.first?.name ?? "")
    }

    private var period: AnalystMemo.HoldingPeriod? { memo.period(years: years) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if isTestOutput {
                    NoticeView(text: "Test memo. Written by the analyst test run on \(AnalystMemoFormat.display(memo.writtenOn)) from a privately sourced closing price. Not published research.",
                               symbol: "flask", tone: .sample)
                }
                hero
                assumption
                reasons
                risks
                conditions
                cases
                context
                checked
                disclosure
            }
            .padding(18)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle(memo.company)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shownSources) { list in
            AnalystSourceSheet(list: list)
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Kicker(text: "\(memo.ticker)  ·  ANALYST VIEW", tint: KeaBrand.welcomeMuted)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(period?.rating ?? memo.rating)
                        .font(.display(size: 46, weight: .light))
                        .foregroundStyle(KeaSignal.rating(period?.rating ?? memo.rating))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.opacity)
                        .accessibilityAddTraits(.isHeader)
                    Image(systemName: KeaSignal.ratingSymbol(period?.rating ?? memo.rating))
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(KeaSignal.rating(period?.rating ?? memo.rating))
                        .accessibilityHidden(true)
                }
                Text("\(memo.conviction.prefix(1).uppercased() + memo.conviction.dropFirst()) conviction  ·  \(AnalystMemoFormat.display(memo.writtenOn))")
                    .font(.kea(.footnote)).foregroundStyle(KeaBrand.welcomeMuted)
            }
            AnalystPriceLadder(memo: memo)
            HStack(alignment: .top, spacing: 0) {
                heroFigure(AnalystMemoFormat.signedPercent(period?.expectedAnnualReturn ?? 0), "Expected a year")
                heroFigure(AnalystMemoFormat.percent(memo.requiredReturn, decimals: 1), "Required a year")
            }
            VStack(alignment: .leading, spacing: 10) {
                heroChips(title: "Holding period", options: memo.holdingPeriods.map { ($0.years, $0.years == 1 ? "1 year" : "\($0.years) years") },
                          selected: years) { value in years = value }
                heroChips(title: "Your target return", options: (period?.targets ?? []).map { ($0.target, AnalystMemoFormat.percent($0.target)) },
                          selected: target) { value in target = target == value ? nil : value }
                if let target, let hit = period?.targets.first(where: { $0.target == target }) {
                    Label(hit.clears ? "These cases clear \(AnalystMemoFormat.percent(target)) a year over \(years == 1 ? "1 year" : "\(years) years")."
                                     : "These cases do not clear \(AnalystMemoFormat.percent(target)) a year over \(years == 1 ? "1 year" : "\(years) years").",
                          systemImage: hit.clears ? "checkmark.circle" : "xmark.circle")
                        .font(.kea(.footnote, weight: .medium)).foregroundStyle(hit.clears ? KeaSignal.favorable : KeaSignal.unfavorable)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
                if years == 1 {
                    Text("One year is indicative only: over so short a period prices move mostly on news and sentiment.")
                        .font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField()
        .animation(Motion.animation(Motion.select, reduceMotion: reduceMotion), value: years)
        .animation(Motion.animation(Motion.fade, reduceMotion: reduceMotion), value: target)
    }

    private func heroFigure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.display(size: 24, weight: .light)).monospacedDigit().foregroundStyle(KeaBrand.ice)
                .lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
            Text(label).font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func heroChips<Value: Hashable>(title: String, options: [(Value, String)], selected: Value?,
                                            choose: @escaping (Value) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.mono(.caption2, weight: .medium)).foregroundStyle(KeaBrand.welcomeMuted)
            FlowLayout(spacing: 8) {
                ForEach(options, id: \.0) { option in
                    let isOn = option.0 == selected
                    Button { choose(option.0) } label: {
                        Text(option.1).font(.mono(.footnote, weight: .medium))
                            .foregroundStyle(isOn ? KeaBrand.ink : KeaBrand.ice)
                            .padding(.horizontal, 12).frame(minHeight: 34)
                            .background(isOn ? KeaBrand.ice : Color.white.opacity(0.10), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(isOn ? 0 : 0.18), lineWidth: 1))
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title), \(option.1)")
                    .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    // MARK: Sections

    private var assumption: some View {
        VStack(alignment: .leading, spacing: 8) {
            Kicker(text: "WHAT THE PRICE ASSUMES")
            Text(memo.whatThePriceAssumes)
                .font(.display(.title3, weight: .regular)).foregroundStyle(Palette.ink)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var reasons: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Why")
            ForEach(Array(memo.reasons.enumerated()), id: \.offset) { index, reason in
                HStack(alignment: .top, spacing: 14) {
                    Text("\(index + 1)").font(.display(size: 34, weight: .light)).monospacedDigit()
                        .foregroundStyle(Palette.focus).frame(width: 26, alignment: .leading).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(reason.text).font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        sourcesButton(reason.citations, title: "Reason \(index + 1)")
                    }
                }
                .surface()
                .accessibilityElement(children: .contain)
            }
        }
    }

    private var risks: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "What could make this wrong")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(memo.risks.enumerated()), id: \.offset) { index, risk in
                    if index > 0 { Hairline().padding(.vertical, 12) }
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.caution).padding(.top, 3).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(risk.text).font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                            sourcesButton(risk.citations, title: "Risk")
                        }
                    }
                }
            }
            .surface()
        }
    }

    private var conditions: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "The call changes if", detail: "Each is checked against a reported number by the date shown.")
            ForEach(memo.changeConditions.sorted { $0.checkBy < $1.checkBy }) { condition in
                HStack(alignment: .top, spacing: 14) {
                    AnalystDateTile(date: condition.checkBy, from: memo.writtenOn)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(condition.condition).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        labeled("Watch", condition.measure)
                        labeled("Trigger", condition.threshold)
                    }
                }
                .surface(padding: 14)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func labeled(_ label: String, _ text: String) -> some View {
        (Text(label + "  ").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
            + Text(text).font(.kea(.footnote)).foregroundStyle(Palette.ink))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var cases: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "The three cases", detail: "The rating is calculated from these, weighted by their odds.")
            HStack(alignment: .top, spacing: 8) {
                ForEach(memo.cases) { item in
                    let isOn = item.name == selectedCase
                    Button { withMotion(Motion.select, reduceMotion: reduceMotion) { selectedCase = item.name } } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.title).font(.mono(.caption, weight: .semibold)).foregroundStyle(isOn ? Palette.focus : Palette.muted)
                            Text(AnalystMemoFormat.percent(item.weight)).font(.display(size: 28, weight: .light)).monospacedDigit()
                                .foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.7)
                            Text("odds").font(.kea(.caption2)).foregroundStyle(Palette.muted)
                            Hairline()
                            Text(AnalystMemoFormat.signedPercent(item.annualReturn)).font(.mono(.subheadline, weight: .semibold))
                                .foregroundStyle(KeaSignal.figure(item.annualReturn))
                            Text("a year, \(memo.headlineHoldingYears)-year hold").font(.kea(.caption2)).foregroundStyle(Palette.muted)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(isOn ? Palette.focus : Color.clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.title) case, \(AnalystMemoFormat.percent(item.weight)) odds, \(AnalystMemoFormat.signedPercent(item.annualReturn)) a year")
                    .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
                }
            }
            .sensoryFeedback(.selection, trigger: selectedCase)
            if let item = memo.cases.first(where: { $0.name == selectedCase }) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(item.title): earnings \(AnalystMemoFormat.signedPercent(item.earningsGrowth)) a year for \(item.advantageYears.formatted(.number.precision(.fractionLength(0...1)))) years")
                        .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    if let text = item.revenue { build("Revenue", text) }
                    if let text = item.margin { build("Margin", text) }
                    if let text = item.shareCount { build("Shares", text) }
                    if let text = item.arithmetic { build("So", text) }
                    sourcesButton(item.citations, title: "\(item.title) case")
                }
                .surface()
                .id(item.name)
                .transition(.opacity)
            }
            Text("Weighted return \(AnalystMemoFormat.signedPercent(period?.expectedAnnualReturn ?? 0)) a year over \(years == 1 ? "1 year" : "\(years) years"), against \(AnalystMemoFormat.percent(memo.requiredReturn, decimals: 1)) required. Earnings start from \(AnalystMemoFormat.price(memo.earningsPerShareUsed)) a share (\(memo.earningsBasis == "reported" ? "reported" : "a normal-year margin on current revenue")).")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func build(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Kicker(text: label.uppercased())
            Text(text).font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Competitors")
            VStack(alignment: .leading, spacing: 8) {
                Text(memo.competitors.text).font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                sourcesButton(memo.competitors.citations, title: "Competitors")
            }
            .surface()
            SectionHeader(title: "Against consensus").padding(.top, 8)
            VStack(alignment: .leading, spacing: 8) {
                Badge(text: memo.consensus.differs ? "Differs from consensus" : "Agrees with consensus",
                      symbol: memo.consensus.differs ? "arrow.triangle.branch" : "equal.circle",
                      tint: memo.consensus.differs ? KeaSignal.buy : Palette.ink, fill: Palette.raised)
                if let view = memo.consensus.view {
                    Text(view).font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                }
                Text(memo.consensus.how).font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                sourcesButton(memo.consensus.citations, title: "Consensus")
            }
            .surface()
        }
    }

    private var checked: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "How this was checked", detail: "Code, not the analyst, confirms every quote and figure before a memo is stored.")
            HStack(spacing: 8) {
                checkTile("\(memo.documentsRead.count)", "documents read")
                checkTile("\(memo.checks.figuresChecked)", "figures traced")
                checkTile("\(memo.checks.citations)", "citations checked")
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(memo.documentsRead.enumerated()), id: \.offset) { index, document in
                    if index > 0 { Hairline().padding(.vertical, 10) }
                    HStack(alignment: .firstTextBaseline) {
                        Text(document.kind).font(.kea(.subheadline, weight: .medium)).foregroundStyle(Palette.ink)
                        Spacer(minLength: 8)
                        Text(document.filed.map { "Filed \(AnalystMemoFormat.display($0))" } ?? (document.period ?? ""))
                            .font(.mono(.caption)).foregroundStyle(Palette.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .surface(padding: 14)
        }
    }

    private func checkTile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.display(size: 26, weight: .light)).monospacedDigit().foregroundStyle(Palette.ink)
            Text(label).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var disclosure: some View {
        Text("Written by Kea’s AI analyst from the documents and news listed. It is a research opinion for general readers, not advice for your situation. The rating is calculated from the three cases against a required return of \(AnalystMemoFormat.percent(memo.requiredReturn, decimals: 1)) a year, using the \(AnalystMemoFormat.display(memo.priceDate)) closing price of \(AnalystMemoFormat.price(memo.sharePrice)).")
            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Sources

    @ViewBuilder private func sourcesButton(_ citations: [String], title: String) -> some View {
        let found = memo.sources(for: citations)
        if !found.isEmpty {
            let documents = found.filter { !$0.isNews }.count
            let news = found.count - documents
            let weak = found.contains { $0.isSingleSource }
            Button { shownSources = SourceList(title: title, sources: found) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "quote.opening").imageScale(.small).accessibilityHidden(true)
                    Text(sourceSummary(documents: documents, news: news))
                    if weak { Text("·  includes single-source news").foregroundStyle(Palette.caution) }
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Palette.faint).accessibilityHidden(true)
                }
                .font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.focus)
                .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the quotes and links behind this point")
        }
    }

    private func sourceSummary(documents: Int, news: Int) -> String {
        var parts: [String] = []
        if documents > 0 { parts.append(documents == 1 ? "1 company document quote" : "\(documents) company document quotes") }
        if news > 0 { parts.append(news == 1 ? "1 news item" : "\(news) news items") }
        return parts.joined(separator: ", ")
    }
}

struct SourceList: Identifiable {
    let title: String
    let sources: [AnalystMemo.Source]
    var id: String { title + sources.map(\.id).joined() }
}

/// Where today's price sits against the prices at which the three-year rating would change.
private struct AnalystPriceLadder: View {
    let memo: AnalystMemo

    var body: some View {
        if let buy = memo.buyBelow, let avoid = memo.avoidAbove, avoid > buy {
            let low = min(memo.sharePrice, buy) * 0.82
            let high = max(memo.sharePrice, avoid) * 1.12
            let position: (Double) -> CGFloat = { CGFloat(($0 - low) / (high - low)) }
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(KeaSignal.strongAvoid.opacity(0.55)).frame(height: 8)
                        Capsule().fill(LinearGradient(colors: [KeaSignal.strongBuy, KeaSignal.buy], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, width * position(buy)), height: 8)
                        Rectangle().fill(KeaSignal.hold.opacity(0.75))
                            .frame(width: max(0, width * (position(avoid) - position(buy))), height: 8)
                            .offset(x: width * position(buy))
                        Circle().fill(KeaBrand.ice).frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(KeaBrand.ink.opacity(0.5), lineWidth: 2))
                            .shadow(color: KeaSignal.rating(memo.rating).opacity(0.8), radius: 8)
                            .offset(x: min(max(0, width * position(memo.sharePrice) - 8), width - 16))
                    }
                    .frame(height: 16)
                }
                .frame(height: 16)
                // Labels read low to high, the same order as the marks on the track.
                let marks = [("Today", memo.sharePrice), ("Buy below", buy), ("Avoid above", avoid)].sorted { $0.1 < $1.1 }
                HStack(alignment: .top) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
                        if index > 0 { Spacer(minLength: 8) }
                        ladderLabel(mark.0, AnalystMemoFormat.price(mark.1),
                                    tint: mark.0 == "Buy below" ? KeaSignal.strongBuy : mark.0 == "Avoid above" ? KeaSignal.strongAvoid : KeaBrand.ice)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Price today \(AnalystMemoFormat.price(memo.sharePrice)). Buy below \(AnalystMemoFormat.price(buy)). Avoid above \(AnalystMemoFormat.price(avoid)).")
        }
    }

    private func ladderLabel(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.kea(.caption2)).foregroundStyle(KeaBrand.welcomeMuted)
            Text(value).font(.mono(.footnote, weight: .semibold)).foregroundStyle(tint)
        }
    }
}

/// A stated check date with the days left, counted from the day the memo was written.
private struct AnalystDateTile: View {
    let date: String
    let from: String

    var body: some View {
        VStack(spacing: 2) {
            if let parts = AnalystMemoFormat.monthAndDay(date) {
                Text(date.prefix(4) == from.prefix(4) ? parts.month : "\(parts.month) \u{2019}\(date.dropFirst(2).prefix(2))")
                    .font(.mono(.caption2, weight: .semibold)).foregroundStyle(Palette.focus)
                Text(parts.day).font(.display(size: 24, weight: .light)).monospacedDigit().foregroundStyle(Palette.ink)
            } else {
                Text(date).font(.mono(.caption2)).foregroundStyle(Palette.ink)
            }
            if let days = AnalystMemoFormat.days(from: from, to: date), days > 0 {
                Text("\(days) days").font(.kea(.caption2)).foregroundStyle(Palette.muted)
            }
        }
        .frame(width: 58)
        .padding(.vertical, 10)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Check by \(AnalystMemoFormat.display(date))")
    }
}

/// The quotes and links behind one point of the memo.
private struct AnalystSourceSheet: View {
    let list: SourceList
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Palette.faint).frame(width: 40, height: 5).frame(maxWidth: .infinity).padding(.top, 10)
                .accessibilityHidden(true)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Kicker(text: "SOURCES")
                    Text(list.title).font(.display(.title3)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 12)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                        .frame(width: 34, height: 34).background(Palette.raised, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close sources")
            }
            .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(list.sources) { source in
                        VStack(alignment: .leading, spacing: 8) {
                            if source.isNews {
                                HStack(spacing: 8) {
                                    Kicker(text: "NEWS")
                                    Badge(text: source.isSingleSource ? "Single source" : "Two or more sources",
                                          symbol: source.isSingleSource ? "exclamationmark.circle" : "checkmark.circle",
                                          tint: source.isSingleSource ? Palette.caution : Palette.muted)
                                }
                                Text(source.claim ?? "").font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                                ForEach(source.urls ?? [], id: \.self) { link in
                                    if let url = URL(string: link), url.scheme == "https", let host = url.host {
                                        Button { openURL(url) } label: {
                                            Label(host.replacingOccurrences(of: "www.", with: ""), systemImage: "arrow.up.right")
                                                .font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.focus)
                                                .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            } else {
                                Kicker(text: [source.document?.uppercased(), source.filed.map { "FILED \(AnalystMemoFormat.display($0).uppercased())" } ?? source.period]
                                    .compactMap { $0 }.joined(separator: "  ·  "))
                                Text("“\(source.quote ?? "")”").font(.kea(.body)).foregroundStyle(Palette.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(source.document == "Earnings call" ? "Quoted word for word from the call transcript." : "Quoted word for word from the company’s document.").font(.kea(.caption)).foregroundStyle(Palette.muted)
                            }
                        }
                        .surface()
                        .accessibilityElement(children: .contain)
                    }
                }
                .padding(18)
                .readableWidth()
            }
        }
        .background(Palette.canvas.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(28)
        .presentationBackground(Palette.canvas)
    }
}

#if DEBUG
/// Debug-only list of the three test memos. Everything it opens is marked as test output.
struct AnalystMemoPreviewGallery: View {
    private let memos = AnalystMemoFixtures.memos

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                NoticeView(text: "Memos written by the analyst test run on real filings and news, priced from a privately sourced close. They are test output, not published research.",
                           symbol: "flask", tone: .sample)
                ForEach(memos) { memo in
                    NavigationLink { AnalystMemoView(memo: memo, isTestOutput: true) } label: {
                        HStack(alignment: .center, spacing: 14) {
                            Image(systemName: KeaSignal.ratingSymbol(memo.rating)).font(.system(size: 24, weight: .regular))
                                .foregroundStyle(KeaSignal.rating(memo.rating)).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(memo.rating).font(.display(.title3, weight: .regular)).foregroundStyle(KeaSignal.rating(memo.rating))
                                Text("\(memo.ticker)  ·  \(memo.company)  ·  \(memo.conviction) conviction")
                                    .font(.mono(.caption)).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Palette.faint).accessibilityHidden(true)
                        }
                        .surface()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if memos.count != AnalystMemoFixtures.json.count {
                    NoticeView(text: "\(AnalystMemoFixtures.json.count - memos.count) fixture(s) failed to decode.", symbol: "xmark.octagon", tone: .caution)
                }
            }
            .padding(18)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Analyst memos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Analyst memo") {
    NavigationStack {
        if let memo = AnalystMemoFixtures.memos.first { AnalystMemoView(memo: memo, isTestOutput: true) }
    }
}
#endif
