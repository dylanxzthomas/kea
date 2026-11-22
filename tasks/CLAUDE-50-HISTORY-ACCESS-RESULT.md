# CLAUDE-50 result: earlier brief titles stay within active source access

Actual Claude Fable 5.2, November 22, 2026, included allowance only. Branch `claude/kea-history-access-50` from `2639be4`. Fix commit `e75647c`. No paid calls, credentials, model calls, private bridge, physical iPhone or backend change.

## The gap

Brief history showed the listing's own title for every unredacted entry. A listing carries no source deadline and is kept after a failed refresh, so that title could stay on screen after its source grant had ended.

## What changed (`App/OwnerWorkspace.swift`, `tests/native/company_brief_entry_check.swift`)

- **A row is named only by an exact copy that is still readable.** Either an exact local save of that version, or an exact detail of that version held in this session. Each is matched on version, filing, completion time and issuer, and re-checked for source access at every draw. The listing's title is no longer an input.
- **Otherwise the row is neutral and dated:** "Private brief · Generated …". It still opens its exact version through the same route.
- **A different version's title never fills a row.** The match is exact, and a redacted entry is never named, requested or opened from the listing.
- **Titles are read ahead, bounded and once.** Up to three listed earlier versions are read through the store's existing session-checked exact read (`readDraftForDesk`). That read registers the source deadline with the store, which redraws the page when access ends, so the title leaves at that moment.
- **No repeat requests.** Reads are held in memory for one connected session, at most 12, and emptied the moment the session changes or the store disconnects. A result from an earlier session is not recorded. Nothing is persisted.
- **A successful latest read is reused too.** Before this change the latest brief was requested again every time the entry reappeared: I counted four extra requests across two tab round trips and one section switch. A failed latest read is not kept, so it can be retried.
- **A list kept after a failed refresh says so:** "From the previous check" under Brief history.

Readable saved titles after disconnect are unchanged. The private reader, the store and Financials are untouched.

## Checks

**Off-device:** `python3 tests/native/check_company_brief_entry.py`: 35 passed (15 before). New cases cover the row rule with no listing title as input, the read-ahead bound and exclusions, and the session holder: reuse within a session, nothing reused in a new session, a late earlier-session result dropped, emptied on disconnect, nothing recorded while disconnected, the 12-entry bound, and no service to another store. `check_owner_brief_presentation.py`: 69 passed.

**Builds from the committed code:** Debug simulator and unsigned Release `generic/platform=iOS` both succeeded. The Release binary contains no harness identifier and none of the invented draft text.

**Real taps.** Xcode UI testing on my own simulator "Fable13 iPhone 17" (iPhone 17, iOS 27), from a temporary copy outside the repository, with injected loaders over the app's invented Debug drafts and every loader call logged. Each run started from a fresh install. I reused the prior build directory.

| Flow, by taps | Dark, default text | Light, largest text (AX5), Reduce Motion |
|---|---|---|
| **Expiry with the connection and a stale listing present** (the task's proof). The earlier row is named by its exact detail. An explicit refresh in Updates fails, the list is kept and marked "From the previous check", and the row stays named while readable. When the fixture's source grant ends, no title or brief text remains anywhere on the page, the row is still present as "Private brief · Generated …", the desk still reads connected, and the request count does not change afterwards | Passed | Passed |
| **Exact versions online.** The earlier row is named after exactly one request for it; the redacted entry is never requested; two tab round trips and a section switch add no request for either version; the earlier row opens the earlier version and the entry opens the newer one; the row keeps its own title | Passed | Passed |
| **No cross-session reuse.** Named in session one with one request; after disconnect no title is shown and nothing is requested; after reconnecting, the row is named only after a second request, in the new session | Passed | Not run |
| **Offline saved titles.** Both versions saved, disconnected: saved titles shown, the exact saved version opens, no request; the same after a cold start | Passed | Not run |
| **Company switch.** No NVIDIA rows under TSMC; Apple's redacted entry adds no request from Company Research | Passed | Not run |
| **Expired local save** (from CLAUDE-49): still "Saved version unavailable · Saved …" | Passed | Not run |

I looked at the screenshots for the first two rows at both sizes. At AX5 the neutral rows, dates and "From the previous check" wrap in full.

## Things to know

1. **The Private desk requests a redacted entry.** While connecting through the desk, the fixture logged a request for Apple's redacted version before any company page was open. That is the desk's own row read, not Company Research. I did not change it; the desk is outside this task.
2. **A failed read-ahead is remembered for the session.** Its row stays neutral and still opens. It is tried again only in a new session.
3. **Only the first three unnamed earlier versions are read ahead.** Further rows stay neutral until opened or saved.
4. **Test script, not the app.** At AX5 the script's tap on Connect in the connection sheet failed to register twice, leaving the page "not connected". It passed once the script waited before tapping. Two default-size runs first failed because one test reused saves left by another; each passed from a fresh install.

## Not verified

- The real private service, including that it redacts on the next successful check.
- An expiry that happens while the app is suspended. The store's foreground access check covers it; I did not exercise it by taps.
- VoiceOver speech, iPad and the physical iPhone.
