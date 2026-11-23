import Foundation

/// Offline check for Saved search matching. Authored candidates only; no store, network or provider.
@main enum SavedResearchSearchCheck {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
        guard condition() else { fatalError("FAILED (line \(line)): \(label)") }
        passed += 1
    }

    typealias Search = SavedResearchSearch
    static func day(_ value: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + Double(value) * 86_400) }

    static func main() {
        check(Search.words("  Société  Générale 10-Q ") == ["societe", "generale", "10", "q"], "folded words")
        check(Search.words("ＮＶＤＡ") == ["nvda"], "width folded")

        let nvdaPublic = Search.saved(id: "brief-nvda-1", symbol: "NVDA", company: "NVIDIA", title: "Data center revenue guidance raised",
                                      isSample: false, savedAt: day(3))
        let tsmSample = Search.saved(id: "sample-tsm", symbol: "TSM", company: "Taiwan Semiconductor Manufacturing", title: "Fictional capacity update",
                                     isSample: true, savedAt: day(1))
        let googPublic = Search.saved(id: "brief-goog", symbol: "GOOG", company: "Alphabet Class C", title: "Cloud margin note", isSample: false, savedAt: nil)
        let googlPrivate = Search.privateSave(versionID: "v-googl", symbol: "GOOGL", savedCompany: "Alphabet", availableTitle: "Search ad pricing review",
                                              directoryName: "Alphabet", savedAt: day(2))
        let aaplPrivate = Search.privateSave(versionID: "v-aapl", symbol: "AAPL", savedCompany: "Apple", availableTitle: "Services guidance and buybacks",
                                             directoryName: "Apple", savedAt: day(4))
        // Expired access: the saved title and saved company name must never be matched or shown.
        let expired = Search.privateSave(versionID: "v-nvda-old", symbol: "NVDA", savedCompany: "Secret Codename Holdings",
                                         availableTitle: nil, directoryName: "NVIDIA", savedAt: day(5))
        let brk = Search.saved(id: "brief-brk", symbol: "BRK.B", company: "Berkshire Hathaway", title: "Insurance float", isSample: false, savedAt: day(0))
        let all = [nvdaPublic, tsmSample, googPublic, googlPrivate, aaplPrivate, expired, brk]

        check(expired.kind == .privateUnavailable && expired.title == nil && expired.company == "NVIDIA", "unavailable private keeps only the ticker and directory name")
        check(aaplPrivate.kind == .privateBrief && tsmSample.kind == .sample && nvdaPublic.kind == .publicBrief, "public, sample and private kinds")
        check(Set(all.map(\.id)).count == all.count && aaplPrivate.id == "private:v-aapl" && nvdaPublic.id == "public:brief-nvda-1", "distinct ids")
        let sameID = Search.privateSave(versionID: "brief-nvda-1", symbol: "NVDA", savedCompany: "NVIDIA", availableTitle: "x", directoryName: nil, savedAt: day(0))
        check(sameID.id != nvdaPublic.id, "a private and a public save never share an id")

        func ids(_ query: String) -> [String] { Search.results(query, in: all).map(\.id) }
        check(ids("").isEmpty && ids("  - ").isEmpty, "empty query has no results")

        // Ticker: exact first, newest first, prefixes after.
        check(ids("nvda") == ["private:v-nvda-old", "public:brief-nvda-1"], "exact ticker, newest save first")
        check(ids("goog") == ["public:brief-goog", "private:v-googl"], "exact GOOG before GOOGL prefix")
        check(ids("googl") == ["private:v-googl"], "GOOGL exact")
        check(ids("brk.b") == ["public:brief-brk"] && ids("BRK B") == ["public:brief-brk"], "class tickers")
        check(ids("nv").count == 2 && ids("idia").isEmpty, "word prefixes only, not substrings")

        // Company names.
        check(ids("taiwan semi") == ["public:sample-tsm"], "company words, all required")
        check(ids("alphabet") == ["private:v-googl", "public:brief-goog"], "company, newest first; undated last")
        check(ids("nvidia") == ["private:v-nvda-old", "public:brief-nvda-1"], "unavailable private matches the directory name")
        check(ids("secret").isEmpty && ids("codename holdings").isEmpty, "the unavailable save's own company text is not searched")

        // Titles, only where the row may show one.
        check(ids("guidance") == ["private:v-aapl", "public:brief-nvda-1"], "titles of public and available private saves")
        check(ids("pricing") == ["private:v-googl"], "available private title")
        check(ids("nvda guidance") == ["public:brief-nvda-1"], "the expired save's withheld title is not matched")
        check(ids("data center") == ["public:brief-nvda-1"] && ids("center data") == ["public:brief-nvda-1"], "word order doesn't matter")
        check(ids("aapl cloud").isEmpty, "every word must match the same save")

        // Identity matches before title matches.
        let titleOnly = Search.saved(id: "brief-msft", symbol: "MSFT", company: "Microsoft", title: "Apple supplier read-through", isSample: false, savedAt: day(9))
        check(Search.results("apple", in: all + [titleOnly]).map(\.id) == ["private:v-aapl", "public:brief-msft"], "company match outranks a newer title match")

        // Sample labels survive.
        check(Search.results("fictional", in: all).first?.kind == .sample, "sample result stays sample")
        check(Search.results("nvda", in: all).first?.title == nil, "unavailable result carries no title")

        print("Saved research search checks passed: \(passed) assertions (folding, ticker/company/title matching, access-withheld text, ranking, kinds).")
    }
}
