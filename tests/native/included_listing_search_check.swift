
/// Included listing search (CLAUDE-127): the first Companies query no longer reads and verifies the bundled
/// listing directory on the main thread. The prepared matches must equal `IncludedReportedScreens.listings(matching:)`
/// for every query, never carry another query's result, and keep "still preparing" distinct from a verified empty result.
@main enum IncludedListingSearchCheck {
    /// Unlike `precondition`, prints its message in an optimized build.
    static func check(_ condition: Bool, _ message: @autoclosure () -> String = "", line: Int = #line) {
        guard !condition else { return }
        FileHandle.standardError.write(Data("Check failed at line \(line): \(message())\n".utf8))
        exit(1)
    }

    static func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }

    static let queries = ["A", "AS", "ASM", "ASML", "asml", "GOOG", "GOOGL", "Alphabet", "apple", "AAPL", "MSFT", "NVDA",
                          "Taiwan", "BRK", "semiconductor", "Q", "QQQ", "ZZZZZZQX", "Inc", "1"]

    @MainActor static func main() async {
        let clock = ContinuousClock()
        if CommandLine.arguments.contains("--before") {
            // The replaced behavior: the first search body called this synchronously, on the main thread.
            MainActor.preconditionIsolated()
            var first: [SECListing] = []
            let cold = clock.measure { first = IncludedReportedScreens.listings(matching: "ASML") }
            let warm = ms(clock.measure { for _ in 0..<200 { _ = IncludedReportedScreens.listings(matching: "ASML") } }) / 200
            check(first.first?.symbol == "ASML")
            print(String(format: "Before: first keystroke ran the directory read on the main thread: %.1f ms; later keystrokes %.3f ms.", ms(cold), warm))
            return
        }

        // MARK: Cold. The search body's phase check must not read the directory on the calling (main) thread.
        check(!IncludedListingSearch.isDirectoryReady)
        var coldPhase = IncludedListingSearch.Phase.ready([])
        let mainCost = clock.measure { coldPhase = IncludedListingSearch.phase(for: "ASML", prepared: nil) }
        check(coldPhase == .preparing, "a cold phase must be preparing, not an empty result")
        let stale = IncludedListingSearch.Prepared(query: "ASM", listings: [SECListing(symbol: "ASM", name: "Stale", cik: "0000000001", exchange: "NYSE")])
        check(IncludedListingSearch.phase(for: "ASML", prepared: stale) == .preparing, "another query's result was shown")
        check(!IncludedListingSearch.isDirectoryReady)

        // MARK: An invalid query never reads the directory, so preparing it must not mark the directory ready.
        for invalid in ["", "  ", " ASML", "\u{7}", String(repeating: "A", count: 97)] {
            let result = await IncludedListingSearch.prepare(invalid)
            check(result == .init(query: invalid, listings: []), "invalid query \(invalid.debugDescription) returned matches")
            check(!IncludedListingSearch.isDirectoryReady, "invalid query \(invalid.debugDescription) marked the directory ready")
            check(!IncludedListingSearch.needsPreparedResult(query: invalid, rendered: .preparing, prepared: nil))
        }
        check(IncludedListingSearch.phase(for: "ASML", prepared: nil) == .preparing, "still cold after invalid queries")

        // MARK: Warmup finishing between a preparing render and the query task must not leave the searching row.
        let rendered = IncludedListingSearch.phase(for: "ASML", prepared: nil)
        check(rendered == .preparing)
        let warmup = await clock.measure { await IncludedListingSearch.prepareDirectory() }
        check(IncludedListingSearch.isDirectoryReady, "warmup marks the directory ready")
        check(IncludedListingSearch.needsPreparedResult(query: "ASML", rendered: rendered, prepared: nil),
              "a preparing render must still store a result after the warmup finished, or the spinner stays")
        let stored = await IncludedListingSearch.prepare("ASML")
        let rerendered = IncludedListingSearch.phase(for: "ASML", prepared: stored)
        check(rerendered == .ready(IncludedReportedScreens.listings(matching: "ASML")) && rerendered != .preparing)
        check(!IncludedListingSearch.needsPreparedResult(query: "ASML", rendered: rerendered, prepared: stored), "settles after one result")
        check(!IncludedListingSearch.needsPreparedResult(query: "ASML", rendered: .ready([]), prepared: nil), "ready render needs nothing")
        check(!IncludedListingSearch.needsPreparedResult(query: "ASML", rendered: nil, prepared: nil))
        check(IncludedListingSearch.needsPreparedResult(query: "ASML", rendered: .preparing, prepared: .init(query: "ASM", listings: [])),
              "a result for another query doesn't satisfy this one")

        // MARK: Quick query changes: concurrent preparations each return their own query's matches.
        let firstReady = warmup
        let raced = await withTaskGroup(of: IncludedListingSearch.Prepared.self) { group in
            for query in ["A", "AS", "ASM", "ASML", "ZZZZZZQX"] { group.addTask { await IncludedListingSearch.prepare(query) } }
            var results: [IncludedListingSearch.Prepared] = []
            for await result in group { results.append(result) }
            return results
        }
        check(IncludedListingSearch.isDirectoryReady)
        for result in raced {
            check(result.listings == IncludedReportedScreens.listings(matching: result.query), "\(result.query) prepared matches")
        }
        check(Set(raced.map(\.query)) == ["A", "AS", "ASM", "ASML", "ZZZZZZQX"])

        // MARK: Ready. Same matches, order and identities as the replaced synchronous call, for every query.
        for query in queries {
            let expected = IncludedReportedScreens.listings(matching: query)
            check(IncludedListingSearch.phase(for: query, prepared: nil) == .ready(expected), "\(query) ready phase")
            let prepared = await IncludedListingSearch.prepare(query)
            check(prepared == .init(query: query, listings: expected), "\(query) prepared")
            check(IncludedListingSearch.phase(for: query, prepared: prepared) == .ready(expected))
            // A result kept for an earlier query is never shown for this one.
            let other = IncludedListingSearch.Prepared(query: query + "X", listings: stale.listings)
            check(IncludedListingSearch.phase(for: query, prepared: other) == .ready(expected), "\(query) stale result")
        }
        check(IncludedListingSearch.phase(for: "ZZZZZZQX", prepared: nil) == .ready([]), "verified empty result")
        check(IncludedListingSearch.phase(for: "  ", prepared: nil) == .ready([]), "invalid query stays empty")

        // MARK: Exact identity: the exact ticker leads with the bundled history listing; share classes stay apart.
        let asml = IncludedListedFinancialHistory.listings.first { $0.symbol == "ASML" }!
        guard case .ready(let asmlMatches) = IncludedListingSearch.phase(for: "ASML", prepared: nil) else { fatalError() }
        check(asmlMatches.first?.id == asml.id && asmlMatches.filter { $0.symbol == "ASML" }.count == 1, "exact ASML listing first: \(asmlMatches.map(\.id))")
        guard case .ready(let goog) = IncludedListingSearch.phase(for: "GOOG", prepared: nil) else { fatalError() }
        // The bundled directory has GOOGL only: a GOOG query finds it as a prefix match under its own class, never as GOOG.
        check(goog.contains { $0.symbol == "GOOGL" && $0.cik == "0001652044" } && !goog.contains { $0.symbol == "GOOG" }
                     && Set(goog.map(\.id)).count == goog.count, "GOOG query relabeled or duplicated a share class: \(goog.map(\.id))")
        check(asmlMatches.allSatisfy(\.valid))

        // MARK: Timing on the same input.
        let warmPhase = ms(clock.measure { for _ in 0..<200 { _ = IncludedListingSearch.phase(for: "ASML", prepared: nil) } }) / 200
        print(String(format: "After: first keystroke main-thread phase check %.4f ms; directory warmup off the main thread in %.1f ms; later keystrokes %.3f ms.",
                     ms(mainCost), ms(firstReady), warmPhase))
        print("Included listing search matched IncludedReportedScreens.listings(matching:) for \(queries.count) queries and \(raced.count) concurrent queries; invalid queries kept the directory unread and a preparing render settled after warmup.")
    }
}
