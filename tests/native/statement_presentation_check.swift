
// Statement reading: one shared scale per statement, exact amounts on request, and period
// wording taken from the filed dates (interim cash flows can cover several quarters).
@main struct StatementPresentationCheck {
    static func main() {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        typealias P = StatementPresentation
        let en = Locale(identifier: "en_US")
        // AAPL cash flow, year ended Sep 26, 2026 (included SEC figures).
        let apple: [Decimal] = [145_097_000_000, -17_280_000_000, -127_446_000_000, 9_041_000_000]
        check(P.scale(for: apple) == .billions, "billions when the largest line is in billions")
        check(P.scale(for: [-127_446_000_000, 5]) == .billions, "a negative line sets the scale by magnitude")
        check(P.scale(for: [5_052_000_000 / 1000]) == .millions && P.scale(for: [999]) == .units && P.scale(for: []) == .units, "millions and units")
        check(P.amount(145_097_000_000, scale: .billions, exact: false, locale: en) == "145.10", "scaled to two decimals")
        check(P.amount(-17_280_000_000, scale: .billions, exact: false, locale: en) == "-17.28", "negative keeps its sign")
        check(P.amount(145_097_000_000, scale: .billions, exact: true, locale: en) == "145,097,000,000", "exact shows the filed value")
        let fractional = Decimal(string: "0.0000123456789", locale: en)!
        check(P.exactAmount(fractional, locale: en) == "0.0000123456789", "per-share and spoken amounts retain the filed precision")
        check(P.amount(fractional, scale: .millions, exact: true, locale: en) == "0.0000123456789", "exact mode neither scales nor rounds a fractional value")
        check(P.amount(42, scale: .units, exact: false, locale: en) == "42", "unscaled values are never divided")
        check(P.unitLine(currency: "USD", basis: "US GAAP", scale: .billions, exact: false) == "USD · US GAAP · in billions", "unit names the scale")
        check(P.unitLine(currency: "TWD", basis: "IFRS", scale: .billions, exact: true) == "TWD · IFRS", "exact drops the scale word")
        // Period wording from filed dates.
        check(P.periodTitle(start: "2025-09-28", end: "2026-09-26").hasPrefix("Year ended "), "fiscal year")
        check(P.periodTitle(start: "2026-04-27", end: "2026-07-26").hasPrefix("Three months ended "), "standalone quarter")
        check(P.periodTitle(start: "2025-09-28", end: "2026-03-28").hasPrefix("Six months ended "), "six-month interim cash flow")
        check(P.periodTitle(start: "2025-09-28", end: "2026-06-27").hasPrefix("Nine months ended "), "nine-month interim cash flow")
        check(P.periodTitle(start: nil, end: "2026-09-26").hasPrefix("As of "), "balance sheet date")
        check(P.periodTitle(start: "2026-01-01", end: "2026-01-20").hasPrefix("Period ended "), "unusual interval is not given a name")
        check(P.filedLine(start: nil, end: "2026-09-26", form: "10-K", filed: "2026-10-31").hasPrefix("Form 10-K filed "), "balance filed line")
        check(P.filedLine(start: "2025-09-28", end: "2026-09-26", form: "10-K", filed: "2026-10-31").contains(" · Form 10-K filed "), "span then form")
        check(!P.chip("2026-09-26").isEmpty && P.chip("not-a-date") == "not-a-date", "chip label")
        print("statement presentation: \(passed) checks passed")
    }
}
