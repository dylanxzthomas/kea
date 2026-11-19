# GPT-08: exact Microsoft operator readiness

Integration follow-up, November 19 at 18:22 UTC: root subsequently prepared a genuine new empty local pilot database and a proposed complete configuration under ignored `.cache/operator-pilot/`. The actual generation CLI default dry-run passed. No cost database, credential read, source/model execution, review or publication occurred. Downstream permission flags remain false and the proposed $0.05 budget awaits authorization. This supersedes the earlier missing-database/configuration observation below; the remaining model/key/source-use/review boundaries still apply. See BUILD-STATUS.md and GPT-08-MODEL-READINESS.md.

November 19, 2026. Audited code at `c88d56e` in a separate clean worktree, branch `gpt/backend-final-review-08`. Documentation only: no network/model request, database initialization, source/publication write, review receipt or credential lookup occurred in this audit.

## Exact selected source-only package

The private local artifacts are in `/Users/dylanszeto/Projects/investment-research-focus-08/.cache/source-evaluation/` and remain ignored local files, not committed prompts or a public reader feed:

- `msft-2026-11-19-operating-source-only.json`
- `msft-operating-financial-context.json`

| Setting | Verified value |
|---|---|
| Supported company / issuer | MSFT / `0000789019` |
| Exact filing ID | `sec:0000789019:0001193125-26-436133` |
| Primary source URL | `https://www.sec.gov/Archives/edgar/data/789019/000119312526436133/msft-20260930.htm` |
| Source publication | `2026-10-28T20:07:39.000Z` |
| Selected normalized range | `[3711,9711)`; start 3711, maximum 6000 |
| Full normalized document length | 199,356 Unicode code points |
| Acquired raw body | 5,482,965 bytes; accepted by the new 8,000,000-byte primary HTML cap |
| Full raw SHA-256 | `5af1796d36aa67843d9572e0db0b75d56485037a5125acc7d3b952ebcdf4efa7` |
| Full normalized SHA-256 | `c65b9308ac9a451ea8251a49dbb9d3b274c600a02e925ead8cca42d94dcd4de9` |
| Selected figures | O25 and O26; consolidated operating income; actual GAAP USD at scale 1,000,000 |
| Prior / current periods | 2025-07-01–2025-09-30 / 2026-07-01–2026-09-30; same September quarter |
| Prior / current figures | 37,961 / 45,915, in the stated USD-millions scale |
| Requested calculation | O25→O26; relative percent, year over year; deterministic reader result `20.95` |
| Source-only packet hash | `c2ff3a89cb21a9b6d7f08c3acde6527e4082ff60419014a58fa35cbf09bd8bd6` |
| Serialized model-payload capacity check | 10,987 characters / 11,003 UTF-8 bytes, below the 12,000-character / four-bytes-per-character core bound |

The source-only packet keeps the complete chosen 6,000-character excerpt and all nine recorded unknowns. The earlier three-comparison packet was 14,005 characters and correctly failed the input-cap check. The operator deliberately selected one useful comparison rather than silently dropping source context to fit.

The stored source-only permissions are **false for model use, excerpt display and derivative display**. Model execution, human review and publication remain absent. The raw-unit inspection matches the same raw-byte hash and confirms `U_USD → iso4217:USD` with inline scale 6 for the selected figures; it is a bounded operator inspection, not a general XBRL extractor or a semantic publication approval.

This source-only packet is **not** an `operator-generation-v1` configuration, saved `ResearchVersion`, approval or publication token. The packet hash is not a `research:` version ID. The generation CLI does not import this JSON into the research store. A future execution fetches new metadata/source snapshots and rebuilds the packet with the actual configured permissions, retrieval clocks and pipeline unknowns. Its packet hash can legitimately differ even when source bytes match; compare the exact hashes/range and actual saved figures rather than expecting this inspection hash to remain the generated identity.

## Verified model-free commands now

Run from the integration checkout, or another checkout containing the audited implementation. This command reads the explicitly named local inspection file and validates the exact source-selection plan. There is intentionally no `--fetch`:

```sh
cd /Users/dylanszeto/Projects/investment-research-focus-08
python3 - <<'PY'
import json
from pathlib import Path
from backend.source_preview import main
record = json.loads(Path('.cache/source-evaluation/msft-2026-11-19-operating-source-only.json').read_text())
source = record['packet']['evidence'][0]
raise SystemExit(main([
    '--symbol', 'MSFT',
    '--filing-id', record['packet']['event_id'],
    '--source-basis', source['permissions']['basis'],
    '--start-character', '3711',
    '--maximum-characters', '6000',
    '--context-characters', '1000',
]))
PY
```

Observed result: `Dry-run: source-only selection plan validated...`; status 0. Independently repeated with an environment double that raises on any read, confirming no environment access. The dry-run makes no metadata/document/model request, creates no receipt and performs no storage action. It does not refresh source availability or grant use rights. Reusing the existing inspection basis is not permission for model/display use.

The separate operating-only context was also parsed successfully using `parse_financial_context(..., company_id='0000789019')`: exactly two figures, one request, both citations selecting the acquired `current` source. A separate earlier filing is not required for comparative columns in this current 10-Q.

Verified read-only command interfaces:

```sh
python3 -m backend.generate_research --help
python3 -m backend.operator_cli show --help
python3 -m backend.operator_cli publish --help
```

`operator_cli init` and `publish` have **no dry-run flag**. Help is safe; executing those actions is a real local write. Neither was run during this audit. No fake model/rates/key, initialized research database or approval receipt was introduced merely to claim readiness.

## Complete the genuine generation configuration later

Use the exact `operator-generation-v1` shape documented in `docs/GENERATE-RESEARCH.md`, with these source selections:

- `company_symbol`: MSFT.
- `filing_id`: the exact ID above.
- `start_character`: 3711; `maximum_excerpt_characters`: 6000.
- `financial_context`: the complete **object** from the local `msft-operating-financial-context.json`, not a path string and not the earlier six-figure object.
- Omit `baseline_source`; both comparative figures cite `current`.

The following still require genuine, verified operator choices and are not supplied by this report: exact supported model ID; actual input/cached-input/output rates and context-tier limit; named server-side API key; permitted model/excerpt/derivative uses and expiry; separately reviewed storage basis; actual UTC budget period and aggregate/per-attempt authorization; one unique call ID; and explicit distinct research/cost database paths. Credentials stay out of JSON, commits and client code. The CLI reads only `OPENAI_API_KEY` and `SEC_USER_AGENT` on explicit execution; no key/contact is guessed or searched.

The existing generator requires a valid model/rate/budget configuration **even for its dry-run**. The research database must already exist with the supported schema; the cost database can remain absent until execution. Consequently, a successful full generation dry-run cannot honestly be demonstrated for this real packet before those genuine choices and a real operator database exist. This audit did not insert fictional values to bypass that limitation.

After authoring the real configuration and choosing actual absolute paths, set `GENERATION_CONFIG`, `RESEARCH_DB` and `COST_DB` to those paths in the operator shell. Validate first, without `--execute`:

```sh
python3 -m backend.generate_research \
  --config "$GENERATION_CONFIG" \
  --research-db "$RESEARCH_DB" \
  --cost-db "$COST_DB"
```

The command validates closed config/Decimal bounds and the existing research schema read-only, with no environment read, source/model call, cost database creation, approval or publication. It does **not** verify source rights, current model availability, credentials, actual input size after refetch or semantic quality. The full config is capped at 16 KB; unknown/duplicate fields and `financial_context: null` fail.

If a new research database is actually needed, an authorized operator can initialize a new explicit path with `python3 -m backend.operator_cli init --db "$RESEARCH_DB"`. That is an owner-only exclusive creation and is not part of a dry-run; existing paths are refused. Do not initialize over user data or create copies of a cost ledger to reset spending.

Only after the real source/model/storage/budget configuration is authorized and verified, the same generation command with **`--execute`** requests the exact recent filing, reacquires the selected primary window and may make one paid model attempt. Both source paths share the throttle. Raw HTML stays capped at 8,000,000 bytes, normalized text at 3,000,000 code points, extraction at 12,000 characters, operator-selected excerpt at 6,000 and full serialized model input at 12,000. No retry loop, source substitution, automatic baseline, untyped fallback or auto-publication is added. Permission, source, quote, metric identity, period, input-cap and budget failures must be fixed deliberately; the command must not be repeated with new call IDs to sample a preferred answer.

Retain the actual returned `research:` version ID, packet hash and original cost-ledger path. The real saved packet's length/fingerprint must be checked again: a changed permission basis, retrieval snapshot or new limitation changes the serialization. The 10,987-character inspection measurement is not a guarantee for future configuration.

## Inspect, review and publish are separate later actions

Once an actual generation returns `review_required`, set `RESEARCH_VERSION` to its exact returned content-addressed ID and inspect read-only:

```sh
python3 -m backend.operator_cli show \
  --db "$RESEARCH_DB" --version "$RESEARCH_VERSION"
```

Inspect the exact stored source excerpt, selected range/full hashes, original source dates, actual model/usage/cost, all unknowns, the two USD-million figure identities and deterministic YoY calculation. Check the current source/table headings, both fiscal periods, consolidation, actual/GAAP basis, currency/scale and omitted material context independently. Source quotation/value occurrence and arithmetic alone do not establish those meanings. The show command's immutable `review_required` label does not report current publication status.

A real substantive reviewer must author the exact nine-field receipt described in `docs/OPERATOR-WORKFLOW.md`, using the actual version/packet IDs, identity, review time and notes. This report creates no receipt and supplies no approved booleans. Local reviewer text is an operator assertion; the CLI is not a production authentication service.

Only after that real review, set `REVIEW_JSON` and `PUBLICATION_TIME` to the actual receipt path and explicit UTC publication time, then use the documented local write:

```sh
python3 -m backend.operator_cli publish \
  --db "$RESEARCH_DB" --version "$RESEARCH_VERSION" \
  --review-json "$REVIEW_JSON" --published-at "$PUBLICATION_TIME"
```

There is no publication dry-run. Core validation runs read-only first and again in the transaction. Missing approval/source/numeric checks, changed packet/output, bad clocks or expired source permissions block. Retain the successful original publication timestamp; another timestamp is not an update. A correction requires a new immutable version/review. Publication remains local: no HTTPS hosting, live alert, public release or Apple submission occurs. Reader export separately rejects synthetic/test versions and rechecks current permissions/financial projection.

## Documentation discrepancies found and corrected

- The earlier `docs/GENERATE-RESEARCH.md` said exact generation discovery was limited to the latest three filings. Actual CLI now uses `RecentFilingService`: one issuer's aligned recent-submissions arrays, at most 5,000 rows, exact requested IDs, no historical archives. The public feed alone remains latest-three. `docs/RECENT-FILING-SELECTION.md` is the current operator discovery description.
- That generation document's required-base JSON example predates optional `baseline_source` and `financial_context`, and its single-source paragraph says no normalized facts/comparison is supplied. Actual parser supports the approved optional fields and constructs source-bound figures/calculations before the single model call. `docs/BRIEF-COMPARISONS.md` and `docs/TWO-SOURCE-GENERATION.md` describe the additions. Financial context does not require a baseline when both periods are in the current source.
- The old source-preview “latest-three window” statement is similarly superseded for the actual CLI by the shared exact recent resolver. Its no-model/default-dry-run, fixed passage windows and receipt behavior remain valid.
- The earlier environment-absent notes are historical, not a current source-access verdict: root actually acquired this filing with an explicitly supplied SEC identity. This audit did not read that identity or claim a model credential exists.

The scoped documentation follow-up corrects current README/backend README, GENERATE-RESEARCH, SOURCE-PREVIEW and TWO-SOURCE-GENERATION guidance: exact recent selection versus the public three-item feed; optional explicit financial context; raw/normalized/window limits; and the distinction between a real source-only inspection and a reviewed generated version. Historical task reports remain historical. These corrections widen no source/model/publication gate and alter no code or operating state.
