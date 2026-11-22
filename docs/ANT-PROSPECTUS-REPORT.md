# Anthropic final prospectus revenue

`acquire_ant_annual_revenue` takes an issuer-verified SEC `SubmissionsSnapshot`, exact ANT `filing_id` and configured `DocumentClient`. It validates a final Form 424B4 and reads only the exact primary HTML document from the existing SEC metadata. `extract_ant_annual_revenue` validates the same previously acquired response and original retrieval timestamp for offline replay.

The extractor checks the final prospectus cover, reporting currency, and the two independent annual U.S. GAAP audit scopes before the consolidated operations table. It resolves the FY2025 and FY2024 revenue cells through the visible year and period column spans. The adjacent September interim columns have to be identified as unaudited. Missing or conflicting source identity, audit scope, dates, scale or table geometry fail with `ANTProspectusError`.

The result retains the original USD millions and exact whole-USD equivalents at that reported precision, the two full calendar-year periods, and a Decimal year-over-year calculation. It also retains the canonical filing identity, source URL, dates and body SHA-256. No full filing, table, quote, disclosure text or prior research record is stored.

The source-only proof used the exact verified November 19, 2026 primary. The transfer was 14,400,537 bytes under the existing 16 MB limit and took 27.3 seconds cold. Allow for that latency before attaching this calculation to a short-lived client request. [SEC filing index](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/0001628280-26-074944-index.html) · [Final prospectus](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm)
