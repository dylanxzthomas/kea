//
//  EarningsCallViews.swift
//  Kea
//
//  Earnings documents for a company. `IssuerEarningsPeriod` lists bundled links to issuers' own
//  release, webcast and presentation pages. `IssuerEarningsRelease` collects verified earnings
//  releases (revenue, EPS, outlook) from the filing monitor, financial history and listed archive,
//  one per quarter. A set of per-issuer `…PublishedOutlook` types hold management forecasts copied
//  from specific SEC exhibits (with hashes) so a quarter's result can be compared with the earlier
//  forecast. Views: `EarningsCallEntry`, `EarningsDocumentReader` and the outlook sections.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Foundation

/// Links to original earnings materials and filings checked through November 25, 2026.
struct IssuerEarningsPeriod: Identifiable {
    struct Document: Identifiable {
        let title: String
        let url: URL
        var id: URL { url }
    }

    let name: String
    let eventDate: String
    let reportedEnd: String?
    let documents: [Document]
    let isFiling: Bool
    var id: String { name }

    /// Whether this period is the quarter `release` reports: by reported period end when known,
    /// otherwise by event date.
    func matches(_ release: IssuerEarningsRelease) -> Bool {
        if let reportedEnd { return reportedEnd == release.revenue.current.periodEnd }
        return eventDate == String(release.item.publishedAt.prefix(10))
    }

    private init(_ name: String, date: String, origin: String, isFiling: Bool = false, reportedEnd: String? = nil,
                 paths: [(String, String)], filedDocuments: [Document] = []) {
        self.name = name
        self.isFiling = isFiling
        self.reportedEnd = reportedEnd
        eventDate = date
        let primary = paths.compactMap { (title, path) -> Document? in
            guard let url = URL(string: "https://\(origin)/\(path)"), url.host == origin else { return nil }
            return Document(title: title, url: url)
        }
        documents = primary + filedDocuments
    }

    /// The bundled periods for a supported issuer (matched by ticker and CIK), newest first.
    static func forCompany(_ company: ResearchCompany) -> [Self] {
        switch (company.symbol, company.cik) {
        case ("NVDA", "0001045810"):
            return [
                .init("Fiscal 2027 Q3", date: "2026-11-17", origin: "investor.nvidia.com", paths: [
                    ("Earnings release", "news/press-release-details/2026/NVIDIA-Announces-Financial-Results-for-Third-Quarter-Fiscal-2027/"),
                    ("Call webcast", "events-and-presentations/events-and-presentations/event-details/2026/NVIDIA-3rd-Quarter-FY27-Financial-Results/default.aspx"),
                    ("Quarterly presentation", "files/doc_financials/2027/Q327/NVDA-F3Q27-Quarterly-Presentation.pdf"),
                ]),
                .init("Fiscal 2027 Q2", date: "2026-08-26", origin: "investor.nvidia.com", paths: [
                    ("Earnings release", "news/press-release-details/2026/NVIDIA-Announces-Financial-Results-for-Second-Quarter-Fiscal-2027/"),
                    ("Call transcript", "files/content_files/TRANSCRIPT_-NVIDIA-Corp-NVDA-US-Q2-2027-Earnings-Call-26-August-2026-5_00-PM-ET.pdf"),
                ]),
            ]
        case ("AMD", "0000002488"):
            return [
                .init("Fiscal 2026 Q3", date: "2026-11-03", origin: "ir.amd.com", paths: [
                    ("Earnings release", "news-events/press-releases/detail/1303/amd-reports-third-quarter-2026-financial-results"),
                    ("Webcast and transcript", "news-events/ir-calendar/detail/20261103-amd-fiscal-third-quarter-2026-financial-results"),
                ]),
                .init("Fiscal 2026 Q2", date: "2026-08-04", origin: "ir.amd.com", paths: [
                    ("Earnings release", "news-events/press-releases/detail/1295/amd-reports-second-quarter-2026-financial-results"),
                    ("Webcast and transcript", "news-events/ir-calendar/detail/20260804-amd-fiscal-second-quarter-2026-financial-results"),
                ]),
            ]
        case ("ADI", "0000006281"):
            return [
                .init("Fiscal 2026 Q4", date: "2026-11-24", origin: "investor.analog.com", reportedEnd: "2026-10-31", paths: [
                    ("Issuer webcast", "events/event-details/q4-2026-analog-devices-inc-earnings-conference-call"),
                ]),
                .init("Fiscal 2026 Q3", date: "2026-08-19", origin: "investor.analog.com", reportedEnd: "2026-08-01", paths: [
                    ("Earnings release", "news-releases/news-release-details/analog-devices-reports-record-fiscal-third-quarter-2026"),
                    ("Call transcript (PDF)", "static-files/ac142f15-c3fb-44b3-9c2c-4274a48d843a"),
                ]),
            ]
        case ("ADSK", "0000769397"):
            let origin = "investors.autodesk.com"
            return [
                .init("Fiscal 2027 Q3", date: "2026-11-24", origin: origin, reportedEnd: "2026-10-31", paths: [
                    ("Issuer earnings release (PDF)", "static-files/97d63568-ebd8-4880-9c51-ec5eee18dce6"),
                    ("Quarterly presentation (PDF)", "static-files/e278ccaf-fea6-4de9-8706-036ed5b6b333"),
                ]),
                .init("Fiscal 2027 Q2", date: "2026-08-27", origin: origin, reportedEnd: "2026-07-31", paths: [
                    ("Issuer earnings release", "index.php/news-releases/news-release-details/autodesk-inc-announces-fiscal-2027-second-quarter-results"),
                ]),
            ]
        case ("AMAT", "0000006951"):
            return [
                .init("Fiscal 2026 Q4", date: "2026-11-12", origin: "ir.appliedmaterials.com", reportedEnd: "2026-10-25", paths: [
                    ("Issuer webcast", "events/event-details/q4-2026-applied-materials-earnings-conference-call"),
                    ("Call prepared remarks", "static-files/14fd85ae-ff29-4756-879c-c899da301ae6"),
                ]),
            ]
        case ("ALAB", "0001736297"):
            return [
                .init("Fiscal 2026 Q3", date: "2026-11-03", origin: "ir.asteralabs.com", reportedEnd: "2026-09-30", paths: [
                    ("Issuer webcast", "events/event-details/astera-labs-third-quarter-2026-earnings-call"),
                ]),
            ]
        case ("ANET", "0001596532"):
            return [.init("Fiscal 2026 Q3", date: "2026-11-03", origin: "investors.arista.com", reportedEnd: "2026-09-30", paths: [
                ("Earnings release and call details", "Communications/Press-Releases-and-Events/Press-Release-Detail/2026/Arista-Networks-Inc--Reports-Third-Quarter-2026-Financial-Results/default.aspx"),
            ])]
        case ("CLS", "0001030894"):
            return [.init("Fiscal 2026 Q3", date: "2026-10-27", origin: "corporate.celestica.com", reportedEnd: "2026-09-30", paths: [
                ("Issuer webcast, replay and presentations", "events/event-details/q3-2026-financial-results-2026-investor-and-analyst-day"),
            ])]
        case ("CRWD", "0001535527"):
            return [
                .init("Fiscal 2027 Q3", date: "2026-11-23", origin: "ir.crowdstrike.com", reportedEnd: "2026-10-31", paths: [
                    ("Earnings release", "news-releases/news-release-details/crowdstrike-reports-third-quarter-fiscal-year-2027-financial"),
                    ("Earnings and transaction call replay", "events/event-details/crowdstrike-fiscal-third-quarter-2027-results-conference-call"),
                ], filedDocuments: [.init(title: "SEC-filed earnings and transaction call transcript", url: CrowdStrikeRevenueOutlook.transcript)]),
                .init("Fiscal 2027 Q2", date: "2026-08-26", origin: "ir.crowdstrike.com", reportedEnd: "2026-07-31", paths: [
                    ("Earnings release", "news-releases/news-release-details/crowdstrike-reports-second-quarter-fiscal-year-2027-financial"),
                    ("Issuer webcast", "events/event-details/crowdstrike-fiscal-second-quarter-2027-results-conference-call"),
                ]),
                .init("Fiscal 2027 Q1", date: "2026-06-03", origin: "ir.crowdstrike.com", reportedEnd: "2026-04-30", paths: [
                    ("Issuer webcast", "events/event-details/crowdstrike-fiscal-first-quarter-2027-results-conference-call"),
                ]),
                .init("Fiscal 2026 Q4", date: "2026-03-03", origin: "ir.crowdstrike.com", reportedEnd: "2026-01-31", paths: [
                    ("Issuer webcast", "events/event-details/crowdstrike-fiscal-fourth-quarter-2026-results-conference-call"),
                ]),
            ]
        case ("ZS", "0001713683"):
            return [
                .init("Fiscal 2027 Q1", date: "2026-11-23", origin: "ir.zscaler.com", reportedEnd: "2026-10-31", paths: [
                    ("Earnings release", "news-releases/news-release-details/zscaler-announces-first-quarter-fiscal-year-2027-financial"),
                ], filedDocuments: [.init(title: "SEC-filed earnings and transaction call transcript",
                                          url: URL(string: "https://www.sec.gov/Archives/edgar/data/1713683/000110465926131045/tm2630454d4_425.htm")!)]),
                .init("Fiscal 2026 Q4", date: "2026-09-03", origin: "ir.zscaler.com", reportedEnd: "2026-07-31", paths: [
                    ("Earnings release", "news-releases/news-release-details/zscaler-announces-strong-fourth-quarter-and-fiscal-2026"),
                    ("Issuer-hosted call transcript", "static-files/35426053-da65-4e88-b615-d6bf9082e014"),
                ]),
                .init("Fiscal 2026 Q3", date: "2026-05-26", origin: "ir.zscaler.com", reportedEnd: "2026-04-30", paths: [
                    ("Earnings release", "news-releases/news-release-details/zscaler-announces-strong-third-quarter-fiscal-2026-results"),
                ]),
                .init("Fiscal 2026 Q2", date: "2026-02-26", origin: "ir.zscaler.com", reportedEnd: "2026-01-31", paths: [
                    ("Earnings release", "news-releases/news-release-details/zscaler-announces-strong-second-quarter-fiscal-2026-results"),
                ]),
            ]
        case ("DELL", "0001571996"):
            let origin = "investors.delltechnologies.com"
            let transcripts = "_assets/_2d115b668eb9569931e94aa91d9c5fb3/delltechnologies/db/3595"
            return [
                .init("Fiscal 2027 Q3", date: "2026-11-24", origin: origin, reportedEnd: "2026-10-30", paths: [
                    ("Call replay and prepared remarks", "news-events/events/detail/20261124-dell-technologies-fiscal-year-2027-third-quarter-results"),
                ]),
                .init("Fiscal 2027 Q2", date: "2026-09-01", origin: origin, reportedEnd: "2026-07-31", paths: [
                    ("Call transcript (PDF)", "\(transcripts)/34748/webcast_transcript/Q2_FY27_Transcript.pdf"),
                ], filedDocuments: [.init(title: "Issuer webcast replay",
                    url: URL(string: "https://event.webcasts.com/starthere.jsp?ei=1747682&tp_key=d94d9a0909")!)]),
                .init("Fiscal 2027 Q1", date: "2026-05-28", origin: origin, reportedEnd: "2026-05-01", paths: [
                    ("Call transcript (PDF)", "\(transcripts)/34521/webcast_transcript/Q1_FY27_Transcript.pdf"),
                ], filedDocuments: [.init(title: "Issuer webcast replay",
                    url: URL(string: "https://event.webcasts.com/starthere.jsp?ei=1747660&tp_key=82c5169428")!)]),
            ]
        case ("LRCX", "0000707549"):
            return [
                .init("Fiscal 2027 Q1", date: "2026-10-21", origin: "investor.lamresearch.com", reportedEnd: "2026-09-27", paths: [
                    ("Call replay and transcript", "events/event105/"),
                ]),
                .init("Fiscal 2026 Q4", date: "2026-07-29", origin: "investor.lamresearch.com", reportedEnd: "2026-06-28", paths: [
                    ("Call replay and presentation", "events?item=95"),
                ]),
            ]
        case ("IREN", "0001878848"):
            let origin = "iren.gcs-web.com"
            let releases = "news-releases/news-release-details"
            return [
                .init("Fiscal 2027 Q1", date: "2026-11-05", origin: origin, reportedEnd: "2026-09-30", paths: [
                    ("Issuer earnings release", "\(releases)/iren-reports-q1-fy27-results"),
                ], filedDocuments: [
                    .init(title: "Issuer webcast registration", url: URL(string: "https://edge.media-server.com/mmc/p/ym7uqpwj")!),
                ]),
                .init("Fiscal 2026 Q4", date: "2026-08-27", origin: origin, reportedEnd: "2026-06-30", paths: [
                    ("Issuer quarter and full-year results", "\(releases)/iren-reports-fy26-results"),
                    ("Issuer earnings event and presentation", "events/event-details/iren-fy26-results-conference-call"),
                ]),
            ]
        case ("HPE", "0001645590"):
            return [
                .init("Fiscal 2026 Q4", date: "2026-11-23", origin: "www.hpe.com", reportedEnd: "2026-10-31", paths: [
                    ("Earnings release", "us/en/newsroom/press-release/2026/11/hpe-reports-fiscal-2026-fourth-quarter-results.html"),
                    ("Issuer webcast replay", "investor/2026Q4Webcast"),
                ]),
                .init("Fiscal 2026 Q3", date: "2026-09-02", origin: "www.hpe.com", reportedEnd: "2026-07-31", paths: [
                    ("Earnings release", "us/en/newsroom/press-release/2026/09/hpe-reports-fiscal-2026-third-quarter-results.html"),
                ]),
            ]
        case ("PLTR", "0001321655"):
            return [
                .init("Fiscal 2026 Q3", date: "2026-11-02", origin: "www.youtube.com", reportedEnd: "2026-09-30", paths: [
                    ("Company earnings webcast", "watch?v=LUjkWDaubhg"),
                ]),
                .init("Fiscal 2026 Q2", date: "2026-08-03", origin: "www.youtube.com", reportedEnd: "2026-06-30", paths: [
                    ("Company earnings webcast", "watch?v=yTHNjVWnoWo"),
                ]),
                .init("Fiscal 2026 Q1", date: "2026-05-04", origin: "www.youtube.com", reportedEnd: "2026-03-31", paths: [
                    ("Company earnings webcast", "watch?v=1Aghjshi3U8"),
                ]),
                .init("Fiscal 2025 Q4", date: "2026-02-02", origin: "www.youtube.com", reportedEnd: "2025-12-31", paths: [
                    ("Company earnings webcast", "watch?v=qQYAHS0oaiY"),
                ]),
            ]
        case ("WDAY", "0001327811"):
            let origin = "investor.workday.com"
            let releases = "news-and-events/press-releases/news-details/2026"
            return [
                .init("Fiscal 2027 Q3", date: "2026-11-24", origin: origin, reportedEnd: "2026-10-31", paths: [
                    ("Issuer earnings release", "\(releases)/Workday-Announces-Fiscal-2027-Third-Quarter-Financial-Results/default.aspx"),
                    ("Issuer call webcast", "news-and-events/investor-relations-events/event-details/2026/Workday-Q3-FY27-Earnings-Conference-Call-2026-4Gf9087TEJ/default.aspx"),
                ]),
                .init("Fiscal 2027 Q2", date: "2026-08-27", origin: origin, reportedEnd: "2026-07-31", paths: [
                    ("Issuer earnings release", "\(releases)/Workday-Announces-Fiscal-2027-Second-Quarter-Financial-Results/default.aspx"),
                ]),
            ]
        case ("AVGO", "0001730168"):
            return [
                .init("Fiscal 2026 Q3", date: "2026-09-02", origin: "investors.broadcom.com", paths: [
                    ("Earnings release", "news-releases/news-release-details/broadcom-inc-announces-third-quarter-fiscal-year-2026-financial"),
                    ("Call webcast", "events/event-details/q3-2026-broadcom-earnings-conference-call"),
                ]),
                .init("Fiscal 2026 Q2", date: "2026-06-03", origin: "investors.broadcom.com", paths: [
                    ("Earnings release (PDF)", "node/64371/pdf"),
                    ("Call webcast", "events/event-details/q2-2026-broadcom-earnings-conference-call"),
                ]),
            ]
        case ("GOOG", "0001652044"), ("GOOGL", "0001652044"):
            return [
                .init("2026 Q3", date: "2026-10-28", origin: "abc.xyz", paths: [
                    ("Call transcript and webcast", "investor/events/event-details/2026/2026-Q3-Earnings-Call-2026-Ujou16CTw9/"),
                    ("Earnings release", "investor/news/news-details/2026/Alphabet-Announces-Third-Quarter-2026-Results-2026-FCcqxfIfmh/default.aspx"),
                ]),
                .init("2026 Q2", date: "2026-07-22", origin: "abc.xyz", paths: [
                    ("Call transcript and webcast", "investor/events/event-details/2026/2026-Q2-Earnings-Call-2026-GgTAq7Is0z/"),
                    ("Earnings release", "investor/news/news-details/2026/Alphabet-Announces-Second-Quarter-2026-Results-2026-Y3uQ6H4ZJa/default.aspx"),
                ]),
            ]
        case ("MSFT", "0000789019"):
            return [
                .init("Fiscal 2027 Q1", date: "2026-10-28", origin: "www.microsoft.com", reportedEnd: "2026-09-30", paths: [
                    ("Call transcript and webcast", "en-us/investor/events/fy-2027/earnings-fy-2027-q1"),
                    ("Issuer earnings release", "en-us/investor/earnings/fy-2027-q1/press-release-webcast/"),
                ]),
                .init("Fiscal 2026 Q4", date: "2026-07-29", origin: "www.microsoft.com", reportedEnd: "2026-06-30", paths: [
                    ("Call transcript and webcast", "en-us/investor/events/fy-2026/earnings-fy-2026-q4"),
                ]),
                .init("Fiscal 2026 Q3", date: "2026-04-29", origin: "www.microsoft.com", reportedEnd: "2026-03-31", paths: [
                    ("Call transcript and webcast", "en-us/investor/events/fy-2026/earnings-fy-2026-q3"),
                ]),
                .init("Fiscal 2026 Q2", date: "2026-01-28", origin: "www.microsoft.com", reportedEnd: "2025-12-31", paths: [
                    ("Call transcript and webcast", "en-us/investor/events/fy-2026/earnings-fy-2026-q2"),
                ]),
            ]
        case ("AAPL", "0000320193"):
            return [
                .init("Fiscal 2026 Q4", date: "2026-11-02", origin: "www.apple.com", paths: [
                    ("Earnings release", "newsroom/2026/11/apple-reports-fourth-quarter-results/"),
                    ("Financial statements", "newsroom/pdfs/fy2026q4/FY26_Q4_Consolidated_Financial_Statements.pdf"),
                ]),
                .init("Fiscal 2026 Q3", date: "2026-07-30", origin: "www.apple.com", paths: [
                    ("Earnings release", "newsroom/2026/07/apple-reports-third-quarter-results/"),
                ]),
            ]
        case ("TSM", "0001046179"):
            return [
                .init("2026 Q3", date: "2026-10-15", origin: "investor.tsmc.com", paths: [
                    ("Quarterly results, transcript and replay", "english/quarterly-results/2026/q3"),
                ]),
                .init("2026 Q2", date: "2026-07-16", origin: "investor.tsmc.com", paths: [
                    ("Quarterly results, transcript and replay", "english/quarterly-results/2026/q2"),
                ]),
                .init("2026 Q1", date: "2026-04-16", origin: "investor.tsmc.com", paths: [
                    ("Quarterly results and transcript", "english/quarterly-results/2026/q1"),
                ]),
                .init("2025 Q4", date: "2026-01-15", origin: "investor.tsmc.com", paths: [
                    ("Quarterly results, transcript and replay", "english/quarterly-results/2025/q4"),
                ]),
            ]
        case ("ANT", "0002130357"):
            return [.init("IPO prospectus", date: "2026-11-19", origin: "www.sec.gov", isFiling: true, paths: [
                ("Final prospectus · financial disclosures through September 2026", "Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm"),
            ])]
        default:
            return []
        }
    }
}

// MARK: - Verified earnings releases

/// One quarter's verified earnings release: revenue, and when present diluted EPS, outlook,
/// Broadcom guidance and operating income, plus comparisons with earlier guidance.
struct IssuerEarningsRelease: Identifiable {
    let item: OwnerFilingWatch.Item
    let revenue: OwnerFilingWatch.VerifiedRevenue
    let eps: OwnerFilingWatch.VerifiedEPS?
    let outlook: OwnerFilingWatch.VerifiedOutlook?
    /// Broadcom's own approximate revenue point for the next quarter, from this release. Nil when absent, unverified, or
    /// when the archive and monitor copies of this release disagree.
    var guidance: OwnerFilingWatch.VerifiedBroadcomGuidance? = nil
    /// This quarter's actual revenue against an earlier release's guidance for exactly this quarter.
    var priorGuidance: GuidanceComparison? = nil
    var priorOutlook: OutlookComparison? = nil
    var operatingIncome: OwnerFilingWatch.VerifiedOperatingIncome? = nil

    var id: String { item.eventId }

    /// Actual USD revenue against a single earlier management point for the same exact quarter end. No range is
    /// invented around the point, and non-GAAP margin guidance is never compared with reported results.
    struct GuidanceComparison: Equatable {
        let actualMillions: Decimal
        let guidedMillions: Decimal
        let periodEnd: String
        let guidancePublishedAt: String
        let guidanceExhibit: URL
        var differenceMillions: Decimal { actualMillions - guidedMillions }
    }

    /// Actual revenue (and optionally GAAP diluted EPS) against an earlier forecast range for the
    /// same quarter. `differenceFromRange` is zero inside the range.
    struct OutlookComparison: Equatable {
        struct EPS: Equatable {
            let actual: Decimal
            let range: ClosedRange<Decimal>

            var position: String {
                if actual > range.upperBound { return "Above" }
                if actual < range.lowerBound { return "Below" }
                return range.lowerBound == range.upperBound ? "At" : "Within"
            }
        }

        let actualMillions: Decimal
        let forecastMillions: ClosedRange<Decimal>
        let periodEnd: String
        let currency: String?
        let issuedAt: String
        let exhibit: URL
        var eps: EPS? = nil
        var approximateForecast = false

        var differenceFromRange: Decimal {
            if actualMillions > forecastMillions.upperBound { return actualMillions - forecastMillions.upperBound }
            if actualMillions < forecastMillions.lowerBound { return actualMillions - forecastMillions.lowerBound }
            return 0
        }
    }

    /// "USD 29.591B" from reported millions; "+USD 191M" for a signed difference.
    static func usd(_ millions: Decimal, signed: Bool = false, locale: Locale) -> String {
        let magnitude = abs(millions)
        let billions = magnitude >= 1_000
        let digits = (billions ? magnitude / 1_000 : magnitude).formatted(.number.precision(.fractionLength(0...3)).locale(locale))
        let sign = millions < 0 ? "-" : signed && millions > 0 ? "+" : ""
        return "\(sign)USD \(digits)\(billions ? "B" : "M")"
    }

    /// True once the guided quarter has ended: a dated, expired forecast kept for research.
    static func expired(_ guidance: OwnerFilingWatch.VerifiedBroadcomGuidance, now: Date) -> Bool {
        guard let end = OwnerFinancialHistory.calendarDay(guidance.targetPeriodEnd) else { return true }
        return now >= end.addingTimeInterval(86_400)
    }

    /// An earlier point qualifies only from a different, earlier release published before that quarter ended, for the
    /// same exact target period end, in USD. Conflicting points for the same quarter give no comparison.
    static func comparison(for release: Self, among releases: [Self]) -> GuidanceComparison? {
        guard release.item.symbol == "AVGO", release.revenue.currency == "USD",
              let published = OwnerFilingCheckValidator.timestamp(release.item.publishedAt, dateAllowed: true),
              let quarterEnd = OwnerFinancialHistory.calendarDay(release.revenue.current.periodEnd) else { return nil }
        let candidates = releases.compactMap { other -> (Self, OwnerFilingWatch.VerifiedBroadcomGuidance, Date)? in
            guard other.item.eventId != release.item.eventId, let point = other.guidance,
                  point.targetPeriodEnd == release.revenue.current.periodEnd,
                  let issued = OwnerFilingCheckValidator.timestamp(other.item.publishedAt, dateAllowed: true),
                  issued < published, issued < quarterEnd else { return nil }
            return (other, point, issued)
        }
        guard Set(candidates.map(\.1.approximateRevenueMillions)).count == 1,
              let recent = candidates.max(by: { ($0.2, $0.0.id) < ($1.2, $1.0.id) }) else { return nil }
        return GuidanceComparison(actualMillions: release.revenue.current.amountMillions, guidedMillions: recent.1.approximateRevenueMillions,
                                  periodEnd: release.revenue.current.periodEnd, guidancePublishedAt: recent.0.item.publishedAt,
                                  guidanceExhibit: recent.1.exhibit)
    }

    static func nvidiaComparison(for release: Self, among releases: [Self]) -> OutlookComparison? {
        guard release.item.symbol == "NVDA", let current = release.outlook?.reportedFiscalPeriod,
              let quarterEnd = OwnerFinancialHistory.calendarDay(release.revenue.current.periodEnd) else { return nil }
        let candidates = releases.compactMap { prior -> OutlookComparison? in
            guard prior.item.symbol == "NVDA", prior.id != release.id, let forecast = prior.outlook,
                  forecast.reportedFiscalPeriod?.next == current, forecast.currency == release.revenue.currency,
                  let issued = OwnerFilingCheckValidator.timestamp(prior.item.publishedAt, dateAllowed: true), issued < quarterEnd,
                  let priorEnd = OwnerFinancialHistory.calendarDay(prior.revenue.current.periodEnd),
                  (84.0 * 86_400...105.0 * 86_400).contains(quarterEnd.timeIntervalSince(priorEnd)) else { return nil }
            return .init(actualMillions: release.revenue.current.amountMillions, forecastMillions: forecast.revenueMillions,
                         periodEnd: release.revenue.current.periodEnd, currency: forecast.currency,
                         issuedAt: prior.item.publishedAt, exhibit: forecast.exhibit)
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func outlooksDisagree(_ a: OwnerFilingWatch.VerifiedOutlook?, _ b: OwnerFilingWatch.VerifiedOutlook?) -> Bool {
        guard let a, let b else { return false }
        return a.exhibit != b.exhibit || a.currency != b.currency || a.fiscalYear != b.fiscalYear || a.fiscalQuarter != b.fiscalQuarter
            || a.revenueMillions != b.revenueMillions || a.additionalWeek != b.additionalWeek
            || a.excludesChinaDataCenterCompute != b.excludesChinaDataCenterCompute
            || (a.reportedFiscalPeriod != nil && b.reportedFiscalPeriod != nil && a.reportedFiscalPeriod != b.reportedFiscalPeriod)
            || (a.grossMargin != nil && b.grossMargin != nil && a.grossMargin != b.grossMargin)
    }

    /// Two copies of one release disagree when any guidance field differs; retrieval metadata may differ.
    static func guidanceConflicts(_ first: OwnerFilingWatch.BroadcomGuidanceWire?, _ second: OwnerFilingWatch.BroadcomGuidanceWire?) -> Bool {
        guard let first, let second else { return false }
        func number(_ value: String?) -> Decimal? {
            guard let value, value.range(of: #"\A[0-9]{1,7}(?:\.[0-9]{1,3})?\z"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        }
        return first.schemaVersion != second.schemaVersion || first.exhibitUrl != second.exhibitUrl || first.currency != second.currency
            || first.reportedPeriodEnd != second.reportedPeriodEnd || first.targetPeriodEnd != second.targetPeriodEnd
            || first.fiscalYear != second.fiscalYear || first.fiscalQuarter != second.fiscalQuarter
            || number(first.approximateRevenueMillions) != number(second.approximateRevenueMillions)
            || (first.nonGaapOperatingMargin == nil) != (second.nonGaapOperatingMargin == nil)
            || number(first.nonGaapOperatingMargin) != number(second.nonGaapOperatingMargin)
    }

    /// Whether the filing monitor verifies revenue for this issuer (GOOGL shares GOOG's entry).
    static func supports(_ company: ResearchCompany) -> Bool {
        OwnerFilingWatch.reportedRevenueIssuers[company.symbol == "GOOGL" ? "GOOG" : company.symbol] == company.cik
    }

    /// Up to `displayLimit` most recent quarters, merged from every source. Copies of one release
    /// are combined; if they disagree on guidance or outlook, that part is dropped. Otherwise a
    /// later release for a quarter replaces an earlier one. `openingReleaseID` is always included.
    static func recent(for company: ResearchCompany, history: OwnerFinancialHistory?,
                       watch: OwnerFilingWatch?, now: Date, listedArchive: [OwnerFilingWatch.Item] = [],
                       openingReleaseID: String? = nil, openingReceipt: OwnerFilingWatch.Item? = nil,
                       displayLimit: Int = IncludedListedEarnings.recentLimit) -> [Self] {
        guard supports(company) else { return [] }
        let filed = history?.symbol == company.symbol && history?.cik == company.cik ? history?.earningsReleases ?? [] : []
        var byQuarter: [String: Self] = [:]
        var conflicted = Set<String>()
        var conflictingOutlooks = Set<String>()
        var guidanceWires: [String: OwnerFilingWatch.BroadcomGuidanceWire] = [:]
        let opening = openingReceipt.flatMap { $0.eventId == openingReleaseID ? [$0] : nil } ?? []
        for item in opening + filed + (watch?.items ?? []) + listedArchive {
            guard OwnerFilingWatch.reportedRevenueIssuers[item.symbol] == company.cik,
                  let revenue = item.verifiedRevenue(now: now) else { continue }
            let key = revenue.current.periodEnd
            let eps = item.verifiedDilutedEPS(now: now)
            let outlook = item.verifiedOutlook(now: now)
            let guidance = item.verifiedBroadcomGuidance(now: now)
            let operatingIncome = item.verifiedOperatingIncome(now: now)
            if let previous = byQuarter[key] {
                guard let earlier = OwnerFilingCheckValidator.timestamp(previous.item.publishedAt, dateAllowed: true),
                      let later = OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true) else { continue }
                if item.eventId == previous.item.eventId && item.publishedAt == previous.item.publishedAt
                    && revenue.exhibit == previous.revenue.exhibit && revenue.currency == previous.revenue.currency
                    && revenue.current == previous.revenue.current && revenue.prior == previous.revenue.prior {
                    // Archive and monitor copies of one release: a guidance conflict drops only the guidance.
                    if guidanceConflicts(guidanceWires[item.eventId], item.reportedGuidance)
                        || (previous.guidance != nil && guidance != nil && previous.guidance != guidance) {
                        conflicted.insert(item.eventId)
                    }
                    if guidanceWires[item.eventId] == nil { guidanceWires[item.eventId] = item.reportedGuidance }
                    let merged = conflicted.contains(item.eventId) ? nil : previous.guidance ?? guidance
                    if outlooksDisagree(previous.outlook, outlook) { conflictingOutlooks.insert(item.eventId) }
                    let richer = outlook?.reportedFiscalPeriod != nil && previous.outlook?.reportedFiscalPeriod == nil
                        ? outlook : previous.outlook ?? outlook
                    let sameCapture = previous.revenue.sourceSHA256 == revenue.sourceSHA256
                    var income = previous.operatingIncome
                    if sameCapture, let operatingIncome {
                        income = income == nil || income == operatingIncome ? operatingIncome : nil
                    }
                    byQuarter[key] = Self(item: previous.item, revenue: previous.revenue,
                                         eps: previous.eps ?? (sameCapture ? eps : nil),
                                         outlook: conflictingOutlooks.contains(item.eventId) ? nil : richer,
                                         guidance: merged, operatingIncome: income)
                    continue
                }
                guard previous.id != openingReleaseID, item.eventId == openingReleaseID || later > earlier else { continue }
            }
            if guidanceWires[item.eventId] == nil { guidanceWires[item.eventId] = item.reportedGuidance }
            byQuarter[key] = Self(item: item, revenue: revenue, eps: eps, outlook: outlook, guidance: guidance, operatingIncome: operatingIncome)
        }
        let all = Array(byQuarter.values)
        let ordered = byQuarter.keys.sorted(by: >)
        var display = Array(ordered.prefix(displayLimit))
        if let openingReleaseID, let selected = ordered.first(where: { byQuarter[$0]?.id == openingReleaseID }), !display.contains(selected) {
            display.append(selected)
        }
        return display.compactMap { key in
            guard var release = byQuarter[key] else { return nil }
            release.priorGuidance = comparison(for: release, among: all)
            release.priorOutlook = nvidiaComparison(for: release, among: all)
            return release
        }
    }
}

// MARK: - Published management outlooks (bundled)

/// AMD's next-quarter revenue range (midpoint ± spread) and non-GAAP gross margin, from four
/// bundled releases. `comparison` checks a quarter against the outlook issued one release earlier.
struct AMDPublishedOutlook {
    let filedAt: String
    let exhibit: URL
    let targetQuarter: Int
    let revenueMillions: ClosedRange<Decimal>
    let nonGAAPGrossMargin: Decimal?

    private struct Source {
        let accession: String
        let published: String
        let reportedEnd: String
        let upcoming: AMDPublishedOutlook

        init(accession: String, filename: String, published: String, reportedEnd: String,
             quarter: Int, midpoint: Decimal, spread: Decimal, margin: Decimal?) {
            self.accession = accession
            self.published = published
            self.reportedEnd = reportedEnd
            let folder = accession.replacingOccurrences(of: "-", with: "")
            let original = URL(string: "https://www.sec.gov/Archives/edgar/data/2488/\(folder)/\(filename)")!
            upcoming = AMDPublishedOutlook(filedAt: published, exhibit: original, targetQuarter: quarter,
                                          revenueMillions: (midpoint - spread)...(midpoint + spread), nonGAAPGrossMargin: margin)
        }

        func matches(_ release: IssuerEarningsRelease) -> Bool {
            release.item.symbol == "AMD" && release.id == "sec:0000002488:\(accession)"
                && release.revenue.currency == "USD" && release.revenue.current.periodEnd == reportedEnd
                && release.revenue.exhibit == upcoming.exhibit && release.item.publishedAt.prefix(10) == published
        }
    }

    private static let sources = [
        Source(accession: "0000002488-26-000014", filename: "q42025991.htm", published: "2026-02-03", reportedEnd: "2025-12-27",
               quarter: 1, midpoint: 9_800, spread: 300, margin: nil),
        Source(accession: "0000002488-26-000072", filename: "q12026991.htm", published: "2026-05-05", reportedEnd: "2026-03-28",
               quarter: 2, midpoint: 11_200, spread: 300, margin: 56),
        Source(accession: "0000002488-26-000121", filename: "q22026991.htm", published: "2026-08-04", reportedEnd: "2026-06-27",
               quarter: 3, midpoint: 13_000, spread: 300, margin: 56),
        Source(accession: "0000002488-26-000188", filename: "q32026991.htm", published: "2026-11-03", reportedEnd: "2026-09-26",
               quarter: 4, midpoint: 17_000, spread: 510, margin: 55),
    ]

    static func next(for release: IssuerEarningsRelease) -> Self? { sources.first { $0.matches(release) }?.upcoming }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        guard let index = sources.firstIndex(where: { $0.matches(release) }), index > 0 else { return nil }
        let forecast = sources[index - 1].upcoming
        guard forecast.filedAt < release.revenue.current.periodEnd else { return nil }
        return .init(actualMillions: release.revenue.current.amountMillions, forecastMillions: forecast.revenueMillions,
                     periodEnd: release.revenue.current.periodEnd, currency: "USD", issuedAt: forecast.filedAt, exhibit: forecast.exhibit)
    }
}

/// CrowdStrike's next-quarter revenue and ending ARR ranges from two bundled releases.
struct CrowdStrikeRevenueOutlook {
    static let listingID = "0001535527:CRWD:Nasdaq"
    static let transcript = URL(string: "https://www.sec.gov/Archives/edgar/data/1535527/000110465926131045/tm2630454d4_425.htm")!

    let issuedAt: String
    let exhibit: URL
    let fiscalQuarter: Int
    let targetEnd: String
    let revenueMillions: ClosedRange<Decimal>
    let recurringRevenueMillions: ClosedRange<Decimal>

    private static let published = [
        Self(issuedAt: "2026-08-26",
             exhibit: URL(string: "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000029/crwd-20260826xex991.htm")!,
             fiscalQuarter: 3, targetEnd: "2026-10-31", revenueMillions: (Decimal(15_232) / 10)...(Decimal(15_292) / 10),
             recurringRevenueMillions: (Decimal(61_844) / 10)...(Decimal(61_884) / 10)),
        Self(issuedAt: "2026-11-23",
             exhibit: URL(string: "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000035/crwd-20261123xex991.htm")!,
             fiscalQuarter: 4, targetEnd: "2027-01-31", revenueMillions: (Decimal(16_381) / 10)...(Decimal(16_441) / 10),
             recurringRevenueMillions: (Decimal(67_122) / 10)...(Decimal(67_162) / 10)),
    ]

    static func recorded(for listing: SECListing, on issueDay: String) -> Self? {
        guard listing.id == listingID else { return nil }
        return published.first { $0.issuedAt == issueDay }
    }

    static func comparison(for listing: SECListing, periodEnd: String, filedAt: String,
                           actualRevenueUSD: Decimal) -> IssuerEarningsRelease.OutlookComparison? {
        guard actualRevenueUSD > 0, let prior = earlier(for: listing, periodEnd: periodEnd, filedAt: filedAt) else { return nil }
        return .init(actualMillions: actualRevenueUSD / 1_000_000, forecastMillions: prior.revenueMillions,
                     periodEnd: periodEnd, currency: "USD", issuedAt: prior.issuedAt, exhibit: prior.exhibit)
    }

    static func earlier(for listing: SECListing, periodEnd: String, filedAt: String) -> Self? {
        guard listing.id == listingID, periodEnd < filedAt else { return nil }
        return published.first { $0.targetEnd == periodEnd && $0.issuedAt < periodEnd }
    }
}

/// CrowdStrike's ending and net new ARR per quarter from bundled 10-Q/10-K filings, shown only
/// after the filing date.
struct CrowdStrikeRecurringRevenue {
    let periodEnd: String
    let priorEnd: String
    let filedAt: String
    let filing: URL
    let ending: Decimal
    let priorEnding: Decimal
    let netNew: Decimal
    let priorNetNew: Decimal?
    let netNewSource: URL?

    private init(_ periodEnd: String, _ priorEnd: String, filedAt: String, accession: String,
                 endingThousands: Int, priorEndingThousands: Int, netNewTenths: Int, priorNetNewTenths: Int? = nil,
                 netNewSource: URL? = nil) {
        self.periodEnd = periodEnd
        self.priorEnd = priorEnd
        self.filedAt = filedAt
        let suffix = periodEnd.replacingOccurrences(of: "-", with: "")
        filing = URL(string: "https://www.sec.gov/Archives/edgar/data/1535527/\(accession)/crwd-\(suffix).htm")!
        ending = Decimal(endingThousands) / 1_000
        priorEnding = Decimal(priorEndingThousands) / 1_000
        netNew = Decimal(netNewTenths) / 10
        priorNetNew = priorNetNewTenths.map { Decimal($0) / 10 }
        self.netNewSource = netNewSource
    }

    private static let filed = [
        Self("2026-10-31", "2025-10-31", filedAt: "2026-11-23", accession: "000153552726000038",
             endingThousands: 6_260_640, priorEndingThousands: 4_922_006, netNewTenths: 4_192, priorNetNewTenths: 2_653),
        Self("2026-07-31", "2025-07-31", filedAt: "2026-08-27", accession: "000153552726000031",
             endingThousands: 5_841_421, priorEndingThousands: 4_656_682, netNewTenths: 3_328, priorNetNewTenths: 2_211),
        Self("2026-04-30", "2025-04-30", filedAt: "2026-06-04", accession: "000153552726000025",
             endingThousands: 5_508_596, priorEndingThousands: 4_435_596, netNewTenths: 2_558, priorNetNewTenths: 1_938),
        Self("2026-01-31", "2025-01-31", filedAt: "2026-03-05", accession: "000153552726000010",
             endingThousands: 5_252_751, priorEndingThousands: 4_241_838, netNewTenths: 3_307,
             netNewSource: URL(string: "https://www.sec.gov/Archives/edgar/data/1535527/000153552726000007/crwd-20260303xex991.htm")),
    ]

    static func report(for listing: SECListing, periodEnd: String, now: Date) -> Self? {
        guard listing.id == CrowdStrikeRevenueOutlook.listingID else { return nil }
        return filed.first { $0.periodEnd == periodEnd && OwnerFinancialHistory.calendarDay($0.filedAt).map { $0 <= now } == true }
    }

    static func change(_ amount: Decimal, from prior: Decimal) -> Decimal { (amount / prior - 1) * 100 }
}

/// A management forecast: the next period's revenue (and optionally EPS) range and an optional
/// full-year range, compared with the previous full-year range when one exists.
struct PublishedManagementOutlook {
    struct Period {
        enum EPSBasis { case gaap, nonGAAP }
        enum RevenueMeasure: String { case total = "Revenue", subscription = "Subscription revenue" }
        let label: String
        let revenueMeasure: RevenueMeasure
        let revenueMillions: ClosedRange<Decimal>
        let dilutedEPS: ClosedRange<Decimal>?
        let epsBasis: EPSBasis
        let approximateRevenue: Bool
        let approximateEPS: Bool

        init(_ label: String, revenue: ClosedRange<Decimal>, epsCents: ClosedRange<Int>? = nil, epsBasis: EPSBasis = .gaap,
             approximateRevenue: Bool = false, approximateEPS: Bool = false, revenueMeasure: RevenueMeasure = .total) {
            self.label = label
            self.revenueMeasure = revenueMeasure
            revenueMillions = revenue
            dilutedEPS = epsCents.map { (Decimal($0.lowerBound) / 100)...(Decimal($0.upperBound) / 100) }
            self.epsBasis = epsBasis
            self.approximateRevenue = approximateRevenue
            self.approximateEPS = approximateEPS
        }
    }

    struct PriorAnnual {
        let period: Period
        let issuedAt: String
        let exhibit: URL
    }

    let issuedAt: String
    let exhibit: URL
    let target: Period
    let annual: Period?
    var currency: String? = "USD"
    var priorAnnual: PriorAnnual? = nil

    var distanceFromPriorAnnual: Decimal? {
        guard let current = annual?.revenueMillions, let previous = priorAnnual?.period.revenueMillions else { return nil }
        if current.lowerBound > previous.upperBound { return current.lowerBound - previous.upperBound }
        if current.upperBound < previous.lowerBound { return current.upperBound - previous.lowerBound }
        return nil
    }
}

/// One bundled release the outlook was copied from. `matches` requires the release's accession,
/// date, currency, period end, exhibit URL and SHA-256 all to agree.
struct PublishedManagementOutlookSource {
    let symbol: String
    let cik: String
    let accession: String
    let reportedEnd: String
    let targetEnd: String?
    let sha256: String
    let annualComparisonBasis: String?
    let outlook: PublishedManagementOutlook

    init(symbol: String, cik: String, _ accession: String, filename: String, issued: String, reportedEnd: String,
         targetEnd: String?, sha256: String, target: PublishedManagementOutlook.Period,
         annual: PublishedManagementOutlook.Period? = nil, currency: String? = "USD",
         annualComparisonBasis: String? = nil) {
        self.symbol = symbol
        self.cik = cik
        self.accession = accession
        self.reportedEnd = reportedEnd
        self.targetEnd = targetEnd
        self.sha256 = sha256
        self.annualComparisonBasis = annualComparisonBasis
        let folder = accession.replacingOccurrences(of: "-", with: "")
        let exhibit = URL(string: "https://www.sec.gov/Archives/edgar/data/\(Int(cik)!)/\(folder)/\(filename)")!
        outlook = .init(issuedAt: issued, exhibit: exhibit, target: target, annual: annual, currency: currency)
    }

    func matches(_ release: IssuerEarningsRelease) -> Bool {
        release.item.symbol == symbol && release.id == "sec:\(cik):\(accession)"
            && release.item.publishedAt.prefix(10) == outlook.issuedAt
            && release.revenue.currency == outlook.currency && release.revenue.current.periodEnd == reportedEnd
            && release.revenue.exhibit == outlook.exhibit && release.revenue.sourceSHA256 == sha256
    }

    /// The outlook from this release, with the latest earlier full-year outlook on the same basis.
    static func latest(for release: IssuerEarningsRelease, sources: [Self]) -> PublishedManagementOutlook? {
        guard let selected = sources.first(where: { $0.matches(release) }) else { return nil }
        var outlook = selected.outlook
        if let annual = outlook.annual, let basis = selected.annualComparisonBasis,
           let prior = sources.filter({ source in
               source.cik == selected.cik && source.outlook.issuedAt < outlook.issuedAt
                   && source.outlook.annual?.label == annual.label
                   && source.outlook.annual?.revenueMeasure == annual.revenueMeasure
                   && source.outlook.currency == outlook.currency && source.annualComparisonBasis == basis
           }).max(by: { $0.outlook.issuedAt < $1.outlook.issuedAt }), let period = prior.outlook.annual {
            outlook.priorAnnual = .init(period: period, issuedAt: prior.outlook.issuedAt, exhibit: prior.outlook.exhibit)
        }
        return outlook
    }

    /// This quarter's actual result against the outlook that targeted it, issued before the quarter
    /// ended. EPS is compared only on a GAAP basis from the same exhibit.
    static func comparison(for release: IssuerEarningsRelease, sources: [Self]) -> IssuerEarningsRelease.OutlookComparison? {
        guard let selected = sources.first(where: { $0.matches(release) }),
              let prior = sources.first(where: { $0.targetEnd == selected.reportedEnd && $0.cik == selected.cik
                  && $0.outlook.currency == selected.outlook.currency && $0.outlook.target.revenueMeasure == .total }),
              prior.outlook.issuedAt < selected.reportedEnd else { return nil }
        let quote = prior.outlook
        let eps = release.eps.flatMap { eps -> IssuerEarningsRelease.OutlookComparison.EPS? in
            guard quote.target.epsBasis == .gaap, let range = quote.target.dilutedEPS,
                  eps.currency == quote.currency, eps.exhibit == selected.outlook.exhibit, eps.current.end == selected.reportedEnd else { return nil }
            return .init(actual: eps.current.amount, range: range)
        }
        return .init(actualMillions: release.revenue.current.amountMillions, forecastMillions: quote.target.revenueMillions,
                     periodEnd: selected.reportedEnd, currency: quote.currency, issuedAt: quote.issuedAt, exhibit: quote.exhibit,
                     eps: eps, approximateForecast: quote.target.approximateRevenue)
    }
}

/// Autodesk outlooks from bundled releases.
enum AutodeskPublishedOutlook {
    private static let sources = [
        PublishedManagementOutlookSource(symbol: "ADSK", cik: "0000769397", "0000769397-26-000010", filename: "q426pressrelease.htm",
            issued: "2026-02-26", reportedEnd: "2026-01-31", targetEnd: "2026-04-30",
            sha256: "e895a74316d1da057978ee08447e195953c7b5b37cffe8d56e2e906204dd9254",
            target: .init("Fiscal 2027 Q1", revenue: 1_885...1_900, epsCents: 168...183),
            annual: .init("Fiscal 2027 full year", revenue: 8_100...8_170, epsCents: 776...839), currency: nil),
        PublishedManagementOutlookSource(symbol: "ADSK", cik: "0000769397", "0000769397-26-000041", filename: "q127pressrelease.htm",
            issued: "2026-05-28", reportedEnd: "2026-04-30", targetEnd: "2026-07-31",
            sha256: "a5dc5f81bf530e148d363f738002eeb9449cd04d1c2de10ddef0b537ea52d578",
            target: .init("Fiscal 2027 Q2", revenue: 2_005...2_015, epsCents: 184...197),
            annual: .init("Fiscal 2027 full year", revenue: 8_155...8_215, epsCents: 807...863), currency: nil),
        PublishedManagementOutlookSource(symbol: "ADSK", cik: "0000769397", "0000769397-26-000059", filename: "q227pressrelease.htm",
            issued: "2026-08-27", reportedEnd: "2026-07-31", targetEnd: "2026-10-31",
            sha256: "a9fb725b88652999bca9dfbe114f662c37fc3d43523dc31696adace82e1219be",
            target: .init("Fiscal 2027 Q3", revenue: 2_125...2_140, epsCents: 157...187),
            annual: .init("Fiscal 2027 full year", revenue: 8_295...8_345, epsCents: 789...872), currency: nil,
            annualComparisonBasis: "Includes MaintainX"),
        PublishedManagementOutlookSource(symbol: "ADSK", cik: "0000769397", "0000769397-26-000069", filename: "q327pressrelease.htm",
            issued: "2026-11-24", reportedEnd: "2026-10-31", targetEnd: "2027-01-31",
            sha256: "01a2abe0b936cc29028accdd2212d221fca3ff7721819feaf91fe4e0b0b39c34",
            target: .init("Fiscal 2027 Q4", revenue: 2_220...2_235, epsCents: 264...302),
            annual: .init("Fiscal 2027 full year", revenue: 8_360...8_375, epsCents: 998...1_035), currency: nil,
            annualComparisonBasis: "Includes MaintainX"),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        PublishedManagementOutlookSource.latest(for: release, sources: sources)
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources)
    }
}

/// Palantir outlooks from bundled releases.
enum PalantirPublishedOutlook {
    private static let sources = [
        source("0001321655-26-000004", filename: "a2025q4ex991earningsrelease.htm", issued: "2026-02-02",
               reportedEnd: "2025-12-31", targetEnd: "2026-03-31", sha256: "6a66cae1f57d00f9757f6aeb642c1ab43a21a9c3211cf3411a164e17cf622d0a",
               quarter: "Q1", revenue: 1_532...1_536, annual: 7_182...7_198),
        source("0001321655-26-000026", filename: "a2026q1ex991pressrelease.htm", issued: "2026-05-04",
               reportedEnd: "2026-03-31", targetEnd: "2026-06-30", sha256: "c7b592b664caa328d95563e85695a1983878e0e6a3693a3226b76eb3f17fb8c5",
               quarter: "Q2", revenue: 1_797...1_801, annual: 7_650...7_662),
        source("0001321655-26-000039", filename: "a2026q2ex991pressrelease.htm", issued: "2026-08-03",
               reportedEnd: "2026-06-30", targetEnd: "2026-09-30", sha256: "8c53586c796fd6c04d3a4ceb769b6f38f502dc15133d9012a55c03ff5d99be38",
               quarter: "Q3", revenue: 2_160...2_164, annual: 8_150...8_158),
        source("0001321655-26-000045", filename: "a2026q3ex991pressrelease.htm", issued: "2026-11-02",
               reportedEnd: "2026-09-30", targetEnd: "2026-12-31", sha256: "2dcad0349692a60cec32ddc1ec12700544c85ae4691472b641f0d9c377137ca5",
               quarter: "Q4", revenue: 2_649...2_653, annual: 8_530...8_534),
    ]

    private static func source(_ accession: String, filename: String, issued: String, reportedEnd: String,
                               targetEnd: String, sha256: String, quarter: String, revenue: ClosedRange<Decimal>,
                               annual: ClosedRange<Decimal>) -> PublishedManagementOutlookSource {
        .init(symbol: "PLTR", cik: "0001321655", accession, filename: filename, issued: issued, reportedEnd: reportedEnd,
              targetEnd: targetEnd, sha256: sha256, target: .init("Fiscal 2026 \(quarter)", revenue: revenue),
              annual: .init("Fiscal 2026 full year", revenue: annual), currency: nil, annualComparisonBasis: "2026 total revenue")
    }

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        PublishedManagementOutlookSource.latest(for: release, sources: sources)
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources)
    }
}

/// Microsoft outlooks from bundled releases.
enum MicrosoftPublishedOutlook {
    private struct Source {
        let accession: String
        let reportedEnd: String
        let targetEnd: String
        let sha256: String
        let outlook: PublishedManagementOutlook

        init(_ accession: String, reportedEnd: String, targetEnd: String, issued: String,
             call: String, sha256: String, target: PublishedManagementOutlook.Period) {
            self.accession = accession
            self.reportedEnd = reportedEnd
            self.targetEnd = targetEnd
            self.sha256 = sha256
            outlook = .init(issuedAt: issued, exhibit: URL(string: "https://www.microsoft.com/en-us/investor/events/\(call)")!,
                            target: target, annual: nil, currency: "USD")
        }

        func matches(_ release: IssuerEarningsRelease) -> Bool {
            release.item.symbol == "MSFT" && release.id == "sec:0000789019:\(accession)"
                && release.item.publishedAt.prefix(10) == outlook.issuedAt
                && release.revenue.current.periodEnd == reportedEnd && release.revenue.sourceSHA256 == sha256
        }
    }

    private static let sources = [
        Source("0001193125-26-027198", reportedEnd: "2025-12-31", targetEnd: "2026-03-31", issued: "2026-01-28",
               call: "fy-2026/earnings-fy-2026-q2", sha256: "00a2ac3cb1050d24c66e077fcbcb1e9afe01fe1f7262a841a7ece22b8252c551",
               target: .init("Fiscal 2026 Q3", revenue: 80_650...81_750)),
        Source("0001193125-26-191457", reportedEnd: "2026-03-31", targetEnd: "2026-06-30", issued: "2026-04-29",
               call: "fy-2026/earnings-fy-2026-q3", sha256: "9154fdb30a3966e606066dad477ae6c1b8c8be3392dc518e0073d4dbf6083dcb",
               target: .init("Fiscal 2026 Q4", revenue: 86_700...87_800)),
        Source("0001193125-26-323632", reportedEnd: "2026-06-30", targetEnd: "2026-09-30", issued: "2026-07-29",
               call: "fy-2026/earnings-fy-2026-q4", sha256: "e386e99cacb4ea71067d94be8b8428e8447bcab7004a8ff3377f320f21fc435c",
               target: .init("Fiscal 2027 Q1", revenue: 89_850...90_950)),
        Source("0001193125-26-436122", reportedEnd: "2026-09-30", targetEnd: "2026-12-31", issued: "2026-10-28",
               call: "fy-2027/earnings-fy-2027-q1", sha256: "482f6fd2a9c97362d5c97c5efaa3365e7319be615236580eb660cdea2d87f36c",
               target: .init("Fiscal 2027 Q2", revenue: 96_000...97_100)),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        sources.first { $0.matches(release) }?.outlook
    }

    /// The earnings exhibit prints dollars. Require a matching quarterly SEC amount in USD for the comparison.
    static func comparison(for release: IssuerEarningsRelease, history: OwnerFinancialHistory?)
    -> (comparison: IssuerEarningsRelease.OutlookComparison, filing: URL)? {
        guard let current = sources.first(where: { $0.matches(release) }),
              let earlier = sources.first(where: { $0.targetEnd == current.reportedEnd && $0.outlook.issuedAt < current.reportedEnd }),
              let history, history.cik == "0000789019", history.symbol == release.item.symbol,
              let revenue = history.metrics.first(where: { $0.id == .revenue && $0.unit == "USD" && $0.accountingBasis == "US GAAP" }),
              let report = revenue.quarterly.first(where: {
                  $0.periodEnd == current.reportedEnd && $0.form == "10-Q" && $0.filedAt == current.outlook.issuedAt
                    && Decimal(string: $0.value) == release.revenue.current.amountMillions * 1_000_000
              }), let filing = URL(string: report.filingUrl) else { return nil }
        return (.init(actualMillions: release.revenue.current.amountMillions, forecastMillions: earlier.outlook.target.revenueMillions,
                      periodEnd: current.reportedEnd, currency: "USD", issuedAt: earlier.outlook.issuedAt, exhibit: earlier.outlook.exhibit), filing)
    }
}

/// Workday outlooks from bundled releases.
enum WorkdayPublishedOutlook {
    private static let sources = [
        PublishedManagementOutlookSource(symbol: "WDAY", cik: "0001327811", "0001327811-26-000024", filename: "wday-04302026x991.htm",
            issued: "2026-05-21", reportedEnd: "2026-04-30", targetEnd: "2026-07-31",
            sha256: "f13c9e3d50b801c2ab4d0973eed42506032c6cc911ead2276ee62122938b4d9d",
            target: .init("Fiscal 2027 Q2", revenue: 2_455...2_455, revenueMeasure: .subscription),
            annual: .init("Fiscal 2027 full year", revenue: 9_925...9_950, revenueMeasure: .subscription), currency: nil,
            annualComparisonBasis: "Filed subscription revenue"),
        PublishedManagementOutlookSource(symbol: "WDAY", cik: "0001327811", "0001327811-26-000042", filename: "wday-07312026x991.htm",
            issued: "2026-08-27", reportedEnd: "2026-07-31", targetEnd: "2026-10-31",
            sha256: "2f5507cc32e38b9b350a846b79605f6f5bf95eccdbe6253b56d974ab6319b84a",
            target: .init("Fiscal 2027 Q3", revenue: 2_515...2_515, revenueMeasure: .subscription),
            annual: .init("Fiscal 2027 full year", revenue: 9_940...9_950, revenueMeasure: .subscription), currency: nil,
            annualComparisonBasis: "Filed subscription revenue"),
        PublishedManagementOutlookSource(symbol: "WDAY", cik: "0001327811", "0001327811-26-000057", filename: "wday-10312026x991.htm",
            issued: "2026-11-24", reportedEnd: "2026-10-31", targetEnd: "2027-01-31",
            sha256: "095a9ccbf234dfdb9d1dfd3dedade1a32a12af92986e3fd02e3743f2300e611c",
            target: .init("Fiscal 2027 Q4", revenue: 2_600...2_600, revenueMeasure: .subscription),
            annual: .init("Fiscal 2027 full year", revenue: 9_958...9_958, revenueMeasure: .subscription), currency: nil,
            annualComparisonBasis: "Filed subscription revenue"),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        PublishedManagementOutlookSource.latest(for: release, sources: sources)
    }
}

/// Hewlett Packard Enterprise outlooks from bundled releases.
enum HPEPublishedOutlook {
    private static let sources = [
        PublishedManagementOutlookSource(symbol: "HPE", cik: "0001645590", "0001645590-26-000052", filename: "ex-991x612026x8k.htm", issued: "2026-06-01",
               reportedEnd: "2026-04-30", targetEnd: "2026-07-31",
               sha256: "ca395ff6ecedca7802c17215baa6e1812e47f054bed0d014f3c45790171f0066",
               target: .init("Fiscal 2026 Q3", revenue: 11_500...12_100, epsCents: 84...89)),
        PublishedManagementOutlookSource(symbol: "HPE", cik: "0001645590", "0001645590-26-000078", filename: "ex-991x922026x8k.htm", issued: "2026-09-02",
               reportedEnd: "2026-07-31", targetEnd: "2026-10-31",
               sha256: "f680a995727dd7155dd9648e28354e2563ed1b86cb7fd1819a964ed21a5de8fe",
               target: .init("Fiscal 2026 Q4", revenue: 13_900...14_800, epsCents: 112...122)),
        PublishedManagementOutlookSource(symbol: "HPE", cik: "0001645590", "0001645590-26-000097", filename: "ex-991x11232026x8k.htm", issued: "2026-11-23",
               reportedEnd: "2026-10-31", targetEnd: "2027-01-31",
               sha256: "0af20af0b49b37054a1fa92f93678502ed2a465b8c38047f0786608626462c90",
               target: .init("Fiscal 2027 Q1", revenue: 14_000...14_600, epsCents: 88...98),
               annual: .init("Fiscal 2027 full year", revenue: 59_400...63_100, epsCents: 368...398)),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        sources.first { $0.matches(release) }?.outlook
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources)
    }
}

/// Dell outlooks from bundled releases.
enum DellPublishedOutlook {
    private static let sources = [
        PublishedManagementOutlookSource(symbol: "DELL", cik: "0001571996", "0001571996-26-000021", filename: "exhibit991earnings8kq1fy27.htm",
            issued: "2026-05-28", reportedEnd: "2026-05-01", targetEnd: "2026-07-31",
            sha256: "43323b473d42aad31ba15159169e3a0b49282b34a52cf9583977298b4d59a61a",
            target: .init("Fiscal 2027 Q2", revenue: 44_000...45_000, epsCents: 448...448),
            annual: .init("Fiscal 2027 full year", revenue: 165_000...169_000, epsCents: 1_731...1_731)),
        PublishedManagementOutlookSource(symbol: "DELL", cik: "0001571996", "0001571996-26-000039", filename: "exhibit991earnings8kq2fy27.htm",
            issued: "2026-09-01", reportedEnd: "2026-07-31", targetEnd: "2026-10-30",
            sha256: "9ef630c41bd4b8aeae804b7a38a161a4e7f1af546fe65869f2229b1cd9fda707",
            target: .init("Fiscal 2027 Q3", revenue: 49_000...49_000, epsCents: 610...610),
            annual: .init("Fiscal 2027 full year", revenue: 192_000...192_000, epsCents: 2_437...2_437)),
        PublishedManagementOutlookSource(symbol: "DELL", cik: "0001571996", "0001571996-26-000050", filename: "exhibit991earnings8kq3fy27.htm",
            issued: "2026-11-24", reportedEnd: "2026-10-30", targetEnd: nil,
            sha256: "def965fdf29ab053ebd44a90675ca3e5d29721372b010110513e262d2693a78f",
            target: .init("Fiscal 2027 Q4", revenue: 56_300...56_300, epsCents: 790...790),
            annual: .init("Fiscal 2027 full year", revenue: 202_000...202_000, epsCents: 2_824...2_824)),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        sources.first { $0.matches(release) }?.outlook
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources)
    }
}

/// Lam Research outlooks from bundled releases.
enum LamResearchPublishedOutlook {
    private static let sources = [
        PublishedManagementOutlookSource(symbol: "LRCX", cik: "0000707549", "0000707549-26-000006", filename: "lrcx_exhibitx991xq2x2026.htm",
            issued: "2026-01-28", reportedEnd: "2025-12-28", targetEnd: "2026-03-29",
            sha256: "7fd5d8dfb855437a78085527a914f55e8d41092f8ca8f881b55932a9dea9ffe9",
            target: .init("Fiscal 2026 Q3", revenue: 5_400...6_000, epsCents: 125...145)),
        PublishedManagementOutlookSource(symbol: "LRCX", cik: "0000707549", "0000707549-26-000020", filename: "lrcx_exhibitx991xq3x2026.htm",
            issued: "2026-04-22", reportedEnd: "2026-03-29", targetEnd: "2026-06-28",
            sha256: "4d55eb12ffe677c3a71a2a92ec1facb2452eebdcbaa48667cadf56ccd1fb637d",
            target: .init("Fiscal 2026 Q4", revenue: 6_200...7_000, epsCents: 150...180)),
        PublishedManagementOutlookSource(symbol: "LRCX", cik: "0000707549", "0000707549-26-000033", filename: "lrcx_exhibitx991xq4x2026.htm",
            issued: "2026-07-29", reportedEnd: "2026-06-28", targetEnd: "2026-09-27",
            sha256: "fe93792b205444e4b03995e557cc7d69ae83060baf2e68e21c1233cd1dd5cee9",
            target: .init("Fiscal 2027 Q1", revenue: 7_700...8_500, epsCents: 200...230)),
        PublishedManagementOutlookSource(symbol: "LRCX", cik: "0000707549", "0000707549-26-000052", filename: "lrcx_exhibitx991xq1x2027.htm",
            issued: "2026-10-21", reportedEnd: "2026-09-27", targetEnd: "2026-12-27",
            sha256: "3dce9787cf791341512f599c7296f58fc00f9646015e1a8162343811ad9c1eb3",
            target: .init("Fiscal 2027 Q2", revenue: 8_200...9_000, epsCents: 218...248)),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        sources.first { $0.matches(release) }?.outlook
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources)
    }
}

/// Applied Materials outlooks from bundled releases.
enum AppliedMaterialsPublishedOutlook {
    private static let sources = [
        PublishedManagementOutlookSource(symbol: "AMAT", cik: "0000006951", "0001628280-26-007661", filename: "exhibit991q12026earningsre.htm",
            issued: "2026-02-12", reportedEnd: "2026-01-25", targetEnd: "2026-04-26",
            sha256: "cae6331c2d3c2eaaf356f59930af824245877e69a48481b2f71c1d5b98cc389a",
            target: .init("Fiscal 2026 Q2", revenue: 7_150...8_150, epsCents: 244...284, epsBasis: .nonGAAP)),
        PublishedManagementOutlookSource(symbol: "AMAT", cik: "0000006951", "0001628280-26-035071", filename: "exhibit991q22026earningsre.htm",
            issued: "2026-05-14", reportedEnd: "2026-04-26", targetEnd: "2026-07-26",
            sha256: "2f76b08dc62e6ee59bbc4d183940dafa0bf94af0e638f73a7b8ad131c116e862",
            target: .init("Fiscal 2026 Q3", revenue: 8_450...9_450, epsCents: 316...356, epsBasis: .nonGAAP)),
        PublishedManagementOutlookSource(symbol: "AMAT", cik: "0000006951", "0001628280-26-056699", filename: "exhibit991q32026earningsre.htm",
            issued: "2026-08-13", reportedEnd: "2026-07-26", targetEnd: "2026-10-25",
            sha256: "3b481daed76525e2d2e30bc72159e79c6d1964cde01f2ec994169ab65da89ef9",
            target: .init("Fiscal 2026 Q4", revenue: 9_750...10_750, epsCents: 382...422, epsBasis: .nonGAAP)),
        PublishedManagementOutlookSource(symbol: "AMAT", cik: "0000006951", "0001628280-26-073360", filename: "exhibit991q42026earningsre.htm",
            issued: "2026-11-12", reportedEnd: "2026-10-25", targetEnd: nil,
            sha256: "d6c9f09e56c0438d560db69169beda86748e0afe8cece9fac457a7e8a3662f7c",
            target: .init("Fiscal 2027 Q1", revenue: 10_600...11_600, epsCents: 415...455, epsBasis: .nonGAAP)),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        sources.first { $0.matches(release) }?.outlook
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources)
    }
}

/// Astera Labs outlooks from bundled releases.
enum AsteraLabsPublishedOutlook {
    private static let sources = [
        PublishedManagementOutlookSource(symbol: "ALAB", cik: "0001736297", "0001736297-26-000005", filename: "q425exhibit991.htm",
            issued: "2026-02-10", reportedEnd: "2025-12-31", targetEnd: "2026-03-31",
            sha256: "a225c4659f92a83efb0280d161076c2d42c85f9745b20824e22e00a33a340729",
            target: .init("Fiscal 2026 Q1", revenue: 286...297, epsCents: 36...38)),
        PublishedManagementOutlookSource(symbol: "ALAB", cik: "0001736297", "0001736297-26-000017", filename: "q126exhibit991.htm",
            issued: "2026-05-05", reportedEnd: "2026-03-31", targetEnd: "2026-06-30",
            sha256: "5f025b6af084da0ff76298b3d38f8df1ba2cc0d8498740a7da596462c2cce433",
            target: .init("Fiscal 2026 Q2", revenue: 355...365, epsCents: 44...46)),
        PublishedManagementOutlookSource(symbol: "ALAB", cik: "0001736297", "0001736297-26-000033", filename: "q226exhibit991.htm",
            issued: "2026-08-04", reportedEnd: "2026-06-30", targetEnd: "2026-09-30",
            sha256: "d4d53c589754af8fd080d8c938c2bbc0236ddcb560070a6433636850f304155a",
            target: .init("Fiscal 2026 Q3", revenue: 540...560, epsCents: 87...92)),
        PublishedManagementOutlookSource(symbol: "ALAB", cik: "0001736297", "0001736297-26-000044", filename: "q326exhibit991.htm",
            issued: "2026-11-03", reportedEnd: "2026-09-30", targetEnd: nil,
            sha256: "2a8ff8493372b9680f29e402098d7bcfef0c58d8121e1cd10bb93ef3230321ad",
            target: .init("Fiscal 2026 Q4", revenue: 730...750, epsCents: 113...117)),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        sources.first { $0.matches(release) }?.outlook
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources)
    }
}

/// Arista Networks and Celestica outlooks from bundled releases.
enum AristaAndCelesticaPublishedOutlook {
    private static let arista = [
        PublishedManagementOutlookSource(symbol: "ANET", cik: "0001596532", "0001596532-26-000010", filename: "ex991q425-earningsrelease.htm",
            issued: "2026-02-12", reportedEnd: "2025-12-31", targetEnd: "2026-03-31",
            sha256: "091c0e4aa1fc206d00d88784fe828cb50ea8e04dd4b169ac5a5609d85eb3e8d5",
            target: .init("Fiscal 2026 Q1", revenue: 2_600...2_600, approximateRevenue: true)),
        PublishedManagementOutlookSource(symbol: "ANET", cik: "0001596532", "0001596532-26-000074", filename: "ex991q126-earningsrelease.htm",
            issued: "2026-05-05", reportedEnd: "2026-03-31", targetEnd: "2026-06-30",
            sha256: "795f83bf8322d792f84b690c73b182110446522c0a00a91e7ad1478a404d3902",
            target: .init("Fiscal 2026 Q2", revenue: 2_800...2_800, epsCents: 88...88, epsBasis: .nonGAAP,
                          approximateRevenue: true, approximateEPS: true)),
        PublishedManagementOutlookSource(symbol: "ANET", cik: "0001596532", "0001596532-26-000174", filename: "ex991q226-earningsrelease.htm",
            issued: "2026-08-04", reportedEnd: "2026-06-30", targetEnd: "2026-09-30",
            sha256: "f572668da5c19a86681f9b4a673c83832d8ccde39c24e38bd11dcfe6305d6145",
            target: .init("Fiscal 2026 Q3", revenue: 3_300...3_300, epsCents: 106...108, epsBasis: .nonGAAP, approximateRevenue: true)),
        PublishedManagementOutlookSource(symbol: "ANET", cik: "0001596532", "0001596532-26-000252", filename: "ex991q326-earningsrelease.htm",
            issued: "2026-11-03", reportedEnd: "2026-09-30", targetEnd: nil,
            sha256: "cfd41ce6fa03c0b2f2df138ebe64a601a1362b057f2baf1bc511939014e967e9",
            target: .init("Fiscal 2026 Q4", revenue: 3_900...4_000, epsCents: 126...130, epsBasis: .nonGAAP)),
    ]
    private static let celestica = [
        PublishedManagementOutlookSource(symbol: "CLS", cik: "0001030894", "0001030894-26-000006", filename: "cls-20251231prcondensedfs.htm",
            issued: "2026-01-28", reportedEnd: "2025-12-31", targetEnd: "2026-03-31",
            sha256: "ee60a0f1355e46ca6c43e78991bf47b42f70e1e3c255753c80df196f69443d31",
            target: .init("Fiscal 2026 Q1", revenue: 3_850...4_150, epsCents: 195...215, epsBasis: .nonGAAP)),
        PublishedManagementOutlookSource(symbol: "CLS", cik: "0001030894", "0001030894-26-000030", filename: "cls-20260331prcondensedfs.htm",
            issued: "2026-04-27", reportedEnd: "2026-03-31", targetEnd: "2026-06-30",
            sha256: "24b42b50a93cdec0b48bada1777094905c24309b89049650f48f969ed17a168a",
            target: .init("Fiscal 2026 Q2", revenue: 4_150...4_450, epsCents: 214...234, epsBasis: .nonGAAP)),
        PublishedManagementOutlookSource(symbol: "CLS", cik: "0001030894", "0001030894-26-000043", filename: "cls-20260630prcondensedfs.htm",
            issued: "2026-07-27", reportedEnd: "2026-06-30", targetEnd: "2026-09-30",
            sha256: "f22641b23fb0b7cfa9d645a7406794ef9a339d062b5cb7d26256239d27eb5644",
            target: .init("Fiscal 2026 Q3", revenue: 5_250...5_550, epsCents: 288...308, epsBasis: .nonGAAP)),
        PublishedManagementOutlookSource(symbol: "CLS", cik: "0001030894", "0001030894-26-000049", filename: "cls-20260930prcondensedfs.htm",
            issued: "2026-10-26", reportedEnd: "2026-09-30", targetEnd: nil,
            sha256: "9b08d8132328fd7af74104fc83e50dac990cf6a8026f907a5ebac1701d43c93a",
            target: .init("Fiscal 2026 Q4", revenue: 6_275...6_575, epsCents: 337...357, epsBasis: .nonGAAP),
            annual: .init("Fiscal 2027", revenue: 40_000...40_000, epsCents: 2_150...2_150, epsBasis: .nonGAAP)),
    ]

    static func next(for release: IssuerEarningsRelease) -> PublishedManagementOutlook? {
        sources(for: release.item.symbol).first { $0.matches(release) }?.outlook
    }

    static func comparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        PublishedManagementOutlookSource.comparison(for: release, sources: sources(for: release.item.symbol))
    }

    private static func sources(for symbol: String) -> [PublishedManagementOutlookSource] {
        switch symbol {
        case "ANET": arista
        case "CLS": celestica
        default: []
        }
    }
}

#if canImport(UIKit)
import SwiftUI

// MARK: - Views

/// "Earnings documents" button on a listing page, opening `EarningsDocumentReader`.
struct ListedEarningsDocumentsLink: View {
    let listing: SECListing
    var retainedReleases: [OwnerFilingWatch.Item] = []
    @State private var reading = false

    var body: some View {
        if IncludedListedEarnings.supports(listing) || listing.id == "0001878848:IREN:Nasdaq" {
            Button { reading = true } label: {
                Label("Earnings documents", systemImage: "doc.text")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("company.listing.earningsDocuments")
            .sheet(isPresented: $reading) {
                EarningsDocumentReader(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik),
                                       filedListing: listing, retainedListedReleases: retainedReleases)
            }
        }
    }
}

/// Company Research offers original issuer publications and a separate fictional example.
struct EarningsCallEntry: View {
    let company: ResearchCompany
    let isSample: Bool
    let openEvent: (EarningsCalendarEvent) -> Void
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var reading = false
    @State private var announced: (key: ScheduleKey, event: EarningsCalendarEvent)?

    private struct ScheduleKey: Equatable {
        let session: UUID
        let company: ResearchCompany
    }

    private var scheduleKey: ScheduleKey? {
        guard !isSample, owner.isConnected, IssuerCalendarReceipt.issuersBySymbol[company.symbol] == company.cik else { return nil }
        return .init(session: owner.sessionID, company: company)
    }

    var body: some View {
        let periods = IssuerEarningsPeriod.forCompany(company)
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: !isSample && periods.first?.isFiling == true ? "Financial disclosures" : "Earnings calls")
            if isSample {
                Button { reading = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Read sample earnings call").font(.kea(.subheadline, weight: .semibold))
                        Text("Fictional remarks and analyst Q&A")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }
                .buttonStyle(.plain)
            } else {
                Text(periods.first?.isFiling == false ? "Browse recent quarters on investor relations." : "Read available financial disclosures in the original filings.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                Button("View earnings documents") { reading = true }
                    .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.focus)
                if let announced, announced.key == scheduleKey, let checked = announced.event.scheduleCheckedAt,
                   Date().timeIntervalSince(checked) < 31 * 60, announced.event.date > Date() {
                    let event = announced.event
                    Button { openEvent(event) } label: {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Next confirmed event").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                                Text(event.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                Text(event.date.formatted(.dateTime.month(.abbreviated).day().hour().minute().timeZone(.specificName(.short))))
                                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.faint).accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("company.earnings.nextEvent")
                }
            }
        }
        .sheet(isPresented: $reading) {
            if isSample {
                SampleCallReader(company: company)
            } else {
                EarningsDocumentReader(company: company)
            }
        }
        .onChange(of: isSample) { _, _ in reading = false }
        .onChange(of: company.symbol) { _, _ in reading = false }
        .task(id: scheduleKey) {
            guard let key = scheduleKey else { return }
            let receipt = try? await owner.readReportingCalendar(for: [key.company])
            guard !Task.isCancelled, key == scheduleKey else { return }
            announced = receipt.flatMap {
                EarningsCalendarEvent.refreshedSchedule($0, companies: [key.company], now: Date())
                    .filter(\.scheduleIsCurrent).min { $0.date < $1.date }.map { (key, $0) }
            }
        }
    }
}

/// `EarningsDocumentReader` opened on one release of a listing.
struct ListedEarningsHistoryReader: View {
    let listing: SECListing
    let openingReleaseID: String
    let retainedReleases: [OwnerFilingWatch.Item]
    var embedded = false

    var body: some View {
        EarningsDocumentReader(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik),
                               filedListing: listing, retainedListedReleases: retainedReleases,
                               openingReleaseID: openingReleaseID, embedded: embedded)
    }
}

/// The earnings reader: pick a quarter to see verified figures, outlook comparisons and links to
/// the original documents. Reads financial history and the filing monitor for the session.
struct EarningsDocumentReader: View {
    let company: ResearchCompany
    var filedListing: SECListing? = nil
    var retainedListedReleases: [OwnerFilingWatch.Item] = []
    var openingReleaseID: String? = nil
    var embedded = false
    var retainedIssuerReleases: [OwnerFilingWatch.Item] = []
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var figureSize: CGFloat = 40
    @State private var sourceRead: (session: UUID, financials: OwnerFinancialHistory?, watch: OwnerFilingWatch?)?
    @State private var loading = false
    @State private var selection: String?
    @State private var selectedRelease: String?
    @State private var choosingQuarter = false

    @ViewBuilder private func readerNavigation<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if embedded { content() }
        else { NavigationStack { content() } }
    }

    private var periods: [IssuerEarningsPeriod] { IssuerEarningsPeriod.forCompany(company) }

    var body: some View {
        let now = Date.now
        let history = IncludedFinancialHistory.recent(for: company)
        let watchedRelease = filedListing.flatMap { owner.currentListingWatch?.entry(for: $0)?.verifiedEarningsRelease(now: now) }
        let listingArchive = filedListing.map {
            IncludedListedEarnings.forListing($0, checked: watchedRelease, retained: retainedListedReleases, now: now)
        } ?? []
        let historyArchive = filedListing.map { IncludedListedEarnings.history(for: $0, now: now) }
            ?? IncludedListedEarnings.history(for: company, now: now)
        let bundledRecent = filedListing.map { IncludedListedEarnings.forListing($0, now: now) } ?? []
        let bundledIDs = Set((bundledRecent + historyArchive + (history?.earningsReleases ?? [])).map(\.eventId))
        let opening = retainedIssuerReleases.first { $0.eventId == openingReleaseID && $0.verifiedRevenue(now: now) != nil }
        let archive = listingArchive + historyArchive + retainedIssuerReleases
        let limit = historyArchive.isEmpty ? IncludedListedEarnings.recentLimit : IncludedListedEarnings.historyLimit
        let included = IssuerEarningsRelease.recent(for: company, history: history, watch: nil, now: now,
                                                   listedArchive: archive, openingReleaseID: openingReleaseID,
                                                   openingReceipt: opening, displayLimit: limit)
        let includedTSM = TSMEarningsArchive.reports(in: history, now: now)
        let connected = owner.isConnected && sourceRead?.session == owner.sessionID ? sourceRead : nil
        let live = IssuerEarningsRelease.recent(for: company, history: connected?.financials, watch: connected?.watch, now: now)
        let liveTSM = TSMEarningsArchive.reports(in: connected?.financials, now: now)
        let useIncluded = prefersIncluded(included, over: live)
        let displayed = if !historyArchive.isEmpty, let connected {
            IssuerEarningsRelease.recent(for: company, history: connected.financials, watch: connected.watch, now: now,
                                       listedArchive: (history?.earningsReleases ?? []) + archive,
                                       openingReleaseID: openingReleaseID, openingReceipt: opening,
                                       displayLimit: limit + IncludedListedEarnings.recentLimit)
        } else {
            useIncluded ? included : live
        }
        let selectedID = selectedRelease ?? openingReleaseID
        let selected = displayed.first(where: { $0.id == selectedID }) ?? (openingReleaseID == nil ? displayed.first : nil)
        let scheduled = filedListing.map { EarningsCalendarEvent.widerIncludedSchedule(now: now, for: [$0]) }
            ?? EarningsCalendarEvent.issuerSchedule(companies: [company], now: now)
        let nextCall = scheduled.first { $0.kind == .earningsCall }
        let investorPeriod: IssuerEarningsPeriod? = if let selected {
            periods.first { $0.matches(selected) }
        } else if openingReleaseID != nil {
            nil
        } else {
            periods.first(where: { $0.id == selection }) ?? periods.first
        }
        let liveTSMQuarters = Set(liveTSM.map(\.id))
        let displayedTSM = liveTSM + includedTSM.filter { !liveTSMQuarters.contains($0.id) }
        readerNavigation {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let nextCall {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: "Next earnings call", detail: nextCall.fiscalPeriod)
                            Text(nextCall.date.formatted(date: .abbreviated, time: .shortened) + " local time")
                                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                            if let source = nextCall.source {
                                SafariLinkButton(title: "Read the issuer announcement", url: source, prominent: false)
                            }
                            ReportingReminderControl(event: nextCall, sample: false, showsSource: false)
                        }
                        Hairline()
                    }
                    if let selected {
                        let cameFromWatch = retainedIssuerReleases.contains { $0.eventId == selected.id && $0.verifiedRevenue(now: now) != nil }
                        let isIncluded = if !historyArchive.isEmpty {
                            !cameFromWatch && selected.id != watchedRelease?.eventId && bundledIDs.contains(selected.id)
                                && !live.contains { $0.id == selected.id }
                        } else if filedListing == nil {
                            useIncluded && !cameFromWatch
                        } else {
                            selected.id != watchedRelease?.eventId && bundledIDs.contains(selected.id)
                        }
                        reportedQuarter(selected, reports: displayed, included: isIncluded)
                        Hairline()
                    } else if loading {
                        ProgressView("Checking SEC releases")
                    } else if openingReleaseID != nil {
                        SectionHeader(title: "This earnings release is unavailable", detail: "The calendar still links to the original SEC document.")
                    }
                    if let period = investorPeriod {
                        SectionHeader(title: period.isFiling ? period.name : "Investor relations",
                                      detail: selected != nil && !period.isFiling ? period.name : nil)
                        if selected == nil, periods.count > 1 {
                            Picker("Fiscal quarter", selection: Binding(get: { period.id }, set: { selection = $0 })) {
                                ForEach(periods) { entry in Text(entry.name).tag(entry.id) }
                            }.pickerStyle(.segmented)
                        }
                        Text("\(period.isFiling ? "Filed" : "Released") \(ResearchDate.display(period.eventDate))")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        if let filedListing, selected == nil {
                            filedQuarter(filedListing, period: period)
                        }
                        if let report = displayedTSM.first(where: { $0.filedAt == period.eventDate }) {
                            if !liveTSMQuarters.contains(report.id) {
                                Text("Included SEC figures").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                            }
                            TSMEarningsSummary(report: report, earlier: report.earlierGuidance(in: displayedTSM))
                        }
                        ForEach(period.documents) { document in
                            SafariLinkButton(title: document.title, url: document.url, prominent: false)
                        }
                        Hairline()
                    }
                    if let index = company.edgarURL {
                        SafariLinkButton(title: "Browse \(company.symbol) filings on EDGAR", url: index, prominent: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
            }
            .canvasBackground()
            .navigationTitle("\(company.symbol) earnings documents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .keaSidePanel(isPresented: $choosingQuarter) { close in
                releasePicker(displayed, selectedID: selected?.id, close: close)
            }
            .task(id: owner.sessionID) {
                let session = owner.sessionID
                sourceRead = nil
                loading = false
                let supportsReleases = IssuerEarningsRelease.supports(company)
                let isTSM = company.symbol == "TSM" && company.cik == "0001046179"
                guard openingReleaseID == nil, filedListing == nil, owner.isConnected, supportsReleases || isTSM else { return }
                loading = true
                async let history = try? owner.readFinancialHistory(for: company)
                async let watch = supportsReleases ? try? owner.readFilingWatch() : nil
                let (financials, filings) = await (history, watch)
                guard !Task.isCancelled, session == owner.sessionID else { return }
                sourceRead = (session, financials, filings)
                loading = false
            }
        }
    }

    @ViewBuilder private func filedQuarter(_ listing: SECListing, period: IssuerEarningsPeriod) -> some View {
        if let end = period.reportedEnd, let result = EarningsCalendarEvent.includedFiledResult(for: listing, endingOn: end, now: .now),
           result.fiscalPeriod == "Fiscal quarter",
           let figures = result.filedFigures, let original = result.source {
            VStack(alignment: .leading, spacing: 5) {
                Text("Filed revenue").font(.kea(.headline))
                FinancialNumberText(text: IssuerEarningsRelease.usd(figures.revenue / 1_000_000, locale: locale),
                                    value: figures.revenue, contextID: result.id)
                    .font(.display(size: figureSize, weight: .light)).minimumScaleFactor(0.65).lineLimit(1).foregroundStyle(Palette.ink)
                let detail = figures.detailParts(locale: locale)
                if !detail.isEmpty {
                    detail.styledSummary(separatedBy: " · ").font(.kea(.footnote)).foregroundStyle(Palette.ink)
                }
                Text("Quarter ended \(ResearchDate.display(end)) · Filed \(ResearchDate.display(figures.filedAt))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
            if figures.currency == "USD", figures.label == "Revenue", figures.basis == "US GAAP",
               let comparison = CrowdStrikeRevenueOutlook.comparison(for: listing, periodEnd: end, filedAt: figures.filedAt,
                                                                    actualRevenueUSD: figures.revenue) {
                RevenueOutlookComparisonSection(comparison: comparison, exhibit: original, actualLabel: "Open this quarter’s original 10-Q")
            } else {
                CompactSECFilingLink(title: "Open the original quarterly filing", url: original)
            }
        }
        if let end = period.reportedEnd { crowdStrikeRecurringRevenue(for: listing, periodEnd: end) }
        crowdStrikeOutlook(for: listing, published: period.eventDate)
    }

    @ViewBuilder private func crowdStrikeRecurringRevenue(for listing: SECListing, periodEnd: String) -> some View {
        if let metrics = CrowdStrikeRecurringRevenue.report(for: listing, periodEnd: periodEnd, now: .now) {
            VStack(alignment: .leading, spacing: 8) {
                Hairline()
                SectionHeader(title: "Subscription growth", detail: "Quarter ended \(ResearchDate.display(periodEnd))")
                recurringMetric("Ending annual recurring revenue", amount: metrics.ending, prior: metrics.priorEnding,
                                priorEnd: metrics.priorEnd, decimals: 2...3, identifier: "ending")
                recurringMetric("Net new ARR", amount: metrics.netNew, prior: metrics.priorNetNew,
                                priorEnd: metrics.priorEnd, decimals: 1...1, identifier: "netNew")
                Text("ARR annualizes subscription contracts at quarter-end and assumes renewals at existing terms. Net new ARR measures how much that base changed during the quarter.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                CompactSECFilingLink(title: "Open the filing with ARR and its definition", url: metrics.filing)
                if let source = metrics.netNewSource {
                    CompactSECFilingLink(title: "Open the release with net new ARR", url: source)
                }
                if let earlier = CrowdStrikeRevenueOutlook.earlier(for: listing, periodEnd: periodEnd, filedAt: metrics.filedAt) {
                    let range = earlier.recurringRevenueMillions
                    Text("Earlier ending ARR outlook · \(recurringRange(range))")
                        .font(.kea(.subheadline, weight: .medium))
                    if metrics.ending > range.upperBound {
                        let gap = metrics.ending - range.upperBound
                        Text("\(recurringAmount(gap, decimals: 2...3)) above the upper end")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    } else if metrics.ending < range.lowerBound {
                        let gap = range.lowerBound - metrics.ending
                        Text("\(recurringAmount(gap, decimals: 2...3)) below the lower end")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    } else {
                        Text("Within management’s range").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                    CompactSECFilingLink(title: "Open the earlier ARR outlook", url: earlier.exhibit)
                }
            }
        }
    }

    private func recurringMetric(_ title: String, amount: Decimal, prior: Decimal?, priorEnd: String,
                                 decimals: ClosedRange<Int>, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.kea(.caption)).foregroundStyle(Palette.muted)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    recurringMetricValue(amount, prior: prior, decimals: decimals)
                }
                VStack(alignment: .leading, spacing: 3) {
                    recurringMetricValue(amount, prior: prior, decimals: decimals)
                }
            }
            if let prior {
                Text("\(recurringAmount(prior, decimals: decimals)) · \(ResearchDate.display(priorEnd))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("earnings.crowdStrikeARR.\(identifier)")
    }

    @ViewBuilder private func recurringMetricValue(_ amount: Decimal, prior: Decimal?, decimals: ClosedRange<Int>) -> some View {
        Text(recurringAmount(amount, decimals: decimals)).font(.display(.title3, weight: .semibold)).monospacedDigit()
        if let prior {
            let change = CrowdStrikeRecurringRevenue.change(amount, from: prior)
            Text("\(EarningsCalendarResult.percentText(change, locale: locale)) YoY")
                .font(.mono(.footnote, weight: .semibold)).foregroundStyle(ChangeTint.forPercent(change))
        }
    }

    private func recurringAmount(_ value: Decimal, decimals: ClosedRange<Int>) -> String {
        "USD \(value.formatted(.number.precision(.fractionLength(decimals)).locale(locale)))M"
    }

    private func recurringRange(_ range: ClosedRange<Decimal>) -> String {
        let format = Decimal.FormatStyle.number.precision(.fractionLength(1)).locale(locale)
        return "USD \(range.lowerBound.formatted(format))–\(range.upperBound.formatted(format))M"
    }

    @ViewBuilder private func crowdStrikeOutlook(for listing: SECListing, published: String) -> some View {
        if let outlook = CrowdStrikeRevenueOutlook.recorded(for: listing, on: published) {
            VStack(alignment: .leading, spacing: 6) {
                Hairline()
                SectionHeader(title: "Management outlook",
                              detail: "Fiscal 2027 Q\(outlook.fiscalQuarter) · Ends \(ResearchDate.display(outlook.targetEnd))")
                let format = Decimal.FormatStyle.number.precision(.fractionLength(1)).locale(locale)
                let range = outlook.revenueMillions.lowerBound.formatted(format) + "–" + outlook.revenueMillions.upperBound.formatted(format)
                LabeledContent("Revenue", value: "USD \(range) million").monospacedDigit()
                LabeledContent("Ending ARR", value: recurringRange(outlook.recurringRevenueMillions)).monospacedDigit()
                CompactSECFilingLink(title: "Open the original release with the outlook", url: outlook.exhibit)
            }
            .font(.kea(.subheadline))
            .accessibilityIdentifier("company.earnings.crowdStrikeOutlook")
        }
    }

    private func prefersIncluded(_ included: [IssuerEarningsRelease], over live: [IssuerEarningsRelease]) -> Bool {
        guard let bundled = included.first?.revenue else { return false }
        guard let current = live.first?.revenue else { return true }
        if bundled.current.periodEnd != current.current.periodEnd {
            return bundled.current.periodEnd > current.current.periodEnd
        }
        guard bundled.exhibit == current.exhibit, bundled.current == current.current,
              bundled.prior == current.prior, bundled.currency == current.currency else { return false }
        return included.count > live.count || (bundled.grossMargin != nil && current.grossMargin == nil)
            || (included.first?.operatingIncome != nil && live.first?.operatingIncome == nil)
    }

    private func reportedQuarter(_ selected: IssuerEarningsRelease, reports: [IssuerEarningsRelease], included: Bool) -> some View {
        let revenue = selected.revenue
        let unit = revenue.currency.map { "\($0) millions" } ?? "Reported millions"
        let chartSize = IncludedListedEarnings.recentLimit
        let selectedIndex = reports.firstIndex { $0.id == selected.id } ?? 0
        let chartStart = selectedIndex / chartSize * chartSize
        let chartReports = Array(reports.dropFirst(chartStart).prefix(chartSize))
        let showsChart = !typeSize.isAccessibilitySize && chartReports.count > 1
            && chartReports.allSatisfy { $0.revenue.currency == revenue.currency && $0.revenue.current.amountMillions > 0 }
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Reported quarterly results", detail: "Filed \(ResearchDate.display(selected.item.publishedAt))")
            if reports.count > chartSize {
                Button { choosingQuarter = true } label: {
                    HStack(spacing: 8) {
                        Text("Quarter ended").foregroundStyle(Palette.muted)
                        Spacer(minLength: 4)
                        Text(ResearchDate.display(revenue.current.periodEnd))
                        Image(systemName: "chevron.right").font(.kea(.caption)).accessibilityHidden(true)
                    }
                    .font(.kea(.subheadline, weight: .medium))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("earnings.reported.quarterHistory")
            } else if reports.count > 1 && !showsChart {
                Picker("Quarter ended", selection: Binding(get: { selected.id }, set: { selectedRelease = $0 })) {
                    ForEach(reports) { Text(ResearchDate.display($0.revenue.current.periodEnd)).tag($0.id) }
                }
                .pickerStyle(.menu).tint(Palette.focus)
                .accessibilityIdentifier("earnings.reported.quarter")
            }
            VStack(alignment: .leading, spacing: 12) {
                if included {
                    Text("Included SEC figures").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Revenue · \(unit)").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) { revenueHeadline(revenue, id: selected.id) }
                        VStack(alignment: .leading, spacing: 3) { revenueHeadline(revenue, id: selected.id) }
                    }
                    Text("\(revenue.prior.amountMillions.formatted(revenueFormat)) · prior-year quarter ended \(ResearchDate.display(revenue.prior.periodEnd))")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("earnings.reported.revenueMovement")
                Text("Quarter ended \(ResearchDate.display(revenue.current.periodEnd))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                if showsChart { quarterChart(chartReports, selected: selected) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).keaFluidField()
            if let eps = selected.eps {
                let metric = filedListing == nil ? "Diluted EPS" : "GAAP diluted EPS"
                reportedPair("\(metric) · \(eps.currency ?? "reported dollars") per share", current: eps.current.amount,
                             prior: eps.prior.amount, priorEnd: eps.prior.end, currency: eps.currency, digits: 2...8)
            }
            if let margin = revenue.grossMargin {
                let percent = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
                VStack(alignment: .leading, spacing: 3) {
                    Text("GAAP gross margin").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    Text(margin.current.formatted(percent))
                        .font(.display(.title3, weight: .semibold)).monospacedDigit()
                    Text("\(margin.prior.formatted(percent)) · prior-year quarter ended \(ResearchDate.display(revenue.prior.periodEnd))")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("earnings.reported.grossMargin")
            }
            if let income = selected.operatingIncome {
                operatingIncome(income)
            }
            CompactSECFilingLink(title: "Open the SEC earnings exhibit", url: revenue.exhibit)
            if let listing = filedListing ?? IncludedReportedScreens.comparisonListing(symbol: company.symbol, cik: company.cik),
               let quarter = SECPeerComparison.QuarterlyRelease(selected.item, listing: listing, now: .now) {
                NavigationLink {
                    ListedPeerComparison(listing: listing, startingPeriod: .quarterly, openingQuarter: quarter)
                        .id(quarter.id)
                } label: {
                    Label("Compare this quarter", systemImage: "rectangle.split.2x1")
                        .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("earnings.reported.compareQuarter")
            }
            if let filedListing { crowdStrikeRecurringRevenue(for: filedListing, periodEnd: revenue.current.periodEnd) }
            if let comparison = selected.priorGuidance {
                BroadcomGuidanceComparisonSection(comparison: comparison, exhibit: revenue.exhibit)
            }
            let listedComparison = filedListing.flatMap { listing in
                revenue.currency == "USD" ? CrowdStrikeRevenueOutlook.comparison(for: listing,
                    periodEnd: revenue.current.periodEnd, filedAt: String(selected.item.publishedAt.prefix(10)),
                    actualRevenueUSD: revenue.current.amountMillions * 1_000_000) : nil
            }
            if let microsoft = MicrosoftPublishedOutlook.comparison(for: selected, history: IncludedFinancialHistory.recent(for: company)) {
                RevenueOutlookComparisonSection(comparison: microsoft.comparison, exhibit: microsoft.filing,
                                               actualLabel: "Open this quarter’s SEC report")
            } else if let comparison = recordedRevenueComparison(for: selected) ?? listedComparison {
                RevenueOutlookComparisonSection(comparison: comparison, exhibit: revenue.exhibit)
            }
            if let outlook = selected.outlook {
                IssuerOutlookSection(outlook: outlook, published: selected.item.publishedAt,
                                     showsSource: outlook.exhibit != revenue.exhibit)
            } else if let guidance = selected.guidance {
                BroadcomOutlookSection(guidance: guidance)
            } else if let outlook = AMDPublishedOutlook.next(for: selected) {
                AMDOutlookSection(outlook: outlook)
            } else if let outlook = HPEPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: "HPE", accessibilityID: "company.earnings.hpeOutlook")
            } else if let outlook = DellPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: "Dell", accessibilityID: "company.earnings.dellOutlook")
            } else if let outlook = AutodeskPublishedOutlook.next(for: selected) ?? WorkdayPublishedOutlook.next(for: selected)
                ?? PalantirPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: company.displayName, accessibilityID: "company.earnings.softwareOutlook")
            } else if let outlook = MicrosoftPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: "Microsoft", accessibilityID: "company.earnings.microsoftOutlook")
            } else if let outlook = LamResearchPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: "Lam Research", accessibilityID: "company.earnings.lamOutlook")
            } else if let outlook = AppliedMaterialsPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: "Applied Materials", accessibilityID: "company.earnings.appliedMaterialsOutlook")
            } else if let outlook = AsteraLabsPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: "Astera Labs", accessibilityID: "company.earnings.asteraLabsOutlook")
            } else if let outlook = AristaAndCelesticaPublishedOutlook.next(for: selected) {
                ManagementOutlookSection(outlook: outlook, company: company.displayName, accessibilityID: "company.earnings.peerOutlook")
            }
            if let filedListing {
                crowdStrikeOutlook(for: filedListing, published: String(selected.item.publishedAt.prefix(10)))
            }
        }
    }

    private func recordedRevenueComparison(for release: IssuerEarningsRelease) -> IssuerEarningsRelease.OutlookComparison? {
        if let recorded = release.priorOutlook { return recorded }
        switch release.item.symbol {
        case "AMD": return AMDPublishedOutlook.comparison(for: release)
        case "HPE": return HPEPublishedOutlook.comparison(for: release)
        case "DELL": return DellPublishedOutlook.comparison(for: release)
        case "LRCX": return LamResearchPublishedOutlook.comparison(for: release)
        case "AMAT": return AppliedMaterialsPublishedOutlook.comparison(for: release)
        case "ALAB": return AsteraLabsPublishedOutlook.comparison(for: release)
        case "ANET", "CLS": return AristaAndCelesticaPublishedOutlook.comparison(for: release)
        case "ADSK": return AutodeskPublishedOutlook.comparison(for: release)
        case "PLTR": return PalantirPublishedOutlook.comparison(for: release)
        default: return nil
        }
    }

    @ViewBuilder private func revenueHeadline(_ revenue: OwnerFilingWatch.VerifiedRevenue, id: String) -> some View {
        let move = DigestReportedFigures.signedAmount((revenue.current.amountMillions - revenue.prior.amountMillions) * 1_000_000,
                                                      currency: revenue.currency, locale: locale)
        let percent = EarningsCalendarResult.percentText(revenue.changePercent, locale: locale)
        FinancialNumberText(text: revenue.current.amountMillions.formatted(revenueFormat),
                            value: revenue.current.amountMillions, contextID: id)
            .font(.display(size: figureSize, weight: .light)).foregroundStyle(Palette.ink)
            .minimumScaleFactor(0.64).lineLimit(1)
        (ChangeTint.paired(amount: move?.text, percent: percent, amountChange: move?.value, percentChange: revenue.changePercent)
         + Text(" YoY").foregroundStyle(Palette.muted))
            .font(.mono(.footnote, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel([move?.text, "\(percent) year over year"].compactMap { $0 }.joined(separator: ", "))
    }

    private var revenueFormat: Decimal.FormatStyle {
        .number.precision(.fractionLength(0...4)).locale(locale)
    }

    private func operatingIncome(_ income: OwnerFilingWatch.VerifiedOperatingIncome) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionHeader(title: "Operating and other income", detail: income.currency.map { "\($0) millions" } ?? "Reported millions")
            if income.current.operating > income.prior.operating && income.prior.other > 0 && income.current.other < 0 {
                Text("Operating income rose year over year, while net other income turned into an expense.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.ink)
            }
            incomeLine("Operating income", income.current.operating, income.prior.operating)
            incomeLine("Other income or expense, net", income.current.other, income.prior.other)
            incomeLine("Income before taxes", income.current.pretax, income.prior.pretax)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("earnings.reported.operatingIncome")
    }

    private func incomeLine(_ title: String, _ current: Decimal, _ prior: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.ink)
            Text("\(current.formatted(revenueFormat)) · \(prior.formatted(revenueFormat)) a year earlier")
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func releasePicker(_ reports: [IssuerEarningsRelease], selectedID: String?, close: @escaping () -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(reports) { report in
                    let period = report.revenue.current.periodEnd
                    let selected = report.id == selectedID
                    Button {
                        selectedRelease = report.id
                        close()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ResearchDate.display(period)).font(.kea(.subheadline, weight: .semibold))
                                Text("Filed \(ResearchDate.display(report.item.publishedAt))")
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark").foregroundStyle(Palette.focus).accessibilityHidden(true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("earnings.reported.quarterOption.\(period)")
                    Hairline()
                }
            }
            .padding(20).readableWidth()
        }
        .safeAreaInset(edge: .top, spacing: 0) { KeaPanelBar(title: "Earnings quarters", close: close) }
    }

    private func quarterChart(_ reports: [IssuerEarningsRelease], selected: IssuerEarningsRelease) -> some View {
        let peak = reports.map(\.revenue.current.amountMillions).max() ?? 1
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(reports.reversed()) { report in
                let period = report.revenue.current.periodEnd
                let amount = report.revenue.current.amountMillions
                let height = CGFloat(NSDecimalNumber(decimal: amount / peak).doubleValue) * 52
                let active = report.id == selected.id
                Button { selectedRelease = report.id } label: {
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(active ? Palette.focus : Palette.focus.opacity(0.33))
                            .frame(width: 16, height: max(2, height))
                            .frame(height: 52, alignment: .bottom)
                        Text(chartDate(period)).font(.mono(.caption2, weight: active ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.72).foregroundStyle(active ? Palette.ink : Palette.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityLabel("Quarter ended \(ResearchDate.display(period))")
                .accessibilityValue(amount.formatted(revenueFormat))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("earnings.reported.chart.\(period)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quarterly revenue history")
    }

    private func chartDate(_ period: String) -> String {
        var format = Date.FormatStyle().month(.abbreviated).year(.twoDigits).locale(locale)
        format.timeZone = .gmt
        return OwnerFinancialHistory.calendarDay(period)?.formatted(format) ?? period
    }

    private func reportedPair(_ title: String, current: Decimal, prior: Decimal, priorEnd: String, currency: String?, digits: ClosedRange<Int>) -> some View {
        let format = Decimal.FormatStyle.number.precision(.fractionLength(digits)).locale(locale)
        let delta = current - prior
        let rate = ChangeMagnitude.relativePercent(change: delta, baseline: prior)
        let signed = delta.formatted(format.sign(strategy: .always(includingZero: false)))
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.kea(.caption)).foregroundStyle(Palette.muted)
            Text(current.formatted(format)).font(.display(.title3, weight: .semibold)).monospacedDigit()
            if currency != nil {
                (ChangeTint.amountAndRate(signed, change: delta, relativePercent: rate, locale: locale)
                 + Text(" YoY").foregroundStyle(Palette.muted))
                    .font(.mono(.footnote, weight: .semibold))
            }
            Text("\(prior.formatted(format)) · prior-year quarter ended \(ResearchDate.display(priorEnd))")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

/// TSMC's quarter summary against the earlier quarter.
private struct TSMEarningsSummary: View {
    let report: TSMEarningsArchive.Report
    let earlier: TSMEarningsArchive.Report?
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: earlier == nil ? "Reported results" : "Results vs. earlier guidance",
                          detail: "\(report.quarter.label) · Consolidated TIFRS")
            ForEach(TSMEarningsArchive.Measure.allCases, id: \.self) { measure in
                if let value = report.actual[measure] {
                    LabeledContent(measure.rawValue, value: formatted(value, measure: measure))
                        .monospacedDigit()
                    if let range = earlier?.outlook[measure] {
                        Text("Earlier range \(formatted(range, measure: measure)) · \(placement(value, in: range, measure: measure))")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    }
                }
            }
            if let earlier {
                CompactSECFilingLink(title: "Earlier outlook · \(ResearchDate.display(earlier.filedAt))", url: earlier.source)
            }
            Hairline()
            SectionHeader(title: "Management outlook",
                          detail: "\(report.quarter.following.label) · Issued \(ResearchDate.display(report.filedAt))")
            ForEach(TSMEarningsArchive.Measure.allCases, id: \.self) { measure in
                if let range = report.outlook[measure] {
                    LabeledContent(measure.rawValue, value: formatted(range, measure: measure)).monospacedDigit()
                }
            }
            Text("Margin assumptions use \(number(report.twdPerUSD)) TWD per USD.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
            CompactSECFilingLink(title: "Open the original TSMC earnings release", url: report.source)
        }
        .font(.kea(.subheadline))
    }

    private func number(_ value: Decimal) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(0...2)))
    }

    private func formatted(_ value: Decimal, measure: TSMEarningsArchive.Measure) -> String {
        measure == .revenue ? "USD \(number(value)) billion" : "\(number(value))%"
    }

    private func formatted(_ range: ClosedRange<Decimal>, measure: TSMEarningsArchive.Measure) -> String {
        let interval = "\(number(range.lowerBound))–\(number(range.upperBound))"
        return measure == .revenue ? "USD \(interval) billion" : "\(interval)%"
    }

    private func placement(_ amount: Decimal, in range: ClosedRange<Decimal>, measure: TSMEarningsArchive.Measure) -> String {
        let difference: Decimal
        let direction: String
        if amount > range.upperBound { difference = amount - range.upperBound; direction = "above" }
        else if amount < range.lowerBound { difference = range.lowerBound - amount; direction = "below" }
        else { return "Within range" }
        let magnitude = measure == .revenue ? formatted(difference, measure: measure) : "\(number(difference)) percentage points"
        return "\(magnitude) \(direction) range"
    }
}

/// A verified outlook from the release's own exhibit.
struct IssuerOutlookSection: View {
    let outlook: OwnerFilingWatch.VerifiedOutlook
    let published: String
    var showsSource = true
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Hairline()
            SectionHeader(title: "Management outlook", detail: "Q\(outlook.fiscalQuarter) FY\(outlook.fiscalYear) · Issued \(ResearchDate.display(published))")
            let revenue = range(outlook.revenueMillions.lowerBound / 1_000, outlook.revenueMillions.upperBound / 1_000)
            LabeledContent("Revenue", value: "\(revenue) billion \(outlook.currency ?? "reported dollars")")
            if let margin = outlook.grossMargin {
                LabeledContent("Gross margin", value: range(margin.lowerBound, margin.upperBound) + "%")
                Text("The issuer gave this range for both GAAP and non-GAAP.").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if outlook.additionalWeek {
                Text("Management included an extra reporting week.").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if outlook.excludesChinaDataCenterCompute {
                Text("Management assumed zero Data Center compute revenue from China.").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            if showsSource {
                CompactSECFilingLink(title: "Open the original earnings release", url: outlook.exhibit)
            }
        }
        .font(.kea(.subheadline))
        .accessibilityIdentifier("company.earnings.outlook")
    }

    private func range(_ low: Decimal, _ high: Decimal) -> String {
        let format = Decimal.FormatStyle.number.precision(.fractionLength(0...3)).locale(locale)
        return "\(low.formatted(format))–\(high.formatted(format))"
    }
}

/// Actual revenue against the earlier forecast range, with links to both releases.
private struct RevenueOutlookComparisonSection: View {
    let comparison: IssuerEarningsRelease.OutlookComparison
    let exhibit: URL
    var actualLabel = "Open this quarter’s earnings release"
    @Environment(\.locale) private var locale

    var body: some View {
        let excess = comparison.differenceFromRange
        let range = comparison.forecastMillions
        let hasRange = range.lowerBound != range.upperBound
        let units = comparison.currency ?? "reported dollars"
        let difference = comparison.currency == "USD" ? IssuerEarningsRelease.usd(abs(excess), locale: locale)
            : reportedDifference(abs(excess), units: units)
        let approximation = comparison.approximateForecast ? "About " : ""
        VStack(alignment: .leading, spacing: 6) {
            Hairline()
            SectionHeader(title: comparison.eps == nil ? "Revenue vs. earlier outlook" : "Results vs. earlier outlook",
                          detail: "Quarter ended \(ResearchDate.display(comparison.periodEnd))")
            LabeledContent("Actual revenue", value: "\(billions(comparison.actualMillions)) billion \(units)").monospacedDigit()
            LabeledContent("Forecast on \(ResearchDate.display(comparison.issuedAt))",
                           value: "\(approximation)\(billions(range.lowerBound))\(hasRange ? "–\(billions(range.upperBound))" : "") billion \(units)").monospacedDigit()
            Text(excess == 0 ? (hasRange ? "Within management’s range." : "At management’s outlook.")
                 : "\(approximation)\(difference) \(excess > 0 ? "above" : "below") management’s \(hasRange ? "range" : "outlook").")
                .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
            if let eps = comparison.eps {
                let format = Decimal.FormatStyle.number.locale(locale).precision(.fractionLength(2))
                let range = eps.range
                let hasRange = range.lowerBound != range.upperBound
                Hairline()
                let actual = eps.actual.formatted(format)
                let earlier = range.lowerBound.formatted(format) + (hasRange ? "–" + range.upperBound.formatted(format) : "")
                LabeledContent("GAAP diluted EPS", value: comparison.currency.map { "\($0) \(actual)" } ?? "\(actual) reported dollars").monospacedDigit()
                LabeledContent("Earlier EPS outlook", value: comparison.currency.map { "\($0) \(earlier)" } ?? "\(earlier) reported dollars").monospacedDigit()
                Text("\(eps.position) management’s EPS \(hasRange ? "range" : "outlook").")
                    .font(.kea(.subheadline, weight: .semibold))
                    .accessibilityIdentifier("company.earnings.outlookEPSResult")
            }
            CompactSECFilingLink(title: actualLabel, url: exhibit)
            if comparison.exhibit.host == "www.microsoft.com" {
                SafariLinkButton(title: "Earlier earnings call transcript", url: comparison.exhibit, prominent: false)
            } else {
                CompactSECFilingLink(title: "Open the earlier release with the outlook", url: comparison.exhibit)
            }
        }
        .font(.kea(.subheadline))
        .accessibilityIdentifier("company.earnings.outlookComparison")
    }

    private func billions(_ millions: Decimal) -> String {
        (millions / 1_000).formatted(.number.locale(locale).precision(.fractionLength(0...6)))
    }

    private func reportedDifference(_ millions: Decimal, units: String) -> String {
        if millions >= 1_000 { return "\(billions(millions)) billion \(units)" }
        return "\(millions.formatted(.number.locale(locale).precision(.fractionLength(0...4)))) million \(units)"
    }
}

/// A bundled management outlook and its change from the prior full-year outlook.
private struct ManagementOutlookSection: View {
    let outlook: PublishedManagementOutlook
    let company: String
    let accessibilityID: String
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Hairline()
            SectionHeader(title: "Management outlook", detail: "Issued \(ResearchDate.display(outlook.issuedAt))")
            range(outlook.target)
            if let annual = outlook.annual {
                Hairline()
                range(annual)
                if let earlier = outlook.priorAnnual {
                    LabeledContent("Earlier outlook · \(ResearchDate.display(earlier.issuedAt))", value: revenueAmount(earlier.period))
                        .monospacedDigit()
                    if let difference = outlook.distanceFromPriorAnnual {
                        let magnitude = abs(difference).formatted(.number.precision(.fractionLength(0...3)).locale(locale))
                        Text("Current outlook is \(displayAmount(magnitude + " million")) \(difference > 0 ? "above" : "below") the earlier range.")
                            .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
                            .accessibilityIdentifier("company.earnings.annualOutlookChange")
                    }
                    CompactSECFilingLink(title: "Original earlier full-year outlook", url: earlier.exhibit)
                }
            }
            if outlook.exhibit.host == "www.microsoft.com" {
                SafariLinkButton(title: "Original earnings call transcript", url: outlook.exhibit, prominent: false)
            } else {
                CompactSECFilingLink(title: "Open the original \(company) earnings release", url: outlook.exhibit)
            }
        }
        .font(.kea(.subheadline))
        .accessibilityIdentifier(accessibilityID)
    }

    private func range(_ period: PublishedManagementOutlook.Period) -> some View {
        let eps = Decimal.FormatStyle.number.locale(locale).precision(.fractionLength(2))
        let epsLabel = period.epsBasis == .gaap ? "GAAP diluted EPS" : "Non-GAAP diluted EPS"
        return VStack(alignment: .leading, spacing: 4) {
            Text(period.label).font(.kea(.subheadline, weight: .semibold))
            LabeledContent(period.revenueMeasure.rawValue, value: revenueAmount(period)).monospacedDigit()
            if let range = period.dilutedEPS {
                let lowEPS = range.lowerBound.formatted(eps)
                let highEPS = range.upperBound.formatted(eps)
                let approximation = period.approximateEPS ? "About " : ""
                LabeledContent(epsLabel, value: approximation + displayAmount(lowEPS == highEPS ? lowEPS : "\(lowEPS)–\(highEPS)"))
                    .monospacedDigit()
            }
        }
    }
    private func revenueAmount(_ period: PublishedManagementOutlook.Period) -> String {
        let inBillions = period.revenueMillions.lowerBound >= 1_000
        let scale: Decimal = inBillions ? 1_000 : 1
        let unit = inBillions ? "billion" : "million"
        let format = Decimal.FormatStyle.number.locale(locale).precision(.fractionLength((inBillions ? 1 : 0)...3))
        let low = (period.revenueMillions.lowerBound / scale).formatted(format)
        let high = (period.revenueMillions.upperBound / scale).formatted(format)
        let approximation = period.approximateRevenue ? "About " : ""
        return approximation + displayAmount("\(low == high ? low : "\(low)–\(high)") \(unit)")
    }

    private func displayAmount(_ amount: String) -> String {
        outlook.currency.map { "\($0) \(amount)" } ?? "\(amount) reported dollars"
    }
}

/// AMD's next-quarter outlook.
private struct AMDOutlookSection: View {
    let outlook: AMDPublishedOutlook
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Hairline()
            SectionHeader(title: "Management outlook", detail: "Q\(outlook.targetQuarter) FY2026 · Issued \(ResearchDate.display(outlook.filedAt))")
            let billions = (outlook.revenueMillions.lowerBound / 1_000).formatted(.number.locale(locale))
                + "–" + (outlook.revenueMillions.upperBound / 1_000).formatted(.number.locale(locale))
            LabeledContent("Revenue", value: "USD \(billions) billion").monospacedDigit()
            if let margin = outlook.nonGAAPGrossMargin {
                LabeledContent("Non-GAAP gross margin", value: "about \(margin.formatted(.number.locale(locale)))%")
            }
            CompactSECFilingLink(title: "Open the original AMD earnings release", url: outlook.exhibit)
        }
        .font(.kea(.subheadline))
        .accessibilityIdentifier("company.earnings.amdOutlook")
    }
}

/// Actual revenue against the single management point an earlier release gave for this exact quarter.
private struct BroadcomGuidanceComparisonSection: View {
    let comparison: IssuerEarningsRelease.GuidanceComparison
    let exhibit: URL
    @Environment(\.locale) private var locale

    var body: some View {
        let relative = ChangeMagnitude.relativePercent(change: comparison.differenceMillions, baseline: comparison.guidedMillions)
        VStack(alignment: .leading, spacing: 6) {
            Hairline()
            SectionHeader(title: "Against earlier management guidance", detail: "Quarter ended \(ResearchDate.display(comparison.periodEnd))")
            LabeledContent("Actual revenue", value: IssuerEarningsRelease.usd(comparison.actualMillions, locale: locale)).monospacedDigit()
            LabeledContent("Guided on \(ResearchDate.display(comparison.guidancePublishedAt))",
                           value: "about " + IssuerEarningsRelease.usd(comparison.guidedMillions, locale: locale)).monospacedDigit()
            (ChangeTint.amountAndRate(IssuerEarningsRelease.usd(comparison.differenceMillions, signed: true, locale: locale),
                                     change: comparison.differenceMillions, relativePercent: relative, locale: locale)
             + Text(" versus management’s approximate point."))
                .font(.kea(.subheadline, weight: .semibold)).monospacedDigit()
            CompactSECFilingLink(title: "Open this quarter’s earnings release", url: exhibit)
            CompactSECFilingLink(title: "Open the earlier release with the guidance", url: comparison.guidanceExhibit)
        }
        .font(.kea(.subheadline))
        .accessibilityIdentifier("company.earnings.guidanceComparison")
    }
}

/// Broadcom's own forward point, kept apart from reported results. A quarter that has ended stays dated for research.
private struct BroadcomOutlookSection: View {
    let guidance: OwnerFilingWatch.VerifiedBroadcomGuidance
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Hairline()
            SectionHeader(title: "Management outlook", detail: "Q\(guidance.fiscalQuarter) FY\(guidance.fiscalYear) · Issued \(ResearchDate.display(guidance.publishedAt))")
            LabeledContent("Revenue", value: "about " + IssuerEarningsRelease.usd(guidance.approximateRevenueMillions, locale: locale)).monospacedDigit()
            Text("For the quarter ending \(ResearchDate.display(guidance.targetPeriodEnd)).").font(.kea(.caption)).foregroundStyle(Palette.muted)
            if let margin = guidance.nonGAAPOperatingMargin {
                LabeledContent("Non-GAAP operating margin", value: "about \(margin.formatted(.number.precision(.fractionLength(0...3)).locale(locale)))%")
            }
            if IssuerEarningsRelease.expired(guidance, now: .now) {
                Text("This forecast’s quarter has ended. It’s kept, with its date, for research.").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            CompactSECFilingLink(title: "Open the original earnings release", url: guidance.exhibit)
        }
        .font(.kea(.subheadline))
        .accessibilityIdentifier("company.earnings.broadcomOutlook")
    }
}

/// Sample call filter: all, prepared remarks or Q&A.
private enum CallPart: String, CaseIterable {
    case all = "All", remarks = "Remarks", questions = "Q&A"
}

/// One fictional passage in the sample call.
private struct SampleCallPassage: Identifiable {
    let role: String
    let section: CallPart
    let text: String
    var id: String { role }

    static func passages(for symbol: String) -> [Self] {
        let topic: (remarks: String, question: String, answer: String)
        switch symbol {
        case "NVDA":
            topic = ("Orders for a new computing system arrived faster than customers could install it. We recognized sales only as deliveries cleared acceptance.",
                     "How would an investor distinguish a delayed installation from a cancelled order?",
                     "Compare shipments with the backlog that remains under contract. A rise in inventory without a matching delivery schedule would challenge our explanation.")
        case "TSM":
            topic = ("More production moved to a newer process. Early batches were expensive as we adjusted yields, even while customers bought higher-value wafers.",
                     "What would show that this process ramp is paying off?",
                     "Look for utilization and yields to improve together. Higher revenue alone would leave open whether the extra output covers depreciation.")
        case "AAPL":
            topic = ("Repeat purchases held up in this example, while a greater share of customers chose a lower-priced device. That mix reduced the average transaction size.",
                     "Could stronger service sales offset the shift in device mix?",
                     "The answer depends on renewal and attach rates. Watch those figures alongside device sales, because gross revenue can hide weaker repeat demand.")
        case "GOOG", "GOOGL":
            topic = ("Advertising demand grew in the scenario as customers bought more placements. We also brought computing capacity online before it was fully occupied.",
                     "Which expense should investors watch as that capacity fills?",
                     "Depreciation starts when equipment enters service. Comparing operating income growth with revenue growth can reveal whether the added capacity is earning its cost.")
        case "ANT":
            topic = ("Usage increased among existing enterprise customers. Serving additional requests also raised compute expense, so utilization mattered to the economics of that growth.",
                     "Can an increase in requests tell us that the business became more profitable?",
                     "It cannot on its own. We would look for revenue per customer alongside the cost to serve the same workload and the rate at which customers renew.")
        default:
            topic = ("Sales grew as customers placed larger orders. Collections lagged revenue and more working capital went into inventory.",
                     "What evidence would distinguish durable demand from orders pulled forward?",
                     "Review repeat orders and subsequent cash collections. A larger order book is less informative if payment terms lengthen at the same time.")
        }
        return [.init(role: "Management", section: .remarks, text: topic.remarks),
                .init(role: "Analyst question", section: .questions, text: topic.question),
                .init(role: "Management response", section: .questions, text: topic.answer)]
    }
}

/// A fictional, labeled earnings call transcript for sample mode, with search.
private struct SampleCallReader: View {
    let company: ResearchCompany
    @Environment(\.dismiss) private var dismiss
    @State private var section = CallPart.all
    @State private var query = ""

    private var results: [SampleCallPassage] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return SampleCallPassage.passages(for: company.symbol).filter {
            (section == .all || $0.section == section)
                && (term.isEmpty || ($0.role + " " + $0.text).localizedCaseInsensitiveContains(term))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Fictional sample for \(company.symbol). Kea wrote this example dialogue.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    Picker("Call section", selection: $section) {
                        ForEach(CallPart.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    ForEach(results) { passage in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(passage.role).font(.kea(.headline))
                            Text(passage.text).font(.kea(.body)).textSelection(.enabled)
                        }
                    }
                    if results.isEmpty {
                        Text("No matching passages").font(.kea(.headline))
                        Button("Clear search and filters") { query = ""; section = .all }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .canvasBackground()
            .navigationTitle("\(company.symbol) sample call")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search this call")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
#endif
