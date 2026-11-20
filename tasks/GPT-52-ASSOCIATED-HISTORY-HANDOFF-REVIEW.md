# Follow-up: unused future grants elsewhere in associated history

GPT targeted review requested by Root after the `63e730b` expiry fix. Source and authored temporary databases only; no real operator cache, ledger, key, provider/network call or actual allocation. The earlier GPT-51 scoped green result is **superseded for the general cumulative-grant claim** by this additional concrete case.

## Verified on frozen63e730b

The selected parent had expired, but another associated period had not. The helper checked overlap only in the canonical adjacent successor window and counted actual/held costs, without checking whether other old initialized periods could still spend their unused caps.

Authored `/tmp/handoff-associated-future-review20.py` independently reproduced both variants:

1. Current canonical period ends November22; intended successor is November22→23. Overall ceiling1; expired legacy unknown hold0.05.
2. Before preparation, initialize an unused0.95 period November24→25, either in the same canonical ledger **beyond** the adjacent successor window, or in the explicitly named legacy ledger. No overlapping periods are needed within either ledger.
3. At November22, all existing acknowledgments are true, job queue empty, and selected parent expired. `prepare` still allocates successor cap0.95.
4. Nineteen0.05 calls can settle in that successor; nineteen more0.05 calls can later settle in the pre-existing future period during its own valid window. The old hold remains0.05. Total actuals plus holds become **1.95 against ceiling1**.

This is not a fractional arithmetic issue, an omitted ledger or a concurrent writer. Every ledger is explicitly supplied, each attempt is0.05, all writes during preparation are quiescent, and the future grant is already visible in the input snapshots. The earlier parent-only clock gate prevents direct future chaining but does not close this separate-history case.

Root approved the minimal fail-closed correction: every **pre-existing** period in the canonical and named legacy snapshots must have ended at the actual preparation clock. Preview can report the remainder without readiness. Repeat the time check against frozen pre-existing snapshots under ownership; do not reject the newly inserted successor merely because its own end is future. Digest checks still detect unexpected new history. No fund table, retirement/migration, refund, grant reset or counting unused capacity as actual spend is needed.

Root separately reports its real associated history has only expired older periods plus the current parent ending at cutover. This reviewer did not inspect that real history. The actual operation remains pending Root's checks and is not evidence that the general helper case can be ignored.

## Frozen correction and independent checks

Reviewed core **`14a1dab` atop `63e730b`**, cherry-picked only into this isolated review branch as `813d522`. The production helper/tests/runbook diff against the frozen core hash is empty. `_time_reason` now checks the end of every period in every supplied pre-existing snapshot; `_evaluate` and each pre-insert/pre-commit/pre-publication time check use those same frozen histories. It returns `unexpired_associated_period` when needed. The newly inserted successor is not accidentally included in that old-history gate, while digest checks still detect unexpected inserts or changes.

Independent execution on the frozen code:

- `python3 -W error::ResourceWarning -m unittest tests.test_assistant_handoff -q`: **20 passed**. Core separately reports729 full backend checks and7 reader contracts; those unrelated full suites were not repeated by this reviewer.
- `/tmp/handoff-associated-fixed-review20.py`: canonical and legacy variants above both report not-ready/refuse preparation; original rows remain exact, no output or private stage is created.
- The same probe tests an associated-only clock rollback: selected parent ends00:00, legacy period ends12:00, initial clock13:00 then falls back06:00. The selected parent remains expired, so a parent-only check would miss it. After-stage rollback now refuses before allocation and removes the stage. Post-commit rollback refuses publication while retaining the allocation/private stage for inspection, as documented. Neither publishes a usable destination.
- `/tmp/handoff-fixed-flow-review20.py` remains green: legitimate first cap0.95; premature chaining refused; first period eight0.05 actuals plus two0.05 unknown holds; after expiry next cap0.45; nine0.05 settlements bring total actuals plus holds exactly to1 and block further grant. Valid expired-associated histories publish successfully; the tool does not reject its own future-ending successor.

**No remaining blocker found in this targeted money review after `14a1dab`.** This supersedes the earlier parent-only green assessment, not the operator's responsibility to name the complete associated history, stop all writers, verify the old process exited, wait for actual clocks and preserve frozen caps/failure stages. It establishes no external account reconciliation or new spending authorization. No real allocation, service start, source/model request, user data or ledger change occurred here. This review lane adds only this report.
