import Foundation

// Private assistant v1 on the native side, with authored records only: question text bounds,
// closed decoding, answer verification against the exact owner draft, the question store's
// lifecycle and the client's HTTP handling through an in-memory URLProtocol.
// No network, model, source or real token is used.

private final class AssistantOfflineHTTP: URLProtocol {
    static var responses: [(status: Int, body: Data)] = []
    static var captured: [(request: URLRequest, body: Data?)] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let read = stream.read(&buffer, maxLength: buffer.count); if read <= 0 { break }; data.append(buffer, count: read) }
            body = data
        }
        Self.captured.append((request, body))
        let next = Self.responses.isEmpty ? (status: 500, body: Data()) : Self.responses.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: next.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: next.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private final class ControlledAssistant {
    var capabilityCalls = 0
    var capabilities: Result<OwnerAssistantCapabilities, Error> = .success(.init(questionsEnabled: true, researchEnabled: false))
    var submissions: [OwnerQuestionSubmission] = []
    var submitResults: [Result<(OwnerQuestionSubmission) -> OwnerAssistantJob, Error>] = []
    var polls: [String] = []
    var pollResults: [Result<OwnerAssistantJob, Error>] = []

    var transport: OwnerAssistantTransport {
        OwnerAssistantTransport(
            capabilities: { self.capabilityCalls += 1; return try self.capabilities.get() },
            submitQuestion: { submission in
                self.submissions.append(submission)
                guard !self.submitResults.isEmpty else { throw OwnerResearchError.offline }
                return try self.submitResults.removeFirst().get()(submission)
            },
            submitResearch: { _ in throw OwnerResearchError.offline },
            job: { id in
                self.polls.append(id)
                guard !self.pollResults.isEmpty else { throw OwnerResearchError.offline }
                return try self.pollResults.removeFirst().get()
            })
    }
}

@main struct OwnerQuestionsCheck {
    @MainActor static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let draft = try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: input.appendingPathComponent("draft.json")))
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        func rejects(_ label: String, _ action: () throws -> Void) {
            do { try action(); preconditionFailure(label) } catch { checks += 1 }
        }
        func settle() async { for _ in 0..<30 { await Task.yield() } }

        let source = draft.sources[0]
        let quote = String(source.excerpt.prefix(min(40, source.excerpt.count)))
        let jobID = "0f1e2d3c-4b5a-4968-8776-655443322110"
        let stamp = "2026-11-20T09:00:00Z"
        let asked = "What drove the change?"
        let cited = OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: quote)
        let provenance = OwnerAnswerProvenance(provider: "authored", model: "authored-model", startedAt: stamp, completedAt: stamp,
                                               inputTokens: 10, outputTokens: 5, measuredCostUsd: "0.00010000")
        func answer(_ status: OwnerQuestionAnswer.Status = .answered, question: String = asked,
                    facts: [OwnerAnswerPoint]? = nil, interpretations: [OwnerAnswerPoint]? = nil,
                    limitations: [String] = ["Private, AI-written and not reviewed."]) -> OwnerQuestionAnswer {
            OwnerQuestionAnswer(symbol: draft.company.symbol, versionId: draft.versionId, question: question, answerStatus: status,
                                facts: facts ?? (status == .answered ? [.init(text: quote, citations: [cited])] : []),
                                interpretations: interpretations ?? [], limitations: limitations, provenance: provenance)
        }
        func job(_ state: OwnerAssistantJob.State, request: String, result: OwnerQuestionAnswer? = nil, error: OwnerJobError? = nil,
                 symbol: String? = nil, version: String? = nil, id: String = jobID, stamp time: String = stamp) -> OwnerAssistantJob {
            OwnerAssistantJob(jobId: id, requestId: request, kind: .question, state: state, symbol: symbol ?? draft.company.symbol,
                              versionId: version ?? draft.versionId, createdAt: time, updatedAt: time,
                              result: result.map(OwnerAssistantJob.Result.question), error: error)
        }

        // MARK: Question text
        check(OwnerQuestionValidator.question("  What drove margin?  ") == "What drove margin?", "Question is trimmed")
        check(OwnerQuestionValidator.question("") == nil && OwnerQuestionValidator.question(" \n ") == nil, "Blank question rejected")
        check(OwnerQuestionValidator.question(String(repeating: "a", count: 500)) != nil, "500 code points accepted")
        check(OwnerQuestionValidator.question(String(repeating: "a", count: 501)) == nil, "501 code points rejected")
        check(OwnerQuestionValidator.question(String(repeating: "🧾", count: 500)) != nil, "500 four-byte code points fit 2000 UTF-8 bytes")
        check(OwnerQuestionValidator.question("e\u{0301}" + String(repeating: "a", count: 499)) == nil, "Combining marks count as code points")
        check(OwnerQuestionValidator.question("Line one\nline two\twith tab") != nil, "Newline and tab allowed")
        check(OwnerQuestionValidator.question("Bell\u{0007}") == nil && OwnerQuestionValidator.question("CR\rLF") == nil, "Other control characters rejected")
        check(OwnerQuestionValidator.question(String(repeating: "a", count: 300), limit: 200) == nil, "A lower server limit applies")

        // MARK: Closed decoding
        let request = "11111111-2222-4333-8444-555555555555"
        let wire = #"{"schema_version":"assistant-job-v1","job_id":"\#(jobID)","request_id":"\#(request)","kind":"question","state":"queued","symbol":"\#(draft.company.symbol)","version_id":"\#(draft.versionId)","created_at":"\#(stamp)","updated_at":"\#(stamp)","result":null,"error":null}"#
        let decoded = try ResearchJSON.decoder.decode(OwnerAssistantJob.self, from: Data(wire.utf8))
        check(decoded.state == .queued && decoded.result == nil && decoded.error == nil, "Wire job decodes with null result and error")
        try OwnerQuestionValidator.validate(decoded, requestID: request, question: asked, draft: draft); checks += 1
        func undecodable(_ text: String, _ label: String) { check((try? ResearchJSON.decoder.decode(OwnerAssistantJob.self, from: Data(text.utf8))) == nil, label) }
        undecodable(wire.replacingOccurrences(of: #""kind":"question""#, with: #""kind":"question","history":[]"#), "Unknown job field rejected")
        undecodable(wire.replacingOccurrences(of: #","error":null"#, with: ""), "Absent error key rejected (must be null)")
        undecodable(wire.replacingOccurrences(of: #""kind":"question""#, with: #""kind":"chat""#), "Unknown kind rejected")
        undecodable(wire.replacingOccurrences(of: #""state":"queued""#, with: #""state":"cancelled""#), "Unknown state rejected")
        let answerWire = #"{"schema_version":"owner-answer-v1","symbol":"S","version_id":"V","question":"Q","answer_status":"answered","facts":[{"text":"x","citations":[{"evidence_id":"E","source_version":"v","quote":"x"}]}],"interpretations":[{"text":"y","citations":[{"evidence_id":"E","source_version":"v","quote":"x"}],"qualifier":"Possible interpretation, not a forecast."}],"limitations":["L"],"provenance":{"provider":"p","model":"m","started_at":"\#(stamp)","completed_at":"\#(stamp)","input_tokens":1,"output_tokens":1,"measured_cost_usd":"0.0001"}}"#
        let answerDecoded = try ResearchJSON.decoder.decode(OwnerQuestionAnswer.self, from: Data(answerWire.utf8))
        check(answerDecoded.facts[0].qualifier == nil && answerDecoded.interpretations[0].qualifier == OwnerQuestionValidator.qualifier, "Fact and interpretation shapes decode")
        check((try? ResearchJSON.decoder.decode(OwnerQuestionAnswer.self, from: Data(answerWire.replacingOccurrences(of: #""limitations":["L"],"#, with: #""limitations":["L"],"summary":"S","#).utf8))) == nil,
              "An uncited summary field is rejected")
        let researchWire = #"{"schema_version":"assistant-research-result-v1","version_id":"research:\#(String(repeating: "a", count: 64))","event_id":"e","previous_version_id":null,"change_kind":"initial_research","source_checked_at":"\#(stamp)"}"#
        check((try? ResearchJSON.decoder.decode(OwnerResearchJobResult.self, from: Data(researchWire.utf8)))?.changeKind == .initialResearch, "Research result decodes")
        let capabilityWire = #"{"schema_version":"assistant-capabilities-v1","questions_enabled":true,"research_enabled":false,"maximum_question_characters":500,"maximum_active_jobs":1}"#
        let capabilityDecoded = try ResearchJSON.decoder.decode(OwnerAssistantCapabilities.self, from: Data(capabilityWire.utf8))
        try OwnerQuestionValidator.capabilities(capabilityDecoded); checks += 1
        let encodedQuestion = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OwnerQuestionSubmission(requestId: request, symbol: "NVDA", versionId: "v", question: "Q"))) as? [String: String]
        check(encodedQuestion == ["request_id": request, "symbol": "NVDA", "version_id": "v", "question": "Q"], "Question submission is exactly four snake_case fields")
        let encodedResearch = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OwnerResearchSubmission(requestId: request, symbol: "NVDA", filingId: "f", previousVersionId: nil))) as? [String: Any]
        check(encodedResearch?.count == 4 && encodedResearch?["previous_version_id"] is NSNull, "Research submission sends previous_version_id as null")

        // MARK: Job and answer validation
        try OwnerQuestionValidator.validate(job(.succeeded, request: request, result: answer()), requestID: request, question: asked, draft: draft); checks += 1
        try OwnerQuestionValidator.validate(job(.succeeded, request: request, result: answer(.insufficientEvidence)), requestID: request, question: asked, draft: draft); checks += 1
        try OwnerQuestionValidator.validate(job(.succeeded, request: request, result: answer(facts: [], interpretations: [.init(text: "May reflect demand.", citations: [cited], qualifier: OwnerQuestionValidator.qualifier)])),
                                            requestID: request, question: asked, draft: draft); checks += 1
        try OwnerQuestionValidator.validate(job(.failed, request: request, error: .init(code: "interrupted", message: "The job was interrupted.")), requestID: request, question: asked, draft: draft); checks += 1
        func invalid(_ label: String, _ value: OwnerAssistantJob, question: String = asked) {
            rejects(label) { try OwnerQuestionValidator.validate(value, requestID: request, question: question, draft: draft) }
        }
        invalid("Another request's job", job(.queued, request: "21111111-2222-4333-8444-555555555555"))
        invalid("Another version's job", job(.queued, request: request, version: "research:" + String(repeating: "b", count: 64)))
        invalid("Another company's job", job(.queued, request: request, symbol: "AAPL"))
        invalid("Uppercase job id", job(.queued, request: request, id: jobID.uppercased()))
        invalid("Local-offset clock", job(.queued, request: request, stamp: "2026-11-20T01:00:00-08:00"))
        invalid("Pending job with a result", job(.running, request: request, result: answer()))
        invalid("Succeeded job without a result", job(.succeeded, request: request))
        invalid("Failed job without an error", job(.failed, request: request))
        invalid("Error code outside the static category form", job(.blocked, request: request, error: .init(code: "Traceback (most recent)", message: "x")))
        invalid("Answer to another question", job(.succeeded, request: request, result: answer(question: "Something else?")))
        invalid("Answered with no points", job(.succeeded, request: request, result: answer(facts: [])))
        invalid("Insufficient evidence with points", job(.succeeded, request: request, result: answer(.insufficientEvidence, facts: [.init(text: quote, citations: [cited])])))
        invalid("Insufficient evidence without its limitation", job(.succeeded, request: request, result: answer(.insufficientEvidence, limitations: [])))
        invalid("Four facts", job(.succeeded, request: request, result: answer(facts: Array(repeating: .init(text: quote, citations: [cited]), count: 4))))
        invalid("Fact text that is not its first quote", job(.succeeded, request: request, result: answer(facts: [.init(text: "Paraphrase.", citations: [cited])])))
        invalid("Fact with a qualifier", job(.succeeded, request: request, result: answer(facts: [.init(text: quote, citations: [cited], qualifier: OwnerQuestionValidator.qualifier)])))
        invalid("Interpretation without the literal qualifier", job(.succeeded, request: request, result: answer(interpretations: [.init(text: "May.", citations: [cited], qualifier: "Maybe.")])))
        invalid("Point with no citations", job(.succeeded, request: request, result: answer(interpretations: [.init(text: "May.", citations: [], qualifier: OwnerQuestionValidator.qualifier)])))
        invalid("Point with a repeated citation", job(.succeeded, request: request, result: answer(facts: [.init(text: quote, citations: [cited, cited])])))
        invalid("Interpretation over 1500 code points", job(.succeeded, request: request, result: answer(interpretations: [.init(text: String(repeating: "a", count: 1_501), citations: [cited], qualifier: OwnerQuestionValidator.qualifier)])))
        func unverifiable(_ citation: OwnerQuestionCitation, _ label: String) {
            do {
                try OwnerQuestionValidator.validate(job(.succeeded, request: request, result: answer(facts: [.init(text: citation.quote, citations: [citation])])),
                                                    requestID: request, question: asked, draft: draft)
                preconditionFailure(label)
            } catch { check(error as? OwnerQuestionError == .unverifiableAnswer, label) }
        }
        unverifiable(.init(evidenceId: "E-not-in-draft", sourceVersion: source.sourceVersion, quote: quote), "Citation of a source outside this draft")
        unverifiable(.init(evidenceId: source.id, sourceVersion: "other-source-version", quote: quote), "Citation of another source version")
        unverifiable(.init(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: quote + " invented continuation ✗"), "Quote not in the excerpt")
        let recased = quote.uppercased() == quote ? quote.lowercased() : quote.uppercased()
        if recased != quote { unverifiable(.init(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: recased), "Quote matching is case-exact") }

        // MARK: Backend receipt parity (authored resolved wire records)
        // Python emits str(Decimal(cost)), including exponent notation and signed
        // zero. Preserve its value bounds without rounding to Foundation Decimal.
        func backendReceipt(cost: String) throws -> OwnerQuestionAnswer {
            let value: [String: Any] = [
                "schema_version": "owner-answer-v1", "symbol": draft.company.symbol, "version_id": draft.versionId,
                "question": asked, "answer_status": "answered", "facts": [["text": quote, "citations": [[
                    "evidence_id": source.id, "source_version": source.sourceVersion, "quote": quote]]]],
                "interpretations": [], "limitations": ["Private, AI-written and not reviewed."],
                "provenance": ["provider": "authored", "model": "authored-model", "started_at": stamp, "completed_at": stamp,
                               "input_tokens": 10, "output_tokens": 5, "measured_cost_usd": cost]]
            return try ResearchJSON.decoder.decode(OwnerQuestionAnswer.self, from: JSONSerialization.data(withJSONObject: value))
        }
        for cost in ["1E-7", "0E-8", "-0E-8", "0.0000001", "1E-100", "1E+100", "10E-101", String(repeating: "1", count: 80)] {
            try OwnerQuestionValidator.validate(backendReceipt(cost: cost), question: asked, draft: draft); checks += 1
        }
        for cost in ["NaN", "Infinity", "-0.001", "1E-101", "1E101", "0.00E-99", "1E999999999999999999999", String(repeating: "1", count: 81)] {
            rejects("Invalid/nonfinite/overbound backend cost \(cost.prefix(20))") {
                try OwnerQuestionValidator.validate(backendReceipt(cost: cost), question: asked, draft: draft)
            }
        }

        // Keep the already-authored draft, changing only its selected source text
        // for isolated literal/cap checks. Existing source assertions remain present
        // in the Unicode case; no extra provider or external source is involved.
        let draftWire = try Data(contentsOf: input.appendingPathComponent("draft.json"))
        func sourceDraft(excerpt: String, id: String? = nil, version: String? = nil) throws -> OwnerDraft {
            var value = try JSONSerialization.jsonObject(with: draftWire) as! [String: Any]
            var sources = value["sources"] as! [[String: Any]]
            sources[0]["excerpt"] = excerpt
            if let id { sources[0]["id"] = id }
            if let version { sources[0]["source_version"] = version }
            value["sources"] = sources
            return try ResearchJSON.decoder.decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: value))
        }
        func resolvedAnswer(_ facts: [OwnerAnswerPoint], interpretations: [OwnerAnswerPoint] = [], question: String = asked) -> OwnerQuestionAnswer {
            OwnerQuestionAnswer(symbol: draft.company.symbol, versionId: draft.versionId, question: question,
                answerStatus: .answered, facts: facts, interpretations: interpretations,
                limitations: ["Private, AI-written and not reviewed."], provenance: provenance)
        }
        let nfd = String(repeating: "x", count: 300) + "Cafe\u{0301}.\n"
        let nfc = nfd.precomposedStringWithCanonicalMapping
        let prefix = source.excerpt + String(repeating: " ", count: max(0, 319 - source.excerpt.unicodeScalars.count)) + "\n"
        let unicodeDraft = try sourceDraft(excerpt: prefix + nfd + nfc + String(repeating: "t", count: 400))
        let nfdCite = OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: nfd)
        let nfcCite = OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: nfc)
        check(nfd == nfc && Data(nfd.utf8) != Data(nfc.utf8), "The regression exercises actual canonical-but-not-byte equality")
        try OwnerQuestionValidator.validate(resolvedAnswer([.init(text: nfd, citations: [nfdCite, nfcCite])]), question: asked, draft: unicodeDraft); checks += 1
        check(Set([nfdCite, nfcCite]).count == 2, "Distinct original NFC/NFD quotations remain distinct citations")
        rejects("Changing only fact text to NFC cannot relabel the original NFD quote") {
            try OwnerQuestionValidator.validate(resolvedAnswer([.init(text: nfc, citations: [nfdCite])]), question: asked, draft: unicodeDraft)
        }
        rejects("An echoed question must retain its actual code points") {
            try OwnerQuestionValidator.validate(resolvedAnswer([.init(text: quote, citations: [cited])], question: "Why Caf\u{00E9}?"),
                question: "Why Cafe\u{0301}?", draft: draft)
        }
        let unicodeID = "source:Cafe\u{0301}", unicodeVersion = "version:Cafe\u{0301}"
        let identityDraft = try sourceDraft(excerpt: nfd, id: unicodeID, version: unicodeVersion)
        for citation in [OwnerQuestionCitation(evidenceId: unicodeID.precomposedStringWithCanonicalMapping, sourceVersion: unicodeVersion, quote: nfd),
                         OwnerQuestionCitation(evidenceId: unicodeID, sourceVersion: unicodeVersion.precomposedStringWithCanonicalMapping, quote: nfd)] {
            rejects("Canonical Unicode equivalence cannot bind a different source identity") {
                try OwnerQuestionValidator.validate(resolvedAnswer([.init(text: nfd, citations: [citation])]), question: asked, draft: identityDraft)
            }
        }
        rejects("Duplicate exact source statements are not independent answer points") {
            try OwnerQuestionValidator.validate(resolvedAnswer([.init(text: quote, citations: [cited]), .init(text: quote, citations: [cited])]), question: asked, draft: draft)
        }

        // Combining marks make grapheme counts tiny; backend limits count code points.
        let overQuote = "e" + String(repeating: "\u{0301}", count: 2_000)
        let overCite = OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: overQuote)
        rejects("Each original quote is at most 2000 Unicode code points") {
            try OwnerQuestionValidator.validate(resolvedAnswer([.init(text: overQuote, citations: [overCite])]), question: asked, draft: sourceDraft(excerpt: overQuote))
        }
        let quotaQuotes = ["a", "b", "c"].map { $0 + String(repeating: "\u{0301}", count: 1_919) }
        let quotaCites = quotaQuotes.map { OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: $0) }
        for lastLength in [240, 241] {
            let last = "d" + String(repeating: "\u{0301}", count: lastLength - 1)
            let lastCite = OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: last)
            let candidate = resolvedAnswer([.init(text: quotaQuotes[0], citations: quotaCites), .init(text: last, citations: [lastCite])])
            let context = try sourceDraft(excerpt: quotaQuotes.joined() + last)
            if lastLength == 240 {
                try OwnerQuestionValidator.validate(candidate, question: asked, draft: context); checks += 1
            } else {
                rejects("6001 resolved code points cannot hide in a handful of graphemes") {
                    try OwnerQuestionValidator.validate(candidate, question: asked, draft: context)
                }
            }
        }

        for numeric in ["4", "９", "١", "²", "½", "Ⅳ", "四"] {
            rejects("Interpretation numeric policy includes Python numeric class \(numeric)") {
                try OwnerQuestionValidator.validate(resolvedAnswer([], interpretations: [.init(text: "This could reflect \(numeric) of demand.", citations: [cited], qualifier: OwnerQuestionValidator.qualifier)]), question: asked, draft: draft)
            }
        }
        for text in ["Demand rose.", "This mayhem persists.", "It could_have changed.", OwnerQuestionValidator.qualifier, "  POSSIBLE INTERPRETATION, NOT A FORECAST....  "] {
            rejects("Interpretation must be substantive and carry a standalone uncertainty word") {
                try OwnerQuestionValidator.validate(resolvedAnswer([], interpretations: [.init(text: text, citations: [cited], qualifier: OwnerQuestionValidator.qualifier)]), question: asked, draft: draft)
            }
        }
        for text in ["This may\u{0301} reflect demand.", "It mİght reflect demand.", "A poſſible explanation remains uncertain."] {
            try OwnerQuestionValidator.validate(resolvedAnswer([], interpretations: [.init(text: text, citations: [cited], qualifier: OwnerQuestionValidator.qualifier)]), question: asked, draft: draft); checks += 1
        }

        // Research jobs
        let previous = draft.versionId
        let newVersion = "research:" + String(repeating: "c", count: 64)
        func researchJob(_ state: OwnerAssistantJob.State, result: OwnerResearchJobResult? = nil, error: OwnerJobError? = nil, version: String? = previous) -> OwnerAssistantJob {
            OwnerAssistantJob(jobId: jobID, requestId: request, kind: .research, state: state, symbol: draft.company.symbol, versionId: version,
                              createdAt: stamp, updatedAt: stamp, result: result.map(OwnerAssistantJob.Result.research), error: error)
        }
        try OwnerQuestionValidator.validate(researchJob(.succeeded, result: .init(versionId: newVersion, eventId: "e", previousVersionId: previous, changeKind: .newFiling, sourceCheckedAt: stamp)),
                                            requestID: request, symbol: draft.company.symbol, previousVersionID: previous); checks += 1
        try OwnerQuestionValidator.validate(researchJob(.blocked, error: .init(code: "needs_source_selection", message: "This filing has no prepared source selection."), version: nil),
                                            requestID: request, symbol: draft.company.symbol, previousVersionID: nil); checks += 1
        rejects("Research result repointed to another previous version") {
            try OwnerQuestionValidator.validate(researchJob(.succeeded, result: .init(versionId: newVersion, eventId: "e", previousVersionId: nil, changeKind: .newFiling, sourceCheckedAt: stamp)),
                                                requestID: request, symbol: draft.company.symbol, previousVersionID: previous)
        }
        rejects("Research result with a malformed version id") {
            try OwnerQuestionValidator.validate(researchJob(.succeeded, result: .init(versionId: "latest", eventId: "e", previousVersionId: previous, changeKind: .newFiling, sourceCheckedAt: stamp)),
                                                requestID: request, symbol: draft.company.symbol, previousVersionID: previous)
        }
        rejects("A question job is not a research job") {
            try OwnerQuestionValidator.validate(job(.queued, request: request), requestID: request, symbol: draft.company.symbol, previousVersionID: previous)
        }

        // MARK: Store
        let controlled = ControlledAssistant()
        var slept = 0
        let store = OwnerQuestionStore(sleep: { _ in slept += 1; await Task.yield() }, pollDelays: [.seconds(1), .seconds(1), .seconds(1)])
        let session = UUID()
        let key = (draft.company.symbol, draft.versionId)
        check(!store.hasTransport(for: session) && store.availability == .unknown, "Nothing before adoption")
        store.adopt(sessionID: session, transport: controlled.transport)
        check(store.hasTransport(for: session) && controlled.capabilityCalls == 0, "Adopting a session reads nothing")
        store.setText(asked, symbol: key.0, versionID: key.1)
        check(store.submitBlock(symbol: key.0, versionID: key.1) == .unavailable, "No Ask before capabilities are read")
        store.submit(draft: draft); await settle()
        check(controlled.submissions.isEmpty, "Submit before capabilities sends nothing")

        store.prepare(); await settle()
        check(controlled.capabilityCalls == 1 && store.availability == .enabled(limit: 500), "Capabilities read once on explicit prepare")
        store.prepare(); await settle()
        check(controlled.capabilityCalls == 1, "Capabilities are not read again once known")

        store.submit(draft: draft); await settle()
        check(controlled.submissions.count == 1, "One submission")
        let first = controlled.submissions[0]
        check(OwnerQuestionValidator.lowercaseUUID(first.requestId) && first.question == asked && first.versionId == draft.versionId, "Submission carries a lowercase request id and the exact version")
        var turn = store.thread(key.0, key.1).turns[0]
        if case .notSent = turn.phase { checks += 1 } else { preconditionFailure("Transport failure leaves the question not sent") }
        check(store.thread(key.0, key.1).text.isEmpty && turn.question == asked, "Question kept on the turn across the failure")
        store.submit(draft: draft); await settle()
        check(controlled.submissions.count == 1, "Ask with an empty field sends nothing")

        controlled.submitResults = [.success({ job(.queued, request: $0.requestId) })]
        controlled.pollResults = [.success(job(.running, request: first.requestId)),
                                  .success(job(.succeeded, request: first.requestId, result: answer()))]
        store.resend(turn.id, draft: draft); await settle()
        check(controlled.submissions.count == 2 && controlled.submissions[1] == first, "Resend reuses the same request id and body")
        await settle(); await settle()
        turn = store.thread(key.0, key.1).turns[0]
        check(turn.phase == .answered && turn.answer?.facts.count == 1 && turn.jobID == jobID, "Polling reaches the verified answer")
        check(controlled.polls == [jobID, jobID] && slept >= 2, "Polled only its own job, after waiting")
        check(store.thread(key.0, key.1).turns.count == 1, "Resend did not add a turn")

        // Follow-up: a separate request with nothing from the first question.
        store.setText("And the prior year?", symbol: key.0, versionID: key.1)
        controlled.submitResults = [.success({ job(.running, request: $0.requestId) })]
        controlled.pollResults = []
        store.submit(draft: draft); await settle(); await settle()
        let second = controlled.submissions.last!
        check(second.requestId != first.requestId && second.question == "And the prior year?", "Follow-up is its own request with only its own text")
        turn = store.thread(key.0, key.1).turns[1]
        if case .lostContact = turn.phase { checks += 1 } else { preconditionFailure("Polling failure is lost contact, not failure") }
        check(store.submitBlock(symbol: key.0, versionID: key.1) == .busy, "Unknown delivery/status blocks another request even at the cycle limit")
        let unresolvedIDs = store.thread(key.0, key.1).turns.map(\.id)
        check(!store.startNewQuestion(symbol: key.0, versionID: key.1) && store.thread(key.0, key.1).turns.map(\.id) == unresolvedIDs,
              "New question cannot archive or forget a lost-contact request")
        let submissionsBefore = controlled.submissions.count
        controlled.pollResults = Array(repeating: .success(job(.running, request: second.requestId)), count: 3)
        store.checkAgain(turn.id, draft: draft); await settle(); await settle(); await settle()
        check(controlled.submissions.count == submissionsBefore, "Check status never resubmits")
        check(store.thread(key.0, key.1).turns[1].phase == .stillPending, "Polling stops at its limit and waits for the person")
        check(!store.startNewQuestion(symbol: key.0, versionID: key.1) && store.thread(key.0, key.1).turns.map(\.id) == unresolvedIDs,
              "Still-pending request identity is retained across attempted new question")

        // Rejected answers are not kept.
        let rejecting = ControlledAssistant()
        let rejectStore = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [.seconds(1)])
        rejectStore.adopt(sessionID: session, transport: rejecting.transport)
        rejectStore.prepare(); await settle()
        rejectStore.setText(asked, symbol: key.0, versionID: key.1)
        let bad = OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: "not in the excerpt at all ✗")
        rejecting.submitResults = [.success({ job(.succeeded, request: $0.requestId, result: answer(facts: [.init(text: bad.quote, citations: [bad])])) })]
        rejectStore.submit(draft: draft); await settle()
        let rejected = rejectStore.thread(key.0, key.1).turns[0]
        if case .rejected = rejected.phase, rejected.answer == nil { checks += 1 } else { preconditionFailure("Unverifiable answer is rejected and not kept") }
        rejectStore.askAgain(rejected.id, draft: draft); await settle()
        check(rejecting.submissions.count == 1, "A rejected answer is not asked again")

        // A failed job is never resubmitted on its own; Ask again is a new explicit request in place.
        let failing = ControlledAssistant()
        let failStore = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [.seconds(1)])
        failStore.adopt(sessionID: session, transport: failing.transport)
        failStore.prepare(); await settle()
        failStore.setText(asked, symbol: key.0, versionID: key.1)
        failing.submitResults = [.success({ job(.failed, request: $0.requestId, error: .init(code: "model_unavailable", message: "The model did not respond.")) }),
                                 .success({ job(.succeeded, request: $0.requestId, result: answer()) })]
        failStore.submit(draft: draft); await settle(); await settle()
        let failed = failStore.thread(key.0, key.1).turns[0]
        check(failed.phase == .failed("The model did not respond.") && failing.submissions.count == 1, "Failed job shows the server's message and is not resubmitted")
        failStore.askAgain(failed.id, draft: draft); await settle()
        check(failing.submissions.count == 2 && failing.submissions[1].requestId != failing.submissions[0].requestId, "Ask again is a new request")
        check(failStore.thread(key.0, key.1).turns.count == 1 && failStore.thread(key.0, key.1).turns[0].phase == .answered, "Ask again replaces the failed turn")
        check(failStore.thread(key.0, key.1).history.first?.id == failed.id, "Explicit retry preserves the known failed attempt in bounded history")

        let retryOrder = ControlledAssistant()
        var requestTime = Date(timeIntervalSince1970: 1_000)
        let retryOrderStore = OwnerQuestionStore(now: { requestTime }, sleep: { _ in await Task.yield() }, pollDelays: [])
        retryOrderStore.adopt(sessionID: session, transport: retryOrder.transport)
        retryOrderStore.prepare(); await settle()
        for state in [OwnerAssistantJob.State.failed, .succeeded] {
            retryOrderStore.setText(asked, symbol: key.0, versionID: key.1)
            retryOrder.submitResults = [.success({ job(state, request: $0.requestId, result: state == .succeeded ? answer() : nil,
                                                     error: state == .failed ? .init(code: "provider_failed", message: "The attempt failed.") : nil) })]
            retryOrderStore.submit(draft: draft); await settle(); requestTime.addTimeInterval(1)
        }
        let earlierFailure = retryOrderStore.thread(key.0, key.1).turns[0]
        let secondAnswer = retryOrderStore.thread(key.0, key.1).turns[1]
        retryOrder.submitResults = [.success({ job(.succeeded, request: $0.requestId, result: answer()) })]
        retryOrderStore.askAgain(earlierFailure.id, draft: draft); await settle()
        let latestRetry = retryOrderStore.thread(key.0, key.1).turns[0]
        check(retryOrderStore.startNewQuestion(symbol: key.0, versionID: key.1), "Known terminal retry can complete its current cycle")
        check(retryOrderStore.thread(key.0, key.1).history.map(\.id) == [earlierFailure.id, secondAnswer.id, latestRetry.id],
              "An earlier-position retry is retained in true request chronology, so bounded history keeps newest turns")

        // A new cycle is local navigation after verified terminal receipts only.
        let cycling = ControlledAssistant()
        let cycleStore = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [.seconds(1)])
        cycleStore.adopt(sessionID: session, transport: cycling.transport)
        cycleStore.prepare(); await settle()
        var completedIDs: [String] = []
        for index in 0..<12 {
            let question = "Authored independent question \(index)?"
            cycleStore.setText(question, symbol: key.0, versionID: key.1)
            cycling.submitResults = [.success({ job(.succeeded, request: $0.requestId, result: answer(question: $0.question)) })]
            cycleStore.submit(draft: draft); await settle()
            let current = cycleStore.thread(key.0, key.1)
            let latest = current.turns.last!
            completedIDs.append(latest.id)
            check(latest.phase == .answered && latest.answer?.question == question, "Each explicit Ask owns its answer and fresh identity")
            check(current.history.count + current.turns.filter { $0.phase.isKnownTerminal }.count <= OwnerQuestionStore.maxCompletedTurns,
                  "Total retained completed turns stay bounded, including current-cycle answers")
            if current.turns.count == 2 {
                let reads = (cycling.capabilityCalls, cycling.submissions.count, cycling.polls.count)
                check(cycleStore.canStartNewQuestion(symbol: key.0, versionID: key.1), "Two known terminal receipts enable New question")
                check(cycleStore.startNewQuestion(symbol: key.0, versionID: key.1), "Explicit local cycle reset succeeds")
                let archived = cycleStore.thread(key.0, key.1)
                check(archived.turns.isEmpty && archived.text.isEmpty && archived.history.map(\.id) == Array(completedIDs.suffix(8)),
                      "New question retains the latest eight completed identities and opens an empty field")
                check(archived.history.allSatisfy { $0.answer?.facts.first?.text == quote && $0.answer?.facts.first?.citations == [cited] },
                      "Archived answers keep exact original quotations and citation identity")
                check(cycling.capabilityCalls == reads.0 && cycling.submissions.count == reads.1 && cycling.polls.count == reads.2,
                      "New question reads/sends nothing and cannot cause a charge")
            }
        }
        check(Set(completedIDs).count == 12, "Only explicit Ask creates each independent new UUID")
        cycleStore.adopt(sessionID: UUID(), transport: nil)
        check(cycleStore.threads.isEmpty, "Disconnect clears completed session history too")

        // Blocked receipts are known terminal; unanswered uncertainty is not.
        let blocking = ControlledAssistant()
        let blockStore = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [])
        blockStore.adopt(sessionID: session, transport: blocking.transport)
        blockStore.prepare(); await settle()
        for _ in 0..<2 {
            blockStore.setText(asked, symbol: key.0, versionID: key.1)
            blocking.submitResults = [.success({ job(.blocked, request: $0.requestId, error: .init(code: "budget_exhausted", message: "The allowance is unavailable.")) })]
            blockStore.submit(draft: draft); await settle()
        }
        let blockedSubmissions = blocking.submissions.count
        check(blockStore.startNewQuestion(symbol: key.0, versionID: key.1) && blockStore.thread(key.0, key.1).history.count == 2,
              "Two verified blocked receipts allow a new question while retaining their outcomes")
        check(blocking.submissions.count == blockedSubmissions, "Resetting a blocked cycle does not resubmit it")
        for phase in [OwnerQuestionStore.Phase.sending, .queued, .running, .notSent("Unknown"), .lostContact("Unknown"), .stillPending, .rejected("Unverified")] {
            check(!phase.isKnownTerminal, "Uncertain phase is never eligible for archival/reset")
        }

        for outcome in ["notSent", "rejected", "lostContact", "stillPending"] {
            let uncertain = ControlledAssistant()
            let uncertainStore = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [.seconds(1)])
            uncertainStore.adopt(sessionID: session, transport: uncertain.transport)
            uncertainStore.prepare(); await settle()
            uncertainStore.setText(asked, symbol: key.0, versionID: key.1)
            uncertain.submitResults = [.success({ job(.succeeded, request: $0.requestId, result: answer()) })]
            uncertainStore.submit(draft: draft); await settle()
            uncertainStore.setText("Another authored question?", symbol: key.0, versionID: key.1)
            switch outcome {
            case "notSent": uncertain.submitResults = [.failure(OwnerResearchError.offline)]
            case "rejected": uncertain.submitResults = [.success({ job(.succeeded, request: $0.requestId, result: answer(question: $0.question, facts: [.init(text: bad.quote, citations: [bad])])) })]
            default:
                uncertain.submitResults = [.success({ submission in
                    if outcome == "stillPending" { uncertain.pollResults = [.success(job(.running, request: submission.requestId))] }
                    return job(.queued, request: submission.requestId)
                })]
            }
            uncertainStore.submit(draft: draft); await settle(); await settle()
            let original = uncertainStore.thread(key.0, key.1).turns
            check(original.count == 2 && !original[1].phase.isKnownTerminal, "Authored two-turn cycle ends in \(outcome) uncertainty")
            uncertainStore.setText("Different unsent text", symbol: key.0, versionID: key.1)
            let reads = (uncertain.submissions.count, uncertain.polls.count)
            check(!uncertainStore.startNewQuestion(symbol: key.0, versionID: key.1), "New question refuses \(outcome) reset")
            uncertainStore.submit(draft: draft); uncertainStore.askAgain(original[1].id, draft: draft)
            if outcome == "notSent" {
                uncertainStore.edit(original[1].id, symbol: key.0, versionID: key.1)
                check(uncertainStore.thread(key.0, key.1).text == original[1].question, "Use text later copies only, preserving possibly-admitted identity")
            }
            await settle()
            check(uncertainStore.thread(key.0, key.1).turns == original && uncertainStore.thread(key.0, key.1).history.isEmpty,
                  "Unresolved \(outcome) retains every original identity/body/status")
            check(uncertain.submissions.count == reads.0 && uncertain.polls.count == reads.1, "No new calls or retries from blocked \(outcome) actions")
            uncertainStore.adopt(sessionID: UUID(), transport: nil)
        }

        // Disabled or absent capability: nothing can be sent.
        let disabled = ControlledAssistant()
        disabled.capabilities = .success(.absent)
        let disabledStore = OwnerQuestionStore()
        disabledStore.adopt(sessionID: session, transport: disabled.transport)
        disabledStore.prepare(); await settle()
        disabledStore.setText(asked, symbol: key.0, versionID: key.1)
        disabledStore.submit(draft: draft); await settle()
        check(disabledStore.availability == .disabled && disabled.submissions.isEmpty, "Absent capability: nothing sent")

        // A read-only server can be configured while the same connection stays open.
        // An explicit capability GET restores Ask without discarding local research.
        disabled.capabilities = .success(.init(questionsEnabled: true, researchEnabled: false, maximumQuestionCharacters: 200))
        disabledStore.prepare(); await settle()
        check(disabled.capabilityCalls == 1 && disabledStore.availability == .disabled,
              "Reopening a disabled Ask sheet does not automatically read capabilities again")
        disabledStore.prepare(force: true); await settle()
        check(disabled.capabilityCalls == 2 && disabledStore.availability == .enabled(limit: 200),
              "Explicit availability check discovers enabled questions and the current server text limit")
        check(disabledStore.thread(key.0, key.1).text == asked && disabledStore.thread(key.0, key.1).turns.isEmpty && disabled.submissions.isEmpty && disabled.polls.isEmpty,
              "Availability recovery preserves composed text and creates no request identity, POST or job read")
        disabled.submitResults = [.success({ job(.succeeded, request: $0.requestId, result: answer()) })]
        disabledStore.submit(draft: draft); await settle()
        disabledStore.setText("A separate unresolved question?", symbol: key.0, versionID: key.1)
        disabledStore.submit(draft: draft); await settle()
        let questionsBeforeRecheck = disabledStore.threads
        check(questionsBeforeRecheck.values.first?.turns.first?.phase == .answered && questionsBeforeRecheck.values.first?.turns.last?.phase.isKnownTerminal == false,
              "Recovery fixture retains one exact answer and a possibly admitted unresolved request")
        let postsBeforeRecheck = disabled.submissions.count
        disabled.capabilities = .success(.absent)
        disabledStore.prepare(force: true); await settle()
        check(disabledStore.availability == .disabled && disabledStore.threads == questionsBeforeRecheck,
              "Disabling questions through a capability check preserves answered and unresolved request state")
        disabled.capabilities = .failure(OwnerResearchError.offline)
        disabledStore.prepare(force: true); await settle()
        if case .failed = disabledStore.availability { checks += 1 } else { preconditionFailure("Failed capability recheck must offer ordinary recovery") }
        check(disabledStore.threads == questionsBeforeRecheck && disabled.submissions.count == postsBeforeRecheck && disabled.polls.isEmpty,
              "A failed capability recheck neither drops uncertain identities nor resends questions")
        disabled.capabilities = .success(.init(questionsEnabled: true, researchEnabled: false))
        disabledStore.prepare(); await settle()
        check(disabledStore.availability == .enabled(limit: 500) && disabledStore.threads == questionsBeforeRecheck && disabledStore.submitBlock(symbol: key.0, versionID: key.1) == .busy,
              "A recovered capability still blocks new Ask until the original uncertain request is resolved")

        var heldCapability: CheckedContinuation<OwnerAssistantCapabilities, Error>?
        var heldCapabilityReads = 0, heldCapabilityWrites = 0
        let heldCapabilityTransport = OwnerAssistantTransport(capabilities: {
            heldCapabilityReads += 1
            return try await withCheckedThrowingContinuation { heldCapability = $0 }
        }, submitQuestion: { _ in heldCapabilityWrites += 1; throw OwnerResearchError.offline },
           submitResearch: { _ in heldCapabilityWrites += 1; throw OwnerResearchError.offline },
           job: { _ in heldCapabilityWrites += 1; throw OwnerResearchError.offline })
        let rechecking = OwnerQuestionStore()
        rechecking.adopt(sessionID: session, transport: heldCapabilityTransport)
        check(heldCapabilityReads == 0, "Adoption does not implicitly check question availability")
        rechecking.prepare(); await settle()
        heldCapability?.resume(returning: .absent); heldCapability = nil; await settle()
        rechecking.prepare(force: true); await settle()
        rechecking.prepare(force: true); rechecking.prepare(); await settle()
        check(heldCapabilityReads == 2 && rechecking.availability == .checking,
              "Repeated explicit taps and view preparation share one in-flight capability GET")
        let obsoleteCapability = heldCapability; heldCapability = nil
        let replacementCapabilities = ControlledAssistant()
        rechecking.adopt(sessionID: UUID(), transport: replacementCapabilities.transport)
        rechecking.setText("Keep this replacement session's text", symbol: key.0, versionID: key.1)
        rechecking.prepare(); await settle()
        obsoleteCapability?.resume(returning: .absent); await settle()
        check(rechecking.availability == .enabled(limit: 500) && rechecking.thread(key.0, key.1).text == "Keep this replacement session's text",
              "A cancelled old-session recheck cannot disable or mutate the replacement session")
        rechecking.adopt(sessionID: UUID(), transport: heldCapabilityTransport)
        rechecking.prepare(); await settle()
        let disconnectingCapability = heldCapability; heldCapability = nil
        rechecking.adopt(sessionID: UUID(), transport: nil)
        disconnectingCapability?.resume(returning: .init(questionsEnabled: true, researchEnabled: false)); await settle()
        check(rechecking.availability == .unknown && rechecking.threads.isEmpty && heldCapabilityWrites == 0,
              "Disconnect clears capability state and drops late enabled replies without any question or research request")

        // A new session or disconnect clears everything and ignores late replies.
        let late = ControlledAssistant()
        var release: CheckedContinuation<Void, Never>?
        let lateStore = OwnerQuestionStore(sleep: { _ in await withCheckedContinuation { release = $0 } }, pollDelays: [.seconds(1)])
        lateStore.adopt(sessionID: session, transport: late.transport)
        lateStore.prepare(); await settle()
        lateStore.setText(asked, symbol: key.0, versionID: key.1)
        late.submitResults = [.success({ job(.queued, request: $0.requestId) })]
        lateStore.submit(draft: draft); await settle()
        lateStore.adopt(sessionID: UUID(), transport: nil)
        release?.resume(); await settle()
        check(lateStore.threads.isEmpty && lateStore.availability == .unknown && !lateStore.hasTransport(for: session), "Disconnect clears questions and answers")
        check(late.polls.isEmpty, "A cancelled poll does not read after disconnect")

        // Slow but successful status reads must count toward the admission window.
        // Each modeled GET lasts fourteen seconds, within the real client's timeout.
        var monotonic = 0.0, statusStarts: [Double] = [], slowSleeps: [Double] = []
        var slowSubmission: OwnerQuestionSubmission?
        var slowPosts = 0, terminalAtSix = false, finishNext = false
        let slowTransport = OwnerAssistantTransport(capabilities: { .init(questionsEnabled: true, researchEnabled: false) },
            submitQuestion: { request in slowSubmission = request; slowPosts += 1; return job(.queued, request: request.requestId) },
            submitResearch: { _ in throw OwnerResearchError.offline }, job: { _ in
                statusStarts.append(monotonic); monotonic += 14
                let complete = finishNext || (terminalAtSix && statusStarts.count == 6)
                return job(complete ? .succeeded : .running, request: slowSubmission!.requestId, result: complete ? answer(question: slowSubmission!.question) : nil)
            })
        func slowStore() async -> OwnerQuestionStore {
            let value = OwnerQuestionStore(sleep: { delay in
                let pieces = delay.components
                let seconds = Double(pieces.seconds) + Double(pieces.attoseconds) / 1e18
                slowSleeps.append(seconds); monotonic += seconds; await Task.yield()
            }, monotonic: { monotonic })
            value.adopt(sessionID: UUID(), transport: slowTransport); value.prepare(); await settle(); return value
        }
        let bounded = await slowStore()
        bounded.setText(asked, symbol: key.0, versionID: key.1); bounded.submit(draft: draft); await settle(); await settle()
        let boundedTurn = bounded.thread(key.0, key.1).turns[0]
        check(statusStarts == [1, 16, 32, 48, 65, 82] && monotonic == 96 && slowSleeps.allSatisfy { $0 >= 1 },
              "Default question window starts no GET at/after ninety seconds, including successful slow transport time")
        check(boundedTurn.phase == .stillPending && boundedTurn.jobID == jobID && slowPosts == 1,
              "Window exhaustion preserves the exact pending request and job without resubmitting")
        finishNext = true
        bounded.checkAgain(boundedTurn.id, draft: draft); await settle(); await settle()
        check(bounded.thread(key.0, key.1).turns[0].phase == .answered && bounded.thread(key.0, key.1).turns[0].id == boundedTurn.id && slowPosts == 1 && statusStarts.last == 97,
              "Explicit status check gets a fresh read window for the same job and original request ID")

        monotonic = 0; statusStarts = []; slowSleeps = []; slowPosts = 0; finishNext = false; terminalAtSix = true
        let crossing = await slowStore()
        crossing.setText(asked, symbol: key.0, versionID: key.1); crossing.submit(draft: draft); await settle(); await settle()
        check(monotonic == 96 && crossing.thread(key.0, key.1).turns[0].phase == .answered && crossing.thread(key.0, key.1).turns[0].answer?.question == asked,
              "A valid terminal response begun before the deadline is accepted after crossing it")

        var jumpClock = 0.0, jumpReads = 0, jumpRequest: OwnerQuestionSubmission?
        let jumpTransport = OwnerAssistantTransport(capabilities: { .init(questionsEnabled: true, researchEnabled: false) },
            submitQuestion: { request in jumpRequest = request; return job(.queued, request: request.requestId) },
            submitResearch: { _ in throw OwnerResearchError.offline }, job: { _ in jumpReads += 1; return job(.running, request: jumpRequest!.requestId) })
        let suspended = OwnerQuestionStore(sleep: { _ in jumpClock += 100; await Task.yield() }, monotonic: { jumpClock })
        suspended.adopt(sessionID: UUID(), transport: jumpTransport); suspended.prepare(); await settle()
        suspended.setText(asked, symbol: key.0, versionID: key.1); suspended.submit(draft: draft); await settle()
        check(jumpReads == 0 && suspended.thread(key.0, key.1).turns[0].phase == .stillPending,
              "Suspension crossing the window does not admit a GET after the delayed wake")

        var heldStatus: CheckedContinuation<OwnerAssistantJob, Error>?, heldRequest: OwnerQuestionSubmission?
        let heldTransport = OwnerAssistantTransport(capabilities: { .init(questionsEnabled: true, researchEnabled: false) },
            submitQuestion: { request in heldRequest = request; return job(.queued, request: request.requestId) },
            submitResearch: { _ in throw OwnerResearchError.offline }, job: { _ in try await withCheckedThrowingContinuation { heldStatus = $0 } })
        let disconnecting = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [.seconds(1)])
        disconnecting.adopt(sessionID: UUID(), transport: heldTransport); disconnecting.prepare(); await settle()
        disconnecting.setText(asked, symbol: key.0, versionID: key.1); disconnecting.submit(draft: draft); await settle()
        check(heldStatus != nil, "Controlled status request is in flight before disconnect")
        disconnecting.adopt(sessionID: UUID(), transport: nil)
        heldStatus?.resume(returning: job(.succeeded, request: heldRequest!.requestId, result: answer())); await settle()
        check(disconnecting.threads.isEmpty && disconnecting.availability == .unknown,
              "A late valid terminal GET cannot restore an old disconnected session")

        // MARK: Client HTTP
        let token = String(repeating: "a", count: 64)
        let client = try OwnerResearchAPIClient(address: "http://127.0.0.1:8788", sessionToken: token,
                                                session: OwnerResearchTransport.makeSession(protocolClasses: [AssistantOfflineHTTP.self]))
        AssistantOfflineHTTP.responses = [(404, Data(#"{"error":"not_found"}"#.utf8))]
        check(try await client.assistantCapabilities() == .absent, "404 capabilities means read and source paths only")
        AssistantOfflineHTTP.responses = [(200, Data(capabilityWire.utf8))]
        check(try await client.assistantCapabilities().questionsEnabled, "Capabilities read")
        let capabilityRequest = AssistantOfflineHTTP.captured.last!.request
        check(capabilityRequest.httpMethod == "GET" && capabilityRequest.url?.path == "/assistant/v1/capabilities" && capabilityRequest.url?.query == nil,
              "Capabilities GET has no query")
        let submission = OwnerQuestionSubmission(requestId: request, symbol: draft.company.symbol, versionId: draft.versionId, question: asked)
        AssistantOfflineHTTP.responses = [(202, Data(wire.utf8))]
        let created = try await client.submitQuestion(submission)
        let post = AssistantOfflineHTTP.captured.last!
        check(created.jobId == jobID && post.request.httpMethod == "POST" && post.request.url?.path == "/assistant/v1/questions", "202 created returns the job")
        check(post.request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token && post.request.value(forHTTPHeaderField: "Content-Type") == "application/json",
              "Same bearer session, JSON body")
        check(post.request.url?.absoluteString.contains(token) == false && String(data: post.body ?? Data(), encoding: .utf8)?.contains(token) == false, "Token never in URL or body")
        let body = try JSONSerialization.jsonObject(with: post.body ?? Data()) as? [String: String]
        check(body == ["request_id": request, "symbol": draft.company.symbol, "version_id": draft.versionId, "question": asked], "Body is exactly the four fields")
        AssistantOfflineHTTP.responses = [(200, Data(wire.utf8))]
        check(try await client.submitQuestion(submission).jobId == jobID, "200 existing returns the same job")
        AssistantOfflineHTTP.responses = [(409, Data(#"{"error":"conflict"}"#.utf8))]
        do { _ = try await client.submitQuestion(submission); preconditionFailure("409 must fail") }
        catch { check(error as? OwnerQuestionError == .conflict, "409 is a conflict, not a retry") }
        AssistantOfflineHTTP.responses = [(404, Data())]
        do { _ = try await client.submitQuestion(submission); preconditionFailure("404 POST must fail") }
        catch { check(error as? OwnerQuestionError == .unavailable, "404 POST means the capability is absent") }
        AssistantOfflineHTTP.responses = [(401, Data())]
        do { _ = try await client.submitQuestion(submission); preconditionFailure("401 must fail") }
        catch { check(error as? OwnerResearchError == .authenticationRequired, "401 asks to reconnect") }
        let sent = AssistantOfflineHTTP.captured.count
        do { _ = try await client.submitQuestion(.init(requestId: "ABCDEF00-2222-4333-8444-555555555555", symbol: "NVDA", versionId: draft.versionId, question: asked)); preconditionFailure("Uppercase id must fail") }
        catch { check(AssistantOfflineHTTP.captured.count == sent, "An invalid submission is not sent") }
        do { _ = try await client.submitQuestion(.init(requestId: request, symbol: "NVDA", versionId: draft.versionId, question: String(repeating: "a", count: 501))); preconditionFailure("Long question must fail") }
        catch { check(AssistantOfflineHTTP.captured.count == sent, "An over-long question is not sent") }
        AssistantOfflineHTTP.responses = [(200, Data(wire.utf8))]
        _ = try await client.assistantJob(id: jobID)
        check(AssistantOfflineHTTP.captured.last!.request.url?.query == "job_id=\(jobID)", "Job status takes only job_id")
        do { _ = try await client.assistantJob(id: "../owner/v1/companies"); preconditionFailure("Bad job id must fail") }
        catch { check(AssistantOfflineHTTP.captured.count == sent + 1, "A malformed job id is not requested") }

        print("PASS: \(checks) assistant question/research/job/store/client checks; authored data, in-memory HTTP, no network or model.")
    }
}
