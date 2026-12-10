//
//  CompanyAbout.swift
//  Kea
//
//  The company "About" section: business profile, operating facts, history, customer concentration
//  and revenue mix. `CompanyAboutProfile` is bundled per issuer (matched by ticker and SEC CIK);
//  `TSMCRevenueShares` and the listed revenue mix come from bundled filing data. Views:
//  `CompanyAboutSection` and the revenue-mix readers.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Foundation

/// A company's business profile, with separate sources for operating disclosures and its history.
/// Share-class details are keyed by ticker; the company must match the expected SEC issuer.
struct CompanyAboutProfile {
    enum Source: Equatable {
        case annual(periodEnd: String)
        case quarterly(periodEnd: String)
        case prospectus
    }

    struct Fact: Equatable {
        let label: String
        let value: String
    }

    struct Background: Equatable {
        let text: String
        let sourceTitle: String
        let sourceURL: String
    }

    struct CustomerConcentration: Equatable {
        let period: String
        let facts: [Fact]
        let sourceTitle: String
        let sourceURL: String
    }

    /// A dated, qualitative statement of what the company says it is focusing on, from one cited report.
    /// No figures; the date names the report it comes from. Omitted when no report states it clearly.
    struct Focus: Equatable {
        enum Dated: Equatable {
            case filed(String)
            case periodEnded(String)
        }
        let text: String
        let report: String
        let sourceURL: String
        let dated: Dated
    }

    let cik: String
    /// One plain sentence a beginner can read.
    let whatItDoes: String
    /// How the business earns revenue, as the filing describes it. No figures.
    let howItMakesMoney: [String]
    /// Operating facts (segments, manufacturing, products) beyond the revenue lines.
    let operations: [Fact]
    /// Market and listing facts (exchange, share class, depositary shares), never mixed with operations.
    let listing: [Fact]
    let report: String
    let source: Source
    let filingURL: String
    /// Who buys from the company, as its cited report describes them. Customer types only; no concentration or counts.
    var whoPays: [String] = []
    var currentFocus: Focus? = nil
    var customerConcentration: CustomerConcentration? = nil

    /// The shared reading order for every profile.
    static let storyOrder = ["Business overview", "Revenue model", "Customer base", "Corporate history", "Strategic priorities"]

    static func lookup(_ company: ResearchCompany) -> Self? {
        guard let profile = profiles[company.symbol], profile.cik == company.cik else { return nil }
        return profile
    }

    static func lookup(listedSymbol: String, cik: String, exchange: String) -> Self? {
        listedProfiles["\(cik):\(listedSymbol):\(exchange)"]
    }

    static var symbols: [String] { profiles.keys.sorted() }

    var background: Background? { Self.backgrounds[cik] }

    private static let backgrounds: [String: Background] = [
        "0001045810": .init(text: "NVIDIA started in 1993 with a focus on 3D graphics for games and multimedia. It introduced its first GPU in 1999.",
                            sourceTitle: "NVIDIA corporate timeline", sourceURL: "https://www.nvidia.com/en-in/about-nvidia/corporate-timeline/"),
        "0000320193": .init(text: "Apple began in 1976. Its early products included the Apple II and Macintosh, and it later expanded into mobile devices and services.",
                            sourceTitle: "Apple’s fiftieth anniversary", sourceURL: "https://www.apple.com/newsroom/2026/03/apple-to-celebrate-50-years-of-thinking-different/"),
        "0001652044": .init(text: "Alphabet became Google’s parent in October 2015, when Google reorganized under a holding company.",
                            sourceTitle: "Alphabet’s 2015 annual report", sourceURL: "https://abc.xyz/assets/investor/static/pdf/2015_alphabet_annual_report.pdf"),
        "0001046179": .init(text: "Morris Chang founded TSMC in 1987 around a dedicated foundry model that makes chips for other companies.",
                            sourceTitle: "About TSMC", sourceURL: "https://www.tsmc.com/english/aboutTSMC"),
        "0002130357": .init(text: "Anthropic began as an AI research lab in 2021 and launched Claude commercially in 2023.",
                            sourceTitle: "Anthropic IPO prospectus", sourceURL: "https://ipo.anthropic.com/documents/us/prospectus.pdf"),
        "0000789019": .init(text: "Bill Gates and Paul Allen started Microsoft in 1975 to write software for the Altair 8800, an early personal computer.",
                            sourceTitle: "Microsoft corporate history", sourceURL: "https://news.microsoft.com/about/"),
        "0001018724": .init(text: "Amazon began in 1994 and opened its online bookstore in July 1995.",
                            sourceTitle: "Amazon’s early history", sourceURL: "https://www.aboutamazon.com/news/workplace/first-amazon-office-jeff-bezos-garage"),
        "0001326801": .init(text: "Facebook launched in 2004. The company introduced the Meta name in 2021 to bring its apps and technology initiatives under one brand.",
                            sourceTitle: "Meta’s company announcement", sourceURL: "https://about.fb.com/news/2021/10/facebook-company-is-now-meta/"),
        "0001318605": .init(text: "Tesla incorporated in 2003 and introduced its first electric vehicle, the Roadster, in 2008.",
                            sourceTitle: "Tesla’s 2010 annual report", sourceURL: "https://ir.tesla.com/_flysystem/s3/sec/000119312511054847/d10k-gen_0.pdf"),
        "0000002488": .init(text: "AMD started in Silicon Valley in 1969 as a semiconductor company and went public in 1972.",
                            sourceTitle: "AMD investor FAQ", sourceURL: "https://ir.amd.com/contacts-faq/faq"),
        "0001730168": .init(text: "In 2016, Avago acquired Broadcom Corporation. Broadcom Limited became the parent of the combined businesses.",
                            sourceTitle: "Broadcom’s 2016 fiscal year release", sourceURL: "https://investors.broadcom.com/news-releases/news-release-details/broadcom-limited-announces-fourth-quarter-and-fiscal-year-2016"),
        "0000909832": .init(text: "Costco opened its first warehouse in Seattle in 1983 and merged with Price Club in 1993.",
                            sourceTitle: "Costco corporate history", sourceURL: "https://www.costco.com/about.html"),
        "0000723125": .init(text: "Micron began in Boise in 1978 as a small chip design company. Construction of its first chip factory began in 1980.",
                            sourceTitle: "Micron corporate timeline", sourceURL: "https://www.micron.com/about/company/company-timeline"),
        "0000707549": .init(text: "David Lam founded Lam Research in 1980. Its first chipmaking tool was the AutoEtch, introduced the next year.",
                            sourceTitle: "Lam Research company timeline", sourceURL: "https://www.lamresearch.com/company/history/"),
        "0000006951": .init(text: "Applied Materials began in 1967 as a chemistry supplier and grew into a maker of semiconductor manufacturing equipment.",
                            sourceTitle: "Applied Materials company history", sourceURL: "https://www.appliedmaterials.com/us/en/about.html"),
        "0000319201": .init(text: "KLA Instruments and Tencor Instruments merged in 1997. The two equipment companies had started in the 1970s.",
                            sourceTitle: "KLA FY2026 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/319201/000031920126000027/klac-20260630.htm"),
        "0001321655": .init(text: "Palantir started in 2003 and initially built software for the U.S. intelligence community.",
                            sourceTitle: "Palantir’s company history", sourceURL: "https://www.palantir.com/offerings/intelligence"),
        "0001535527": .init(text: "CrowdStrike started in 2011 to deliver security software through the cloud.",
                            sourceTitle: "CrowdStrike FY2026 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000010/crwd-20260131.htm"),
        "0001818874": .init(text: "SoFi began in 2011 with student-loan refinancing. It expanded into consumer lending, banking and investing.",
                            sourceTitle: "SoFi FY2025 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1818874/000181887426000013/sofi-20251231.htm"),
        "0001736297": .init(text: "Astera Labs incorporated in Delaware in 2017 and went public in 2024.",
                            sourceTitle: "Astera Labs IPO registration", sourceURL: "https://www.sec.gov/Archives/edgar/data/1736297/000119312524062817/d285484ds1a.htm"),
        "0001596532": .init(text: "Arista grew out of Arastra, which began in 2004. It shipped its first commercial Ethernet switch in 2008 and listed on the NYSE in 2014.",
                            sourceTitle: "Arista corporate timeline", sourceURL: "https://www.arista.com/en/company/quick-facts?tmpl=component"),
        "0001807794": .init(text: "Credo began in 2008, building technology for high-speed connections. Its shares began trading on Nasdaq in January 2022.",
                            sourceTitle: "Credo investor FAQ", sourceURL: "https://investors.credosemi.com/resources/investor-faqs/default.aspx"),
        "0001835632": .init(text: "Marvell acquired Inphi in 2021 and formed the current U.S. company.",
                            sourceTitle: "Marvell’s Inphi acquisition announcement", sourceURL: "https://www.marvell.com/company/newsroom/marvell-completes-acquisition-of-inphi.html"),
        "0001030894": .init(text: "Celestica began as part of IBM. Onex and management acquired it from IBM in 1996, and it went public in 1998.",
                            sourceTitle: "Celestica corporate history", sourceURL: "https://www.celestica.com/about-us/history-and-milestones"),
        "0001973239": .init(text: "Arm began in 1990 as a joint venture between Acorn Computers, Apple and VLSI Technology.",
                            sourceTitle: "Arm corporate history", sourceURL: "https://newsroom.arm.com/blog/arm-official-history"),
        "0000050863": .init(text: "Robert Noyce and Gordon Moore founded Intel in 1968. It went public in 1971.",
                            sourceTitle: "Intel historical annual reports", sourceURL: "https://www.intel.com/content/www/us/en/history/virtual-vault/articles/historical-annual-report-list.html"),
        "0001878848": .init(text: "IREN began in Australia as Iris Energy in 2018, listed on Nasdaq in 2021 and adopted the IREN name in 2024.",
                            sourceTitle: "IREN FY2026 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1878848/000187884826000052/iren-20260630.htm"),
        "0000006281": .init(text: "Analog Devices began in Massachusetts in 1965 to build signal-processing components.",
                            sourceTitle: "Analog Devices FY2025 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/6281/000000628125000153/adi-20251101.htm"),
        "0000769397": .init(text: "Autodesk introduced AutoCAD in 1982, bringing computer-aided drafting to personal computers.",
                            sourceTitle: "Autodesk’s account of its early history", sourceURL: "https://blogs.autodesk.com/autodesk-university/a-brief-history-of-au/"),
        "0001327811": .init(text: "Workday began in 2005 building cloud software for human resources. It later added tools for finance and planning.",
                            sourceTitle: "Workday FY2026 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1327811/000132781126000014/wday-20260131.htm"),
        "0001441816": .init(text: "MongoDB incorporated as 10Gen in 2007, adopted its current name in 2013 and went public in 2017.",
                            sourceTitle: "MongoDB FY2026 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1441816/000162828026016799/mdb-20260131.htm"),
        "0001571996": .init(text: "Dell began in 1984 selling configurable personal computers directly to customers.",
                            sourceTitle: "Dell FY1995 annual report", sourceURL: "https://i.dell.com/sites/doccontent/corporate/financials/en/Documents/ar1995_annual.pdf"),
        "0001645590": .init(text: "Hewlett Packard Enterprise became a separate company in 2015. It acquired Juniper Networks in July 2025.",
                            sourceTitle: "HPE FY2025 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1645590/000164559025000130/hpe-20251031.htm"),
        "0001713683": .init(text: "Zscaler started in 2007 as SafeChannel and adopted its current name in 2008.",
                            sourceTitle: "Zscaler FY2026 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1713683/000171368326000157/zs-20260731.htm"),
        "0000316709": .init(text: "Schwab began as a brokerage in 1971 and introduced discount commissions after U.S. brokerage commissions were deregulated in 1975.",
                            sourceTitle: "Charles Schwab corporate history", sourceURL: "https://www.aboutschwab.com/history"),
        "0001734722": .init(text: "UiPath began in Bucharest, Romania, in 2005. It incorporated in Delaware in 2015 and built its business around software automation.",
                            sourceTitle: "UiPath FY2026 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1734722/000173472226000012/path-20260131.htm"),
        "0001753539": .init(text: "BlackSky began trading under its current ticker after its 2021 merger with a subsidiary of Osprey Technology Acquisition Corp.",
                            sourceTitle: "BlackSky FY2025 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1753539/000175353926000032/bksy-20251231.htm"),
        "0000937966": .init(text: "Philips and ASMI founded ASML in 1984 in the Netherlands. Its first system transferred chip designs onto silicon one section at a time.",
                            sourceTitle: "ASML corporate history", sourceURL: "https://www.asml.com/en/company/about-asml/history"),
        "0001639920": .init(text: "Spotify was founded in 2006 and launched its streaming service in 2008. It later added podcasts and audiobooks.",
                            sourceTitle: "Spotify corporate timeline", sourceURL: "https://newsroom.spotify.com/spotify-timeline/"),
        "0001811074": .init(text: "Texas Pacific Land traces its roots to a trust formed in 1888. It reorganized as a Delaware corporation in 2021.",
                            sourceTitle: "Texas Pacific Land 2025 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1811074/000181107426000018/tpl-20251231.htm"),
        "0002104882": .init(text: "EagleRock Land formed in December 2025 for its initial public offering. Its Class A shares began trading in May 2026.",
                            sourceTitle: "EagleRock Land September 2026 quarterly report", sourceURL: "https://www.sec.gov/Archives/edgar/data/2104882/000119312526458250/ck0002104882-20260930.htm"),
        "0001121404": .init(text: "Sanofi began in 1973, merged with Synthélabo in 1999 and acquired Aventis in 2004.",
                            sourceTitle: "Sanofi-Aventis 2004 annual report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1121404/000119312505073750/d20f.htm"),
        "0001104506": .init(text: "Insmed incorporated in Virginia in 1999. In 2010 it combined with Transave, a developer of inhaled medicines for serious lung diseases.",
                            sourceTitle: "Insmed September 2012 quarterly report", sourceURL: "https://www.sec.gov/Archives/edgar/data/1104506/000114036112045934/form10q.htm"),
    ]

    private static let listedProfiles: [String: Self] = [
        "0001121404:SNY:Nasdaq": .init(
            cik: "0001121404",
            whatItDoes: "Sanofi develops and sells prescription medicines and vaccines around the world.",
            howItMakesMoney: ["Sells prescription medicines such as Dupixent and treatments for rare diseases.",
                              "Sells vaccines across age groups, including vaccines for influenza and childhood immunization."],
            operations: [.init(label: "Major businesses", value: "Prescription medicines and vaccines")],
            listing: [.init(label: "U.S. listing", value: "American depositary shares")],
            report: "Sanofi 2025 Form 20-F", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1121404/000162828026008403/sny-20251231.htm",
            whoPays: ["Wholesalers and other distributors purchase products. Governments and other health systems buy or reimburse medicines and vaccines."],
            currentFocus: .init(text: "Sanofi says its proposed Insmed acquisition would expand its respiratory medicine business. The agreement requires shareholder and regulatory approvals.",
                                report: "Sanofi’s Insmed acquisition announcement",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1121404/000119312526473314/d130092dex991.htm",
                                dated: .filed("2026-11-24"))
        ),
        "0001104506:INSM:Nasdaq": .init(
            cik: "0001104506",
            whatItDoes: "Insmed develops medicines for serious diseases and sells two treatments for chronic lung conditions.",
            howItMakesMoney: ["Earns net sales from Brinsupri and Arikayce, with revenue reported separately for each treatment.",
                              "Reported net sales account for rebates, discounts and eligible patient assistance."],
            operations: [.init(label: "Marketed medicines", value: "Brinsupri and Arikayce")], listing: [],
            report: "Insmed September 2026 quarterly report", source: .quarterly(periodEnd: "2026-09-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1104506/000110450626000047/insm-20260930.htm",
            whoPays: ["U.S. customers include specialty pharmacies and a specialty distributor. Government programs and health plans may reimburse purchases."],
            currentFocus: .init(text: "Insmed agreed to be acquired by Sanofi. The agreement sets a cash payment to Insmed shareholders if the acquisition closes.",
                                report: "Insmed’s original transaction disclosure",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1104506/000114036126045364/ef20086426_8-k.htm",
                                dated: .filed("2026-11-24"))
        ),
        "0001811074:TPL:NYSE": .init(
            cik: "0001811074",
            whatItDoes: "Texas Pacific Land owns land and oil and gas royalty interests and provides water services in the Permian Basin.",
            howItMakesMoney: ["Earns royalties on oil and gas that operators produce from properties where it holds royalty interests.",
                              "Charges for access across its land and earns revenue from commercial leases, water sales and royalties on water generated by oil and gas production."],
            operations: [.init(label: "Reported segments", value: "Land and Resource Management, Water Services and Operations")],
            listing: [], report: "Texas Pacific Land 2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1811074/000181107426000018/tpl-20251231.htm",
            whoPays: ["Oil and gas producers pay for royalties, surface access and water. Pipeline and utility operators pay for access across its land."],
            currentFocus: .init(text: "Texas Pacific Land says the proposed EagleRock acquisition would expand its Permian Basin land and water business, including water recycling and disposal.",
                                report: "Texas Pacific Land and EagleRock joint announcement",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/2104882/000119312526470902/d179845dex991.htm",
                                dated: .filed("2026-11-23"))
        ),
        "0002104882:EROK:NYSE": .init(
            cik: "0002104882",
            whatItDoes: "EagleRock Land supplies water and gives oil and gas operators access to its acreage in the Permian Basin.",
            howItMakesMoney: ["Sells water for completing wells and caliche, a material used to build roads and well pads.",
                              "Charges for surface access and earns fees or royalties for handling, transporting, recycling or disposing of water generated by oil and gas production."],
            operations: [.init(label: "Operating areas", value: "Delaware and Midland basins")],
            listing: [.init(label: "Share class", value: "Class A limited liability company interests")],
            report: "EagleRock Land September 2026 quarterly report", source: .quarterly(periodEnd: "2026-09-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/2104882/000119312526458250/ck0002104882-20260930.htm",
            whoPays: ["Oil and gas companies buy water and materials. Oilfield water operators pay to use or cross EagleRock’s land."],
            currentFocus: .init(text: "EagleRock agreed to combine with Texas Pacific Land. EagleRock Class A shareholders would receive shares in the new holding company if the agreement closes.",
                                report: "Texas Pacific Land and EagleRock joint announcement",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/2104882/000119312526470902/d179845dex991.htm",
                                dated: .filed("2026-11-23"))
        ),
        "0000937966:ASML:Nasdaq": .init(
            cik: "0000937966",
            whatItDoes: "ASML makes machines that use light to print tiny patterns onto silicon wafers, a key step in making computer chips.",
            howItMakesMoney: ["Sells lithography systems for chip factories, along with machines and software that measure and inspect chip patterns.",
                              "Earns service and upgrade revenue from systems that customers already use."],
            operations: [.init(label: "Lithography technologies", value: "Extreme ultraviolet (EUV) and deep ultraviolet (DUV)")], listing: [],
            report: "ASML FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/937966/000162828026011378/asml-20251231.htm",
            whoPays: ["Chip foundries and logic and memory chip manufacturers buy the systems and related services."],
            currentFocus: .init(text: "ASML says it is exploring whether to expand its 2028 production capacity further and is using equipment upgrades to help customers process more wafers.",
                                report: "ASML Q3 2026 SEC earnings exhibit",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/937966/000162828026065813/pressreleasefinancialresul.htm",
                                dated: .filed("2026-10-14")),
            customerConcentration: .init(period: "Year ended Dec 31, 2025",
                                         facts: [.init(label: "Largest customer", value: "23.9% of net sales")],
                                         sourceTitle: "ASML annual report · Customer concentration",
                                         sourceURL: "https://ourbrand.asml.com/m/8ab959d4926657b/original/asml-2025-annual-report-strategic-report-section.pdf")
        ),
        "0001639920:SPOT:NYSE": .init(
            cik: "0001639920",
            whatItDoes: "Spotify runs a streaming service for music, podcasts and audiobooks.",
            howItMakesMoney: ["Charges for Premium subscriptions. Subscription revenue depends on the number of subscribers and what each plan costs.",
                              "Sells audio, video and display advertising directly and through advertising marketplaces."],
            operations: [.init(label: "Reported segments", value: "Premium and Ad-Supported")], listing: [],
            report: "Spotify FY2025 Form 20-F", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1639920/000162828026006874/ck0001639920-20251231.htm",
            whoPays: ["Listeners pay for Premium. Brands and advertising agencies pay for advertising."],
            currentFocus: .init(text: "Spotify expanded its program that lets eligible podcast creators earn revenue and announced a program to help emerging artists build an audience.",
                                report: "Spotify Q3 2026 earnings update",
                                sourceURL: "https://newsroom.spotify.com/2026-10-22/spotify-q3-2026-earnings/",
                                dated: .filed("2026-10-22"))
        ),
        "0000316709:SCHW:NYSE": .init(
            cik: "0000316709",
            whatItDoes: "Schwab provides brokerage, banking, investment advice and account services for independent financial advisers.",
            howItMakesMoney: ["Earns interest on securities and loans, including margin loans, after subtracting what it pays to fund those assets.",
                              "Earns asset management and administration fees, trading revenue and fees on certain client deposits held at partner banks."],
            operations: [.init(label: "Reported segments", value: "Investor Services and Advisor Services")], listing: [],
            report: "Charles Schwab FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/316709/000031670926000009/schw-20251231.htm",
            whoPays: ["Individual investors, employers that sponsor retirement plans, and independent advisers that use Schwab’s account services."],
            currentFocus: .init(text: "Schwab reported higher quarterly net interest revenue and said it had moved some partner-bank deposits onto its own balance sheet during the year.",
                                report: "Charles Schwab Q3 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/316709/000031670926000038/schw-20260930.htm",
                                dated: .periodEnded("2026-09-30"))
        ),
        "0000006281:ADI:Nasdaq": .init(
            cik: "0000006281",
            whatItDoes: "Analog Devices makes chips that sense and process real-world signals such as sound, motion and temperature, and control power in electronic devices.",
            howItMakesMoney: ["Sells standard chips such as data converters and power controllers, as well as chips designed for specific applications.",
                              "Sells directly and through distributors and sales representatives."],
            operations: [.init(label: "End markets", value: "Industrial, automotive, communications and consumer")], listing: [],
            report: "Analog Devices FY2025 annual report", source: .annual(periodEnd: "2025-11-01"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/6281/000000628125000153/adi-20251101.htm",
            whoPays: ["Equipment manufacturers and suppliers that build components for electronic systems."],
            currentFocus: .init(text: "Analog Devices said data center and industrial customers led its fourth-quarter revenue growth.",
                                report: "Analog Devices Q4 FY2026 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/6281/000000628126000087/adiq426exhibit991.htm",
                                dated: .filed("2026-11-24"))
        ),
        "0000769397:ADSK:Nasdaq": .init(
            cik: "0000769397",
            whatItDoes: "Autodesk makes design and engineering software for buildings, products and digital media.",
            howItMakesMoney: ["Charges recurring fees for software subscriptions and cloud services, including agreements with large customers.",
                              "Sells software directly and through partners. Billing can occur ahead of when Autodesk recognizes the revenue."],
            operations: [.init(label: "Product families", value: "Buildings and infrastructure, AutoCAD, manufacturing, and media and entertainment")],
            listing: [], report: "Autodesk FY2026 annual report", source: .annual(periodEnd: "2026-01-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/769397/000076939726000015/adsk-20260131.htm",
            whoPays: ["Architects, engineers, contractors, manufacturers and media production companies."],
            currentFocus: .init(text: "Autodesk cited strength in construction and emerging markets and raised the midpoint of its full-year revenue outlook.",
                                report: "Autodesk Q3 FY2027 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/769397/000076939726000069/q327pressrelease.htm",
                                dated: .filed("2026-11-24"))
        ),
        "0001327811:WDAY:Nasdaq": .init(
            cik: "0001327811",
            whatItDoes: "Workday makes cloud software that employers use for human resources, finance and planning.",
            howItMakesMoney: ["Charges subscription fees for access to its cloud applications and support. These fees make up most of its revenue.",
                              "Charges for professional services such as setting up the software, improving how it is used and training staff."],
            operations: [], listing: [], report: "Workday FY2026 annual report", source: .annual(periodEnd: "2026-01-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1327811/000132781126000014/wday-20260131.htm",
            whoPays: ["Employers pay for the applications they subscribe to. Subscription fees depend in part on the number of workers."],
            currentFocus: .init(text: "Workday raised its full-year subscription revenue outlook when it reported its October quarter.",
                                report: "Workday Q3 FY2027 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1327811/000132781126000057/wday-10312026x991.htm",
                                dated: .filed("2026-11-24"))
        ),
        "0000723125:MU:Nasdaq": .init(
            cik: "0000723125",
            whatItDoes: "Micron designs and manufactures chips and drives that store data and feed it to processors.",
            howItMakesMoney: ["Sells memory chips and modules, including high-bandwidth memory for AI servers and lower-power memory for phones.",
                              "Sells NAND flash chips and solid-state drives for data centers, computers, cars and other devices."],
            operations: [], listing: [],
            report: "Micron FY2026 annual report", source: .annual(periodEnd: "2026-09-03"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/723125/000072312526000023/mu-20260903.htm",
            whoPays: ["Large cloud operators and server makers, along with phone, PC, automotive and industrial equipment makers."],
            currentFocus: .init(text: "Micron began large-scale production of its HBM4 chips for AI servers in fiscal 2026. It was developing the next generation, HBM4E.",
                                report: "Micron FY2026 annual report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/723125/000072312526000023/mu-20260903.htm",
                                dated: .periodEnded("2026-09-03"))
        ),
        "0000707549:LRCX:Nasdaq": .init(
            cik: "0000707549",
            whatItDoes: "Lam Research makes machines that add, remove and clean layers of material on silicon wafers as chipmakers build devices.",
            howItMakesMoney: ["Sells new equipment for wafer fabrication, including deposition, etch and cleaning systems.",
                              "Sells maintenance, spare parts, upgrades and equipment for older manufacturing processes."],
            operations: [.init(label: "Core processes", value: "Deposition, etch and wafer cleaning")], listing: [],
            report: "Lam Research FY2026 annual report", source: .annual(periodEnd: "2026-06-28"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/707549/000070754926000037/lrcx-20260628.htm",
            whoPays: ["Memory manufacturers, foundries that make chips for other companies, and semiconductor companies with their own factories."],
            currentFocus: .init(text: "Lam attributed its September quarter’s sales growth from June to strong systems demand from foundry and memory customers.",
                                report: "Lam Research Q1 FY2027 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/707549/000070754926000054/lrcx-20260927.htm",
                                dated: .periodEnded("2026-09-27"))
        ),
        "0000006951:AMAT:Nasdaq": .init(
            cik: "0000006951",
            whatItDoes: "Applied Materials makes equipment that deposits, shapes and measures materials as manufacturers build chips and displays.",
            howItMakesMoney: ["Semiconductor Systems sells chipmaking equipment used in multiple steps of wafer fabrication.",
                              "Applied Global Services sells maintenance, spare parts and software that helps run chip factories."],
            operations: [.init(label: "Reported segments", value: "Semiconductor Systems and Applied Global Services")], listing: [],
            report: "Applied Materials FY2025 annual report", source: .annual(periodEnd: "2025-10-26"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/6951/000162828025056742/amat-20251026.htm",
            whoPays: ["Chip manufacturers buy equipment and factory support. Display-panel manufacturers buy equipment for making screens."],
            currentFocus: .init(text: "Applied Materials opened its EPIC research center in Silicon Valley and announced four more research partnerships in its November results.",
                                report: "Applied Materials Q4 FY2026 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/6951/000162828026073360/exhibit991q42026earningsre.htm",
                                dated: .filed("2026-11-12"))
        ),
        "0000319201:KLAC:Nasdaq": .init(
            cik: "0000319201",
            whatItDoes: "KLA makes inspection and measurement tools that help chipmakers spot defects and measure what is happening on a production line.",
            howItMakesMoney: ["Sells equipment and software for quality checks during wafer fabrication, packaging and circuit board production.",
                              "Sells service contracts, upgrades and specialized equipment for processes such as etching and deposition."],
            operations: [.init(label: "Largest reported segment", value: "Semiconductor Process Control")], listing: [],
            report: "KLA FY2026 annual report", source: .annual(periodEnd: "2026-06-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/319201/000031920126000027/klac-20260630.htm",
            whoPays: ["Chipmakers, wafer suppliers, and companies that make photomasks, chip packages and circuit boards."],
            currentFocus: .init(text: "KLA said higher sales volumes lifted September-quarter revenue and net income. It increased purchase commitments to secure key components.",
                                report: "KLA Q1 FY2027 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/319201/000031920126000034/klac-20260930.htm",
                                dated: .periodEnded("2026-09-30")),
            customerConcentration: .init(period: "Fiscal year ended June 30, 2026",
                facts: [.init(label: "TSMC’s share of total revenue", value: "More than 10%")],
                sourceTitle: "KLA FY2026 annual report",
                sourceURL: "https://www.sec.gov/Archives/edgar/data/319201/000031920126000027/klac-20260630.htm")
        ),
        "0001321655:PLTR:Nasdaq": .init(
            cik: "0001321655",
            whatItDoes: "Palantir makes software that helps organizations combine data, analyze it and act on it in their daily work.",
            howItMakesMoney: ["Charges for cloud subscriptions and for software that customers run in their own environments.",
                              "Also sells services such as training, support and help configuring deployments."],
            operations: [.init(label: "Platforms", value: "Gotham, Foundry, Apollo and the Artificial Intelligence Platform (AIP)")],
            listing: [], report: "Palantir FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000011/pltr-20251231.htm",
            whoPays: ["Government agencies and commercial organizations. Palantir reports those two groups as separate segments."],
            currentFocus: .init(text: "Palantir reported expanding sales to existing government and commercial customers. Third-party cloud hosting was its largest reported increase in cost of revenue.",
                                report: "Palantir Q3 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1321655/000132165526000048/pltr-20260930.htm",
                                dated: .periodEnded("2026-09-30"))
        ),
        "0001441816:MDB:Nasdaq": .init(
            cik: "0001441816",
            whatItDoes: "MongoDB makes a database that lets application developers store information as flexible documents.",
            howItMakesMoney: ["Charges for usage of Atlas, a database MongoDB runs and maintains across cloud providers.",
                              "Sells subscriptions to Enterprise Advanced for customers who run the software themselves, plus support and professional services."],
            operations: [.init(label: "Paid products", value: "Atlas and Enterprise Advanced")], listing: [],
            report: "MongoDB FY2026 annual report", source: .annual(periodEnd: "2026-01-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1441816/000162828026016799/mdb-20260131.htm",
            whoPays: ["Organizations whose software teams build and maintain applications, including customers moving existing workloads to Atlas."],
            currentFocus: .init(text: "MongoDB added Voyage AI models to Atlas so application developers can search by meaning and improve the ordering of search results.",
                                report: "MongoDB Q2 FY2027 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1441816/000162828026059830/mdb-20260731.htm",
                                dated: .periodEnded("2026-07-31"))
        ),
        "0001535527:CRWD:Nasdaq": .init(
            cik: "0001535527",
            whatItDoes: "CrowdStrike makes cloud security software that detects and responds to threats across devices, cloud workloads and employee accounts.",
            howItMakesMoney: ["Charges subscriptions for the Falcon platform and its security modules.",
                              "Sells professional services, including help investigating and responding to breaches."],
            operations: [], listing: [],
            report: "CrowdStrike FY2026 annual report", source: .annual(periodEnd: "2026-01-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000010/crwd-20260131.htm",
            whoPays: ["Businesses and government organizations buy directly or through security service providers and channel partners."],
            currentFocus: .init(text: "CrowdStrike announced an agreement to acquire Zscaler and bring its network security into Falcon. The transaction remains subject to closing conditions.",
                                report: "CrowdStrike merger filing",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1535527/000110465926130785/tm2630454d1_8k.htm",
                                dated: .filed("2026-11-23"))
        ),
        "0001571996:DELL:NYSE": .init(
            cik: "0001571996",
            whatItDoes: "Dell sells personal computers and the servers, storage and networking equipment organizations use to run their technology.",
            howItMakesMoney: ["Infrastructure Solutions Group sells storage, networking and servers, including servers built for AI workloads.",
                              "Client Solutions Group sells computers, workstations and accessories. Dell also charges for deployment and support."],
            operations: [.init(label: "Reported segments", value: "Infrastructure Solutions Group and Client Solutions Group")], listing: [],
            report: "Dell FY2026 annual report", source: .annual(periodEnd: "2026-01-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1571996/000157199626000008/dell-20260130.htm",
            whoPays: ["Companies and other organizations buy infrastructure and PCs. Individual customers also buy Dell computers and accessories."],
            currentFocus: .init(text: "In its July quarter, Dell said it shipped more AI servers. It also reported buying more components and carrying more inventory to meet demand.",
                                report: "Dell Q2 FY2027 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1571996/000157199626000046/dell-20260731.htm",
                                dated: .periodEnded("2026-07-31"))
        ),
        "0001645590:HPE:NYSE": .init(
            cik: "0001645590",
            whatItDoes: "Hewlett Packard Enterprise provides servers, networking and cloud-management tools for organizations that run their own IT systems.",
            howItMakesMoney: ["Sells servers, storage and network equipment, including gear for AI data centers.",
                              "Charges for services and flexible infrastructure through GreenLake, and leases and finances technology through Financial Services."],
            operations: [], listing: [], report: "HPE FY2025 annual report", source: .annual(periodEnd: "2025-10-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1645590/000164559025000130/hpe-20251031.htm",
            whoPays: ["Businesses of different sizes and public-sector customers buy directly or through resellers and partners."],
            currentFocus: .init(text: "HPE reported higher revenue in Cloud & AI and Networking for its October quarter and raised its fiscal 2027 revenue growth outlook.",
                                report: "HPE Q4 FY2026 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1645590/000164559026000097/ex-991x11232026x8k.htm",
                                dated: .filed("2026-11-23"))
        ),
        "0001713683:ZS:Nasdaq": .init(
            cik: "0001713683",
            whatItDoes: "Zscaler runs a cloud security service that checks and controls how employees, devices and applications connect to company systems and the internet.",
            howItMakesMoney: ["Charges subscriptions for access to its cloud security platform and related support.",
                              "Sells directly and through partners that resell or implement the services."],
            operations: [.init(label: "Platform", value: "Zero Trust Exchange")], listing: [],
            report: "Zscaler FY2026 annual report", source: .annual(periodEnd: "2026-07-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1713683/000171368326000157/zs-20260731.htm",
            whoPays: ["Organizations pay to protect their employees, applications and data."],
            currentFocus: .init(text: "Zscaler agreed to be acquired by CrowdStrike in an all-stock deal. The agreement requires shareholder and regulatory approvals and other closing conditions.",
                                report: "Zscaler merger filing",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1713683/000110465926130801/tm2630454d2_425.htm",
                                dated: .filed("2026-11-23"))
        ),
        "0001818874:SOFI:Nasdaq": .init(
            cik: "0001818874",
            whatItDoes: "SoFi provides online lending, banking and investing, and sells financial software to other companies.",
            howItMakesMoney: ["Earns net interest after funding costs, as well as fees from arranging, selling and servicing loans.",
                              "Earns fees from products such as payments and brokerage, and charges institutions for payments and banking technology."],
            operations: [.init(label: "Reported segments", value: "Lending, Technology Platform and Financial Services")], listing: [],
            report: "SoFi FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1818874/000181887426000013/sofi-20251231.htm",
            whoPays: ["Consumers borrow, bank and invest through SoFi. Financial institutions and other partners pay for technology or for SoFi to arrange loans."],
            currentFocus: .init(text: "In its September quarter, SoFi attributed higher fee-based revenue to loan originations, card fees and brokerage. Its platform also arranges loans for other lenders.",
                                report: "SoFi Q3 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1818874/000181887426000070/sofi-20260930.htm",
                                dated: .periodEnded("2026-09-30"))
        ),
        "0001736297:ALAB:Nasdaq": .init(
            cik: "0001736297",
            whatItDoes: "Astera Labs designs chips and hardware that move data between processors, memory and networks in AI servers.",
            howItMakesMoney: ["Sells connectivity chips, cable modules and switches to customers directly and through distributors.",
                              "Software helps customers deploy and monitor the hardware."],
            operations: [], listing: [],
            report: "Astera Labs FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1736297/000173629726000010/alab-20251231.htm",
            whoPays: ["Major cloud operators, AI chip makers and server manufacturers use the products. Their manufacturing partners and distributors often buy them."],
            currentFocus: .init(text: "Astera Labs reported that stronger demand for its Scorpio, Aries and Taurus products helped lift shipments in the September quarter.",
                                report: "Astera Labs Q3 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1736297/000173629726000045/alab-20260930.htm",
                                dated: .periodEnded("2026-09-30"))
        ),
        "0001596532:ANET:NYSE": .init(
            cik: "0001596532",
            whatItDoes: "Arista makes Ethernet switches, routers and software that move data through cloud, enterprise and AI networks.",
            howItMakesMoney: ["Sells networking hardware with its EOS operating system, plus cables and optical components.",
                              "Charges for renewable maintenance and technical support, often sold alongside the equipment."],
            operations: [.init(label: "Software", value: "EOS network operating system")], listing: [],
            report: "Arista Networks 2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1596532/000159653226000013/anet-20251231.htm",
            whoPays: ["Cloud providers, enterprises and other network operators buy directly or through channel partners."],
            currentFocus: .init(text: "Arista attributed September-quarter product growth to demand for its switching and routing platforms. Support renewals and the expanding installed base contributed to service growth.",
                                report: "Arista Networks September 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1596532/000159653226000254/anet-20260930.htm",
                                dated: .periodEnded("2026-09-30"))
        ),
        "0001807794:CRDO:Nasdaq": .init(
            cik: "0001807794",
            whatItDoes: "Credo designs chips, optical modules and active electrical cables that carry data between equipment in large networks.",
            howItMakesMoney: ["Sells cables, optical transceivers and chips that transmit or clean up high-speed signals.",
                              "Also licenses some chip designs and sells development work for customer projects."],
            operations: [.init(label: "Products", value: "Copper and optical connections")], listing: [],
            report: "Credo fiscal 2026 annual report", source: .annual(periodEnd: "2026-05-02"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1807794/000162828026043303/crdo-20260502.htm",
            whoPays: ["Large cloud data centers, equipment makers and other chip and network companies use its products or licensed designs."],
            currentFocus: .init(text: "Credo said higher shipments of active electrical cables to large cloud data centers accounted for most of its August-quarter revenue growth.",
                                report: "Credo fiscal 2027 first-quarter report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1807794/000162828026060111/crdo-20260801.htm",
                                dated: .periodEnded("2026-08-01"))
        ),
        "0001835632:MRVL:Nasdaq": .init(
            cik: "0001835632",
            whatItDoes: "Marvell designs chips for data centers, communications networks and storage, including chips tailored to specific customers.",
            howItMakesMoney: ["Sells custom chips for customers’ compute and networking systems.",
                              "Sells standard chips used in optical connections, network switches and storage devices."],
            operations: [.init(label: "Chip design", value: "Custom and standard silicon")], listing: [],
            report: "Marvell fiscal 2026 annual report", source: .annual(periodEnd: "2026-01-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1835632/000183563226000011/mrvl-20260131.htm",
            whoPays: ["Cloud operators, network equipment makers and storage companies buy these products."],
            currentFocus: .init(text: "Marvell linked its August-quarter data center growth to AI demand across optical connections, custom chips, storage and switching.",
                                report: "Marvell fiscal 2027 second-quarter report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1835632/000183563226000025/mrvl-20260801.htm",
                                dated: .periodEnded("2026-08-01"))
        ),
        "0001030894:CLS:NYSE": .init(
            cik: "0001030894",
            whatItDoes: "Celestica designs and builds data center equipment and manufactures complex products for other companies.",
            howItMakesMoney: ["Sells networking, computing and storage products through Connectivity and Cloud Solutions.",
                              "Offers design, manufacturing and supply-chain services through Advanced Technology Solutions."],
            operations: [.init(label: "Reported segments", value: "Connectivity and Cloud Solutions, and Advanced Technology Solutions")],
            listing: [.init(label: "Common shares", value: "NYSE and Toronto Stock Exchange")],
            report: "Celestica 2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1030894/000103089426000011/cls-20251231.htm",
            whoPays: ["Cloud providers and equipment makers buy its data center hardware. It also serves aerospace, defense, medical and industrial equipment companies."],
            currentFocus: .init(text: "Celestica reported higher September-quarter sales across networking and compute and storage. It raised equity to expand manufacturing capacity and meet customer growth.",
                                report: "Celestica September 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1030894/000103089426000050/cls-20260930.htm",
                                dated: .periodEnded("2026-09-30")),
            customerConcentration: .init(period: "Quarter ended September 30, 2026",
                                         facts: [.init(label: "Largest customer", value: "35% of total revenue"),
                                                 .init(label: "Next two customers", value: "17% and 14% of total revenue")],
                                         sourceTitle: "Celestica September 2026 quarterly report",
                                         sourceURL: "https://www.sec.gov/Archives/edgar/data/1030894/000103089426000050/cls-20260930.htm")
        ),
        "0001973239:ARM:Nasdaq": .init(
            cik: "0001973239",
            whatItDoes: "Arm designs processor technology that other companies use to create chips for phones, cars, servers and other devices.",
            howItMakesMoney: ["Charges for access to processor designs and related support, sometimes as customers reach agreed development milestones.",
                              "Earns a royalty on chips its customers sell under license."],
            operations: [.init(label: "Technology", value: "Processor designs, architecture licenses and computing platforms")],
            listing: [.init(label: "U.S. listing", value: "Nasdaq American depositary shares")],
            report: "Arm fiscal 2026 annual report", source: .annual(periodEnd: "2026-03-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1973239/000197323926000097/arm-20260331.htm",
            whoPays: ["Chip designers and device makers license Arm technology for products including phones, servers, cars and connected devices."],
            currentFocus: .init(text: "Arm says more data center chips lifted royalties. It is also expanding into finished chips with its AGI processor.",
                                report: "Arm fiscal 2027 second-quarter results",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1973239/000197323926000142/arm-20260930.htm",
                                dated: .filed("2026-11-04"))
        ),
        "0000050863:INTC:Nasdaq": .init(
            cik: "0000050863",
            whatItDoes: "Intel designs processors for personal computers and servers and runs factories that make chips.",
            howItMakesMoney: ["Sells processors and related products for PCs, data centers and networks.",
                              "Intel Foundry makes and packages chips. Most of its reported sales are within Intel, with a smaller share from outside customers."],
            operations: [.init(label: "Reported segments", value: "Client Computing, Data Center and AI, and Intel Foundry")],
            listing: [],
            report: "Intel 2025 annual report", source: .annual(periodEnd: "2025-12-27"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/50863/000005086326000011/intc-20251227.htm",
            whoPays: ["Computer and server makers, cloud providers and distributors buy Intel products. Some chip companies buy manufacturing and packaging services."],
            currentFocus: .init(text: "Intel says it has started shipping chips made with its 18A process. It is developing its next 14A process and says the pace of factory expansion depends on committed demand.",
                                report: "Intel September 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/50863/000005086326000191/intc-20260926.htm",
                                dated: .periodEnded("2026-09-26"))
        ),
        "0001734722:PATH:NYSE": .init(
            cik: "0001734722",
            whatItDoes: "UiPath makes software that automates repetitive office tasks and coordinates work across people, software robots and AI agents.",
            howItMakesMoney: ["Sells software licenses, cloud subscriptions, and maintenance and support.",
                              "Charges for services such as setting up automation and training customers."],
            operations: [], listing: [],
            report: "UiPath FY2026 annual report", source: .annual(periodEnd: "2026-01-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1734722/000173472226000012/path-20260131.htm",
            whoPays: ["Companies and public-sector organizations in fields such as finance, health care, manufacturing and retail."],
            currentFocus: .init(text: "UiPath is expanding from rule-based task automation into software that uses AI agents to carry out larger workflows across an organization.",
                                report: "UiPath Q2 FY2027 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1734722/000173472226000050/path-20260731.htm",
                                dated: .periodEnded("2026-07-31"))
        ),
        "0001753539:BKSY:NYSE": .init(
            cik: "0001753539",
            whatItDoes: "BlackSky operates Earth-imaging satellites and sells software that helps customers review imagery and track changes over time.",
            howItMakesMoney: ["Sells new and archived satellite imagery and analytics through subscriptions and on-demand purchases.",
                              "Sells satellite systems and related services to customers that want to operate their own equipment."],
            operations: [], listing: [],
            report: "BlackSky FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1753539/000175353926000032/bksy-20251231.htm",
            whoPays: ["U.S. and international government agencies account for much of its business. Commercial organizations also buy its services."],
            currentFocus: .init(text: "BlackSky reported continued investment in its newer satellites, imagery software and internal infrastructure.",
                                report: "BlackSky Q3 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1753539/000175353926000161/bksy-20260930.htm",
                                dated: .periodEnded("2026-09-30"))
        ),
        "0001878848:IREN:Nasdaq": .init(
            cik: "0001878848",
            whatItDoes: "IREN runs data centers and rents access to GPUs for AI workloads. It has also used some of those sites to mine Bitcoin.",
            howItMakesMoney: ["Customers pay for GPU computing under contracts or based on usage.",
                              "Bitcoin mining earns network rewards and transaction fees. IREN sells the Bitcoin it earns."],
            operations: [], listing: [],
            report: "IREN FY2026 annual report", source: .annual(periodEnd: "2026-06-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1878848/000187884826000052/iren-20260630.htm",
            whoPays: ["AI cloud customers rent computing capacity. The Bitcoin business earns network rewards instead of charging cloud customers."],
            currentFocus: .init(text: "IREN reported that it began recording AI Cloud lease revenue after Microsoft accepted the first Horizon data center. Management targeted the end of 2026 for most of the shift from mining to AI Cloud.",
                                report: "IREN Q1 FY2027 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1878848/000187884826000066/iren-20260930.htm",
                                dated: .periodEnded("2026-09-30"))
        ),
    ]

    private static let profiles: [String: Self] = [
        "NVDA": .init(
            cik: "0001045810",
            whatItDoes: "NVIDIA designs chips, networking systems and software for accelerated computing, from AI data centers to gaming.",
            howItMakesMoney: ["Reports revenue in two segments: Compute & Networking, and Graphics.",
                              "Sells data center platforms that combine GPUs, CPUs, networking and software, plus gaming and professional graphics products."],
            operations: [.init(label: "Manufacturing", value: "Uses external wafer fabrication, packaging and test partners")],
            listing: [],
            report: "NVIDIA FY2026 annual report", source: .annual(periodEnd: "2026-01-25"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm",
            whoPays: ["Cloud service providers, AI model developers and enterprises building data centers.",
                      "Computer makers, system integrators and distributors that build NVIDIA chips into their products."],
            currentFocus: .init(text: "NVIDIA began shipping its Vera Rubin AI systems, with early deployments at several cloud providers.",
                                report: "NVIDIA Q3 FY2027 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/q3fy27pr.htm",
                                dated: .filed("2026-11-17")),
            customerConcentration: .init(
                period: "Quarter ended October 25, 2026",
                facts: [.init(label: "Individual shares of total revenue for three direct customers", value: "14%, 11% and 11%")],
                sourceTitle: "NVIDIA SEC exhibit · Customer Concentration",
                sourceURL: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000088/supplementalfinancialinfor.htm"
            )
        ),
        "AAPL": .init(
            cik: "0000320193",
            whatItDoes: "Apple makes iPhone, Mac, iPad and wearables, and sells services through its device ecosystem.",
            howItMakesMoney: ["Device sales: iPhone, Mac, iPad, and Wearables, Home and Accessories.",
                              "Services over the life of a device: the App Store, cloud storage, AppleCare, subscriptions and payments."],
            operations: [.init(label: "Reporting", value: "Segments are organized by geography")],
            listing: [],
            report: "Apple FY2026 annual report", source: .annual(periodEnd: "2026-09-26"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm",
            whoPays: ["Consumers, businesses, schools and governments.",
                      "Buyers reach Apple through its own stores and online, and through carriers, retailers and resellers."],
            currentFocus: .init(text: "Apple highlighted its new iPhone lineup, touch coming to Mac, and an updated Siri for the holiday season.",
                                report: "Apple Q4 FY2026 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/320193/000032019326000024/a8-kex991q4202609262026.htm",
                                dated: .filed("2026-11-02"))
        ),
        "GOOG": alphabet(shareClass: "Class C stock generally has no voting rights"),
        "GOOGL": alphabet(shareClass: "Class A stock carries one vote per share"),
        "TSM": .init(
            cik: "0001046179",
            whatItDoes: "TSMC manufactures chips from customers’ designs and provides advanced packaging.",
            howItMakesMoney: ["Works as a dedicated semiconductor foundry: it makes chips that customers design, rather than selling chips of its own design.",
                              "Customers contract for wafer manufacturing on its process technologies, with advanced packaging and testing."],
            operations: [.init(label: "Services", value: "Wafer manufacturing and advanced packaging")],
            listing: [.init(label: "U.S. listing", value: "One NYSE-listed ADS represents five Taiwan-listed common shares")],
            report: "TSMC FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/tsm-20251231.htm",
            whoPays: ["Chip design companies without their own factories, and integrated device and system companies."],
            currentFocus: .init(text: "TSMC is increasing production of its 2-nanometer chips. Management expects strong demand for its most advanced processes.",
                                report: "TSMC Q3 2026 earnings release",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000726/a3q26e_withguidancexfinal.htm",
                                dated: .filed("2026-10-15"))
        ),
        "ANT": .init(
            cik: "0002130357",
            whatItDoes: "Anthropic develops Claude AI models and sells access through its own products and cloud partners.",
            howItMakesMoney: ["Direct: subscriptions to its own Claude products and metered API usage.",
                              "Cloud channel: its models are also delivered and billed through cloud partners."],
            operations: [],
            listing: [.init(label: "U.S. listing", value: "Nasdaq-listed Class A common stock")],
            report: "Anthropic final IPO prospectus", source: .prospectus,
            filingURL: "https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm",
            whoPays: ["People and organizations subscribing to Claude.",
                      "Developers and businesses paying for API usage, directly or through a cloud partner."],
            currentFocus: .init(text: "The prospectus describes Anthropic’s push to expand computing capacity and put Claude into more enterprise workflows.",
                                report: "Anthropic final IPO prospectus",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm",
                                dated: .filed("2026-11-19")),
            customerConcentration: .init(
                period: "Nine months ended September 30, 2026",
                facts: [.init(label: "Total revenue from the five largest customers", value: "About 25%"),
                        .init(label: "Share from any one customer", value: "10% or less")],
                sourceTitle: "Anthropic SEC prospectus · Risk Factors",
                sourceURL: "https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm"
            )
        ),
        "MSFT": .init(
            cik: "0000789019",
            whatItDoes: "Microsoft sells cloud, productivity and computing products, including Azure, Microsoft 365, Windows and Xbox.",
            howItMakesMoney: ["Reports revenue in two segments: Agents and Infra, and Devices and Consumer.",
                              "These replaced the three segments in its previous annual report, so the two structures aren’t compared."],
            operations: [.init(label: "Azure", value: "Cloud infrastructure and platform services")],
            listing: [],
            report: "Microsoft Q1 FY2027 quarterly report", source: .quarterly(periodEnd: "2026-09-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/789019/000119312526436133/msft-20260930.htm"
        ),
        "AMZN": .init(
            cik: "0001018724",
            whatItDoes: "Amazon operates online and physical stores, a third-party marketplace and the AWS cloud business.",
            howItMakesMoney: ["Reports revenue in three segments: North America, International and AWS.",
                              "Also earns from seller fulfillment services, advertising and subscriptions."],
            operations: [],
            listing: [],
            report: "Amazon FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1018724/000101872426000004/amzn-20251231.htm"
        ),
        "META": .init(
            cik: "0001326801",
            whatItDoes: "Meta operates Facebook, Instagram, Messenger and WhatsApp, and develops consumer hardware and software through Reality Labs.",
            howItMakesMoney: ["Advertising is its main source of revenue."],
            operations: [.init(label: "Reality Labs", value: "Virtual and augmented reality products")],
            listing: [],
            report: "Meta FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1326801/000162828026003942/meta-20251231.htm"
        ),
        "TSLA": .init(
            cik: "0001318605",
            whatItDoes: "Tesla makes electric vehicles and sells energy generation and storage products.",
            howItMakesMoney: ["Reports revenue in two segments: Automotive, and Energy Generation and Storage."],
            operations: [.init(label: "Energy storage", value: "Powerwall serves homes and smaller sites. Megapack serves commercial and utility customers.")],
            listing: [],
            report: "Tesla FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1318605/000162828026003952/tsla-20251231.htm"
        ),
        "AMD": .init(
            cik: "0000002488",
            whatItDoes: "AMD designs processors, graphics chips and accelerators for data centers, personal computers, gaming systems and embedded applications.",
            howItMakesMoney: ["Reports revenue in three segments: Data Center, Client and Gaming, and Embedded."],
            operations: [],
            listing: [.init(label: "U.S. listing", value: "Nasdaq common stock")],
            report: "AMD quarterly report · September 2026", source: .quarterly(periodEnd: "2026-09-26"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/2488/000000248826000191/amd-20260926.htm"
        ),
        "AVGO": .init(
            cik: "0001730168",
            whatItDoes: "Broadcom designs semiconductors and networking products and sells software for enterprise infrastructure.",
            howItMakesMoney: ["Reports revenue in two segments: Semiconductor Solutions, and Infrastructure Software."],
            operations: [.init(label: "Software", value: "Private cloud, mainframe and cybersecurity products")],
            listing: [],
            report: "Broadcom quarterly report · August 2026", source: .quarterly(periodEnd: "2026-08-02"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1730168/000173016826000080/avgo-20260802.htm"
        ),
        "COST": .init(
            cik: "0000909832",
            whatItDoes: "Costco operates membership warehouses and online stores, selling a limited assortment of branded and private-label goods.",
            howItMakesMoney: ["Sells branded and private-label goods in membership warehouses and online.",
                              "Reports membership fees separately from net sales."],
            operations: [.init(label: "Private label", value: "Kirkland Signature")],
            listing: [],
            report: "Costco FY2026 annual report", source: .annual(periodEnd: "2026-08-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/909832/000090983226000093/cost-20260830.htm"
        )
    ]

    private static func alphabet(shareClass: String) -> Self {
        .init(
            cik: "0001652044",
            whatItDoes: "Alphabet is Google’s parent company. Its businesses include Search, YouTube and cloud computing.",
            howItMakesMoney: ["Advertising: advertisers pay for ads on Search, YouTube and partner sites, mostly when people click or view them.",
                              "Subscriptions, platforms and devices: YouTube and Google One subscriptions, Google Play and Pixel.",
                              "Google Cloud: infrastructure and platform services billed largely by usage, plus Workspace subscriptions."],
            operations: [],
            listing: [.init(label: "Share class", value: shareClass)],
            report: "Alphabet FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000018/goog-20251231.htm",
            whoPays: ["Advertisers, from small businesses to large brands.",
                      "Consumers paying for subscriptions, apps and devices.",
                      "Businesses and developers using Google Cloud and Workspace."],
            currentFocus: .init(text: "Alphabet is increasing investment in servers, networking and data centers to expand computing capacity for its services.",
                                report: "Alphabet Q3 2026 quarterly report",
                                sourceURL: "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm",
                                dated: .filed("2026-10-29"))
        )
    }

    /// "As of the NVIDIA FY2026 annual report, filed Feb 25, 2026."
    static func focusDate(_ focus: Focus, locale: Locale = .current) -> String {
        switch focus.dated {
        case .filed(let day): "From the \(focus.report), filed \(display(day, locale: locale))."
        case .periodEnded(let day): "From the \(focus.report), fiscal year ended \(display(day, locale: locale))."
        }
    }

    static func display(_ value: String, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return value }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
        style.timeZone = TimeZone(secondsFromGMT: 0)!
        return date.formatted(style)
    }

    /// The period end the cited filing covers, as `YYYY-MM-DD`; nil for a prospectus.
    var periodEnd: String? {
        switch source {
        case .annual(let end), .quarterly(let end): end
        case .prospectus: nil
        }
    }

    /// "From NVIDIA FY2026 annual report, fiscal year ended Jan 25, 2026."
    func attribution(locale: Locale = .current) -> String {
        func day(_ value: String) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let parts = value.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return value }
            var style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
            style.timeZone = TimeZone(secondsFromGMT: 0)!
            return date.formatted(style)
        }
        switch source {
        case .annual(let end): return "From the \(report), fiscal year ended \(day(end))."
        case .quarterly(let end): return "From the \(report), quarter ended \(day(end))."
        case .prospectus: return "From the \(report)."
        }
    }
}

/// Shares published together on page 2 of TSMC’s Q3 2026 management report.
enum TSMCRevenueShares {
    static let source = URL(string: "https://investor.tsmc.com/english/encrypt/files/encrypt_file/qr/phase4_reports/2026-10/f53a64fd40fc0b453f94e077e5aba8cad506f27b/3Q26%20ManagementReport.pdf")!

    static func supports(_ company: ResearchCompany) -> Bool {
        company.symbol == "TSM" && company.cik == "0001046179"
    }

    enum Basis: String, CaseIterable, Identifiable {
        case platform = "Platform", technology = "Technology", geography = "Geography"
        var id: Self { self }
        var denominator: String {
            self == .technology ? "total wafer revenue" : "total net revenue"
        }
        var rows: [Row] {
            switch self {
            case .platform:
                [
                    .init("High-performance computing", 68, 66, 57),
                    .init("Smartphones", 21, 22, 30),
                    .init("Internet of Things", 4, 5, 5),
                    .init("Automotive", 4, 4, 5),
                    .init("Digital consumer electronics", 1, 1, 1),
                    .init("Other", 2, 2, 2),
                ]
            case .technology:
                [
                    .init("2 nm", 8, 3, 0),
                    .init("3 nm", 33, 30, 23),
                    .init("5 nm", 28, 33, 37),
                    .init("7 nm", 10, 11, 14),
                    .init("16 / 20 nm", 6, 6, 7),
                    .init("28 nm", 6, 6, 7),
                    .init("40 / 45 nm", 2, 2, 3),
                    .init("65 nm", 4, 4, 4),
                    .init("90 nm to 0.13 μm", 1, 2, 2),
                    .init("0.15 μm and larger", 2, 3, 3),
                ]
            case .geography:
                [
                    .init("North America", 79, 78, 76),
                    .init("Asia Pacific", 10, 8, 9),
                    .init("China", 5, 6, 8),
                    .init("Japan", 3, 4, 4),
                    .init("Europe, Middle East and Africa", 3, 4, 3),
                ]
            }
        }

        var featured: Row {
            switch self {
            case .platform, .geography: rows[0]
            case .technology: .init("7 nm and more advanced", 79, 77, 74)
            }
        }
    }

    enum Comparison: String, CaseIterable, Identifiable {
        case priorYear = "Year over year", priorQuarter = "Previous quarter"
        var id: Self { self }
        var period: String { self == .priorYear ? "Q3 2025" : "Q2 2026" }
    }

    struct Row: Identifiable {
        let name: String
        let current: Int
        let priorQuarter: Int
        let priorYear: Int
        var id: String { name }

        init(_ name: String, _ current: Int, _ priorQuarter: Int, _ priorYear: Int) {
            self.name = name
            self.current = current
            self.priorQuarter = priorQuarter
            self.priorYear = priorYear
        }

        func previous(_ comparison: Comparison) -> Int {
            comparison == .priorYear ? priorYear : priorQuarter
        }

        func change(_ comparison: Comparison) -> Int {
            current - previous(comparison)
        }
    }
}

/// The Revenue breakdown's choices, built only from the sourced reports Kea holds for each period.
/// A dimension appears for a period only when a report of its own kind covers that period, and each
/// choice keeps its report's dates, unit and original link together. A report never fills the other cadence.
struct CompanyRevenueBreakdown {
    typealias Report = OwnerFinancialHistory.RevenueMix
    typealias Period = FinancialHistorySelection.Period

    enum Dimension: String, CaseIterable, Identifiable {
        case products, segments, markets, sources, geography
        var id: Self { self }

        var title: String {
            switch self {
            case .products: "Products"
            case .segments: "Segments"
            case .markets: "Markets"
            case .sources: "Revenue sources"
            case .geography: "Regions"
            }
        }

        /// Lower-case, for sentences such as "Products aren’t in the annual report."
        var noun: String {
            switch self {
            case .products: "products"
            case .segments: "segments"
            case .markets: "markets"
            case .sources: "revenue sources"
            case .geography: "regions"
            }
        }

        /// What the filed table actually is. Exhaustive, so a new report kind has to be placed deliberately.
        static func of(_ kind: Report.Kind) -> Self {
            switch kind {
            case .products, .amazonCategories, .microsoftProducts, .autodeskProductFamilies:
                .products
            case .businesses, .metaSegments, .microsoftFY2026, .microsoftFY2027, .micronSegments, .palantirSegments,
                 .hpeSegments, .spotifySegments, .celesticaSegments:
                .segments
            case .endMarkets, .marketPlatforms, .salesPlatforms, .analogDevicesMarkets, .marvellEndMarkets:
                .markets
            case .crowdStrikeServices, .workdayServices, .irenAnnual, .irenQuarterly, .asmlNetSales,
                 .lamResearchRevenue, .aristaRevenue, .armRevenueSources:
                .sources
            case .appleGeography:
                .geography
            }
        }
    }

    struct Option {
        let dimension: Dimension
        let period: Period
        let report: Report
        /// From the receipts bundled with the app rather than the connected read.
        let included: Bool
    }

    struct Selection {
        let shown: Option
        /// The chosen dimension, when this period lacks it but the other period's report has it.
        let elsewhere: Option?
    }

    private(set) var options: [Option] = []

    /// `annual` and `quarterly` list candidate reports with whether each is bundled. A report whose cadence
    /// doesn't match its slot is dropped, and only the first report of each dimension is kept per period.
    init(annual: [(report: Report, included: Bool)], quarterly: [(report: Report, included: Bool)]) {
        for (period, reports) in [(Period.quarterly, quarterly), (.annual, annual)] {
            for candidate in reports where (candidate.report.fiscalQuarter != nil) == (period == .quarterly) {
                let dimension = Dimension.of(candidate.report.kind)
                guard option(dimension, at: period) == nil else { continue }
                options.append(.init(dimension: dimension, period: period, report: candidate.report, included: candidate.included))
            }
        }
    }

    var isEmpty: Bool { options.isEmpty }

    /// Periods with at least one report, in the Financials order (Annual, Quarterly).
    var periods: [Period] { Period.allCases.filter { !dimensions(at: $0).isEmpty } }

    /// The most recent cadence available: the quarter when Kea has one.
    var defaultPeriod: Period? { periods.contains(.quarterly) ? .quarterly : periods.first }

    func dimensions(at period: Period) -> [Dimension] {
        Dimension.allCases.filter { option($0, at: period) != nil }
    }

    func option(_ dimension: Dimension, at period: Period) -> Option? {
        options.first { $0.dimension == dimension && $0.period == period }
    }

    /// The report to show for a requested period and preferred dimension. An unavailable period resolves to the
    /// default; an unavailable dimension resolves to the period's first, and names where the preferred one is.
    func selection(period requested: Period?, dimension preferred: Dimension?) -> Selection? {
        guard let period = requested.flatMap({ periods.contains($0) ? $0 : nil }) ?? defaultPeriod,
              let first = dimensions(at: period).first else { return nil }
        let dimension = preferred.flatMap { option($0, at: period) == nil ? nil : $0 } ?? first
        guard let shown = option(dimension, at: period) else { return nil }
        let other: Period = period == .annual ? .quarterly : .annual
        let elsewhere = preferred.flatMap { $0 == dimension ? nil : option($0, at: other) }
        return .init(shown: shown, elsewhere: elsewhere)
    }

    /// "Q1 FY2027 · quarter ended Sep 30, 2026" or "FY2026 · fiscal year ended Jun 30, 2026", from the report itself.
    static func reportingPeriod(_ report: Report, locale: Locale = .current) -> String {
        guard let latest = report.periods.first else { return report.fiscalQuarter == nil ? "Annual report" : "Quarterly report" }
        let end = CompanyAboutProfile.display(latest.periodEnd, locale: locale)
        if let quarter = report.fiscalQuarter { return "Q\(quarter) FY\(String(latest.fiscalYear)) · quarter ended \(end)" }
        return "FY\(String(latest.fiscalYear)) · fiscal year ended \(end)"
    }

    /// Shown when the chosen dimension exists only in the other period's report.
    static func elsewhereNote(_ option: Option, missingFrom period: Period, locale: Locale = .current) -> String {
        let report = period == .annual ? "annual report" : "quarterly report"
        return "\(option.dimension.title) aren’t in the \(report) Kea has. They’re reported for \(reportingPeriod(option.report, locale: locale))."
    }

    /// Shown when Kea holds a breakdown for one cadence only.
    static func singlePeriodNote(_ period: Period) -> String {
        "Kea has this breakdown for the \(period == .annual ? "annual" : "quarterly") report only."
    }
}

#if canImport(UIKit)
import SwiftUI

/// The About block on a company page. Uses `listedProfile` when the caller supplies one,
/// otherwise the bundled profile for the company; shows nothing when neither exists.
struct CompanyAboutSection: View {
    let company: ResearchCompany
    var showsIntro = true
    var listedProfile: CompanyAboutProfile? = nil
    var listedRevenue: IncludedListedRevenueMix.Reports? = nil
    var showsHeading = true
    @State private var showRevenueMix = false

    var body: some View {
        if let profile = listedProfile ?? CompanyAboutProfile.lookup(company) {
            VStack(alignment: .leading, spacing: 14) {
                if showsHeading { SectionHeader(title: "About") }
                if showsIntro {
                    block("Business overview") {
                        Text(profile.whatItDoes).font(.kea(.body)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                block("Revenue model") {
                    ForEach(profile.howItMakesMoney, id: \.self) { line in
                        Text(line).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // Sourced quantitative figures stay in the existing reported breakdown.
                    if TSMCRevenueShares.supports(company) || listedRevenue != nil
                        || (listedProfile == nil && OwnerFinancialHistory.RevenueMix.supports(cik: company.cik)) {
                        Button("Revenue breakdown") { showRevenueMix = true }
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityIdentifier("company.about.revenueMix")
                    }
                }
                if !profile.whoPays.isEmpty {
                    block("Customer base") {
                        ForEach(profile.whoPays, id: \.self) { line in
                            Text(line).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let concentration = profile.customerConcentration, let source = URL(string: concentration.sourceURL) {
                    block("Customer concentration") {
                        Text(concentration.period).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(concentration.facts, id: \.label) { fact($0) }
                        CompactSECFilingLink(title: concentration.sourceTitle, url: source)
                            .accessibilityIdentifier("company.about.customerConcentration.source")
                    }
                }
                if !profile.operations.isEmpty {
                    block("Operations") { ForEach(profile.operations, id: \.label) { fact($0) } }
                }
                if let background = profile.background, let source = URL(string: background.sourceURL) {
                    block("Corporate history") {
                        Text(background.text).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        CompactSECFilingLink(title: background.sourceTitle, url: source)
                            .accessibilityIdentifier("company.about.history.source")
                    }
                }
                // Qualitative and dated, with its own source inline.
                if let focus = profile.currentFocus, let source = URL(string: focus.sourceURL) {
                    block("Strategic priorities") {
                        Text(focus.text).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(CompanyAboutProfile.focusDate(focus)).font(.kea(.caption)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        CompactSECFilingLink(title: focus.report, url: source)
                            .accessibilityIdentifier("company.about.focus.source")
                    }
                    .accessibilityIdentifier("company.about.focus")
                }
                block("Listing") {
                    fact(.init(label: "Ticker and SEC issuer", value: "\(company.symbol) · CIK \(company.cik)"))
                    ForEach(profile.listing, id: \.label) { fact($0) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.attribution()).font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = URL(string: profile.filingURL) {
                        CompactSECFilingLink(title: profile.report, url: url)
                            .accessibilityIdentifier("company.about.report.source")
                    }
                }
            }
            .sheet(isPresented: $showRevenueMix) {
                if TSMCRevenueShares.supports(company) {
                    TSMCRevenueShareReader()
                } else {
                    CompanyRevenueMixReader(company: company, profile: profile, listedRevenue: listedRevenue)
                }
            }
            .onChange(of: company.symbol) { _, _ in showRevenueMix = false }
        }
    }

    private func block<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func fact(_ fact: CompanyAboutProfile.Fact) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(fact.label).font(.kea(.caption)).foregroundStyle(Palette.muted)
            Text(fact.value).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Kea's own sheet header for Revenue breakdown: a mono kicker, the company and a round close control.
private struct RevenueBreakdownHeader: View {
    let title: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Kicker(text: "Revenue breakdown")
                Text(title).font(.display(.title3)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.kea(.footnote, weight: .bold)).foregroundStyle(Palette.ink)
                    .frame(width: 32, height: 32)
                    .background(Palette.raised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close revenue breakdown")
            .accessibilityIdentifier("company.revenueMix.close")
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 2)
        .readableWidth()
    }
}

private extension View {
    /// Kea sheet surface: canvas background, rounded top and a visible grabber for swipe-down dismissal.
    func revenueBreakdownSheet() -> some View {
        presentationBackground(Palette.canvas)
            .presentationCornerRadius(28)
            .presentationDragIndicator(.visible)
    }
}

/// Sheet showing TSMC's revenue shares by platform, technology or geography, with a comparison
/// to an earlier period.
private struct TSMCRevenueShareReader: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var basis: TSMCRevenueShares.Basis = .platform
    @State private var comparison: TSMCRevenueShares.Comparison = .priorYear

    var body: some View {
        VStack(spacing: 0) {
            RevenueBreakdownHeader(title: "TSMC") { dismiss() }
            TextTabs(options: TSMCRevenueShares.Basis.allCases.map { ($0, $0.rawValue) }, selection: $basis)
                .padding(.horizontal, 20)
                .readableWidth()
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    featured
                    SafariLinkButton(title: "Original TSMC management report", url: TSMCRevenueShares.source, prominent: false)
                        .accessibilityIdentifier("tsm.mix.source")
                    Picker("Compare with", selection: $comparison) {
                        ForEach(TSMCRevenueShares.Comparison.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("tsm.mix.comparison")
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(basis.rows) { row in
                            shareRow(row)
                            Hairline()
                        }
                    }
                    Text(basis == .technology
                         ? "TSMC rounds these shares. The 7 nm and more advanced figure adds the four reported leading-edge shares."
                         : "TSMC rounds these shares. Changes are in percentage points.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                .padding(20)
                .readableWidth()
            }
        }
        .canvasBackground()
        .revenueBreakdownSheet()
    }

    private var featured: some View {
        let row = basis.featured
        return VStack(alignment: .leading, spacing: 7) {
            Text("TSMC · Q3 2026").font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            Text(row.name).font(.kea(.headline)).foregroundStyle(Palette.ink)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) { heroFigure(row) }
                VStack(alignment: .leading, spacing: 4) { heroFigure(row) }
            }
            Text("Share of \(basis.denominator) · \(share(row.previous(comparison))) in \(comparison.period)")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaFluidField()
    }

    @ViewBuilder private func heroFigure(_ row: TSMCRevenueShares.Row) -> some View {
        Text(share(row.current)).font(.display(.largeTitle, weight: .light)).monospacedDigit()
            .foregroundStyle(Palette.ink).accessibilityIdentifier("tsm.mix.headline")
        Text(changeText(row)).font(.mono(.subheadline, weight: .medium))
            .foregroundStyle(ChangeTint.forPercent(Decimal(row.change(comparison))))
            .accessibilityLabel(spokenChange(row))
            .accessibilityIdentifier("tsm.mix.headline.change")
    }

    private func shareRow(_ row: TSMCRevenueShares.Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.name).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    figures(row)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.name)
                    figures(row)
                }
            }
            GeometryReader { geometry in
                Capsule().fill(Palette.raised)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Palette.focus).frame(width: geometry.size.width * CGFloat(row.current) / 100)
                    }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .font(.kea(.subheadline)).foregroundStyle(Palette.ink)
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name), \(share(row.current)) of \(basis.denominator), \(share(row.previous(comparison))) in \(comparison.period), \(spokenChange(row))")
    }

    private func figures(_ row: TSMCRevenueShares.Row) -> some View {
        HStack(spacing: 9) {
            Text(share(row.current)).font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(changeText(row)).font(.mono(.caption))
                .foregroundStyle(ChangeTint.forPercent(Decimal(row.change(comparison))))
        }
        .fixedSize()
    }

    private func share(_ percent: Int) -> String {
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    private func changeText(_ row: TSMCRevenueShares.Row) -> String {
        "\(row.change(comparison).formatted(.number.sign(strategy: .always(includingZero: false)).locale(locale))) pp"
    }

    private func spokenChange(_ row: TSMCRevenueShares.Row) -> String {
        let change = row.change(comparison)
        if change == 0 { return "Unchanged from \(comparison.period)" }
        return "\(abs(change)) percentage \(abs(change) == 1 ? "point" : "points") \(change > 0 ? "higher" : "lower") than \(comparison.period)"
    }
}

/// Sheet showing a company's reported revenue mix (products, segments, markets, sources or
/// geography), annual or quarterly. Prefers the connected server's financial history and falls
/// back to the bundled copy.
private struct CompanyRevenueMixReader: View {
    let company: ResearchCompany
    let profile: CompanyAboutProfile
    let listedRevenue: IncludedListedRevenueMix.Reports?
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var result: (session: UUID, annual: OwnerFinancialHistory.RevenueMix?, quarterly: OwnerFinancialHistory.RevenueMix?)?
    /// nil until the reader picks a period or dimension, so the default comes from what's available.
    @State private var period: FinancialHistorySelection.Period?
    @State private var dimension: CompanyRevenueBreakdown.Dimension?
    @State private var retry = 0

    private var included: IncludedListedRevenueMix.Reports {
        if let listedRevenue { return listedRevenue }
        let history = IncludedFinancialHistory.recent(for: company)
        return .init(annual: history?.annualRevenueMix, quarterly: history?.quarterlyRevenueMix)
    }

    private var connected: (annual: OwnerFinancialHistory.RevenueMix?, quarterly: OwnerFinancialHistory.RevenueMix?)? {
        guard owner.isConnected, let result, result.session == owner.sessionID else { return nil }
        return (result.annual, result.quarterly)
    }

    /// Each period's filed table, plus the bundled product or regional table that matches that same report.
    private var breakdown: CompanyRevenueBreakdown {
        let archive = included
        func reports(_ connected: OwnerFinancialHistory.RevenueMix?, _ archived: OwnerFinancialHistory.RevenueMix?,
                     quarterly: Bool) -> [(report: OwnerFinancialHistory.RevenueMix, included: Bool)] {
            guard let filed = connected ?? archived else { return [] }
            var list = [(report: filed, included: connected == nil)]
            if quarterly, let products = IncludedFinancialHistory.productRevenue(for: company, matching: filed) {
                list.append((products, true))
            }
            if let regions = IncludedFinancialHistory.geographicRevenue(for: company, matching: filed) {
                list.append((regions, true))
            }
            return list
        }
        return .init(annual: reports(connected?.annual, archive.annual, quarterly: false),
                     quarterly: reports(connected?.quarterly, archive.quarterly, quarterly: true))
    }

    var body: some View {
        let plan = breakdown
        let selection = plan.selection(period: period, dimension: dimension)
        VStack(spacing: 0) {
            RevenueBreakdownHeader(title: company.displayName) { dismiss() }
            if plan.periods.count > 1, let shown = selection?.shown {
                TextTabs(options: plan.periods.map { ($0, $0.rawValue) },
                         selection: Binding(get: { shown.period }, set: { next in
                             if dimension == nil { dimension = shown.dimension }
                             period = next
                         }))
                    .padding(.horizontal, 20)
                    .readableWidth()
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let selection {
                        let shown = selection.shown
                        let choices = plan.dimensions(at: shown.period)
                        if choices.count > 1 {
                            dimensionChips(choices, selected: shown.dimension)
                        }
                        if let elsewhere = selection.elsewhere {
                            elsewhereNotice(elsewhere, missingFrom: shown.period)
                        } else if plan.periods.count == 1 {
                            Text(CompanyRevenueBreakdown.singlePeriodNote(shown.period))
                                .font(.kea(.caption)).foregroundStyle(Palette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("company.revenueMix.singlePeriod")
                        }
                        if shown.included {
                            IncludedSECSourceLabel(retrievedAt: shown.report.retrievedAt)
                            if owner.isConnected && listedRevenue == nil && connected == nil {
                                ProgressView("Checking SEC reports").font(.kea(.caption)).foregroundStyle(Palette.muted)
                            }
                        }
                        RevenueMixSection(report: shown.report)
                            .id("\(shown.report.accession)|\(shown.report.kind.rawValue)|\(shown.period.rawValue)")
                    } else if owner.isConnected && connected == nil {
                        ProgressView("Reading reported figures")
                    } else {
                        Text(owner.isConnected ? "Kea couldn’t load the reported revenue breakdown." : "Connect to check for a revenue breakdown.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        if owner.isConnected { Button("Try again") { retry += 1 }.buttonStyle(SecondaryButtonStyle()) }
                        if let url = URL(string: profile.filingURL) { CompactSECFilingLink(title: profile.report, url: url) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).readableWidth()
            }
        }
        .canvasBackground()
        .revenueBreakdownSheet()
        .task(id: "\(owner.sessionID)|\(retry)") {
            let session = owner.sessionID
            result = nil
            guard owner.isConnected, listedRevenue == nil else { return }
            let history = try? await owner.readFinancialHistory(for: company)
            guard !Task.isCancelled, owner.isConnected, session == owner.sessionID else { return }
            result = (session, history?.annualRevenueMix, history?.quarterlyRevenueMix)
        }
    }

    /// One chip per filed table for this period, in the Financials chip style.
    private func dimensionChips(_ choices: [CompanyRevenueBreakdown.Dimension], selected: CompanyRevenueBreakdown.Dimension) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Break down by").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: 8) {
                ForEach(choices) { choice in
                    FilterChip(title: choice.title, isSelected: choice == selected) { dimension = choice }
                        .accessibilityIdentifier("company.revenueMix.dimension.\(choice.rawValue)")
                }
            }
        }
    }

    /// Names the other report that has the chosen dimension, with its own period, and offers to open it.
    private func elsewhereNotice(_ option: CompanyRevenueBreakdown.Option, missingFrom shown: FinancialHistorySelection.Period) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CompanyRevenueBreakdown.elsewhereNote(option, missingFrom: shown, locale: locale))
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("company.revenueMix.elsewhere")
            Button("Show \(option.period.rawValue.lowercased()) \(option.dimension.noun)") { period = option.period }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("company.revenueMix.elsewhere.open")
        }
    }
}
#endif
