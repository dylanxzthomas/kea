//
//  AutomatedFilingFigures.swift
//  Kea
//
//  Revenue context for an automated filing update: the reported revenue for the filing's period
//  against the prior-year period, read from the connected server's financial history
//  (10-Q / 10-K / 20-F), the TSM quarter report (6-K) or the ANT prospectus (424B4). Also picks a
//  short self-contained finding for the feed. Used by AutomatedFilingUpdates.
//  Design: docs/design/monitoring-and-alerts.md
//

import Foundation

extension OwnerDraftContent {
    /// Filing tables and long excerpts belong in the brief reader. Use a
    /// self-contained finding in the feed when the original supplied one.
    var updateFinding: String? {
        ([summary] + facts.map(\.text)).lazy.compactMap { value -> String? in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (24...260).contains(text.count), text.allSatisfy({ !$0.isNewline && $0 != "\t" }) else {
                return nil
            }
            return text
        }.first
    }
}

/// Reported revenue context for a readable featured brief without its own comparison.
/// The Financials endpoints validate each receipt before this projection binds it to the brief's filing.
struct AutomatedFilingFigure {
    struct Period {
        let start: String
        let end: String
        let amount: Decimal
    }

    let current: Period
    let prior: Period
    let change: Decimal
    let currency: String
    let basis: String
    let currentSource: URL
    let priorSource: URL

    /// What to read for one ready filing item, chosen from its form. Init fails for forms and
    /// companies with no supported source, or if the item doesn't belong to the company's CIK.
    struct Request: Equatable {
        private enum Source: Equatable {
            case companyFacts(quarterly: Bool)
            case tsmQuarter
            case antProspectus
        }

        let item: OwnerFilingWatch.Item
        let company: ResearchCompany
        let session: UUID
        private let source: Source

        init?(item: OwnerFilingWatch.Item, company: ResearchCompany, session: UUID) {
            guard item.status == .ready, item.versionId != nil, item.symbol == company.symbol,
                  item.eventId.hasPrefix("sec:\(company.cik):") else { return nil }
            switch item.form {
            case "10-Q", "10-Q/A": source = .companyFacts(quarterly: true)
            case "10-K", "10-K/A", "20-F": source = .companyFacts(quarterly: false)
            case "6-K" where company.cik == "0001046179": source = .tsmQuarter
            case "424B4" where company.cik == "0002130357": source = .antProspectus
            default: return nil
            }
            self.item = item
            self.company = company
            self.session = session
        }

        /// Reads the source for this filing. Throws `CancellationError` if the server session changed.
        @MainActor func read(using owner: OwnerResearchStore) async throws -> AutomatedFilingFigure? {
            guard owner.isConnected, owner.sessionID == session else { throw CancellationError() }
            switch source {
            case .companyFacts:
                return figure(from: try await owner.readFinancialHistory(for: company))
            case .tsmQuarter:
                return figure(from: try await owner.readTSMQuarterReport())
            case .antProspectus:
                return figure(from: try await owner.readANTAnnualReport())
            }
        }

        /// The year-over-year revenue pair whose current value comes from this exact filing (same form and
        /// accession) and whose prior value was filed earlier or in the same filing.
        func figure(from history: OwnerFinancialHistory) -> AutomatedFilingFigure? {
            guard case let .companyFacts(quarterly) = source, history.symbol == company.symbol, history.cik == company.cik,
                  let metric = history.metrics.first(where: { $0.id == .revenue }),
                  let pair = metric.yearOverYear(quarterly: quarterly), pair.current.form == item.form,
                  matches(accession: pair.current.accession),
                  (pair.prior.accession == pair.current.accession && pair.prior.filedAt == pair.current.filedAt)
                    || pair.prior.filedAt < pair.current.filedAt,
                  let currentAmount = pair.current.decimal, let priorAmount = pair.prior.decimal,
                  let currency = metric.unit, let basis = metric.accountingBasis,
                  let currentSource = URL(string: pair.current.filingUrl), let priorSource = URL(string: pair.prior.filingUrl)
            else { return nil }
            return AutomatedFilingFigure(
                current: .init(start: pair.current.periodStart, end: pair.current.periodEnd, amount: currentAmount),
                prior: .init(start: pair.prior.periodStart, end: pair.prior.periodEnd, amount: priorAmount),
                change: pair.percent / 100, currency: currency, basis: basis,
                currentSource: currentSource, priorSource: priorSource
            )
        }

        func figure(from receipt: OwnerTSMQuarterReport) -> AutomatedFilingFigure? {
            guard source == .tsmQuarter, receipt.symbol == company.symbol, receipt.cik == company.cik,
                  let report = receipt.report, matches(accession: report.accession) else { return nil }
            return figure(current: report.current, prior: report.prior, currency: report.currency,
                          basis: report.accountingBasis, url: report.exhibitUrl)
        }

        func figure(from receipt: OwnerANTAnnualReport) -> AutomatedFilingFigure? {
            guard source == .antProspectus, receipt.symbol == company.symbol, receipt.cik == company.cik,
                  let report = receipt.report, matches(accession: report.accession), report.originalUrl == item.sourceUrl
            else { return nil }
            return figure(current: report.current, prior: report.prior, currency: report.currency,
                          basis: report.accountingBasis, url: report.originalUrl)
        }

        private func matches(accession: String) -> Bool { item.eventId == "sec:\(company.cik):\(accession)" }

        private func figure(current: OwnerReportedRevenuePeriod, prior: OwnerReportedRevenuePeriod,
                            currency: String, basis: String, url: String) -> AutomatedFilingFigure? {
            guard let currentAmount = current.amount, let priorAmount = prior.amount,
                  let change = current.change(from: prior), !change.isNaN, let source = URL(string: url) else { return nil }
            return AutomatedFilingFigure(
                current: .init(start: current.periodStart, end: current.periodEnd, amount: currentAmount),
                prior: .init(start: prior.periodStart, end: prior.periodEnd, amount: priorAmount),
                change: change, currency: currency, basis: basis,
                currentSource: source, priorSource: source
            )
        }
    }
}
