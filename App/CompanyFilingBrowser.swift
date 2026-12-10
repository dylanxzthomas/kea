//
//  CompanyFilingBrowser.swift
//  Kea
//
//  The company filings browser: `CompanyFilingIndex` merges verified SEC filing metadata from the
//  monitor receipt (`owner/v1/filing-watch`) and an explicit filing check (`owner/v1/filings`), with
//  category filters, order and local search. `CompanyFilingBrowserState` keeps results bound to
//  one session, ticker and CIK.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Foundation

/// A company's checked SEC filings, from metadata the private desk has already verified:
/// the monitor's retained receipt (`readFilingWatch`) and, only after an explicit action,
/// a fresh filing check (`checkFilings`). Records are bound to the exact registered ticker
/// and issuer CIK, merged by canonical filing identity and linked only to original SEC
/// documents. Nothing here reads a filing's contents or creates research.
struct CompanyFilingIndex: Equatable {
    enum Category: String, CaseIterable, Identifiable {
        case all, annual, quarterly, current, offerings
        var id: Self { self }

        var title: String {
            switch self {
            case .all: "All"
            case .annual: "Annual"
            case .quarterly: "Quarterly"
            case .current: "Material updates"
            case .offerings: "Prospectus & offering"
            }
        }

        var emptyName: String {
            switch self {
            case .all: "checked filings"
            case .annual: "annual reports"
            case .quarterly: "quarterly reports"
            case .current: "material updates"
            case .offerings: "prospectus or offering filings"
            }
        }

        static func of(form: String) -> Self? {
            switch form {
            case "10-K", "10-K/A", "20-F": .annual
            case "10-Q", "10-Q/A": .quarterly
            case "8-K", "8-K/A", "6-K": .current
            case "S-1", "S-1/A", "424B4", "FWP", "8-A12B": .offerings
            default: nil
            }
        }
    }

    enum Order: String, CaseIterable { case newest, oldest }

    struct Entry: Identifiable, Equatable {
        /// Canonical filing identity, `sec:<CIK>:<accession>`.
        let id: String
        let accession: String
        let form: String
        let published: String
        let day: Date
        /// The original primary (or monitored) document in the SEC archive.
        let document: URL
        /// The SEC filing index for every document in this filing.
        let index: URL
        let noticeKind: OwnerFilingWatch.Item.NoticeKind?

        var category: Category { Category.of(form: form) ?? .current }

        var kind: String {
            if form == "8-K", let noticeKind {
                switch noticeKind {
                case .earningsRelease: return "Earnings release"
                case .financialStatementNotice: return "Financial statement notice"
                case .acquisitionOrDisposition: return "Acquisition or disposition report"
                case .materialAgreement: return "Material agreement"
                case .directorOrOfficerNotice: return "Director or officer notice"
                }
            }
            return switch form {
            case "10-K", "20-F": "Annual report"
            case "10-K/A": "Amended annual report"
            case "10-Q": "Quarterly report"
            case "10-Q/A": "Amended quarterly report"
            case "8-K": "Current report"
            case "8-K/A": "Amended current report"
            case "6-K": "Foreign issuer report"
            case "S-1": "Registration statement"
            case "S-1/A": "Amended registration statement"
            case "424B4": "Final prospectus"
            case "FWP": "Free writing prospectus"
            case "8-A12B": "Exchange registration"
            default: "Filing"
            }
        }

        var title: String { "\(kind) · Form \(form)" }
    }

    let symbol: String
    let cik: String
    /// Newest first; the accession breaks a same-day tie the same way every time.
    let entries: [Entry]
    /// Filings whose monitored and checked records disagree on form or date. Never guessed.
    let withheld: Int
    let monitorCheckedAt: String?
    let checkRetrievedAt: String?
    /// The explicit check returned its 100-filing limit, so older filings are only on the SEC index.
    let checkHasMore: Bool

    static let supportedForms: Set<String> = [
        "8-K", "8-K/A", "10-Q", "10-Q/A", "10-K", "10-K/A", "20-F", "6-K", "S-1", "S-1/A", "424B4", "FWP", "8-A12B"
    ]

    func count(_ category: Category) -> Int {
        category == .all ? entries.count : entries.filter { $0.category == category }.count
    }

    /// Forms present in a category, ordered by how often they appear and then by name.
    func forms(in category: Category) -> [String] {
        let pool = category == .all ? entries : entries.filter { $0.category == category }
        let counts = Dictionary(grouping: pool, by: \.form).mapValues(\.count)
        return counts.keys.sorted { (counts[$0]!, $1) > (counts[$1]!, $0) }
    }

    func filtered(_ category: Category, form: String? = nil, order: Order = .newest) -> [Entry] {
        let chosen = entries.filter { (category == .all || $0.category == category) && (form == nil || $0.form == form) }
        return order == .newest ? chosen : chosen.reversed()
    }

    /// Returns nil unless `company` is registered with exactly this ticker and CIK.
    /// The monitor receipt and check receipt must already have passed store validation;
    /// issuer, accession, form, date and archive path are checked again here.
    static func build(company: ResearchCompany, companies: [ResearchCompany], watch: OwnerFilingWatch?,
                      check: OwnerFilingCheckReceipt?, now: Date) -> Self? {
        guard registered(company, in: companies), let issuer = UInt64(company.cik), issuer > 0 else { return nil }
        let latest = now.addingTimeInterval(5 * 60)
        struct Candidate { let form: String; let published: String; let day: Date; let url: URL; let notice: OwnerFilingWatch.Item.NoticeKind?; let checked: Bool }
        var candidates: [String: [Candidate]] = [:]

        func candidate(id: String, form: String, published: String, url: String,
                       notice: OwnerFilingWatch.Item.NoticeKind?, checked: Bool) -> (String, Candidate)? {
            guard supportedForms.contains(form), id.hasPrefix("sec:\(company.cik):"),
                  id.range(of: "\\Asec:\(company.cik):[0-9]{10}-[0-9]{2}-[0-9]{6}\\z", options: .regularExpression) != nil,
                  let day = OwnerFilingCheckValidator.timestamp(published, dateAllowed: true), day <= latest,
                  let document = documentURL(url, issuer: issuer, accession: String(id.suffix(20))) else { return nil }
            return (id, Candidate(form: form, published: published, day: day, url: document, notice: notice, checked: checked))
        }

        var monitorCheckedAt: String?
        if let watch, let watched = watch.issuers.first(where: { $0.cik == company.cik && $0.symbols.contains(company.symbol) }) {
            monitorCheckedAt = watched.checkedAt
            for item in watch.items where watched.symbols.contains(item.symbol) {
                if let (id, value) = candidate(id: item.eventId, form: item.form, published: item.publishedAt, url: item.sourceUrl,
                                               notice: item.noticeKind, checked: false) {
                    candidates[id, default: []].append(value)
                }
            }
        }
        var checkRetrievedAt: String?
        var checkHasMore = false
        if let check, let result = check.results.first(where: { $0.companyCik == company.cik && $0.symbols.contains(company.symbol) }),
           result.status == "unseen" {
            checkRetrievedAt = result.metadataRetrievedAt
            checkHasMore = result.hasMore == true
            for item in result.items {
                if let (id, value) = candidate(id: item.filingId, form: item.form, published: item.publishedAt, url: item.primaryUrl,
                                               notice: nil, checked: true) {
                    candidates[id, default: []].append(value)
                }
            }
        }

        var entries: [Entry] = []
        var withheld = 0
        for (id, records) in candidates {
            let forms = Set(records.map(\.form)), days = Set(records.map { $0.published.prefix(10) })
            guard forms.count == 1, days.count == 1 else { withheld += 1; continue }
            // The explicit check names the primary document; the monitor may name an exhibit.
            let primary = records.first(where: \.checked) ?? records[0]
            let accession = String(id.suffix(20))
            let index = URL(string: "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/\(accession)-index.htm")!
            entries.append(Entry(id: id, accession: accession, form: primary.form, published: primary.published, day: primary.day,
                                 document: primary.url, index: index, noticeKind: records.compactMap(\.notice).first))
        }
        entries.sort { $0.day == $1.day ? $0.accession > $1.accession : $0.day > $1.day }
        return Self(symbol: company.symbol, cik: company.cik, entries: entries, withheld: withheld,
                    monitorCheckedAt: monitorCheckedAt, checkRetrievedAt: checkRetrievedAt, checkHasMore: checkHasMore)
    }

    /// Exactly one registry entry for this ticker, and it carries this CIK.
    static func registered(_ company: ResearchCompany, in companies: [ResearchCompany]) -> Bool {
        let matches = companies.filter { $0.symbol == company.symbol }
        return !company.cik.isEmpty && matches.count == 1 && matches[0].cik == company.cik
    }

    /// An HTTPS document in this issuer's archive folder for this accession, with a plain file name.
    static func documentURL(_ value: String, issuer: UInt64, accession: String) -> URL? {
        let prefix = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/"
        guard value.hasPrefix(prefix) else { return nil }
        let name = String(value.dropFirst(prefix.count))
        guard name.range(of: #"\A[A-Za-z0-9_.-]{1,200}\z"#, options: .regularExpression) != nil, name != ".", name != "..",
              let url = URL(string: value), url.scheme == "https", url.host == "www.sec.gov", url.query == nil,
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }
}

/// Local search over the checked list: an SEC accession (formatted, compact, or inside a pasted
/// filing ID or archive URL), an ISO filing date, month or year, or words matched against the form,
/// filing or notice kind. Searches only the retained verified entries; never fetches.
extension CompanyFilingIndex {
    enum Query: Equatable {
        case empty
        /// Canonical `##########-##-######`.
        case accession(String)
        /// `YYYY-MM-DD`, `YYYY-MM` or `YYYY`, matched against the filing date.
        case filed(String)
        case words([String])
    }

    static func parse(_ text: String) -> Query {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        if let accession = accession(in: trimmed) { return .accession(accession) }
        if trimmed.range(of: #"\A[0-9]{4}(-[0-9]{2}(-[0-9]{2})?)?\z"#, options: .regularExpression) != nil, validDatePrefix(trimmed) {
            return .filed(trimmed)
        }
        let tokens = words(trimmed)
        return tokens.isEmpty ? .empty : .words(tokens)
    }

    /// An accession typed or pasted on its own, compact (18 digits), formatted, or inside a filing ID
    /// (`sec:<CIK>:<accession>`) or SEC archive URL folder.
    static func accession(in text: String) -> String? {
        if let match = text.range(of: #"(?<![0-9])[0-9]{10}-[0-9]{2}-[0-9]{6}(?![0-9])"#, options: .regularExpression) {
            return String(text[match])
        }
        let compact = text.range(of: #"\A[0-9]{18}\z"#, options: .regularExpression) != nil ? text
            : text.range(of: #"(?<=/)[0-9]{18}(?=/)"#, options: .regularExpression).map { String(text[$0]) }
        guard let digits = compact else { return nil }
        let characters = Array(digits)
        return String(characters[0..<10]) + "-" + String(characters[10..<12]) + "-" + String(characters[12..<18])
    }

    private static func validDatePrefix(_ value: String) -> Bool {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard let year = parts.first, (1990...2100).contains(year) else { return false }
        if parts.count >= 2 && !(1...12).contains(parts[1]) { return false }
        if parts.count == 3 { return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true) != nil }
        return true
    }

    /// Case-, accent- and width-insensitive words; punctuation separates words ("10-Q" → "10", "q").
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    static func matches(_ entry: Entry, _ query: Query) -> Bool {
        switch query {
        case .empty: return true
        case .accession(let accession): return entry.accession == accession
        case .filed(let prefix): return entry.published.hasPrefix(prefix)
        case .words(let tokens):
            // The form and its filing or notice kind; categories are chosen with the chips instead.
            let vocabulary = words(entry.form) + words(entry.kind)
            let compactForm = words(entry.form).joined()   // "10q", "s1a", "424b4", "6k"
            return tokens.allSatisfy { token in vocabulary.contains { $0.hasPrefix(token) } || compactForm.hasPrefix(token) }
        }
    }

    /// The current category, form and order, then the query.
    func search(_ text: String, category: Category, form: String? = nil, order: Order = .newest) -> [Entry] {
        let query = Self.parse(text)
        return filtered(category, form: form, order: order).filter { Self.matches($0, query) }
    }
}

/// Session-bound browser state. A result belongs to the private session, ticker and issuer that
/// requested it; anything else is discarded, and a failed refresh keeps the last verified list.
struct CompanyFilingBrowserState {
    struct Key: Hashable {
        let session: UUID
        let symbol: String
        let cik: String
    }

    private(set) var key: Key?
    private(set) var index: CompanyFilingIndex?
    private(set) var watch: OwnerFilingWatch?
    private(set) var check: OwnerFilingCheckReceipt?
    private(set) var failure: String?
    private(set) var hasRead = false

    /// A new company or connection clears everything from the old one.
    mutating func reset(to key: Key?) {
        guard key != self.key else { return }
        self = Self()
        self.key = key
    }

    /// Accepts a monitor read and/or check result for `key` only. Returns false for a stale result.
    @discardableResult
    mutating func apply(watch: OwnerFilingWatch?? = nil, check: OwnerFilingCheckReceipt? = nil, for key: Key,
                        company: ResearchCompany, companies: [ResearchCompany], now: Date) -> Bool {
        guard key == self.key, key.symbol == company.symbol, key.cik == company.cik else { return false }
        if let watch { self.watch = watch }
        if let check { self.check = check }
        index = CompanyFilingIndex.build(company: company, companies: companies, watch: self.watch, check: self.check, now: now)
        failure = nil
        hasRead = true
        return true
    }

    /// Keeps the current verified list and explains what failed.
    @discardableResult
    mutating func fail(_ message: String, for key: Key) -> Bool {
        guard key == self.key else { return false }
        failure = message
        hasRead = true
        return true
    }

    func visible(for key: Key?) -> CompanyFilingIndex? {
        guard let key, key == self.key else { return nil }
        return index
    }
}

#if canImport(UIKit)
import SwiftUI

/// Company → Sources → Browse all filings.
struct CompanyFilingBrowserView: View {
    let company: ResearchCompany
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var state = CompanyFilingBrowserState()
    @State private var category = CompanyFilingIndex.Category.all
    @State private var form: String?
    @State private var order = CompanyFilingIndex.Order.newest
    /// Local search text. Opening and dismissing a filing (a full-screen sheet) leaves it in place.
    @State private var query = ""
    @State private var checking = false

    private var key: CompanyFilingBrowserState.Key? {
        guard owner.isConnected, store.mode != .demo, CompanyFilingIndex.registered(company, in: owner.companies) else { return nil }
        return .init(session: owner.sessionID, symbol: company.symbol, cik: company.cik)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.accent)
                    Text(company.displayName).font(.display(.title2, weight: .bold)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                }
                content
                Hairline()
                if let url = company.edgarURL, !company.cik.isEmpty {
                    SafariLinkButton(title: "Full SEC filing index", url: url, prominent: false)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .readableWidth()
        }
        .canvasBackground()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Accession, form or filing date")
        .navigationTitle("SEC filings")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: key) {
            state.reset(to: key)
            category = .all; form = nil
            await readMonitor()
        }
    }

    @ViewBuilder private var content: some View {
        if store.mode == .demo {
            SectionStatusView(status: .fictional, title: "Sample mode has no filing list",
                              message: "This browser shows only real SEC records from your private desk. Switch to your own research to use it.")
        } else if !owner.isConnected {
            SectionStatusView(status: .unavailable, title: "Connect to browse checked filings",
                              message: "Your private desk lists the SEC filings it has verified for \(company.symbol). The full SEC index below works without it.")
        } else if key == nil {
            SectionStatusView(status: .unavailable, title: "\(company.symbol) isn't monitored by your private desk",
                              message: "Kea lists checked filings only for companies registered with their exact SEC issuer. Use the full SEC index below.")
        } else if let index = state.visible(for: key) {
            loaded(index)
        } else if state.hasRead, let failure = state.failure {
            SectionStatusView(status: .unavailable, title: "Filing list unavailable", message: failure)
            checkButton
        } else {
            ProgressView("Reading checked filings").frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func loaded(_ index: CompanyFilingIndex) -> some View {
        status(index)
        if let failure = state.failure {
            Text(failure).font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        checkButton
        if index.entries.isEmpty {
            SectionStatusView(status: .empty, title: "No checked filings yet",
                              message: "The monitor hasn't listed a supported filing for \(company.symbol). Check SEC now, or open the full SEC index below.")
        } else {
            filters(index)
            let rows = index.search(query, category: category, form: form, order: order)
            let parsed = CompanyFilingIndex.parse(query)
            if rows.isEmpty, parsed != .empty {
                noMatch(index, parsed: parsed)
            } else if rows.isEmpty {
                SectionStatusView(status: .empty, title: "No \(category.emptyName) in this list",
                                  message: "This list covers the filings your private desk has checked. Older filings are on the full SEC index.")
            } else {
                if parsed != .empty {
                    Text("\(rows.count) \(rows.count == 1 ? "match" : "matches")\(searchScope)")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        .accessibilityIdentifier("company.filingBrowser.matches")
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { entry in
                        row(entry)
                        Hairline()
                    }
                }
                .accessibilityIdentifier("company.filingBrowser.list")
            }
        }
    }

    private var searchScope: String {
        var parts: [String] = []
        if category != .all { parts.append(category.title.lowercased()) }
        if let form { parts.append("Form \(form)") }
        return parts.isEmpty ? "" : " in " + parts.joined(separator: ", ")
    }

    /// Zero results: say what was searched, then offer the ways forward.
    @ViewBuilder private func noMatch(_ index: CompanyFilingIndex, parsed: CompanyFilingIndex.Query) -> some View {
        let elsewhere = (category != .all || form != nil) && !index.search(query, category: .all).isEmpty
        let what: String = switch parsed {
        case .accession(let accession): "accession \(accession)"
        case .filed(let date): "filings dated \(date)"
        default: "“\(query.trimmingCharacters(in: .whitespacesAndNewlines))”"
        }
        SectionStatusView(status: .empty, title: "No checked filings match \(what)\(searchScope)",
                          message: elsewhere ? "Other filing types match. Search all types, or clear the search."
                              : "Search covers the filings your private desk has checked for \(company.symbol). Older filings are on the full SEC index below.")
        HStack(spacing: 16) {
            if elsewhere { Button("Search all types") { category = .all; form = nil } }
            Button("Clear search") { query = "" }
        }
        .font(.kea(.subheadline, weight: .semibold))
        .buttonStyle(.borderless)
    }

    private func status(_ index: CompanyFilingIndex) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(index.entries.count) checked \(index.entries.count == 1 ? "filing" : "filings") · original SEC documents")
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            if let checked = index.monitorCheckedAt { caption("Monitor last checked \(ownerClock(checked))") }
            if let retrieved = index.checkRetrievedAt { caption("SEC check retrieved \(ownerClock(retrieved))") }
            if index.checkHasMore { caption("The check returns the 100 most recent supported filings. Older ones are on the full SEC index.") }
            if index.withheld > 0 {
                caption("\(index.withheld) \(index.withheld == 1 ? "filing is" : "filings are") left out because their records disagree on form or date.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var checkButton: some View {
        Button {
            Task { await runCheck() }
        } label: {
            HStack(spacing: 8) {
                if checking { ProgressView().controlSize(.small).accessibilityHidden(true) }
                Text(checking ? "Checking SEC…" : "Check SEC for new filings")
            }
        }
        .buttonStyle(SecondaryButtonStyle())
        .disabled(checking || key == nil)
        .accessibilityHint("Asks your private desk to check SEC filing metadata for \(company.symbol). No research is created.")
    }

    @ViewBuilder private func filters(_ index: CompanyFilingIndex) -> some View {
        let categories = CompanyFilingIndex.Category.allCases.filter { $0 == .all || index.count($0) > 0 }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories) { option in
                    FilterChip(title: "\(option.title) \(index.count(option))", isSelected: category == option) {
                        category = option; form = nil
                    }
                    .accessibilityLabel("\(option.title), \(index.count(option))")
                }
            }
        }
        let forms = index.forms(in: category)
        if forms.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    FilterChip(title: "All forms", isSelected: form == nil) { form = nil }
                    ForEach(forms, id: \.self) { value in
                        FilterChip(title: value, isSelected: form == value) { form = value }
                            .accessibilityLabel("Form \(value)")
                    }
                }
            }
        }
        let picker = Picker("Order", selection: $order) {
            Text("Newest first").tag(CompanyFilingIndex.Order.newest)
            Text("Oldest first").tag(CompanyFilingIndex.Order.oldest)
        }
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu).tint(Palette.accent)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private func row(_ entry: CompanyFilingIndex.Entry) -> some View {
        let filed = "Filed \(ownerClock(entry.published))"
        return VStack(alignment: .leading, spacing: 0) {
            CompactSECFilingLink(title: entry.title, url: entry.document)
                .accessibilityLabel("\(entry.title), \(filed)")
            Text("\(filed) · \(entry.accession)").font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            CompactSECFilingLink(title: "All documents in this filing", url: entry.index)
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("company.filingBrowser.\(entry.id)")
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
    }

    // MARK: Reads

    /// One read of the retained monitor receipt on opening; no new SEC check.
    private func readMonitor() async {
        guard let key else { return }
        do {
            let watch = try await owner.readFilingWatch()
            guard !Task.isCancelled, key == self.key else { return }
            state.apply(watch: .some(watch), for: key, company: company, companies: owner.companies, now: Date())
        } catch {
            guard !Task.isCancelled, key == self.key else { return }
            state.fail("The checked filing list couldn't be read just now. Try again, or use the full SEC index below.", for: key)
        }
    }

    /// Explicit action only: a metadata check for this ticker, merged with the monitor's list.
    private func runCheck() async {
        guard let key, !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let receipt = try await owner.checkFilings(symbols: [company.symbol])
            guard key == self.key else { return }
            if let result = receipt.results.first(where: { $0.companyCik == company.cik }), result.status == "failed" {
                state.fail("SEC didn't respond in time. The list below is the last verified one.", for: key)
                return
            }
            state.apply(check: receipt, for: key, company: company, companies: owner.companies, now: Date())
        } catch is CancellationError {
            return
        } catch {
            guard key == self.key else { return }
            state.fail((error as? LocalizedError)?.errorDescription.map { "\($0) The list below is the last verified one." }
                       ?? "The SEC check didn't complete. The list below is the last verified one.", for: key)
        }
    }
}
#endif
