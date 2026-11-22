// Pure decision for disconnected Updates. Authored values only; no Keychain, network or token.
@main struct UpdatesReconnectCheck {
    static func main() {
        var passed = 0
        func check(_ c: Bool, _ n: String) { precondition(c, "FAIL: \(n)"); passed += 1 }
        let origin = "https://desktop.example.ts.net"
        func state(_ c: OwnerResearchStore.Connection, remember: Bool = true, origin o: String? = origin, warning: String? = nil) -> UpdatesReconnect.State {
            UpdatesReconnect.state(connection: c, canRemember: remember, rememberedOrigin: o, rememberedWarning: warning)
        }
        check(state(.disconnected).action == .reconnect(origin), "remembered origin: one-tap reconnect to that exact origin")
        check(state(.disconnected).failure == nil, "no failure shown when simply disconnected")
        let failed = state(.failed("The private owner server is unavailable."))
        check(failed.action == .reconnect(origin) && failed.failure == "The private owner server is unavailable.", "failure keeps the sanitized message and offers reconnect again")
        check(state(.disconnected, origin: nil).action == .connect, "nothing remembered: Connect opens the sheet")
        check(state(.disconnected, origin: "").action == .connect, "empty origin is not a reconnect target")
        let warned = state(.disconnected, warning: "The remembered connection could not be read.")
        check(warned.action == .connect && warned.warning != nil, "unreadable or changed item: no reconnect, warning shown, sheet offers forget/replace")
        check(state(.disconnected, remember: false).action == .connect, "device without remembering (simulator): Connect")
        check(state(.disconnected, remember: false, warning: "x").warning == nil, "no remembering warning where remembering is unsupported")
        check(state(.failed("Kea couldn't verify the response."), origin: nil).failure == "Kea couldn't verify the response.", "failure shown with Connect when nothing is remembered")
        print("Updates reconnect checks: \(passed) passed. Authored values only.")
    }
}
