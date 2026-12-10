//
//  OwnerFilingCheckViews.swift
//  Kea
//
//  The "Check SEC filings" section of the private owner desk: `OwnerFilingCheckSection` runs an
//  on-demand check through `OwnerFilingCheckStore` (owner route `owner/v1/filings`) for up to five
//  companies, and `OwnerFilingCompanyRow` / `OwnerFilingLinkRow` show the result per issuer with links to
//  sec.gov and to a stored private brief for that exact filing when one exists.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/company.md
//

import SwiftUI

// "Check SEC filings" on the private desk.
//
// An explicit, separate action: nothing here runs on connect, render, navigation or when
// stored drafts are reloaded. It shows filing metadata only (form, date, link to the original)
// for the owner's companies. A filing notice is not a brief: no filing text is read, no draft
// is written by the check, and nothing is monitored. Comparisons are against the last check
// in this session. The filing's separate research disclosure requires an explicit Create tap.

/// Desk section. Shown only while connected and the filing store has adopted this session.
struct OwnerFilingCheckSection: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var filings: OwnerFilingCheckStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The companies to check, in desk order. At most five.
    let companies: [ResearchCompany]

    private var symbols: [String] { Array(companies.map(\.symbol).prefix(5)) }

    var body: some View {
        if owner.isConnected, !symbols.isEmpty, let sharedSnapshot = filings.snapshot(for: owner.sessionID) {
            let snapshot = OwnerFilingCheckStore.Snapshot(phase: sharedSnapshot.phase,
                observations: sharedSnapshot.observations.filter { !Set($0.symbols).isDisjoint(with: symbols) },
                latestReceipt: sharedSnapshot.latestReceipt)
            VStack(alignment: .leading, spacing: 10) {
                header(snapshot)
                if case .failed(let message) = snapshot.phase {
                    NoticeView(text: message, symbol: "exclamationmark.triangle", tone: .caution)
                }
                if !snapshot.observations.isEmpty {
                    if let summary = summary(snapshot) {
                        Text(summary).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let shared = sharedClock(snapshot)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(snapshot.observations) { observation in
                            OwnerFilingCompanyRow(observation: observation, company: company(for: observation), showsClock: shared == nil)
                            Hairline()
                        }
                    }
                    // Said once, not under every filing.
                    VStack(alignment: .leading, spacing: 3) {
                        if let shared {
                            Text(shared).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        }
                        if snapshot.observations.contains(where: { $0.state == .noNewWithinCheckedWindow }) {
                            Text("This covers the checked SEC filing window. Other company news may still have changed.")
                                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("See the original filing and any Kea brief based on that disclosure.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if let receipt = snapshot.latestReceipt {
                        OwnerLimitsDisclosure(title: "What this check covers",
                                              notes: ["Up to the 100 most recent supported filings per company, by form and date. Older filings and other forms are outside it."] + receipt.warnings)
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    private func header(_ snapshot: OwnerFilingCheckStore.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SEC filings").font(.display(.title3)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Find recent SEC filings for your companies. Forms, publication dates and original documents; research briefs stay separate.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if snapshot.phase == .checking {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking SEC filings…")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                Button(snapshot.observations.isEmpty ? "Check SEC filings" : "Check again") { filings.check(symbols: symbols) }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Finds recent filing notices and original documents. Your research briefs stay unchanged.")
            }
        }
    }

    /// One line of outcome in words. Counts are of companies, never of "news".
    private func summary(_ snapshot: OwnerFilingCheckStore.Snapshot) -> String? {
        let states = snapshot.observations.map(\.state)
        let first = states.filter { $0 == .firstSnapshot }.count
        let new = states.filter { $0 == .newToLastCheck }.count
        let quiet = states.filter { $0 == .noNewWithinCheckedWindow }.count
        let failed = states.filter { $0 == .failed }.count
        func companies(_ count: Int) -> String { count == 1 ? "1 company" : "\(count) companies" }
        var parts: [String] = []
        if first > 0 { parts.append("First check: recent filings for \(companies(first))") }
        if new > 0 { parts.append("\(companies(new)) with filings new since your last check") }
        if quiet > 0 { parts.append("\(companies(quiet)) with nothing new in the checked window") }
        if failed > 0 { parts.append("\(companies(failed)) couldn't be checked") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ") + "."
    }

    /// The clock line when every company's result has the same one; otherwise each row shows its own.
    private func sharedClock(_ snapshot: OwnerFilingCheckStore.Snapshot) -> String? {
        let clocks = snapshot.observations.map { OwnerFilingCompanyRow.clock($0) }
        guard let first = clocks.first, let value = first, clocks.allSatisfy({ $0 == value }) else { return nil }
        return value
    }

    private func company(for observation: OwnerFilingObservation) -> ResearchCompany? {
        observation.symbols.compactMap { symbol in companies.first { $0.symbol == symbol } ?? owner.ownerCompany(symbol) }.first
    }
}

/// One company's outcome: what the check found, a few dated originals, the clocks, and the way
/// on to stored research. Supplied strings and identifiers only.
struct OwnerFilingCompanyRow: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let observation: OwnerFilingObservation
    let company: ResearchCompany?
    /// False when the section states one clock for every company.
    var showsClock = true
    @State private var showAll = false

    private let expandedLimit = 10
    /// Collapsed: the newest one, or up to three that are new since the last check.
    private var shownLimit: Int { observation.state == .newToLastCheck ? 3 : 1 }

    /// The successful record to read filings and clocks from: this check's, or the earlier
    /// successful one when this check failed for the company.
    private var record: OwnerFilingCheckIssuer? {
        observation.state == .failed ? observation.previousSuccessful : observation.receipt
    }

    /// What to list: the filings new to this check, otherwise the newest on file.
    private var listed: [OwnerFilingDescriptor] {
        switch observation.state {
        case .firstSnapshot, .newToLastCheck: observation.items
        case .noNewWithinCheckedWindow: observation.receipt.items
        case .failed: observation.previousSuccessful?.items ?? []
        }
    }

    var body: some View {
        let limit = showAll ? expandedLimit : shownLimit
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(observation.symbols.joined(separator: " · ")).font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(outcome).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            // A first look is explained once for the whole section.
            if observation.state != .firstSnapshot {
                Text(explanation).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }

            if !listed.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(listed.prefix(limit)), id: \.filingId) { item in
                        OwnerFilingLinkRow(item: item, isNew: observation.state == .newToLastCheck, draft: owner.storedDraft(forFilingID: item.filingId, symbols: observation.symbols), company: company)
                    }
                }
                if listed.count > limit || showAll {
                    Button(showAll ? "Show fewer" : "Show \(min(listed.count, expandedLimit) - limit) more") {
                        withMotion(Motion.disclose, reduceMotion: reduceMotion) { showAll.toggle() }
                    }
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).frame(minHeight: 44)
                }
                if showAll, listed.count > expandedLimit || record?.hasMore == true {
                    Text(record?.hasMore == true ? "The checked window contains 100 filings. Explore earlier filings in the SEC filing index."
                                                 : "\(listed.count - expandedLimit) more are in the SEC filing index.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }

            if showsClock, let clock = Self.clock(observation) {
                Text(clock).font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            // Every result leads to the company or existing research, including an empty first window.
            wayOn
        }
        .padding(.vertical, 12)
    }

    // MARK: Words

    private var outcome: String {
        switch observation.state {
        case .firstSnapshot:
            let count = observation.items.count
            return count == 0 ? "No supported filings in the window" : "\(count) recent \(count == 1 ? "filing" : "filings")\(observation.receipt.hasMore == true ? " (window full)" : "")"
        case .newToLastCheck:
            return "\(observation.items.count) new since your last check"
        case .noNewWithinCheckedWindow:
            return "Nothing new in the checked window"
        case .failed:
            return "Couldn't be checked"
        }
    }

    private var explanation: String {
        switch observation.state {
        case .firstSnapshot:
            return "First look in this session. These are recent filings with their own dates, not necessarily new today."
        case .newToLastCheck:
            return "Not in the window at your last check in this session\(previousClock.map { " (\($0))" } ?? "")."
        case .noNewWithinCheckedWindow:
            return "This window contains \(observation.receipt.currentFilingIds.count) filings, with none new since your last check\(previousClock.map { " (\($0))" } ?? "")."
        case .failed:
            let reason = switch observation.receipt.errorCode {
            case "check_deadline_exceeded": "The check timed out before a result was available."
            case "metadata_unavailable_or_invalid": "SEC metadata was unavailable or could not be verified."
            default: "The check did not complete for this company."
            }
            return observation.previousSuccessful == nil ? "\(reason) Nothing earlier is held for it in this session."
                                                         : "\(reason) Showing the earlier result from this session."
        }
    }

    /// When the app's previous successful look at this issuer was made.
    private var previousClock: String? {
        guard let previous = observation.previousSuccessful, let raw = previous.metadataRetrievedAt else { return nil }
        return "metadata from \(ownerClock(raw))"
    }

    /// Source contact, original retrieval and cache reuse are different things and stay apart.
    /// For a company that failed, this is the earlier successful result's clock.
    static func clock(_ observation: OwnerFilingObservation) -> String? {
        guard let record = observation.state == .failed ? observation.previousSuccessful : observation.receipt else { return nil }
        switch record.acquisition {
        case "network":
            return record.sourceCheckedAt.map { "sec.gov contacted \(ownerClock($0))." }
        case "cached_snapshot":
            return record.cachedRetrievedAt.map { "From metadata retrieved \(ownerClock($0)), reused from cache. Not a new SEC contact." }
        default:
            return record.metadataRetrievedAt.map { "Metadata retrieved \(ownerClock($0)); how it was obtained isn't recorded." }
        }
    }

    /// Every outcome leads to existing research or the company filing index.
    @ViewBuilder private var wayOn: some View {
        if let symbol = observation.symbols.first {
            let route: OwnerRoute = {
                switch owner.coverage(symbol) {
                case .stored(let summary, _, _, _):
                    return .draft(symbol: symbol, versionID: summary.versionId, preferSaved: owner.availableSavedDraft(summary.versionId) != nil)
                case .savedOnly(let snapshot, _) where owner.availableSavedDraft(snapshot.id) != nil:
                    return .draft(symbol: symbol, versionID: snapshot.id, preferSaved: true)
                default:
                    return .company(symbol)
                }
            }()
            NavigationLink(value: route) {
                HStack(spacing: 6) {
                    Text({ if case .draft = route { "Open the \(symbol) brief" } else { "Open \(symbol) research and filings" } }())
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                }
                .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

extension OwnerDraftSummary {
    /// The listing API uses this placeholder when source access has expired.
    var isAccessRedacted: Bool { title == "Private draft unavailable" }
}

extension OwnerResearchStore {
    /// A private brief tied to this exact filing, using the checked issuer's symbols.
    func storedDraft(forFilingID filingID: String, symbols: [String]) -> OwnerRoute? {
        guard isConnected else { return nil }
        for symbol in symbols {
            for summary in listings[symbol]?.items ?? [] where summary.eventId == filingID && !summary.isAccessRedacted {
                if let saved = availableSavedDraft(summary.versionId), saved.eventId == filingID {
                    return .draft(symbol: symbol, versionID: summary.versionId, preferSaved: true)
                }
                if !isSaved(summary.versionId) {
                    return .draft(symbol: symbol, versionID: summary.versionId, preferSaved: false)
                }
            }
            if let snapshot = savedSnapshots(symbol: symbol).first(where: {
                $0.draft.eventId == filingID && availableSavedDraft($0.id) != nil
            }) {
                return .draft(symbol: symbol, versionID: snapshot.id, preferSaved: true)
            }
        }
        return nil
    }
}

/// One filing: form, publication date, and the original on sec.gov. A loaded or saved private
/// draft is linked only when its event is exactly this filing.
struct OwnerFilingLinkRow: View {
    @Environment(\.ownerSyntheticFixture) private var fixture
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: OwnerFilingDescriptor
    let isNew: Bool
    let draft: OwnerRoute?
    var company: ResearchCompany? = nil
    var openDraft: ((OwnerRoute) -> Void)? = nil
    @State private var showOriginal = false

    private var url: URL? {
        guard fixture == nil, let value = URL(string: item.primaryUrl), value.scheme == "https", value.host == "www.sec.gov" else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { showOriginal = url != nil } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.form).font(.mono(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text("Published \(ResearchDate.display(item.publishedAt))\(isNew ? " · new" : "")")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.ink).monospacedDigit()
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if url != nil {
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.focus).accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(url == nil)
            .accessibilityLabel("Form \(item.form), published \(ResearchDate.display(item.publishedAt))\(isNew ? ", new since your last check" : "")")
            .accessibilityHint(url == nil ? "Links are disabled in synthetic fixtures" : "Opens the original on sec.gov in an in-app browser")
            .fullScreenCover(isPresented: $showOriginal) {
                if let url { SafariView(url: url).ignoresSafeArea() }
            }

            if let draft {
                if let openDraft {
                    Button { openDraft(draft) } label: { draftLabel }
                        .buttonStyle(.plain)
                } else {
                    NavigationLink(value: draft) { draftLabel }
                        .buttonStyle(.plain)
                }
            }
            if let company {
                OwnerFilingResearchAction(company: company, filingID: item.filingId,
                    sourceLabel: "SEC Form \(item.form)", filedAt: item.publishedAt, originalURL: url)
            }
        }
    }

    private var draftLabel: some View {
        Label("Read the brief from this filing", systemImage: "lock.doc")
            .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.ink)
            .multilineTextAlignment(.leading)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }
}
