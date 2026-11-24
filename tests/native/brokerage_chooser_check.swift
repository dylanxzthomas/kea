// Portfolio → Connect a brokerage chooser (CLAUDE-98): Robinhood, Charles Schwab and Fidelity in order, availability
// only from root's `allowed`, the desk and provider states, retry, and the See all path. No broker is contacted.
@main enum BrokerageChooserCheck {
    static func main() {
        typealias Options = BrokerageConnectionOptions
        precondition(BrokerageChooser.priority.map(BrokerageChooser.title) == ["Robinhood", "Charles Schwab", "Fidelity"])

        // Available: only allowed brokers can be chosen; a documented integration alone isn't enough.
        let some = Options(schemaVersion: "brokerage-options-v1", status: .available, allowed: [.robinhood, .fidelity])
        let rows = BrokerageChooser.rows(some)
        precondition(rows.map(\.available) == [true, false, true])
        precondition(rows[1].note == "Not available for this account configuration.")
        precondition(rows[2].note == "Fidelity holdings can be up to one day behind." && rows[0].note == nil)
        precondition(BrokerageChooser.status(some, readFailed: false) == nil && BrokerageChooser.canSeeAll(some) && !BrokerageChooser.canRetry(some, readFailed: false))
        let none = Options(schemaVersion: "brokerage-options-v1", status: .available, allowed: [])
        precondition(BrokerageChooser.rows(none).allSatisfy { !$0.available }
                     && BrokerageChooser.status(none, readFailed: false) == "None of these three brokerages is available for this account configuration."
                     && BrokerageChooser.canSeeAll(none))

        // Desk or provider unconfigured: nothing can start, not even See all.
        let unconfigured = Options(schemaVersion: "brokerage-options-v1", status: .notConfigured, allowed: [.robinhood, .schwab, .fidelity])
        precondition(BrokerageChooser.rows(unconfigured).allSatisfy { !$0.available } && !BrokerageChooser.canSeeAll(unconfigured))
        precondition(BrokerageChooser.status(unconfigured, readFailed: false) == "Brokerage access hasn’t been set up on this private desk.")

        // Provider couldn't report: retry, and See all still opens SnapTrade's own picker.
        let unavailable = Options(schemaVersion: "brokerage-options-v1", status: .unavailable, allowed: [.robinhood])
        precondition(BrokerageChooser.rows(unavailable).allSatisfy { !$0.available } && BrokerageChooser.canRetry(unavailable, readFailed: false)
                     && BrokerageChooser.canSeeAll(unavailable))

        // Older desk (no options route) and a failed read.
        precondition(BrokerageChooser.rows(nil).allSatisfy { !$0.available } && BrokerageChooser.canSeeAll(nil) && !BrokerageChooser.canRetry(nil, readFailed: false))
        precondition(BrokerageChooser.status(nil, readFailed: false)?.contains("See all supported brokerages") == true)
        precondition(BrokerageChooser.canRetry(nil, readFailed: true)
                     && BrokerageChooser.status(nil, readFailed: true) == "Kea couldn’t read which brokerages are available. Try again.")

        print("Brokerage chooser: priority order, allowed-only availability, account-configuration and Fidelity notes, unconfigured, unavailable, older desk and failed-read states passed.")
    }
}
