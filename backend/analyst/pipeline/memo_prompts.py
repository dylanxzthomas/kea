"""The memo prompts, ported from analyst-lab/memo.py (November 2026) with the wider
document set and the driver-first analyst switched on, as adopted. Keep in step with the lab.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from . import driverstep, roles

WIDE_DOCUMENTS = """"document_notes" are notes taken from primary documents, listed under "documents". Each note has an id, a point, and a quote that code has confirmed appears word for word in the document. The id's prefix says which document it came from:
- AR, QR, RR, EC: the company's latest annual report, quarterly report, results release and earnings call.
- PA: LAST YEAR'S annual report. Use it to see what changed: targets met or missed, risks added or dropped.
- E2, E3: the two EARLIER earnings calls. Use them to judge whether management did what it said it would; say so in the memo where its record matters to a case.
- PX: the proxy statement: how management is paid, what it owns, and governance.
- CU: the 8-K reports since the last periodic report: events between reports.
- C1, C2: a COMPETITOR's own latest results release (named under "documents" as "about"). These are the competitor's words about itself. Prefer them to news when describing competitors.

"figures" also carries "insider_trades": open-market buying and selling by officers and directors over the last 180 days, totalled by code from SEC filings. Cite its numbers in "figures_cited" like any other figure.
"""

INTRO = """THE COMPANY FILE HAS FOUR PARTS.

"figures" is the evidence file described below: reported numbers and ratios calculated by code.

"document_notes" are notes taken from the company's own documents, listed under "documents": its latest annual report, quarterly report, results release and earnings call. Each note has an id, a point, and a quote that code has confirmed appears word for word in the document. These are primary sources.

"news" holds recent items found by web search, each with an id, its sources and a "corroboration" label set by code: "corroborated" means two or more different sites reported it, "single source" means one. "consensus" and "competitors" come from the same search.

The figures may carry a "figures_note". It says either that code has brought the trailing figures and the starting earnings up to date from the latest results release, in which case use them as they are and do not adjust your cases for stale earnings; or that a later quarter could not be brought in, in which case take that quarter's numbers from the release and the call, cite them by note id, and consider "normal_margin" as the earnings basis so the cases start from current earnings.

How to cite. A number from "figures" goes in "figures_cited" as before. Anything from a document or from news is cited by its id (for example "RR-4", "EC-12", "N-3") in the "citations" list beside the claim; do not put those numbers in "figures_cited". A claim that rests only on single-source news must be listed in "single_source_claims". If you quote a document, use the note's quote exactly and list it in "quotes_used". Do not use company-specific facts from memory: if it is not in the file, it is a data gap.

"""

MEMO_SCHEMA = roles.CASE_SCHEMA.replace(
    '"reasoning": "why this growth, this return and this many years"}]},',
    '"reasoning": "why this growth, this return and this many years",\n'
    '                          "build": {"revenue": "what revenue does over the advantage period and why: volumes, prices, customers, market share",\n'
    '                                    "margin": "where the margin goes and why",\n'
    '                                    "share_count": "buybacks or dilution",\n'
    '                                    "how_this_gives_the_earnings_growth": "the arithmetic in words, from revenue and margin to earnings per share"},\n'
    '                          "citations": ["ids"]}]},'
).rstrip().rstrip("}") + """ "memo": {
   "what_the_price_assumes": "one or two plain sentences a non-specialist can follow",
   "reasons": [{"reason": "one plain sentence on why you disagree with the price, or agree with it", "citations": ["ids"]}],   // at most three
   "risks": [{"risk": "one plain sentence", "citations": ["ids"]}],   // what could make the call wrong
   "change_conditions": [{"condition": "what would change the call", "measure": "the reported number or event to watch", "threshold": "the level that triggers it", "check_by": "YYYY-MM-DD", "where_it_will_be_reported": "..."}],   // at least three, each checkable on a date
   "competitors": {"summary": "who competes and how the company stands against them", "citations": ["ids"]},
   "versus_consensus": {"consensus_view": "what analysts expect", "differs": true or false, "how": "where this memo differs, or a plain statement that it does not", "citations": ["ids"]},
   "quotes_used": [{"note_id": "id", "quote": "the note's quote, exactly"}],
   "single_source_claims": ["ids of single-source news items this memo relies on"]
 }
}"""
assert '"build"' in MEMO_SCHEMA and '"memo"' in MEMO_SCHEMA

def _pro_schema() -> str:
    out = MEMO_SCHEMA
    for old, new in (
        ('                          "citations": ["ids"]}]},',
         '                          "driver_settings": [{"driver": "the driver\'s name exactly as in memo.drivers", "setting": "what this driver does in this case, with a number"}],   // one for every driver\n'
         '                          "citations": ["ids"]}]},'),
        ('"check_by": "YYYY-MM-DD", ', '"driver": "the name of the driver this watches, exactly as in memo.drivers", "check_by": "YYYY-MM-DD", '),
        ('   "what_the_price_assumes": "one or two plain sentences a non-specialist can follow",',
         '   "what_the_price_assumes": "one or two plain sentences a non-specialist can follow",\n'
         '   "drivers": [{"name": "as in the DRIVERS block, or a driver you added from the blind-spot review", "why_it_matters": "one plain sentence",\n'
         '                "what_the_price_assumes": "...", "current_reading": {"summary": "level and direction now, in plain words", "direction": "improving | steady | worsening | unclear", "citations": ["ids"]},\n'
         '                "what_history_shows": "what the record says about this driver, in one sentence", "unknowable": true or false, "why_unknowable": "only if unknowable"}],   // three to six\n'
         '   "blind_spots_dealt_with": [{"gap": "...", "what_was_done": "used in which case or risk, or why it does not matter"}],'),
    ):
        assert old in out, old[:50]
        out = out.replace(old, new, 1)
    return out


PRO_SCHEMA = _pro_schema()
LEAD_PRO = roles.LEAD.replace(roles.CASE_SCHEMA, PRO_SCHEMA) + "\n\nThe memo block is what a reader sees first, so write it in plain words. Every reason and every risk needs at least one citation. Build every case from the drivers."
CHAIR_PRO = roles.CHAIR.replace(roles.CASE_SCHEMA, PRO_SCHEMA) + "\n\nReturn the complete memo block as it should be published, including the drivers, corrected for any challenge you accept."

LEAD = roles.LEAD.replace(roles.CASE_SCHEMA, MEMO_SCHEMA) + "\n\nThe memo block is what a reader sees first, so write it in plain words. Every reason and every risk needs at least one citation."
FORENSIC = roles.FORENSIC.replace("\n\nTHE LEAD ANALYST'S CASE", " Also test whether each cited note or news item says what the lead claims it says, and flag any claim that rests on single-source news without saying so.\n\nTHE LEAD ANALYST'S CASE")
SKEPTIC = roles.SKEPTIC
CHAIR = roles.CHAIR.replace(roles.CASE_SCHEMA, MEMO_SCHEMA) + "\n\nReturn the complete memo block as it should be published, corrected for any challenge you accept."


PRO_NOTE = """The rules above are how this analyst reasons. Apply them throughout.

THE DRIVERS. Your task message begins with a "DRIVERS" block built before you were asked anything:
- "drivers": the variables that decide this company's value, each with what the price assumes about it.
- Each driver's "history": its own reported number by quarter, taken from the company's last sixteen results releases and verified by code, and "moved_with_results": whether it went with revenue growth or operating margin, in level and in quarter-to-quarter change. This is a small sample: treat it as a check on the driver, not as proof either way. If a driver "did not move with results in the record", say how much weight you still put on it and why. Numbers from the history are figures: cite them in "figures_cited" with field "driver_history".
- Each driver's "research": a current reading found by a search aimed at that driver alone. Its items have ids beginning D (for example "D2-3") and carry the same corroboration labels as news. Cite them like news.
- "blind_spots": what a specialist said was missing, with items whose ids begin B, what has hurt similar companies, and possibly a driver to add or drop. Deal with each gap: use it, or say why it does not matter.

Build the whole memo on the drivers. Give each driver a current reading with citations, or declare it unknowable and say why. In each case, say what every driver does, with a number. Tie each change condition to the driver it watches. Evidence that bears on no driver should not carry the argument.

"""

def rules() -> str:
    """The memo roles' shared system prompt: the driver doctrine, PRO_NOTE and the intro (with the wider
    document set) ahead of roles.SHARED_RULES reworded for a company file. Asserts each rewording applies."""
    text = roles.SHARED_RULES
    for old, new in (
        ("The evidence file below is everything known for this exercise. It was built",
         "The company file below is everything known for this exercise. Its figures part was built"),
        ("- Do not use facts about this company from memory that are dated after the latest period in the file. General knowledge of the business and its industry is fine and should be labelled as such.",
         "- Do not use facts about this company from memory. General knowledge of the industry is fine and should be labelled as such."),
        ("EVIDENCE FILE\n", "COMPANY FILE\n"),
    ):
        assert old in text
        text = text.replace(old, new)
    intro = INTRO
    if True:  # the wider document set is adopted
        start, end = intro.index('"document_notes" are notes'), intro.index('"news" holds')
        intro = intro[:start] + WIDE_DOCUMENTS + "\n" + intro[end:]
        intro = intro.replace("THE COMPANY FILE HAS FOUR PARTS.", "THE COMPANY FILE HAS FOUR PARTS. It is wider than a single quarter's documents: use the whole of it.")
    if True:  # the driver-first analyst is adopted
        return driverstep.DOCTRINE + "\n\n" + PRO_NOTE + intro + text
    return intro + text
