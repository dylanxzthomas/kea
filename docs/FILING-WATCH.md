# Filing watch planning

`backend.filing_watch.plan_filing_watch` takes a bounded receipt from the server's `check_disclosures`, a CIK-keyed map of configured `AutoIssuerPolicy` values, and an explicit publication window. It returns a frozen result per checked issuer. This step uses the existing SEC metadata, filing identity and curated rule types.

Pass the complete set of valid retained SEC filing events, including saved briefs outside the three most recent results. Pass a second set containing pending, previously failed or charged attempts, including unresolved reservations across budget windows. Both sets use canonical `sec:<CIK>:<accession>` event IDs. Gather these inputs before planning and verify them again before any future action that can incur a charge. A new model configuration, budget period or ticker alias leaves the event ID unchanged.

An initial snapshot establishes the baseline. A failed check, cached or unverified observation, and fresh quiet result each retain a distinct state. The existing owner filing-check GET performs an initial snapshot by design. A future watch caller would need to supply the previous bounded baseline to `check_disclosures` explicitly and decide when to keep the next baseline.

From a fresh network comparison, the planner considers newly observed filings published on or after `published_from` and by the metadata retrieval. Date-only filings must have a calendar day that starts inside the window. Each candidate binds its official SEC archive path to the CIK and accession, matches a curated form under an active policy and is absent from both exclusion sets. At most one candidate survives per issuer, ordered by publication instant and then accession.

A candidate has state `requires_source_verification`. Filing metadata establishes form and identity. Before someone requests a brief, the existing source planner must verify the exact document or unique indexed exhibit and the configured passage layout. The result carries the matching rule ID and document scope for that step. This module has no network, queue, scheduler, database or model operation.
