import Foundation

// Native contract + state check. Compiles the app's Foundation-only sources on the host and:
//  • decodes every contracts/fixtures/*.json through its {fixture_description, payload} wrapper
//    and runs the app's own v1 validator;
//  • verifies the Debug gallery's embedded fixture copies match the canonical files;
//  • exercises validator rejections, sample labeling, and local-state migration/quarantine.
// Makes no network requests. See tests/native/README.md for the command.

var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() { print("  ok  \(message)") } else { failures += 1; print("  FAIL \(message)") }
}

@main
struct NativeFixtureCheck {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        let fixtureDir = root.appendingPathComponent("contracts/fixtures")
        let names = try FileManager.default.contentsOfDirectory(atPath: fixtureDir.path).filter { $0.hasSuffix(".json") }.sorted()

        print("Contract fixtures (\(names.count))")
        check(!names.isEmpty, "fixtures present")
        var envelopes: [String: ResearchFixtureEnvelope] = [:]
        for name in names {
            let data = try Data(contentsOf: fixtureDir.appendingPathComponent(name))
            guard let envelope = try? ResearchJSON.decoder.decode(ResearchFixtureEnvelope.self, from: data) else {
                check(false, "\(name) decodes as a fixture envelope"); continue
            }
            envelopes[name] = envelope
            check(envelope.fixtureDescription.localizedCaseInsensitiveContains("synthetic"), "\(name) wrapper declares synthetic content")
            check((try? ResearchJSON.decoder.decode(ResearchFeedResponse.self, from: data)) == nil, "\(name) wrapper is not mistaken for a feed response")
            check((try? ResearchFeedValidator.validate(envelope.payload, requestedMode: envelope.payload.mode)) != nil, "\(name) payload passes the app validator for mode \(envelope.payload.mode.rawValue)")
            let other: FeedMode = envelope.payload.mode == .demo ? .live : .demo
            check((try? ResearchFeedValidator.validate(envelope.payload, requestedMode: other)) == nil, "\(name) rejected when requested as \(other.rawValue)")
        }
        if let demo = envelopes["demo_illustrative.json"]?.payload {
            check(demo.items.allSatisfy { $0.isDemo && $0.coverageValue == .illustrative }, "demo items are is_demo + illustrative")
        }
        if let empty = envelopes["live_empty_error.json"]?.payload {
            check(empty.items.isEmpty && !empty.warnings.isEmpty, "live empty-error keeps warnings with no substituted items")
        }
        if let meta = envelopes["live_metadata.json"]?.payload {
            check(meta.items.allSatisfy { $0.isMetadataOnly && !$0.isDemo && $0.bullCase.isEmpty && $0.bearCase.isEmpty }, "metadata-only items carry no interpretations")
            check(meta.items.allSatisfy { $0.filingURL?.host?.hasSuffix("sec.gov") == true }, "optional filing_url decodes as an official SEC https URL")
            check(meta.items.allSatisfy { $0.kindLabel == "Filing notice" }, "metadata-only filings present as Filing notice")
        }
        if let partial = envelopes["live_partial_errors.json"]?.payload {
            check(!partial.items.isEmpty && partial.warnings.count >= 2, "partial payload keeps both items and per-company warnings")
        }
        if let excerpt = envelopes["source_excerpt.json"]?.payload {
            check(excerpt.items.allSatisfy { $0.coverageValue == .sourceExcerpt && !$0.isDemo }, "source_excerpt payload decodes with its coverage")
        }
        let comparisonBrief = envelopes["reviewed_comparison.json"]!.payload.items[0]

        print("Embedded Debug gallery copies")
        let embedded = Dictionary(uniqueKeysWithValues: ContractFixture.all.map { ($0.name, $0.json) })
        check(Set(embedded.keys) == Set(names), "gallery embeds exactly the canonical fixture set")
        for name in names {
            let file = try String(contentsOf: fixtureDir.appendingPathComponent(name), encoding: .utf8)
            check(embedded[name] == file, "\(name) embedded byte-for-byte (regenerate with tests/native/embed_contract_fixtures.py if not)")
        }

        print("Validator rejections")
        guard var base = envelopes["source_excerpt.json"]?.payload else { check(false, "source_excerpt fixture available"); return finish() }
        func rejects(_ label: String, _ mutate: (inout ResearchBrief) -> Void) {
            var response = base
            mutate(&response.items[0])
            check((try? ResearchFeedValidator.validate(response, requestedMode: .live)) == nil, "rejects \(label)")
        }
        rejects("illustrative coverage on a live item") { $0.coverage = "illustrative" }
        rejects("a claim citing a missing evidence ID") { $0.facts[0].evidenceIds = ["E404"] }
        rejects("a plain-HTTP source URL") { $0.sources[0].url = "http://www.sec.gov/x" }
        rejects("a plain-HTTP filing_url") { $0.filingUrl = "http://www.sec.gov/x" }
        rejects("an interpretation labeled as fact") { $0.bullCase[0].type = "fact" }
        rejects("an unknown kind") { $0.kind = "rumor" }
        rejects("metadata-only coverage with arguments") { $0.coverage = "metadata_only" }
        base.items.append(base.items[0])
        check((try? ResearchFeedValidator.validate(base, requestedMode: .live)) == nil, "rejects duplicate brief IDs")
        check((try? ResearchAPI(address: "http://example.com")) == nil, "rejects remote plain-HTTP servers")
        check((try? ResearchAPI(address: "http://127.0.0.1:8787")) != nil, "allows loopback HTTP for local development")

        print("Fictional samples")
        let samples = ResearchSamples.feed(symbols: Set(ResearchCompany.initial.map(\.symbol)))
        check(samples.allSatisfy { $0.isDemo && $0.coverageValue == .illustrative }, "every sample is is_demo + illustrative")
        check(samples.allSatisfy { $0.summary.localizedCaseInsensitiveContains("fictional") }, "every sample summary says fictional")
        check(samples.allSatisfy { $0.sources.allSatisfy { $0.excerpt.hasPrefix("FICTIONAL") && $0.host?.hasSuffix(".invalid") == true } }, "sample evidence is labeled and points to no real host")
        check((try? ResearchFeedValidator.validate(ResearchFeedResponse(mode: .demo, generatedAt: "2026-11-18T12:00:00Z", items: samples, warnings: []), requestedMode: .demo)) != nil, "samples pass the demo validator")
        let margin = SampleCompanyProfile.metrics(.quarter).first { $0.id == "operating-margin" }!
        check(ResearchNumber.format(margin.current) == "17.0" && ResearchNumber.format(margin.prior) == "20.0", "sample margin computed in code: 20.0% → 17.0%")
        let revenue = SampleCompanyProfile.metrics(.quarter).first { $0.id == "revenue" }!
        check(revenue.change.map { ResearchNumber.format($0) } == "12.0", "sample revenue growth computed in code: 12.0%")

        print("Local state")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("research-native-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let files = ResearchFileStore(directory: temp)
        if case .missing = files.load(ResearchLocalState.self, from: "reading-state.json") { check(true, "missing state loads as missing") } else { check(false, "missing state loads as missing") }
        var comparisonState = ResearchLocalState()
        comparisonState.mode = .live
        comparisonState.saved = [SavedSnapshot(brief: comparisonBrief, savedAt: Date(timeIntervalSince1970: 1_795_000_000))]
        comparisonState.reads[comparisonBrief.id] = ReadRecord(firstOpenedAt: .distantPast, lastOpenedAt: .distantPast, anchor: "comparisons", viewedEvidence: [comparisonBrief.sources[0].id])
        let comparisonDirectory = temp.appendingPathComponent("comparison-reopen")
        try ResearchFileStore(directory: comparisonDirectory).save(comparisonState, to: "reading-state.json")
        if case .loaded(let reopened) = ResearchFileStore(directory: comparisonDirectory).load(ResearchLocalState.self, from: "reading-state.json") {
            check(reopened == comparisonState, "Reopened local file retains exact comparison/source version and reading anchor")
        } else { check(false, "Comparison local state reopens with validation") }

        // v1 format: bare briefs, default (camelCase) keys, no dates.
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let v1Brief = samples[0]
        let v1JSON: [String: Any] = [
            "symbols": ["NVDA"], "mode": "demo", "server": "http://127.0.0.1:8787",
            "saved": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(v1Brief))]
        ]
        try JSONSerialization.data(withJSONObject: v1JSON).write(to: files.url("reading-state.json"))
        if case .loaded(let migrated) = files.load(ResearchLocalState.self, from: "reading-state.json") {
            check(migrated.saved.count == 1 && migrated.saved[0].brief == v1Brief && migrated.saved[0].savedAt == nil, "v1 saved briefs migrate to snapshots without invented save dates")
            check(migrated.onboardingComplete && migrated.mode == .demo, "v1 user with a mode skips onboarding")
            try files.save(migrated, to: "reading-state.json")
            if case .loaded(let again) = files.load(ResearchLocalState.self, from: "reading-state.json") {
                check(again == migrated, "current-version state round-trips")
            } else { check(false, "current-version state round-trips") }
        } else { check(false, "v1 state migrates") }

        // A genuine pre-comparison v2 snapshot has no nested comparisons key.
        var v2Object = try JSONSerialization.jsonObject(with: ResearchFileStore.encoder.encode(comparisonState)) as! [String: Any]
        v2Object["version"] = 2
        var v2Saved = v2Object["saved"] as! [[String: Any]]
        var v2Brief = v2Saved[0]["brief"] as! [String: Any]
        v2Brief.removeValue(forKey: "comparisons")
        v2Saved[0]["brief"] = v2Brief
        v2Object["saved"] = v2Saved
        let upgradedV2 = try ResearchFileStore.decoder.decode(ResearchLocalState.self, from: JSONSerialization.data(withJSONObject: v2Object))
        check(upgradedV2.version == 3 && upgradedV2.saved[0].brief.comparisons.isEmpty, "Legacy v2 snapshots upgrade without inventing comparisons")

        // Restored disk data receives semantic validation too. Keep the entire
        // unreadable file for recovery; do not silently drop a bad snapshot or
        // display fictional cached content as connected research.
        func quarantines<T: Decodable>(_ type: T.Type, data: Data, folder: String, name: String) throws {
            let scoped = ResearchFileStore(directory: temp.appendingPathComponent(folder))
            try FileManager.default.createDirectory(at: scoped.directory, withIntermediateDirectories: true)
            try data.write(to: scoped.url(name))
            if case .unreadable(let preserved?) = scoped.load(type, from: name) {
                check((try? Data(contentsOf: preserved)) == data, "\(folder) rejected and preserved byte-for-byte")
            } else { check(false, "\(folder) is quarantined") }
        }
        var state = ResearchLocalState()
        var invalidComparison = comparisonState
        invalidComparison.saved[0].brief.comparisons[0].result = "99.00"
        try quarantines(ResearchLocalState.self, data: ResearchFileStore.encoder.encode(invalidComparison), folder: "invalid-saved-calculation", name: "reading-state.json")
        state.saved = [.init(brief: samples[0], savedAt: nil)]
        var stateObject = try JSONSerialization.jsonObject(with: ResearchFileStore.encoder.encode(state)) as! [String: Any]
        stateObject["version"] = 99
        try quarantines(ResearchLocalState.self, data: JSONSerialization.data(withJSONObject: stateObject), folder: "future-state", name: "reading-state.json")
        stateObject["version"] = 0
        try quarantines(ResearchLocalState.self, data: JSONSerialization.data(withJSONObject: stateObject), folder: "invalid-state-version", name: "reading-state.json")
        state.saved.append(state.saved[0])
        try quarantines(ResearchLocalState.self, data: ResearchFileStore.encoder.encode(state), folder: "duplicate-saved-id", name: "reading-state.json")
        state.saved.removeLast()
        state.saved[0].brief.facts[0].evidenceIds = ["MISSING"]
        try quarantines(ResearchLocalState.self, data: ResearchFileStore.encoder.encode(state), folder: "invalid-saved-source", name: "reading-state.json")

        let live = envelopes["source_excerpt.json"]!.payload
        var cache = ResearchFeedCache(server: "https://research.example.com", symbols: Array(Set(live.items.map(\.symbol))), response: live, fetchedAt: .now)
        check((try? ResearchFileStore.decoder.decode(ResearchFeedCache.self, from: ResearchFileStore.encoder.encode(cache))) != nil, "valid connected cache round-trips")
        cache.response = ResearchFeedResponse(mode: .demo, generatedAt: "2026-11-18T12:00:00Z", items: samples, warnings: [])
        try quarantines(ResearchFeedCache.self, data: ResearchFileStore.encoder.encode(cache), folder: "sample-connected-cache", name: "feed-cache.json")
        cache.response = live
        cache.response.items[0].facts[0].evidenceIds = ["MISSING"]
        try quarantines(ResearchFeedCache.self, data: ResearchFileStore.encoder.encode(cache), folder: "invalid-cache-source", name: "feed-cache.json")
        cache.response = live
        cache.symbols = ["UNRELATED"]
        try quarantines(ResearchFeedCache.self, data: ResearchFileStore.encoder.encode(cache), folder: "wrong-company-cache", name: "feed-cache.json")
        cache.symbols = Array(Set(live.items.map(\.symbol)))
        cache.server = "http://research.example.com"
        try quarantines(ResearchFeedCache.self, data: ResearchFileStore.encoder.encode(cache), folder: "insecure-cache-server", name: "feed-cache.json")

        let garbage = Data("{ not json".utf8)
        try garbage.write(to: files.url("reading-state.json"))
        if case .unreadable(let preserved?) = files.load(ResearchLocalState.self, from: "reading-state.json") {
            check((try? Data(contentsOf: preserved)) == garbage, "unreadable state is preserved byte-for-byte before any write")
            check(!FileManager.default.fileExists(atPath: files.url("reading-state.json").path), "unreadable file is moved aside, not overwritten")
        } else { check(false, "unreadable state is preserved") }

        finish()
    }

    static func finish() {
        print(failures == 0 ? "PASS: native fixture, validator, sample-label and local-state checks." : "FAILED: \(failures) check(s).")
        exit(failures == 0 ? 0 : 1)
    }
}
