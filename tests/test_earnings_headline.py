from dataclasses import replace
from datetime import date
from decimal import Decimal
from hashlib import sha256
import json
import os
from pathlib import Path
import unittest

from backend.documents import FetchResponse
from backend.earnings_headline import (
    _calendar_peer_headline, _microsoft_headline, _palantir_headline, _rocket_lab_headline, _zscaler_historical_headline,
    earnings_figures, extract_earnings_headline, verified_broadcom_guidance,
    verified_cash_distribution, verified_operating_income, verified_outlook,
)
from backend.planned_source_acquisition import _unique_exhibit
from backend.source_documents import ExhibitSelection, FilingIdentity, IndexedDocument, _stamp, bind_exhibit


_APPLE = "0000320193"
_ALPHABET = "0001652044"
_NVIDIA = "0001045810"
_AMD = "0000002488"
_BROADCOM = "0001730168"
_ACQUIRED = "2026-11-22T18:37:24Z"
_INDEX_ACQUIRED = "2026-11-22T18:37:21Z"
_APPLE_UNIT = "(In millions, except number of shares, which are reflected in thousands, and per-share amounts)"
_ALPHABET_UNIT = "(In millions, except per share amounts, unaudited)"
_PUBLIC_CAPTURES = os.environ.get("KEA_EARNINGS_PUBLIC_CAPTURE_DIR")
_NVIDIA_CAPTURES = os.environ.get("KEA_NVIDIA_PUBLIC_CAPTURE_DIR")
_OUTLOOK = ("<p>Outlook</p><p>NVIDIA’s outlook for the fourth quarter of fiscal 2027, "
            "which includes an additional week, is as follows:</p>"
            "<p>•Revenue is expected to be $120.0 billion, plus or minus 2%.</p>"
            "<p>•GAAP and non-GAAP gross margins are expected to be between 70.0% and 72.0%.</p>"
            "<p>Highlights</p>")
_DISTRIBUTION = ("<p>NVIDIA will pay its next quarterly cash dividend of $0.12 per share on December 21, 2026, "
                 "to all shareholders of record on December 3, 2026.</p>")


def _source(cik=_APPLE, *, form="8-K", published_at="2026-10-29T20:30:00Z"):
    filing = FilingIdentity(cik, cik + "-26-000001", form, "primary.htm", published_at)
    selected = ExhibitSelection("filing-exhibit.htm", 2)
    return IndexedDocument(filing, selected, filing.document_url(selected.filename), filing.index_url,
                           "a" * 64, _INDEX_ACQUIRED, 999)


def _row(*cells, width=24):
    parts = []
    offset = 0
    for start, end, text in cells:
        if offset < start:
            parts.append(f'<td colspan="{start - offset}"></td>')
        parts.append(f'<td colspan="{end - start}">{text}</td>')
        offset = end
    if offset < width:
        parts.append(f'<td colspan="{width - offset}"></td>')
    return "<tr>" + "".join(parts) + "</tr>"


def _amount_row(label, values, *, dollars, first_column=3, width=24, label_start=0, label_end=None):
    cells = [(label_start, first_column if label_end is None else label_end, label)]
    for column, amount in zip(range(first_column, width, 6), values):
        if dollars:
            cells.append((column, column + 1, "$"))
        cells.append((column + int(dollars), column + 2, amount))
    return _row(*cells, width=width)


def _apple_statement(unit=_APPLE_UNIT):
    rows = (
        _row(),
        _row((3, 12, "Three Months Ended"), (15, 24, "Twelve Months Ended")),
        _row((3, 6, "September 26,<br>2026"), (9, 12, "September 27,<br>2025"),
             (15, 18, "September 26,<br>2026"), (21, 24, "September 27,<br>2025")),
        _row((0, 3, "Net sales:")),
        _amount_row("Products", ("9,000", "7,800", "34,000", "33,000"), dollars=True),
        _amount_row("Services", ("3,000", "2,200", "12,000", "9,000"), dollars=False),
        _amount_row("Total net sales (1)", ("12,000", "10,000", "46,000", "42,000"), dollars=False),
    )
    return ("<div>Apple Inc.</div><div>CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS (Unaudited)</div>"
            f"<div>{unit}</div><table>{''.join(rows)}</table>")


def _alphabet_statement(unit=_ALPHABET_UNIT):
    rows = (
        _row(),
        _row((3, 12, "Quarter Ended September 30,"), (15, 24, "Year To Date September 30,")),
        _row((3, 6, "2025"), (9, 12, "2026"), (15, 18, "2025"), (21, 24, "2026")),
        _amount_row("Revenues", ("10,000", "12,000", "42,000", "46,000"), dollars=True),
    )
    return ("<div>Alphabet Inc.</div><div>CONSOLIDATED STATEMENTS OF INCOME</div>"
            f"<div>{unit}</div><table>{''.join(rows)}</table>")


def _nvidia_statement(*, current="12,000", gross="9,000", dates_on_one_row=False):
    if dates_on_one_row:
        dates = (_row((9, 12, "October 25, 2026"), (15, 18, "October 26, 2025"),
                      (21, 24, "October 25, 2026"), (27, 30, "October 26, 2025"), width=30),)
    else:
        dates = (
            _row((9, 12, "October 25,"), (15, 18, "October 26,"),
                 (21, 24, "October 25,"), (27, 30, "October 26,"), width=30),
            _row((9, 12, "2026"), (15, 18, "2025"), (21, 24, "2026"), (27, 30, "2025"), width=30),
        )
    rows = (
        _row((9, 18, "Three Months Ended"), (21, 30, "Nine Months Ended"), width=30),
        *dates,
        _amount_row("Revenue", (current, "10,000", "46,000", "42,000"), dollars=True, first_column=9, width=30),
        _amount_row("Cost of revenue", ("3,000", "2,000", "12,000", "9,000"), dollars=False, first_column=9, width=30),
        _amount_row("Gross profit", (gross, "8,000", "34,000", "33,000"), dollars=False, first_column=9, width=30),
    )
    return ("<div>NVIDIA CORPORATION</div><div>CONDENSED CONSOLIDATED STATEMENTS OF INCOME</div>"
            f"<div>(In millions, except per share data)</div><div>(Unaudited)</div><table>{''.join(rows)}</table>")


def _peer_statement(*, amd):
    heading = "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS"
    if amd:
        issuer = "ADVANCED MICRO DEVICES, INC."
        units = "(Millions except per share amounts and percentages) (Unaudited)"
        label, cumulative = "Three Months Ended", "Nine Months Ended"
        ends = ("September 26,2026", "June 27,2026", "September 27,2025")
    else:
        issuer = "BROADCOM INC."
        heading += " — UNAUDITED"
        units = "(IN MILLIONS, EXCEPT PER SHARE DATA)"
        label, cumulative = "Fiscal Quarter Ended", "Three Fiscal Quarters Ended"
        ends = ("August 2,2026", "May 3,2026", "August 3,2025")

    def row(name):
        return _row((0, 3, name), width=33)

    def amounts(name, values, *, dollars=False):
        return _amount_row(name, values, dollars=dollars, first_column=6, width=33, label_end=3)

    revenue = ("13,000", "11,000", "9,000", "35,000", "27,000")
    cost = ("6,000", "5,000", "4,000", "15,000", "12,000")
    gross = ("7,000", "6,000", "5,000", "20,000", "15,000")
    net = ("2,428", "2,297", "1,243", "6,108", "2,824")
    shares = ("1,661", "1,659", "1,641", "1,657", "1,632")
    rows = [
        _row((6, 21, label), (24, 33, cumulative), width=33),
        _row(*((start, start + 3, value) for start, value in zip(range(6, 33, 6), (*ends, ends[0], ends[2]))), width=33),
        amounts("Net revenue", revenue, dollars=True),
    ]
    if amd:
        rows += [row("Cost of sales"), row("Amortization of acquisition-related intangibles"),
                 amounts("Total cost of sales", cost), amounts("Gross profit", gross),
                 amounts("Income from continuing operations, net of tax", ("2,428", "2,305", "1,172", "6,105", "2,649")),
                 amounts("Income (loss) from discontinued operations, net of tax", ("—", "(8)", "71", "3", "175")),
                 amounts("Net income", net, dollars=True), row("Earnings per share:"),
                 row("Basic earnings from continuing operations"), row("Basic earnings from discontinued operations"),
                 amounts("Basic earnings per share", ("1.48", "1.40", "0.76", "3.74", "1.74"), dollars=True),
                 amounts("Diluted earnings from continuing operations", ("1.46", "1.39", "0.71", "3.69", "1.62"), dollars=True),
                 amounts("Diluted earnings from discontinued operations", ("—", "(0.01)", "0.04", "—", "0.11"), dollars=True),
                 amounts("Diluted earnings per share", ("1.46", "1.38", "0.75", "3.69", "1.73"), dollars=True),
                 row("Shares used in per share calculation")]
    else:
        rows += [row("Cost of revenue:"), row("Cost of revenue"), row("Amortization"), row("Restructuring charges"),
                 amounts("Total cost of revenue", cost), amounts("Gross margin", gross),
                 amounts("Net income", net, dollars=True), row("Net income per share:"),
                 amounts("Basic", ("1.48", "1.40", "0.76", "3.74", "1.74"), dollars=True),
                 amounts("Diluted", ("1.46", "1.38", "0.76", "3.69", "1.73"), dollars=True),
                 row("Weighted-average shares used in per share calculations:")]
    rows += [amounts("Basic", shares), amounts("Diluted", shares)]
    return f"<div>{issuer}</div><div>{heading}</div><div>{units}</div><table>{''.join(rows)}</table>"


def _response(source, statement):
    header = f"<DOCUMENT>\n<TYPE>EX-99.1\n<SEQUENCE>{source.selection.sequence}\n<FILENAME>{source.selection.filename}"
    body = (header + "\n<DESCRIPTION>EX-99.1\n<TEXT>\n<html><body>" + statement
            + "</body></html>\n</TEXT>\n</DOCUMENT>\n").encode("utf-8")
    return FetchResponse(200, body, source.source_url)


class EarningsHeadlineTests(unittest.TestCase):
    def test_crowdstrike_quarter_only_and_year_end_headers_preserve_standalone_figures(self):
        # July and October use cumulative columns, but April prints only two standalone quarters.
        for day, totals in (("April 30,", ""), ("January 31,", "Year Ended January 31,")):
            with self.subTest(day=day):
                width = 24 if totals else 12
                groups = [(3, 12, f"Three Months Ended {day}")]
                years = [(3, 6, "2026"), (9, 12, "2025")]
                if totals:
                    groups.append((15, 24, totals))
                    years.extend(((15, 18, "2026"), (21, 24, "2025")))

                def amounts(label, quarter, earlier, *, dollars=False):
                    numbers = (quarter, earlier)
                    if totals:
                        numbers += tuple(4 * value for value in numbers)
                    return _amount_row(label, tuple(f"{value:,}" for value in numbers), dollars=dollars, width=width)

                rows = [
                    _row(*groups, width=width), _row(*years, width=width), _row((0, 3, "Revenue"), width=width),
                    amounts("Subscription", 1_200_000, 900_000, dollars=True),
                    amounts("Professional services", 200_000, 100_000),
                    amounts("Total revenue", 1_400_000, 1_000_000),
                    _row((0, 3, "Cost of revenue"), width=width),
                    amounts("Subscription", 320_000, 250_000), amounts("Professional services", 80_000, 50_000),
                    amounts("Total cost of revenue", 400_000, 300_000), amounts("Gross profit", 1_000_000, 700_000),
                ]
                rows.extend(_row((0, 3, "Additional line"), width=width) for _ in range(20))
                html = ("<p>CROWDSTRIKE HOLDINGS, INC.</p><p>Condensed Consolidated Statements of Operations</p>"
                        "<p>(in thousands, except per share amounts)</p><p>(Unaudited)</p><table>"
                        + "".join(rows) + "</table>")
                published = "2026-03-03" if totals else "2026-06-03"
                active = _source("0001535527", published_at=published)
                report = extract_earnings_headline(active, _response(active, html), retrieved_at=_ACQUIRED)
                self.assertIsNotNone(report)
                self.assertEqual((report.current.amount, report.prior.amount), (Decimal(1400), Decimal(1000)))
                incorrect = html.replace("1,400,000", "1,400,001", 1)
                self.assertIsNone(extract_earnings_headline(active, _response(active, incorrect), retrieved_at=_ACQUIRED))

    def test_palantir_wraps_rows_and_keeps_cumulative_periods_out_of_earnings(self):
        visible = "\n".join((
            "Palantir Technologies Inc.", "Condensed Consolidated Statements of Operations",
            "(in thousands, except per share amounts)", "(unaudited)",
            "Three Months Ended", "September 30,\tNine Months Ended", "September 30,", "2026\t2025\t2026\t2025",
            "Revenue\t$\t2,313,411\t$\t1,181,092\t$\t5,881,458\t$\t3,068,644",
            "Cost of revenue (1)", "383,286\t207,307\t895,954\t573,211",
            "Gross profit\t1,930,125\t973,785\t4,985,504\t2,495,433",
            "Net income attributable to common stockholders", "$\t1,128,012\t$\t475,599\t$\t3,060,429\t$\t1,016,357",
            "Earnings per share attributable to common stockholders, diluted\t$\t0.44\t$\t0.18\t$\t1.19\t$\t0.40",
            "Weighted-average shares of common stock outstanding used in computing earnings per share attributable to common stockholders, diluted"
            "\t2,573,926\t2,571,057\t2,571,225\t2,562,367", "Palantir Technologies Inc.",
        ))
        _, current, prior, currency, eps = _palantir_headline(visible)
        self.assertEqual((current.period_end, current.amount, prior.amount),
                         (date(2026, 9, 30), Decimal("2313.411"), Decimal("1181.092")))
        self.assertEqual((eps.current.amount, eps.prior.amount), (Decimal("0.44"), Decimal("0.18")))
        self.assertIsNone(currency)
        for broken in (visible.replace("Nine Months", "Six Months"), visible.replace("4,985,504", "4,985,505")):
            with self.assertRaises(ValueError):
                _palantir_headline(broken)
        self.assertIsNone(_palantir_headline(visible.replace("0.44", "0.45"))[-1])

    def test_rocket_lab_cross_checks_quarterly_revenue_margin_and_diluted_loss(self):
        visible = "\n".join((
            "ROCKET LAB CORPORATION AND SUBSIDIARIES", "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS",
            "FOR THE THREE AND NINE MONTHS ENDED SEPTEMBER 30, 2026 AND 2025",
            "(unaudited; in thousands, except share and per share data)",
            "Three Months Ended September 30,\tNine Months Ended September 30,",
            "2026\t2025\t2026\t2025", "Revenues:",
            "Product revenues\t$\t120,000\t$\t90,000\t$\t370,000\t$\t260,000",
            "Service revenues\t70,000\t40,000\t200,000\t110,000",
            "Total revenues\t190,000\t130,000\t570,000\t370,000",
            "Cost of revenues:", "Total cost of revenues\t100,000\t70,000\t300,000\t220,000",
            "Gross profit\t90,000\t60,000\t270,000\t150,000",
            "Net loss\t$\t(60,000)\t$\t(15,000)\t$\t(170,000)\t$\t(50,000)",
            "Net loss per share attributable to Rocket Lab Corporation:",
            "Basic and diluted\t$\t(0.12)\t$\t(0.03)\t$\t(0.34)\t$\t(0.10)",
            "Weighted-average common shares outstanding:",
            "Basic and diluted\t500,000,000\t500,000,000\t500,000,000\t500,000,000",
            "ROCKET LAB CORPORATION AND SUBSIDIARIES",
        ))
        _, current, prior, currency, eps = _rocket_lab_headline(visible)
        self.assertEqual((current.period_end, prior.period_end), (date(2026, 9, 30), date(2025, 9, 30)))
        self.assertEqual((current.amount, prior.amount, current.gross_profit), (190, 130, 90))
        self.assertEqual((eps.current.amount, eps.prior.amount), (Decimal("-0.12"), Decimal("-0.03")))
        self.assertIsNone(currency)
        for broken in (visible.replace("Nine Months Ended September", "Six Months Ended September"),
                       visible.replace("200,000", "210,000"), visible.replace("150,000", "151,000")):
            with self.assertRaises(ValueError):
                _rocket_lab_headline(broken)
        self.assertIsNone(_rocket_lab_headline(visible.replace("(0.12)", "(0.13)"))[-1])

    def test_microsoft_reads_quarter_columns_before_the_fiscal_year_and_checks_the_figures(self):
        cells = [
            "MICROSOFT CORPORATION", "INCOME STATEMENTS", "(In millions, except per share amounts) (Unaudited)",
            "Three Months Ended", "June 30,", "Twelve Months Ended", "June 30,", "2026", "2025", "2026", "2025",
            "Revenue:", "Product", "$17,234", "$17,136", "$64,696", "$63,946",
            "Service and other", "72,773", "59,305", "267,143", "217,778",
            "Total revenue", "90,007", "76,441", "331,839", "281,724",
            "Cost of revenue:", "Total cost of revenue", "30,000", "20,000", "110,000", "90,000",
            "Gross margin", "60,007", "56,441", "221,839", "191,724",
            "Net income", "$35,800", "$27,200", "$133,781", "$101,010",
            "Earnings per share:", "Diluted", "$4.81", "$3.65", "$17.95", "$13.64",
            "Weighted average shares outstanding:", "Diluted", "7,443", "7,461", "7,453", "7,465",
            "COMPREHENSIVE INCOME STATEMENTS",
        ]
        captured = _source("0000789019", published_at="2026-07-29T20:04:53Z")
        release = extract_earnings_headline(captured, _response(captured, "".join(f"<p>{line}</p>" for line in cells)),
                                           retrieved_at=_ACQUIRED)
        self.assertIsNotNone(release)
        self.assertEqual((release.current.period_end, release.current.amount, release.prior.amount),
                         (date(2026, 6, 30), Decimal("90007"), Decimal("76441")))
        self.assertEqual((release.diluted_eps.current.amount, release.diluted_eps.prior.amount), (Decimal("4.81"), Decimal("3.65")))
        self.assertIsNone(release.currency)
        visible = "\n".join(cells)
        for broken in (visible.replace("Twelve Months Ended", "Six Months Ended"),
                       visible.replace("331,839", "331,838"), visible.replace("56,441", "56,440")):
            with self.assertRaises(ValueError):
                _microsoft_headline(broken)
        self.assertIsNone(_microsoft_headline(visible.replace("$4.81", "$4.89"))[-1])

    def test_zscaler_historical_statement_pairs_quarters_and_rejects_cumulative_substitution(self):
        statement = "\n".join((
            "ZSCALER, INC.", "Condensed Consolidated Statements of Operations",
            "(in thousands, except per share amounts)", "(unaudited)",
            "Three Months Ended\tYear Ended", "July 31,\tJuly 31,", "2026\t2025\t2026\t2025",
            "Revenue\t$\t800,000\t$\t650,000\t$\t3,100,000\t$\t2,400,000",
            "Cost of revenue (1) (2) (3)", "200,000\t150,000\t700,000\t600,000",
            "Gross profit\t600,000\t500,000\t2,400,000\t1,800,000",
            "Net loss\t$\t(10,000)\t$\t(20,000)\t$\t(40,000)\t$\t(80,000)",
            "Net loss per share, basic and diluted\t$\t(0.10)\t$\t(0.20)\t$\t(0.40)\t$\t(0.80)",
            "Weighted-average shares used in computing net loss per share, basic and diluted\t100,000\t100,000\t100,000\t100,000",
            "ZSCALER, INC.",
        ))
        _, current, prior, currency, eps = _zscaler_historical_headline(statement)
        self.assertEqual((current.period_end, current.amount, prior.amount, currency), (date(2026, 7, 31), 800, 650, "USD"))
        self.assertEqual(eps.current.amount, Decimal("-0.10"))
        with self.assertRaises(ValueError):
            _zscaler_historical_headline(statement.replace("Three Months Ended\tYear Ended", "Year Ended\tThree Months Ended"))
        with self.assertRaises(ValueError):
            _zscaler_historical_headline(statement.replace("600,000\t500,000", "610,000\t500,000", 1))

    def test_calendar_peers_use_quarter_columns_and_confirm_gaap_eps(self):
        def row(*fields):
            return "\t".join(fields)

        arista = "\n".join((
            "ARISTA NETWORKS, INC.", "Condensed Consolidated Income Statements",
            "(Unaudited, in millions, except per share amounts)",
            row("Three Months Ended September 30,", "Nine Months Ended September 30,"),
            row("2026", "2025", "2026", "2025"),
            row("Total revenue", "1,000.0", "800.0", "2,500.0", "2,000.0"),
            row("Total cost of revenue", "700.0", "500.0", "1,500.0", "1,000.0"),
            row("Gross profit", "300.0", "300.0", "1,000.0", "1,000.0"),
            row("Net income", "$", "120.0", "$", "100.0", "$", "300.0", "$", "200.0"),
            "Net income per share:", row("Diluted", "$", "1.20", "$", "1.00", "$", "3.00", "$", "2.00"),
            "Weighted-average shares used in computing net income per share:",
            row("Diluted", "100.0", "100.0", "100.0", "100.0"), "ARISTA NETWORKS, INC.",
        ))
        celestica = (arista.replace("ARISTA NETWORKS, INC.", "CELESTICA INC.")
                     .replace("Condensed Consolidated Income Statements", "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS")
                     .replace("(Unaudited, in millions, except per share amounts)",
                              "(in millions of U.S. dollars, except per share amounts)\n(unaudited)")
                     .replace(row("Three Months Ended September 30,", "Nine Months Ended September 30,"),
                              row("Three months ended", "Nine months ended") + "\n" + row("September 30", "September 30"))
                     .replace(row("Total revenue", "1,000.0", "800.0", "2,500.0", "2,000.0"),
                              row("Revenue", "$", "1,000.0", "$", "800.0", "$", "2,500.0", "$", "2,000.0"))
                     .replace("Total cost of revenue", "Cost of sales").replace("Net income\t", "Net earnings\t")
                     .replace("Net income per share:", "Earnings per share:")
                     .replace("Weighted-average shares used in computing net income per share:",
                              "Weighted-average shares used in computing per share amounts (in millions):"))
        for original, is_arista in ((arista, True), (celestica, False)):
            _, current, prior, currency, eps = _calendar_peer_headline(original, arista=is_arista)
            self.assertEqual((current.period_end, prior.period_end, current.amount, prior.amount, currency),
                             (date(2026, 9, 30), date(2025, 9, 30), Decimal(1000), Decimal(800), "USD"))
            self.assertEqual((eps.current.amount, eps.prior.amount), (Decimal("1.20"), Decimal("1.00")))
            bad_eps = original.replace("$\t1.20", "$\t1.50")
            self.assertIsNone(_calendar_peer_headline(bad_eps, arista=is_arista)[-1])
            for invalid in (original.replace(row("2026", "2025", "2026", "2025"), row("2026", "2025", "2024", "2023")),
                            original.replace("300.0\t300.0", "300.0\t301.0")):
                with self.subTest(arista=is_arista), self.assertRaises(ValueError):
                    _calendar_peer_headline(invalid, arista=is_arista)
    def test_astera_labs_matches_the_year_ago_quarter_without_importing_annual_eps(self):
        source = _source("0001736297", published_at="2026-02-10")

        def row(*cells):
            return "<tr>" + "".join(f"<td>{cell}</td>" for cell in cells) + "</tr>"

        def dollar_row(label, *amounts):
            return row(label, *(cell for amount in amounts for cell in ("$", amount)))

        table = "".join((
            row("Three Months Ended", "Years Ended"),
            row("December 31,<br>2025", "September 30,<br>2025", "December 31,<br>2024",
                "December 31,<br>2025", "December 31,<br>2024"),
            dollar_row("Revenue", "270,583", "230,575", "141,096", "852,525", "396,290"),
            row("Cost of revenue", "66,108", "54,763", "36,648", "207,264", "93,591"),
            row("Gross profit", "204,475", "175,812", "104,448", "645,261", "302,699"),
            dollar_row("Net income (loss)", "44,982", "91,114", "24,713", "219,134", "(83,421)"),
            row("Net income (loss) per share attributable to common stockholders:"),
            dollar_row("Diluted", "0.25", "0.50", "0.14", "1.22", "(0.64)"),
            row("Weighted-average shares used in calculating net income (loss) per share attributable to common stockholders:"),
            row("Diluted", "181,181", "180,631", "177,559", "179,551", "131,262"),
        ))
        statement = ("<p>ASTERA LABS, INC.</p><p>CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS (Unaudited)</p>"
                     f"<p>(In thousands, except per share amounts)</p><table>{table}</table><p>ASTERA LABS, INC.</p>")

        def read(html):
            return extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)

        report = read(statement)
        self.assertEqual((report.current.amount, report.prior.amount), (Decimal("270.583"), Decimal("141.096")))
        self.assertEqual((report.diluted_eps.current.amount, report.diluted_eps.prior.amount), (Decimal("0.25"), Decimal("0.14")))
        self.assertIsNone(read(statement.replace("Years Ended", "Nine Months Ended").replace("302,699", "302,698")))
        self.assertIsNone(read(statement.replace("0.25", "0.75")).diluted_eps)

    def test_applied_materials_reads_the_quarter_and_does_not_take_adjusted_eps(self):
        source = _source("0000006951", published_at="2026-11-12")

        def row(*cells):
            return "<tr>" + "".join(f"<td>{cell}</td>" for cell in cells) + "</tr>"

        statement = ("<p>APPLIED MATERIALS, INC.</p><p>UNAUDITED CONSOLIDATED CONDENSED STATEMENTS OF OPERATIONS</p>"
                     "<table>" + "".join((
            row("Three Months Ended", "Twelve Months Ended"),
            row("(In millions, except per share amounts)", "October 25,<br>2026", "October 26,<br>2025",
                "October 25,<br>2026", "October 26,<br>2025"),
            row("Revenue", "$", "10,409", "$", "6,800", "$", "34,446", "$", "28,368"),
            row("Cost of products sold", "5,158", "3,535", "17,227", "14,560"),
            row("Gross profit", "5,251", "3,265", "17,219", "13,808"),
            row("Net income", "$", "2,718", "$", "1,897", "$", "10,088", "$", "6,998"),
            row("Earnings per share:"), row("Diluted", "$", "3.40", "$", "2.38", "$", "12.62", "$", "8.66"),
            row("Weighted average number of shares:"), row("Diluted", "798", "798", "799", "808"),
        )) + "</table><p>APPLIED MATERIALS, INC.</p>")

        def read(html):
            return extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)

        report = read(statement)
        self.assertEqual((report.current.amount, report.prior.amount), (Decimal(10409), Decimal(6800)))
        self.assertEqual((report.diluted_eps.current.amount, report.diluted_eps.prior.amount), (Decimal("3.40"), Decimal("2.38")))
        self.assertIsNone(read(statement.replace("17,219", "17,220")))
        self.assertIsNone(read(statement.replace("3.40", "4.16")).diluted_eps)

    def test_lam_earnings_uses_year_ago_quarter_and_gaap_diluted_eps(self):
        source = _source("0000707549", published_at="2026-07-29")

        def row(*cells):
            return "<tr>" + "".join(f"<td>{cell}</td>" for cell in cells) + "</tr>"

        def values(label, *amounts, dollars=False):
            cells = tuple(cell for value in amounts for cell in (("$", value) if dollars else (value,)))
            return row(label, *cells)

        table = "".join((
            row("Three Months Ended", "Twelve Months Ended"),
            row("June 28,<br>2026", "March 29,<br>2026", "June 29,<br>2025", "June 28,<br>2026", "June 29,<br>2025"),
            values("Revenue", "6,722,238", "5,841,488", "5,171,393", "23,232,690", "18,435,591", dollars=True),
            values("Cost of goods sold", "3,243,498", "2,930,961", "2,581,684", "11,507,382", "9,456,532"),
            values("Gross margin", "3,478,740", "2,910,527", "2,589,709", "11,725,308", "8,979,059"),
            values("Net income", "2,277,282", "1,825,460", "1,720,088", "7,265,396", "5,358,217", dollars=True),
            row("Net income per share:"), values("Diluted", "1.81", "1.45", "1.35", "5.76", "4.15", dollars=True),
            row("Number of shares used in per share calculations:"),
            values("Diluted", "1,256,032", "1,257,325", "1,276,933", "1,261,102", "1,290,142"),
        ))
        original = ("<p>LAM RESEARCH CORPORATION</p><p>CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS</p>"
                    "<p>(in thousands, except per share data and percentages)</p>"
                    f"<table>{table}</table><p>LAM RESEARCH CORPORATION</p>")

        def read(html):
            return extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)

        report = read(original)
        self.assertEqual((report.current.amount, report.prior.amount), (Decimal("6722.238"), Decimal("5171.393")))
        self.assertEqual((report.diluted_eps.current.amount, report.diluted_eps.prior.amount), (Decimal("1.81"), Decimal("1.35")))
        self.assertIsNone(read(original.replace("June 29,<br>2025", "June 28,<br>2025", 1)))
        self.assertIsNone(read(original.replace("6,722,238", "6,722,239")))
        self.assertIsNone(read(original.replace(">1.81<", ">1.98<")).diluted_eps)

        costs = values("Cost of goods sold", "3,243,498", "2,930,961", "2,581,684", "11,507,382", "9,456,532")
        restructuring = values("Restructuring charges, net - cost of goods sold", "—", "—", "5,000", "—", "25,000")
        total_costs = values("Total cost of goods sold", "3,243,498", "2,930,961", "2,581,684", "11,507,382", "9,456,532")
        older = original.replace(
            costs, values("Cost of goods sold", "3,243,498", "2,930,961", "2,576,684", "11,507,382", "9,431,532")
            + restructuring + total_costs,
        )
        historical = read(older)
        self.assertEqual((historical.current.amount, historical.prior.amount), (report.current.amount, report.prior.amount))
        self.assertEqual(historical.diluted_eps, report.diluted_eps)
        self.assertIsNone(read(older.replace("25,000", "24,999")))
        self.assertIsNone(read(older.replace(restructuring, "")))

        eps_heading = row("Net income per share:")
        share_heading = row("Number of shares used in per share calculations:")
        pre_split = (
            row("Pre-split:") + eps_heading
            + values("Diluted", "18.13", "14.52", "13.47", "57.61", "41.53", dollars=True)
            + share_heading + values("Diluted", "125,603", "125,732", "127,693", "126,110", "129,014")
        )
        transition = older.replace(eps_heading, pre_split + row("Post-split:") + eps_heading)
        self.assertEqual(read(transition).diluted_eps, report.diluted_eps)
        self.assertIsNone(read(transition.replace(row("Post-split:"), "")))
        self.assertIsNone(read(transition.replace(">1.81<", ">1.98<")).diluted_eps)

    def test_hpe_edgar_release_uses_gaap_diluted_numerator_and_year_ago_column(self):
        source = _source("0001645590", published_at="2026-11-20")
        issuer = "HEWLETT PACKARD ENTERPRISE COMPANY AND SUBSIDIARIES"
        heading = ["(Unaudited)", "For the three months ended", "October 31, 2026 July 31, 2026 October 31, 2025",
                   "In millions, except per share amounts"]
        lines = [issuer, "Condensed Consolidated Statements of Earnings", *heading,
                 "Net revenue $ 14,547 $ 12,213 $ 9,679", "Total costs and expenses 12,593 10,820 9,687",
                 "Earnings (loss) from operations 1,954 1,393 (8)",
                 "Net earnings attributable to common stockholders $ 1,788 $ 1,511 $ 146",
                 "Net Earnings Per Share Attributable to Common Stockholders:", "Basic $ 1.34 $ 1.13 $ 0.11", "Diluted 1.26 1.06 0.11",
                 "Weighted-average Shares Used to Compute Net Earnings Per Share:", "Basic 1,335 1,336 1,332", "Diluted 1,445 1,449 1,361",
                 issuer, "Calculation of Diluted Net Earnings Per Share", *heading, "Numerator:",
                 "GAAP net earnings attributable to common stockholders - Basic $ 1,788 $ 1,511 $ 146",
                 "Plus: 7.625% Series C mandatory convertible preferred stock dividends 29 29 —",
                 "GAAP net earnings attributable to HPE - Diluted $ 1,817 $ 1,540 $ 146",
                 "Weighted-average shares used to compute diluted net EPS 1,445 1,449 1,361",
                 "GAAP Net EPS", "Basic $ 1.34 $ 1.13 $ 0.11", "Diluted $ 1.26 $ 1.06 $ 0.11",
                 "Non-GAAP Net EPS", "Diluted $ 1.43 $ 1.11 $ 0.62"]
        original = "".join(f"<p>{line}</p>" for line in lines)
        def read(html):
            return extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)

        proof = read(original)
        self.assertEqual((proof.current.amount, proof.prior.amount), (Decimal(14547), Decimal(9679)))
        self.assertEqual((proof.diluted_eps.current.amount, proof.diluted_eps.prior.amount), (Decimal("1.26"), Decimal("0.11")))
        self.assertIsNone(read(original.replace("14,547", "14,548")))
        self.assertIsNone(read(original.replace("$ 1,817 $ 1,540 $ 146", "$ 1,788 $ 1,540 $ 146")).diluted_eps)
        self.assertIsNone(read(original.replace("Diluted $ 1.26", "Diluted $ 1.43")).diluted_eps)

    def test_analog_devices_excludes_hidden_padding_and_uses_quarterly_gaap(self):
        source = _source("0000006281", published_at="2026-11-20")
        group = _row((3, 12, "Three Months Ended"), (15, 24, "Twelve Months Ended"))
        periods = _row((3, 6, "Oct. 31, 2026"), (9, 12, "Nov. 1, 2025"),
                       (15, 18, "Oct. 31, 2026"), (21, 24, "Nov. 1, 2025"))
        sales = _amount_row("Revenue", ("4,373,420", "3,076,117", "15,179,047", "11,019,707"), dollars=True)
        hidden = '<td colspan="3" style="display:none"></td>'
        sales = sales.replace("</td>", "</td>" + hidden, 1)
        rows = [group, periods, sales,
                _amount_row("Cost of sales", ("1,340,700", "1,134,300", "4,954,009", "4,246,229"), dollars=False),
                _amount_row("Gross margin", ("3,032,720", "1,941,817", "10,225,038", "6,773,478"), dollars=False),
                _amount_row("Net income", ("1,650,159", "787,739", "4,997,425", "2,267,342"), dollars=True),
                _amount_row("Shares used to compute earnings per common share - diluted", ("486,052", "493,242", "489,251", "496,709"), dollars=False),
                _amount_row("Diluted earnings per common share", ("3.40", "1.60", "10.21", "4.56"), dollars=True),
                _amount_row("Adjusted diluted earnings per share", ("4.06", "2.26", "13.05", "7.79"), dollars=True)]
        statement = ("<div>ANALOG DEVICES, INC.</div><div>CONSOLIDATED STATEMENTS OF INCOME</div><div>(Unaudited)</div>"
                     f"<div>(In thousands, except per share amounts)</div><table>{''.join(rows)}</table>")

        def read(html):
            return extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)

        proof = read(statement)
        self.assertEqual((proof.current.amount, proof.prior.amount), (Decimal("4373.42"), Decimal("3076.117")))
        self.assertEqual((proof.diluted_eps.current.amount, proof.diluted_eps.prior.amount), (Decimal("3.40"), Decimal("1.60")))
        self.assertIsNone(read(statement.replace(hidden, hidden.replace("></td>", ">4373</td>"))))
        self.assertIsNone(read(statement.replace("3,032,720", "3,032,721")))
        self.assertIsNone(read(statement.replace("Nov. 1, 2025", "Oct. 31, 2025", 1)))
        self.assertIsNone(read(statement.replace(">3.40</td>", ">4.06</td>")).diluted_eps)

    def test_listed_thousands_convert_to_millions_and_keep_loss_per_share(self):
        source = _source("0001713683", published_at="2026-11-05")

        def values(label, current, prior, *, dollars=False, negative=False):
            cells = [(0, 1, label)]
            for start, value in ((2, current), (6, prior)):
                if dollars:
                    cells.append((start, start + 1, "$"))
                cells.append((start + 1, start + 2, f"({value}" if negative else value))
                if negative:
                    cells.append((start + 2, start + 3, ")"))
            return _row(*cells, width=9)

        rows = [
            _row((2, 8, "Three Months Ended"), width=9),
            _row((2, 8, "October 31,"), width=9),
            _row((2, 4, "2026"), (6, 8, "2025"), width=9),
            values("Revenue", "949,326", "788,112", dollars=True),
            values("Cost of revenue (1) (2) (3)", "217,592", "184,753"),
            values("Gross profit", "731,734", "603,359"),
            *[_row((0, 1, f"Operating line {i}"), width=9) for i in range(11)],
            values("Net loss", "27,435", "11,615", dollars=True, negative=True),
            values("Net loss per share, basic and diluted", "0.17", "0.07", dollars=True, negative=True),
            values("Weighted-average shares used in computing net loss per share, basic and diluted", "163,121", "158,596"),
            *[_row((0, 1, f"Footnote {i}"), width=9) for i in range(11)],
        ]
        statement = ("<div>ZSCALER, INC.</div><div>Condensed Consolidated Statements of Operations</div>"
                     "<div>(in thousands, except per share amounts)</div><div>(unaudited)</div>"
                     f"<table>{''.join(rows)}</table>")

        def checked(html):
            return extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)

        report = checked(statement)
        self.assertIsNotNone(report)
        self.assertEqual((report.current.amount, report.prior.amount), (Decimal("949.326"), Decimal("788.112")))
        self.assertEqual((report.diluted_eps.current.amount, report.diluted_eps.prior.amount),
                         (Decimal("-0.17"), Decimal("-0.07")))
        self.assertIsNone(checked(statement.replace("731,734", "731,735")))
        self.assertIsNone(checked(statement.replace("Three Months Ended", "Nine Months Ended")))
        self.assertIsNone(checked(statement.replace("in thousands", "in millions")))
        self.assertIsNone(checked(statement.replace("per share, basic and diluted", "per share, adjusted")).diluted_eps)

    def test_broadcom_point_guidance_keeps_target_period_and_non_gaap_basis(self):
        source = _source(_BROADCOM, published_at="2026-09-02T20:15:00Z")
        section = ("<p>Fourth Quarter Fiscal Year 2026 Business Outlook</p>"
                   "<p>Based on current business trends and conditions, the outlook for the fourth quarter of fiscal year 2026, "
                   "ending November 1, 2026, is expected to be as follows:</p>"
                   "<p>•Fourth quarter revenue guidance of approximately $21.3 billion;</p>"
                   "<p>•Fourth quarter non-GAAP operating income guidance of approximately 65 percent of projected revenue.</p>"
                   "<p>The guidance provided above is only an estimate.</p>")

        def figures(content):
            return earnings_figures(extract_earnings_headline(source, _response(source, content + _peer_statement(amd=False)), retrieved_at=_ACQUIRED))

        encoded = figures(section)
        guidance = encoded["guidance"]
        self.assertEqual((guidance["target_period_end"], guidance["approximate_revenue_millions"], guidance["non_gaap_operating_margin"]),
                         ("2026-11-01", "21300.0", "65"))
        self.assertEqual(verified_broadcom_guidance("AVGO", source.filing.published_at, encoded["revenue"], guidance, _stamp(_ACQUIRED)), guidance)
        self.assertIsNone(verified_broadcom_guidance("AVGO", source.filing.published_at, encoded["revenue"],
                                                    guidance | {"target_period_end": "2026-12-15"}, _stamp(_ACQUIRED)))
        self.assertIsNone(verified_broadcom_guidance("NVDA", source.filing.published_at, encoded["revenue"], guidance, _stamp(_ACQUIRED)))
        self.assertIsNone(figures(section.replace("non-GAAP operating", "GAAP operating"))["guidance"]["non_gaap_operating_margin"])
        for content in (section * 2, section.replace("November 1", "December 1"), section.replace("approximately $21.3", "roughly $21.3")):
            self.assertNotIn("guidance", figures(content))

    def test_peer_consolidated_statements_bind_year_ago_and_diluted_not_sequential_or_adjusted(self):
        for cik, amd, prior in ((_AMD, True, "0.75"), (_BROADCOM, False, "0.76")):
            with self.subTest(cik=cik):
                source = _source(cik)
                statement = _peer_statement(amd=amd)
                proof = extract_earnings_headline(source, _response(source, statement), retrieved_at=_ACQUIRED)
                self.assertEqual((proof.current.amount, proof.prior.amount, proof.currency),
                                 (Decimal("13000"), Decimal("9000"), "USD"))
                self.assertEqual((proof.diluted_eps.current.amount, proof.diluted_eps.prior.amount),
                                 (Decimal("1.46"), Decimal(prior)))
                contaminated = statement.replace("13,000", "14,000")
                self.assertIsNone(extract_earnings_headline(source, _response(source, contaminated), retrieved_at=_ACQUIRED))
                mislabeled = statement.replace(">Diluted earnings per share<" if amd else ">Diluted<", ">Adjusted<", 1)
                proof = extract_earnings_headline(source, _response(source, mislabeled), retrieved_at=_ACQUIRED)
                self.assertIsNone(proof.diluted_eps)
        amd = _source(_AMD)
        components_disagree = _peer_statement(amd=True).replace(">0.71<", ">0.70<")
        proof = extract_earnings_headline(amd, _response(amd, components_disagree), retrieved_at=_ACQUIRED)
        self.assertIsNone(proof.diluted_eps)

    def test_nvidia_eps_requires_diluted_values_from_the_consolidated_share_rows(self):
        source = _source(_NVIDIA)
        geometry = {"first_column": 9, "width": 30}
        values = ("2.70", "1.30", "7.55", "3.14")
        shares = ("24,186", "24,483", "24,287", "24,542")
        net = ("65,287", "31,910", "183,297", "77,107")
        eps_row = _amount_row("Diluted", values, dollars=True, label_start=3, **geometry)
        extra = "".join((_amount_row("Net income", net, dollars=True, **geometry),
                         _row((0, 9, "Net income per share:"), width=30),
                         _amount_row("Basic", values, dollars=True, label_start=3, **geometry), eps_row,
                         _row((0, 30, "Weighted average shares used in per share computation:"), width=30),
                         _amount_row("Basic", shares, dollars=False, label_start=3, **geometry),
                         _amount_row("Diluted", shares, dollars=False, label_start=3, **geometry)))
        for rows, valid in ((extra, True), (extra.replace(eps_row, ""), False), (extra.replace(eps_row, eps_row * 2), False),
                            (extra.replace("Net income per share:", "Adjusted net income per share:"), False),
                            (extra.replace(eps_row, eps_row.replace("2.70", "7.55")), False),
                            (extra.replace(eps_row, eps_row.replace("2.70", "2.7")), False)):
            with self.subTest(valid=valid, length=len(rows)):
                report = extract_earnings_headline(source, _response(source, _nvidia_statement().replace("</table>", rows + "</table>")),
                                                 retrieved_at=_ACQUIRED)
                self.assertEqual(report.current.amount, 12000)
                if valid:
                    self.assertEqual((report.diluted_eps.current.amount, report.diluted_eps.prior.amount), (Decimal("2.70"), Decimal("1.30")))
                else:
                    self.assertIsNone(report.diluted_eps)

    def test_alphabet_eps_uses_the_standalone_quarters_and_net_income_available_to_common(self):
        source = _source(_ALPHABET)
        shares = ("12,203", "12,368", "12,230", "12,324")
        amounts = ("2.87", "2.12", "7.99", "16.33")
        net = _amount_row("Net income available to common stockholders", ("34,979", "26,170", "97,715", "200,855"), dollars=True)
        eps_row = _amount_row("Diluted net income per common share", amounts, dollars=True)
        text = "".join((net, _amount_row("Basic net income per common share", amounts, dollars=True), eps_row,
                        _amount_row("Number of shares used in basic net income per common share calculation", shares, dollars=False),
                        _amount_row("Number of shares used in diluted net income per common share calculation", shares, dollars=False)))
        for rows, valid in ((text, True), (text.replace("available to common stockholders", "available"), False),
                            (text.replace(eps_row, eps_row.replace("2.12", "16.33")), False), (text.replace(eps_row, ""), False)):
            with self.subTest(valid=valid, length=len(rows)):
                report = extract_earnings_headline(source, _response(source, _alphabet_statement().replace("</table>", rows + "</table>")),
                                                 retrieved_at=_ACQUIRED)
                self.assertEqual(report.current.amount, 12000)
                if valid:
                    self.assertEqual((report.diluted_eps.current.amount, report.diluted_eps.prior.amount), (Decimal("2.12"), Decimal("2.87")))
                else:
                    self.assertIsNone(report.diluted_eps)

    def test_older_alphabet_eps_labels_still_reconcile_to_exact_quarter_income_and_shares(self):
        source = _source(_ALPHABET)
        shares = ("13,097", "12,696", "13,229", "12,761")
        eps = ("1.06", "1.55", "3.50", "4.16")
        for basis in ("net income per share", "earnings per share", "earnings per share of Class A, Class B, and Class C stock"):
            rows = "".join((
                _amount_row("Net income", ("13,910", "19,689", "46,348", "53,108"), dollars=True),
                _amount_row(f"Basic {basis}", ("1.07", "1.56", "3.53", "4.19"), dollars=True),
                _amount_row(f"Diluted {basis}", eps, dollars=True),
                _amount_row("Number of shares used in basic earnings per share calculation", shares, dollars=False),
                _amount_row("Number of shares used in diluted earnings per share calculation", shares, dollars=False),
            ))
            for group, expected in (
                (rows, Decimal("1.55")),
                (rows.replace(">1.55<", ">1.75<"), None),
                (rows.replace("diluted earnings per share calculation", "diluted adjusted earnings per share calculation"), None),
            ):
                with self.subTest(basis=basis, expected=expected):
                    report = extract_earnings_headline(source, _response(source, _alphabet_statement().replace("</table>", group + "</table>")),
                                                     retrieved_at=_ACQUIRED)
                    self.assertIsNotNone(report)
                    self.assertEqual(report.diluted_eps.current.amount if report.diluted_eps else None, expected)

    def test_quarter_amounts_small_numeric_scope_and_exact_binding(self):
        for cik, statement, label, current, prior in (
            (_APPLE, _apple_statement(), "Three Months Ended", date(2026, 9, 26), date(2025, 9, 27)),
            (_ALPHABET, _alphabet_statement(), "Quarter Ended September 30,", date(2026, 9, 30), date(2025, 9, 30)),
            (_NVIDIA, _nvidia_statement(), "Three Months Ended", date(2026, 10, 25), date(2025, 10, 26)),
        ):
            with self.subTest(cik=cik):
                source = _source(cik)
                response = _response(source, statement)
                proof = extract_earnings_headline(source, response, retrieved_at=_ACQUIRED)
                self.assertIsNotNone(proof)
                self.assertEqual(proof.source, source)
                self.assertEqual(proof.retrieved_at, _ACQUIRED)
                self.assertEqual(proof.raw_sha256, sha256(response.body).hexdigest())
                self.assertEqual(proof.quarter_label, label)
                self.assertEqual((proof.current.period_end, proof.current.amount), (current, Decimal("12000")))
                self.assertEqual((proof.prior.period_end, proof.prior.amount), (prior, Decimal("10000")))
                self.assertEqual(proof.scale, 1_000_000)
                self.assertIsNone(proof.diluted_eps)
                if cik == _NVIDIA:
                    self.assertEqual((proof.current.gross_profit, proof.current.cost_of_revenue), (Decimal(9000), Decimal(3000)))
                    self.assertEqual((proof.prior.gross_profit, proof.prior.cost_of_revenue), (Decimal(8000), Decimal(2000)))
                else:
                    self.assertIsNone(proof.current.gross_profit)

                self.assertIsNone(proof.currency, "A dollar symbol alone does not prove USD.")

    def test_apple_gross_profit_reconciles_with_reported_sales_and_costs(self):
        source = _source()
        rows = (
            _row((0, 3, "Cost of sales:")),
            _amount_row("Products", ("6,000", "5,600", "26,000", "24,000"), dollars=False),
            _amount_row("Services", ("1,000", "800", "4,000", "3,200"), dollars=False),
            _amount_row("Total cost of sales", ("7,000", "6,400", "30,000", "27,200"), dollars=False),
            _amount_row("Gross margin", ("5,000", "3,600", "16,000", "14,800"), dollars=False),
        )
        compared = "".join(rows)
        for table, expected_profit in ((compared, Decimal(5000)), (compared.replace("14,800", "14,801"), None)):
            with self.subTest(expected_profit=expected_profit):
                statement = _apple_statement().replace("</table>", table + "</table>")
                proof = extract_earnings_headline(source, _response(source, statement), retrieved_at=_ACQUIRED)
                self.assertEqual(proof.current.amount, Decimal(12000))
                self.assertEqual(proof.prior.amount, Decimal(10000))
                self.assertEqual(proof.current.gross_profit, expected_profit)
                self.assertEqual(proof.prior.gross_profit, Decimal(3600) if expected_profit is not None else None)

    def test_alphabet_income_distinguishes_a_net_expense_and_reconciles_to_pretax(self):
        source = _source(_ALPHABET)
        rows = (
            _amount_row("Income from operations", ("3,000", "4,000", "9,000", "12,000"), dollars=False),
            _amount_row("Other income (expense), net", ("1,000", "(800)", "4,000", "5,000"), dollars=False),
            _amount_row("Income before income taxes", ("4,000", "3,200", "13,000", "17,000"), dollars=False),
        )
        compared = "".join(rows)
        statement = _alphabet_statement().replace("</table>", compared + "</table>")
        receipt = earnings_figures(extract_earnings_headline(source, _response(source, statement), retrieved_at=_ACQUIRED))
        income = receipt["operating_income"]
        self.assertEqual(income["current"]["other_millions"], "-800")
        self.assertEqual(income["prior"]["other_millions"], "1000")
        self.assertIsNotNone(verified_operating_income("GOOG", source.filing.published_at, receipt["revenue"], income,
                                                       _stamp(_ACQUIRED)))
        self.assertIsNone(verified_operating_income("GOOG", source.filing.published_at, receipt["revenue"],
                                                    {**income, "source_sha256": "a" * 64}, _stamp(_ACQUIRED)))
        corrupted = statement.replace("3,200", "3,201")
        parsed = extract_earnings_headline(source, _response(source, corrupted), retrieved_at=_ACQUIRED)
        self.assertEqual(parsed.current.amount, Decimal(12_000))
        self.assertIsNone(parsed.income)

    def test_explicit_currency_requires_the_statement_unit_header(self):
        source = _source()
        unit = _APPLE_UNIT.replace("In millions", "In millions of U.S. dollars")
        explicit = extract_earnings_headline(source, _response(source, _apple_statement(unit)), retrieved_at=_ACQUIRED)
        self.assertEqual(explicit.currency, "USD")
        unrelated_text = "<p>U.S. dollars are used in this press release narrative.</p>" + _apple_statement()
        proof = extract_earnings_headline(source, _response(source, unrelated_text), retrieved_at=_ACQUIRED)
        self.assertIsNone(proof.currency)

    def test_transport_binding_and_exhibit_identity_fail_closed(self):
        source = _source()
        captured = _response(source, _apple_statement())
        wrong_filename = replace(captured, body=captured.body.replace(b"<FILENAME>filing-exhibit.htm", b"<FILENAME>other.htm"))
        wrong_type = replace(captured, body=captured.body.replace(b"<TYPE>EX-99.1", b"<TYPE>EX-99.2"))
        wrong_sequence = replace(captured, body=captured.body.replace(b"<SEQUENCE>2", b"<SEQUENCE>3"))
        double_envelope = replace(captured, body=captured.body + captured.body)
        for response in (
            replace(captured, final_url=source.index_url),
            replace(captured, status=302),
            replace(captured, content_encoding="gzip"),
            replace(captured, body=b"<html/>"),
            wrong_filename, wrong_type, wrong_sequence, double_envelope,
        ):
            with self.subTest(response=repr(response.body[:68])):
                self.assertIsNone(extract_earnings_headline(source, response, retrieved_at=_ACQUIRED))
        self.assertIsNone(extract_earnings_headline(source, captured, retrieved_at="2026-11-22T18:37:20Z"))
        for mismatch in (_source(_ALPHABET), _source(_NVIDIA), _source(form="8-K/A"),
                         _source(published_at="2026-09-23T20:30:00Z")):
            self.assertIsNone(extract_earnings_headline(mismatch, _response(mismatch, _apple_statement()), retrieved_at=_ACQUIRED))

    def test_optional_apple_diluted_eps_requires_its_direct_earnings_row(self):
        source = _source()
        net = _amount_row("Net income", ("2,100", "1,200", "8,900", "6,800"), dollars=True)
        basic = _amount_row("Basic", ("2.11", "1.21", "8.91", "6.81"), dollars=True)
        diluted = _amount_row("Diluted", ("2.10", "1.20", "8.90", "6.80"), dollars=True)
        shares = ("1,000,000",) * 4
        rows = (net, _row((0, 3, "Earnings per share:")), basic, diluted,
                _row((0, 3, "Shares used in computing earnings per share:")),
                _amount_row("Basic", shares, dollars=False), _amount_row("Diluted", shares, dollars=False))
        extra = "".join(rows)
        for variant, valid in ((extra, True), ("", False), (extra.replace(diluted, ""), False),
                               (extra.replace("2.10", "8.90"), False), (extra.replace("2.10", "2.1"), False),
                               (extra.replace("Earnings per share:", "Adjusted earnings per share:"), False),
                               (extra.replace(diluted, diluted + diluted), False),
                               (extra.replace("1,000,000", "100,000"), False)):
            with self.subTest(variant=variant[:100], valid=valid):
                html = _apple_statement().replace("</table>", variant + "</table>")
                proof = extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)
                self.assertIsNotNone(proof)
                self.assertEqual(proof.current.amount, 12000)
                if valid:
                    eps = proof.diluted_eps
                    self.assertEqual((eps.current.amount, eps.prior.amount), (Decimal("2.10"), Decimal("1.20")))
                    self.assertEqual(eps.current.period_end, proof.current.period_end)
                    self.assertEqual(eps.prior.period_end, proof.prior.period_end)
                    self.assertIsNone(eps.currency)
                    self.assertEqual(eps.unit_label, "reported dollars per diluted share")
                else:
                    self.assertIsNone(proof.diluted_eps)

    def test_ambiguous_table_geometry_or_periods_fail_closed(self):
        source = _source(_ALPHABET)
        statement = _alphabet_statement()
        variants = (
            statement.replace("Quarter Ended September 30,", "Nine Months Ended September 30,"),
            statement.replace("Year To Date September 30,", "Year To Date June 30,"),
            statement.replace('colspan="9">Quarter', 'colspan="8">Quarter'),
            statement.replace('colspan="1">12,000', 'colspan="2">12,000'),
            statement.replace('colspan="1">12,000', 'rowspan="2" colspan="1">12,000'),
            statement.replace('colspan="1">12,000', 'colspan="1" style="display:none">12,000'),
            statement.replace("12,000", "12,000.00"),
            statement.replace(">2025<", ">2026<"),
            statement.replace("In millions", "In thousands"),
            statement + statement,
        )
        for index, variant in enumerate(variants):
            with self.subTest(variant=index):
                self.assertIsNone(extract_earnings_headline(source, _response(source, variant), retrieved_at=_ACQUIRED))
        apple = _source()
        bad_total = _apple_statement().replace("12,000", "12,001")
        self.assertIsNone(extract_earnings_headline(apple, _response(apple, bad_total), retrieved_at=_ACQUIRED))

    def test_nvidia_only_uses_the_unique_consolidated_statement(self):
        source = _source(_NVIDIA)
        statement = _nvidia_statement()
        heading = "CONDENSED CONSOLIDATED STATEMENTS OF INCOME"
        reconciliation = _nvidia_statement(current="12,100", gross="9,100").replace(
            heading, "RECONCILIATION OF GAAP TO NON-GAAP FINANCIAL MEASURES")
        outlook = _nvidia_statement(current="13,000", gross="10,000").replace(heading, "OUTLOOK")
        for unrelated in (reconciliation, outlook):
            self.assertIsNone(extract_earnings_headline(source, _response(source, unrelated), retrieved_at=_ACQUIRED))
        whole_exhibit = reconciliation + statement + outlook
        result = extract_earnings_headline(source, _response(source, whole_exhibit), retrieved_at=_ACQUIRED)
        self.assertEqual((result.current.amount, result.prior.amount), (Decimal("12000"), Decimal("10000")))
        self.assertIsNone(extract_earnings_headline(source, _response(source, statement + statement), retrieved_at=_ACQUIRED))

    def test_nvidia_outlook_is_optional_and_bound_to_its_own_original_release(self):
        source = _source(_NVIDIA)
        body = _nvidia_statement() + _OUTLOOK
        parsed = extract_earnings_headline(source, _response(source, body), retrieved_at=_ACQUIRED)
        figures = earnings_figures(parsed)
        outlook = figures["outlook"]
        self.assertEqual((outlook["fiscal_year"], outlook["fiscal_quarter"], outlook["revenue_midpoint_millions"],
                          outlook["revenue_tolerance_percent"], outlook["additional_week"]),
                         (2027, 4, "120000.0", "2", True))
        self.assertEqual((outlook["gross_margin_low"], outlook["gross_margin_high"]), ("70.0", "72.0"))
        self.assertEqual(outlook["source_sha256"], figures["revenue"]["source_sha256"])
        def verify(value):
            return verified_outlook("NVDA", source.filing.published_at, figures["revenue"], value, _stamp(_ACQUIRED))
        self.assertEqual(verify(outlook), outlook)
        for bad in ({"source_sha256": "invalid"}, {"reported_period_end": "2026-10-24"},
                    {"revenue_tolerance_percent": "900"}, {"fiscal_quarter": 5},
                    {"gross_margin_high": None}, {"currency": "CAD"}):
            self.assertIsNone(verify(outlook | bad))
        for raw in (body + _OUTLOOK, body.replace("Highlights", "No boundary"),
                    body.replace("2%", "50%"), body.replace("2027, which", "2030, which")):
            item = extract_earnings_headline(source, _response(source, raw), retrieved_at=_ACQUIRED)
            self.assertIsNotNone(item)
            self.assertIsNone(item.outlook)

    def test_nvidia_outlook_can_bind_reported_fiscal_title_and_basis_point_range(self):
        source = _source(_NVIDIA)
        title = "<p>NVIDIA Announces Financial Results for Third Quarter Fiscal 2027</p>"
        outlook_text = _OUTLOOK.replace("between 70.0% and 72.0%", "74.0%, plus or minus 50 basis points")
        body = title + _nvidia_statement() + outlook_text
        item = extract_earnings_headline(source, _response(source, body), retrieved_at=_ACQUIRED)
        enc = earnings_figures(item)
        outlook = enc["outlook"]
        self.assertEqual((outlook["reported_fiscal_year"], outlook["reported_fiscal_quarter"]), (2027, 3))
        self.assertEqual((outlook["gross_margin_low"], outlook["gross_margin_high"]), ("73.5", "74.5"))
        self.assertEqual(verified_outlook("NVDA", source.filing.published_at, enc["revenue"], outlook, _stamp(_ACQUIRED)), outlook)
        self.assertIsNone(verified_outlook("NVDA", source.filing.published_at, enc["revenue"],
                                           outlook | {"reported_fiscal_quarter": 2}, _stamp(_ACQUIRED)))
        wrong_title = body.replace("Third Quarter Fiscal", "Second Quarter Fiscal")
        self.assertIsNone(extract_earnings_headline(source, _response(source, wrong_title), retrieved_at=_ACQUIRED).outlook)

    def test_nvidia_dividend_requires_the_exact_cash_announcement_and_never_guesses_an_ex_date(self):
        source = _source(_NVIDIA)
        body = _nvidia_statement() + _DISTRIBUTION
        parsed = extract_earnings_headline(source, _response(source, body), retrieved_at=_ACQUIRED)
        figures = earnings_figures(parsed)
        dividend = figures["cash_distribution"]
        self.assertEqual((dividend["currency"], dividend["amount_per_share"], dividend["record_date"], dividend["payment_date"]),
                         ("USD", "0.12", "2026-12-03", "2026-12-21"))
        self.assertNotIn("ex_dividend_date", dividend)
        self.assertEqual(dividend["source_sha256"], figures["revenue"]["source_sha256"])
        for change in ({}, {"payment_date": "2026-11-30"}, {"currency": "CAD"}, {"record_date": "20261203"},
                       {"exhibit_url": source.index_url}, {"amount_per_share": "0.00"}):
            with self.subTest(change=change):
                verified = verified_cash_distribution("NVDA", source.filing.published_at, figures["revenue"],
                                                      dividend | change, _stamp(_ACQUIRED))
                self.assertEqual(verified, dividend if not change else None)
        for candidate in (_DISTRIBUTION + _DISTRIBUTION, _DISTRIBUTION.replace("December 3", "December 22"),
                          _DISTRIBUTION.replace("quarterly cash", "projected cash"), _DISTRIBUTION.replace("$0.12", "$012")):
            unchanged = extract_earnings_headline(source, _response(source, _nvidia_statement() + candidate), retrieved_at=_ACQUIRED)
            self.assertIsNotNone(unchanged)
            self.assertIsNone(unchanged.cash_distribution)

    def test_nvidia_requires_printed_comparable_periods_and_exact_revenue_columns(self):
        source = _source(_NVIDIA)
        statement = _nvidia_statement()
        variants = (
            statement.replace('colspan="3">October 25,', 'colspan="2">October 25,', 1),
            statement.replace('colspan="3">2026', 'colspan="2">2026', 1),
            statement.replace("2025", "2024"),
            statement.replace("October 26,", "October 23,", 1),
            statement.replace("Three Months Ended", "Six Months Ended"),
            statement.replace('colspan="1">12,000', 'colspan="2">12,000', 1),
            statement.replace("8,000", "8,001"),
            statement.replace("In millions", "In thousands"),
            statement.replace("<div>(Unaudited)</div>", ""),
        )
        for index, variant in enumerate(variants):
            with self.subTest(variant=index):
                self.assertIsNone(extract_earnings_headline(source, _response(source, variant), retrieved_at=_ACQUIRED))

    def test_older_issuer_exhibit_layouts_preserve_source_units_and_dates(self):
        apple = _source(_APPLE)
        units = "(In millions, except number of shares which are reflected in thousands and per share amounts)"
        self.assertIsNotNone(extract_earnings_headline(apple, _response(apple, _apple_statement(units)), retrieved_at=_ACQUIRED))
        self.assertIsNone(extract_earnings_headline(apple, _response(apple, _apple_statement(units.replace("thousands", "millions"))),
                                                   retrieved_at=_ACQUIRED))
        nvidia = _source(_NVIDIA)
        statement = _nvidia_statement(dates_on_one_row=True)
        self.assertIsNotNone(extract_earnings_headline(nvidia, _response(nvidia, statement), retrieved_at=_ACQUIRED))
        mismatched = statement.replace("October 25, 2026", "October 24, 2026", 1)
        self.assertIsNone(extract_earnings_headline(nvidia, _response(nvidia, mismatched), retrieved_at=_ACQUIRED))
        alphabet = _source(_ALPHABET)
        statement = _alphabet_statement().replace("Year To Date", "Year to Date")
        self.assertIsNotNone(extract_earnings_headline(alphabet, _response(alphabet, statement), retrieved_at=_ACQUIRED))
        mismatched = statement.replace("Year to Date September 30", "Year to Date June 30")
        self.assertIsNone(extract_earnings_headline(alphabet, _response(alphabet, mismatched), retrieved_at=_ACQUIRED))

    @unittest.skipUnless(_PUBLIC_CAPTURES, "Supply retained public SEC exhibits to replay all eight real cases.")
    def test_retained_public_sec_exhibits(self):
        expected = {
            "0000320193-26-000005": ("2025-12-27", 143756, "2024-12-28", 124300),
            "0000320193-26-000011": ("2026-03-28", 111184, "2025-03-29", 95359),
            "0000320193-26-000018": ("2026-06-27", 109417, "2025-06-28", 94036),
            "0000320193-26-000024": ("2026-09-26", 114477, "2025-09-27", 102466),
            "0001652044-26-000012": ("2025-12-31", 113828, "2024-12-31", 96469),
            "0001652044-26-000043": ("2026-03-31", 109896, "2025-03-31", 90234),
            "0001652044-26-000066": ("2026-06-30", 119796, "2025-06-30", 96428),
            "0001652044-26-000080": ("2026-09-30", 127577, "2025-09-30", 102346),
        }
        self._replay_public_sec_exhibits(Path(_PUBLIC_CAPTURES), expected)

    @unittest.skipUnless(_NVIDIA_CAPTURES, "Supply retained public NVIDIA SEC exhibits to replay the earnings releases and CEO control.")
    def test_retained_public_nvidia_sec_exhibits(self):
        expected = {
            "0001045810-26-000019": ("2026-01-25", 68127, "2025-01-26", 39331),
            "0001045810-26-000051": ("2026-04-26", 81615, "2025-04-27", 44062),
            "0001045810-26-000073": ("2026-07-26", 96221, "2025-07-27", 46743),
            "0001045810-26-000088": ("2026-10-25", 115844, "2025-10-26", 57006),
            "0001045810-26-000082": None,
        }
        self._replay_public_sec_exhibits(Path(_NVIDIA_CAPTURES), expected)

    def _replay_public_sec_exhibits(self, directory, expected):
        captures = json.loads((directory / "capture.json").read_text())
        self.assertEqual(set(captures), set(expected))
        for accession, metadata in captures.items():
            with self.subTest(accession=accession):
                filing = FilingIdentity(**metadata["filing"])
                self.assertEqual(filing.accession, accession)
                index, exhibit = metadata["index"], metadata["exhibit"]
                index_response = FetchResponse(200, (directory / (accession + ".index")).read_bytes(),
                                               index["url"], index["content_type"])
                bound = bind_exhibit(index_response.body, index_url=index_response.final_url, retrieved_at=index["timestamp"],
                                     content_type=index_response.content_type, filing=filing, selection=_unique_exhibit(index_response))
                self.assertEqual(bound.index_raw_sha256, index["sha256"])
                response = FetchResponse(200, (directory / (accession + ".body")).read_bytes(),
                                         exhibit["url"], exhibit["content_type"])
                self.assertEqual(sha256(response.body).hexdigest(), exhibit["sha256"])
                proof = extract_earnings_headline(bound, response, retrieved_at=exhibit["timestamp"])
                if expected[accession] is None:
                    self.assertIsNone(proof)
                    continue
                self.assertIsNotNone(proof)
                self.assertEqual(proof.source, bound)
                self.assertEqual(proof.raw_sha256, exhibit["sha256"])
                self.assertEqual((proof.current.period_end.isoformat(), proof.current.amount,
                                  proof.prior.period_end.isoformat(), proof.prior.amount), expected[accession])
                self.assertIsNone(proof.currency)
                self.assertEqual(proof.scale, 1_000_000)
                expected_eps = {"0000320193-26-000005": ("2.84", "2.40"),
                                "0000320193-26-000011": ("2.01", "1.65"),
                                "0000320193-26-000018": ("2.02", "1.57"),
                                "0000320193-26-000024": ("2.10", "1.85"),
                                "0001045810-26-000019": ("1.76", "0.89"),
                                "0001045810-26-000051": ("2.39", "0.76"),
                                "0001045810-26-000073": ("2.46", "1.08"),
                                "0001045810-26-000088": ("2.70", "1.30"),
                                "0001652044-26-000012": ("2.82", "2.15"),
                                "0001652044-26-000043": ("5.11", "2.81"),
                                "0001652044-26-000066": ("9.11", "2.31"),
                                "0001652044-26-000080": ("2.12", "2.87")}
                if accession in expected_eps:
                    eps = proof.diluted_eps
                    self.assertIsNotNone(eps)
                    self.assertEqual((str(eps.current.amount), str(eps.prior.amount)), expected_eps[accession])
                    self.assertEqual((eps.current.period_end, eps.prior.period_end),
                                     (proof.current.period_end, proof.prior.period_end))
                    self.assertIsNone(eps.currency)
                else:
                    self.assertIsNone(proof.diluted_eps)



if __name__ == "__main__":
    unittest.main()
