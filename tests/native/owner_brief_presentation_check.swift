// Production presentation policy and reader geometry are injected verbatim by the runner.
// Authored data only; selection does not establish financial truth or source permission.
@main struct OwnerBriefPresentationCheck {
    @MainActor static func main() async throws {
        var checks = 0
        func check(_ condition: Bool, _ label: String) { precondition(condition, label); checks += 1 }
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: input.appendingPathComponent("draft.json"))) as! [String: Any]
        let original = raw["draft"] as! [String: Any]
        let originalClaim = (original["facts"] as! [[String: Any]])[0]
        let qualifier = "Possible interpretation, not a forecast."
        let explanation = "Gross profit may explain the authored operating-income contrast."
        let table = "AUTHORED STATEMENT\nUSD millions\nPrior\tCurrent\nAuthored amount\t1\t2\n" + String(repeating: "x", count: 1196)
        func draft(comparisons: Int = 0, texts: [String] = [], summary: String = table, questions: Bool = true) throws -> OwnerDraft {
            var object = raw
            let comparison = (raw["comparisons"] as! [[String: Any]])[0]
            object["comparisons"] = (0..<comparisons).map { index in
                var item = comparison; item["id"] = "authored-comparison-\(index)"; return item
            }
            var content = original
            content["summary"] = summary
            content["interpretations"] = texts.map { text in
                var claim = originalClaim; claim["text"] = text; claim["qualifier"] = qualifier; return claim
            }
            if !questions { content["questions"] = [] as [String] }
            object["draft"] = content
            return try ResearchJSON.decoder.decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let sourceOnly = try draft()
        check(OwnerBriefPresentation.heroContent(sourceOnly, summaryIsTable: true) == .sourceOverview,
              "Full source-only table becomes an honest overview, never a fabricated or truncated summary")
        check(OwnerBriefPresentation.askNearHeader(sourceOnly) && !OwnerBriefPresentation.interpretationLeads(sourceOnly),
              "Source-only drafts retain the early existing Ask entry and source-first section order")
        let prose = try draft(summary: "Unchanged authored source statement.")
        check(OwnerBriefPresentation.heroContent(prose, summaryIsTable: false) == .sourceStatement(prose.draft.summary),
              "Short prose source summary remains attributed source text, not AI interpretation")

        let interpreted = try draft(texts: [qualifier, explanation])
        let written = OwnerBriefPresentation.writtenInterpretations(interpreted)
        check(written.count == 1 && written[0].text == explanation && written[0].qualifier == qualifier,
              "Shared policy excludes label-only output and carries the actual written interpretation with its exact qualifier")
        check(OwnerBriefPresentation.heroContent(interpreted, summaryIsTable: true) == .interpretation(written[0]),
              "Written explanation leads the no-comparison hero instead of the table")
        check(OwnerBriefPresentation.interpretationLeads(interpreted) && !OwnerBriefPresentation.askNearHeader(interpreted),
              "Written explanation and source chips precede long facts; existing Ask stays at its later placement")
        let labelOnly = try draft(texts: ["  POSSIBLE INTERPRETATION, NOT A FORECAST!!!  "])
        check(OwnerBriefPresentation.writtenInterpretations(labelOnly).isEmpty && OwnerBriefPresentation.heroContent(labelOnly, summaryIsTable: true) == .sourceOverview,
              "Qualifier-only variation is not presented as a useful explanation")
        let compared = try draft(comparisons: 2, texts: [explanation])
        let order = OwnerBriefPresentation.sectionOrder(compared)
        check(Array(order.prefix(5)) == ["top", "comparisons", "comparison-1", "interpretation", "facts"],
              "Calculated comparisons stay first, followed by qualified explanation and exact facts")
        check(OwnerBriefPresentation.heroContent(compared, summaryIsTable: true) == .interpretation(compared.draft.interpretations[0]),
              "A comparison hero can carry the original interpretation after its unchanged lead figure")
        let comparedOnly = try draft(comparisons: 1)
        check(!OwnerBriefPresentation.askNearHeader(comparedOnly) && OwnerBriefPresentation.interpretationLeads(comparedOnly),
              "A no-interpretation comparison keeps figures first and its honest missing-interpretation notice")
        let noQuestions = try draft(texts: [explanation], questions: false)
        check(!OwnerBriefPresentation.sectionOrder(noQuestions).contains("questions"), "Absent stored questions create no checkpoint")

        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let before = try encoder.encode(interpreted)
        _ = OwnerBriefPresentation.heroContent(interpreted, summaryIsTable: true)
        _ = OwnerBriefPresentation.sectionOrder(interpreted)
        check(try encoder.encode(interpreted) == before, "Presentation selection rewrites no quote, source, qualifier, figure or version DTO")

        // Real layout helper with production policy order: old saved semantic IDs remain
        // restorable even when an explanation moves before a multi-screen source table.
        for fixture in [sourceOnly, interpreted, comparedOnly, compared, noQuestions] {
            let ordered = OwnerBriefPresentation.sectionOrder(fixture)
            check(Set(ordered).count == ordered.count && !ordered.contains("ask"), "Each semantic checkpoint appears once; connection-bound Ask is never a checkpoint")
            let layout = OwnerReaderLayout()
            layout.viewportTop = 44; layout.viewportBottom = 760
            var top: CGFloat = 0
            for id in ordered {
                layout.tops[id] = top
                top += id == "facts" ? 2400 : 260
                if id == "top", OwnerBriefPresentation.askNearHeader(fixture) { top += 260 }
            }
            layout.contentBottom = top + 1000
            for id in ordered {
                layout.contentTop = 44 - layout.tops[id]!
                check(layout.section(in: ordered) == id && layout.offset(of: id) == 0, "Saved \(id) restores to its measured section under this presentation order")
            }
            if OwnerBriefPresentation.askNearHeader(fixture) {
                layout.contentTop = 44 - 310
                check(layout.section(in: ordered) == "top", "Reading the untagged early Ask region remains in the top checkpoint")
            }
        }

        // First view (CLAUDE-114): the note's labels, counts and its one source route.
        typealias P = OwnerBriefPresentation
        let factQuotes = (originalClaim["citations"] as! [[String: Any]]).map { $0["quote"] as! String }
        let factSource = (originalClaim["citations"] as! [[String: Any]])[0]["evidence_id"] as! String
        func unique(_ values: [String]) -> [String] { var seen = Set<String>(); return values.filter { seen.insert($0).inserted } }
        check(P.kicker(sourceOnly) == "Private brief · NVDA" && P.originalPublication(sourceOnly) == sourceOnly.sources[0].publishedAt,
              "Kicker names the private brief and ticker; the date is the source's own publication, not generation")
        let overviewHero = P.heroContent(sourceOnly, summaryIsTable: true)
        check(P.findingLabel(overviewHero) == "Selected source brief" && P.overview(sourceOnly) == "1 acquired excerpt · source statements only",
              "A source-only table is described by count, never shortened into a summary")
        check(P.sourceRoute(sourceOnly, hero: overviewHero) == .init(evidenceID: sourceOnly.sources[0].id, quotes: unique(factQuotes)),
              "Without a cited finding, the route opens the first acquired excerpt focused on every quote this version takes from it")
        check(P.evidenceLine(sourceOnly) == "1 source statement · 1 acquired excerpt", "Evidence line counts statements and excerpts")

        let statementDraft = try draft(summary: originalClaim["text"] as! String)
        let statementHero = P.heroContent(statementDraft, summaryIsTable: false)
        check(P.findingLabel(statementHero) == "Source statement", "Prose summary is labeled a source statement, not AI text")
        check(P.sourceRoute(statementDraft, hero: statementHero) == .init(evidenceID: factSource, quotes: unique(factQuotes)),
              "A quoted statement routes to the citation of the fact it quotes")

        let interpretedHero = P.heroContent(interpreted, summaryIsTable: true)
        check(P.findingLabel(interpretedHero) == "Possible interpretation · AI-written · not reviewed",
              "Interpretation keeps the desk hero's AI-written, not reviewed label")
        if case .interpretation(let claim) = interpretedHero {
            let first = claim.citations[0].evidenceId
            check(P.sourceRoute(interpreted, hero: interpretedHero) == .init(evidenceID: first, quotes: unique(claim.citations.filter { $0.evidenceId == first }.map(\.quote))),
                  "An interpretation routes to its own first citation with exactly its quoted lines")
        } else { check(false, "interpretation hero expected") }
        check(!P.findingLabel(statementHero).contains("AI") && !P.findingLabel(overviewHero).contains("AI"),
              "Source labels never say AI; only the interpretation label does")

        let comparedSource = try draft(comparisons: 1)
        let comparedHero = P.heroContent(comparedSource, summaryIsTable: true)
        let comparison = comparedSource.comparisons[0]
        let figureCitations = comparison.current.citations + comparison.previous.citations
        check(P.sourceRoute(comparedSource, hero: comparedHero) == .init(evidenceID: figureCitations[0].evidenceId,
                                                                        quotes: unique(figureCitations.filter { $0.evidenceId == figureCitations[0].evidenceId }.map(\.quote))),
              "With no cited finding, a comparison's own cited figure is the route")
        check(P.evidenceLine(comparedSource) == "1 source statement · 1 calculated comparison · 1 acquired excerpt",
              "Calculated comparisons are counted apart from source statements")
        let firstViewBefore = try encoder.encode(compared)
        _ = P.sourceRoute(compared, hero: P.heroContent(compared, summaryIsTable: true)); _ = P.evidenceLine(compared); _ = P.overview(compared)
        check(try encoder.encode(compared) == firstViewBefore, "First-view selection rewrites nothing in the version")

        // Alias wrappers share the authored issuer's immutable version ID. The symbols exercise
        // the same routing shape as Alphabet's share classes, with no real Alphabet figures.
        func wrapper(_ file: String, symbol: String) throws -> OwnerDraft {
            let data = try Data(contentsOf: input.appendingPathComponent(file + ".json"))
            var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            var company = object["company"] as! [String: Any]
            company["symbol"] = symbol
            object["company"] = company
            return try ResearchJSON.decoder.decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let classA = try wrapper("draft", symbol: "GOOGL")
        let classC = try wrapper("draft", symbol: "GOOG")
        let expiringA = try wrapper("expiring-draft", symbol: "GOOGL")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("owner-reader-alias-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let directoryFixtures = [classA.company.researchCompany, classC.company.researchCompany]
        var requests: [String] = []
        var clock = Date().addingTimeInterval(5)
        let store = OwnerResearchStore(files: ResearchFileStore(directory: directory), now: { clock }, factory: { _, _ in
            OwnerResearchLoaders(companies: { directoryFixtures }, drafts: { _ in throw OwnerResearchError.offline }, draft: { symbol, version in
                requests.append("\(symbol)|\(version)")
                guard symbol == classC.company.symbol, version == classC.versionId else { throw OwnerResearchError.draftUnavailable }
                return classC
            })
        })
        func waitFor(_ predicate: () -> Bool) async throws {
            for _ in 0..<1000 { if predicate() { return }; try await Task.sleep(for: .milliseconds(1)) }
            preconditionFailure("Owner reader transition did not complete")
        }
        try store.save(classA)
        try store.setAnchor("facts", for: classA.versionId)
        try store.save(expiringA)
        let classARoute = OwnerDraftRouteIdentity(symbol: "GOOGL", versionID: classA.versionId, cik: classA.company.cik)
        let classCRoute = OwnerDraftRouteIdentity(symbol: "GOOG", versionID: classC.versionId, cik: classC.company.cik)
        let wrongIssuer = OwnerDraftRouteIdentity(symbol: "GOOGL", versionID: classA.versionId, cik: "0000000001")
        let exactSave = classARoute.savedSnapshot(in: store)
        check(store.availableDraft(exactSave?.draft) == classA && exactSave?.anchor == "facts", "Exact offline saved wrapper and reading position remain available")
        check(classCRoute.savedSnapshot(in: store) == nil && wrongIssuer.savedSnapshot(in: store) == nil,
              "A saved issuer version cannot satisfy another symbol or a different known issuer")
        let correctFiling = OwnerDraftRouteIdentity(symbol: "GOOGL", versionID: classA.versionId, cik: classA.company.cik,
                                                  eventID: classA.eventId)
        let differentFiling = OwnerDraftRouteIdentity(symbol: "GOOGL", versionID: classA.versionId, cik: classA.company.cik,
                                                    eventID: "sec:0001652044:0001652044-26-999990")
        check(correctFiling.savedSnapshot(in: store)?.anchor == "facts", "A filing route can reuse its own saved version")
        check(differentFiling.savedSnapshot(in: store) == nil && !differentFiling.matches(classA),
              "A filing route rejects both saved and loaded wrappers for another event, even when the version matches")
        classCRoute.loadIfNeeded(in: store, hasReadableDraft: false)
        check(store.detailPhase == .idle && requests.isEmpty, "A foreign local save is unavailable offline and starts no transport")

        try store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "c", count: 64))
        try await waitFor { store.isConnected }
        classARoute.loadIfNeeded(in: store, hasReadableDraft: false)
        check(store.detailPhase == .idle && requests.isEmpty, "The exact saved copy still avoids a connected read")
        classCRoute.loadIfNeeded(in: store, hasReadableDraft: false)
        classCRoute.loadIfNeeded(in: store, hasReadableDraft: false)
        try await waitFor { store.detailPhase == .loaded }
        check(requests == ["GOOG|\(classC.versionId)"] && store.selectedDraft == classC,
              "A readable other-alias save permits one authenticated read of the requested wrapper")
        check(classARoute.savedSnapshot(in: store)?.anchor == "facts" && classCRoute.savedSnapshot(in: store) == nil,
              "Opening the other wrapper keeps the original save and reading position")

        let expiry = expiringA.sources.compactMap { $0.permissions.expiresAt }.compactMap(ResearchDate.parse).min()!
        clock = expiry.addingTimeInterval(1)
        let expiredExact = OwnerDraftRouteIdentity(symbol: "GOOGL", versionID: expiringA.versionId, cik: expiringA.company.cik)
        let expiredOther = OwnerDraftRouteIdentity(symbol: "GOOG", versionID: expiringA.versionId, cik: expiringA.company.cik)
        check(expiredExact.savedSnapshot(in: store) != nil && store.availableSavedDraft(expiringA.versionId) == nil,
              "An expired exact local save remains preserved and its text is unavailable")
        expiredExact.loadIfNeeded(in: store, hasReadableDraft: false)
        check(store.detailPhase == .loaded, "The exact expired local copy does not start a replacement read")
        expiredOther.loadIfNeeded(in: store, hasReadableDraft: false)
        try await waitFor { if case .failed = store.detailPhase { return true }; return false }
        check(requests.last == "GOOG|\(expiringA.versionId)" && requests.count == 2 && store.selectedDraft == nil,
              "An expired other-alias save permits the exact authenticated lookup and honors its access refusal")
        print("PASS: \(checks) production brief selection, checkpoint and exact route cases with authored data.")
    }
}
