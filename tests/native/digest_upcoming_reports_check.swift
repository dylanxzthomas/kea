import Foundation

/// Upcoming reports in the portfolio briefing (CLAUDE-95): first-party issuer calendar events for the scope's
/// issuers only, checked sources only, the next three within thirty days, local dates without times, the
/// same words in the transcript and the voice, and no real events in a sample. Authored receipts only.
@main enum DigestUpcomingReportsCheck {
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
    static let utc = TimeZone(secondsFromGMT: 0)!

    static func call(_ symbol: String, _ year: String, _ quarter: String, _ startsAt: String, _ slug: String) -> [String: Any] {
        let url = symbol == "AMD" ? "https://ir.amd.com/news-events/ir-calendar/detail/\(slug)" : "https://investors.broadcom.com/events/event-details/\(slug)"
        return ["id": "\(symbol.lowercased())-fy\(year)-q\(quarter)-call", "symbol": symbol, "kind": "earnings_call", "starts_at": startsAt,
                "period_end": NSNull(), "fiscal_period": "Fiscal \(year) · Q\(quarter)", "source_url": url]
    }

    static func receipt(sources: [[String: Any]], events: [[String: Any]]) throws -> IssuerCalendarReceipt {
        let value = try ResearchJSON.decoder.decode(IssuerCalendarReceipt.self, from: JSONSerialization.data(withJSONObject:
            ["schema_version": "issuer-calendar-v1", "sources": sources, "events": events]))
        try value.validate(requested: Set(sources.compactMap { $0["symbol"] as? String }), now: now)
        return value
    }

    static func source(_ symbol: String, _ status: String = "checked") -> [String: Any] {
        ["symbol": symbol, "source_url": IssuerCalendarReceipt.sourcesBySymbol[symbol]!, "status": status,
         "checked_at": status == "unavailable" ? NSNull() : "2026-11-23T06:00:00Z"]
    }

    static func main() throws {
        let directory = ResearchCompany.initial
        let amd = directory.first { $0.symbol == "AMD" }!, avgo = directory.first { $0.symbol == "AVGO" }!
        let tsm = directory.first { $0.symbol == "TSM" }!, apple = directory.first { $0.symbol == "AAPL" }!
        let events: [[String: Any]] = [
            call("AMD", "2026", "4", "2026-12-02T21:30:00Z", "q4-2026"),
            call("AMD", "2027", "1", "2026-11-30T21:30:00Z", "q1-2027"),
            call("AVGO", "2026", "4", "2026-12-11T21:30:00Z", "q4-fy26"),
            call("AVGO", "2026", "3", "2026-12-05T21:30:00Z", "q3-fy26"),
            call("AVGO", "2027", "1", "2027-03-05T21:30:00Z", "q1-fy27"),
            ["id": "tsm-sales-2026-11-30", "symbol": "TSM", "kind": "monthly_sales", "starts_at": "2026-12-10T08:00:00Z",
             "period_end": "2026-11-30", "fiscal_period": NSNull(), "source_url": IssuerCalendarReceipt.sourcesBySymbol["TSM"]!],
        ]
        let full = try receipt(sources: [source("AMD"), source("AVGO"), source("TSM", "stale")], events: events)

        // The next three in the window, from checked sources only; a stale source is reported, not read.
        let block = DigestBriefingScript.UpcomingReport.block(full, scope: [amd, avgo, tsm, apple], briefingDay: "2026-11-23", now: now, timeZone: utc)
        precondition(block.reports.map(\.id) == ["amd-fy2027-q1-call", "amd-fy2026-q4-call", "avgo-fy2026-q3-call"], "\(block.reports.map(\.id))")
        precondition(block.incomplete == ["TSM"], "a stale TSM calendar is incomplete and its event isn't spoken")
        precondition(!block.reports.contains { $0.id == "avgo-fy2027-q1-call" }, "beyond thirty days")
        precondition(block.reports[0].day == "2026-11-30" && block.reports[0].source.absoluteString.hasPrefix("https://ir.amd.com/"))

        // Only the scope's issuers; companies without an issuer calendar add nothing.
        let onlyAMD = DigestBriefingScript.UpcomingReport.block(full, scope: [amd], briefingDay: "2026-11-23", now: now, timeZone: utc)
        precondition(onlyAMD.reports.allSatisfy { $0.symbol == "AMD" } && onlyAMD.reports.count == 2 && onlyAMD.incomplete.isEmpty)
        precondition(DigestBriefingScript.UpcomingReport.symbols(for: [apple]).isEmpty)
        // Two listings of one issuer yield one named event.
        let otherClass = ResearchCompany(symbol: "AMDX", name: "Advanced Micro Devices", cik: amd.cik)
        let classes = DigestBriefingScript.UpcomingReport.block(full, scope: [amd, otherClass], briefingDay: "2026-11-23", now: now, timeZone: utc)
        precondition(DigestBriefingScript.UpcomingReport.symbols(for: [amd, otherClass]) == ["AMD"] && classes.reports.count == 2
                     && Set(classes.reports.map(\.id)).count == 2)
        let analog = IssuerCalendarReceipt.analog
        let wrongAnalogVenue = SECListing(symbol: analog.symbol, name: analog.name, cik: analog.cik, exchange: "NYSE")
        let analogEvent: [String: Any] = ["id": "adi-event-30961", "symbol": "ADI", "kind": "investor_event",
            "starts_at": "2026-12-01T20:35:00Z", "name": "UBS Global Technology and AI Conference",
            "period_end": NSNull(), "fiscal_period": NSNull(),
            "source_url": "https://investor.analog.com/events/event-details/ubs-global-technology-and-ai-conference"]
        let mixed = try receipt(sources: [source("AMD"), source("ADI"), source("ADSK", "unavailable")], events: [events[0], analogEvent])
        let wider = DigestBriefingScript.UpcomingReport.block(mixed, scope: [amd], listed: [analog, analog, IssuerCalendarReceipt.autodesk],
                                                               briefingDay: "2026-11-23", now: now, timeZone: utc)
        precondition(wider.reports.map(\.symbol) == ["ADI", "AMD"] && wider.incomplete == ["ADSK"])
        precondition(wider.reports[0].eventName == "UBS Global Technology and AI Conference")
        precondition(wider.reports[0].source.host == "investor.analog.com")
        let wrongVenue = DigestBriefingScript.UpcomingReport.block(mixed, scope: [], listed: [wrongAnalogVenue],
                                                                    briefingDay: "2026-11-23", now: now, timeZone: utc)
        precondition(wrongVenue.reports.isEmpty && wrongVenue.incomplete.isEmpty)
        let listedScript = DigestBriefingScript.make(groups: [], day: "2026-11-23", scope: "your portfolio", isSample: false, upcoming: wider, now: now)!
        precondition(listedScript.segments.contains { $0.text.contains("UBS Global Technology and AI Conference") && $0.text == $0.speech
                                                       && $0.source?.host == "investor.analog.com" })
        // A failed read: nothing invented, every in-scope calendar reported.
        let failed = DigestBriefingScript.UpcomingReport.block(nil, scope: [amd, avgo], briefingDay: "2026-11-23", now: now, timeZone: utc)
        precondition(failed.reports.isEmpty && failed.incomplete == ["AMD", "AVGO"])
        // The window starts at the briefing day: a later briefing day moves it.
        let later = DigestBriefingScript.UpcomingReport.block(full, scope: [avgo], briefingDay: "2026-12-06", now: now, timeZone: utc)
        precondition(later.reports.map(\.id) == ["avgo-fy2026-q4-call"])

        // The transcript is exactly what's spoken; local dates only, never a time.
        let script = DigestBriefingScript.make(groups: [], day: "2026-11-23", scope: "your portfolio Main", isSample: false, upcoming: block,
                                                locale: Locale(identifier: "en_US"), now: now)!
        let upcoming = script.segments.filter { $0.id.hasPrefix("upcoming") }
        precondition(upcoming.map(\.id) == ["upcoming:amd-fy2027-q1-call", "upcoming:amd-fy2026-q4-call", "upcoming:avgo-fy2026-q3-call", "upcoming-status"])
        precondition(upcoming.allSatisfy { $0.text == $0.speech }, "the transcript shows exactly what will be spoken")
        precondition(upcoming.dropLast().allSatisfy { $0.source != nil } && upcoming.last?.source == nil, "each event links its issuer source")
        precondition(upcoming.allSatisfy { !$0.text.contains("21:30") && !$0.text.contains("PM") && !$0.text.contains("UTC") }, "no spoken time")
        precondition(upcoming[0].text.contains(amd.displayName) && upcoming[0].text.contains("earnings call") && upcoming[0].text.contains("Fiscal 2027, Q1"))
        precondition(upcoming.last?.text == "The issuer calendar for TSM couldn’t be confirmed for this briefing.")
        let none = DigestBriefingScript.make(groups: [], day: "2026-11-23", scope: "your portfolio Main", isSample: false,
                                             upcoming: .init(reports: [], incomplete: []), now: now)!
        precondition(none.segments.contains { $0.text == "Upcoming reports: no verified upcoming dates in the next 30 days." })
        let monthly = DigestBriefingScript.UpcomingReport(id: "tsm-sales-2026-11-30", name: "TSMC", symbol: "TSM", kind: .monthlySales, day: "2026-12-10",
                                                           fiscalPeriod: nil, periodEnd: "2026-11-30", source: URL(string: IssuerCalendarReceipt.sourcesBySymbol["TSM"]!)!)
        precondition(monthly.sentence(locale: Locale(identifier: "en_US")).hasPrefix("Upcoming: TSMC monthly revenue report on "))

        // A sample briefing never includes real events.
        let sample = DigestBriefingScript.make(groups: [], day: "2026-11-23", scope: "the fictional sample portfolio", isSample: true, upcoming: block, now: now)
        precondition(sample == nil || !(sample!.segments.contains { $0.id.hasPrefix("upcoming") }), "no real dates in a sample")
        precondition(DigestBriefingScript.make(groups: [], day: "2026-11-22", scope: "your portfolio Main", isSample: false,
                                               upcoming: block, now: now) == nil, "today's schedule does not belong to the earlier briefing")
        // Without the opt-in, nothing is added.
        let off = DigestBriefingScript.make(groups: [], day: "2026-11-23", scope: "your portfolio Main", isSample: false)
        precondition(off == nil)

        print("Digest upcoming reports: next three first-party dates within thirty days, stale and failed sources reported, scope-only issuers, one issuer across listings, identical transcript and speech without times, empty, sample and opt-out cases passed.")
    }
}
