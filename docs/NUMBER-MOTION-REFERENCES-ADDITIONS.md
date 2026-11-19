# Two additional exact Cosmos references

Inspected November 19, 2026, by 10:56 AM Pacific, from integration base `9806c66`. This supplements [the original four-reference audit](NUMBER-MOTION-REFERENCES.md), whose implementation and recordings remain applicable. Both newly supplied elements are **JPEG stills**. They add hierarchy and appearance references, not observed animation, interaction timing or easing.

## 2136058104 — dense desktop financial grouping

[Exact element](https://www.cosmos.so/e/2136058104) · [linked JPEG](https://cdn.cosmos.so/995c7385-e10f-4c93-b276-fe243066750d) · 2880×1620, 318,985 bytes.

**Observed:** an angled dark monitor labeled Robinhood Pro. Account/watchlist information sits left, a large chart occupies the center, and news/history sits right. Quiet group headings and thin separators organize dense rows. Numbers align beside labels; selected actions receive a bright accent. A prominent order panel overlays the chart.

The [linked creator project](https://estudi-image.com/projects/robinhood/) describes a 2024 Robinhood Legend/Futures launch using CGI interfaces, stills and motion. That context does not make this particular JPEG a recording of functional software. Perspective, reflections and monitor framing are presentation effects. Visible placeholder tickers, repeated values and a green/up treatment beside negative figures are unsuitable financial truth/sign conventions to copy.

**Existing-flow application:** keep secondary metric/source rows compact, aligned and separated by clear group headings. Preserve the current portrait stacking at accessibility sizes. This supplies no justification for adding brokerage orders, account balances, live candles, news widgets or dense desktop columns to the research reader.

## 1159872684 — stock-detail hierarchy in light and dark

[Exact element](https://www.cosmos.so/e/1159872684) · [linked JPEG](https://cdn.cosmos.so/7797fcea-cf9a-4bd4-9ac5-8a963e9a0a0c) · 7200×4800, 590,074 bytes. Cosmos links [Pierluigi Fittipaldi's portfolio](https://pierluigifittipaldi.com/); its accessible homepage does not independently identify this specific client/project.

**Observed:** paired light/dark phone compositions. Company name and ticker sit above a large amount; a smaller signed absolute/percentage change and “Today” follow. A line chart has a selected-point label, with an explicit 1D–Max range selector below. Lower investment rows align labels left and values right. Back, alert, favorite and Buy/Sell controls are visible, but their behavior is not demonstrated.

**Existing-flow application:** keep the current comparison's metric → exact result → calculation qualifier → dated/scaled inputs hierarchy equally legible in both appearances. Treat the named period as part of the number, including when Quarter/Year changes together. The still's chart and controls are composition examples, not data or capabilities to import; its mixed decimal punctuation is not a formatting specification.

## Collection snapshot and limited recommendations

The public [finance app collection](https://www.cosmos.so/dylanszeto/finance-app) returned **19 elements** in its embedded public data: 17 `StaticImage`, two `Video`. Both new stills and all four earlier exact references are present. This is an inventory snapshot, not proof of when items were added or a claim that every asset was viewed in this pass. The other listed video is [803100885](https://www.cosmos.so/e/803100885), linked to a crypto-wallet design; it was not acquired or used to infer motion here. The earlier SingleStore video remains the measured number-motion reference.

1. **Next small presentation check:** repeat the existing comparison/evidence path in light appearance at default and AX5. Task10 explicitly left light appearance unchecked. Verify full sign/precision, scale, dates, E1 tokens and calculation/source labels before changing spacing or contrast. The paired phone still makes appearance parity the clearest addition.
2. **Keep financial context attached:** retain the implemented synchronous period/metric-block replacement and complete context identity. If tightening current comparison/table spacing, require the exact value, period and unit to remain readable together, with evidence access unchanged. Avoid hiding a qualifier simply to resemble the reference's sparse hero.
3. **No new motion primitive is indicated:** neither new still supports a measured duration, glyph direction, chart scrub, transition trigger or looping behavior. Retain the finite exact-value helper and Reduce Motion behavior already verified. Grouped secondary rows can inform polish of existing views without a new dashboard, chart or trading feature.

These are scoped refinements to current flows, not usability findings from real users or evidence of payment/retention. This pass changes documentation only; it does not claim the app now matches the stills or completes sourced company research.

## Acquisition and reproducibility

- Search connector opens of the three exact Cosmos URLs failed. Bounded public HTTPS reads then returned HTTP 200 for each page and both directly linked CDN media. Requests used an ordinary browser User-Agent and the exact public element URL as Referer; no account, cookie, private endpoint, paywall or credential was used. Page timeout was 15 seconds; media timeout 20 seconds with a 20 MB cap. No native-app/desktop control or `downloadMedia` call was used.
- Public collection HTML embeds `ApolloSSRDataTransport` data. Extracted only the public element inventory/source/media fields for analysis. No authenticated API request was needed. Metadata marks both exact elements `StaticImage` with no additional media. `ffprobe` independently reports MJPEG and the dimensions above for the acquired JPEGs.
- Analysis directory: `/tmp/cosmos-number-motion-12/`. Exact inspected files: `2136058104.image`, `1159872684.image`; public pages: corresponding `.html` plus `collection.html`; bounded receipts: `page-results.json`, `media-results.json`; inventory: `collection-elements.json`. Temporary paths are local analysis artifacts and may expire. Assets were neither copied into the app nor committed.
- SHA-256: `2136058104.image` → `ece8a6abf6ed8cbf68fc94d3ef94017818a6a9f193d558d8706c9b7768fd4f3a`; `1159872684.image` → `c16096a45bd96989187850c7a594c43656eaa1430ac38480e2092054f45affe8`.
- Verification: both files visually inspected; media formats/dimensions and collection count/types checked; document links cross-checked against acquired public data; `git diff --check`. No build or runtime suite is warranted for this documentation-only audit.
