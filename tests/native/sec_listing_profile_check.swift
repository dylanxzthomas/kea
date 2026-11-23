/// Compatibility check for the optional SEC company profile on `/owner/v1/listing` (CLAUDE-79).
/// Authored receipts only; no network.
@main enum SECListingProfileCheck {
    static let listing = SECListing(symbol: "NVDA", name: "NVIDIA CORP", cik: "0001045810", exchange: "Nasdaq")
    static let now = OwnerFilingCheckValidator.timestamp("2026-11-23T12:00:00Z")!
    static let folder = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000021/"

    static func receipt(profile: Any?, includeKey: Bool = true, filingsRetrieved: Any = "2026-11-23T11:00:00Z") -> [String: Any] {
        var object: [String: Any] = [
            "schema_version": "sec-listing-detail-v1",
            "listing": ["symbol": "NVDA", "name": "NVIDIA CORP", "cik": "0001045810", "exchange": "Nasdaq"],
            "filings_retrieved_at": filingsRetrieved, "financials_retrieved_at": "2026-11-23T11:00:00Z",
            "filings": [["form": "10-K", "accession": "0001045810-26-000021", "filed_at": "2026-02-25", "document_url": folder + "nvda-20260125.htm"]],
            "annual_metrics": [["id": "revenue", "label": "Revenue", "unit": "USD", "accounting_basis": "US GAAP",
                                "points": [["value": "130497000000", "period_start": "2025-01-27", "period_end": "2026-01-25", "form": "10-K",
                                            "filed_at": "2026-02-25", "accession": "0001045810-26-000021", "filing_url": folder + "nvda-20260125.htm"]]]]
        ]
        // Filings need their retrieval time; a receipt without it carries no filings.
        if filingsRetrieved is NSNull { object["filings"] = [] }
        if includeKey { object["company_profile"] = profile ?? NSNull() }
        return object
    }

    static let validProfile: [String: Any] = [
        "industry": ["code": "3674", "name": "Semiconductors & Related Devices"],
        "former_names": [["name": "NVIDIA CORP/CA", "from": "1998-01-15", "to": "2002-03-04"], ["name": "NVIDIA HOLDINGS", "from": NSNull(), "to": "1998-01-14"]],
        "business_report": ["form": "10-K", "accession": "0001045810-26-000021", "filed_at": "2026-02-25", "document_url": folder + "nvda-20260125.htm"]
    ]

    static func decode(_ object: [String: Any]) -> SECListingDetailReceipt {
        let receipt = try! ResearchJSON.decoder.decode(SECListingDetailReceipt.self, from: JSONSerialization.data(withJSONObject: object))
        try! receipt.validate(expected: listing, now: now)   // the receipt itself must always stay valid
        precondition(receipt.annualMetrics.first?.points.count == 1 && receipt.filings.count == (receipt.filingsRetrievedAt == nil ? 0 : 1),
                     "financials and filings intact")
        return receipt
    }

    static func modified(_ change: (inout [String: Any]) -> Void) -> [String: Any] {
        var profile = validProfile
        change(&profile)
        return profile
    }

    static func main() {
        // Older servers: no key, or null. Financials and filings are unaffected.
        precondition(decode(receipt(profile: nil, includeKey: false)).validatedProfile(now: now) == nil)
        precondition(decode(receipt(profile: nil)).validatedProfile(now: now) == nil)

        // A valid profile.
        guard let profile = decode(receipt(profile: validProfile)).validatedProfile(now: now) else { preconditionFailure("valid profile") }
        precondition(profile.industry == .init(code: "3674", name: "Semiconductors & Related Devices"))
        precondition(profile.formerNames.count == 2 && profile.formerNames[1].from == nil && profile.formerNames[1].to == "1998-01-14")
        precondition(profile.businessReport?.form == "10-K" && profile.businessReport?.filedAt == "2026-02-25")
        // Optional parts can be null or empty.
        let sparse = decode(receipt(profile: ["industry": NSNull(), "former_names": [], "business_report": NSNull()])).validatedProfile(now: now)
        precondition(sparse != nil && sparse?.industry == nil && sparse?.formerNames.isEmpty == true && sparse?.businessReport == nil)

        // Unreadable shapes are ignored without failing the receipt.
        precondition(decode(receipt(profile: "not an object")).validatedProfile(now: now) == nil)
        precondition(decode(receipt(profile: modified { $0["industry"] = ["code": 3674, "name": "x"] })).validatedProfile(now: now) == nil)
        precondition(decode(receipt(profile: modified { $0["former_names"] = NSNull() })).validatedProfile(now: now) == nil)

        // Constraint violations drop the whole profile, never the receipt.
        let invalid: [[String: Any]] = [
            modified { $0["industry"] = ["code": "36745", "name": "Semiconductors"] },
            modified { $0["industry"] = ["code": "36A4", "name": "Semiconductors"] },
            modified { $0["industry"] = ["code": "3674", "name": String(repeating: "x", count: 161)] },
            modified { $0["industry"] = ["code": "3674", "name": "  "] },
            modified { $0["former_names"] = (0..<9).map { ["name": "Name \($0)", "from": NSNull(), "to": NSNull()] } },
            modified { $0["former_names"] = [["name": String(repeating: "n", count: 201), "from": NSNull(), "to": NSNull()]] },
            modified { $0["former_names"] = [["name": "Bad\u{0007}Name", "from": NSNull(), "to": NSNull()]] },
            modified { $0["former_names"] = [["name": "A", "from": "2002-13-01", "to": NSNull()]] },
            modified { $0["former_names"] = [["name": "A", "from": "2005-01-01", "to": "2002-01-01"]] },
            modified { $0["former_names"] = [["name": "A", "from": "2030-01-01", "to": NSNull()]] },
            modified { $0["former_names"] = [["name": "A", "from": NSNull(), "to": NSNull()], ["name": "A", "from": NSNull(), "to": NSNull()]] },
            modified { $0["business_report"] = ["form": "10-K/A", "accession": "0001045810-26-000021", "filed_at": "2026-02-25", "document_url": folder + "nvda-20260125.htm"] },
            modified { $0["business_report"] = ["form": "8-K", "accession": "0001045810-26-000021", "filed_at": "2026-02-25", "document_url": folder + "nvda-20260125.htm"] },
            modified { $0["business_report"] = ["form": "10-K", "accession": "0001045810-26-000021", "filed_at": "2026-02-25",
                                                "document_url": "https://www.sec.gov/Archives/edgar/data/2488/000104581026000021/x.htm"] },
            modified { $0["business_report"] = ["form": "10-K", "accession": "0001045810-26-000099", "filed_at": "2026-02-25", "document_url": folder + "nvda-20260125.htm"] },
            modified { $0["business_report"] = ["form": "10-K", "accession": "0001045810-26-000021", "filed_at": "2026-12-01", "document_url": folder + "nvda-20260125.htm"] },
            modified { $0["business_report"] = ["form": "10-K", "accession": "0001045810-26-000021", "filed_at": "2026-02-25", "document_url": "http://www.sec.gov/x.htm"] },
        ]
        for (index, bad) in invalid.enumerated() {
            precondition(decode(receipt(profile: bad)).validatedProfile(now: now) == nil, "invalid profile \(index) is dropped")
        }
        // The profile inherits the filings retrieval time; without it (or with it in the future) there is no profile.
        precondition(decode(receipt(profile: validProfile, filingsRetrieved: NSNull())).validatedProfile(now: now) == nil)
        // 20-F and 40-F annual reports qualify too.
        for form in ["20-F", "40-F"] {
            precondition(decode(receipt(profile: modified { $0["business_report"] = ["form": form, "accession": "0001045810-26-000021", "filed_at": "2026-02-25",
                                                                                      "document_url": folder + "annual.htm"] })).validatedProfile(now: now) != nil)
        }
        // Memberwise construction (used elsewhere) still works without a profile.
        let built = SECListingDetailReceipt(schemaVersion: "sec-listing-detail-v1", listing: listing, filingsRetrievedAt: nil, financialsRetrievedAt: nil,
                                            filings: [], annualMetrics: [])
        precondition(built.companyProfile == nil && built.validatedProfile(now: now) == nil)

        // Display text: original-report pointers and scoped former-name dates.
        precondition(SECListingAbout.businessGuide(form: "10-K").hasPrefix("Item 1 (Business)") && SECListingAbout.businessGuide(form: "20-F").hasPrefix("Item 4"))
        let locale = Locale(identifier: "en_US")
        precondition(SECListingAbout.dates(from: "1998-01-15", to: "2002-03-04", locale: locale) == "From Jan 15, 1998 to Mar 4, 2002")
        precondition(SECListingAbout.dates(from: nil, to: "1998-01-14", locale: locale) == "Until Jan 14, 1998")
        precondition(SECListingAbout.dates(from: "1998-01-15", to: nil, locale: locale) == "From Jan 15, 1998")
        precondition(SECListingAbout.dates(from: nil, to: nil, locale: locale) == "Dates not reported")

        print("SEC listing profile: absent/null/unreadable profiles leave financials and filings intact; industry, former-name, date, duplicate, form, issuer-URL and retrieval-time constraints; 20-F/40-F; memberwise compatibility; scoped display text passed.")
    }
}
