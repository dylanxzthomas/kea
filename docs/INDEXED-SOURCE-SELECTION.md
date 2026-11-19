# Indexed source selection

November 19, 2026. Current internal model output is `extractive-draft-v3`, generation policy `research-core-v4`. Public reader v1, independent owner DTO fields and stored `ValidatedDraft` fields are unchanged. This is explicit source selection, never repair of a rejected quotation.

## Frozen source catalog / input projection

`backend/source_segments.py` owns pure frozen `SourceSegment(number,start,end,text)` and `EvidenceSegments(evidence_id,source_version,excerpt,segments)` records. `segment_excerpt` partitions the **original** excerpt exactly once, preferring line endings then word/whitespace boundaries near 320 Unicode code points within a 200–400 window. Long unbroken lines split boundedly; the final segment may be shorter. CRLF, tabs, spaces, combining marks and order are retained. A forced code-point split can separate a grapheme; it never normalizes or changes text. Concatenation restores the original UTF-8 bytes.

`catalog_for(evidence).model_segments()` returns compact `[{id:1,text:...}, ...]`. IDs restart at one for each exact source/version. The algorithm is frozen as **indexed-source-segments-v1**. Future partition changes need a separately versioned catalog/policy and historical dispatch; changing this algorithm in place would break stored index replay.

`ResearchPacket.model_payload()` is now:

```text
{system_instructions, schema:"extractive-draft-v3",
 input_projection:"indexed-source-segments-v1", packet_hash:<ORIGINAL packet fingerprint>,
 untrusted_source_data:<original packet fields, except each evidence.excerpt
                        is replaced once with segments:[{id,text}]>}
```

No full excerpt is added beside the segments. Existing typed fact citations/calculations, evidence metadata, permissions and every unknown remain unchanged. The original immutable packet, stored excerpts and fingerprint are authoritative; the projected dictionary is not substituted for the original packet or hashed as though it were that packet. Source text stays untrusted data, never instructions.

## Current model selection and core resolution

Top-level fields remain exactly `{schema,packet_hash,title,summary_fact_index,facts,interpretations,questions}`. Facts contain citations only. A current citation contains exactly:

```json
{"evidence_id":"source-id","source_version":"exact-version","start_segment":1,"end_segment":3}
```

The inclusive range must use actual integers, not booleans/floats/strings, match one original evidence ID/version and satisfy `1 <= start <= end <= segment_count`. The provider's closed JSON schema pairs source IDs with their versions and their own index bounds. The core checks ordering and resolves the range to the exact original substring; unknown sources/versions, mixed schemas, out-of-range selections and extra `quote` fields fail. The model never retypes quotation text.

Each resolved quotation is limited to **2,000 code points**. `resolve_indexed_draft` returns the existing citation-only v2-equivalent quoted JSON, bounded to **8,000 characters globally**. `run_research` additionally applies the attempt's smaller `maximum_output_characters` to this resolved JSON, as well as retaining its existing raw-response bound. Tiny indices cannot expand beyond the former quoted-output budget. Nothing is silently truncated, rewritten, deduplicated or retried to make it fit. Confirmed usage is settled even when resolution/validation rejects a result.

The existing v2-style converter supplies each displayed fact from its first resolved citation and the summary from `summary_fact_index`. Existing exact citation/value, narrative-number, qualifier, question and typed period/unit/arithmetic controls then run unchanged. Exact source selection is not proof that an interpretation is useful, that table columns were understood or that financial causation is established; substantive review remains separate.

## Replay, limits and integration

Original raw v3 selections are retained in provenance with policy v4; the immutable version ID includes that original provenance. Historical policies **v1/v2/v3** retain their original quoted-output validators. Explicit legacy callback/replay producers still use their exact codecs; the current OpenAI adapter requires indexed v3 and refuses quoted v1/v2 downgrades with billed usage preserved. No old malformed response is converted into indices or repaired. Golden pre-index `10c3edd` historical IDs survive SQLite reopen unchanged.

The native owner policy whitelist adds exact `research-core-v4` and retains only the prior approved v1/v2/v3 versions; no new public wire field or UI behavior is added. Root must integrate the native model change and restart the owner service before serving new v4 records. Generator configuration, default input 12,000 / explicit max 16,000, source/excerpt limits, default 2,000/max 4,000 output tokens, output 8,000, one call, deadlines, body/usage/rate/cost/permission/publication controls are unchanged. Optional reasoning effort remains in the actual request and its price preflight.

The capacity fixture is now exactly **15,000 projected-input characters**, using synthetic padding only. It retains a full 6,000-character source, six figures, three calculations and all nine distinct synthetic scope/qualifier notes; actual source data is never pruned. Independent actual-packet source-only auditing at the stable **2,337-character** prompt found ANT **13,226** and TSM **14,931** input characters with all original source fields/16–19 unknowns retained. Representative selections resolve below 2,000 per quote and 8,000 total. These are offline feasibility proofs, not successful live model runs.

Validation: full offline Python suite, unchanged public v1 fixtures, current v4/native owner checks and the independent source-only audit report. No paid/model/source call, actual credential/operator data or review/publication occurred in this implementation lane. Root owns live evaluation and service/UI integration.
