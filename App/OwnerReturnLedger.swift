//
//  OwnerReturnLedger.swift
//  Kea
//
//  `OwnerReturnLedger` remembers, per owner-server origin and company, which private brief versions the
//  owner has read, so the desk can say whether a stored brief is new, about a different filing, or
//  already seen. Stored in `owner-return.json` through a `ResearchFileStore`, with bounded sizes
//  (8 origins, 100 companies, 8 seen versions each) and a closed-schema check on read.
//  Design: docs/design/ios-app.md
//

import Foundation
import Combine

/// Device-local read markers for one explicit server origin, not a user account,
/// source monitor, saved draft or question history. No source text or secrets.
@MainActor final class OwnerReturnLedger: ObservableObject {
    enum Assessment: Equatable { case firstReady, differentFiling, sameFiling, seen, olderOrUncertain, unavailable }
    private struct Read: Codable, Equatable {
        let versionID: String
        let eventID: String
        let generatedAt: String
        let readAt: Double
    }
    private struct Company: Codable {
        let companyID: String
        var highest: Read
        var seen: [Read]
    }
    private struct Origin: Codable {
        let origin: String
        var companies: [Company]
    }
    private struct State: Codable {
        let schema: String
        var origins: [Origin]
    }
    static let filename = "owner-return.json"
    static let maximumOrigins = 8
    static let maximumCompanies = 100
    static let maximumSeen = 8
    private static let maximumBytes = 4_000_000
    @Published private var state = State(schema: "owner-return-v1", origins: [])
    @Published private(set) var warning: String?
    private let files: ResearchFileStore
    private let now: () -> Date
    private var writeBlocked = false
    private var diskSnapshot: Data?

    init(files: ResearchFileStore, now: @escaping () -> Date = Date.init) {
        self.files = files; self.now = now
        let url = files.url(Self.filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let bytes = try Self.boundedRead(url)
            try Self.closedJSON(bytes)
            let value = try JSONDecoder().decode(State.self, from: bytes)
            guard Self.valid(value) else { throw OwnerResearchError.invalidResponse }
            state = value
            diskSnapshot = bytes
        } catch {
            // Keep corrupt/newer-schema/user files byte-for-byte in place. This
            // ledger never grants itself permission to replace unreadable data.
            writeBlocked = true
            warning = "Private read markers could not be opened. The original file is preserved and will not be overwritten; return comparisons are unavailable."
        }
    }

    func assessment(origin: String, companyID: String, summary: OwnerDraftSummary) -> Assessment {
        guard !writeBlocked, Self.canonical(origin), Self.valid(companyID: companyID, versionID: summary.versionId,
              eventID: summary.eventId, generatedAt: summary.generatedAt), let date = Self.date(summary.generatedAt), date <= now() else { return .unavailable }
        guard let company = state.origins.first(where: { $0.origin == origin })?.companies.first(where: { $0.companyID == companyID }) else { return .firstReady }
        if let seen = company.seen.first(where: { $0.versionID == summary.versionId }) {
            return seen.eventID == summary.eventId && seen.generatedAt == summary.generatedAt ? .seen : .olderOrUncertain
        }
        guard let highest = Self.date(company.highest.generatedAt), date > highest else { return .olderOrUncertain }
        return summary.eventId == company.highest.eventID ? .sameFiling : .differentFiling
    }

    /// Call only for a reader actually in front, with an origin-bound verified
    /// draft. The caller must not infer saved-copy origin from a new connection.
    @discardableResult func markRead(_ draft: OwnerDraft, origin: String) -> Bool {
        guard !writeBlocked, Self.canonical(origin) else { return false }
        let at = now()
        guard (try? OwnerResearchValidator.validate(draft, now: at)) != nil,
              Self.valid(companyID: draft.company.cik, versionID: draft.versionId, eventID: draft.eventId,
                         generatedAt: draft.provenance.completedAt) else { return false }
        let read = Read(versionID: draft.versionId, eventID: draft.eventId, generatedAt: draft.provenance.completedAt,
                        readAt: at.timeIntervalSince1970)
        guard Self.valid(read, companyID: draft.company.cik) else { return false }
        var next = state
        if !next.origins.contains(where: { $0.origin == origin }) { next.origins.append(Origin(origin: origin, companies: [])) }
        let oi = next.origins.firstIndex(where: { $0.origin == origin })!
        if let ci = next.origins[oi].companies.firstIndex(where: { $0.companyID == draft.company.cik }) {
            var company = next.origins[oi].companies[ci]
            if let old = company.seen.first(where: { $0.versionID == read.versionID }) {
                // Reopening keeps the original read time and never changes a
                // version's immutable filing/generation metadata.
                return old.eventID == read.eventID && old.generatedAt == read.generatedAt
            }
            if Self.date(read.generatedAt)! > Self.date(company.highest.generatedAt)! { company.highest = read }
            company.seen.append(read)
            let others = company.seen.filter { $0.versionID != company.highest.versionID }.sorted {
                let l = Self.date($0.generatedAt)!, r = Self.date($1.generatedAt)!
                return l == r ? $0.versionID < $1.versionID : l > r
            }
            company.seen = [company.highest] + others.prefix(Self.maximumSeen - 1)
            next.origins[oi].companies[ci] = company
        } else {
            next.origins[oi].companies.append(Company(companyID: draft.company.cik, highest: read, seen: [read]))
        }
        next.origins[oi].companies.sort {
            if ($0.companyID == draft.company.cik) != ($1.companyID == draft.company.cik) { return $0.companyID == draft.company.cik }
            let l = $0.seen.map(\.readAt).max()!, r = $1.seen.map(\.readAt).max()!
            return l == r ? $0.companyID < $1.companyID : l > r
        }
        next.origins[oi].companies = Array(next.origins[oi].companies.prefix(Self.maximumCompanies))
        next.origins.sort {
            if ($0.origin == origin) != ($1.origin == origin) { return $0.origin == origin }
            let l = $0.companies.flatMap(\.seen).map(\.readAt).max()!, r = $1.companies.flatMap(\.seen).map(\.readAt).max()!
            return l == r ? $0.origin < $1.origin : l > r
        }
        next.origins = Array(next.origins.prefix(Self.maximumOrigins))
        guard Self.valid(next) else { return false }
        do {
            let current = FileManager.default.fileExists(atPath: files.url(Self.filename).path) ? try Self.boundedRead(files.url(Self.filename)) : nil
            guard current == diskSnapshot else { throw OwnerResearchError.invalidResponse }
        } catch {
            writeBlocked = true
            warning = "Private read markers changed or became unreadable. That file is preserved and will not be overwritten; return comparisons are unavailable until it can be opened again."
            return false
        }
        state = next
        do {
            guard try JSONEncoder().encode(next).count <= Self.maximumBytes else { throw OwnerResearchError.invalidResponse }
            try files.save(next, to: Self.filename)
            diskSnapshot = try Self.boundedRead(files.url(Self.filename))
            warning = nil
        } catch {
            warning = "Private read markers could not be saved. They remain in this session, but reopening the app may forget those read markers. Saved research is unchanged."
        }
        return true
    }

    private static func canonical(_ origin: String) -> Bool {
        OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress: origin) == origin
    }
    private static func boundedRead(_ url: URL) throws -> Data {
        let stream = try FileHandle(forReadingFrom: url)
        defer { try? stream.close() }
        let bytes = try stream.read(upToCount: maximumBytes + 1) ?? Data()
        guard bytes.count <= maximumBytes else { throw OwnerResearchError.invalidResponse }
        return bytes
    }
    private static let secondsClock = ISO8601DateFormatter()
    private static let fractionalClock: ISO8601DateFormatter = {
        let value = ISO8601DateFormatter(); value.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return value
    }()
    private static func date(_ value: String) -> Date? {
        guard value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,9})?Z\z"#, options: .regularExpression) != nil else { return nil }
        guard let parsed = fractionalClock.date(from: value) ?? secondsClock.date(from: value),
              secondsClock.string(from: parsed).prefix(19) == value.prefix(19) else { return nil }
        return parsed
    }
    private static func valid(companyID: String, versionID: String, eventID: String, generatedAt: String) -> Bool {
        companyID.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil &&
        OwnerResearchValidator.versionID(versionID) &&
        eventID.range(of: "\\Asec:" + companyID + ":[0-9]{10}-[0-9]{2}-[0-9]{6}\\z", options: .regularExpression) != nil && date(generatedAt) != nil
    }
    private static func valid(_ read: Read, companyID: String) -> Bool {
        valid(companyID: companyID, versionID: read.versionID, eventID: read.eventID, generatedAt: read.generatedAt) &&
        read.readAt.isFinite && read.readAt >= 0 && read.readAt < 253_402_300_800 && read.readAt >= date(read.generatedAt)!.timeIntervalSince1970
    }
    private static func valid(_ state: State) -> Bool {
        guard state.schema == "owner-return-v1", state.origins.count <= maximumOrigins,
              Set(state.origins.map(\.origin)).count == state.origins.count else { return false }
        return state.origins.allSatisfy { origin in
            canonical(origin.origin) && !origin.companies.isEmpty && origin.companies.count <= maximumCompanies &&
            Set(origin.companies.map(\.companyID)).count == origin.companies.count && origin.companies.allSatisfy { company in
                !company.seen.isEmpty && company.seen.count <= maximumSeen &&
                Set(company.seen.map(\.versionID)).count == company.seen.count &&
                valid(company.highest, companyID: company.companyID) && company.seen.contains(company.highest) && company.seen.allSatisfy {
                    valid($0, companyID: company.companyID) && date($0.generatedAt)! <= date(company.highest.generatedAt)!
                }
            }
        }
    }
    private static func closedJSON(_ data: Data) throws {
        func object(_ raw: Any, _ fields: Set<String>) throws -> [String: Any] {
            guard let value = raw as? [String: Any], Set(value.keys) == fields else { throw OwnerResearchError.invalidResponse }
            return value
        }
        func array(_ raw: Any?, _ maximum: Int) throws -> [Any] {
            guard let value = raw as? [Any], value.count <= maximum else { throw OwnerResearchError.invalidResponse }
            return value
        }
        func read(_ raw: Any) throws { _ = try object(raw, ["versionID", "eventID", "generatedAt", "readAt"]) }
        let state = try object(JSONSerialization.jsonObject(with: data), ["schema", "origins"])
        for raw in try array(state["origins"], maximumOrigins) {
            let origin = try object(raw, ["origin", "companies"])
            for raw in try array(origin["companies"], maximumCompanies) {
                let company = try object(raw, ["companyID", "highest", "seen"])
                guard let highest = company["highest"] else { throw OwnerResearchError.invalidResponse }
                try read(highest)
                for raw in try array(company["seen"], maximumSeen) { try read(raw) }
            }
        }
    }
}
