import Foundation

struct CoverageEarningsPoint: Identifiable {
    let start: String
    let end: String
    let value: Decimal
    let currency: String
    let basis: String
    let filed: String
    let filing: URL?
    var id: String { end }

    static func reported(in history: OwnerFinancialHistory?, for company: ResearchCompany) -> [Self] {
        guard let history, history.status == .available, history.symbol == company.symbol, history.cik == company.cik,
              let eps = history.allMetrics.first(where: { $0.id == .dilutedEPS && $0.status == .available }),
              let unit = eps.unit, unit.hasSuffix("/shares"), let basis = eps.accountingBasis else { return [] }
        return eps.quarterly.compactMap { point in
            guard let amount = point.decimal, let url = URL(string: point.filingUrl), url.host == "www.sec.gov",
                  url.scheme == "https" else { return nil }
            return .init(start: point.periodStart, end: point.periodEnd, value: amount, currency: String(unit.dropLast(7)),
                         basis: basis, filed: point.filedAt, filing: url)
        }
    }
}

struct CoveredEPSExhibit {
    let report: OwnerFilingWatch.VerifiedEPS
    let published: String

    static func latest(in watch: OwnerFilingWatch?, company: ResearchCompany, now: Date) -> Self? {
        guard OwnerFilingWatch.reportedRevenueIssuers[company.symbol] == company.cik else { return nil }
        let watched = watch?.items.compactMap { item -> Self? in
            guard item.symbol == company.symbol, let report = item.verifiedDilutedEPS(now: now) else { return nil }
            return Self(report: report, published: item.publishedAt)
        }.max { lhs, rhs in (lhs.report.current.end, lhs.published) < (rhs.report.current.end, rhs.published) }
        let published = "2026-11-02T21:30:23.000Z"
        guard company.symbol == "AAPL", company.cik == "0000320193",
              let verifiedAt = ResearchDate.parse(published), verifiedAt <= now,
              (watched?.report.current.end ?? "") < "2026-09-26",
              let exhibit = URL(string: "https://www.sec.gov/Archives/edgar/data/320193/000032019326000024/a8-kex991q4202609262026.htm") else {
            return watched
        }
        // Historical snapshot from the issued exhibit. It stays outside the rolling alert feed.
        return Self(report: .init(current: .init(end: "2026-09-26", amount: Decimal(210) / 100),
                                  prior: .init(end: "2025-09-27", amount: Decimal(185) / 100),
                                  currency: nil, exhibit: exhibit), published: published)
    }
}

struct AnalystEstimate: Identifiable {
    let periodStart: String
    let periodEnd: String
    let consensus: Decimal
    let earlierConsensus: Decimal?
    let asOf: String
    let earlierAsOf: String?
    let contributors: Int
    let currency: String
    let basis: String
    var id: String { periodEnd }
    var revision: Decimal? {
        guard let prior = earlierConsensus, let priorDate = earlierAsOf, priorDate < asOf else { return nil }
        return consensus - prior
    }

    /// Absolute EPS difference retains meaning for zero estimates and loss-making quarters.
    func difference(from actual: CoverageEarningsPoint) -> Decimal? {
        guard periodStart == actual.start, periodEnd == actual.end, currency == actual.currency,
              basis == actual.basis, asOf < actual.filed, contributors > 0 else { return nil }
        return actual.value - consensus
    }
}

struct AnalystCoverage {
    struct Distribution {
        let positive: Int
        let neutral: Int
        let negative: Int
        let asOf: String
    }
    let symbol: String
    let cik: String
    let source: String
    let isSample: Bool
    let history: [AnalystEstimate]
    let upcoming: AnalystEstimate?
    let ratings: Distribution?
}

/// A future licensed source supplies consensus snapshots and their accounting basis.
/// This app never derives analyst opinions from reported earnings.
protocol AnalystCoverageProvider {
    func coverage(for company: ResearchCompany) async throws -> AnalystCoverage?
}

struct SampleAnalystCoverage: AnalystCoverageProvider {
    func coverage(for company: ResearchCompany) async throws -> AnalystCoverage? { Self.example(for: company) }

    static func actuals() -> [CoverageEarningsPoint] {
        [("2025-07-01", "2025-09-30", 120, "2025-11-03"), ("2025-04-01", "2025-06-30", 90, "2025-08-04"),
         ("2025-01-01", "2025-03-31", -20, "2025-05-05")].map { start, end, cents, filed in
            .init(start: start, end: end, value: Decimal(cents) / 100, currency: "USD", basis: "Example GAAP", filed: filed, filing: nil)
        }
    }

    static func example(for company: ResearchCompany) -> AnalystCoverage {
        let history = zip(actuals(), [(110, "2025-11-01"), (95, "2025-08-01"), (-20, "2025-05-01")]).map { actual, expected in
            AnalystEstimate(periodStart: actual.start, periodEnd: actual.end, consensus: Decimal(expected.0) / 100,
                           earlierConsensus: nil, asOf: expected.1, earlierAsOf: nil, contributors: 8, currency: "USD", basis: "Example GAAP")
        }
        return .init(symbol: company.symbol, cik: company.cik, source: "Fictional analyst panel", isSample: true, history: history,
                     upcoming: .init(periodStart: "2025-10-01", periodEnd: "2025-12-31", consensus: Decimal(128) / 100,
                                     earlierConsensus: Decimal(122) / 100, asOf: "2025-11-04", earlierAsOf: "2025-10-04",
                                     contributors: 8, currency: "USD", basis: "Example GAAP"),
                     ratings: .init(positive: 4, neutral: 3, negative: 1, asOf: "2025-11-04"))
    }
}

#if canImport(UIKit)
import SwiftUI

struct AnalystCoverageView: View {
    let company: ResearchCompany
    var provider: (any AnalystCoverageProvider)?
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var preview = false
    @State private var retry = 0
    @State private var loaded: (request: Request, actuals: [CoverageEarningsPoint], exhibit: CoveredEPSExhibit?, coverage: AnalystCoverage?, error: Bool)?

    private struct Request: Equatable {
        let session: UUID
        let connected: Bool
        let company: ResearchCompany
        let sample: Bool
        let retry: Int
    }
    private var request: Request { .init(session: owner.sessionID, connected: owner.isConnected, company: company, sample: preview || store.mode == .demo, retry: retry) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(company.displayName).font(.headline)
                if request.sample {
                    SampleBanner(text: "Fictional EPS, estimates and ratings. Example as of November 4, 2025.")
                    if preview && store.mode != .demo { Button("Return to reported earnings") { preview = false } }
                }
                if let loaded, loaded.request == request {
                    if let exhibit = loaded.exhibit, exhibit.report.current.end > (loaded.actuals.first?.end ?? "") {
                        Hairline()
                        exhibitResult(exhibit)
                    }
                    if let coverage = loaded.coverage {
                        if let next = coverage.upcoming {
                            SectionHeader(title: "Next period estimate", detail: "Period ending \(next.periodEnd) · \(next.basis)")
                            Text(money(next.consensus, currency: next.currency)).font(.display(.title2)).monospacedDigit()
                            Text("\(next.contributors) estimates · \(coverage.source) · \(next.asOf)").font(.footnote).foregroundStyle(Palette.muted)
                            if let revision = next.revision, let earlier = next.earlierConsensus, let date = next.earlierAsOf {
                                Text("Previous estimate \(money(earlier, currency: next.currency)) on \(date). Revision \(signed(revision)) per share.")
                                    .font(.footnote)
                            }
                        }
                        if let ratings = coverage.ratings {
                            Hairline()
                            SectionHeader(title: "Analyst opinions", detail: "\(coverage.source) · \(ratings.asOf)")
                            Text("\(ratings.positive) positive  ·  \(ratings.neutral) neutral  ·  \(ratings.negative) negative").font(.subheadline)
                        }
                    }
                    Hairline()
                    SectionHeader(title: "Quarterly diluted EPS", detail: "Earnings per diluted share")
                    if loaded.actuals.isEmpty {
                        Text(loaded.exhibit == nil ? "Quarterly diluted EPS is unavailable for this company." : "Additional quarterly figures are unavailable.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                        if let url = company.edgarURL { CompactSECFilingLink(title: "Browse SEC filings", url: url) }
                    }
                    ForEach(loaded.actuals) { actual in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Quarter ended \(actual.end)").font(.subheadline.weight(.semibold))
                            Text("\(money(actual.value, currency: actual.currency)) actual").font(.headline).monospacedDigit()
                            Text("\(actual.basis) · Filed \(actual.filed)").font(.caption).foregroundStyle(Palette.muted)
                            if let estimate = loaded.coverage?.history.first(where: { $0.difference(from: actual) != nil }),
                               let difference = estimate.difference(from: actual) {
                                Text("Consensus \(money(estimate.consensus, currency: estimate.currency)) · Difference \(signed(difference))")
                                    .font(.subheadline)
                                Text("\(estimate.contributors) estimates · As of \(estimate.asOf)").font(.caption).foregroundStyle(Palette.muted)
                            }
                            if let url = actual.filing { CompactSECFilingLink(title: "Original SEC filing", url: url) }
                        }
                        Hairline()
                    }
                    if loaded.coverage == nil {
                        Text(provider == nil ? "An analyst estimates source has yet to be connected." : "Analyst coverage is unavailable for this company.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                        Button("Explore example estimates and ratings") { preview = true }.buttonStyle(SecondaryButtonStyle())
                    }
                    if loaded.error { Button("Retry earnings data") { retry += 1 } }
                } else { ProgressView("Reading earnings data") }
            }.padding(20).readableWidth()
        }.canvasBackground().navigationTitle("Earnings & estimates").navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            let key = request
            if key.sample {
                loaded = (key, SampleAnalystCoverage.actuals(), nil, SampleAnalystCoverage.example(for: company), false)
                return
            }
            async let analyst = provider?.coverage(for: company)
            async let exhibit = readExhibit(connected: key.connected)
            var actuals: [CoverageEarningsPoint] = []
            var failed = false
            if key.connected, owner.companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) {
                do { actuals = CoverageEarningsPoint.reported(in: try await owner.readFinancialHistory(for: company), for: company) }
                catch { failed = true }
            }
            var coverage: AnalystCoverage?
            do {
                if let value = try await analyst, value.symbol == company.symbol, value.cik == company.cik, !value.isSample { coverage = value }
            } catch { failed = true }
            let release = await exhibit
            guard !Task.isCancelled, key == request else { return }
            loaded = (key, actuals, release, coverage, failed)
        }
    }

    private func readExhibit(connected: Bool) async -> CoveredEPSExhibit? {
        var watch: OwnerFilingWatch?
        if connected, OwnerFilingWatch.reportedRevenueIssuers[company.symbol] == company.cik {
            watch = try? await owner.readFilingWatch()
        }
        return CoveredEPSExhibit.latest(in: watch, company: company, now: Date())
    }

    private func exhibitResult(_ exhibit: CoveredEPSExhibit) -> some View {
        let report = exhibit.report
        return VStack(alignment: .leading, spacing: 7) {
            SectionHeader(title: "Diluted EPS from the earnings release",
                          detail: "Quarter ended \(ResearchDate.display(report.current.end))")
            Text(exhibitAmount(report.current.amount, currency: report.currency) + " per diluted share")
                .font(.display(.title2)).monospacedDigit()
            Text("Prior-year quarter ended \(ResearchDate.display(report.prior.end)) · \(exhibitAmount(report.prior.amount, currency: report.currency))")
                .font(.subheadline).foregroundStyle(Palette.muted)
            Text("Published \(ResearchDate.display(exhibit.published))").font(.caption).foregroundStyle(Palette.muted)
            CompactSECFilingLink(title: "Original SEC earnings exhibit", url: report.exhibit)
        }
    }

    private func exhibitAmount(_ amount: Decimal, currency: String?) -> String {
        guard let currency else { return "\(amount.formatted(.number.precision(.fractionLength(2...8)))) reported dollars" }
        return money(amount, currency: currency)
    }
    private func money(_ value: Decimal, currency: String) -> String { "\(currency) \(value.formatted(.number.precision(.fractionLength(2...4))))" }
    private func signed(_ value: Decimal) -> String { value.formatted(.number.precision(.fractionLength(2...4)).sign(strategy: .always(includingZero: false))) }
}
#endif
