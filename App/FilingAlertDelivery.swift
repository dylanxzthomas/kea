//
//  FilingAlertDelivery.swift
//  Kea
//
//  Local filing notifications. `FilingAlert` plans which newly seen filings to announce from the
//  filing monitor (`owner/v1/filing-watch`) and followed listings (`owner/v1/listing-watch`),
//  keeping a baseline of seen filings so nothing repeats and the first read is quiet.
//  `FilingAlertStore` holds the setting, topics and baseline (file in private owner storage) and
//  delivers through `FilingAlertCenter` (UNUserNotificationCenter in the app). Also the
//  notifications list, the listed-filing page a notification opens, and the settings toggle.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/settings.md
//

import Foundation

/// Local filing notifications from retained private monitor reads, during foreground use or an
/// iOS-granted background refresh. The first read for an origin or newly followed issuer is quiet.
enum FilingAlert {
    static let prefix = "kea.filing.v1:"
    static let route = "filing-update.v1"
    static let listedRoute = "listed-filing-update.v1"
    /// Newly seen filings published earlier than this are recorded quietly, never announced.
    static let freshness: TimeInterval = 7 * 86_400
    /// Remembered filing identities, shared between both filing watches.
    static let capacity = 400

    /// Filing types the user can turn on or off.
    enum Kind: String, Codable, Equatable, CaseIterable, Identifiable {
        case earningsRelease, quarterlyReport, annualReport, monthlyRevenue, materialAgreement, leadershipChange
        var id: Self { self }
        /// The topic as the reader chooses it.
        var topic: String {
            switch self {
            case .earningsRelease: "Earnings releases"
            case .quarterlyReport: "Quarterly reports"
            case .annualReport: "Annual reports"
            case .monthlyRevenue: "Monthly revenue reports"
            case .materialAgreement: "Material agreements"
            case .leadershipChange: "Executive changes"
            }
        }
        var forms: String {
            switch self {
            case .earningsRelease: "8-K earnings release"
            case .quarterlyReport: "10-Q"
            case .annualReport: "10-K, 20-F, 40-F"
            case .monthlyRevenue: "TSMC 6-K"
            case .materialAgreement: "8-K Item 1.01"
            case .leadershipChange: "Verified NVIDIA 8-K Item 5.02"
            }
        }
        var label: String {
            switch self {
            case .earningsRelease: "Earnings release"
            case .quarterlyReport: "Quarterly report"
            case .annualReport: "Annual report"
            case .monthlyRevenue: "Monthly revenue report"
            case .materialAgreement: "Material agreement"
            case .leadershipChange: "Executive change"
            }
        }
    }

    private static func currentReportKind(_ notice: OwnerFilingWatch.Item.NoticeKind?) -> Kind? {
        switch notice {
        case .earningsRelease: .earningsRelease
        case .materialAgreement: .materialAgreement
        default: nil
        }
    }

    static func isTSMCListing(_ listing: SECListing) -> Bool {
        listing.symbol == "TSM" && listing.cik == "0001046179" && listing.exchange == "NYSE"
    }

    /// Original periodic reports, designated 8-K notices and verified disclosures.
    static func kind(of item: OwnerFilingWatch.Item, now: Date) -> Kind? {
        if case .ceoReinstatement? = item.verifiedCurrentEvent(now: now) { return .leadershipChange }
        switch item.form {
        case "8-K": return currentReportKind(item.noticeKind)
        case "10-Q": return .quarterlyReport
        case "10-K", "20-F": return .annualReport
        case "6-K": return item.verifiedMonthlyRevenue(now: now) != nil ? .monthlyRevenue : nil
        default: return nil
        }
    }

    private static func awaitsLeadershipEvidence(issuer: String, form: String, notice: OwnerFilingWatch.Item.NoticeKind?) -> Bool {
        issuer == "0001045810" && form == "8-K" && notice == .directorOrOfficerNotice
    }

    /// Which filing types may notify. Stored apart from the on/off setting and the filing record.
    /// Readers from before topics keep the original four. Agreements and executive changes are opt-in.
    enum Topics {
        static let key = "kea.filingAlerts.topics.v1"
        static let defaults: Set<Kind> = [.earningsRelease, .quarterlyReport, .annualReport, .monthlyRevenue]

        /// Unknown names are ignored. An unreadable choice keeps the original types.
        static func decode(_ data: Data?) -> Set<Kind> {
            guard let data, let names = try? JSONDecoder().decode([String].self, from: data) else { return defaults }
            return Set(names.compactMap(Kind.init(rawValue:)))
        }

        static func encode(_ topics: Set<Kind>) -> Data? {
            try? JSONEncoder().encode(Kind.allCases.filter(topics.contains).map(\.rawValue))
        }
    }

    /// `sec:<10-digit CIK>:<accession>`; the SEC issuer and accession, never the share-class ticker.
    static func issuer(of eventID: String) -> String? {
        let parts = eventID.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "sec",
              parts[1].range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil,
              parts[2].range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil else { return nil }
        return String(parts[1])
    }

    /// One identifier per issuer filing, so a retry or a second share class replaces rather than repeats.
    static func identifier(eventID: String) -> String { prefix + eventID }

    /// Notification userInfo for a monitored filing; read back by `route(from:)`.
    static func routing(symbol: String, eventID: String) -> [String: String] {
        ["kea.route": route, "symbol": symbol, "eventId": eventID]
    }

    /// A receipt from the followed-listing monitor supplies the original SEC document even after it leaves the latest feed.
    struct ListedReport: Codable, Hashable {
        let listing: SECListing
        let accession: String
        let form: String
        let filedAt: String
        let documentURL: String

        var eventID: String { "sec:\(listing.cik):\(accession)" }
        var source: URL? { listing.originalURL(documentURL, accession: accession) }
        fileprivate var isTSMMonthlyDocument: Bool {
            form == "6-K" && FilingAlert.isTSMCListing(listing)
                && source?.lastPathComponent == "tsm-revenue\(filedAt.replacingOccurrences(of: "-", with: "")).htm"
        }
        private var validIdentity: Bool {
            filedAt.count == 10 && OwnerFilingCheckValidator.timestamp(filedAt, dateAllowed: true) != nil && source != nil
        }
        var valid: Bool {
            validIdentity && (["8-K", "10-Q", "10-K", "20-F", "40-F"].contains(form) || isTSMMonthlyDocument)
        }
        var canOpen: Bool { validIdentity && SECListingWatchReceipt.forms.contains(form) }
        var filing: SECListingDetailReceipt.Filing {
            .init(form: form, accession: accession, filedAt: filedAt, documentUrl: documentURL)
        }

        func matches(_ item: OwnerFilingWatch.Item, now: Date) -> Bool {
            canOpen && item.eventId == eventID && item.symbol == listing.symbol && item.form == form
                && item.sourceUrl == documentURL && item.filedDay == filedAt
                && OwnerFilingCheckValidator.timestamp(item.publishedAt, dateAllowed: true).map { $0 <= now } == true
        }

        func verifiedIssuerItem(in watch: OwnerFilingWatch?, now: Date) -> OwnerFilingWatch.Item? {
            guard let item = watch?.filingUpdate(symbol: listing.symbol, eventID: eventID, now: now), matches(item, now: now) else { return nil }
            return item
        }

        func monthlyRevenue(in watch: OwnerFilingWatch?, now: Date) -> OwnerFilingWatch.VerifiedMonthlyRevenue? {
            guard valid, isTSMMonthlyDocument, let watch, watch.status == .active,
                  watch.issuers.contains(where: { $0.cik == listing.cik && $0.symbols.contains(listing.symbol) }),
                  let source else { return nil }
            let current = FilingAlert.monthlyEvidence(in: watch, now: now).compactMap { $0.verifiedMonthlyRevenue(now: now) }
            let exact = (current + watch.tsmMonthlyRevenueSeries(now: now)).filter { $0.eventID == eventID && $0.filing == source }
            guard let result = exact.first, exact.allSatisfy({ $0 == result }) else { return nil }
            return result
        }

        func readyBrief(in watch: OwnerFilingWatch?, now: Date) -> OwnerFilingWatch.Item? {
            guard let item = verifiedIssuerItem(in: watch, now: now), item.status == .ready,
                  let version = item.versionId, OwnerResearchValidator.versionID(version) else { return nil }
            return item
        }

        var userInfo: [String: String] {
            ["kea.route": FilingAlert.listedRoute, "symbol": listing.symbol, "name": listing.name, "cik": listing.cik,
             "exchange": listing.exchange, "eventId": eventID, "form": form, "filedAt": filedAt, "documentURL": documentURL]
        }
    }

    /// A 10-Q/10-K-style filing on a followed listing, if it links to a document (not the index page).
    static func periodicReport(for item: OwnerFilingWatch.Item, listing: SECListing) -> ListedReport? {
        guard item.status == .filingAvailable, SECListingStatementReceipt.comparisonPeriod(item.form) != nil,
              item.symbol == listing.symbol, issuer(of: item.eventId) == listing.cik, let day = item.filedDay else { return nil }
        let accession = String(item.eventId.suffix(20))
        let report = ListedReport(listing: listing, accession: accession, form: item.form, filedAt: day, documentURL: item.sourceUrl)
        guard let source = report.source, !["\(accession)-index.html", "\(accession)-index.htm"].contains(source.lastPathComponent) else { return nil }
        return report.canOpen ? report : nil
    }

    /// The original filing for an item on a listing, if it belongs to that issuer.
    static func originalReport(for item: OwnerFilingWatch.Item, listing: SECListing, now: Date) -> ListedReport? {
        guard issuer(of: item.eventId) == listing.cik, let day = item.filedDay else { return nil }
        let report = ListedReport(listing: listing, accession: String(item.eventId.suffix(20)), form: item.form,
                                  filedAt: day, documentURL: item.sourceUrl)
        return report.matches(item, now: now) ? report : nil
    }

    /// Rebuilds a listed report from notification userInfo; nil if any field is missing or invalid.
    static func listedReport(from userInfo: [AnyHashable: Any]) -> ListedReport? {
        guard userInfo.count == 9, userInfo["kea.route"] as? String == listedRoute,
              let symbol = userInfo["symbol"] as? String, let name = userInfo["name"] as? String,
              let cik = userInfo["cik"] as? String, let exchange = userInfo["exchange"] as? String,
              let eventID = userInfo["eventId"] as? String, issuer(of: eventID) == cik,
              let form = userInfo["form"] as? String, let filed = userInfo["filedAt"] as? String,
              let document = userInfo["documentURL"] as? String else { return nil }
        let listing = SECListing(symbol: symbol, name: name, cik: cik, exchange: exchange)
        let report = ListedReport(listing: listing, accession: String(eventID.split(separator: ":")[2]),
                                  form: form, filedAt: filed, documentURL: document)
        return report.valid ? report : nil
    }

    /// For the root notification delegate: the exact Filing update to open, or nil for anything else.
    static func route(from userInfo: [AnyHashable: Any]) -> (symbol: String, eventID: String)? {
        guard userInfo.count == 3, userInfo["kea.route"] as? String == route,
              let symbol = userInfo["symbol"] as? String, let eventID = userInfo["eventId"] as? String,
              symbol.range(of: #"\A[A-Z][A-Z0-9.-]{0,14}\z"#, options: .regularExpression) != nil,
              issuer(of: eventID) != nil else { return nil }
        return (symbol, eventID)
    }

    /// One local notification: id, title, body and routing info.
    struct Notice: Equatable {
        let identifier: String
        let title: String
        let body: String
        let userInfo: [String: String]
        let eventID: String
    }

    /// The notification text for one baseline entry.
    static func notice(for entry: Baseline.Entry, timeZone: TimeZone = .current, locale: Locale = .current) -> Notice {
        let published = OwnerFilingCheckValidator.timestamp(entry.publishedAt, dateAllowed: true)
        var style = Date.FormatStyle(date: .abbreviated, time: entry.publishedAt.count == 10 ? .omitted : .shortened)
        style.timeZone = entry.publishedAt.count == 10 ? TimeZone(secondsFromGMT: 0)! : timeZone
        let day = published.map { $0.formatted(style.locale(locale)) } ?? entry.publishedAt
        let label = entry.kind?.label ?? "Filing"
        return Notice(identifier: identifier(eventID: entry.eventID),
                      title: "\(entry.symbol) · \(label) (\(entry.form))",
                      body: "Filed with the SEC \(day). Kea found it when it checked your filing monitor.",
                      userInfo: entry.originalReport?.userInfo ?? routing(symbol: entry.symbol, eventID: entry.eventID),
                      eventID: entry.eventID)
    }

    /// Whose filings may notify: the exact authenticated origin and the followed SEC issuers.
    /// nil while setting up, in sample mode, disconnected or without an origin, so nothing is read or recorded.
    struct Scope: Equatable {
        let origin: String
        let issuers: Set<String>
        let listings: [String: SECListing]

        static func make(origin: String?, connected: Bool, sampleMode: Bool, setupComplete: Bool,
                         followed: [ResearchCompany], listingDirectory: [SECListing]? = nil) -> Self? {
            guard connected, !sampleMode, setupComplete, let origin, !origin.isEmpty else { return nil }
            let issuers = Set(followed.map(\.cik).filter { $0.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil })
            let candidates = listingDirectory ?? followed.compactMap {
                IncludedReportedScreens.comparisonListing(symbol: $0.symbol, cik: $0.cik)
            }
            let exact = candidates.filter { listing in
                listing.valid && followed.contains { $0.symbol == listing.symbol && $0.cik == listing.cik }
            }
            let listings = Dictionary(grouping: exact, by: \.symbol).compactMapValues { $0.count == 1 ? $0.first : nil }
            return .init(origin: origin, issuers: issuers, listings: listings)
        }

        func original(_ item: OwnerFilingWatch.Item, now: Date) -> ListedReport? {
            guard let listing = listings[item.symbol], let report = originalReport(for: item, listing: listing, now: now),
                  report.valid else { return nil }
            return report
        }
    }

    /// The bounded local record of filings already seen, for one origin.
    struct Baseline: Codable, Equatable {
        enum State: String, Codable { case seen, queued, sent }
        struct Entry: Codable, Equatable {
            let eventID: String
            let issuer: String
            let symbol: String
            let form: String
            let publishedAt: String
            let kind: Kind?
            var state: State
            var listedReport: ListedReport? = nil
            var listedSubscription: String? = nil
            var issuerReport: ListedReport? = nil

            var originalReport: ListedReport? {
                guard let report = listedReport ?? issuerReport, report.valid, report.eventID == eventID,
                      report.listing.symbol == symbol, report.form == form else { return nil }
                return report
            }
        }
        var version = 1
        let origin: String
        /// Issuers whose current filings were recorded quietly. Unfollowing drops one, so following again restarts quietly.
        var issuers: [String] = []
        var entries: [Entry] = []
        var monitorCheckedAt: String?
        var processedAt: Date?
        /// The last recorded check for an exact listing and its current follow time.
        var listedChecks: [String: String]? = nil
        /// The device time at which an exact TSMC subscription first recorded a quiet baseline.
        var listedMonthlyBaselines: [String: Date]? = nil

        var queued: [Entry] { entries.filter { $0.state == .queued } }
        var sentCount: Int { entries.filter { $0.state == .sent }.count }
    }

    private static func fresh(_ publishedAt: String, now: Date) -> Bool {
        guard let published = OwnerFilingCheckValidator.timestamp(publishedAt, dateAllowed: true) else { return false }
        return published >= now.addingTimeInterval(-freshness) && published <= now.addingTimeInterval(5 * 60)
    }

    private static func trim(_ baseline: inout Baseline, preserving present: Set<String>) {
        guard baseline.entries.count > capacity else { return }
        let removable = baseline.entries.enumerated()
            .filter { $0.element.state != .queued && !present.contains($0.element.eventID) }
            .sorted { $0.element.publishedAt < $1.element.publishedAt }
            .prefix(baseline.entries.count - capacity).map(\.offset)
        let drop = Set(removable)
        baseline.entries = baseline.entries.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
    }

    /// Pure planning step. Returns the next baseline and the entries to deliver now (state `.queued`).
    /// Nothing announces on a read that isn't an active monitor check, on an issuer's first checked
    /// read, for an issuer outside the scope, or for a filing that's stale or ineligible.
    /// A filing whose type is off is still recorded as seen, so turning the type back on never
    /// announces it later; only filings first seen while their type is on can notify.
    static func plan(_ receipt: OwnerFilingWatch, scope: Scope, baseline previous: Baseline?, now: Date,
                     deliver: Bool = true, topics: Set<Kind> = Topics.defaults) -> (baseline: Baseline, deliver: [Baseline.Entry]) {
        func wanted(_ kind: Kind?) -> Bool { kind.map(topics.contains) ?? false }
        var next = previous?.origin == scope.origin && previous?.version == 1 ? previous! : Baseline(origin: scope.origin)
        next.issuers = next.issuers.filter(scope.issuers.contains)
        guard receipt.status == .active else { return (next, []) }
        let baselined = Set(next.issuers)
        let present = Set(receipt.items.map(\.eventId))
        var due: [Baseline.Entry] = []

        for item in receipt.items {
            guard let issuer = issuer(of: item.eventId), scope.issuers.contains(issuer) else { continue }
            let kind = kind(of: item, now: now)
            if item.form == "6-K", kind == nil { continue }
            // Let a new 5.02 notice finish source verification before marking it seen. A quiet baseline,
            // an off topic or an expired filing still records the notice, so it cannot replay later.
            if kind == nil, awaitsLeadershipEvidence(issuer: issuer, form: item.form, notice: item.noticeKind),
               deliver, baselined.contains(issuer), topics.contains(.leadershipChange), fresh(item.publishedAt, now: now) { continue }
            if let index = next.entries.firstIndex(where: { $0.eventID == item.eventId }) {
                if next.entries[index].listedReport == nil && next.entries[index].issuerReport == nil
                    && next.entries[index].state != .seen && next.entries[index].symbol == item.symbol
                    && next.entries[index].form == item.form && next.entries[index].publishedAt == item.publishedAt {
                    next.entries[index].issuerReport = scope.original(item, now: now)
                }
                // A delivery that didn't complete is retried with the same identifier while still fresh.
                if next.entries[index].state == .queued && next.entries[index].listedReport == nil {
                    if deliver && fresh(next.entries[index].publishedAt, now: now) && wanted(next.entries[index].kind) { due.append(next.entries[index]) }
                    else { next.entries[index].state = .seen }
                }
                continue
            }
            let announce = deliver && baselined.contains(issuer) && wanted(kind) && fresh(item.publishedAt, now: now)
            let entry = Baseline.Entry(eventID: item.eventId, issuer: issuer, symbol: item.symbol, form: item.form,
                                       publishedAt: item.publishedAt, kind: kind, state: announce ? .queued : .seen,
                                       issuerReport: announce ? scope.original(item, now: now) : nil)
            next.entries.append(entry)
            if announce { due.append(entry) }
        }
        // Queued entries the monitor no longer lists still retry while fresh.
        for index in next.entries.indices where next.entries[index].state == .queued && next.entries[index].listedReport == nil
            && !present.contains(next.entries[index].eventID) {
            if deliver && fresh(next.entries[index].publishedAt, now: now) && scope.issuers.contains(next.entries[index].issuer)
                && wanted(next.entries[index].kind) {
                due.append(next.entries[index])
            } else {
                next.entries[index].state = .seen
            }
        }
        // An issuer is baselined only after the monitor has actually checked it.
        let checked = receipt.issuers.filter { scope.issuers.contains($0.cik) && $0.checkedAt != nil }.map(\.cik)
        next.issuers = Array(Set(next.issuers).union(checked)).sorted()
        next.monitorCheckedAt = receipt.lastCheckedAt
        next.processedAt = now

        trim(&next, preserving: present)
        return (next, due)
    }

    private static func publishedAfter(_ item: OwnerFilingWatch.Item, baseline: Date) -> Bool {
        if item.publishedAt.count == 10 {
            let format = Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "America/New_York") ?? .gmt)
                .year().month().day().dateSeparator(.dash)
            return item.publishedAt > baseline.formatted(format)
        }
        guard let published = OwnerFilingCheckValidator.timestamp(item.publishedAt) else { return false }
        return published > baseline
    }

    /// TSMC monthly revenue items, when the monitor has checked TSMC.
    static func monthlyEvidence(in watch: OwnerFilingWatch?, now: Date) -> [OwnerFilingWatch.Item] {
        guard let watch, watch.status == .active,
              watch.issuers.contains(where: { $0.cik == "0001046179" && $0.symbols.contains("TSM") && $0.checkedAt != nil }) else { return [] }
        let items = watch.items + (watch.retainedMonthlyItem(now: now).map { [$0] } ?? [])
        return items.filter { $0.verifiedMonthlyRevenue(now: now) != nil }
    }

    /// Like `plan`, for followed listings: returns the next baseline and the entries to deliver.
    /// A newly followed listing is recorded quietly.
    static func planListed(_ receipt: SECListingWatchReceipt, origin: String, baseline previous: Baseline?, now: Date,
                           deliver: Bool = true, topics: Set<Kind> = Topics.defaults,
                           monthlyEvidence: [OwnerFilingWatch.Item] = []) -> (baseline: Baseline, deliver: [Baseline.Entry]) {
        var next = previous?.origin == origin && previous?.version == 1 ? previous! : Baseline(origin: origin)
        func key(_ entry: SECListingWatchReceipt.Entry) -> String { "\(entry.id)|\(entry.followedAt)" }
        let tracked = Set(receipt.results.map(key))
        var checks = (next.listedChecks ?? [:]).filter { tracked.contains($0.key) }
        var monthlyBaselines = (next.listedMonthlyBaselines ?? [:]).filter { tracked.contains($0.key) }
        var active = Set<String>()
        var visible = Set<String>()
        var seen = Set(next.entries.map(\.eventID))

        let entries = receipt.results.sorted { (checks[key($0)] == nil ? 1 : 0, $0.id) < (checks[key($1)] == nil ? 1 : 0, $1.id) }
        for entry in entries where entry.status == .watching {
            guard let checkedAt = entry.filingsRetrievedAt,
                  let checked = OwnerFilingCheckValidator.timestamp(checkedAt), checked <= now.addingTimeInterval(5 * 60) else { continue }
            let subscription = key(entry)
            let earlier = checks[subscription].flatMap { OwnerFilingCheckValidator.timestamp($0) }
            guard earlier.map({ $0 <= checked }) ?? true else { continue }
            active.insert(subscription)
            let monthlyBaseline = monthlyBaselines[subscription]
            if isTSMCListing(entry.listing), monthlyBaseline == nil { monthlyBaselines[subscription] = now }
            for filing in entry.filings {
                let report = ListedReport(listing: entry.listing, accession: filing.accession, form: filing.form,
                                          filedAt: filing.filedAt, documentURL: filing.documentUrl)
                guard report.valid else { continue }
                visible.insert(report.eventID)
                if filing.form == "6-K" {
                    // A matching retained receipt can arrive after the exact watch's last check.
                    let proof = monthlyEvidence.first {
                        $0.eventId == report.eventID && $0.sourceUrl == report.documentURL && $0.verifiedMonthlyRevenue(now: now) != nil
                    }
                    let topicEnabled = deliver && topics.contains(.monthlyRevenue)
                    if monthlyBaseline != nil && topicEnabled && proof == nil { continue }
                    guard seen.insert(report.eventID).inserted else { continue }
                    let announce = topicEnabled && proof.map {
                        guard let monthlyBaseline else { return false }
                        return publishedAfter($0, baseline: monthlyBaseline) && fresh($0.publishedAt, now: now)
                    } == true
                    next.entries.append(.init(eventID: report.eventID, issuer: entry.listing.cik, symbol: entry.listing.symbol,
                                              form: filing.form, publishedAt: proof?.publishedAt ?? filing.filedAt,
                                              kind: proof == nil ? nil : .monthlyRevenue, state: announce ? .queued : .seen,
                                              listedReport: report, listedSubscription: subscription))
                    continue
                }
                // The issuer watch verifies the specific executive action. Listing metadata alone cannot do that.
                guard !awaitsLeadershipEvidence(issuer: entry.listing.cik, form: filing.form, notice: filing.noticeKind),
                      earlier.map({ $0 < checked }) ?? true, seen.insert(report.eventID).inserted else { continue }
                let kind: Kind? = switch filing.form {
                    case "8-K": currentReportKind(filing.noticeKind)
                    case "10-Q": .quarterlyReport
                    case "10-K", "20-F", "40-F": .annualReport
                    default: nil
                }
                let announce = deliver && earlier.map { $0 < checked } == true && fresh(filing.filedAt, now: now)
                    && kind.map(topics.contains) == true
                next.entries.append(.init(eventID: report.eventID, issuer: entry.listing.cik, symbol: entry.listing.symbol,
                                          form: filing.form, publishedAt: filing.filedAt, kind: kind,
                                          state: announce ? .queued : .seen, listedReport: report, listedSubscription: subscription))
            }
            checks[subscription] = checkedAt
        }
        var due: [Baseline.Entry] = []
        for index in next.entries.indices where next.entries[index].state == .queued {
            guard let subscription = next.entries[index].listedSubscription else { continue }
            let entry = next.entries[index]
            if !tracked.contains(subscription) || !deliver || !fresh(entry.publishedAt, now: now) || entry.kind.map(topics.contains) != true {
                next.entries[index].state = .seen
            } else if active.contains(subscription), entry.listedReport?.valid == true {
                due.append(entry)
            }
        }
        next.listedChecks = checks
        next.listedMonthlyBaselines = monthlyBaselines.isEmpty ? nil : monthlyBaselines
        next.processedAt = now
        trim(&next, preserving: visible)
        return (next, due)
    }
}

/// Notification permission as Kea needs it.
enum FilingAlertAuthorization: Equatable { case notDetermined, denied, allowed }

/// The notification seam; the app uses UNUserNotificationCenter, the check uses a fake.
@MainActor protocol FilingAlertCenter: AnyObject {
    func authorization() async -> FilingAlertAuthorization
    func requestAuthorization() async -> Bool
    func deliveredIdentifiers() async -> Set<String>
    func pendingIdentifiers() async -> Set<String>
    func add(_ notice: FilingAlert.Notice) async throws
}

/// The filing-alert setting and baseline. Reads are queued and processed one at a time; turning
/// the setting on or off clears the baseline so the next read starts quietly.
@MainActor final class FilingAlertStore: ObservableObject {
    /// The result of the last processed read, shown under the setting.
    enum Outcome: Equatable {
        case baselineRecorded(Date)
        case delivered(count: Int, at: Date)
        case nothingNew(Date)
        case retryPending(count: Int, at: Date)
        case notificationsOff(Date)
        case saveFailed(Date)
    }

    static let enabledKey = "kea.filingAlerts.enabled.v1"
    static let filename = "filing-alert-baseline.json"

    private enum Read {
        case curated(OwnerFilingWatch)
        case listings(SECListingWatchReceipt, monthlyWatch: OwnerFilingWatch?)

        func plan(scope: FilingAlert.Scope, previous: FilingAlert.Baseline?, now: Date, deliver: Bool,
                  topics: Set<FilingAlert.Kind>) -> (baseline: FilingAlert.Baseline, deliver: [FilingAlert.Baseline.Entry]) {
            switch self {
            case .curated(let receipt):
                FilingAlert.plan(receipt, scope: scope, baseline: previous, now: now, deliver: deliver, topics: topics)
            case .listings(let receipt, let monthlyWatch):
                FilingAlert.planListed(receipt, origin: scope.origin, baseline: previous, now: now, deliver: deliver, topics: topics,
                                       monthlyEvidence: FilingAlert.monthlyEvidence(in: monthlyWatch, now: now))
            }
        }
    }

    @Published private(set) var enabled: Bool
    /// Filing types that may notify. Changing them keeps the filing record, so nothing replays.
    @Published private(set) var topics: Set<FilingAlert.Kind>
    @Published private(set) var authorization: FilingAlertAuthorization = .notDetermined
    @Published private(set) var baseline: FilingAlert.Baseline?
    @Published private(set) var outcome: Outcome?
    @Published private(set) var working = false

    private let center: FilingAlertCenter
    private let files: ResearchFileStore
    private let defaults: UserDefaults
    private let now: () -> Date
    private var tail: Task<Void, Never>?
    private var blocked = false
    private var settingsVersion = UUID()
    var enablementVersion: UUID { settingsVersion }

    init(center: FilingAlertCenter, files: ResearchFileStore, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.center = center; self.files = files; self.defaults = defaults; self.now = now
        enabled = defaults.bool(forKey: Self.enabledKey)
        topics = FilingAlert.Topics.decode(defaults.data(forKey: FilingAlert.Topics.key))
        switch files.load(FilingAlert.Baseline.self, from: Self.filename) {
        case .loaded(let value): baseline = value
        case .missing: baseline = nil
        // An unreadable record starts over quietly. If it couldn't be moved aside it's never overwritten.
        case .unreadable(let preserved): baseline = nil; blocked = preserved == nil
        }
    }

    /// Never prompts.
    func refresh() async { authorization = await center.authorization() }

    /// The only place Kea asks for notification permission: the reader turning the setting on.
    /// Turning it on or off clears the record, so the next monitor read starts quietly.
    func setEnabled(_ on: Bool) async {
        guard !working else { return }
        working = true
        defer { working = false }
        settingsVersion = UUID()
        if on {
            var current = await center.authorization()
            if current == .notDetermined { current = await center.requestAuthorization() ? .allowed : .denied }
            authorization = current
            guard current == .allowed else { persist(enabled: false); return }
        }
        persist(enabled: on)
        files.remove(Self.filename)
        baseline = nil
        outcome = nil
    }

    /// Turns one filing type on or off. Never prompts and never clears the record: filings seen while
    /// a type was off stay seen, so turning it back on doesn't announce them.
    func setTopic(_ kind: FilingAlert.Kind, on: Bool) {
        var next = topics
        if on { next.insert(kind) } else { next.remove(kind) }
        guard next != topics else { return }
        topics = next
        if let data = FilingAlert.Topics.encode(next) { defaults.set(data, forKey: FilingAlert.Topics.key) }
    }

    private func persist(enabled value: Bool) {
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
    }

    /// Up to 40 sent notifications for this server origin, newest first.
    func recentNotifications(origin: String?) -> [FilingAlert.Baseline.Entry] {
        guard let origin, let baseline, baseline.origin == origin, baseline.version == 1 else { return [] }
        return Array(baseline.entries.filter { $0.state == .sent }.sorted {
            let a = OwnerFilingCheckValidator.timestamp($0.publishedAt, dateAllowed: true) ?? .distantPast
            let b = OwnerFilingCheckValidator.timestamp($1.publishedAt, dateAllowed: true) ?? .distantPast
            return (a, $0.eventID) > (b, $1.eventID)
        }.prefix(40))
    }

    /// Call after a successful, validated `readFilingWatch()`. A failed read should not call this, so the record is kept.
    /// Reads are processed one at a time.
    func observe(_ receipt: OwnerFilingWatch, scope: FilingAlert.Scope?, isCurrent: @escaping () -> Bool = { true }) async {
        await enqueue(.curated(receipt), scope: scope, isCurrent: isCurrent)
    }

    /// Call after a successful listing-watch read. Skipped when there is nothing followed and nothing
    /// recorded.
    func observeListed(_ receipt: SECListingWatchReceipt, scope: FilingAlert.Scope?, monthlyWatch: OwnerFilingWatch? = nil,
                       isCurrent: @escaping () -> Bool = { true }) async {
        guard !receipt.results.isEmpty || baseline?.listedChecks?.isEmpty == false else { return }
        await enqueue(.listings(receipt, monthlyWatch: monthlyWatch), scope: scope, isCurrent: isCurrent)
    }

    private func enqueue(_ read: Read, scope: FilingAlert.Scope?, isCurrent: @escaping () -> Bool) async {
        guard enabled, let scope else { return }
        let version = settingsVersion
        let canDeliver = { self.enabled && self.settingsVersion == version && isCurrent() }
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            await self.process(read, scope: scope, isCurrent: canDeliver)
        }
        tail = task
        await task.value
    }

    private func process(_ read: Read, scope: FilingAlert.Scope, isCurrent: () -> Bool) async {
        guard !blocked, isCurrent() else { return }
        let moment = now()
        let currentAuthorization = await center.authorization()
        guard isCurrent() else { return }
        authorization = currentAuthorization
        let allowed = authorization == .allowed
        let firstRead = baseline?.origin != scope.origin
        let before = firstRead ? [] : Set(baseline?.issuers ?? [])
        let previousListings = Set((baseline?.listedChecks ?? [:]).keys)
        let planned = read.plan(scope: scope, previous: baseline, now: moment, deliver: allowed, topics: topics)
        var next = planned.baseline
        // Record the queue before any delivery so a crash or retry can never announce a filing twice.
        do { try files.save(next, to: Self.filename) } catch { outcome = .saveFailed(moment); return }
        baseline = next
        guard allowed else { outcome = .notificationsOff(moment); return }

        var delivered = 0, failed = 0, saveFailed = false
        if !planned.deliver.isEmpty {
            let existing = (await center.deliveredIdentifiers()).union(await center.pendingIdentifiers())
            for entry in planned.deliver {
                guard isCurrent() else { return }
                // A type turned off while this read was processing doesn't notify; its filing stays recorded as seen.
                guard entry.kind.map(topics.contains) == true else {
                    if let index = next.entries.firstIndex(where: { $0.eventID == entry.eventID }) { next.entries[index].state = .seen }
                    continue
                }
                let notice = FilingAlert.notice(for: entry)
                var sent = existing.contains(notice.identifier)
                if !sent {
                    do { try await center.add(notice); sent = true; delivered += 1 } catch { failed += 1 }
                }
                if sent, let index = next.entries.firstIndex(where: { $0.eventID == entry.eventID }) {
                    next.entries[index].state = .sent
                }
            }
            guard isCurrent() else { return }
            // If this save fails the file still says `queued`; the next read finds the delivered identifier and doesn't repeat it.
            do { try files.save(next, to: Self.filename) } catch { saveFailed = true }
            baseline = next
        }
        if saveFailed { outcome = .saveFailed(moment) }
        else if failed > 0 { outcome = .retryPending(count: failed, at: moment) }
        else if delivered > 0 { outcome = .delivered(count: delivered, at: moment) }
        else if firstRead || !Set(next.issuers).subtracting(before).isEmpty
            || !Set((next.listedChecks ?? [:]).keys).subtracting(previousListings).isEmpty { outcome = .baselineRecorded(moment) }
        else { outcome = .nothingNew(moment) }
    }

    /// One short, accurate sentence for the setting.
    func status(sampleMode: Bool, connected: Bool) -> String {
        if sampleMode { return "Off in sample mode. Sample filings never notify." }
        if !enabled {
            return authorization == .denied
                ? "Off. Notifications for Kea are turned off in Settings."
                : "Off. Turn on to be notified about new earnings releases and periodic reports."
        }
        if authorization == .denied { return "Notifications for Kea are turned off in Settings, so nothing is delivered." }
        if topics.isEmpty {
            return "All filing types are off. Choose a type to get alerts for new filings."
        }
        if !connected { return "On. Kea checks for new filings only when it reads your private filing monitor on this iPhone." }
        func time(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }
        switch outcome {
        case .saveFailed: return "Kea couldn’t save its filing record on this iPhone, so no notifications were sent."
        case .retryPending(let count, _): return "\(count == 1 ? "1 notification" : "\(count) notifications") couldn’t be scheduled. Kea retries on its next monitor check."
        case .delivered(let count, let at): return "Sent \(count == 1 ? "1 notification" : "\(count) notifications") at \(time(at)). New filings notify when Kea next checks the monitor on this iPhone."
        case .notificationsOff: return "Notifications are off for Kea, so new filings were recorded without notifying."
        case .baselineRecorded(let at), .nothingNew(let at):
            return "On. Current filings recorded at \(time(at)). Kea notifies you about new ones when it next checks the monitor on this iPhone."
        case nil:
            return baseline == nil
                ? "On. Kea records current filings at its next monitor check on this iPhone and notifies you only about later ones."
                : "On. Kea notifies you about new filings when it next checks the monitor on this iPhone."
        }
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import UserNotifications

/// The list of recent filing notifications, each opening its filing.
struct FilingNotificationsView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var reader: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var alerts = FilingAlertStore.shared

    var body: some View {
        let entries = owner.isConnected && reader.mode != .demo ? alerts.recentNotifications(origin: owner.returnOrigin) : []
        let rows = entries.compactMap { entry in destination(entry).map { (entry: entry, route: $0) } }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if rows.isEmpty {
                    SectionHeader(title: "No filing notifications yet")
                    Text(owner.isConnected ? "New filing notifications from your followed companies will appear here."
                         : "Connect Kea to see filing notifications from your followed companies.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    if !owner.isConnected {
                        Button("Connection settings") { router.showSettings = true }.buttonStyle(SecondaryButtonStyle())
                    }
                } else {
                    SectionHeader(title: "Recent SEC alerts", detail: "Scheduled by Kea on this iPhone")
                    ForEach(rows, id: \.entry.eventID) { row in
                        Button { router.push(row.route, in: .updates) } label: {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(FilingAlert.notice(for: row.entry).title).font(.kea(.headline)).foregroundStyle(Palette.ink)
                                    Text("Filed \(ResearchDate.display(String(row.entry.publishedAt.prefix(10))))")
                                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.faint).accessibilityHidden(true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityIdentifier("filingNotifications.\(row.entry.eventID)")
                        Hairline()
                    }
                }
                FilingAlertSetting(sampleMode: reader.mode == .demo, connected: owner.isConnected)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("Filing notifications")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func destination(_ entry: FilingAlert.Baseline.Entry) -> Route? {
        if entry.listedReport != nil || entry.issuerReport != nil {
            guard let report = entry.originalReport else { return nil }
            return .listedFilingNotice(report)
        }
        guard let event = FilingAlert.route(from: FilingAlert.routing(symbol: entry.symbol, eventID: entry.eventID)),
              owner.companies.contains(where: { $0.symbol == event.symbol && $0.cik == FilingAlert.issuer(of: event.eventID) }) else { return nil }
        return .filingUpdate(symbol: event.symbol, eventID: event.eventID)
    }
}

/// The page a followed-listing notification opens: the filing and links to the listing.
struct ListedFilingNotificationPage: View {
    let report: FilingAlert.ListedReport
    let origin: AppTab
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var reader: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var issuerRead: (session: UUID, receipt: OwnerFilingWatch)?
    @State private var issuerLoading: EvidenceRequest?
    @State private var issuerFailed: UUID?
    @State private var issuerRetry = 0
    @State private var statementRead: (session: UUID, receipt: SECListingStatementReceipt)?
    @State private var readingSession: UUID?
    @State private var statementFailed: UUID?
    @State private var attempt = 0
    @State private var includedEvidence: IncludedEvidence?
    @State private var workspace: OwnerWorkspaceStart?
    @ScaledMetric(relativeTo: .largeTitle) private var figureSize: CGFloat = 44

    private var evidenceSession: UUID? {
        owner.isConnected && reader.mode != .demo && report.canOpen
            ? owner.sessionID : nil
    }

    private var readsStatement: Bool { SECListingStatementReceipt.comparisonPeriod(report.form) != nil }
    private struct EvidenceRequest: Equatable {
        let session: UUID?
        let attempt: Int
    }

    private struct IncludedEvidence {
        let report: FilingAlert.ListedReport
        let statement: SECListingDetailReceipt.ReportedChanges.Report?
        let earnings: [OwnerFilingWatch.Item]
    }

    private var includedRequest: FilingAlert.ListedReport? {
        reader.mode != .demo && report.canOpen && (readsStatement || report.form == "8-K") ? report : nil
    }

    private var checkedStatement: SECListingStatementReceipt? {
        guard let session = evidenceSession, statementRead?.session == session else { return nil }
        return statementRead?.receipt
    }

    private var watched: SECListingWatchReceipt.Entry? {
        guard evidenceSession != nil else { return nil }
        return owner.currentListingWatch?.entry(for: report.listing)
    }

    private var issuerRegistered: Bool {
        evidenceSession != nil && owner.companies.contains { $0.symbol == report.listing.symbol && $0.cik == report.listing.cik }
    }

    private var issuerRequest: EvidenceRequest {
        let visible = scenePhase == .active && router.tab == origin && workspace == nil
        return .init(session: visible && issuerRegistered ? evidenceSession : nil, attempt: issuerRetry)
    }

    private var issuerWatch: OwnerFilingWatch? {
        guard issuerRegistered else { return nil }
        return owner.currentFilingWatch ?? (issuerRead?.session == evidenceSession ? issuerRead?.receipt : nil)
    }

    var body: some View {
        if report.canOpen, let source = report.source {
            let now = Date.now
            let request = issuerRequest
            let archived = includedEvidence.flatMap { $0.report == includedRequest ? $0 : nil }
            let earnings = archived.flatMap { exactEarnings(bundled: $0.earnings, now: now) }
            let item = report.verifiedIssuerItem(in: issuerWatch, now: now)
            let reportedEvent = item?.verifiedCurrentEvent(now: now)
            let connectedFigures = verifiedFigures(source: source, now: now)
            let includedFigures = connectedFigures == nil
                ? archived?.statement.flatMap { DigestReportedFigures.statement($0, source: source, locale: locale) }
                : nil
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SectionHeader(title: report.listing.name, detail: "\(report.listing.symbol) · \(report.listing.exchange)")
                    Text("Form \(report.form) · Filed \(ResearchDate.display(report.filedAt))")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    if let reportedEvent {
                        SectionHeader(title: reportedEvent.title, detail: "Reported in the SEC filing")
                        Text(reportedEvent.detail(locale: locale)).font(.kea(.subheadline))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("listedFilingAlert.currentEvent")
                    }
                    if let figures = earnings?.figures ?? connectedFigures ?? includedFigures {
                        if includedFigures != nil || earnings?.included == true {
                            IncludedSECSourceLabel().accessibilityIdentifier("listedFilingAlert.includedFigures")
                        }
                        reportedFigures(figures)
                        if figures.isEarningsExhibit {
                            CompactSECFilingLink(title: "Read earnings exhibit", url: figures.source)
                        }
                    } else if reportedEvent == nil && ((includedRequest != nil && archived == nil)
                                || (readingSession != nil && readingSession == evidenceSession)
                                || (report.isTSMMonthlyDocument && issuerLoading?.session != nil && issuerLoading?.session == evidenceSession)) {
                        ProgressView("Checking for reported figures").font(.kea(.footnote))
                    } else if readsStatement, let session = evidenceSession {
                        if statementFailed == session {
                            Text("Kea couldn’t check the reported figures for this filing.")
                                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                            Button("Retry figures") { attempt += 1 }.buttonStyle(SecondaryButtonStyle())
                        } else if checkedStatement?.status == .noComparablePeriod {
                            Text("The available SEC data has no comparable prior-year figures for this filing.")
                                .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        }
                    } else if report.isTSMMonthlyDocument {
                        Text("Verified figures for this month are unavailable here. The original report is available below.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    CompactSECFilingLink(title: "Open original SEC filing", url: source)
                        .accessibilityIdentifier("listedFilingAlert.original")
                    if let earnings {
                        NavigationLink {
                            ListedEarningsHistoryReader(listing: report.listing, openingReleaseID: report.eventID,
                                                        retainedReleases: [earnings.item], embedded: true)
                        } label: {
                            Label("Read this quarter", systemImage: "chart.bar.xaxis")
                                .font(.kea(.footnote, weight: .semibold)).frame(minHeight: 44)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("listedFilingAlert.quarter")
                    }
                    if let note = checkedStatement?.verifiedManagementNotes(now: now).first
                        ?? watched?.verifiedManagementNotes(for: report.filing, now: now).first {
                        FilingManagementExcerpt(note: note)
                    }
                    if evidenceSession != nil { briefStatus(item, now: now) }
                    if readsStatement && reader.mode != .demo {
                        NavigationLink {
                            SECListingStatementView(listing: report.listing, filing: report.filing)
                        } label: {
                            Text("Read what changed").font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                        }
                    }
                    Button("Open company") { router.push(.secListing(report.listing), in: origin) }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("listedFilingAlert.company")
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20).readableWidth()
            }
            .canvasBackground().navigationTitle("Filing update").navigationBarTitleDisplayMode(.inline)
            .task(id: includedRequest) { await readIncludedEvidence() }
            .task(id: EvidenceRequest(session: evidenceSession, attempt: attempt)) {
                guard let session = evidenceSession else { return }
                await refreshEvidence(session: session)
            }
            .task(id: request) { await watchBrief(request) }
            .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
            .onChange(of: owner.sessionID) { _, _ in workspace = nil }
            .onChange(of: reader.mode) { _, _ in workspace = nil }
        } else {
            RouteUnavailableView(title: "Filing unavailable", message: "Open Followed stock filings in Updates to find the company’s latest reports.")
        }
    }

    private func verifiedFigures(source: URL, now: Date) -> DigestReportedFigures? {
        if report.isTSMMonthlyDocument {
            return report.monthlyRevenue(in: issuerWatch, now: now).map { .monthly($0, locale: locale) }
        }
        if let statement = checkedStatement?.comparison ?? watched?.verifiedStatementPreview(for: report.filing, now: now) {
            return .statement(statement, source: source, locale: locale)
        }
        return nil
    }

    private func exactEarnings(bundled: [OwnerFilingWatch.Item], now: Date) -> (item: OwnerFilingWatch.Item, figures: DigestReportedFigures, included: Bool)? {
        guard report.form == "8-K" else { return nil }
        let checked = [watched?.verifiedEarningsRelease(for: report.filing, now: now), report.verifiedIssuerItem(in: issuerWatch, now: now)]
            .compactMap { $0 }.filter { report.matches($0, now: now) }
        let company = ResearchCompany(symbol: report.listing.symbol, name: report.listing.name, cik: report.listing.cik)
        guard let event = EarningsCalendarEvent.releases(nil, archived: checked, bundled: bundled, companies: [company], now: now).first,
              let result = event.result, let revenue = result.revenue,
              let item = (checked + bundled).first(where: { EarningsCalendarResult.from($0, now: now) == result }) else { return nil }
        let figures = DigestReportedFigures.release(revenue, eps: result.eps, locale: locale, dilutedEPSLabel: "GAAP diluted EPS")
        return (item, figures, event.includedReport)
    }

    @MainActor private func readIncludedEvidence() async {
        guard let requested = includedRequest, includedEvidence?.report != requested else { return }
        let readsStatement = readsStatement
        let archived = await Task.detached(priority: .userInitiated) {
            let now = Date.now
            let statement = readsStatement
                ? IncludedListedFinancialHistory.exactComparison(for: requested.listing, filing: requested.filing, now: now)
                : nil
            let earnings = requested.form == "8-K"
                ? (IncludedListedEarnings.forListing(requested.listing, now: now) + IncludedListedEarnings.history(for: requested.listing, now: now))
                    .filter { requested.matches($0, now: now) }
                : []
            return IncludedEvidence(report: requested, statement: statement, earnings: earnings)
        }.value
        guard !Task.isCancelled, includedRequest == requested else { return }
        includedEvidence = archived
    }

    @MainActor private func refreshEvidence(session: UUID) async {
        readingSession = session
        statementFailed = nil
        defer { if readingSession == session { readingSession = nil } }
        if report.form != "6-K" { _ = try? await owner.readListingWatch() }
        if readsStatement, checkedStatement == nil, evidenceSession == session, !Task.isCancelled,
           watched?.verifiedStatementPreview(for: report.filing, now: .now) == nil {
            do {
                let receipt = try await owner.readListingStatement(report.listing, filing: report.filing)
                guard !Task.isCancelled, evidenceSession == session else { return }
                if let receipt, receipt.status != .unavailable {
                    statementRead = (session, receipt)
                } else {
                    statementFailed = session
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled, evidenceSession == session { statementFailed = session }
            }
        }
    }

    @MainActor private func watchBrief(_ request: EvidenceRequest) async {
        guard let session = request.session else { return }
        while !Task.isCancelled, issuerRequest == request {
            issuerLoading = request
            do {
                let receipt = try await owner.readFilingWatch()
                guard !Task.isCancelled, issuerRequest == request else { break }
                if let receipt { issuerRead = (session, receipt) }
                issuerFailed = nil
            } catch is CancellationError {
                break
            } catch {
                guard !Task.isCancelled, issuerRequest == request else { break }
                issuerFailed = session
            }
            if issuerLoading == request { issuerLoading = nil }
            guard let item = report.verifiedIssuerItem(in: issuerWatch, now: .now),
                  item.status == .queued || item.status == .running else { return }
            do { try await Task.sleep(for: .seconds(30)) }
            catch { return }
        }
        if issuerLoading == request { issuerLoading = nil }
    }

    @ViewBuilder private func briefStatus(_ item: OwnerFilingWatch.Item?, now: Date) -> some View {
        if let ready = report.readyBrief(in: issuerWatch, now: now), let version = ready.versionId {
            openBrief(ready, version: version)
        } else if let session = evidenceSession, issuerRegistered {
            let pending = item?.status == .queued || item?.status == .running
            let failed = issuerFailed == session
            let status: String? = switch item?.status {
            case .queued, .running: "Preparing a Kea brief"
            case .needsSourceSelection: "The brief is waiting for source review."
            case .budgetExhausted: "The remaining AI balance is too low for this brief."
            case .failed: "Kea couldn’t prepare a brief for this filing."
            default: nil
            }
            if let status {
                Text(status).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("listedFilingAlert.briefStatus")
            }
            if failed {
                Text("Kea couldn’t check the brief status.").font(.kea(.footnote)).foregroundStyle(Palette.caution)
                    .accessibilityIdentifier("listedFilingAlert.briefStatusFailed")
            }
            if pending || failed {
                let checking = issuerLoading?.session == session
                Button(checking ? "Checking brief status…" : "Check brief status") { issuerRetry += 1 }
                    .buttonStyle(SecondaryButtonStyle()).disabled(checking)
                    .accessibilityIdentifier("listedFilingAlert.checkBrief")
            }
        }
    }

    private func openBrief(_ item: OwnerFilingWatch.Item, version: String) -> some View {
        let session = owner.sessionID
        return Button("Read Kea brief") {
            guard owner.sessionID == session, report.readyBrief(in: issuerWatch, now: .now)?.versionId == version else { return }
            let saved = owner.availableSavedDraft(version)
            let preferSaved = saved.map { item.matches($0, issuer: owner.ownerCompany(item.symbol)) } ?? false
            workspace = .init(route: .draft(symbol: item.symbol, versionID: version, preferSaved: preferSaved), filingEventID: report.eventID)
        }
        .buttonStyle(SecondaryButtonStyle())
        .accessibilityIdentifier("listedFilingAlert.brief")
    }

    private func reportedFigures(_ figures: DigestReportedFigures) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(figures.lines.enumerated()), id: \.offset) { index, line in
                if index > 0 { Hairline() }
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.label).font(.kea(.subheadline, weight: .semibold))
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            amount(line, leading: index == 0)
                            movement(line).fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            amount(line, leading: index == 0)
                            movement(line)
                        }
                    }
                    if let prior = line.prior {
                        Text("\(prior) a year earlier").font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                    }
                }
            }
            Text(figures.period).font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("listedFilingAlert.reportedFigures")
    }

    private func amount(_ line: DigestReportedFigures.Line, leading: Bool) -> some View {
        Text(line.current).font(leading ? .display(size: figureSize, weight: .light) : .kea(.headline))
            .monospacedDigit()
    }

    @ViewBuilder private func movement(_ line: DigestReportedFigures.Line) -> some View {
        if let change = line.styledChange(locale: locale) {
            change.font(.kea(.footnote, weight: .semibold)).monospacedDigit()
        }
    }
}

/// `FilingAlertCenter` over UNUserNotificationCenter. Only Kea's filing identifiers are listed.
@MainActor final class SystemFilingAlertCenter: FilingAlertCenter {
    private let center = UNUserNotificationCenter.current()

    func authorization() async -> FilingAlertAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: .allowed
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func deliveredIdentifiers() async -> Set<String> {
        Set(await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(FilingAlert.prefix) })
    }

    func pendingIdentifiers() async -> Set<String> {
        Set(await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(FilingAlert.prefix) })
    }

    func add(_ notice: FilingAlert.Notice) async throws {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        content.threadIdentifier = "kea.filing"
        content.userInfo = notice.userInfo
        // Deliver now; the stable identifier replaces rather than repeats.
        try await center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
    }
}

extension FilingAlertStore {
    /// The record names the private origin and filing identities, so it lives with private owner data.
    static let shared = FilingAlertStore(center: SystemFilingAlertCenter(), files: .privateOwner)
}

/// The visible opt-in. Place it in Alerts; it never prompts until the reader turns it on.
struct FilingAlertSetting: View {
    let sampleMode: Bool
    let connected: Bool
    @ObservedObject var store: FilingAlertStore = .shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Filing notifications", isOn: Binding(get: { store.enabled && !sampleMode }, set: { on in
                Task { await store.setEnabled(on) }
            }))
            .disabled(sampleMode || store.working)
            .accessibilityIdentifier("alerts.filingNotifications")
            Text(store.status(sampleMode: sampleMode, connected: connected))
                .font(.kea(.footnote)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.enabled && connected && !sampleMode && !store.topics.isEmpty {
                Text("While Kea is open, it checks about every two minutes. iOS may also run checks in the background.")
                    .font(.kea(.footnote)).foregroundStyle(.secondary)
            }
            if store.enabled && !sampleMode {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notify about").font(.kea(.footnote, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(FilingAlert.Kind.allCases) { kind in
                        Toggle(isOn: Binding(get: { store.topics.contains(kind) }, set: { store.setTopic(kind, on: $0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind.topic).font(.kea(.subheadline))
                                Text(kind.forms).font(.kea(.caption)).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(store.working)
                        .accessibilityIdentifier("alerts.filingTopic.\(kind.rawValue)")
                    }
                }
                .padding(.leading, 12)
            }
            if !sampleMode && store.authorization == .denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Button("Open notification settings") { openURL(url) }.font(.kea(.footnote, weight: .semibold))
            }
        }
        .task { await store.refresh() }
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await store.refresh() } } }
    }
}
#endif
