"""Read direct inline XBRL monetary facts from exact duration and optional segment contexts."""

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


def _dimension_member(entity, axis):
    names = _child_names(entity)
    if names == ["identifier"]:
        return None
    if axis is None or names != ["identifier", "segment"] or len(entity[1]) != 1:
        return False
    member = entity[1][0]
    if member.tag != f"{{{DIMENSIONS}}}explicitMember" or member.get("dimension") != axis or len(member):
        return False
    return member.text or False


def monetary_facts(html, *, issuer, currency, periods, fields, outlays, scales, plain_fields=(), dimension_axis=None):
    contexts = {}
    for identifier, node in _instance_elements(html, _CONTEXT, "context"):
        if _child_names(node) != ["entity", "period"]:
            continue
        entity, period = node
        member = _dimension_member(entity, dimension_axis)
        if (member is False or entity[0].text != issuer
                or entity[0].get("scheme") != "http://www.sec.gov/CIK"
                or _child_names(period) != ["startDate", "endDate"]):
            continue
        start, end = (child.text for child in period)
        if valid_filing_date(start) and valid_filing_date(end) and (start, end) in periods:
            contexts[identifier] = ((start, end), member)

    units = {identifier for identifier, node in _instance_elements(html, _UNIT, "unit")
             if _child_names(node) == ["measure"] and node[0].text == f"iso4217:{currency}"}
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
