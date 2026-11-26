# Track record

Frozen ratings from the analyst lab. A private research record on a hand-picked test set of thirty companies, with single-source closing prices. Not advice.

| File | Status |
|---|---|
| `2026-11-25-r2` | **Current.** The same analyst cases as the first record, recalculated after a correction to the value model. |
| `2026-11-25` | Superseded. Kept unchanged so the correction is visible. |

**The correction.** The first version charged the company for reinvestment in the final year of its advantage, which buys no further growth. Unit tests written for the backend port caught it. Removing the charge raised expected returns by a median 0.7 points a year and changed three ratings: Shake Shack (Strong Avoid to Avoid), SoFi (Hold to Buy) and IREN (Strong Avoid to Buy).

IREN's swing shows a weakness: where a company's growth outruns what it earns on new money, the rating is very sensitive to small changes in the model. Treat such ratings as low confidence.

Score a record later with:

```bash
.venv/bin/python track.py score --record track-record/2026-11-25-r2.json --prices later-prices.json --market-return 0.07
```
