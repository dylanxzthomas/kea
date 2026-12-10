# Curated issuer and filing-notice coverage

> **Stale (December 10, 2026).** Lists 11 symbols; the catalog now has 13. See [data sources](design/data-sources.md). Status of every doc: [docs index](README.md).

November 19, 2026. Catalog/source discovery is distinct from generated or published research. This change adds the verified ANT, TSM and GOOG identities; it does not create company research, prices, a recommendation, monitoring or historical financial coverage.

## Registry and share classes

`backend.research_api.COMPANIES` remains the reader's existing `{symbol, name, cik}` catalog shape. `COMPANY_BY_SYMBOL` resolves the requested symbol. There are eleven symbols and ten issuers:

| Added symbol | Display name | SEC CIK | Identity basis |
| --- | --- | --- | --- |
| ANT | Anthropic, PBC | 0002130357 | Actual SEC submissions, 8-A12B and pricing FWP; [identity audit](../research/drafts/ANT-2026-11-19-issuer-source-QA.md) |
| TSM | Taiwan Semiconductor Manufacturing Company Limited | 0001046179 | [Official SEC submissions](https://data.sec.gov/submissions/CIK0001046179.json), acquired by the separate source-QA lane at 2026-11-19T19:32:29Z: legal name TAIWAN SEMICONDUCTOR MANUFACTURING CO LTD, TSM/NYSE and TSMWF/OTC. Only TSM is added. The catalog name is a readable display name. |
| GOOG | Alphabet Class C | 0001652044 | Actual [SEC submissions](https://data.sec.gov/submissions/CIK0001652044.json), acquired at 2026-11-19T19:45:01Z: Alphabet Inc., GOOG and GOOGL on Nasdaq. The inspected [September 2026 10-Q cover](https://www.sec.gov/Archives/edgar/data/1652044/000165204426000084/goog-20260930.htm) separately identifies GOOG as Class C and GOOGL as Class A. |

Alphabet submissions accepted 152,403 raw bytes, SHA-256 `80bed09eefa002d334e8f7514597312c73317011015d9f35760d9b2345af9284`. The local safe identity receipt is `/tmp/investment-anthropic13/alphabet-identity.json`. That metadata also lists other Alphabet symbols; they are not silently added. Neither share-class prices nor class-specific returns are supplied.

`COMPANIES_BY_CIK` maps each CIK to an ordered **tuple** of catalog entries. `CANONICAL_COMPANY_BY_CIK` maps each CIK to its first entry. The existing GOOGL entry stays unchanged and remains Alphabet's canonical entry; GOOG is an additional supported request symbol. Consumers should bind issuer research using the requested symbol's CIK and preserve the requested symbol in their presentation. These mappings do not establish entitlement to a class-specific dataset.

The public **live metadata** feed fetches/normalizes each selected issuer once. With `symbols=GOOG,GOOGL`, Alphabet filings appear once under GOOG; reversing that order presents them under GOOGL. A single GOOG request remains GOOG. Stable filing identity remains `sec:<CIK>:<accession>`, without a fabricated class suffix. An explicit warning explains the shared issuer and absent share-class prices/performance. A failed Alphabet fetch is not retried through the other alias, and does not suppress another issuer's successful results. Demo cards remain separately identified fictional examples.

The public query maximum stays eight selected symbols. No public response fields or shared contracts changed. The owner API remains a separately owned integration; this change provides its registry seam rather than claiming its routes were updated here.

## Explicit filing notices

The accepted forms are exactly:

```text
8-K  8-K/A  10-Q  10-Q/A  10-K  10-K/A
20-F  6-K
S-1  S-1/A  424B4  FWP  8-A12B
```

These are **metadata notices**. No form-to-earnings classification, accounting-basis assumption, exhibit acquisition, forecast or interpretation is inferred. Foreign-issuer 20-F/6-K notices are not relabeled as US 10-K/10-Q history. IPO filings do not imply that ANT has ordinary periodic-reporting history. Other forms, including S-8, EFFECT, CERT, ownership forms and other prospectus variants, remain outside this allowlist.

The public feed still takes at most three valid supported notices per selected issuer from its bounded recent snapshot. The existing exact operator resolver automatically uses the same explicit forms/catalog and retains the requested symbol; its implementation did not need changes. It still requires at most two exact same-issuer IDs, rejects absent/duplicated/malformed exact rows, and reads no older archives. A newly accepted metadata form is not proof of a useful selected passage or generation-ready inputs. Existing source identity, permission, model budget, review and publication gates remain separate.

## Raw HTML capacity and actual ANT source-only check

Only the raw primary-HTML ceiling rises from 8,000,000 to **16,000,000 bytes**. Actual index inspections exposed ANT's approximately 14.4 MB prospectus and TSM's 10,355,816-byte annual primary HTML. Markup size and useful visible-text size differ; existing normalization bounds remain necessary.

Unchanged controls: metadata response 3,000,000 bytes; normalized document 3,000,000 Unicode code points; extractor maximum 12,000 characters; operator chosen window maximum 6,000; model input default 12,000 and explicit ceiling 16,000; model output/cost/deadline/one-attempt controls; literal SEC archive URL and exact issuer/accession checks; no redirects/compression; five-second socket timeout; nesting and throttle controls. The source full-body streaming budget is thirty seconds (previously ten): an actual 14.4 MB ANT prospectus acquisition exceeded ten seconds before packet creation, independently reproduced with no model call. This changes only the finite source transport deadline; no retry, cache fallback, byte/text cap or permission was added. Announced and actually streamed oversize bodies still fail. No full body is persisted by the adapter.

After offline checks passed, the exact ANT final prospectus was acquired through `RecentFilingService` → `source_preview.preview` → `DocumentClient`, with a real authorized SEC operator contact supplied only to that command. Acquisition basis: **Official public EDGAR route for internal source inspection; no model or downstream display rights inferred.** No operator contact is stored in this repository.

| Actual acquisition field | Receipt |
| --- | --- |
| Source | [ANT 424B4 primary HTML](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm) |
| Filing ID | `sec:0002130357:0001628280-26-074944` |
| SEC acceptance / receipt publication | `2026-11-19T11:05:50.000Z` |
| Retrieval | `2026-11-19T19:46:32Z` |
| Accepted raw bytes | **14,400,530**, counted from actual response; the earlier index separately listed 14,400,425. No explanation for the 105-byte difference is established. |
| Acquired raw SHA-256 | `207ffea192e8b2198ea65b22b3163c96205e6d563e1a5825298fcf52e5de63c0` |
| Normalized length | **1,619,254** characters, below unchanged 3,000,000 cap |
| Full normalized text SHA-256 | `5217212201015b1d7f90757943087d55477574d2f4f2007b7c5ec892ae34248c` |
| Parser | `sec-visible-html/1.0.0` |
| Selected / surrounding ranges | `[0,6000)` / `[0,7000)`; partial prefix, not complete prospectus content |
| Local receipt | `/tmp/investment-anthropic13/prospectus-primary-preview.json` |

The full accepted body was bounded and normalized in memory, then discarded. Only a bounded local source-preview JSON is retained; no source body/excerpt bulk is committed. Hashes identify acquired bytes, not independent authenticity certification. This source-only prefix is not an audit of all prospectus financial statements or risk factors, a completed financial comparison, a model-quality check, a human review receipt or publication approval. The earlier identity audit accurately records that the body had not yet been acquired at its earlier 8 MB baseline; this later receipt supersedes that acquisition limitation only. TSM's annual body was not fetched in this lane.

Model-use, excerpt-display and derivative-display flags remain false for this preview. No model, key access, provider spend, research version, human reviewer, publication, App/shared-contract change or public deployment occurred.

Validation: **354 Python tests**, including 63 focused catalog/backend/document/exact-source tests; **seven reader v1 contract fixtures**; staged whitespace check. Tests verify alias deduplication/failure isolation, requested-symbol preservation, all named forms as metadata only, wrong-issuer exact selection refusal, exact 16,000,000-byte markup acceptance and 16,000,001-byte refusal with unchanged normalized/excerpt caps. Synthetic tests do not establish live quality; the actual acquisition above is reported separately.
