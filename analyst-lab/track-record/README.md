# Track record

Frozen ratings from the analyst lab. A private research record on a hand-picked test set of thirty companies, with single-source closing prices. Not advice.

| File | Status |
|---|---|
| `2026-11-25-r3` | **Current, tuning set.** Four-role team on the thirty companies the design was tuned on. Adds labels from rank and conviction by rule. |
| `2026-11-25-holdout` | **Current, hold-out set.** One analyst on thirty companies drawn by rule and never used for tuning. Run once. |
| `2026-11-25-r2` | Superseded by r3. Same cases, before rank labels and conviction. |
| `2026-11-25` | Superseded. Kept unchanged so the model correction is visible. |

The hold-out record is the one to judge the design by. The tuning-set record is biased toward looking sensible, because the design was adjusted while looking at those companies.

**The correction.** The first version charged the company for reinvestment in the final year of its advantage, which buys no further growth. Unit tests written for the backend port caught it. Removing the charge raised expected returns by a median 0.7 points a year and changed three ratings: Shake Shack (Strong Avoid to Avoid), SoFi (Hold to Buy) and IREN (Strong Avoid to Buy).

IREN's swing shows a weakness: where a company's growth outruns what it earns on new money, the rating is very sensitive to small changes in the model. Treat such ratings as low confidence.

Score a record later with:

```bash
.venv/bin/python track.py score --record track-record/2026-11-25-r2.json --prices later-prices.json --market-return 0.07
```
