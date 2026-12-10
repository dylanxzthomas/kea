//
//  OwnerResearchPersistence.swift
//  Kea
//
//  On-device saved copies of private briefs. `OwnerSavedSnapshot` is one saved version; `OwnerLocalState`
//  (version 2, at most 20 snapshots) is the file written by `ResearchFileStore.privateOwner` under
//  Application Support/PrivateResearch. Decoding re-validates every snapshot against its original
//  inspection time. Read and written by OwnerResearchStore.
//  Design: docs/design/ios-app.md
//

import Foundation

/// A private wrapper stays intact through local save/restart. This never enters
/// ResearchLocalState, ResearchFeedCache or the reviewed reading-data export.
struct OwnerSavedSnapshot: Codable, Hashable, Identifiable {
    let draft: OwnerDraft
    let savedAt: Date
    var anchor: String?
    var id: String { draft.versionId }

    init(draft: OwnerDraft, savedAt: Date, anchor: String?) {
        self.draft = draft; self.savedAt = savedAt; self.anchor = anchor
    }

    private enum CodingKeys: String, CodingKey { case draft, savedAt, anchor }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        draft = try values.decode(OwnerDraft.self, forKey: .draft)
        anchor = try values.decodeIfPresent(String.self, forKey: .anchor)
        if let seconds = try? values.decode(Double.self, forKey: .savedAt) {
            guard seconds.isFinite, seconds >= 0, seconds < 253_402_300_800 else {
                throw DecodingError.dataCorruptedError(forKey: .savedAt, in: values, debugDescription: "Invalid private save clock.")
            }
            savedAt = Date(timeIntervalSince1970: seconds)
        } else {
            // Version1 used the shared ISO8601 encoder, which truncated fractions.
            savedAt = try values.decode(Date.self, forKey: .savedAt)
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(draft, forKey: .draft)
        // Preserve fractional Unix seconds, independent of the shared reader
        // encoder's second-precision date strategy. Epoch conversion can round
        // the Date's internal value by one floating-point ULP.
        try values.encode(savedAt.timeIntervalSince1970, forKey: .savedAt)
        try values.encodeIfPresent(anchor, forKey: .anchor)
    }
}

/// The saved-briefs file. Versions 1 and 2 decode; ids must be unique and each snapshot's `savedAt`
/// must not precede its draft's inspection time.
struct OwnerLocalState: Codable {
    static let currentVersion = 2
    let version: Int
    let saved: [OwnerSavedSnapshot]

    init(saved: [OwnerSavedSnapshot]) {
        version = Self.currentVersion
        self.saved = saved
    }

    private enum CodingKeys: String, CodingKey { case version, saved }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        saved = try values.decode([OwnerSavedSnapshot].self, forKey: .saved)
        guard (1...Self.currentVersion).contains(version), saved.count <= 20,
              Set(saved.map(\.id)).count == saved.count else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unsupported private saved state."))
        }
        for snapshot in saved {
            // Validate the original receipt at its inspection time. An expiry
            // today makes the saved text unavailable, not permission to erase it.
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let inspectedTime = formatter.date(from: snapshot.draft.inspectedAt) ?? ISO8601DateFormatter().date(from: snapshot.draft.inspectedAt)
            guard let inspected = inspectedTime,
                  snapshot.savedAt >= inspected,
                  snapshot.anchor.map({ $0.utf8.count <= 300 }) ?? true else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid private snapshot clocks."))
            }
            try OwnerResearchValidator.validate(snapshot.draft, now: inspected)
        }
    }
}

extension ResearchFileStore {
    static var privateOwner: ResearchFileStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ResearchFileStore(directory: base.appendingPathComponent("PrivateResearch", isDirectory: true))
    }
}
