//
//  OwnerResearchJobStore.swift
//  Kea
//
//  Explicit "create research" jobs for a selected filing, sent through the owner server's assistant API
//  (`assistant/v1/research`, then polled via `assistant/v1/jobs`). Tracks one current attempt plus a
//  short verified history per source (at most 32 sources, 4 history entries). Memory-only; reset when
//  the owner session changes. Used by OwnerResearchJobViews.
//  Design: docs/design/analyst.md
//

import Foundation
import Combine

/// Explicit research generation for one selected filing. Memory-only for one owner session.
/// A view appearing, a capability check or a status check never submits generation.
@MainActor
final class OwnerResearchJobStore: ObservableObject {
    enum Availability: Equatable { case unknown, checking, enabled, disabled, failed(String) }

    struct SourceKey: Hashable {
        let symbol: String
        let filingID: String
        let previousVersionID: String?
    }

    enum Phase: Equatable {
        case sending, queued, running, ready
        case failed(OwnerJobError), blocked(OwnerJobError)
        /// The server may have admitted the original request; only same-ID resend is safe.
        case notSent(String)
        case lostContact(String), stillPending, rejected(String)
        var isKnownTerminal: Bool {
            switch self { case .ready, .failed, .blocked: true; default: false }
        }
    }

    struct Attempt: Identifiable, Equatable {
        let id: String
        let askedAt: Date
        var phase: Phase
        var jobID: String?
        var updatedAt: String?
        var result: OwnerResearchJobResult?
    }

    struct Entry: Equatable {
        var current: Attempt
        /// Verified terminal receipts only. Unknown requests are never evicted.
        var history: [Attempt] = []
    }

    static let maximumSources = 32
    static let maximumHistory = 4
    @Published private(set) var availability = Availability.unknown
    @Published private(set) var entries: [SourceKey: Entry] = [:]
    private(set) var sessionID: UUID?
    private var transport: OwnerAssistantTransport?
    private var capabilityTask: Task<Void, Never>?
    private var tasks: [SourceKey: Task<Void, Never>] = [:]
    private let now: () -> Date
    private let monotonic: () -> TimeInterval
    private let sleep: (TimeInterval) async throws -> Void
    let pollDelays: [TimeInterval]
    let pollingWindow: TimeInterval

    init(now: @escaping () -> Date = Date.init,
         monotonic: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         pollDelays: [TimeInterval] = [1, 1, 2, 2, 3, 3, 5, 5, 5, 5, 8, 8, 8, 8, 10, 10],
         pollingWindow: TimeInterval = 90) {
        precondition(!pollDelays.isEmpty && pollDelays.count <= 32 && pollDelays.allSatisfy { $0.isFinite && (1...10).contains($0) })
        precondition(pollingWindow.isFinite && (1...90).contains(pollingWindow))
        self.now = now; self.monotonic = monotonic; self.sleep = sleep
        self.pollDelays = pollDelays; self.pollingWindow = pollingWindow
    }

    func hasTransport(for sessionID: UUID) -> Bool { self.sessionID == sessionID && transport != nil }

    func adopt(sessionID: UUID, transport: OwnerAssistantTransport?) {
        if self.sessionID != sessionID || transport == nil {
            capabilityTask?.cancel(); capabilityTask = nil
            tasks.values.forEach { $0.cancel() }; tasks = [:]
            entries = [:]; availability = .unknown
        }
        self.sessionID = sessionID; self.transport = transport
    }

    /// Canonical filing identity, bound to the supplied company before any request is created.
    static func key(company: ResearchCompany, filingID: String, previousVersionID: String?) -> SourceKey? {
        guard ResearchCompanyValidator.validSymbol(company.symbol),
              company.cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil,
              UInt64(company.cik).map({ $0 > 0 }) == true,
              filingID.range(of: "\\Asec:" + company.cik + #":[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
              previousVersionID.map(OwnerResearchValidator.versionID) ?? true else { return nil }
        return SourceKey(symbol: company.symbol, filingID: filingID, previousVersionID: previousVersionID)
    }

    func entry(company: ResearchCompany, filingID: String, previousVersionID: String?) -> Entry? {
        guard let key = Self.key(company: company, filingID: filingID, previousVersionID: previousVersionID) else { return nil }
        return entries[key]
    }

    /// Free capability read. A disabled server can be explicitly checked again after configuration.
    func prepare(force: Bool = false) {
        guard let transport, let sessionID else { availability = .disabled; return }
        if availability == .checking { return }
        if !force { switch availability { case .enabled, .disabled: return; default: break } }
        availability = .checking
        capabilityTask = Task { [weak self] in
            do {
                let value = try await transport.capabilities()
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                try OwnerQuestionValidator.capabilities(value)
                self.availability = value.researchEnabled ? .enabled : .disabled
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                self.availability = .failed(Self.message(error))
            }
            self?.capabilityTask = nil
        }
    }

    func canCreate(company: ResearchCompany, filingID: String, previousVersionID: String?) -> Bool {
        guard availability == .enabled, transport != nil,
              let key = Self.key(company: company, filingID: filingID, previousVersionID: previousVersionID) else { return false }
        return entries[key] == nil && entries.count < Self.maximumSources
    }

    /// Called only by the explicit Create button. Existing requests, including failed ones,
    /// are not silently replaced by another view appearance or another Create call.
    func create(company: ResearchCompany, filingID: String, previousVersionID: String?) {
        guard canCreate(company: company, filingID: filingID, previousVersionID: previousVersionID),
              let key = Self.key(company: company, filingID: filingID, previousVersionID: previousVersionID) else { return }
        entries[key] = Entry(current: Attempt(id: UUID().uuidString.lowercased(), askedAt: now(), phase: .sending))
        send(key)
    }

    /// A new, explicit attempt is permitted only after a verified terminal failure/block.
    /// The server independently decides whether this plan can run, reuse a result or remain blocked.
    func requestAgain(company: ResearchCompany, filingID: String, previousVersionID: String?) {
        guard availability == .enabled, transport != nil,
              let key = Self.key(company: company, filingID: filingID, previousVersionID: previousVersionID), var entry = entries[key] else { return }
        switch entry.current.phase { case .failed, .blocked: break; default: return }
        entry.history.append(entry.current)
        entry.history = Array(entry.history.suffix(Self.maximumHistory))
        entry.current = Attempt(id: UUID().uuidString.lowercased(), askedAt: now(), phase: .sending)
        entries[key] = entry
        send(key)
    }

    /// Safe replay after a possibly admitted POST: exact same request ID and body.
    func resend(company: ResearchCompany, filingID: String, previousVersionID: String?) {
        guard let key = Self.key(company: company, filingID: filingID, previousVersionID: previousVersionID),
              let entry = entries[key], case .notSent = entry.current.phase else { return }
        update(key, requestID: entry.current.id) { $0.phase = .sending }
        send(key)
    }

    /// Reads an existing job; never submits another one.
    func checkAgain(company: ResearchCompany, filingID: String, previousVersionID: String?) {
        guard let key = Self.key(company: company, filingID: filingID, previousVersionID: previousVersionID),
              let current = entries[key]?.current, let jobID = current.jobID else { return }
        switch current.phase { case .lostContact, .stillPending, .rejected: break; default: return }
        update(key, requestID: current.id) { $0.phase = .queued }
        poll(key, requestID: current.id, jobID: jobID)
    }

    private func update(_ key: SourceKey, requestID: String, _ change: (inout Attempt) -> Void) {
        guard var entry = entries[key], entry.current.id == requestID else { return }
        change(&entry.current); entries[key] = entry
    }

    private func validate(_ job: OwnerAssistantJob, key: SourceKey, requestID: String, jobID: String? = nil) throws {
        try OwnerQuestionValidator.validate(job, requestID: requestID, symbol: key.symbol, previousVersionID: key.previousVersionID)
        if let jobID, job.jobId != jobID { throw OwnerQuestionError.invalidJob }
        guard let created = ResearchDate.parse(job.createdAt), let updated = ResearchDate.parse(job.updatedAt), updated >= created else { throw OwnerQuestionError.invalidJob }
        if let result = job.research {
            guard Data(result.eventId.utf8) == Data(key.filingID.utf8),
                  let checked = ResearchDate.parse(result.sourceCheckedAt), checked <= updated,
                  (key.previousVersionID == nil) == (result.changeKind == .initialResearch),
                  (result.versionId == key.previousVersionID) == (result.changeKind == .unchanged) else { throw OwnerQuestionError.invalidJob }
        }
    }

    private func send(_ key: SourceKey) {
        guard let transport, let sessionID, let current = entries[key]?.current else { return }
        let requestID = current.id
        let submission = OwnerResearchSubmission(requestId: requestID, symbol: key.symbol, filingId: key.filingID, previousVersionId: key.previousVersionID)
        tasks[key]?.cancel()
        tasks[key] = Task { [weak self] in
            do {
                let job = try await transport.submitResearch(submission)
                guard let self, !Task.isCancelled, self.sessionID == sessionID, self.entries[key]?.current.id == requestID else { return }
                try self.validate(job, key: key, requestID: requestID)
                self.apply(job, key: key, requestID: requestID)
                if !job.state.isFinal { self.poll(key, requestID: requestID, jobID: job.jobId) }
                else { self.tasks[key] = nil }
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                self.update(key, requestID: requestID) { $0.phase = error is OwnerQuestionError ? .rejected(Self.message(error)) : .notSent(Self.message(error)) }
                self.tasks[key] = nil
            }
        }
    }

    private func poll(_ key: SourceKey, requestID: String, jobID: String) {
        guard let transport, let sessionID else { return }
        let delays = pollDelays, deadline = monotonic() + pollingWindow, sleep = sleep, monotonic = monotonic
        tasks[key]?.cancel()
        tasks[key] = Task { [weak self] in
            for delay in delays {
                guard deadline - monotonic() >= delay else { break }
                do { try await sleep(delay) } catch { return }
                guard !Task.isCancelled, monotonic() < deadline else { break }
                do {
                    let job = try await transport.job(jobID)
                    guard let self, !Task.isCancelled, self.sessionID == sessionID, self.entries[key]?.current.id == requestID else { return }
                    try self.validate(job, key: key, requestID: requestID, jobID: jobID)
                    self.apply(job, key: key, requestID: requestID)
                    if job.state.isFinal { self.tasks[key] = nil; return }
                } catch {
                    guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
                    self.update(key, requestID: requestID) { $0.phase = error is OwnerQuestionError ? .rejected(Self.message(error)) : .lostContact(Self.message(error)) }
                    self.tasks[key] = nil; return
                }
            }
            guard let self, !Task.isCancelled, self.sessionID == sessionID else { return }
            self.update(key, requestID: requestID) { if $0.phase == .queued || $0.phase == .running { $0.phase = .stillPending } }
            self.tasks[key] = nil
        }
    }

    private func apply(_ job: OwnerAssistantJob, key: SourceKey, requestID: String) {
        update(key, requestID: requestID) { attempt in
            attempt.jobID = job.jobId; attempt.updatedAt = job.updatedAt
            switch job.state {
            case .queued: attempt.phase = .queued
            case .running: attempt.phase = .running
            case .succeeded: attempt.result = job.research; attempt.phase = .ready
            case .failed: attempt.phase = .failed(job.error ?? .init(code: "generation_failed", message: "The research request did not finish."))
            case .blocked: attempt.phase = .blocked(job.error ?? .init(code: "needs_source_selection", message: "This filing needs supported source selection."))
            }
        }
    }

    static func message(_ error: Error) -> String {
        if let error = error as? OwnerQuestionError { return error.errorDescription ?? "The research response could not be verified." }
        if let error = error as? OwnerResearchError {
            switch error {
            case .offline, .timedOut: return "The private server could not be reached. This request's identity is kept; no new attempt was made."
            case .authenticationRequired: return "Reconnect the private workspace. The request remains on the server if it was admitted."
            default: break
            }
        }
        return "The research request could not be read. Existing briefs and original sources are unchanged."
    }
}
