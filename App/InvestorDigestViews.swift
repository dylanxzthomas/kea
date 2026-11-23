import Foundation

struct PortfolioDigestScope {
    let name: String
    let symbols: Set<String>
    let isSample: Bool
    func companies(in directory: [ResearchCompany]) -> [ResearchCompany] {
        directory.filter { symbols.contains($0.symbol) }
    }
}

/// Current vs prior-year reported figures for one filing, read only from that filing's own verified
/// exhibit or monthly release (OwnerFilingWatch's verification). Native currency and per-share units;
/// a figure the exhibit doesn't verify is left out, never estimated.
struct DigestReportedFigures: Equatable {
    struct Line: Equatable {
        let label: String
        let current: String
        let prior: String
        /// Year-over-year change, when the prior figure allows one.
        let change: String?
    }

    /// e.g. "Quarter ended Oct 26, 2026 · compared with Oct 27, 2025"
    let period: String
    let lines: [Line]
    /// The exact exhibit or monthly-revenue document the figures come from.
    let source: URL

    static func release(_ revenue: OwnerFilingWatch.VerifiedRevenue, eps: OwnerFilingWatch.VerifiedEPS?,
                        locale: Locale = .current) -> Self {
        var lines = [Line(label: "Revenue", current: revenueText(revenue.current.amountMillions, currency: revenue.currency, locale: locale),
                          prior: revenueText(revenue.prior.amountMillions, currency: revenue.currency, locale: locale),
                          change: percentText(revenue.changePercent, locale: locale) + " year over year")]
        // EPS only from the same exhibit, currency and both quarter ends as the revenue.
        if let eps, eps.exhibit == revenue.exhibit, eps.currency == revenue.currency,
           eps.current.end == revenue.current.periodEnd, eps.prior.end == revenue.prior.periodEnd {
            let change = (eps.current.amount - eps.prior.amount)
                .formatted(.number.precision(.fractionLength(2...4)).sign(strategy: .always(includingZero: false)).locale(locale))
            lines.append(Line(label: "Diluted EPS", current: perShare(eps.current.amount, currency: eps.currency, locale: locale),
                              prior: perShare(eps.prior.amount, currency: eps.currency, locale: locale), change: "\(change) per share"))
        }
        return Self(period: "Quarter ended \(day(revenue.current.periodEnd, locale: locale)) · compared with \(day(revenue.prior.periodEnd, locale: locale))",
                    lines: lines, source: revenue.exhibit)
    }

    static func monthly(_ month: OwnerFilingWatch.VerifiedMonthlyRevenue, locale: Locale = .current) -> Self {
        let change = month.change.map { percentText($0 * 100, locale: locale) + " year over year" }
        return Self(period: "Month ended \(day(month.currentEnd, locale: locale)) · compared with \(day(month.priorEnd, locale: locale))",
                    lines: [Line(label: "Monthly revenue", current: amount(month.currentTWD, currency: "TWD", locale: locale),
                                 prior: amount(month.priorTWD, currency: "TWD", locale: locale), change: change)],
                    source: month.filing)
    }

    static func revenueText(_ millions: Decimal, currency: String?, locale: Locale) -> String {
        guard let currency else { return "\(millions.formatted(.number.precision(.fractionLength(0...1)).locale(locale))) million (reported)" }
        return amount(millions * 1_000_000, currency: currency, locale: locale)
    }

    static func amount(_ value: Decimal, currency: String, locale: Locale) -> String {
        let unit: (scale: Decimal, suffix: String)
        switch value < 0 ? -value : value {
        case 1_000_000_000_000...: unit = (1_000_000_000_000, "T")
        case 1_000_000_000...: unit = (1_000_000_000, "B")
        case 1_000_000...: unit = (1_000_000, "M")
        default: unit = (1, "")
        }
        return "\(currency) \((value / unit.scale).formatted(.number.precision(.fractionLength(0...2)).locale(locale)))\(unit.suffix)"
    }

    static func perShare(_ value: Decimal, currency: String?, locale: Locale) -> String {
        let number = value.formatted(.number.precision(.fractionLength(2...4)).locale(locale))
        return currency.map { "\($0) \(number) per diluted share" } ?? "\(number) per diluted share (reported dollars)"
    }

    static func percentText(_ percent: Decimal, locale: Locale) -> String {
        let style = Decimal.FormatStyle.Percent.percent.precision(.fractionLength(1)).locale(locale)
        let text = (percent / 100).formatted(style)
        return percent > 0 && text != Decimal.zero.formatted(style) ? "+" + text : text
    }

    /// A filing's ISO period end as a civil date, independent of the device's time zone.
    static func day(_ value: String, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return value }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
        style.timeZone = TimeZone(secondsFromGMT: 0)!
        return date.formatted(style)
    }
}

/// Indexes disclosures by New York filing day. A date-only publication retains its civil date.
struct InvestorDigest {
    struct Entry: Identifiable {
        let id: String
        let day: String
        let company: ResearchCompany
        let title: String
        let detail: String?
        let priority: Int
        let filing: OwnerFilingWatch.Item?
        let source: URL?
        /// Verified current vs prior-year figures from this filing, when its exhibit supplies them.
        var figures: DigestReportedFigures? = nil
    }
    struct Group: Identifiable {
        let company: ResearchCompany
        let entries: [Entry]
        var id: String { company.cik }
    }

    static let zone = TimeZone(identifier: "America/New_York")!
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = zone
        return value
    }

    static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func pickerDate(_ day: String) -> Date? {
        let fields = day.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2], hour: 12))
    }

    static func publishedDay(_ value: String) -> String? {
        guard let date = OwnerFilingCheckValidator.timestamp(value, dateAllowed: true) else { return nil }
        return value.count == 10 ? value : day(date)
    }

    let entries: [Entry]
    var days: [String] { Set(entries.map(\.day)).sorted(by: >) }
    func earlier(than day: String) -> String? { days.first { $0 < day } }

    func groups(on day: String) -> [Group] {
        let ordered = entries.filter { $0.day == day }.sorted {
            ($0.priority, $0.company.symbol, $0.id) < ($1.priority, $1.company.symbol, $1.id)
        }
        let groups = Dictionary(grouping: ordered, by: { $0.company.cik })
        var seen = Set<String>()
        return ordered.compactMap { event in
            guard seen.insert(event.company.cik).inserted, let entries = groups[event.company.cik] else { return nil }
            return Group(company: event.company, entries: entries)
        }
    }

    static func from(receipt: OwnerFilingWatch, directory: [ResearchCompany], watched: [ResearchCompany], now: Date,
                     locale: Locale = .current) throws -> Self {
        try receipt.validate(companies: directory, now: now)
        let issuers = Set(watched.map(\.cik))
        var items = receipt.items
        let retainedMonth = receipt.retainedMonthlyItem(now: now)
        if let month = retainedMonth, !items.contains(where: { $0.id == month.id }) {
            items.append(month)
        }
        let entries = items.compactMap { item -> Entry? in
            guard let company = directory.first(where: { $0.symbol == item.symbol }), issuers.contains(company.cik),
                  let day = publishedDay(item.publishedAt), let original = URL(string: item.sourceUrl) else { return nil }
            var source = original
            var detail: String?
            var title: String
            var rank: Int
            var figures: DigestReportedFigures?
            let monthly = item.verifiedMonthlyRevenue(now: now) ?? (retainedMonth?.id == item.id ? retainedMonth?.verifiedMonthlyRevenue(now: now) : nil)
            if let month = monthly {
                title = "Monthly revenue"; source = month.filing; rank = 0
                figures = .monthly(month, locale: locale)
                detail = figures?.period
            } else if let revenue = item.verifiedRevenue(now: now) {
                title = "Quarterly earnings release"; source = revenue.exhibit; rank = 0
                figures = .release(revenue, eps: item.verifiedDilutedEPS(now: now), locale: locale)
                detail = figures?.period
            } else {
                let classification: (String, Int)
                switch item.noticeKind {
                case .earningsRelease?: classification = ("Earnings release", 0)
                case .acquisitionOrDisposition?: classification = ("Acquisition or disposition", 1)
                case .financialStatementNotice?: classification = ("Financial statement notice", 1)
                case .directorOrOfficerNotice?: classification = ("Director or officer notice", 2)
                case nil:
                    switch item.form {
                    case "10-K", "20-F", "10-K/A": classification = ("Annual report", 1)
                    case "10-Q", "10-Q/A": classification = ("Quarterly report", 1)
                    case "424B4": classification = ("Prospectus", 1)
                    default: classification = ("Form \(item.form)", 3)
                    }
                }
                title = classification.0; rank = classification.1
                if item.form.hasSuffix("/A") { detail = "Amended filing" }
            }
            return Entry(id: item.id, day: day, company: company, title: title, detail: detail,
                         priority: rank, filing: item, source: source, figures: figures)
        }
        return Self(entries: entries)
    }

    /// A publisher can cover another registered share class of a company on the watchlist.
    static func publisherListings(watched: [ResearchCompany], directory: [ResearchCompany]) -> [String: ResearchCompany] {
        let selected = watched.filter { choice in directory.contains { $0.symbol == choice.symbol && $0.cik == choice.cik } }
        var listings: [String: ResearchCompany] = [:]
        for publisher in directory where IssuerHeadlineReceipt.supportedSymbols.contains(publisher.symbol) {
            let matches = selected.filter { $0.cik == publisher.cik }
            listings[publisher.symbol] = matches.first { $0.symbol == publisher.symbol } ?? matches.first
        }
        return listings
    }

    /// The owner client validates publisher, URL and timestamp. Only locally selected issuers appear here.
    func addingHeadlines(_ newsroom: IssuerHeadlineReceipt?, watched: [ResearchCompany], directory: [ResearchCompany]) -> Self {
        let listings = Self.publisherListings(watched: watched, directory: directory)
        var seen = Set(entries.map(\.id))
        let stories = (newsroom?.items ?? []).compactMap { item -> Entry? in
            let id = "news:\(item.url.absoluteString)"
            guard let company = listings[item.symbol], let day = Self.publishedDay(item.timestamp),
                  seen.insert(id).inserted else { return nil }
            return Entry(id: id, day: day, company: company, title: item.title,
                         detail: "\(item.publisher) · \(item.timestampKind == .updated ? "Updated" : "Published")",
                         priority: 4, filing: nil, source: item.url)
        }
        return .init(entries: entries + stories)
    }

    static func sample(briefs: [ResearchBrief], watched: [ResearchCompany]) -> Self {
        var seen = Set<String>()
        let entries = briefs.compactMap { brief -> Entry? in
            guard brief.isDemo, let company = watched.first(where: { $0.symbol == brief.symbol }),
                  let day = publishedDay(brief.publishedAt), seen.insert(brief.id).inserted else { return nil }
            return Entry(id: brief.id, day: day, company: company, title: brief.title, detail: brief.summary,
                         priority: brief.kind == "filing" ? 2 : 1, filing: nil, source: nil)
        }
        return Self(entries: entries)
    }
}

/// On-demand filing metadata is separate from the automatic monitor and its baseline.
struct PortfolioFilingLookup {
    struct Outcome {
        let company: ResearchCompany
        let entries: [InvestorDigest.Entry]
        let retrieved: String?
        let acquisition: String?
        let more: Bool
        var failed: Bool
    }
    var issuers: [String: Outcome] = [:]

    static func batches(_ held: [ResearchCompany]) -> [[String]] {
        var seen = Set<String>()
        let symbols = held.sorted { $0.symbol < $1.symbol }.filter { seen.insert($0.cik).inserted }.map(\.symbol)
        return stride(from: 0, to: symbols.count, by: 5).map { Array(symbols[$0..<min($0 + 5, symbols.count)]) }
    }

    mutating func accept(_ receipt: OwnerFilingCheckReceipt, requested: [String], directory: [ResearchCompany],
                         held: [ResearchCompany], now: Date) throws {
        let eligible = Set(held)
        guard requested.allSatisfy({ symbol in directory.contains { $0.symbol == symbol && eligible.contains($0) } }) else {
            throw OwnerFilingCheckError.invalidSelection
        }
        try OwnerFilingCheckValidator.validate(receipt, symbols: requested, companies: directory, now: now)
        for issuer in receipt.results {
            guard let company = held.first(where: { $0.cik == issuer.companyCik && issuer.symbols.contains($0.symbol) }) else { continue }
            if issuer.status == "failed" { recordFailure(company); continue }
            let entries = issuer.items.compactMap { item -> InvestorDigest.Entry? in
                guard let day = InvestorDigest.publishedDay(item.publishedAt), let url = URL(string: item.primaryUrl) else { return nil }
                return .init(id: item.filingId, day: day, company: company, title: "Form \(item.form)",
                             detail: "SEC filing · on-demand check", priority: 3, filing: nil, source: url)
            }
            issuers[company.cik] = .init(company: company, entries: entries, retrieved: issuer.metadataRetrievedAt,
                                         acquisition: issuer.acquisition, more: issuer.hasMore == true, failed: false)
        }
    }

    mutating func recordFailure(_ company: ResearchCompany) {
        if issuers[company.cik] != nil { issuers[company.cik]?.failed = true }
        else { issuers[company.cik] = .init(company: company, entries: [], retrieved: nil, acquisition: nil, more: false, failed: true) }
    }

    func combined(with digest: InvestorDigest, held: [ResearchCompany]) -> InvestorDigest {
        var seen = Set(digest.entries.map(\.id))
        let additions = Set(held.map(\.cik)).sorted().compactMap { issuers[$0] }.flatMap(\.entries)
            .filter { seen.insert($0.id).inserted }
        return .init(entries: digest.entries + additions)
    }
}

#if os(iOS)
import SwiftUI

struct InvestorDigestView: View {
    var portfolio: PortfolioDigestScope?
    var openHolding: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()
    @State private var selectedDate: Date?
    @State private var load: (session: UUID, watch: OwnerFilingWatch?)?
    @State private var requestID = UUID()
    @State private var failed = false
    @State private var headlines: (session: UUID, receipt: IssuerHeadlineReceipt)?
    @State private var headlinesFailed = false
    @State private var workspace: OwnerWorkspaceStart?

    private struct CheckScope: Hashable { let session: UUID; let symbols: [String] }
    @State private var lookup: (scope: CheckScope, result: PortfolioFilingLookup)?
    @State private var requested: CheckScope?
    private var checkScope: CheckScope? {
        guard portfolio != nil, !isSample, owner.isConnected, !watched.isEmpty else { return nil }
        return .init(session: owner.sessionID, symbols: watched.map(\.symbol).sorted())
    }
    private var checked: PortfolioFilingLookup? {
        guard let checkScope, lookup?.scope == checkScope else { return nil }
        return lookup?.result
    }

    private var isSample: Bool { portfolio?.isSample ?? (store.mode == .demo) }
    private var digestDate: Date {
        let now = Date()
        let latest = digest?.days.first.flatMap(InvestorDigest.pickerDate)
        return selectedDate ?? min(latest ?? now, now)
    }
    private var selectedDay: String { InvestorDigest.day(digestDate) }
    private var current: OwnerFilingWatch? {
        guard !isSample, owner.isConnected, load?.session == owner.sessionID else { return nil }
        return load?.watch
    }
    private var watched: [ResearchCompany] {
        if let portfolio { return portfolio.companies(in: isSample ? store.companies : owner.companies) }
        if isSample { return store.companies.filter { store.isFollowing($0.symbol) } }
        return PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
    }
    private var publishers: [String: ResearchCompany] {
        guard !isSample, owner.isConnected else { return [:] }
        return InvestorDigest.publisherListings(watched: watched, directory: owner.companies)
    }
    private var hasPublisher: Bool { !publishers.isEmpty }

    private var headlineNotice: String? {
        guard hasPublisher else { return nil }
        if headlinesFailed { return "Issuer headlines couldn’t refresh." }
        guard let headlines, headlines.session == owner.sessionID else { return nil }
        let selected = publishers
        let delayed = headlines.receipt.sources.filter { $0.status != .available }.compactMap { selected[$0.symbol]?.symbol }
        guard !delayed.isEmpty else { return nil }
        return "Current issuer headlines are unavailable for \(Set(delayed).sorted().joined(separator: ", "))."
    }
    private var unconfirmedHoldings: [String] {
        guard let portfolio, !isSample, owner.isConnected, load?.session == owner.sessionID else { return [] }
        var issuers = Set(current?.issuers.map(\.cik) ?? [])
        if let headlines, headlines.session == owner.sessionID {
            let covered = Set(headlines.receipt.sources.filter { $0.status != .unavailable }.map(\.symbol))
            issuers.formUnion(owner.companies.filter { covered.contains($0.symbol) }.map(\.cik))
        }
        let symbols = owner.companies.filter { issuers.contains($0.cik) }.map(\.symbol)
        return portfolio.symbols.subtracting(symbols).sorted()
    }
    private var digest: InvestorDigest? {
        if isSample {
            let briefs = portfolio.map { ResearchSamples.feed(symbols: $0.symbols, companies: watched) } ?? store.items
            return .sample(briefs: briefs, watched: watched)
        }
        guard owner.isConnected else { return nil }
        if watched.isEmpty { return .init(entries: []) }
        let filings = current.flatMap { try? InvestorDigest.from(receipt: $0, directory: owner.companies, watched: watched, now: Date()) }
        var merged = filings
        if headlines?.session == owner.sessionID, let newsroom = headlines?.receipt {
            merged = (merged ?? .init(entries: [])).addingHeadlines(newsroom, watched: watched, directory: owner.companies)
        }
        if let checked { return checked.combined(with: merged ?? .init(entries: []), held: watched) }
        return merged
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let portfolio {
                    Text(portfolio.name).font(.headline)
                    Text(portfolio.symbols.sorted().joined(separator: " · ")).font(.caption).foregroundStyle(Palette.muted)
                }
                DatePicker("Update day", selection: Binding(get: { digestDate }, set: { selectedDate = $0 }),
                           in: ...Date(), displayedComponents: .date)
                    .environment(\.timeZone, InvestorDigest.zone)
                if isSample {
                    Text("Sample digest · fictional events").font(.subheadline.weight(.semibold))
                } else if let checked = current?.lastCheckedAt {
                    Text("SEC monitor last checked \(ownerClock(checked))")
                        .font(.caption).foregroundStyle(Palette.muted)
                }
                if !isSample, let current, failed || current.status != .active || current.checkIsOverdue(at: Date()) {
                    Text("Showing earlier filings. Monitoring coverage may be out of date.")
                        .font(.footnote).foregroundStyle(Palette.caution)
                }
                if !isSample, owner.isConnected, failed, current == nil, digest != nil {
                    Text("SEC filing updates are unavailable.").font(.footnote).foregroundStyle(Palette.caution)
                }
                if let headlineNotice {
                    Text(headlineNotice).font(.footnote).foregroundStyle(Palette.muted)
                }
                if !unconfirmedHoldings.isEmpty {
                    Text("Automatic source coverage unconfirmed for \(unconfirmedHoldings.joined(separator: ", ")).").font(.footnote).foregroundStyle(Palette.muted)
                }
                if let checkScope {
                    Button(requested == checkScope ? "Checking holdings…" : "Check holdings for recent SEC filings") {
                        requested = checkScope
                    }.buttonStyle(SecondaryButtonStyle()).disabled(requested == checkScope)
                    if let result = checked {
                        DisclosureGroup("Filing check results (\(result.issuers.count) issuers)") {
                            ForEach(result.issuers.keys.sorted(), id: \.self) { cik in
                                if let item = result.issuers[cik] {
                                    let status = item.failed ? "Check unavailable" : item.acquisition == "cached_snapshot" ? "Cached SEC metadata" : item.acquisition == "network" ? "SEC checked" : "SEC metadata"
                                    Text("\(item.company.symbol) · \(status)\(item.retrieved.map { " · " + ownerClock($0) } ?? "")\(item.more ? " · first 100 filings" : "")")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }.font(.footnote)
                    }
                }
                if let portfolio, portfolio.symbols.isEmpty {
                    Text("Add a holding to see this portfolio’s updates.")
                    managePositions
                } else if let digest {
                    let groups = digest.groups(on: selectedDay)
                    if groups.isEmpty {
                        Text(portfolio != nil ? "No retained updates for these holdings on this date." : watched.isEmpty ? "Your watchlist is empty" : "No retained updates for your watchlist on this date.").font(.headline)
                        if let earlier = digest.earlier(than: selectedDay) {
                            dayButton("Previous update day", earlier)
                        } else if let newest = digest.days.first, newest != selectedDay {
                            dayButton("Most recent update day", newest)
                        } else if portfolio != nil {
                            managePositions
                        } else if !isSample && watched.isEmpty {
                            Button("Open Today watchlist") { router.today = []; router.show(.today) }
                                .buttonStyle(SecondaryButtonStyle())
                        } else {
                            Button("Open earnings calendar") { router.push(.earningsCalendar, in: .updates) }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                    } else {
                        Text("\(groups.reduce(0) { $0 + $1.entries.count }) events · \(groups.count) \(groups.count == 1 ? "company" : "companies")")
                            .font(.footnote).foregroundStyle(Palette.muted)
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 9) {
                                Button {
                                    if portfolio != nil { openHolding?(group.company.symbol) }
                                    else { router.push(.company(group.company.symbol), in: .updates) }
                                } label: {
                                    Text("\(group.company.displayName) · \(group.company.symbol)").font(.headline)
                                }.foregroundStyle(Palette.focus)
                                ForEach(group.entries) { row in disclosure(row) }
                            }
                            Hairline()
                        }
                        if let earlier = digest.earlier(than: selectedDay) {
                            dayButton("Previous update day", earlier)
                        }
                    }
                } else if !owner.isConnected {
                    Text(portfolio == nil ? "Connect your private desk for filings and issuer headlines from your watchlist." : "Connect your private desk for updates on your holdings.").foregroundStyle(Palette.muted)
                    if portfolio != nil { managePositions }
                    else {
                        Button("Connection settings") { router.showSettings = true }
                        Button("Browse earnings dates") { router.push(.earningsCalendar, in: .updates) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                } else if failed || load?.session == owner.sessionID {
                    Text("The filing monitor is unavailable.").foregroundStyle(Palette.muted)
                    Button("Try again") { Task { await refresh() } }
                } else { ProgressView("Reading company updates") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).readableWidth()
        }
        .canvasBackground()
        .navigationTitle(portfolio == nil ? "Watchlist digest" : "Portfolio updates")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .task(id: "\(owner.sessionID)|\(owner.isConnected)|\(isSample)|\(hasPublisher)|\(watched.isEmpty)") {
            if load?.session != owner.sessionID || isSample { load = nil; failed = false }
            if headlines?.session != owner.sessionID || !hasPublisher { headlines = nil; headlinesFailed = false }
            workspace = nil
            if !watched.isEmpty { await refresh() }
        }
        .task(id: requested) {
            if let scope = requested, scope == checkScope { await checkHoldings(scope) }
        }
        .onChange(of: checkScope) { _, _ in requested = nil; lookup = nil }
        .fullScreenCover(item: $workspace) { OwnerWorkspaceView(start: $0) }
    }

    @MainActor private func checkHoldings(_ scope: CheckScope) async {
        let held = watched
        var result = checked ?? .init()
        for symbols in PortfolioFilingLookup.batches(held) {
            guard !Task.isCancelled, scope == checkScope else { return }
            do {
                let receipt = try await owner.checkFilings(symbols: symbols)
                guard !Task.isCancelled, scope == checkScope else { return }
                try result.accept(receipt, requested: symbols, directory: owner.companies, held: held, now: Date())
            } catch {
                guard !Task.isCancelled, scope == checkScope else { return }
                for company in held where symbols.contains(company.symbol) { result.recordFailure(company) }
            }
            lookup = (scope, result)
        }
        if let newest = result.combined(with: .init(entries: []), held: held).days.first,
           let day = InvestorDigest.pickerDate(newest) { selectedDate = min(day, .now) }
        requested = nil
    }

    private var managePositions: some View {
        Button("Manage positions") { dismiss() }.buttonStyle(SecondaryButtonStyle())
    }

    private func dayButton(_ text: String, _ day: String) -> some View {
        Button("\(text) · \(ResearchDate.display(day))") {
            if let target = InvestorDigest.pickerDate(day) { selectedDate = min(target, .now) }
        }.buttonStyle(SecondaryButtonStyle())
    }

    @ViewBuilder private func disclosure(_ row: InvestorDigest.Entry) -> some View {
        Text(row.title).font(.subheadline.weight(.semibold))
        if let detail = row.detail { Text(detail).font(.footnote).foregroundStyle(Palette.muted) }
        if !isSample, let figures = row.figures {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(figures.lines, id: \.label) { line in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.label).font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                        Text("\(line.current) vs \(line.prior)").font(.subheadline).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                        if let change = line.change { Text(change).font(.footnote).monospacedDigit() }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.leading, 2)
        }
        if portfolio != nil, isSample, let brief = ResearchSamples.briefs(for: row.company).first(where: { $0.id == row.id }) {
            NavigationLink("Read sample brief") { BriefReader(brief: brief, context: .preview("Fictional portfolio event")) }
        } else if !isSample, row.filing == nil, let url = row.source {
            if row.id.hasPrefix("sec:") { CompactSECFilingLink(title: "Original SEC filing", url: url) }
            else { Link("Read issuer update", destination: url) }
        } else if isSample, row.filing == nil {
            Button("Read sample brief") { router.push(.brief(row.id), in: .updates) }.font(.footnote.weight(.semibold))
        } else if let item = row.filing {
            if let source = row.source { CompactSECFilingLink(title: "Original filing · \(item.form)", url: source) }
            if item.status == .ready, let version = item.versionId {
                Button("Open Kea brief") {
                    guard current?.items.contains(where: { $0.id == item.id && $0.versionId == version && $0.status == .ready }) == true
                          || current?.retainedMonthlyItem(now: Date()) == item else { return }
                    let saved = owner.availableSavedDraft(version).map { item.matches($0, issuer: row.company) } ?? false
                    workspace = .init(route: .draft(symbol: item.symbol, versionID: version, preferSaved: saved))
                }.font(.footnote.weight(.semibold))
            }
        }
    }

    @MainActor private func refresh() async {
        guard !isSample, owner.isConnected, !watched.isEmpty else { return }
        let session = owner.sessionID
        let request = UUID()
        requestID = request

        // Publish each source as soon as it returns, and preserve the other source on failure.
        async let news: Void = refreshHeadlines(session: session, request: request)
        let receipt = try? await owner.readFilingWatch()
        if accepts(session: session, request: request) {
            if receipt != nil || load?.session != session { load = (session, receipt) }
            failed = receipt == nil
        }
        await news
    }

    @MainActor private func refreshHeadlines(session: UUID, request: UUID) async {
        guard hasPublisher else { return }
        let receipt = try? await owner.readIssuerHeadlines()
        guard accepts(session: session, request: request), hasPublisher else { return }
        if let receipt { headlines = (session, receipt) }
        headlinesFailed = receipt == nil
    }

    @MainActor private func accepts(session: UUID, request: UUID) -> Bool {
        !Task.isCancelled && request == requestID && !isSample && owner.isConnected && session == owner.sessionID
    }
}
#endif
