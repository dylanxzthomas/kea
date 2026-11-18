# Local pilot model budget

`backend/budget.py` implements the research core's `BudgetLedger` protocol in a separate operator-owned SQLite file. It performs no network calls, loads no environment variables and grants no reader/API access to reserve funds. PostgreSQL remains the hosted target; this is a local pilot cost-accounting adapter.

```python
from decimal import Decimal
from backend.budget import PilotBudgetLedger

with PilotBudgetLedger(
    explicit_budget_path,
    period_start='2026-11-18T00:00:00Z',
    period_end='2026-11-19T00:00:00Z',
    cap_usd=Decimal('1.00'),
) as budget:
    # Pass budget to run_research; that operation reserves before its single call.
    ...
```

The displayed dates and cap are examples, not a configured spend authorization. Operators supply a fixed UTC start, exclusive end and exact Decimal ceiling. New reservations use an explicit/injectable UTC clock and stop outside that period. There is no inferred timezone, daily reset or implicit provider configuration. Open a separate connection per thread; all processes that spend against the same pilot period must use this same file and ledger. A separate file creates a separate independent budget, so the operator must not give each worker its own copy.

- `reserve(call_id, maximum_usd)` atomically checks committed spend plus the proposed maximum before returning a stable reservation ID. `BEGIN IMMEDIATE` serializes competing connections. A reused call ID is refused even after a zero-cost settlement; a previous reservation never authorizes a free retry.
- `settle(reservation_id, measured_usd)` records exact actual cost, including an overrun above the reservation or period cap. An overrun is not clamped or refunded; negative available balance blocks the next call. Repeating the same measured receipt is idempotent; changing a settled actual is refused. Late explicit reconciliation is allowed after period end.
- `retain_unknown(reservation_id)` keeps the full maximum committed after timeout or unverified usage. Restart, repeated calls and period expiry do not refund it. Explicit settlement can later reconcile actual usage. This method never changes an already settled actual back into an estimate.
- `snapshot()` returns operator-only Decimal committed/remaining values. Reserved/unknown rows count their full maxima; settled rows count actuals. Decimal inputs are finite, nonnegative and bounded in representation/exponent; arithmetic uses an independent high-precision local context rather than ambient rounding.

Schema v1 uses `PRAGMA user_version` and transactional initialization. Unknown schema versions are refused unchanged. An existing period's cap cannot silently change, overlapping periods are refused, and adjacent disjoint periods are supported. Call IDs remain globally unique in the budget file. Cost data should be backed up with the pilot's operational state; this adapter does not supply cloud coordination, external billing reconciliation, encryption or fraud-proof accounting. A user who can alter the file can alter the accounting.

The ledger cannot prevent a provider charging more than its configured ceiling. It prevents authorizing a new call beyond recorded commitments, retains uncertainty and records reported overruns. Provider adapter pricing/usage receipts still need independent verification. The app's refresh path must never create reservations.

Verification uses synthetic costs only. Thirteen focused tests cover exact settlement/reopen, timeout retention, duplicate calls, overruns, immutable settlement, explicit late reconciliation, concurrent reservations, cap/period conflicts, invalid inputs, unknown identities/schemas and independence from ambient Decimal precision. No paid call was made.
