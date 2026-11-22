@main struct CompanyDisplayNameCheck {
    static func main() {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        func short(_ symbol: String) -> String { ResearchCompany.initial.first { $0.symbol == symbol }!.displayName }
        check(short("TSM") == "TSMC", "TSM heading uses TSMC")
        check(short("ANT") == "Anthropic", "benefit-corporation suffix dropped")
        check(short("GOOG") == "Alphabet Class C", "share class kept")
        check(ResearchCompany(symbol: "GOOGL", name: "Alphabet Class A", cik: "0001652044").displayName == "Alphabet Class A", "other share class distinct")
        check(short("NVDA") == "NVIDIA" && short("AAPL") == "Apple", "short names unchanged")
        check(ResearchCompany(symbol: "X", name: "Example Corporation", cik: "0000000002").displayName == "Example", "corporate suffix dropped")
        check(ResearchCompany(symbol: "X", name: "Inc.", cik: "0000000002").displayName == "Inc.", "never empty")
        check(ResearchCompany.initial.allSatisfy { !$0.name.isEmpty }, "legal names retained")
        let tsm = ResearchCompany.initial.first { $0.symbol == "TSM" }!
        check(tsm.matchesDirectoryQuery(" tsm "), "ticker matches without case or extra whitespace")
        check(tsm.matchesDirectoryQuery("TSMC"), "the name Kea shows is searchable")
        check(tsm.matchesDirectoryQuery("Taiwan Semiconductor"), "legal name is searchable")
        check(tsm.matchesDirectoryQuery(" \n"), "blank query keeps the company visible")
        check(!tsm.matchesDirectoryQuery("AAPL"), "unrelated queries exclude the company")
        print("Company display name checks: \(passed) passed.")
    }
}
