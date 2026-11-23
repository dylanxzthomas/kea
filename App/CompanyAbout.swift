import SwiftUI

/// Short issuer profiles drawn from the linked original annual reports and prospectus.
/// Share-class details are keyed by ticker; the company must match the expected SEC issuer.
struct CompanyAboutProfile {
    let cik: String
    let summary: String
    let facts: [(label: String, value: String)]
    let report: String
    let filingURL: String

    static func lookup(_ company: ResearchCompany) -> Self? {
        guard let profile = profiles[company.symbol], profile.cik == company.cik else { return nil }
        return profile
    }

    private static let profiles: [String: Self] = [
        "NVDA": .init(
            cik: "0001045810",
            summary: "NVIDIA designs chips, networking systems and software for accelerated computing, from AI data centers to gaming.",
            facts: [("Segments", "Compute & Networking and Graphics"), ("Manufacturing", "Uses external wafer fabrication, packaging and test partners")],
            report: "NVIDIA FY2026 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/nvda-20260125.htm"
        ),
        "AAPL": .init(
            cik: "0000320193",
            summary: "Apple makes iPhone, Mac, iPad and wearables, and sells services through its device ecosystem.",
            facts: [("Services", "App Store, cloud storage, subscriptions and payments"), ("Reporting", "Segments are organized by geography")],
            report: "Apple FY2026 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/320193/000032019326000026/aapl-20260926.htm"
        ),
        "GOOG": alphabet(shareClass: "Class C stock generally has no voting rights"),
        "GOOGL": alphabet(shareClass: "Class A stock carries one vote per share"),
        "TSM": .init(
            cik: "0001046179",
            summary: "TSMC manufactures chips from customers’ designs and provides advanced packaging.",
            facts: [("Business model", "Dedicated semiconductor foundry"), ("U.S. listing", "One NYSE-listed ADS represents five Taiwan-listed common shares")],
            report: "TSMC FY2025 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/1046179/000162828026025362/tsm-20251231.htm"
        ),
        "ANT": .init(
            cik: "0002130357",
            summary: "Anthropic develops Claude AI models and sells access through its own products and cloud partners.",
            facts: [("Revenue model", "Metered usage and subscriptions"), ("U.S. listing", "Nasdaq-listed Class A common stock")],
            report: "Anthropic final IPO prospectus",
            filingURL: "https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm"
        ),
        "MSFT": .init(
            cik: "0000789019",
            summary: "Microsoft sells cloud, productivity and computing products, including Azure, Microsoft 365, Windows and Xbox.",
            facts: [("Azure", "Cloud infrastructure and platform services"),
                    ("Segments", "Productivity and Business Processes, Intelligent Cloud and More Personal Computing")],
            report: "Microsoft FY2026 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/789019/000119312526323660/msft-20260630.htm"
        ),
        "AMZN": .init(
            cik: "0001018724",
            summary: "Amazon operates online and physical stores, a third-party marketplace and the AWS cloud business.",
            facts: [("Segments", "North America, International and AWS"),
                    ("Services", "Seller fulfillment, advertising and subscriptions")],
            report: "Amazon FY2025 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/1018724/000101872426000004/amzn-20251231.htm"
        ),
        "META": .init(
            cik: "0001326801",
            summary: "Meta operates Facebook, Instagram, Messenger and WhatsApp, and develops consumer hardware and software through Reality Labs.",
            facts: [("Main revenue source", "Advertising"), ("Reality Labs", "Virtual and augmented reality products")],
            report: "Meta FY2025 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/1326801/000162828026003942/meta-20251231.htm"
        ),
        "TSLA": .init(
            cik: "0001318605",
            summary: "Tesla makes electric vehicles and sells energy generation and storage products.",
            facts: [("Segments", "Automotive and Energy Generation and Storage"),
                    ("Energy storage", "Powerwall serves homes and smaller sites. Megapack serves commercial and utility customers.")],
            report: "Tesla FY2025 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/1318605/000162828026003952/tsla-20251231.htm"
        ),
        "AMD": .init(
            cik: "0000002488",
            summary: "AMD designs processors, graphics chips and accelerators for data centers, personal computers, gaming systems and embedded applications.",
            facts: [("Reporting segments", "Data Center, Client and Gaming, and Embedded"),
                    ("U.S. listing", "Nasdaq common stock")],
            report: "AMD quarterly report · September 2026",
            filingURL: "https://www.sec.gov/Archives/edgar/data/2488/000000248826000191/amd-20260926.htm"
        ),
        "AVGO": .init(
            cik: "0001730168",
            summary: "Broadcom designs semiconductors and networking products and sells software for enterprise infrastructure.",
            facts: [("Reporting segments", "Semiconductor Solutions and Infrastructure Software"),
                    ("Software", "Private cloud, mainframe and cybersecurity products")],
            report: "Broadcom quarterly report · August 2026",
            filingURL: "https://www.sec.gov/Archives/edgar/data/1730168/000173016826000080/avgo-20260802.htm"
        ),
        "COST": .init(
            cik: "0000909832",
            summary: "Costco operates membership warehouses and online stores, selling a limited assortment of branded and private-label goods.",
            facts: [("Membership", "Fees are reported separately"), ("Private label", "Kirkland Signature")],
            report: "Costco FY2026 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/909832/000090983226000093/cost-20260830.htm"
        )
    ]

    private static func alphabet(shareClass: String) -> Self {
        .init(
            cik: "0001652044",
            summary: "Alphabet is Google’s parent company. Its businesses include Search, YouTube and cloud computing.",
            facts: [("Google Services", "Advertising, subscriptions, platforms and devices"), ("Share class", shareClass)],
            report: "Alphabet FY2025 annual report",
            filingURL: "https://www.sec.gov/Archives/edgar/data/1652044/000165204426000018/goog-20251231.htm"
        )
    }
}

struct CompanyAboutSection: View {
    let company: ResearchCompany
    @State private var showRevenueMix = false

    var body: some View {
        if let profile = CompanyAboutProfile.lookup(company) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "About")
                Text(profile.summary)
                    .font(.body).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(profile.facts, id: \.label) { fact in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(fact.label).font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                        Text(fact.value).font(.subheadline).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                if OwnerFinancialHistory.RevenueMix.supports(cik: company.cik) {
                    Button("Revenue breakdown") { showRevenueMix = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("company.about.revenueMix")
                }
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
            .sheet(isPresented: $showRevenueMix) { CompanyRevenueMixReader(company: company, profile: profile) }
            .onChange(of: company.symbol) { _, _ in showRevenueMix = false }
        }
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
