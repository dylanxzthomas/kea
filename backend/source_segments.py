"""Frozen indexed-source-segments-v1 partition and exact range resolution.

Indices refer to the original excerpt, not normalized/repaired model text.
Changing this algorithm requires a new catalog/projection version for replay.

Design: docs/design/data-sources.md
"""
from dataclasses import dataclass


INPUT_PROJECTION_VERSION = "indexed-source-segments-v1"
PREFERRED_MINIMUM = 200
TARGET_CHARACTERS = 320
MAX_SEGMENT_CHARACTERS = 400
MAX_EXCERPT_CHARACTERS = 12_000
MAX_RESOLVED_QUOTE_CHARACTERS = 2_000


class SegmentSelectionError(ValueError):
    """Safe bounded catalog/selection error; never reflects source text."""


@dataclass(frozen=True)
class SourceSegment:
    """One numbered slice of an excerpt; `text` is exactly excerpt[start:end] (at most 400 characters)."""
    number: int
    start: int
    end: int
    text: str

    def __post_init__(self):
        if (any(type(value) is not int for value in (self.number, self.start, self.end))
                or self.number < 1 or self.start < 0 or self.end <= self.start
                or not isinstance(self.text, str) or not 1 <= len(self.text) <= MAX_SEGMENT_CHARACTERS
                or self.end-self.start != len(self.text)):
            raise SegmentSelectionError("Invalid bounded source segment.")


def segment_excerpt(excerpt):
    """Partition every code point exactly once; never strip or normalize it.

    Prefer line endings near 320 within the 200–400 window, then whitespace;
    a long unbroken line/token splits at 320. The final segment may be shorter.
    CRLF stays together. A word boundary includes its original trailing space.
    """
    if not isinstance(excerpt, str) or len(excerpt) > MAX_EXCERPT_CHARACTERS:
        raise SegmentSelectionError("Source excerpt exceeds the catalog bound.")
    try:
        excerpt.encode("utf-8")
    except UnicodeError:
        raise SegmentSelectionError("Source excerpt is not valid UTF-8 text.") from None
    segments, start = [], 0
    while start < len(excerpt):
        if len(excerpt)-start <= MAX_SEGMENT_CHARACTERS:
            end = len(excerpt)
        else:
            lower, upper = start+PREFERRED_MINIMUM, start+MAX_SEGMENT_CHARACTERS
            candidates = [index for index in range(lower, upper+1)
                          if excerpt[index-1] == "\n" or (excerpt[index-1] == "\r" and excerpt[index:index+1] != "\n")]
            if not candidates:
                candidates = [index for index in range(lower, upper+1)
                              if excerpt[index-1].isspace() and not (excerpt[index-1] == "\r" and excerpt[index:index+1] == "\n")]
            end = min(candidates, key=lambda index: (abs(index-start-TARGET_CHARACTERS), index)) if candidates else start+TARGET_CHARACTERS
            # Do not split CRLF even when the hard fallback hits its midpoint.
            if excerpt[end-1:end+1] == "\r\n":
                end += 1
        segments.append(SourceSegment(len(segments)+1, start, end, excerpt[start:end]))
        start = end
    return tuple(segments)


@dataclass(frozen=True)
class EvidenceSegments:
    """An evidence excerpt and its segment catalog, so a model can cite segments instead of retyping quotes."""
    evidence_id: str
    source_version: str
    excerpt: str
    segments: tuple[SourceSegment, ...]

    def __post_init__(self):
        if (any(not isinstance(value, str) or not value.strip() or len(value) > 300
                for value in (self.evidence_id, self.source_version))
                or self.segments != segment_excerpt(self.excerpt) or not self.segments):
            raise SegmentSelectionError("Invalid original-source segment catalog.")

    def model_segments(self):
        return [{"id": segment.number, "text": segment.text} for segment in self.segments]

    def resolve(self, citation):
        """Turn a {evidence_id, source_version, start_segment, end_segment} citation into the exact quote.

        Raises SegmentSelectionError for a wrong source, out-of-range or reversed
        segments, or a quote longer than 2,000 characters.
        """
        if (not isinstance(citation, dict)
                or set(citation) != {"evidence_id", "source_version", "start_segment", "end_segment"}
                or citation["evidence_id"] != self.evidence_id or citation["source_version"] != self.source_version):
            raise SegmentSelectionError("Unknown, altered or wrong-version indexed citation.")
        first, last = citation["start_segment"], citation["end_segment"]
        if type(first) is not int or type(last) is not int or not 1 <= first <= last <= len(self.segments):
            raise SegmentSelectionError("Indexed citation requires an ordered in-range integer selection.")
        start, end = self.segments[first-1].start, self.segments[last-1].end
        if end-start > MAX_RESOLVED_QUOTE_CHARACTERS:
            raise SegmentSelectionError("Resolved source quotation exceeds 2000 characters.")
        return {"evidence_id": self.evidence_id, "source_version": self.source_version,
                "quote": self.excerpt[start:end]}


def catalog_for(evidence):
    return EvidenceSegments(evidence.id, evidence.source_version, evidence.excerpt, segment_excerpt(evidence.excerpt))
