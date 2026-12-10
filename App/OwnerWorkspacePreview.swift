//
//  OwnerWorkspacePreview.swift
//  Kea
//
//  DEBUG-only gallery of synthetic owner-workspace states (`OwnerSyntheticScenario`): the real
//  OwnerResearchStore runs against hand-written loaders and invented fixtures (`OwnerSyntheticFixtures`)
//  so every state can be checked in the simulator without a server. Not compiled into Release.
//  Design: docs/design/ios-app.md
//

#if DEBUG
import SwiftUI

// Debug-only synthetic states for the private workspace.
//
// Runs the real OwnerResearchStore, validator and private persistence against hand-written
// loaders, so every state can be reviewed in the simulator without a server, a session token
// or model output. Everything is invented, labeled on every screen, kept in its own directory
// and unreachable from Release builds. It never touches the real private workspace's files.

/// One synthetic state: stored briefs, no coverage, not connected, server unavailable, or unverifiable data.
enum OwnerSyntheticScenario: String, CaseIterable, Identifiable {
    case stored, noCoverage, notConnected, serverUnavailable, unverifiable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stored: "Stored drafts"
        case .noCoverage: "Connected, nothing stored"
        case .notConnected: "Not connected"
        case .serverUnavailable: "Owner server unavailable"
        case .unverifiable: "List could not be verified"
        }
    }

    var detail: String {
        switch self {
        case .stored: "NVDA has two invented versions; other companies have none. Save one, relaunch and return here to check resume."
        case .noCoverage: "Every company answers with an empty list: missing stored coverage and the route to original filings."
        case .notConnected: "No session. Anything saved in this scenario stays readable."
        case .serverUnavailable: "Connecting fails. Nothing is substituted."
        case .unverifiable: "NVDA's list fails verification; others are empty."
        }
    }

    @MainActor
    func makeStore() -> OwnerResearchStore {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // Saves made while reviewing states share one synthetic directory, apart from PrivateResearch.
        let files = ResearchFileStore(directory: base.appendingPathComponent("OwnerSyntheticPreview", isDirectory: true))
        let scenario = self
        let store = OwnerResearchStore(files: files, factory: { _, _ in
            OwnerResearchLoaders(
                companies: {
                    if scenario == .serverUnavailable { throw OwnerResearchError.offline }
                    return ResearchCompany.initial
                },
                drafts: { symbol in
                    try await Task.sleep(for: .milliseconds(350))
                    switch scenario {
                    case .stored where symbol == "NVDA": return try OwnerSyntheticFixtures.list(symbol: symbol, versions: [.newer, .older])
                    case .unverifiable where symbol == "NVDA": throw OwnerResearchError.invalidResponse
                    default: return try OwnerSyntheticFixtures.list(symbol: symbol, versions: [])
                    }
                },
                draft: { symbol, versionID in
                    try await Task.sleep(for: .milliseconds(350))
                    guard scenario == .stored, symbol == "NVDA",
                          let version = OwnerSyntheticFixtures.Version.allCases.first(where: { $0.versionID == versionID }) else {
                        throw OwnerResearchError.draftUnavailable
                    }
                    return try OwnerSyntheticFixtures.draft(version)
                },
                filings: { symbols, companies in
                    try await Task.sleep(for: .milliseconds(900))
                    if scenario == .unverifiable { throw OwnerResearchError.invalidResponse }
                    return try await OwnerSyntheticFilings.shared.receipt(symbols: symbols, companies: companies)
                })
        })
        if self != .notConnected {
            // The synthetic loaders ignore this value; it is a placeholder, not a credential.
            try? store.connect(address: "http://127.0.0.1:8788", sessionToken: String(repeating: "0", count: 64))
        }
        return store
    }
}

/// A list of scenarios; tapping one presents the workspace with that scenario's store.
struct OwnerWorkspacePreviewGallery: View {
    @State private var presented: OwnerSyntheticScenario?

    var body: some View {
        List {
            Section {
                Text("Invented drafts under the NVDA ticker, run through the real private store, validator and separate save file. Nothing here is company information, a real filing or model output, and nothing touches your real private workspace.")
                    .font(.kea(.footnote)).foregroundStyle(.secondary)
            }
            ForEach(OwnerSyntheticScenario.allCases) { scenario in
                Button { presented = scenario } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(scenario.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text(scenario.detail).font(.kea(.caption)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Private desk states")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $presented) { OwnerWorkspacePreviewHost(scenario: $0) }
    }
}

private struct OwnerWorkspacePreviewHost: View {
    @StateObject private var store: OwnerResearchStore

    init(scenario: OwnerSyntheticScenario) {
        _store = StateObject(wrappedValue: scenario.makeStore())
    }

    var body: some View {
        OwnerWorkspaceView()
            .environmentObject(store)
            .environment(\.ownerSyntheticFixture, OwnerSyntheticFixtures.description)
    }
}

/// Invented filing metadata for the gallery. The first check is a first look; the second adds
/// one filing for the first company, is quiet for the rest and fails for the last; later
/// checks are quiet. Accession numbers, forms and dates are made up; links are disabled.
actor OwnerSyntheticFilings {
    static let shared = OwnerSyntheticFilings()
    private var calls = 0

    func receipt(symbols: [String], companies: [ResearchCompany]) throws -> OwnerFilingCheckReceipt {
        calls += 1
        let stamp = ISO8601DateFormatter().string(from: .now)
        let groups = try OwnerFilingCheckValidator.groups(symbols: symbols, companies: companies)
        var results: [String] = []
        var baseline: [String] = []
        for (index, group) in groups.enumerated() {
            let names = group.symbols.map { "\"\($0)\"" }.joined(separator: ",")
            if calls >= 2, index == groups.count - 1, groups.count > 1 {
                results.append(#"{"company_cik":"\#(group.cik)","symbols":[\#(names)],"status":"failed","attempt_started_at":"\#(stamp)","attempt_completed_at":"\#(stamp)","metadata_retrieved_at":null,"acquisition":"unavailable","source_checked_at":null,"cached_retrieved_at":null,"items":[],"current_filing_ids":[],"has_more":null,"error_code":"check_deadline_exceeded"}"#)
                continue
            }
            let issuer = UInt64(group.cik) ?? 0
            var items: [(id: String, form: String, date: String)] = [
                ("sec:\(group.cik):0009999999-26-90000\(index)", "8-K", "2026-11-1\(index)"),
                ("sec:\(group.cik):0009999999-26-80000\(index)", "10-Q", "2026-10-2\(index)"),
                ("sec:\(group.cik):0009999999-26-70000\(index)", "8-K", "2026-09-1\(index)")
            ]
            if calls >= 2, index == 0 { items.insert(("sec:\(group.cik):0009999999-26-950000", "8-K", "2026-11-18"), at: 0) }
            let descriptors = items.map { item -> String in
                let accession = item.id.split(separator: ":").last!.replacingOccurrences(of: "-", with: "")
                return #"{"filing_id":"\#(item.id)","form":"\#(item.form)","published_at":"\#(item.date)","primary_url":"https://www.sec.gov/Archives/edgar/data/\#(issuer)/\#(accession)/synthetic-fixture.htm"}"#
            }.joined(separator: ",")
            let ids = items.map { "\"\($0.id)\"" }.joined(separator: ",")
            // The second and later looks reuse "cached" metadata, to exercise that wording.
            let cached = calls >= 3
            results.append(#"{"company_cik":"\#(group.cik)","symbols":[\#(names)],"status":"unseen","attempt_started_at":"\#(stamp)","attempt_completed_at":"\#(stamp)","metadata_retrieved_at":"\#(stamp)","acquisition":"\#(cached ? "cached_snapshot" : "network")","source_checked_at":\#(cached ? "null" : "\"\(stamp)\""),"cached_retrieved_at":\#(cached ? "\"\(stamp)\"" : "null"),"items":[\#(descriptors)],"current_filing_ids":[\#(ids)],"has_more":false,"error_code":null}"#)
            baseline.append(#""\#(group.cik)":[\#(ids)]"#)
        }
        let json = #"{"schema":"sec-disclosure-check-v1","scope":"at_most_100_supported_recent_filings_per_issuer","results":[\#(results.joined(separator: ","))],"next_baseline":{"schema":"sec-disclosure-baseline-v1","issuers":{\#(baseline.joined(separator: ","))}},"permissions":{"basis":"Synthetic fixture written for interface testing. No SEC contact was made.","model_use":false,"excerpt_display":false,"derivative_display":false},"warnings":["Synthetic fixture: invented filing metadata. No sec.gov request was made.","Filing metadata only. A filing notice is not a completed brief."]}"#
        return try ResearchJSON.decoder.decode(OwnerFilingCheckReceipt.self, from: Data(json.utf8))
    }
}

/// Invented NVDA brief versions and filing data used by the synthetic loaders.
enum OwnerSyntheticFixtures {
    static let description = "Invented figures and text under the NVDA ticker for interface testing. Not company information, a real filing or model output."

    enum Version: CaseIterable {
        case newer, older

        var versionID: String { "research:" + String(repeating: self == .newer ? "5a" : "3c", count: 32) }
        var title: String {
            self == .newer ? "Synthetic fixture: invented October quarter with two figures" : "Synthetic fixture: invented earlier draft without figures"
        }
        var startedAt: String { self == .newer ? "2026-11-19T17:05:00Z" : "2026-11-18T18:00:00Z" }
        var completedAt: String { self == .newer ? "2026-11-19T17:05:40Z" : "2026-11-18T18:00:30Z" }
    }

    private static func stamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    static func list(symbol: String, versions: [Version]) throws -> OwnerDraftListResponse {
        let items = versions.map { version in
            #"{"version_id":"\#(version.versionID)","event_id":"synthetic:fixture-event","title":"\#(version.title)","generated_at":"\#(version.completedAt)","state":"review_required"}"#
        }.joined(separator: ",")
        let json = #"{"schema_version":"owner-drafts-v1","inspected_at":"\#(stamp(.now))","symbol":"\#(symbol)","items":[\#(items)],"has_more":false,"warnings":\#(warnings)}"#
        return try ResearchJSON.decoder.decode(OwnerDraftListResponse.self, from: Data(json.utf8))
    }

    static func draft(_ version: Version) throws -> OwnerDraft {
        let json = template
            .replacingOccurrences(of: "{{VERSION}}", with: version.versionID)
            .replacingOccurrences(of: "{{TITLE}}", with: version.title)
            .replacingOccurrences(of: "{{STARTED}}", with: version.startedAt)
            .replacingOccurrences(of: "{{COMPLETED}}", with: version.completedAt)
            .replacingOccurrences(of: "{{INSPECTED}}", with: stamp(.now))
            .replacingOccurrences(of: "{{COMPARISONS}}", with: version == .newer ? comparisons : "[]")
        return try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(json.utf8))
    }

    private static let warnings = #"["Private AI draft: human review has not been verified and this record is not published research.","Source quotations are attributed assertions. Structural and arithmetic checks do not establish semantic accuracy or complete company coverage.","Inspection reads a saved version; it does not fetch new sources, run AI or monitor this company. Public source-display permissions are not implied."]"#

    private static let revenueQuote = "Fictional revenue for the three months ended October 25, 2026 was 5,052, compared with 4,210 for the three months ended October 26, 2025."
    private static let incomeQuote = #"Fictional operating income\n1,235\n1,300"#
    private static let demandQuote = "The fictional company said demand for its imaginary accelerator line remained ahead of supply in the period."
    private static let source = "evidence:synthetic-e1"

    private static func figure(_ id: String, metric: String, value: String, start: String, end: String, quote: String) -> String {
        #"{"id":"\#(id)","entity":"0001045810","metric":"\#(metric)","definition":"Invented \#(metric.lowercased()) as stated in the synthetic excerpt","value":"\#(value)","unit":"currency","currency":"USD","scale":"1000000","period_start":"\#(start)","period_end":"\#(end)","period_type":"quarter","fiscal_period":"October quarter","accounting_basis":"GAAP","scope":"consolidated","fact_kind":"actual","citations":[{"evidence_id":"\#(source)","quote":"\#(quote)"}]}"#
    }

    private static func comparison(_ id: String, metric: String, previous: String, current: String, result: String, quote: String) -> String {
        let before = figure("\(id)-previous", metric: metric, value: previous, start: "2025-07-28", end: "2025-10-26", quote: quote)
        let after = figure("\(id)-current", metric: metric, value: current, start: "2026-07-27", end: "2026-10-25", quote: quote)
        return #"{"id":"\#(id)","kind":"relative_percent","comparison_basis":"year_over_year","result":"\#(result)","result_unit":"percent_change","formula":"(current - previous) / previous * 100","rounding":"half_even_2dp","previous":\#(before),"current":\#(after)}"#
    }

    private static var comparisons: String {
        "[" + comparison("calc:synthetic-revenue", metric: "Revenue", previous: "4210", current: "5052", result: "20.00", quote: revenueQuote)
        + "," + comparison("calc:synthetic-operating-income", metric: "Operating income", previous: "1300", current: "1235", result: "-5.00", quote: incomeQuote) + "]"
    }

    private static func citation(_ quote: String) -> String {
        #"{"evidence_id":"\#(source)","source_version":"synthetic:fixture-e1","quote":"\#(quote)"}"#
    }

    private static var template: String {
        let excerpt = #"SYNTHETIC FIXTURE. Invented text for interface testing; not a real filing.\n\#(revenueQuote)\n\#(incomeQuote)\n\#(demandQuote)\nNothing in this excerpt describes any real company."#
        let facts = [revenueQuote, incomeQuote, demandQuote].map { #"{"text":"\#($0)","citations":[\#(citation($0))],"qualifier":""}"# }.joined(separator: ",")
        let interpretation = #"{"text":"Revenue rising while operating income fell could mean costs grew faster than sales in this invented quarter.","citations":[\#(citation(revenueQuote)),\#(citation(incomeQuote))],"qualifier":"Possible interpretation, not a forecast."}"#
        let packet = String(repeating: "ab", count: 32)
        return #"""
        {"schema_version":"owner-draft-v1","inspected_at":"{{INSPECTED}}","access":"private_owner","state":"review_required","review_status":"not_verified","publication_status":"unpublished",
         "version_id":"{{VERSION}}","event_id":"synthetic:fixture-event","packet_hash":"\#(packet)",
         "company":{"symbol":"NVDA","name":"NVIDIA","cik":"0001045810"},
         "draft":{"title":"{{TITLE}}","summary":"\#(revenueQuote)","facts":[\#(facts)],"interpretations":[\#(interpretation)],"questions":["What drove the invented decline in operating income?","Which costs would have to fall for the two figures to move together?"]},
         "sources":[{"id":"\#(source)","source_version":"synthetic:fixture-e1","title":"Synthetic fixture: invented quarterly excerpt","url":"https://www.sec.gov/Archives/edgar/data/1045810/000104581026000123/synthetic-fixture.htm","published_at":"2026-11-17","retrieved_at":"2026-11-18T16:00:00Z","excerpt":"\#(excerpt)","acquisition":"source_excerpt","permissions":{"basis":"Synthetic fixture written for interface testing. No real source was acquired.","model_use":false,"excerpt_display":false,"derivative_display":false,"expires_at":null}}],
         "comparisons":{{COMPARISONS}},
         "unknowns":["Synthetic fixture: no real source was acquired and no model was run.","Only one invented excerpt is included; nothing here describes NVIDIA."],
         "provenance":{"provider":"synthetic-fixture","model":"none, hand-written","policy_version":"research-core-v3","packet_hash":"\#(packet)","started_at":"{{STARTED}}","completed_at":"{{COMPLETED}}","input_tokens":0,"output_tokens":0,"measured_cost_usd":"0"},
         "warnings":\#(warnings)}
        """#
    }
}
#endif
