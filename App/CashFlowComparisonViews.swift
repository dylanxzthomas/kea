//
//  CashFlowComparisonViews.swift
//  Kea
//
//  Same-company comparison of two filed cash flow statements: `CashFlowComparison` builds aligned
//  rows from `OwnerFinancialHistory.CashFlowStatements` (Foundation only, checked off-device) and
//  the SwiftUI reader below lets the user pick the two reports. Reached from Financials.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Foundation

/// Same-company comparison of two filed cash flow statements. Pure Foundation logic over
/// `OwnerFinancialHistory.CashFlowStatements.Report`; no network, quotes or providers.
enum CashFlowComparison {
    typealias Report = OwnerFinancialHistory.CashFlowStatements.Report
    typealias Field = Report.Field

    enum Line: Hashable, Identifiable {
        case reported(Field)
        case freeCashFlow

        static let all: [Line] = Field.allCases.map(Line.reported) + [.freeCashFlow]

        var id: String {
            switch self {
            case .reported(let field): field.rawValue
            case .freeCashFlow: "free_cash_flow"
            }
        }

        var label: String {
            switch self {
            case .reported(let field): field.label
            case .freeCashFlow: "Free cash flow · calculated"
            }
        }

        /// Spending lines are filed as positive amounts, so a positive change is more spending.
        var isOutlay: Bool {
            if case .reported(let field) = self { return field.isOutlay }
            return false
        }
    }

    struct Value: Equatable {
        let amount: Decimal
        let fractionDigits: Int
    }

    struct Row: Identifiable, Equatable {
        let line: Line
        let current: Value?
        let prior: Value?
        var id: String { line.id }

        /// Current less prior, only when both values exist (and, for spending, both are non-negative).
        var difference: Decimal? {
            guard let current, let prior else { return nil }
            if line.isOutlay, current.amount < 0 || prior.amount < 0 { return nil }
            return current.amount - prior.amount
        }

        /// Relative change only from a positive baseline to a non-negative value; otherwise ambiguous.
        var percent: Decimal? {
            guard let difference, let current, let prior, prior.amount > 0, current.amount >= 0 else { return nil }
            let value = difference / prior.amount * 100
            return value.isNaN ? nil : value
        }

        var fractionDigits: Int { max(current?.fractionDigits ?? 0, prior?.fractionDigits ?? 0) }
    }

    enum Duration: Equatable {
        case quarter, half, nineMonths, year

        init?(days: Int) {
            switch days {
            case 77...105: self = .quarter
            case 168...196: self = .half
            case 259...287: self = .nineMonths
            case 350...380: self = .year
            default: return nil
            }
        }

        var label: String {
            switch self {
            case .quarter: "3 months"
            case .half: "6 months"
            case .nineMonths: "9 months"
            case .year: "Fiscal year"
            }
        }
    }

    struct Selection {
        /// Every report, latest period first.
        let reports: [Report]
        let current: Report
        /// Earlier reports comparable with `current`, latest first.
        let priors: [Report]
        let prior: Report?
    }

    // MARK: Values

    static func fractionDigits(_ text: String) -> Int {
        text.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
    }

    static func value(_ line: Line, in report: Report) -> Value? {
        switch line {
        case .reported(let field):
            guard let text = report.values[field.rawValue], let amount = report.amount(field) else { return nil }
            return Value(amount: amount, fractionDigits: fractionDigits(text))
        case .freeCashFlow:
            guard let amount = report.freeCashFlow,
                  let operating = report.values[Field.operating.rawValue],
                  let spending = report.values[Field.capitalExpenditure.rawValue] else { return nil }
            return Value(amount: amount, fractionDigits: max(fractionDigits(operating), fractionDigits(spending)))
        }
    }

    static func rows(current: Report, prior: Report?) -> [Row] {
        Line.all.compactMap { line in
            let now = value(line, in: current)
            let then = prior.flatMap { value(line, in: $0) }
            guard now != nil || then != nil else { return nil }
            return Row(line: line, current: now, prior: then)
        }
    }

    // MARK: Periods

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// A strict `YYYY-MM-DD` calendar day at UTC midnight.
    static func day(_ text: String) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard text.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]) else { return nil }
        let calendar = utc
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == dayOfMonth else { return nil }
        return date
    }

    /// Inclusive length of the reported interval in days.
    static func days(_ report: Report) -> Int? {
        guard let start = day(report.periodStart), let end = day(report.periodEnd), start <= end,
              let count = utc.dateComponents([.day], from: start, to: end).day else { return nil }
        return count + 1
    }

    static func duration(_ report: Report) -> Duration? { days(report).flatMap(Duration.init(days:)) }

    /// SEC issuer number from `https://www.sec.gov/Archives/edgar/data/<issuer>/…`.
    static func issuer(_ report: Report) -> UInt64? {
        guard let url = URL(string: report.filingUrl), url.scheme == "https", url.host == "www.sec.gov" else { return nil }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "data"), index >= 2, parts[index - 1] == "edgar",
              parts[index - 2] == "Archives", index + 1 < parts.count,
              let issuer = UInt64(parts[index + 1]), issuer > 0 else { return nil }
        return issuer
    }

    /// The exact document behind a column: the filed statement when known, else the filing index.
    static func source(_ report: Report) -> URL? {
        guard let url = URL(string: report.documentUrl ?? report.filingUrl), url.scheme == "https",
              url.host == "www.sec.gov" else { return nil }
        return url
    }

    /// Same issuer, currency and accounting basis; an earlier, non-overlapping interval of the
    /// same kind whose length differs by at most a week (52/53-week years, 13/14-week quarters).
    static func comparable(current: Report, prior: Report) -> Bool {
        guard prior.periodEnd < current.periodStart, prior.periodEnd < current.periodEnd,
              current.unit == prior.unit, current.accountingBasis == prior.accountingBasis,
              let issuer = issuer(current), issuer == self.issuer(prior),
              let currentDays = days(current), let priorDays = days(prior),
              let kind = Duration(days: currentDays), Duration(days: priorDays) == kind,
              abs(currentDays - priorDays) <= 7 else { return false }
        return true
    }

    /// Latest period first; one report per period end, preferring the later filing.
    static func ordered(_ reports: [Report]) -> [Report] {
        var byEnd: [String: Report] = [:]
        for report in reports {
            if let existing = byEnd[report.periodEnd], existing.filedAt >= report.filedAt { continue }
            byEnd[report.periodEnd] = report
        }
        return byEnd.values.sorted { $0.periodEnd > $1.periodEnd }
    }

    /// Prefer the period ending about one year earlier; otherwise the most recent comparable one.
    static func defaultPrior(for current: Report, among priors: [Report]) -> Report? {
        if let end = day(current.periodEnd), let target = utc.date(byAdding: .year, value: -1, to: end) {
            let yearAgo = priors.first { prior in
                day(prior.periodEnd).map { abs($0.timeIntervalSince(target)) <= 14 * 86_400 } ?? false
            }
            if let yearAgo { return yearAgo }
        }
        return priors.first
    }

    static func select(_ reports: [Report], currentEnd: String?, priorEnd: String?) -> Selection? {
        let ordered = ordered(reports)
        guard let latest = ordered.first else { return nil }
        let current = ordered.first { $0.periodEnd == currentEnd } ?? latest
        let priors = ordered.filter { comparable(current: current, prior: $0) }
        let prior = priors.first { $0.periodEnd == priorEnd } ?? defaultPrior(for: current, among: priors)
        return Selection(reports: ordered, current: current, priors: priors, prior: prior)
    }

    // MARK: Text

    static func amount(_ value: Decimal, digits: Int, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    static func signed(_ value: Decimal, digits: Int, locale: Locale) -> String {
        let text = amount(value, digits: digits, locale: locale)
        return value > 0 && text != amount(0, digits: digits, locale: locale) ? "+" + text : text
    }

    static func percent(_ value: Decimal, locale: Locale) -> String {
        let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
        let text = (value / 100).formatted(style)
        return value > 0 && text != Decimal.zero.formatted(style) ? "+" + text : text
    }

    static func changeParts(_ row: Row, locale: Locale) -> (difference: Decimal, amount: String, percent: String?)? {
        guard let difference = row.difference else { return nil }
        let amount = signed(difference, digits: row.fractionDigits, locale: locale)
        return (difference, amount, row.percent.map { percent($0, locale: locale) })
    }

    static func change(_ row: Row, locale: Locale) -> String? {
        guard let parts = changeParts(row, locale: locale) else { return nil }
        return parts.percent.map { "\(parts.amount) · \($0)" } ?? parts.amount
    }
}

#if os(iOS)
import SwiftUI

/// Collapsible comparison for Kea Financials. Pass the reports already shown for the selected
/// period type, e.g. `history.cashFlows(for: period, depth: depth)`.
struct CashFlowComparisonSection: View {
    typealias Report = OwnerFinancialHistory.CashFlowStatements.Report
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    let reports: [Report]
    let period: FinancialHistorySelection.Period
    @State private var currentEnd: String?
    @State private var priorEnd: String?

    private var signature: [String] { reports.map { "\($0.accession)|\($0.periodStart)|\($0.periodEnd)" } }

    var body: some View {
        Group {
            if let selection = CashFlowComparison.select(reports, currentEnd: currentEnd, priorEnd: priorEnd) {
                DisclosureGroup("Compare cash flow periods") {
                    content(selection).padding(.vertical, 8)
                }
                .tint(Palette.focus)
            }
        }
        .onChange(of: signature) { _, _ in
            currentEnd = nil
            priorEnd = nil
        }
    }

    @ViewBuilder private func content(_ selection: CashFlowComparison.Selection) -> some View {
        let current = selection.current
        let prior = selection.prior
        let sharedSource = prior.map { CashFlowComparison.source($0) == CashFlowComparison.source(current) } ?? false
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Current") {
                Picker("Current period", selection: Binding(get: { current.periodEnd }, set: { currentEnd = $0 })) {
                    ForEach(selection.reports) { report in Text(menuTitle(report)).tag(report.periodEnd) }
                }
                .pickerStyle(.menu).labelsHidden()
            }
            .font(.kea(.subheadline))
            if let prior {
                LabeledContent("Compared with") {
                    Picker("Prior period", selection: Binding(get: { prior.periodEnd }, set: { priorEnd = $0 })) {
                        ForEach(selection.priors) { report in Text(menuTitle(report)).tag(report.periodEnd) }
                    }
                    .pickerStyle(.menu).labelsHidden()
                }
                .font(.kea(.subheadline))
            }

            receipt("Current", current, linkTitle: sharedSource ? "Filing for both periods" : "Current period filing")
            if let prior {
                receipt("Prior", prior, linkTitle: sharedSource ? nil : "Prior period filing")
                ForEach(notes(current: current, prior: prior), id: \.self) { note in
                    Text(note).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(selection.reports.count == 1
                     ? "Only one cash flow report is available here, so there is nothing to compare yet."
                     : "No earlier report matches this period's currency, accounting basis and length.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }

            Hairline()
            ForEach(CashFlowComparison.rows(current: current, prior: prior)) { row in
                line(row, current: current, prior: prior)
            }

            VStack(alignment: .leading, spacing: 4) {
                if prior != nil {
                    Text("Change is the current value less the prior value, in \(current.unit). For spending lines, a positive change means more was spent. A percentage appears only from a positive prior value.")
                }
                Text("Free cash flow is operating cash flow less capital expenditure within each filing.")
            }
            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func menuTitle(_ report: Report) -> String {
        let end = ResearchDate.display(report.periodEnd)
        guard period == .quarterly, let duration = CashFlowComparison.duration(report) else { return end }
        return "\(end) · \(duration.label)"
    }

    private func receipt(_ role: String, _ report: Report, linkTitle: String?) -> some View {
        let length = CashFlowComparison.duration(report).map { " · \($0.label)" } ?? ""
        return VStack(alignment: .leading, spacing: 2) {
            Text(role.uppercased()).font(.kea(.caption2, weight: .semibold)).foregroundStyle(Palette.muted)
            Text("\(ResearchDate.display(report.periodStart)) – \(ResearchDate.display(report.periodEnd))\(length)")
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(report.form) · filed \(ResearchDate.display(report.filedAt)) · \(report.unit) · \(report.accountingBasis)")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let retrieved = report.retrievedAt {
                Text("Retrieved \(ownerClock(retrieved))").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if let linkTitle, let url = CashFlowComparison.source(report) {
                CompactSECFilingLink(title: linkTitle, url: url)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func notes(current: Report, prior: Report) -> [String] {
        var notes: [String] = []
        if current.accession == prior.accession {
            notes.append("Both periods are as presented in the \(current.form) filed \(ResearchDate.display(current.filedAt)). The prior period can differ from its original filing.")
        }
        if let a = CashFlowComparison.days(current), let b = CashFlowComparison.days(prior), abs(a - b) > 1 {
            notes.append("The periods cover \(a) and \(b) days.")
        }
        return notes
    }

    private func line(_ row: CashFlowComparison.Row, current: Report, prior: Report?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.line.label).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            pair(ResearchDate.display(current.periodEnd), value: row.current)
            if let prior {
                pair(ResearchDate.display(prior.periodEnd), value: row.prior)
                let label = row.line.isOutlay ? "Change in spending" : "Change"
                if let change = CashFlowComparison.changeParts(row, locale: locale) {
                    let tint = ChangeTint.forAmount(change.difference, relativePercent: row.percent)
                    let reading = Text(change.amount).foregroundStyle(tint)
                    let annotation = change.percent.map { Text(" · ").foregroundStyle(Palette.muted)
                        + Text($0).foregroundStyle(row.percent.map(ChangeTint.forPercent) ?? Palette.muted) }
                    pair(label, reading: annotation.map { reading + $0 } ?? reading)
                } else {
                    pair(label, text: "Needs both periods", muted: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func pair(_ label: String, value: CashFlowComparison.Value?) -> some View {
        pair(label, text: value.map { CashFlowComparison.amount($0.amount, digits: $0.fractionDigits, locale: locale) } ?? "Not available",
             muted: value == nil)
    }

    private func pair(_ label: String, text: String, muted: Bool) -> some View {
        pair(label, reading: Text(text).foregroundStyle(muted ? Palette.muted : Palette.ink))
    }

    private func pair(_ label: String, reading: Text) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(label).font(.kea(.caption)).foregroundStyle(Palette.muted)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            reading.font(.kea(.subheadline)).monospacedDigit()
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
