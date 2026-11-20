// The runner injects the production OwnerAnswerPresentation declaration verbatim.
// Authored sources match the reviewed table/prose lengths, not the real financial text.
@main struct OwnerQuestionUXCheck {
    static func main() throws {
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let base = try Data(contentsOf: input.appendingPathComponent("draft.json"))
        var value = try JSONSerialization.jsonObject(with: base) as! [String: Any]
        let template = (value["sources"] as! [[String: Any]])[0]
        let tablePrefix = "\nAUTHORED STATEMENTS\n(in millions; unaudited)\nThree Months Ended\tNine Months Ended\n2025\t2026\t2025\t2026\nAuthored metric\t1\t2\t3\t4\n"
        let table = tablePrefix + String(repeating: "x", count: 1196 - tablePrefix.count)
        let prosePrefix = "Authored management attribution, primarily and largely qualified: e\u{301}. "
        let prose = prosePrefix + String(repeating: "y", count: 332 - prosePrefix.unicodeScalars.count)
        let excerpts = [table, "Authored source with copying not permitted.", prose]
        var authoredSources: [[String: Any]] = []
        for (index, excerpt) in excerpts.enumerated() {
            var source = template
            let hash = String(repeating: String(index + 1), count: 64)
            source["id"] = "evidence:" + hash
            source["source_version"] = "sec-extraction:" + hash
            source["title"] = "Authored source \(index + 1)"
            source["excerpt"] = excerpt
            var permissions = source["permissions"] as! [String: Any]
            permissions["excerpt_display"] = index != 1
            source["permissions"] = permissions
            authoredSources.append(source)
        }
        value["sources"] = authoredSources
        let draft = try ResearchJSON.decoder.decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: value))
        let first = draft.sources[0], denied = draft.sources[1], third = draft.sources[2]
        func citation(_ source: OwnerDraftSource, quote: String? = nil, version: String? = nil) -> OwnerQuestionCitation {
            OwnerQuestionCitation(evidenceId: source.id, sourceVersion: version ?? source.sourceVersion, quote: quote ?? source.excerpt)
        }
        let provenance = OwnerAnswerProvenance(provider: "authored", model: "authored", startedAt: "2026-11-20T09:00:00Z",
            completedAt: "2026-11-20T09:00:01Z", inputTokens: 1, outputTokens: 1, measuredCostUsd: "0")
        func answer(_ status: OwnerQuestionAnswer.Status, version: String? = nil) -> OwnerQuestionAnswer {
            OwnerQuestionAnswer(symbol: draft.company.symbol, versionId: version ?? draft.versionId, question: "Authored question",
                answerStatus: status, facts: status == .answered ? [.init(text: third.excerpt, citations: [citation(third)])] : [],
                interpretations: status == .answered ? [.init(text: "The table may explain the authored contrast.",
                    citations: [citation(first), citation(third)], qualifier: "Possible interpretation, not a forecast.")] : [],
                limitations: ["Private authored test; not reviewed."], provenance: provenance)
        }
        let supported = answer(.answered)
        let routes = OwnerAnswerPresentation.sourceRoutes(supported, draft: draft)
        check(table.unicodeScalars.count == 1196 && prose.unicodeScalars.count == 332, "Authored quotations retain reviewed table/prose lengths")
        check(routes.map(\.source.id) == [first.id, third.id], "Answered source routes follow the draft's E-label order and exclude uncited sources")
        check(routes[0].quotes == [first.excerpt] && routes[1].quotes == [third.excerpt], "Duplicate supporting quotes are deduplicated without changing their text")
        // Three cited sources where the draft's E-label order differs from both citation order and
        // sorted id order: routes must follow the draft (E1, E2, E3), with each source's exact quotes.
        var reordered = value
        reordered["sources"] = Array(authoredSources.reversed())
        let relabeled = try ResearchJSON.decoder.decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: reordered))
        // E1, E2… are assigned in this source order (OwnerDraft.evidenceLabels).
        check(relabeled.sources.map(\.id) == [third.id, denied.id, first.id] && third.id > first.id,
              "Authored relabeled draft puts the highest opaque id first")
        let threeCited = OwnerQuestionAnswer(symbol: draft.company.symbol, versionId: draft.versionId, question: "Authored question",
            answerStatus: .answered, facts: [.init(text: first.excerpt, citations: [citation(first)])],
            interpretations: [.init(text: "The authored sources may differ.", citations: [citation(denied), citation(third), citation(first)],
                                    qualifier: "Possible interpretation, not a forecast.")],
            limitations: ["Private authored test; not reviewed."], provenance: provenance)
        check(threeCited.citedEvidenceIDs == [first.id, denied.id, third.id], "Authored citation order is E3, E2, E1 in the relabeled draft")
        let ordered = OwnerAnswerPresentation.sourceRoutes(threeCited, draft: relabeled)
        check(ordered.map(\.source.id) == [third.id, denied.id, first.id],
              "Cited-source list follows the draft's E1, E2, E3 order, not citation order or sorted opaque ids")
        check(ordered.map(\.quotes) == [[third.excerpt], [denied.excerpt], [first.excerpt]], "Each reordered source keeps exactly its own unchanged quotations")
        let insufficient = answer(.insufficientEvidence)
        let recovery = OwnerAnswerPresentation.sourceRoutes(insufficient, draft: draft)
        check(recovery.map(\.source.id) == draft.sources.map(\.id), "Empty insufficient result still offers every available excerpt")
        check(recovery.allSatisfy { $0.quotes.isEmpty } && insufficient.citedEvidenceIDs.isEmpty, "Recovery routes invent no answer citations or highlighted answer quotations")
        let foreign = answer(.answered, version: "research:" + String(repeating: "f", count: 64))
        check(!OwnerAnswerPresentation.matches(foreign, draft: draft) && OwnerAnswerPresentation.sourceRoutes(foreign, draft: draft).isEmpty,
              "An answer from another exact version cannot attach source routes to this brief")

        let copied = OwnerAnswerPresentation.copyPayload(citation(first), draft: draft, hasCurrentAccess: true)!
        check(Data(copied.prefix(table.count).utf8) == Data(table.utf8), "Table copy retains complete exact whitespace, headers, units and row cells")
        check(copied.contains("Source: " + first.title) && copied.contains(first.url) && copied.contains("Published: " + first.publishedAt) && copied.contains("Retrieved: " + first.retrievedAt),
              "Explicit copy retains recorded source attribution, original link and original clocks")
        check(copied.contains(first.id) && copied.contains(first.sourceVersion) && copied.hasSuffix(draft.versionId), "Copy binds evidence, source snapshot and exact research version")
        check(!copied.contains(draft.sources[1].excerpt) && !copied.contains(draft.sources[2].excerpt), "One quotation copy includes no sibling source body")
        check(OwnerAnswerPresentation.copyPayload(citation(first), draft: draft, hasCurrentAccess: false) == nil, "Expired/disconnected source access blocks copying, including a late menu action")
        check(OwnerAnswerPresentation.copyPayload(citation(denied), draft: draft, hasCurrentAccess: true) == nil, "Owner inspection does not grant excerpt-copy permission")
        check(OwnerAnswerPresentation.copyPayload(citation(first, quote: "invented"), draft: draft, hasCurrentAccess: true) == nil, "Unmatched generated prose cannot be copied as an exact source quotation")
        check(OwnerAnswerPresentation.copyPayload(citation(first, version: third.sourceVersion), draft: draft, hasCurrentAccess: true) == nil, "Wrong source snapshot cannot supply copy provenance")
        check(OwnerAnswerPresentation.copyPayload(citation(first, quote: ""), draft: draft, hasCurrentAccess: true) == nil, "Empty quote offers no copy action")
        let nfd = "e\u{301}"
        check(OwnerAnswerPresentation.copyPayload(citation(third, quote: nfd), draft: draft, hasCurrentAccess: true)?.hasPrefix(nfd) == true, "Exact decomposed Unicode quote remains unchanged")
        check(OwnerAnswerPresentation.copyPayload(citation(third, quote: "é"), draft: draft, hasCurrentAccess: true) == nil, "Canonical Unicode equality cannot substitute a different literal quote")

        // Optional explicit artifacts supplied by the integration owner. No directory scan,
        // defaults, network or credential acquisition; never embeds artifacts in this test.
        if CommandLine.arguments.count == 5 {
            let supportedJob = try ResearchJSON.decoder.decode(OwnerAssistantJob.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
            let unavailableJob = try ResearchJSON.decoder.decode(OwnerAssistantJob.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3])))
            let exactDraft = try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[4])))
            for job in [supportedJob, unavailableJob] {
                try OwnerQuestionValidator.validate(job, requestID: job.requestId, question: job.answer!.question, draft: exactDraft)
            }
            let supportedRoutes = OwnerAnswerPresentation.sourceRoutes(supportedJob.answer!, draft: exactDraft)
            check(supportedRoutes.count == 2 && Set(supportedRoutes.flatMap(\.quotes).map { $0.unicodeScalars.count }) == [1196, 332],
                  "Explicit reviewed result routes complete table and management passages with original context")
            let exactCitation = supportedJob.answer!.interpretations[0].citations[0]
            let actualCopy = OwnerAnswerPresentation.copyPayload(exactCitation, draft: exactDraft, hasCurrentAccess: true)
            let actualSource = exactDraft.sources.first { $0.id == exactCitation.evidenceId }!
            if actualSource.permissions.excerptDisplay {
                check(actualCopy?.hasPrefix(exactCitation.quote + "\n\nSource: ") == true && actualCopy?.hasSuffix(exactDraft.versionId) == true,
                      "Explicit reviewed table copy preserves exact quotation and bound source/version provenance")
            } else {
                check(actualCopy == nil, "Explicit reviewed source's no-excerpt-display grant blocks quotation copying")
            }
            let declined = unavailableJob.answer!
            let declinedRoutes = OwnerAnswerPresentation.sourceRoutes(declined, draft: exactDraft)
            check(declined.answerStatus == .insufficientEvidence && declined.facts.isEmpty && declined.interpretations.isEmpty && declinedRoutes.count == 3,
                  "Explicit unavailable result fabricates no answer and has three real source recovery routes")
            check(declinedRoutes.allSatisfy { $0.quotes.isEmpty }, "Unavailable source recovery carries no fabricated answer quotes")
        }
        print("PASS: \(checks) question presentation/source-recovery/exact-copy checks; no network, provider, clipboard mutation or UI gestures.")
    }
}
