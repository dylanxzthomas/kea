
// The reader's first view, against the repository's contract fixtures: which change leads,
// how the finding is labeled, the one source route beside it, and the counted evidence line.
// Selection only: the check also confirms nothing supplied is rewritten.
@main struct BriefReaderLeadCheck {
    static func main() throws {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        func items(_ name: String) throws -> [ResearchBrief] {
            let data = try Data(contentsOf: URL(fileURLWithPath: "contracts/fixtures/\(name).json"))
            let envelope = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            let payload = try JSONSerialization.data(withJSONObject: envelope["payload"]!)
            return try ResearchJSON.decoder.decode(ResearchFeedResponse.self, from: payload).items
        }
        typealias L = BriefReaderLead

        // Reviewed comparison: its exact supplied result leads; the summary is a cited source statement.
        let compared = try items("reviewed_comparison")[0]
        check(L.lead(compared) == .figure(compared.comparisons[0]), "comparison: first reviewed comparison leads")
        check(L.findingLabel(compared) == "Source statement", "comparison: summary quoting a fact is a source statement")
        let cited = compared.facts.filter { $0.text == compared.summary }.flatMap(\.evidenceIds)
        check(L.citedIDs(compared) == compared.sources.map(\.id).filter(cited.contains), "comparison: finding's citations in source order")
        check(L.firstSourceID(compared) == L.citedIDs(compared).first, "comparison: route opens the finding's first citation")
        check(L.kicker(compared) == "Earnings · NVDA", "comparison: kind and ticker")
        check(L.evidenceLine(compared) == "1 source statement · 1 source", "comparison: singular counts")

        // Source excerpt with a paraphrased summary: the finding leads and is labeled Summary.
        let excerpt = try items("source_excerpt")[0]
        check(L.lead(excerpt) == .finding, "excerpt without a comparison: the finding leads")
        check(L.findingLabel(excerpt) == "Summary", "paraphrased finding is labeled Summary, not a quotation")
        check(L.citedIDs(excerpt).isEmpty && L.firstSourceID(excerpt) == excerpt.sources.first?.id, "uncited finding: route opens the brief's first source")

        // Metadata-only filing notice: never a figure, even if a comparison were attached.
        var notice = try items("live_metadata")[0]
        check(L.lead(notice) == .finding, "metadata notice: finding leads")
        notice.comparisons = compared.comparisons
        check(L.lead(notice) == .finding, "metadata notice: a comparison never leads an unread document")
        check(L.kicker(notice) == "Filing notice · NVDA", "metadata notice: kind label")
        check(L.evidenceLine(notice) == "3 filing fields · 3 sources", "metadata notice: counted as filing fields")
        let fieldSummary = ResearchClaim(text: notice.summary, evidenceIds: [notice.sources[2].id, notice.sources[0].id], type: "fact")
        notice.facts.append(fieldSummary)
        check(L.findingLabel(notice) == "Filing field", "metadata notice: a quoted field is a filing field")
        check(L.citedIDs(notice) == [notice.sources[0].id, notice.sources[2].id], "citations follow the brief's source order, not citation order")

        // A cited ID with no source record is kept last, and still routes when it is the only one.
        var missing = excerpt
        missing.facts = [ResearchClaim(text: missing.summary, evidenceIds: ["zz-missing", missing.sources[0].id], type: "fact")]
        check(L.citedIDs(missing) == [missing.sources[0].id, "zz-missing"], "missing source record kept after listed sources")
        missing.facts = [ResearchClaim(text: missing.summary, evidenceIds: ["zz-missing"], type: "fact")]
        check(L.firstSourceID(missing) == "zz-missing", "only a missing record: the route still opens it (the sheet explains)")
        missing.sources = []
        missing.facts = []
        check(L.firstSourceID(missing) == nil && L.evidenceLine(missing) == nil, "no sources: no route and no evidence line")

        // Fictional sample: labeled as such everywhere the first view speaks.
        var sample = compared
        sample.isDemo = true
        check(L.kicker(sample) == "Fictional sample · NVDA", "sample: kicker says fictional")
        check(L.findingLabel(sample) == "Fictional finding", "sample: finding is fictional")
        check(L.evidenceLine(sample) == "1 fictional statement · 1 fictional source", "sample: counts are fictional")

        // Nothing supplied is rewritten; spoken results read their sign.
        check(compared.summary == (try items("reviewed_comparison")[0]).summary, "selection leaves the finding intact")
        check(L.spokenPercent("+12.00") == "plus 12.00 percent" && L.spokenPercent("-4.50") == "minus 4.50 percent"
              && L.spokenPercent("0.00") == "0.00 percent", "spoken sign")
        print("brief reader lead: \(passed) checks passed")
    }
}
