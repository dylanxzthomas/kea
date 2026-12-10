# Testing and CI

**Status:** current as of December 10, 2026.
**Coverage report:** `docs/launch/kea-tests-coverage.pdf` (source in `docs/launch/report-src/`, raw numbers in `docs/launch/coverage/`).

## The suites

| Suite | Where | Run | Size (Dec 10) |
|---|---|---|---|
| Python unit and integration | `tests/test_*.py` | `python3 -m unittest discover -s tests -p 'test_*.py' -v` | ~1,430 tests: 1,415 pass, 11 skip, 6 fail (pre-existing drift in `test_owner_listings.py`) |
| Contract fixtures | `contracts/fixtures/`, `scripts/check_contracts.py` | `python3 scripts/check_contracts.py` | 7 synthetic fixtures |
| Native Swift checks | `tests/native/*_check.swift` with `check_*.py` drivers; `scripts/check_owner_native.py` | `python3 scripts/check_owner_native.py`, or a single `python3 tests/native/check_<name>.py` | ~100 check programs |
| Edge Function | `supabase/functions/kea-chat/*_test.ts` | `node --test --experimental-test-coverage supabase/functions/kea-chat/*_test.ts` (Node 22+) | 13 tests |
| Live Supabase (opt-in) | `tests/test_supabase_live.py` | `KEA_LIVE_TESTS=1 python3 -m unittest tests.test_supabase_live -v` | 7 tests, signed out with the anon key |
| Support site | `web/tools/check_site.py` | `python3 web/tools/check_site.py` | Structure checks; `--public` is the publication gate and fails today on purpose |
| SEC layout gate | `scripts/check_sec_filing_layouts.py` | as named | 31 layout cases |
| Manual HTTP checks | `tests/check_owner_request_budget_http.py`, `tests/check_sec_deadline_http.py` | `python3 -m tests.<name>` | Outside discovery |

## How the native checks work

There is **no XCTest target**; the scheme's test action is empty. Instead each check is a Foundation-only executable, compiled straight from app sources:

```
xcrun swiftc -swift-version 5 -parse-as-library <App/*.swift sources it needs> tests/native/<name>_check.swift -o <tmp> && <tmp>
```

- Stores take injected loaders, so checks drive them with fixtures written by `tests/native/write_owner_fixtures.py`.
- View files can't compile without SwiftUI, so logic inside them is fenced with `// BEGIN FOUNDATION <name>` / `// END FOUNDATION <name>`. The `check_*.py` drivers extract those blocks. **Don't rename or move the markers.**
- What this doesn't test: rendering, gestures, navigation and accessibility in a real UI. Those are checked by hand on the simulator and the owner's phone, with screenshots kept in `tasks/*-screens/`.

## Coverage

| Language | Lines | Notes |
|---|---|---|
| Python (`backend`, `scripts`) | 82% | 24,234 statements |
| TypeScript (`kea-chat`) | ~97% lines, 75% branches | |
| Swift (52 files the checks compile) | 60% | `AnalyticsTaps`, `KeaActivation` at 0%; `ResearchAPI` 3.5% |

Reproduce with the commands in the coverage report:
- Python: `coverage run --branch --source=backend,scripts -m unittest discover …`
- Swift: `python3 scripts/native_coverage.py coverage/`

## CI

`.github/workflows/checks.yml` runs on pull requests and on pushes to `main`. Action SHAs are pinned.

| Job | Runner | Steps |
|---|---|---|
| `contracts-and-backend` | Ubuntu, Python 3.13 | `check_contracts.py`, `check_site.py`, the Python suite |
| `native-build` | macOS | Native checks (fixtures, data controls, async store, reader API, transport privacy, notebook), `check_owner_native.py`, ~10 `tests/native/check_*.py`, an unsigned Release `xcodebuild` of `Kea`, and a privacy-manifest assertion |

**Not in CI:** the TypeScript tests, live Supabase tests, coverage and any deploy. Adding the Node test step is a cheap next step.

## Analyst evaluation is separate

Unit tests check the analyst's calculations and checks (`tests/test_analyst_*.py`, 267 tests). **They do not test whether its calls are good.** Quality is tested in `analyst-lab/` with pre-registered, budgeted runs ([analyst](analyst.md#the-lab)), and [Analyst v2 §10](../future/analyst-v2.md#10-evaluation) defines the evaluation ladder going forward.

## Rules

- A fixture test is not a live-provider test. A simulator build is not a device test. Report them separately (`AGENTS.md`).
- Every new owner or assistant route must be classified for members, or `test_every_route_is_classified` fails.
- Contract changes to `contracts/` need integration review.
