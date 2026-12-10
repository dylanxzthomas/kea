//
//  OwnerQuestionModels.swift
//  Kea
//
//  Wire models and validation for the owner server's private assistant API (`assistant/v1/capabilities`,
//  `assistant/v1/questions`, `assistant/v1/research`, `assistant/v1/jobs`): capabilities, question and
//  research submissions, job receipts, answers with citations, and `OwnerQuestionValidator`, which checks
//  that every answer belongs to the exact brief version asked about and quotes only that version's sources.
//  Used by OwnerQuestionStore and OwnerResearchJobStore.
//  Design: docs/design/analyst.md
//

import Foundation

// Wire records for the private assistant API v1 (docs/PRIVATE-ASSISTANT-API.md, Root c5a1460).
//
// Every record is decoded with a closed key set, like the owner records, so an unexpected or
// missing field is a failure rather than something silently ignored. The decoder in use
// converts snake_case keys, so Swift names here are camelCase. Nothing here is persisted.

private struct AssistantFieldKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private func assistantFields(_ decoder: Decoder, _ fields: Set<String>) throws {
    let keys = Set(try decoder.container(keyedBy: AssistantFieldKey.self).allKeys.map(\.stringValue))
    guard keys == fields else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A complete closed assistant record is required."))
    }
}

// MARK: - Capabilities

/// What the server's assistant allows (`assistant-capabilities-v1`): questions, research jobs, the
/// question length limit and how many jobs may run at once.
struct OwnerAssistantCapabilities: Decodable, Equatable {
    let schemaVersion: String
    let questionsEnabled: Bool
    let researchEnabled: Bool
    let maximumQuestionCharacters: Int
    let maximumActiveJobs: Int
    private enum CodingKeys: String, CodingKey { case schemaVersion, questionsEnabled, researchEnabled, maximumQuestionCharacters, maximumActiveJobs }
    init(from decoder: Decoder) throws {
        try assistantFields(decoder, ["schemaVersion", "questionsEnabled", "researchEnabled", "maximumQuestionCharacters", "maximumActiveJobs"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        questionsEnabled = try values.decode(Bool.self, forKey: .questionsEnabled)
        researchEnabled = try values.decode(Bool.self, forKey: .researchEnabled)
        maximumQuestionCharacters = try values.decode(Int.self, forKey: .maximumQuestionCharacters)
        maximumActiveJobs = try values.decode(Int.self, forKey: .maximumActiveJobs)
    }
    init(questionsEnabled: Bool, researchEnabled: Bool, maximumQuestionCharacters: Int = 500, maximumActiveJobs: Int = 1) {
        schemaVersion = "assistant-capabilities-v1"
        self.questionsEnabled = questionsEnabled; self.researchEnabled = researchEnabled
        self.maximumQuestionCharacters = maximumQuestionCharacters; self.maximumActiveJobs = maximumActiveJobs
    }
    /// What a server without the assistant capability (404) means: read and source paths only.
    static let absent = OwnerAssistantCapabilities(questionsEnabled: false, researchEnabled: false)
}

// MARK: - Submissions

/// One question about one exact version. The request id is chosen once per question and reused
/// for every retry of it, so a retry returns the same server job instead of starting another.
struct OwnerQuestionSubmission: Encodable, Equatable {
    let requestId: String
    let symbol: String
    let versionId: String
    let question: String
    private enum CodingKeys: String, CodingKey { case requestId = "request_id", symbol, versionId = "version_id", question }
}

/// One research job for one exact known filing.
struct OwnerResearchSubmission: Encodable, Equatable {
    let requestId: String
    let symbol: String
    let filingId: String
    let previousVersionId: String?
    private enum CodingKeys: String, CodingKey { case requestId = "request_id", symbol, filingId = "filing_id", previousVersionId = "previous_version_id" }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(requestId, forKey: .requestId)
        try values.encode(symbol, forKey: .symbol)
        try values.encode(filingId, forKey: .filingId)
        // Always present; null when there is no earlier version.
        try values.encode(previousVersionId, forKey: .previousVersionId)
    }
}

// MARK: - Question answer

/// One quote an answer relies on, tied to an evidence id and source version in the brief.
struct OwnerQuestionCitation: Decodable, Hashable {
    let evidenceId: String
    let sourceVersion: String
    let quote: String
    private enum CodingKeys: String, CodingKey { case evidenceId, sourceVersion, quote }
    init(from decoder: Decoder) throws {
        try assistantFields(decoder, ["evidenceId", "sourceVersion", "quote"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        evidenceId = try values.decode(String.self, forKey: .evidenceId)
        sourceVersion = try values.decode(String.self, forKey: .sourceVersion)
        quote = try values.decode(String.self, forKey: .quote)
    }
    init(evidenceId: String, sourceVersion: String, quote: String) {
        self.evidenceId = evidenceId; self.sourceVersion = sourceVersion; self.quote = quote
    }
    // Python source identities and strings compare code points, not Swift's
    // canonical Unicode equivalence. Preserve both legitimate NFC/NFD quotes.
    static func == (lhs: Self, rhs: Self) -> Bool {
        Data(lhs.evidenceId.utf8) == Data(rhs.evidenceId.utf8)
            && Data(lhs.sourceVersion.utf8) == Data(rhs.sourceVersion.utf8)
            && Data(lhs.quote.utf8) == Data(rhs.quote.utf8)
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(Data(evidenceId.utf8)); hasher.combine(Data(sourceVersion.utf8)); hasher.combine(Data(quote.utf8))
    }
}

/// A fact (no qualifier: its text is the first citation's exact quote) or an interpretation
/// (with the fixed qualifier).
struct OwnerAnswerPoint: Decodable, Hashable {
    let text: String
    let citations: [OwnerQuestionCitation]
    let qualifier: String?
    private enum CodingKeys: String, CodingKey { case text, citations, qualifier }
    init(from decoder: Decoder) throws {
        let keys = Set(try decoder.container(keyedBy: AssistantFieldKey.self).allKeys.map(\.stringValue))
        guard keys == ["text", "citations"] || keys == ["text", "citations", "qualifier"] else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A complete closed answer point is required."))
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        citations = try values.decode([OwnerQuestionCitation].self, forKey: .citations)
        qualifier = try values.decodeIfPresent(String.self, forKey: .qualifier)
    }
    init(text: String, citations: [OwnerQuestionCitation], qualifier: String? = nil) {
        self.text = text; self.citations = citations; self.qualifier = qualifier
    }

    var evidenceIDs: [String] {
        var seen = Set<Data>()
        return citations.map(\.evidenceId).filter { seen.insert(Data($0.utf8)).inserted }
    }
    func quotes(for evidenceID: String) -> [String] { citations.filter { Data($0.evidenceId.utf8) == Data(evidenceID.utf8) }.map(\.quote) }
}

/// Which provider and model wrote an answer, and when.
struct OwnerAnswerProvenance: Decodable, Hashable {
    let provider: String
    let model: String
    let startedAt: String
    let completedAt: String
    let inputTokens: Int
    let outputTokens: Int
    let measuredCostUsd: String
    private enum CodingKeys: String, CodingKey { case provider, model, startedAt, completedAt, inputTokens, outputTokens, measuredCostUsd }
    init(from decoder: Decoder) throws {
        try assistantFields(decoder, ["provider", "model", "startedAt", "completedAt", "inputTokens", "outputTokens", "measuredCostUsd"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        provider = try values.decode(String.self, forKey: .provider)
        model = try values.decode(String.self, forKey: .model)
        startedAt = try values.decode(String.self, forKey: .startedAt)
        completedAt = try values.decode(String.self, forKey: .completedAt)
        inputTokens = try values.decode(Int.self, forKey: .inputTokens)
        outputTokens = try values.decode(Int.self, forKey: .outputTokens)
        measuredCostUsd = try values.decode(String.self, forKey: .measuredCostUsd)
    }
    init(provider: String, model: String, startedAt: String, completedAt: String, inputTokens: Int, outputTokens: Int, measuredCostUsd: String) {
        self.provider = provider; self.model = model; self.startedAt = startedAt; self.completedAt = completedAt
        self.inputTokens = inputTokens; self.outputTokens = outputTokens; self.measuredCostUsd = measuredCostUsd
    }
}

/// An answer (`owner-answer-v1`) to one question about one exact brief version: answered or
/// insufficient evidence, with facts quoted from sources kept apart from AI-written interpretation.
struct OwnerQuestionAnswer: Decodable, Hashable {
    enum Status: String, Decodable { case answered, insufficientEvidence = "insufficient_evidence" }
    let schemaVersion: String
    let symbol: String
    let versionId: String
    let question: String
    let answerStatus: Status
    /// Exact source statements: each text is its first citation's quote.
    let facts: [OwnerAnswerPoint]
    /// AI-written, qualified, at most two.
    let interpretations: [OwnerAnswerPoint]
    /// Fixed scope, private and unreviewed warnings from the server.
    let limitations: [String]
    let provenance: OwnerAnswerProvenance
    private enum CodingKeys: String, CodingKey { case schemaVersion, symbol, versionId, question, answerStatus, facts, interpretations, limitations, provenance }
    init(from decoder: Decoder) throws {
        try assistantFields(decoder, ["schemaVersion", "symbol", "versionId", "question", "answerStatus", "facts", "interpretations", "limitations", "provenance"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        symbol = try values.decode(String.self, forKey: .symbol)
        versionId = try values.decode(String.self, forKey: .versionId)
        question = try values.decode(String.self, forKey: .question)
        answerStatus = try values.decode(Status.self, forKey: .answerStatus)
        facts = try values.decode([OwnerAnswerPoint].self, forKey: .facts)
        interpretations = try values.decode([OwnerAnswerPoint].self, forKey: .interpretations)
        limitations = try values.decode([String].self, forKey: .limitations)
        provenance = try values.decode(OwnerAnswerProvenance.self, forKey: .provenance)
    }
    init(symbol: String, versionId: String, question: String, answerStatus: Status, facts: [OwnerAnswerPoint], interpretations: [OwnerAnswerPoint],
         limitations: [String], provenance: OwnerAnswerProvenance) {
        schemaVersion = "owner-answer-v1"
        self.symbol = symbol; self.versionId = versionId; self.question = question; self.answerStatus = answerStatus
        self.facts = facts; self.interpretations = interpretations; self.limitations = limitations; self.provenance = provenance
    }

    var citedEvidenceIDs: [String] {
        var seen = Set<Data>()
        return (facts + interpretations).flatMap(\.citations).map(\.evidenceId).filter { seen.insert(Data($0.utf8)).inserted }
    }
}

// MARK: - Research result

/// The outcome of a research job (`assistant-research-result-v1`): the new version id and how it
/// relates to the previous one.
struct OwnerResearchJobResult: Decodable, Hashable {
    enum ChangeKind: String, Decodable {
        case initialResearch = "initial_research", newFiling = "new_filing", changedSourceSnapshot = "changed_source_snapshot"
        case sameSourceNewDraft = "same_source_new_draft", unchanged
    }
    let schemaVersion: String
    let versionId: String
    let eventId: String
    let previousVersionId: String?
    let changeKind: ChangeKind
    let sourceCheckedAt: String
    private enum CodingKeys: String, CodingKey { case schemaVersion, versionId, eventId, previousVersionId, changeKind, sourceCheckedAt }
    init(from decoder: Decoder) throws {
        try assistantFields(decoder, ["schemaVersion", "versionId", "eventId", "previousVersionId", "changeKind", "sourceCheckedAt"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        versionId = try values.decode(String.self, forKey: .versionId)
        eventId = try values.decode(String.self, forKey: .eventId)
        previousVersionId = try values.decodeIfPresent(String.self, forKey: .previousVersionId)
        changeKind = try values.decode(ChangeKind.self, forKey: .changeKind)
        sourceCheckedAt = try values.decode(String.self, forKey: .sourceCheckedAt)
    }
    init(versionId: String, eventId: String, previousVersionId: String?, changeKind: ChangeKind, sourceCheckedAt: String) {
        schemaVersion = "assistant-research-result-v1"
        self.versionId = versionId; self.eventId = eventId; self.previousVersionId = previousVersionId
        self.changeKind = changeKind; self.sourceCheckedAt = sourceCheckedAt
    }
}

// MARK: - Job receipt

/// A server-written failure reason attached to a failed or blocked job.
struct OwnerJobError: Decodable, Hashable {
    let code: String
    /// Server-owned, static and bounded. Shown as written.
    let message: String
    private enum CodingKeys: String, CodingKey { case code, message }
    init(from decoder: Decoder) throws {
        try assistantFields(decoder, ["code", "message"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        code = try values.decode(String.self, forKey: .code)
        message = try values.decode(String.self, forKey: .message)
    }
    init(code: String, message: String) { self.code = code; self.message = message }
}

/// A job receipt (`assistant-job-v1`) for a question or research request. `requestId` is the client's
/// idempotency key; `result` is present only once the job has succeeded.
struct OwnerAssistantJob: Decodable, Equatable {
    enum Kind: String, Decodable { case question, research }
    enum State: String, Decodable {
        case queued, running, succeeded, failed, blocked
        var isFinal: Bool { self == .succeeded || self == .failed || self == .blocked }
    }
    enum Result: Equatable { case question(OwnerQuestionAnswer), research(OwnerResearchJobResult) }

    let schemaVersion: String
    let jobId: String
    let requestId: String
    let kind: Kind
    let state: State
    let symbol: String
    /// The question's exact version, or research's previous version (or null).
    let versionId: String?
    let createdAt: String
    let updatedAt: String
    let result: Result?
    let error: OwnerJobError?
    private enum CodingKeys: String, CodingKey { case schemaVersion, jobId, requestId, kind, state, symbol, versionId, createdAt, updatedAt, result, error }
    init(from decoder: Decoder) throws {
        try assistantFields(decoder, ["schemaVersion", "jobId", "requestId", "kind", "state", "symbol", "versionId", "createdAt", "updatedAt", "result", "error"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        jobId = try values.decode(String.self, forKey: .jobId)
        requestId = try values.decode(String.self, forKey: .requestId)
        kind = try values.decode(Kind.self, forKey: .kind)
        state = try values.decode(State.self, forKey: .state)
        symbol = try values.decode(String.self, forKey: .symbol)
        versionId = try values.decodeIfPresent(String.self, forKey: .versionId)
        createdAt = try values.decode(String.self, forKey: .createdAt)
        updatedAt = try values.decode(String.self, forKey: .updatedAt)
        switch kind {
        case .question: result = try values.decodeIfPresent(OwnerQuestionAnswer.self, forKey: .result).map(Result.question)
        case .research: result = try values.decodeIfPresent(OwnerResearchJobResult.self, forKey: .result).map(Result.research)
        }
        error = try values.decodeIfPresent(OwnerJobError.self, forKey: .error)
    }
    init(jobId: String, requestId: String, kind: Kind, state: State, symbol: String, versionId: String?,
         createdAt: String, updatedAt: String, result: Result? = nil, error: OwnerJobError? = nil) {
        schemaVersion = "assistant-job-v1"
        self.jobId = jobId; self.requestId = requestId; self.kind = kind; self.state = state; self.symbol = symbol
        self.versionId = versionId; self.createdAt = createdAt; self.updatedAt = updatedAt; self.result = result; self.error = error
    }

    var answer: OwnerQuestionAnswer? { if case .question(let value) = result { value } else { nil } }
    var research: OwnerResearchJobResult? { if case .research(let value) = result { value } else { nil } }
}

// MARK: - Validation

/// User-facing failures for the assistant flows. Each says what was not shown or not sent.
enum OwnerQuestionError: LocalizedError, Equatable {
    case unavailable, invalidQuestion, invalidJob, unverifiableAnswer, conflict
    var errorDescription: String? {
        switch self {
        case .unavailable: "Questions aren't available on this connection. The brief and its original sources are unchanged."
        case .invalidQuestion: "Ask one question of up to 500 characters, without control characters."
        case .invalidJob: "The assistant returned a record that could not be verified. Nothing from it is shown."
        case .unverifiableAnswer: "The answer cited text that isn't in this version's sources, so it is not shown."
        case .conflict: "The server already holds a different request under this id. Nothing was sent again."
        }
    }
}

/// Checks questions before sending (at most 500 code points / 2,000 UTF-8 bytes, no control characters)
/// and every receipt and answer after. Strings are compared byte-for-byte, not with Unicode equivalence.
enum OwnerQuestionValidator {
    static let maxCodePoints = 500
    static let maxUTF8Bytes = 2_000
    static let qualifier = "Possible interpretation, not a forecast."
    static let jobSchema = "assistant-job-v1"
    static let answerSchema = "owner-answer-v1"

    private static func exact(_ lhs: String, _ rhs: String) -> Bool { Data(lhs.utf8) == Data(rhs.utf8) }
    private static func exact(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) { case (nil, nil): return true; case let (left?, right?): return exact(left, right); default: return false }
    }

    /// Validate the value without Foundation Decimal's narrower precision/range.
    /// Backend receipts are Python Decimal strings, with <=80 code points and
    /// abs(adjusted()) <=100. Signed zero is nonnegative there, too.
    private static func validCost(_ text: String) -> Bool {
        guard !text.isEmpty, text.unicodeScalars.count <= 80,
              text.range(of: #"\A[+\-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+\-]?[0-9]+)?\z"#, options: .regularExpression) != nil else { return false }
        let negative = text.first == "-"
        let unsigned = text.first == "-" || text.first == "+" ? String(text.dropFirst()) : text
        let pieces = unsigned.lowercased().split(separator: "e", omittingEmptySubsequences: false)
        guard pieces.count <= 2, let exponent = pieces.count == 2 ? Int(pieces[1]) : 0,
              (-200...200).contains(exponent) else { return false }
        let mantissa = pieces[0].split(separator: ".", omittingEmptySubsequences: false)
        let fraction = mantissa.count == 2 ? mantissa[1].count : 0
        let digits = Array(mantissa.joined().utf8)
        let leading = digits.prefix(while: { $0 == 48 }).count
        let isZero = leading == digits.count
        guard !negative || isZero else { return false }
        let adjusted = exponent - fraction + (isZero ? 0 : digits.count - leading - 1)
        return (-100...100).contains(adjusted)
    }

    private static func pythonSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x1C...0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: return true
        default: return false
        }
    }
    private static func stripped(_ text: String) -> String {
        let scalars = text.unicodeScalars.drop(while: pythonSpace)
        let kept = scalars.reversed().drop(while: pythonSpace).reversed()
        return String(String.UnicodeScalarView(kept))
    }
    private static func pythonWord(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value == 95 { return true }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }
    private static func uncertain(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        func folded(_ scalar: Unicode.Scalar) -> UInt32 {
            switch scalar.value {
            case 65...90: return scalar.value + 32
            // Python re.IGNORECASE's additional matches for these ASCII words.
            case 0x130, 0x131: return 105
            case 0x17F: return 115
            default: return scalar.value
            }
        }
        for word in ["may", "could", "might", "possible"] {
            let target = word.utf8.map(UInt32.init)
            guard scalars.count >= target.count else { continue }
            for start in 0...(scalars.count - target.count) {
                let end = start + target.count
                if (start == 0 || !pythonWord(scalars[start - 1])),
                   (end == scalars.count || !pythonWord(scalars[end])),
                   target.indices.allSatisfy({ folded(scalars[start + $0]) == target[$0] }) { return true }
            }
        }
        return false
    }

    static func lowercaseUUID(_ value: String) -> Bool {
        value.range(of: #"\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z"#, options: .regularExpression) != nil
    }

    static func instant(_ value: String) -> Bool {
        value.range(of: #"\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|\+00:00)\z"#, options: .regularExpression) != nil
            && ResearchDate.parse(value) != nil
    }

    /// Trimmed text: 1...limit code points, at most 2000 UTF-8 bytes, newline and tab allowed,
    /// no other control characters.
    static func question(_ raw: String, limit: Int = maxCodePoints) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = text.unicodeScalars.count
        guard count >= 1, count <= min(limit, maxCodePoints), text.utf8.count <= maxUTF8Bytes,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t" })
        else { return nil }
        return text
    }

    static func capabilities(_ value: OwnerAssistantCapabilities) throws {
        guard value.schemaVersion == "assistant-capabilities-v1",
              (1...maxCodePoints).contains(value.maximumQuestionCharacters), value.maximumActiveJobs >= 1 else {
            throw OwnerQuestionError.invalidJob
        }
    }

    /// Fields every job shares, checked against what this client asked for.
    static func receipt(_ job: OwnerAssistantJob, requestID: String, kind: OwnerAssistantJob.Kind, symbol: String, versionID: String?) throws {
        guard job.schemaVersion == jobSchema, job.kind == kind, lowercaseUUID(job.jobId), job.requestId == requestID,
              exact(job.symbol, symbol), exact(job.versionId, versionID),
              instant(job.createdAt), instant(job.updatedAt) else {
            throw OwnerQuestionError.invalidJob
        }
        switch job.state {
        case .queued, .running:
            guard job.result == nil, job.error == nil else { throw OwnerQuestionError.invalidJob }
        case .failed, .blocked:
            guard job.result == nil, let error = job.error,
                  error.code.range(of: #"\A[a-z0-9_]{1,64}\z"#, options: .regularExpression) != nil,
                  !error.message.isEmpty, error.message.unicodeScalars.count <= 400 else { throw OwnerQuestionError.invalidJob }
        case .succeeded:
            guard job.error == nil, job.result != nil else { throw OwnerQuestionError.invalidJob }
        }
    }

    /// A question job about this exact draft, and when it has succeeded, an answer that cites
    /// only this draft's own sources with each quote found literally in that source's excerpt.
    static func validate(_ job: OwnerAssistantJob, requestID: String, question: String, draft: OwnerDraft) throws {
        try receipt(job, requestID: requestID, kind: .question, symbol: draft.company.symbol, versionID: draft.versionId)
        if job.state == .succeeded {
            guard let answer = job.answer else { throw OwnerQuestionError.invalidJob }
            try validate(answer, question: question, draft: draft)
        }
    }

    static func validate(_ answer: OwnerQuestionAnswer, question: String, draft: OwnerDraft) throws {
        let provenance = answer.provenance
        guard answer.schemaVersion == answerSchema, exact(answer.symbol, draft.company.symbol), exact(answer.versionId, draft.versionId),
              exact(answer.question, question),
              answer.facts.count <= 3, answer.interpretations.count <= 2,
              answer.limitations.count <= 8, answer.limitations.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.count <= 600 }),
              !provenance.provider.isEmpty, !provenance.model.isEmpty, provenance.model.unicodeScalars.count <= 120,
              instant(provenance.startedAt), instant(provenance.completedAt),
              provenance.inputTokens >= 0, provenance.outputTokens >= 0,
              validCost(provenance.measuredCostUsd) else {
            throw OwnerQuestionError.invalidJob
        }
        switch answer.answerStatus {
        case .answered: guard !(answer.facts.isEmpty && answer.interpretations.isEmpty) else { throw OwnerQuestionError.invalidJob }
        case .insufficientEvidence: guard answer.facts.isEmpty, answer.interpretations.isEmpty, !answer.limitations.isEmpty else { throw OwnerQuestionError.invalidJob }
        }
        var quoted = 0
        var seenPoints = Set<Data>()
        for (point, isFact) in answer.facts.map({ ($0, true) }) + answer.interpretations.map({ ($0, false) }) {
            guard (1...3).contains(point.citations.count), Set(point.citations).count == point.citations.count,
                  !stripped(point.text).isEmpty, seenPoints.insert(Data(point.text.utf8)).inserted else { throw OwnerQuestionError.invalidJob }
            if isFact {
                guard point.qualifier == nil, exact(point.text, point.citations[0].quote) else { throw OwnerQuestionError.invalidJob }
            } else {
                var normalized = stripped(point.text).lowercased()
                while normalized.hasSuffix(".") { normalized.removeLast() }
                guard point.qualifier.map({ exact($0, qualifier) }) == true, point.text.unicodeScalars.count <= 1_500,
                      !point.text.unicodeScalars.contains(where: { $0.properties.numericType != nil }), uncertain(point.text),
                      !exact(normalized, String(qualifier.lowercased().dropLast())) else { throw OwnerQuestionError.invalidJob }
            }
            for citation in point.citations {
                guard let source = draft.sources.first(where: { exact($0.id, citation.evidenceId) }), exact(source.sourceVersion, citation.sourceVersion),
                      !citation.quote.isEmpty, citation.quote.unicodeScalars.count <= 2_000, source.excerpt.range(of: citation.quote, options: .literal) != nil else {
                    throw OwnerQuestionError.unverifiableAnswer
                }
                quoted += citation.quote.unicodeScalars.count
            }
        }
        guard quoted <= 6_000 else { throw OwnerQuestionError.invalidJob }
    }

    /// A research job for this filing, and when it has succeeded, a result naming a new version
    /// in the owner format that points back at the version it started from.
    static func validate(_ job: OwnerAssistantJob, requestID: String, symbol: String, previousVersionID: String?) throws {
        try receipt(job, requestID: requestID, kind: .research, symbol: symbol, versionID: previousVersionID)
        if job.state == .succeeded {
            guard let result = job.research, result.schemaVersion == "assistant-research-result-v1",
                  OwnerResearchValidator.versionID(result.versionId), !result.eventId.isEmpty, result.eventId.unicodeScalars.count <= 300,
                  exact(result.previousVersionId, previousVersionID), instant(result.sourceCheckedAt) else {
                throw OwnerQuestionError.invalidJob
            }
        }
    }
}
