"""Refresh the bounded period after the newest bulk archive from original SEC Form 4 XML.

Design: docs/design/data-sources.md
"""

import argparse
from hashlib import sha256
import os
from pathlib import Path
import re
import sqlite3
from xml.etree import ElementTree

from .insider_history import InsiderHistory, _ACCESSION, _BOOL, _DIRECTION, _cik, _decimal, _instant, _text
from .research_api import (MAX_LISTING_SUBMISSIONS_BYTES, ResearchError, SECClient, filing_url, utc_now,
                           valid_filing_date, validate_user_agent)


_FILE_NAME = re.compile(r"(?:xslF345X[0-9]{2}/)?([A-Za-z0-9_.-]{1,180}\.xml)\Z", re.ASCII)
_SUBMISSION_COLUMNS = ("form", "accessionNumber", "filingDate", "primaryDocument")
_MAX_FILES = 12
_MAX_XML_BYTES = 200_000
_ROLE_TAGS = {"Director": "isDirector", "Officer": "isOfficer", "Other": "isOther", "TenPercentOwner": "isTenPercentOwner"}


def _node_text(element, path):
    nodes = element.findall(path)
    if len(nodes) == 1 and len(nodes[0]) == 0:
        return (nodes[0].text or "").strip()
    return ""


def _xml_owners(root):
    owners = {}
    for element in root.findall("reportingOwner"):
        owner_id = _cik(_node_text(element, "reportingOwnerId/rptOwnerCik"))
        name = _text(_node_text(element, "reportingOwnerId/rptOwnerName"), 160)
        if owner_id is None or name is None:
            raise ValueError("Form 4 did not verify a reporting owner.")
        relationships = "reportingOwnerRelationship/"
        roles = [role for role, field in _ROLE_TAGS.items()
                 if _BOOL.get(_node_text(element, relationships + field).casefold()) is True]
        owner = {"name": name, "roles": roles,
                 "title": _text(_node_text(element, relationships + "officerTitle"), 160)}
        if owners.setdefault(owner_id, owner) != owner or len(owners) > 20:
            raise ValueError("Form 4 has conflicting or excessive reporting owners.")
    if not owners:
        raise ValueError("Form 4 did not contain a reporting owner.")
    return list(owners.values())


def read_ownership_xml(raw, *, cik, form, accession, filed_at):
    """Parse one Form 4 or 4/A XML into non-derivative purchase and sale rows.

    Rejects documents over 200 KB, any DOCTYPE/ENTITY declaration, a
    mismatched issuer or form, and more than 400 lines. Filers not subject to
    Section 16 return [].
    """
    if type(raw) is not bytes or not 0 < len(raw) <= _MAX_XML_BYTES:
        raise ValueError("An SEC ownership document exceeded the source bound.")
    source = raw.decode("utf-8-sig")
    if re.search(r"<!\s*(?:DOCTYPE|ENTITY)\b", source, re.IGNORECASE):
        raise ValueError("XML definition and entity declarations are unsupported.")
    root = ElementTree.fromstring(source)
    if (root.tag != "ownershipDocument" or _node_text(root, "documentType") != form
            or _cik(_node_text(root, "issuer/issuerCik")) != cik):
        raise ValueError("The original Form 4 does not match the issuer and document type.")
    if _BOOL.get(_node_text(root, "notSubjectToSection16").casefold()) is True:
        return []
    owners = _xml_owners(root)
    previous = _node_text(root, "dateOfOriginalSubmission")
    filing = {"accession": accession, "filed_at": filed_at, "form": form,
              "original_filing_date": previous if form == "4/A" and valid_filing_date(previous) and previous <= filed_at else None,
              "scheduled_plan": _BOOL.get(_node_text(root, "aff10b5One").casefold())}
    trades = root.findall("nonDerivativeTable/nonDerivativeTransaction")
    if len(trades) > 400:
        raise ValueError("Form 4 has too many transaction lines.")
    result = []
    for index, row in enumerate(trades, 1):
        code = _node_text(row, "transactionCoding/transactionCode")
        if (code not in _DIRECTION or _node_text(row, "transactionAmounts/transactionAcquiredDisposedCode/value") != _DIRECTION[code]
                or _BOOL.get(_node_text(row, "transactionCoding/equitySwapInvolved").casefold()) is not False
                or _node_text(row, "transactionCoding/transactionFormType") not in {"", "4"}):
            continue
        day = _node_text(row, "transactionDate/value")
        security = _text(_node_text(row, "securityTitle/value"), 120)
        shares = _decimal(_node_text(row, "transactionAmounts/transactionShares/value"), positive=True)
        if not valid_filing_date(day) or day > filed_at or security is None or shares is None:
            continue
        ownership = _node_text(row, "ownershipNature/directOrIndirectOwnership/value")
        result.append({"id": f"{accession}:xml-{index}", "transaction_date": day,
                       "code": code, "security_title": security, "shares": shares,
                       "price_per_share": _decimal(_node_text(row, "transactionAmounts/transactionPricePerShare/value")),
                       "shares_after": _decimal(_node_text(row, "postTransactionAmounts/sharesOwnedFollowingTransaction/value")),
                       "ownership": ownership if ownership in {"D", "I"} else None,
                       "has_footnotes": next(row.iterfind(".//footnoteId"), None) is not None,
                       "reporting_owners": owners, "filing": filing})
    return result


def _recent_filings(listing, snapshot, since):
    payload = snapshot.payload
    tickers = payload.get("tickers")
    symbol = listing["symbol"].replace(".", "-")
    cik = listing["cik"]
    if (_cik(str(payload.get("cik"))) != cik or not isinstance(tickers, list)
            or symbol not in {ticker.replace(".", "-") for ticker in tickers if isinstance(ticker, str)}):
        raise ValueError("Recent ownership submissions no longer match the exact listing.")
    filings = payload.get("filings")
    recent = filings.get("recent") if isinstance(filings, dict) else None
    columns = [recent.get(field) for field in _SUBMISSION_COLUMNS] if isinstance(recent, dict) else []
    if not columns or any(not isinstance(column, list) for column in columns) or not 0 < len(columns[0]) <= 50_000:
        raise ValueError("SEC ownership filing metadata has no supported rows.")
    records = {}
    last = _instant(snapshot.retrieved_at).date().isoformat()
    for form, accession, filed_at, file in zip(*columns, strict=True):
        if (form not in ("4", "4/A") or not valid_filing_date(filed_at) or not since <= filed_at <= last
                or not isinstance(accession, str) or not _ACCESSION.fullmatch(accession)):
            continue
        filename = _FILE_NAME.fullmatch(file) if isinstance(file, str) else None
        url = filing_url(cik, accession, filename[1]) if filename else None
        record = (filed_at, accession, form, url)
        if records.setdefault(accession, record) != record:
            raise ValueError("Recent Form 4 metadata contains conflicting accession rows.")
    return sorted(records.values(), reverse=True)


def refresh_recent_insider(archive, sec, listing, *, now=utc_now, limit=_MAX_FILES):
    """Read Form 4 filings filed since the newest quarterly archive and store them.

    Fetches up to `limit` (at most 12) not-yet-stored filings per pass with an
    8-second deadline each; a filing that fails is skipped and retried later.
    Returns counts of examined, recent and accepted filings and trades.
    """
    if type(limit) is not int or not 1 <= limit <= _MAX_FILES:
        raise ValueError("Choose up to twelve new ownership filings per issuer per pass.")
    archive_end = archive.archived_through()
    if archive_end is None:
        raise ValueError("Load the latest quarterly SEC ownership archive first.")
    since = archive_end.isoformat()
    snapshot = sec.submissions_snapshot(listing, deadline=sec.monotonic() + 12, maximum_bytes=MAX_LISTING_SUBMISSIONS_BYTES)
    if not since <= snapshot.retrieved_at[:10] or _instant(snapshot.retrieved_at) > _instant(now()):
        raise ValueError("SEC submissions do not cover the recent ownership window.")
    rows = _recent_filings(listing, snapshot, since)
    cik = listing["cik"]
    known = archive.known_direct_filings(cik, since)
    outstanding = [(filed_at, accession, form, url) for filed_at, accession, form, url in rows if accession not in known]
    received = []
    sec.user_agent = validate_user_agent(sec.user_agent)
    for filed_at, accession, form, url in outstanding[:limit]:
        if not url:
            continue
        try:
            raw = sec.fetcher(url, deadline=sec.monotonic() + 8, maximum_bytes=_MAX_XML_BYTES)
            trades = read_ownership_xml(raw, cik=cik, form=form, accession=accession, filed_at=filed_at)
            received.append((accession, filed_at, sha256(raw).hexdigest(), url, now(), raw, trades))
        except (ResearchError, OSError, ValueError, ElementTree.ParseError, RecursionError):
            continue
    total = len(rows) - len(outstanding) + len(received)
    archive.record_direct_check(cik, received=received, checked_at=snapshot.retrieved_at, since=since,
                                examined_filings=total, has_unread_reports=total < len(rows))
    return {"symbol": listing["symbol"], "examined_filings": total, "recent_filings": len(rows),
            "accepted_this_pass": len(received), "accepted_trades": sum(len(entry[-1]) for entry in received)}


def main(argv=None):
    """CLI: refresh recent Form 4 filings for one confirmed listing and print the counts."""
    from .owner_listings import ListingNotFound, OwnerSECListings

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sec-cache-directory", required=True, type=Path)
    parser.add_argument("--symbol", required=True)
    parser.add_argument("--cik", required=True)
    parser.add_argument("--exchange", required=True)
    parser.add_argument("--limit", type=int, default=_MAX_FILES)
    args = parser.parse_args(argv)
    sec = SECClient(os.environ.get("SEC_USER_AGENT", ""), cache_dir=args.sec_cache_directory)
    archive = InsiderHistory(args.sec_cache_directory / "insider-history.sqlite3")
    try:
        listing = OwnerSECListings(sec).confirmed_listing(args.symbol, args.cik, args.exchange)
        result = refresh_recent_insider(archive, sec, listing, limit=args.limit)
    except (ListingNotFound, ResearchError, OSError, ValueError, sqlite3.Error) as error:
        parser.error(str(error))
    print(result)


if __name__ == "__main__":
    main()
