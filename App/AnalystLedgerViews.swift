//
//  AnalystLedgerViews.swift
//  Kea
//
//  Views listing and explaining the analyst's calls: the all-calls ledger with filter and order,
//  one ledger row, the price band (buy / about right / avoid), the "How I got here" reasoning
//  section with driver cards, and a small sparkline. Data comes from AnalystDeskStore and
//  AnalystMemo; nothing is computed here beyond layout.
//  Design: docs/ui/kea-analyst.md
//

import SwiftUI

// MARK: - All calls

/// Every call on the desk in one place: the word, when it was made and at what price, where the
/// price sits against the buy and avoid levels, and what the price is pricing in.
struct AnalystCallsLedgerView: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter
    @State private var filter: Filter = .all
    @State private var order: Order = .value

    enum Filter: String, CaseIterable { case all = "All", buy = "Buy", hold = "Hold", avoid = "Avoid" }
    enum Order: String, CaseIterable { case value = "Best value", newest = "Newest" }

    private var calls: [AnalystDesk.Company] {
        let filtered = analyst.calls.filter { call in
            let label = call.label.lowercased()
            switch filter {
            case .all: return true
            case .buy: return label.contains("buy")
            case .hold: return label == "hold"
            case .avoid: return label.contains("avoid")
            }
        }
        switch order {
        case .value: return filtered
        case .newest: return filtered.sorted { ($0.writtenOn ?? "") > ($1.writtenOn ?? "") }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("All calls").font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
                    Text("Each call is frozen when it's published, with its price and date, so it can be scored against the market later.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                summary
                HStack(spacing: 8) {
                    ForEach(Filter.allCases, id: \.self) { option in
                        FilterChip(title: option.rawValue, isSelected: filter == option) { filter = option }
                    }
                    Spacer(minLength: 0)
                    Menu {
                        Picker("Order", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    } label: {
                        Label(order.rawValue, systemImage: "arrow.up.arrow.down").font(.kea(.footnote, weight: .medium)).foregroundStyle(Palette.muted)
                    }
                }
                if calls.isEmpty {
                    Text("No calls in this group yet.").font(.kea(.subheadline)).foregroundStyle(Palette.muted).surface()
                }
                ForEach(calls) { call in
                    Button { KeaTap.openMemo.log(["ticker": .string(call.ticker)]); router.push(.analystMemo(call.ticker), in: .analyst) } label: { AnalystLedgerRow(call: call) }
                        .buttonStyle(RowPressStyle())
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .readableWidth()
        }
        .canvasBackground()
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen("all_calls")
    }

    private var summary: some View {
        let all = analyst.calls
        let buys = all.filter { $0.label.lowercased().contains("buy") }.count
        let holds = all.filter { $0.label.lowercased() == "hold" }.count
        let avoids = all.filter { $0.label.lowercased().contains("avoid") }.count
        return HStack(spacing: 0) {
            tally("\(buys)", "Buy", KeaSignal.strongBuy)
            tally("\(holds)", "Hold", KeaSignal.hold)
            tally("\(avoids)", "Avoid", KeaSignal.strongAvoid)
        }
        .padding(.vertical, 14)
        .keaFluidField(cornerRadius: 18)
    }

    private func tally(_ value: String, _ title: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.display(size: 30, weight: .light)).foregroundStyle(KeaBrand.ice)
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(title).font(.kea(.caption, weight: .medium)).foregroundStyle(KeaBrand.welcomeMuted)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// One call as a ledger row: identity and word, the date and price it was made at, and a ladder
/// placing that price between the buy-below and avoid-above levels.
struct AnalystLedgerRow: View {
    let call: AnalystDesk.Company

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(call.company).font(.kea(.headline)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(call.ticker).font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    }
                    Text(called).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    sinceCall
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Image(systemName: KeaSignal.ratingSymbol(call.label))
                    Text(call.label)
                }
                .font(.kea(.subheadline, weight: .semibold))
                .foregroundStyle(KeaSignal.rating(call.label))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(KeaSignal.rating(call.label).opacity(0.12), in: Capsule())
            }
            if let price = call.currentPrice ?? call.sharePrice, let buy = call.buyBelow, let avoid = call.avoidAbove, avoid > buy {
                AnalystPriceBand(price: price, buyBelow: buy, fair: call.pricedAboutRightAt, avoidAbove: avoid)
            }
            HStack(spacing: 16) {
                stat(call.impliedAnnualReturn.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "n/a", "priced to return")
                stat(AnalystMemoFormat.percent(call.requiredReturn, decimals: 1), "required")
                stat(call.conviction.prefix(1).uppercased() + call.conviction.dropFirst(), "conviction")
                if let rank = call.rank, let among = call.rankedAmong { stat("\(rank) of \(among)", "rank") }
            }
            if let summary = call.summary {
                Text(summary).font(.kea(.footnote)).foregroundStyle(Palette.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18).fill(KeaSignal.rating(call.label)).frame(width: 4)
        }
        .accessibilityElement(children: .combine)
    }

    private var called: String {
        var parts: [String] = []
        if let date = call.calledOn ?? call.writtenOn { parts.append("Called \(AnalystMemoFormat.display(date))") }
        if let price = call.calledPrice ?? call.sharePrice { parts.append("at \(AnalystMemoFormat.price(price))") }
        if call.labelChangedSinceCall == true, let was = call.calledLabel { parts.append("· was \(was)") }
        return parts.joined(separator: " ")
    }

    /// Price since the call, from the server's re-pricing; absent until it has a current close.
    @ViewBuilder private var sinceCall: some View {
        if call.repriced == true, let now = call.currentPrice, let change = call.sinceCallReturn {
            HStack(spacing: 6) {
                Text("Now \(AnalystMemoFormat.price(now))").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.ink)
                Text(AnalystMemoFormat.signedPercent(change) + " since call")
                    .font(.kea(.caption, weight: .semibold)).foregroundStyle(KeaSignal.figure(change))
                if let date = call.currentPriceDate { Text("· close \(AnalystMemoFormat.display(date))").font(.kea(.caption)).foregroundStyle(Palette.muted) }
            }
        }
    }

    private func stat(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.mono(.subheadline, weight: .medium)).foregroundStyle(Palette.ink)
            Text(caption).font(.kea(.caption2)).foregroundStyle(Palette.muted)
        }
    }
}

/// Where the call's price sits between the levels the cases set.
struct AnalystPriceBand: View {
    let price: Double
    let buyBelow: Double
    let fair: Double?
    let avoidAbove: Double

    var body: some View {
        let low = min(price, buyBelow) * 0.9, high = max(price, avoidAbove) * 1.05
        let span = max(high - low, 0.01)
        func x(_ value: Double, _ width: CGFloat) -> CGFloat { CGFloat((value - low) / span) * width }
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.raised).frame(height: 6)
                    Capsule().fill(KeaSignal.strongBuy.opacity(0.55)).frame(width: max(x(buyBelow, w), 4), height: 6)
                    Capsule().fill(KeaSignal.strongAvoid.opacity(0.55)).frame(width: max(w - x(avoidAbove, w), 4), height: 6)
                        .offset(x: x(avoidAbove, w))
                    Circle().fill(Palette.ink).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Palette.surface, lineWidth: 2))
                        .offset(x: min(max(x(price, w) - 6, 0), w - 12))
                }
                .frame(height: 12)
            }
            .frame(height: 12)
            HStack {
                Text("Buy below \(AnalystMemoFormat.price(buyBelow))").foregroundStyle(KeaSignal.strongBuy)
                Spacer()
                if let fair { Text("Fair \(AnalystMemoFormat.price(fair))").foregroundStyle(Palette.muted) }
                Spacer()
                Text("Avoid above \(AnalystMemoFormat.price(avoidAbove))").foregroundStyle(KeaSignal.strongAvoid)
            }
            .font(.mono(.caption2, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Price \(AnalystMemoFormat.price(price)). Buy below \(AnalystMemoFormat.price(buyBelow)), avoid above \(AnalystMemoFormat.price(avoidAbove)).")
    }
}

// MARK: - How I got here

/// The reasoning behind a call, for a reader who wants to check it: the thesis, the drivers that
/// decide the value with what the price assumes about each and their reported record, and how
/// the independent runs were combined.
struct AnalystReasoningSection: View {
    let memo: AnalystMemo
    @State private var expanded: String?

    var body: some View {
        if memo.thesis != nil || !(memo.drivers ?? []).isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(kicker: "HOW I GOT HERE", title: "The reasoning")
                if let business = memo.business {
                    Text(business).font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let thesis = memo.thesis {
                    Text(thesis).font(.kea(.callout)).foregroundStyle(Palette.ink).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                if let drivers = memo.drivers, !drivers.isEmpty {
                    Kicker(text: "WHAT DECIDES THE VALUE")
                    ForEach(drivers) { driver in driverCard(driver) }
                }
                crossCheck
                runs
            }
        }
    }

    @ViewBuilder private var crossCheck: some View {
        if let check = memo.crossChecks, check.reverseDcfGrowth != nil || check.ownerEarningsYield != nil {
            VStack(alignment: .leading, spacing: 10) {
                Kicker(text: "A SECOND MODEL")
                HStack(spacing: 0) {
                    figure(check.reverseDcfGrowth.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "—", "cash-flow growth the price needs")
                    figure(check.baseCaseGrowth.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "—", "my base case")
                    figure(check.ownerEarningsYield.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "—", "owner-earnings yield")
                }
                if let note = check.note {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: check.agrees == false ? "exclamationmark.triangle" : "checkmark.circle")
                            .foregroundStyle(check.agrees == false ? KeaSignal.avoid : AnalystStyle.ice)
                        Text(note).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .surface(padding: 14)
        }
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.mono(.headline, weight: .medium)).foregroundStyle(Palette.ink)
            Text(caption).font(.kea(.caption2)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var runs: some View {
        if let singles = memo.singleRunImpliedReturns, singles.count > 1 {
            let joined = singles.map { AnalystMemoFormat.percent($0, decimals: 2) }.joined(separator: " and ")
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: memo.runsAgree == false ? "exclamationmark.triangle" : "checkmark.seal")
                    .foregroundStyle(memo.runsAgree == false ? KeaSignal.avoid : AnalystStyle.ice)
                Text("I wrote this call twice, independently, from the same evidence. The runs implied \(joined) a year; the published call is their average. \(memo.runsAgree == false ? "They disagreed by more than my calibration spread, so conviction is held low." : "They agree within my calibration spread.")")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            .surface(padding: 14)
        }
    }

    private func driverCard(_ driver: AnalystMemo.Driver) -> some View {
        let open = expanded == driver.name
        return VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(Motion.disclose) { expanded = open ? nil : driver.name } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(driver.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if let direction = driver.direction { directionChip(direction) }
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint)
                }
            }
            .buttonStyle(.plain)
            if let history = driver.history, history.count > 2 {
                AnalystSparkline(values: history.map(\.value))
                    .frame(height: 36)
                HStack {
                    Text(driver.measure ?? "").font(.kea(.caption2)).foregroundStyle(Palette.muted)
                    Spacer()
                    Text("\(history.count) quarters").font(.mono(.caption2)).foregroundStyle(Palette.muted)
                }
            }
            if let why = driver.why { Text(why).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
            if open {
                if let latest = driver.latest { labeled("Latest", latest) }
                if let assumes = driver.whatThePriceAssumes { labeled("What the price assumes", assumes) }
                if let history = driver.whatHistoryShows { labeled("What the record shows", history) }
                if driver.unknowable == true { labeled("Limit", "This driver can't be read from reported figures, so I set it by judgment.") }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func labeled(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.mono(.caption2, weight: .semibold)).foregroundStyle(Palette.muted)
            Text(text).font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func directionChip(_ direction: String) -> some View {
        let tint: Color = direction == "improving" ? KeaSignal.strongBuy : direction == "worsening" ? KeaSignal.strongAvoid : Palette.muted
        return Text(direction.capitalized).font(.kea(.caption2, weight: .semibold)).foregroundStyle(tint)
            .padding(.horizontal, 8).padding(.vertical, 3).background(tint.opacity(0.12), in: Capsule())
    }
}

/// A plain line through a driver's reported quarters, ending on a dot. Shape only; the values
/// are in the memo.
struct AnalystSparkline: View {
    let values: [Double]
    var body: some View {
        GeometryReader { geo in
            let low = values.min() ?? 0, high = values.max() ?? 1
            let span = max(high - low, .ulpOfOne)
            let points = values.enumerated().map { index, value in
                CGPoint(x: geo.size.width * CGFloat(index) / CGFloat(max(values.count - 1, 1)),
                        y: geo.size.height * (1 - CGFloat((value - low) / span)) * 0.85 + 3)
            }
            ZStack {
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(AnalystStyle.ice, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = points.last { Circle().fill(AnalystStyle.ice).frame(width: 6, height: 6).position(last) }
            }
        }
        .accessibilityHidden(true)
    }
}
