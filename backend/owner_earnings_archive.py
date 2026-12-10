"""Keep a short history of reported quarterly figures from exact SEC earnings exhibits.

Design: docs/design/company-research.md
"""

from datetime import timedelta
from decimal import Decimal
import fcntl
from hashlib import sha256
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import stat

from .disclosure_check import _filing_descriptor, _strict_window
from .documents import DocumentError, validate_filing_url
from .earnings_headline import (
    EARNINGS_ARCHIVE_SYMBOLS, LISTED_EARNINGS_ISSUERS, EarningsHeadline, _MAX_EXHIBIT_BYTES, earnings_figures, extract_earnings_headline,
    verified_broadcom_guidance, verified_cash_distribution, verified_operating_income, verified_outlook,
)
from .owner_annual_report import _json, _pairs, _private_directory, _valid_hash
from .owner_filing_watch import _sec_notice_kinds, _verified_eps
from .planned_source_acquisition import _unique_exhibit
from .research_api import COMPANY_BY_SYMBOL, ResearchError, utc_now
from .source_documents import MAX_INDEX_BYTES, FilingIdentity, _stamp, bind_exhibit


_SYMBOLS_BY_CIK = {**{COMPANY_BY_SYMBOL[symbol]["cik"]: symbol for symbol in EARNINGS_ARCHIVE_SYMBOLS},
                   **{cik: symbol for symbol, (cik, _) in LISTED_EARNINGS_ISSUERS.items()}}
RECENT_RELEASE_LIMIT = 4
RESEARCH_RELEASE_LIMIT = 16
_LEGACY_SCHEMA = "sec-earnings-archive-v1"
_HISTORY_SCHEMA = "sec-earnings-history-v2"
_MILLIONS = re.compile(r"(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,4})?\Z", re.ASCII)


def _item(symbol, filing, report):
    figures = earnings_figures(report)
    return {"symbol": symbol, "event_id": filing.filing_id, "form": filing.form, "published_at": filing.published_at,
            "source_url": filing.document_url(filing.primary_filename), "status": "filing_available", "version_id": None,
            "notice_kind": "earnings_release", "reported_revenue": figures["revenue"],
            **({"reported_operating_income": figures["operating_income"]} if "operating_income" in figures else {}),
            **({"reported_cash_distribution": figures["cash_distribution"]} if "cash_distribution" in figures else {}),
            **({"reported_outlook": figures["outlook"]} if "outlook" in figures else {}),
            **({"reported_guidance": figures["guidance"]} if "guidance" in figures else {}),
            **({"reported_eps": figures["eps"]} if "eps" in figures else {})}


def _period(item):
    return item["reported_revenue"]["current"]["period_end"]


def _enrich_outlook(existing, incoming):
    if existing is None:
        return incoming
    optional_fields = {"reported_fiscal_year", "reported_fiscal_quarter", "gross_margin_low", "gross_margin_high"}
    provenance = {"retrieved_at", "source_sha256"}
    for field, value in existing.items():
        if field in provenance or (field in optional_fields and value is None):
            continue
        if value != incoming.get(field):
            return None
    return incoming if any(existing.get(field) is None and incoming.get(field) is not None for field in optional_fields) else None


def _valid_item(item, cik, now):
    revenue = item["reported_revenue"]
    if (item["symbol"] != _SYMBOLS_BY_CIK[cik] or item["form"] != "8-K" or item["status"] != "filing_available"
            or item["version_id"] is not None or item["notice_kind"] != "earnings_release"
            or revenue["schema_version"] != "sec-earnings-revenue-v1" or revenue["currency"] not in (None, "USD")
            or not _valid_hash(revenue["source_sha256"])):
        return False
    primary, exhibit = map(validate_filing_url, (item["source_url"], revenue["exhibit_url"]))
    filing = FilingIdentity(cik, item["event_id"].rsplit(":", 1)[-1], "8-K", primary.rsplit("/", 1)[-1], item["published_at"])
    if (item["event_id"] != filing.filing_id or primary != filing.document_url(filing.primary_filename)
            or exhibit == primary or exhibit != filing.document_url(exhibit.rsplit("/", 1)[-1])
            or exhibit == filing.index_url):
        return False
    published = _stamp(item["published_at"], allow_date=True)
    if not published <= _stamp(revenue["retrieved_at"]) <= now:
        return False
    ends = []
    profit_periods = 0
    for key in ("current", "prior"):
        point = revenue[key]
        amount = point["amount_millions"]
        day = point["period_end"]
        if len(day) != 10 or not _MILLIONS.fullmatch(amount) or Decimal(amount) <= 0:
            return False
        gross, cost = point.get("gross_profit_millions"), point.get("cost_of_revenue_millions")
        if gross is not None or cost is not None:
            if (cik not in {"0001045810", "0000320193", LISTED_EARNINGS_ISSUERS["RKLB"][0]} or any(not isinstance(value, str) or not _MILLIONS.fullmatch(value) for value in (gross, cost))
                    or Decimal(gross) + Decimal(cost) != Decimal(amount)):
                return False
            profit_periods += 1
        ends.append(_stamp(day, allow_date=True).date())
    if (profit_periods not in (0, 2) or not 0 <= (published.date() - ends[0]).days <= 90
            or not 357 <= (ends[0] - ends[1]).days <= 372):
        return False
    eps = item.get("reported_eps")
    outlook = item.get("reported_outlook")
    income = item.get("reported_operating_income")
    distribution = item.get("reported_cash_distribution")
    guidance = item.get("reported_guidance")
    return ((eps is None or _verified_eps(item, revenue, eps, now) is not None)
            and (income is None or verified_operating_income(item["symbol"], item["published_at"], revenue, income, now) is not None)
            and (distribution is None or verified_cash_distribution(item["symbol"], item["published_at"], revenue, distribution, now) is not None)
            and (outlook is None or verified_outlook(item["symbol"], item["published_at"], revenue, outlook, now) is not None)
            and (guidance is None or verified_broadcom_guidance(item["symbol"], item["published_at"], revenue, guidance, now) is not None))


def _read(directory, cik, now, *, extended=False):
    schema = _HISTORY_SCHEMA if extended else _LEGACY_SCHEMA
    limit = RESEARCH_RELEASE_LIMIT if extended else RECENT_RELEASE_LIMIT
    byte_limit = limit * 8 * 1024
    name = _receipt_name(cik, extended)
    try:
        descriptor = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
        with os.fdopen(descriptor, "rb") as stream:
            info = os.fstat(stream.fileno())
            if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1
                    or stat.S_IMODE(info.st_mode) != 0o400 or not 0 < info.st_size <= byte_limit):
                return []
            data = stream.read(byte_limit + 1)
            if len(data) != info.st_size:
                return []
        envelope = json.loads(data, object_pairs_hook=_pairs)
        value = envelope["receipt"]
        digest = envelope["sha256"]
        if not _valid_hash(digest) or not hmac.compare_digest(digest, sha256(_json(value)).hexdigest()):
            return []
        items = value["items"]
        if (value["schema"] != schema or value["cik"] != cik or not isinstance(items, list)
                or len(items) > limit or not all(_valid_item(item, cik, now) for item in items)
                or any(_period(left) <= _period(right) for left, right in zip(items, items[1:]))
                or len({item["event_id"] for item in items}) != len(items)):
            return []
        return items
    except FileNotFoundError:
        return None
    except (OSError, ValueError, AttributeError, KeyError, TypeError, RecursionError):
        return []


def _receipt_name(cik, extended):
    prefix = "earnings-history" if extended else "earnings"
    return f"{prefix}-{cik}.receipt"


def _read_current(directory, cik, now):
    history = _read(directory, cik, now, extended=True)
    if history is not None:
        return history, True
    return _read(directory, cik, now) or [], False


def _write(directory, cik, items, *, extended):
    schema = _HISTORY_SCHEMA if extended else _LEGACY_SCHEMA
    limit = RESEARCH_RELEASE_LIMIT if extended else RECENT_RELEASE_LIMIT
    record = {"schema": schema, "cik": cik, "items": items}
    data = _json({"receipt": record, "sha256": sha256(_json(record)).hexdigest()})
    if len(items) > limit or len(data) > limit * 8 * 1024:
        raise ValueError("The earnings archive exceeds its bounded size.")
    temporary = ".earnings-" + secrets.token_hex(12)
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=directory)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fchmod(stream.fileno(), 0o400)
            os.fsync(stream.fileno())
        os.replace(temporary, _receipt_name(cik, extended), src_dir_fd=directory, dst_dir_fd=directory)
        os.fsync(directory)
    finally:
        try:
            os.unlink(temporary, dir_fd=directory)
        except FileNotFoundError:
            pass


def resolve_earnings_exhibit(filing, documents):
    """Resolve a unique SEC-indexed exhibit without reading or inferring its figures."""
    index, indexed_at = documents._acquire(filing.index_url, published_at=filing.published_at, max_bytes=MAX_INDEX_BYTES)
    selection = _unique_exhibit(index)
    if selection is None:
        return None
    return bind_exhibit(index.body, index_url=index.final_url, retrieved_at=indexed_at,
                        content_type=index.content_type, filing=filing, selection=selection)


def _acquire(filing, documents):
    bound = resolve_earnings_exhibit(filing, documents)
    if bound is None:
        return None
    return read_earnings_exhibit(bound, documents)


def read_earnings_exhibit(bound, documents):
    exhibit, received = documents._acquire(bound.source_url, published_at=bound.filing.published_at, max_bytes=_MAX_EXHIBIT_BYTES)
    return extract_earnings_headline(bound, exhibit, retrieved_at=received)


class OwnerEarningsArchive:
    """Authenticated history reads use only receipts. Acquisition runs separately from inference."""

    def __init__(self, directory, *, now=utc_now):
        self.directory = Path(directory)
        self.now = now

    def releases(self, cik):
        """The stable, four-quarter view consumed by the app and filing watch."""
        return self.history(cik)[:RECENT_RELEASE_LIMIT]

    def history(self, cik):
        """Verified retained releases in descending fiscal-period order."""
        if cik not in _SYMBOLS_BY_CIK:
            return []
        try:
            with _private_directory(self.directory) as directory:
                rows, _ = _read_current(directory, cik, _stamp(self.now()))
                return rows
        except (OSError, ValueError):
            return []

    def retain_verified(self, reported):
        """Add a verified earnings headline to the issuer's archive; return the latest 4 releases.

        An older or same-dated release never replaces a newer one for the same
        period; for the same filing it may only add missing fields (EPS, gross
        profit, operating income, outlook, distributions, guidance).
        The archive directory is locked exclusively while writing.
        """
        if not isinstance(reported, EarningsHeadline) or reported.source.filing.cik not in _SYMBOLS_BY_CIK:
            raise ValueError("A prepared issuer earnings exhibit is required.")
        filing = reported.source.filing
        cik = filing.cik
        item = _item(_SYMBOLS_BY_CIK[cik], filing, reported)
        now = _stamp(self.now())
        if not _valid_item(item, cik, now):
            raise ValueError("The source did not establish valid as-reported quarterly figures.")
        with _private_directory(self.directory) as directory:
            fcntl.flock(directory, fcntl.LOCK_EX | fcntl.LOCK_NB)
            current, extended = _read_current(directory, cik, now)
            by_period = {_period(record): record for record in current}
            if any(record["event_id"] == item["event_id"] and period != _period(item) for period, record in by_period.items()):
                return current[:RECENT_RELEASE_LIMIT]
            existing = by_period.get(_period(item))
            if existing is not None:
                earlier = _stamp(existing["published_at"], allow_date=True)
                later = _stamp(item["published_at"], allow_date=True)
                if earlier >= later:
                    if existing["event_id"] != item["event_id"]:
                        return current[:RECENT_RELEASE_LIMIT]
                    additions = {}
                    if (existing["reported_revenue"] == item["reported_revenue"]
                            and "reported_eps" not in existing and "reported_eps" in item):
                        additions["reported_eps"] = item["reported_eps"]
                    old_revenue, new_revenue = existing["reported_revenue"], item["reported_revenue"]
                    same_amounts = all(old_revenue[period][field] == new_revenue[period][field]
                                       for period in ("current", "prior") for field in ("period_end", "amount_millions"))
                    if (same_amounts and "gross_profit_millions" not in old_revenue["current"]
                            and "gross_profit_millions" in new_revenue["current"]
                            and all(old_revenue[field] == new_revenue[field] for field in ("exhibit_url", "source_sha256", "currency"))):
                        # Same original SEC bytes. Keep the established acquisition receipt.
                        additions["reported_revenue"] = {**old_revenue, "current": new_revenue["current"], "prior": new_revenue["prior"]}
                    outlook = verified_outlook(item["symbol"], item["published_at"], old_revenue, item.get("reported_outlook"), now)
                    if "reported_operating_income" not in existing and (income := verified_operating_income(
                            item["symbol"], item["published_at"], old_revenue, item.get("reported_operating_income"), now)):
                        additions["reported_operating_income"] = income
                    if same_amounts and outlook and (enriched := _enrich_outlook(existing.get("reported_outlook"), outlook)):
                        # Independently acquired bytes can differ while the reported amounts and the exhibit are unchanged.
                        additions["reported_outlook"] = enriched
                    if same_amounts and "reported_cash_distribution" not in existing and (distribution := verified_cash_distribution(
                            item["symbol"], item["published_at"], old_revenue, item.get("reported_cash_distribution"), now)):
                        additions["reported_cash_distribution"] = distribution
                    if same_amounts and "reported_guidance" not in existing and (guidance := verified_broadcom_guidance(
                            item["symbol"], item["published_at"], old_revenue, item.get("reported_guidance"), now)):
                        additions["reported_guidance"] = guidance
                    if not additions:
                        return current[:RECENT_RELEASE_LIMIT]
                    item = {**existing, **additions}
            by_period[_period(item)] = item
            updated = [by_period[key] for key in sorted(by_period, reverse=True)[:RESEARCH_RELEASE_LIMIT]]
            if updated != current:
                # Keep the old four-quarter receipt intact on first expansion.
                _write(directory, cik, updated, extended=extended or len(updated) > RECENT_RELEASE_LIMIT)
            return updated[:RECENT_RELEASE_LIMIT]

    def prewarm(self, symbol, sec, documents):
        """Try one newest published results filing per issuer, without opening a research job."""
        if symbol not in EARNINGS_ARCHIVE_SYMBOLS or documents.throttle is not sec.throttle:
            return
        company = COMPANY_BY_SYMBOL[symbol]
        now = _stamp(self.now())
        retained = self.releases(company["cik"])
        since = max((_stamp(item["published_at"], allow_date=True) for item in retained), default=now - timedelta(days=180))
        try:
            snapshot = sec.submissions_snapshot(company, deadline=sec.monotonic() + 12)
            if snapshot.acquisition not in {"network", "cached_snapshot"} or "cik" not in snapshot.payload:
                return
            selected, _ = _strict_window(symbol, snapshot)
            rows = [_filing_descriptor(value) for value in selected["items"]]
            classified = _sec_notice_kinds(company["cik"], snapshot.payload["filings"]["recent"], rows)
            eligible = [row for row in rows if row["form"] == "8-K" and classified.get(row["filing_id"]) == "earnings_release"
                        and since < _stamp(row["published_at"], allow_date=True) <= now]
            if not eligible:
                return
            latest = max(_stamp(row["published_at"], allow_date=True) for row in eligible)
            matches = [row for row in eligible if _stamp(row["published_at"], allow_date=True) == latest]
            if len(matches) != 1:
                return
            row = matches[0]
            filing = FilingIdentity(company["cik"], row["filing_id"].rsplit(":", 1)[-1], row["form"],
                                    row["primary_url"].rsplit("/", 1)[-1], row["published_at"])
            if row["primary_url"] != filing.document_url(filing.primary_filename):
                return
            reported = _acquire(filing, documents)
            if reported is not None:
                self.retain_verified(reported)
        except (OSError, DocumentError, ResearchError, ValueError, KeyError, TypeError):
            return  # A failed or unfamiliar release leaves the last verified archive intact.
