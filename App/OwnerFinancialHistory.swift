import Foundation

struct OwnerFinancialHistory: Decodable {
    enum Availability: String, Decodable { case available, unavailable }

    struct Point: Decodable, Identifiable {
        let value: String
        let periodStart: String
        let periodEnd: String
        let form: String
        let filedAt: String
        let accession: String
        let filingUrl: String
        var id: String { periodEnd }
        var decimal: Decimal? { Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) }
    }

    struct Metric: Decodable, Identifiable {
        enum ID: String, Decodable, CaseIterable {
            case revenue, operatingIncome = "operating_income", netIncome = "net_income", cashFlow = "operating_cash_flow"

            var label: String {
                switch self {
                case .revenue: "Revenue"
                case .operatingIncome: "Operating income"
                case .netIncome: "Net income"
                case .cashFlow: "Operating cash flow"
                }
            }
        }

        let id: ID
        let label: String
        let status: Availability
        let accountingBasis: String?
        let taxonomy: String?
        let concept: String?
        let unit: String?
        let annual: [Point]
        let quarterly: [Point]

        /// Match a reported period one fiscal year earlier, accounting for week-based calendars.
        /// Avoid a growth percentage on negative, zero or otherwise unmatched baselines.
        func yearOverYear(quarterly useQuarterly: Bool) -> (current: Point, prior: Point, percent: Decimal)? {
            let points = useQuarterly ? quarterly : annual
            guard let current = points.first, let value = current.decimal, value >= 0,
                  let end = OwnerFinancialHistory.calendarDay(current.periodEnd),
                  let start = OwnerFinancialHistory.calendarDay(current.periodStart) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            guard let expected = calendar.date(byAdding: .year, value: -1, to: end) else { return nil }
            let week: TimeInterval = 7 * 86_400
            let matches = points.dropFirst().filter { point in
                guard let otherEnd = OwnerFinancialHistory.calendarDay(point.periodEnd),
                      let otherStart = OwnerFinancialHistory.calendarDay(point.periodStart) else { return false }
                return abs(otherEnd.timeIntervalSince(expected)) <= week
                    && abs(otherEnd.timeIntervalSince(otherStart) - end.timeIntervalSince(start)) <= week
            }
            guard matches.count == 1, let prior = matches.first, let baseline = prior.decimal, baseline > 0 else { return nil }
            let percent = (value - baseline) / baseline * 100
            guard !percent.isNaN else { return nil }
            return (current, prior, percent)
        }
    }

    let schemaVersion: String
    let symbol: String
    let cik: String
    let status: Availability
    let sourceUrl: String
    let retrievedAt: String?
    let metrics: [Metric]

    func validate(for company: ResearchCompany, now: Date = Date()) throws {
        let acquired = retrievedAt.flatMap { OwnerFilingCheckValidator.timestamp($0) }
        guard schemaVersion == "financial-history-v1", symbol == company.symbol, cik == company.cik,
              cik.range(of: #"\A[0-9]{10}\z"#, options: .regularExpression) != nil,
              let issuer = UInt64(cik), issuer > 0,
              sourceUrl == "https://data.sec.gov/api/xbrl/companyfacts/CIK\(cik).json",
              retrievedAt == nil || (acquired.map { $0 <= now.addingTimeInterval(60) } ?? false),
              metrics.map(\.id) == Metric.ID.allCases,
              (status == .available) == metrics.contains(where: { $0.status == .available }),
              status == .unavailable || acquired != nil else { throw OwnerResearchError.invalidResponse }

        for metric in metrics {
            guard metric.label == metric.id.label else { throw OwnerResearchError.invalidResponse }
            if metric.status == .unavailable {
                guard metric.annual.isEmpty, metric.quarterly.isEmpty, metric.unit == nil,
                      metric.accountingBasis == nil, metric.taxonomy == nil, metric.concept == nil else {
                    throw OwnerResearchError.invalidResponse
                }
                continue
            }
            let unit = cik == "0001046179" ? "TWD" : "USD"
            let basis = ["us-gaap": "US GAAP", "ifrs-full": "IFRS"]
            guard let acquired, let taxonomy = metric.taxonomy, let accountingBasis = metric.accountingBasis,
                  let concept = metric.concept, metric.unit == unit, basis[taxonomy] == accountingBasis,
                  concept.range(of: #"\A[A-Za-z][A-Za-z0-9]{0,127}\z"#, options: .regularExpression) != nil,
                  !metric.annual.isEmpty || !metric.quarterly.isEmpty else { throw OwnerResearchError.invalidResponse }
            try validate(metric.annual, issuer: issuer, acquired: acquired, quarterly: false)
            try validate(metric.quarterly, issuer: issuer, acquired: acquired, quarterly: true)
        }
    }

    private func validate(_ points: [Point], issuer: UInt64, acquired: Date, quarterly: Bool) throws {
        let forms = quarterly ? ["10-Q", "10-Q/A"] : ["10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"]
        let duration = quarterly ? 77...105 : 350...380
        guard points.count <= (quarterly ? 8 : 5),
              zip(points, points.dropFirst()).allSatisfy({ $0.0.periodEnd > $0.1.periodEnd }) else {
            throw OwnerResearchError.invalidResponse
        }
        for point in points {
            let path = point.accession.replacingOccurrences(of: "-", with: "")
            guard point.value.range(of: #"\A-?(?:0|[1-9][0-9]{0,25})(?:\.[0-9]{1,8})?\z"#, options: .regularExpression) != nil,
                  point.accession.range(of: #"\A[0-9]{10}-[0-9]{2}-[0-9]{6}\z"#, options: .regularExpression) != nil,
                  point.filingUrl == "https://www.sec.gov/Archives/edgar/data/\(issuer)/\(path)/\(point.accession)-index.html",
                  forms.contains(point.form),
                  let start = Self.calendarDay(point.periodStart), let end = Self.calendarDay(point.periodEnd),
                  let filed = Self.calendarDay(point.filedAt), end <= filed, filed <= acquired,
                  duration.contains(Int(end.timeIntervalSince(start) / 86_400) + 1) else {
                throw OwnerResearchError.invalidResponse
            }
        }
    }

    private static func calendarDay(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return OwnerFilingCheckValidator.timestamp(value, dateAllowed: true)
    }
}
