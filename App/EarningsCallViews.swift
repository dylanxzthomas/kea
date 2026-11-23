import SwiftUI

/// Company Research opens an on-device example in Sample mode. The connected path points
/// readers to issuer filings while the licensed transcript provider is unconfigured.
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
                Text("Call transcripts are unavailable. Earnings releases may be included in company filings.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                if let index = company.edgarURL {
                    Link("Browse \\(company.symbol) filings on EDGAR", destination: index)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.focus)
                }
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

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if owner.isConnected, let release, release.session == owner.sessionID {
                    Text("Quarter ended \(ResearchDate.display(release.result.current.periodEnd))")
                        .font(.headline)
                    CompactSECFilingLink(title: "Read the earnings release", url: release.result.exhibit)
                } else if loading {
                    ProgressView("Checking earnings documents")
                } else {
                    Text("Browse this issuer’s filings to find its earnings releases.")
                        .foregroundStyle(Palette.muted)
                }
                if let index = company.edgarURL {
                    Link("Browse \(company.symbol) filings on EDGAR", destination: index)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.focus)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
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
                    Text("Fictional sample for \\(company.symbol). Kea wrote this example dialogue.")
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
            .navigationTitle("\\(company.symbol) sample call")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search this call")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
