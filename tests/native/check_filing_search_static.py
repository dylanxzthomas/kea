"""Static guarantees for Company → Sources → Browse all filings search (CLAUDE-74).

The search logic itself is covered by company_filing_browser_check.swift; this confirms the SwiftUI
wiring keeps the query when a filing's source sheet is opened and dismissed, and fetches nothing new.
"""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]


def main():
    source = (ROOT / "App/CompanyFilingBrowser.swift").read_text()
    view = source[source.index("struct CompanyFilingBrowserView"):]
    # The query is the browser's own state, so presenting a filing over it (a full-screen sheet) can't reset it.
    assert "@State private var query = \"\"" in view
    assert view.count("query = \"\"") == 2, "only its declaration and Clear search set the query"
    assert "Button(\"Clear search\") { query = \"\" }" in view
    # Changing company or private session resets the list and filters, not the typed query.
    task = view[view.index(".task(id: key)"):]
    task = task[:task.index("}") + 1]
    assert "query" not in task
    # Rows open originals in a sheet (CompactSECFilingLink), never by navigating away from the list.
    row = view[view.index("private func row("):view.index("private func caption(")]
    assert row.count("CompactSECFilingLink(") == 2 and "NavigationLink" not in row
    # Search filters only the retained index; no new store reads are triggered by typing.
    assert ".onChange(of: query" not in view and "task(id: query" not in view
    assert "index.search(query, category: category, form: form, order: order)" in view
    print("Filing search static checks passed: query kept across source sheets, cleared only on request, no reads on typing.")


if __name__ == "__main__":
    sys.exit(main())
