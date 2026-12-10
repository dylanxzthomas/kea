//
//  FundResearch.swift
//  Kea
//
//  Fund research for QQQ: `FundResearch` (sec-fund-profile-v1, from the fund's SEC filings) and
//  `FundIssuerHoldings` (issuer-fund-holdings-v1, from Invesco's page), both bundled JSON in
//  `IncludedFinancials/` and checked on load. `FundPortfolioOverlap` finds which top-10 holdings the
//  user also holds in linked accounts. Views: `FundResearchView` and the overlap card.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Foundation

/// A fund's profile: expense ratio, net assets, top 10 holdings with weights and the source
/// filings with SHA-256 hashes. Only QQQ is supported.
struct FundResearch: Decodable {
    /// A decimal decoded from a string exactly as published (no float parsing).
    struct PublishedDecimal: Decodable {
        let value: Decimal

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard text.range(of: #"\A[0-9]{1,15}(\.[0-9]{1,12})?\z"#, options: .regularExpression) != nil,
                  let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a reported fund decimal.")
            }
            self.value = value
        }
    }

    /// One holding, identified by CUSIP (9 characters) or ISIN (12).
    struct Holding: Decodable, Identifiable {
        let name: String
        let securityId: String
        let weightPercent: PublishedDecimal
        let valueUsd: PublishedDecimal?
        var id: String { securityId }

        var valid: Bool {
            !name.isEmpty && name.count <= 100 && (0...100).contains(weightPercent.value) && weightPercent.value > 0
                && (valueUsd.map { $0.value > 0 } ?? true) && securityId.range(of: #"\A(?:[A-Z0-9]{9}|[A-Z]{2}[A-Z0-9]{10})\z"#,
                                                         options: .regularExpression) != nil
        }
    }

    static let qqq = SECListing(symbol: "QQQ", name: "Invesco QQQ Trust, Series 1", cik: "0001067839", exchange: "Nasdaq")
    let schemaVersion: String
    let listing: SECListing
    let benchmark: String
    let expensePercent: PublishedDecimal
    let netAssetsUsd: PublishedDecimal
    let stocksReported: Int
    let holdingsAsOf: String
    let holdingsFiledAt: String
    let holdingsAccession: String
    let holdingsSourceUrl: URL
    let holdingsSha256: String
    let holdings: [Holding]
    let prospectusUrl: URL
    let prospectusSha256: String
    let indexSupplementUrl: URL
    let indexSupplementSha256: String
    let directoryRetrievedAt: String

    var topWeight: Decimal { holdings.reduce(0) { $0 + $1.weightPercent.value } }

    /// The bundled QQQ profile, or nil if it fails verification.
    static let included: Self? = {
        guard let url = Bundle.main.url(forResource: "Fund-QQQ", withExtension: "json", subdirectory: "IncludedFinancials"),
              let data = try? Data(contentsOf: url) else { return nil }
        return verified(data, now: .now)
    }()

    static var listings: [SECListing] { included.map { [$0.listing] } ?? [] }

    static func matches(_ listing: SECListing) -> Self? {
        guard listing.valid, listing.id == qqq.id else { return nil }
        return included
    }

    /// QQQ, if a brokerage position is the USD Nasdaq ETF.
    static func heldListing(for position: BrokeragePortfolioReceipt.Position) -> SECListing? {
        guard position.kind == .etf, position.ticker == qqq.symbol, position.currency == "USD",
              HeldSECListing.secExchange(mic: position.exchange) == qqq.exchange else { return nil }
        return qqq
    }

    static func localMatches(_ query: String) -> [SECListing] {
        guard SECListing.validQuery(query) else { return [] }
        return listings.filter { $0.symbol.hasPrefix(query.uppercased()) || $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// Decodes and checks a profile: QQQ against the Nasdaq-100, exactly 10 distinct holdings in
    /// descending weight, each value matching its weight of net assets, dates in order, known source
    /// URLs and hashes.
    static func verified(_ data: Data, now: Date) -> Self? {
        guard data.count <= 20_000, let report = try? ResearchJSON.decoder.decode(Self.self, from: data),
              report.schemaVersion == "sec-fund-profile-v1", report.listing == qqq, report.benchmark == "Nasdaq-100",
              (0...10).contains(report.expensePercent.value), report.netAssetsUsd.value > 0,
              (10...250).contains(report.stocksReported), report.holdings.count == 10,
              Set(report.holdings.map(\.id)).count == 10, report.holdings.allSatisfy(\.valid), report.topWeight <= 100,
              zip(report.holdings, report.holdings.dropFirst()).allSatisfy({ $0.0.weightPercent.value >= $0.1.weightPercent.value }),
              report.holdingsAsOf.count == 10, report.holdingsFiledAt.count == 10,
              let day = OwnerFilingCheckValidator.timestamp(report.holdingsAsOf, dateAllowed: true),
              let filed = OwnerFilingCheckValidator.timestamp(report.holdingsFiledAt, dateAllowed: true),
              let checked = OwnerFilingCheckValidator.timestamp(report.directoryRetrievedAt), day <= filed,
              filed <= checked, checked <= now.addingTimeInterval(60),
              report.listing.originalURL(report.holdingsSourceUrl.absoluteString, accession: report.holdingsAccession) != nil,
              report.holdingsSourceUrl.lastPathComponent == "\(report.holdingsAccession)-index.htm",
              report.prospectusUrl.absoluteString == "https://www.sec.gov/Archives/edgar/data/1067839/000110465925123275/tm2529177d5_497k.htm",
              report.indexSupplementUrl.absoluteString == "https://www.sec.gov/Archives/edgar/data/1067839/000110465926052973/tm2612890d3_497k.htm",
              [report.holdingsSha256, report.prospectusSha256, report.indexSupplementSha256].allSatisfy({
                  $0.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
              }), report.holdings.allSatisfy({
                  guard let value = $0.valueUsd?.value else { return false }
                  return abs(value / report.netAssetsUsd.value * 100 - $0.weightPercent.value) <= 0.00000000001
              }) else { return nil }
        return report
    }

    /// A registered share class is matched by the security identifier in the original disclosure.
    static let issuersBySecurity: [String: (symbol: String, cik: String)] = [
        "67066G104": ("NVDA", "0001045810"), "037833100": ("AAPL", "0000320193"),
        "595112103": ("MU", "0000723125"), "594918104": ("MSFT", "0000789019"),
        "007903107": ("AMD", "0000002488"), "023135106": ("AMZN", "0001018724"),
        "88160R101": ("TSLA", "0001318605"), "02079K305": ("GOOGL", "0001652044"),
        "458140100": ("INTC", "0000050863"), "02079K107": ("GOOG", "0001652044"),
        "30303M102": ("META", "0001326801"), "931142103": ("WMT", "0000104169")
    ]
}

/// The fund issuer's own (Invesco) top-10 list, used when it is at least as recent as the SEC one.
struct FundIssuerHoldings: Decodable {
    static let page = "https://www.invesco.com/qqq-etf/en/about.html#top-10-holdings"
    let schemaVersion: String
    let symbol: String
    let cik: String
    let holdingsAsOf: String
    let verifiedAt: String
    let sourceUrl: URL
    let renderedTextSha256: String
    let sourceEvidenceId: String
    let topWeightPercent: FundResearch.PublishedDecimal
    let holdings: [FundResearch.Holding]

    static let included: Self? = {
        guard let url = Bundle.main.url(forResource: "Fund-QQQ-issuer", withExtension: "json", subdirectory: "IncludedFinancials"),
              let bytes = try? Data(contentsOf: url) else { return nil }
        return verified(bytes, now: .now)
    }()

    static func verified(_ data: Data, now: Date) -> Self? {
        guard data.count <= 20_000, let report = try? ResearchJSON.decoder.decode(Self.self, from: data),
              report.schemaVersion == "issuer-fund-holdings-v1", report.symbol == FundResearch.qqq.symbol, report.cik == FundResearch.qqq.cik,
              report.sourceUrl.absoluteString == page, report.holdingsAsOf.count == 10,
              let day = OwnerFilingCheckValidator.timestamp(report.holdingsAsOf, dateAllowed: true),
              let check = OwnerFilingCheckValidator.timestamp(report.verifiedAt), day <= check, check <= now.addingTimeInterval(60),
              report.renderedTextSha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
              report.sourceEvidenceId.range(of: #"\Aev_[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
              report.holdings.count == 10, report.holdings.allSatisfy({ $0.valid && $0.valueUsd == nil }),
              Set(report.holdings.map(\.id)).count == 10,
              zip(report.holdings, report.holdings.dropFirst()).allSatisfy({ $0.0.weightPercent.value >= $0.1.weightPercent.value }),
              report.topWeightPercent.value <= 100, report.holdings.reduce(Decimal.zero, { $0 + $1.weightPercent.value }) == report.topWeightPercent.value
        else { return nil }
        return report
    }
}

/// Which of a fund's top holdings the user holds directly, and their combined fund weight.
struct FundPortfolioOverlap {
    struct Security: Hashable {
        let symbol: String
        let cik: String
    }

    let fund: FundResearch
    let symbols: [String]
    let fundWeight: Decimal
    let holdingsAsOf: String
    let sourceName: String

    /// Nil unless the user holds the fund and at least one of its top holdings.
    static func make(fund: FundResearch, issuer: FundIssuerHoldings?, securities: Set<Security>) -> Self? {
        guard securities.contains(.init(symbol: fund.listing.symbol, cik: fund.listing.cik)) else { return nil }
        let newer = issuer.flatMap { $0.holdingsAsOf >= fund.holdingsAsOf ? $0 : nil }
        let matches = (newer?.holdings ?? fund.holdings).compactMap { holding -> (String, Decimal)? in
            guard let identity = FundResearch.issuersBySecurity[holding.securityId],
                  securities.contains(.init(symbol: identity.symbol, cik: identity.cik)) else { return nil }
            return (identity.symbol, holding.weightPercent.value)
        }
        guard !matches.isEmpty else { return nil }
        return .init(fund: fund, symbols: matches.map(\.0), fundWeight: matches.map(\.1).reduce(0, +),
                     holdingsAsOf: newer?.holdingsAsOf ?? fund.holdingsAsOf, sourceName: newer == nil ? "SEC" : "Invesco")
    }

    /// USD Nasdaq positions with positive quantity in linked accounts, as (ticker, CIK).
    static func linked(_ accounts: [BrokeragePortfolioReceipt.Account]) -> Set<Security> {
        Set(accounts.flatMap { $0.positions ?? [] }.compactMap { position in
            guard position.currency == "USD",
                  Decimal(string: position.quantity, locale: Locale(identifier: "en_US_POSIX")).map({ $0 > 0 }) == true,
                  HeldSECListing.secExchange(mic: position.exchange) == "Nasdaq" else { return nil }
            if let fund = FundResearch.heldListing(for: position) { return .init(symbol: fund.symbol, cik: fund.cik) }
            guard position.kind == .stock else { return nil }
            if let company = position.researchCompany(in: ResearchCompany.initial) {
                return .init(symbol: company.symbol, cik: company.cik)
            }
            return IncludedReportedScreens.exactListings(symbol: position.ticker).first { $0.exchange == "Nasdaq" }
                .map { .init(symbol: $0.symbol, cik: $0.cik) }
        })
    }
}

#if os(iOS)
import SwiftUI

/// The QQQ overlap card on the fund page.
struct FundPortfolioOverlapCard: View {
    let overlap: FundPortfolioOverlap
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "QQQ overlap")
            Text((overlap.fundWeight / 100).formatted(.percent.precision(.fractionLength(2)).locale(locale)) + " of QQQ")
                .font(.display(.title3, weight: .light)).monospacedDigit().accessibilityIdentifier("portfolio.fundOverlap.weight")
            Text("You also hold \(overlap.symbols.joined(separator: ", ")).")
                .font(.kea(.subheadline))
            Text("Based on the top 10 holdings reported by \(overlap.sourceName) as of \(ResearchDate.display(overlap.holdingsAsOf)).")
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
            NavigationLink {
                FundResearchView(fund: overlap.fund)
            } label: {
                Label("See QQQ holdings", systemImage: "arrow.up.right").frame(minHeight: 44)
            }
            .accessibilityIdentifier("portfolio.fundOverlap.open")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The fund page: price (when the server can read listing markets), profile figures, top
/// holdings (SEC or issuer list) and source filings.
struct FundResearchView: View {
    let fund: FundResearch
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var store: ResearchStore
    @Environment(\.locale) private var locale
    @State private var showIssuerHoldings = true

    private var market: CompanyMarketSource? {
        guard owner.isConnected, owner.canReadListingMarket else { return nil }
        let session = owner.sessionID
        let listing = fund.listing
        return .init(id: "\(session)|\(listing.id)") { [weak owner] symbol, range in
            guard let owner, symbol == listing.symbol else { throw CancellationError() }
            return try await owner.readListingMarket(listing, range: range, session: session)
        }
    }

    var body: some View {
        let listing = fund.listing
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(listing.symbol) · \(listing.exchange) · ETF").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    Text(listing.name).font(.display(.title2))
                    Text("Tracks the Nasdaq-100 before fees, focusing on large non-financial companies listed on Nasdaq.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    Text(percent(fund.expensePercent.value)).font(.display(.largeTitle, weight: .light)).monospacedDigit()
                        .accessibilityIdentifier("fund.expenseRatio")
                    Text("Annual fund operating expenses").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).keaFluidField()
                CompanyMarketSection(listing: listing, source: market)
                CompanyPositionsEntry(context: .init(company: .init(symbol: listing.symbol, name: listing.name, cik: listing.cik), listing: listing))
                IncludedListingWatchButton(listing: listing)
                NavigationLink {
                    PortfolioPositionsView(addingListing: listing, embedded: true)
                } label: { Label("Add to portfolio", systemImage: "plus") }
                .buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("fund.addToPortfolio")
                holdings
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Fund documents")
                    CompactSECFilingLink(title: "Original SEC holdings report", url: fund.holdingsSourceUrl)
                    CompactSECFilingLink(title: "Summary prospectus and fees", url: fund.prospectusUrl)
                    CompactSECFilingLink(title: "Index methodology supplement", url: fund.indexSupplementUrl)
                    if let latest = URL(string: FundIssuerHoldings.page) {
                        SafariLinkButton(title: "Latest holdings from Invesco", url: latest, prominent: false)
                    }
                }
            }.padding(20).readableWidth()
        }
        .canvasBackground().navigationTitle(listing.symbol).navigationBarTitleDisplayMode(.inline)
    }

    private var holdings: some View {
        let issuer = FundIssuerHoldings.included.flatMap { $0.holdingsAsOf >= fund.holdingsAsOf ? $0 : nil }
        let selected = showIssuerHoldings ? issuer : nil
        let visible = selected?.holdings ?? fund.holdings
        let date = selected?.holdingsAsOf ?? fund.holdingsAsOf
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Top holdings", detail: "\(selected == nil ? "SEC portfolio" : "Invesco snapshot") as of \(ResearchDate.display(date))")
            if issuer != nil {
                Picker("Holdings source", selection: $showIssuerHoldings) {
                    Text("Invesco").tag(true)
                    Text("SEC filing").tag(false)
                }.pickerStyle(.segmented).accessibilityIdentifier("fund.holdingsSource")
            }
            LabeledContent("Top ten weight", value: percent(selected?.topWeightPercent.value ?? fund.topWeight))
                .font(.kea(.subheadline)).monospacedDigit()
            if selected == nil {
                LabeledContent("Reported equity positions", value: fund.stocksReported.formatted()).font(.kea(.subheadline)).monospacedDigit()
                LabeledContent("Fund net assets", value: SECListingSeries.amountText(fund.netAssetsUsd.value, unit: "USD", locale: locale))
                    .font(.kea(.subheadline)).monospacedDigit()
            }
            ForEach(visible) { holding in
                if let route = companyRoute(for: holding) {
                    NavigationLink(value: route) { holdingRow(holding, opens: true) }.buttonStyle(RowPressStyle())
                } else { holdingRow(holding, opens: false) }
                Hairline()
            }
        }
    }

    private func holdingRow(_ holding: FundResearch.Holding, opens: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                if let symbol = FundResearch.issuersBySecurity[holding.securityId]?.symbol {
                    Text(symbol).font(.mono(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                }
                Text(holding.name).font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 8)
            Text(percent(holding.weightPercent.value)).font(.kea(.subheadline, weight: .medium)).monospacedDigit()
            if opens { Image(systemName: "chevron.right").font(.kea(.caption2)).foregroundStyle(Palette.muted).accessibilityHidden(true) }
        }.frame(minHeight: 44).contentShape(Rectangle()).accessibilityIdentifier("fund.holding.\(holding.securityId)")
    }

    private func companyRoute(for holding: FundResearch.Holding) -> Route? {
        guard let issuer = FundResearch.issuersBySecurity[holding.securityId] else { return nil }
        if store.companies.contains(where: { $0.symbol == issuer.symbol && $0.cik == issuer.cik }) {
            return .company(issuer.symbol)
        }
        return IncludedReportedScreens.exactListings(symbol: issuer.symbol).first { $0.cik == issuer.cik }.map(Route.secListing)
    }

    private func percent(_ value: Decimal) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(2)).locale(locale))
    }
}
#endif
