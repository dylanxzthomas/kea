# Private assistant API v1 — closed overnight interface

November20,2026. Root-approved implementation contract for the private single-operator pilot. This document does not assert endpoints/model jobs are already running. Existing /owner/v1 GET interface remains unchanged/read-only. Optional assistant capability is supplied explicitly by a separate server launcher; the default owner service cannot generate. Same memory-only session Authorization bearer, same-authority/no-cookie/no-redirect transport. Provider keys/rates/budget/source plans are never client fields. No public publication or multiuser access is granted.

## Requests

GET `/assistant/v1/capabilities`, no query: exactly `{schema_version:"assistant-capabilities-v1",questions_enabled:bool,research_enabled:bool,maximum_question_characters:500,maximum_active_jobs:1}`. Absent capability/404 means retain the existing read/source paths; do not send a model request.

POST `/assistant/v1/questions`: exactly `{request_id,symbol,version_id,question}`. request_id is a canonical lowercase UUID; symbol is an existing registry symbol; version_id is `research:` plus64lowercasehex. question is valid UTF8, at most500 Unicode code points /2000UTF8bytes, nonblank, no control characters except normal newline/tab. No history or arbitrary URLs/documents are uploaded. The backend loads that exact same-company stored version and rechecks model/display permission/expiry. A source quotation cannot establish whole-filing coverage or present-day news.

POST `/assistant/v1/research`: exactly `{request_id,symbol,filing_id,previous_version_id}`; previous_version_id nullable, samecompany when present. Only an exact trusted known filing ID and a server-prepared, content-hash-bound selection plan can execute. Unprepared filings return blocked/needs_source_selection with no model spend. Model/rates/rights/windows/normalized figures remain server-side. Source metadata check and research reload remain separate.

POST responses200existing/202created contain the job receipt below. Same request_id and exact body returns same job, conflict409; network retry preserves request_id. Never generate on opening a screen or on a normal reload. One explicit new submission is one bounded attempt.

GET `/assistant/v1/jobs?job_id=<lowercaseUUID>` returns200job receipt; no other query. Poll only while queued/running, at most once persecond, cancellable on disconnect/version change. A dropped UI does not mean a provider call was cancelled/refunded. Restore pending job identity after temporarily leaving the question screen within the same session. Do not automatically resubmit a failed or unknown job.

## Job receipt

Exactly `{schema_version,job_id,request_id,kind,state,symbol,version_id,created_at,updated_at,result,error}`. schema_version `assistant-job-v1`; kind `question` or `research`; state `queued`,`running`,`succeeded`,`failed`,`blocked`. version_id is the question's exact input version or research previous_version_id/null; never silently repointed to a newer draft. All clocks true UTC instants. result=null except succeeded. error=null except failed/blocked, where it is exactly `{code,message}` with a server-owned bounded static category/message. No raw provider message, token, internal path or echoed exception. A succeeded research result may still be unreviewed/unpublished.

Durable queued jobs are claimed once, globally singleactive. Explicit server-start recovery marks interrupted running jobs failed/interrupted; no model restart/refund. Queued jobs can safely resume because no provider attempt started. No retry-until-passing. Job/result reads recheck current source access; expired result text is unavailable. JobDB/payload/question are private and separate from shared research and public exports.

## Question result

Exactly `{schema_version,symbol,version_id,question,answer_status,facts,interpretations,limitations,provenance}`. schema_version `owner-answer-v1`; symbol/version/question match request; answer_status `answered` or `insufficient_evidence`. facts max3, each exactly `{text,citations}`; text is the exact first resolved citation quote. interpretations max2, each exactly `{text,citations,qualifier}`; qualifier is literal `Possible interpretation, not a forecast.`. Interpretive text is at most1500characters, uncertain, and cannot introduce numbers outside quotation text. Every point has1–3distinct citations, each exactly `{evidence_id,source_version,quote}`, matching the selected version's actual source and unchanged literal excerpt. Total resolved quotation content at most6000characters. No generated title/uncited factual summary. Render quotes as source statements; interpretations remain explicitly qualified. Display complete supporting quotes on demand, with immediate source chips.

Insufficient evidence has empty facts/interpretations and the fixed limitation that the selected excerpts do not establish an answer. An answered result has at least one point, but mechanical citation validity does not establish semantic truth or suitability. limitations is a bounded list of fixed scope/private/unreviewed warnings. Source dates, permissions, exact excerpt and external source link come from the existing bound OwnerDraft; no duplicate or invented source object. Client validates citations against that draft and source access before display. Unknown/wrong-version citations invalidate result, not repaired or relabelled.

provenance exactly `{provider,model,started_at,completed_at,input_tokens,output_tokens,measured_cost_usd}`. Original actual model receipt/cost/clock, exact decimal cost string; not updated on polling. Answer remains private/not_verified/unpublished and never mutates the stored brief. Preserve entered question and useful source routes on failure. Do not claim independent corroboration from several passages of one filing.

## Research result

Exactly `{schema_version,version_id,event_id,previous_version_id,change_kind,source_checked_at}`. schema_version `assistant-research-result-v1`; new version_id owner-readable existing format; event_id exact original event; previous_version_id nullable. change_kind is one of `initial_research`,`new_filing`,`changed_source_snapshot`,`same_source_new_draft`,`unchanged`, derived deterministically. These are provenance differences, not proof that a thesis/company changed. source_checked_at is actual source evaluation time. New record retains original owner unreviewed/unpublished state. App reloads exact returned version through the unchanged owner API, then offers Read/Save with no replacement of prior saves.

## Native ownership

Claude owns new native assistant DTO/client/store/UI and its scoped integration into OwnerDraftReader/OwnerWorkspace/Views. Root authorizes Claude to extend OwnerResearchAPIClient.swift and OwnerResearchStore.swift only for an optional memory-only assistant capability/transport seam; preserve existing constructors/tests/loopback/no-redirect/read-only semantics. Root is not editing these two files concurrently. Do not relax remote-host validation until Root's device/hosting audit closes a separate policy. Root owns backend, canonical docs, project generator/Info/CI. Compile/inject authored responses for isolated UI states, label them synthetic, and perform real question/source-return/failed/reopen checks only after Root installs the combined service/app.

## November20 quality refinement

For newly generated answers, a source used by existing operator-normalized facts and no larger than2000 code points is cited as its complete excerpt. The model schema constrains first/last segment accordingly and core validation enforces it, keeping period/unit/header/qualification context attached. Longer or unnormalized sources still need substantive context review. Existing immutable answer records retain their original quote selections; result-read validation rechecks their original literal citations/access without rewriting them to satisfy a later quality policy. Actual GOOG03 passed mechanical/native transport checks but its mid-table citations motivated this refinement; it is not a substantively approved research publication.
