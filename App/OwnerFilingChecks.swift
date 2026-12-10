//
//  OwnerFilingChecks.swift
//  Kea
//
//  Models, validation and state for the on-demand SEC filing check (`sec-disclosure-check-v1` receipts
//  from the owner route `owner/v1/filings`). Every record decodes only with its exact closed key set.
//  `OwnerFilingCheckValidator` checks the receipt against the requested symbols and the owner registry
//  (also provides the strict `timestamp` parser used across the app); `OwnerFilingCheckStore` keeps a
//  per-session baseline so a later check can say which filings are new since the previous one.
//  Design: docs/design/monitoring-and-alerts.md
//

import Foundation
import Combine

// Metadata only. These records never become a ResearchBrief or an approved source receipt.
private struct FilingFieldKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
/// Rejects a record unless its keys are exactly `fields` (no missing and no extra keys).
private func filingFields(_ decoder: Decoder, _ fields: Set<String>) throws {
    let values = try decoder.container(keyedBy: FilingFieldKey.self)
    guard Set(values.allKeys.map(\.stringValue)) == fields else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A complete closed filing-check record is required."))
    }
}

// MARK: - Receipt models

/// One filing in a check result: SEC accession-based id, form, publication time and primary document URL.
struct OwnerFilingDescriptor: Codable, Hashable {
    let filingId: String
    let form: String
    let publishedAt: String
    let primaryUrl: String
    private enum CodingKeys: String, CodingKey { case filingId, form, publishedAt, primaryUrl }
    init(from decoder: Decoder) throws {
        try filingFields(decoder, ["filingId", "form", "publishedAt", "primaryUrl"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filingId = try c.decode(String.self, forKey: .filingId)
        form = try c.decode(String.self, forKey: .form)
        publishedAt = try c.decode(String.self, forKey: .publishedAt)
        primaryUrl = try c.decode(String.self, forKey: .primaryUrl)
    }
}

/// One issuer's result. `status` is "unseen" (success) or "failed"; `acquisition` says whether metadata
/// came from the network, a cached snapshot or is unknown. `currentFilingIds` becomes the next baseline.
struct OwnerFilingCheckIssuer: Codable, Hashable {
    let companyCik: String
    let symbols: [String]
    let status: String
    let attemptStartedAt: String
    let attemptCompletedAt: String?
    let metadataRetrievedAt: String?
    let acquisition: String
    let sourceCheckedAt: String?
    let cachedRetrievedAt: String?
    let items: [OwnerFilingDescriptor]
    let currentFilingIds: [String]
    let hasMore: Bool?
    let errorCode: String?
    private enum CodingKeys: String, CodingKey {
        case companyCik, symbols, status, attemptStartedAt, attemptCompletedAt, metadataRetrievedAt
        case acquisition, sourceCheckedAt, cachedRetrievedAt, items, currentFilingIds, hasMore, errorCode
    }
    init(from decoder: Decoder) throws {
        try filingFields(decoder, ["companyCik", "symbols", "status", "attemptStartedAt", "attemptCompletedAt", "metadataRetrievedAt", "acquisition", "sourceCheckedAt", "cachedRetrievedAt", "items", "currentFilingIds", "hasMore", "errorCode"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        companyCik = try c.decode(String.self, forKey: .companyCik)
        symbols = try c.decode([String].self, forKey: .symbols)
        status = try c.decode(String.self, forKey: .status)
        attemptStartedAt = try c.decode(String.self, forKey: .attemptStartedAt)
        attemptCompletedAt = try c.decodeIfPresent(String.self, forKey: .attemptCompletedAt)
        metadataRetrievedAt = try c.decodeIfPresent(String.self, forKey: .metadataRetrievedAt)
        acquisition = try c.decode(String.self, forKey: .acquisition)
        sourceCheckedAt = try c.decodeIfPresent(String.self, forKey: .sourceCheckedAt)
        cachedRetrievedAt = try c.decodeIfPresent(String.self, forKey: .cachedRetrievedAt)
        items = try c.decode([OwnerFilingDescriptor].self, forKey: .items)
        currentFilingIds = try c.decode([String].self, forKey: .currentFilingIds)
        hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore)
        errorCode = try c.decodeIfPresent(String.self, forKey: .errorCode)
    }
}

/// The filing-id window per issuer CIK the server says to compare against next time.
struct OwnerFilingBaseline: Codable, Hashable {
    let schema: String
    let issuers: [String: [String]]
    private enum CodingKeys: String, CodingKey { case schema, issuers }
    init(from decoder: Decoder) throws {
        try filingFields(decoder, ["schema", "issuers"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decode(String.self, forKey: .schema)
        issuers = try c.decode([String: [String]].self, forKey: .issuers)
    }
}

/// Usage terms attached to the receipt. The validator requires model use, excerpts and derivatives all off.
struct OwnerFilingPermissions: Codable, Hashable {
    let basis: String
    let modelUse: Bool
    let excerptDisplay: Bool
    let derivativeDisplay: Bool
    private enum CodingKeys: String, CodingKey { case basis, modelUse, excerptDisplay, derivativeDisplay }
    init(from decoder: Decoder) throws {
        try filingFields(decoder, ["basis", "modelUse", "excerptDisplay", "derivativeDisplay"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        basis = try c.decode(String.self, forKey: .basis)
        modelUse = try c.decode(Bool.self, forKey: .modelUse)
        excerptDisplay = try c.decode(Bool.self, forKey: .excerptDisplay)
        derivativeDisplay = try c.decode(Bool.self, forKey: .derivativeDisplay)
    }
}

/// The full check response: results in the same issuer order as requested, the next baseline and warnings.
struct OwnerFilingCheckReceipt: Codable, Hashable {
    let schema: String
    let scope: String
    let results: [OwnerFilingCheckIssuer]
    let nextBaseline: OwnerFilingBaseline
    let permissions: OwnerFilingPermissions
    let warnings: [String]
    private enum CodingKeys: String, CodingKey { case schema, scope, results, nextBaseline, permissions, warnings }
    init(from decoder: Decoder) throws {
        try filingFields(decoder, ["schema", "scope", "results", "nextBaseline", "permissions", "warnings"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decode(String.self, forKey: .schema)
        scope = try c.decode(String.self, forKey: .scope)
        results = try c.decode([OwnerFilingCheckIssuer].self, forKey: .results)
        nextBaseline = try c.decode(OwnerFilingBaseline.self, forKey: .nextBaseline)
        permissions = try c.decode(OwnerFilingPermissions.self, forKey: .permissions)
        warnings = try c.decode([String].self, forKey: .warnings)
    }
}

/// User-facing failures. A failed check keeps the previous successful snapshot.
enum OwnerFilingCheckError: LocalizedError {
    case invalidSelection, invalidReceipt, unavailable
    var errorDescription: String? {
        switch self {
        case .invalidSelection: "Choose one through five distinct companies from the connected owner registry."
        case .invalidReceipt: "The filing-check receipt could not be verified. The previous successful snapshot was kept."
        case .unavailable: "Filing checks are unavailable in this owner session. Original company filings remain separate."
        }
    }
}

// MARK: - Validation

/// Receipt and registry validation. Limits: 1 to 100 registry companies, 1 to 5 distinct symbols per
/// check, at most 100 filings per issuer, forms from a fixed list, and primary URLs that must sit under
/// the filing's own EDGAR archive folder.
enum OwnerFilingCheckValidator {
    private static func matches(_ value: String, _ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
    private static func text(_ value: String, _ maximum: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.unicodeScalars.count <= maximum
    }
    static func registry(_ companies: [ResearchCompany]) throws {
        guard (1...100).contains(companies.count) else { throw OwnerFilingCheckError.invalidSelection }
        try ResearchCompanyValidator.validate(companies)
        guard companies.allSatisfy({ text($0.name, 300) && UInt64($0.cik).map { $0 > 0 } == true }) else {
            throw OwnerFilingCheckError.invalidSelection
        }
    }
    /// Groups requested symbols by issuer CIK, in request order, so share classes are checked once.
    static func groups(symbols: [String], companies: [ResearchCompany]) throws -> [(cik: String, symbols: [String])] {
        try registry(companies)
        guard (1...5).contains(symbols.count), Set(symbols).count == symbols.count else { throw OwnerFilingCheckError.invalidSelection }
        var result: [(cik: String, symbols: [String])] = []
        for symbol in symbols {
            guard let company = companies.first(where: { $0.symbol == symbol }) else { throw OwnerFilingCheckError.invalidSelection }
            if let index = result.firstIndex(where: { $0.cik == company.cik }) { result[index].symbols.append(symbol) }
            else { result.append((company.cik, [symbol])) }
        }
        return result
    }
    static func validate(_ value: OwnerFilingCheckReceipt, symbols: [String], companies: [ResearchCompany], now: Date = Date()) throws {
        let expected = try groups(symbols: symbols, companies: companies)
        guard value.schema == "sec-disclosure-check-v1", value.scope == "at_most_100_supported_recent_filings_per_issuer",
              value.results.count == expected.count, value.nextBaseline.schema == "sec-disclosure-baseline-v1",
              text(value.permissions.basis, 500), !value.permissions.modelUse, !value.permissions.excerptDisplay, !value.permissions.derivativeDisplay,
              (1...20).contains(value.warnings.count), value.warnings.allSatisfy({ text($0, 2000) }) else { throw OwnerFilingCheckError.invalidReceipt }
        var baselines: [String: [String]] = [:]
        let forms: Set<String> = ["8-K", "8-K/A", "10-Q", "10-Q/A", "10-K", "10-K/A", "20-F", "6-K", "S-1", "S-1/A", "424B4", "FWP", "8-A12B"]
        for (result, group) in zip(value.results, expected) {
            guard result.companyCik == group.cik, result.symbols == group.symbols,
                  let started = timestamp(result.attemptStartedAt), started <= now else { throw OwnerFilingCheckError.invalidReceipt }
            if result.status == "failed" {
                guard result.acquisition == "unavailable", result.metadataRetrievedAt == nil, result.sourceCheckedAt == nil,
                      result.cachedRetrievedAt == nil, result.items.isEmpty, result.currentFilingIds.isEmpty, result.hasMore == nil,
                      result.errorCode.map({ ["metadata_unavailable_or_invalid", "check_deadline_exceeded"].contains($0) }) == true,
                      result.attemptCompletedAt.map({ timestamp($0).map { $0 <= now } ?? false }) ?? true else { throw OwnerFilingCheckError.invalidReceipt }
                continue
            }
            // The GET deliberately sends no baseline: all successful server results must be unseen.
            guard result.status == "unseen", let completedRaw = result.attemptCompletedAt, let completed = timestamp(completedRaw),
                  started <= completed, completed <= now, let retrievedRaw = result.metadataRetrievedAt, let retrieved = timestamp(retrievedRaw),
                  retrieved <= completed, result.errorCode == nil, let more = result.hasMore,
                  result.currentFilingIds.count <= 100, Set(result.currentFilingIds).count == result.currentFilingIds.count,
                  result.items.map(\.filingId) == result.currentFilingIds, !more || result.currentFilingIds.count == 100 else { throw OwnerFilingCheckError.invalidReceipt }
            switch result.acquisition {
            case "network":
                guard result.sourceCheckedAt == retrievedRaw, result.cachedRetrievedAt == nil else { throw OwnerFilingCheckError.invalidReceipt }
            case "cached_snapshot":
                guard result.cachedRetrievedAt == retrievedRaw, result.sourceCheckedAt == nil else { throw OwnerFilingCheckError.invalidReceipt }
            case "unknown":
                guard result.cachedRetrievedAt == nil, result.sourceCheckedAt == nil else { throw OwnerFilingCheckError.invalidReceipt }
            default: throw OwnerFilingCheckError.invalidReceipt
            }
            for item in result.items {
                guard matches(item.filingId, "\\Asec:" + group.cik + #":[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#), forms.contains(item.form),
                      let published = timestamp(item.publishedAt, dateAllowed: true), published <= retrieved,
                      let issuer = UInt64(group.cik) else { throw OwnerFilingCheckError.invalidReceipt }
                let accession = item.filingId.split(separator: ":").last!.replacingOccurrences(of: "-", with: "")
                let prefix = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession)/"
                guard item.primaryUrl.hasPrefix(prefix) else { throw OwnerFilingCheckError.invalidReceipt }
                let filename = String(item.primaryUrl.dropFirst(prefix.count))
                guard matches(filename, #"\A[A-Za-z0-9_.-]{1,200}\z"#), filename != ".", filename != ".." else { throw OwnerFilingCheckError.invalidReceipt }
            }
            baselines[group.cik] = result.currentFilingIds
        }
        guard value.nextBaseline.issuers == baselines else { throw OwnerFilingCheckError.invalidReceipt }
    }

    // Strict calendar and offset checks; ISO8601DateFormatter alone can normalize invalid days.
    static func timestamp(_ value: String, dateAllowed: Bool = false) -> Date? {
        let dayOnly = dateAllowed && matches(value, #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#)
        guard dayOnly || value.utf8.count <= 40 && matches(value, #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+\-][0-9]{2}:[0-9]{2})\z"#) else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = value.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[0] > 0, let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let verified = calendar.dateComponents([.year,.month,.day], from: day)
        guard verified.year == parts[0], verified.month == parts[1], verified.day == parts[2] else { return nil }
        if dayOnly { return day }
        let time = value.dropFirst(11).prefix(8).split(separator: ":").compactMap { Int($0) }
        guard time.count == 3, time[0] < 24, time[1] < 60, time[2] < 60 else { return nil }
        let fraction = value.dropFirst(19).prefix(while: { $0 != "Z" && $0 != "+" && $0 != "-" })
        let seconds = fraction.isEmpty ? 0 : (Double("0" + String(fraction.prefix(17))) ?? 0)
        var offset = 0
        if !value.hasSuffix("Z") {
            let zone = value.suffix(6), hours = Int(value.suffix(5).prefix(2))!, minutes = Int(value.suffix(2))!
            guard hours < 24, minutes < 60 else { return nil }
            offset = (hours * 3600 + minutes * 60) * (zone.first == "+" ? 1 : -1)
        }
        return day.addingTimeInterval(Double(time[0] * 3600 + time[1] * 60 + time[2] - offset) + seconds)
    }
}

// MARK: - Check state

/// What one issuer's result means relative to this session's previous check: first snapshot, new
/// filings (listed in `items`), nothing new within the checked window, or failed.
struct OwnerFilingObservation: Identifiable, Equatable {
    enum State: Equatable { case firstSnapshot, newToLastCheck, noNewWithinCheckedWindow, failed }
    let receipt: OwnerFilingCheckIssuer
    let state: State
    let items: [OwnerFilingDescriptor]
    let previousSuccessful: OwnerFilingCheckIssuer?
    var companyCik: String { receipt.companyCik }
    var symbols: [String] { receipt.symbols }
    var id: String { companyCik }
}

/// Explicit actions only. Baselines are bounded issuer-ID windows, not a lifetime seen set.
@MainActor
final class OwnerFilingCheckStore: ObservableObject {
    typealias Checker = ([String]) async throws -> OwnerFilingCheckReceipt
    enum Phase: Equatable { case idle, checking, complete, failed(String) }
    struct Snapshot: Equatable {
        let phase: Phase
        let observations: [OwnerFilingObservation]
        let latestReceipt: OwnerFilingCheckReceipt?
    }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var observations: [OwnerFilingObservation] = []
    @Published private(set) var latestReceipt: OwnerFilingCheckReceipt?
    private var baseline: [String: Set<String>] = [:]
    private var successful: [String: OwnerFilingCheckIssuer] = [:]
    private var sessionID: UUID?
    private var companies: [ResearchCompany] = []
    private var checker: Checker?
    private var task: Task<Void, Never>?
    private var operation = UUID()
    private let now: () -> Date
    init(now: @escaping () -> Date = Date.init) { self.now = now }

    /// Use at presentation time as well as clearing on session change. An onChange callback
    /// may not have adopted the owner's new UUID yet; the prior session's text must stay hidden.
    func snapshot(for sessionID: UUID) -> Snapshot? {
        guard self.sessionID == sessionID, checker != nil else { return nil }
        return Snapshot(phase: phase, observations: observations, latestReceipt: latestReceipt)
    }

    func adopt(sessionID: UUID, companies: [ResearchCompany], checker: Checker?) {
        if self.sessionID != sessionID || self.companies != companies || checker == nil {
            cancel(); baseline = [:]; successful = [:]; observations = []; latestReceipt = nil; phase = .idle
        }
        self.sessionID = sessionID
        do {
            try OwnerFilingCheckValidator.registry(companies)
            // Readiness is private state used by snapshot(for:). Enabling the checker can
            // leave every @Published value unchanged, so announce it before that transition.
            if (self.checker == nil) != (checker == nil) { objectWillChange.send() }
            self.companies = companies; self.checker = checker
        }
        catch { self.companies = []; self.checker = nil; phase = .failed(OwnerFilingCheckError.invalidSelection.localizedDescription) }
    }
    func cancel() { task?.cancel(); task = nil; operation = UUID(); if phase == .checking { phase = latestReceipt == nil ? .idle : .complete } }

    func check(symbols: [String]) {
        cancel()
        guard let checker, let sessionID else { phase = .failed(OwnerFilingCheckError.unavailable.localizedDescription); return }
        do { _ = try OwnerFilingCheckValidator.groups(symbols: symbols, companies: companies) }
        catch { phase = .failed(OwnerFilingCheckError.invalidSelection.localizedDescription); return }
        let identifier = UUID(), registry = companies
        operation = identifier; phase = .checking
        task = Task { [weak self] in
            do {
                let receipt = try await checker(symbols)
                guard let self, !Task.isCancelled, self.sessionID == sessionID, self.operation == identifier else { return }
                try OwnerFilingCheckValidator.validate(receipt, symbols: symbols, companies: registry, now: self.now())
                self.observations = receipt.results.map { result in
                    let previous = self.successful[result.companyCik]
                    if result.status == "failed" { return OwnerFilingObservation(receipt: result, state: .failed, items: [], previousSuccessful: previous) }
                    let old = self.baseline[result.companyCik]
                    let additions = result.items.filter { !(old?.contains($0.filingId) ?? false) }
                    let state: OwnerFilingObservation.State = old == nil ? .firstSnapshot : (additions.isEmpty ? .noNewWithinCheckedWindow : .newToLastCheck)
                    self.baseline[result.companyCik] = Set(result.currentFilingIds)
                    self.successful[result.companyCik] = result
                    return OwnerFilingObservation(receipt: result, state: state, items: additions, previousSuccessful: previous)
                }
                self.latestReceipt = receipt; self.phase = .complete; self.task = nil
            } catch {
                guard let self, !Task.isCancelled, self.sessionID == sessionID, self.operation == identifier else { return }
                self.phase = .failed("The filing check did not complete. Previous successful snapshots were kept; no new source check is claimed.")
                self.task = nil
            }
        }
    }
}
