# Local reading-data controls

Branch `gpt/local-data-controls-02`, based on main `cc1af81`.

## Implemented

Settings now contains **Your reading data** with three real actions:

- **Review local reading data** shows follows, saved snapshot titles and sample/connected labels, reading history and source configuration.
- **Export reading data** prepares the current in-memory reading state as a versioned JSON document and opens the system's user-selected file-export destination. It includes follows, saved snapshots and their source text, reading positions/timestamps, source mode and server address. Nothing is exported before the explicit action. There is no automatic temporary export file or remote upload.
- **Reset local reading data** requires confirmation. It cancels feed, directory and pending-save tasks; invalidates callbacks; clears loaded/private state, undo snapshots and source settings; removes app-owned reading/cache files and their unreadable recovery copies; and persists an empty, unconfigured reading state. Success clears the existing app router and scene-navigation snapshot, then returns to onboarding. Theme is retained.

The current app is account-free. No Sign in with Apple, Delete account, user table, database action, SDK, permissions prompt, API request or compliance claim was added. Reset does not delete server research, prior exports or device backups. Export excludes downloaded cache, unreadable recovery bytes, theme and scene-navigation state; the UI states those limits.

## Failure and deletion boundaries

Normal unreadable-state recovery is unchanged: preserve original bytes rather than overwrite them. Only the explicitly confirmed reset can remove those recovery files.

Reset enumerates only the configured app-reading folder's immediate children. Its deletion allowlist is `reading-state.json`, `feed-cache.json`, and top-level JSON names with the generated `reading-state.unreadable-` / `feed-cache.unreadable-` prefixes. Unknown files and nested folders are retained. Matched directories are rejected rather than recursively removed. A managed file symlink is unlinked without following its destination; a symlink replacing the reading folder itself is rejected.

Filesystem removal is not presented as an atomic multi-file transaction. If any deletion or empty-state write fails, reset throws an incomplete-reset error and persistence remains blocked. Old in-memory contents have already been cleared, and delayed writes/scene flushes cannot recreate them. The user sees an error instead of success; a successful retry restores clean persistence.

The empty state has no follows and no selected mode. The separately scoped first-win onboarding change `d801479` supplies a starter sample only when the user explicitly chooses to explore samples, preserving a useful recovery path after reset.

## Files

- `App/ResearchPersistence.swift`: versioned export envelope and bounded, explicit reset file operation.
- `App/ResearchStore.swift`: current-state export, cancellation/invalidation/reset lifecycle, guarded directory callbacks.
- `App/SettingsViews.swift`: inspection, explicit FileDocument export, reset confirmation and existing router/scene-state cleanup. FileDocument is defined in this already-included file, so no project-file change is required.
- `tests/native/data_controls_check.swift`: injected temporary-container checks.

The root integration task owns the new help view. After merging that view, it can add `NavigationLink("Help & support") { SupportHelpView() }` to Settings without copying files into this branch. Help directions should use the exact section/action labels above.

## Verification

- **38 injected native checks pass**, including current pending-state export, actual unreadable-copy preservation/deletion, known-file cleanup, unknown/nested-file preservation, file/folder symlink boundaries, failed-reset reporting, blocked late writes, retry and recoverable empty reset.
- Existing native fixture/state checker passes after this change, retaining migration and unreadable-file behavior.
- Full unsigned generic iOS **Debug build succeeds** with Xcode 27/iOS 27 SDK and iOS 17 deployment target.
- `git diff --check` passes.

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/ResearchSamples.swift App/ResearchStore.swift tests/native/data_controls_check.swift -o /tmp/research-data-controls-check
/tmp/research-data-controls-check
```

All tool-run tests used explicitly injected temporary stores. **The actual app's local data was not read or reset**, and no API/model calls were made. File-export UI, confirmation presentation and actual simulator/device lifecycle behavior were not exercised on this host; they need an integrated native UI pass. This host still reports unavailable CoreSimulator services during a successful generic-device compilation. Device backup deletion and previously exported copies are outside app control.
