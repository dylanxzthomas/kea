"""Read direct inline XBRL monetary facts from exact duration and optional segment contexts.

Design: docs/design/data-sources.md
"""

from decimal import Decimal
from html.parser import HTMLParser
import re
from xml.etree import ElementTree

from .research_api import valid_filing_date


INSTANCE = "http://www.xbrl.org/2003/instance"
DIMENSIONS = "http://xbrl.org/2006/xbrldi"
_CONTEXT = re.compile(r"<xbrli:context\b[^>]*>.*?</xbrli:context\s*>", re.DOTALL)
_UNIT = re.compile(r"<xbrli:unit\b[^>]*>.*?</xbrli:unit\s*>", re.DOTALL)
_NUMBER = re.compile(r"(?:[0-9]{1,15}|[0-9]{1,3}(?:,[0-9]{3}){1,4})(?:\.[0-9]{1,6})?\Z", re.ASCII)
_PLAIN_NUMBER = re.compile(r"[0-9]{1,15}(?:\.[0-9]{1,6})?\Z", re.ASCII)


def _instance_elements(html, pattern, label):
    seen = set()
    for match in pattern.finditer(html):
        try:
            node = ElementTree.fromstring(
                f'<root xmlns:xbrli="{INSTANCE}" xmlns:xbrldi="{DIMENSIONS}">{match[0]}</root>'
            )[0]
        except ElementTree.ParseError:
            continue  # Dimensions using other namespaces cannot establish whole-issuer scope.
        identifier = node.get("id")
        if not identifier:
            continue
        if identifier in seen:
            raise ValueError(f"The filing repeats an XBRL {label} identifier.")
        seen.add(identifier)
        yield identifier, node


def _child_names(node):
    namespace = f"{{{INSTANCE}}}"
    return [child.tag[len(namespace):] if child.tag.startswith(namespace) else "" for child in node]


def _dimension_member(entity, axis, required_dimension):
    names = _child_names(entity)
    if names == ["identifier"]:
        return None
    if axis is None or names != ["identifier", "segment"]:
        return False
    segment = entity[1]
    if len(segment) != (2 if required_dimension else 1):
        return False
    if any(member.tag != f"{{{DIMENSIONS}}}explicitMember" or len(member) for member in segment):
        return False
    members = {member.get("dimension"): member.text for member in segment}
    if len(members) != len(segment) or (required_dimension and members.get(required_dimension[0]) != required_dimension[1]):
        return False
    return members.get(axis) or False


def monetary_facts(html, *, issuer, currency, periods, fields, outlays, scales, plain_fields=(), dimension_axis=None,
                   required_dimension=None):
    """Read direct inline XBRL currency facts for an issuer, by period and field.

    Only ix:nonFraction values in `currency` with an allowed scale and an
    issuer/period context (and dimension member, when scoped) are kept.
    """
    return _facts(html, issuer=issuer, measure=f"iso4217:{currency}", periods=periods, fields=fields,
                  outlays=outlays, scales=scales, plain_fields=plain_fields, dimension_axis=dimension_axis,
                  required_dimension=required_dimension)


def instant_facts(html, *, issuer, measure, day, fields, scales):
    """Read direct inline XBRL point-in-time facts (e.g. balance sheet) for one day; {} if none."""
    return _facts(html, issuer=issuer, measure=measure, periods={(day, day)}, fields=fields,
                  outlays=(), scales=scales, plain_fields=(), instant=True).get((day, day), {})


def _facts(html, *, issuer, measure, periods, fields, outlays, scales, plain_fields, dimension_axis=None,
           required_dimension=None, instant=False):
    contexts = {}
    period_tags = ["instant"] if instant else ["startDate", "endDate"]
    for identifier, node in _instance_elements(html, _CONTEXT, "context"):
        if _child_names(node) != ["entity", "period"]:
            continue
        entity, period = node
        member = _dimension_member(entity, dimension_axis, required_dimension)
        if (member is False or entity[0].text != issuer
                or entity[0].get("scheme") != "http://www.sec.gov/CIK"
                or _child_names(period) != period_tags):
            continue
        start, end = (period[0].text, period[-1].text)
        if valid_filing_date(start) and valid_filing_date(end) and (start, end) in periods:
            contexts[identifier] = ((start, end), member)

    units = {identifier for identifier, node in _instance_elements(html, _UNIT, "unit")
             if _child_names(node) == ["measure"] and node[0].text == measure}
    parser = _DirectFacts(contexts, units, fields, outlays, scales, plain_fields, dimension_axis is not None)
    parser.feed(html)
    parser.close()
    return parser.amounts


class _DirectFacts(HTMLParser):
    def __init__(self, contexts, units, fields, outlays, scales, plain_fields, scoped):
        super().__init__(convert_charrefs=True)
        self.contexts, self.units, self.fields = contexts, units, fields
        self.outlays, self.scales, self.plain_fields = outlays, scales, plain_fields
        self.scoped = scoped
        self.amounts = {}
        self.candidate = None

    def handle_starttag(self, tag, attributes):
        if self.candidate is not None:
            self.candidate = None  # Supported facts contain only a direct scalar.
        if tag != "ix:nonfraction":
            return
        attrs = dict(attributes)
        context = self.contexts.get(attrs.get("contextref"))
        if context is None:
            return
        period, member = context
        concept = attrs.get("name")
        field = self.fields.get((concept, member) if self.scoped else concept)
        if (len(attrs) != len(attributes) or not field or attrs.get("unitref") not in self.units
                or attrs.get("scale") not in self.scales or attrs.get("sign") not in (None, "-")
                or "xsi:nil" in attrs or (field in self.outlays and attrs.get("sign") == "-")):
            return
        expression = _NUMBER
        if attrs.get("format") != "ixt:num-dot-decimal":
            if "format" in attrs or field not in self.plain_fields:
                return
            expression = _PLAIN_NUMBER
        self.candidate = field, period, attrs, expression, []

    def handle_data(self, data):
        if self.candidate is not None:
            self.candidate[4].append(data)

    def handle_endtag(self, tag):
        if tag != "ix:nonfraction" or self.candidate is None:
            return
        field, period, attrs, expression, fragments = self.candidate
        self.candidate = None
        displayed = "".join(fragments).strip()
        if not expression.fullmatch(displayed):
            return
        value = Decimal((attrs.get("sign") or "") + displayed.replace(",", ""))
        amount = value.scaleb(int(attrs["scale"]))
        self.amounts.setdefault(period, {}).setdefault(field, set()).add(amount)
