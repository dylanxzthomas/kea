import Foundation

struct BrokerageValueHistory: Decodable {
    enum Status: String, Decodable {
        case available, empty, accountUnavailable = "account_unavailable", unavailable, notConfigured = "not_configured"
    }

    struct Point: Decodable, Identifiable {
        let date: String
        let value: String
        var id: String { date }
        var day: Date? {
            guard date.count == 10 else { return nil }
            return OwnerFilingCheckValidator.timestamp(date, dateAllowed: true)
        }
        var amount: Decimal? {
            guard value.range(of: #"\A-?[0-9]{1,19}(?:\.[0-9]{1,12})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    let schemaVersion: String
    let accountId: String
    let status: Status
    let source: String?
    let retrievedAt: String?
    let currency: String?
    let points: [Point]

    static func validAccount(_ id: String) -> Bool {
        id.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
    }

    func validate(account: String, now: Date) throws {
        guard schemaVersion == "brokerage-value-history-v1", Self.validAccount(account), account == accountId else {
            throw OwnerResearchError.invalidResponse
        }
        switch status {
        case .available, .empty:
            guard source == "SnapTrade", let at = retrievedAt.flatMap({ OwnerFilingCheckValidator.timestamp($0) }),
                  at <= now.addingTimeInterval(60), let currency,
                  currency.range(of: #"\A[A-Z]{3}\z"#, options: .regularExpression) != nil,
                  points.count <= 366, points.isEmpty == (status == .empty),
                  zip(points, points.dropFirst()).allSatisfy({ $0.date < $1.date }) else {
                throw OwnerResearchError.invalidResponse
            }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            let latest = utc.startOfDay(for: at)
            let earliest = latest.addingTimeInterval(-365 * 86_400)
            guard points.allSatisfy({ point in
                guard let day = point.day else { return false }
                return (earliest...latest).contains(day) && point.amount != nil
            }) else { throw OwnerResearchError.invalidResponse }
        case .unavailable, .accountUnavailable, .notConfigured:
            guard source == (status == .notConfigured ? nil : "SnapTrade"), retrievedAt == nil, currency == nil, points.isEmpty else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }
}

#if os(iOS)
import Charts
import SwiftUI

struct BrokerageValueHistoryView: View {
    let accountName: String
    let accountID: String
    let load: () async throws -> BrokerageValueHistory?

    @Environment(\.locale) private var locale
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var range = Range.threeMonths
    @State private var picked: Date?
    @State private var attempt = 0
    @State private var state = LoadState.loading

    private enum Range: String, CaseIterable {
        case month = "1M", threeMonths = "3M", year = "1Y"
        var months: Int {
            switch self {
            case .month: 1
            case .threeMonths: 3
            case .year: 12
            }
        }
    }

    private enum LoadState { case loading, unsupported, failed, loaded(UUID, BrokerageValueHistory) }

    private struct Sample: Identifiable {
        let date: String
        let day: Date
        let amount: Decimal
        let segment: Int
        var id: Date { day }
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(accountName).font(.display(.title2))
                switch state {
                case .loading:
                    ProgressView("Reading account value history")
                case .unsupported:
                    Text("Account value history isn’t available on this private desk.").foregroundStyle(Palette.muted)
                case .failed:
                    Text("Account value history couldn’t be read.")
                    Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                case .loaded(let session, let receipt) where owner.isConnected && session == owner.sessionID:
                    history(receipt)
                case .loaded:
                    ProgressView("Reading account value history")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle("Account value").navigationBarTitleDisplayMode(.inline)
        .task(id: "\(owner.sessionID)|\(owner.isConnected)|\(accountID)|\(attempt)") {
            state = .loading
            picked = nil
            guard owner.isConnected else { state = .unsupported; return }
            let session = owner.sessionID
            do {
                let receipt = try await load()
                try Task.checkCancellation()
                if let receipt {
                    try receipt.validate(account: accountID, now: Date())
                    guard owner.isConnected, session == owner.sessionID else { return }
                    state = .loaded(session, receipt)
                } else { state = .unsupported }
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { state = .failed } }
        }
    }

    @ViewBuilder private func history(_ receipt: BrokerageValueHistory) -> some View {
        switch receipt.status {
        case .available:
            if let currency = receipt.currency, let latest = receipt.points.last?.day {
                let visible = samples(in: receipt, latest: latest)
                if let selected = picked.flatMap({ target in visible.min { abs($0.day.timeIntervalSince(target)) < abs($1.day.timeIntervalSince(target)) } }) ?? visible.last {
                    Text(selected.amount.formatted(.currency(code: currency).locale(locale))).font(.display(.largeTitle)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(ResearchDate.display(selected.date))
                        .font(.subheadline).foregroundStyle(Palette.muted)
                    chart(visible, selected: selected)
                    if let first = visible.first, let last = visible.last, first.id != last.id {
                        LabeledContent("Change in account value", value: (last.amount - first.amount).formatted(.currency(code: currency).locale(locale)))
                            .font(.subheadline).monospacedDigit()
                    }
                }
                Picker("Value history range", selection: $range) {
                    ForEach(Range.allCases, id: \.self) { range in Text(range.rawValue).tag(range) }
                }.pickerStyle(.segmented).onChange(of: range) { _, _ in picked = nil }
                Text("Estimated account value from SnapTrade. Includes cash and movements from account transfers.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                if let read = receipt.retrievedAt {
                    Text("Checked " + ResearchDate.displayWithTimeZone(read)).font(.caption).foregroundStyle(Palette.muted)
                }
            }
        case .empty:
            Text("SnapTrade reported no estimated history for this account.").foregroundStyle(Palette.muted)
        case .accountUnavailable:
            Text("This account is no longer available. Return to Portfolio and select an account.").foregroundStyle(Palette.muted)
        case .unavailable:
            Text("SnapTrade couldn’t supply history for this account.").foregroundStyle(Palette.muted)
            Button("Retry") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
        case .notConfigured:
            Text("Connect a brokerage to see account value history.").foregroundStyle(Palette.muted)
        }
    }

    private func samples(in receipt: BrokerageValueHistory, latest: Date) -> [Sample] {
        let start = utc.date(byAdding: .month, value: -range.months, to: latest) ?? latest
        var group = 0
        var previous: Date?
        return receipt.points.compactMap { point in
            guard let day = point.day, day >= start, let amount = point.amount else { return nil }
            if let previous, day.timeIntervalSince(previous) > 4 * 86_400 { group += 1 }
            previous = day
            return Sample(date: point.date, day: day, amount: amount, segment: group)
        }
    }

    private func chart(_ values: [Sample], selected: Sample) -> some View {
        Chart {
            ForEach(values) { value in
                LineMark(x: .value("Date", value.day), y: .value("Estimated value", NSDecimalNumber(decimal: value.amount).doubleValue),
                         series: .value("Reported interval", value.segment))
                    .foregroundStyle(MarketTint.line)
                if values.count <= 12 {
                    PointMark(x: .value("Date", value.day), y: .value("Estimated value", NSDecimalNumber(decimal: value.amount).doubleValue))
                        .foregroundStyle(MarketTint.line)
                }
            }
            PointMark(x: .value("Date", selected.day), y: .value("Estimated value", NSDecimalNumber(decimal: selected.amount).doubleValue))
                .foregroundStyle(MarketTint.dot)
        }
        .chartXSelection(value: $picked)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale,
                                                      calendar: utc, timeZone: utc.timeZone).month(.abbreviated).day())
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 190).accessibilityLabel("Estimated account value by date")
    }
}
#endif
