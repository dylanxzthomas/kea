"""Pure, source-only proposals from a trusted full normalized SEC snapshot.

No acquisition, environment, storage, provider, financial normalization or grants.
Rules are explicitly supplied server data; this module ships no issuer coverage.

Design: docs/design/data-sources.md
"""
from dataclasses import asdict, dataclass
from datetime import datetime
from hashlib import sha256
import json
import re

from .documents import MAX_NORMALIZED_CHARACTERS, PARSER_VERSION
from .source_documents import DocumentWindow, FilingIdentity, IndexedDocument
from .source_passages import locate_passages, validate_discovery


SCHEMA_VERSION = 'source-planner-v1'
MAXIMUM_PASSAGES = 3
MAXIMUM_SELECTED_CHARACTERS = 6_000
MAXIMUM_PASSAGE_CHARACTERS = 2_000
MAXIMUM_ANCHOR_MATCHES = 5
REASONS = {
    'unsupported_scope': 'This rule does not support the exact filing form and acquired document scope.',
    'missing_anchor': 'A required literal heading is absent. No prefix or substitute was selected.',
    'too_many_anchor_matches': 'A required literal heading exceeds the bounded match window; selection is ambiguous.',
    'ambiguous_anchor': 'More than one complete passage satisfies the rule. No first or last match was guessed.',
    'invalid_range': 'The complete heading-bounded passage is absent, too short or too long.',
    'missing_context': 'The selected passage lacks a required literal period, unit or content witness.',
    'forbidden_context': 'The selected passage contains a rule-excluded context such as a table of contents.',
    'overlapping_ranges': 'The complete selected passages overlap; no partial or concatenated replacement was made.',
}
LIMITATIONS = (
    'Source-only passage proposal: no semantic review, model permission, research generation, public display grant or publication is established.',
    'Literal period/unit/content markers do not verify column alignment, accounting definitions, currencies or comparable fiscal periods. No normalized facts or calculations were created.',
    'These passages originate from one acquired snapshot, not independent corroboration. The remainder of the filing was not selected.',
)
_ROLES = ('current', 'current_context', 'supporting_context')
_HASH = re.compile(r'[0-9a-f]{64}\Z', re.ASCII)


class SourcePlanningError(ValueError):
    """Raised when a planning rule, snapshot or proposed passage fails validation."""
    pass


def _stamp(value):
    if not isinstance(value, str) or len(value) > 40:
        raise SourcePlanningError('A bounded source acquisition clock is required.')
    try:
        result = datetime.fromisoformat(value.replace('Z', '+00:00'))
        if result.tzinfo is None:
            raise ValueError()
        return result
    except ValueError:
        raise SourcePlanningError('A valid source acquisition clock is required.') from None


def _publication(value):
    return _stamp(value + 'T00:00:00Z' if len(value) == 10 else value)


def _literal(value):
    try:
        validate_discovery(value, MAXIMUM_ANCHOR_MATCHES, 200)
    except ValueError:
        raise SourcePlanningError('Rules require bounded nonblank exact Unicode literals.') from None


def _literals(values, *, minimum=0):
    if (type(values) is not tuple or not minimum <= len(values) <= 4
            or any(not isinstance(value, str) for value in values) or len(set(values)) != len(values)):
        raise SourcePlanningError('Rules require a bounded immutable set of literal witnesses.')
    for value in values:
        _literal(value)


@dataclass(frozen=True)
class NormalizedSourceSnapshot:
    """The caller must bind raw_sha256 to its actual bounded acquisition.

    The planner can and does recompute the full normalized-text hash. Raw bytes
    are deliberately absent, so this is not independent raw-body verification.
    """
    filing: FilingIdentity
    source_url: str
    retrieved_at: str
    raw_sha256: str
    normalized_sha256: str
    parser_version: str
    text: str
    indexed_document: IndexedDocument | None = None

    def __post_init__(self):
        if not isinstance(self.filing, FilingIdentity) or self.parser_version != PARSER_VERSION:
            raise SourcePlanningError('A typed filing and supported parser receipt are required.')
        if (not isinstance(self.text, str) or not 0 < len(self.text) <= MAX_NORMALIZED_CHARACTERS
                or not self.text.strip() or any(not isinstance(value, str) or not _HASH.fullmatch(value)
                                               for value in (self.raw_sha256, self.normalized_sha256))):
            raise SourcePlanningError('A bounded complete normalized snapshot and hashes are required.')
        try:
            normalized_hash = sha256(self.text.encode('utf-8', errors='strict')).hexdigest()
        except UnicodeError:
            raise SourcePlanningError('The normalized snapshot is not valid Unicode text.') from None
        if normalized_hash != self.normalized_sha256:
            raise SourcePlanningError('The complete normalized text differs from its hash receipt.')
        retrieved = _stamp(self.retrieved_at)
        if retrieved < _publication(self.filing.published_at):
            raise SourcePlanningError('Document acquisition precedes filing publication.')
        if self.indexed_document is None:
            expected = self.filing.document_url(self.filing.primary_filename)
        else:
            indexed = self.indexed_document
            if (not isinstance(indexed, IndexedDocument) or indexed.filing != self.filing
                    or retrieved < _stamp(indexed.index_retrieved_at)):
                raise SourcePlanningError('The acquired exhibit index conflicts with its parent or clock.')
            expected = indexed.source_url
        if self.source_url != expected:
            raise SourcePlanningError('The normalized snapshot URL conflicts with its exact filing/index binding.')


@dataclass(frozen=True)
class PassageRule:
    """Literal-text rule that locates one passage in a normalized filing snapshot.

    The passage runs from `start_heading` to the first of `end_heading(s)` and
    must contain the period, unit and required literals and none of the
    forbidden ones. Length is bounded to 200-2,000 code points.
    """
    role: str
    start_heading: str
    end_heading: str | tuple[str, ...]
    period_literals: tuple[str, ...]
    unit_literals: tuple[str, ...]
    required_literals: tuple[str, ...]
    forbidden_literals: tuple[str, ...] = ('Table of Contents', 'TABLE OF CONTENTS')
    minimum_characters: int = 200
    maximum_characters: int = MAXIMUM_PASSAGE_CHARACTERS

    def __post_init__(self):
        if self.role not in _ROLES:
            raise SourcePlanningError('A supported current-snapshot passage role is required.')
        _literal(self.start_heading)
        _literals(self.end_headings, minimum=1)
        if self.start_heading in self.end_headings:
            raise SourcePlanningError('A passage needs distinct literal start and end headings.')
        _literals(self.period_literals, minimum=1)
        _literals(self.unit_literals, minimum=1)
        _literals(self.required_literals, minimum=1)
        _literals(self.forbidden_literals)
        if (type(self.minimum_characters) is not int or type(self.maximum_characters) is not int
                or not 200 <= self.minimum_characters <= self.maximum_characters <= MAXIMUM_PASSAGE_CHARACTERS):
            raise SourcePlanningError('A complete passage must be bounded from 200 through 2000 code points.')

    @property
    def end_headings(self):
        return (self.end_heading,) if isinstance(self.end_heading, str) else self.end_heading


@dataclass(frozen=True)
class SelectionRule:
    """Server-side rule mapping filing forms to up to three ordered passage rules.

    `document_scope` 'primary' covers 10-Q, 10-K and 424B4 primary documents;
    'index_bound_ex99_1' covers the EX-99.1 exhibit of 8-K and 6-K filings.
    """
    rule_id: str
    document_scope: str
    forms: tuple[str, ...]
    passages: tuple[PassageRule, ...]

    def __post_init__(self):
        allowed = {'primary': {'10-Q', '10-K', '424B4'}, 'index_bound_ex99_1': {'8-K', '6-K'}}
        if (not isinstance(self.rule_id, str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.:-]{0,99}', self.rule_id, re.ASCII)
                or not isinstance(self.document_scope, str) or self.document_scope not in allowed):
            raise SourcePlanningError('An explicit bounded server rule and document scope are required.')
        if (type(self.forms) is not tuple or not self.forms or len(self.forms) > len(allowed[self.document_scope])
                or any(not isinstance(form, str) or form not in allowed[self.document_scope] for form in self.forms)
                or len(set(self.forms)) != len(self.forms)):
            raise SourcePlanningError('Only explicitly supported forms can use this source-only rule.')
        if (type(self.passages) is not tuple or not 1 <= len(self.passages) <= MAXIMUM_PASSAGES
                or any(not isinstance(passage, PassageRule) for passage in self.passages)
                or tuple(passage.role for passage in self.passages) != _ROLES[:len(self.passages)]):
            raise SourcePlanningError('Select one through three ordered current-snapshot passage roles.')


@dataclass(frozen=True)
class LiteralWitness:
    """Where a required literal was found inside a planned passage (character offsets)."""
    kind: str
    literal: str
    start_character: int
    end_character: int


@dataclass(frozen=True)
class PlannedPassage:
    """A proposed passage: its role, character range in the snapshot, text and literal witnesses."""
    role: str
    start_character: int
    end_character: int
    text: str
    witnesses: tuple[LiteralWitness, ...]

    @property
    def window(self):
        return DocumentWindow(self.start_character, self.end_character - self.start_character)


@dataclass(frozen=True)
class SourceReceipt:
    """Identity and hashes of the normalized filing snapshot a plan was made from."""
    filing: FilingIdentity
    source_url: str
    retrieved_at: str
    raw_sha256: str
    normalized_sha256: str
    normalized_characters: int
    parser_version: str
    indexed_document: IndexedDocument | None


@dataclass(frozen=True)
class SelectionOutcome:
    """Result of planning: status, optional reason code, the source receipt and selected passages."""
    schema_version: str
    status: str
    reason_code: str | None
    rule_id: str
    selection_id: str | None
    source: SourceReceipt
    passages: tuple[PlannedPassage, ...]
    limitations: tuple[str, ...] = LIMITATIONS

    @property
    def reason(self):
        return None if self.reason_code is None else REASONS[self.reason_code]


def _line_heading(text, start, end):
    before = text.rfind('\n', 0, start) + 1
    after = text.find('\n', end)
    if after < 0:
        after = len(text)
    return not text[before:start].strip() and not text[end:after].strip()


def plan_passages(snapshot, rule):
    """Select complete exact heading-bounded passages or return no passages.

    Positive literal witnesses exclude a typical TOC-only match; explicit TOC
    exclusions and ambiguity refusal are additional guards, not semantic proof.
    Every failed role fails the complete plan. No prefix, truncation, concatenation
    or financial fact is manufactured. Input strings are never normalized.
    """
    if not isinstance(snapshot, NormalizedSourceSnapshot) or not isinstance(rule, SelectionRule):
        raise SourcePlanningError('A frozen normalized snapshot and server selection rule are required.')
    source = SourceReceipt(snapshot.filing, snapshot.source_url, snapshot.retrieved_at, snapshot.raw_sha256,
                           snapshot.normalized_sha256, len(snapshot.text), snapshot.parser_version, snapshot.indexed_document)
    def blocked(code):
        return SelectionOutcome(SCHEMA_VERSION, 'needs_source_selection', code, rule.rule_id, None, source, ())
    indexed = snapshot.indexed_document is not None
    if snapshot.filing.form not in rule.forms or indexed != (rule.document_scope == 'index_bound_ex99_1'):
        return blocked('unsupported_scope')
    text, cache, chosen = snapshot.text, {}, []
    def anchors(literal):
        if literal not in cache:
            cache[literal] = locate_passages(text, literal, maximum_matches=MAXIMUM_ANCHOR_MATCHES, snippet_characters=200)
        return cache[literal]
    for passage in rule.passages:
        starts, start_more = anchors(passage.start_heading)
        closing = [anchors(heading) for heading in passage.end_headings]
        ends = [position for matches, _ in closing for position in matches]
        if start_more or any(more for _, more in closing) or len(ends) > MAXIMUM_ANCHOR_MATCHES:
            return blocked('too_many_anchor_matches')
        if not starts or not ends:
            return blocked('missing_anchor')
        candidates, context_missing, context_forbidden = [], False, False
        for first in starts:
            if not _line_heading(text, first.start_character, first.end_character):
                continue
            for last in ends:
                start, end = first.start_character, last.start_character
                if (end <= first.end_character or not passage.minimum_characters <= end - start <= passage.maximum_characters
                        or not _line_heading(text, last.start_character, last.end_character)):
                    continue
                # A complete section cannot jump over another explicit start or
                # closing heading. This prevents a short TOC entry from growing
                # into a later real section merely to collect its witnesses.
                boundaries = (*starts, *ends)
                if any(first.end_character <= boundary.start_character < end
                       and _line_heading(text, boundary.start_character, boundary.end_character)
                       for boundary in boundaries):
                    continue
                if any(text.find(literal, start, end) >= 0 for literal in passage.forbidden_literals):
                    context_forbidden = True
                    continue
                witnesses, missing = [], False
                for kind, literals in (('period', passage.period_literals), ('unit', passage.unit_literals), ('content', passage.required_literals)):
                    for literal in literals:
                        found = text.find(literal, start, end)
                        if found < 0:
                            missing = True
                            break
                        witnesses.append(LiteralWitness(kind, literal, found, found + len(literal)))
                    if missing:
                        break
                if missing:
                    context_missing = True
                    continue
                candidates.append(PlannedPassage(passage.role, start, end, text[start:end], tuple(witnesses)))
        if len(candidates) > 1:
            return blocked('ambiguous_anchor')
        if not candidates:
            return blocked('forbidden_context' if context_forbidden else ('missing_context' if context_missing else 'invalid_range'))
        chosen.append(candidates[0])
    ordered = sorted(chosen, key=lambda passage: passage.start_character)
    if (sum(len(passage.text) for passage in chosen) > MAXIMUM_SELECTED_CHARACTERS
            or any(left.end_character > right.start_character for left, right in zip(ordered, ordered[1:]))):
        return blocked('overlapping_ranges')
    # Stable content/rule identity excludes acquisition clocks. Receipts keep
    # both original document and index clocks; rechecking identical bytes does
    # not silently authorize another paid generation under a new plan identity.
    identity_source = asdict(source)
    identity_source.pop('retrieved_at')
    if identity_source['indexed_document'] is not None:
        identity_source['indexed_document'].pop('index_retrieved_at')
    identity = {'schema': SCHEMA_VERSION, 'source': identity_source, 'rule': asdict(rule),
                'passages': [asdict(passage) for passage in chosen]}
    fingerprint = sha256(json.dumps(identity, ensure_ascii=False, allow_nan=False, sort_keys=True, separators=(',', ':')).encode('utf-8')).hexdigest()
    return SelectionOutcome(SCHEMA_VERSION, 'ready', None, rule.rule_id, 'source-selection:' + fingerprint, source, tuple(chosen))
