# GPT analysis 05 result

Implemented the coordinated additive v1 `analysis` field in the backend projection, executable contract, synthetic fixture and documentation. Existing required fields retain their meanings. Omission and `[]` represent no analysis; `null` is rejected. Analysis requires at most 8 interpretation claims, each nonblank and at most 2000 Unicode code points, with nonempty unique references to evidence in the same brief. Metadata-only briefs cannot contain analysis.

The exporter revalidates publication and review as before, then projects the immutable reviewed interpretations with original evidence IDs and the exact enforced qualifier appended: `Possible interpretation, not a forecast.` The bound includes that qualifier; oversized output fails without truncation. Summary/facts remain quotations and bull/bear arrays remain empty. No model call, new approval, source acquisition, pricing, database schema or publication is introduced.

`contracts/fixtures/reviewed_analysis.json` is synthetic wire-test material with a conspicuous wrapper; it is not a real source, generated report or review receipt. The temporary-database roundtrip tests actual qualified-analysis projection only after an explicitly synthetic test review. Native decoding/presentation and embedded fixture generation belong to the integration/UI owners.

Checks run:

- `python3 -m unittest tests.test_reader_export tests.test_contracts tests.test_pilot_roundtrip -v`: 52 tests passed.
- `python3 scripts/check_contracts.py`: all 6 synthetic fixtures passed.
- `python3 -m unittest discover -s tests -v`: 237 tests passed.
- `git diff --check`: passed.

No external SEC/provider requests or paid model calls were made. These checks establish contract and offline integration behavior, not semantic research quality, licensing permission, actual reviewer approval, deployment readiness or native UI completion.
