//
//  AnalystDesk.swift
//  Kea
//
//  The analyst desk: wire models for `analyst-desk-v1` (calls, runs, chat) and `AnalystDeskStore`,
//  the observable store behind the Kea tab. The store reads through `OwnerAnalystTransport`, which
//  is backed by the private server (`owner/v1/analyst-desk`, `-memo`, `-runs`, `-chat`, `-trace`,
//  `-news`, `-lenses`), by KeaCloudAnalyst (Supabase), or by AnalystSampleDesk. The conversation
//  is kept in UserDefaults. `AnalystVoice` holds Kea's fixed sentences.
//  Design: docs/design/analyst.md
//

import Foundation
import SwiftUI

// MARK: - Wire models (analyst-desk-v1). Every rating, return and price comes from backend code.

/// The desk as the server publishes it: budget, every covered company's call, active runs and
/// which tickers can be analyzed.
struct AnalystDesk: Decodable, Equatable {
    struct Budget: Decodable, Equatable {
        let remainingUsd: Double?
        let perAnalysisUsdEstimate: Double?
        let canRun: Bool
    }

    struct Company: Decodable, Equatable, Identifiable {
        let ticker: String
        let company: String
        let cik: String?
        let label: String
        let conviction: String
        let impliedAnnualReturn: Double?
        let requiredReturn: Double
        let sharePrice: Double?
        let priceDate: String?
        let writtenOn: String?
        let summary: String?
        let runsAgree: Bool?
        var buyBelow: Double? = nil
        var pricedAboutRightAt: Double? = nil
        var avoidAbove: Double? = nil
        var rank: Int? = nil
        var rankedAmong: Int? = nil
        /// What the company is today, in the analyst's words, with current figures.
        var business: String? = nil
        /// The call as published, frozen for the track record, and today's re-priced view.
        var calledOn: String? = nil
        var calledPrice: Double? = nil
        var calledLabel: String? = nil
        var currentPrice: Double? = nil
        var currentPriceDate: String? = nil
        var priceSource: String? = nil
        var repriced: Bool? = nil
        var sinceCallReturn: Double? = nil
        var labelChangedSinceCall: Bool? = nil
        var id: String { ticker }
        /// Implied minus required: how far today's price sits from what the analyst asks of it.
        var gap: Double? { impliedAnnualReturn.map { $0 - requiredReturn } }
    }

    struct Analyzable: Decodable, Equatable {
        let ticker: String
        let cik: String?
    }

    let schemaVersion: String?
    let generatedAt: String?
    let budget: Budget?
    let companies: [Company]
    let runs: [AnalystRun]?
    /// Companies whose evidence is prepared; only these can be analyzed now.
    var canAnalyze: [Analyzable]? = nil
    /// The server builds evidence on demand for any US SEC filer, not only the prepared list.
    var analyzeAnySecFiler: Bool? = nil

    func company(_ ticker: String) -> Company? { companies.first { $0.ticker.caseInsensitiveCompare(ticker) == .orderedSame } }
}

/// One analysis in progress or finished. `status` walks through `stages`; "published" and
/// "failed" are terminal.
struct AnalystRun: Decodable, Equatable, Identifiable {
    let ticker: String
    let cik: String?
    let status: String
    let step: String?
    let startedAt: String?
    let finishedAt: String?
    let costUsd: Double?
    let error: String?
    var id: String { ticker }
    var isActive: Bool { !["published", "failed"].contains(status) }
    var isPublished: Bool { status == "published" }

    /// The pipeline's stages in order, for the progress card.
    static let stages: [(key: String, title: String)] = [
        ("queued", "Queued"), ("reading", "Reading the filings"), ("researching", "Checking the news"),
        ("writing", "Building the cases"), ("checking", "Checking every figure"), ("published", "Published")
    ]
    var stageIndex: Int { Self.stages.firstIndex { $0.key == status } ?? 0 }
}

struct AnalystRunEnvelope: Decodable { let run: AnalystRun? }

/// Kea's answer from `analyst-chat`: text plus optional action buttons (open a memo, run an
/// analysis) and follow-up suggestions. `status == "offline"` marks a fallback answer.
struct AnalystChatReply: Decodable, Equatable {
    struct Action: Codable, Equatable, Hashable {
        let kind: String
        let ticker: String
        let cik: String?
        let label: String
    }
    let text: String
    let actions: [Action]?
    let suggestions: [String]?
    let status: String?
}

struct AnalystChatEnvelope: Decodable {
    let status: String?
    let reply: AnalystChatReply
}

/// One message of history sent with a chat request; `role` is "user" or "assistant".
struct AnalystChatTurn: Encodable, Equatable {
    let role: String
    let text: String
}

/// The private server's analyst, or a stand-in for tests and previews.
struct OwnerAnalystTransport {
    var desk: () async throws -> AnalystDesk?
    var memo: (String) async throws -> AnalystMemo?
    var startRun: (String, String?) async throws -> AnalystRun?
    var run: (String) async throws -> AnalystRun?
    var chat: ([AnalystChatTurn], String?) async throws -> AnalystChatReply?
    var trace: ((String) async throws -> AnalystTrace?)? = nil
    var news: ((String) async throws -> AnalystNewsScan?)? = nil
    var startNews: ((String, String?) async throws -> AnalystNewsScan?)? = nil
    var lenses: (() async throws -> AnalystLenses?)? = nil
}

// MARK: - Conversation

/// One bubble in the conversation, persisted on device. May carry call cards, actions or a run.
struct AnalystMessage: Identifiable, Equatable, Codable {
    enum Role: String, Equatable, Codable { case kea, you }
    var id = UUID()
    let role: Role
    var text: String
    var actions: [AnalystChatReply.Action] = []
    var calls: [String] = []
    var runTicker: String?
    var offline = false
    var sentAt = Date()
}

/// Owns the desk, the conversation, cached memos and run polling for the Kea tab.
/// `generation` increments whenever the transport changes; every async result checks it so a
/// reply from an old server or mode is dropped.
@MainActor
final class AnalystDeskStore: ObservableObject {
    enum DeskState: Equatable { case idle, loading, loaded, unavailable(String) }

    @Published private(set) var desk: AnalystDesk?
    @Published private(set) var deskState: DeskState = .idle
    @Published private(set) var messages: [AnalystMessage] = [] { didSet { if messages != oldValue { persist() } } }
    @Published private(set) var runs: [String: AnalystRun] = [:]
    @Published private(set) var isThinking = false
    @Published private(set) var suggestions: [String] = []
    @Published private(set) var isSample = false
    /// Set by company pages: the ticker the next conversation is about.
    @Published var focus: String?

    private var transport: OwnerAnalystTransport?
    /// The conversation is kept on this iPhone (last 40 messages) so Kea remembers where you left off.
    private var storageKey = "kea.analyst.conversation"
    private var memos: [String: AnalystMemo] = [:]
    private var polling: [String: Task<Void, Never>] = [:]
    private var generation = 0

    var calls: [AnalystDesk.Company] {
        (desk?.companies ?? []).sorted { ($0.gap ?? -9) > ($1.gap ?? -9) }
    }

    /// Switches to a new transport (server connected, signed out, sample mode). Cancels polling,
    /// clears caches and restores the conversation saved for that mode.
    func adopt(_ transport: OwnerAnalystTransport?, sample: Bool) {
        generation += 1
        polling.values.forEach { $0.cancel() }
        polling = [:]
        self.transport = transport
        isSample = sample
        storageKey = sample ? "kea.analyst.conversation.sample" : "kea.analyst.conversation"
        lenses = nil
        desk = nil
        memos = [:]
        runs = [:]
        messages = Self.restore(storageKey)
        suggestions = []
        deskState = .idle
    }

    private static func restore(_ key: String) -> [AnalystMessage] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode([AnalystMessage].self, from: data) else { return [] }
        return saved
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(Array(messages.suffix(40))) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    func clearConversation() {
        messages = []
        persist()
        greet()
    }

    func loadIfNeeded() async {
        guard deskState == .idle else { return }
        await refresh()
    }

    /// Reloads the desk, starts polling any active runs, and greets once per day.
    func refresh() async {
        guard let transport else {
            deskState = .unavailable("Connect your private Kea server to talk to your analyst.")
            return
        }
        let current = generation
        if desk == nil { deskState = .loading }
        do {
            let fresh = try await transport.desk()
            guard current == generation else { return }
            guard let fresh else {
                deskState = .unavailable("Your Kea server doesn't have the analyst yet. Update the server to turn it on.")
                return
            }
            desk = fresh
            deskState = .loaded
            for run in fresh.runs ?? [] { track(run) }
            // A new greeting once a day; earlier conversation stays above it.
            if messages.last(where: { $0.role == .kea }).map({ !Calendar.current.isDateInToday($0.sentAt) }) ?? true { greet() }
        } catch {
            guard current == generation else { return }
            if desk == nil { deskState = .unavailable((error as? LocalizedError)?.errorDescription ?? "Kea couldn't reach your analyst.") }
        }
    }

    /// A published memo, cached in memory by upper-cased ticker until the next run publishes.
    func memo(_ ticker: String) async -> AnalystMemo? {
        if let cached = memos[ticker.uppercased()] { return cached }
        guard let transport else { return nil }
        let loaded = try? await transport.memo(ticker.uppercased())
        if let loaded { memos[ticker.uppercased()] = loaded }
        return loaded
    }

    func trace(_ ticker: String) async -> AnalystTrace? {
        guard let load = transport?.trace else { return nil }
        return try? await load(ticker.uppercased())
    }

    @Published private(set) var lenses: AnalystLenses?

    func loadLenses() async {
        guard lenses == nil, let load = transport?.lenses else { return }
        lenses = try? await load()
    }

    func newsScan(_ ticker: String) async -> AnalystNewsScan? {
        guard let load = transport?.news else { return nil }
        return try? await load(ticker.uppercased())
    }

    func startNewsScan(_ ticker: String, cik: String?) async -> AnalystNewsScan? {
        guard let start = transport?.startNews else { return nil }
        return try? await start(ticker.uppercased(), cik)
    }

    // MARK: Talking

    /// Appends the user's message and asks the server for a reply.
    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return }
        KeaTap.askKea.log(["has_focus": .bool(focus != nil), "ask_length": .number(Double(text.count))])
        messages.append(.init(role: .you, text: text))
        suggestions = []
        let focusTicker = focus
        Task { await reply(to: text, focus: focusTicker) }
    }

    /// Opens a conversation about one company, from its page.
    func open(about ticker: String, name: String, cik: String?) {
        focus = ticker
        let known = desk?.company(ticker)
        if let last = messages.last, last.role == .kea, last.calls == [ticker] || last.actions.contains(where: { $0.ticker == ticker }) { return }
        if let known {
            messages.append(.init(role: .kea, text: AnalystVoice.recap(known), calls: [known.ticker]))
            suggestions = ["What would change your mind on \(name)?", "What's the bear case?", "How does it compare?"]
        } else {
            messages.append(.init(role: .kea,
                                  text: "I haven't written up \(name) yet. Want me to dig in? I'll read the latest filings, earnings call and news, build a bull, base and bear case, and check every figure before I give you a call.",
                                  actions: [.init(kind: "run_analysis", ticker: ticker, cik: cik, label: "Analyze \(ticker)")]))
            suggestions = ["What do you look at first?", "Show me your current calls"]
        }
    }

    /// Sends the last 12 messages to `analyst-chat`. If the server fails, `localReply` answers.
    private func reply(to text: String, focus: String?) async {
        let current = generation
        isThinking = true
        defer { if current == generation { isThinking = false } }
        let history = messages.suffix(12).map { AnalystChatTurn(role: $0.role == .you ? "user" : "assistant", text: $0.text) }
        if let transport, let answer = try? await transport.chat(history, focus), current == generation {
            messages.append(.init(role: .kea, text: answer.text, actions: answer.actions ?? [], offline: answer.status == "offline"))
            suggestions = Array((answer.suggestions ?? []).prefix(3))
            return
        }
        guard current == generation else { return }
        messages.append(localReply(to: text))
    }

    /// When the server can't talk, Kea still answers from the desk it already has.
    private func localReply(to text: String) -> AnalystMessage {
        let lower = text.lowercased()
        if let match = calls.first(where: { lower.contains($0.ticker.lowercased()) || lower.contains($0.company.lowercased()) }) {
            return .init(role: .kea, text: AnalystVoice.recap(match), calls: [match.ticker], offline: true)
        }
        if lower.contains("analy"), let ticker = text.split(separator: " ").map(String.init).last(where: { $0.count <= 5 && $0 == $0.uppercased() && $0.allSatisfy(\.isLetter) }) {
            return .init(role: .kea, text: "Happy to. Starting on \(ticker) takes a few minutes; I'll let you know here when the call is ready.",
                         actions: [.init(kind: "run_analysis", ticker: ticker, cik: nil, label: "Analyze \(ticker)")], offline: true)
        }
        return .init(role: .kea, text: AnalystVoice.overview(calls), calls: calls.prefix(3).map(\.ticker), offline: true)
    }

    private func greet() {
        messages.append(.init(role: .kea, text: AnalystVoice.greeting(calls, now: .now)))
        var prompts: [String] = []
        if let best = calls.first { prompts.append("Walk me through \(best.company)") }
        if let worst = calls.last, calls.count > 1, (worst.gap ?? 0) < 0 { prompts.append("Why avoid \(worst.company)?") }
        prompts.append("Analyze a new company")
        suggestions = prompts
    }

    // MARK: Running an analysis

    func canRun() -> Bool { desk?.budget?.canRun ?? true }

    /// Companies you hold or follow that Kea hasn't written up: offered once a day, held first.
    func noteInterests(held: [(ticker: String, name: String)], followed: [(ticker: String, name: String)]) {
        guard let desk, deskState == .loaded else { return }
        let key = "kea.analyst.suggested." + Self.dayStamp()
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let covered = Set(desk.companies.map { $0.ticker.uppercased() })
        let prepared = desk.analyzeAnySecFiler == true ? nil : desk.canAnalyze.map { Set($0.map { $0.ticker.uppercased() }) }
        var seen = Set<String>()
        func open(_ list: [(ticker: String, name: String)]) -> [(ticker: String, name: String)] {
            list.filter { item in
                let t = item.ticker.uppercased()
                return !covered.contains(t) && (prepared?.contains(t) ?? true) && seen.insert(t).inserted
            }
        }
        let heldOpen = open(held), followedOpen = open(followed)
        let picks = Array((heldOpen + followedOpen).prefix(2))
        guard !picks.isEmpty else { return }
        UserDefaults.standard.set(true, forKey: key)
        let names = picks.map(\.name).joined(separator: " and ")
        let why = heldOpen.isEmpty ? "you follow" : (followedOpen.isEmpty || picks.allSatisfy({ p in heldOpen.contains { $0.ticker == p.ticker } }) ? "you own" : "you own or follow")
        let cost = desk.budget?.perAnalysisUsdEstimate.map { String(format: " %@ about ten minutes and roughly $%.0f of research.", picks.count == 1 ? "It takes" : "Each takes", $0) } ?? ""
        messages.append(.init(role: .kea,
                              text: "One more thing: I haven't written up \(names) yet, and \(why) \(picks.count == 1 ? "it" : "them"). Want me to dig in?\(cost)",
                              actions: picks.map { pick in
                                  .init(kind: "run_analysis", ticker: pick.ticker.uppercased(),
                                        cik: desk.canAnalyze?.first { $0.ticker.caseInsensitiveCompare(pick.ticker) == .orderedSame }?.cik,
                                        label: "Analyze \(pick.ticker.uppercased())") }))
    }

    private static func dayStamp() -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// Starts a paid analysis run unless one is already active for the ticker. A 409 conflict means
    /// the ticker isn't prepared or the budget is spent; Kea explains which.
    func startAnalysis(ticker: String, cik: String?) {
        guard let transport, runs[ticker]?.isActive != true else { return }
        KeaTap.analyze.log(["ticker": .string(ticker)])
        let current = generation
        Task {
            do {
                guard let run = try await transport.startRun(ticker, cik), current == generation else { return }
                messages.append(.init(role: .kea, text: AnalystVoice.started(ticker), runTicker: ticker))
                track(run)
            } catch OwnerQuestionError.conflict {
                guard current == generation else { return }
                if desk?.analyzeAnySecFiler != true, let prepared = desk?.canAnalyze, !prepared.contains(where: { $0.ticker.caseInsensitiveCompare(ticker) == .orderedSame }) {
                    messages.append(.init(role: .kea, text: "I can't take on \(ticker) yet: I only analyze companies whose ten years of filed figures I've already assembled, and \(ticker) isn't one of them. That list grows as the server adds coverage."))
                } else {
                    messages.append(.init(role: .kea, text: AnalystVoice.cannotRun(ticker, budget: desk?.budget)))
                }
            } catch {
                guard current == generation else { return }
                messages.append(.init(role: .kea, text: "I couldn't start on \(ticker) just now: the server didn't accept the request. Try again in a minute.", offline: true))
            }
        }
    }

    /// Records the run and, while it is active, polls `run(ticker)` every 6 seconds until it
    /// publishes or fails.
    private func track(_ run: AnalystRun) {
        runs[run.ticker] = run
        guard run.isActive, polling[run.ticker] == nil, let transport else { return }
        let current = generation
        polling[run.ticker] = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard let self, current == self.generation, !Task.isCancelled else { return }
                guard let latest = try? await transport.run(run.ticker) else { continue }
                self.runs[run.ticker] = latest
                if !latest.isActive {
                    self.polling[run.ticker] = nil
                    await self.finish(latest)
                    return
                }
            }
        }
    }

    /// After a run ends: on publish, drops the cached memo, reloads the desk and announces the call;
    /// on failure, says why.
    private func finish(_ run: AnalystRun) async {
        if run.isPublished {
            memos[run.ticker] = nil
            await refresh()
            if let company = desk?.company(run.ticker) {
                messages.append(.init(role: .kea, text: AnalystVoice.published(company), calls: [company.ticker]))
            }
        } else {
            messages.append(.init(role: .kea, text: "I stopped the \(run.ticker) analysis without publishing it. \(run.error ?? "A check failed, so I'd rather not put my name on it.")"))
        }
    }
}

// MARK: - Voice

/// How Kea talks: warm, direct, a little dry. Figures only ever come from the desk.
enum AnalystVoice {
    static func greeting(_ calls: [AnalystDesk.Company], now: Date) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        let hello = hour < 12 ? "Good morning." : hour < 17 ? "Good afternoon." : "Evening."
        guard let best = calls.first else {
            return "\(hello) My desk is empty right now. Name a company and I'll go read everything it has filed lately and come back with a call."
        }
        var text = "\(hello) I'm keeping \(calls.count) \(calls.count == 1 ? "company" : "companies") under watch. "
        text += "\(best.company) is the one I like most: \(pricing(best)), so it's my \(best.label)."
        if let worst = calls.last, calls.count > 1, worst.ticker != best.ticker, (worst.gap ?? 0) < 0 {
            text += " \(worst.company) is where I'd be careful: \(pricing(worst))."
        }
        text += " Want the full story on either, or should I look at something new?"
        return text
    }

    static func recap(_ company: AnalystDesk.Company) -> String {
        var text = "\(company.company) is a \(company.label) with \(company.conviction) conviction. "
        text += pricing(company).prefix(1).uppercased() + pricing(company).dropFirst() + "."
        if let summary = company.summary, !summary.isEmpty { text += " " + summary }
        if company.runsAgree == false { text += " Fair warning: my two independent runs on this one didn't fully agree, so treat the conviction lightly." }
        return text
    }

    static func overview(_ calls: [AnalystDesk.Company]) -> String {
        guard !calls.isEmpty else { return "I don't have any calls written up yet. Give me a ticker and I'll start." }
        let list = calls.prefix(4).map { "\($0.company) (\($0.label))" }.joined(separator: ", ")
        return "Here's where I stand: \(list). I can open any of those, or run a fresh analysis on a company you're curious about."
    }

    static func started(_ ticker: String) -> String {
        "On it. I'm pulling \(ticker)'s latest filings, earnings call and news now, then I'll build the cases and check every figure twice. This usually takes a few minutes; you can leave and come back."
    }

    static func published(_ company: AnalystDesk.Company) -> String {
        "Done with \(company.company). My call is \(company.label), \(company.conviction) conviction: \(pricing(company)). The full memo, with every source, is one tap away."
    }

    static func cannotRun(_ ticker: String, budget: AnalystDesk.Budget?) -> String {
        if let budget, !budget.canRun {
            let cost = budget.perAnalysisUsdEstimate.map { String(format: " A full analysis costs about $%.0f.", $0) } ?? ""
            return "I'd love to look at \(ticker), but my research budget is used up.\(cost) Raise the analyst budget on the server and I'll get going."
        }
        return "I'm already working on \(ticker). I'll post the call here as soon as it's checked."
    }

    private static func pricing(_ company: AnalystDesk.Company) -> String {
        guard let implied = company.impliedAnnualReturn else { return "I can't price it on today's numbers" }
        let price = company.sharePrice.map { "at \(AnalystMemoFormat.price($0)) " } ?? ""
        return "\(price)it's priced to return about \(AnalystMemoFormat.percent(implied, decimals: 1)) a year against the \(AnalystMemoFormat.percent(company.requiredReturn, decimals: 1)) I'd want"
    }
}
