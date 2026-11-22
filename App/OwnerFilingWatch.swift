import Foundation

struct OwnerFilingWatch: Decodable, Equatable {
    enum Status: String, Decodable {
        case starting, active
        case checkFailed = "check_failed"
    }

    struct Issuer: Decodable, Equatable, Identifiable {
        let cik: String
        let symbols: [String]
        let state: String
        let checkedAt: String?

        var id: String { cik }
    }

    struct Item: Decodable, Equatable, Identifiable {
        enum Status: String, Decodable {
            case queued, running, ready, failed
            case needsSourceSelection = "needs_source_selection"
            case budgetExhausted = "budget_exhausted"
            case filingAvailable = "filing_available"
        }

        let symbol: String
        let eventId: String
        let form: String
        let publishedAt: String
        let sourceUrl: String
        let status: Status
        let versionId: String?

        var id: String { eventId }

        func matches(_ draft: OwnerDraft, issuer: ResearchCompany?) -> Bool {
            draft.versionId == versionId && draft.eventId == eventId && draft.company.symbol == symbol &&
                draft.company.cik == issuer?.cik
        }
    }

    let schemaVersion: String
    let lastCheckedAt: String?
    let nextCheckAt: String?
    let status: Status
    let issuers: [Issuer]
    let items: [Item]
    let budgetStatus: String?

    var newestReady: Item? { items.first { $0.status == .ready } }

    func validate(companies: [ResearchCompany], now: Date) throws {
        let deadline = now.addingTimeInterval(5 * 60)
        guard schemaVersion == "owner-filing-watch-v1", issuers.count <= 16, items.count <= 100,
              Set(issuers.map(\.cik)).count == issuers.count,
              Set(items.map(\.eventId)).count == items.count,
              (status != .active || lastCheckedAt != nil),
              lastCheckedAt.map({ Self.date($0, by: deadline) }) ?? true,
              nextCheckAt.map({ OwnerFilingCheckValidator.timestamp($0) != nil }) ?? true else {
            throw OwnerResearchError.invalidResponse
        }
        // The authenticated company registry also binds each external source link
        // to its expected issuer and accession rather than trusting a returned URL.
        var watched: [String: String] = [:]
        for issuer in issuers {
            guard (1...16).contains(issuer.symbols.count), Self.matches(issuer.cik, #"\A[0-9]{10}\z"#),
                  Self.matches(issuer.state, #"\A[a-z_]{1,50}\z"#),
                  issuer.checkedAt.map({ Self.date($0, by: deadline) }) ?? true else {
                throw OwnerResearchError.invalidResponse
            }
            for symbol in issuer.symbols {
                guard watched[symbol] == nil, companies.contains(where: { $0.symbol == symbol && $0.cik == issuer.cik }) else {
                    throw OwnerResearchError.invalidResponse
                }
                watched[symbol] = issuer.cik
            }
        }
        for item in items {
            guard let cik = watched[item.symbol], let issuer = UInt64(cik), issuer > 0,
                  Self.forms.contains(item.form), Self.date(item.publishedAt, by: deadline, calendarDay: true),
                  Self.matches(item.eventId, "\\Asec:" + cik + #":[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#),
                  (item.status == .ready) == (item.versionId != nil),
                  item.versionId.map(OwnerResearchValidator.versionID) ?? true else {
                throw OwnerResearchError.invalidResponse
            }
            let accession = item.eventId.suffix(20).replacingOccurrences(of: "-", with: "")
            let prefix = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession)/"
            let filename = String(item.sourceUrl.dropFirst(prefix.count))
            guard item.sourceUrl.hasPrefix(prefix), Self.matches(filename, #"\A[A-Za-z0-9_.-]{1,200}\z"#),
                  filename != ".", filename != ".." else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }

    private static let forms: Set<String> = [
        "8-K", "8-K/A", "10-Q", "10-Q/A", "10-K", "10-K/A", "20-F", "6-K", "S-1", "S-1/A", "424B4", "FWP", "8-A12B"
    ]

    private static func date(_ value: String, by deadline: Date, calendarDay: Bool = false) -> Bool {
        OwnerFilingCheckValidator.timestamp(value, dateAllowed: calendarDay).map { $0 <= deadline } == true
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}
