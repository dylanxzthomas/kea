# Independent desk reads

`OwnerResearchStore.readDraftForDesk(symbol:versionID:) async throws -> OwnerDraft` reads through a captured session/loader without touching the foreground detail task, requested ID, selection or loading phase. Both successful and failed late responses become `CancellationError` after disconnect/session change; caller cancellation is checked before and after the await. Returned data must pass the unchanged complete validator for exact company/version and the current clock.

Only the earliest source-expiry Date per returned transient draft is retained for access notifications. Expired dates are pruned, duplicates share a record, and an untracked 33rd distinct deadline fails closed. Disconnect clears these dates. No source text, token, network retry, generation or persistence is added. Scheduling now uses the same precise UTC/fraction arithmetic as the unchanged validator rather than the formatter's millisecond truncation.

Offline Foundation checks: 16 new independent desk/foreground/session/expiry checks, 61 existing Store/persistence lifecycle checks and 16 existing access/expiry checks passed. The new runner covers a pending foreground read while a desk read finishes, invalid identity, caller cancellation, late success/error across reconnect, disconnected reads, desk-only expiry wakeup without fetching, disconnect cancellation, and bounded/deduplicated registrations.

Reproduce with fictional fixtures from `python3 -m tests.native.write_owner_fixtures /tmp/owner-desk-fixtures`; compile `tests/native/owner_desk_read_check.swift` with the existing Foundation model/API/persistence/Store source files, then pass that directory to the resulting executable. No model/source calls or real credentials were used.
