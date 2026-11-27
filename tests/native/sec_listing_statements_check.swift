/// Compatibility and validation for listed-company statements and business passages (CLAUDE-81).
/// Authored receipts and bundled SEC examples. No network.
@main enum SECListingStatementsCheck {
    static let listing = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "Nasdaq")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
    static func url(_ accession: String, _ file: String? = nil, issuer: String = "1045810") -> String {
        let folder = accession.replacingOccurrences(of: "-", with: "")
        return "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(folder)/\(file ?? accession + "-index.html")"
    }

    static func sheet(_ asOf: String, form: String = "10-K", filed: String? = nil, accession: String = "0001045810-26-000021",
                      unit: String = "USD", basis: String = "US GAAP", values: [String: String] = ["cash": "8589000000", "assets": "111601000000"],
                      link: String? = nil) -> [String: Any] {
        ["as_of": asOf, "form": form, "filed_at": filed ?? "2026-02-25", "accession": accession, "filing_url": link ?? url(accession),
         "unit": unit, "accounting_basis": basis, "values": values]
    }

    static func flow(_ start: String, _ end: String, form: String = "10-K", filed: String = "2026-02-25", accession: String = "0001045810-26-000021",
                     values: [String: String] = ["operating": "64089000000", "capital_expenditure": "3236000000"], basis: String = "US GAAP") -> [String: Any] {
        ["period_start": start, "period_end": end, "form": form, "filed_at": filed, "accession": accession, "filing_url": url(accession),
         "unit": "USD", "accounting_basis": basis, "values": values]
    }

    static let report: [String: Any] = ["form": "10-K", "accession": "0001045810-26-000021", "filed_at": "2026-02-25",
                                        "document_url": url("0001045810-26-000021", "nvda-20260125.htm")]

    static func passages(_ change: (inout [String: Any]) -> Void = { _ in }) -> [String: Any] {
        var value: [String: Any] = ["schema_version": "sec-business-passages-v1", "cik": "0001045810", "report": report,
                                    "retrieved_at": "2026-11-23T11:00:00Z", "source_sha256": String(repeating: "c", count: 64),
                                    "passages": ["business": ["text": "NVIDIA pioneered accelerated computing to help solve the most challenging computational problems.",
                                                              "truncated": false],
                                                 "revenue": ["text": "Our revenue comes from sales of our platforms", "truncated": true]]]
        change(&value)
        return value
    }

    static func receipt(_ extra: [String: Any] = [:], financials: Any = "2026-11-23T11:00:00Z") -> SECListingDetailReceipt {
        var object: [String: Any] = [
            "schema_version": "sec-listing-detail-v1",
            "listing": ["symbol": "NVDA", "name": "NVIDIA CORP", "cik": "0001045810", "exchange": "Nasdaq"],
            "filings_retrieved_at": "2026-11-23T11:00:00Z", "financials_retrieved_at": financials, "filings": [],
            "annual_metrics": financials is NSNull ? [] : [["id": "revenue", "label": "Revenue", "unit": "USD", "accounting_basis": "US GAAP",
                                "points": [["value": "130497000000", "period_start": "2025-01-27", "period_end": "2026-01-25", "form": "10-K",
                                            "filed_at": "2026-02-25", "accession": "0001045810-26-000021", "filing_url": url("0001045810-26-000021")]]]]
        ]
        for (key, value) in extra { object[key] = value }
        let decoded = try! ResearchJSON.decoder.decode(SECListingDetailReceipt.self, from: JSONSerialization.data(withJSONObject: object))
        try! decoded.validate(expected: listing, now: now)      // annual, filings and About always stay valid
        precondition(decoded.annualMetrics.count == (financials is NSNull ? 0 : 1))
        return decoded
    }

    static func main() {
        // Older servers and unreadable sections: nothing shown, nothing else affected.
        for old in [receipt(), receipt(["balance_sheets": NSNull(), "cash_flow_statements": NSNull()]),
                    receipt(["balance_sheets": "x", "cash_flow_statements": ["annual": 5]])] {
            precondition(old.validatedBalanceSheets(now: now).isEmpty && old.validatedCashFlows(now: now).isEmpty && old.dcfReference(now: now) == nil)
        }

        // Valid statements, newest first; interim cash flows keep their complete 3-, 6- and 9-month ranges.
        let sheets: [String: Any] = ["annual": [sheet("2025-01-26", filed: "2025-02-26", accession: "0001045810-25-000023"), sheet("2026-01-25")],
                                     "quarterly": [sheet("2026-07-27", form: "10-Q", filed: "2026-08-27", accession: "0001045810-26-000150")]]
        let flows: [String: Any] = [
            "annual": [flow("2025-01-27", "2026-01-25"), flow("2024-01-29", "2025-01-26", filed: "2025-02-26", accession: "0001045810-25-000023")],
            "quarterly": [flow("2026-01-26", "2026-04-27", form: "10-Q", filed: "2026-05-28", accession: "0001045810-26-000100"),
                          flow("2026-01-26", "2026-07-27", form: "10-Q", filed: "2026-08-27", accession: "0001045810-26-000150"),
                          flow("2026-01-26", "2026-10-26", form: "10-Q", filed: "2026-11-19", accession: "0001045810-26-000200")]]
        let full = receipt(["balance_sheets": sheets, "cash_flow_statements": flows])
        let yearPair: [String: Any] = [
            "period_start": "2025-01-27", "period_end": "2026-01-25", "previous_start": "2024-01-29", "previous_end": "2025-01-26",
            "filed_at": "2026-02-25", "form": "10-K", "accession": "0001045810-26-000030",
            "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000030/annual.htm",
            "metrics": [["id": "revenue", "label": "Revenue", "unit": "USD", "accounting_basis": "US GAAP", "current": "1500", "previous": "1200"]]
        ]
        let withChange = receipt(["reported_changes": ["annual": yearPair, "quarterly": "invalid"]])
        precondition(withChange.reportedChange(for: .annual, now: now)?.metrics.first?.amounts?.prior == 1200)
        precondition(withChange.reportedChange(for: .quarterly, now: now) == nil)
        var inEuros = yearPair
        inEuros["metrics"] = [["id": "revenue", "label": "Revenue", "unit": "EUR", "accounting_basis": "US GAAP", "current": "1500", "previous": "1200"]]
        let euro = receipt(["reported_changes": ["annual": inEuros]])
        precondition(euro.reportedChange(for: .annual, now: now)?.metrics.first?.unit == "EUR")
        precondition(SECListingSeries.amountText(1500, unit: "EUR", locale: Locale(identifier: "en_US")).hasPrefix("EUR "))
        for (key, value) in [("filing_url", "https://www.sec.gov/Archives/edgar/data/111/000104581026000030/annual.htm"),
                             ("previous_start", "2024-07-29"), ("filed_at", "2027-01-01")] {
            var invalid = yearPair
            invalid[key] = value
            precondition(receipt(["reported_changes": ["annual": invalid]]).reportedChange(for: .annual, now: now) == nil)
        }
        let filingRecord: [String: String] = ["form": "10-K", "accession": "0001045810-26-000030", "filed_at": "2026-02-25",
                                               "document_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000030/annual.htm"]
        let event: [String: Any] = ["schema_version": "sec-listing-report-v1",
                                    "listing": ["symbol": "NVDA", "name": "NVIDIA", "cik": "0001045810", "exchange": "Nasdaq"],
                                    "filing": filingRecord, "financials_retrieved_at": "2026-11-20T00:00:00Z",
                                    "status": "available", "comparison": yearPair]
        let selected = try! ResearchJSON.decoder.decode(SECListingDetailReceipt.Filing.self, from: JSONSerialization.data(withJSONObject: filingRecord))
        func eventReceipt(_ object: [String: Any]) -> SECListingStatementReceipt {
            try! ResearchJSON.decoder.decode(SECListingStatementReceipt.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let direct = eventReceipt(event)
        try! direct.validate(listing: full.listing, filing: selected, now: now)
        precondition(direct.verifiedManagementNotes(now: now).isEmpty)
        let exactIndex = url(selected.accession)
        for source in [exactIndex, url(selected.accession, selected.accession + "-index.htm"), selected.documentUrl] {
            let pair = yearPair.merging(["filing_url": source]) { _, new in new }
            let answer = eventReceipt(event.merging(["comparison": pair]) { _, new in new })
            try! answer.validate(listing: full.listing, filing: selected, now: now)
            precondition(answer.comparison?.filingUrl == source)
        }
        for source in [url(selected.accession, "unrelated.htm"), url("0001045810-26-000021"),
                       url(selected.accession, issuer: "111"), url(selected.accession, "another-index.html")] {
            let pair = yearPair.merging(["filing_url": source]) { _, new in new }
            let answer = eventReceipt(event.merging(["comparison": pair]) { _, new in new })
            precondition((try? answer.validate(listing: full.listing, filing: selected, now: now)) == nil)
        }
        let heading = "driven by higher demand for data processing services and infrastructure."
        let notes: [[String: Any]] = [["topic": "revenue", "text": heading, "truncated": false, "leading_omitted": true]]
        let context: [String: Any] = ["schema_version": "sec-report-management-v1", "parser_version": "sec-mda-quoted-reasons/1",
                                      "cik": full.listing.cik, "filing": filingRecord, "retrieved_at": "2026-11-20T00:00:00Z",
                                      "source_sha256": String(repeating: "a", count: 64), "notes": notes]
        let authored = eventReceipt(event.merging(["management_context": context]) { _, incoming in incoming })
        try! authored.validate(listing: full.listing, filing: selected, now: now)
        precondition(authored.verifiedManagementNotes(now: now).map(\.quote) == ["“…\(heading)”"])
        for update in [["cik": "0001321655"], ["source_sha256": "unknown"], ["retrieved_at": "2026-12-01T00:00:00Z"],
                       ["notes": notes + notes], ["notes": [["topic": "net_income", "text": heading]]]] as [[String: Any]] {
            let optional = context.merging(update) { _, incoming in incoming }
            let modified = eventReceipt(event.merging(["management_context": optional]) { _, incoming in incoming })
            try! modified.validate(listing: full.listing, filing: selected, now: now)
            precondition(modified.verifiedManagementNotes(now: now).isEmpty)
        }
        var changedReport = yearPair
        changedReport["accession"] = "0001045810-26-000031"
        var altered = event
        altered["comparison"] = changedReport
        precondition((try? eventReceipt(altered).validate(listing: full.listing, filing: selected, now: now)) == nil)

        let archiveClock = OwnerFilingCheckValidator.timestamp("2026-11-26T22:00:00Z")!
        let archiveFile = URL(fileURLWithPath: "App/IncludedFinancials/Listed-histories.json")
        let archive = try! ResearchJSON.decoder.decode([String: SECListingDetailReceipt].self, from: Data(contentsOf: archiveFile))
        let autodesk = archive["0000769397:ADSK:Nasdaq"]!
        let exactQuarter = autodesk.filings.first { $0.accession == "0000769397-26-000061" }!
        let exactComparison = autodesk.archivedReportedChange(for: exactQuarter, now: archiveClock)!
        precondition(exactComparison.periodEnd == "2026-07-31" && exactComparison.previousEnd == "2025-07-31")
        precondition(exactComparison.filingUrl == url(exactQuarter.accession, issuer: "769397"))
        precondition(exactComparison.metrics.map(\.id) == ["revenue", "operating_income", "net_income", "diluted_eps"])
        precondition(exactComparison.metrics.first?.amounts?.current == 2_046_000_000 && exactComparison.metrics.first?.amounts?.prior == 1_763_000_000)
        let applied = archive["0000006951:AMAT:Nasdaq"]!
        let exactAnnual = applied.filings.first { $0.accession == "0001628280-25-056742" }!
        let annualComparison = applied.archivedReportedChange(for: exactAnnual, now: archiveClock)!
        precondition(annualComparison.periodEnd == "2025-10-26" && annualComparison.previousEnd == "2024-10-27")
        precondition(annualComparison.metrics.first?.amounts?.prior == 27_176_000_000)
        let alternate = SECListingDetailReceipt.Filing(form: exactQuarter.form, accession: exactQuarter.accession,
            filedAt: exactQuarter.filedAt, documentUrl: url(exactQuarter.accession, "another.htm", issuer: "769397"))
        precondition(autodesk.archivedReportedChange(for: alternate, now: archiveClock) == nil)
        precondition(applied.archivedReportedChange(for: exactQuarter, now: archiveClock) == nil)
        precondition(autodesk.archivedReportedChange(for: exactQuarter, now: now) == nil)
        let archivedReports = autodesk.archivedReportedChanges(for: autodesk.filings, now: archiveClock)
        precondition(archivedReports[exactQuarter.accession]?.periodEnd == exactComparison.periodEnd)
        precondition(autodesk.filings.filter { $0.form == "8-K" }.allSatisfy { archivedReports[$0.accession] == nil })

        let b = full.validatedBalanceSheets(now: now), c = full.validatedCashFlows(now: now)
        precondition(b.annual.map(\.asOf) == ["2026-01-25", "2025-01-26"] && b.interim.map(\.asOf) == ["2026-07-27"])
        precondition(b.annual[0].values["cash"] == "8589000000")
        precondition(c.annual.map(\.periodEnd) == ["2026-01-25", "2025-01-26"] && c.interim.map(\.periodEnd) == ["2026-10-26", "2026-07-27", "2026-04-27"])
        precondition(c.interim[0].amount(.capitalExpenditure) == 3236000000, "snake_case field names survive decoding")
        let locale = Locale(identifier: "en_US")
        precondition(SECListingStatementText.period(start: "2026-01-26", end: "2026-07-27", interim: true, locale: locale)
                     == "Six months Jan 26, 2026 – Jul 27, 2026 (year to date)")
        precondition(SECListingStatementText.period(start: "2026-01-26", end: "2026-10-26", interim: true, locale: locale).hasPrefix("Nine months"))
        precondition(SECListingStatementText.period(start: "2026-01-26", end: "2026-04-27", interim: true, locale: locale).hasPrefix("Three months"))
        precondition(SECListingStatementText.period(start: "2025-01-27", end: "2026-01-25", interim: false, locale: locale) == "Fiscal year Jan 27, 2025 – Jan 25, 2026")
        precondition(SECListingStatementText.chip(start: "2026-01-26", end: "2026-07-27", interim: true, locale: locale) == "6 mo · Jul 27, 2026")
        precondition(SECListingStatementText.chip(start: "2025-01-27", end: "2026-01-25", interim: false, locale: locale) == "FY Jan 25, 2026")

        // DCF reference: latest validated annual report with operating cash flow and capital expenditure; never interim.
        precondition(full.dcfReference(now: now)?.periodEnd == "2026-01-25" && full.dcfReference(now: now)?.freeCashFlow == 60853000000)
        let noCapex = receipt(["cash_flow_statements": ["annual": [flow("2025-01-27", "2026-01-25", values: ["operating": "64089000000"]),
                                                                   flow("2024-01-29", "2025-01-26", filed: "2025-02-26", accession: "0001045810-25-000023")],
                                                        "quarterly": []]])
        precondition(noCapex.dcfReference(now: now)?.periodEnd == "2025-01-26")
        let interimOnly = receipt(["cash_flow_statements": ["annual": [], "quarterly": flows["quarterly"]!]])
        precondition(interimOnly.dcfReference(now: now) == nil && interimOnly.validatedCashFlows(now: now).interim.count == 3)

        // Sections are independent: an unreadable cash-flow section leaves balance sheets intact.
        precondition(receipt(["balance_sheets": sheets, "cash_flow_statements": "x"]).validatedBalanceSheets(now: now).annual.count == 2)

        // Invalid reports are dropped individually.
        let good = sheet("2026-01-25")
        let badSheets: [(String, [String: Any])] = [
            ("interim form in annual", sheet("2025-10-26", form: "10-Q")),
            ("lowercase unit", sheet("2025-10-26", unit: "usd")),
            ("basis", sheet("2025-10-26", basis: "JGAAP")),
            ("other issuer", sheet("2025-10-26", link: url("0001045810-26-000021", issuer: "2488"))),
            ("accession mismatch", sheet("2025-10-26", link: url("0001045810-26-000099"))),
            ("filed after retrieval", sheet("2025-10-26", filed: "2026-11-24")),
            ("as of after filing", sheet("2026-03-01")),
            ("unknown field", sheet("2025-10-26", values: ["goodwill": "1"])),
            ("bad number", sheet("2025-10-26", values: ["cash": "1e9"])),
            ("empty", sheet("2025-10-26", values: [:])),
        ]
        for (name, bad) in badSheets {
            let kept = receipt(["balance_sheets": ["annual": [good, bad], "quarterly": []]]).validatedBalanceSheets(now: now)
            precondition(kept.annual.map(\.asOf) == ["2026-01-25"], "dropped: \(name)")
        }
        let goodFlow = flow("2025-01-27", "2026-01-25")
        let badFlows: [(String, [String: Any])] = [
            ("annual too short", flow("2025-07-01", "2026-01-25", accession: "0001045810-26-000030")),
            ("negative outlay", flow("2024-01-29", "2025-01-26", filed: "2025-02-26", accession: "0001045810-25-000023",
                                     values: ["operating": "1", "capital_expenditure": "-5"])),
            ("unknown field", flow("2024-01-29", "2025-01-26", filed: "2025-02-26", accession: "0001045810-25-000023", values: ["free_cash_flow": "1"])),
            ("filed before end", flow("2024-01-29", "2025-01-26", filed: "2025-01-20", accession: "0001045810-25-000023")),
        ]
        for (name, bad) in badFlows {
            let kept = receipt(["cash_flow_statements": ["annual": [goodFlow, bad], "quarterly": []]]).validatedCashFlows(now: now)
            precondition(kept.annual.map(\.periodEnd) == ["2026-01-25"], "dropped: \(name)")
        }
        let badInterim = receipt(["cash_flow_statements": ["annual": [], "quarterly": [
            flow("2026-01-26", "2026-05-27", form: "10-Q", filed: "2026-05-28"),          // four months: not a reported interim range
            flow("2026-01-26", "2026-04-27", form: "10-K", filed: "2026-05-28"),          // annual form in interim
        ]]]).validatedCashFlows(now: now)
        precondition(badInterim.interim.isEmpty)
        // The same period twice is ambiguous: both dropped.
        precondition(receipt(["balance_sheets": ["annual": [good, good], "quarterly": []]]).validatedBalanceSheets(now: now).isEmpty)
        // Caps: more than five annual or twelve interim reports, or no financials retrieval time, mean no section.
        let six = (0..<6).map { sheet("20\(20 + $0)-01-25", filed: "20\(20 + $0)-02-25", accession: "0001045810-\(20 + $0)-000021") }
        precondition(receipt(["balance_sheets": ["annual": six, "quarterly": []]]).validatedBalanceSheets(now: now).isEmpty)
        let thirteen = (0..<13).map { sheet("20\(10 + $0)-07-27", form: "10-Q", filed: "20\(10 + $0)-08-27", accession: "0001045810-\(10 + $0)-000150") }
        precondition(receipt(["balance_sheets": ["annual": [], "quarterly": thirteen]]).validatedBalanceSheets(now: now).isEmpty)
        precondition(receipt(["balance_sheets": sheets], financials: NSNull()).validatedBalanceSheets(now: now).isEmpty)

        // Business passages: exact current report, issuer, schema, timestamp and hash; invalid ones leave the profile readable.
        func profile(_ passagesValue: Any?) -> SECListingDetailReceipt {
            var value: [String: Any] = ["industry": ["code": "3674", "name": "Semiconductors & Related Devices"], "former_names": [], "business_report": report]
            if let passagesValue { value["business_passages"] = passagesValue }
            return receipt(["company_profile": value])
        }
        guard let valid = profile(passages()).validatedPassages(now: now) else { preconditionFailure("valid passages") }
        precondition(valid.passages.business.truncated == false && valid.passages.revenue?.truncated == true)
        precondition(profile(passages { $0["passages"] = ["business": ["text": "Short.", "truncated": true]] }).validatedPassages(now: now)?.passages.revenue == nil)
        let invalidPassages: [(String, Any)] = [
            ("absent", NSNull()), ("unreadable", "text"),
            ("schema", passages { $0["schema_version"] = "sec-business-passages-v2" }),
            ("issuer", passages { $0["cik"] = "0000002488" }),
            ("other report", passages { $0["report"] = ["form": "10-K", "accession": "0001045810-25-000023", "filed_at": "2025-02-26",
                                                         "document_url": url("0001045810-25-000023", "nvda-20250126.htm")] }),
            ("retrieved before filing", passages { $0["retrieved_at"] = "2026-02-01T00:00:00Z" }),
            ("future retrieval", passages { $0["retrieved_at"] = "2026-12-01T00:00:00Z" }),
            ("hash", passages { $0["source_sha256"] = "abc" }),
            ("empty text", passages { $0["passages"] = ["business": ["text": "  ", "truncated": false]] }),
            ("long text", passages { $0["passages"] = ["business": ["text": String(repeating: "x", count: 1_201), "truncated": true]] }),
            ("control character", passages { $0["passages"] = ["business": ["text": "Bad\u{0007}text", "truncated": false]] }),
        ]
        for (name, bad) in invalidPassages {
            let withBad = profile(bad)
            precondition(withBad.validatedPassages(now: now) == nil, "passages dropped: \(name)")
            precondition(withBad.validatedProfile(now: now)?.industry?.code == "3674", "profile still readable: \(name)")
        }

        // Memberwise construction elsewhere still works without any of these sections.
        let built = SECListingDetailReceipt(schemaVersion: "sec-listing-detail-v1", listing: listing, filingsRetrievedAt: nil, financialsRetrievedAt: nil,
                                            filings: [], annualMetrics: [])
        precondition(built.balanceSheets == nil && built.cashFlowStatements == nil && built.dcfReference(now: now) == nil)

        print("SEC listing statements: absent/null/unreadable sections, newest-first annual and interim reports, 3/6/9-month cumulative ranges, DCF reference rules, 14 invalid reports dropped individually, duplicates and caps, and passages bound to the exact report passed.")
    }
}
