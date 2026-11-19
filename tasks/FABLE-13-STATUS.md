# Fable 13 — status and needs

Claude lane (Fable 5.2), branch `claude/core-workflow-13`, worktree `investment-research-fable-core-13`. Newest entry first. Decision: `tasks/FABLE-13-DECISION.md`.

## Ready for root to integrate — commit `986c6a5` (12:25 PM PT, Nov 19)

Bound to root's concrete `OwnerResearchStore` per `focus-08/docs/OWNER-NATIVE-STORE.md`. My earlier protocol proposal is withdrawn; nothing in the tree uses it.

**Entry name: `OwnerWorkspaceView(start:)`** as requested. It owns its `NavigationStack` and is presented with `fullScreenCover`, so no shared `Route` change is needed.

### Project references root needs to add

| New file | Contents |
|---|---|
| `App/OwnerWorkspace.swift` | `OwnerWorkspaceView`, `OwnerRoute`, `OwnerWorkspaceStart`, `OwnerCoverage`, store/draft presentation extensions, `OwnerDraftTag`, Today and company entry views |
| `App/OwnerWorkspaceViews.swift` | `OwnerDeskView`, `OwnerCompanyPage`, `OwnerDraftHero`, `OwnerLeadFigure`, `OwnerConnectionView` (session-file importer + manual SecureField), `OwnerSettingsSection`, `OwnerSavedList` |
| `App/OwnerDraftReader.swift` | `OwnerDraftRouteView`, `OwnerDraftReader`, `OwnerDraftStatusSheet`, `OwnerEvidenceSheet` with exact-quote highlighting |
| `App/OwnerWorkspacePreview.swift` | `#if DEBUG` only. Synthetic gallery that runs the real store/validator/persistence against hand-written loaders in `Caches/OwnerSyntheticPreview`. |

Edited existing presentation files (small): `TodayViews.swift` (one entry row), `CompanyViews.swift` (one entry card, non-sample mode only), `SettingsViews.swift` (owner section + Developer row). **This branch does not build alone**: these reference the new files, root's store and the GPT models. It typechecks for `arm64-apple-ios17.0-simulator` when laid over focus-08's working tree.

### Store members the views use

`connection`, `isConnected`, `server`, `companies`, `priorityCompanies`, `listings`, `loadingSymbols`, `listErrors`, `requestedDraftID`, `selectedDraft`, `detailPhase`, `saved`, `persistenceWarning`, `connect(address:sessionToken:)`, `connect(bootstrapData:)`, `disconnect()`, `loadDrafts(symbol:)`, `loadDraft(symbol:versionID:)`, `isSaved`, `savedSnapshot`, `availableSavedDraft`, `save`, `removeSaved`, `setAnchor(_:for:)`, plus the `init(files:now:factory:)` and `OwnerResearchLoaders(companies:drafts:draft:)` initializers (Debug gallery only).

### Things root should know

1. **`setAnchor` writes the whole saved file on every call.** The reader debounces (700 ms after scrolling settles, and once on leaving), so it is not called per scroll tick. Fine as is; noting the reason.
2. **Possible edge in `OwnerLocalState` restore.** `savedAt` is encoded with second precision, `inspectedAt` can carry fractions, and restore requires `savedAt >= inspected`. A save made within the same second as the read could decode as earlier than the inspection and make the whole saved file unreadable on next launch. Not reproduced; worth a look (truncate both, or compare at second precision).
3. **Single detail slot.** The company page loads the newest stored draft for its hero and the reader loads the opened version; both go through `loadDraft`. The reader pins its draft in view state while connected so a later request does not blank it. Disconnecting drops an unsaved open draft, as the store intends.
4. **Today/company entries are opt-in.** Hidden until the owner opens the desk from Settings (`@AppStorage("owner.showOnToday")`, a presentation preference, no credential). A build where nobody opens the owner section looks exactly like the reviewed reader.
5. **Reset copy is unchanged**, per root. Private saves have their own remove controls in Settings › Private owner workspace.
6. **Excerpt copying** is offered only when a source's `excerpt_display` is true. Private inspection shows the excerpt but does not make it selectable otherwise.
7. **Weak model output is shown as weak.** If an interpretation is only its required qualifier (the MSFT attempt-04 case), the reader says "No interpretation was written… treat this draft as extraction and arithmetic, not analysis" instead of printing the label as analysis.

### Not done yet

- Simulator acceptance (Light default + AX5, Reduce Motion, save → relaunch → resume, recovery states). In progress next; results go to `tasks/FABLE-13-RESULT.md`.
- Real-server run against the MSFT attempt-04 draft: needs root's session file through the importer; I will not read or type the token.
