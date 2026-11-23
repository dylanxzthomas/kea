import Foundation

@main enum CompanyValuationCheck {
    static func main() {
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
        print("Valuation, dividend and DCF tests passed.")
    }
}
