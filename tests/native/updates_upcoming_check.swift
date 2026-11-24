
/// Authored checks for the Updates Upcoming plan (CLAUDE-106): scope, the one-week window grouped by
/// local day, the next confirmed event for a quiet week, one latest release per company and coverage text.
@main enum UpdatesUpcomingCheck {
    static var calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Chicago")!
        return value
    }()
    static func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    static let now = at("2026-11-23T18:00:00Z")   // Monday noon in Chicago
    static func up(_ id: String, _ symbol: String, _ date: String) -> UpdatesUpcoming.Entry { .init(id: id, symbol: symbol, date: at(date), upcoming: true) }
    static func filed(_ id: String, _ symbol: String, _ date: String) -> UpdatesUpcoming.Entry { .init(id: id, symbol: symbol, date: at(date), upcoming: false) }
    static let confirmable: Set<String> = ["AMD", "AVGO", "TSM"]

    static func main() {
        let entries = [
            up("amd-call", "AMD", "2026-11-25T22:00:00Z"),        // Wednesday
            up("tsm-sales", "TSM", "2026-11-25T05:30:00Z"),       // Tuesday night in Chicago, still Tuesday locally
            up("avgo-call", "AVGO", "2026-12-09T22:00:00Z"),      // outside the week
            up("past", "AMD", "2026-11-23T10:00:00Z"),            // already happened
            up("next-monday", "TSM", "2026-11-30T06:00:00Z"),     // Monday 00:00 Chicago: the 8th day, outside
            up("other", "INTC", "2026-11-24T15:00:00Z"),          // not followed
            filed("nvda-q3", "NVDA", "2026-11-19T21:00:00Z"), filed("nvda-q2", "NVDA", "2026-08-27T21:00:00Z"),
            filed("aapl-q4", "AAPL", "2026-10-30T20:00:00Z"), filed("tsm-q3", "TSM", "2026-10-16T06:00:00Z"),
            filed("goog-q3", "GOOG", "2026-10-28T20:00:00Z"), filed("future-filing", "AAPL", "2026-11-30T20:00:00Z"),
        ]
        let followed = ["NVDA", "AMD", "AAPL", "TSM", "GOOG", "AVGO"]
        let plan = UpdatesUpcoming.plan(entries: entries, followed: followed, confirmable: confirmable, now: now, calendar: calendar)
        precondition(plan.days.map { $0.entries.map(\.id) } == [["tsm-sales"], ["amd-call"]], "grouped by local day, in time order: \(plan.days)")
        precondition(plan.days.map(\.start) == [calendar.startOfDay(for: at("2026-11-25T05:30:00Z")), calendar.startOfDay(for: at("2026-11-25T22:00:00Z"))])
        precondition(plan.next == nil, "no next row when this week has events")
        precondition(plan.latest.map(\.id) == ["nvda-q3", "aapl-q4", "goog-q3"], "one per company, newest first, limit 3, no future filing: \(plan.latest.map(\.id))")
        precondition(plan.unconfirmed == ["NVDA", "AAPL", "GOOG"], "followed order, covered issuers excluded")
        precondition(UpdatesUpcoming.plan(entries: entries, followed: followed, confirmable: confirmable, now: now, calendar: calendar,
                                          latestLimit: 10).latest.map(\.id) == ["nvda-q3", "aapl-q4", "goog-q3", "tsm-q3"])

        // A quiet week offers the earliest confirmed event after it.
        let quiet = UpdatesUpcoming.plan(entries: entries.filter { !["amd-call", "tsm-sales"].contains($0.id) }, followed: followed,
                                         confirmable: confirmable, now: now, calendar: calendar)
        precondition(quiet.days.isEmpty && quiet.next?.id == "next-monday", "next confirmed: \(String(describing: quiet.next))")
        let nothing = UpdatesUpcoming.plan(entries: [], followed: ["AMD"], confirmable: confirmable, now: now, calendar: calendar)
        precondition(nothing.days.isEmpty && nothing.next == nil && nothing.latest.isEmpty && nothing.unconfirmed.isEmpty)
        let unfollowed = UpdatesUpcoming.plan(entries: entries, followed: [], confirmable: confirmable, now: now, calendar: calendar)
        precondition(unfollowed.days.isEmpty && unfollowed.next == nil && unfollowed.latest.isEmpty, "nothing outside the scope")
        // A same-time pair stays in a stable order.
        let tie = UpdatesUpcoming.plan(entries: [up("b", "AMD", "2026-11-24T15:00:00Z"), up("a", "TSM", "2026-11-24T15:00:00Z")],
                                       followed: ["AMD", "TSM"], confirmable: confirmable, now: now, calendar: calendar)
        precondition(tie.days.first?.entries.map(\.id) == ["a", "b"])

        precondition(UpdatesUpcoming.dayLabel(calendar.startOfDay(for: now), now: now, calendar: calendar) == "Today")
        precondition(UpdatesUpcoming.dayLabel(calendar.startOfDay(for: at("2026-11-24T18:00:00Z")), now: now, calendar: calendar) == "Tomorrow")
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        let wednesday = calendar.startOfDay(for: at("2026-11-25T22:00:00Z"))
        precondition(UpdatesUpcoming.dayLabel(wednesday, now: now, calendar: calendar) == wednesday.formatted(style))
        precondition(UpdatesUpcoming.scopeText(count: 1) == "For the 1 company you follow.")
        precondition(UpdatesUpcoming.scopeText(count: 5) == "For the 5 companies you follow.")
        precondition(UpdatesUpcoming.coverageText(unconfirmed: []) == nil)
        precondition(UpdatesUpcoming.coverageText(unconfirmed: ["NVDA", "AAPL"])?.contains("For NVDA, AAPL, see") == true)
        precondition(UpdatesUpcoming.coverageText(unconfirmed: ["A", "B", "C", "D", "E"])?.contains("For A, B, C and 2 more,") == true)
        // Countdown in whole local days; the day itself shows the exact local time instead of zero.
        precondition(UpdatesUpcoming.countdown(to: at("2026-11-25T22:00:00Z"), now: now, calendar: calendar) == ("2", "days"))
        precondition(UpdatesUpcoming.countdown(to: at("2026-11-24T15:00:00Z"), now: now, calendar: calendar) == ("1", "day · tomorrow"))
        precondition(UpdatesUpcoming.countdown(to: at("2026-11-25T05:30:00Z"), now: now, calendar: calendar).value == "1",
                     "05:30Z on the 25th is still the 24th in Chicago")
        var clock = Date.FormatStyle.dateTime.hour().minute()
        clock.timeZone = calendar.timeZone
        let tonight = at("2026-11-24T02:00:00Z")   // 8 PM Monday in Chicago
        precondition(UpdatesUpcoming.countdown(to: tonight, now: now, calendar: calendar) == (tonight.formatted(clock), "today"))
        precondition(UpdatesUpcoming.countdown(to: at("2026-12-09T22:00:00Z"), now: now, calendar: calendar).value == "16")
        print("Updates Upcoming plan checks passed; authored entries, no network.")
    }
}
