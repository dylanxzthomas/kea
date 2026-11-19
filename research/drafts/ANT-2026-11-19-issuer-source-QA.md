# ANT issuer and new-listing source QA

Checked November 19, 2026. This is an AI-assisted, public-source identity and acquisition audit. It is not a human review receipt, generated investment brief, publication approval or investment recommendation. No model/provider call was made.

**Verified identity:** **ANT = Anthropic, PBC, Class A common stock; CIK 0002130357; Nasdaq Global Select Market.** The issuer's November 18 pricing announcement, Nasdaq's listing notice and the acquired SEC pricing document agree on November 19, 2026 as the trading/listing date. The user's “IPO today” description is supported by those official sources. This audit did not independently verify an executed first trade or current market price; the retrieved Nasdaq security page named ANT but its quote fields were unavailable. No conflicting issuer/ticker identity was found in the inspected official sources.

## Identity evidence

| Inspected official source | What it establishes | Boundary |
| --- | --- | --- |
| [Issuer pricing announcement](https://www.anthropic.com/news/anthropic-prices-initial-public-offering), dated November 18, 2026 | Anthropic, PBC; Class A common stock; ANT; Nasdaq Global Select Market; expected trading November 19 and closing November 20, subject to conditions | Announcement language is not a trade-execution receipt. |
| [Nasdaq listing notice DTN2026-28](https://nasdaqtrader.com/TraderNews.aspx?id=DTN2026-28), dated November 11, 2026 | Same issuer, class, symbol and market; listing date November 19; CUSIP 03703U107 | Listing notice specifies the listing/trading schedule. |
| [Nasdaq security page](https://www.nasdaq.com/market-activity/stocks/ant) | Security heading identifies Anthropic, PBC Class A Common Stock (ANT) | Quote data was unavailable in the retrieved page. No price or first-trade conclusion is drawn. |
| [SEC submissions](https://data.sec.gov/submissions/CIK0002130357.json), directly acquired below | SEC name Anthropic, PBC; ticker ANT; CIK 0002130357; recent IPO filings | Its exchanges array contains null. Nasdaq venue is established separately, not inferred from this SEC field. |
| [SEC Form 8-A12B](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074342/anthropic-8xa12b.htm), filed November 17 | Registrant Anthropic, PBC; Class A common stock; exchange The Nasdaq Stock Market LLC; related S-1 file 333-299633 | Registration document, not company operating results. |
| [SEC pricing FWP](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074937/anthropicpbc-fwppricing.htm), filed November 19, document dated November 18 | ANT on Nasdaq Global Select Market; pricing November 18; trade date November 19; settlement November 20; initial offering context | Pricing supplement requires the prospectus for complete information. Offering price is not current market price. |

The [official investor-relations site](https://investor.anthropic.com/) and its [SEC filings page](https://investor.anthropic.com/sec-filings/default.aspx) were discovered, but direct page retrieval failed in this audit. Their content is not counted as acquired evidence. No inference is made that ANT is AMT, AMD, another issuer or a longstanding periodic-reporting company.

## Direct SEC acquisition receipts

Existing `SECClient` and `DocumentClient` transports performed the public reads with an identified operator user agent, throttling and existing size bounds. Acquisition basis: **Official public EDGAR route for internal source inspection; no model or downstream display rights inferred.** The contact is intentionally absent from this report and repository. Raw response bodies were held in memory for hashing/normalization, not committed. Local source-only receipt files live under `/tmp/investment-anthropic13/`; they are not publication artifacts.

All following timestamps are UTC, exactly as recorded. Publication for document receipts uses SEC submissions `acceptanceDateTime`; filing date and document date remain distinct.

| Receipt | Filing / publication time | Retrieval time | Accepted raw bytes | Selected normalized coverage |
| --- | --- | --- | --- | --- |
| `sec-identity.json` | Submissions metadata snapshot; not a document publication | 2026-11-19T19:30:21Z | 6,291 | Parsed issuer fields and recent rows retained; not a filing body |
| `registration-8a.json` | 8-A12B, accession 0001628280-26-074342; 2026-11-17T11:49:44.000Z | 2026-11-19T19:31:34Z | 15,625 | `[0,3008)` of 3,008 normalized characters; no selected-text truncation |
| `pricing-fwp.json` | FWP, accession 0001628280-26-074937; 2026-11-19T02:33:07.000Z | 2026-11-19T19:31:35Z | 18,371 | `[0,4000)` of 4,413 normalized characters; excerpt is truncated |
| `prospectus-index.json` | 424B4 index, accession 0001628280-26-074944; 2026-11-19T11:05:50.000Z | 2026-11-19T19:31:37Z | 21,410 | `[0,2596)` of 2,596 normalized characters; index only |

SHA-256 receipts:

| Receipt | Acquired raw bytes SHA-256 | Full normalized text SHA-256 |
| --- | --- | --- |
| SEC submissions | `559b0e7a540a5bf771b3410c6a2d18be64d820d5eeaf0190fd4f5ef8af3b3f0b` | Not applicable; parsed JSON metadata |
| 8-A12B | `88c931113e950e08c386c8944f0ed9fdbe4351b3be779bc4d5831b69a51efe75` | `42cd4dc341669ceddd709241c86cfa52926dd438c2f05af3d376c8f9b5e2f6ba` |
| FWP | `69049bfcb531a1acc05da57b187aabb3526c7e4df4d83c12c06bd0565e494476` | `1a9f46d98aac703c023cb9e0aff052814cf4a1fb2e16168effc02d616eea240b` |
| 424B4 index | `dccf05bf3c04c2225a69e0dba59e40a869edafb31d73ff38b56a4cad59b8f239` | `7060b046e775ce47a2c2b1bb64bc30e7933717253d22fe84dcc82d4092b01ce7` |

These hashes identify the bytes accepted in these requests. They are not an independent authenticity certification or proof that linked exhibits were acquired. HTML extraction used `sec-visible-html/1.0.0`: normalized whitespace and selected visible-text rules, without browser/external-CSS rendering. The generic parser's 8-K cover-page caveat also appears in these receipts; it does not classify these actual documents as 8-Ks.

## The concrete coverage gap

The acquired [424B4 index](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/0001628280-26-074944-index.html) lists the primary [prospectus HTML](https://www.sec.gov/Archives/edgar/data/2130357/000162828026074944/anthropicpbc-424b4.htm) at **14,400,425 bytes**. This exceeds `DocumentClient`'s unchanged **8,000,000-byte primary-document limit**. The full submission is separately listed at 94,379,251 bytes; aggregate submission size is not confused with primary HTML size. The prospectus body was not fetched or normalized, and its contents/financial statements are not audited here. No cap was expanded or partial body silently passed off as complete acquisition.

The received submissions snapshot includes S-1, S-1/A, S-1MEF, EFFECT, 8-A12B, FWP and the November 19 final 424B4. It contains no 10-K or 10-Q in its received recent rows. This is not a claim that the prospectus lacks historical financial statements, or that no other archive records exist. In particular, a new IPO must not receive invented ordinary 10-Q history.

At audited code baseline `2102a7a`, ANT is outside the curated catalog and the source-selection allowlist is limited to 8-K/8-K/A, 10-Q/10-Q/A and 10-K/10-K/A. The direct bounded 8-A/FWP acquisitions above establish feasible **source-only** identity/event coverage. They do not demonstrate a supported generation configuration, licensed display, full company portrait, normalized financial comparison or published research.

## Proposed catalog identity and bounded next step

Proposed tuple for root integration review only; no catalog file was edited:

```json
{"symbol":"ANT","name":"Anthropic, PBC","cik":"0002130357"}
```

Class A common stock and Nasdaq Global Select Market are verified identity attributes, but the existing tuple has no exchange/class fields. Preserve the existing shape unless the integration owner explicitly changes it.

The immediate useful question supported by these acquired sources is: **“Which security is Anthropic's new listing, and what official documents explain the offering?”** A company entry can link the verified original registration/pricing/prospectus sources and clearly explain financial-research availability. It must not turn a quiet periodic-filings feed into a false “no company disclosures” conclusion. This is a proposed recovery experience, not an implemented app state.

For actual new-listing research, coordinate a separate explicit IPO-document route before generation: exact issuer/accession/form checks for the selected registration/prospectus/pricing documents; supported bounded acquisition of substantive financial/business/risk material; and full permission, numeric/provenance, review and publication gates. Do not silently add every IPO form to the existing periodic-report selector or use the shorter pricing FWP as a substitute for business/financial due diligence. With the present cap and acquired sources, full ANT investment research remains unavailable. A supported alternative source/window would need a concrete source and reviewed implementation; none is claimed here.

No facts/calculations packet, research version, reviewer identity, publication receipt, active monitoring or native reader result was created. Model-use, excerpt-display and derivative-display permissions have not been established; public access alone grants none of them. No recommendation, price forecast, valuation conclusion, consensus claim, investment return or stock-price cause follows from this audit.

Validation: read-only primary-source checks and bounded real SEC acquisitions above; receipt field/hash/coverage inspection; `git diff --check`. No code was changed, so no code-test or UI-test result is claimed.
