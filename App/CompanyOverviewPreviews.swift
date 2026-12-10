//
//  CompanyOverviewPreviews.swift
//  Kea
//
//  Overview previews on a company page: latest filings, latest insider transactions and
//  same-industry peers, read from data the private server already keeps. Foundation logic first
//  (`CompanyOverviewPreview`), SwiftUI views below.
//  Design: docs/ui/company.md
//  Design: docs/design/company-research.md
//

import Foundation

/// Overview previews: the latest filings, the latest insider transactions and same-industry
/// companies, read from data the private desk already keeps. Each preview shows only verified
/// records and links to the full section that already exists. Foundation only, so it can be
/// checked off-device; the SwiftUI views are below.
enum CompanyOverviewPreview {
    static let filingLimit = 3
    static let insiderLimit = 3
    static let insiderWindowDays = 90
    static let peerLimit = 6

    // MARK: Filings

    /// The newest filings in a wider listing's already-loaded receipt, newest first. Empty when the
    /// receipt has no checked filings, so the preview stays hidden rather than implying none exist.
    static func latestFilings(_ receipt: SECListingDetailReceipt, listing: SECListing,
                              limit: Int = filingLimit) -> [SECListingDetailReceipt.Filing] {
        guard receipt.filingsRetrievedAt != nil, limit > 0 else { return [] }
        return Array(receipt.filings
            .filter { listing.originalURL($0.documentUrl, accession: $0.accession) != nil }
            .sorted { ($0.filedAt, $0.accession) > ($1.filedAt, $1.accession) }
            .prefix(limit))
    }

    // MARK: Insider transactions

    struct InsiderSummary: Equatable {
        enum Totals: Equatable {
            /// Counts of purchases and sales with a transaction date in `[start, end]`.
            case verified(start: String, end: String, purchases: Int, sales: Int)
            /// No totals: the reason the source can't support them for the whole window.
            case withheld(String)
        }
        let rows: [SECInsiderHistory.Transaction]
        let totals: Totals
    }

    /// The latest reported transactions, plus purchase and sale counts only when the sources
    /// cover every filing for the whole window. Nil when there is no ownership source.
    static func insider(_ history: SECInsiderHistory, windowDays: Int = insiderWindowDays,
                        limit: Int = insiderLimit) -> InsiderSummary? {
        guard history.status == .available else { return nil }
        // The history is already ordered by filing date, newest first.
        let rows = Array(history.transactions.prefix(max(0, limit)))
        return InsiderSummary(rows: rows, totals: totals(history, windowDays: windowDays))
    }

    static func totals(_ history: SECInsiderHistory, windowDays: Int) -> InsiderSummary.Totals {
        guard let recent = history.recentCheck, let checked = OwnerFilingCheckValidator.timestamp(recent.checkedAt) else {
            return .withheld("Filings after the latest SEC data set haven’t been checked.")
        }
        guard !recent.hasUnreadReports else {
            return .withheld("Some newer filings haven’t been read yet.")
        }
        let end = day(checked)
        guard let startDate = Calendar.utc.date(byAdding: .day, value: -windowDays, to: checked) else {
            return .withheld("The window couldn’t be dated.")
        }
        let start = day(startDate)
        // Quarterly data sets must run without a gap from the latest back to one that starts on or before the window.
        guard contiguous(history.archives.map(\.quarter)), let oldest = history.archives.last,
              let covered = quarterStart(oldest.quarter), covered <= start else {
            return .withheld("The SEC data sets don’t cover the full \(windowDays) days.")
        }
        // The page drops the oldest filings first. Every filing in the window is present only
        // when the page ends with one filed before the window starts.
        if history.hasMore, !(history.transactions.last.map { $0.filing.filedAt < start } ?? false) {
            return .withheld("Only the latest \(SECInsiderHistory.transactionLimit) transactions are available.")
        }
        let window = start...end
        // A correction can move a transaction date outside the window of the original report.
        let hasAmendment = history.transactions.contains { row in
            row.filing.form == "4/A" && (window.contains(row.transactionDate) || window.contains(row.filing.filedAt)
                                        || row.filing.originalFilingDate.map(window.contains) == true)
        }
        guard !hasAmendment else {
            return .withheld("Amended reports in this window can restate earlier ones.")
        }
        let inWindow = history.transactions.filter { window.contains($0.transactionDate) }
        return .verified(start: start, end: end,
                         purchases: inWindow.filter { $0.code == .purchase }.count,
                         sales: inWindow.filter { $0.code == .sale }.count)
    }

    /// "2026q3" → "2026-07-01".
    static func quarterStart(_ quarter: String) -> String? {
        guard quarter.range(of: #"\A20[0-9]{2}q[1-4]\z"#, options: .regularExpression) != nil,
              let year = Int(quarter.prefix(4)), let number = Int(quarter.suffix(1)) else { return nil }
        return String(format: "%04d-%02d-01", year, 3 * (number - 1) + 1)
    }

    /// Newest first, each the quarter immediately before the previous one.
    static func contiguous(_ quarters: [String]) -> Bool {
        func index(_ quarter: String) -> Int? {
            guard quarterStart(quarter) != nil, let year = Int(quarter.prefix(4)), let number = Int(quarter.suffix(1)) else { return nil }
            return year * 4 + number - 1
        }
        let indexes = quarters.map(index)
        guard !indexes.isEmpty, !indexes.contains(nil) else { return false }
        return zip(indexes, indexes.dropFirst()).allSatisfy { $0! - $1! == 1 }
    }

    static func totalsText(_ totals: InsiderSummary.Totals) -> String {
        switch totals {
        case let .verified(start, end, purchases, sales):
            let range = "\(ResearchDate.display(start)) to \(ResearchDate.display(end))"
            if purchases == 0 && sales == 0 { return "No purchases or sales with transaction dates \(range)." }
            return "\(count(purchases, "purchase")) and \(count(sales, "sale")) with transaction dates \(range)."
        case let .withheld(reason):
            return "Totals not shown. \(reason)"
        }
    }

    static func rowTitle(_ row: SECInsiderHistory.Transaction) -> String {
        "\(SECInsiderText.kind(row)) · \(SECInsiderText.reporters(row))"
    }

    static func rowDetail(_ row: SECInsiderHistory.Transaction, shares: String) -> String {
        "\(shares) shares · Transaction \(ResearchDate.display(row.transactionDate)) · Reported \(ResearchDate.display(row.filing.filedAt))"
    }

    private static func count(_ value: Int, _ noun: String) -> String { "\(value) \(noun)\(value == 1 ? "" : "s")" }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: Same industry

    struct PeerRail: Equatable {
        let industry: String
        let code: String
        let companies: [ResearchCompany]
    }

    /// Same-industry companies Kea supports: a candidate is kept only when exactly one supported
    /// company has its ticker and issuer CIK, so every entry opens a real company page.
    static func peers(_ peers: SECIndustryPeers, supported: [ResearchCompany], excluding company: SECListing,
                      limit: Int = peerLimit) -> PeerRail? {
        guard peers.status == .available, let classification = peers.classification, limit > 0 else { return nil }
        var seen = Set<String>()
        let companies = peers.candidates.compactMap { candidate -> ResearchCompany? in
            let listing = candidate.listing
            guard listing.cik != company.cik else { return nil }
            let matches = supported.filter { $0.symbol == listing.symbol && $0.cik == listing.cik }
            guard matches.count == 1, seen.insert(matches[0].symbol).inserted else { return nil }
            return matches[0]
        }
        guard !companies.isEmpty else { return nil }
        return PeerRail(industry: classification.name, code: classification.code, companies: Array(companies.prefix(limit)))
    }
}

private extension Calendar {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
}

#if canImport(UIKit)
import SwiftUI

/// Results kept for the current private session, so opening a company again or switching tabs
/// doesn't repeat the SEC-backed reads. Keys always include the session and the exact listing.
@MainActor
final class CompanyOverviewPreviewCache {
    static let shared = CompanyOverviewPreviewCache()
    static let maxAge: TimeInterval = 30 * 60
    private static let capacity = 64

    private var entries: [String: (value: Any, at: Date)] = [:]

    func value<T>(_ key: String, session: UUID, as type: T.Type, now: Date = Date()) -> T? {
        guard let entry = entries[Self.scoped(key, session)], now.timeIntervalSince(entry.at) < Self.maxAge else { return nil }
        return entry.value as? T
    }

    func store(_ value: Any, for key: String, session: UUID, now: Date = Date()) {
        // Another session's results are never shown, so they go as soon as this session writes.
        let prefix = session.uuidString + "|"
        entries = entries.filter { $0.key.hasPrefix(prefix) && now.timeIntervalSince($0.value.at) < Self.maxAge }
        if entries.count >= Self.capacity, let oldest = entries.min(by: { $0.value.at < $1.value.at })?.key {
            entries.removeValue(forKey: oldest)
        }
        entries[Self.scoped(key, session)] = (value, now)
    }

    private static func scoped(_ key: String, _ session: UUID) -> String { session.uuidString + "|" + key }
}

/// The verified preview results for one page. Each value carries the key it was read for (session plus
/// the exact company or listing), so nothing from another session, company or listing is ever shown.
/// The page starts `load` from a view that is always on screen next to where the previews appear.
@MainActor
final class CompanyOverviewActivity: ObservableObject {
    @Published private var filings: (key: String, value: OwnerFilingWatch.RecentFilings)?
    @Published private var listing: (key: String, value: SECListing)?
    @Published private var insider: (key: String, value: CompanyOverviewPreview.InsiderSummary)?
    @Published private var peers: (key: String, value: CompanyOverviewPreview.PeerRail)?

    private let cache = CompanyOverviewPreviewCache.shared

    /// Nil unless connected and the company is in this session's verified directory with its CIK.
    static func key(owner: OwnerResearchStore, company: ResearchCompany) -> String? {
        guard owner.isConnected, !company.cik.isEmpty,
              owner.companies.contains(where: { $0.symbol == company.symbol && $0.cik == company.cik }) else { return nil }
        return "\(owner.sessionID)|company|\(company.symbol)|\(company.cik)"
    }

    static func key(owner: OwnerResearchStore, listing: SECListing) -> String? {
        owner.isConnected && listing.valid ? "\(owner.sessionID)|listing|\(listing.id)" : nil
    }

    func recentFilings(_ key: String?) -> OwnerFilingWatch.RecentFilings? { key.flatMap { filings?.key == $0 ? filings?.value : nil } }
    func confirmedListing(_ key: String?) -> SECListing? { key.flatMap { listing?.key == $0 ? listing?.value : nil } }
    func insiderSummary(_ key: String?) -> CompanyOverviewPreview.InsiderSummary? { key.flatMap { insider?.key == $0 ? insider?.value : nil } }
    func peerRail(_ key: String?) -> CompanyOverviewPreview.PeerRail? { key.flatMap { peers?.key == $0 ? peers?.value : nil } }

    /// A curated company: the monitor's retained filings, then its exact SEC listing (same ticker and
    /// CIK) before any ownership or industry read.
    func load(company: ResearchCompany, owner: OwnerResearchStore) async {
        guard let key = Self.key(owner: owner, company: company) else { return }
        let session = owner.sessionID
        func current() -> Bool { !Task.isCancelled && owner.isConnected && owner.sessionID == session && Self.key(owner: owner, company: company) == key }

        if let cached = cache.value("filings|" + key, session: session, as: OwnerFilingWatch.RecentFilings.self) {
            filings = (key, cached)
        } else if let receipt = try? await owner.readFilingWatch(), current(),
                  let recent = receipt.recentFilings(for: company, companies: owner.companies, now: Date(),
                                                     limit: CompanyOverviewPreview.filingLimit) {
            cache.store(recent, for: "filings|" + key, session: session)
            filings = (key, recent)
        }

        var found = cache.value("listing|" + key, session: session, as: SECListing.self)
        if found == nil, let confirmed = try? await owner.exactListing(for: company), current(),
           confirmed.symbol == company.symbol, confirmed.cik == company.cik {
            cache.store(confirmed, for: "listing|" + key, session: session)
            found = confirmed
        }
        guard let found, current() else { return }
        listing = (key, found)
        await load(listing: found, owner: owner, as: key)
    }

    /// Insider activity and supported same-industry companies for an exact listing.
    func load(listing: SECListing, owner: OwnerResearchStore, as pageKey: String? = nil) async {
        guard let listingKey = Self.key(owner: owner, listing: listing) else { return }
        let key = pageKey ?? listingKey
        let session = owner.sessionID
        func current() -> Bool { !Task.isCancelled && owner.isConnected && owner.sessionID == session }

        if let cached = cache.value("insider|" + listingKey, session: session, as: CompanyOverviewPreview.InsiderSummary.self) {
            insider = (key, cached)
        } else if let history = try? await owner.readListingInsider(listing), current(),
                  let summary = CompanyOverviewPreview.insider(history) {
            cache.store(summary, for: "insider|" + listingKey, session: session)
            insider = (key, summary)
        }
        if let cached = cache.value("peers|" + listingKey, session: session, as: CompanyOverviewPreview.PeerRail.self) {
            peers = (key, cached)
        } else if let reply = try? await owner.readIndustryPeers(listing), current(),
                  let rail = CompanyOverviewPreview.peers(reply, supported: owner.companies, excluding: listing) {
            cache.store(rail, for: "peers|" + listingKey, session: session)
            peers = (key, rail)
        }
    }
}

/// Latest filings, insider activity and same-industry companies for a curated company. Renders nothing
/// until a section has verified content, so a disconnected or unverified page shows no gap.
struct CompanyOverviewActivityView: View {
    @ObservedObject var activity: CompanyOverviewActivity
    let company: ResearchCompany
    let openSources: () -> Void
    let openCompany: (String) -> Void
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        let key = CompanyOverviewActivity.key(owner: owner, company: company)
        if let filings = activity.recentFilings(key) {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "Latest filings", trailing: ("All sources", openSources))
                ForEach(filings.items) { item in
                    if let url = URL(string: item.sourceUrl) {
                        let title = item.filingTitle == item.form ? "Form \(item.form)" : "\(item.filingTitle) · Form \(item.form)"
                        OverviewFilingRow(title: title, filed: ownerClock(item.publishedAt), url: url)
                            .accessibilityIdentifier("company.overview.filing.\(item.eventId)")
                    }
                }
                Text("Monitor last checked \(ownerClock(filings.checkedAt))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("company.overview.filings")
        }
        if let listing = activity.confirmedListing(key) {
            if let summary = activity.insiderSummary(key) { OverviewInsiderPreview(listing: listing, summary: summary) }
            if let rail = activity.peerRail(key) { OverviewPeerRail(rail: rail, openCompany: openCompany) }
        }
    }
}

/// The wider SEC listing page's previews: the latest filings from the receipt it already loaded,
/// then insider activity and supported same-industry companies for this exact listing.
struct SECListingOverviewActivityView: View {
    @ObservedObject var activity: CompanyOverviewActivity
    let listing: SECListing
    let receipt: SECListingDetailReceipt
    let openFilings: () -> Void
    let openCompany: (String) -> Void
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        let filings = CompanyOverviewPreview.latestFilings(receipt, listing: listing)
        if !filings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "Latest filings", trailing: ("All filings", openFilings))
                ForEach(filings) { filing in
                    if let url = listing.originalURL(filing.documentUrl, accession: filing.accession) {
                        OverviewFilingRow(title: "Form \(filing.form)", filed: ResearchDate.display(filing.filedAt), url: url)
                            .accessibilityIdentifier("sec.listing.overview.filing.\(filing.accession)")
                    }
                }
            }
            .accessibilityIdentifier("sec.listing.overview.filings")
        }
        let key = CompanyOverviewActivity.key(owner: owner, listing: listing)
        if let summary = activity.insiderSummary(key) { OverviewInsiderPreview(listing: listing, summary: summary) }
        if let rail = activity.peerRail(key) { OverviewPeerRail(rail: rail, openCompany: openCompany) }
    }
}

/// One filing: the form and kind as a link to the original SEC document, with its filing date.
private struct OverviewFilingRow: View {
    let title: String
    /// Already formatted for display.
    let filed: String
    let url: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CompactSECFilingLink(title: title, url: url)
                .accessibilityLabel("\(title), filed \(filed)")
            Text("Filed \(filed)").font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            Hairline()
        }
    }
}

/// The latest Form 4 purchases and sales, with counts only when the sources cover the whole window.
private struct OverviewInsiderPreview: View {
    let listing: SECListing
    let summary: CompanyOverviewPreview.InsiderSummary
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Insider activity", detail: "Purchases and sales reported on SEC Form 4.")
            Text(CompanyOverviewPreview.totalsText(summary.totals))
                .font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("company.overview.insider.totals")
            ForEach(summary.rows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(CompanyOverviewPreview.rowTitle(row)).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(CompanyOverviewPreview.rowDetail(row, shares: amount(row.shares)))
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("company.overview.insider.row.\(row.id)")
                Hairline()
            }
            NavigationLink {
                SECInsiderTransactionsView(listing: listing).id(owner.sessionID)
            } label: {
                HStack(spacing: 4) {
                    Text("All insider transactions")
                    Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).accessibilityHidden(true)
                }
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.focus)
                .frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("company.overview.insider.all")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("company.overview.insider")
    }

    /// The as-filed decimal with grouping; never a currency.
    private func amount(_ raw: String) -> String {
        guard let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")) else { return raw }
        return value.formatted(.number.precision(.fractionLength(0...12)).locale(locale))
    }
}

/// Supported companies in the same SEC industry, each opening its own company page.
private struct OverviewPeerRail: View {
    let rail: CompanyOverviewPreview.PeerRail
    let openCompany: (String) -> Void
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Same industry", detail: "\(rail.industry) · SIC \(rail.code). Companies Kea covers.",
                          trailing: ("Screen industry", { router.push(.reportedIndustryScreen(code: rail.code)) }))
            ScrollView(.horizontal, showsIndicators: false) {
                // Equal-height cards, text from the top, however many lines a name takes.
                HStack(alignment: .top, spacing: 10) {
                    ForEach(rail.companies) { company in
                        Button { openCompany(company.symbol) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                                Text(company.displayName).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                            }
                            .frame(width: 140, alignment: .leading)
                            .frame(minHeight: 44, maxHeight: .infinity, alignment: .topLeading)
                            .surface(padding: 12)
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityLabel("\(company.displayName), \(company.symbol)")
                        .accessibilityHint("Opens this company")
                        .accessibilityIdentifier("company.overview.peer.\(company.symbol)")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("company.overview.peers")
    }
}
#endif
