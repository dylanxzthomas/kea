import Foundation

// Pure Foundation checks against actual app validators. No URLSession request,
// persistence/store mutation, live source, model call or simulator is involved.
@main
struct ReaderAPICheck {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        var count = 0
        func check(_ condition: Bool, _ label: String) {
            precondition(condition, label)
            count += 1
        }
        func accepted(_ response: ResearchFeedResponse, requestedSymbols: Set<String>? = nil) -> Bool {
            (try? ResearchFeedValidator.validate(response, requestedMode: response.mode, requestedSymbols: requestedSymbols)) != nil
        }
        func fixture(_ name: String) throws -> ResearchFeedResponse {
            let data = try Data(contentsOf: root.appendingPathComponent("contracts/fixtures/\(name).json"))
            return try ResearchJSON.decoder.decode(ResearchFixtureEnvelope.self, from: data).payload
        }
        let names = ["demo_illustrative", "live_metadata", "live_partial_errors", "live_empty_error", "source_excerpt", "reviewed_analysis", "reviewed_comparison"]
        for name in names { check(accepted(try fixture(name)), "Canonical v1 fixture \(name)") }

        let company = ResearchCompany(symbol: "NVDA", name: "NVIDIA", cik: "0001045810")
        check((try? ResearchCompanyValidator.validate([company])) != nil, "Valid directory")
        check((try? ResearchCompanyValidator.validate([])) != nil, "Empty directory remains schema-valid")
        check((try? ResearchCompanyValidator.validate([company, company])) == nil, "Duplicate native company IDs rejected")
        let shareClasses = [ResearchCompany(symbol: "GOOG", name: "Alphabet Class C", cik: "0001652044"),
                            ResearchCompany(symbol: "GOOGL", name: "Alphabet Class A", cik: "0001652044")]
        check((try? ResearchCompanyValidator.validate(shareClasses)) != nil, "Share classes may share CIK")
        for symbol in ["", "nvda", "NVDA\n", "1NVDA", "NVDA SPACE", "ABCDEFGHIJKLMNOP"] {
            var bad = company
            bad.symbol = symbol
            check((try? ResearchCompanyValidator.validate([bad])) == nil, "Malformed directory symbol rejected")
        }
        for cik in ["1045810", "000104581x", "0001045810\n", "０００１０４５８１０"] {
            var bad = company
            bad.cik = cik
            check((try? ResearchCompanyValidator.validate([bad])) == nil, "Malformed CIK rejected")
        }
        var blankName = company
        blankName.name = " \n"
        check((try? ResearchCompanyValidator.validate([blankName])) == nil, "Blank directory name rejected")
        check(ResearchCompanyValidator.validSymbol("BRK.B"), "Valid dotted ticker")

        let base = try fixture("source_excerpt")
        let comparisonResponse = try fixture("reviewed_comparison")
        check(base.items[0].comparisons.isEmpty, "Legacy responses acquire no invented comparisons")
        let comparison = comparisonResponse.items[0].comparisons[0]
        let comparisonEvidenceID = comparisonResponse.items[0].sources[0].id
        check(comparison.result == "12.00" && comparison.current.scaleLabel == "USD millions", "Exact result retains scale and currency")
        check(comparison.previous.citations[0].evidenceId == comparison.current.citations[0].evidenceId, "Both comparative periods may cite the same acquired table")
        check(comparisonEvidenceID.count == 73 && comparisonResponse.items[0].evidenceLabel(comparisonEvidenceID) == "E1", "Opaque durable evidence ID gets a short display label without changing identity")
        check(comparisonResponse.items[0].claims(citing: comparisonEvidenceID).contains { $0.section == "Financial comparison · Calculated" && $0.claim.text.contains("USD millions") }, "Calculated source backlinks retain periods and units")
        let savedComparison = try JSONDecoder().decode(ResearchBrief.self, from: JSONEncoder().encode(comparisonResponse.items[0]))
        check(savedComparison == comparisonResponse.items[0], "Local snapshot encoding retains every comparison field")
        func rejectedComparison(_ label: String, _ mutate: (inout ResearchBrief) -> Void) {
            var changed = comparisonResponse
            mutate(&changed.items[0])
            check(!accepted(changed), label)
        }
        rejectedComparison("Wrong arithmetic rejected") { $0.comparisons[0].result = "11.99" }
        rejectedComparison("Metadata cannot carry calculated company figures") { $0.coverage = "metadata_only" }
        rejectedComparison("Duplicate comparison identity rejected") { $0.comparisons.append($0.comparisons[0]) }
        rejectedComparison("More than three comparisons rejected") { brief in
            brief.comparisons = (0..<4).map { index in var item = comparison; item.id += "-\(index)"; return item }
        }
        rejectedComparison("Generic period change cannot be called YoY") { $0.comparisons[0].comparisonBasis = "period_over_period" }
        rejectedComparison("Unsupported formula rejected") { $0.comparisons[0].formula = "current / previous" }
        rejectedComparison("Unsupported rounding rejected") { $0.comparisons[0].rounding = "half_up" }
        rejectedComparison("Scale identity mismatch rejected") { $0.comparisons[0].current.scale = "1" }
        rejectedComparison("Currency identity mismatch rejected") { $0.comparisons[0].current.currency = "EUR" }
        rejectedComparison("Accounting basis mismatch rejected") { $0.comparisons[0].current.accountingBasis = "non-GAAP" }
        rejectedComparison("Fiscal labels must match for YoY") { $0.comparisons[0].current.fiscalPeriod = "Q4" }
        rejectedComparison("Guidance cannot masquerade as actual") { $0.comparisons[0].current.factKind = "guidance" }
        rejectedComparison("Missing source passage rejected") { $0.comparisons[0].current.citations[0].quote = "Absent from the source" }
        rejectedComparison("Typed value must occur in its supporting passage") { $0.comparisons[0].current.value = "113"; $0.comparisons[0].result = "13.00" }
        rejectedComparison("Cross-issuer source link rejected") { $0.sources[0].url = "https://www.sec.gov/Archives/edgar/data/789019/000119312526999991/fictional.htm" }
        rejectedComparison("Ticker cannot adopt another issuer's comparison") { $0.symbol = "MSFT" }
        rejectedComparison("Comparisons need original archive identity") { $0.sources[0].url = "https://data.sec.gov/api/xbrl/companyfacts/CIK0001045810.json" }
        rejectedComparison("Period cannot end after its source publication") { $0.sources[0].publishedAt = "2026-09-29" }
        rejectedComparison("Publication day uses UTC for timestamp offsets") { $0.sources[0].publishedAt = "2026-09-30T00:30:00+14:00" }
        rejectedComparison("Impossible calendar date rejected") { $0.comparisons[0].current.periodEnd = "2026-09-31" }
        rejectedComparison("Overlapping periods rejected") { $0.comparisons[0].previous.periodStart = "2026-07-01"; $0.comparisons[0].previous.periodEnd = "2026-09-30" }
        rejectedComparison("Nonadjacent years cannot be called YoY") { $0.comparisons[0].previous.periodStart = "2024-07-01"; $0.comparisons[0].previous.periodEnd = "2024-09-30" }
        rejectedComparison("Same fact identity cannot represent two periods") { $0.comparisons[0].current.id = $0.comparisons[0].previous.id }
        for invalid in ["NaN", "1e3", "-0", "00", "+112", "112.00000", "999999999999999", "-0.0000"] {
            rejectedComparison("Noncanonical or oversized decimal rejected") { $0.comparisons[0].current.value = invalid }
        }
        for invalid in ["-0.00", "12", "012.00", "12.000", "NaN"] {
            rejectedComparison("Noncanonical calculated result rejected") { $0.comparisons[0].result = invalid }
        }
        func withFigures(_ previous: String, _ current: String, _ result: String) -> ResearchFeedResponse {
            var response = comparisonResponse
            response.items[0].comparisons[0].previous.value = previous
            response.items[0].comparisons[0].current.value = current
            response.items[0].comparisons[0].result = result
            let text = "SYNTHETIC TEST TEXT: GAAP USD millions were \(previous) for July–September 2025 and \(current) for July–September 2026. Not an actual disclosure."
            response.items[0].sources[0].excerpt = text
            response.items[0].comparisons[0].previous.citations[0].quote = text
            response.items[0].comparisons[0].current.citations[0].quote = text
            return response
        }
        for (value, result) in [("100.005", "0.00"), ("100.015", "0.02"), ("99.995", "0.00"), ("99.985", "-0.02"), ("-12", "-112.00")] {
            check(accepted(withFigures("100", value, result)), "Decimal half-even result \(value) → \(result)")
        }
        for quote in ["SYNTHETIC values: previous １００; current １１２.", "SYNTHETIC values: previous ١٠٠; current ١١٢."] {
            var response = comparisonResponse
            response.items[0].sources[0].excerpt = quote
            response.items[0].comparisons[0].previous.citations[0].quote = quote
            response.items[0].comparisons[0].current.citations[0].quote = quote
            check(accepted(response), "Unicode decimal source tokens parse without rewriting the exact quotation")
            check(response.items[0].comparisons[0].current.citations[0].quote == quote, "Source token parsing preserves original quote text")
        }
        check(!accepted(withFigures("0", "112", "0.00")), "Zero baseline rejected")
        check(!accepted(withFigures("-100", "112", "-212.00")), "Negative baseline rejected")
        var countComparison = comparisonResponse
        countComparison.items[0].comparisons[0].previous.unit = "count"
        countComparison.items[0].comparisons[0].current.unit = "count"
        countComparison.items[0].comparisons[0].previous.currency = nil
        countComparison.items[0].comparisons[0].current.currency = nil
        check(accepted(countComparison), "Count comparison has explicit null currency")
        let countRoundtrip = try JSONDecoder().decode(ResearchBrief.self, from: JSONEncoder().encode(countComparison.items[0]))
        check(countRoundtrip == countComparison.items[0], "Count snapshot preserves required null currency")
        var unicodeIdentity = comparisonResponse
        unicodeIdentity.items[0].comparisons[0].previous.id = "fact:café"
        unicodeIdentity.items[0].comparisons[0].current.id = "fact:cafe\u{301}"
        check(accepted(unicodeIdentity), "Figure identities preserve distinct Unicode bytes without normalization")
        var comparisonObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(comparisonResponse.items[0])) as! [String: Any]
        for invalid: Any in [NSNull(), "comparison", ["wrong": true]] {
            comparisonObject["comparisons"] = invalid
            check((try? JSONDecoder().decode(ResearchBrief.self, from: JSONSerialization.data(withJSONObject: comparisonObject))) == nil, "Explicit null/incompatible comparison shape rejected")
        }
        comparisonObject.removeValue(forKey: "comparisons")
        let legacyComparison = try JSONDecoder().decode(ResearchBrief.self, from: JSONSerialization.data(withJSONObject: comparisonObject))
        check(legacyComparison.comparisons.isEmpty, "Legacy saved snapshot has empty comparisons")
        let interpretation = ResearchClaim(text: "Possible interpretation, not a forecast. This fictional disclosure could warrant examining costs.", evidenceIds: ["E1"], type: "interpretation")
        check(base.items[0].analysis.isEmpty, "Legacy wire payload has no invented analysis")
        var analysisResponse = base
        analysisResponse.items[0].analysis = [interpretation]
        check(accepted(analysisResponse), "Cited neutral analysis accepted without forced bull/bear stance")
        check(analysisResponse.items[0].claims(citing: "E1").contains { $0.section == "Our analysis" && $0.claim == interpretation }, "Analysis participates in source backlinks")
        let savedCopy = try JSONDecoder().decode(ResearchBrief.self, from: JSONEncoder().encode(analysisResponse.items[0]))
        check(savedCopy.analysis == [interpretation], "Saved snapshot retains exact analysis and qualifier")
        var serialized = try JSONSerialization.jsonObject(with: JSONEncoder().encode(base.items[0])) as! [String: Any]
        serialized.removeValue(forKey: "analysis")
        let legacySnapshot = try JSONDecoder().decode(ResearchBrief.self, from: JSONSerialization.data(withJSONObject: serialized))
        check(legacySnapshot.analysis.isEmpty, "Legacy saved snapshot remains empty rather than acquiring current analysis")
        for invalid: Any in [NSNull(), "not an array", ["unexpected": true]] {
            serialized["analysis"] = invalid
            let data = try JSONSerialization.data(withJSONObject: serialized)
            check((try? JSONDecoder().decode(ResearchBrief.self, from: data)) == nil, "Explicit null or incompatible analysis shape rejected")
        }
        func rejectedAnalysis(_ label: String, _ mutate: (inout ResearchBrief) -> Void) {
            var changed = analysisResponse
            mutate(&changed.items[0])
            check(!accepted(changed), label)
        }
        rejectedAnalysis("Analysis cannot masquerade as a source fact") { $0.analysis[0].type = "fact" }
        rejectedAnalysis("Analysis requires a known source") { $0.analysis[0].evidenceIds = ["MISSING"] }
        rejectedAnalysis("Analysis requires nonempty citations") { $0.analysis[0].evidenceIds = [] }
        rejectedAnalysis("Analysis rejects duplicate citations") { $0.analysis[0].evidenceIds = ["E1", "E1"] }
        rejectedAnalysis("Analysis rejects empty reasoning") { $0.analysis[0].text = " \n" }
        rejectedAnalysis("Analysis is limited to eight claims") { $0.analysis = Array(repeating: interpretation, count: 9) }
        rejectedAnalysis("Analysis text bound includes its qualifier") { $0.analysis[0].text = String(repeating: "x", count: 2_001) }
        rejectedAnalysis("Analysis bound counts Unicode scalars consistently with the server") { $0.analysis[0].text = String(repeating: "e\u{301}", count: 1_001) }
        rejectedAnalysis("Metadata-only coverage has no analysis") { $0.coverage = "metadata_only"; $0.bullCase = []; $0.bearCase = [] }
        func rejectedBrief(_ label: String, _ mutate: (inout ResearchBrief) -> Void) {
            var changed = base
            mutate(&changed.items[0])
            check(!accepted(changed), label)
        }
        rejectedBrief("Whitespace-only title rejected") { $0.title = " \n" }
        rejectedBrief("Blank company name rejected") { $0.companyName = "" }
        rejectedBrief("Blank summary rejected") { $0.summary = " " }
        rejectedBrief("Malformed brief symbol rejected") { $0.symbol = "nvda" }
        rejectedBrief("No sources rejected") { $0.sources = [] }
        rejectedBrief("Blank evidence ID rejected") { $0.sources[0].id = " " }
        rejectedBrief("Duplicate evidence IDs rejected") { $0.sources.append($0.sources[0]) }
        rejectedBrief("Blank source title rejected") { $0.sources[0].title = " " }
        rejectedBrief("Blank source excerpt rejected") { $0.sources[0].excerpt = "" }
        rejectedBrief("Empty claim text rejected") { $0.facts[0].text = "\n" }
        rejectedBrief("Duplicate claim citations rejected") { $0.facts[0].evidenceIds = ["E1", "E1"] }
        rejectedBrief("Empty watch item rejected") { $0.watchNext = [" "] }
        for url in ["https://user:pass@www.sec.gov/source", "https://user@issuer.example/source",
                    "https://www.sec.gov/source with spaces", "https://www.sec.gov/source\n", "https://issuer.example:0/source",
                    "https://issuer.example:65536/source", "http://issuer.example/source", "file:///source"] {
            rejectedBrief("Unsafe source URL rejected") { $0.sources[0].url = url }
        }
        var issuer = base
        issuer.items[0].sources[0].url = "https://investors.issuer.example:8443/release#financials"
        check(accepted(issuer), "General HTTPS issuer evidence and safe nonstandard port remain valid")
        var percentPath = base
        percentPath.items[0].sources[0].url = "https://investors.issuer.example/a%20release"
        check(accepted(percentPath), "Properly escaped source path remains valid")
        for url in ["https://sec.gov.attacker.invalid/source", "https://issuer.example/source", "https://www.sec.gov:444/source",
                    "https://user@www.sec.gov/source", "https://%77ww.sec.gov/source"] {
            rejectedBrief("Live filing URL requires exact official SEC authority") { $0.filingUrl = url }
        }
        check(accepted(base, requestedSymbols: ["NVDA"]), "Requested company accepted")
        check(!accepted(base, requestedSymbols: ["MSFT"]), "Unrequested company response rejected")

        for stamp in ["2026-02-30T20:00:00Z", "2026-11-18T24:00:00Z", "2026-11-18T20:00:60Z",
                      "2026-11-18T20:00:00", "2026-11-18T20:00:00+00:60", "2026-11-18T20:00:00+24:00",
                      "2026-11-18", "2026-11-18T20:00:00Z\n"] {
            var changed = base
            changed.generatedAt = stamp
            check(!accepted(changed), "Invalid generation timestamp rejected")
        }
        rejectedBrief("Date-only retrieval rejected") { $0.retrievedAt = "2026-11-18" }
        rejectedBrief("Invalid publication date rejected") { $0.publishedAt = "2026-02-29" }
        rejectedBrief("Invalid timestamp cannot fall back to its date prefix") { $0.publishedAt = "2026-11-01 invalid-suffix" }
        rejectedBrief("Publication after own retrieval rejected") { $0.publishedAt = "2026-11-19" }
        rejectedBrief("Source publication after source retrieval rejected") { $0.sources[0].publishedAt = "2026-11-19" }
        rejectedBrief("Retrieval after feed generation rejected") { $0.retrievedAt = "2026-11-18T21:00:00Z" }
        rejectedBrief("Source retrieval after feed generation rejected") { $0.sources[0].retrievedAt = "2026-11-18T21:00:00Z" }
        var offset = base
        offset.generatedAt = "2026-11-18T20:00:00Z"
        offset.items[0].retrievedAt = "2026-11-18T21:00:00+02:00"
        check(accepted(offset), "Ordering compares UTC instants, not timestamp strings")
        offset.items[0].retrievedAt = "2026-11-18T18:00:00-03:00"
        check(!accepted(offset), "Lexically earlier but actually later retrieval rejected")
        var fractional = base
        fractional.generatedAt = "2026-11-18T20:00:00.123456Z"
        check(accepted(fractional), "Fractional timestamps accepted")
        var leap = base
        leap.items[0].publishedAt = "2024-02-29"
        check(accepted(leap), "Real leap day accepted")
        var warnings = base
        warnings.warnings = [" "]
        check(!accepted(warnings), "Blank warning rejected")

        var demo = try fixture("demo_illustrative")
        demo.items[0].coverage = "source_excerpt"
        check(!accepted(demo), "Demo cannot claim acquired-source coverage")
        demo = try fixture("demo_illustrative")
        demo.items[0].title = "Alternate learning card"
        demo.items[0].summary = "An example educational passage without any required marketing keywords."
        check(accepted(demo), "Explicit demo flags do not require a title/summary keyword regex")

        for address in ["https://user:pass@example.com", "https://example.com:0", "https://example.com:65536", "https://example.com/a path"] {
            check((try? ResearchAPI(address: address)) == nil, "Unsafe configured server rejected")
        }
        check((try? ResearchAPI(address: "http://127.0.0.1:8787")) != nil, "Local development server remains valid")
        check((try? ResearchAPI(address: "https://research.example.com/api")) != nil, "Hosted HTTPS path prefix remains valid")
        print("PASS: \(count) offline native reader response-boundary checks.")
    }
}
