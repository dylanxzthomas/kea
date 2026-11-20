import Foundation

// Question store and answer validation with authored jobs only. No network, model or token.
// Uses the generated owner draft fixture as the exact version questions are asked about.

@MainActor private final class ControlledQuestions {
    var capabilityCalls = 0
    var capabilities: Result<OwnerAssistantCapabilities, Error> = .success(.init(schemaVersion: "assistant-capabilities-v1", questionsEnabled: true, maxQuestionCodePoints: 500))
    var submissions: [OwnerQuestionSubmission] = []
    var submitResults: [Result<(OwnerQuestionSubmission) -> OwnerQuestionJob, Error>] = []
    var polls: [String] = []
    var pollResults: [Result<OwnerQuestionJob, Error>] = []

    var transport: OwnerQuestionTransport {
        OwnerQuestionTransport(
            capabilities: { self.capabilityCalls += 1; return try self.capabilities.get() },
            submit: { submission in
                self.submissions.append(submission)
                guard !self.submitResults.isEmpty else { throw OwnerResearchError.offline }
                return try self.submitResults.removeFirst().get()(submission)
            },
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
        func settle() async { for _ in 0..<20 { await Task.yield() } }

        let source = draft.sources[0]
        let quote = String(source.excerpt.prefix(min(40, source.excerpt.count)))
        let jobID = "0f1e2d3c-4b5a-4968-8776-655443322110"
        let stamp = "2026-11-20T09:00:00Z"
        let cited = OwnerQuestionCitation(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: quote)
        func answer(_ outcome: OwnerQuestionAnswer.Outcome = .answered, citations: [OwnerQuestionCitation]? = nil, missing: [String] = []) -> OwnerQuestionAnswer {
            OwnerQuestionAnswer(outcome: outcome, paragraphs: outcome == .answered || citations != nil ? [.init(text: "Authored answer.", citations: citations ?? [cited])] : [],
                                missing: missing, model: "authored-model", generatedAt: stamp)
        }
        func job(_ state: OwnerQuestionJob.State, request: String, result: OwnerQuestionAnswer? = nil, error: OwnerQuestionJobError? = nil,
                 symbol: String? = nil, version: String? = nil, id: String = jobID) -> OwnerQuestionJob {
            OwnerQuestionJob(jobId: id, requestId: request, state: state, symbol: symbol ?? draft.company.symbol,
                             versionId: version ?? draft.versionId, createdAt: stamp, updatedAt: stamp, result: result, error: error)
        }

        // MARK: Question text
        check(OwnerQuestionValidator.question("  What drove margin?  ") == "What drove margin?", "Question is trimmed")
        check(OwnerQuestionValidator.question("") == nil && OwnerQuestionValidator.question(" \n ") == nil, "Empty question rejected")
        check(OwnerQuestionValidator.question(String(repeating: "a", count: 500)) != nil, "500 code points accepted")
        check(OwnerQuestionValidator.question(String(repeating: "a", count: 501)) == nil, "501 code points rejected")
        check(OwnerQuestionValidator.question(String(repeating: "🧾", count: 500)) != nil, "Limit counts code points, not UTF-16 units")
        check(OwnerQuestionValidator.question("e\u{0301}" + String(repeating: "a", count: 499)) == nil, "Combining marks count as code points")
        check(OwnerQuestionValidator.question("Line one\nline two") != nil, "Newline allowed")
        check(OwnerQuestionValidator.question("Bell\u{0007}") == nil, "Control character rejected")
        check(OwnerQuestionValidator.question(String(repeating: "a", count: 300), limit: 200) == nil, "Server limit lower than 500 applies")

        // MARK: Job and answer validation
        let request = "11111111-2222-4333-8444-555555555555"
        try OwnerQuestionValidator.validate(job(.queued, request: request), requestID: request, draft: draft); checks += 1
        try OwnerQuestionValidator.validate(job(.succeeded, request: request, result: answer()), requestID: request, draft: draft); checks += 1
        try OwnerQuestionValidator.validate(job(.succeeded, request: request, result: answer(.insufficientEvidence, missing: ["Segment margins are not in these excerpts."])), requestID: request, draft: draft); checks += 1
        try OwnerQuestionValidator.validate(job(.failed, request: request, error: .init(code: "timed_out", retryable: true)), requestID: request, draft: draft); checks += 1
        rejects("Another request's job") { try OwnerQuestionValidator.validate(job(.queued, request: "21111111-2222-4333-8444-555555555555"), requestID: request, draft: draft) }
        rejects("Another version's job") { try OwnerQuestionValidator.validate(job(.queued, request: request, version: "other-version"), requestID: request, draft: draft) }
        rejects("Another company's job") { try OwnerQuestionValidator.validate(job(.queued, request: request, symbol: "AAPL"), requestID: request, draft: draft) }
        rejects("Uppercase job id") { try OwnerQuestionValidator.validate(job(.queued, request: request, id: jobID.uppercased()), requestID: request, draft: draft) }
        rejects("Pending job with a result") { try OwnerQuestionValidator.validate(job(.running, request: request, result: answer()), requestID: request, draft: draft) }
        rejects("Succeeded job without a result") { try OwnerQuestionValidator.validate(job(.succeeded, request: request), requestID: request, draft: draft) }
        rejects("Failed job without an error") { try OwnerQuestionValidator.validate(job(.failed, request: request), requestID: request, draft: draft) }
        rejects("Answered with no paragraphs") {
            try OwnerQuestionValidator.validate(OwnerQuestionAnswer(outcome: .answered, paragraphs: [], missing: [], model: "m", generatedAt: stamp), draft: draft)
        }
        rejects("Insufficient evidence without saying what is missing") { try OwnerQuestionValidator.validate(answer(.insufficientEvidence), draft: draft) }
        rejects("Paragraph without citations") {
            try OwnerQuestionValidator.validate(OwnerQuestionAnswer(outcome: .answered, paragraphs: [.init(text: "Uncited.", citations: [])], missing: [], model: "m", generatedAt: stamp), draft: draft)
        }
        func unverifiable(_ citation: OwnerQuestionCitation, _ label: String) {
            do { try OwnerQuestionValidator.validate(answer(citations: [citation]), draft: draft); preconditionFailure(label) }
            catch { check(error as? OwnerQuestionError == .unverifiableAnswer, label) }
        }
        unverifiable(.init(evidenceId: "E-not-in-draft", sourceVersion: source.sourceVersion, quote: quote), "Citation of a source outside this draft")
        unverifiable(.init(evidenceId: source.id, sourceVersion: "other-source-version", quote: quote), "Citation of another source version")
        unverifiable(.init(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: quote + " invented continuation"), "Quote not in the excerpt")
        unverifiable(.init(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: ""), "Empty quote")
        let recased = quote.uppercased() == quote ? quote.lowercased() : quote.uppercased()
        if recased != quote { unverifiable(.init(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: recased), "Quote matching is case-exact") }

        // MARK: Closed decoding
        let wire = #"{"schema_version":"assistant-question-job-v1","job_id":"\#(jobID)","request_id":"\#(request)","kind":"question","state":"queued","symbol":"\#(draft.company.symbol)","version_id":"\#(draft.versionId)","created_at":"\#(stamp)","updated_at":"\#(stamp)","result":null,"error":null}"#
        check((try? ResearchJSON.decoder.decode(OwnerQuestionJob.self, from: Data(wire.utf8)))?.state == .queued, "Wire job decodes with null result and error")
        let extra = wire.replacingOccurrences(of: #""kind":"question""#, with: #""kind":"question","history":[]"#)
        check((try? ResearchJSON.decoder.decode(OwnerQuestionJob.self, from: Data(extra.utf8))) == nil, "Unknown job field rejected")
        let missingKey = wire.replacingOccurrences(of: #","updated_at":"\#(stamp)""#, with: "")
        check((try? ResearchJSON.decoder.decode(OwnerQuestionJob.self, from: Data(missingKey.utf8))) == nil, "Missing job field rejected")
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(OwnerQuestionSubmission(requestId: request, symbol: "NVDA", versionId: "v", question: "Q"))) as? [String: String]
        check(encoded == ["request_id": request, "symbol": "NVDA", "version_id": "v", "question": "Q"], "Submission encodes exactly four snake_case fields")

        // MARK: Store
        let controlled = ControlledQuestions()
        var slept = 0
        let store = OwnerQuestionStore(sleep: { _ in slept += 1; await Task.yield() }, pollDelays: [.seconds(1), .seconds(1), .seconds(1)])
        let session = UUID()
        let key = (draft.company.symbol, draft.versionId)
        check(!store.hasTransport(for: session) && store.availability == .unknown, "Nothing before adoption")
        store.adopt(sessionID: session, transport: controlled.transport)
        check(store.hasTransport(for: session) && controlled.capabilityCalls == 0, "Adopting a session reads nothing")
        store.setText("What drove the change?", symbol: key.0, versionID: key.1)
        check(store.submitBlock(symbol: key.0, versionID: key.1) == .unavailable, "No Ask before capabilities are read")
        store.submit(draft: draft); await settle()
        check(controlled.submissions.isEmpty, "Submit before capabilities sends nothing")

        store.prepare(); await settle()
        check(controlled.capabilityCalls == 1 && store.availability == .enabled(limit: 500), "Capabilities read once on explicit prepare")
        store.prepare(); await settle()
        check(controlled.capabilityCalls == 1, "Capabilities are not read again once known")

        // A submission that may not have arrived keeps its text and request id.
        store.submit(draft: draft); await settle()
        check(controlled.submissions.count == 1, "One submission")
        let first = controlled.submissions[0]
        check(OwnerQuestionValidator.lowercaseUUID(first.requestId) && first.question == "What drove the change?" && first.versionId == draft.versionId, "Submission carries a lowercase request id and the exact version")
        var turn = store.thread(key.0, key.1).turns[0]
        if case .notSent = turn.phase { checks += 1 } else { preconditionFailure("Transport failure leaves the question not sent") }
        check(store.thread(key.0, key.1).text.isEmpty && turn.question == "What drove the change?", "Question kept on the turn across the failure")
        store.submit(draft: draft); await settle()
        check(controlled.submissions.count == 1, "Ask with an empty field sends nothing")

        controlled.submitResults = [.success({ job(.queued, request: $0.requestId) })]
        controlled.pollResults = [.success(job(.running, request: first.requestId)),
                                  .success(job(.succeeded, request: first.requestId, result: answer()))]
        store.resend(turn.id, draft: draft); await settle()
        check(controlled.submissions.count == 2 && controlled.submissions[1] == first, "Resend reuses the same request id and body")
        await settle(); await settle()
        turn = store.thread(key.0, key.1).turns[0]
        check(turn.phase == .answered && turn.answer?.paragraphs.count == 1 && turn.jobID == jobID, "Polling reaches the verified answer")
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
        check(store.submitBlock(symbol: key.0, versionID: key.1) == .limitReached, "One question and one follow-up per version")
        let submissionsBefore = controlled.submissions.count
        controlled.pollResults = [.success(job(.running, request: second.requestId)), .success(job(.running, request: second.requestId)), .success(job(.running, request: second.requestId))]
        store.checkAgain(turn.id, draft: draft); await settle(); await settle(); await settle()
        check(controlled.submissions.count == submissionsBefore, "Check status never resubmits")
        check(store.thread(key.0, key.1).turns[1].phase == .stillPending, "Polling stops at its limit and waits for the person")

        // Rejected answers are not shown.
        let rejectStore = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [.seconds(1)])
        let rejecting = ControlledQuestions()
        rejectStore.adopt(sessionID: session, transport: rejecting.transport)
        rejectStore.prepare(); await settle()
        rejectStore.setText("Q", symbol: key.0, versionID: key.1)
        rejecting.submitResults = [.success({ job(.succeeded, request: $0.requestId, result: answer(citations: [.init(evidenceId: source.id, sourceVersion: source.sourceVersion, quote: "not in the excerpt at all ✗")])) })]
        rejectStore.submit(draft: draft); await settle()
        let rejected = rejectStore.thread(key.0, key.1).turns[0]
        if case .rejected = rejected.phase, rejected.answer == nil { checks += 1 } else { preconditionFailure("Unverifiable answer is rejected and not kept") }

        // A server-side failure that allows retry is asked again as a new request in place.
        let failing = ControlledQuestions()
        let failStore = OwnerQuestionStore(sleep: { _ in await Task.yield() }, pollDelays: [.seconds(1)])
        failStore.adopt(sessionID: session, transport: failing.transport)
        failStore.prepare(); await settle()
        failStore.setText("Q", symbol: key.0, versionID: key.1)
        failing.submitResults = [.success({ job(.failed, request: $0.requestId, error: .init(code: "model_unavailable", retryable: true)) }),
                                 .success({ job(.succeeded, request: $0.requestId, result: answer()) })]
        failStore.submit(draft: draft); await settle()
        let failed = failStore.thread(key.0, key.1).turns[0]
        if case .failed(_, retryable: true) = failed.phase { checks += 1 } else { preconditionFailure("Failed job shown as failed") }
        failStore.askAgain(failed.id, draft: draft); await settle()
        check(failing.submissions.count == 2 && failing.submissions[1].requestId != failing.submissions[0].requestId, "Ask again is a new request")
        check(failStore.thread(key.0, key.1).turns.count == 1 && failStore.thread(key.0, key.1).turns[0].phase == .answered, "Ask again replaces the failed turn")

        // Disabled capability: nothing can be sent.
        let disabled = ControlledQuestions()
        disabled.capabilities = .success(.init(schemaVersion: "assistant-capabilities-v1", questionsEnabled: false, maxQuestionCodePoints: 500))
        let disabledStore = OwnerQuestionStore()
        disabledStore.adopt(sessionID: session, transport: disabled.transport)
        disabledStore.prepare(); await settle()
        disabledStore.setText("Q", symbol: key.0, versionID: key.1)
        disabledStore.submit(draft: draft); await settle()
        check(disabledStore.availability == .disabled && disabled.submissions.isEmpty, "Disabled server: nothing sent")

        // A new session or disconnect clears everything and ignores late replies.
        let late = ControlledQuestions()
        var release: CheckedContinuation<Void, Never>?
        let lateStore = OwnerQuestionStore(sleep: { _ in await withCheckedContinuation { release = $0 } }, pollDelays: [.seconds(1)])
        lateStore.adopt(sessionID: session, transport: late.transport)
        lateStore.prepare(); await settle()
        lateStore.setText("Q", symbol: key.0, versionID: key.1)
        late.submitResults = [.success({ job(.queued, request: $0.requestId) })]
        late.pollResults = [.success(job(.succeeded, request: "unused", result: answer()))]
        lateStore.submit(draft: draft); await settle()
        lateStore.adopt(sessionID: UUID(), transport: nil)
        release?.resume(); await settle()
        check(lateStore.threads.isEmpty && lateStore.availability == .unknown && !lateStore.hasTransport(for: session), "Disconnect clears questions and answers")
        check(late.polls.isEmpty, "A cancelled poll does not read after disconnect")

        print("PASS: \(checks) question text/job/answer/store checks; authored data, no network or model.")
    }
}
