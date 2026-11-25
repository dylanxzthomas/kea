
// Updates reasons come only from the scope that produced a card; listings name their exchange;
// only "… year over year" percentages become a change pill.
@main struct UpdatesWhyCheck {
    static func main() {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        typealias W = UpdatesWhy
        let mu = (symbol: "MU", cik: "0000723125", exchange: "Nasdaq")
        check(W.reason(symbol: "NVDA", cik: "0001045810", scope: .followed, listings: []) == "You follow NVDA", "followed company")
        check(W.reason(symbol: "MU", cik: "0000723125", scope: .followed, listings: [mu]) == "You follow MU on Nasdaq", "exact listing names its exchange")
        check(W.reason(symbol: "MU", cik: "0000723125", scope: .none, listings: [mu]) == "You follow MU on Nasdaq", "a followed listing needs no company scope")
        check(W.reason(symbol: "GOOGL", cik: "0001652044", scope: .none, listings: [(symbol: "GOOG", cik: "0001652044", exchange: "Nasdaq")]) == nil,
              "another share class of the same issuer is not the followed listing")
        check(W.reason(symbol: "NVDA", cik: "0001045810", scope: .watchlist, listings: []) == "On your watchlist", "private watchlist")
        check(W.reason(symbol: "NVDA", cik: "0001045810", scope: .desk, listings: []) == "On your private desk", "private desk")
        check(W.reason(symbol: "NVDA", cik: "0001045810", scope: .none, listings: []) == nil, "no scope, no reason")
        check(W.pill("+103.2% year over year").map { $0.sign == 1 && $0.text == "+103.2%" } == true, "rise")
        check(W.pill("-3.1% year over year").map { $0.sign == -1 && $0.text == "-3.1%" } == true, "fall")
        check(W.pill("0.0% year over year").map { $0.sign == 0 } == true, "flat")
        check(W.pill("+0.12 per share") == nil && W.pill("USD 1.2B year over year") == nil, "non-percent changes stay text")
        print("updates why: \(passed) checks passed")
    }
}
