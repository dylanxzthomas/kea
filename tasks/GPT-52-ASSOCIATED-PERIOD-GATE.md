# Refuse any still-unexpired associated allocation

Follow-up to independent review of `63e730b`. No real Root data, ledger, cache,
key, model, source or process was accessed. Only the handoff helper, authored tests,
guide and this report changed. No retirement/refund/fund table or schema change.

The ended-current-parent check was insufficient when another already-created
unused future period existed outside the requested adjacent successor interval.
The reviewer reproduced a0.95 future allocation in either the canonical or a named
legacy ledger, plus a new0.95 adjacent allocation under ceiling1/legacy hold0.05.
Both could later spend, violating the intended total. Future allocated capacity
must not disappear merely because it has no committed reservation yet.

The approved minimal guard requires **all pre-existing associated periods** across
the canonical and explicitly named legacy ledgers to have ended at the trusted
prepare clock. Preview still computes R but reports `unexpired_associated_period`
and ready=false for any other unexpired allocation. Repeated checks under lock,
transaction and post-commit use the frozen original histories; the helper's own
new successor is not mistaken for a pre-existing grant. Existing digest checks
continue detecting any independently inserted/changed history. No unused-cap
counting heuristic or grant reset was introduced.

Authored regressions cover both canonical and legacy unused future periods outside
the adjacent requested window, with no allocation/history mutation. A positive
expired-associated-history case permits the correct reduced carry-forward and
publishes successfully, proving the helper does not reject its own successor.
Root reports actual associated history has expired, but that was not independently
read or assumed by this lane; Root still waits for final review and the real
current-period expiry before explicit preparation.

Checks: **20** focused helper tests passed; full backend suite **729 passed** with
ResourceWarnings as errors; all **7** public reader v1 contract fixtures passed.
