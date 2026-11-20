import Foundation

// Wire records for asking a question about one exact private research version.
//
// PROVISIONAL: field names follow the proposed /assistant/v1 seam in FABLE-20 and will be
// closed by Root's contract. Every record is decoded with a closed key set, like the owner
// records, so an unexpected field is a failure rather than something silently ignored.
// The decoder in use converts snake_case keys, so Swift names here are camelCase.

private struct QuestionFieldKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Keys present must be `required` plus any subset of `optional`. Absent optional keys and
/// JSON null are both read as nil by the decoders below.
private func questionFields(_ decoder: Decoder, _ required: Set<String>, optional: Set<String> = []) throws {
    let keys = Set(try decoder.container(keyedBy: QuestionFieldKey.self).allKeys.map(\.stringValue))
    guard required.isSubset(of: keys), keys.isSubset(of: required.union(optional)) else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A complete closed question record is required."))
    }
}

struct OwnerAssistantCapabilities: Decodable, Equatable {
    let schemaVersion: String
    /// Enabled only on the server. When false the reader keeps its existing source routes.
    let questionsEnabled: Bool
    let maxQuestionCodePoints: Int
    private enum CodingKeys: String, CodingKey { case schemaVersion, questionsEnabled, maxQuestionCodePoints }
    init(from decoder: Decoder) throws {
        try questionFields(decoder, ["schemaVersion", "questionsEnabled", "maxQuestionCodePoints"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        questionsEnabled = try values.decode(Bool.self, forKey: .questionsEnabled)
        maxQuestionCodePoints = try values.decode(Int.self, forKey: .maxQuestionCodePoints)
    }
    init(schemaVersion: String, questionsEnabled: Bool, maxQuestionCodePoints: Int) {
        self.schemaVersion = schemaVersion; self.questionsEnabled = questionsEnabled; self.maxQuestionCodePoints = maxQuestionCodePoints
    }
}

/// What is sent. The request id is chosen once per question text and reused for every retry
/// of that text, so a retry returns the same server job instead of starting another.
struct OwnerQuestionSubmission: Encodable, Equatable {
    let requestId: String
    let symbol: String
    let versionId: String
    let question: String
    private enum CodingKeys: String, CodingKey { case requestId = "request_id", symbol, versionId = "version_id", question }
}

struct OwnerQuestionCitation: Decodable, Hashable {
    let evidenceId: String
    let sourceVersion: String
    let quote: String
    private enum CodingKeys: String, CodingKey { case evidenceId, sourceVersion, quote }
    init(from decoder: Decoder) throws {
        try questionFields(decoder, ["evidenceId", "sourceVersion", "quote"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        evidenceId = try values.decode(String.self, forKey: .evidenceId)
        sourceVersion = try values.decode(String.self, forKey: .sourceVersion)
        quote = try values.decode(String.self, forKey: .quote)
    }
    init(evidenceId: String, sourceVersion: String, quote: String) {
        self.evidenceId = evidenceId; self.sourceVersion = sourceVersion; self.quote = quote
    }
}

struct OwnerAnswerParagraph: Decodable, Hashable {
    let text: String
    let citations: [OwnerQuestionCitation]
    private enum CodingKeys: String, CodingKey { case text, citations }
    init(from decoder: Decoder) throws {
        try questionFields(decoder, ["text", "citations"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        citations = try values.decode([OwnerQuestionCitation].self, forKey: .citations)
    }
    init(text: String, citations: [OwnerQuestionCitation]) { self.text = text; self.citations = citations }

    var evidenceIDs: [String] {
        var seen = Set<String>()
        return citations.map(\.evidenceId).filter { seen.insert($0).inserted }
    }
    func quotes(for evidenceID: String) -> [String] { citations.filter { $0.evidenceId == evidenceID }.map(\.quote) }
}

struct OwnerQuestionAnswer: Decodable, Hashable {
    enum Outcome: String, Decodable { case answered, insufficientEvidence = "insufficient_evidence" }
    let outcome: Outcome
    /// AI-written paragraphs, each with the exact quotes it rests on.
    let paragraphs: [OwnerAnswerParagraph]
    /// What this version's sources do not cover, in the model's words.
    let missing: [String]
    let model: String
    let generatedAt: String
    private enum CodingKeys: String, CodingKey { case outcome, paragraphs, missing, model, generatedAt }
    init(from decoder: Decoder) throws {
        try questionFields(decoder, ["outcome", "paragraphs", "missing", "model", "generatedAt"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        outcome = try values.decode(Outcome.self, forKey: .outcome)
        paragraphs = try values.decode([OwnerAnswerParagraph].self, forKey: .paragraphs)
        missing = try values.decode([String].self, forKey: .missing)
        model = try values.decode(String.self, forKey: .model)
        generatedAt = try values.decode(String.self, forKey: .generatedAt)
    }
    init(outcome: Outcome, paragraphs: [OwnerAnswerParagraph], missing: [String], model: String, generatedAt: String) {
        self.outcome = outcome; self.paragraphs = paragraphs; self.missing = missing; self.model = model; self.generatedAt = generatedAt
    }

    var citedEvidenceIDs: [String] {
        var seen = Set<String>()
        return paragraphs.flatMap(\.citations).map(\.evidenceId).filter { seen.insert($0).inserted }
    }
}

struct OwnerQuestionJobError: Decodable, Hashable {
    let code: String
    let retryable: Bool
    private enum CodingKeys: String, CodingKey { case code, retryable }
    init(from decoder: Decoder) throws {
        try questionFields(decoder, ["code", "retryable"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        code = try values.decode(String.self, forKey: .code)
        retryable = try values.decode(Bool.self, forKey: .retryable)
    }
    init(code: String, retryable: Bool) { self.code = code; self.retryable = retryable }

    /// Fixed wording per code. Server text is never shown as if it were an explanation.
    var explanation: String {
        switch code {
        case "question_invalid": "The question was not accepted. Shorten it or remove unusual characters."
        case "version_unavailable": "This exact version is not available to the question service."
        case "capability_disabled": "Questions are turned off on the owner server."
        case "budget_exhausted": "The question budget set on the owner server has been used. Nothing more was spent."
        case "source_access_expired": "Access to this version's sources has ended, so it can't be asked about."
        case "timed_out": "The answer took too long and was stopped. Nothing further runs for it."
        case "model_unavailable": "The model service did not respond. Nothing further runs for it."
        case "answer_rejected": "An answer was produced but failed the server's citation checks, so it is not shown."
        default: "The question could not be answered."
        }
    }
}

struct OwnerQuestionJob: Decodable, Equatable {
    enum State: String, Decodable { case queued, running, succeeded, failed, blocked }
    let schemaVersion: String
    let jobId: String
    let requestId: String
    let kind: String
    let state: State
    let symbol: String
    let versionId: String
    let createdAt: String
    let updatedAt: String
    let result: OwnerQuestionAnswer?
    let error: OwnerQuestionJobError?
    private enum CodingKeys: String, CodingKey { case schemaVersion, jobId, requestId, kind, state, symbol, versionId, createdAt, updatedAt, result, error }
    init(from decoder: Decoder) throws {
        try questionFields(decoder, ["schemaVersion", "jobId", "requestId", "kind", "state", "symbol", "versionId", "createdAt", "updatedAt"],
                           optional: ["result", "error"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        jobId = try values.decode(String.self, forKey: .jobId)
        requestId = try values.decode(String.self, forKey: .requestId)
        kind = try values.decode(String.self, forKey: .kind)
        state = try values.decode(State.self, forKey: .state)
        symbol = try values.decode(String.self, forKey: .symbol)
        versionId = try values.decode(String.self, forKey: .versionId)
        createdAt = try values.decode(String.self, forKey: .createdAt)
        updatedAt = try values.decode(String.self, forKey: .updatedAt)
        result = try values.decodeIfPresent(OwnerQuestionAnswer.self, forKey: .result)
        error = try values.decodeIfPresent(OwnerQuestionJobError.self, forKey: .error)
    }
    init(schemaVersion: String = "assistant-question-job-v1", jobId: String, requestId: String, kind: String = "question", state: State,
         symbol: String, versionId: String, createdAt: String, updatedAt: String, result: OwnerQuestionAnswer? = nil, error: OwnerQuestionJobError? = nil) {
        self.schemaVersion = schemaVersion; self.jobId = jobId; self.requestId = requestId; self.kind = kind; self.state = state
        self.symbol = symbol; self.versionId = versionId; self.createdAt = createdAt; self.updatedAt = updatedAt
        self.result = result; self.error = error
    }
}

// MARK: - Validation

enum OwnerQuestionError: LocalizedError, Equatable {
    case unavailable, invalidQuestion, invalidJob, unverifiableAnswer
    var errorDescription: String? {
        switch self {
        case .unavailable: "Questions aren't available on this connection. The brief and its original sources are unchanged."
        case .invalidQuestion: "Ask one question of up to the allowed length, without control characters."
        case .invalidJob: "The question service returned a record that could not be verified. Nothing was shown."
        case .unverifiableAnswer: "The answer cited text that isn't in this version's sources, so it is not shown."
        }
    }
}

enum OwnerQuestionValidator {
    static let maxCodePoints = 500
    static let maxParagraphs = 8
    static let maxCitationsPerParagraph = 8
    static let maxTextCodePoints = 4_000

    static func lowercaseUUID(_ value: String) -> Bool {
        value.range(of: #"\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z"#, options: .regularExpression) != nil
    }

    /// Trimmed text, 1...limit Unicode scalars, newlines and tabs allowed, other controls not.
    static func question(_ raw: String, limit: Int = maxCodePoints) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = text.unicodeScalars.count
        guard count >= 1, count <= min(limit, maxCodePoints),
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t" })
        else { return nil }
        return text
    }

    static func capabilities(_ value: OwnerAssistantCapabilities) throws {
        guard value.schemaVersion == "assistant-capabilities-v1", (1...maxCodePoints).contains(value.maxQuestionCodePoints) else {
            throw OwnerQuestionError.invalidJob
        }
    }

    /// The job must be the one this submission asked for, about this exact version, in a
    /// consistent state. A succeeded answer must cite only this draft's own sources, with each
    /// quote found literally in that source's excerpt.
    static func validate(_ job: OwnerQuestionJob, requestID: String, draft: OwnerDraft) throws {
        guard job.schemaVersion == "assistant-question-job-v1", job.kind == "question",
              lowercaseUUID(job.jobId), job.requestId == requestID,
              job.symbol == draft.company.symbol, job.versionId == draft.versionId,
              ResearchDate.parse(job.createdAt) != nil, ResearchDate.parse(job.updatedAt) != nil else {
            throw OwnerQuestionError.invalidJob
        }
        switch job.state {
        case .queued, .running:
            guard job.result == nil, job.error == nil else { throw OwnerQuestionError.invalidJob }
        case .failed, .blocked:
            guard job.result == nil, job.error != nil else { throw OwnerQuestionError.invalidJob }
        case .succeeded:
            guard job.error == nil, let answer = job.result else { throw OwnerQuestionError.invalidJob }
            try validate(answer, draft: draft)
        }
    }

    static func validate(_ answer: OwnerQuestionAnswer, draft: OwnerDraft) throws {
        guard !answer.model.isEmpty, answer.model.unicodeScalars.count <= 120, ResearchDate.parse(answer.generatedAt) != nil,
              answer.paragraphs.count <= maxParagraphs, answer.missing.count <= maxParagraphs,
              answer.missing.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.count <= maxTextCodePoints }) else {
            throw OwnerQuestionError.invalidJob
        }
        switch answer.outcome {
        case .answered: guard !answer.paragraphs.isEmpty else { throw OwnerQuestionError.invalidJob }
        case .insufficientEvidence: guard !answer.missing.isEmpty else { throw OwnerQuestionError.invalidJob }
        }
        for paragraph in answer.paragraphs {
            guard !paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  paragraph.text.unicodeScalars.count <= maxTextCodePoints,
                  !paragraph.citations.isEmpty, paragraph.citations.count <= maxCitationsPerParagraph else {
                throw OwnerQuestionError.invalidJob
            }
            for citation in paragraph.citations {
                guard let source = draft.sources.first(where: { $0.id == citation.evidenceId }), source.sourceVersion == citation.sourceVersion,
                      !citation.quote.isEmpty, source.excerpt.range(of: citation.quote, options: .literal) != nil else {
                    throw OwnerQuestionError.unverifiableAnswer
                }
            }
        }
    }
}
