//
//  AnalystTabViews.swift
//  Kea
//
//  The Kea (analyst) tab: header, today's call cards, the conversation and composer
//  (`AnalystTabView`), plus the memo route, the company-page entry (`AnalystCompanyEntry`),
//  Kea's take on Today (`KeaTodayTake`) and the strategy lens screens. State comes from
//  AnalystDeskStore; navigation goes through AppRouter.
//  Design: docs/ui/kea-analyst.md
//

import SwiftUI

/// The center tab: Kea, the analyst. It opens on today's calls and a short note in Kea's voice,
/// then becomes a conversation: ask about a call, or ask for a new company to be analyzed.
struct AnalystTabView: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var owner: OwnerResearchStore
    private var following = CompanyFollowing()
    @State private var draft = ""
    @FocusState private var composing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    AnalystHeader(listening: composing)
                    switch analyst.deskState {
                    case .idle, .loading where analyst.desk == nil:
                        AnalystLoadingCard()
                    case .unavailable(let message) where analyst.desk == nil:
                        AnalystUnavailableCard(message: message)
                    default:
                        if !analyst.calls.isEmpty { callsRail }
                        AnalystLensRow()
                    }
                    conversation
                    Color.clear.frame(height: 4).id("bottom")
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: analyst.messages.count) { _, count in if count > 1 { scrollToEnd(proxy) } }
            .onChange(of: analyst.isThinking) { _, _ in scrollToEnd(proxy) }
            .onChange(of: composing) { _, focused in if focused { scrollToEnd(proxy) } }
        }
        .canvasBackground()
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await analyst.loadIfNeeded()
            let directory = following.directory
            let followed = following.followedSymbols.sorted().map { symbol in
                (ticker: symbol, name: directory.first { $0.symbol == symbol }?.displayName ?? symbol)
            }
            let held = (owner.recentBrokeragePortfolio?.accounts ?? []).flatMap { $0.positions ?? [] }.filter { $0.kind != .etf }
                .map { (ticker: $0.ticker, name: $0.name) }
            analyst.noteInterests(held: held, followed: followed)
            #if DEBUG
            if let ask = UserDefaults.standard.string(forKey: "kea.askOnLaunch") {
                UserDefaults.standard.removeObject(forKey: "kea.askOnLaunch")
                analyst.send(ask)
            }
            #endif
        }
        .refreshable { await analyst.refresh() }
        .trackScreen("kea")
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(Motion.animation(Motion.disclose, reduceMotion: reduceMotion)) { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    private var refreshButton: some View {
        Button { Task { await analyst.refresh() } } label: {
            Image(systemName: "arrow.clockwise").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Refresh calls")
    }

    // MARK: Calls

    private var callsRail: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today's calls").font(.display(.title3)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { KeaTap.openAllCalls.log(); router.push(.analystCalls, in: .analyst) } label: {
                    HStack(spacing: 4) {
                        Text("All calls")
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                    }
                    .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(AnalystStyle.ice)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(analyst.calls) { call in
                        Button { KeaTap.openMemo.log(["ticker": .string(call.ticker)]); router.push(.analystMemo(call.ticker), in: .analyst) } label: {
                            AnalystCallCard(call: call, running: analyst.runs[call.ticker]?.isActive == true)
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
        }
    }

    // MARK: Conversation

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(analyst.messages) { message in
                AnalystMessageRow(message: message)
                    .transition(Motion.disclosure(reduceMotion: reduceMotion))
            }
            if analyst.isThinking { AnalystThinkingRow() }
        }
        .animation(Motion.animation(Motion.disclose, reduceMotion: reduceMotion), value: analyst.messages.count)
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !analyst.suggestions.isEmpty && !composing {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(analyst.suggestions, id: \.self) { suggestion in
                            Button { analyst.send(suggestion) } label: {
                                Text(suggestion)
                                    .font(.kea(.subheadline, weight: .medium))
                                    .foregroundStyle(Palette.ink)
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .background(Palette.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(analyst.isThinking)
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Ask Kea, or “analyze AMZN”", text: $draft, axis: .vertical)
                    .font(.kea(.body))
                    .lineLimit(1...5)
                    .focused($composing)
                    .submitLabel(.send)
                    .onSubmit(sendDraft)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(composing ? AnalystStyle.edge.opacity(0.6) : Palette.hairline, lineWidth: 1))
                Button(action: sendDraft) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(canSend ? KeaBrand.ink : Palette.faint)
                        .frame(width: 44, height: 44)
                        .background(canSend ? AnalystStyle.ice : Palette.surface, in: Circle())
                }
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, 18)
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial.opacity(0.0001))
        .background(Palette.canvas.opacity(0.94).ignoresSafeArea(edges: .bottom))
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !analyst.isThinking }

    private func sendDraft() {
        guard canSend else { return }
        analyst.send(draft)
        draft = ""
    }
}

/// Accent colors used only on analyst screens.
enum AnalystStyle {
    static let ice = Color(hex: 0x24C5FA)
    static let edge = Color(hex: 0x7C9EFF)
    static let ultramarine = Color(hex: 0x121F9B)
}

// MARK: - Header

private struct AnalystHeader: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    var listening = false

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            AnalystAvatar(size: 52, mood: analyst.runs.values.contains(where: \.isActive) ? .working
                          : analyst.isThinking ? .thinking : listening ? .listening : .idle)
            VStack(alignment: .leading, spacing: 3) {
                Text("Kea").font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
                Text(status).font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        if let active = analyst.runs.values.first(where: \.isActive) {
            return "Working on \(active.ticker) · \(AnalystRun.stages[active.stageIndex].title.lowercased())"
        }
        if analyst.isSample { return "Sample desk · connect your server for live calls" }
        guard let desk = analyst.desk else { return "Your analyst" }
        let count = desk.companies.count
        let latest = desk.companies.compactMap(\.writtenOn).max().map { " · latest \(AnalystMemoFormat.display($0))" } ?? ""
        return "Your analyst · \(count) \(count == 1 ? "call" : "calls")\(latest)"
    }
}

/// Kea in conversation: the brand bird as a small character.
struct AnalystAvatar: View {
    var size: CGFloat = 30
    var live = false
    var thinking = false
    var mood: KeaBirdAvatar.Mood? = nil
    var body: some View { KeaBirdAvatar(size: size, mood: mood ?? (live ? .working : thinking ? .thinking : .idle)) }
}

// MARK: - Calls

/// One call on the desk as a card: ticker, conviction, rating word and company. `running` marks
/// an analysis in progress for that ticker.
struct AnalystCallCard: View {
    let call: AnalystDesk.Company
    var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(call.ticker).font(.mono(.footnote, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted)
                Spacer(minLength: 6)
                Text(call.conviction.uppercased() + " CONVICTION").font(.mono(.caption2, weight: .medium)).foregroundStyle(KeaBrand.welcomeMuted.opacity(0.8))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(call.label)
                    .font(.display(size: 30, weight: .light))
                    .foregroundStyle(KeaSignal.rating(call.label))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(call.company).font(.kea(.subheadline, weight: .medium)).foregroundStyle(KeaBrand.ice).lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                figure(call.impliedAnnualReturn.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "n/a", "priced to return")
                figure(AnalystMemoFormat.percent(call.requiredReturn, decimals: 1), "required")
            }
            if let summary = call.summary, !summary.isEmpty {
                Text(summary).font(.kea(.footnote)).foregroundStyle(KeaBrand.welcomeMuted)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            if running {
                Label("Updating", systemImage: "arrow.triangle.2.circlepath").font(.kea(.caption, weight: .medium)).foregroundStyle(AnalystStyle.ice)
            }
        }
        .padding(16)
        .frame(width: 248, height: 232, alignment: .topLeading)
        .keaFluidField(cornerRadius: 22)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the full memo")
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.mono(.title3, weight: .regular)).foregroundStyle(KeaBrand.ice)
            Text(caption).font(.kea(.caption2)).foregroundStyle(KeaBrand.welcomeMuted)
        }
    }
}

private struct AnalystLoadingCard: View {
    var body: some View {
        HStack(spacing: 12) {
            ProgressView().tint(AnalystStyle.ice)
            Text("Pulling up today's calls…").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
        }
        .surface()
    }
}

private struct AnalystUnavailableCard: View {
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Kea is offline").font(.display(.headline)).foregroundStyle(Palette.ink)
            Text(message).font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .surface()
    }
}

// MARK: - Messages

private struct AnalystMessageRow: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter
    let message: AnalystMessage

    var body: some View {
        switch message.role {
        case .you:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(.kea(.callout))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .textSelection(.enabled)
            }
        case .kea:
            HStack(alignment: .top, spacing: 10) {
                AnalystAvatar(size: 30, mood: mood)
                VStack(alignment: .leading, spacing: 12) {
                    Text(message.text)
                        .font(.kea(.callout))
                        .foregroundStyle(Palette.ink)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    ForEach(message.calls, id: \.self) { ticker in
                        if let call = analyst.desk?.company(ticker) {
                            Button { KeaTap.openMemo.log(["ticker": .string(ticker)]); router.push(.analystMemo(ticker), in: .analyst) } label: { AnalystInlineCall(call: call) }
                                .buttonStyle(RowPressStyle())
                        }
                    }
                    if let ticker = message.runTicker, let run = analyst.runs[ticker] {
                        AnalystRunCard(run: run)
                    }
                    if !message.actions.isEmpty {
                        FlowLayout(spacing: 8) {
                            ForEach(message.actions, id: \.self) { action in actionButton(action) }
                        }
                    }
                    if message.offline {
                        Text("Answered from my saved calls; the live conversation is offline.").font(.kea(.caption)).foregroundStyle(Palette.faint)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// The bird reacts to what the message is about, never louder than the call itself.
    private var mood: KeaBirdAvatar.Mood {
        if let ticker = message.runTicker, let run = analyst.runs[ticker] {
            return run.isActive ? .working : run.isPublished ? .celebrating : .puzzled
        }
        if message.offline { return .puzzled }
        let labels = message.calls.compactMap { analyst.desk?.company($0) }
        if labels.count == 1, let call = labels.first {
            let word = call.label.lowercased()
            if word.contains("avoid") || call.conviction == "low" { return .cautious }
            if word.contains("buy") { return .bullish }
        }
        return .idle
    }

    @ViewBuilder private func actionButton(_ action: AnalystChatReply.Action) -> some View {
        switch action.kind {
        case "run_analysis":
            let busy = analyst.runs[action.ticker]?.isActive == true
            Button { analyst.startAnalysis(ticker: action.ticker, cik: action.cik) } label: {
                Label(busy ? "Analyzing \(action.ticker)…" : action.label, systemImage: busy ? "hourglass" : "sparkle")
                    .font(.kea(.subheadline, weight: .semibold))
                    .foregroundStyle(KeaBrand.ink)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(AnalystStyle.ice, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(busy)
        default:
            Button { KeaTap.openMemo.log(["ticker": .string(action.ticker)]); router.push(.analystMemo(action.ticker), in: .analyst) } label: {
                Label(action.label, systemImage: "doc.text")
                    .font(.kea(.subheadline, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Palette.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }
}

/// A compact call inside a message: the word, the two returns, a way in.
struct AnalystInlineCall: View {
    let call: AnalystDesk.Company
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(KeaSignal.rating(call.label)).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(call.company).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(call.ticker).font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                }
                Text(call.label).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaSignal.rating(call.label))
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(call.impliedAnnualReturn.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "n/a")
                    .font(.mono(.body, weight: .medium)).foregroundStyle(Palette.ink)
                Text("vs \(AnalystMemoFormat.percent(call.requiredReturn, decimals: 1)) required").font(.kea(.caption2)).foregroundStyle(Palette.muted)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint)
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The analysis in progress, stage by stage.
struct AnalystRunCard: View {
    let run: AnalystRun
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Kicker(text: "\(run.ticker) · ANALYSIS", tint: KeaBrand.welcomeMuted)
                Spacer()
                if run.isActive { ProgressView().controlSize(.small).tint(AnalystStyle.ice) }
            }
            ForEach(Array(AnalystRun.stages.enumerated()).dropFirst(), id: \.offset) { index, stage in
                let done = run.isPublished || index < run.stageIndex
                let current = index == run.stageIndex && run.isActive
                HStack(spacing: 10) {
                    Image(systemName: done ? "checkmark.circle.fill" : current ? "circle.dotted" : "circle")
                        .foregroundStyle(done ? AnalystStyle.ice : current ? KeaBrand.ice : KeaBrand.welcomeMuted.opacity(0.5))
                    Text(stage.title).font(.kea(.subheadline, weight: current ? .semibold : .regular))
                        .foregroundStyle(done || current ? KeaBrand.ice : KeaBrand.welcomeMuted.opacity(0.7))
                }
            }
            if let step = run.step, run.isActive { Text(step).font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted) }
            if run.status == "failed" { Text(run.error ?? "Stopped before publishing.").font(.kea(.caption)).foregroundStyle(KeaSignal.avoid) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField(cornerRadius: 18)
    }
}

private struct AnalystThinkingRow: View {
    @State private var phase = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            AnalystAvatar(size: 28, thinking: true)
            HStack(spacing: 5) {
                ForEach(0..<3) { index in
                    Circle().fill(Palette.muted).frame(width: 7, height: 7)
                        .opacity(reduceMotion ? 0.7 : (phase == index ? 1 : 0.3))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Palette.surface, in: Capsule())
        }
        .accessibilityLabel("Kea is thinking")
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(320))
                phase = (phase + 1) % 3
            }
        }
    }
}

// MARK: - Memo route

/// Loads a published memo by ticker, with a way back into the conversation.
struct AnalystMemoRouteView: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter
    let ticker: String
    @State private var memo: AnalystMemo?
    @State private var failed = false

    var body: some View {
        Group {
            if let memo {
                AnalystMemoView(memo: memo, isTestOutput: analyst.isSample)
                    .safeAreaInset(edge: .bottom) { askBar(memo) }
            } else if failed {
                RouteUnavailableView(title: "Memo unavailable", message: "Kea couldn't load the \(ticker) memo. Pull to refresh the analyst tab and try again.")
            } else {
                ProgressView().tint(AnalystStyle.ice).frame(maxWidth: .infinity, maxHeight: .infinity).canvasBackground()
            }
        }
        .task(id: ticker) {
            memo = await analyst.memo(ticker)
            failed = memo == nil
        }
        .trackScreen("memo", ["ticker": .string(ticker)])
    }

    private func askBar(_ memo: AnalystMemo) -> some View {
        Button {
            analyst.open(about: memo.ticker, name: memo.company, cik: nil)
            router.analyst = []
            router.show(.analyst)
        } label: {
            HStack(spacing: 10) {
                AnalystAvatar(size: 26)
                Text("Ask Kea about \(memo.company)").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
                Image(systemName: "bubble.left.and.text.bubble.right").foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Palette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
            .padding(.horizontal, 18).padding(.bottom, 8)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Entry from a company page

/// Kea's view of one company, on that company's page. Opens the memo when there is one,
/// and otherwise offers to start an analysis in the Kea tab.
struct AnalystCompanyEntry: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter
    let ticker: String
    let name: String
    var cik: String?
    var originTab: AppTab

    var body: some View {
        let call = analyst.desk?.company(ticker)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AnalystAvatar(size: 30, live: analyst.runs[ticker]?.isActive == true)
                Kicker(text: "KEA'S ANALYSIS", tint: KeaBrand.welcomeMuted)
                Spacer()
                if let call { Text(call.conviction.uppercased() + " CONVICTION").font(.mono(.caption2)).foregroundStyle(KeaBrand.welcomeMuted) }
            }
            if let call {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(call.label).font(.display(size: 32, weight: .light)).foregroundStyle(KeaSignal.rating(call.label))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(call.impliedAnnualReturn.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "n/a").font(.mono(.title3)).foregroundStyle(KeaBrand.ice)
                        Text("vs \(AnalystMemoFormat.percent(call.requiredReturn, decimals: 1)) required").font(.kea(.caption2)).foregroundStyle(KeaBrand.welcomeMuted)
                    }
                }
                if let summary = call.summary { Text(summary).font(.kea(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted).lineLimit(3) }
                HStack(spacing: 10) {
                    entryButton("Read the memo", filled: true) { KeaTap.openMemo.log(["ticker": .string(ticker)]); router.push(.analystMemo(ticker), in: originTab) }
                    entryButton("Ask Kea", filled: false) { ask() }
                }
            } else {
                Text(analyst.runs[ticker]?.isActive == true ? "Kea is analyzing \(name) now. The call will appear here when it's checked."
                     : "Kea hasn't written up \(name) yet. Ask for a full analysis: filings, earnings call and news, three cases and a call.")
                    .font(.kea(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted).fixedSize(horizontal: false, vertical: true)
                entryButton("Analyze with Kea", filled: true) { ask() }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField(cornerRadius: 22)
        .task { await analyst.loadIfNeeded() }
    }

    private func ask() {
        analyst.open(about: ticker, name: name, cik: cik)
        router.analyst = []
        router.show(.analyst)
    }

    private func entryButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.kea(.subheadline, weight: .semibold))
                .foregroundStyle(filled ? KeaBrand.ink : KeaBrand.ice)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(filled ? AnalystStyle.ice : Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(filled ? Color.clear : AnalystStyle.edge.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}


/// Kea's take at the top of Today: the best and most cautious calls in one line each, one tap
/// into the conversation. Hidden until the desk has calls.
struct KeaTodayTake: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        let calls = analyst.calls
        if let best = calls.first {
            Button { router.analyst = []; router.show(.analyst) } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        AnalystAvatar(size: 34, mood: (best.label.lowercased().contains("buy") ? .bullish : .idle))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("KEA'S TAKE").font(.mono(.caption2, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted)
                            Text("\(calls.count) calls on the desk").font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(KeaBrand.welcomeMuted)
                    }
                    take(best, prefix: "Best value")
                    if let worst = calls.last, calls.count > 1, worst.ticker != best.ticker {
                        take(worst, prefix: "Most cautious")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .keaFluidField(cornerRadius: 20)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityHint("Opens Kea, your analyst")
        }
    }

    private func take(_ call: AnalystDesk.Company, prefix: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(prefix).font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted).frame(width: 92, alignment: .leading)
            Text(call.company).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaBrand.ice).lineLimit(1)
            Text(call.label).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaSignal.rating(call.label)).lineLimit(1)
            Spacer(minLength: 4)
            Text(call.impliedAnnualReturn.map { AnalystMemoFormat.percent($0, decimals: 1) } ?? "")
                .font(.mono(.subheadline)).foregroundStyle(KeaBrand.ice)
        }
    }
}


/// Strategy lenses under today's calls: each re-ranks the covered companies by one style.
private struct AnalystLensRow: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        // A .task on an empty Group never runs, so the row always has a (zero-height) container.
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            if let lenses = analyst.lenses?.lenses, !lenses.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("LOOK THROUGH A LENS").font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(lenses) { lens in
                                Button { KeaTap.openLens.log(["lens_key": .string(lens.key)]); router.push(.analystLens(lens.key), in: .analyst) } label: {
                                    HStack(spacing: 6) {
                                        Text(lens.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                        Text("\(lens.passing.count)").font(.mono(.caption, weight: .semibold)).foregroundStyle(AnalystStyle.ice)
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .background(Palette.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .task { await analyst.loadLenses() }
    }
}

/// One lens: its rule, the companies that pass with the figures that made them pass, and the
/// near misses with what they missed.
struct AnalystLensView: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    @EnvironmentObject private var router: AppRouter
    let key: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let lens = analyst.lenses?.lenses.first(where: { $0.key == key }) {
                    Text(lens.title).font(.display(size: 34, weight: .light)).foregroundStyle(Palette.ink)
                    if let rule = lens.rule { Text(rule).font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
                    group("PASSES", lens.passing, passing: true)
                    group("NEAR MISSES", lens.nearMisses, passing: false)
                } else {
                    ProgressView().tint(AnalystStyle.ice)
                }
            }
            .padding(18)
            .readableWidth()
        }
        .canvasBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task { await analyst.loadLenses() }
        .trackScreen("lens", ["lens_key": .string(key)])
    }

    @ViewBuilder private func group(_ title: String, _ companies: [AnalystLenses.Company], passing: Bool) -> some View {
        if !companies.isEmpty {
            Text(title).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted).padding(.top, 6)
            ForEach(companies) { item in
                Button {
                    if analyst.desk?.company(item.ticker) != nil { KeaTap.openMemo.log(["ticker": .string(item.ticker)]); router.push(.analystMemo(item.ticker), in: .analyst) }
                    else { analyst.open(about: item.ticker, name: item.company ?? item.ticker, cik: item.cik); router.analyst = [] }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(item.company ?? item.ticker).font(.kea(.headline)).foregroundStyle(Palette.ink).lineLimit(1)
                            Text(item.ticker).font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                            Spacer(minLength: 6)
                            if let label = item.call?.label {
                                Text(label).font(.kea(.caption, weight: .semibold)).foregroundStyle(KeaSignal.rating(label))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(KeaSignal.rating(label).opacity(0.12), in: Capsule())
                            }
                        }
                        if let reason = item.reason {
                            Text(reason).font(.kea(.footnote)).foregroundStyle(passing ? Palette.ink : Palette.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        if let figures = item.figures, !figures.isEmpty {
                            FlowLayout(spacing: 6) {
                                ForEach(figures.keys.sorted().filter { !$0.hasSuffix("_estimated") }, id: \.self) { name in
                                    Text("\(Self.label(name)) \(Self.format(figures[name] ?? 0, name: name))")
                                        .font(.mono(.caption2, weight: .medium)).foregroundStyle(Palette.muted)
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(Palette.raised, in: Capsule())
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(RowPressStyle())
            }
        }
    }

    /// Turns a snake_case figure name from the lens rules into readable text.
    static func label(_ name: String) -> String {
        name.replacingOccurrences(of: "_pct", with: "%").replacingOccurrences(of: "roic", with: "ROIC")
            .replacingOccurrences(of: "ebitda", with: "EBITDA").replacingOccurrences(of: "_", with: " ")
    }

    /// Reads the figure's name to format it: counts and years as whole numbers, per-share as dollars,
    /// "x_to_y" as a multiple, rates as percents, large amounts in $B or $M.
    static func format(_ value: Double, name: String) -> String {
        let n = name.lowercased()
        if n.contains("year") || n.contains("raises") || n.contains("opportunities") || n.contains("count") {
            return String(Int(value.rounded()))
        }
        if n.contains("per_share") { return String(format: "$%.2f", value) }
        if n.contains("_to_") { return String(format: "%.2fx", value) }
        if ["roic", "payout", "growth", "margin", "return", "yield", "gap", "discount"].contains(where: n.contains) {
            return String(format: "%.1f%%", value * 100)
        }
        if abs(value) >= 1e9 { return String(format: "$%.1fB", value / 1e9) }
        if abs(value) >= 1e6 { return String(format: "$%.0fM", value / 1e6) }
        if abs(value) >= 100 { return String(format: "$%.2f", value) }
        return String(format: "%.2f", value)
    }
}
