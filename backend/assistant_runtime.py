"""Explicit private assistant assembly. Import and default dry-run perform no work.

`main --serve` loads the JSON manifest, checks the budget ledger, reads the
provider key and OWNER_RESEARCH_TOKEN, and `build_runtime` wires every owner
capability (SEC, prices, brokerage, listings, watches, analyst desk and chat,
Supabase members) into one `PrivateAssistantService` on 127.0.0.1. With the
filing watch on, a background thread re-warms SEC financials every
FINANCIAL_REFRESH_SECONDS (4 h).

Design: docs/design/backend-services.md
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from dataclasses import dataclass, field, fields
from decimal import Decimal
from functools import partial
import hmac
import json
import logging
import os
from pathlib import Path
import re
import signal
import sqlite3
import stat
import sys
import threading

from .assistant_api import (AssistantError, PrivateAssistantService, QuestionDependencies, QuestionPolicy,
                            make_server)
from .budget import BudgetError, PilotBudgetLedger, read_budget_snapshot, verify_budget_period
from .documents import AUTOMATIC_STREAM_BUDGET_SECONDS, DocumentClient
from .financial_history import FinancialHistoryBusy, FinancialHistoryUnavailable, OwnerFinancialHistory
from .generate_research import load_config as load_generation_config, _money, _stamp
from .http_limits import PrivateHTTPSOriginPolicy
from .issuer_calendar import IssuerCalendar
from .issuer_dividends import IssuerDividends
from .owner_treasury import OwnerTreasury
from .issuer_news import IssuerNewsProvider
from .market_history import MarketHistory
from .model_provider import OpenAIResearchProvider, RateCard, REASONING_EFFORTS
from .owner_annual_report import OwnerAnnualReport
from .owner_analyst import OwnerAnalystCoverage
from .owner_api import DatabaseOwnerReader, OwnerResearchService
from .owner_brokerage import OwnerBrokerage, SnapTradeCommercialReader, SnapTradePersonalReader
from .owner_listing_watch import OwnerListingWatch
from .owner_listings import OwnerSECListings
from .export_listed_earnings import refresh_listed_earnings
from .earnings_headline import LISTED_EARNINGS_ISSUERS
from .owner_filing_watch import OwnerFilingWatch, PEER_WATCH_SYMBOLS, WATCH_SYMBOLS
from .owner_filings import OwnerFilingChecker
from .owner_generation import (PreparedResearchPlan, PreparedMetadataService,
                               GenerationDependencies, OwnerGenerationService)
from .owner_quarter_report import OwnerQuarterReport, QuarterReportBusy, QuarterReportUnavailable
from .owner_jobs import JobStore
from .owner_market import AlpacaIEXClient, AlphaVantageMarketData, OwnerMarketData
from .owner_auto_generation import AutoIssuerPolicy, OwnerAutoGenerationService
from .source_planner import PassageRule, SelectionRule
from .question_provider import OpenAIEvidenceQuestionProvider
from .research import ExecutionLimits
from .research_api import COMPANY_BY_SYMBOL, ResearchError, SECClient, utc_now, validate_user_agent
from .storage import PilotStore

SCHEMA = "private-assistant-runtime-v1"
AUTO_SCHEMA = "curated-auto-policies-v1"
MAX_CONFIG_BYTES = 16_000
FINANCIAL_REFRESH_SECONDS = 4 * 60 * 60
_WATCHED_CIKS = {COMPANY_BY_SYMBOL[symbol]["cik"] for symbol in WATCH_SYMBOLS}
# Peer Company Facts stay on demand. Filed earnings reuse the monitored submissions.
_ON_DEMAND_FINANCIALS = frozenset(PEER_WATCH_SYMBOLS)
_OTHER_FINANCIAL_ISSUERS = {company["cik"]: symbol for symbol, company in COMPANY_BY_SYMBOL.items()
                            if company["cik"] not in _WATCHED_CIKS and symbol not in _ON_DEMAND_FINANCIALS}
FINANCIAL_REFRESH_SYMBOLS = (*WATCH_SYMBOLS, *_OTHER_FINANCIAL_ISSUERS.values())


class RuntimeConfigurationError(ValueError):
    """The runtime manifest, paths, credentials or ledger state are not acceptable to serve."""
    pass


def _shape(value, required, optional=()):
    if type(value) is not dict or set(required) - value.keys() or value.keys() - set(required) - set(optional):
        raise RuntimeConfigurationError("Use the exact bounded private runtime configuration schema.")
    return value


def _pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise RuntimeConfigurationError("Duplicate configuration fields are not permitted.")
        result[key] = value
    return result


def _path(value, base):
    if not isinstance(value, str) or not value or len(value) > 4096 or any(ord(c) < 32 or ord(c) == 127 for c in value):
        raise RuntimeConfigurationError("Supply explicit bounded filesystem paths.")
    value.encode("utf-8")
    path = Path(value)
    return (base / path).resolve() if not path.is_absolute() else path.resolve()


def _private(path, *, directory=False):
    info = path.stat()
    if (info.st_uid != os.getuid() or info.st_mode & 0o077
            or (directory and info.st_mode & 0o700 != 0o700)
            or not (stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode))):
        raise RuntimeConfigurationError("Database files and their immediate parents must be private and operator-owned.")


@dataclass(frozen=True)
class QuestionSettings:
    """Model, rate card and per-attempt limits for evidence questions.

    The rate card must be for the same model and one attempt may cost at most $0.20.
    """
    model: str
    rates: RateCard
    execution: ExecutionLimits
    reasoning_effort: str | None = None

    def __post_init__(self):
        if (not isinstance(self.model, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,99}", self.model)
                or not isinstance(self.rates, RateCard) or self.rates.model != self.model
                or not isinstance(self.execution, ExecutionLimits)
                or self.execution.maximum_cost_usd > Decimal("0.20")
                or (self.reasoning_effort is not None and self.reasoning_effort not in REASONING_EFFORTS)):
            raise RuntimeConfigurationError("Questions require explicit matching model, rates and bounded execution settings.")


@dataclass(frozen=True)
class MarketSettings:
    """Names of the two environment variables holding Alpaca IEX credentials.

    Only the variable names live in the manifest; values are read at serve time.
    """
    key_id_env: str
    secret_key_env: str

    def __post_init__(self):
        if (not all(isinstance(name, str) and re.fullmatch(r"[A-Z_][A-Z0-9_]{0,99}", name)
                    for name in (self.key_id_env, self.secret_key_env))
                or self.key_id_env == self.secret_key_env
                or "OWNER_RESEARCH_TOKEN" in (self.key_id_env, self.secret_key_env)):
            raise RuntimeConfigurationError("Market data needs two dedicated server credential variables.")

    def owner_data(self, environment, *, other_credentials):
        """Return an Alpaca-backed OwnerMarketData, or None if the keys are missing or reused.

        Keys equal to each other or to any credential in `other_credentials` are
        refused (None) rather than raising, so the server still starts without prices.
        """
        key_id = environment.get(self.key_id_env, "")
        secret = environment.get(self.secret_key_env, "")
        if key_id == secret or any(value in other_credentials for value in (key_id, secret)):
            return None
        try:
            return OwnerMarketData(AlpacaIEXClient(key_id, secret))
        except ValueError:
            return None


def _market_settings(value):
    _shape(value, {"provider", "key_id_env", "secret_key_env"})
    if value["provider"] != "alpaca_iex":
        raise RuntimeConfigurationError("Use the approved private market-data provider.")
    return MarketSettings(value["key_id_env"], value["secret_key_env"])


@dataclass(frozen=True)
class BrokerageSettings:
    """Names of the environment variables holding SnapTrade credentials.

    Two names select the personal reader; adding the user id/secret pair selects the
    commercial reader. All names must be distinct and never OWNER_RESEARCH_TOKEN.
    """
    client_id_env: str
    consumer_key_env: str
    user_id_env: str | None = None
    user_secret_env: str | None = None

    @property
    def credential_names(self):
        base = self.client_id_env, self.consumer_key_env
        return base if self.user_id_env is None else (*base, self.user_id_env, self.user_secret_env)

    def __post_init__(self):
        names = self.credential_names
        if ((self.user_id_env is None) != (self.user_secret_env is None)
                or not all(isinstance(name, str) and re.fullmatch(r"[A-Z_][A-Z0-9_]{0,99}", name) for name in names)
                or len(set(names)) != len(names) or "OWNER_RESEARCH_TOKEN" in names):
            raise RuntimeConfigurationError("Brokerage reads require dedicated credential names.")

    def owner_brokerage(self, environment, *, other_credentials):
        """Return a read-only OwnerBrokerage, or None if any credential is reused or invalid."""
        credentials = tuple(environment.get(name, "") for name in self.credential_names)
        if any(credential in other_credentials for credential in credentials):
            return None
        try:
            reader = SnapTradePersonalReader if self.user_id_env is None else SnapTradeCommercialReader
            return OwnerBrokerage(reader(*credentials))
        except ValueError:
            return None


def _brokerage_settings(value):
    base = {"provider", "client_id_env", "consumer_key_env"}
    provider = value.get("provider") if isinstance(value, dict) else None
    if provider == "snaptrade_personal":
        _shape(value, base)
        return BrokerageSettings(value["client_id_env"], value["consumer_key_env"])
    if provider == "snaptrade_commercial":
        _shape(value, base | {"user_id_env", "user_secret_env"})
        if value["user_id_env"] is None or value["user_secret_env"] is None:
            raise RuntimeConfigurationError("Commercial brokerage reads require a registered user.")
        return BrokerageSettings(value["client_id_env"], value["consumer_key_env"], value["user_id_env"], value["user_secret_env"])
    raise RuntimeConfigurationError("Use a supported read-only SnapTrade provider.")


@dataclass(frozen=True)
class RuntimeConfig:
    """Validated private runtime manifest (schema `private-assistant-runtime-v1`).

    Construction checks the budget period and cap (at most $20, within the authorized
    remainder), the single provider credential source, that every market, brokerage
    and analyst credential name is distinct, that every prepared plan and auto policy
    uses the same period and cap, and (via `check_paths`) that databases are private.
    """
    research_db: Path
    cost_db: Path
    job_db: Path
    sec_cache_dir: Path
    period_start: str
    period_end: str
    cap_usd: Decimal
    authorized_remaining_usd: Decimal
    user_agent: str = field(repr=False)
    source_basis: str
    questions: QuestionSettings | None
    plans: tuple[PreparedResearchPlan, ...]
    api_key_file: Path | None = field(repr=False)
    api_key_env: str | None
    https_origins: tuple[str, ...] = ()
    port: int = 8788
    auto_policies: tuple[AutoIssuerPolicy, ...] = ()
    filing_watch_enabled: bool = False
    open_ended: bool = False
    market_settings: MarketSettings | None = None
    brokerage_settings: BrokerageSettings | None = None
    analyst_key_env: str | None = None

    def __post_init__(self):
        if (_stamp(self.period_start) >= _stamp(self.period_end)
                or not all(isinstance(v, Decimal) and v.is_finite() for v in (self.cap_usd, self.authorized_remaining_usd))
                or not Decimal(0) < self.cap_usd <= self.authorized_remaining_usd <= Decimal(20)):
            raise RuntimeConfigurationError("An explicit initial grant ceiling and matching bounded period cap are required.")
        if type(self.port) is not int or not 1 <= self.port <= 65535:
            raise RuntimeConfigurationError("Choose an explicit valid loopback port.")
        if type(self.filing_watch_enabled) is not bool or (self.filing_watch_enabled and not self.auto_policies):
            raise RuntimeConfigurationError("Filing watch requires explicit curated source policies.")
        if type(self.open_ended) is not bool:
            raise RuntimeConfigurationError("Choose an explicit grant expiry policy.")
        validate_user_agent(self.user_agent)
        OwnerFilingChecker(None, source_basis=self.source_basis)  # pure basis validation
        if (self.api_key_file is None) == (self.api_key_env is None):
            raise RuntimeConfigurationError("Select exactly one explicit provider credential source.")
        if self.api_key_file is not None and (not isinstance(self.api_key_file, Path) or not self.api_key_file.is_absolute()
                                             or self.api_key_file != self.api_key_file.resolve()):
            raise RuntimeConfigurationError("Select an explicit canonical provider credential file path.")
        if self.api_key_env is not None and (not isinstance(self.api_key_env, str) or not re.fullmatch(r"[A-Z_][A-Z0-9_]{0,99}", self.api_key_env)):
            raise RuntimeConfigurationError("Choose one explicit credential environment name.")
        if self.market_settings is not None:
            if (not isinstance(self.market_settings, MarketSettings)
                    or self.api_key_env in (self.market_settings.key_id_env, self.market_settings.secret_key_env)):
                raise RuntimeConfigurationError("Market data requires distinct dedicated credential settings.")
        if self.brokerage_settings is not None:
            market_names = () if self.market_settings is None else (
                self.market_settings.key_id_env, self.market_settings.secret_key_env,
            )
            if (not isinstance(self.brokerage_settings, BrokerageSettings)
                    or set(self.brokerage_settings.credential_names).intersection((self.api_key_env, *market_names))):
                raise RuntimeConfigurationError("Brokerage reads require credentials distinct from research and market data.")
        if self.analyst_key_env is not None:
            reserved = {self.api_key_env, "OWNER_RESEARCH_TOKEN"}
            if self.market_settings is not None:
                reserved.update((self.market_settings.key_id_env, self.market_settings.secret_key_env))
            if self.brokerage_settings is not None:
                reserved.update(self.brokerage_settings.credential_names)
            if (not isinstance(self.analyst_key_env, str) or not re.fullmatch(r"[A-Z_][A-Z0-9_]{0,99}", self.analyst_key_env)
                    or self.analyst_key_env in reserved):
                raise RuntimeConfigurationError("Analyst coverage requires a dedicated provider credential.")
        if type(self.https_origins) is not tuple:
            raise RuntimeConfigurationError("HTTPS origins must be an immutable explicit tuple.")
        if self.https_origins:
            PrivateHTTPSOriginPolicy(self.https_origins)
        if self.questions is not None and (not isinstance(self.questions, QuestionSettings) or self.questions.execution.maximum_cost_usd > self.cap_usd):
            raise RuntimeConfigurationError("Question attempt limits must fit the same authorized period cap.")
        if type(self.plans) is not tuple or len(self.plans) > 32:
            raise RuntimeConfigurationError("Supply at most thirty-two frozen prepared research plans.")
        identities, ids = set(), set()
        for plan in self.plans:
            if not isinstance(plan, PreparedResearchPlan):
                raise RuntimeConfigurationError("Only frozen prepared research plans are accepted.")
            config = plan.config
            if ((config.period_start, config.period_end, config.cap_usd) != (self.period_start, self.period_end, self.cap_usd)
                    or config.execution.maximum_cost_usd > Decimal("0.20")):
                raise RuntimeConfigurationError("Every plan must use the identical authorized ledger period and cap.")
            identity = (config.filing_id,)
            if identity in identities or plan.plan_id in ids:
                raise RuntimeConfigurationError("Prepared issuer/filing and plan identities must be distinct.")
            identities.add(identity); ids.add(plan.plan_id)
        if type(self.auto_policies) is not tuple or len(self.auto_policies) > 16:
            raise RuntimeConfigurationError("Supply at most sixteen explicit curated issuer policies.")
        auto_ciks, auto_ids = set(), set()
        for policy in self.auto_policies:
            if not isinstance(policy, AutoIssuerPolicy):
                raise RuntimeConfigurationError("Only frozen curated automatic policies are accepted.")
            config = policy.template
            if ((config.period_start, config.period_end, config.cap_usd) != (self.period_start, self.period_end, self.cap_usd)
                    or config.execution.maximum_cost_usd > min(Decimal("0.20"), self.cap_usd)):
                raise RuntimeConfigurationError("Every automatic template must use the identical authorized period and cap.")
            if policy.cik in auto_ciks or policy.template_id in auto_ids or len({rule.rule_id for rule in policy.rules}) != len(policy.rules):
                raise RuntimeConfigurationError("Curated issuer, template and per-issuer rule identities must be unambiguous.")
            auto_ciks.add(policy.cik); auto_ids.add(policy.template_id)
        self.check_paths()

    def check_paths(self):
        """Check the three databases and SEC cache are canonical, separate and operator-private.

        Parents must be operator-owned with no group/other access, existing files must be
        owner read/write with no group/other access and not hardlinks of each other, and
        the research and cost databases must already exist.
        """
        paths = (self.research_db, self.cost_db, self.job_db)
        if any(not isinstance(p, Path) or not p.is_absolute() or p != p.resolve() for p in (*paths, self.sec_cache_dir)):
            raise RuntimeConfigurationError("Use canonical explicit database/cache paths.")
        if len(set(paths)) != 3:
            raise RuntimeConfigurationError("Research, canonical costs and jobs require separate databases.")
        identities = set()
        for path in paths:
            _private(path.parent, directory=True)
            if path.exists():
                _private(path)
                info = path.stat()
                if info.st_mode & 0o600 != 0o600:
                    raise RuntimeConfigurationError("The operator requires readable/writable private database files.")
                identity = (info.st_dev, info.st_ino)
                if identity in identities:
                    raise RuntimeConfigurationError("Database aliases/hardlinks cannot share one store.")
                identities.add(identity)
        if not self.research_db.is_file() or not self.cost_db.is_file():
            raise RuntimeConfigurationError("Existing research and initialized canonical cost databases are required.")
        if self.sec_cache_dir in paths:
            raise RuntimeConfigurationError("The explicit metadata cache cannot be a database path.")
        if self.sec_cache_dir.exists():
            _private(self.sec_cache_dir, directory=True)
        else:
            _private(self.sec_cache_dir.parent, directory=True)


def _auto_policies(value, base):
    """Closed optional server data. No issuer/rule or credential discovery."""
    _shape(value, {"schema", "issuers"})
    if value["schema"] != AUTO_SCHEMA or type(value["issuers"]) is not list or len(value["issuers"]) > 16:
        raise RuntimeConfigurationError("Use the versioned bounded curated-auto policy configuration.")
    policies = []
    for entry in value["issuers"]:
        _shape(entry, {"template_id", "config_path", "rules"})
        if type(entry["rules"]) is not list or not 1 <= len(entry["rules"]) <= 3:
            raise RuntimeConfigurationError("Each issuer needs one through three explicit form rules.")
        rules = []
        for rule in entry["rules"]:
            _shape(rule, {"rule_id", "document_scope", "forms", "passages"})
            if type(rule["forms"]) is not list or type(rule["passages"]) is not list or not 1 <= len(rule["passages"]) <= 3:
                raise RuntimeConfigurationError("Curated forms/passages must be bounded explicit lists.")
            passages = []
            for passage in rule["passages"]:
                _shape(passage, {"role", "start_heading", "end_heading", "period_literals", "unit_literals", "required_literals"},
                       {"forbidden_literals", "minimum_characters", "maximum_characters"})
                data = dict(passage)
                if type(data["end_heading"]) is list:
                    data["end_heading"] = tuple(data["end_heading"])
                for name in ("period_literals", "unit_literals", "required_literals", "forbidden_literals"):
                    if name in data:
                        if type(data[name]) is not list:
                            raise RuntimeConfigurationError("Witnesses/exclusions must be explicit literal lists.")
                        data[name] = tuple(data[name])
                passages.append(PassageRule(**data))
            rules.append(SelectionRule(rule["rule_id"], rule["document_scope"], tuple(rule["forms"]), tuple(passages)))
        template = load_generation_config(_path(entry["config_path"], base))
        policies.append(AutoIssuerPolicy(entry["template_id"], template, tuple(rules)))
    return tuple(policies)


def configured_coverage(config):
    """Declared configuration only, not source/model availability or live coverage."""
    layouts = '; '.join(policy.template.company_symbol + ':' + ','.join(sorted(form for rule in policy.rules for form in rule.forms))
                        for policy in config.auto_policies) or 'none'
    return (f"Declared configuration: {len(config.plans)} exact prepared filing plans; "
            f"{len(config.auto_policies)} curated issuer policies ({layouts}); "
            f"questions {'configured' if config.questions else 'not configured'}. "
            "No current source layout, source availability, provider access or ledger balance was verified.")


def load_runtime_config(path):
    """Read only explicit manifest/plan JSON and path metadata; no DB/key/env I/O."""
    path = Path(path).resolve()
    with path.open("rb") as stream:
        raw = stream.read(MAX_CONFIG_BYTES + 1)
    if len(raw) > MAX_CONFIG_BYTES:
        raise RuntimeConfigurationError("The runtime manifest exceeds its bounded size.")
    value = json.loads(raw, object_pairs_hook=_pairs,
                       parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
    _shape(value, {"schema", "research_db", "cost_db", "job_db", "sec_cache_dir", "budget", "sec", "questions", "plans", "credentials"},
           {"https_origins", "port", "auto_policies", "filing_watch_enabled", "market_data", "brokerage", "analyst_data"})
    if value["schema"] != SCHEMA:
        raise RuntimeConfigurationError("Unsupported private runtime configuration version.")
    base = path.parent
    budget = _shape(value["budget"], {"period_start", "period_end", "cap_usd", "authorized_remaining_usd"}, {"open_ended"})
    sec = _shape(value["sec"], {"user_agent", "source_basis"})
    credentials = value["credentials"]
    if type(credentials) is not dict or set(credentials) not in ({"api_key_file"}, {"api_key_env"}):
        raise RuntimeConfigurationError("Select one explicit provider credential source.")
    questions = None
    if value["questions"] is not None:
        q = _shape(value["questions"], {"model", "rates", "execution"}, {"reasoning_effort"})
        rates = dict(_shape(q["rates"], {f.name for f in fields(RateCard)} - {"model"}))
        for key in rates:
            if key != "maximum_input_tokens":
                rates[key] = None if rates[key] is None else _money(rates[key])
        limits = dict(_shape(q["execution"], {f.name for f in fields(ExecutionLimits)}))
        limits["maximum_cost_usd"] = _money(limits["maximum_cost_usd"])
        if "reasoning_effort" in q and (not isinstance(q["reasoning_effort"], str) or q["reasoning_effort"] not in REASONING_EFFORTS):
            raise RuntimeConfigurationError("Explicit reasoning effort must be none, low or medium.")
        questions = QuestionSettings(q["model"], RateCard(q["model"], **rates), ExecutionLimits(**limits), q.get("reasoning_effort"))
    if type(value["plans"]) is not list or len(value["plans"]) > 32:
        raise RuntimeConfigurationError("Supply a bounded explicit prepared-plan list.")
    plans = []
    for entry in value["plans"]:
        _shape(entry, {"plan_id", "config_path", "raw_sha256", "normalized_sha256"})
        plans.append(PreparedResearchPlan(entry["plan_id"], load_generation_config(_path(entry["config_path"], base)),
                                          entry["raw_sha256"], entry["normalized_sha256"]))
    origins = value.get("https_origins", [])
    if type(origins) is not list:
        raise RuntimeConfigurationError("Supply an explicit list of canonical HTTPS origins.")
    analyst_key_env = None
    if "analyst_data" in value:
        analyst = _shape(value["analyst_data"], {"provider", "key_env", "private_display_permitted"})
        if analyst["provider"] != "financial_modeling_prep" or analyst["private_display_permitted"] is not True or analyst["key_env"] is None:
            raise RuntimeConfigurationError("Analyst data requires Financial Modeling Prep permission for the intended display.")
        analyst_key_env = analyst["key_env"]
    return RuntimeConfig(*(_path(value[key], base) for key in ("research_db", "cost_db", "job_db", "sec_cache_dir")),
                         budget["period_start"], budget["period_end"], _money(budget["cap_usd"]), _money(budget["authorized_remaining_usd"]),
                         sec["user_agent"], sec["source_basis"], questions, tuple(plans),
                         _path(credentials["api_key_file"], base) if "api_key_file" in credentials else None,
                         credentials.get("api_key_env"), tuple(origins), value.get("port", 8788),
                         _auto_policies(value["auto_policies"], base) if "auto_policies" in value else (),
                         filing_watch_enabled=value.get("filing_watch_enabled", False),
                         open_ended=budget.get("open_ended", False),
                         market_settings=_market_settings(value["market_data"]) if "market_data" in value else None,
                         brokerage_settings=_brokerage_settings(value["brokerage"]) if "brokerage" in value else None,
                         analyst_key_env=analyst_key_env)


def _active_period(config, at):
    instant = _stamp(at)
    if instant < _stamp(config.period_start) or (not config.open_ended and instant >= _stamp(config.period_end)):
        raise RuntimeConfigurationError("The authorized runtime budget period is not active.")


def verify_runtime_state(config, *, now=utc_now):
    """Serve-only read-only preflight; never initialize a missing cost period."""
    _active_period(config, now())
    config.check_paths()
    with PilotStore(config.research_db, read_only=True) as store:
        for table in ("research", "evidence", "reviews", "publications"):
            store.connection.execute("SELECT 1 FROM " + table + " LIMIT 1").fetchall()
    connection = sqlite3.connect(config.cost_db.as_uri() + "?mode=ro", uri=True)
    try:
        connection.execute("BEGIN")
        try:
            period = verify_budget_period(connection, period_start=config.period_start, period_end=config.period_end,
                                          cap_usd=config.cap_usd, open_ended=config.open_ended)
        except BudgetError as exc:
            raise RuntimeConfigurationError("The initialized canonical budget period/cap must match exactly.") from exc
        connection.execute("SELECT maximum,actual,state FROM reservations WHERE period_id=? LIMIT 1", (period,)).fetchall()
    finally:
        connection.close()


class AssistantRuntime:
    """Lifecycle owner. Shutdown executes outside the serve_forever thread."""
    def __init__(self, config, service, token, *, background_documents=None, issuer_news=None, issuer_calendar=None):
        self.config, self.service, self._token = config, service, token
        self.server, self._server_thread = None, None
        self._background_documents = background_documents
        self._issuer_news = issuer_news
        self._issuer_calendar = issuer_calendar
        self._financial_stop = threading.Event()
        self._financial_thread = None

    def start(self):
        """Bind the loopback server, start the assistant worker, then serve in a thread.

        If the worker cannot take its lock the server is closed again. With the filing
        watch enabled, also starts the background financial refresh thread.
        """
        if self.server is not None:
            raise RuntimeConfigurationError("This runtime is already started.")
        policy = PrivateHTTPSOriginPolicy(self.config.https_origins) if self.config.https_origins else None
        server = make_server(("127.0.0.1", self.config.port), self.service, token=self._token, request_policy=policy)
        try:
            self.service.start()  # exclusive worker flock before interrupted-job recovery
            thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.1}, daemon=True,
                                      name="private-assistant-http")
            thread.start()
        except Exception:
            server.server_close()
            self.service.close()
            raise
        self.server, self._server_thread = server, thread
        if self.config.filing_watch_enabled:
            self._financial_thread = threading.Thread(target=self._refresh_financials, daemon=True,
                                                      name="private-financial-refresh")
            self._financial_thread.start()

    def _refresh_financials(self):
        # Let the first filing check complete before starting the larger public SEC
        # downloads. The refresh stays separate from authenticated reads and inference.
        delay = 15
        owner = self.service.owner
        market_history = MarketHistory(self.config.sec_cache_dir / "market-history.sqlite3")
        while not self._financial_stop.wait(delay):
            for symbol in (*FINANCIAL_REFRESH_SYMBOLS, *PEER_WATCH_SYMBOLS):
                if self._financial_stop.is_set():
                    return
                if symbol not in _ON_DEMAND_FINANCIALS:
                    try:
                        owner.financial_history.prewarm(symbol)
                    except (FinancialHistoryUnavailable, FinancialHistoryBusy):
                        pass
                if self._background_documents is not None and not self._financial_stop.is_set():
                    archive = owner.financial_history.earnings_archive
                    if archive is not None:
                        archive.prewarm(symbol, owner.financial_history.client, self._background_documents)
                if symbol == "TSM" and self._background_documents is not None and not self._financial_stop.is_set():
                    try:
                        owner.quarter_report_reader.prewarm(document_client=self._background_documents)
                    except (QuarterReportUnavailable, QuarterReportBusy):
                        pass
                    owner.financial_history.prewarm_tsm_earnings(self._background_documents)
            if self._background_documents is not None and not self._financial_stop.is_set():
                for symbol in LISTED_EARNINGS_ISSUERS:
                    if self._financial_stop.is_set():
                        return
                    try:
                        refresh_listed_earnings(owner.financial_history.earnings_archive, owner.financial_history.client,
                                                self._background_documents, symbol)
                    except (OSError, ResearchError, ValueError):
                        pass
                try:
                    owner.quarter_report_reader.prewarm_history(document_client=self._background_documents)
                except (QuarterReportUnavailable, QuarterReportBusy):
                    pass
            if not self._financial_stop.is_set():
                try:
                    market_history.index_receipts(self.config.sec_cache_dir)
                except (OSError, sqlite3.Error):
                    logging.getLogger(__name__).warning("The historical SEC index could not refresh.")
            delay = FINANCIAL_REFRESH_SECONDS

    def close(self):
        """Stop the refresh thread, admission and HTTP server, then the worker.

        Must not run on the serving thread. If a bounded job is still running, waits for
        it to finish rather than releasing the worker lock early, then closes the news
        and calendar providers.
        """
        if self._server_thread is threading.current_thread():
            raise RuntimeConfigurationError("Shutdown must run outside the HTTP serving thread.")
        self._financial_stop.set()
        self.service.stop_admission()
        try:
            if self.server is not None:
                try:
                    self.server.shutdown()
                    self._server_thread.join(timeout=2)
                finally:
                    try:
                        self.server.server_close()
                    finally:
                        self.server, self._server_thread = None, None
        finally:
            try:
                self.service.close()
            except AssistantError:
                # Keep the process/lock alive while its active attempt ends.
                # Exiting here would drop flock prematurely. Never retry work.
                worker = self.service._thread
                if worker is None or not worker.is_alive():
                    raise
                while worker.is_alive():
                    worker.join(timeout=1)
                self.service.close()
            finally:
                if self._financial_thread is not None:
                    self._financial_thread.join(timeout=2)
                if self._issuer_news is not None:
                    self._issuer_news.close()
                if self._issuer_calendar is not None:
                    self._issuer_calendar.close()


def build_runtime(config, *, api_key, token, market_environment=None):
    """Explicit serve assembly only; creates the separate jobs DB, but no work."""
    if not isinstance(config, RuntimeConfig) or not isinstance(token, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", token, re.ASCII):
        raise RuntimeConfigurationError("An explicit runtime and dedicated owner bearer token are required.")
    if isinstance(api_key, str) and hmac.compare_digest(api_key.encode("utf-8"), token.encode("ascii")):
        raise RuntimeConfigurationError("Provider and owner credentials must be distinct.")
    verify_runtime_state(config)
    # Validate key/model settings before creating jobs. Constructors make no call.
    settings = config.questions or (config.plans[0].config if config.plans else (config.auto_policies[0].template if config.auto_policies else None))
    if settings is not None:
        OpenAIResearchProvider(api_key, settings.model, settings.rates, reasoning_effort=settings.reasoning_effort)
    sec = SECClient(config.user_agent, cache_dir=config.sec_cache_dir)
    config.sec_cache_dir.mkdir(mode=0o700, exist_ok=True)
    documents = DocumentClient(config.user_agent, throttle=sec.throttle)
    market_history = MarketHistory(config.sec_cache_dir / "market-history.sqlite3")
    financials = OwnerFinancialHistory(sec, receipt_dir=config.sec_cache_dir, archive_lookup=market_history.latest_snapshot)
    jobs = JobStore(config.job_db)
    def budget():
        _active_period(config, utc_now())
        return PilotBudgetLedger(config.cost_db, period_start=config.period_start, period_end=config.period_end,
                                 cap_usd=config.cap_usd, open_ended=config.open_ended)
    def balance():
        return read_budget_snapshot(config.cost_db, period_start=config.period_start, period_end=config.period_end,
                                    cap_usd=config.cap_usd, open_ended=config.open_ended)
    watch = OwnerFilingWatch(path=config.job_db.with_name(config.job_db.name + ".filing-watch.json"),
                            research_db=config.research_db, sec_client=sec, source_basis=config.source_basis,
                            policies=config.auto_policies, budget_snapshot=balance,
                            open_ended=config.open_ended, monthly_documents=documents,
                            read_earnings_archive=financials.earnings_archive.releases,
                            current_report_documents=documents) if config.filing_watch_enabled else None

    def retain_reported_release(reported, *, expires_at):
        watch.retain_earnings(reported, expires_at=expires_at)
        if expires_at is None:
            financials.earnings_archive.retain_verified(reported)

    @contextmanager
    def question_dependencies():
        q = config.questions
        with budget() as ledger:
            yield QuestionDependencies(OpenAIEvidenceQuestionProvider(api_key, q.model, q.rates, reasoning_effort=q.reasoning_effort), ledger)
    @contextmanager
    def configured_generation_dependencies(c, document_client=documents):
        with budget() as ledger, PilotStore(config.research_db) as store:
            yield GenerationDependencies(PreparedMetadataService(sec, symbol=c.company_symbol, filing_id=c.filing_id), document_client,
                                         OpenAIResearchProvider(api_key, c.model, c.rates, reasoning_effort=c.reasoning_effort), ledger, store)
    @contextmanager
    def generation_dependencies(plan):
        with configured_generation_dependencies(plan.config) as dependencies:
            yield dependencies
    # Use the same precision as the owner reader: a successful generation must
    # not look fractionally newer than its immediate read/poll in this process.
    generation = OwnerGenerationService(jobs, plans=config.plans, dependencies=generation_dependencies,
                                        cost_db_path=config.cost_db, now=utc_now) if config.plans or config.auto_policies else None
    background_documents = None
    if config.auto_policies:
        watch_dependencies = None
        if config.filing_watch_enabled:
            background_documents = DocumentClient(config.user_agent, throttle=sec.throttle,
                                                  stream_budget_seconds=AUTOMATIC_STREAM_BUDGET_SECONDS)
            watch_dependencies = partial(configured_generation_dependencies, document_client=background_documents)
        generation = OwnerAutoGenerationService(jobs, known=generation, policies=config.auto_policies,
                                               dependencies=configured_generation_dependencies,
                                               watch_dependencies=watch_dependencies,
                                               watch_headline=retain_reported_release if watch is not None else None,
                                               now=utc_now)
    market_data = None
    brokerage = None
    analyst = None
    market_environment = os.environ if market_environment is None else market_environment
    market_names = () if config.market_settings is None else (config.market_settings.key_id_env, config.market_settings.secret_key_env)
    market_credentials = tuple(market_environment.get(name) for name in market_names)
    if config.market_settings is not None:
        market_data = config.market_settings.owner_data(market_environment, other_credentials=(api_key, token))
    # Without Alpaca keys, charts and quotes come from the analyst's Alpha Vantage client (one shared
    # cache, daily closes only, personal use). The analyst still prefers Alpaca when it is configured.
    from .analyst.runtime import shared_alpha_closes
    alpha_closes = shared_alpha_closes(config, market_environment)
    alpaca_data = market_data
    if market_data is None and alpha_closes is not None:
        market_data = AlphaVantageMarketData(alpha_closes)
    if config.brokerage_settings is not None:
        brokerage = config.brokerage_settings.owner_brokerage(market_environment,
                                                              other_credentials=(api_key, token, *market_credentials))
    if config.analyst_key_env is not None:
        brokerage_names = () if config.brokerage_settings is None else config.brokerage_settings.credential_names
        other_credentials = (api_key, token, *market_credentials, *(market_environment.get(name) for name in brokerage_names))
        key = market_environment.get(config.analyst_key_env, "")
        if key not in other_credentials:
            try:
                analyst = OwnerAnalystCoverage(key)
            except ValueError:
                pass
    issuer_news = IssuerNewsProvider()
    issuer_calendar = IssuerCalendar()
    issuer_dividends = IssuerDividends()
    listings = OwnerSECListings(sec, history_archive=market_history, earnings_archive=financials.earnings_archive,
                                report_documents=documents)
    listing_watch = None
    if watch is not None:
        listing_documents = DocumentClient(config.user_agent, throttle=sec.throttle, stream_budget_seconds=8.0)
        listing_watch = OwnerListingWatch(config.job_db.with_name(config.job_db.name + ".listed-watch.sqlite3"),
                                         listings, documents=listing_documents, management=listings.retain_report_context,
                                         read_management=listings.read_report_context,
                                         insider=listings.refresh_followed_insider, financial_preview=listings.financial_preview)
    owner = OwnerResearchService(DatabaseOwnerReader(config.research_db), owner_inspection=True,
                                filing_checker=OwnerFilingChecker(sec, source_basis=config.source_basis),
                                financial_history=financials,
                                quarter_report=OwnerQuarterReport(sec, documents, receipt_dir=config.sec_cache_dir),
                                annual_report=OwnerAnnualReport(config.sec_cache_dir), market_data=market_data,
                                issuer_news=issuer_news, issuer_calendar=issuer_calendar, brokerage=brokerage,
                                listings=listings, analyst=analyst, issuer_dividends=issuer_dividends, treasury=OwnerTreasury())
    policy = QuestionPolicy(config.cost_db, config.period_start, config.period_end, config.cap_usd,
                            config.questions.execution, open_ended=config.open_ended) if config.questions else None
    service = PrivateAssistantService(owner, jobs, question_dependencies=question_dependencies if config.questions else None,
                                      question_policy=policy, generation=generation,
                                      admission_period=(config.period_start, config.period_end), open_ended=config.open_ended,
                                      filing_watch=watch, listing_watch=listing_watch)
    from .analyst.runtime import build_analyst
    service.analyst_desk, service.analyst_chat = build_analyst(config, api_key=api_key, budget=budget, sec_client=sec,
                                                               environ=market_environment, market_data=alpaca_data,
                                                               alpha_closes=alpha_closes)
    # Signed-in Kea users (Supabase): on only when SUPABASE_URL and SUPABASE_ANON_KEY are set.
    from .accounts import from_environ as kea_accounts
    service.kea_users, service.kea_usage = kea_accounts(market_environment, state_dir=Path(config.job_db).parent / "kea-users")
    return AssistantRuntime(config, service, token, background_documents=background_documents,
                            issuer_news=issuer_news, issuer_calendar=issuer_calendar)


def _credentials(config, environment):
    token = environment.get("OWNER_RESEARCH_TOKEN", "")
    if config.api_key_file is not None:
        _private(config.api_key_file)
        with config.api_key_file.open("rb") as stream:
            raw = stream.read(513)
        if len(raw) > 512:
            raise RuntimeConfigurationError("The explicit provider credential file exceeds its bound.")
        key = raw.decode("ascii").strip()
    else:
        key = environment.get(config.api_key_env, "")
    return key, token


def main(argv=None, *, out=None, err=None, environment=None):
    """CLI entry point: dry-run validates `--config`; `--serve` runs until SIGINT/SIGTERM.

    Returns 0 on clean exit and 1 on any failure. Error output never includes
    credentials, contact details or provider responses.
    """
    out, err = out or sys.stdout, err or sys.stderr
    parser = argparse.ArgumentParser(description=__doc__, epilog="Shutdown stops admission and lets an active bounded job finish and record its state before process exit.")
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--serve", action="store_true", help="Explicitly start authenticated loopback service and its single worker")
    args = parser.parse_args(argv)
    runtime = None
    handlers = {}
    status = 1
    try:
        config = load_runtime_config(args.config)
        if not args.serve:
            print("Dry-run: explicit configuration and paths validated; no keys/environment/database contents read, jobs created, worker started, network, inference or exposure.", file=out)
            print(configured_coverage(config), file=out)
            return 0
        verify_runtime_state(config)  # fail before credentials if ledger identity differs
        runtime_environment = os.environ if environment is None else environment
        api_key, token = _credentials(config, runtime_environment)
        runtime = build_runtime(config, api_key=api_key, token=token, market_environment=runtime_environment)
        stop = threading.Event()
        for sig in (signal.SIGINT, signal.SIGTERM):
            handlers[sig] = signal.signal(sig, lambda *_: stop.set())
        runtime.start()
        watch_message = "Automatic SEC filing monitoring is enabled." if config.filing_watch_enabled else "Automatic SEC filing monitoring is disabled."
        print(f"Private assistant listening on explicit loopback port. {watch_message} Prior queued jobs may resume. No TLS front end was created.", file=out)
        while not stop.wait(0.25):
            if not runtime._server_thread.is_alive() or not runtime.service._thread.is_alive():
                raise RuntimeConfigurationError("A runtime worker stopped; explicit restart is required.")
        status = 0
    except Exception:
        print("Private assistant configuration/startup failed; credentials, contact, source bodies and provider details are not displayed.", file=err)
    finally:
        try:
            if runtime is not None:
                runtime.close()
        except Exception:
            status = 1
            print("Private assistant shutdown did not complete normally; no private failure details are displayed.", file=err)
        for sig, previous in handlers.items():
            try:
                signal.signal(sig, previous)
            except Exception:
                status = 1
                print("Private assistant signal cleanup failed; no private failure details are displayed.", file=err)
    return status


if __name__ == "__main__":
    raise SystemExit(main())
