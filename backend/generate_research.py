"""Explicit local operator source-to-draft generation. Default CLI is dry-run.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass, fields
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
import json
import os
from pathlib import Path
import re
import sys

from .budget import PilotBudgetLedger
from .documents import DocumentClient, MAX_NORMALIZED_CHARACTERS
from .evidence_adapter import VerifiedSourceMetadata, adapt_document
from .financial_context import FinancialContext, bind_financial_context, parse_financial_context
from .model_provider import OpenAIResearchProvider, RateCard, REASONING_EFFORTS
from .research import ExecutionLimits, ResearchPacket, SourcePermissions, run_research
from .research_api import COMPANY_BY_SYMBOL, SECClient, validate_user_agent
from .source_selection import RecentFilingService
from .source_documents import (DocumentWindow, ExhibitSelection, acquire_current, parse_context_window,
                               parse_exhibit_selection, validate_current_windows)
from .storage import PilotStore

CONFIG_SCHEMA = "operator-generation-v1"
MAX_CONFIG_BYTES = 16_000


class GenerationError(ValueError):
    """Raised when a generation config or its preflight checks are invalid."""
    pass


def utc_now():
    """Current UTC time as an ISO-8601 string to the second, with a Z suffix."""
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def _text(value, maximum):
    if not isinstance(value, str) or not value.strip() or len(value) > maximum or len(value.encode()) > maximum*4:
        raise GenerationError("Configuration text is missing or oversized.")
    return value


def _money(value):
    if not isinstance(value, str) or len(value) > 80:
        raise GenerationError("Money/rates must be bounded exact decimal strings.")
    try:
        number = Decimal(value)
        if not number.is_finite() or number < 0 or abs(number.adjusted()) > 100:
            raise InvalidOperation()
        return number
    except InvalidOperation:
        raise GenerationError("Money/rates must be bounded finite nonnegative decimals.") from None


def _stamp(value):
    if not isinstance(value, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z", value):
        raise GenerationError("Budget dates require UTC timestamps with second precision.")
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        raise GenerationError("Budget date is invalid.") from None


def _shape(value, expected, optional=()):
    if not isinstance(value, dict) or set(expected) - value.keys() or value.keys() - set(expected) - set(optional):
        raise GenerationError("Configuration has missing, duplicate or unknown fields.")
    return value


def _pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise GenerationError("Configuration contains duplicate fields.")
        result[key] = value
    return result


@dataclass(frozen=True)
class BaselineSource:
    """An explicitly selected earlier filing, not an assumed comparable metric."""
    filing_id: str
    start_character: int = 0
    maximum_excerpt_characters: int = 3000

    def __post_init__(self):
        if not isinstance(self.filing_id, str) or not re.fullmatch(r"sec:[0-9]{10}:[0-9]{10}-[0-9]{2}-[0-9]{6}", self.filing_id, re.ASCII):
            raise GenerationError("Supply an exact canonical baseline filing ID.")
        if type(self.start_character) is not int or not 0 <= self.start_character < MAX_NORMALIZED_CHARACTERS:
            raise GenerationError("Choose an integer baseline excerpt start from 0 to 2,999,999.")
        if type(self.maximum_excerpt_characters) is not int or not 200 <= self.maximum_excerpt_characters <= 6000:
            raise GenerationError("Choose a baseline excerpt bound from 200 to 6,000 characters.")


@dataclass(frozen=True)
class GenerationConfig:
    """Validated operator config for one research generation run.

    Binds a supported company and exact filing ID, model and rate card,
    execution limits, budget period and cap, source permissions and excerpt
    windows. Optional baseline, financial context, exhibit and context windows
    are cross-checked so every cited role has a selected source.
    """
    company_symbol: str
    filing_id: str
    call_id: str
    source_permissions: SourcePermissions
    storage_basis: str
    model: str
    rates: RateCard
    execution: ExecutionLimits
    period_start: str
    period_end: str
    cap_usd: Decimal
    maximum_excerpt_characters: int
    start_character: int = 0
    baseline_source: BaselineSource | None = None
    financial_context: FinancialContext | None = None
    source_document: ExhibitSelection | None = None
    current_context: DocumentWindow | None = None
    reasoning_effort: str | None = None
    supporting_context: DocumentWindow | None = None

    def __post_init__(self):
        if self.company_symbol not in COMPANY_BY_SYMBOL:
            raise GenerationError("Company symbol is outside the supported universe.")
        cik = COMPANY_BY_SYMBOL[self.company_symbol]["cik"]
        if not isinstance(self.filing_id, str) or not re.fullmatch(r"sec:"+cik+r":[0-9]{10}-[0-9]{2}-[0-9]{6}", self.filing_id):
            raise GenerationError("Supply an exact canonical filing ID matching the selected company.")
        _text(self.call_id, 200)
        _text(self.storage_basis, 1_000)
        if not isinstance(self.model, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,99}", self.model) or not isinstance(self.rates, RateCard) or self.rates.model != self.model:
            raise GenerationError("An explicit matching model and rate card are required.")
        if not isinstance(self.source_permissions, SourcePermissions) or not isinstance(self.execution, ExecutionLimits):
            raise GenerationError("Explicit permissions and execution limits are required.")
        if self.reasoning_effort is not None and (not isinstance(self.reasoning_effort, str) or self.reasoning_effort not in REASONING_EFFORTS):
            raise GenerationError("Reasoning effort must be none, low or medium when explicitly configured.")
        if _stamp(self.period_start) >= _stamp(self.period_end) or not isinstance(self.cap_usd, Decimal) or not self.cap_usd.is_finite() or self.cap_usd <= 0 or self.execution.maximum_cost_usd > self.cap_usd:
            raise GenerationError("An ordered budget period and adequate positive cap are required.")
        if type(self.maximum_excerpt_characters) is not int or not 200 <= self.maximum_excerpt_characters <= 6_000:
            raise GenerationError("Choose a primary excerpt bound from 200 to 6,000 characters.")
        if type(self.start_character) is not int or not 0 <= self.start_character < MAX_NORMALIZED_CHARACTERS:
            raise GenerationError("Choose an integer primary excerpt start from 0 to 2,999,999.")
        if self.source_document is not None and not isinstance(self.source_document, ExhibitSelection):
            raise GenerationError("An explicit typed source_document is required.")
        if self.supporting_context is not None and self.current_context is None:
            raise GenerationError("supporting_context requires an explicit current_context.")
        if self.current_context is not None:
            if self.baseline_source is not None:
                raise GenerationError("current_context cannot be combined with baseline_source.")
            validate_current_windows((DocumentWindow(self.start_character, self.maximum_excerpt_characters), self.current_context)
                                     + ((self.supporting_context,) if self.supporting_context is not None else ()))
        if self.baseline_source is not None:
            if not isinstance(self.baseline_source, BaselineSource) or not self.baseline_source.filing_id.startswith("sec:" + cik + ":"):
                raise GenerationError("The baseline source must belong to the selected company.")
            if self.baseline_source.filing_id == self.filing_id:
                raise GenerationError("Current and baseline sources must be distinct filings.")
        if self.financial_context is not None:
            if not isinstance(self.financial_context, FinancialContext) or any(f.entity != cik for f in self.financial_context.facts):
                raise GenerationError("Financial context must be explicitly normalized for the selected company.")
            if self.baseline_source is None and any(c.source_role == "baseline" for f in self.financial_context.facts for c in f.citations):
                raise GenerationError("Financial context cites a baseline role without an explicit baseline source.")
            if self.current_context is None and any(c.source_role == "current_context" for f in self.financial_context.facts for c in f.citations):
                raise GenerationError("Financial context cites an unselected current_context role.")


def parse_config(value) -> GenerationConfig:
    """Build a GenerationConfig from parsed operator-generation-v1 JSON; unknown or missing fields raise."""
    _shape(value, {"schema", "company_symbol", "filing_id", "call_id", "source_permissions", "storage_basis", "model", "rates", "execution", "budget", "maximum_excerpt_characters"}, {"start_character", "baseline_source", "financial_context", "source_document", "current_context", "reasoning_effort", "supporting_context"})
    if value["schema"] != CONFIG_SCHEMA:
        raise GenerationError("Unsupported generation configuration version.")
    if "reasoning_effort" in value and (not isinstance(value["reasoning_effort"], str) or value["reasoning_effort"] not in REASONING_EFFORTS):
        raise GenerationError("Reasoning effort must be none, low or medium when explicitly configured.")
    permissions = SourcePermissions(**_shape(value["source_permissions"], {f.name for f in fields(SourcePermissions)}))
    rates = dict(_shape(value["rates"], {"input_per_million", "cached_input_per_million", "output_per_million", "maximum_input_tokens", "cache_write_30m_per_million", "cache_write_12h_per_million"}))
    for key in rates:
        if key != "maximum_input_tokens":
            rates[key] = None if rates[key] is None else _money(rates[key])
    limits = dict(_shape(value["execution"], {f.name for f in fields(ExecutionLimits)}))
    limits["maximum_cost_usd"] = _money(limits["maximum_cost_usd"])
    budget = _shape(value["budget"], {"period_start", "period_end", "cap_usd"})
    baseline = None
    if "baseline_source" in value:
        baseline = BaselineSource(**_shape(value["baseline_source"], {f.name for f in fields(BaselineSource)}))
    context = None
    if "financial_context" in value:
        company = COMPANY_BY_SYMBOL.get(value["company_symbol"])
        if company is None:
            raise GenerationError("Financial context requires a supported company.")
        context = parse_financial_context(value["financial_context"], company_id=company["cik"])
    return GenerationConfig(value["company_symbol"], value["filing_id"], value["call_id"], permissions, value["storage_basis"], value["model"],
                            RateCard(model=value["model"], **rates), ExecutionLimits(**limits), budget["period_start"], budget["period_end"],
                            _money(budget["cap_usd"]), value["maximum_excerpt_characters"], value.get("start_character", 0), baseline, context,
                            parse_exhibit_selection(value["source_document"]) if "source_document" in value else None,
                            parse_context_window(value["current_context"]) if "current_context" in value else None,
                            value.get("reasoning_effort"),
                            parse_context_window(value["supporting_context"]) if "supporting_context" in value else None)


def load_config(path: Path) -> GenerationConfig:
    """Read and parse a config JSON file of at most 16 KB; any error becomes a generic GenerationError."""
    if not path.is_file():
        raise GenerationError("Configuration must be an explicitly supplied regular JSON file.")
    with path.open("rb") as stream:
        raw = stream.read(MAX_CONFIG_BYTES + 1)
    if len(raw) > MAX_CONFIG_BYTES:
        raise GenerationError("Configuration exceeds 16 KB.")
    try:
        parsed = json.loads(raw, object_pairs_hook=_pairs, parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
        return parse_config(parsed)
    except (ValueError, TypeError, KeyError, UnicodeError, RecursionError):
        raise GenerationError("Configuration is invalid; check its exact schema and bounded values.") from None


@dataclass(frozen=True)
class GenerationOutcome:
    """Result of generate(): final state, saved version and packet hash, reservation and reasons."""
    state: str
    version_id: str | None = None
    packet_hash: str | None = None
    reservation_id: str | None = None
    reasons: tuple[str, ...] = ()


def generate(config: GenerationConfig, *, metadata_service, document_client, provider, budget, store,
             now=utc_now, reuse_equivalent=None, reservation_guard=None) -> GenerationOutcome:
    """Compose explicitly injected dependencies; never infer rights or publish."""
    if provider is None or budget is None or store is None:
        return GenerationOutcome("blocked", reasons=("Explicit provider, durable budget and existing research store are required.",))
    if not config.source_permissions.permits_model(now()):
        return GenerationOutcome("blocked", reasons=("Source model-use permission is missing or expired.",))
    if getattr(getattr(provider, "identity", None), "model", None) != config.model:
        return GenerationOutcome("blocked", reasons=("Injected provider does not match the explicitly configured model.",))
    if getattr(provider, "reasoning_effort", None) != config.reasoning_effort:
        return GenerationOutcome("blocked", reasons=("Injected provider does not match the explicitly configured reasoning effort.",))
    try:
        feed = metadata_service.feed([config.company_symbol], "live")
        if not isinstance(feed, dict) or feed.get("mode") != "live" or not isinstance(feed.get("items"), list):
            raise GenerationError("Invalid metadata response.")
        selections = [(config.filing_id, config.start_character, config.maximum_excerpt_characters)]
        if config.baseline_source is not None:
            baseline = config.baseline_source
            selections.append((baseline.filing_id, baseline.start_character, baseline.maximum_excerpt_characters))
        descriptors = []
        # Resolve and validate both descriptors before acquiring either text.
        for filing_id, start, maximum in selections:
            matches = [item for item in feed["items"] if isinstance(item, dict) and item.get("id") == filing_id]
            if len(matches) != 1:
                return GenerationOutcome("blocked", reasons=("An exact requested filing is not uniquely present in the current verified metadata window; no latest-filing guess, single-source fallback or sample was used.",))
            brief = matches[0]
            if brief.get("symbol") != config.company_symbol or brief.get("is_demo") is not False or brief.get("kind") != "filing" or brief.get("coverage") != "metadata_only":
                raise GenerationError("The filing descriptor has incompatible company, mode or coverage.")
            descriptors.append(brief)
        if len(descriptors) == 2:
            def published(item):
                stamp = datetime.fromisoformat(item["published_at"].replace("Z", "+00:00"))
                return stamp.replace(tzinfo=timezone.utc) if stamp.tzinfo is None else stamp.astimezone(timezone.utc)
            if published(descriptors[1]) >= published(descriptors[0]):
                raise GenerationError("The baseline filing must have an earlier publication timestamp than the current filing.")
        acquired = []
        acquired_roles = []
        explicit_current = config.source_document is not None or config.current_context is not None or config.supporting_context is not None
        for position, ((filing_id, start, maximum), brief) in enumerate(zip(selections, descriptors)):
            if position == 0 and explicit_current:
                passages = acquire_current(brief, filing_id=filing_id, company_symbol=config.company_symbol,
                                           start_character=start, maximum_characters=maximum,
                                           source_document=config.source_document, current_context=config.current_context,
                                           document_client=document_client, permissions=config.source_permissions,
                                           supporting_context=config.supporting_context)
                acquired.extend(p.adapted for p in passages)
                acquired_roles.extend(p.role for p in passages)
                continue
            metadata = VerifiedSourceMetadata(filing_id, brief["title"], config.company_symbol, brief["filing_url"], brief["published_at"], False)
            document = document_client.fetch_brief(brief, start_character=start, max_characters=maximum)
            if len(document.text) > maximum:
                raise GenerationError("The source client exceeded an explicitly selected excerpt bound.")
            acquired.append(adapt_document(document, metadata=metadata, permissions=config.source_permissions))
            acquired_roles.append("current" if position == 0 else "baseline")
        adapted = acquired[0]
        if explicit_current:
            if config.supporting_context is not None:
                # Losslessly group identical restrictions only for the new
                # three-passage path. Every distinct range/hash receipt and
                # evidence ID remains separate; old one/two packets stay exact.
                restrictions = {}
                for role, item in zip(acquired_roles, acquired):
                    for limitation in item.limitations:
                        restrictions.setdefault(limitation, []).append(role)
                unknowns = tuple(f"{', '.join(roles)}: {limitation}" for limitation, roles in restrictions.items())
            else:
                unknowns = tuple(f"{role}: {limitation}" for role, item in zip(acquired_roles, acquired) for limitation in item.limitations)
            unknowns += tuple(f"{role} source evidence ID: {item.evidence.id}." for role, item in zip(acquired_roles, acquired)) + (
                "Selected passages are partial source data, not substantive approval of periods, accounting meaning or a financial comparison.",
            )
            if config.supporting_context is not None:
                unknowns += ("current, current_context and supporting_context are three disjoint passages from the same acquired filing/document snapshot, not independent corroboration or an earlier baseline.",)
            elif config.current_context is not None:
                unknowns += ("current and current_context are two passages from the same acquired filing/document snapshot, not independent corroboration or an earlier baseline.",)
        elif len(acquired) == 1:
            unknowns = (*adapted.limitations, "No prior-period source or exhibit was acquired for this generation; do not claim a verified financial comparison.")
        else:
            if acquired[0].evidence.excerpt == acquired[1].evidence.excerpt:
                raise GenerationError("Identical selected excerpts do not add a changed disclosure; choose useful distinct context before spending.")
            # Label every receipt so each window/hash retains its filing role.
            unknowns = tuple(f"{role}: {limitation}" for role, item in zip(("Current source", "Baseline source"), acquired)
                             for limitation in item.limitations) + (
                f"Current source evidence ID: {acquired[0].evidence.id}.",
                f"Baseline source evidence ID: {acquired[1].evidence.id}.",
                "The baseline is an explicitly selected earlier filing, not a verified comparable financial period. No normalized facts or deterministic comparison were supplied; do not claim a verified numerical change.",
                "Two filings may originate from the same event; their inclusion is not independent corroboration. Exhibits, transcripts and complete company research were not acquired.",
            )
        facts, calculations = (), ()
        if config.financial_context is not None:
            roles = {role: item.evidence for role, item in zip(acquired_roles, acquired)}
            facts, calculations = bind_financial_context(config.financial_context, company_id=adapted.company_cik, evidence_by_role=roles)
            unknowns = tuple(item for item in unknowns if not item.startswith("No prior-period source or exhibit") and not item.startswith("The baseline is an explicitly selected earlier filing")) + (
                "Selected actual figures and year-over-year calculations were explicitly normalized by the operator, not extracted by the model. Citation/value/arithmetic checks do not prove table headers, metric definitions, period or accounting meaning; substantive source review is still required.",
            )
        packet = ResearchPacket(adapted.company_cik, adapted.filing_id, tuple(item.evidence for item in acquired), facts=facts, calculations=calculations, unknowns=unknowns,
                                scope="event_brief", is_demo=False)
    except Exception:
        return GenerationOutcome("failed", reasons=("Source acquisition, exact descriptor binding or excerpt preparation failed; no model call or sample substitution occurred.",))
    if reuse_equivalent is not None:
        version_id = reuse_equivalent(packet)
        if version_id is not None:
            return GenerationOutcome("reused", version_id=version_id)
    result = run_research(packet, provider=provider, limits=config.execution, budget=budget, call_id=config.call_id,
                          now=now, reservation_guard=reservation_guard)
    if result.state != "review_required" or result.version is None:
        return GenerationOutcome(result.state, packet_hash=packet.fingerprint, reservation_id=result.reservation_id, reasons=result.reasons)
    try:
        version_id = store.save_version(result.version, storage_basis=config.storage_basis)
    except Exception:
        return GenerationOutcome("failed", packet_hash=packet.fingerprint, reservation_id=result.reservation_id,
                                 reasons=("Generation usage was accounted for, but saving the unpublished version failed. Do not retry a paid call with this call ID.",))
    scope = "explicit document/window" if explicit_current else ("two-source primary-excerpt" if config.baseline_source is not None else "primary-excerpt")
    return GenerationOutcome("review_required", version_id, packet.fingerprint, result.reservation_id,
                             (f"Saved an unpublished {scope} draft. Inspect its sources and limitations using the separate operator review command; no approval or publication occurred.",))


def _paths(research_db: Path, cost_db: Path):
    if not research_db.is_file():
        raise GenerationError("Initialize the research database explicitly before generation.")
    if research_db.resolve() == cost_db.resolve() or (cost_db.exists() and os.path.samefile(research_db, cost_db)):
        raise GenerationError("Research and cost databases must be distinct files.")
    if not cost_db.parent.is_dir() or (cost_db.exists() and not cost_db.is_file()):
        raise GenerationError("The explicit cost database needs an existing parent directory and regular-file path.")
    with PilotStore(research_db, read_only=True):
        pass


def main(argv=None, *, out=None, err=None, environment=None) -> int:
    """CLI: validate a config (dry run by default); with --execute, fetch sources and make one paid model call.

    Reads OPENAI_API_KEY and SEC_USER_AGENT only with --execute. Returns 0 only
    when a draft reaches review_required.
    """
    out, err = out or sys.stdout, err or sys.stderr
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--research-db", required=True, type=Path)
    parser.add_argument("--cost-db", required=True, type=Path)
    parser.add_argument("--execute", action="store_true", help="Explicitly perform source and potentially paid model requests; otherwise validate only")
    args = parser.parse_args(argv)
    try:
        config = load_config(args.config)
        _paths(args.research_db, args.cost_db)
        if not args.execute:
            print("Dry-run: configuration and existing research DB validated. No environment secrets read, network/model requests, cost DB creation, source storage, approval or publication.", file=out)
            return 0
        env = os.environ if environment is None else environment
        key, contact = env.get("OPENAI_API_KEY", ""), env.get("SEC_USER_AGENT", "")
        validate_user_agent(contact)
        provider = OpenAIResearchProvider(key, config.model, config.rates, reasoning_effort=config.reasoning_effort)
        sec = SECClient(user_agent=contact)
        documents = DocumentClient(contact, throttle=sec.throttle)
        with PilotStore(args.research_db) as store, PilotBudgetLedger(args.cost_db, period_start=config.period_start,
                 period_end=config.period_end, cap_usd=config.cap_usd) as budget:
            filing_ids = (config.filing_id,) + ((config.baseline_source.filing_id,) if config.baseline_source is not None else ())
            result = generate(config, metadata_service=RecentFilingService(sec, filing_ids), document_client=documents,
                              provider=provider, budget=budget, store=store)
        print("Generation state: " + result.state, file=out)
        if result.version_id:
            print("Unpublished version ID: " + result.version_id, file=out)
            print("Source packet hash: " + result.packet_hash, file=out)
        for reason in result.reasons:
            print(reason, file=out)
        return 0 if result.state == "review_required" else 1
    except Exception:
        print("Generation configuration, credentials or local database preflight failed; no secret, source body or raw provider error is displayed.", file=err)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
