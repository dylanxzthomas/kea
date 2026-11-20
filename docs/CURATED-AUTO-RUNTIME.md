# Optional curated source selection in the private runtime

The existing `private-assistant-runtime-v1` manifest accepts an optional
`auto_policies` object. Omission, or an empty `issuers` list, preserves prepared-plan
behavior. There are no built-in issuer rules or claims of universal filing
coverage. This is server configuration; the research POST still accepts only its
existing request identity, company, exact filing ID and optional prior version.
Clients cannot supply rules, source URLs, text, financial figures, model settings
or spending limits.

This fragment shows the complete optional shape with **authored fixture headings**.
It does not establish real NVDA layout coverage or permission to execute:

```json
{
  "auto_policies": {
    "schema": "curated-auto-policies-v1",
    "issuers": [{
      "template_id": "authored-nvda-auto-v1",
      "config_path": "auto-template.json",
      "rules": [{
        "rule_id": "authored-financial-v1",
        "document_scope": "primary",
        "forms": ["10-Q", "10-K"],
        "passages": [{
          "role": "current",
          "start_heading": "AUTHORED INCOME STATEMENTS",
          "end_heading": "NEXT AUTHORED SECTION",
          "period_literals": ["Three months ended September 30, 2026"],
          "unit_literals": ["USD millions"],
          "required_literals": ["Fictional revenue was $12 million."],
          "forbidden_literals": ["Table of Contents", "TABLE OF CONTENTS"],
          "minimum_characters": 200,
          "maximum_characters": 2000
        }]
      }]
    }]
  }
}
```

All objects are closed: unknown fields, duplicate JSON fields and unknown schema
versions fail. The root manifest retains its 16,000-byte bound. At most 16 distinct
issuer CIKs and distinct template IDs may be configured. Each issuer has 1–3 rules
with distinct IDs and noncompeting forms. `primary` supports only `10-Q`, `10-K`
and `424B4`; `index_bound_ex99_1` supports only `8-K` and `6-K`. The latter requires
the existing exact filing index to identify a unique qualifying EX-99.1. Ambiguity produces
`needs_source_selection`, not a guessed exhibit.

These additional format paths do not establish issuer coverage: a `424B4` rule
must select the primary prospectus; a `6-K` rule must select its unique index-bound
EX-99.1 HTML report. A 6-K primary cover cannot substitute for that report. Curated
6-K planning also refuses an explicit exhibit override before acquisition; it must
identify a unique EX-99.1 from the complete verified index. Existing explicit
8-K operator selection and the generic manual 6-K exhibit binder are unchanged.
Primary 6-K, index-bound 424B4, S-1, 20-F, amendments and other exhibits remain unsupported
by automatic planning. No issuer rule is configured by default; operators must
independently inspect the actual layout, fiscal periods and unit/accounting context.

Each rule has 1–3 ordered passage roles: `current`, then `current_context`, then
`supporting_context`. Headings and witnesses are exact case-sensitive Unicode
literals, 2–200 code points. Period, unit and required lists each have 1–4 distinct
entries. Optional `forbidden_literals` has 0–4; omission retains the two table of
contents exclusions shown above. Each complete selected passage must contain all
its required witnesses and be 200–2000 code points. Selection is disjoint and at
most 6000 code points overall. Missing/ambiguous anchors or witnesses block the
whole proposal; no prefix fallback or partial selection occurs. Literal witnesses
do not verify financial column alignment, comparable periods or accounting basis.

`config_path` is an explicit existing `operator-generation-v1` JSON file, resolved
against the runtime manifest directory. It is read once and frozen, as are the
rules. The template supplies the curated company, explicit model/rates, execution,
source rights, storage basis and budget. It must have `start_character` zero
(or omitted), and no financial context, baseline, selected exhibit or old
current/supporting windows. Its original filing ID is a validated template
identity, not automatic coverage for that filing; execution binds the exact
requested filing through bounded SEC metadata. No normalized facts or comparison
hero are manufactured. Model-use and both display flags retain their configured
values. A private draft can retain `model_use=true` with both display flags false;
this configuration establishes no public review or publication.

Every template must match the runtime's exact canonical budget period and cap.
Per-attempt maximum cost is at most $0.20 and fits that period cap; the runtime
still requires `cap_usd <= authorized_remaining_usd <= 20`. These are configuration
ceilings, not new authorization or a replacement for the existing ledger balance.
Unknown holds, settled costs, single-attempt behavior and startup worker locking
are unchanged. Prepared exact plans take priority when both mechanisms cover a
filing. An earlier failed identical automatic admission is conservatively blocked
from another attempt. Rechecking an unchanged successful source can reuse the
saved version without another model call; it retains the original draft clocks.

Run configuration-only validation using the existing launcher:

```sh
python3 -m backend.assistant_runtime --config /absolute/private/runtime.json
```

Dry-run reads only the explicit manifest/template JSON and filesystem path
metadata. It reads no key file, credential environment or database contents,
creates no job/cache, and makes no request. Its summary lists **declared** prepared
and curated configuration and explicitly disclaims verification of current source
layout, availability, provider access and ledger balance. Add `--serve` only under
the existing explicit operator execution authorization. It shares one SEC client
and throttle across filing checks, prepared metadata and document acquisition;
all job types use the same canonical ledger, research store, single worker and
admission period. No metadata/body/provider work occurs until a job is claimed.
Curated acquisition uses the existing bounded metadata deadline and original
document guards; captured source bytes are replayed through the existing generator
without a second network body fetch. Full normalized text is not an HTTP response.

The runtime passes the same second-precision clock to prepared generation,
automatic generation and owner reading. This prevents a completed draft from
appearing fractionally in the future during its immediate result poll. Precise
job lifecycle timestamps remain supported. No receipt schema or stored policy is
changed.
