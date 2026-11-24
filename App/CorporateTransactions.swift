import Foundation

struct CorporateTransaction: Decodable, Identifiable {
    struct Party: Decodable {
        let symbol: String
        let company: String
        let cik: String
        let accession: String
        let exhibitUrl: URL
        let formUrl: URL
        let indexUrl: URL
        let retrievedAt: String
        let formRetrievedAt: String
        let sha256: String
        let formSha256: String

        func valid(announced: String, now: Date) -> Bool {
            guard cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil, let issuer = Int(cik), issuer > 0,
                  accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                  symbol.range(of: #"\A[A-Z0-9][A-Z0-9.-]{0,19}\z"#, options: .regularExpression) != nil,
                  !company.isEmpty, company.count <= 70 else { return false }
            let root = "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(accession.replacingOccurrences(of: "-", with: ""))/"
            guard indexUrl.absoluteString == root + accession + "-index.htm", formUrl != exhibitUrl,
                  [formUrl, exhibitUrl].allSatisfy({ url in
                      url.absoluteString.hasPrefix(root)
                          && url.absoluteString.dropFirst(root.count).range(of: #"\A[A-Za-z0-9][A-Za-z0-9_-]{0,160}\.html?\z"#,
                                                                          options: .regularExpression) != nil
                  }), [sha256, formSha256].allSatisfy({ $0.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil }),
                  let exhibit = OwnerFilingCheckValidator.timestamp(retrievedAt),
                  let form = OwnerFilingCheckValidator.timestamp(formRetrievedAt),
                  let publication = OwnerFilingCheckValidator.timestamp(announced, dateAllowed: true) else { return false }
            return publication <= exhibit && exhibit <= form && form <= now.addingTimeInterval(60)
        }
    }

    let schemaVersion: String
    let announcedOn: String
    let basisDay: String
    let buyer: Party
    let target: Party
    let reportedEnterpriseBillionsUsd: String
    let buyerSharesPerTargetShare: String
    let reportedImpliedTargetShareUsd: String
    let expectedClose: String

    var id: String { "sec-merger:\(buyer.cik):\(target.cik):\(announcedOn)" }
    var title: String { "\(buyer.company) agrees to acquire \(target.company)" }
    var symbols: String { "\(buyer.symbol) · \(target.symbol)" }
    var enterpriseValue: Decimal { Self.number(reportedEnterpriseBillionsUsd) ?? 0 }
    var exchangeRatio: Decimal { Self.number(buyerSharesPerTargetShare) ?? 0 }
    var impliedValue: Decimal { Self.number(reportedImpliedTargetShareUsd) ?? 0 }

    private static func number(_ value: String) -> Decimal? {
        guard value.range(of: #"\A[0-9]{1,8}(\.[0-9]{1,6})?\z"#, options: .regularExpression) != nil,
              let number = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")), number > 0 else { return nil }
        return number
    }

    static func decode(_ data: Data, now: Date) -> Self? {
        guard data.count <= 16_384 else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let result = try? decoder.decode(Self.self, from: data), result.schemaVersion == "sec-transaction-announcement-v1",
              result.buyer.cik != result.target.cik, result.buyer.symbol != result.target.symbol,
              result.buyer.valid(announced: result.announcedOn, now: now), result.target.valid(announced: result.announcedOn, now: now),
              result.basisDay.count == 10, result.announcedOn.count == 10,
              let basis = OwnerFilingCheckValidator.timestamp(result.basisDay, dateAllowed: true),
              let announcement = OwnerFilingCheckValidator.timestamp(result.announcedOn, dateAllowed: true),
              (0...(7 * 86_400)).contains(announcement.timeIntervalSince(basis)),
              result.enterpriseValue > 0, result.exchangeRatio > 0, result.impliedValue > 0,
              (1...120).contains(result.expectedClose.count) else { return nil }
        return result
    }

    func matches(_ ciks: Set<String>?) -> Bool {
        ciks.map { $0.contains(buyer.cik) || $0.contains(target.cik) } ?? true
    }

    func recent(asOf now: Date) -> Bool {
        guard let day = OwnerFilingCheckValidator.timestamp(announcedOn, dateAllowed: true) else { return false }
        return (0...(30 * 86_400)).contains(now.timeIntervalSince(day))
    }

    static let included: Self? = {
        guard let url = Bundle.main.url(forResource: "corporate-transaction", withExtension: "json", subdirectory: "IncludedFinancials"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data, now: .now)
    }()

    static func recent(in issuers: Set<String>?, now: Date = .now) -> Self? {
        guard let included, included.matches(issuers), included.recent(asOf: now) else { return nil }
        return included
    }
}

#if os(iOS)
import SwiftUI

struct CorporateTransactionEntry: View {
    let issuers: Set<String>?
    var recentOnly = true
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        if let item = CorporateTransaction.included, item.matches(issuers), !recentOnly || item.recent(asOf: .now) {
            Button { router.push(.corporateTransaction(item.id)) } label: {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(item.symbols) · \(ResearchDate.display(item.announcedOn))")
                            .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                        Text(item.title).font(.kea(.headline)).foregroundStyle(Palette.ink)
                        Text("USD \(item.enterpriseValue.formatted())B announced enterprise value")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .keaFluidField()
                .contentShape(Rectangle())
            }.buttonStyle(RowPressStyle()).accessibilityIdentifier("transaction.\(item.id)")
        }
    }
}

struct CorporateTransactionPage: View {
    let id: String

    var body: some View {
        if let item = CorporateTransaction.included, item.id == id {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(item.symbols) · \(ResearchDate.display(item.announcedOn))")
                            .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                        Text(item.title).font(.display(.title2)).foregroundStyle(Palette.ink)
                        Text("USD \(item.enterpriseValue.formatted())B").font(.display(.largeTitle, weight: .light))
                            .monospacedDigit().accessibilityIdentifier("transaction.enterpriseValue")
                        Text("Announced enterprise value").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).keaFluidField()
                    VStack(alignment: .leading, spacing: 9) {
                        SectionHeader(title: "What shareholders were offered")
                        Text("\(item.exchangeRatio.formatted()) CrowdStrike Class A shares per Zscaler share at closing, subject to the merger agreement.")
                            .font(.kea(.body)).accessibilityIdentifier("transaction.exchangeRatio")
                        Text("The companies put the implied value at USD \(item.impliedValue.formatted(.number.precision(.fractionLength(2)))) per Zscaler share, using CrowdStrike’s \(ResearchDate.display(item.basisDay)) closing price.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        Text("The agreement provides for cash in lieu of fractional shares and for a cash adjustment if the Nasdaq issuance limit reduces the share ratio.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "What is still required")
                        Text("The announcement expected closing in the \(item.expectedClose.prefix(1).lowercased() + String(item.expectedClose.dropFirst())). It listed Zscaler shareholder approval, regulatory approvals and customary closing conditions.")
                            .font(.kea(.body)).accessibilityIdentifier("transaction.approvals")
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        SectionHeader(title: "Original SEC filings")
                        CompactSECFilingLink(title: "Joint announcement", url: item.buyer.exhibitUrl)
                        CompactSECFilingLink(title: "CrowdStrike Form 8-K", url: item.buyer.formUrl)
                        CompactSECFilingLink(title: "Zscaler Form 8-K", url: item.target.formUrl)
                    }
                    if let independent = URL(string: "https://apnews.com/article/cf5a66aaa14f98763eabfb767ff8727c") {
                        VStack(alignment: .leading, spacing: 7) {
                            SectionHeader(title: "Independent coverage")
                            SafariLinkButton(title: "Associated Press reporting", url: independent, prominent: false)
                        }
                    }
                    ForEach([item.buyer, item.target], id: \.cik) { party in
                        if let listing = IncludedReportedScreens.exactListings(symbol: party.symbol).first(where: { $0.cik == party.cik }) {
                            NavigationLink { SECListingView(listing: listing) } label: {
                                Text("Open \(party.company) research")
                            }.buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }.padding(20).readableWidth()
            }.canvasBackground().navigationTitle("Corporate transaction").navigationBarTitleDisplayMode(.inline)
        } else {
            RouteUnavailableView(title: "Transaction unavailable", message: "Return to Updates to read the latest verified events.")
        }
    }
}
#endif
