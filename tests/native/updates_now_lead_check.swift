
@main
struct UpdatesNowLeadCheck {
    static func main() {
        var failures = 0
        func expect(_ actual: UpdatesNowLead, _ expected: UpdatesNowLead, _ name: String) {
            if actual == expected { print("ok  \(name)") } else { print("FAIL \(name): \(actual) != \(expected)"); failures += 1 }
        }
        // Nothing followed: one discovery action, even if unrelated included items exist.
        expect(.state(followed: 0, listings: 0, filings: 0, news: 0, transactions: 0), .discover, "nothing followed")
        expect(.state(followed: 0, listings: 0, filings: 3, news: 2, transactions: 1), .discover, "nothing followed ignores counts")
        // An exact listing alone counts as following.
        expect(.state(followed: 0, listings: 1, filings: 1, news: 0, transactions: 0), .results, "exact listing with a filing")
        expect(.state(followed: 0, listings: 1, filings: 0, news: 0, transactions: 0), .quiet, "exact listing, quiet month")
        // Followed companies: any original item leads; otherwise the quiet line.
        expect(.state(followed: 2, listings: 0, filings: 0, news: 1, transactions: 0), .results, "news only")
        expect(.state(followed: 2, listings: 0, filings: 1, news: 0, transactions: 0), .results, "filing only")
        expect(.state(followed: 2, listings: 0, filings: 0, news: 0, transactions: 1), .results, "transaction only")
        expect(.state(followed: 2, listings: 0, filings: 0, news: 0, transactions: 0), .quiet, "followed, nothing in 30 days")
        expect(.state(followed: 0, listings: 1, filings: nil, news: 0, transactions: 0), .reading, "followed, archive still loading")
        expect(.state(followed: 2, listings: 0, filings: nil, news: 1, transactions: 0), .results, "available news before archive loads")
        expect(.state(followed: 0, listings: 0, filings: nil, news: 0, transactions: 0), .discover, "no follows need no archive read")
        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("updates now lead: 11 checks passed")
    }
}
