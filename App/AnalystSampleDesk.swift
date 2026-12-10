//
//  AnalystSampleDesk.swift
//  Kea
//
//  `AnalystSampleDesk` builds an `OwnerAnalystTransport` from the Debug memo fixtures so the Kea tab
//  works without a server (sample mode, previews). Also holds `TodayPageSwitch`, the two-page
//  control at the top of Today.
//  Design: docs/design/analyst.md
//  Design: docs/ui/today-and-updates.md
//

import SwiftUI

/// The analyst without a server: the labeled test memos as a desk. Sample mode uses it so the
/// tab is never empty; Debug builds can also use it to exercise the conversation and a run.
enum AnalystSampleDesk {
    @MainActor private final class Runs {
        static let shared = Runs()
        var started: [String: Date] = [:]
    }

    /// The memos the sample desk serves: in Debug, a `-kea.publishedDir` folder if given, else the
    /// fixtures; none in Release.
    static var memos: [AnalystMemo] {
        #if DEBUG
        // Debug: `-kea.publishedDir <path>` reads the server's published memos straight from disk (simulator only).
        if let dir = UserDefaults.standard.string(forKey: "kea.publishedDir"),
           let names = try? FileManager.default.contentsOfDirectory(atPath: dir) {
            let loaded = names.filter { $0.hasSuffix(".json") }.sorted().compactMap { name -> AnalystMemo? in
                guard let data = FileManager.default.contents(atPath: dir + "/" + name) else { return nil }
                return try? ResearchJSON.decoder.decode(AnalystMemo.self, from: data)
            }
            if !loaded.isEmpty { return loaded }
        }
        return AnalystMemoFixtures.memos
        #else
        return []
        #endif
    }

    static func desk() -> AnalystDesk {
        AnalystDesk(schemaVersion: "analyst-desk-v1", generatedAt: nil,
                    budget: .init(remainingUsd: nil, perAnalysisUsdEstimate: 6, canRun: true),
                    companies: memos.map(company), runs: [])
    }

    static func company(_ memo: AnalystMemo) -> AnalystDesk.Company {
        AnalystDesk.Company(ticker: memo.ticker, company: memo.company, cik: nil, label: memo.label, conviction: memo.conviction,
                            impliedAnnualReturn: memo.impliedAnnualReturn, requiredReturn: memo.requiredReturn,
                            sharePrice: memo.sharePrice, priceDate: memo.priceDate, writtenOn: memo.writtenOn,
                            summary: memo.reasons.first?.text, runsAgree: memo.runsAgree,
                            buyBelow: memo.buyBelow, pricedAboutRightAt: memo.pricedAboutRightAt, avoidAbove: memo.avoidAbove,
                            rank: memo.rank, rankedAmong: memo.rankedAmong, business: memo.business)
    }

    /// A transport over the sample memos. With `live` false, starting a run fails as a conflict;
    /// with `live` true a fake run advances one stage every 8 seconds.
    static func transport(live: Bool) -> OwnerAnalystTransport {
        OwnerAnalystTransport(
            desk: { desk() },
            memo: { ticker in memos.first { $0.ticker == ticker } },
            startRun: { ticker, cik in
                guard live else { throw OwnerQuestionError.conflict }
                await MainActor.run { Runs.shared.started[ticker] = .now }
                return AnalystRun(ticker: ticker, cik: cik, status: "queued", step: "Waiting for the reader", startedAt: nil,
                                  finishedAt: nil, costUsd: nil, error: nil)
            },
            run: { ticker in
                let started = await MainActor.run { Runs.shared.started[ticker] }
                guard let started else { return nil }
                let elapsed = Date.now.timeIntervalSince(started)
                let stage = min(Int(elapsed / 8) + 1, 4)
                let key = AnalystRun.stages[stage].key
                return AnalystRun(ticker: ticker, cik: nil, status: key, step: AnalystRun.stages[stage].title + "…", startedAt: nil,
                                  finishedAt: nil, costUsd: nil, error: nil)
            },
            chat: { turns, focus in
                try? await Task.sleep(for: .milliseconds(900))
                let question = turns.last?.text.lowercased() ?? ""
                let calls = desk().companies.sorted { ($0.gap ?? -9) > ($1.gap ?? -9) }
                if let match = calls.first(where: { question.contains($0.ticker.lowercased()) || question.contains($0.company.lowercased()) })
                    ?? focus.flatMap({ ticker in calls.first { $0.ticker == ticker } }) {
                    return AnalystChatReply(text: AnalystVoice.recap(match),
                                            actions: [.init(kind: "open_memo", ticker: match.ticker, cik: nil, label: "Open the \(match.company) memo")],
                                            suggestions: ["What would change your mind?", "What's the bear case?"], status: live ? nil : "offline")
                }
                return AnalystChatReply(text: AnalystVoice.overview(calls), actions: [],
                                        suggestions: ["Walk me through \(calls.first?.company ?? "your best idea")"], status: live ? nil : "offline")
            },
            trace: { ticker in
                #if DEBUG
                guard let dir = UserDefaults.standard.string(forKey: "kea.publishedDir"),
                      let data = FileManager.default.contents(atPath: dir + "/traces/" + ticker + ".json") else { return nil }
                return try? ResearchJSON.decoder.decode(AnalystTrace.self, from: data)
                #else
                return nil
                #endif
            },
            lenses: {
                #if DEBUG
                guard let dir = UserDefaults.standard.string(forKey: "kea.publishedDir"),
                      let data = FileManager.default.contents(atPath: dir + "/lenses.json") else { return nil }
                return try? ResearchJSON.decoder.decode(AnalystLenses.self, from: data)
                #else
                return nil
                #endif
            })
    }
}

/// The two pages of the Today tab.
struct TodayPageSwitch: View {
    @EnvironmentObject private var router: AppRouter
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            page("Today", .today)
            page("Updates", .updates)
        }
        .padding(4)
        .background(Palette.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Palette.canvas.opacity(0.96))
    }

    private func page(_ title: String, _ tab: AppTab) -> some View {
        let selected = router.tab == tab
        return Button {
            withAnimation(Motion.animation(Motion.select, reduceMotion: reduceMotion)) { router.tab = tab }
        } label: {
            Text(title)
                .font(.kea(.subheadline, weight: .semibold))
                .foregroundStyle(selected ? Palette.canvas : Palette.muted)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background {
                    if selected { Capsule().fill(Palette.ink).matchedGeometryEffect(id: "page", in: selection) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
