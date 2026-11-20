// The runner injects the actual production lifecycle helper verbatim.
// Focus counts below are the true return values used by the production callbacks.
@main struct SettingsPanelLifecycleCheck {
    static func main() {
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        var panel = SettingsPanelLifecycle()
        panel.appear(presented: false)
        check(!panel.mounted && !panel.arrived, "Hidden host does not block its content")
        let firstEntry = panel.beginEntry()
        check(panel.mounted && !panel.arrived, "Entry mounts off screen and shields underlying content before the delayed arrival")
        check(panel.arrive(firstEntry, presented: true) && panel.mounted && panel.arrived, "Current entry arrives and grants panel focus")
        check(!panel.arrive(firstEntry, presented: true), "Duplicate arrival cannot post another focus notification")

        // Original race: open→close A→reopen B→close C. Both close completions
        // see false, but A must not unmount the panel before C has finished.
        let oldExit = panel.beginExit(); panel.depart(oldExit)
        let reopened = panel.beginEntry()
        check(panel.arrive(reopened, presented: true), "Reopen owns its own arrival")
        let currentExit = panel.beginExit(); panel.depart(currentExit)
        check(!panel.completeExit(oldExit, presented: false) && panel.mounted && !panel.arrived,
              "Old exit seeing false cannot remove the new exit's interaction shield or return focus")
        check(panel.completeExit(currentExit, presented: false) && !panel.mounted && !panel.arrived,
              "Only the current exit unmounts and grants underlying-screen focus")
        check(!panel.completeExit(currentExit, presented: false), "Duplicate exit completion cannot refocus twice")

        // Cancellation is only an optimization: even an old entry that ignores it
        // must fail the identity check when a newer presentation is true.
        let delayedOldEntry = panel.beginEntry()
        let earlyExit = panel.beginExit(); panel.depart(earlyExit)
        let delayedCurrentEntry = panel.beginEntry()
        check(!panel.arrive(delayedOldEntry, presented: true) && panel.mounted && !panel.arrived,
              "Old delayed entry seeing true cannot animate or focus a newer presentation")
        check(!panel.completeExit(earlyExit, presented: false) && panel.mounted, "Old exit cannot finish across an entry even before its arrival")
        check(panel.arrive(delayedCurrentEntry, presented: true) && panel.arrived, "New delayed entry retains ownership after stale callbacks")
        panel.depart(earlyExit)
        check(panel.arrived, "A stale departure cannot move the current visible panel off screen")

        // A binding can change before SwiftUI delivers its onChange callback.
        let pendingExit = panel.beginExit(); panel.depart(pendingExit)
        check(!panel.completeExit(pendingExit, presented: true) && panel.mounted, "Reopened binding protects the panel before the new entry callback")
        let pendingEntry = panel.beginEntry()
        check(!panel.arrive(pendingEntry, presented: false) && !panel.arrived, "Closed binding prevents a not-yet-invalidated entry from moving or focusing")

        // Host removal/reappearance invalidates all old work, including Boolean aliases.
        panel.disappear()
        check(panel.mounted && !panel.arrived, "Host disappearance invalidates work without dismantling a covering modal's panel state")
        check(!panel.arrive(pendingEntry, presented: true) && !panel.completeExit(pendingExit, presented: false),
              "Removed host cannot receive old focus or completion effects")
        panel.appear(presented: true)
        check(panel.mounted && panel.arrived, "Initially presented host preserves immediate appearance without a new slide")
        check(!panel.arrive(pendingEntry, presented: true) && !panel.completeExit(pendingExit, presented: false) && panel.arrived,
              "Reappeared host with a fresh presentation is protected from old callbacks")
        panel.appear(presented: false)
        let hiddenExit = panel.beginExit(); panel.depart(hiddenExit)
        check(!panel.completeExit(hiddenExit, presented: false) && !panel.mounted, "An already hidden panel does not grant a spurious exit focus event")

        print("PASS: \(checks) production settings lifecycle identity, shield and focus-eligibility checks; no simulator or GUI gesture.")
    }
}
