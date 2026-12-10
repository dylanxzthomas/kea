//
//  SavedResearchSearch.swift
//  Kea
//
//  Offline word search over saved public, sample and private briefs (`SavedResearchSearch`). Used only by
//  `SavedView`, which nothing currently presents (Saved has no tab), so this code is not reachable in the app.
//  Design: docs/design/ios-app.md
//

import Foundation

/// Offline search over research saved on this device. It reads only what each Saved row may already
/// show: a private save whose access has ended contributes its ticker and the public directory name,
/// never its saved title or text. Nothing here requests, refreshes or reconnects.
enum SavedResearchSearch {
    enum Kind: String, Equatable {
        case publicBrief, sample, privateBrief, privateUnavailable
        var isPrivate: Bool { self == .privateBrief || self == .privateUnavailable }
    }

    struct Candidate: Identifiable, Equatable {
        let kind: Kind
        /// The public brief id, or the private version id. Opening uses exactly this.
        let versionID: String
        let symbol: String
        let company: String?
        /// nil when the row may not show a title.
        let title: String?
        let savedAt: Date?
        var id: String { (kind.isPrivate ? "private:" : "public:") + versionID }
    }

    /// A public or sample save: everything on its row is searchable.
    static func saved(id: String, symbol: String, company: String, title: String, isSample: Bool, savedAt: Date?) -> Candidate {
        .init(kind: isSample ? .sample : .publicBrief, versionID: id, symbol: symbol, company: company, title: title, savedAt: savedAt)
    }

    /// A private save. `availableTitle` comes only from the store's access guard (`availableSavedDraft`).
    /// Without it the saved company name and title are ignored; only the ticker and the public
    /// directory's name for that ticker are matched.
    static func privateSave(versionID: String, symbol: String, savedCompany: String, availableTitle: String?,
                            directoryName: String?, savedAt: Date) -> Candidate {
        guard let availableTitle else {
            return .init(kind: .privateUnavailable, versionID: versionID, symbol: symbol, company: directoryName, title: nil, savedAt: savedAt)
        }
        return .init(kind: .privateBrief, versionID: versionID, symbol: symbol, company: savedCompany, title: availableTitle, savedAt: savedAt)
    }

    /// Case-, accent- and width-insensitive words; punctuation separates words ("10-Q" → "10", "q").
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Every query word must begin a word of the ticker, company or (where shown) title.
    /// Order: exact ticker, then ticker or company matches, then title matches; newest save first within each.
    static func results(_ query: String, in candidates: [Candidate]) -> [Candidate] {
        let tokens = words(query)
        guard !tokens.isEmpty else { return [] }
        let joined = tokens.joined()
        let ranked = candidates.compactMap { candidate -> (Candidate, Int)? in
            let symbol = words(candidate.symbol)
            let identity = symbol + words(candidate.company ?? "")
            let title = words(candidate.title ?? "")
            func begins(_ token: String, _ list: [String]) -> Bool { list.contains { $0.hasPrefix(token) } }
            guard tokens.allSatisfy({ begins($0, identity) || begins($0, title) }) else { return nil }
            let rank = symbol.joined() == joined ? 0 : tokens.allSatisfy({ begins($0, identity) }) ? 1 : 2
            return (candidate, rank)
        }
        return ranked.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            let left = lhs.0.savedAt ?? .distantPast, right = rhs.0.savedAt ?? .distantPast
            return left == right ? lhs.0.id < rhs.0.id : left > right
        }.map(\.0)
    }
}
