#!/usr/bin/env python3
"""Run the private-owner Foundation regressions offline.

Design: docs/design/testing-and-ci.md
"""
from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCES = (
    "App/ResearchModels.swift", "App/ResearchAPI.swift", "App/ResearchPersistence.swift", "App/AutomatedFilingFigures.swift",
    "App/OwnerResearchModels.swift", "App/OwnerFinancialHistory.swift", "App/IncludedFinancialHistory.swift", "App/CompanyMarket.swift", "App/CorporateTransactions.swift", "App/FundResearch.swift", "App/OwnerResearchAPIClient.swift",
    "App/OwnerResearchPersistence.swift", "App/OwnerResearchStore.swift", "App/BrokerageValueHistory.swift", "App/BrokerageActivity.swift",
    "App/OwnerFilingChecks.swift", "App/OwnerFilingWatch.swift", "App/OwnerConnectionPolicy.swift", "App/OwnerConnectionImport.swift", "App/OwnerConnectionVault.swift", "App/OwnerReturnLedger.swift", "App/OwnerQuestionModels.swift", "App/OwnerQuestionStore.swift", "App/OwnerResearchJobStore.swift",
    "App/AnalystMemo.swift", "App/AnalystDesk.swift", "App/AnalystModels.swift",
    "App/KeaAnalytics.swift", "App/AnalyticsTaps.swift", "App/KeaActivation.swift",
)
CHECKS = ("owner_api", "owner_store", "owner_access", "owner_desk_read", "owner_validation_cache", "owner_refresh", "owner_filings", "owner_financial_history", "owner_questions", "owner_connection_policy", "owner_connection_import", "owner_connection_vault", "owner_connection_platform", "owner_return", "owner_research_jobs", "reported_stock_screen", "valuation_reference", "owner_market", "trailing_financials", "owner_filing_outlook")
FEATURE_SOURCES = {
    "fund_research": (),
    "cash_flow_comparison": ("App/CashFlowComparisonViews.swift",),
    "company_cash_generation": ("App/CompanyCashGeneration.swift", "App/CompanyLatestReport.swift",
                                "App/CompanyScorecardViews.swift", "App/ResearchSamples.swift"),
    "filing_alert_delivery": ("App/FilingAlertDelivery.swift",),
    "price_alerts": ("App/PriceAlertsViews.swift",),
    "market_news": ("App/MarketNewsViews.swift",),
    "company_dividend_history": ("App/CompanyValuationViews.swift",),
    "company_valuation": ("App/CompanyValuationViews.swift",),
    "investor_digest": ("App/InvestorDigestViews.swift", "App/CompanyLatestReport.swift", "App/ResearchSamples.swift",
                        "App/MarketNewsViews.swift"),
    "company_filing_browser": ("App/CompanyFilingBrowser.swift",),
    "reporting_reminder": ("App/EarningsCalendarViews.swift", "App/ReportingReminderViews.swift",
                           "App/PrivateWatchlistViews.swift", "App/CompanyLatestReport.swift"),
    "reported_earnings_scorecard": ("App/AnalystCoverageViews.swift",),
    "saved_research_search": ("App/SavedResearchSearch.swift",),
    "watchlist_research_sort": ("App/PrivateWatchlistViews.swift", "App/CompanyLatestReport.swift"),
    "account_auth": ("App/AccountModels.swift", "App/AccountAuthClient.swift"),
    "analytics": ("App/KeaConfig.swift", "App/AnalyticsCore.swift", "App/AnalyticsProviders.swift", "App/FeedbackModels.swift"),
}


def main() -> int:
    """Compile and run each native Foundation check in turn with freshly written fixtures; any failure raises."""
    with tempfile.TemporaryDirectory(prefix="research-owner-checks-") as directory:
        temporary = Path(directory)
        fixtures = temporary / "fixtures"
        executable = temporary / "check"
        checks = (*CHECKS, *FEATURE_SOURCES)
        for name in checks:
            subprocess.run(
                ["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES, *FEATURE_SOURCES.get(name, ()),
                 f"tests/native/{name}_check.swift", "-o", str(executable)],
                cwd=ROOT, check=True, timeout=240,
            )
            # Regenerate the time-sensitive fixtures after compiling each check.
            subprocess.run(
                [sys.executable, "-m", "tests.native.write_owner_fixtures", str(fixtures)],
                cwd=ROOT, check=True, timeout=30,
            )
            subprocess.run([str(executable), str(fixtures)], cwd=ROOT, check=True, timeout=60)
            executable.unlink()
    print("Private-owner Foundation checks passed with no source, model or network calls.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
