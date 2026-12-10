"""Pure, bounded YoY comparison projection and reader validation.

Arithmetic is calculated from explicitly typed source figures, never model prose.
These checks do not establish the semantic meaning of a table or source quote.

Design: docs/design/company-research.md
"""
from __future__ import annotations

from dataclasses import replace
from datetime import date, datetime, timezone
from decimal import Decimal, ROUND_HALF_EVEN, localcontext
import re

from .research import Citation, NormalizedFact, ResearchPacket, ResearchValidationError, comparable_change


class ComparisonError(ValueError):
    """A selected financial comparison cannot be represented faithfully."""


_FIGURE_FIELDS = {
    "id", "entity", "metric", "definition", "value", "unit", "currency", "scale",
    "period_start", "period_end", "period_type", "fiscal_period", "accounting_basis",
    "scope", "fact_kind", "citations",
}
_COMPARISON_FIELDS = {
    "id", "kind", "comparison_basis", "result", "result_unit", "formula", "rounding", "previous", "current",
}
_VALUE = re.compile(r"-?(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,4})?\Z", re.ASCII)
_RESULT = re.compile(r"-?(?:0|[1-9][0-9]{0,13})\.[0-9]{2}\Z", re.ASCII)
_CIK = re.compile(r"[0-9]{10}\Z", re.ASCII)
_DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}\Z", re.ASCII)
_STAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+-][0-9]{2}:[0-9]{2})\Z", re.ASCII)
_ARCHIVE = re.compile(r"https://www\.sec\.gov/Archives/edgar/data/([1-9][0-9]{0,9})/[0-9]{18}/[A-Za-z0-9][A-Za-z0-9_.-]{0,199}\Z", re.ASCII)
_SCALES = {"1", "1000", "1000000", "1000000000"}
_FORMULA = "(current - previous) / previous * 100"


def _text(value, maximum=300):
    if not isinstance(value, str) or not value.strip() or len(value) > maximum:
        raise ComparisonError("Comparison text is missing or oversized.")
    return value


def _shape(value, fields):
    if not isinstance(value, dict) or set(value) != fields:
        raise ComparisonError("Comparison object has missing or unknown fields.")
    return value


def _decimal(value, *, result=False):
    if not isinstance(value, str) or not (_RESULT if result else _VALUE).fullmatch(value):
        raise ComparisonError("Comparison decimals must use the bounded canonical string format.")
    number = Decimal(value)
    if number.is_zero() and value.startswith("-"):
        raise ComparisonError("Negative zero is not a comparison value.")
    return number


def _day(value):
    if not isinstance(value, str) or not _DAY.fullmatch(value):
        raise ComparisonError("Comparison periods require real ISO calendar dates.")
    try:
        return date.fromisoformat(value)
    except ValueError:
        raise ComparisonError("Comparison periods require real ISO calendar dates.") from None


def _publication_day(value):
    if isinstance(value, str) and _DAY.fullmatch(value):
        return _day(value)
    if not isinstance(value, str) or len(value) > 40 or not _STAMP.fullmatch(value):
        raise ComparisonError("Cited comparison sources need a valid publication date or timestamp.")
    try:
        if not value.endswith("Z"):
            hours, minutes = map(int, value[-5:].split(":"))
            if hours > 23 or minutes > 59:
                raise ValueError()
        return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(timezone.utc).date()
    except (ValueError, OverflowError):
        raise ComparisonError("Cited comparison sources need a valid publication date or timestamp.") from None


def _sources(sources):
    if not isinstance(sources, list):
        raise ComparisonError("Comparison sources must be an array.")
    result = {}
    for source in sources:
        if not isinstance(source, dict) or not {"id", "url", "published_at", "excerpt"}.issubset(source):
            raise ComparisonError("A comparison source is malformed.")
        identity = _text(source["id"])
        if identity in result:
            raise ComparisonError("Comparison source identities must be unique.")
        result[identity] = source
    return result


def _figure(value, sources, company_id):
    _shape(value, _FIGURE_FIELDS)
    for key in ("id", "entity", "metric", "definition", "fiscal_period", "accounting_basis", "scope"):
        _text(value[key])
    entity = value["entity"]
    if not _CIK.fullmatch(entity) or int(entity) == 0 or (company_id is not None and entity != company_id):
        raise ComparisonError("Comparison figure must match the selected issuer CIK.")
    number = _decimal(value["value"])
    if not isinstance(value["scale"], str) or value["scale"] not in _SCALES:
        raise ComparisonError("Comparison figure uses an unsupported scale.")
    if value["unit"] not in ("currency", "count") or value["period_type"] not in ("quarter", "year") or value["fact_kind"] != "actual":
        raise ComparisonError("Only actual currency/count quarter/year figures are supported.")
    currency = value["currency"]
    if (value["unit"] == "currency" and (not isinstance(currency, str) or not re.fullmatch(r"[A-Z]{3}", currency, re.ASCII))) or (value["unit"] == "count" and currency is not None):
        raise ComparisonError("Comparison currency does not match its unit.")
    end = _day(value["period_end"])
    _day(value["period_start"])
    citations = value["citations"]
    if not isinstance(citations, list) or not 1 <= len(citations) <= 4:
        raise ComparisonError("Comparison figures require one through four citations.")
    seen, bound = set(), []
    for citation in citations:
        _shape(citation, {"evidence_id", "quote"})
        evidence_id, quote = _text(citation["evidence_id"]), _text(citation["quote"], 12000)
        if (evidence_id, quote) in seen or evidence_id not in sources:
            raise ComparisonError("Comparison citation is duplicate or unknown.")
        seen.add((evidence_id, quote))
        source = sources[evidence_id]
        if not isinstance(source["excerpt"], str) or quote not in source["excerpt"]:
            raise ComparisonError("Comparison quote must occur exactly in its acquired source excerpt.")
        url = source["url"]
        archive = _ARCHIVE.fullmatch(url) if isinstance(url, str) else None
        if archive is None or ".." in url.rsplit("/", 1)[1] or int(archive[1]) != int(entity):
            raise ComparisonError("Comparison source must bind to the issuer's canonical SEC archive URL.")
        if end > _publication_day(source["published_at"]):
            raise ComparisonError("Comparison period cannot end after its cited source publication day.")
        # Wire evidence identity already binds the saved version; this local
        # marker is solely for reusing typed arithmetic/quote-value validation.
        bound.append(Citation(evidence_id, "reader-bound-evidence", quote))
    try:
        fact = NormalizedFact(**{key: value[key] for key in _FIGURE_FIELDS - {"value", "scale", "citations"}},
                              value=number, scale=Decimal(value["scale"]), citations=tuple(bound))
    except (ResearchValidationError, TypeError, ValueError):
        raise ComparisonError("Comparison financial identity or period is invalid.") from None
    # Mirror the core's bounded numeric token/value check. Occurrence is not
    # proof that the quote's header/unit/metric was normalized correctly.
    observed = []
    for citation in citations:
        for match in re.finditer(r"(?<!\w)(?:[$€£])?[-+]?\d[\d,]*(?:\.\d+)?(?:%|\b)", citation["quote"]):
            observed.append(Decimal(match[0].lstrip("$€£").replace(",", "").rstrip("%")))
    if number not in observed:
        raise ComparisonError("Comparison value is absent from its supporting quotes.")
    return fact


def _rounded(previous, current):
    with localcontext() as context:
        context.prec = 80
        result = ((current - previous) / previous * 100).quantize(Decimal("0.01"), rounding=ROUND_HALF_EVEN)
        return format(abs(result) if result.is_zero() else result, ".2f")


def validate_comparisons(comparisons, sources, *, company_id=None):
    """Validate a selected reader array, without I/O or mutating the payload."""
    if not isinstance(comparisons, list) or len(comparisons) > 3:
        raise ComparisonError("Comparisons must be an array of at most three items.")
    if company_id is not None and (not isinstance(company_id, str) or not _CIK.fullmatch(company_id) or int(company_id) == 0):
        raise ComparisonError("Selected comparison issuer CIK is invalid.")
    if not comparisons:
        return
    source_map, seen, figures = _sources(sources), set(), {}
    for item in comparisons:
        _shape(item, _COMPARISON_FIELDS)
        identity = _text(item["id"])
        if identity in seen:
            raise ComparisonError("Comparison identities must be unique.")
        seen.add(identity)
        if (item["kind"], item["comparison_basis"], item["result_unit"], item["formula"], item["rounding"]) != (
            "relative_percent", "year_over_year", "percent_change", _FORMULA, "half_even_2dp",
        ):
            raise ComparisonError("Only explicitly rounded year-over-year relative-percent comparisons are supported.")
        _decimal(item["result"], result=True)
        previous, current = (_figure(item[key], source_map, company_id) for key in ("previous", "current"))
        if previous.id == current.id:
            raise ComparisonError("Previous and current financial figure identities must differ.")
        for role, fact in (("previous", previous), ("current", current)):
            if fact.id in figures and figures[fact.id] != item[role]:
                raise ComparisonError("A financial figure identity cannot denote conflicting content.")
            figures[fact.id] = item[role]
        try:
            comparable_change(previous, current, comparison_basis="year_over_year")
        except (ResearchValidationError, TypeError, ValueError):
            raise ComparisonError("Comparison figures have incompatible identities or year-over-year periods.") from None
        if item["result"] != _rounded(previous.value, current.value):
            raise ComparisonError("Comparison result does not equal the specified rounded source arithmetic.")


def _project_figure(fact):
    return {key: (format(fact.value, "f") if key == "value" else format(fact.scale, "f") if key == "scale" else
                  [{"evidence_id": citation.evidence_id, "quote": citation.quote} for citation in fact.citations] if key == "citations" else getattr(fact, key))
            for key in _FIGURE_FIELDS}


def project_comparisons(packet):
    """Project <=3 supported typed calculations; unsupported legacy scope stays internal.

    Publication/review authorization belongs to the caller. Tampered packet
    arithmetic fails; no calculation is generated from a draft's text.
    """
    if not isinstance(packet, ResearchPacket):
        raise ComparisonError("Comparison projection requires a typed research packet.")
    try:
        replace(packet)  # Revalidate immutable citation/value/calculation binding.
    except (ResearchValidationError, TypeError, ValueError, AttributeError):
        raise ComparisonError("Comparison packet arithmetic or provenance is invalid.") from None
    facts = {fact.id: fact for fact in packet.facts}
    evidence_by_id = {evidence.id: evidence for evidence in packet.evidence}
    sources = [{"id": evidence.id, "url": evidence.url, "published_at": evidence.published_at, "excerpt": evidence.excerpt}
               for evidence in packet.evidence]
    projected = []
    for calculation in packet.calculations:
        if calculation.kind != "relative_percent" or calculation.comparison_basis != "year_over_year":
            continue
        previous, current = facts[calculation.previous_fact_id], facts[calculation.current_fact_id]
        if any(fact.unit not in {"currency", "count"} or fact.period_type not in {"quarter", "year"} or fact.fact_kind != "actual" for fact in (previous, current)):
            continue
        pair = [_project_figure(fact) for fact in (previous, current)]
        # Broader existing Decimal precision/scale remains authoritative in the
        # full record; never round inputs or relabel an unsupported calculation.
        if any(not _VALUE.fullmatch(fact["value"]) or fact["scale"] not in _SCALES or
               (Decimal(fact["value"]).is_zero() and fact["value"].startswith("-")) or len(fact["citations"]) > 4 for fact in pair):
            continue
        result = _rounded(previous.value, current.value)
        if not _RESULT.fullmatch(result):
            continue
        if any(evidence_by_id[citation.evidence_id].acquisition != "source_excerpt"
               for fact in (previous, current) for citation in fact.citations):
            raise ComparisonError("Comparison figures require actually acquired source excerpts.")
        item = {"id": calculation.id, "kind": calculation.kind, "comparison_basis": calculation.comparison_basis,
                "result": result, "result_unit": calculation.result_unit, "formula": calculation.formula,
                "rounding": "half_even_2dp", "previous": pair[0], "current": pair[1]}
        validate_comparisons([item], sources, company_id=packet.company_id)
        projected.append(item)
        if len(projected) == 3:
            break
    if projected:
        validate_comparisons(projected, sources, company_id=packet.company_id)
    return projected
