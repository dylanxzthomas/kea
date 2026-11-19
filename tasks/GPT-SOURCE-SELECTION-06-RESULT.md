# Source selection 06 result

Implemented explicit bounded primary-document excerpt selection on branch `gpt/source-selection-06`, based on `46188d4`. No reader API, storage schema, evidence-adapter class or review/publication interface changed.

`extract_document`, `DocumentClient.fetch` and `fetch_brief` accept keyword `start_character=0` plus `max_characters`. Selection occurs after normalization of the existing bounded HTML body and before the 12,000-character extraction cap. `GenerationConfig` accepts optional `start_character`, defaulting to zero for old configurations; generation passes it and its existing 200–6,000 size limit to the client. It refuses an injected client response above that explicit size rather than silently reslicing it.

Offsets count zero-based Unicode code points and must be strict integers from 0 through 2,999,999; booleans, floats, null, strings, negatives and larger values fail preflight. Runtime selection must start inside the actual text and contain non-whitespace text. The end is the lesser of requested start+maximum and actual length. No padding or prefix fallback occurs. A nonzero offset marks omitted-prefix coverage as truncated, even if the tail fits. This structural check establishes neither semantic usefulness nor financial/table identity.

The immutable extraction limitation records the exact half-open range, full normalized length, full normalized-text UTF-8 SHA-256 and full acquired-byte SHA-256. The existing `raw_sha256` field remains unchanged. The repeated raw digest keeps it inspectable after generation persists only the packet. Existing evidence adaptation already binds limitations into source version; tests prove identical selected text at different offsets produces distinct source versions. All source limitations remain in packet unknowns and the saved research stays unpublished/review-required.

The 3 MB accepted body, 5-second socket timeout, 10-second streaming budget, redirect/URL rules, hidden-text parser, existing throttle, credential behavior, dry-run defaults and cost/review gates remain in place. No source, model, paid call or live reviewer was used. The tests use synthetic HTML and injected transports/provider only.

Checks:

- `python3 -m unittest tests.test_documents tests.test_generate_research -v`: 43 passed.
- `python3 -m unittest discover -s tests -v`: 246 passed (including after full raw digest was added to persisted limitations).
- `python3 scripts/check_contracts.py`: all 6 fixtures passed.
- `git diff --check`: passed.

New checks cover later windows beyond the former 12k prefix, Unicode code-point offsets, exact range/raw/normalized receipts, short tails, strict config bounds, pre-transport invalid selection rejection, whitespace/outside failures without model cost, source-version binding and actual saved packet selection. No live extraction quality or real company's useful research output is claimed.

Remaining gap: a practical source-only preview/selection-review command is not implemented. Both updated documents describe a minimal explicit local, bounded, no-model preview path as a proposed follow-up, with required inspection of selected/surrounding source context and matching final saved hashes. This task does not make a manually chosen window useful merely by accepting its offset, discover earnings exhibits or prior periods, or complete production content operations.
