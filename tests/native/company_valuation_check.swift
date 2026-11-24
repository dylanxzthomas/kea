import Foundation

@main enum CompanyValuationCheck {
    static func main() throws {
        let sample = PerShareValuation(price: 20, earnings: 2, dividends: 1)
        precondition(sample.priceEarnings == 10 && sample.dividendYield == 0.05 && sample.payout == 0.5)
        let loss = PerShareValuation(price: 20, earnings: -2, dividends: 0)
        precondition(loss.priceEarnings == nil && loss.payout == nil && loss.dividendYield == 0)
        let missing = PerShareValuation(price: 20, earnings: nil, dividends: nil)
        precondition(missing.priceEarnings == nil && missing.payout == nil && missing.dividendYield == nil)
        let invalid = PerShareValuation(price: 0, earnings: 0, dividends: -1)
        precondition(invalid.priceEarnings == nil && invalid.payout == nil && invalid.dividendYield == nil)
        for symbol in ["NVDA", "TSM", "AAPL", "GOOG", "ANT"] {
            let year = SampleDividendYear(symbol: symbol)
            precondition(year.periods.count == 4 && year.payments.count == 4)
            precondition(year.dividends == year.payments.reduce(0, +))
            precondition((symbol == "ANT") == (year.dividends == 0))
        }
        let flat = DiscountedCashFlow(startingCashFlow: 100, annualGrowth: 0, discountRate: 0.1,
                                      terminalGrowth: 0, netDebt: 200, shares: 100)
        let result = flat.calculate()!
        precondition(result.years.count == 5 && result.years.allSatisfy { $0.cashFlow == 100 })
        precondition(abs(result.enterpriseValue - 1000) < 0.000001)
        precondition(abs(result.terminalPresentValue - Decimal(1000) / 1.61051) < 0.000001)
        precondition(abs(result.equityValue! - 800) < 0.000001 && abs(result.valuePerShare! - 8) < 0.000001)

        let netCash = DiscountedCashFlow(startingCashFlow: 100, annualGrowth: 0, discountRate: 0.1,
                                         terminalGrowth: 0, netDebt: -100, shares: 100)
        precondition(abs(netCash.calculate()!.valuePerShare! - 11) < 0.000001)
        let missingDebt = DiscountedCashFlow(startingCashFlow: 100, annualGrowth: 0, discountRate: 0.1,
                                             terminalGrowth: 0, netDebt: nil, shares: 100)
        precondition(missingDebt.calculate()?.valuePerShare == nil && missingDebt.calculate()?.equityValue == nil)
        var different = flat
        different.discountRate = 0.12
        precondition(different.calculate()!.enterpriseValue < result.enterpriseValue)
        different = flat
        different.terminalGrowth = 0.02
        precondition(different.calculate()!.enterpriseValue > result.enterpriseValue)
        different.terminalGrowth = flat.discountRate
        precondition(different.calculate() == nil)
        let invalidShares = DiscountedCashFlow(startingCashFlow: 100, annualGrowth: 0, discountRate: 0.1,
                                               terminalGrowth: 0, netDebt: 0, shares: 0)
        precondition(invalidShares.calculate() == nil)
        let savedBase = DCFScenario(assumptions: flat, currency: "USD", cashProxyPeriod: "2026-09-26")
        let savedUpside = DCFScenario(assumptions: netCash, currency: "CAD", cashProxyPeriod: nil)
        let invalidDownside = DCFScenario(assumptions: invalidShares, currency: "USD", cashProxyPeriod: nil)
        let saved = try JSONEncoder().encode([
            DCFScenario.Case.base: savedBase, .upside: savedUpside, .downside: invalidDownside
        ])
        let loaded = DCFScenario.read(saved)
        let ads = DCFScenario(assumptions: netCash, currency: "TWD", cashProxyPeriod: "2025-12-31", usesADS: true)
        let adsData = try JSONEncoder().encode([DCFScenario.Case.downside: ads])
        precondition(DCFScenario.read(adsData)[.downside] == ads)
        precondition(loaded[.base]?.usesADS == nil)
        precondition(loaded == [.base: savedBase, .upside: savedUpside])
        precondition(abs(loaded[.base]!.assumptions.calculate()!.valuePerShare! - 8) < 0.000001)
        precondition(abs(loaded[.upside]!.assumptions.calculate()!.valuePerShare! - 11) < 0.000001)
        precondition(DCFScenario.read(Data()).isEmpty)
        print("Valuation, dividend and DCF tests passed.")
    }
}
