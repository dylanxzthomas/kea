# Offline preparation of a manual-use successor period

This operator tool carries forward only the unused part of an existing cumulative
grant. It does not grant another $20, operate after a development deadline on the
agent's initiative, schedule work, read a key, start a service, request sources or
run a model. Root decides authorization and performs the actual stop/prepare/start.
The intended use is explicit app **Create/Ask** requests within the same remainder.

Default is a read-only preview of an explicit current runtime manifest, its explicit
templates, job schema/counts and every named cost database. No credentials or
environment are read and no files/periods are initialized:

```sh
python3 -m backend.assistant_handoff \
  --config /absolute/private/current-runtime.json \
  --legacy-cost-db /absolute/private/earlier-costs.sqlite3 \
  --overall-ceiling 20 \
  --successor-end 2026-11-21T15:00:00Z
```

Repeat `--legacy-cost-db` for every earlier grant-associated ledger. Canonical
duplicates, aliases and hardlinks are refused. Only if the operator has explicitly
established there are none, use `--no-legacy-cost-dbs`. There is no discovery of old
databases or proof that the operator's list covers all external/account charges.
Ledger schema/count/size bounds fail closed rather than omitting rows.

Commitment is exact Decimal `settled.actual`, or full `maximum` for `reserved` and
`unknown`. Across **all periods** in the canonical and named legacy databases:

```text
R = min(current period cap - its committed costs,
        overall ceiling - all known committed costs)
```

The first term retains the original period's grant ceiling even if an old hold
later became cheaper. There are no credits, cap resets, refunds, expiry releases,
clamping of real costs or automatic top-ups. R<=0 or R below any existing attempt
cap blocks preparation with read-only guidance; no dummy positive cap is created.
The overall ceiling must be positive and at most20. Successor start is exactly the
current period end; the explicit successor end is later and at most one day away.
Preview computes R before expiry but reports `await_current_period_end` and is not
ready. **Actual preparation requires the current period to have ended on the real
UTC clock, and the successor end must still be future.** The CLI has no clock
override. Time is checked again under exclusive ownership before insertion and
publication. Unspent future periods cannot be copied into further future grants.
Every **pre-existing period in every named associated ledger**, including an
unused nonoverlapping future allocation, must also have ended. Otherwise preview
reports `unexpired_associated_period`; cost-free future allocations are not free
money. Repeated checks use the frozen pre-allocation histories, excluding only the
tool's own new successor row. Existing history-digest checks detect stray inserts.

## Explicit preparation

Before adding `--prepare`, the operator must stop all admission/writers, let the
bounded active attempt finish or retain its complete hold, and verify the entire
old process exited. A closed port is not that proof. Resolve old queued/running
jobs separately; this tool refuses either state and never cancels/deletes jobs.
It requires the existing job worker lock file and holds its exclusive nonblocking
flock throughout preparation. An active worker/busy lock or missing file refuses.
Stop and inspect near06:58 if desired, then wait until07:00/current-period expiry
before preparing and starting. The tool does not preallocate a future parent.

```sh
python3 -m backend.assistant_handoff \
  --config /absolute/private/current-runtime.json \
  --legacy-cost-db /absolute/private/earlier-costs.sqlite3 \
  --overall-ceiling 20 \
  --successor-end 2026-11-21T15:00:00Z \
  --prepare --writers-stopped --old-process-exited \
  --destination /absolute/private/new-manual-period
```

The destination must not exist and its parent must be private/operator-owned.
The tool stages and validates frozen template copies and a closed runtime
manifest. It preserves models, rates, attempt/input/output/deadline limits,
source rights/storage basis and existing research/cost/job/cache paths. Only
budget period/cap/initial remaining and explicit copied-template paths change.
Key **source path/name** is retained; its value is never read or copied.

Canonical allocation uses an immediate transaction, rechecks input/config/old cost
history and zero pending work, inserts one adjacent immutable period at cap R,
and checks old rows again. It also rereads legacy history and performs post-commit
checks before publishing. Other operator CLIs need not honor the job lock: the
acknowledgments remain necessary, and these checks cannot prevent a deliberately
uncooperative writer after the final check. Keep all writers stopped until start.

Success publishes a new0700 directory containing0600 templates, `runtime.json`
and `handoff.json`. Exclusive links never overwrite a destination; `runtime.json`
is published last. No server is started. Root can validate the new runtime's
default dry-run, then explicitly start it at/after its start time. The same job DB
preserves old UUID replay/result reads; initial startup must have no leftover work.

## Restart and failure recovery

**Restart with the frozen `runtime.json` and its original R. Do not rerun handoff
preparation after successor spending.** That would recompute a smaller remainder
and incorrectly try to change an immutable period cap. Existing destination or
overlapping/existing successor period is refused, even when called again with
different inputs. All old period/reservation/job rows remain.

SQLite commit and filesystem publication are not a single atomic resource. Before
commit, failures roll back the new period and remove only the tool's private
stage. After commit, failures retain the immutable allocation and private
`.DESTINATION-stage-*` directory; publication may also leave an incomplete new
destination. No automatic retry/refund/recompute follows. An unpublished manifest
or missing files fails runtime preflight rather than starting work.

Root must inspect the retained stage's receipt, exact allocation, unchanged old
histories/configs and zero queued/running work under exclusive ownership. A mere
disk-publication failure can be completed only after that verification; changed
money/history requires a fresh budget review, not blindly publishing the stage.
Do not erase or reallocate the period to “fix” an error. This tool intentionally
provides no automatic recovery, backup, timer or service-start framework.

Period/cap changes alter existing prepared/auto policy fingerprints. Cross-period
successful-source reuse and earlier-failed-work matching are not guaranteed by
the current coordinator. A distinct new UUID can cause a new paid attempt even
on the same filing; no “free unchanged recheck” claim applies across this change.
Exact old UUID replay and saved private reads remain safe. Source expiry and public
publication gates remain unchanged. There is no inference on connect or monitoring.
