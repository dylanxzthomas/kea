//
//  ResearchPersistence.swift
//  Kea
//
//  Device-only reading state for the public feed: `ResearchLocalState` (followed symbols, saved snapshots,
//  read records, mode, server, onboarding flag; version 3) and `ResearchFileStore`, the JSON file helper
//  under Application Support (Research/, PrivateResearch/ for the owner) that moves unreadable files
//  aside instead of overwriting them. Foundation-only so fixture scripts can run it.
//  Design: docs/design/ios-app.md
//

import Foundation

// Local, device-only reading state. Foundation-only so scripts/native_fixture_check.swift
// can exercise migration and unreadable-file handling without UIKit.

/// A full copy of a brief exactly as it was when saved. Never rewritten by later feed versions.
struct SavedSnapshot: Codable, Identifiable, Hashable {
    var brief: ResearchBrief
    /// nil for snapshots migrated from the first local format, which did not record a save time.
    var savedAt: Date?
    var id: String { brief.id }
}

/// Opening a brief is recorded; it is not evidence of comprehension.
struct ReadRecord: Codable, Hashable {
    var firstOpenedAt: Date
    var lastOpenedAt: Date
    /// Approximate reading anchor (a section/claim identifier in the reader).
    var anchor: String?
    var viewedEvidence: [String] = []
}

/// Everything ResearchStore saves in `reading-state.json`. Older versions migrate on decode; a newer
/// version is treated as unreadable so it is preserved rather than dropped.
struct ResearchLocalState: Codable, Equatable {
    // Structured comparison snapshots need a new envelope version: older builds
    // must preserve an unreadable newer file rather than decode/drop its figures.
    static let currentVersion = 3

    var version = ResearchLocalState.currentVersion
    var symbols: [String] = ["NVDA", "MSFT"]
    var saved: [SavedSnapshot] = []
    var mode: FeedMode?
    var server = "http://127.0.0.1:8787"
    var reads: [String: ReadRecord] = [:]
    var onboardingComplete = false
    var todayAnchor: String?

    init() {}

    private enum CodingKeys: String, CodingKey { case version, symbols, saved, mode, server, reads, onboardingComplete, todayAnchor }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        // A newer format may contain data this build cannot preserve. Treat it
        // as unreadable so the file store quarantines the original bytes rather
        // than silently downgrading it on the next save.
        guard (1...Self.currentVersion).contains(version) else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: c, debugDescription: "Unsupported local reading-state version")
        }
        symbols = try c.decode([String].self, forKey: .symbols)
        mode = try c.decodeIfPresent(FeedMode.self, forKey: .mode)
        server = try c.decodeIfPresent(String.self, forKey: .server) ?? server
        if version >= 2 {
            saved = try c.decode([SavedSnapshot].self, forKey: .saved)
            reads = try c.decodeIfPresent([String: ReadRecord].self, forKey: .reads) ?? [:]
            onboardingComplete = try c.decodeIfPresent(Bool.self, forKey: .onboardingComplete) ?? (mode != nil)
            todayAnchor = try c.decodeIfPresent(String.self, forKey: .todayAnchor)
        } else {
            // v1 stored bare briefs without a save time. Keep every one; do not invent dates.
            saved = try c.decode([ResearchBrief].self, forKey: .saved).map { SavedSnapshot(brief: $0, savedAt: nil) }
            onboardingComplete = mode != nil
        }
        guard saved.allSatisfy({ ResearchFeedValidator.validBrief($0.brief) }),
              Set(saved.map(\.id)).count == saved.count else {
            throw DecodingError.dataCorruptedError(forKey: .saved, in: c, debugDescription: "Saved snapshots failed research validation")
        }
        self.version = ResearchLocalState.currentVersion
    }
}

/// Last successful connected feed, kept so offline/failed refreshes can show dated, clearly
/// retained content. Samples are never cached here.
struct ResearchFeedCache: Codable, Equatable {
    var server: String
    var symbols: [String]
    var response: ResearchFeedResponse
    var fetchedAt: Date

    init(server: String, symbols: [String], response: ResearchFeedResponse, fetchedAt: Date) {
        self.server = server
        self.symbols = symbols
        self.response = response
        self.fetchedAt = fetchedAt
    }

    private enum CodingKeys: String, CodingKey { case server, symbols, response, fetchedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        server = try c.decode(String.self, forKey: .server)
        symbols = try c.decode([String].self, forKey: .symbols)
        response = try c.decode(ResearchFeedResponse.self, forKey: .response)
        fetchedAt = try c.decode(Date.self, forKey: .fetchedAt)
        // Disk bytes are a separate input boundary. A JSON-decodable cache is
        // not necessarily a valid connected response, even if it was once valid.
        _ = try ResearchAPI(address: server)
        try ResearchFeedValidator.validate(response, requestedMode: .live)
        let requested = Set(symbols)
        guard requested.count == symbols.count,
              response.items.allSatisfy({ requested.contains($0.symbol) }) else {
            throw DecodingError.dataCorruptedError(forKey: .response, in: c, debugDescription: "Cached research does not match its requested companies")
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.server == rhs.server && lhs.symbols == rhs.symbols && lhs.fetchedAt == rhs.fetchedAt && lhs.response.items == rhs.response.items
    }
}

/// A user-requested, device-reading-state export. It contains no account record,
/// server research database, downloaded feed cache or unreadable recovery bytes.
struct ResearchReadingDataExport: Encodable {
    let format = "research-reading-data-v1"
    let exportedAt: Date
    let reading: ResearchLocalState
    let exclusions = [
        "Downloaded feed cache and unreadable recovery copies are not included.",
        "Theme and scene-navigation settings are not included.",
        "No server-side research or account data is requested by this export."
    ]
}

/// Failures from Settings' reset of local reading data.
enum ResearchDataControlError: LocalizedError {
    case unsafeDirectory
    case incompleteRemoval
    case emptyStateCouldNotBeSaved

    var errorDescription: String? {
        switch self {
        case .unsafeDirectory: "The app's local reading-data folder could not be safely accessed. Reset is incomplete."
        case .incompleteRemoval: "Some app-owned reading files could not be removed. Reset is incomplete; try again."
        case .emptyStateCouldNotBeSaved: "The cleared reading state could not be saved. Reset is incomplete; try again."
        }
    }
}

/// Result of loading a JSON file: missing, loaded, or unreadable (and whether it was moved aside).
enum ResearchLoadResult<T> {
    case missing
    case loaded(T)
    /// The file could not be decoded. If `preservedAt` is nil the file is still in place
    /// and the caller must not write over it.
    case unreadable(preservedAt: URL?)
}

/// Reads and writes Codable JSON files in one directory with ISO 8601 dates and sorted keys.
struct ResearchFileStore {
    let directory: URL

    static var standard: ResearchFileStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ResearchFileStore(directory: base.appendingPathComponent("Research", isDirectory: true))
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func load<T: Decodable>(_ type: T.Type, from name: String) -> ResearchLoadResult<T> {
        let fileURL = url(name)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .missing }
        do {
            return .loaded(try Self.decoder.decode(T.self, from: Data(contentsOf: fileURL)))
        } catch {
            // Never overwrite unreadable data with defaults: move it aside first.
            let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "-")
            let preserved = directory.appendingPathComponent("\(fileURL.deletingPathExtension().lastPathComponent).unreadable-\(stamp).json")
            do {
                try FileManager.default.moveItem(at: fileURL, to: preserved)
                return .unreadable(preservedAt: preserved)
            } catch {
                return .unreadable(preservedAt: nil)
            }
        }
    }

    func save<T: Encodable>(_ value: T, to name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try Self.encoder.encode(value).write(to: url(name), options: options)
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }

    /// Restrict explicit reset to known top-level app-owned reading files.
    /// Unknown files, directories and everything outside this folder are kept.
    static func isManagedReadingName(_ name: String) -> Bool {
        if ["reading-state.json", "feed-cache.json"].contains(name) { return true }
        return ["reading-state.unreadable-", "feed-cache.unreadable-"].contains { prefix in
            name.hasPrefix(prefix) && name.hasSuffix(".json") && !name.contains("/")
        }
    }

    static var clearedReadingState: ResearchLocalState {
        var state = ResearchLocalState()
        state.symbols = []
        return state
    }

    /// User-confirmed deletion only. Do not call during normal load/recovery.
    /// A failure is reported instead of claiming an all-or-nothing filesystem
    /// transaction; pending writes must be blocked by the owning store.
    func resetLocalReadingData() throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: directory.path) {
            guard let attributes = try? manager.attributesOfItem(atPath: directory.path),
                  attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw ResearchDataControlError.unsafeDirectory
            }
            let entries: [URL]
            do { entries = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
            catch { throw ResearchDataControlError.unsafeDirectory }
            var failed = false
            for entry in entries where Self.isManagedReadingName(entry.lastPathComponent) {
                do {
                    let attributes = try manager.attributesOfItem(atPath: entry.path)
                    let type = attributes[.type] as? FileAttributeType
                    guard type == .typeRegular || type == .typeSymbolicLink else {
                        failed = true
                        continue
                    }
                    // Removing the link itself never follows its destination.
                    try manager.removeItem(at: entry)
                } catch { failed = true }
            }
            guard !failed else { throw ResearchDataControlError.incompleteRemoval }
        }
        do { try save(Self.clearedReadingState, to: "reading-state.json") }
        catch { throw ResearchDataControlError.emptyStateCouldNotBeSaved }
    }
}
