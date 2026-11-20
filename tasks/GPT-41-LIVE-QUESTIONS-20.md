# Exact-version question evaluation, November 20

Root evaluated the real private GOOG version ending `e141ff8` through the authenticated loopback assistant. This is private evaluation, not publication or human approval. Provider credentials stayed server-side. The existing saved research was not changed.

## Observed results

- Attempts 01/02 failed evidence validation. The diagnostic for 02 showed a calendar date in prose that must remain digit-free. Usage was settled before rejection.
- Attempt 03 passed the contract and an actual Swift URLSession round trip, but its citations omitted table headers and a second explanation about preferred dividends was tangential to the operating-income/net-income question. Passing mechanical checks did not establish answer quality.
- Attempt 04, after retaining full financial-table context, failed because it repeated the same source fact and used an unsupported uncertainty phrase.
- Attempt 05, with a more complex uncertainty regex, returned an empty answer. A later diagnostic on a different unsupported-evidence question reproduced an actual HTTP 200 response with `status=incomplete`, `reason=max_output_tokens`, no output and reported zero tokens. The complex regex is a suspected cause, not a proven provider defect.
- A controlled simpler-schema comparison, attempt 06, succeeded: one directly relevant qualified explanation and one extractive statement, retaining the complete financial table and management passage in its citations. It explains the below-operating-income bridge and attributes management's investment-loss explanation. Reported cost: **$0.013105**.
- The distinct question asking for a current live price and unrealized position profit returned **insufficient_evidence**, with zero facts and interpretations. Reported cost: **$0.0077425**. No price, holdings or profit was invented.

The final model-facing schema requires a simple literal ` may ` and no ASCII digits in interpretive prose. The validator independently retains its Unicode numeric rejection, qualified-interpretation requirement, exact version/source identity and literal citation checks. New citations to excerpts of at most 2,000 characters retain their complete bounded context. Existing immutable results are still checked against their original literal sources rather than rewritten under the newer selection preference.

One diagnostic configuration supplied a transport observer through the test injection seam and was correctly blocked before inference because its identity was marked as test. Root corrected the private observer to wrap the unchanged real HTTPS transport; it did not relabel a fixture as a live provider. The blocked receipt remains retained. There was no automatic retry of any failed job.

## Actual native transport verification

Root compiled the current Foundation client and validators and replayed both successful request IDs. Capabilities, idempotent POST, exact-version draft GET, job GET and source-bound answer validation passed against the real local HTTP service. Replays returned the original jobs without another model call. This is a macOS Swift client check; no iPhone UI gesture or physical-device behavior is established by it.

The 653-test integrated offline backend suite passed before the small final grammar simplification; the focused question/API suite passed after it. Combined native checks and simulator installation are recorded separately after integration.

At this checkpoint, the two private cost ledgers report **$0.41445650 measured plus $0.25 unresolved holds = $0.66445650 committed** against the user's $20 total ceiling. This includes earlier project work. Zero-cost incomplete responses are described only by their returned usage receipt; old unresolved holds remain reserved.

## Remaining limits

One successful supported question and one correctly declined question do not establish broad research quality. The answer uses only the acquired excerpts, without new web research or full-filing coverage. Native question history is session-bound. Physical iPhone access, a reachable private HTTPS service and the complete new UI walkthrough remain separate delivery checks.
