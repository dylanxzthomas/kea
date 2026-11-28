
/// Included peer suggestions (CLAUDE-128): the first entry into Compare no longer reads and hashes the bundled
/// directory on the main thread to derive suggestions. Prepared suggestions must equal the replaced derivation for
/// every bundled listing, keep peer rejection and exact identity, and never belong to another first stock.
@main enum IncludedPeerSuggestionsCheck {
    /// Unlike `precondition`, prints its message in an optimized build.
    static func check(_ condition: Bool, _ message: @autoclosure () -> String = "", line: Int = #line) {
        guard !condition else { return }
        FileHandle.standardError.write(Data("Check failed at line \(line): \(message())\n".utf8))
        exit(1)
    }

    static func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
    static func key(_ s: IncludedPeerSuggestions.Suggestions?) -> String? { s.map { $0.title + "|" + $0.listings.map(\.id).joined(separator: ",") } }
    static func key(_ phase: IncludedPeerSuggestions.Phase) -> String? {
        if case .ready(let s) = phase { return "ready:" + (key(s) ?? "none") }
        return nil
    }

    // Built from literals so the cold run doesn't touch the directory to find them.
    static let asml = SECListing(symbol: "ASML", name: "ASML Holding", cik: "0000937966", exchange: "Nasdaq")
    static let klac = SECListing(symbol: "KLAC", name: "KLA", cik: "0000319201", exchange: "Nasdaq")

    @MainActor static func main() async {
        let clock = ContinuousClock()
        if CommandLine.arguments.contains("--before") {
            // The replaced first entry: the empty-query body derived suggestions on the main thread, then the first
            // typed query matched in the body too.
            MainActor.preconditionIsolated()
            var suggestions: IncludedPeerSuggestions.Suggestions?
            let empty = clock.measure { suggestions = SECPeerComparison.suggestedPeers(for: asml, in: IncludedListedFinancialHistory.listings) }
            let typed = clock.measure { _ = IncludedReportedScreens.listings(matching: "AMAT") }
            check(suggestions != nil)
            print(String(format: "Before: Compare's empty peer search derived suggestions on the main thread in %.1f ms (cold directory); the first typed query then took %.3f ms.", ms(empty), ms(typed)))
            return
        }

        // MARK: Cold: the body's phase check must not read the directory, and never shows another stock's suggestions.
        check(!IncludedListingSearch.isDirectoryReady)
        var cold = IncludedPeerSuggestions.Phase.ready(nil)
        let mainCost = clock.measure { cold = IncludedPeerSuggestions.phase(for: asml, prepared: nil) }
        check(cold.isPreparing, "a cold entry must be preparing, not 'no suggestions'")
        let other = IncludedPeerSuggestions.Prepared(listing: klac, suggestions: (title: "Stale", listings: [klac]))
        check(IncludedPeerSuggestions.phase(for: asml, prepared: other).isPreparing, "another first stock's suggestions were shown")
        check(!IncludedListingSearch.isDirectoryReady)

        // MARK: Prepared off the main thread: same suggestions, and the directory is ready for the first typed query.
        var prepared: IncludedPeerSuggestions.Prepared?
        let preparation = await clock.measure { prepared = await IncludedPeerSuggestions.prepare(asml) }
        check(IncludedListingSearch.isDirectoryReady, "preparing suggestions warms the directory for typing")
        let expected = SECPeerComparison.suggestedPeers(for: asml, in: IncludedListedFinancialHistory.listings)
        check(expected != nil && prepared?.listing == asml && key(prepared?.suggestions) == key(expected), "ASML suggestions")
        check(key(IncludedPeerSuggestions.phase(for: asml, prepared: prepared)) == "ready:" + key(expected)!)
        check(IncludedListingSearch.phase(for: "AMAT", prepared: nil) == .ready(IncludedReportedScreens.listings(matching: "AMAT")),
              "the first typed query matches in place after entry")
        // ASML's suggestions never apply to KLAC.
        check(key(IncludedPeerSuggestions.phase(for: klac, prepared: prepared))
              == "ready:" + (key(SECPeerComparison.suggestedPeers(for: klac, in: IncludedListedFinancialHistory.listings)) ?? "none"))

        // MARK: Every bundled first stock: equal to the replaced derivation, with peer rejection and exact identity.
        var grouped = 0, ungrouped = 0
        for listing in IncludedListedFinancialHistory.listings {
            let direct = SECPeerComparison.suggestedPeers(for: listing, in: IncludedListedFinancialHistory.listings)
            check(key(IncludedPeerSuggestions.phase(for: listing, prepared: nil)) == "ready:" + (key(direct) ?? "none"), "\(listing.id) ready")
            let result = await IncludedPeerSuggestions.prepare(listing)
            check(result.listing == listing && key(result.suggestions) == key(direct), "\(listing.id) prepared")
            if let direct {
                grouped += 1
                check(direct.listings.allSatisfy { $0.id != listing.id && $0.cik != listing.cik
                    && SECPeerComparison.rejection(first: listing, candidate: $0) == nil
                    && IncludedListedFinancialHistory.listings.contains($0) }, "\(listing.id) suggested a rejected or unbundled peer")
            } else { ungrouped += 1 }
        }
        check(grouped >= 8 && ungrouped > 0, "grouped \(grouped), ungrouped \(ungrouped)")
        // Another venue of the same ticker and issuer gets no group: it isn't the bundled listing.
        let otherVenue = SECListing(symbol: asml.symbol, name: asml.name, cik: asml.cik, exchange: "NYSE")
        check(key(IncludedPeerSuggestions.phase(for: otherVenue, prepared: nil)) == "ready:none", "venue identity")

        // MARK: Timing.
        let warm = ms(clock.measure { for _ in 0..<200 { _ = IncludedPeerSuggestions.phase(for: asml, prepared: nil) } }) / 200
        print(String(format: "After: Compare's first empty-query render spent %.4f ms on the main thread; suggestions and the directory were prepared off the main thread in %.1f ms; later renders %.4f ms.", ms(mainCost), ms(preparation), warm))
        print("Included peer suggestions matched the replaced derivation for \(grouped + ungrouped) bundled first stocks (\(grouped) with a suggested group) and kept peer rejection and venue identity.")
    }
}
