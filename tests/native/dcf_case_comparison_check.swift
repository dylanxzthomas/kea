import Foundation

/// Compare saved DCF cases (CLAUDE-99): the real save and read path, the exact engine, and values compared only on
/// the same currency and share or ADS basis. Authored inputs only.
@main enum DCFCaseComparisonCheck {
    /// Exact decimals from text, as the editor builds them; float literals would add binary rounding.
    static func d(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    static func dcf(_ growth: String, _ discount: String, _ terminal: String, cash: Decimal = 1000,
                    debt: Decimal? = 500, shares: Decimal? = 100) -> DiscountedCashFlow {
        .init(startingCashFlow: cash, annualGrowth: d(growth), discountRate: d(discount), terminalGrowth: d(terminal), netDebt: debt, shares: shares)
    }

    /// The editor's own storage: a JSON dictionary of cases, read back through `DCFScenario.read`.
    static func saved(_ cases: [DCFScenario.Case: DCFScenario]) throws -> [DCFScenario.Case: DCFScenario] {
        DCFScenario.read(try JSONEncoder().encode(cases))
    }

    static func main() throws {
        let base = DCFScenario(assumptions: dcf("0.05", "0.10", "0.02"), currency: "USD", cashProxyPeriod: nil)
        let downside = DCFScenario(assumptions: dcf("0.03", "0.11", "0.02"), currency: "USD", cashProxyPeriod: nil)

        // Real save path, two valid cases, same currency and basis.
        let comparison = DCFCaseComparison.make(try saved([.base: base, .downside: downside]), symbol: "NVDA")!
        precondition(comparison.columns.map(\.slot) == [.base, .downside])
        precondition(comparison.columns[0].result.enterpriseValue == base.assumptions.calculate()!.enterpriseValue, "the exact engine")
        let change = comparison.changes[0]
        precondition(change.slot == .downside && change.reference == .base)
        let expectedEV = downside.assumptions.calculate()!.enterpriseValue - base.assumptions.calculate()!.enterpriseValue
        let expectedShare = downside.assumptions.calculate()!.valuePerShare! - base.assumptions.calculate()!.valuePerShare!
        precondition(change.differences == [.growth(-2), .discount(1), .enterprise(expectedEV), .perUnit(expectedShare)], "\(change.differences)")
        precondition(expectedEV < 0)

        // Fewer than two valid cases: no comparison, single editing path stays.
        let single = try saved([.base: base])
        precondition(DCFCaseComparison.make(single, symbol: "NVDA") == nil)
        let invalid = DCFScenario(assumptions: dcf("0.05", "0.02", "0.03"), currency: "USD", cashProxyPeriod: nil)
        let withInvalid = try saved([.base: base, .upside: invalid])
        precondition(DCFCaseComparison.make(withInvalid, symbol: "NVDA") == nil, "an invalid saved case is dropped")
        precondition(DCFScenario.read(Data("{\"Base\": {\"currency\": 5}}".utf8)).isEmpty, "malformed saved data reads as nothing")
        precondition(DCFCaseComparison.make(DCFScenario.read(Data("not json".utf8)), symbol: "NVDA") == nil)

        // Mismatched currency: inputs compared, values never.
        let euro = DCFScenario(assumptions: dcf("0.07", "0.10", "0.02"), currency: "EUR", cashProxyPeriod: nil)
        let mixed = DCFCaseComparison.make(try saved([.base: base, .upside: euro]), symbol: "NVDA")!
        precondition(mixed.changes[0].differences == [.growth(2), .currency("EUR", reference: "USD")], "no conversion or spread: \(mixed.changes[0].differences)")

        // Mismatched share and ADS basis (TSM): enterprise value compares, per-unit value doesn't.
        let perADS = DCFScenario(assumptions: dcf("0.05", "0.10", "0.02", shares: 20), currency: "USD", cashProxyPeriod: nil, usesADS: true)
        let perShare = DCFScenario(assumptions: dcf("0.05", "0.10", "0.02", shares: 100), currency: "USD", cashProxyPeriod: nil)
        let tsm = DCFCaseComparison.make(try saved([.base: perADS, .downside: perShare]), symbol: "TSM")!
        precondition(tsm.columns.map(\.unit) == ["ADS", "share"])
        precondition(tsm.changes[0].differences == [.shares, .enterprise(0), .basis("share", reference: "ADS")], "\(tsm.changes[0].differences)")
        // The ADS flag only counts for TSM, as in the editor.
        let otherIssuer = try saved([.base: perADS, .downside: perShare])
        precondition(DCFCaseComparison.make(otherIssuer, symbol: "NVDA")!.columns.allSatisfy { !$0.perADS })

        // Enterprise only: still compared in the same currency; no per-unit value.
        let enterpriseOnly = DCFScenario(assumptions: dcf("0.05", "0.12", "0.02", debt: nil, shares: nil), currency: "USD", cashProxyPeriod: nil)
        let partial = DCFCaseComparison.make(try saved([.base: base, .downside: enterpriseOnly]), symbol: "NVDA")!
        precondition(partial.columns[1].result.valuePerShare == nil && partial.columns[1].result.equityValue == nil)
        let partialEV = enterpriseOnly.assumptions.calculate()!.enterpriseValue - base.assumptions.calculate()!.enterpriseValue
        precondition(partial.changes[0].differences == [.discount(2), .netDebt, .shares, .enterprise(partialEV)], "\(partial.changes[0].differences)")

        // Without Base, the first saved case is the reference; no third case is assumed.
        let upside = DCFScenario(assumptions: dcf("0.08", "0.10", "0.025"), currency: "USD", cashProxyPeriod: nil)
        let noBase = DCFCaseComparison.make(try saved([.downside: downside, .upside: upside]), symbol: "NVDA")!
        precondition(noBase.columns.map(\.slot) == [.downside, .upside] && noBase.changes.map(\.reference) == [.downside])

        print("DCF case comparison: real save and read path, exact engine, same-basis value differences, mismatched currency and ADS basis, enterprise-only, single and malformed saved data, and no assumed Base passed.")
    }
}
