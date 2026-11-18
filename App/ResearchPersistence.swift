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

struct ResearchLocalState: Codable, Equatable {
    static let currentVersion = 2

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

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.server == rhs.server && lhs.symbols == rhs.symbols && lhs.fetchedAt == rhs.fetchedAt && lhs.response.items == rhs.response.items
    }
}

enum ResearchLoadResult<T> {
    case missing
    case loaded(T)
    /// The file could not be decoded. If `preservedAt` is nil the file is still in place
    /// and the caller must not write over it.
    case unreadable(preservedAt: URL?)
}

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
}
