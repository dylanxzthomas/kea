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

/// Reported quarterly revenue and diluted EPS from the validated SEC financial history this screen
/// already reads. Figures are paired only when one filing reported both for the same fiscal interval
/// with the same accounting basis and currency; anything else stays separate and disclosed.
/// Prior-year comparisons use one genuinely reported quarter a fiscal year earlier, or none.
struct ReportedEarningsScorecard {
    enum Metric: String { case revenue, dilutedEPS }

    struct Source: Hashable {
        let accession: String
        let filing: URL
        let form: String
        let filed: String
    }

    struct Prior {
        let start: String
        let end: String
        let value: Decimal
        let source: Source
        /// Absolute change in the reported unit (per share for EPS).
        let change: Decimal
        /// Growth only from a positive baseline and a non-negative current value; never for EPS.
        let percent: Decimal?
    }

    struct Figure {
        let metric: Metric
        let value: Decimal
        let reported: String
        let currency: String
        let basis: String
        let source: Source
        let prior: Prior?
    }

    /// One filing's figures for one fiscal quarter.
    struct Filing: Identifiable {
        let source: Source
        let revenue: Figure?
        let eps: Figure?
        var id: String { [source.accession, source.filing.absoluteString, revenue == nil ? "" : "revenue", eps == nil ? "" : "eps"].joined(separator: "|") }
    }

    struct Quarter: Identifiable {
        let start: String
        let end: String
        let filings: [Filing]
        var id: String { start + "|" + end }
        /// Revenue and diluted EPS were each reported but not by one agreeing filing.
        var isSplit: Bool { filings.count > 1 }
        var hasBoth: Bool { filings.contains { $0.revenue != nil && $0.eps != nil } }
    }

    struct Coverage: Equatable {
        let paired: Int
        let revenueOnly: Int
        let epsOnly: Int
        let split: Int
    }

    static let quarterLimit = 8

    let symbol: String
    let cik: String
    let retrievedAt: String?
    let quarters: [Quarter]

    var coverage: Coverage {
        .init(paired: quarters.filter { !$0.isSplit && $0.hasBoth }.count,
              revenueOnly: quarters.filter { !$0.isSplit && $0.filings.first?.eps == nil }.count,
              epsOnly: quarters.filter { !$0.isSplit && $0.filings.first?.revenue == nil }.count,
              split: quarters.filter(\.isSplit).count)
    }

    func quarter(id: String?) -> Quarter? {
        quarters.first { $0.id == id } ?? quarters.first
    }

    static func make(from history: OwnerFinancialHistory?, for company: ResearchCompany) -> Self? {
        guard let history, history.status == .available, history.symbol == company.symbol, history.cik == company.cik else { return nil }
        let revenue = Series(history.allMetrics.first { $0.id == .revenue && $0.status == .available }, as: .revenue)
        let eps = Series(history.allMetrics.first { $0.id == .dilutedEPS && $0.status == .available }, as: .dilutedEPS)
        var intervals = Set<Interval>()
        for series in [revenue, eps].compactMap({ $0 }) { intervals.formUnion(series.points.keys) }
        let recent = intervals.sorted { ($0.end, $0.start) > ($1.end, $1.start) }.prefix(quarterLimit)
        let quarters: [Quarter] = recent.map { interval in
            let r = revenue.flatMap { $0.figure(at: interval) }
            let e = eps.flatMap { $0.figure(at: interval) }
            let filings: [Filing]
            if let r, let e, r.source == e.source, r.basis == e.basis, r.currency == e.currency {
                filings = [.init(source: r.source, revenue: r, eps: e)]
            } else {
                filings = [r.map { Filing(source: $0.source, revenue: $0, eps: nil) },
                           e.map { Filing(source: $0.source, revenue: nil, eps: $0) }].compactMap { $0 }
            }
            return Quarter(start: interval.start, end: interval.end, filings: filings)
        }
        guard !quarters.isEmpty else { return nil }
        return .init(symbol: company.symbol, cik: company.cik, retrievedAt: history.retrievedAt, quarters: quarters)
    }

    // MARK: Validation

    private struct Interval: Hashable {
        let start: String
        let end: String
    }

    private struct Entry {
        let start: Date
        let end: Date
        let value: Decimal
        let reported: String
        let source: Source
    }

    private struct Series {
        let metric: Metric
        let currency: String
        let basis: String
        let points: [Interval: Entry]

        init?(_ history: OwnerFinancialHistory.Metric?, as metric: Metric) {
            guard let history, let unit = history.unit, let basis = history.accountingBasis, !basis.isEmpty else { return nil }
            let currency: String
            switch metric {
            case .revenue: currency = unit
            case .dilutedEPS:
                guard unit.hasSuffix("/shares") else { return nil }
                currency = String(unit.dropLast(7))
            }
            guard currency.count == 3, currency.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
            var points: [Interval: Entry] = [:]
            var ambiguous = Set<Interval>()
            for point in history.quarterly {
                guard let entry = ReportedEarningsScorecard.entry(point) else { continue }
                let key = Interval(start: point.periodStart, end: point.periodEnd)
                if let existing = points[key], existing.value != entry.value || existing.source != entry.source {
                    ambiguous.insert(key)
                } else {
                    points[key] = entry
                }
            }
            for key in ambiguous { points[key] = nil }
            guard !points.isEmpty else { return nil }
            self.metric = metric
            self.currency = currency
            self.basis = basis
            self.points = points
        }

        func figure(at interval: Interval) -> Figure? {
            guard let entry = points[interval] else { return nil }
            return Figure(metric: metric, value: entry.value, reported: entry.reported, currency: currency, basis: basis,
                          source: entry.source, prior: prior(for: entry, excluding: interval))
        }

        /// A single reported quarter ending about one year earlier (±7 days for 52/53-week years)
        /// with a duration within 7 days, from the same series, so currency and basis agree.
        private func prior(for current: Entry, excluding interval: Interval) -> Prior? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            guard let expected = calendar.date(byAdding: .year, value: -1, to: current.end) else { return nil }
            let week: TimeInterval = 7 * 86_400
            let duration = current.end.timeIntervalSince(current.start)
            let matches = points.filter { key, entry in
                key != interval && abs(entry.end.timeIntervalSince(expected)) <= week
                    && abs(entry.end.timeIntervalSince(entry.start) - duration) <= week
            }
            guard matches.count == 1, let (key, base) = matches.first else { return nil }
            let change = current.value - base.value
            var percent: Decimal?
            if metric == .revenue, base.value > 0, current.value >= 0 {
                let value = change / base.value * 100
                if !value.isNaN { percent = value }
            }
            return Prior(start: key.start, end: key.end, value: base.value, source: base.source, change: change, percent: percent)
        }
    }

    /// A fiscal quarter (roughly 13 weeks) with an exact decimal and an original HTTPS SEC filing.
    private static func entry(_ point: OwnerFinancialHistory.Point) -> Entry? {
        guard let value = point.decimal, !value.isNaN, let start = day(point.periodStart), let end = day(point.periodEnd),
              let filed = day(String(point.filedAt.prefix(10))), filed >= end,
              let url = URL(string: point.filingUrl), url.scheme == "https", url.host == "www.sec.gov",
              url.user == nil, url.password == nil, url.query == nil, !point.accession.isEmpty else { return nil }
        let days = end.timeIntervalSince(start) / 86_400
        guard (77...105).contains(days) else { return nil }
        return Entry(start: start, end: end, value: value, reported: point.value,
                     source: Source(accession: point.accession, filing: url, form: point.form, filed: point.filedAt))
    }

    private static func day(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    // MARK: Text

    /// Scaled reported amount, e.g. "USD 35.08B"; the exact reported value stays available separately.
    static func compact(_ value: Decimal, currency: String, locale: Locale) -> String {
        let magnitude = value < 0 ? -value : value
        let unit: (scale: Decimal, suffix: String)
        switch magnitude {
        case 1_000_000_000_000...: unit = (1_000_000_000_000, "T")
        case 1_000_000_000...: unit = (1_000_000_000, "B")
        case 1_000_000...: unit = (1_000_000, "M")
        default: unit = (1, "")
        }
        let number = (value / unit.scale).formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        return "\(currency) \(number)\(unit.suffix)"
    }

    static func perShare(_ value: Decimal, currency: String, locale: Locale) -> String {
        "\(currency) \(value.formatted(.number.precision(.fractionLength(2...4)).locale(locale)))"
    }

    static func signedPerShare(_ value: Decimal, currency: String, locale: Locale) -> String {
        let text = value.formatted(.number.precision(.fractionLength(2...4)).sign(strategy: .always(includingZero: false)).locale(locale))
        return "\(text) \(currency)"
    }

    static func percent(_ value: Decimal, locale: Locale) -> String {
        let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
        let text = (value / 100).formatted(style)
        return value > 0 && text != Decimal.zero.formatted(style) ? "+" + text : text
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
    @Environment(\.locale) private var locale
    @State private var preview = false
    @State private var retry = 0
    @State private var selectedQuarter: String?
    @State private var selectedForecast: String?
    @State private var loaded: Loaded?

    private struct Loaded {
        let request: Request
        let scorecard: ReportedEarningsScorecard?
        let actuals: [CoverageEarningsPoint]
        let exhibit: CoveredEPSExhibit?
        let coverage: AnalystCoverage?
        let attributed: AnalystWireSnapshot?
        let loadingAnalysts: Bool
        let error: Bool
    }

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
                Text(company.displayName).font(.kea(.headline))
                if request.sample {
                    SampleBanner(text: "Fictional EPS, estimates and ratings. Example as of November 4, 2025.")
                    if preview && store.mode != .demo { Button("Return to reported earnings") { preview = false } }
                }
                if let loaded, loaded.request == request {
                    if let exhibit = loaded.exhibit, exhibit.report.current.end > (loaded.actuals.first?.end ?? "") {
                        exhibitResult(exhibit)
                        Hairline()
                    }
                    if !request.sample {
                        reportedQuarters(loaded.scorecard, connected: request.connected)
                        Hairline()
                    }
                    estimates(loaded)
                    if loaded.error { Button("Retry earnings data") { retry += 1 } }
                } else { ProgressView("Reading earnings data") }
            }.padding(20).readableWidth()
        }.canvasBackground().navigationTitle("Earnings & estimates").navigationBarTitleDisplayMode(.inline)
        .refreshable { retry += 1 }
        .task(id: request) {
            let key = request
            if key.sample {
                loaded = .init(request: key, scorecard: nil, actuals: SampleAnalystCoverage.actuals(), exhibit: nil,
                               coverage: SampleAnalystCoverage.example(for: company), attributed: nil, loadingAnalysts: false, error: false)
                return
            }
            async let analyst = provider?.coverage(for: company)
            async let attributed = key.connected ? owner.readAnalystSnapshot(for: key.company) : nil
            async let exhibit = readExhibit(connected: key.connected)
            var history: OwnerFinancialHistory?
            var failed = false
            if key.connected, owner.companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) {
                do { history = try await owner.readFinancialHistory(for: company) }
                catch { failed = true }
            }
            let release = await exhibit
            guard !Task.isCancelled, key == request else { return }
            let scorecard = ReportedEarningsScorecard.make(from: history, for: company)
            let actuals = CoverageEarningsPoint.reported(in: history, for: company)
            if scorecard?.quarters.contains(where: { $0.id == selectedQuarter }) != true { selectedQuarter = scorecard?.quarters.first?.id }
            loaded = .init(request: key, scorecard: scorecard, actuals: actuals, exhibit: release,
                           coverage: nil, attributed: nil, loadingAnalysts: key.connected || provider != nil, error: failed)

            var coverage: AnalystCoverage?
            do {
                if let value = try await analyst, value.symbol == company.symbol, value.cik == company.cik, !value.isSample { coverage = value }
            } catch { failed = true }
            var receipt: AnalystWireSnapshot?
            do { receipt = try await attributed }
            catch { failed = true }
            guard !Task.isCancelled, key == request else { return }
            if receipt?.annualEstimates.contains(where: { $0.id == selectedForecast }) != true { selectedForecast = nil }
            loaded = .init(request: key, scorecard: scorecard, actuals: actuals, exhibit: release,
                           coverage: coverage, attributed: receipt, loadingAnalysts: false, error: failed)
        }
    }

    // MARK: Reported quarters

    @ViewBuilder private func reportedQuarters(_ scorecard: ReportedEarningsScorecard?, connected: Bool) -> some View {
        SectionHeader(title: "Reported quarters", detail: "Revenue and diluted EPS as filed with the SEC")
        if let scorecard, let quarter = scorecard.quarter(id: selectedQuarter) {
            quarterPicker(scorecard, selected: quarter.id)
            quarterCard(quarter, scorecard: scorecard)
            coverageNote(scorecard)
        } else {
            Text(connected ? "Reported quarterly revenue and diluted EPS are unavailable for this company."
                           : "Connect your private desk to read reported quarterly revenue and diluted EPS from SEC filings.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let url = company.edgarURL { CompactSECFilingLink(title: "Browse SEC filings", url: url) }
        }
    }

    private func quarterPicker(_ scorecard: ReportedEarningsScorecard, selected: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(scorecard.quarters) { quarter in
                    FilterChip(title: chipTitle(quarter.end), isSelected: quarter.id == selected) { selectedQuarter = quarter.id }
                        .accessibilityLabel("Quarter ended \(ResearchDate.display(quarter.end))")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fiscal quarter")
    }

    private func quarterCard(_ quarter: ReportedEarningsScorecard.Quarter, scorecard: ReportedEarningsScorecard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Quarter ended \(ResearchDate.display(quarter.end))").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Fiscal quarter \(ResearchDate.display(quarter.start)) to \(ResearchDate.display(quarter.end))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if quarter.isSplit {
                Text("Revenue and diluted EPS for this quarter come from different filings or reporting bases, so each is shown with its own source.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(quarter.filings) { filing in
                VStack(alignment: .leading, spacing: 12) {
                    if let revenue = filing.revenue { figure(revenue, quarter: quarter, scorecard: scorecard) }
                    if let eps = filing.eps { figure(eps, quarter: quarter, scorecard: scorecard) }
                    if !quarter.isSplit, filing.revenue == nil {
                        missing("Revenue for this quarter is not in the validated SEC data.")
                    }
                    if !quarter.isSplit, filing.eps == nil {
                        missing("Diluted EPS for this quarter is not in the validated SEC data.")
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(filing.source.form) · filed \(ResearchDate.display(filing.source.filed)) · \(filing.source.accession)")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        CompactSECFilingLink(title: "Original SEC filing", url: filing.source.filing)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func figure(_ figure: ReportedEarningsScorecard.Figure, quarter: ReportedEarningsScorecard.Quarter,
                        scorecard: ReportedEarningsScorecard) -> some View {
        let isRevenue = figure.metric == .revenue
        let text = isRevenue ? ReportedEarningsScorecard.compact(figure.value, currency: figure.currency, locale: locale)
                             : ReportedEarningsScorecard.perShare(figure.value, currency: figure.currency, locale: locale)
        return VStack(alignment: .leading, spacing: 5) {
            Text(isRevenue ? "Revenue" : "Diluted EPS").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            FinancialNumberText(text: text, value: figure.value,
                                contextID: "earnings|\(scorecard.cik)|\(figure.metric.rawValue)|\(quarter.start)|\(quarter.end)|\(figure.currency)|\(figure.basis)|\(figure.source.accession)")
                .font(.display(.title2, weight: .semibold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(isRevenue ? "\(figure.basis) · reported \(figure.currency) \(Decimal(string: figure.reported).map { $0.formatted(.number.locale(locale)) } ?? figure.reported)"
                           : "\(figure.basis) · per diluted share")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let prior = figure.prior {
                Text(priorText(prior, figure: figure)).font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                if prior.source.filing != figure.source.filing {
                    CompactSECFilingLink(title: "Prior-year SEC filing", url: prior.source.filing)
                }
            } else {
                missing("No comparable prior-year quarter is in the validated SEC data.")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func priorText(_ prior: ReportedEarningsScorecard.Prior, figure: ReportedEarningsScorecard.Figure) -> String {
        let quarter = "quarter ended \(ResearchDate.display(prior.end))"
        if figure.metric == .dilutedEPS {
            let change = ReportedEarningsScorecard.signedPerShare(prior.change, currency: figure.currency, locale: locale)
            return "\(change) per share vs \(ReportedEarningsScorecard.perShare(prior.value, currency: figure.currency, locale: locale)) in the \(quarter)"
        }
        let base = ReportedEarningsScorecard.compact(prior.value, currency: figure.currency, locale: locale)
        guard let percent = prior.percent else { return "Prior-year \(quarter): \(base). Growth is not calculated from a zero or negative base." }
        return "\(ReportedEarningsScorecard.percent(percent, locale: locale)) year over year, from \(base) in the \(quarter)"
    }

    private func coverageNote(_ scorecard: ReportedEarningsScorecard) -> some View {
        let coverage = scorecard.coverage
        var parts = ["\(scorecard.quarters.count) recent \(scorecard.quarters.count == 1 ? "quarter" : "quarters")"]
        if coverage.paired > 0 { parts.append("\(coverage.paired) with revenue and EPS from one filing") }
        if coverage.revenueOnly > 0 { parts.append("\(coverage.revenueOnly) revenue only") }
        if coverage.epsOnly > 0 { parts.append("\(coverage.epsOnly) EPS only") }
        if coverage.split > 0 { parts.append("\(coverage.split) from separate filings") }
        return VStack(alignment: .leading, spacing: 3) {
            Text(parts.joined(separator: " · ")).font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let retrieved = scorecard.retrievedAt {
                Text("SEC financial data retrieved \(ResearchDate.displayWithTime(retrieved))").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func missing(_ text: String) -> some View {
        Text(text).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func chipTitle(_ end: String) -> String {
        guard let date = ResearchDate.parse(end) else { return end }
        return date.formatted(.dateTime.month(.abbreviated).year().locale(locale))
    }

    // MARK: Analyst estimates (separate from reported results)

    @ViewBuilder private func estimates(_ loaded: Loaded) -> some View {
        if let coverage = loaded.coverage {
            if let next = coverage.upcoming {
                SectionHeader(title: "Next period estimate", detail: "Period ending \(next.periodEnd) · \(next.basis)")
                Text(money(next.consensus, currency: next.currency)).font(.display(.title2)).monospacedDigit()
                Text("\(next.contributors) estimates · \(coverage.source) · \(next.asOf)").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if let revision = next.revision, let earlier = next.earlierConsensus, let date = next.earlierAsOf {
                    Text("Previous estimate \(money(earlier, currency: next.currency)) on \(date). Revision \(signed(revision)) per share.")
                        .font(.kea(.footnote))
                }
            }
            if let ratings = coverage.ratings {
                Hairline()
                SectionHeader(title: "Analyst opinions", detail: "\(coverage.source) · \(ratings.asOf)")
                Text("\(ratings.positive) positive  ·  \(ratings.neutral) neutral  ·  \(ratings.negative) negative").font(.kea(.subheadline))
            }
        }
        // Sample mode lists its fictional EPS; connected mode lists reported EPS only where an estimate matches it.
        let rows = loaded.actuals.filter { actual in
            loaded.request.sample || loaded.coverage?.history.contains { $0.difference(from: actual) != nil } == true
        }
        if !rows.isEmpty {
            Hairline()
            SectionHeader(title: loaded.request.sample ? "Quarterly diluted EPS" : "Reported EPS vs consensus",
                          detail: loaded.request.sample ? "Earnings per diluted share" : loaded.coverage?.source)
            ForEach(rows) { actual in
                VStack(alignment: .leading, spacing: 5) {
                    Text("Quarter ended \(actual.end)").font(.kea(.subheadline, weight: .semibold))
                    Text("\(money(actual.value, currency: actual.currency)) actual").font(.kea(.headline)).monospacedDigit()
                    Text("\(actual.basis) · Filed \(actual.filed)").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    if let estimate = loaded.coverage?.history.first(where: { $0.difference(from: actual) != nil }),
                       let difference = estimate.difference(from: actual) {
                        Text("Consensus \(money(estimate.consensus, currency: estimate.currency)) · Difference \(signed(difference))")
                            .font(.kea(.subheadline))
                        Text("\(estimate.contributors) estimates · As of \(estimate.asOf)").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                    if let url = actual.filing { CompactSECFilingLink(title: "Original SEC filing", url: url) }
                }
                Hairline()
            }
        }
        if loaded.loadingAnalysts {
            ProgressView("Reading analyst estimates")
        } else if loaded.coverage == nil {
            if let snapshot = loaded.attributed, let source = snapshot.provider, snapshot.status == .available {
                AttributedAnalystSection(snapshot: snapshot, source: source, selectedForecast: $selectedForecast)
            } else {
                SectionHeader(title: "Analyst estimates")
                let missing = loaded.attributed?.status == .notConfigured || (loaded.attributed == nil && !loaded.error && provider == nil)
                Text(missing ? "Connect an analyst data source to see forecasts and rating changes."
                             : "Analyst coverage is unavailable for this company.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if loaded.attributed?.status == .unavailable { Button("Retry analyst source") { retry += 1 } }
                Button("Explore example estimates and ratings") { preview = true }.buttonStyle(SecondaryButtonStyle())
            }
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
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            Text("Published \(ResearchDate.display(exhibit.published))").font(.kea(.caption)).foregroundStyle(Palette.muted)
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

/// Attributed annual estimates and dated firm rating actions from one provider, each section with its
/// own last check and the provider's reference link. Shared by curated companies and exact SEC listings.
/// Only periods and actions the source returned are shown; no currency or EPS basis is assumed.
struct AttributedAnalystSection: View {
    let snapshot: AnalystWireSnapshot
    let source: AnalystWireSnapshot.Provider
    @Binding var selectedForecast: String?
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Analyst estimates", detail: "Annual consensus · \(source.name)")
            if let checked = snapshot.estimatesRetrievedAt {
                Text("Read \(ResearchDate.displayWithTimeZone(checked)) · Source reporting currency")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                let periods = AnalystAttributionText.periods(snapshot)
                if let selected = periods.first(where: { $0.id == selectedForecast }) ?? periods.first {
                    Picker("Fiscal year end", selection: Binding(get: { selected.id }, set: { selectedForecast = $0 })) {
                        ForEach(periods) { Text(ResearchDate.display($0.periodEnd)).tag($0.id) }
                    }.pickerStyle(.menu)
                    if let revenue = selected.revenue { estimateRange(revenue, title: "Revenue") }
                    if let eps = selected.eps {
                        estimateRange(eps, title: "Earnings per share")
                        Text("EPS accounting basis unavailable from this source.").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                } else {
                    Text("No upcoming annual estimates were returned.").font(.kea(.footnote))
                }
                if let link = URL(string: source.estimatesReference) { Link("About the estimates source", destination: link).font(.kea(.footnote)) }
            } else {
                Text("Estimates unavailable.").font(.kea(.footnote))
            }

            Hairline()
            SectionHeader(title: "Analyst rating changes", detail: source.name)
            if let checked = snapshot.ratingsRetrievedAt {
                Text("Read \(ResearchDate.displayWithTimeZone(checked))").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                if snapshot.ratingActions.isEmpty { Text("No rating changes were returned.").font(.kea(.footnote)) }
                ForEach(snapshot.ratingActions, id: \.self) { change in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(change.firm).font(.kea(.headline))
                        Text(AnalystAttributionText.change(change)).font(.kea(.subheadline))
                        Text("\(ResearchDate.display(change.date)) · \(change.action)").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    Hairline()
                }
                if let link = URL(string: source.ratingsReference) { Link("About the ratings source", destination: link).font(.kea(.footnote)) }
            } else {
                Text("Rating changes unavailable.").font(.kea(.footnote))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func estimateRange(_ range: AnalystWireSnapshot.EstimateRange, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.kea(.subheadline, weight: .semibold))
            Text(estimateAmount(range.average)).font(.display(.title2)).monospacedDigit()
            Text(AnalystAttributionText.range(range, amount: estimateAmount))
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
    }

    private func estimateAmount(_ raw: String) -> String {
        guard let number = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")) else { return raw }
        if abs(number) >= 1_000_000 {
            return number.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale))
        }
        return number.formatted(.number.precision(.fractionLength(0...4)).locale(locale))
    }
}

/// Third-party analyst estimates and firm rating actions for one exact SEC listing, on their own screen
/// so the company page's SEC figures and filings never wait for them. Connected mode shows only a
/// validated provider read; there is no sample or fabricated fallback here.
struct SECListingAnalystView: View {
    let listing: SECListing
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var retry = 0
    @State private var selectedForecast: String?
    @State private var result: (request: Request, phase: Phase)?

    private struct Request: Equatable {
        let session: UUID
        let connected: Bool
        let listing: SECListing
        let retry: Int
    }

    private enum Phase {
        case loaded(AnalystWireSnapshot)
        case missing
        case failed
    }

    private var request: Request { .init(session: owner.sessionID, connected: owner.isConnected, listing: listing, retry: retry) }
    private var phase: Phase? { result.flatMap { $0.request == request ? $0.phase : nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(listing.name).font(.kea(.headline)).fixedSize(horizontal: false, vertical: true)
                Text("\(listing.symbol) · \(listing.exchange) · CIK \(listing.cik)").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                Text("Projections and rating actions from a named third-party provider. They aren’t SEC-reported figures and aren’t a Kea recommendation.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Hairline()
                if !owner.isConnected {
                    unavailable("Connect your private desk to read analyst data for this listing.")
                } else {
                    switch phase {
                    case nil: ProgressView("Reading analyst estimates")
                    case .missing?: unavailable(AnalystAttributionText.unavailable(nil))
                    case .failed?:
                        unavailable("Analyst data couldn’t be read.")
                        Button("Try again") { retry += 1 }.buttonStyle(SecondaryButtonStyle())
                    case .loaded(let snapshot)?:
                        if snapshot.status == .available, let source = snapshot.provider {
                            AttributedAnalystSection(snapshot: snapshot, source: source, selectedForecast: $selectedForecast)
                        } else {
                            unavailable(AnalystAttributionText.unavailable(snapshot))
                            if let source = snapshot.provider { Text("Source: \(source.name)").font(.kea(.footnote)).foregroundStyle(Palette.muted) }
                            if snapshot.status == .unavailable { Button("Try again") { retry += 1 }.buttonStyle(SecondaryButtonStyle()) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Analysts · \(listing.symbol)").navigationBarTitleDisplayMode(.inline)
        .refreshable { retry += 1 }
        .task(id: request) {
            let key = request
            guard key.connected else { return }
            do {
                let snapshot = try await owner.readListingAnalyst(key.listing)
                guard !Task.isCancelled, key == request else { return }
                if let snapshot, !snapshot.annualEstimates.contains(where: { $0.id == selectedForecast }) { selectedForecast = nil }
                result = (key, snapshot.map(Phase.loaded) ?? .missing)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, key == request else { return }
                result = (key, .failed)
            }
        }
    }

    private func unavailable(_ text: String) -> some View {
        SectionStatusView(status: .unavailable, title: "Analyst estimates", message: text)
    }
}

#endif
