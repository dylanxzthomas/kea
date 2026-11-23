import Foundation

/// Links to quarter-specific issuer publications checked on November 23, 2026.
struct IssuerEarningsPeriod: Identifiable {
    struct Document: Identifiable {
        let title: String
        let url: URL
        var id: URL { url }
    }

    let name: String
    let eventDate: String
    let documents: [Document]
    var id: String { name }

    private init(_ name: String, date: String, origin: String, paths: [(String, String)]) {
        self.name = name
        eventDate = date
        documents = paths.compactMap { title, path in
            guard let url = URL(string: "https://\(origin)/\(path)"), url.host == origin else { return nil }
            return Document(title: title, url: url)
        }
    }

    static func forCompany(_ company: ResearchCompany) -> [Self] {
        switch (company.symbol, company.cik) {
        case ("NVDA", "0001045810"):
            return [
                .init("Fiscal 2027 Q3", date: "2026-11-17", origin: "investor.nvidia.com", paths: [
                    ("Earnings release", "news/press-release-details/2026/NVIDIA-Announces-Financial-Results-for-Third-Quarter-Fiscal-2027/"),
                    ("Quarterly presentation", "files/doc_financials/2027/Q327/NVDA-F3Q27-Quarterly-Presentation.pdf"),
                ]),
                .init("Fiscal 2027 Q2", date: "2026-08-26", origin: "investor.nvidia.com", paths: [
                    ("Earnings release", "news/press-release-details/2026/NVIDIA-Announces-Financial-Results-for-Second-Quarter-Fiscal-2027/"),
                    ("Call transcript", "files/content_files/TRANSCRIPT_-NVIDIA-Corp-NVDA-US-Q2-2027-Earnings-Call-26-August-2026-5_00-PM-ET.pdf"),
                ]),
            ]
        case ("GOOG", "0001652044"), ("GOOGL", "0001652044"):
            return [
                .init("2026 Q3", date: "2026-10-28", origin: "abc.xyz", paths: [
                    ("Call transcript and webcast", "investor/events/event-details/2026/2026-Q3-Earnings-Call-2026-Ujou16CTw9/"),
                    ("Earnings release", "investor/news/news-details/2026/Alphabet-Announces-Third-Quarter-2026-Results-2026-FCcqxfIfmh/default.aspx"),
                ]),
                .init("2026 Q2", date: "2026-07-22", origin: "abc.xyz", paths: [
                    ("Call transcript and webcast", "investor/events/event-details/2026/2026-Q2-Earnings-Call-2026-GgTAq7Is0z/"),
                    ("Earnings release", "investor/news/news-details/2026/Alphabet-Announces-Second-Quarter-2026-Results-2026-Y3uQ6H4ZJa/default.aspx"),
                ]),
            ]
        case ("AAPL", "0000320193"):
            return [
                .init("Fiscal 2026 Q4", date: "2026-11-02", origin: "www.apple.com", paths: [
                    ("Earnings release", "newsroom/2026/11/apple-reports-fourth-quarter-results/"),
                    ("Financial statements", "newsroom/pdfs/fy2026q4/FY26_Q4_Consolidated_Financial_Statements.pdf"),
                ]),
                .init("Fiscal 2026 Q3", date: "2026-07-30", origin: "www.apple.com", paths: [
                    ("Earnings release", "newsroom/2026/07/apple-reports-third-quarter-results/"),
                ]),
            ]
        case ("TSM", "0001046179"):
            return [
                .init("2026 Q3", date: "2026-10-15", origin: "investor.tsmc.com", paths: [
                    ("Quarterly results, transcript and replay", "english/quarterly-results/2026/q3"),
                ]),
                .init("2026 Q2", date: "2026-07-16", origin: "investor.tsmc.com", paths: [
                    ("Quarterly results, transcript and replay", "english/quarterly-results/2026/q2"),
                ]),
            ]
        default:
            return []
        }
    }
}

#if canImport(UIKit)
import SwiftUI

/// Company Research offers original issuer publications and a separate fictional example.
struct EarningsCallEntry: View {
    let company: ResearchCompany
    let isSample: Bool
    @State private var reading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Earnings calls")
            if isSample {
                Button { reading = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Read sample earnings call").font(.subheadline.weight(.semibold))
                        Text("Fictional remarks and analyst Q&A")
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }
                .buttonStyle(.plain)
            } else {
                let hasIssuerReports = !IssuerEarningsPeriod.forCompany(company).isEmpty
                Text(hasIssuerReports ? "Browse recent quarters on investor relations." : "Check original filings for available earnings materials.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                Button("View earnings documents") { reading = true }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.focus)
            }
        }
        .sheet(isPresented: $reading) {
            if isSample {
                SampleCallReader(company: company)
            } else {
                EarningsDocumentReader(company: company)
            }
        }
        .onChange(of: isSample) { _, _ in reading = false }
        .onChange(of: company.symbol) { _, _ in reading = false }
    }
}

private struct EarningsDocumentReader: View {
    let company: ResearchCompany
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var release: (session: UUID, result: OwnerFilingWatch.VerifiedRevenue)?
    @State private var loading = false
    @State private var selection: String?

    private var periods: [IssuerEarningsPeriod] { IssuerEarningsPeriod.forCompany(company) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let period = periods.first(where: { $0.id == selection }) ?? periods.first {
                        SectionHeader(title: "Investor relations")
                        Picker("Fiscal quarter", selection: Binding(get: { period.id }, set: { selection = $0 })) {
                            ForEach(periods) { entry in Text(entry.name).tag(entry.id) }
                        }.pickerStyle(.segmented)
                        Text("Released \(ResearchDate.display(period.eventDate))")
                            .font(.subheadline).foregroundStyle(Palette.muted)
                        ForEach(period.documents) { document in
                            SafariLinkButton(title: document.title, url: document.url, prominent: false)
                        }
                        Hairline()
                    }
                    if owner.isConnected, let release, release.session == owner.sessionID {
                        SectionHeader(title: "Latest monitored SEC release",
                                      detail: "Quarter ended \(ResearchDate.display(release.result.current.periodEnd))")
                        CompactSECFilingLink(title: "Open the SEC earnings exhibit", url: release.result.exhibit)
                    } else if loading {
                        ProgressView("Checking SEC releases")
                    }
                    if let index = company.edgarURL {
                        SafariLinkButton(title: "Browse \(company.symbol) filings on EDGAR", url: index, prominent: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
            }
            .canvasBackground()
            .navigationTitle("\(company.symbol) earnings documents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: owner.sessionID) {
                let session = owner.sessionID
                release = nil
                loading = false
                guard owner.isConnected, OwnerFilingWatch.reportedRevenueIssuers[company.symbol] == company.cik else { return }
                loading = true
                let watch = try? await owner.readFilingWatch()
                guard !Task.isCancelled, session == owner.sessionID else { return }
                release = watch.flatMap {
                    CompanyLatestReport.latestEarningsRevenue(in: $0, for: company, now: Date())
                }.map { (session, $0) }
                loading = false
            }
        }
    }
}

private enum CallPart: String, CaseIterable {
    case all = "All", remarks = "Remarks", questions = "Q&A"
}

private struct SampleCallPassage: Identifiable {
    let role: String
    let section: CallPart
    let text: String
    var id: String { role }

    static func passages(for symbol: String) -> [Self] {
        let topic: (remarks: String, question: String, answer: String)
        switch symbol {
        case "NVDA":
            topic = ("Orders for a new computing system arrived faster than customers could install it. We recognized sales only as deliveries cleared acceptance.",
                     "How would an investor distinguish a delayed installation from a cancelled order?",
                     "Compare shipments with the backlog that remains under contract. A rise in inventory without a matching delivery schedule would challenge our explanation.")
        case "TSM":
            topic = ("More production moved to a newer process. Early batches were expensive as we adjusted yields, even while customers bought higher-value wafers.",
                     "What would show that this process ramp is paying off?",
                     "Look for utilization and yields to improve together. Higher revenue alone would leave open whether the extra output covers depreciation.")
        case "AAPL":
            topic = ("Repeat purchases held up in this example, while a greater share of customers chose a lower-priced device. That mix reduced the average transaction size.",
                     "Could stronger service sales offset the shift in device mix?",
                     "The answer depends on renewal and attach rates. Watch those figures alongside device sales, because gross revenue can hide weaker repeat demand.")
        case "GOOG", "GOOGL":
            topic = ("Advertising demand grew in the scenario as customers bought more placements. We also brought computing capacity online before it was fully occupied.",
                     "Which expense should investors watch as that capacity fills?",
                     "Depreciation starts when equipment enters service. Comparing operating income growth with revenue growth can reveal whether the added capacity is earning its cost.")
        case "ANT":
            topic = ("Usage increased among existing enterprise customers. Serving additional requests also raised compute expense, so utilization mattered to the economics of that growth.",
                     "Can an increase in requests tell us that the business became more profitable?",
                     "It cannot on its own. We would look for revenue per customer alongside the cost to serve the same workload and the rate at which customers renew.")
        default:
            topic = ("Sales grew as customers placed larger orders. Collections lagged revenue and more working capital went into inventory.",
                     "What evidence would distinguish durable demand from orders pulled forward?",
                     "Review repeat orders and subsequent cash collections. A larger order book is less informative if payment terms lengthen at the same time.")
        }
        return [.init(role: "Management", section: .remarks, text: topic.remarks),
                .init(role: "Analyst question", section: .questions, text: topic.question),
                .init(role: "Management response", section: .questions, text: topic.answer)]
    }
}

private struct SampleCallReader: View {
    let company: ResearchCompany
    @Environment(\.dismiss) private var dismiss
    @State private var section = CallPart.all
    @State private var query = ""

    private var results: [SampleCallPassage] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return SampleCallPassage.passages(for: company.symbol).filter {
            (section == .all || $0.section == section)
                && (term.isEmpty || ($0.role + " " + $0.text).localizedCaseInsensitiveContains(term))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Fictional sample for \(company.symbol). Kea wrote this example dialogue.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                    Picker("Call section", selection: $section) {
                        ForEach(CallPart.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    ForEach(results) { passage in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(passage.role).font(.headline)
                            Text(passage.text).font(.body).textSelection(.enabled)
                        }
                    }
                    if results.isEmpty {
                        Text("No matching passages").font(.headline)
                        Button("Clear search and filters") { query = ""; section = .all }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .canvasBackground()
            .navigationTitle("\(company.symbol) sample call")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search this call")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
#endif
