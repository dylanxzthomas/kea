# Whole short-source context for new research inference

Isolated branch `gpt/generation-context-20`, based on Root `7a2f0af` (includes
`3cabb5e` receipt/event binding and `e1b415c` question attribution guidance).
Only generation provider/prompt, authored tests and this report changed. No live
source/model request, operator configuration, credential or app-container access.

## Actual prepared GOOG brief audit

Reviewed only Root-authorized credential-free DTOs:
`goog-prepared-research-01.draft.json` (SHA-256
`5cf0c6ca06bfc4c7d7346bed7415aacaaabbcc4262fc3d57c50c482fb8353231`)
and `goog-bound-draft.json` (SHA-256
`9b42f76ec563bced121de082b96e257e1440ac802fd0e4b06c1b418e4fb149a9`).
No full filing was acquired in this audit.

- All claim citations are byte-exact substrings of their identified source/version;
  fact text equals the first citation. All three selected excerpts are byte-identical
  between DTOs. Later retrieval is not a new company event or changed disclosure.
- The new interpretation correctly uses the three-month columns, not nine-month
  columns: operating income 31,228→40,576; net income 34,979→26,468; other income
  12,759→−8,221, in the statement's millions. Its own citations include period/unit
  headers, every named metric and the complete management causal paragraph.
- Decimal recomputation confirms operating-income YoY growth 29.93%. The quarterly
  bridge is operating-income increase 9,348 less other-income decline 20,980 =
  pretax decline 11,632; a tax-expense reduction 3,121 yields net-income decline
  8,511. No computed bridge was inserted into the saved draft by this audit.
- Management says the other-income decline is **primarily** related to unrealized
  marketable-equity losses largely from SpaceX and lower nonmarketable-equity
  gains largely from a private company. The new brief preserves the two-category
  explanation and does not claim SpaceX was the sole cause or predict recurrence.
  Its follow-up asks for the category split absent from these selected passages.
- The new facts are less duplicative: lengths 340/575/332 versus 634/294/1196.
  The driver paragraph now appears as its own displayed fact. However, fact2's
  575-character financial fragment has no period/unit/header in its sole citation.
  A separate fact's header does not label that independently displayed fragment.
- GAAP is explicit in the selected accounting paragraph. Bare `$` and “in millions”
  do not uniquely prove USD; that remains operator normalization with the DTO's
  existing semantic-review limitation. This is useful private research, not
  verification of complete company coverage, valuation or investment suitability.

## Approved narrow change

`backend/model_provider.py` now pins citations to the entire ordered segment
catalog whenever the original excerpt is at most 2000 Unicode code points.
Excerpts longer than 2000 retain the existing bounded range selection and semantic
review requirement. Evidence ID/source version remain paired.

For **new adapter inference only**, a tiny response check refuses partial short
citations or altered source identities/range types. It does not widen, concatenate,
repair or retry selections. Confirmed usage is retained and the core settles the
actual billed amount before rejecting the empty draft. Unknown-usage holds and all
existing request, deadline, output and budget bounds remain unchanged.

Prompt guidance requests one focused fact per distinct source excerpt, avoids
table duplication, preserves management qualifications and separates the model's
qualified table-to-management synthesis from management's explicit assertions.
There is no max-one-fact restriction: three distinct source contexts can still be
useful. No advice, external-data permission or public distribution grant is added.

The closed wire schemas, segment algorithm, `POLICY_VERSION`, core validator and
stored replay are unchanged. Preexisting partial v4 drafts retain their exact raw
output, IDs and private readability. **The new prompt hash intentionally changes
future prepared/automatic job policy fingerprints and paid call identities.**
Applying this code is not authorization to regenerate, reset a hold or retry a
failed job. Explicit admission, canonical ledger and the active period still gate
any future source/model attempt.

Reconstructing the new actual GOOG packet solely from its DTO's evidence, typed
comparison facts and unknowns reproduced its exact original packet hash. The new
model payload is 15,033 characters, below the unchanged explicit 16,000 cap, with
all 1819 selected source characters, two typed facts, one calculation and every
unknown retained. No actual request was sent. The synthetic input-capacity fixture
keeps its 15,000 target/full6000 source/six facts/three calculations/nine notes;
only its arbitrary evidence/version IDs were shortened to leave prompt room.

## Acceptance evidence and next usability gate

- 36 focused provider/indexed/capacity/context tests passed, including full
  multi-segment Unicode context, exact2000/2001 boundary, and six malformed/partial
  new responses settled on a real temporary canonical ledger without a retry.
- Historical partial v4 callback output saves/reopens through SQLite and private
  owner projection with unchanged identity/quote and false display permissions.
- `python3 -W error::ResourceWarning -m unittest discover -s tests -q`:
  **672 passed**.
- `python3 scripts/check_contracts.py`: all **7** public reader v1 fixtures passed.

Curated automatic rules create a source-only filing brief, not the prepared path's
operator-normalized metric hero. Keep that distinction explicit. The next useful
real gate is one curated statement **and** management-driver passage: verify the
same fiscal duration, qualified explanation, immediate private result/read, and
unchanged-source recheck without another model charge. A statement-only result may
describe directions and ask for the missing driver; it must not fill that gap or
invent a normalized comparison. Root owns that live evaluation and any activation.
