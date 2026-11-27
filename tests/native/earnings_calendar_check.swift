import Foundation

@main struct EarningsCalendarCheck {
    static func main() throws {
        let now = ISO8601DateFormatter().date(from: "2026-11-23T15:00:00Z")!
        let macro = MacroRelease.upcoming(from: now)
        precondition(macro.count == 37 && Set(macro.map(\.id)).count == 37)
        precondition(macro.prefix(4).map(\.kind) == [.employment, .fedDecision, .fedPressConference, .inflation])
        precondition(macro[0].referenceMonth == "2026-11" && macro[0].date == ResearchDate.parse("2026-12-04T13:30:00Z"))
        precondition(macro[1].date == ResearchDate.parse("2026-12-09T19:00:00Z"))
        precondition(macro[2].date.timeIntervalSince(macro[1].date) == 1800)
        precondition(macro[3].kind.source?.absoluteString == "https://www.bls.gov/schedule/news_release/cpi.htm")
        precondition(macro.first { $0.id == "inflation|2027-03" }?.date == ResearchDate.parse("2027-04-13T12:30:00Z"))
        precondition(macro.first { $0.id == "fedPolicyMeeting|2027-11" }?.date == ResearchDate.parse("2027-11-16T05:00:00Z"))
        precondition(!macro.contains { $0.id == "fedPolicyMeeting|2027-12" || $0.id == "fedPolicyMeeting|2027-10" })
        precondition(macro.first { $0.id == "fedStrategyMeeting|2027-10" }?.kind.source?.lastPathComponent == "monetary20261112a.htm")
        precondition(MacroRelease.upcoming(from: .distantFuture).isEmpty)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let records = ResearchCompany.initial
        let company = records.first { $0.symbol == "AAPL" }!
        let alphabet = records.first { $0.symbol == "GOOG" }!
        let alias = records.first { $0.symbol == "GOOGL" }!
        let covered = [company, alphabet]
        let defaults = PrivateWatchlistSelection.load(Data(), defaults: covered)
        var page = EarningsCalendarPage(filter: "following", month: now, upcoming: false)
        precondition(page.companies(covered: covered, following: defaults.resolved(in: records)) == covered)
        let empty = PrivateWatchlistSelection(companies: [])
        let savedEmpty = PrivateWatchlistSelection.load(try JSONEncoder().encode(empty), defaults: covered)
        precondition(page.companies(covered: covered, following: savedEmpty.resolved(in: records)).isEmpty)
        precondition(page.companies(covered: covered, following: [alias]) == [alphabet])
        page.filter = "AAPL"
        page.month = calendar.date(byAdding: .month, value: -2, to: now)!
        let restored = try JSONDecoder().decode(EarningsCalendarPage.self, from: JSONEncoder().encode(page))
        precondition(restored == page && restored.companies(covered: covered, following: []) == [company])
        page.filter = "all"
        precondition(page.companies(covered: covered, following: []) == covered)
        let examples = EarningsCalendarEvent.examples(companies: [company], today: now, calendar: calendar)
        let scheduled = EarningsCalendarEvent.inMonth(examples, month: now, symbol: "AAPL", upcoming: true, calendar: calendar)
        precondition(scheduled.count == 1 && calendar.component(.day, from: scheduled[0].date) == 25)
        precondition(scheduled[0].source == nil)
        precondition(EarningsCalendarEvent.inMonth(examples, month: now, symbol: "NVDA", upcoming: true, calendar: calendar).isEmpty)
        let past = EarningsCalendarEvent.inMonth(examples, month: now, symbol: nil, upcoming: false, calendar: calendar)
        precondition(past.count == 1 && calendar.component(.day, from: past[0].date) == 20)
        let next = calendar.date(byAdding: .month, value: 1, to: now)!
        precondition(EarningsCalendarEvent.inMonth(examples, month: next, symbol: nil, upcoming: true, calendar: calendar).isEmpty)
        let schedule = EarningsCalendarEvent.issuerSchedule(companies: records, now: now)
        let wider = EarningsCalendarEvent.widerIncludedSchedule(now: now, for: [EarningsCalendarEvent.micron])
        precondition(wider.map(\.date) == ["2026-12-01T15:15:00Z", "2026-12-17T21:30:00Z"].compactMap(ResearchDate.parse))
        precondition(wider.map(\.kind) == [.investorEvent, .earningsCall])
        precondition(wider.allSatisfy { $0.exactListing?.id == "0000723125:MU:Nasdaq" && $0.source?.host == "investors.micron.com" })
        precondition(wider.allSatisfy { $0.includedScheduleDay == "2026-11-24" && !$0.scheduleIsCurrent })
        precondition(EarningsCalendarEvent.widerIncludedSchedule(now: wider[1].date.addingTimeInterval(1)).isEmpty)
        let expandedWider = EarningsCalendarEvent.widerIncludedSchedule(now: now)
        precondition(expandedWider.map(\.symbol) == ["ADI", "DELL", "MU", "ADI", "MDB", "MU"])
        precondition(expandedWider[0].date == ResearchDate.parse("2026-11-24T15:00:00Z"))
        precondition(expandedWider[1].date == ResearchDate.parse("2026-11-24T21:30:00Z"))
        precondition(expandedWider[4].date == ResearchDate.parse("2026-12-01T22:00:00Z"))
        let mdb = IssuerCalendarReceipt.mongoDB
        let mdbMismatched = SECListing(symbol: mdb.symbol, name: mdb.name, cik: mdb.cik, exchange: "NYSE")
        let confirmedMDB = IssuerCalendarReceipt.Source(symbol: "MDB", sourceUrl: IssuerCalendarReceipt.sourcesBySymbol["MDB"]!,
                                                       status: .checked, checkedAt: "2026-11-23T14:59:00Z")
        let unavailableMDB = IssuerCalendarReceipt.Source(symbol: "MDB", sourceUrl: confirmedMDB.sourceUrl,
                                                         status: .unavailable, checkedAt: nil)
        let changedDate = "2026-12-02T22:00:00Z"
        let changedMDB = IssuerCalendarReceipt.Event(id: "mdb-fy2027-q3-call", symbol: "MDB", kind: .earningsCall,
            startsAt: changedDate, periodEnd: nil, fiscalPeriod: "Fiscal 2027 · Q3",
            sourceUrl: URL(string: "https://investors.mongodb.com/events/event-details/mongodbs-q3-fy27-earnings-call")!, name: nil)
        let refreshedMDB = IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1", sources: [confirmedMDB], events: [changedMDB])
        try refreshedMDB.validate(requested: ["MDB"], now: now)
        let widerMDB = EarningsCalendarEvent.widerSchedule(refreshedMDB, now: now, for: [mdb])
        precondition(widerMDB.count == 1 && widerMDB[0].id == expandedWider[4].id)
        precondition(widerMDB[0].date == ResearchDate.parse(changedDate) && widerMDB[0].exactListing?.id == mdb.id)
        precondition(widerMDB[0].scheduleIsCurrent && widerMDB[0].includedScheduleDay == nil)
        precondition(!EarningsCalendarEvent.widerSchedule(refreshedMDB, now: now, for: [mdb], refreshFailed: true)[0].scheduleIsCurrent)
        precondition(EarningsCalendarEvent.widerSchedule(refreshedMDB, now: now, for: [mdbMismatched]).isEmpty)
        let checkedEmpty = IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1", sources: [confirmedMDB], events: [])
        precondition(EarningsCalendarEvent.widerSchedule(checkedEmpty, now: now, for: [mdb]).isEmpty)
        let unavailable = IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1", sources: [unavailableMDB], events: [])
        let bundledMDB = EarningsCalendarEvent.widerSchedule(unavailable, now: now, for: [mdb])
        precondition(bundledMDB.count == 1 && bundledMDB[0].date == expandedWider[4].date && !bundledMDB[0].scheduleIsCurrent)
        let analog = IssuerCalendarReceipt.analog
        let analogSource = IssuerCalendarReceipt.Source(symbol: "ADI", sourceUrl: IssuerCalendarReceipt.sourcesBySymbol["ADI"]!,
                                                        status: .checked, checkedAt: "2026-11-23T14:59:00Z")
        let analogEvent = IssuerCalendarReceipt.Event(id: "adi-event-30961", symbol: "ADI", kind: .investorEvent,
            startsAt: "2026-12-01T20:35:00Z", periodEnd: nil, fiscalPeriod: nil,
            sourceUrl: URL(string: "https://investor.analog.com/events/event-details/ubs-global-technology-and-ai-conference")!,
            name: "UBS Global Technology and AI Conference")
        let refreshedAnalog = IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1", sources: [analogSource], events: [analogEvent])
        try refreshedAnalog.validate(requested: ["ADI"], now: now)
        let widerAnalog = EarningsCalendarEvent.widerSchedule(refreshedAnalog, now: now, for: [analog])
        precondition(widerAnalog.count == 1 && widerAnalog[0].id == expandedWider[3].id && widerAnalog[0].kind == .investorEvent)
        precondition(widerAnalog[0].exactListing?.id == analog.id && widerAnalog[0].scheduleIsCurrent)
        precondition(EarningsCalendarEvent.widerSchedule(nil, now: now, for: [analog]).count == 2)
        let autodesk = IssuerCalendarReceipt.autodesk
        let calendarReadTime = ResearchDate.parse("2026-11-25T14:20:00Z")!
        precondition(EarningsCalendarEvent.widerIncludedSchedule(now: now, for: [autodesk]).isEmpty)
        let includedAutodesk = EarningsCalendarEvent.widerIncludedSchedule(now: calendarReadTime, for: [autodesk])
        precondition(includedAutodesk.map(\.id) == ["adsk-event-36291", "adsk-event-36296"])
        precondition(includedAutodesk.allSatisfy { $0.kind == .investorEvent && $0.includedScheduleDay == "2026-11-25" })
        precondition(includedAutodesk[0].date == ResearchDate.parse("2026-12-01T17:15:00Z"))
        precondition(includedAutodesk[1].date == ResearchDate.parse("2026-12-09T21:25:00Z"))
        let autodeskSource = IssuerCalendarReceipt.Source(symbol: "ADSK", sourceUrl: IssuerCalendarReceipt.sourcesBySymbol["ADSK"]!,
            status: .checked, checkedAt: "2026-11-25T14:15:00Z")
        let revisedAutodesk = IssuerCalendarReceipt.Event(id: includedAutodesk[0].id, symbol: "ADSK", kind: .investorEvent,
            startsAt: "2026-12-01T17:30:00Z", periodEnd: nil, fiscalPeriod: nil, sourceUrl: includedAutodesk[0].source!, name: includedAutodesk[0].name)
        let autodeskReceipt = IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1", sources: [autodeskSource], events: [revisedAutodesk])
        try autodeskReceipt.validate(requested: ["ADSK"], now: calendarReadTime)
        let currentAutodesk = EarningsCalendarEvent.widerSchedule(autodeskReceipt, now: calendarReadTime, for: [autodesk])
        precondition(currentAutodesk.count == 1 && currentAutodesk[0].id == includedAutodesk[0].id && currentAutodesk[0].scheduleIsCurrent)
        precondition(currentAutodesk[0].date == ResearchDate.parse(revisedAutodesk.startsAt) && currentAutodesk[0].exactListing?.id == autodesk.id)
        let otherVenue = SECListing(symbol: autodesk.symbol, name: autodesk.name, cik: autodesk.cik, exchange: "NYSE")
        precondition(EarningsCalendarEvent.widerSchedule(autodeskReceipt, now: calendarReadTime, for: [otherVenue]).isEmpty)
        let invalidAutodesk = IssuerCalendarReceipt.Event(id: revisedAutodesk.id, symbol: "ADSK", kind: .investorEvent,
            startsAt: revisedAutodesk.startsAt, periodEnd: nil, fiscalPeriod: nil, sourceUrl: analogEvent.sourceUrl, name: revisedAutodesk.name)
        let invalidAutodeskReceipt = IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1", sources: [autodeskSource], events: [invalidAutodesk])
        do {
            try invalidAutodeskReceipt.validate(requested: ["ADSK"], now: calendarReadTime)
            preconditionFailure("An Autodesk event linked to another issuer’s event page")
        } catch OwnerResearchError.invalidResponse { }
        try checkMicrosoftSchedule(records: records)
        let dell = expandedWider[1].exactListing!
        precondition(EarningsCalendarEvent.widerIncludedSchedule(now: now, for: [dell]).map(\.id) == [expandedWider[1].id])
        precondition(EarningsCalendarEvent.widerIncludedSchedule(now: expandedWider[1].date.addingTimeInterval(1), for: [dell]).isEmpty)
        try checkFiledResults()
        let exact = EarningsCalendarEvent.micron
        let wrong = SECListing(symbol: exact.symbol, name: exact.name, cik: exact.cik, exchange: "NYSE")
        let portfolios = [CalendarPortfolio(id: "correct", name: "Exact", symbols: ["MU"], exactListings: [exact]),
                          CalendarPortfolio(id: "other", name: "Other venue", symbols: ["MU"], exactListings: [wrong])]
        let exactScope = EarningsCalendarPortfolioScope.resolve(id: "correct", portfolios: portfolios, directory: records,
                                                                covered: records, sample: false, exactCoverage: [exact])
        let conflictingScope = EarningsCalendarPortfolioScope.resolve(id: "other", portfolios: portfolios, directory: records,
                                                                      covered: records, sample: false, exactCoverage: [exact])
        precondition(exactScope.companies.map(\.cik) == [exact.cik] && exactScope.coverageNote == nil)
        precondition(conflictingScope.companies.isEmpty && conflictingScope.unknown == ["MU"])
        let published = EarningsCalendarEvent.includedSchedule(companies: records, now: now)
        precondition(published.map(\.id) == schedule.map(\.id))
        precondition(published.allSatisfy { !$0.scheduleIsCurrent && $0.includedScheduleDay == "2026-11-23" })
        let tsmSchedule = schedule.filter { $0.symbol == "TSM" }
        precondition(schedule.count == 3 && tsmSchedule.count == 2 && tsmSchedule.allSatisfy { $0.source?.host == "investor.tsmc.com" })
        precondition(tsmSchedule.map(\.periodEnd) == ["2026-11-30", "2026-12-31"])
        let amd = records.first { $0.symbol == "AMD" }!
        let broadcom = records.first { $0.symbol == "AVGO" }!
        let candidate = ResearchCompany(symbol: "AVGO", name: "Another issuer", cik: "0000000001")
        let base = [alphabet, company]
        let expanded = EarningsCalendarEvent.coveredCompanies(priority: base, directory: records)
        precondition(expanded == base + [amd, broadcom, records.first { $0.symbol == "MSFT" }!])
        precondition(EarningsCalendarEvent.coveredCompanies(priority: expanded, directory: records) == expanded)
        precondition(EarningsCalendarEvent.coveredCompanies(priority: base, directory: [candidate]) == base)
        precondition(EarningsCalendarEvent.issuerSchedule(companies: [candidate], now: now).isEmpty)
        let december = EarningsCalendarEvent.inMonth(schedule, month: next, symbol: nil, upcoming: true, calendar: calendar)
        precondition(december.map(\.symbol) == ["AVGO", "TSM"] && december[0].kind == .earningsCall)
        let call = december[0]
        precondition(call.date == ResearchDate.parse("2026-12-09T22:00:00Z"))
        precondition(call.source?.absoluteString == "https://investors.broadcom.com/news-releases/news-release-details/broadcom-inc-announce-fourth-quarter-and-fiscal-year-2026")
        precondition(call.periodEnd == nil && call.fiscalPeriod == "Fourth quarter and fiscal year 2026")
        precondition(EarningsCalendarEvent.inMonth([call], month: next, symbol: "AVGO", upcoming: false, calendar: calendar).isEmpty)
        precondition(EarningsCalendarEvent.issuerSchedule(companies: [broadcom], now: call.date.addingTimeInterval(1)).isEmpty)
        precondition(EarningsCalendarEvent.issuerSchedule(companies: [broadcom], now: .distantPast).first?.id == call.id)
        precondition(EarningsCalendarEvent.examples(companies: [broadcom], today: now, calendar: calendar).allSatisfy { $0.kind != .earningsCall && $0.source == nil })
        precondition(EarningsCalendarEvent.inMonth(schedule, month: next, symbol: "TSM", upcoming: true, calendar: calendar).count == 1)
        precondition(EarningsCalendarEvent.issuerSchedule(companies: [company], now: now).isEmpty)
        let afterDecember = ISO8601DateFormatter().date(from: "2026-12-11T00:00:00Z")!
        precondition(EarningsCalendarEvent.issuerSchedule(companies: records, now: afterDecember).count == 1)
        let issuerFixture: [String: Any] = [
            "schema_version": "issuer-calendar-v1",
            "sources": [
                ["symbol": "TSM", "source_url": IssuerCalendarReceipt.sourcesBySymbol["TSM"]!,
                 "status": "checked", "checked_at": "2026-11-23T14:59:00Z"],
                ["symbol": "AVGO", "source_url": IssuerCalendarReceipt.sourcesBySymbol["AVGO"]!,
                 "status": "stale", "checked_at": "2026-11-23T13:00:00Z"],
                ["symbol": "AMD", "source_url": IssuerCalendarReceipt.sourcesBySymbol["AMD"]!,
                 "status": "checked", "checked_at": "2026-11-23T14:59:00Z"],
            ],
            "events": [
                ["id": "tsm-sales-2026-11-30", "symbol": "TSM", "kind": "monthly_sales",
                 "starts_at": "2026-12-11T05:30:00Z", "period_end": "2026-11-30",
                 "source_url": IssuerCalendarReceipt.sourcesBySymbol["TSM"]!],
                ["id": "avgo-fy2026-q4-call", "symbol": "AVGO", "kind": "earnings_call",
                 "starts_at": "2026-12-09T22:00:00Z", "fiscal_period": "Fiscal 2026 · Q4",
                 "source_url": "https://investors.broadcom.com/events/event-details/verified-fixture"],
            ],
        ]
        let receipt = try ResearchJSON.decoder.decode(IssuerCalendarReceipt.self, from: JSONSerialization.data(withJSONObject: issuerFixture))
        try receipt.validate(requested: ["TSM", "AVGO", "AMD"], now: now)
        let loaded = EarningsCalendarEvent.refreshedSchedule(receipt, companies: records, now: now)
        precondition(loaded.count == 2 && loaded.first?.id == tsmSchedule.first?.id)
        precondition(loaded.first?.date == ResearchDate.parse("2026-12-11T05:30:00Z"))
        precondition(ReportingReminder.eligibility(loaded[0], sample: false, now: now) == .eligible)
        precondition(ReportingReminder.eligibility(loaded[1], sample: false, now: now) == .unverified)
        precondition(ReportingReminder.eligibility(loaded[0], sample: false, now: now.addingTimeInterval(1_860)) == .unverified)
        precondition(EarningsCalendarEvent.refreshedSchedule(receipt, companies: [candidate], now: now).isEmpty)
        precondition(EarningsCalendarEvent.refreshedSchedule(receipt, companies: records, now: now, refreshFailed: true).allSatisfy { !$0.scheduleIsCurrent })
        let tsmCompany = records.first { $0.symbol == "TSM" }!
        precondition(EarningsCalendarEvent.monthlyPeriod(reminderID: loaded[0].id, company: tsmCompany) == "2026-11-30")
        precondition(EarningsCalendarEvent.monthlyPeriod(reminderID: "tsm-sales-2027-01-31", company: tsmCompany) == "2027-01-31")
        precondition(EarningsCalendarEvent.monthlyPeriod(reminderID: "tsm-sales-2027-01-31", company: candidate) == nil)

        let nvidia = ResearchCompany.initial.first { $0.symbol == "NVDA" }!
        let investorURL = "https://investor.nvidia.com/events-and-presentations/events-and-presentations/event-details/2026/UBS-Global-Technology-and-AI-Conference-2026-v2uBKdJHGN/default.aspx"
        let investorName = "UBS Global Technology and AI Conference"
        let investorFixture = [
            "schema_version": "issuer-calendar-v1",
            "sources": [["symbol": "NVDA", "source_url": IssuerCalendarReceipt.sourcesBySymbol["NVDA"]!,
                         "status": "checked", "checked_at": "2026-11-23T14:59:00Z"]],
            "events": [["id": "nvda-event-239f3fd1-824f-464c-98ce-28abb4fe09ae", "symbol": "NVDA", "kind": "investor_event",
                        "starts_at": "2026-12-01T14:35:00Z", "name": investorName, "source_url": investorURL]],
        ] as [String: Any]
        let investorData = try JSONSerialization.data(withJSONObject: investorFixture)
        let investorReceipt = try ResearchJSON.decoder.decode(IssuerCalendarReceipt.self, from: investorData)
        try investorReceipt.validate(requested: ["NVDA"], now: now)
        let event = EarningsCalendarEvent.refreshedSchedule(investorReceipt, companies: [nvidia], now: now).first
        precondition(event?.kind == .investorEvent && event?.title == investorName && event?.source?.absoluteString == investorURL)
        precondition(event.map { ReportingReminder.eligibility($0, sample: false, now: now) } == .eligible)
        let wrongNvidia = ResearchCompany(symbol: "NVDA", name: "Different issuer", cik: "0001652044")
        precondition(EarningsCalendarEvent.refreshedSchedule(investorReceipt, companies: [wrongNvidia], now: now).isEmpty)

        let accession = "0000320193-26-000001"
        let identity = "sec:\(company.cik):\(accession)"
        let url = "https://www.sec.gov/Archives/edgar/data/320193/000032019326000001/report.htm"
        let timestamp = "2026-11-19T20:30:00Z"
        let data: [String: Any] = [
            "schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": timestamp,
            "issuers": [["cik": company.cik, "symbols": [company.symbol], "state": "quiet", "checked_at": timestamp]],
            "items": [
                ["symbol": company.symbol, "event_id": identity, "form": "8-K", "published_at": timestamp,
                 "source_url": url, "status": "filing_available", "notice_kind": "earnings_release"],
                ["symbol": company.symbol, "event_id": "sec:\(company.cik):0000320193-26-000002", "form": "8-K",
                 "published_at": timestamp, "source_url": url.replacingOccurrences(of: "000032019326000001", with: "000032019326000002"),
                 "status": "filing_available", "notice_kind": "acquisition_or_disposition"],
            ],
        ]
        let watch = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: data))
        try watch.validate(companies: records, now: now)
        let releases = EarningsCalendarEvent.releases(watch, companies: [company], now: now)
        precondition(releases.count == 1 && releases[0].id == identity && releases[0].kind == .release)
        precondition(releases[0].source?.absoluteString == url)
        precondition(EarningsCalendarEvent.releases(watch, companies: records.filter { $0 != company }, now: now).isEmpty)

        func verifiedCopy(amount: String = "14300", cover: String = "report.htm", sequence: String = "000001",
                          publication: String = timestamp, end: String = "2026-09-26", prior: String = "2025-09-27") throws -> OwnerFilingWatch.Item {
            let accession = "0000320193-26-\(sequence)"
            let folder = "https://www.sec.gov/Archives/edgar/data/320193/\(accession.replacingOccurrences(of: "-", with: ""))/"
            let copy: [String: Any] = ["symbol": company.symbol, "event_id": "sec:\(company.cik):\(accession)", "form": "8-K", "published_at": publication,
                "source_url": folder + cover, "status": "filing_available", "notice_kind": "earnings_release",
                "reported_revenue": ["schema_version": "sec-earnings-revenue-v1", "exhibit_url": folder + "original.htm", "currency": "USD",
                    "source_sha256": String(repeating: "a", count: 64), "retrieved_at": "2026-11-19T21:00:00Z",
                    "current": ["period_end": end, "amount_millions": amount],
                    "prior": ["period_end": prior, "amount_millions": "10000"]]]
            return try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: copy))
        }
        let bundledRelease = try verifiedCopy()
        let completed = EarningsCalendarEvent.releases(watch, bundled: [bundledRelease], companies: [company], now: now)
        precondition(completed.count == 1 && completed[0].includedReport && completed[0].id == identity)
        precondition(completed[0].result?.revenue?.current.amountMillions == 14_300 && completed[0].result?.exhibit.lastPathComponent == "original.htm")
        let checked = EarningsCalendarEvent.releases(watch, archived: [bundledRelease], bundled: [bundledRelease], companies: [company], now: now)
        precondition(checked.count == 1 && !checked[0].includedReport && checked[0].result == completed[0].result)
        for conflict in [try verifiedCopy(amount: "14500"), try verifiedCopy(cover: "other.htm")] {
            let disputed = EarningsCalendarEvent.releases(watch, archived: [conflict], bundled: [bundledRelease], companies: [company], now: now)
            precondition(disputed.count == 1 && disputed[0].result == nil && disputed[0].resultWithheld && !disputed[0].includedReport)
        }
        let updatedPublication = try verifiedCopy(amount: "17200", sequence: "000022", publication: "2026-11-19T20:45:00Z")
        let previousQuarters = try [
            ("000031", "2026-06-27", "2025-06-28"), ("000032", "2026-03-28", "2025-03-29"),
            ("000033", "2025-12-27", "2024-12-28"), ("000034", "2025-09-27", "2024-09-28"),
        ].map { try verifiedCopy(sequence: $0.0, end: $0.1, prior: $0.2) }
        let history = [bundledRelease, updatedPublication] + previousQuarters
        let recent = IssuerEarningsRelease.recent(for: company, history: nil, watch: nil, now: now, listedArchive: history)
        precondition(recent.count == 4 && recent.first?.id == updatedPublication.eventId && !recent.contains { $0.id == identity })
        let original = IssuerEarningsRelease.recent(for: company, history: nil, watch: nil, now: now, listedArchive: history, openingReleaseID: identity)
        precondition(original.first?.id == identity && original.first?.revenue.current.amountMillions == 14_300)
        let openingReceipt = try verifiedCopy(amount: "14500")
        let opened = IssuerEarningsRelease.recent(for: company, history: nil, watch: nil, now: now, listedArchive: history,
                                                openingReleaseID: identity, openingReceipt: openingReceipt)
        precondition(opened.first?.id == identity && opened.first?.revenue.current.amountMillions == 14_500)
        let mismatched = IssuerEarningsRelease.recent(for: company, history: nil, watch: nil, now: now, listedArchive: history,
                                                    openingReleaseID: identity, openingReceipt: updatedPublication)
        precondition(mismatched.first?.id == identity && mismatched.first?.revenue.current.amountMillions == 14_300)
        let olderID = previousQuarters[3].eventId
        let older = IssuerEarningsRelease.recent(for: company, history: nil, watch: nil, now: now, listedArchive: history, openingReleaseID: olderID)
        precondition(older.count == 5 && older.last?.id == olderID)

        let amdIdentity = "sec:\(amd.cik):0000002488-26-000002"
        let amdURL = "https://www.sec.gov/Archives/edgar/data/2488/000000248826000002/results.htm"
        let amdReceipt: [String: Any] = ["schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": timestamp,
                                         "issuers": [["cik": amd.cik, "symbols": [amd.symbol], "state": "policy_unavailable", "checked_at": timestamp]],
                                         "items": [["symbol": amd.symbol, "event_id": amdIdentity, "form": "8-K", "published_at": timestamp,
                                                    "source_url": amdURL, "status": "filing_available", "notice_kind": "earnings_release"]]]
        let amdWatch = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: amdReceipt))
        try amdWatch.validate(companies: records, now: now)
        let amdReleases = EarningsCalendarEvent.releases(amdWatch, companies: expanded, now: now)
        precondition(amdReleases.count == 1 && amdReleases[0].id == amdIdentity && amdReleases[0].source?.absoluteString == amdURL)
        precondition(EarningsCalendarEvent.inMonth(amdReleases, month: now, symbol: "AMD", upcoming: false, calendar: calendar).count == 1)
        precondition(EarningsCalendarEvent.inMonth(amdReleases, month: now, symbol: "AVGO", upcoming: false, calendar: calendar).isEmpty)

        let duplicate = EarningsCalendarEvent(id: identity, symbol: "AAPL", date: now, kind: .filing, periodEnd: nil, source: nil)
        let combined = EarningsCalendarEvent.merge(releases: releases, filings: [duplicate])
        precondition(combined.count == 1 && combined.first?.kind == .release)

        let tsm = records.first { $0.symbol == "TSM" }!
        let salesDate = "2026-11-10T15:00:00Z"
        let salesURL = "https://www.sec.gov/Archives/edgar/data/1046179/000104617926000042/tsm-revenue20261110.htm"
        let monthlyItem: [String: Any] = ["symbol": tsm.symbol, "event_id": "sec:\(tsm.cik):0001046179-26-000042",
                                          "form": "6-K", "published_at": salesDate, "source_url": salesURL,
                                          "status": "filing_available", "reported_monthly_revenue": [
                                              "schema_version": "sec-tsm-monthly-revenue-v1", "currency": "TWD",
                                              "source_sha256": String(repeating: "a", count: 64), "retrieved_at": "2026-11-10T15:05:00Z",
                                              "current": ["period_end": "2026-10-31", "amount_thousands": "130000"],
                                              "prior": ["period_end": "2025-10-31", "amount_thousands": "100000"]
                                          ]]
        let tsmReceipt: [String: Any] = ["schema_version": "owner-filing-watch-v1", "status": "active", "last_checked_at": salesDate,
                                         "issuers": [["cik": tsm.cik, "symbols": [tsm.symbol], "state": "quiet", "checked_at": salesDate]],
                                         "items": [monthlyItem], "tsm_monthly_revenue": monthlyItem]
        let verifiedTSM = try ResearchJSON.decoder.decode(OwnerFilingWatch.self, from: JSONSerialization.data(withJSONObject: tsmReceipt))
        try verifiedTSM.validate(companies: records, now: now)
        let results = EarningsCalendarEvent.monthlyResults(verifiedTSM, companies: records, now: now)
        precondition(results.count == 1 && results[0].kind == .monthlyResults)
        precondition(results[0].periodEnd == "2026-10-31" && results[0].source?.absoluteString == salesURL)
        precondition(results[0].monthlyReport?.currentTWD == 130_000_000)
        precondition(EarningsCalendarEvent.inMonth(results, month: now, symbol: tsm.symbol, upcoming: false, calendar: calendar).count == 1)
        precondition(EarningsCalendarEvent.monthlyResults(verifiedTSM, companies: [company], now: now).isEmpty)
        try portfolioChecks()
        print("Earnings calendar passed coverage, attribution, filtering, navigation dates, duplicate handling and named portfolio scopes.")
    }

    /// CLAUDE-72: a named portfolio scope. Authored books and directory entries only; no user positions.
    static func portfolioChecks() throws {
        let now = ISO8601DateFormatter().date(from: "2026-11-23T15:00:00Z")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let directory = ResearchCompany.initial
        func listing(_ symbol: String) -> ResearchCompany { directory.first { $0.symbol == symbol }! }
        let tsm = listing("TSM"), goog = listing("GOOG"), googl = listing("GOOGL"), aapl = listing("AAPL")
        let priority = ["NVDA", "TSM", "AAPL", "GOOG"].map(listing)
        let covered = EarningsCalendarEvent.coveredCompanies(priority: priority, directory: directory)
        precondition(!covered.contains(googl), "only one Alphabet class is in calendar coverage")

        // The persisted identity: a prefix no ticker has; All, Following and tickers keep their meaning.
        var page = EarningsCalendarPage(filter: EarningsCalendarPage.portfolioFilter("book-1"), month: now, upcoming: true)
        precondition(page.portfolioID == "book-1" && page.companies(covered: covered, following: covered).isEmpty, "never read as a ticker")
        let restored = try JSONDecoder().decode(EarningsCalendarPage.self, from: JSONEncoder().encode(page))
        precondition(restored.portfolioID == "book-1")
        for legacy in ["all", "following", "TSM", "BRK.B", "portfolio:"] {
            page.filter = legacy
            precondition(page.portfolioID == nil, "\(legacy) keeps its meaning")
        }
        page.filter = "TSM"
        precondition(page.companies(covered: covered, following: []) == [tsm])
        page.filter = "all"
        precondition(page.companies(covered: covered, following: []) == covered)

        // Exact directory binding, issuer coverage, share classes, uncovered and unknown holdings.
        let core = CalendarPortfolio(id: "book-1", name: "Core", symbols: ["GOOGL", "TSM", "COST", "VOO", "tsm", "TSM"])
        let empty = CalendarPortfolio(id: "book-2", name: "Ideas", symbols: [])
        let outside = CalendarPortfolio(id: "book-3", name: "Index", symbols: ["VOO", "SPY"])
        let books = [core, empty, outside]
        let scope = EarningsCalendarPortfolioScope.resolve(id: "book-1", portfolios: books, directory: directory, covered: covered, sample: false)
        precondition(scope.state == .ready(name: "Core"))
        precondition(scope.companies == covered.filter { $0 == tsm || $0 == goog }, "a GOOGL holding finds the covered Alphabet issuer")
        let costCovered = covered.contains { $0.symbol == "COST" }
        let expectedUncovered: [String] = costCovered ? [] : ["COST"]
        precondition(scope.uncovered == expectedUncovered && scope.unknown == ["VOO", "tsm"])
        let outsideList = (expectedUncovered + ["VOO", "tsm"]).sorted().joined(separator: ", ")
        precondition(scope.coverageNote == "Without calendar coverage: " + outsideList + ".")
        precondition(scope.emptyMessage == nil)

        // One event per issuer filing, even when both share classes are in scope.
        let both = EarningsCalendarPortfolioScope.resolve(id: "x", portfolios: [CalendarPortfolio(id: "x", name: "Alphabet", symbols: ["GOOG", "GOOGL"])],
                                                           directory: directory, covered: covered + [googl], sample: false)
        precondition(Set(both.companies.map(\.symbol)) == ["GOOG", "GOOGL"])
        let filing = "sec:\(goog.cik):0001652044-26-000010"
        let events = [EarningsCalendarEvent(id: filing, symbol: "GOOG", date: now, kind: .filing, periodEnd: "2026-09-30", source: nil),
                      EarningsCalendarEvent(id: filing, symbol: "GOOGL", date: now, kind: .filing, periodEnd: "2026-09-30", source: nil),
                      EarningsCalendarEvent(id: "sec:\(aapl.cik):0000320193-26-000010", symbol: "AAPL", date: now, kind: .filing, periodEnd: nil, source: nil)]
        let scoped = EarningsCalendarPortfolioScope.scoped(events, to: both.companies)
        precondition(scoped.map(\.id) == [filing], "share-class events deduplicated per filing; unheld issuers excluded")

        // Confirmed upcoming dates and identities come from the existing schedule, unchanged.
        let schedule = EarningsCalendarEvent.issuerSchedule(companies: covered, now: now)
        let upcomingTSM = EarningsCalendarPortfolioScope.scoped(schedule, to: scope.companies)
        precondition(!upcomingTSM.isEmpty && upcomingTSM.allSatisfy { $0.symbol == "TSM" && $0.source?.host == "investor.tsmc.com" })
        precondition(upcomingTSM.map(\.id) == schedule.filter { $0.symbol == "TSM" }.map(\.id), "same event identities as the All scope")
        let inMonth = EarningsCalendarEvent.inMonth(upcomingTSM, month: ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z")!, symbol: nil,
                                                    upcoming: true, calendar: calendar)
        precondition(inMonth.count == 1)

        // Explicit states that never widen.
        let none = EarningsCalendarPortfolioScope.resolve(id: "book-2", portfolios: books, directory: directory, covered: covered, sample: false)
        precondition(none.state == .empty(name: "Ideas") && none.companies.isEmpty && none.emptyMessage == "Ideas has no holdings yet.")
        let index = EarningsCalendarPortfolioScope.resolve(id: "book-3", portfolios: books, directory: directory, covered: covered, sample: false)
        precondition(index.companies.isEmpty && index.emptyMessage == "None of Index's holdings have calendar coverage." && index.unknown == ["SPY", "VOO"])
        let removed = EarningsCalendarPortfolioScope.resolve(id: "gone", portfolios: books, directory: directory, covered: covered, sample: false)
        precondition(removed.state == .missing && removed.companies.isEmpty && removed.emptyMessage?.contains("no longer saved") == true)
        let unreadable = EarningsCalendarPortfolioScope.resolve(id: "book-1", portfolios: nil, directory: directory, covered: covered, sample: false)
        precondition(unreadable.state == .unreadable && unreadable.companies.isEmpty && unreadable.emptyMessage != nil)
        let loading = EarningsCalendarPortfolioScope.resolve(id: "book-1", portfolios: [], loading: true, directory: directory, covered: covered, sample: false)
        precondition(loading.state == .loading && loading.companies.isEmpty && loading.emptyMessage == nil)
        // Renamed: the id still binds, with the new name.
        let renamed = EarningsCalendarPortfolioScope.resolve(id: "book-1", portfolios: [CalendarPortfolio(id: "book-1", name: "Long term", symbols: core.symbols)],
                                                             directory: directory, covered: covered, sample: false)
        precondition(renamed.state == .ready(name: "Long term") && renamed.companies == scope.companies)
        // Sample mode never uses private holdings, whatever is saved.
        let sample = EarningsCalendarPortfolioScope.resolve(id: "book-1", portfolios: books, directory: directory, covered: covered, sample: true)
        precondition(sample.state == .sample && sample.companies.isEmpty && sample.emptyMessage?.contains("sample") == true)
        // A ticker listed twice in the directory is ambiguous, not guessed.
        let doubled = directory + [ResearchCompany(symbol: "TSM", name: "Impostor", cik: "0000000001")]
        let ambiguous = EarningsCalendarPortfolioScope.resolve(id: "book-1", portfolios: books, directory: doubled, covered: covered, sample: false)
        precondition(!ambiguous.companies.contains(tsm) && ambiguous.unknown.contains("TSM"))
    }

    private static func checkMicrosoftSchedule(records: [ResearchCompany]) throws {
        let microsoft = IssuerCalendarReceipt.microsoft
        let now = ResearchDate.parse("2026-11-25T16:00:00Z")!
        let watched = EarningsCalendarEvent.followedScheduleCompanies([], exactListings: [microsoft])
        precondition(watched.count == 1 && watched[0].cik == microsoft.cik)
        precondition(EarningsCalendarEvent.followedScheduleCompanies(watched, exactListings: [microsoft]) == watched)
        let wrong = SECListing(symbol: microsoft.symbol, name: microsoft.name, cik: "0000001001", exchange: microsoft.exchange)
        precondition(EarningsCalendarEvent.followedScheduleCompanies([], exactListings: [wrong]).isEmpty)
        let bundled = EarningsCalendarEvent.includedSchedule(companies: watched, now: now)
        precondition(bundled.count == 1 && bundled[0].date == ResearchDate.parse("2026-12-08T16:30:00Z"))
        precondition(!bundled[0].scheduleIsCurrent && bundled[0].includedScheduleDay == "2026-11-25")
        let source = IssuerCalendarReceipt.Source(symbol: "MSFT", sourceUrl: IssuerCalendarReceipt.sourcesBySymbol["MSFT"]!,
            status: .checked, checkedAt: "2026-11-25T15:59:00Z")
        let event = IssuerCalendarReceipt.Event(id: bundled[0].id, symbol: "MSFT", kind: .investorEvent,
            startsAt: "2026-12-08T17:30:00Z", periodEnd: nil, fiscalPeriod: nil, sourceUrl: bundled[0].source!, name: bundled[0].name)
        let receipt = IssuerCalendarReceipt(schemaVersion: "issuer-calendar-v1", sources: [source], events: [event])
        try receipt.validate(requested: ["MSFT"], now: now)
        let refreshed = EarningsCalendarEvent.refreshedSchedule(receipt, companies: watched, now: now)
        precondition(refreshed.count == 1 && refreshed[0].id == bundled[0].id && refreshed[0].scheduleIsCurrent)
        precondition(refreshed[0].date == ResearchDate.parse(event.startsAt))
        let relisted = CalendarPortfolio(id: "old", name: "Other issuer", symbols: ["MSFT"], exactListings: [wrong])
        let scope = EarningsCalendarPortfolioScope.resolve(id: "old", portfolios: [relisted], directory: records, covered: watched, sample: false)
        precondition(scope.companies.isEmpty && scope.unknown == ["MSFT"])
        let first = CalendarPortfolio(id: "a", name: "Manual A", symbols: ["MSFT"], exactListings: [microsoft])
        let second = CalendarPortfolio(id: "b", name: "Manual B", symbols: ["MSFT", "TSM"])
        let manual = EarningsCalendarManualScope(name: "All portfolios", portfolios: [first, second, relisted])
        let combined = manual.resolve(directory: records, covered: watched, exactCoverage: [], sample: false)
        precondition(combined.state == .ready(name: "All portfolios") && combined.companies == watched)
        precondition(combined.uncovered == ["TSM"] && combined.unknown == ["MSFT"])
        precondition(manual.resolve(directory: records, covered: watched, exactCoverage: [], sample: true).state == .sample)
        let data = try Data(contentsOf: URL(fileURLWithPath: "App/IncludedFinancials/MSFT.json"))
        let archiveNow = ResearchDate.parse("2026-11-26T00:00:00Z")!
        let history = IncludedFinancialHistory.validatedHistory(for: watched[0], data: data, now: archiveNow)
        let releases = IssuerEarningsRelease.recent(for: watched[0], history: history, watch: nil, now: archiveNow)
        precondition(releases.count == 4 && releases.first?.revenue.current.amountMillions == 92_279)
        precondition(releases.first?.revenue.prior.amountMillions == 77_673 && releases.first?.eps?.current.amount == Decimal(string: "4.92"))
        precondition(releases[1].revenue.current.amountMillions == 90_007 && releases[1].revenue.current.periodEnd == "2026-06-30")
        let periods = IssuerEarningsPeriod.forCompany(watched[0])
        for release in releases {
            let source = periods.first(where: { $0.matches(release) })?.documents.first
            precondition(source?.url.host == "www.microsoft.com" && source?.title == "Call transcript and webcast")
        }
        let latest = releases[0]
        let next = MicrosoftPublishedOutlook.next(for: latest)
        precondition(next?.target.revenueMillions == 96_000...97_100 && next?.currency == "USD")
        precondition(next?.exhibit.path.hasSuffix("earnings-fy-2027-q1") == true)
        let earlier = MicrosoftPublishedOutlook.comparison(for: latest, history: history)
        precondition(earlier?.comparison.forecastMillions == 89_850...90_950 && earlier?.comparison.differenceFromRange == 1_329)
        precondition(earlier?.filing.path.contains("000119312526436133") == true)
        precondition(earlier?.comparison.exhibit.path.hasSuffix("earnings-fy-2026-q4") == true)
        precondition(earlier?.comparison.eps == nil && MicrosoftPublishedOutlook.comparison(for: latest, history: nil) == nil)
        precondition(MicrosoftPublishedOutlook.comparison(for: releases[2], history: history)?.comparison.differenceFromRange == 1_136)
        precondition(MicrosoftPublishedOutlook.comparison(for: releases[1], history: history) == nil)
    }

    private static func checkFiledResults() throws {
        let root = URL(fileURLWithPath: "App/IncludedFinancials", isDirectory: true)
        let data = try Data(contentsOf: root.appendingPathComponent("Listed-histories.json"))
        let histories = IncludedListedFinancialHistory.decode(data)
        let screens = try ResearchJSON.decoder.decode([ReportedStockScreenReceipt].self,
            from: Data(contentsOf: root.appendingPathComponent("Stock-screens.json")))
        let now = ResearchDate.parse("2026-11-24T18:00:00Z")!
        let crowdStrike = histories["0001535527:CRWD:Nasdaq"]!
        let soFi = histories["0001818874:SOFI:Nasdaq"]!
        let iren = histories["0001878848:IREN:Nasdaq"]!
        let spotify = histories["0001639920:SPOT:NYSE"]!
        func growth(_ company: SECListingDetailReceipt, _ period: ReportedScreenPeriod) -> ReportedStockScreenReceipt.Result? {
            screens.first { $0.period == period && $0.metric == .revenueGrowth && $0.criteria == nil }?
                .results.first { $0.listing.id == company.listing.id }
        }
        let spotifyQuarter = EarningsCalendarEvent.latestFiledResult(spotify, now: now) { _ in nil }!
        precondition(spotifyQuarter.periodEnd == "2026-09-30" && spotifyQuarter.source?.absoluteString
                     == "https://www.sec.gov/Archives/edgar/data/1639920/000162828026066889/spot-20260930x6xk.htm")
        precondition(spotifyQuarter.filedFigures?.currency == "EUR" && spotifyQuarter.filedFigures?.basis == "IFRS"
                     && spotifyQuarter.filedFigures?.revenue == 4_969_000_000 && spotifyQuarter.filedFigures?.dilutedEPS == Decimal(string: "2.48"))
        precondition(spotifyQuarter.filedFigures?.changePercent.map { 16 < $0 && $0 < 17 } == true)
        let asml = histories[SECListingDetailReceipt.asmlListingID]!
        let asmlQuarter = EarningsCalendarEvent.latestFiledResult(asml, now: now) { _ in nil }!
        precondition(asmlQuarter.periodEnd == "2026-09-27" && asmlQuarter.source?.absoluteString
                     == "https://www.sec.gov/Archives/edgar/data/937966/000162828026065813/financial_statementsxusx.htm")
        precondition(asmlQuarter.filedFigures?.currency == "EUR" && asmlQuarter.filedFigures?.basis == "US GAAP"
                     && asmlQuarter.filedFigures?.revenue == 11_662_000_000 && asmlQuarter.filedFigures?.dilutedEPS == Decimal(string: "12.93"))
        precondition(asmlQuarter.filedFigures?.changePercent.map { 55 < $0 && $0 < 56 } == true)
        let result = EarningsCalendarEvent.latestFiledResult(crowdStrike, now: now) { growth(crowdStrike, $0) }!
        precondition(result.kind == .filing && result.periodEnd == "2026-10-31" && result.filedFigures?.filedAt == "2026-11-23")
        precondition(result.exactListing == crowdStrike.listing && result.includedReport && result.result == nil)
        precondition(result.source?.absoluteString == "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000038/crwd-20261031.htm")
        precondition(result.filedFigures?.revenue == 1_583_419_000 && result.filedFigures?.dilutedEPS == Decimal(string: "0.02"))
        precondition(result.filedFigures?.changePercent == Decimal(string: "28.290597"))
        precondition(result.filedFigures?.summary(locale: Locale(identifier: "en_US")) == "Revenue USD 1.58B · +28.3% YoY · US GAAP diluted EPS 0.02 USD")
        let unmatched = EarningsCalendarEvent.latestFiledResult(crowdStrike, now: now) { growth(soFi, $0) }
        precondition(unmatched?.filedFigures?.changePercent == nil && unmatched?.source == result.source)
        let netRevenue = EarningsCalendarEvent.latestFiledResult(soFi, now: now) { growth(soFi, $0) }
        precondition(netRevenue?.filedFigures?.label == "Net revenue" && netRevenue?.filedFigures?.revenue == 1_385_099_000)
        let loss = EarningsCalendarEvent.latestFiledResult(iren, now: now) { growth(iren, $0) }
        precondition(loss?.filedFigures?.changePercent == -5 && loss?.filedFigures?.dilutedEPS == Decimal(string: "-0.66"))
        let lossDetails = loss?.filedFigures?.detailParts(locale: Locale(identifier: "en_US"))
        precondition(lossDetails?.compactMap(\.percent) == [-5] && lossDetails?.first?.figure == "-5.0%")
        let available = [result, netRevenue!, loss!]
        let calendar = Calendar.current
        let days = EarningsCalendarEvent.reportDays(available, calendar: calendar)
        precondition(days.count == 2 && days[0] > days[1])
        precondition(EarningsCalendarEvent.onReportDay(days[0], in: available, calendar: calendar).map(\.symbol) == ["CRWD"])
        precondition(EarningsCalendarEvent.onReportDay(days[1], in: available, calendar: calendar).map(\.symbol) == ["SOFI", "IREN"])
        precondition(EarningsCalendarEvent.onReportDay(.distantPast, in: available, calendar: calendar).count == 3)
        let dayGroups = EarningsCalendarEvent.dayGroups(available, calendar: calendar)
        precondition(dayGroups.map(\.day) == days)
        precondition(dayGroups.map { $0.events.map(\.symbol) } == [["CRWD"], ["SOFI", "IREN"]])
        let previous = EarningsCalendarEvent.latestFiledResult(crowdStrike, endingOn: "2026-07-31", now: now) { growth(crowdStrike, $0) }
        precondition(previous?.filedFigures?.revenue == 1_470_897_000 && previous?.filedFigures?.filedAt == "2026-08-27")
        let earlier = ResearchDate.parse("2026-11-23T03:59:00Z")!
        precondition(EarningsCalendarEvent.latestFiledResult(crowdStrike, now: earlier) { growth(crowdStrike, $0) }?.periodEnd != "2026-10-31")

        let earnings = IncludedListedEarnings.decode(try Data(contentsOf: root.appendingPathComponent("Listed-earnings.json")))
        let softwareCheckTime = ResearchDate.parse("2026-11-26T18:00:00Z")!
        for (id, count, revenue, prior, eps, exhibit) in [
            ("0001327811:WDAY:Nasdaq", 3, Decimal(2705), Decimal(2432), Decimal(96) / 100, "wday-10312026x991.htm"),
            ("0000769397:ADSK:Nasdaq", 4, Decimal(2160), Decimal(1853), Decimal(268) / 100, "q327pressrelease.htm"),
        ] {
            let listing = histories[id]!.listing
            let items = IncludedListedEarnings.verified(earnings[id]!, for: listing, now: softwareCheckTime)
            let issuer = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
            let reports = IssuerEarningsRelease.recent(for: issuer, history: nil, watch: nil, now: softwareCheckTime, listedArchive: items)
            precondition(reports.count == count && reports.first?.item.publishedAt == "2026-11-24")
            let latest = reports[0]
            precondition(latest.revenue.current.amountMillions == revenue && latest.revenue.prior.amountMillions == prior)
            precondition(latest.revenue.current.periodEnd == "2026-10-31" && latest.revenue.currency == nil)
            precondition(latest.eps?.current.amount == eps && latest.revenue.exhibit.lastPathComponent == exhibit)
            let materials = IssuerEarningsPeriod.forCompany(issuer)
            precondition(materials.filter { $0.matches(latest) }.first?.documents.count == 2)
            precondition(materials.filter { $0.matches(reports[1]) }.first?.documents.count == 1)
            if listing.symbol == "ADSK" {
                let result = AutodeskPublishedOutlook.comparison(for: latest)!
                precondition(result.forecastMillions == 2_125...2_140 && result.differenceFromRange == 20 && result.currency == nil)
                precondition(result.eps?.position == "Above" && result.eps?.range == Decimal(string: "1.57")!...Decimal(string: "1.87")!)
                precondition(result.issuedAt == "2026-08-27" && result.exhibit.lastPathComponent == "q227pressrelease.htm")
                precondition(reports.compactMap { AutodeskPublishedOutlook.comparison(for: $0)?.differenceFromRange } == [20, 31, 34])
                let next = AutodeskPublishedOutlook.next(for: latest)!
                precondition(next.target.revenueMillions == 2_220...2_235 && next.annual?.revenueMillions == 8_360...8_375)
                precondition(next.priorAnnual?.period.revenueMillions == 8_295...8_345
                             && next.priorAnnual?.exhibit.lastPathComponent == "q227pressrelease.htm" && next.distanceFromPriorAnnual == 15)
                precondition(AutodeskPublishedOutlook.next(for: reports[1])?.priorAnnual == nil)
                precondition(WorkdayPublishedOutlook.next(for: latest) == nil)
            } else {
                let next = WorkdayPublishedOutlook.next(for: latest)!
                precondition(next.currency == nil && next.target.revenueMeasure == .subscription && next.target.revenueMillions == 2_600...2_600)
                precondition(next.annual?.revenueMillions == 9_958...9_958 && next.target.dilutedEPS == nil)
                precondition(next.priorAnnual?.period.revenueMillions == 9_940...9_950
                             && next.priorAnnual?.issuedAt == "2026-08-27" && next.distanceFromPriorAnnual == 8)
                precondition(WorkdayPublishedOutlook.next(for: reports[1])?.distanceFromPriorAnnual == nil)
                precondition(WorkdayPublishedOutlook.next(for: reports[1])?.annual?.revenueMillions == 9_940...9_950)
                precondition(AutodeskPublishedOutlook.comparison(for: latest) == nil && AutodeskPublishedOutlook.next(for: latest) == nil)
            }
            let actual = latest.revenue
            let changed = OwnerFilingWatch.VerifiedRevenue(current: actual.current, prior: actual.prior, changePercent: actual.changePercent,
                currency: actual.currency, exhibit: actual.exhibit, sourceSHA256: String(repeating: "e", count: 64))
            let modified = IssuerEarningsRelease(item: latest.item, revenue: changed, eps: latest.eps, outlook: nil)
            precondition(AutodeskPublishedOutlook.comparison(for: modified) == nil && AutodeskPublishedOutlook.next(for: modified) == nil)
            precondition(WorkdayPublishedOutlook.next(for: modified) == nil)
        }
        let palantirID = "0001321655:PLTR:Nasdaq"
        let palantir = histories[palantirID]!.listing
        let palantirItems = IncludedListedEarnings.verified(earnings[palantirID]!, for: palantir, now: softwareCheckTime)
        let palantirIssuer = ResearchCompany(symbol: palantir.symbol, name: palantir.name, cik: palantir.cik)
        let palantirReports = IssuerEarningsRelease.recent(for: palantirIssuer, history: nil, watch: nil,
                                                         now: softwareCheckTime, listedArchive: palantirItems)
        precondition(palantirReports.map { $0.revenue.current.periodEnd } == ["2026-09-30", "2026-06-30", "2026-03-31", "2025-12-31"])
        let recentPalantir = palantirReports[0]
        precondition(recentPalantir.revenue.current.amountMillions == Decimal(string: "2313.411") && recentPalantir.revenue.currency == nil)
        precondition(recentPalantir.eps?.current.amount == Decimal(string: "0.44"))
        precondition(PalantirPublishedOutlook.comparison(for: recentPalantir)?.differenceFromRange == Decimal(string: "149.411"))
        precondition(PalantirPublishedOutlook.comparison(for: recentPalantir)?.eps == nil)
        precondition(PalantirPublishedOutlook.next(for: recentPalantir)?.target.revenueMillions == 2_649...2_653)
        precondition(PalantirPublishedOutlook.next(for: recentPalantir)?.distanceFromPriorAnnual == 372)
        let palantirMaterials = IssuerEarningsPeriod.forCompany(palantirIssuer)
        precondition(palantirReports.allSatisfy { report in palantirMaterials.filter { $0.matches(report) }.count == 1 })
        precondition(palantirMaterials.first?.documents.first?.url.query == "v=LUjkWDaubhg")
        let hpe = histories["0001645590:HPE:NYSE"]!.listing
        let hpeItems = IncludedListedEarnings.verified(earnings[hpe.id]!, for: hpe, now: now)
        let hpeReports = IssuerEarningsRelease.recent(for: .init(symbol: hpe.symbol, name: hpe.name, cik: hpe.cik),
                                                       history: nil, watch: nil, now: now, listedArchive: hpeItems)
        let itsQ4 = hpeReports[0]
        let q4Outlook = HPEPublishedOutlook.comparison(for: itsQ4)!
        precondition(q4Outlook.actualMillions == 14_547 && q4Outlook.forecastMillions == 13_900...14_800)
        precondition(q4Outlook.differenceFromRange == 0 && q4Outlook.eps?.actual == Decimal(126) / 100)
        precondition(q4Outlook.eps?.position == "Above" && q4Outlook.exhibit.lastPathComponent == "ex-991x922026x8k.htm")
        let nextHPE = HPEPublishedOutlook.next(for: itsQ4)!
        precondition(nextHPE.target.label == "Fiscal 2027 Q1" && nextHPE.target.revenueMillions == 14_000...14_600)
        precondition(nextHPE.target.dilutedEPS == (Decimal(88) / 100)...(Decimal(98) / 100))
        precondition(nextHPE.annual?.revenueMillions == 59_400...63_100)
        precondition(nextHPE.annual?.dilutedEPS == (Decimal(368) / 100)...(Decimal(398) / 100))
        let q3Outlook = HPEPublishedOutlook.comparison(for: hpeReports[1])!
        precondition(q3Outlook.differenceFromRange == 113 && q3Outlook.eps?.actual == Decimal(106) / 100)
        precondition(q3Outlook.issuedAt == "2026-06-01" && q3Outlook.exhibit.lastPathComponent == "ex-991x612026x8k.htm")
        precondition(HPEPublishedOutlook.comparison(for: hpeReports[2]) == nil)
        let q4Revenue = itsQ4.revenue
        let changedRevenue = OwnerFilingWatch.VerifiedRevenue(current: q4Revenue.current, prior: q4Revenue.prior,
            changePercent: q4Revenue.changePercent, currency: q4Revenue.currency, exhibit: q4Revenue.exhibit,
            sourceSHA256: String(repeating: "a", count: 64))
        let changedRelease = IssuerEarningsRelease(item: itsQ4.item, revenue: changedRevenue, eps: itsQ4.eps, outlook: nil)
        precondition(HPEPublishedOutlook.comparison(for: changedRelease) == nil && HPEPublishedOutlook.next(for: changedRelease) == nil)
        let revenueOnly = IssuerEarningsRelease(item: itsQ4.item, revenue: q4Revenue, eps: nil, outlook: nil)
        precondition(HPEPublishedOutlook.comparison(for: revenueOnly)?.eps == nil)
        precondition(HPEPublishedOutlook.comparison(for: revenueOnly)?.actualMillions == 14_547)

        let dell = histories["0001571996:DELL:NYSE"]!.listing
        let dellCompany = ResearchCompany(symbol: dell.symbol, name: dell.name, cik: dell.cik)
        let dellItems = IncludedListedEarnings.verified(earnings[dell.id]!, for: dell, now: now)
        let dellReports = IssuerEarningsRelease.recent(for: dellCompany, history: nil, watch: nil, now: now, listedArchive: dellItems)
        precondition(dellReports.count == 2)
        let q2 = dellReports[0]
        precondition(q2.revenue.current.amountMillions == 46_971 && q2.revenue.prior.amountMillions == 29_776)
        precondition(q2.eps?.current.amount == Decimal(634) / 100)
        let comparison = DellPublishedOutlook.comparison(for: q2)!
        precondition(comparison.differenceFromRange == 1_971 && comparison.eps?.position == "Above")
        precondition(comparison.eps?.range == (Decimal(448) / 100)...(Decimal(448) / 100))
        precondition(comparison.exhibit.lastPathComponent == "exhibit991earnings8kq1fy27.htm")
        let nextDell = DellPublishedOutlook.next(for: q2)!
        precondition(nextDell.target.revenueMillions == 49_000...49_000 && nextDell.annual?.revenueMillions == 192_000...192_000)
        precondition(nextDell.target.dilutedEPS == (Decimal(610) / 100)...(Decimal(610) / 100))
        let q2Materials = IssuerEarningsPeriod.forCompany(dellCompany).first { $0.matches(q2) }
        precondition(q2Materials?.documents.first?.url.lastPathComponent == "Q2_FY27_Transcript.pdf")

        let dellCheckTime = ResearchDate.parse("2026-11-25T07:30:00Z")!
        let updatedDellItems = IncludedListedEarnings.verified(earnings[dell.id]!, for: dell, now: dellCheckTime)
        let updatedDellReports = IssuerEarningsRelease.recent(for: dellCompany, history: nil, watch: nil, now: dellCheckTime, listedArchive: updatedDellItems)
        precondition(updatedDellReports.map(\.revenue.current.periodEnd) == ["2026-10-30", "2026-07-31", "2026-05-01"])
        let dellLatest = updatedDellReports[0]
        precondition(dellLatest.revenue.current.amountMillions == 54_937 && dellLatest.eps?.current.amount == Decimal(string: "8.82"))
        let dellComparison = DellPublishedOutlook.comparison(for: dellLatest)!
        precondition(dellComparison.differenceFromRange == 5_937 && dellComparison.forecastMillions == 49_000...49_000)
        precondition(dellComparison.eps?.actual == Decimal(string: "8.82")
                     && dellComparison.eps?.range.lowerBound == Decimal(string: "6.10"))
        let dellOutlook = DellPublishedOutlook.next(for: dellLatest)!
        precondition(dellOutlook.target.revenueMillions == 56_300...56_300 && dellOutlook.annual?.revenueMillions == 202_000...202_000)
        let dellReport = EarningsCalendarEvent.releases(nil, archived: updatedDellItems, companies: [dellCompany], now: dellCheckTime).first!
        precondition(dellReport.periodEnd == "2026-10-30" && dellReport.result?.revenue?.current.amountMillions == 54_937)
        precondition(IssuerEarningsPeriod.forCompany(dellCompany).first?.matches(dellLatest) == true)
        precondition(EarningsCalendarEvent.widerIncludedSchedule(now: dellCheckTime, for: [dell]).isEmpty)

        let archivePayload = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Listed-earnings.json"))) as! [String: Any]
        let mixedArchive: [String: Any] = [dell.id: archivePayload[dell.id]!, "unrecognized": "not a report"]
        let archiveReceipt = try ResearchJSON.decoder.decode(ListedEarningsArchiveReceipt.self, from: JSONSerialization.data(
            withJSONObject: ["schema_version": "sec-listed-earnings-v1", "releases": mixedArchive]))
        try archiveReceipt.validate()
        let wrongDeskVenue = SECListing(symbol: dell.symbol, name: dell.name, cik: dell.cik, exchange: "Nasdaq")
        let receivedCalendar = EarningsCalendarEvent.retainedListedReports(archiveReceipt, now: dellCheckTime,
                                                                          for: [dell, wrongDeskVenue], excluding: [])
        precondition(receivedCalendar.count == 3 && receivedCalendar.allSatisfy { $0.exactListing?.id == dell.id && !$0.includedReport })
        precondition(EarningsCalendarEvent.retainedListedReports(archiveReceipt, now: dellCheckTime,
                                                                 for: [dell], excluding: [dellCompany]).isEmpty)
        let mergedReports = EarningsCalendarEvent.newerListedReports(checked: receivedCalendar, included: [])
        precondition(mergedReports.count == 1 && mergedReports.first?.id == dellReport.id)
        precondition(mergedReports.first?.result?.revenue?.current.amountMillions == 54_937)
        var bundledDell = receivedCalendar.map { event in
            var bundled = event
            bundled.includedReport = true
            return bundled
        }
        let olderQuarter = receivedCalendar.first { $0.periodEnd == "2026-07-31" }!
        let laterStatement = EarningsCalendarEvent(id: "dell-quarterly-statement", symbol: dell.symbol,
            date: olderQuarter.date.addingTimeInterval(86_400), kind: .filing, periodEnd: olderQuarter.periodEnd,
            source: olderQuarter.source, fiscalPeriod: "Fiscal quarter", exactListing: dell)
        var annualStatement = EarningsCalendarEvent(id: "dell-annual-statement", symbol: dell.symbol,
            date: olderQuarter.date.addingTimeInterval(86_400), kind: .filing, periodEnd: olderQuarter.periodEnd,
            source: olderQuarter.source, fiscalPeriod: "Fiscal year", exactListing: dell)
        annualStatement.includedReport = true
        let companion = EarningsCalendarEvent.companionRelease(for: laterStatement, in: updatedDellItems, now: dellCheckTime)
        precondition(companion?.id == olderQuarter.id && companion?.result?.exhibit == olderQuarter.result?.exhibit)
        precondition(EarningsCalendarEvent.companionRelease(for: annualStatement, in: updatedDellItems, now: dellCheckTime) == nil)
        precondition(EarningsCalendarEvent.companionRelease(for: laterStatement, in: [dellLatest.item], now: dellCheckTime) == nil)
        var conflictingCopy = (archivePayload[dell.id] as! [[String: Any]]).first { $0["event_id"] as? String == olderQuarter.id }!
        var conflictingRevenue = conflictingCopy["reported_revenue"] as! [String: Any]
        var conflictingPeriod = conflictingRevenue["current"] as! [String: Any]
        conflictingPeriod["amount_millions"] = "42001"
        conflictingRevenue["current"] = conflictingPeriod
        conflictingCopy["reported_revenue"] = conflictingRevenue
        let conflict = try ResearchJSON.decoder.decode(OwnerFilingWatch.Item.self, from: JSONSerialization.data(withJSONObject: conflictingCopy))
        precondition(conflict.verifiedRevenue(now: dellCheckTime) != nil)
        precondition(EarningsCalendarEvent.companionRelease(for: laterStatement, in: updatedDellItems + [conflict], now: dellCheckTime) == nil)
        bundledDell += [laterStatement, annualStatement]
        let earlierMonths = EarningsCalendarEvent.listedCalendarHistory(checked: receivedCalendar, included: bundledDell)
        precondition(earlierMonths.count == 4 && !earlierMonths.contains { $0.id == laterStatement.id })
        precondition(earlierMonths.contains { $0.id == annualStatement.id && $0.includedReport })
        precondition(earlierMonths.filter { $0.kind == .release }.allSatisfy { !$0.includedReport })
        var releaseCalendar = Calendar(identifier: .gregorian)
        releaseCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let septemberMonth = ResearchDate.parse("2026-09-15T12:00:00Z")!
        precondition(EarningsCalendarEvent.inMonth(earlierMonths, month: septemberMonth, symbol: dell.symbol,
            upcoming: false, calendar: releaseCalendar).contains { $0.id == olderQuarter.id })
        var detailPayload: [String: Any] = ["schema_version": "sec-listing-detail-v1",
            "listing": ["symbol": dell.symbol, "name": dell.name, "cik": dell.cik, "exchange": dell.exchange],
            "filings": [], "annual_metrics": [], "earnings_releases": archivePayload[dell.id]!]
        func detailReceipt() throws -> SECListingDetailReceipt {
            try ResearchJSON.decoder.decode(SECListingDetailReceipt.self, from: JSONSerialization.data(withJSONObject: detailPayload))
        }
        let withArchive = try detailReceipt()
        try withArchive.validate(expected: dell, now: dellCheckTime)
        let retained = withArchive.validatedEarningsReleases(now: dellCheckTime)
        precondition(retained.count == 3)
        precondition(IncludedListedEarnings.newest(for: dell, after: nil, retained: retained, now: dellCheckTime)?.item.eventId == dellLatest.id)
        detailPayload["earnings_releases"] = archivePayload["0001596532:ANET:NYSE"]
        let unrelated = try detailReceipt()
        precondition(unrelated.validatedEarningsReleases(now: dellCheckTime).isEmpty)
        detailPayload["earnings_releases"] = "unreadable"
        let malformedArchive = try detailReceipt()
        try malformedArchive.validate(expected: dell, now: dellCheckTime)
        precondition(malformedArchive.validatedEarningsReleases(now: dellCheckTime).isEmpty)

        let lam = histories["0000707549:LRCX:Nasdaq"]!.listing
        let lamCompany = ResearchCompany(symbol: lam.symbol, name: lam.name, cik: lam.cik)
        let lamCheckTime = ResearchDate.parse("2026-11-24T19:00:00Z")!
        let lamItems = IncludedListedEarnings.verified(earnings[lam.id]!, for: lam, now: lamCheckTime)
        let lamReports = IssuerEarningsRelease.recent(for: lamCompany, history: nil, watch: nil, now: lamCheckTime, listedArchive: lamItems)
        precondition(lamReports.map(\.revenue.current.periodEnd) == ["2026-09-27", "2026-06-28", "2026-03-29", "2025-12-28"])
        let september = lamReports[0]
        precondition(september.revenue.current.amountMillions == Decimal(string: "8219.418"))
        precondition(september.revenue.prior.amountMillions == Decimal(string: "5324.173"))
        precondition(september.eps?.current.amount == Decimal(string: "2.19"))
        let previousLamOutlook = LamResearchPublishedOutlook.comparison(for: september)!
        precondition(previousLamOutlook.forecastMillions == 7_700...8_500 && previousLamOutlook.eps?.position == "Within")
        precondition(previousLamOutlook.exhibit.lastPathComponent == "lrcx_exhibitx991xq4x2026.htm")
        precondition(LamResearchPublishedOutlook.next(for: september)?.target.revenueMillions == 8_200...9_000)
        precondition(IssuerEarningsPeriod.forCompany(lamCompany).first?.documents.first?.url.lastPathComponent == "event105")

        let applied = histories["0000006951:AMAT:Nasdaq"]!.listing
        let appliedCompany = ResearchCompany(symbol: applied.symbol, name: applied.name, cik: applied.cik)
        let appliedItems = IncludedListedEarnings.verified(earnings[applied.id]!, for: applied, now: lamCheckTime)
        let appliedReports = IssuerEarningsRelease.recent(for: appliedCompany, history: nil, watch: nil, now: lamCheckTime, listedArchive: appliedItems)
        precondition(appliedReports.map(\.revenue.current.amountMillions) == [10_409, 9_115, 7_910, 7_012])
        let fiscalQ4 = appliedReports[0]
        precondition(fiscalQ4.eps?.current.amount == Decimal(string: "3.40"))
        let appliedComparison = AppliedMaterialsPublishedOutlook.comparison(for: fiscalQ4)!
        precondition(appliedComparison.forecastMillions == 9_750...10_750 && appliedComparison.eps == nil)
        let nextApplied = AppliedMaterialsPublishedOutlook.next(for: fiscalQ4)!
        precondition(nextApplied.target.revenueMillions == 10_600...11_600 && nextApplied.target.epsBasis == .nonGAAP)
        precondition(nextApplied.target.dilutedEPS == (Decimal(415) / 100)...(Decimal(455) / 100))

        let astera = histories["0001736297:ALAB:Nasdaq"]!.listing
        let asteraCompany = ResearchCompany(symbol: astera.symbol, name: astera.name, cik: astera.cik)
        let asteraCheckTime = ResearchDate.parse("2026-11-24T20:00:00Z")!
        let asteraItems = IncludedListedEarnings.verified(earnings[astera.id]!, for: astera, now: asteraCheckTime)
        let asteraReports = IssuerEarningsRelease.recent(for: asteraCompany, history: nil, watch: nil,
                                                        now: asteraCheckTime, listedArchive: asteraItems)
        precondition(asteraReports.map(\.revenue.current.periodEnd) == ["2026-09-30", "2026-06-30", "2026-03-31", "2025-12-31"])
        let asteraQ3 = asteraReports[0]
        precondition(asteraQ3.revenue.current.amountMillions == Decimal(string: "584.899"))
        precondition(asteraQ3.revenue.prior.amountMillions == Decimal(string: "230.575"))
        precondition(asteraQ3.eps?.current.amount == Decimal(string: "0.99"))
        let asteraPriorOutlook = AsteraLabsPublishedOutlook.comparison(for: asteraQ3)!
        precondition(asteraPriorOutlook.differenceFromRange == Decimal(string: "24.899") && asteraPriorOutlook.eps?.position == "Above")
        precondition(asteraPriorOutlook.exhibit.lastPathComponent == "q226exhibit991.htm")
        precondition(AsteraLabsPublishedOutlook.next(for: asteraQ3)?.target.revenueMillions == 730...750)
        precondition(IssuerEarningsPeriod.forCompany(asteraCompany).first?.documents.first?.url.lastPathComponent ==
                     "astera-labs-third-quarter-2026-earnings-call")

        let peerCheckTime = ResearchDate.parse("2026-11-24T21:20:00Z")!
        func peerEarnings(_ id: String) -> (ResearchCompany, [IssuerEarningsRelease]) {
            let listing = histories[id]!.listing
            let company = ResearchCompany(symbol: listing.symbol, name: listing.name, cik: listing.cik)
            let items = IncludedListedEarnings.verified(earnings[id]!, for: listing, now: peerCheckTime)
            let releases = IssuerEarningsRelease.recent(for: company, history: nil, watch: nil, now: peerCheckTime, listedArchive: items)
            precondition(releases.map(\.revenue.current.periodEnd) == ["2026-09-30", "2026-06-30", "2026-03-31", "2025-12-31"])
            return (company, releases)
        }
        let (arista, aristaReports) = peerEarnings("0001596532:ANET:NYSE")
        let aristaLatest = aristaReports[0]
        precondition(aristaLatest.revenue.current.amountMillions == Decimal(string: "3657.6") && aristaLatest.eps?.current.amount == Decimal(string: "1.22"))
        let aristaPrior = AristaAndCelesticaPublishedOutlook.comparison(for: aristaLatest)!
        precondition(aristaPrior.approximateForecast && aristaPrior.forecastMillions == 3_300...3_300 && aristaPrior.eps == nil)
        precondition(aristaPrior.differenceFromRange == Decimal(string: "357.6"))
        precondition(AristaAndCelesticaPublishedOutlook.next(for: aristaReports[3])?.target.dilutedEPS == nil)
        precondition(AristaAndCelesticaPublishedOutlook.next(for: aristaReports[2])?.target.approximateEPS == true)
        let aristaNext = AristaAndCelesticaPublishedOutlook.next(for: aristaLatest)!
        precondition(aristaNext.target.revenueMillions == 3_900...4_000 && aristaNext.target.epsBasis == .nonGAAP)
        precondition(IssuerEarningsPeriod.forCompany(arista).first?.documents.first?.url.host == "investors.arista.com")

        let (celestica, celesticaReports) = peerEarnings("0001030894:CLS:NYSE")
        let celesticaLatest = celesticaReports[0]
        precondition(celesticaLatest.revenue.current.amountMillions == Decimal(string: "5829.7") && celesticaLatest.eps?.current.amount == Decimal(string: "3.26"))
        let celesticaPrior = AristaAndCelesticaPublishedOutlook.comparison(for: celesticaLatest)!
        precondition(!celesticaPrior.approximateForecast && celesticaPrior.forecastMillions == 5_250...5_550 && celesticaPrior.eps == nil)
        precondition(celesticaPrior.exhibit.lastPathComponent == "cls-20260630prcondensedfs.htm")
        let celesticaNext = AristaAndCelesticaPublishedOutlook.next(for: celesticaLatest)!
        precondition(celesticaNext.target.revenueMillions == 6_275...6_575 && celesticaNext.annual?.revenueMillions == 40_000...40_000)
        let celesticaCall = IssuerEarningsPeriod.forCompany(celestica).first!
        precondition(celesticaCall.documents.first?.url.host == "corporate.celestica.com")
        precondition(celesticaCall.eventDate == "2026-10-27" && celesticaLatest.item.publishedAt == "2026-10-26")
        precondition(celesticaCall.matches(celesticaLatest) && !celesticaCall.matches(celesticaReports[1]))

        let zscaler = histories["0001713683:ZS:Nasdaq"]!.listing
        let raw = earnings[zscaler.id]!
        let zscalerCheckTime = ResearchDate.parse("2026-11-25T08:00:00Z")!
        let verified = IncludedListedEarnings.verified(raw, for: zscaler, now: zscalerCheckTime)
        precondition(verified.count == 4 && IncludedListedEarnings.verified([raw[0], raw[0]], for: zscaler, now: zscalerCheckTime).isEmpty)
        precondition(IncludedListedEarnings.verified(raw, for: crowdStrike.listing, now: zscalerCheckTime).isEmpty)
        let company = ResearchCompany(symbol: zscaler.symbol, name: zscaler.name, cik: zscaler.cik)
        let history = IssuerEarningsRelease.recent(for: company, history: nil, watch: nil, now: zscalerCheckTime, listedArchive: verified)
        precondition(history.map(\.revenue.current.periodEnd) == ["2026-10-31", "2026-07-31", "2026-04-30", "2026-01-31"])
        precondition(history.dropFirst().map(\.revenue.current.amountMillions) == ["898.185", "850.475", "815.751"].compactMap { Decimal(string: $0) })
        precondition(history.map { $0.eps?.current.amount } == ["-0.17", "-0.02", "-0.09", "-0.21"].map { Decimal(string: $0) })
        let previousCall = IssuerEarningsPeriod.forCompany(company).first { $0.matches(history[1]) }
        precondition(previousCall?.eventDate == "2026-09-03" && previousCall?.documents.count == 2)
        let release = EarningsCalendarEvent.releases(nil, archived: verified, companies: [company], now: zscalerCheckTime).first!
        precondition(release.kind == .release && release.periodEnd == "2026-10-31")
        precondition(release.result?.revenue?.current.amountMillions == Decimal(string: "949.326"))
        precondition(release.result?.eps?.current.amount == Decimal(string: "-0.17"))
        precondition(release.result?.eps?.prior.amount == Decimal(string: "-0.07"))
        precondition(release.result?.exhibit.lastPathComponent == "d255961dex991.htm")

        let rawBytes = try Data(contentsOf: root.appendingPathComponent("Listed-earnings.json"))
        let received = (try JSONSerialization.jsonObject(with: rawBytes) as? [String: [[String: Any]]])![zscaler.id]!.first!
        let exhibit = release.result!.exhibit.absoluteString
        let watchedFiling: [String: Any] = ["form": "8-K", "accession": "0001193125-26-470942", "filed_at": "2026-11-23",
                                           "document_url": received["source_url"]!, "notice_kind": "earnings_release", "earnings_exhibit_url": exhibit]
        func checkedWatch(filings: [[String: Any]], archived: Any, state: String = "watching") throws -> SECListingWatchReceipt {
            let adoption: [String: Any] = ["listing": ["symbol": zscaler.symbol, "cik": zscaler.cik, "name": zscaler.name, "exchange": zscaler.exchange],
                                          "followed_at": "2026-11-24T13:00:00Z", "filings_retrieved_at": "2026-11-24T14:00:00Z",
                                          "status": state, "filings": filings, "earnings_release": archived]
            let watch = try ResearchJSON.decoder.decode(SECListingWatchReceipt.self, from: JSONSerialization.data(withJSONObject:
                ["schema_version": "sec-listing-watch-v1", "results": [adoption]]))
            try watch.validate(now: now)
            return watch
        }
        let live = try checkedWatch(filings: [watchedFiling], archived: received)
        let fresh = EarningsCalendarEvent.watchedListedReports(live, now: now)
        precondition(fresh.count == 1 && fresh[0].id == release.id && fresh[0].exactListing?.id == zscaler.id)
        precondition(!fresh[0].includedReport && fresh[0].dilutedEPSLabel == "GAAP diluted EPS")
        var included = fresh[0]
        included.includedReport = true
        precondition(EarningsCalendarEvent.newerListedReports(checked: fresh, included: [included]).first?.includedReport == false)
        let phantom = try checkedWatch(filings: [], archived: received)
        precondition(EarningsCalendarEvent.watchedListedReports(phantom, now: now).isEmpty)
        let malformed = try checkedWatch(filings: [watchedFiling], archived: 7)
        precondition(malformed.results.first?.filings.count == 1 && EarningsCalendarEvent.watchedListedReports(malformed, now: now).isEmpty)
        let wrongExhibit = watchedFiling.merging(["earnings_exhibit_url": exhibit.replacingOccurrences(of: "d255961dex991.htm", with: "unmatched.htm")]) { _, replacement in replacement }
        let mismatched = try checkedWatch(filings: [wrongExhibit], archived: received)
        precondition(EarningsCalendarEvent.watchedListedReports(mismatched, now: now).isEmpty)
        let unconfirmed = try checkedWatch(filings: [watchedFiling], archived: received, state: "unconfirmed")
        precondition(EarningsCalendarEvent.watchedListedReports(unconfirmed, now: now).isEmpty)

        let crwdListing = crowdStrike.listing
        let crwdPeriods = ["2026-10-31", "2026-07-31", "2026-04-30", "2026-01-31"]
        let recentCRWD = IncludedListedEarnings.verified(earnings[crwdListing.id]!, for: crwdListing, now: softwareCheckTime)
        precondition(recentCRWD.compactMap { $0.verifiedRevenue(now: softwareCheckTime)?.current.periodEnd } == crwdPeriods)
        let arr = crwdPeriods.compactMap { CrowdStrikeRecurringRevenue.report(for: crwdListing, periodEnd: $0, now: now) }
        precondition(arr.map(\.ending) == [6_260_640, 5_841_421, 5_508_596, 5_252_751].map { Decimal($0) / 1_000 })
        precondition(arr.map(\.netNew) == [4_192, 3_328, 2_558, 3_307].map { Decimal($0) / 10 })
        precondition(arr[0].priorEnding == Decimal(4_922_006) / 1_000 && arr[0].priorNetNew == Decimal(2_653) / 10)
        let gain = CrowdStrikeRecurringRevenue.change(arr[0].ending, from: arr[0].priorEnding)
        precondition(gain > 27.19 && gain < 27.20)
        let earlierARR = CrowdStrikeRevenueOutlook.earlier(for: crwdListing, periodEnd: arr[0].periodEnd, filedAt: arr[0].filedAt)!
        precondition(arr[0].ending - earlierARR.recurringRevenueMillions.upperBound == Decimal(7224) / 100)
        precondition(arr[3].netNewSource?.lastPathComponent == "crwd-20260303xex991.htm" && arr[3].priorNetNew == nil)
        let wrongVenue = SECListing(symbol: "CRWD", name: crwdListing.name, cik: crwdListing.cik, exchange: "NYSE")
        precondition(CrowdStrikeRecurringRevenue.report(for: wrongVenue, periodEnd: crwdPeriods[0], now: now) == nil)
        let beforeReport = OwnerFinancialHistory.calendarDay("2026-11-22")!
        precondition(CrowdStrikeRecurringRevenue.report(for: crwdListing, periodEnd: crwdPeriods[0], now: beforeReport) == nil)
        let reportAccession = "0001535527-26-000038"
        let reportURL = "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000038/crwd-20261031.htm"
        let filing = SECListingDetailReceipt.Filing(form: "10-Q", accession: reportAccession, filedAt: "2026-11-23", documentUrl: reportURL)
        let statement = SECListingDetailReceipt.ReportedChanges.Report(periodStart: "2026-08-01", periodEnd: "2026-10-31",
            previousStart: "2025-08-01", previousEnd: "2025-10-31", filedAt: filing.filedAt, accession: filing.accession,
            form: filing.form, filingUrl: reportURL, metrics: [
                .init(id: "revenue", label: "Revenue", unit: "USD", accountingBasis: "US GAAP",
                      current: "1583419000", previous: "1234244000", revenueConcept: .includingAssessedTax),
                .init(id: "diluted_eps", label: "Diluted EPS", unit: "USD/shares", accountingBasis: "US GAAP", current: "0.02", previous: "-0.03"),
            ])
        let preview = SECListingWatchReceipt.StatementPreview(financialsRetrievedAt: "2026-11-24T14:00:00Z", comparison: statement)
        let adopted = SECListingWatchReceipt.Entry(listing: crwdListing, followedAt: "2026-11-24T13:00:00Z",
            filingsRetrievedAt: "2026-11-24T14:00:00Z", status: .watching, filings: [filing], statementPreview: .init(preview))
        let checkedStatement = SECListingWatchReceipt(schemaVersion: "sec-listing-watch-v1", results: [adopted])
        let watched = EarningsCalendarEvent.watchedListedReports(checkedStatement, now: now).first!
        precondition(watched.kind == .filing && watched.source?.absoluteString == reportURL && !watched.includedReport)
        precondition(watched.filedFigures?.dilutedEPS == Decimal(string: "0.02") && watched.filedFigures?.revenue == 1_583_419_000)
        precondition(watched.filedFigures?.changePercent.map { 28.2 < $0 && $0 < 28.4 } == true)
    }
}
