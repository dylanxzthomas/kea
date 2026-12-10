//
//  OwnerQuestionStore.swift
//  Kea
//
//  In-memory question threads for private briefs. `OwnerQuestionStore` reads assistant capabilities,
//  submits one question at a time per brief version, polls the job and validates answers through
//  `OwnerQuestionValidator`. `OwnerAssistantTransport` is the injected set of owner-server calls.
//  Nothing is persisted; threads reset when the owner session changes. Used by the ask sheet in the reader.
//  Design: docs/design/analyst.md
//

import Foundation
import Combine

/// The calls the assistant flows need, built from the owner client's memory-only session.
/// Tests and the Debug gallery inject their own.
struct OwnerAssistantTransport {
    /// A server without the capability answers `OwnerAssistantCapabilities.absent`.
    var capabilities: () async throws -> OwnerAssistantCapabilities
    var submitQuestion: (OwnerQuestionSubmission) async throws -> OwnerAssistantJob
    var submitResearch: (OwnerResearchSubmission) async throws -> OwnerAssistantJob
    var job: (String) async throws -> OwnerAssistantJob
}

/// Questions about one exact private research version, held in memory for one owner session.
///
/// Nothing is sent when a view appears. Capabilities are read when the person opens the ask
/// sheet; a question is sent only by its Ask button. A thread allows one question in flight,
/// and a resend of a question that may not have arrived reuses its request id, so the server
/// returns the same job rather than running a second one. Jobs are polled at most once a
/// second with a bounded backoff, then left for the person to check again. A failed or unknown
/// job is never resubmitted on its own. Answers never change the draft.
@MainActor
final class OwnerQuestionStore: ObservableObject {
    enum Availability: Equatable { case unknown, checking, enabled(limit: Int), disabled, failed(String) }

    struct ThreadKey: Hashable { let symbol: String; let versionID: String }

    enum Phase: Equatable {
        /// The submission is on its way; whether the server has it is not yet known.
        case sending
        case queued, running
        case answered, insufficientEvidence
        /// The server finished the job without an answer; its own static message.
        case failed(String)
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
        /// Only a verified terminal receipt permits leaving this request behind.
        var isKnownTerminal: Bool {
            switch self {
            case .answered, .insufficientEvidence, .failed, .blocked: true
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
        /// Older verified terminal turns only; memory-only, exact version/session.
        var history: [Turn] = []
    }

    /// Two explicit questions per cycle. An explicit new cycle archives known
    /// terminal turns; previous questions/answers are never sent as context.
    static let maxTurns = 2
    static let maxCompletedTurns = 8

    @Published private(set) var availability = Availability.unknown
    /// From the same capabilities read; used by the research action.
    @Published private(set) var researchEnabled = false
    @Published private(set) var threads: [ThreadKey: Thread] = [:]

    private(set) var sessionID: UUID?
    private(set) var transport: OwnerAssistantTransport?
    private var capabilityTask: Task<Void, Never>?
    private var tasks: [String: Task<Void, Never>] = [:]
    let sleep: (Duration) async throws -> Void
    private let now: () -> Date
    let pollDelays: [Duration]
    private let monotonic: () -> TimeInterval
    /// Stops admitting new status reads after this window. A GET already in
    /// flight may still complete under the transport's own resource timeout.
    let pollingWindow: TimeInterval
    /// Debug gallery only: invented answers, labeled as such on every screen.
    let isSynthetic: Bool

    init(isSynthetic: Bool = false, now: @escaping () -> Date = Date.init,
         sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         pollDelays: [Duration] = [1, 1, 2, 2, 3, 3, 5, 5, 5, 5, 8, 8, 8, 8, 10, 10].map { .seconds($0) },
         monotonic: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         pollingWindow: TimeInterval = 90) {
        precondition(pollingWindow.isFinite && (1...90).contains(pollingWindow))
        self.isSynthetic = isSynthetic; self.now = now; self.sleep = sleep; self.pollDelays = pollDelays
        self.monotonic = monotonic; self.pollingWindow = pollingWindow
    }

    /// A transport exists for this session. Whether the server enables questions is
    /// `availability`, read only when the ask sheet opens.
    func hasTransport(for sessionID: UUID) -> Bool { self.sessionID == sessionID && transport != nil }

    /// Called on every connect and disconnect. A different session starts empty.
    func adopt(sessionID: UUID, transport: OwnerAssistantTransport?) {
        if self.sessionID != sessionID || transport == nil {
            capabilityTask?.cancel(); capabilityTask = nil
            tasks.values.forEach { $0.cancel() }; tasks = [:]
            threads = [:]
            availability = .unknown
            researchEnabled = false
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

    /// Reads whether the server offers questions and research. Only from an explicit action:
    /// opening the ask sheet or the research action.
    /// A known disabled capability changes only after an explicit availability recheck.
    /// This GET never replaces a question, request identity or retained answer.
    func prepare(force: Bool = false) {
        guard let transport, let sessionID else { availability = .disabled; return }
        switch availability {
        case .checking: return
        case .enabled, .disabled: if !force { return }
        case .unknown, .failed: break
        }
        availability = .checking
        capabilityTask = Task { [weak self] in
            do {
                let value = try await transport.capabilities()
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                try OwnerQuestionValidator.capabilities(value)
                self.availability = value.questionsEnabled ? .enabled(limit: value.maximumQuestionCharacters) : .disabled
                self.researchEnabled = value.researchEnabled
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
        if thread.turns.contains(where: { !$0.phase.isKnownTerminal }) { return .busy }
        if thread.turns.count >= Self.maxTurns { return .limitReached }
        if OwnerQuestionValidator.question(thread.text, limit: limit) == nil { return .invalid }
        return nil
    }

    func canStartNewQuestion(symbol: String, versionID: String) -> Bool {
        let turns = thread(symbol, versionID).turns
        return turns.count == Self.maxTurns && turns.allSatisfy { $0.phase.isKnownTerminal }
    }

    /// Local navigation only: no transport, new request identity or paid work.
    @discardableResult func startNewQuestion(symbol: String, versionID: String) -> Bool {
        let key = ThreadKey(symbol: symbol, versionID: versionID)
        guard canStartNewQuestion(symbol: symbol, versionID: versionID), var thread = threads[key] else { return false }
        thread.history.append(contentsOf: thread.turns)
        thread.turns = []
        thread.text = ""
        trimCompletedHistory(&thread)
        threads[key] = thread
        return true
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

    /// Sends a question that may not have arrived again, with the same request id and body.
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

    /// The person asks a question whose job failed again. This is a new request with a new id,
    /// and takes the failed turn's place rather than adding one. Never automatic.
    func askAgain(_ turnID: String, draft: OwnerDraft) {
        let key = ThreadKey(symbol: draft.company.symbol, versionID: draft.versionId)
        guard let old = turn(turnID, key), case .failed = old.phase,
              transport != nil, case .enabled = availability,
              thread(key.symbol, key.versionID).turns.allSatisfy({ $0.phase.isKnownTerminal }) else { return }
        let replacement = Turn(id: UUID().uuidString.lowercased(), question: old.question, askedAt: now(), phase: .sending)
        guard var thread = threads[key], let index = thread.turns.firstIndex(where: { $0.id == turnID }) else { return }
        thread.history.append(old)
        thread.turns[index] = replacement
        trimCompletedHistory(&thread)
        threads[key] = thread
        send(replacement.id, key: key, draft: draft)
    }

    /// Copies text for later without dropping a possibly admitted request identity.
    func edit(_ turnID: String, symbol: String, versionID: String) {
        let key = ThreadKey(symbol: symbol, versionID: versionID)
        guard var thread = threads[key], let index = thread.turns.firstIndex(where: { $0.id == turnID }),
              case .notSent = thread.turns[index].phase else { return }
        thread.text = thread.turns[index].question
        threads[key] = thread
    }

    // MARK: Private

    private func turn(_ id: String, _ key: ThreadKey) -> Turn? { threads[key]?.turns.first { $0.id == id } }

    private func update(_ id: String, _ key: ThreadKey, _ change: (inout Turn) -> Void) {
        guard var thread = threads[key], let index = thread.turns.firstIndex(where: { $0.id == id }) else { return }
        change(&thread.turns[index])
        trimCompletedHistory(&thread)
        threads[key] = thread
    }

    private func trimCompletedHistory(_ thread: inout Thread) {
        let room = max(0, Self.maxCompletedTurns - thread.turns.filter { $0.phase.isKnownTerminal }.count)
        // Retrying an earlier terminal turn can make current positions differ
        // from request chronology. Keep the newest requests, with stable ties.
        let chronological = thread.history.enumerated().sorted {
            $0.element.askedAt == $1.element.askedAt ? $0.offset < $1.offset : $0.element.askedAt < $1.element.askedAt
        }
        thread.history = chronological.suffix(room).map(\.element)
    }

    private func send(_ turnID: String, key: ThreadKey, draft: OwnerDraft) {
        guard let transport, let sessionID, let turn = turn(turnID, key) else { return }
        let question = turn.question
        let submission = OwnerQuestionSubmission(requestId: turn.id, symbol: key.symbol, versionId: key.versionID, question: question)
        tasks[turnID]?.cancel()
        tasks[turnID] = Task { [weak self] in
            do {
                let job = try await transport.submitQuestion(submission)
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                try OwnerQuestionValidator.validate(job, requestID: turnID, question: question, draft: draft)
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

    /// Polls the job on the `pollDelays` schedule inside `pollingWindow`. A receipt that fails validation
    /// marks the turn rejected; a transport error marks it lost contact; running out of time leaves a
    /// queued or running turn as `stillPending` for the person to check again.
    private func poll(_ turnID: String, jobID: String, key: ThreadKey, draft: OwnerDraft) {
        guard let transport, let sessionID, let question = turn(turnID, key)?.question else { return }
        let delays = pollDelays, sleep = sleep, monotonic = monotonic
        let deadline = monotonic() + pollingWindow
        tasks[turnID]?.cancel()
        tasks[turnID] = Task { [weak self] in
            for delay in delays {
                let components = delay.components
                let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
                guard deadline - monotonic() >= seconds else { break }
                do { try await sleep(delay) } catch { return }
                guard !Task.isCancelled else { return }
                guard monotonic() < deadline else { break }
                do {
                    let job = try await transport.job(jobID)
                    guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                    guard job.jobId == jobID else { throw OwnerQuestionError.invalidJob }
                    try OwnerQuestionValidator.validate(job, requestID: turnID, question: question, draft: draft)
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

    private func apply(_ job: OwnerAssistantJob, _ turnID: String, _ key: ThreadKey) {
        update(turnID, key) { turn in
            turn.jobID = job.jobId
            turn.updatedAt = job.updatedAt
            switch job.state {
            case .queued: turn.phase = .queued
            case .running: turn.phase = .running
            case .succeeded:
                turn.answer = job.answer
                turn.phase = job.answer?.answerStatus == .insufficientEvidence ? .insufficientEvidence : .answered
            case .failed: turn.phase = .failed(job.error?.message ?? "The question could not be answered.")
            case .blocked: turn.phase = .blocked(job.error?.message ?? "The question was not run.")
            }
        }
    }

    static func message(_ error: Error) -> String {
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
