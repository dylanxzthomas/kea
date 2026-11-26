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
        let form: String?

        var formName: String { "Form \(form ?? "8-K")" }

        func valid(announced: String, now: Date) -> Bool {
            guard cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil, let issuer = Int(cik), issuer > 0,
                  accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                  symbol.range(of: #"\A[A-Z0-9][A-Z0-9.-]{0,19}\z"#, options: .regularExpression) != nil,
                  !company.isEmpty, company.count <= 70,
                  ["8-K", "6-K"].contains(form ?? "8-K") else { return false }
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

    enum ReferencePrice: String, Decodable {
        case closing
        case fiveDayVWAP = "five_day_vwap"
        case unaffectedClosing = "unaffected_closing"
    }

    let schemaVersion: String
    let announcedOn: String
    let basisDay: String
    let buyer: Party
    let target: Party
    let reportedEnterpriseBillionsUsd: String?
    let reportedEquityBillionsUsd: String?
    let buyerSharesPerTargetShare: String?
    let reportedImpliedTargetShareUsd: String?
    let cashPerTargetShareUsd: String?
    let reportedTargetPremiumPercent: String?
    let expectedClose: String
    let paymentSecurity: String?
    let eligibleTargetShares: String?
    let referencePrice: ReferencePrice?
    let conditions: String?
    let additionalTerms: String?

    var id: String { "sec-merger:\(buyer.cik):\(target.cik):\(announcedOn)" }
    var title: String { "\(buyer.company) agrees to acquire \(target.company)" }
    var symbols: String { "\(buyer.symbol) · \(target.symbol)" }
    var transactionValue: Decimal { Self.number(reportedEnterpriseBillionsUsd ?? reportedEquityBillionsUsd) ?? 0 }
    var valueBasis: String { reportedEquityBillionsUsd == nil ? "enterprise value" : "equity value" }
    var issuedSecurity: String { paymentSecurity ?? "\(buyer.company) Class A shares" }
    var targetSecurity: String { eligibleTargetShares ?? "\(target.company) share" }
    var priceBasis: String { referencePrice == .fiveDayVWAP ? "five-day volume-weighted average share price" : "closing share price" }
    var approvalConditions: String {
        conditions ?? "\(target.company) shareholder approval, regulatory approvals and customary closing conditions."
    }
    var otherTerms: String? {
        if let additionalTerms { return additionalTerms }
        if id == Self.crowdStrikeID {
            return "The agreement provides for cash in lieu of fractional shares and for a cash adjustment if the Nasdaq issuance limit reduces the share ratio."
        }
        return nil
    }
    var exchangeRatio: Decimal { Self.number(buyerSharesPerTargetShare) ?? 0 }
    var impliedValue: Decimal { Self.number(reportedImpliedTargetShareUsd) ?? 0 }
    var cashConsideration: Decimal? { Self.number(cashPerTargetShareUsd) }
    var targetPremiumPercent: Decimal? { Self.number(reportedTargetPremiumPercent) }

    func paymentSummary(locale: Locale = .current) -> String {
        if let cashConsideration {
            let amount = cashConsideration.formatted(.number.precision(.fractionLength(2)).locale(locale))
            return "USD \(amount) in cash per \(targetSecurity)"
        }
        let shares = exchangeRatio.formatted(.number.precision(.fractionLength(0...6)).locale(locale))
        return "\(shares) \(issuedSecurity) per \(targetSecurity)"
    }

    private var validPayment: Bool {
        if cashPerTargetShareUsd != nil || reportedTargetPremiumPercent != nil || referencePrice == .unaffectedClosing {
            return cashConsideration != nil && targetPremiumPercent != nil && referencePrice == .unaffectedClosing
                && buyerSharesPerTargetShare == nil && reportedImpliedTargetShareUsd == nil && paymentSecurity == nil
                && reportedEquityBillionsUsd != nil
        }
        return exchangeRatio > 0 && impliedValue > 0
    }

    private static func number(_ value: String?) -> Decimal? {
        guard let value, value.range(of: #"\A[0-9]{1,8}(\.[0-9]{1,6})?\z"#, options: .regularExpression) != nil,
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
              (result.reportedEnterpriseBillionsUsd == nil) != (result.reportedEquityBillionsUsd == nil),
              result.transactionValue > 0, result.validPayment,
              [result.expectedClose, result.paymentSecurity, result.eligibleTargetShares].compactMap({ $0 }).allSatisfy({ (1...120).contains($0.count) }),
              [result.conditions, result.additionalTerms].compactMap({ $0 }).allSatisfy({ (1...300).contains($0.count) }) else { return nil }
        return result
    }

    func matches(_ ciks: Set<String>?) -> Bool {
        ciks.map { $0.contains(buyer.cik) || $0.contains(target.cik) } ?? true
    }

    func recent(asOf now: Date) -> Bool {
        guard let day = OwnerFilingCheckValidator.timestamp(announcedOn, dateAllowed: true) else { return false }
        return (0...(30 * 86_400)).contains(now.timeIntervalSince(day))
    }

    static let crowdStrikeID = "sec-merger:0001535527:0001713683:2026-11-23"
    static let crowdStrikeAnnouncementURL = "https://ir.crowdstrike.com/news-releases/news-release-details/crowdstrike-acquire-zscaler-bringing-network-security-and-zero"

    static func isIncludedAnnouncement(_ url: URL, transactions: [Self] = included) -> Bool {
        url.absoluteString == crowdStrikeAnnouncementURL && transactions.contains { $0.id == crowdStrikeID }
    }

    static let included: [Self] = {
        let names = ["corporate-transaction", "corporate-transaction-eaglerock", "corporate-transaction-insmed"]
        let now = Date.now
        return names.compactMap { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "IncludedFinancials"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return decode(data, now: now)
        }.sorted { ($0.announcedOn, $0.transactionValue) > ($1.announcedOn, $1.transactionValue) }
    }()

    static func recent(in issuers: Set<String>?, now: Date = .now) -> [Self] {
        included.filter { $0.matches(issuers) && $0.recent(asOf: now) }
    }
}

#if os(iOS)
import SwiftUI

struct CorporateTransactionEntry: View {
    let issuers: Set<String>?
    var recentOnly = true
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        let items = recentOnly ? CorporateTransaction.recent(in: issuers) : CorporateTransaction.included.filter { $0.matches(issuers) }
        ForEach(items) { item in
            Button { router.push(.corporateTransaction(item.id)) } label: {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(item.symbols) · \(ResearchDate.display(item.announcedOn))")
                            .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                        Text(item.title).font(.kea(.headline)).foregroundStyle(Palette.ink)
                        Text("USD \(item.transactionValue.formatted())B announced \(item.valueBasis)")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }.buttonStyle(RowPressStyle()).accessibilityIdentifier("transaction.\(item.id)")
        }
    }
}

struct CorporateTransactionPage: View {
    let id: String

    var body: some View {
        if let item = CorporateTransaction.included.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(item.symbols) · \(ResearchDate.display(item.announcedOn))")
                            .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                        Text(item.title).font(.display(.title2)).foregroundStyle(Palette.ink)
                        Text("USD \(item.transactionValue.formatted())B").font(.display(.largeTitle, weight: .light))
                            .monospacedDigit().accessibilityIdentifier("transaction.enterpriseValue")
                        Text("Announced \(item.valueBasis)").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).keaFluidField()
                    VStack(alignment: .leading, spacing: 9) {
                        SectionHeader(title: "What shareholders were offered")
                        Text("\(item.paymentSummary()) at closing, subject to the merger agreement.")
                            .font(.kea(.body)).accessibilityIdentifier(item.cashConsideration != nil ? "transaction.cashConsideration" : "transaction.exchangeRatio")
                        if let premium = item.targetPremiumPercent {
                            Text("\(item.target.company) reported a premium of approximately \(premium.formatted())% to its unaffected closing price on \(ResearchDate.display(item.basisDay)).")
                                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                                .accessibilityIdentifier("transaction.cashPremium")
                        } else {
                            Text("The companies put the implied value at USD \(item.impliedValue.formatted(.number.precision(.fractionLength(2)))) per \(item.targetSecurity), using \(item.buyer.company)’s \(item.priceBasis) as of \(ResearchDate.display(item.basisDay)).")
                                .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                        }
                        if let terms = item.otherTerms { Text(terms).font(.kea(.subheadline)).foregroundStyle(Palette.muted) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "What is still required")
                        Text("The announcement expected closing in the \(item.expectedClose.prefix(1).lowercased() + String(item.expectedClose.dropFirst())). It listed \(item.approvalConditions)")
                            .font(.kea(.body)).accessibilityIdentifier("transaction.approvals")
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        SectionHeader(title: "Original SEC filings")
                        if item.cashConsideration != nil {
                            CompactSECFilingLink(title: "\(item.target.company) announcement and price basis", url: item.target.exhibitUrl)
                            CompactSECFilingLink(title: "\(item.buyer.company) announcement", url: item.buyer.exhibitUrl)
                        } else {
                            CompactSECFilingLink(title: "Joint announcement", url: item.buyer.exhibitUrl)
                        }
                        CompactSECFilingLink(title: "\(item.buyer.company) \(item.buyer.formName)", url: item.buyer.formUrl)
                        CompactSECFilingLink(title: "\(item.target.company) \(item.target.formName)", url: item.target.formUrl)
                    }
                    if item.id == CorporateTransaction.crowdStrikeID,
                       let independent = URL(string: "https://apnews.com/article/cf5a66aaa14f98763eabfb767ff8727c") {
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
