"""Durable private filing monitoring using the existing single research worker.

Design: docs/design/monitoring-and-alerts.md
"""
from datetime import timedelta
import json
import os
from pathlib import Path
import re
import tempfile

from .disclosure_check import BASELINE_SCHEMA, DisclosureCheckConfig, check_disclosures
from .current_report_facts import MAX_CURRENT_REPORT_BYTES, extract_current_report, filing_candidate, verified_current_report
from .documents import DocumentError
from .earnings_headline import (
    EARNINGS_ARCHIVE_SYMBOLS, LISTED_EARNINGS_ISSUERS, EarningsHeadline, earnings_figures, verified_broadcom_guidance, verified_cash_distribution,
    verified_operating_income, verified_outlook,
)
from .filing_watch import WatchState, plan_filing_watch
from .owner_jobs import JobCapacity, JobConflict, filing_watch_request_id, filing_watch_retry_parent
from .research_api import COMPANY_BY_SYMBOL, sec_current_report_notice, utc_now, valid_iso_timestamp
from .source_documents import FilingIdentity, SourceDocumentError
from .storage import MAX_SNAPSHOT_BYTES, PilotStore
from .research import _instant
from .tsm_monthly_revenue import MAX_TSM_MONTHLY_BYTES, extract_tsm_monthly_revenue


WATCH_SYMBOLS = ("NVDA", "AAPL", "GOOG", "TSM", "ANT")
PEER_WATCH_SYMBOLS = ("AMD", "AVGO")
WATCH_BATCHES = (WATCH_SYMBOLS, PEER_WATCH_SYMBOLS)
WATCH_INTERVAL = timedelta(minutes=30)
RETRY_INTERVAL = timedelta(minutes=15)
MAX_ITEMS = 100
VISIBLE_ITEMS = 30
MAX_STATE_BYTES = 256 * 1024
TSM_MONTHLY_HISTORY_LIMIT = 12
_TSM_CIK = COMPANY_BY_SYMBOL["TSM"]["cik"]
_TSM_MONTHLY_NAME = re.compile(r"tsm-revenue[0-9]{8}\.htm\Z", re.ASCII)
_PERIODIC_FORMS = frozenset({"10-Q", "10-Q/A", "10-K", "10-K/A", "20-F", "20-F/A"})
_SCHEDULE_STATES = {WatchState.QUIET, WatchState.BASELINE, WatchState.NO_ELIGIBLE_FILING,
                    WatchState.REQUIRES_SOURCE_VERIFICATION}


def _stamp(moment):
    return moment.isoformat(timespec="seconds").replace("+00:00", "Z")


def _admission_priority(item):
    if item["status"] != "pending":
        return 0
    return int(item["form"] in _PERIODIC_FORMS or (item["form"] == "8-K" and item.get("notice_kind") == "earnings_release"))


def _verified_eps(item, revenue, eps, read_at):
    """Project EPS only from the exact quarter exhibit supporting its sibling revenue."""
    symbol = item.get("symbol")
    if not isinstance(symbol, str):
        return None
    cik = (COMPANY_BY_SYMBOL[symbol]["cik"] if symbol in EARNINGS_ARCHIVE_SYMBOLS
           else LISTED_EARNINGS_ISSUERS.get(symbol, (None, None))[0])
    if (cik is None or item.get("form") != "8-K"
            or not isinstance(revenue, dict) or not isinstance(eps, dict)
            or set(eps) != {"schema_version", "exhibit_url", "source_sha256", "retrieved_at", "currency",
                            "unit_label", "current", "prior"}
            or eps["schema_version"] != "sec-earnings-diluted-eps-v1"
            or revenue.get("schema_version") != "sec-earnings-revenue-v1"
            or eps["unit_label"] != "reported dollars per diluted share" or eps["currency"] not in (None, "USD")
            or any(eps[k] != revenue.get(k) for k in ("exhibit_url", "source_sha256", "retrieved_at", "currency"))):
        return None
    event = item["event_id"]
    if not re.fullmatch(r"sec:" + cik + r":[0-9]{10}-[0-9]{2}-[0-9]{6}", event):
        return None
    directory = f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/{event[-20:].replace('-', '')}/"
    url = eps["exhibit_url"]
    if (not isinstance(url, str) or not url.startswith(directory) or url == item["source_url"]
            or not re.fullmatch(r"[A-Za-z0-9_.-]{1,196}\.html?", url[len(directory):])
            or not isinstance(eps["source_sha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", eps["source_sha256"])):
        return None
    try:
        published = _instant(item["published_at"], date_allowed=True)
        retrieved = _instant(eps["retrieved_at"])
        if not published <= retrieved <= read_at + timedelta(minutes=5):
            return None
        ends = []
        for period in ("current", "prior"):
            point, sibling = eps[period], revenue[period]
            if (not isinstance(point, dict) or set(point) != {"period_end", "amount_per_share"}
                    or not isinstance(sibling, dict) or point["period_end"] != sibling.get("period_end")
                    or not isinstance(point["period_end"], str) or len(point["period_end"]) != 10
                    or not isinstance(point["amount_per_share"], str)
                    or not re.fullmatch(r"-?(?:0|[1-9][0-9]{0,4})\.[0-9]{2}", point["amount_per_share"])):
                return None
            ends.append(_instant(point["period_end"], date_allowed=True).date())
        if not 0 <= (published.date() - ends[0]).days <= 90 or not 357 <= (ends[0] - ends[1]).days <= 372:
            return None
    except (KeyError, TypeError, ValueError):
        return None
    return eps


def _tsm_monthly_filing(item):
    accession = item["filing_id"].removeprefix(f"sec:{_TSM_CIK}:")
    filename = item["primary_url"].rsplit("/", 1)[-1]
    if item["form"] != "6-K" or not _TSM_MONTHLY_NAME.fullmatch(filename):
        return None
    try:
        filing = FilingIdentity(_TSM_CIK, accession, "6-K", filename, item["published_at"])
        return filing if filing.document_url(filename) == item["primary_url"] else None
    except ValueError:
        return None


def _tsm_monthly_receipt(report, expiry):
    def period(point):
        return {"period_end": point.period_end.isoformat(), "amount_thousands": format(point.amount, "f")}

    filing = report.source
    return {"expires_at": expiry, "filing": {
        "symbol": "TSM", "event_id": filing.filing_id, "form": filing.form, "published_at": filing.published_at,
        "source_url": report.source_url, "status": "filing_available", "version_id": None,
        "reported_monthly_revenue": {"schema_version": "sec-tsm-monthly-revenue-v1", "currency": "TWD",
                                     "source_sha256": report.raw_sha256, "retrieved_at": report.retrieved_at,
                                     "current": period(report.current), "prior": period(report.prior)},
    }}


def _monthly_receipt_key(filing):
    try:
        month = filing["reported_monthly_revenue"]["current"]["period_end"]
        if filing["symbol"] == "TSM" and filing["form"] == "6-K" and len(month) == 10:
            return _instant(month, date_allowed=True), _instant(filing["published_at"], date_allowed=True)
    except (KeyError, TypeError, ValueError):
        pass
    return None


def _sec_notice_kinds(cik, recent, items):
    """Project known current-report topics from verified SEC item-code metadata."""
    accessions, raw_codes = recent["accessionNumber"], recent.get("items")
    if not isinstance(raw_codes, list) or len(raw_codes) != len(accessions):
        return {}
    bound_ids = {item["filing_id"] for item in items if item["form"] in {"8-K", "8-K/A"}}
    if not bound_ids:
        return {}
    kinds = {}
    for accession, codes in zip(accessions, raw_codes):
        event = f"sec:{cik}:{accession}"
        if event not in bound_ids:
            continue
        kind = sec_current_report_notice(codes)
        if kind is not None:
            kinds[event] = kind
    return kinds


def _overflow_candidate(rows, *, cik, policy, lower, upper, excluded, notice_kinds, monthly_enabled):
    if policy is None:
        return None
    eligible = []
    for row in rows:
        event, form = row["filing_id"], row["form"]
        published = _instant(row["published_at"], date_allowed=True)
        if (not lower < published <= upper or event in excluded or policy.rule_for(form) is None
                or (form == "8-K" and notice_kinds.get(event) not in {None, "earnings_release"})
                or (monthly_enabled and cik == _TSM_CIK and _tsm_monthly_filing(row) is not None)):
            continue
        filename = row["primary_url"].rsplit("/", 1)[-1]
        try:
            filing = FilingIdentity(cik, event.rsplit(":", 1)[-1], form, filename, row["published_at"])
        except SourceDocumentError:
            continue
        if filing.filing_id == event and filing.document_url(filename) == row["primary_url"]:
            eligible.append((published, event, row))
    return max(eligible, key=lambda entry: entry[:2])[-1] if eligible else None


class OwnerFilingWatch:
    """Called only while the existing durable worker lock is held.

    Each poll atomically retains its observations and pending admissions. A
    deterministic request ID closes the crash gap around job submission.
    Normal HTTP reads do not perform an SEC check or admit any work.
    """
    def __init__(self, *, path, research_db, sec_client, source_basis, policies,
                 budget_snapshot, open_ended=False, now=utc_now, monthly_documents=None, read_earnings_archive=None,
                 current_report_documents=None):
        self.path, self.research_db = Path(path), research_db
        self.sec_client, self.source_basis = sec_client, source_basis
        self.policies = {policy.cik: policy for policy in policies}
        self.budget_snapshot = budget_snapshot
        self.open_ended, self.now = open_ended, now
        self.monthly_documents = monthly_documents
        self.read_earnings_archive = read_earnings_archive
        self.current_report_documents = current_report_documents

    def _load(self):
        try:
            with self.path.open("rb") as stream:
                raw = stream.read(MAX_STATE_BYTES + 1)
        except FileNotFoundError:
            return {"started_at": None, "last_checked_at": None, "next_check_at": None,
                    "status": "starting", "baseline": {}, "issuers": [], "items": []}
        if len(raw) > MAX_STATE_BYTES:
            raise ValueError("The filing watch checkpoint exceeds its bound.")
        return json.loads(raw)

    def _save(self, state):
        raw = json.dumps(state, separators=(",", ":"), allow_nan=False).encode()
        if len(raw) > MAX_STATE_BYTES:
            raise ValueError("The filing watch checkpoint exceeds its bound.")
        with tempfile.NamedTemporaryFile(dir=self.path.parent, delete=False) as stream:
            temp = Path(stream.name)
            try:
                stream.write(raw)
                stream.flush()
                os.fsync(stream.fileno())
                temp.replace(self.path)
            finally:
                temp.unlink(missing_ok=True)

    def _checked(self, state):
        """Poll the SEC for every watch batch and return the next checkpoint state.

        Adds newly seen filings as `pending` (eligible for a draft) or `filing_available`
        (notice only), keeps at most 100 items, and schedules the next check in 30
        minutes when every issuer was verified, otherwise 15.
        """
        started = state["started_at"] or self.now()
        window = _stamp(_instant(started).replace(hour=0, minute=0, second=0, microsecond=0))
        monthly_candidates = []
        notice_kinds = {}
        overflow_by_issuer = {}

        def observe_network_window(cik, items, recent):
            notice_kinds.update(_sec_notice_kinds(cik, recent, items))
            if self.monthly_documents is not None and cik == _TSM_CIK:
                monthly_candidates.extend(filing for item in items if (filing := _tsm_monthly_filing(item)) is not None)

        def observe_network_overflow(cik, rows, recent):
            overflow_by_issuer[cik] = rows
            notice_kinds.update(_sec_notice_kinds(cik, recent, rows))

        observations = []
        # Each batch keeps the normal five-symbol receipt bound and its own deadline.
        # A new metadata issuer gets a baseline without changing the curated policies.
        for batch in WATCH_BATCHES:
            ciks = {COMPANY_BY_SYMBOL[symbol]["cik"] for symbol in batch}
            previous = {"schema": BASELINE_SCHEMA, "issuers": {
                cik: identifiers for cik, identifiers in state["baseline"].items() if cik in ciks}}
            receipt = check_disclosures(DisclosureCheckConfig(batch, self.source_basis, previous),
                                        sec_client=self.sec_client, now=self.now,
                                        observe_network_window=observe_network_window, observe_network_overflow=observe_network_overflow)
            observations.extend((group, receipt) for group in receipt["results"])
        completed = self.now()
        current_time, watch_start = _instant(completed), _instant(started)
        recent_from = current_time - timedelta(days=7)
        items = {item["event_id"]: item for item in state["items"]}
        issuers = []
        next_baseline = dict(state["baseline"])
        # Carry last direct retrieval across outages. The current issuer row
        # intentionally shows no checked_at when its most recent check failed.
        verified_checks = {item["cik"]: item["checked_at"] for item in state["issuers"] if item.get("checked_at") is not None}
        previous_checks = state.get("last_verified_checks")
        if isinstance(previous_checks, dict):
            verified_checks.update(previous_checks)
        verified_checks = {cik: stamp for cik, stamp in verified_checks.items() if cik in next_baseline
                           and valid_iso_timestamp(stamp) and watch_start <= _instant(stamp) <= current_time}
        # A verified first check remains notice-only. A failed first check
        # records its original start so a later recovery can catch up safely.
        first_gaps = state.get("first_check_gaps")
        first_gaps = {cik: stamp for cik, stamp in (first_gaps.items() if isinstance(first_gaps, dict) else ())
                      if cik not in next_baseline and valid_iso_timestamp(stamp)
                      and watch_start <= _instant(stamp) <= current_time}
        for group, receipt in observations:
            cik = group["company_cik"]
            scope = {"schema": receipt["schema"], "scope": receipt["scope"], "results": [group],
                     "next_baseline": {"schema": BASELINE_SCHEMA, "issuers": {
                         key: value for key, value in receipt["next_baseline"]["issuers"].items() if key == cik}}}
            excluded = frozenset(items)
            gap = first_gaps.get(cik)
            lower = verified_checks.get(cik) or gap
            plan = self._plan(scope, excluded, window, completed, first_gap_from=gap)
            verified = group["acquisition"] == "network" and plan.state.value != "unverified_observation"
            checked = group["source_checked_at"] if verified else None
            status = plan.state.value if verified or plan.state.value == "check_failed" else "unverified_observation"
            issuers.append({"cik": cik, "symbols": group["symbols"], "state": status, "checked_at": checked})
            if not verified:
                attempted = group["attempt_started_at"]
                if cik not in next_baseline and valid_iso_timestamp(attempted):
                    first_gaps.setdefault(cik, attempted)
                continue
            next_baseline[cik] = group["current_filing_ids"]
            first_gaps.pop(cik, None)
            overflow = None
            policy = self.policies.get(cik)
            if (lower is not None and policy is not None and plan.state in _SCHEDULE_STATES
                    and watch_start <= _instant(lower) <= _instant(checked)
                    and _instant(policy.template.period_start) <= current_time
                    and (self.open_ended or current_time < _instant(policy.template.period_end))
                    and policy.template.source_permissions.permits_model(completed)):
                overflow = _overflow_candidate(overflow_by_issuer.get(cik, ()), cik=cik, policy=policy,
                    lower=_instant(lower), upper=_instant(checked), excluded=excluded | frozenset(state["baseline"].get(cik, ())),
                    notice_kinds=notice_kinds, monthly_enabled=self.monthly_documents is not None)
            verified_checks[cik] = checked
            # The pure planner selects one candidate at a time. Repeat with
            # prior picks excluded so two filings in one poll are both seen.
            eligible = set()
            while plan.candidate is not None:
                eligible.add(plan.candidate.event_id)
                plan = self._plan(scope, excluded | eligible, window, completed, first_gap_from=gap)
            discovered = group["items"]
            if overflow is not None:
                # Keep the normal SEC-order window intact and discover at
                # most one extra eligible filing per issuer in this poll.
                discovered = [*discovered, overflow]
                eligible.add(overflow["filing_id"])
                issuers[-1]["state"] = WatchState.REQUIRES_SOURCE_VERIFICATION.value
            for item in discovered:
                event = item["filing_id"]
                published = _instant(item["published_at"], date_allowed=True)
                cutoff = recent_from if group["status"] == "unseen" else _instant(window)
                if event in items or (published < cutoff and event not in eligible):
                    continue
                monthly = cik == _TSM_CIK and self.monthly_documents is not None and _tsm_monthly_filing(item) is not None
                kind = notice_kinds.get(event)
                document_only = monthly or (item["form"] == "8-K" and kind not in {None, "earnings_release"})
                items[event] = {"symbol": group["symbols"][0], "event_id": event, "form": item["form"],
                                "published_at": item["published_at"], "source_url": item["primary_url"],
                                "status": "pending" if event in eligible and not document_only else "filing_available"}
        for event, kind in notice_kinds.items():
            if event in items:
                items[event]["notice_kind"] = kind
        ordered = sorted(items.values(), key=lambda item: (item["published_at"], item["event_id"]), reverse=True)
        # Keep pending work until its durable admission is resolved. Prefer
        # identified earnings and periodic filings if the checkpoint is full.
        ordered.sort(key=lambda item: (item["status"] == "pending", _admission_priority(item)), reverse=True)
        checked_count = sum(issuer["checked_at"] is not None for issuer in issuers)
        checked = {"started_at": started, "last_checked_at": completed,
                "next_check_at": _stamp(_instant(completed) + (
                    WATCH_INTERVAL if checked_count == len(issuers) else RETRY_INTERVAL)),
                "status": "active" if checked_count else "check_failed",
                "baseline": next_baseline, "issuers": issuers, "items": ordered[:MAX_ITEMS]}
        if first_gaps:
            checked["first_check_gaps"] = first_gaps
        if verified_checks:
            checked["last_verified_checks"] = verified_checks
        for key in ("tsm_monthly_revenue", "tsm_monthly_attempt", "tsm_monthly_revenue_history"):
            if key in state:
                checked[key] = state[key]
        if any(issuer["cik"] == _TSM_CIK and issuer["checked_at"] is not None for issuer in issuers):
            self._retain_tsm_monthly(checked, monthly_candidates)
        self._retain_current_reports(checked, now=current_time)
        return checked

    def _retain_current_reports(self, state, *, now):
        if self.current_report_documents is None:
            return
        fresh_issuers = {issuer["cik"] for issuer in state["issuers"] if issuer["checked_at"] is not None}
        if not fresh_issuers:
            return
        candidates = sorted(state["items"], key=lambda item: (item["published_at"], item["event_id"]), reverse=True)
        attempts_this_check = 0
        for item in candidates:
            source = filing_candidate(item)
            attempts = item.get("current_report_attempts", 0)
            if (source is None or source.cik not in fresh_issuers or "current_report" in item or attempts >= 3
                    or _instant(source.published_at, date_allowed=True) < now - timedelta(days=14)):
                continue
            policy = self.policies.get(source.cik)
            if policy is None or not policy.template.source_permissions.permits_model(self.now()):
                continue
            attempts_this_check += 1
            item["current_report_attempts"] = attempts + 1
            try:
                response, retrieved = self.current_report_documents._acquire(item["source_url"], published_at=source.published_at,
                                                                           max_bytes=MAX_CURRENT_REPORT_BYTES)
            except DocumentError:
                pass
            else:
                item["current_report_attempts"] = 3
                report = extract_current_report(item, response, retrieved_at=retrieved)
                if report is not None and policy.template.source_permissions.permits_model(self.now()):
                    item["current_report"] = {"expires_at": policy.template.source_permissions.expires_at, "facts": report}
                    if item["status"] in {"pending", "needs_source_selection"}:
                        item["status"] = "filing_available"
            if attempts_this_check == 3:
                break

    def _retain_tsm_monthly(self, state, candidates):
        policy = self.policies.get(_TSM_CIK)
        # Use the same private source window as the periodic brief policy. The
        # receipt contains factual amounts and a link, with no excerpt or model.
        if not candidates or policy is None or not policy.template.source_permissions.permits_model(self.now()):
            return
        candidates.sort(key=lambda filing: _instant(filing.published_at, date_allowed=True), reverse=True)
        filing = candidates[0]
        if len(candidates) > 1 and _instant(candidates[1].published_at, date_allowed=True) == _instant(filing.published_at, date_allowed=True):
            return
        previous = state.get("tsm_monthly_revenue", {}).get("filing")
        if previous is not None and _instant(previous["published_at"], date_allowed=True) >= _instant(filing.published_at, date_allowed=True):
            return
        prior_attempt = state.get("tsm_monthly_attempt", {})
        attempts = prior_attempt.get("attempts", 0) if prior_attempt.get("event_id") == filing.filing_id else 0
        if attempts >= 3 or (attempts and prior_attempt.get("complete")):
            return
        source_url = filing.document_url(filing.primary_filename)
        attempt = {"event_id": filing.filing_id, "attempts": attempts + 1, "complete": False}
        state["tsm_monthly_attempt"] = attempt
        try:
            response, retrieved = self.monthly_documents._acquire(source_url, published_at=filing.published_at,
                                                                 max_bytes=MAX_TSM_MONTHLY_BYTES)
            report = extract_tsm_monthly_revenue(filing, response, retrieved_at=retrieved)
        except DocumentError:
            return  # Retry a transport failure on at most two subsequent checks.
        attempt["complete"] = True
        if report is None or not policy.template.source_permissions.permits_model(self.now()):
            return

        self.retain_tsm_monthly_history(state, [report])
        state["tsm_monthly_revenue"] = _tsm_monthly_receipt(report, policy.template.source_permissions.expires_at)

    def retain_tsm_monthly_history(self, state, reports):
        """Merge parsed official reports while the filing worker owns the checkpoint."""
        policy = self.policies.get(_TSM_CIK)
        if policy is None or not policy.template.source_permissions.permits_model(self.now()):
            return
        expiry = policy.template.source_permissions.expires_at
        candidates = [*self._stored_tsm_monthly_history(state), state.get("tsm_monthly_revenue"),
                      *(_tsm_monthly_receipt(report, expiry) for report in reports if report.source.cik == _TSM_CIK)]
        by_month = {}
        for retained in candidates:
            filing = self._project_tsm_monthly_receipt(retained)
            key = _monthly_receipt_key(filing)
            if key is None:
                continue
            month, published = key
            previous = by_month.get(month)
            if previous is None or published >= previous[0]:
                by_month[month] = published, retained
        state["tsm_monthly_revenue_history"] = [by_month[month][1] for month in sorted(by_month, reverse=True)[:TSM_MONTHLY_HISTORY_LIMIT]]

    @staticmethod
    def _stored_tsm_monthly_history(state):
        history = state.get("tsm_monthly_revenue_history")
        return history[:TSM_MONTHLY_HISTORY_LIMIT] if isinstance(history, list) else []

    def _project_tsm_monthly(self, state):
        return self._project_tsm_monthly_receipt(state.get("tsm_monthly_revenue"))

    def _project_tsm_monthly_receipt(self, retained):
        policy = self.policies.get(_TSM_CIK)
        if policy is None or not isinstance(retained, dict):
            return None
        at = self.now()
        try:
            expiry = retained["expires_at"]
            if policy.template.source_permissions.permits_model(at) and (expiry is None or _instant(at) < _instant(expiry)):
                return retained["filing"]
        except (KeyError, TypeError, ValueError):
            pass
        return None

    def _plan(self, receipt, excluded, window, completed, *, first_gap_from=None):
        return plan_filing_watch(receipt, policies=self.policies, retained_events=excluded,
                                 attempted_events=frozenset(), published_from=window, as_of=completed,
                                 open_ended=self.open_ended, first_gap_from=first_gap_from).issuers[0]

    def _existing(self, assistant, item, *, version_ids=None):
        """Verify exact retained briefs, including versions outside the latest three."""
        cik = COMPANY_BY_SYMBOL[item["symbol"]]["cik"]
        if version_ids is None:
            with PilotStore(self.research_db, read_only=True) as store:
                version_ids = store.connection.execute(
                    "SELECT r.id FROM research r WHERE r.company_id=? AND json_extract(r.snapshot,'$.packet.event_id')=? "
                    "AND NOT EXISTS (SELECT 1 FROM publications p WHERE p.version_id=r.id) ORDER BY r.rowid DESC LIMIT 5",
                    (cik, item["event_id"]),
                ).fetchall()
        for (identifier,) in version_ids:
            try:
                draft = assistant.owner.draft(item["symbol"], identifier)
            except ValueError:
                continue
            if draft["event_id"] == item["event_id"]:
                return identifier
        return None

    def _admit(self, assistant, item):
        """Try to submit a research job for a pending filing; return the item's new status.

        Returns `ready`, `admitted`, `pending` (retry next tick), `budget_exhausted` or
        `needs_source_selection`. Shares the assistant's admission lock with explicit Create.
        """
        if self._existing(assistant, item):
            return "ready"
        # Share admission ordering with explicit Create.
        with assistant._admission_lock:
            if assistant.jobs.research_for_filing(item["event_id"]):
                return "admitted"
            if assistant._closing:
                return "pending"
            if not assistant.admission_active():
                return "budget_exhausted"
            policy = self.policies.get(COMPANY_BY_SYMBOL[item["symbol"]]["cik"])
            if policy is None or policy.rule_for(item["form"]) is None:
                return "needs_source_selection"
            balance = self.budget_snapshot()["remaining_usd"]
            if balance < policy.template.execution.maximum_cost_usd:
                return "budget_exhausted"
            latest = None
            for summary in assistant.owner.drafts(item["symbol"])["items"]:
                try:
                    assistant.owner.draft(item["symbol"], summary["version_id"])
                except ValueError:
                    continue
                latest = summary["version_id"]
                break
            try:
                assistant.submit_research({
                    "request_id": filing_watch_request_id(item["event_id"]),
                    "symbol": item["symbol"], "filing_id": item["event_id"],
                    "previous_version_id": latest,
                }, watch_filing={key: item[key] for key in ("form", "published_at", "source_url")})
            except JobCapacity:
                return "pending"
            return "admitted"

    def _retry(self, assistant, item):
        """Submit one retry for an admitted filing whose single job is eligible under `filing_watch_retry_parent`."""
        event_id, symbol = item["event_id"], item["symbol"]
        policy = self.policies.get(COMPANY_BY_SYMBOL[symbol]["cik"])
        if (policy is None or policy.rule_for(item["form"]) is None
                or not policy.template.source_permissions.permits_model(self.now())
                or (item["form"] == "8-K" and item.get("notice_kind") not in {None, "earnings_release"})):
            return
        with assistant._admission_lock:
            jobs = assistant.jobs.research_for_filing(event_id)
            if (len(jobs) != 1 or not filing_watch_retry_parent(jobs[0], event_id=event_id, symbol=symbol,
                    policy_fingerprint=policy.fingerprint, admission_fingerprint=policy.admission_fingerprint(event_id), now=self.now())
                    or not assistant.admission_active() or self._existing(assistant, item)
                    or self.budget_snapshot()["remaining_usd"] < policy.template.execution.maximum_cost_usd):
                return
            try:
                assistant.submit_watch_retry(parent=jobs[0], symbol=symbol, filing_id=event_id,
                    form=item["form"], published_at=item["published_at"], source_url=item["source_url"])
            except (JobCapacity, JobConflict):
                return

    def tick(self, assistant):
        """Run one watch step: poll the SEC if due (or if watch symbols were added), then admit or retry work.

        Pending items are admitted in priority order (periodic reports and earnings
        releases first); the checkpoint is saved after each status change.
        """
        state = self._load()
        known = {symbol for issuer in state["issuers"] for symbol in issuer["symbols"]}
        added_issuers = any(symbol not in known for batch in WATCH_BATCHES for symbol in batch)
        if added_issuers or state["next_check_at"] is None or _instant(self.now()) >= _instant(state["next_check_at"]):
            state = self._checked(state)
            self._save(state)
        # Apply the same stable priority when restarting with pending work.
        # Receipt order and the durable worker's existing jobs are independent.
        for item in sorted(state["items"], key=_admission_priority, reverse=True):
            if item["status"] == "pending":
                item["status"] = self._admit(assistant, item)
                if item["status"] != "pending":
                    self._save(state)
            elif item["status"] == "admitted":
                self._retry(assistant, item)

    def retain_earnings(self, report: EarningsHeadline, *, expires_at):
        """Called by the same worker after verifying the exact watched exhibit."""
        if not isinstance(report, EarningsHeadline):
            return
        filing = report.source.filing
        state = self._load()
        item = next((row for row in state["items"] if row["event_id"] == filing.filing_id), None)
        if (item is None or item["form"] != "8-K" or item["symbol"] not in EARNINGS_ARCHIVE_SYMBOLS
                or item["published_at"] != filing.published_at
                or item["source_url"] != filing.document_url(filing.primary_filename)
                or report.scale != 1_000_000):
            return

        receipt = {"expires_at": expires_at, **earnings_figures(report)}
        if "eps" in receipt and _verified_eps(item, receipt["revenue"], receipt["eps"], _instant(self.now())) is None:
            del receipt["eps"]
        if "outlook" in receipt and verified_outlook(item["symbol"], item["published_at"], receipt["revenue"],
                                                    receipt["outlook"], _instant(self.now())) is None:
            del receipt["outlook"]
        if "cash_distribution" in receipt and verified_cash_distribution(item["symbol"], item["published_at"], receipt["revenue"],
                                                                          receipt["cash_distribution"], _instant(self.now())) is None:
            del receipt["cash_distribution"]
        if "guidance" in receipt and verified_broadcom_guidance(item["symbol"], item["published_at"], receipt["revenue"],
                                                               receipt["guidance"], _instant(self.now())) is None:
            del receipt["guidance"]
        if item.get("earnings") != receipt:
            item["earnings"] = receipt
            self._save(state)

    def _snapshot_versions(self, items):
        """One ID-only lookup, with the same five private candidates per event."""
        if not items:
            return {}
        pairs = {(COMPANY_BY_SYMBOL[item["symbol"]]["cik"], item["event_id"]) for item in items}
        placeholders = ",".join("(?,?)" for _ in pairs)
        parameters = tuple(value for pair in sorted(pairs) for value in pair)
        with PilotStore(self.research_db, read_only=True) as store:
            rows = store.connection.execute(f"""
                WITH watched(cik,event_id) AS (VALUES {placeholders}),
                     retained AS (
                         SELECT json_extract(r.snapshot,'$.packet.event_id') AS event_id, r.id,
                                row_number() OVER (
                                    PARTITION BY r.company_id,json_extract(r.snapshot,'$.packet.event_id')
                                    ORDER BY r.rowid DESC
                                ) AS position
                         FROM research r
                         WHERE r.company_id IN (SELECT cik FROM watched)
                           AND CASE WHEN typeof(r.snapshot)='text'
                                    AND length(CAST(r.snapshot AS BLOB))<=? AND json_valid(r.snapshot)
                                    THEN json_extract(r.snapshot,'$.packet.event_id') END IN (
                                        SELECT event_id FROM watched WHERE cik=r.company_id
                                    )
                           AND NOT EXISTS (SELECT 1 FROM publications p WHERE p.version_id=r.id)
                     )
                SELECT event_id,id FROM retained WHERE position<=5 ORDER BY event_id,position
                """, (*parameters, MAX_SNAPSHOT_BYTES)).fetchall()
        versions = {}
        for event_id, identifier in rows:
            versions.setdefault(event_id, []).append((identifier,))
        return versions

    def _reported_figures(self, item, monthly, read_at, archived):
        figures = {}
        retained = item.get("current_report")
        if isinstance(retained, dict):
            policy = self.policies.get(COMPANY_BY_SYMBOL[item["symbol"]]["cik"])
            try:
                expiry = retained["expires_at"]
                if (policy is not None and policy.template.source_permissions.permits_model(_stamp(read_at))
                        and (expiry is None or read_at < _instant(expiry))):
                    facts = verified_current_report(item, retained.get("facts"), read_at=read_at)
                    if facts is not None:
                        figures["reported_current_event"] = facts
            except (KeyError, TypeError, ValueError):
                pass
        if monthly is not None and item["event_id"] == monthly["event_id"] and item["source_url"] == monthly["source_url"]:
            figures["reported_monthly_revenue"] = monthly["reported_monthly_revenue"]
        earnings = item.get("earnings")
        if isinstance(earnings, dict) and {"expires_at", "revenue"} <= earnings.keys() <= {
            "expires_at", "revenue", "eps", "outlook", "guidance", "cash_distribution", "operating_income",
        }:
            policy = self.policies.get(COMPANY_BY_SYMBOL[item["symbol"]]["cik"])
            if policy is not None:
                expiries = (earnings["expires_at"], policy.template.source_permissions.expires_at)
                try:
                    if all(expiry is None or read_at < _instant(expiry) for expiry in expiries):
                        figures["reported_revenue"] = earnings["revenue"]
                        if "eps" in earnings:
                            eps = _verified_eps(item, earnings["revenue"], earnings["eps"], read_at)
                            if eps is not None:
                                figures["reported_eps"] = eps
                        if income := verified_operating_income(item["symbol"], item["published_at"], earnings["revenue"],
                                                               earnings.get("operating_income"), read_at):
                            figures["reported_operating_income"] = income
                        if outlook := verified_outlook(item["symbol"], item["published_at"], earnings["revenue"],
                                                       earnings.get("outlook"), read_at):
                            figures["reported_outlook"] = outlook
                        if distribution := verified_cash_distribution(item["symbol"], item["published_at"], earnings["revenue"],
                                                                      earnings.get("cash_distribution"), read_at):
                            figures["reported_cash_distribution"] = distribution
                        if guidance := verified_broadcom_guidance(item["symbol"], item["published_at"], earnings["revenue"],
                                                                  earnings.get("guidance"), read_at):
                            figures["reported_guidance"] = guidance
                except (TypeError, ValueError):
                    pass
        if archived is not None and all(item[key] == archived[key] for key in ("symbol", "form", "published_at", "source_url")):
            if "reported_revenue" not in figures:
                figures["reported_revenue"] = archived["reported_revenue"]
                eps = _verified_eps(item, figures["reported_revenue"], archived.get("reported_eps"), read_at)
                if eps is not None:
                    figures["reported_eps"] = eps
            has_same_periods = all(figures["reported_revenue"].get(period) == archived["reported_revenue"].get(period)
                                   for period in ("current", "prior"))
            if has_same_periods and "reported_operating_income" not in figures and (income := verified_operating_income(
                    item["symbol"], item["published_at"], figures["reported_revenue"], archived.get("reported_operating_income"), read_at)):
                figures["reported_operating_income"] = income
            if has_same_periods and "reported_outlook" not in figures and (outlook := verified_outlook(
                    item["symbol"], item["published_at"], figures["reported_revenue"], archived.get("reported_outlook"), read_at)):
                figures["reported_outlook"] = outlook
            if has_same_periods and "reported_cash_distribution" not in figures and (distribution := verified_cash_distribution(
                    item["symbol"], item["published_at"], figures["reported_revenue"], archived.get("reported_cash_distribution"), read_at)):
                figures["reported_cash_distribution"] = distribution
            if has_same_periods and "reported_guidance" not in figures and (guidance := verified_broadcom_guidance(
                    item["symbol"], item["published_at"], figures["reported_revenue"], archived.get("reported_guidance"), read_at)):
                figures["reported_guidance"] = guidance
        return figures

    def _visible_items(self, assistant, state, monthly, read_at):
        """Pick up to 30 items to show: the newest notices plus the newest ready draft and newest reported figure."""
        def filing_order(item):
            return item["published_at"], item["event_id"]

        ordered = sorted(state["items"], key=filing_order, reverse=True)[:MAX_ITEMS]
        versions = self._snapshot_versions(ordered)
        archived = {}
        if self.read_earnings_archive is not None:
            ciks = {COMPANY_BY_SYMBOL[item["symbol"]]["cik"] for item in ordered if item["form"] == "8-K"}
            archived = {row["event_id"]: row for cik in ciks for row in self.read_earnings_archive(cik)}
        recent, featured = [], {}
        found_ready = found_figure = False
        for index, item in enumerate(ordered):
            if index >= VISIBLE_ITEMS and found_ready and found_figure:
                break
            figures = self._reported_figures(item, monthly, read_at, archived.get(item["event_id"]))
            has_figure = any(figures.values()) and not found_figure
            if index >= VISIBLE_ITEMS and found_ready and not has_figure:
                continue
            event = item["event_id"]
            version = self._existing(assistant, item, version_ids=versions.get(event, ()))
            is_ready = version is not None and not found_ready
            if index < VISIBLE_ITEMS or is_ready or has_figure:
                projected = {key: value for key, value in item.items()
                             if key not in {"earnings", "reported_eps", "reported_outlook", "reported_guidance", "reported_cash_distribution",
                                            "current_report", "current_report_attempts"}}
                projected.update(figures, version_id=version)
                if index < VISIBLE_ITEMS:
                    recent.append(projected)
                if is_ready or has_figure:
                    featured[event] = projected
            found_ready |= is_ready
            found_figure |= has_figure

        # Reserve one slot per missing type, then keep the newest remaining notices.
        visible = list(featured.values())
        visible.extend(item for item in recent if item["event_id"] not in featured)
        return sorted(visible[:VISIBLE_ITEMS], key=filing_order, reverse=True)

    def snapshot(self, assistant):
        """Return the `owner-filing-watch-v1` receipt from the checkpoint without contacting the SEC.

        Item status is re-derived from retained drafts and job state; budget status is
        `exhausted` when the balance is below the cheapest policy's maximum run cost.
        """
        state = self._load()
        monthly = self._project_tsm_monthly(state)
        items = self._visible_items(assistant, state, monthly, _instant(self.now()))
        for item in items:
            status = item["status"]
            version = item["version_id"]
            jobs = assistant.jobs.research_for_filing(item["event_id"]) if version is None else ()
            if version is not None:
                status = "ready"
            elif jobs:
                job = jobs[0]
                status = job.state if job.state in {"queued", "running"} else "failed"
                if job.error_code in {"needs_source_selection", "source_changed", "budget_exhausted"}:
                    status = "budget_exhausted" if job.error_code == "budget_exhausted" else "needs_source_selection"
            elif status in {"admitted", "ready"}:
                status = "filing_available"
            elif status == "pending":
                status = "queued"
            if "reported_current_event" in item and status in {"needs_source_selection", "budget_exhausted", "failed"}:
                status = "filing_available"
            item["status"] = status
        try:
            balance = self.budget_snapshot()["remaining_usd"]
            threshold = min((policy.template.execution.maximum_cost_usd for policy in self.policies.values()), default=0)
            budget_status = "available" if balance > 0 and balance >= threshold else "exhausted"
        except (ValueError, OSError):
            balance, budget_status = None, "unavailable"
        response = {"schema_version": "owner-filing-watch-v1", "last_checked_at": state["last_checked_at"],
                "next_check_at": state["next_check_at"], "status": state["status"], "issuers": state["issuers"],
                "items": items, "budget_status": budget_status,
                "budget_remaining_usd": str(balance) if balance is not None else None}
        if monthly is not None:
            response["tsm_monthly_revenue"] = monthly
        history = [filing for retained in self._stored_tsm_monthly_history(state)
                   if (filing := self._project_tsm_monthly_receipt(retained)) is not None]
        if history:
            response["tsm_monthly_revenue_history"] = history
        return response
