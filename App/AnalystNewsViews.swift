import SwiftUI

/// analyst-news-v1: one company's news scan. Code fans out many searches, reads the pages,
/// keeps only quotes found word for word, groups claims into events and counts how many
/// independent publishers report each one.
struct AnalystNewsScan: Decodable, Equatable {
    struct Claim: Decodable, Equatable, Identifiable {
        let text: String
        let quote: String?
        let url: String?
        let publisher: String?
        var id: String { (url ?? "") + text }
    }
    struct Event: Decodable, Equatable, Identifiable {
        let headline: String
        let date: String?
        let publishers: [String]?
        let corroborated: Bool?
        let claims: [Claim]?
        var id: String { headline + (date ?? "") }
        var publisherCount: Int { publishers?.count ?? 0 }
    }
    let ticker: String
    let status: String?
    let scannedAt: String?
    let costUsd: Double?
    let searches: Int?
    let pagesRead: Int?
    let events: [Event]?
    let error: String?
    var isRunning: Bool { status == "running" }
}

/// News from many sources on a company page: events first, with how many publishers back each,
/// and the original articles one tap away. Scanning costs a little model time, so it starts
/// only when asked and is reused for the day.
struct AnalystNewsSection: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    let ticker: String
    let cik: String?
    @State private var scan: AnalystNewsScan?
    @State private var loaded = false
    @State private var expanded: String?
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("NEWS ACROSS SOURCES").font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                    Text(subtitle).font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                Spacer()
                if scan?.isRunning == true {
                    ProgressView().controlSize(.small).tint(AnalystStyle.ice)
                } else if loaded {
                    Button(scan == nil ? "Scan the news" : "Rescan") { start() }
                        .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(AnalystStyle.ice)
                        .frame(minHeight: 44)
                }
            }
            if let events = scan?.events, !events.isEmpty {
                let shown = showsAll ? events : Array(events.prefix(4))
                VStack(spacing: 0) {
                    ForEach(shown) { event in eventRow(event); if event.id != shown.last?.id { Hairline() } }
                }
                .padding(.horizontal, 14)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                if events.count > 4 {
                    Button(showsAll ? "Show fewer" : "Show all \(events.count) events") { withAnimation(Motion.disclose) { showsAll.toggle() } }
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.muted)
                }
            } else if scan == nil && loaded {
                Text("Kea reads dozens of articles at once, checks every quote against its page, and groups them by event so you can see what more than one outlet confirms. About 40 seconds.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .surface(padding: 14)
            } else if let error = scan?.error {
                Text(error).font(.kea(.footnote)).foregroundStyle(Palette.muted).surface(padding: 14)
            }
        }
        .task(id: ticker) {
            scan = await analyst.newsScan(ticker)
            loaded = true
            await pollIfRunning()
        }
    }

    private var subtitle: String {
        guard let scan, !scan.isRunning else { return scan?.isRunning == true ? "Reading sources…" : "Not scanned yet" }
        var parts: [String] = []
        if let pages = scan.pagesRead { parts.append("\(pages) pages read") }
        if let events = scan.events { parts.append("\(events.filter { $0.corroborated == true }.count) of \(events.count) events confirmed by 2+ outlets") }
        if let at = scan.scannedAt { parts.append(String(at.prefix(10))) }
        return parts.joined(separator: " · ")
    }

    private func start() {
        Task {
            scan = await analyst.startNewsScan(ticker, cik: cik) ?? scan
            await pollIfRunning()
        }
    }

    private func pollIfRunning() async {
        while scan?.isRunning == true, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            if let next = await analyst.newsScan(ticker) { scan = next }
        }
    }

    private func eventRow(_ event: AnalystNewsScan.Event) -> some View {
        let open = expanded == event.id
        return VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(Motion.disclose) { expanded = open ? nil : event.id } } label: {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.headline).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            if let date = event.date { Text(AnalystMemoFormat.display(date)).font(.kea(.caption)).foregroundStyle(Palette.muted) }
                            Text(event.corroborated == true ? "\(event.publisherCount) outlets" : "Single source")
                                .font(.kea(.caption, weight: .semibold))
                                .foregroundStyle(event.corroborated == true ? KeaSignal.strongBuy : Palette.muted)
                        }
                    }
                    Spacer(minLength: 6)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Palette.faint)
                }
            }
            .buttonStyle(.plain)
            if open {
                ForEach(event.claims ?? []) { claim in
                    VStack(alignment: .leading, spacing: 3) {
                        if let quote = claim.quote { Text("“\(quote)”").font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true) }
                        if let url = claim.url.flatMap(URL.init(string:)) {
                            Link(destination: url) {
                                Label(claim.publisher ?? url.host() ?? "Source", systemImage: "arrow.up.right")
                                    .font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.focus)
                            }
                        }
                    }
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
                }
            }
        }
        .padding(.vertical, 12)
    }
}
