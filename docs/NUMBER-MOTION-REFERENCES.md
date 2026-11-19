# Exact number and motion references

November 19, 2026. These are the user's four specific Cosmos elements. All four public pages and their linked media were acquired; the media was visually inspected. One is a video and three are JPEG stills. Only the video supports timing/motion observations. No generic substitute reference was used.

This is an implementation handoff, not a claim that the application already matches the references. Source assets remain in temporary analysis storage and must not be copied into the application or committed as product assets.

## 1. SingleStore number animation — 464361182

[Exact Cosmos element](https://www.cosmos.so/e/464361182). Public page metadata identifies SingleStore branding by Standard Projects, Sans Sans typeface, via Database™'s Instagram post. [Linked MP4](https://cdn.cosmos.so/85b06696-8cb1-42ba-a44a-061ce997312c.mp4). Inspected media: H.264, 720×960, 255 video frames at 29.97 fps. Container duration is 8.617375 seconds; last video frame timestamp is 8.475142 seconds. The larger 1080×1440 page metadata is not the acquired video's decoded size.

**Observed:** large, thin black numerals on a pale phone dashboard. The first scene shows an increasing integer percentage with a stable percent suffix and small northeast arrow. Digits replace in place as the count advances; no vertical odometer, rolling strip, spring overshoot or cycling through unrelated digits was observed. There is a slow perspective camera movement around the phone; that is promotional framing rather than evidence that the application's content itself tilts during an update.

The next scene puts two changing four-digit throughput values at the upper right of two large black panels, with quiet labels on the left. The third uses three adjacent gray/black resource bars and updating percentages along their lower edge. A foreground device carrying the brand icon then moves into the composition. In the count scenes, value changes draw attention inside an otherwise stable data hierarchy.

### Measured frame samples

Frame numbers are zero-based. Timestamps below come from decoded frame presentation times; values were read visually from those frames.

| Frame | Timestamp (seconds) | First scene value |
|---|---:|---:|
| 0 | 0.000000 | 68% |
| 5 | 0.166834 | 71% |
| 10 | 0.333667 | 75% |
| 15 | 0.500501 | 77% |
| 20 | 0.667334 | 79% |
| 25 | 0.834168 | 80% |
| 30 | 1.001001 | 81% |
| 40 | 1.334668 | 81% |
| 41 | 1.368035 | 82% |
| 55 | 1.835169 | 82% |

Frame 41 is the first visible 82% in an inspected frame-by-frame neighborhood (frames 38–40 are 81%). The throughput scene is visible by frame 60 / 2.002002 seconds. Sample throughput/peak values at frames 60, 75, 90, 105, 119 are respectively 5120/6236, 5203/6382, 5229/6429, 5240/6448 and 5243/6453. Resource percentages at frames 120, 135, 150, 165 and 179 show 49/55/72, 59/68/81, 60/71/84, 60/72/85 and 60/72/85.

**Inference, not a measured animation parameter:** progressively smaller numeric increments resemble an ease-out settle. Integer quantization and the clip's initial already-visible 68% prevent recovering an exact easing function or original animation onset. The 1.368-second span to first 82% is a visible settling span in this clip, not a proven authored duration. No interaction trigger or decreasing-number case appears. Do not attribute a particular Bézier curve, spring coefficient, downwards direction or user-triggered behavior to this reference.

**Native adaptation:** retain the anchored number, strong size hierarchy, quiet labels and finite settle. For financial research, animate replacement of the actual old/new numeral glyphs rather than counting through synthetic intermediate financial observations. A shorter transition is a deliberate product choice to preserve responsiveness; it must not be described as measured from this 1.368-second sequence. The camera move, foreground-device reveal, logo animation and repeating promotional playback do not belong in ordinary research updates.

## 2. Wealth / Cash monochrome phone — 1567299416

[Exact Cosmos element](https://www.cosmos.so/e/1567299416). Page metadata links an [Are.na source](https://www.are.na/block/25820642). Acquired media is a single 3596×4432 JPEG.

**Observed still composition:** a black phone surface with restrained white/gray type; Wealth selected beside Cash. The amount and percentage sit above a finely segmented vertical chart, followed by an investment row. A flat 1D/1W/1M/1Y/Max text selector makes the chosen time range visually explicit. There are no large surrounding cards around every label/value.

**Native adaptation:** use this as a hierarchy/context reference: named period selection, clear amount-versus-change roles, flat financial reading surfaces. The image cannot establish numeral direction, timing, easing, chart interpolation, tap response or loading behavior. Do not call it an observed number animation. Its sample balances are design content, not data to reuse.

## 3. Autonomous financial-advisor phone — 307229196

[Exact Cosmos element](https://www.cosmos.so/e/307229196). Page metadata identifies the Autonomous AI financial-advisor interface and links [Autonomous](https://becomeautonomous.com/). Acquired media is a single 3000×3000 JPEG.

**Observed still composition:** dark upper research/wealth surface; small monospaced context label above a large thin amount; cents smaller and raised beside the whole amount. A delicate vertical-line graph sits beneath the number. The lower light region groups secondary metrics. The photo includes a hand and angled phone, so apparent widths/positions include perspective.

**Native adaptation:** preserve the first-read hierarchy and subordinate precision/secondary labels without hiding exact values. If separating fractional digits, VoiceOver and copy/export must still expose one exact number; scales, units and accounting basis remain adjacent and readable. This still does not establish whether the figure updates, rolls, counts or crossfades. It does not demonstrate forecasting quality or justify importing projected returns into the app.

## 4. Banking balance and stock chips — 1905780437

[Exact Cosmos element](https://www.cosmos.so/e/1905780437). Page metadata identifies a pin attributed to sann sunny and links a [Savee source](https://savee.it/i/7xBNyaS/). Acquired media is a single 1000×1000 JPEG.

**Observed still composition:** black financial home with a prominent balance; muted context above, compact account tiles below, horizontal stock/change chips, then a strongly colored two-part action strip. White numerals lead, secondary text recedes. The device is shown at an angle.

**Native adaptation:** keep balance/metric hierarchy and compact secondary changes where relevant. This does not require copying the orange/violet palette, payment/account controls or stock-ticker chips. The existing original neutral app identity remains intact. No movement, duration or easing is observable in this JPEG.

## Shared implementation boundaries

- **Authoritative values:** `ResearchComparison`'s decimal strings and final formatted strings remain the display source. Do not convert through `Double` to generate intermediate values, change precision, omit a sign, round away decimal digits or normalize a source unit. Currency/count and percentage/percentage-point semantics remain distinct.
- **Real trigger:** update only when a stable logical metric in the same company, unit, scale, period/basis and viewed-version context receives a genuinely changed value. Unchanged refreshes, first mounting, row reuse, scrolling, navigation return and opening a saved snapshot must not launch a zero-to-value count. A change of period, sample/live mode, company or saved version is a context replacement and must carry its labels clearly; it is not a live-price tick.
- **Stable layout:** anchor the value baseline/alignment; avoid shifting the label, unit, source token or evidence hit target while digits change. Reserve sensible width or use tabular digits where it serves comparison. At narrow accessibility sizes, allow the established stacked layout and full number; do not shrink away precision to preserve a promotional one-line composition.
- **Bounded motion:** one finite transition per actual change, no rollover loop, arbitrary delay, perpetual number activity, fabricated current price or busy whole-screen movement. Rapid genuine updates should settle to the newest exact value rather than queue stale transitions. Loading skeletons do not become pretend amounts.
- **Accessibility:** Reduce Motion uses static replacement, or a brief opacity-only replacement if explicitly verified; no digit translation, scroll interpolation or scale. Accessibility text/copy/share always uses the final complete value with metric, period and unit, never announces synthetic intermediate counts. The implementation must handle a preference change during a transition.
- **Source integrity:** the animation does not replace cited evidence, source date, calculation label, baseline identity or immutable saved-version indication. Missing data remains unavailable; neither an absent field nor a failure transitions to numeric zero.

An appropriate native digit transition may differ mechanically from the first reference's visible count-up because research figures must remain exact. Record that adaptation honestly. The three still references inform composition; they cannot be used as evidence that a particular animation was replicated.

## Focused acceptance

Capture a genuine same-context changed value and an unchanged refresh. Inspect the previous, transition and final frames: exact final string, suffix/sign alignment, no label/evidence displacement, and no unrelated row motion. Repeat increase/decrease, zero/negative crossing, digit-count change, long decimals and large type. Then switch period/company/version and confirm the context change is unmistakable without a ticker-like replay. Test Reduce Motion before and during a transition, and reopening a saved version. Source values, tests and sample/live labels must remain unchanged. A screenshot proves a state, not easing; a recording is needed for motion verification.
