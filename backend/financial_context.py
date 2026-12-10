"""Explicit operator normalization of selected actual YoY figures.

No extraction, model, acquisition, result assertion, permission or publication.
Quotes are bound only to the actually acquired current/baseline source roles.

Design: docs/design/company-research.md
"""
from __future__ import annotations

from dataclasses import dataclass, fields
from datetime import date, datetime, timezone
from decimal import Decimal, ROUND_HALF_EVEN, localcontext
import re
from urllib.parse import urlsplit

from .documents import DocumentError, validate_filing_url
from .research import Citation, NormalizedFact, ResearchPacket, SourceEvidence, comparable_change


class FinancialContextError(ValueError):
    """Raised when operator-normalized financial figures or comparisons are invalid."""
    pass


_VALUE = re.compile(r"-?(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,4})?\Z", re.ASCII)
_DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}\Z", re.ASCII)
_SCALES = frozenset({"1", "1000", "1000000", "1000000000"})


def _text(value, maximum=300):
    if not isinstance(value, str) or not value.strip() or len(value) > maximum:
        raise FinancialContextError("Financial context text is absent or oversized.")
    return value


def _shape(value, names):
    if not isinstance(value, dict) or set(value) != set(names):
        raise FinancialContextError("Financial context has missing or unknown fields.")
    return value


def _number(value):
    if not isinstance(value, str) or not _VALUE.fullmatch(value):
        raise FinancialContextError("Figures need canonical decimal strings with at most 14 integer and four fractional digits.")
    result = Decimal(value)
    if result.is_zero() and value.startswith("-"):
        raise FinancialContextError("Negative zero is not a financial-context value.")
    return result


def _day(value):
    if not isinstance(value, str) or not _DAY.fullmatch(value):
        raise FinancialContextError("Financial periods require canonical ISO dates.")
    try:
        return date.fromisoformat(value)
    except ValueError:
        raise FinancialContextError("Financial period date is invalid.") from None


def _issuer(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]{10}", value, re.ASCII) or int(value) == 0:
        raise FinancialContextError("Figures require a nonzero zero-padded ten-digit issuer CIK.")


@dataclass(frozen=True)
class RoleCitation:
    """A quote from the current, baseline or current_context source supporting a figure."""
    source_role: str
    quote: str

    def __post_init__(self):
        if not isinstance(self.source_role, str) or self.source_role not in {"current", "baseline", "current_context"}:
            raise FinancialContextError("A financial citation must select current or baseline source data.")
        _text(self.quote, 12000)


@dataclass(frozen=True)
class OperatorFact:
    """One financial figure normalized by the operator, with entity, period, unit, scale and citations."""
    id: str
    entity: str
    metric: str
    definition: str
    value: Decimal
    unit: str
    currency: str | None
    scale: Decimal
    period_start: str
    period_end: str
    period_type: str
    fiscal_period: str
    accounting_basis: str
    scope: str
    fact_kind: str
    citations: tuple[RoleCitation, ...]

    def __post_init__(self):
        for name in ("id", "metric", "definition", "fiscal_period", "scope"):
            _text(getattr(self, name))
        _issuer(self.entity)
        if not isinstance(self.value, Decimal) or not self.value.is_finite():
            raise FinancialContextError("A finite typed figure is required.")
        _number(str(self.value))
        if not isinstance(self.scale, Decimal) or str(self.scale) not in _SCALES:
            raise FinancialContextError("Figure scale must be 1, 1000, 1000000 or 1000000000.")
        if not isinstance(self.unit, str) or self.unit not in {"currency", "count"}:
            raise FinancialContextError("Only currency and count figures are supported.")
        if self.unit == "currency":
            if not isinstance(self.currency, str) or not re.fullmatch(r"[A-Z]{3}", self.currency, re.ASCII):
                raise FinancialContextError("Currency figures need an uppercase three-letter currency.")
        elif self.currency is not None:
            raise FinancialContextError("Count figures have null currency.")
        if not isinstance(self.period_type, str) or self.period_type not in {"quarter", "year"} or self.fact_kind != "actual":
            raise FinancialContextError("Only actual quarter or year figures are supported.")
        if not isinstance(self.accounting_basis, str) or self.accounting_basis not in {"GAAP", "non-GAAP", "IFRS", "not_applicable"}:
            raise FinancialContextError("Accounting basis must be explicit.")
        start, end = _day(self.period_start), _day(self.period_end)
        duration = (end-start).days
        low, high = (70, 105) if self.period_type == "quarter" else (350, 380)
        if not low <= duration <= high:
            raise FinancialContextError("Figure period duration is incompatible with its declared type.")
        if type(self.citations) is not tuple or not 1 <= len(self.citations) <= 4 or any(not isinstance(c, RoleCitation) for c in self.citations):
            raise FinancialContextError("Each declared figure needs 1–4 immutable role citations.")
        if len(set(self.citations)) != len(self.citations):
            raise FinancialContextError("Figure citations must be distinct.")


@dataclass(frozen=True)
class ComparisonRequest:
    """Ask for a year-over-year comparison between two distinct figure IDs."""
    previous_fact_id: str
    current_fact_id: str

    def __post_init__(self):
        _text(self.previous_fact_id)
        _text(self.current_fact_id)
        if self.previous_fact_id == self.current_fact_id:
            raise FinancialContextError("Previous and current figure IDs must differ.")


@dataclass(frozen=True)
class FinancialContext:
    """One to six normalized figures plus one to three comparisons to compute from them."""
    facts: tuple[OperatorFact, ...]
    comparisons: tuple[ComparisonRequest, ...]

    def __post_init__(self):
        if type(self.facts) is not tuple or not 1 <= len(self.facts) <= 6 or any(not isinstance(f, OperatorFact) for f in self.facts):
            raise FinancialContextError("Financial context requires 1–6 explicitly normalized figures.")
        if type(self.comparisons) is not tuple or not 1 <= len(self.comparisons) <= 3 or any(not isinstance(c, ComparisonRequest) for c in self.comparisons):
            raise FinancialContextError("Financial context requires 1–3 comparison requests.")
        facts = {fact.id: fact for fact in self.facts}
        if len(facts) != len(self.facts) or len(set(self.comparisons)) != len(self.comparisons):
            raise FinancialContextError("Figure IDs and comparison requests must be unique.")
        referenced = {value for c in self.comparisons for value in (c.previous_fact_id, c.current_fact_id)}
        if referenced != set(facts):
            raise FinancialContextError("Every declared figure must participate in a known comparison.")
        for request in self.comparisons:
            previous, current = facts[request.previous_fact_id], facts[request.current_fact_id]
            identities = ("entity", "metric", "definition", "unit", "currency", "scale", "period_type", "fiscal_period", "accounting_basis", "scope", "fact_kind")
            if any(getattr(previous, key) != getattr(current, key) for key in identities) or previous.value <= 0:
                raise FinancialContextError("YoY comparisons require matching identities and a positive baseline.")
            pstart, pend = _day(previous.period_start), _day(previous.period_end)
            cstart, cend = _day(current.period_start), _day(current.period_end)
            if not 350 <= (cend-pend).days <= 380 or cstart <= pend or abs((cend-cstart).days-(pend-pstart).days) > 7:
                raise FinancialContextError("YoY periods must be nonoverlapping, compatible and one year apart.")


def parse_financial_context(value, *, company_id: str) -> FinancialContext:
    """Closed optional operator shape; no I/O, defaults, source or result guesses."""
    _issuer(company_id)
    _shape(value, ("facts", "comparisons"))
    if not isinstance(value["facts"], list) or not 1 <= len(value["facts"]) <= 6 or not isinstance(value["comparisons"], list) or not 1 <= len(value["comparisons"]) <= 3:
        raise FinancialContextError("Financial context arrays are empty, malformed or oversized.")
    facts = []
    for item in value["facts"]:
        source = dict(_shape(item, (field.name for field in fields(OperatorFact))))
        if source["entity"] != company_id:
            raise FinancialContextError("Declared figure entity does not match the selected company.")
        source["value"] = _number(source["value"])
        if not isinstance(source["scale"], str) or source["scale"] not in _SCALES:
            raise FinancialContextError("Figure scale must use an allowed exact decimal string.")
        source["scale"] = Decimal(source["scale"])
        citations = source["citations"]
        if not isinstance(citations, list) or not 1 <= len(citations) <= 4:
            raise FinancialContextError("Each declared figure needs 1–4 citation objects.")
        source["citations"] = tuple(RoleCitation(**_shape(c, ("source_role", "quote"))) for c in citations)
        facts.append(OperatorFact(**source))
    requests = tuple(ComparisonRequest(**_shape(c, ("previous_fact_id", "current_fact_id"))) for c in value["comparisons"])
    return FinancialContext(tuple(facts), requests)


def bind_financial_context(context: FinancialContext, *, company_id: str, evidence_by_role: dict[str, SourceEvidence]):
    """Bind quoted figures to acquired SEC excerpts and rederive YoY arithmetic.

    Return immutable (facts, calculations). No result is supplied by the caller.
    The same current comparative source can support both figure periods.
    """
    _issuer(company_id)
    if not isinstance(context, FinancialContext) or not isinstance(evidence_by_role, dict):
        raise FinancialContextError("Validated context and acquired role evidence are required.")
    facts, used_sources = [], {}
    for fact in context.facts:
        if fact.entity != company_id:
            raise FinancialContextError("Declared figure entity does not match the selected company.")
        citations = []
        for ref in fact.citations:
            source = evidence_by_role.get(ref.source_role)
            if not isinstance(source, SourceEvidence) or source.acquisition != "source_excerpt":
                raise FinancialContextError("A declared source role was not actually acquired as an excerpt.")
            try:
                validate_filing_url(source.url)
            except DocumentError:
                raise FinancialContextError("Financial source must use the supported canonical SEC archive URL.") from None
            url = urlsplit(source.url)
            path = re.fullmatch(r"/Archives/edgar/data/([0-9]+)/[0-9]+/[^/]+", url.path, re.ASCII)
            if url.hostname not in {"sec.gov", "www.sec.gov"} or url.port not in (None, 443) or url.query or path is None or int(path[1]) != int(company_id):
                raise FinancialContextError("Financial source archive issuer does not match the selected company.")
            published = datetime.fromisoformat(source.published_at.replace("Z", "+00:00"))
            published = published.replace(tzinfo=timezone.utc) if published.tzinfo is None else published.astimezone(timezone.utc)
            if _day(fact.period_end) > published.date():
                raise FinancialContextError("A figure period cannot end after its cited source publication day.")
            if ref.quote.encode("utf-8") not in source.excerpt.encode("utf-8"):
                raise FinancialContextError("A declared financial quotation is absent from its acquired source window.")
            if source.id in used_sources and used_sources[source.id] != source:
                raise FinancialContextError("A financial evidence ID denotes conflicting source content.")
            used_sources[source.id] = source
            citations.append(Citation(source.id, source.source_version, ref.quote))
        values = {field.name: getattr(fact, field.name) for field in fields(OperatorFact)}
        values["citations"] = tuple(citations)
        if any(ref.source_role == "current_context" for ref in fact.citations):
            value_quotes = tuple(c for ref, c in zip(fact.citations, citations) if ref.source_role != "current_context")
            if not value_quotes:
                raise FinancialContextError("Accounting context cannot replace a main value quotation.")
            # Reuse the core's exact numeric witness check on main/baseline
            # quotations alone; context may support basis, never supply the value.
            witness = NormalizedFact(**(values | {"citations": value_quotes}))
            ResearchPacket(company_id, "operator-value-witness", tuple(used_sources.values()), (witness,), is_demo=evidence_by_role[fact.citations[0].source_role].is_demo)
        facts.append(NormalizedFact(**values))
    fact_map = {fact.id: fact for fact in facts}
    calculations = tuple(comparable_change(fact_map[c.previous_fact_id], fact_map[c.current_fact_id],
                                          kind="relative_percent", comparison_basis="year_over_year") for c in context.comparisons)
    for calculation in calculations:
        with localcontext() as precision:
            precision.prec = 50
            rounded = calculation.result.quantize(Decimal("0.01"), rounding=ROUND_HALF_EVEN)
        if rounded.copy_abs() >= Decimal("100000000000000"):
            raise FinancialContextError("The calculated comparison exceeds the approved reader result range.")
    evidence = tuple(used_sources.values())
    # Reuse the core's exact citation/value and immutable-calculation checks.
    # This temporary validation packet is neither sent, stored nor published.
    ResearchPacket(company_id, "operator-financial-context-validation", evidence, tuple(facts), calculations,
                   is_demo=evidence[0].is_demo)
    return tuple(facts), calculations
