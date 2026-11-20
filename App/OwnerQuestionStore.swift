import Foundation
import Combine

/// The three calls the question flow needs. Built from the owner client once Root's contract
/// is closed; tests and previews inject their own.
struct OwnerQuestionTransport {
    var capabilities: () async throws -> OwnerAssistantCapabilities
    var submit: (OwnerQuestionSubmission) async throws -> OwnerQuestionJob
    var job: (String) async throws -> OwnerQuestionJob
}

/// Questions about one exact private research version, held in memory for one owner session.
///
/// Nothing is sent when a view appears. Capabilities are read when the person opens the ask
/// sheet; a question is sent only by its Ask button. A thread allows one question in flight,
/// and a retry of a question that may not have arrived reuses its request id, so the server
/// returns the same job rather than running and charging a second one. Jobs are polled with a
/// bounded backoff and then left for the person to check again. Answers never change the draft.
@MainActor
final class OwnerQuestionStore: ObservableObject {
    enum Availability: Equatable { case unknown, checking, enabled(limit: Int), disabled, failed(String) }

    struct ThreadKey: Hashable { let symbol: String; let versionID: String }

    enum Phase: Equatable {
        /// The submission is on its way; whether the server has it is not yet known.
        case sending
        case queued, running
        case answered, insufficientEvidence
        /// The server finished the job without an answer.
        case failed(String, retryable: Bool)
        case blocked(String)
        /// The submission may not have arrived. Sending again reuses the same request id.
        case notSent(String)
        /// Status could not be read. The job may still finish on the server.
        case lostContact(String)
        /// Polling stopped at its limit while the job was still pending.
        case stillPending
        /// A record came back that failed verification. Nothing from it is shown.
        case rejected(String)

        var isActive: Bool { self == .sending || self == .queued || self == .running }
        var isFinal: Bool {
            switch self {
            case .answered, .insufficientEvidence, .failed, .blocked, .rejected: true
            default: false
            }
        }
    }

    struct Turn: Identifiable, Equatable {
        /// The request id: lowercase UUID, fixed for this question text.
        let id: String
        let question: String
        let askedAt: Date
        var jobID: String?
        var phase: Phase
        var answer: OwnerQuestionAnswer?
        var updatedAt: String?
    }

    struct Thread: Equatable {
        var text = ""
        var turns: [Turn] = []
    }

    /// One question and one follow-up per version in a session. Each is its own explicit,
    /// bounded request; no earlier question or answer is sent with a later one.
    static let maxTurns = 2

    @Published private(set) var availability = Availability.unknown
    @Published private(set) var threads: [ThreadKey: Thread] = [:]

    private var sessionID: UUID?
    private var transport: OwnerQuestionTransport?
    private var capabilityTask: Task<Void, Never>?
    private var tasks: [String: Task<Void, Never>] = [:]
    private let sleep: (Duration) async throws -> Void
    private let now: () -> Date
    private let pollDelays: [Duration]
    /// Debug gallery only: invented answers, labeled as such on every screen.
    let isSynthetic: Bool

    init(isSynthetic: Bool = false, now: @escaping () -> Date = Date.init,
         sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         pollDelays: [Duration] = [1, 1, 2, 2, 3, 3, 5, 5, 5, 5, 8, 8, 8, 8, 10, 10].map { .seconds($0) }) {
        self.isSynthetic = isSynthetic; self.now = now; self.sleep = sleep; self.pollDelays = pollDelays
    }

    /// A transport exists for this session. Whether the server enables questions is
    /// `availability`, read only when the ask sheet opens.
    func hasTransport(for sessionID: UUID) -> Bool { self.sessionID == sessionID && transport != nil }

    /// Called on every connect and disconnect. A different session starts empty.
    func adopt(sessionID: UUID, transport: OwnerQuestionTransport?) {
        if self.sessionID != sessionID || transport == nil {
            capabilityTask?.cancel(); capabilityTask = nil
            tasks.values.forEach { $0.cancel() }; tasks = [:]
            threads = [:]
            availability = .unknown
        }
        if (self.transport == nil) != (transport == nil) { objectWillChange.send() }
        self.sessionID = sessionID
        self.transport = transport
    }

    func thread(_ symbol: String, _ versionID: String) -> Thread {
        threads[ThreadKey(symbol: symbol, versionID: versionID)] ?? Thread()
    }

    func setText(_ text: String, symbol: String, versionID: String) {
        let key = ThreadKey(symbol: symbol, versionID: versionID)
        var thread = threads[key] ?? Thread()
        guard thread.text != text else { return }
        thread.text = text
        threads[key] = thread
    }

    /// Reads whether the server offers questions. Only from an explicit open of the ask sheet.
    func prepare() {
        guard let transport, let sessionID else { availability = .disabled; return }
        switch availability {
        case .checking, .enabled, .disabled: return
        case .unknown, .failed: break
        }
        availability = .checking
        capabilityTask = Task { [weak self] in
            do {
                let value = try await transport.capabilities()
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                try OwnerQuestionValidator.capabilities(value)
                self.availability = value.questionsEnabled ? .enabled(limit: value.maxQuestionCodePoints) : .disabled
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                self.availability = .failed(Self.message(error))
            }
            self?.capabilityTask = nil
        }
    }

    var limit: Int {
        if case .enabled(let limit) = availability { return limit }
        return OwnerQuestionValidator.maxCodePoints
    }

    enum SubmitBlock: Equatable { case unavailable, invalid, busy, limitReached }

    /// Why Ask is disabled right now, or nil when it can send.
    func submitBlock(symbol: String, versionID: String) -> SubmitBlock? {
        guard case .enabled = availability, transport != nil else { return .unavailable }
        let thread = thread(symbol, versionID)
        if thread.turns.contains(where: { $0.phase.isActive }) { return .busy }
        if thread.turns.count >= Self.maxTurns { return .limitReached }
        if OwnerQuestionValidator.question(thread.text, limit: limit) == nil { return .invalid }
        return nil
    }

    /// Sends the thread's text as a new question about this exact version.
    func submit(draft: OwnerDraft) {
        let key = ThreadKey(symbol: draft.company.symbol, versionID: draft.versionId)
        guard submitBlock(symbol: key.symbol, versionID: key.versionID) == nil,
              let question = OwnerQuestionValidator.question(thread(key.symbol, key.versionID).text, limit: limit) else { return }
        var thread = threads[key] ?? Thread()
        let turn = Turn(id: UUID().uuidString.lowercased(), question: question, askedAt: now(), phase: .sending)
        thread.turns.append(turn)
        thread.text = ""
        threads[key] = thread
        send(turn.id, key: key, draft: draft)
    }

    /// Sends a question that may not have arrived again, with the same request id.
    func resend(_ turnID: String, draft: OwnerDraft) {
        let key = ThreadKey(symbol: draft.company.symbol, versionID: draft.versionId)
        guard let turn = turn(turnID, key), case .notSent = turn.phase else { return }
        update(turnID, key) { $0.phase = .sending }
        send(turnID, key: key, draft: draft)
    }

    /// Reads the status of a job whose polling stopped or lost contact. Never resubmits.
    func checkAgain(_ turnID: String, draft: OwnerDraft) {
        let key = ThreadKey(symbol: draft.company.symbol, versionID: draft.versionId)
        guard let turn = turn(turnID, key), let jobID = turn.jobID else { return }
        switch turn.phase {
        case .lostContact, .stillPending: break
        default: return
        }
        update(turnID, key) { $0.phase = .queued }
        poll(turnID, jobID: jobID, key: key, draft: draft)
    }

    /// Asks a question whose job failed again, as a new request. Only for a failure the
    /// server marks retryable; it takes that turn's place rather than adding one.
    func askAgain(_ turnID: String, draft: OwnerDraft) {
        let key = ThreadKey(symbol: draft.company.symbol, versionID: draft.versionId)
        guard let old = turn(turnID, key), case .failed(_, retryable: true) = old.phase,
              transport != nil, case .enabled = availability,
              !thread(key.symbol, key.versionID).turns.contains(where: { $0.phase.isActive }) else { return }
        let replacement = Turn(id: UUID().uuidString.lowercased(), question: old.question, askedAt: now(), phase: .sending)
        guard var thread = threads[key], let index = thread.turns.firstIndex(where: { $0.id == turnID }) else { return }
        thread.turns[index] = replacement
        threads[key] = thread
        send(replacement.id, key: key, draft: draft)
    }

    /// Moves a question that wasn't sent back to the text field and drops its turn.
    func edit(_ turnID: String, symbol: String, versionID: String) {
        let key = ThreadKey(symbol: symbol, versionID: versionID)
        guard var thread = threads[key], let index = thread.turns.firstIndex(where: { $0.id == turnID }),
              case .notSent = thread.turns[index].phase else { return }
        thread.text = thread.turns[index].question
        thread.turns.remove(at: index)
        threads[key] = thread
    }

    // MARK: Private

    private func turn(_ id: String, _ key: ThreadKey) -> Turn? { threads[key]?.turns.first { $0.id == id } }

    private func update(_ id: String, _ key: ThreadKey, _ change: (inout Turn) -> Void) {
        guard var thread = threads[key], let index = thread.turns.firstIndex(where: { $0.id == id }) else { return }
        change(&thread.turns[index])
        threads[key] = thread
    }

    private func send(_ turnID: String, key: ThreadKey, draft: OwnerDraft) {
        guard let transport, let sessionID, let turn = turn(turnID, key) else { return }
        let submission = OwnerQuestionSubmission(requestId: turn.id, symbol: key.symbol, versionId: key.versionID, question: turn.question)
        tasks[turnID]?.cancel()
        tasks[turnID] = Task { [weak self] in
            do {
                let job = try await transport.submit(submission)
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                try OwnerQuestionValidator.validate(job, requestID: turnID, draft: draft)
                self.apply(job, turnID, key)
                if !job.state.isFinal { self.poll(turnID, jobID: job.jobId, key: key, draft: draft) }
                else { self.tasks[turnID] = nil }
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                self.update(turnID, key) {
                    $0.phase = error is OwnerQuestionError ? .rejected(Self.message(error)) : .notSent(Self.message(error))
                }
                self.tasks[turnID] = nil
            }
        }
    }

    private func poll(_ turnID: String, jobID: String, key: ThreadKey, draft: OwnerDraft) {
        guard let transport, let sessionID else { return }
        let delays = pollDelays, sleep = sleep
        tasks[turnID]?.cancel()
        tasks[turnID] = Task { [weak self] in
            for delay in delays {
                do { try await sleep(delay) } catch { return }
                guard !Task.isCancelled else { return }
                do {
                    let job = try await transport.job(jobID)
                    guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                    guard job.jobId == jobID else { throw OwnerQuestionError.invalidJob }
                    try OwnerQuestionValidator.validate(job, requestID: turnID, draft: draft)
                    self.apply(job, turnID, key)
                    if job.state.isFinal { self.tasks[turnID] = nil; return }
                } catch {
                    guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                    self.update(turnID, key) {
                        $0.phase = error is OwnerQuestionError ? .rejected(Self.message(error)) : .lostContact(Self.message(error))
                    }
                    self.tasks[turnID] = nil
                    return
                }
            }
            guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
            self.update(turnID, key) { if $0.phase == .queued || $0.phase == .running { $0.phase = .stillPending } }
            self.tasks[turnID] = nil
        }
    }

    private func apply(_ job: OwnerQuestionJob, _ turnID: String, _ key: ThreadKey) {
        update(turnID, key) { turn in
            turn.jobID = job.jobId
            turn.updatedAt = job.updatedAt
            switch job.state {
            case .queued: turn.phase = .queued
            case .running: turn.phase = .running
            case .succeeded:
                turn.answer = job.result
                turn.phase = job.result?.outcome == .insufficientEvidence ? .insufficientEvidence : .answered
            case .failed: turn.phase = .failed(job.error?.explanation ?? "The question could not be answered.", retryable: job.error?.retryable ?? false)
            case .blocked: turn.phase = .blocked(job.error?.explanation ?? "The question was not run.")
            }
        }
    }

    private static func message(_ error: Error) -> String {
        if let error = error as? OwnerQuestionError { return error.errorDescription ?? "" }
        if let error = error as? OwnerResearchError {
            switch error {
            case .offline: return "The owner server could not be reached. Your question is kept here."
            case .timedOut: return "The owner server did not answer in time. Your question is kept here."
            case .authenticationRequired: return "Reconnect the private workspace. Your question is kept here until you disconnect."
            default: return error.errorDescription ?? "The owner server returned an error."
            }
        }
        return "The request did not complete. Your question is kept here."
    }
}

private extension OwnerQuestionJob.State {
    var isFinal: Bool { self == .succeeded || self == .failed || self == .blocked }
}
