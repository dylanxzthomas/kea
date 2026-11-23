import Foundation

// Foundation-only math. All inputs describe one traded share, in the same currency.
struct PerShareValuation {
    let price: Decimal
    let earnings: Decimal?
    let dividends: Decimal?

    var priceEarnings: Decimal? {
        guard price > 0, let earnings, earnings > 0 else { return nil }
        return price / earnings
    }

    var dividendYield: Decimal? {
        guard price > 0, let dividends, dividends >= 0 else { return nil }
        return dividends / price
    }

    var payout: Decimal? {
        guard let earnings, earnings > 0, let dividends, dividends >= 0 else { return nil }
        return dividends / earnings
    }
}

struct SampleDividendYear {
    let earnings: Decimal
    let payments: [Decimal]
    let periods = ["Q1 2024", "Q2 2024", "Q3 2024", "Q4 2024"]
    var dividends: Decimal { payments.reduce(0, +) }

    init(symbol: String) {
        let seed = symbol.utf8.reduce(7) { ($0 * 31 + Int($1)) % 10_007 }
        earnings = symbol == "ANT" ? -1.2 : Decimal(120 + seed % 440) / 100
        let first = symbol == "ANT" ? 0 : 5 + seed % 30
        payments = [first, first, first, first == 0 ? 0 : first + 2].map { Decimal($0) / 100 }
    }
}

#if os(iOS)
import SwiftUI

struct CompanyValuationEntry: View {
    let company: ResearchCompany
    let isSample: Bool
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Valuation and dividends").font(.headline)
                    Text(isSample ? "Sample P/E, yield and payment history" : "Per-share earnings, dividend yield and price scenarios")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) {
            CompanyValuationReader(company: company, isSample: isSample)
                .id("\(company.symbol)-\(isSample)")
        }
        .onChange(of: company.symbol) { _, _ in isOpen = false }
        .onChange(of: isSample) { _, _ in isOpen = false }
    }
}

private struct CompanyValuationReader: View {
    let company: ResearchCompany
    let isSample: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.companyMarketSource) private var market
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var published: (key: String, quote: MarketSnapshot)?
    @State private var reported: (key: String, history: OwnerFinancialHistory?)?
    @State private var scenario = false
    @State private var price = ""
    @State private var earnings = ""
    @State private var dividends = ""
    @State private var currency = "USD"

    private var sample: SampleDividendYear { SampleDividendYear(symbol: company.symbol) }
    private var key: String { "\(owner.sessionID)|\(market?.id ?? "")|\(company.symbol)|\(isSample)" }
    private var quote: MarketSnapshot? { published.flatMap { $0.key == key ? $0.quote : nil } }
    private var history: OwnerFinancialHistory? { reported.flatMap { $0.key == key ? $0.history : nil } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("View", selection: $scenario) {
                        Text(isSample ? "Sample figures" : "Company figures").tag(false)
                        Text("What if").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if scenario {
                        scenarioSection
                    } else if isSample, let value = quote?.price?.value {
                        sampleSection(value)
                    } else if isSample {
                        ProgressView("Loading sample")
                    } else {
                        liveSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .canvasBackground()
            .navigationTitle("\(company.symbol) valuation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: key) {
                let current = key
                let result: MarketSnapshot?
                if isSample {
                    result = SampleMarketSeries.snapshot(symbol: company.symbol, range: .day)
                } else {
                    result = try? await market?.load(company.symbol, .day)
                }
                guard !Task.isCancelled, current == key, let result, result.availability == .available,
                      result.ticker == company.symbol, result.price != nil, result.asOf != nil,
                      result.feed != nil else { return }
                published = (current, result)
            }
            .task(id: key) {
                guard !isSample, owner.isConnected else { return }
                let current = key
                let history = try? await owner.readFinancialHistory(for: company)
                guard !Task.isCancelled, current == key, owner.isConnected else { return }
                reported = (current, history)
            }
        }
    }

    @ViewBuilder private func sampleSection(_ value: Decimal) -> some View {
        Text("Fictional sample · FY 2024 · USD per share").font(.subheadline.weight(.semibold))
        ratios(.init(price: value, earnings: sample.earnings, dividends: sample.dividends), year: "FY 2024")
        Group {
            SectionHeader(title: "Calculation inputs")
            quoteLine
            line("Diluted EPS", money(sample.earnings, currency: "USD"))
            line("Cash dividends paid per share", money(sample.dividends, currency: "USD"))
            SectionHeader(title: "Dividend payments")
            ForEach(sample.periods.indices, id: \.self) { index in
                line(sample.periods[index], money(sample.payments[index], currency: "USD"))
            }
        }
        Button("Try a different price") {
            currency = "USD"
            price = inputText(value)
            earnings = inputText(sample.earnings)
            dividends = inputText(sample.dividends)
            scenario = true
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    @ViewBuilder private var liveSection: some View {
        if quote != nil { quoteLine }
        let earnings = history?.supplementalMetrics?.first { $0.id == .dilutedEPS }
        let dividends = history?.supplementalMetrics?.first { $0.id == .dividendPerShare }
        if let earnings, let point = earnings.annual.first {
            reportedFigure(point, metric: earnings)
        }
        if let dividends, let point = dividends.annual.first {
            reportedFigure(point, metric: dividends)
        }
        if owner.isConnected, reported?.key != key {
            ProgressView("Checking reported figures")
        } else if earnings?.annual.isEmpty != false && dividends?.annual.isEmpty != false {
            Text("Annual per-share figures are unavailable. You can open the filings or enter your own figures below.")
                .font(.subheadline).foregroundStyle(Palette.muted)
        } else if let quote, let value = quote.price?.value,
                  ["0000320193", "0001045810"].contains(company.cik),
                  let earnings, earnings.unit == "\(quote.currency)/shares", let year = earnings.annual.first {
            let annualDividend = dividends.flatMap { metric in
                guard metric.unit == earnings.unit, metric.accountingBasis == earnings.accountingBasis else { return nil as Decimal? }
                return metric.annual.first { $0.periodStart == year.periodStart && $0.periodEnd == year.periodEnd }?.decimal
            }
            ratios(.init(price: value, earnings: year.decimal, dividends: annualDividend),
                   year: "year ended \(ResearchDate.display(year.periodEnd))", declared: true)
        } else {
            Text("Price ratios require a connected quote and compatible figures for the same traded share.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }
        if let dividends, !dividends.quarterly.isEmpty {
            SectionHeader(title: "Quarterly dividend declarations")
            ForEach(dividends.quarterly) { point in reportedFigure(point, metric: dividends, showTitle: false) }
        }
        if let index = company.edgarURL {
            Link("Open issuer filings", destination: index)
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.focus)
        }
        Button("Calculate with my inputs") {
            if let quote, let value = quote.price?.value {
                currency = quote.currency
                price = inputText(value)
            }
            scenario = true
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private func reportedFigure(_ point: OwnerFinancialHistory.Point, metric: OwnerFinancialHistory.Metric,
                                showTitle: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let periodEnd = ResearchDate.display(point.periodEnd)
            let amount = point.decimal.map(inputText) ?? point.value
            let unit = metric.unit?.replacingOccurrences(of: "/shares", with: " per share") ?? ""
            if showTitle {
                line(metric.label, "\(amount) \(unit)")
                Text("Fiscal year ended \(periodEnd)").font(.footnote).foregroundStyle(Palette.muted)
            } else {
                line(periodEnd, "\(amount) \(unit)")
            }
            if let original = URL(string: point.filingUrl) {
                CompactSECFilingLink(title: "Original SEC filing · \(point.form)", url: original)
            }
        }
    }

    @ViewBuilder private var quoteLine: some View {
        if let quote, let value = quote.price?.value, let date = quote.asOf {
            line(isSample ? "Sample price" : "Last trade", money(value, currency: quote.currency))
            Text("\(MarketFormat.instant(date, range: .day)) · \(quote.feed ?? "")")
                .font(.caption).foregroundStyle(Palette.muted)
        }
    }

    private var scenarioSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Use the same 12-month period and currency per traded share for earnings and dividends.")
                .font(.footnote).foregroundStyle(Palette.muted)
            Picker("Currency per share", selection: Binding(get: { currency }, set: { selected in
                if selected != currency { price = ""; earnings = ""; dividends = ""; currency = selected }
            })) {
                ForEach(Array(Set(["USD", "TWD", "EUR", "GBP", currency])).sorted(), id: \.self) {
                    Text($0).tag($0)
                }
            }
            field("Share price", value: $price, signed: false)
            field("Diluted earnings per share", value: $earnings, signed: true)
            field("Cash dividends paid per share", value: $dividends, signed: false)
            if let p = decimal(price), p > 0 {
                ratios(.init(price: p, earnings: decimal(earnings), dividends: decimal(dividends)), year: "input period")
            } else {
                Text("Enter a positive share price to calculate the ratios.").font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    private func field(_ title: String, value: Binding<String>, signed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline)
            TextField(title, text: value)
                .keyboardType(signed ? .numbersAndPunctuation : .decimalPad)
                .textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }

    private func ratios(_ numbers: PerShareValuation, year: String, declared: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            line("Price / earnings", numbers.priceEarnings.map { "\($0.formatted(.number.precision(.fractionLength(1))))×" }
                 ?? (numbers.earnings.map { $0 <= 0 } == true ? "Nonpositive EPS" : "—"))
            line("Dividend yield · \(year)", percent(numbers.dividendYield))
            line(declared ? "Declared dividends / EPS" : "Dividend payout ratio", percent(numbers.payout))
        }
    }

    private func line(_ name: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).fontWeight(.semibold).monospacedDigit().multilineTextAlignment(.trailing)
        } label: { Text(name) }
        .font(.subheadline)
    }

    private func decimal(_ value: String) -> Decimal? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let canonical = text.replacingOccurrences(of: separator, with: ".")
        guard canonical.range(of: #"^-?[0-9]{1,12}(\.[0-9]{1,8})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: canonical, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func inputText(_ value: Decimal) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...8)).locale(locale))
    }

    private func percent(_ value: Decimal?) -> String {
        value?.formatted(.percent.precision(.fractionLength(2)).locale(locale)) ?? "—"
    }

    private func money(_ amount: Decimal, currency: String) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(2)).locale(locale))
    }
}
#endif
