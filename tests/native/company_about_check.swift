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

        let exactProfiles = [("MU", "0000723125", "mu-20260903.htm"), ("PLTR", "0001321655", "pltr-20251231.htm"),
                             ("CRWD", "0001535527", "crwd-20260131.htm"), ("SOFI", "0001818874", "sofi-20251231.htm"),
                             ("ALAB", "0001736297", "alab-20251231.htm"), ("IREN", "0001878848", "iren-20260630.htm"),
                             ("ADSK", "0000769397", "adsk-20260131.htm"), ("WDAY", "0001327811", "wday-20260131.htm")]
        for (symbol, cik, report) in exactProfiles {
            let listed = CompanyAboutProfile.lookup(listedSymbol: symbol, cik: cik, exchange: "Nasdaq")
            precondition(listed?.cik == cik && listed?.filingURL.hasSuffix(report) == true)
            precondition(listed?.whoPays.isEmpty == false && listed?.background != nil && listed?.currentFocus != nil)
            precondition(CompanyAboutProfile.lookup(listedSymbol: symbol, cik: cik, exchange: "NYSE") == nil)
            precondition(CompanyAboutProfile.lookup(listedSymbol: symbol, cik: "0000000001", exchange: "Nasdaq") == nil)
        }
        let workday = CompanyAboutProfile.lookup(listedSymbol: "WDAY", cik: "0001327811", exchange: "Nasdaq")!
        let autodesk = CompanyAboutProfile.lookup(listedSymbol: "ADSK", cik: "0000769397", exchange: "Nasdaq")!
        precondition(workday.currentFocus?.sourceURL.hasSuffix("wday-10312026x991.htm") == true)
        precondition(autodesk.currentFocus?.sourceURL.hasSuffix("q327pressrelease.htm") == true)

        for (symbol, cik, business, latest) in [
            ("SCHW", "0000316709", "schw-20251231.htm", "schw-20260930.htm"),
            ("PATH", "0001734722", "path-20260131.htm", "path-20260731.htm"),
            ("BKSY", "0001753539", "bksy-20251231.htm", "bksy-20260930.htm"),
        ] {
            let profile = CompanyAboutProfile.lookup(listedSymbol: symbol, cik: cik, exchange: "NYSE")!
            precondition(profile.filingURL.hasSuffix(business) && profile.currentFocus?.sourceURL.hasSuffix(latest) == true)
            precondition(!profile.whatItDoes.isEmpty && profile.howItMakesMoney.count == 2 && !profile.whoPays.isEmpty && profile.background != nil)
            precondition(CompanyAboutProfile.lookup(listedSymbol: symbol, cik: cik, exchange: "Nasdaq") == nil)
        }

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
            // Sourced numbers belong in separately attributed disclosures or Revenue breakdown.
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

        // Customer measures keep the issuer, original filing, units and reported period attached.
        let concentrations = Dictionary(uniqueKeysWithValues: covered.compactMap { company in
            CompanyAboutProfile.lookup(company)?.customerConcentration.map { (company.symbol, $0) }
        })
        precondition(Set(concentrations.keys) == ["ANT", "NVDA"])
        let antConcentration = concentrations["ANT"]!
        precondition(antConcentration.period == "Nine months ended September 30, 2026")
        precondition(antConcentration.facts.map(\.value) == ["About 25%", "10% or less"])
        precondition(antConcentration.sourceURL.hasSuffix("/2130357/000162828026074944/anthropicpbc-424b4.htm"))
        let nvdaConcentration = concentrations["NVDA"]!
        precondition(nvdaConcentration.period == "Quarter ended October 25, 2026")
        precondition(nvdaConcentration.facts.map(\.value) == ["14%, 11% and 11%"])
        precondition(nvdaConcentration.sourceURL.hasSuffix("/1045810/000104581026000088/supplementalfinancialinfor.htm"))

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

        // Core companies (CLAUDE-97): who pays and a dated current focus, a few short lines each.
        let figure97 = #"[$€£¥]|\d[\d,]*\.\d|\d{1,3}(,\d{3})+|\b\d+\s*(%|percent|billion|million|thousand|trillion)\b|\b(19|20)\d{2}\b"#
        precondition(CompanyAboutProfile.storyOrder == ["Business overview", "Revenue model", "Customer base", "Corporate history", "Strategic priorities"])
        for symbol in ["NVDA", "AAPL", "GOOG", "GOOGL", "TSM", "ANT"] {
            let profile = CompanyAboutProfile.lookup(directory.first { $0.symbol == symbol }!)!
            precondition((1...3).contains(profile.whoPays.count) && profile.howItMakesMoney.count <= 3, "\(symbol) keeps a few short lines")
            let lines = profile.whoPays + profile.howItMakesMoney + [profile.currentFocus?.text].compactMap { $0 }
            precondition(lines.allSatisfy { !$0.isEmpty && $0.count <= 140 && $0.range(of: figure97, options: [.regularExpression, .caseInsensitive]) == nil },
                         "\(symbol): no figures, years, counts or percentages, and short enough for a phone")
            let focus = profile.currentFocus!
            precondition(focus.sourceURL.hasPrefix("https://www.sec.gov/Archives/edgar/data/\(UInt64(profile.cik)!)/"),
                         "\(symbol) focus links its own issuer’s cited report")
            let day: String = { switch focus.dated { case .filed(let d), .periodEnded(let d): return d } }()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "yyyy-MM-dd"
            precondition(formatter.date(from: day).map(formatter.string(from:)) == day, "\(symbol) focus is dated")
        }
        let nvidiaFocus = CompanyAboutProfile.lookup(directory.first { $0.symbol == "NVDA" }!)!.currentFocus!
        precondition(CompanyAboutProfile.focusDate(nvidiaFocus, locale: Locale(identifier: "en_US")) == "From the NVIDIA Q3 FY2027 earnings release, filed Nov 17, 2026.")
        let tsmcFocus = CompanyAboutProfile.lookup(directory.first { $0.symbol == "TSM" }!)!.currentFocus!
        precondition(CompanyAboutProfile.focusDate(tsmcFocus, locale: Locale(identifier: "en_US")) == "From the TSMC Q3 2026 earnings release, filed Oct 15, 2026.")
        // Share classes: one identical business story, separate voting rights.
        let classC = CompanyAboutProfile.lookup(directory.first { $0.symbol == "GOOG" }!)!
        let classA = CompanyAboutProfile.lookup(directory.first { $0.symbol == "GOOGL" }!)!
        precondition(classC.whatItDoes == classA.whatItDoes && classC.howItMakesMoney == classA.howItMakesMoney
                     && classC.whoPays == classA.whoPays && classC.currentFocus == classA.currentFocus && classC.listing != classA.listing)
        // Distinctions the explanations must make.
        let nvidia = CompanyAboutProfile.lookup(directory.first { $0.symbol == "NVDA" }!)!
        precondition(nvidia.whoPays.joined().contains("data centers") && nvidia.howItMakesMoney.joined().contains("software")
                     && nvidia.operations.contains { $0.value.contains("external wafer fabrication") })
        precondition(classA.howItMakesMoney.contains { $0.hasPrefix("Advertising:") } && classA.howItMakesMoney.contains { $0.contains("usage") })
        let apple = CompanyAboutProfile.lookup(directory.first { $0.symbol == "AAPL" }!)!
        precondition(apple.howItMakesMoney.contains { $0.hasPrefix("Device sales:") } && apple.howItMakesMoney.contains { $0.hasPrefix("Services over the life of a device:") })
        let tsmc = CompanyAboutProfile.lookup(directory.first { $0.symbol == "TSM" }!)!
        precondition(tsmc.howItMakesMoney.joined().contains("dedicated semiconductor foundry") && tsmc.howItMakesMoney.joined().contains("advanced packaging"))
        let anthropic = CompanyAboutProfile.lookup(directory.first { $0.symbol == "ANT" }!)!
        precondition(anthropic.howItMakesMoney.contains { $0.hasPrefix("Direct:") } && anthropic.howItMakesMoney.contains { $0.hasPrefix("Cloud channel:") })

        let listed = [("ADI", "0000006281", "Nasdaq", "converters"), ("MDB", "0001441816", "Nasdaq", "usage of Atlas"),
                      ("DELL", "0001571996", "NYSE", "servers"), ("HPE", "0001645590", "NYSE", "GreenLake"),
                      ("ZS", "0001713683", "Nasdaq", "subscriptions"), ("ASML", "0000937966", "Nasdaq", "lithography"),
                      ("ANET", "0001596532", "NYSE", "maintenance"), ("CRDO", "0001807794", "Nasdaq", "transceivers"),
                      ("MRVL", "0001835632", "Nasdaq", "custom chips"), ("ARM", "0001973239", "Nasdaq", "royalty"),
                      ("INTC", "0000050863", "Nasdaq", "within Intel"), ("CLS", "0001030894", "NYSE", "supply-chain")]
        for (symbol, cik, exchange, model) in listed {
            let profile = CompanyAboutProfile.lookup(listedSymbol: symbol, cik: cik, exchange: exchange)!
            let prefix = "https://www.sec.gov/Archives/edgar/data/\(UInt64(cik)!)/"
            precondition(profile.cik == cik && profile.filingURL.hasPrefix(prefix))
            precondition(profile.howItMakesMoney.contains { $0.contains(model) })
            precondition(!profile.whatItDoes.isEmpty && !profile.whoPays.isEmpty && profile.background != nil)
            precondition(profile.currentFocus?.sourceURL.hasPrefix(prefix) == true)
            precondition(CompanyAboutProfile.lookup(listedSymbol: symbol, cik: cik, exchange: "Other") == nil)
        }
        let celestica = CompanyAboutProfile.lookup(listedSymbol: "CLS", cik: "0001030894", exchange: "NYSE")!
        precondition(celestica.customerConcentration?.facts.map(\.value) == ["35% of total revenue", "17% and 14% of total revenue"])
        let asml = CompanyAboutProfile.lookup(listedSymbol: "ASML", cik: "0000937966", exchange: "Nasdaq")!
        precondition(asml.customerConcentration?.facts.first?.value == "23.9% of net sales")
        let spotify = CompanyAboutProfile.lookup(listedSymbol: "SPOT", cik: "0001639920", exchange: "NYSE")!
        precondition(spotify.howItMakesMoney.first?.contains("Premium subscriptions") == true)
        precondition(spotify.howItMakesMoney.last?.contains("advertising") == true && spotify.background != nil)
        precondition(spotify.currentFocus?.sourceURL.hasPrefix("https://newsroom.spotify.com/") == true)

        let texasPacific = CompanyAboutProfile.lookup(listedSymbol: "TPL", cik: "0001811074", exchange: "NYSE")!
        let eagleRock = CompanyAboutProfile.lookup(listedSymbol: "EROK", cik: "0002104882", exchange: "NYSE")!
        precondition(texasPacific.source == .annual(periodEnd: "2025-12-31") && texasPacific.background?.text.contains("1888") == true)
        precondition(eagleRock.source == .quarterly(periodEnd: "2026-09-30") && eagleRock.howItMakesMoney.first?.contains("caliche") == true)
        precondition(eagleRock.currentFocus?.sourceURL == texasPacific.currentFocus?.sourceURL)
        precondition(!texasPacific.whoPays.isEmpty && !eagleRock.whoPays.isEmpty)
        precondition(CompanyAboutProfile.lookup(listedSymbol: "EROK", cik: "0001811074", exchange: "NYSE") == nil)

        let tsmCompany = directory.first { $0.symbol == "TSM" }!
        precondition(TSMCRevenueShares.supports(tsmCompany))
        precondition(!TSMCRevenueShares.supports(.init(symbol: tsmCompany.symbol, name: tsmCompany.name, cik: "0000000001")))
        precondition(TSMCRevenueShares.source.host == "investor.tsmc.com" && TSMCRevenueShares.source.lastPathComponent == "3Q26 ManagementReport.pdf")
        for basis in TSMCRevenueShares.Basis.allCases {
            for total in [basis.rows.map(\.current), basis.rows.map(\.priorQuarter), basis.rows.map(\.priorYear)] {
                precondition(total.allSatisfy { (0...100).contains($0) } && total.reduce(0, +) == 100)
            }
        }
        let platforms = TSMCRevenueShares.Basis.platform
        precondition(platforms.denominator == "total net revenue" && platforms.featured.current == 68)
        precondition(platforms.featured.change(.priorYear) == 11 && platforms.featured.change(.priorQuarter) == 2)
        let technology = TSMCRevenueShares.Basis.technology
        precondition(technology.denominator == "total wafer revenue" && technology.featured.current == 79)
        precondition(technology.featured.change(.priorYear) == 5 && technology.featured.change(.priorQuarter) == 2)
        precondition(technology.rows[0].previous(.priorYear) == 0 && technology.rows[0].change(.priorYear) == 8)
        let regions = TSMCRevenueShares.Basis.geography
        precondition(regions.denominator == "total net revenue" && regions.featured.current == 79)
        precondition(regions.featured.change(.priorYear) == 3 && regions.featured.change(.priorQuarter) == 1)

        print("Company About profiles: \(covered.count) listings passed issuer identity, attributed filings and share-class checks. TSMC’s three revenue share comparisons passed.")
    }
}
