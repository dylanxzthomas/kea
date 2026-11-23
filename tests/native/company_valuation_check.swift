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
        print("Valuation, dividend and sample-period checks passed.")
    }
}
