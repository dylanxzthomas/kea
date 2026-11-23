import Foundation
/// Source checks for Company → About business profiles (CLAUDE-76). Offline; no filings are fetched.
@main enum CompanyAboutCheck {
    static func main() {
        let directory = ResearchCompany.initial
        // Every covered company has a profile with the same structure; the five priority issuers first.
        for symbol in ["NVDA", "AAPL", "GOOG", "TSM", "ANT"] {
            precondition(directory.contains { $0.symbol == symbol } && CompanyAboutProfile.lookup(directory.first { $0.symbol == symbol }!) != nil, symbol)
        }
        let covered = directory.filter { CompanyAboutProfile.lookup($0) != nil }
        precondition(Set(covered.map(\.symbol)) == Set(CompanyAboutProfile.symbols), "every profile belongs to a directory listing with its exact CIK")

        for company in covered {
            let profile = CompanyAboutProfile.lookup(company)!
            let name = company.symbol
            // Exact issuer identity: the profile's CIK is the listing's; another CIK never matches.
            precondition(profile.cik == company.cik, name)
            guard let background = profile.background else { fatalError("\(name) has no sourced history") }
            precondition(!background.text.isEmpty && URL(string: background.sourceURL)?.scheme == "https", name)
            precondition(CompanyAboutProfile.lookup(.init(symbol: company.symbol, name: company.name, cik: "0000000001")) == nil, name)
            // Consistent sections.
            precondition(!profile.whatItDoes.isEmpty && !profile.howItMakesMoney.isEmpty && profile.howItMakesMoney.allSatisfy { !$0.isEmpty }, name)
            // No figures or dates in the profile text: no currency, amounts, percentages, decimals or years.
            // Sourced numbers live in Revenue breakdown; the period date lives in the attribution line.
            let text = [profile.whatItDoes] + profile.howItMakesMoney + profile.operations.flatMap { [$0.label, $0.value] }
            let figure = #"[$€£¥]|\d[\d,]*\.\d|\d{1,3}(,\d{3})+|\b\d+\s*(%|percent|billion|million|thousand|trillion)\b|\b(19|20)\d{2}\b"#
            precondition(text.allSatisfy { $0.range(of: figure, options: [.regularExpression, .caseInsensitive]) == nil }, "\(name) text has no figures or years")
            // Market and listing facts never sit among operating facts.
            let listingWords = ["listing", "listed", "share class", "ads", "nasdaq", "nyse", "voting", "vote"]
            precondition(profile.operations.allSatisfy { fact in
                !listingWords.contains { fact.label.lowercased().contains($0) || fact.value.lowercased().split(separator: " ").contains(Substring($0)) }
            }, "\(name) keeps listing facts out of operations")
            precondition(profile.listing.allSatisfy { !$0.value.isEmpty }, name)
            // The original source: an SEC archive document under this issuer's CIK, dated by the period it covers.
            let issuer = String(UInt64(company.cik)!)
            precondition(profile.filingURL.hasPrefix("https://www.sec.gov/Archives/edgar/data/\(issuer)/"), "\(name) source is the issuer's SEC archive")
            let file = URL(string: profile.filingURL)!.lastPathComponent
            switch profile.source {
            case .annual(let end), .quarterly(let end):
                let compact = end.replacingOccurrences(of: "-", with: "")
                precondition(file.contains("-\(compact).htm"), "\(name) period end \(end) matches the filing document \(file)")
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "yyyy-MM-dd"
                precondition(formatter.date(from: end).map(formatter.string(from:)) == end, "\(name) period end is a real date")
                precondition(profile.periodEnd == end, name)
            case .prospectus:
                precondition(file.hasSuffix("424b4.htm") && profile.periodEnd == nil, "\(name) prospectus source")
            }
            let attribution = profile.attribution(locale: Locale(identifier: "en_US"))
            precondition(attribution.hasPrefix("From the \(profile.report)"), name)
        }

        // Share classes: one issuer, its own listing fact per class.
        let goog = CompanyAboutProfile.lookup(directory.first { $0.symbol == "GOOG" }!)!
        let googl = CompanyAboutProfile.lookup(directory.first { $0.symbol == "GOOGL" }!)!
        precondition(goog.cik == googl.cik && goog.whatItDoes == googl.whatItDoes &&
                     goog.listing != googl.listing && goog.background == googl.background)
        // Dated attribution.
        let nvda = CompanyAboutProfile.lookup(directory.first { $0.symbol == "NVDA" }!)!
        precondition(nvda.attribution(locale: Locale(identifier: "en_US")) == "From the NVIDIA FY2026 annual report, fiscal year ended Jan 25, 2026.")
        let amd = CompanyAboutProfile.lookup(directory.first { $0.symbol == "AMD" }!)!
        precondition(amd.attribution(locale: Locale(identifier: "en_US")).hasSuffix("quarter ended Sep 26, 2026."))
        let ant = CompanyAboutProfile.lookup(directory.first { $0.symbol == "ANT" }!)!
        precondition(ant.attribution(locale: Locale(identifier: "en_US")) == "From the Anthropic final IPO prospectus." && ant.listing.count == 1 && ant.operations.isEmpty)
        let tsm = CompanyAboutProfile.lookup(directory.first { $0.symbol == "TSM" }!)!
        precondition(tsm.listing.map(\.label) == ["U.S. listing"] && !tsm.operations.contains { $0.value.contains("ADS") })

        // Microsoft (CLAUDE-86): current FY2027 segments from its original Q1 10-Q, never the older annual structure.
        let msft = CompanyAboutProfile.lookup(directory.first { $0.symbol == "MSFT" }!)!
        precondition(msft.howItMakesMoney.first == "Reports revenue in two segments: Agents and Infra, and Devices and Consumer.")
        precondition(!msft.howItMakesMoney.joined().contains("Intelligent Cloud"), "the restructured segments only")
        precondition(msft.report == "Microsoft Q1 FY2027 quarterly report" && msft.source == .quarterly(periodEnd: "2026-09-30")
                     && msft.filingURL == "https://www.sec.gov/Archives/edgar/data/789019/000119312526436133/msft-20260930.htm")
        precondition(msft.attribution(locale: Locale(identifier: "en_US")) == "From the Microsoft Q1 FY2027 quarterly report, quarter ended Sep 30, 2026.")

        print("Company About profiles: \(covered.count) listings passed issuer identity, business and history sections, attributed filings and share-class checks.")
    }
}
