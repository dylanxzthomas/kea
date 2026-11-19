# Explicit earlier-source context for operator generation

The optional `baseline_source` field in `operator-generation-v1` adds one explicitly selected earlier filing to the existing bounded source-to-draft path. Existing configuration without the field keeps the single-source behavior. Reader API v1 and public app actions are unchanged.

Add this object to an otherwise valid generation configuration:

```json
{
  "baseline_source": {
    "filing_id": "sec:0001045810:0001045810-26-999990",
    "start_character": 12000,
    "maximum_excerpt_characters": 2000
  }
}
```

This accession is a **synthetic shape example**, not an acquired filing or executable recommendation. Replace it with an exact verified filing identity. All three nested fields are required in JSON; omit the entire object for single-source generation. `null`, unknown/missing fields, a different issuer and the current filing's same ID are rejected. Start uses normalized Unicode code-point offsets from 0 through 2,999,999; maximum must be an integer from 200 through 6000. Booleans and numeric strings are not integers. Programmatic callers may construct `BaselineSource(filing_id, start_character=0, maximum_excerpt_characters=3000)`.

## Source selection and meaning

`filing_id` at the top level remains the current event and first evidence source. The optional baseline is the second source. Both exact IDs must occur uniquely in the selected company’s recent SEC submissions snapshot. The CLI now uses the bounded operator resolver in [RECENT-FILING-SELECTION.md](RECENT-FILING-SELECTION.md), which can find a requested prior filing beyond the public feed’s unchanged latest-three window. It scans at most 5,000 existing recent rows in one known-issuer JSON snapshot and makes no historical archive request. It never guesses a filing, silently omits the requested baseline or falls back to one source. Programmatic `generate` callers retain their explicitly injected metadata service; a narrower service may still expose only a smaller window.

Both descriptors must be live filing metadata for the same curated issuer. The baseline's publication/acceptance timestamp must be earlier than the current filing's timestamp. This is an earlier-document ordering check, **not verification that financial periods, metrics or accounting bases are comparable**. An amendment or a second filing may describe the same originating event; two filings do not establish two independent corroborating sources.

Both sources use the explicitly configured `source_permissions` and `storage_basis`; the operator must verify that these assertions cover both intended source uses. No new permission is inferred from the optional field. Each document is acquired once through the existing bounded `DocumentClient` and shared SEC throttle. Independent selections can begin beyond the first text prefix. Outside/blank windows, conflicting archive issuer/accession/URL/publication identity or oversized injected text fail before the provider call. Identical exact normalized selected excerpts are refused because they add no changed disclosure; stable unchanged context can still be reviewed model-free with separate source previews.

The packet preserves both immutable evidence identities, original publication/retrieval timestamps, selected text and full acquired/normalized hashes bound through each extraction receipt. Every extraction limitation in packet unknowns is prefixed `Current source:` or `Baseline source:`; separate unknowns identify each role's evidence ID. The event ID remains the current canonical filing ID.

No normalized financial facts or deterministic calculations are fabricated. The packet explicitly states that baseline inclusion does not establish a verified numerical change. A generated interpretation must remain qualified and cite its supporting source; any useful financial comparison still requires correct periods, units, metric definitions, accounting basis and a substantive source review. The existing typed `NormalizedFact`/`comparable_change` core is not automatically populated by source selection. The separate optional [financial_context](BRIEF-COMPARISONS.md) supplies explicit operator-normalized figures bound to acquired current/baseline quotes before generation; both periods can also come from a single current comparative filing.

## One bounded attempt and separate review

Default CLI behavior remains a dry-run: no environment read, metadata/doc acquisition, model call, budget database creation or research write. Only the existing explicit `--execute` path acquires sources and may make one model call. It still requires the named SEC identity, explicit model/key, rates, existing research database and durable budget configuration. A missing key does not become a free fallback provider.

The **whole serialized two-source packet**, including provenance and limitations, must fit the same configured maximum model input. Two maximum-size excerpts can exceed that limit. Reduce selections deliberately after source inspection; no text, limitation or source is silently truncated/dropped to fit. A failed input bound reserves no model budget. Two sources do not create two calls, two per-call allowances or a retry loop. Provider failure retains the existing one-attempt unknown-cost reservation; repeated call IDs cannot retry the paid provider.

Accepted output is saved only as `review_required`. Current source, baseline source and the exact generated artifact must be inspected before any separately authored substantive review. No approval, publication, alert, current financial table or live feed is created by configuring a baseline. Use the model-free source preview separately for each filing/window before execution, and compare its hashes/ranges with the subsequently saved evidence because execution refetches each snapshot.

## Verification and remaining limits

Offline checks use explicitly fictional SEC-shaped documents, injected transports/providers and temporary SQLite stores. They verify retained roles/receipts, single-call accounting, absence/duplication, issuer/accession conflict, chronological ordering, identical selection, invalid selection, total input limits and unchanged single-source behavior. These checks establish implementation behavior, not useful live research, source rights, financial comparability or a successful model-quality evaluation.

During the original worker’s November 19, 2026 presence-only check, neither named SEC nor model environment setting was present; that is a historical observation, not the current operator configuration. No credential value was printed or searched by that worker. Root later acquired a real Microsoft source using an explicitly supplied SEC identity, with no model request or publication; see the [operator-readiness runbook](../tasks/GPT-08-OPERATOR-READINESS.md).
