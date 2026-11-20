// Production presentation policy and reader geometry are injected verbatim by the runner.
// Authored data only; selection does not establish financial truth or source permission.
@main struct OwnerBriefPresentationCheck {
    static func main() throws {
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
        print("PASS: \(checks) production brief selection and reordered-checkpoint cases; authored data, no app/GUI/source/model calls.")
    }
}
