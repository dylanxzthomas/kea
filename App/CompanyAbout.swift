import Foundation

/// A company's business profile, drawn from the linked original annual report, quarterly report or
/// prospectus. Every profile has the same structure: what it does, how it makes money, operating
/// facts, and listing facts kept apart from operating ones. Claims come only from the cited filing;
/// anything it wasn't checked for (such as company history) is left out rather than written.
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

    static func lookup(_ company: ResearchCompany) -> Self? {
        guard let profile = profiles[company.symbol], profile.cik == company.cik else { return nil }
        return profile
    }

    static var symbols: [String] { profiles.keys.sorted() }

    private static let profiles: [String: Self] = [
        "NVDA": .init(
            cik: "0001045810",
            whatItDoes: "NVIDIA designs chips, networking systems and software for accelerated computing, from AI data centers to gaming.",
            howItMakesMoney: ["Reports revenue in two segments: Compute & Networking, and Graphics."],
            operations: [.init(label: "Manufacturing", value: "Uses external wafer fabrication, packaging and test partners")],
            listing: [],
            report: "NVIDIA FY2026 annual report", source: .annual(periodEnd: "2026-01-25"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm"
        ),
        "AAPL": .init(
            cik: "0000320193",
            whatItDoes: "Apple makes iPhone, Mac, iPad and wearables, and sells services through its device ecosystem.",
            howItMakesMoney: ["Sells iPhone, Mac, iPad and wearables.",
                              "Earns services revenue from the App Store, cloud storage, subscriptions and payments."],
            operations: [.init(label: "Reporting", value: "Segments are organized by geography")],
            listing: [],
            report: "Apple FY2026 annual report", source: .annual(periodEnd: "2026-09-26"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm"
        ),
        "GOOG": alphabet(shareClass: "Class C stock generally has no voting rights"),
        "GOOGL": alphabet(shareClass: "Class A stock carries one vote per share"),
        "TSM": .init(
            cik: "0001046179",
            whatItDoes: "TSMC manufactures chips from customers’ designs and provides advanced packaging.",
            howItMakesMoney: ["Works as a dedicated semiconductor foundry: it makes chips that customers design, rather than selling chips of its own design."],
            operations: [.init(label: "Services", value: "Wafer manufacturing and advanced packaging")],
            listing: [.init(label: "U.S. listing", value: "One NYSE-listed ADS represents five Taiwan-listed common shares")],
            report: "TSMC FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/tsm-20251231.htm"
        ),
        "ANT": .init(
            cik: "0002130357",
            whatItDoes: "Anthropic develops Claude AI models and sells access through its own products and cloud partners.",
            howItMakesMoney: ["Charges for metered usage and subscriptions, through its own products and through cloud partners."],
            operations: [],
            listing: [.init(label: "U.S. listing", value: "Nasdaq-listed Class A common stock")],
            report: "Anthropic final IPO prospectus", source: .prospectus,
            filingURL: "https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm"
        ),
        "MSFT": .init(
            cik: "0000789019",
            whatItDoes: "Microsoft sells cloud, productivity and computing products, including Azure, Microsoft 365, Windows and Xbox.",
            howItMakesMoney: ["Reports revenue in three segments: Productivity and Business Processes, Intelligent Cloud, and More Personal Computing."],
            operations: [.init(label: "Azure", value: "Cloud infrastructure and platform services")],
            listing: [],
            report: "Microsoft FY2026 annual report", source: .annual(periodEnd: "2026-06-30"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/789019/000119312526323660/msft-20260630.htm"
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
            howItMakesMoney: ["Google Services earns revenue from advertising, subscriptions, platforms and devices."],
            operations: [],
            listing: [.init(label: "Share class", value: shareClass)],
            report: "Alphabet FY2025 annual report", source: .annual(periodEnd: "2025-12-31"),
            filingURL: "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000018/goog-20251231.htm"
        )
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

#if canImport(UIKit)
import SwiftUI

struct CompanyAboutSection: View {
    let company: ResearchCompany
    @State private var showRevenueMix = false

    var body: some View {
        if let profile = CompanyAboutProfile.lookup(company) {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "About")
                block("What it does") {
                    Text(profile.whatItDoes).font(.body).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                block("How it makes money") {
                    ForEach(profile.howItMakesMoney, id: \.self) { line in
                        Text(line).font(.subheadline).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // Sourced quantitative figures stay in the existing reported breakdown.
                    if OwnerFinancialHistory.RevenueMix.supports(cik: company.cik) {
                        Button("Revenue breakdown") { showRevenueMix = true }
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityIdentifier("company.about.revenueMix")
                    }
                }
                if !profile.operations.isEmpty {
                    block("Operations") { ForEach(profile.operations, id: \.label) { fact($0) } }
                }
                block("Listing") {
                    fact(.init(label: "Ticker and SEC issuer", value: "\(company.symbol) · CIK \(company.cik)"))
                    ForEach(profile.listing, id: \.label) { fact($0) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.attribution()).font(.caption).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = URL(string: profile.filingURL) {
                        Link(destination: url) {
                            Label(profile.report, systemImage: "arrow.up.right")
                                .font(.footnote.weight(.semibold)).foregroundStyle(Palette.focus)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 44, alignment: .leading)
                        }
                        .accessibilityHint("Opens the original filing")
                    }
                }
            }
            .sheet(isPresented: $showRevenueMix) { CompanyRevenueMixReader(company: company, profile: profile) }
            .onChange(of: company.symbol) { _, _ in showRevenueMix = false }
        }
    }

    private func block<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Palette.muted).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func fact(_ fact: CompanyAboutProfile.Fact) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(fact.label).font(.caption).foregroundStyle(Palette.muted)
            Text(fact.value).font(.subheadline).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CompanyRevenueMixReader: View {
    let company: ResearchCompany
    let profile: CompanyAboutProfile
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var result: (session: UUID, annual: OwnerFinancialHistory.RevenueMix?, quarterly: OwnerFinancialHistory.RevenueMix?)?
    @State private var period: FinancialHistorySelection.Period = .quarterly
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(company.displayName).font(.headline).foregroundStyle(Palette.ink)
                    if !owner.isConnected {
                        Text("Connect to your private desk to see the revenue breakdown.")
                            .font(.subheadline).foregroundStyle(Palette.muted)
                    } else if let result, result.session == owner.sessionID {
                        if let report = period == .annual ? result.annual : result.quarterly {
                            if result.annual != nil && result.quarterly != nil {
                                Picker("Revenue breakdown period", selection: $period) {
                                    ForEach(FinancialHistorySelection.Period.allCases) { period in
                                        Text(period.rawValue).tag(period)
                                    }
                                }.pickerStyle(.segmented)
                            }
                            RevenueMixSection(report: report).id(report.accession)
                        } else {
                            Text("Kea couldn’t load the reported revenue breakdown.")
                                .font(.subheadline).foregroundStyle(Palette.muted)
                            Button("Try again") { retry += 1 }.buttonStyle(SecondaryButtonStyle())
                        }
                    } else {
                        ProgressView("Reading reported figures")
                    }
                    if (result?.annual == nil && result?.quarterly == nil) || result?.session != owner.sessionID || !owner.isConnected,
                       let url = URL(string: profile.filingURL) {
                        CompactSECFilingLink(title: profile.report, url: url)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).readableWidth()
            }
            .canvasBackground()
            .navigationTitle("Revenue breakdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: "\(owner.sessionID)|\(retry)") {
                let session = owner.sessionID
                result = nil
                guard owner.isConnected else { return }
                let history = try? await owner.readFinancialHistory(for: company)
                guard !Task.isCancelled, owner.isConnected, session == owner.sessionID else { return }
                period = history?.quarterlyRevenueMix == nil ? .annual : .quarterly
                result = (session, history?.annualRevenueMix, history?.quarterlyRevenueMix)
            }
        }
    }
}
#endif
