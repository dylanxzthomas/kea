"""Plan private filing follow-ups from verified metadata without starting work.

Design: docs/design/monitoring-and-alerts.md
"""
from collections.abc import Mapping
from dataclasses import dataclass
from enum import Enum
import re

from .disclosure_check import _instant, parse_baseline
from .documents import validate_filing_url
from .owner_auto_generation import AutoIssuerPolicy, MAX_ISSUER_POLICIES
from .research_api import (
    COMPANIES_BY_CIK, COMPANY_BY_SYMBOL, FORMS, ResearchError, filing_url, valid_filing_date, valid_iso_timestamp,
)
from .source_documents import FilingIdentity, SourceDocumentError


_FILING_ID = re.compile(r"sec:([0-9]{10}):([0-9]{10}-[0-9]{2}-[0-9]{6})\Z")
_SCOPE = "at_most_100_supported_recent_filings_per_issuer"


class FilingWatchError(ValueError):
    """The plan does not have trustworthy filing, policy or clock inputs."""


class WatchState(str, Enum):
    """Outcome of planning one issuer's filing watch."""
    BASELINE = "baseline"
    CHECK_FAILED = "check_failed"
    UNVERIFIED_OBSERVATION = "unverified_observation"
    QUIET = "quiet"
    POLICY_UNAVAILABLE = "policy_unavailable"
    NO_ELIGIBLE_FILING = "no_eligible_filing"
    REQUIRES_SOURCE_VERIFICATION = "requires_source_verification"


@dataclass(frozen=True)
class WatchCandidate:
    """A newly observed filing that matches a selection rule and may justify research."""
    filing: FilingIdentity
    rule_id: str
    document_scope: str
    metadata_retrieved_at: str

    @property
    def event_id(self):
        return self.filing.filing_id


@dataclass(frozen=True)
class IssuerWatchPlan:
    """Plan result for one issuer CIK: its state and, at most, one candidate filing."""
    cik: str
    symbols: tuple[str, ...]
    state: WatchState
    candidate: WatchCandidate | None = None


@dataclass(frozen=True)
class FilingWatchPlan:
    """Plan for all issuers over the window from `published_from` to `as_of`."""
    published_from: str
    as_of: str
    issuers: tuple[IssuerWatchPlan, ...]


def _clock(value):
    if not valid_iso_timestamp(value):
        raise FilingWatchError("Use an explicit timezone-aware planning or observation clock.")
    try:
        return _instant(value)
    except (ValueError, OverflowError) as exc:
        raise FilingWatchError("Use a valid planning or observation clock.") from exc


def _identity(value):
    match = _FILING_ID.fullmatch(value) if isinstance(value, str) else None
    if match is None or match[1] not in COMPANIES_BY_CIK:
        raise FilingWatchError("Use exact known-issuer SEC filing identities.")
    return match.groups()


def _candidate(group, cik, window_start, retrieved, excluded, policy, *, strictly_after=None):
    possible = []
    seen = set()
    for item in group["items"]:
        if not isinstance(item, dict) or set(item) != {"filing_id", "form", "published_at", "primary_url"}:
            raise FilingWatchError("A closed official filing descriptor is required.")
        event, form = item["filing_id"], item["form"]
        issuer, accession = _identity(event)
        value = item["published_at"]
        # A date-only filing can prove the bound only when its calendar day
        # begins inside the window. Keep the actual precision in the plan.
        published = _instant(value) if valid_filing_date(value) else _clock(value)
        if (issuer != cik or event in seen or not isinstance(form, str)
                or form not in FORMS or published > retrieved):
            raise FilingWatchError("The filing descriptor conflicts with its issuer or observation.")
        seen.add(event)
        url = validate_filing_url(item["primary_url"])
        filename = url.rsplit("/", 1)[-1]
        if url != filing_url(cik, accession, filename):
            raise FilingWatchError("The filing URL must bind to its exact accession.")
        rule = policy.rule_for(form)
        if (published < window_start or (strictly_after is not None and published <= strictly_after)
                or event in excluded or rule is None):
            continue
        try:
            filing = FilingIdentity(cik, accession, form, filename, value)
        except SourceDocumentError:
            # An official metadata descriptor can point to an unsupported document type.
            continue
        possible.append((published, accession, WatchCandidate(
            filing, rule.rule_id, rule.document_scope, group["metadata_retrieved_at"],
        )))
    if not seen.issubset(group["current_filing_ids"]):
        raise FilingWatchError("A new filing must occur in the current issuer snapshot.")
    return max(possible, key=lambda option: option[:2])[-1] if possible else None


def plan_filing_watch(
    receipt: dict,
    *,
    policies: Mapping[str, AutoIssuerPolicy],
    retained_events: frozenset[str],
    attempted_events: frozenset[str],
    published_from: str,
    as_of: str,
    open_ended: bool = False,
    first_gap_from: str | None = None,
) -> FilingWatchPlan:
    """Select one metadata candidate per issuer for a future layout preflight.

    Use the complete retained SEC event set and the complete set of pending,
    failed or charged attempts, including unresolved holds from prior windows.
    For a previously unverified first check, first_gap_from limits recovery
    to filings published after that issuer's original attempt began.
    This function accepts the output of the server's bounded disclosure check.
    It does not admit work or claim that a document matches the curated layout.
    """
    window_start, now = _clock(published_from), _clock(as_of)
    gap_start = _clock(first_gap_from) if first_gap_from is not None else None
    if window_start > now or (gap_start is not None and not window_start <= gap_start <= now):
        raise FilingWatchError("The publication window must start on or before the planning time.")
    if (not isinstance(policies, Mapping) or len(policies) > MAX_ISSUER_POLICIES
            or any(not isinstance(policy, AutoIssuerPolicy) or policy.cik != cik for cik, policy in policies.items())):
        raise FilingWatchError("An issuer-keyed map of curated policies is required.")
    if type(retained_events) is not frozenset or type(attempted_events) is not frozenset:
        raise FilingWatchError("Supply complete immutable sets of retained and attempted SEC events.")
    excluded = retained_events | attempted_events
    for event in excluded:
        _identity(event)

    try:
        return _plan(receipt, policies, excluded, published_from, as_of, window_start, now, open_ended, gap_start)
    except FilingWatchError:
        raise
    except (KeyError, TypeError, ValueError, OverflowError, ResearchError) as exc:
        raise FilingWatchError("The bounded disclosure receipt is invalid.") from exc


def _plan(receipt, policies, excluded, published_from, as_of, window_start, now, open_ended, gap_start):
    if (not isinstance(receipt, dict) or receipt.get("schema") != "sec-disclosure-check-v1"
            or receipt.get("scope") != _SCOPE or type(receipt.get("results")) is not list
            or not 1 <= len(receipt["results"]) <= 5):
        raise FilingWatchError("A bounded server disclosure-check receipt is required.")
    ciks = {group["company_cik"] for group in receipt["results"]}
    if len(ciks) != len(receipt["results"]) or not ciks <= COMPANIES_BY_CIK.keys():
        raise FilingWatchError("The receipt must contain distinct known issuers.")
    current_baseline = parse_baseline(receipt["next_baseline"], ciks)
    issuers = []
    symbol_count = 0
    for group in receipt["results"]:
        cik, raw_symbols = group["company_cik"], group["symbols"]
        if (type(raw_symbols) is not list or not 1 <= len(raw_symbols) <= 5
                or len(set(raw_symbols)) != len(raw_symbols)
                or any(symbol not in COMPANY_BY_SYMBOL or COMPANY_BY_SYMBOL[symbol]["cik"] != cik for symbol in raw_symbols)):
            raise FilingWatchError("Watch aliases must belong to one exact issuer.")
        symbol_count += len(raw_symbols)
        if symbol_count > 5:
            raise FilingWatchError("A disclosure receipt supports at most five watched symbols.")
        candidate, state = _issuer_plan(group, cik, current_baseline, policies.get(cik), excluded, as_of, window_start, now,
                                        open_ended, gap_start)
        issuers.append(IssuerWatchPlan(cik, tuple(raw_symbols), state, candidate))
    return FilingWatchPlan(published_from, as_of, tuple(issuers))


def _issuer_plan(group, cik, baseline, policy, excluded, as_of, window_start, now, open_ended, gap_start):
    status = group["status"]
    if status == "failed":
        return None, WatchState.CHECK_FAILED
    if status not in ("unseen", "new_to_baseline", "no_new_within_window"):
        raise FilingWatchError("The disclosure observation status is unsupported.")
    if (type(group["items"]) is not list or len(group["items"]) > 100
            or (status != "unseen" and bool(group["items"]) != (status == "new_to_baseline"))
            or group["current_filing_ids"] != list(baseline[cik])):
        raise FilingWatchError("The disclosure status conflicts with its bounded issuer snapshot.")
    retrieved = _clock(group["metadata_retrieved_at"])
    started, completed = _clock(group["attempt_started_at"]), _clock(group["attempt_completed_at"])
    if not started <= completed <= now or retrieved > completed:
        raise FilingWatchError("The receipt clocks conflict with the planning time.")
    fresh_since = max(started, window_start)
    if status == "unseen" and gap_start is not None:
        fresh_since = max(fresh_since, gap_start)
    if (group["acquisition"] != "network" or group["source_checked_at"] != group["metadata_retrieved_at"]
            or retrieved < fresh_since):
        return None, WatchState.UNVERIFIED_OBSERVATION
    if status == "unseen" and gap_start is None:
        return None, WatchState.BASELINE
    if status == "no_new_within_window":
        return None, WatchState.QUIET
    if (policy is None or now < _clock(policy.template.period_start)
            or (not open_ended and now >= _clock(policy.template.period_end))
            or not policy.template.source_permissions.permits_model(as_of)):
        return None, WatchState.POLICY_UNAVAILABLE
    eligible_from = gap_start if status == "unseen" else None
    candidate = _candidate(group, cik, window_start, retrieved, excluded, policy, strictly_after=eligible_from)
    if candidate is not None:
        return candidate, WatchState.REQUIRES_SOURCE_VERIFICATION
    return None, WatchState.BASELINE if status == "unseen" else WatchState.NO_ELIGIBLE_FILING
