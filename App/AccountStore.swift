//
//  AccountStore.swift
//  Kea
//
//  The account and onboarding state machine. Decides whether the funnel or the app is shown,
//  plans the onboarding steps for the user's flow and variant, signs in through `AccountTransport`,
//  keeps the session in `AccountSessionVault`, and syncs answers, profile, watchlist and referral to
//  Supabase when onboarding finishes. Local state lives in UserDefaults under `kea.account.*`.
//  Design: docs/design/accounts-analytics-growth.md
//  Design: docs/ui/onboarding.md
//

import Foundation
import Combine

/// The signed-in user and their first-time experience. Signed out and mid-onboarding users see the
/// funnel; everyone else sees the app. With no Supabase configured the store is `.disabled` and the
/// app behaves exactly as before accounts existed.
@MainActor
final class AccountStore: ObservableObject {
    /// `.disabled` means no Supabase config; `.needsOnboarding` means signed in but not finished.
    enum State: Equatable { case disabled, signedOut, needsOnboarding, ready }

    /// One onboarding screen. Raw values are the `question_key` stored in `onboarding_responses`.
    enum Step: String, CaseIterable, Sendable {
        case welcome, referralWelcome = "referral_welcome", email, code
        case experience, goals, horizon, drawdown, firstName = "first_name"
        case makeItYours = "make_it_yours", firstWin = "first_win", notifications

        var isQuestion: Bool { [.experience, .goals, .horizon, .drawdown, .firstName].contains(self) }
        var isAccount: Bool { self == .email || self == .code }
    }

    @Published private(set) var state: State
    @Published private(set) var session: AccountSession?
    @Published var profile = InvestorProfile()
    @Published private(set) var flow: OnboardingFlow = .standard
    @Published private(set) var variant: OnboardingVariant
    @Published private(set) var steps: [Step] = []
    @Published private(set) var stepIndex = 0
    @Published private(set) var stepDirection: Int = 1
    @Published private(set) var invite: (code: String, source: ReferralSource)?
    @Published private(set) var referralPreview: ReferralPreview?
    @Published var email = ""
    @Published private(set) var busy = false
    @Published var errorMessage: String?
    @Published private(set) var codeSentAt: Date?
    /// Companies chosen on "Make it yours", as (ticker, CIK).
    @Published var chosenCompanies: [String: String?] = [:]
    @Published var startWithInviterWatchlist = true

    let appleSignInEnabled: Bool
    private let transport: AccountTransport?
    private let vault: AccountSessionVault
    private let defaults: UserDefaults
    private var answers: [OnboardingAnswer] = []
    private var stepStartedAt = Date.now
    private var funnelStartedAt: Date?
    private var started = false

    var step: Step { steps.indices.contains(stepIndex) ? steps[stepIndex] : .welcome }
    var showsGate: Bool { state == .signedOut || state == .needsOnboarding }
    /// Every step after the welcome counts, sign-in included, so the bar only ever moves forward.
    var progress: Double {
        let counted = steps.filter { $0 != .welcome && $0 != .referralWelcome }
        guard let position = counted.firstIndex(of: step) else { return 0 }
        return Double(position + 1) / Double(counted.count)
    }

    /// Resolves the transport from config (nil disables accounts), creates or reads the install id,
    /// assigns the onboarding variant once per install, and restores any saved session.
    init(config: KeaConfig = .shared, transport: AccountTransport? = nil, vault: AccountSessionVault = .device,
         defaults: UserDefaults = .standard) {
        let resolved = transport ?? (config.accountsEnabled
            ? AccountTransport.supabase(url: config.supabaseURL!, anonKey: config.supabaseAnonKey!) : nil)
        self.transport = resolved
        self.vault = vault
        self.defaults = defaults
        self.appleSignInEnabled = config.appleSignInEnabled
        let install = defaults.string(forKey: Self.installKey) ?? {
            let id = UUID().uuidString
            defaults.set(id, forKey: Self.installKey)
            return id
        }()
        let stored = defaults.string(forKey: Self.variantKey).flatMap(OnboardingVariant.init(rawValue:))
        // Installs assigned to the old 50/50 arms before finishing move to the launch order.
        let kept = stored.flatMap { [.valueFirst, .referral].contains($0) ? $0 : nil }
        let assigned = kept ?? OnboardingVariant.assign(installID: install,
                                                         flag: KeaAnalytics.variant("onboarding-order", fallback: ""))
        defaults.set(assigned.rawValue, forKey: Self.variantKey)
        variant = assigned
        if let data = defaults.data(forKey: Self.profileKey), let saved = try? JSONDecoder().decode(InvestorProfile.self, from: data) {
            profile = saved
        }
        guard resolved != nil else { state = .disabled; return }
        if let saved = vault.read() {
            session = saved
            state = defaults.bool(forKey: Self.onboardedKey(saved.userID)) ? .ready : .needsOnboarding
        } else {
            state = .signedOut
        }
        planSteps()
        if state == .needsOnboarding { jumpPastAccount() }
    }

    // MARK: Debug

    #if DEBUG
    /// `-kea.forceOnboarding YES` runs the whole funnel against a fake backend;
    /// `-kea.onboardingStep <step>` opens one step signed in; `-kea.forceReferral CODE` starts the referral funnel.
    static func debugStore() -> AccountStore? {
        let args = UserDefaults.standard
        guard args.bool(forKey: "kea.forceOnboarding") || args.string(forKey: "kea.onboardingStep") != nil
                || args.string(forKey: "kea.forceReferral") != nil else { return nil }
        let isolated = UserDefaults(suiteName: "kea.debug.onboarding") ?? .standard
        isolated.removePersistentDomain(forName: "kea.debug.onboarding")
        if let forced = args.string(forKey: "kea.onboardingVariant") { isolated.set(forced, forKey: variantKey) }
        let store = AccountStore(config: KeaConfig(appleSignInEnabled: args.bool(forKey: "kea.appleSignIn")),
                                 transport: .fake(), vault: .memory(), defaults: isolated)
        if let code = args.string(forKey: "kea.forceReferral") {
            store.handle(url: URL(string: "kea://invite/\(code)")!)
        }
        if let raw = args.string(forKey: "kea.onboardingStep"), let target = Step(rawValue: raw) {
            if !target.isAccount && target != .welcome && target != .referralWelcome {
                store.session = AccountSession(accessToken: "fake", refreshToken: "fake", expiresAt: .greatestFiniteMagnitude,
                                               userID: "debug", email: "you@example.com")
                store.state = .needsOnboarding
            }
            if target == .code { store.email = "you@example.com"; store.codeSentAt = .now }
            if let index = store.steps.firstIndex(of: target) { store.stepIndex = index }
        }
        return store
    }
    #endif

    // MARK: Funnel

    /// Call when the first funnel screen appears.
    func beginIfNeeded() {
        guard !started else { return }
        started = true
        funnelStartedAt = .now
        stepStartedAt = .now
        KeaAnalytics.shared.superProperties["onboarding_variant"] = .string(variant.rawValue)
        KeaAnalytics.shared.superProperties["onboarding_flow"] = .string(flow.rawValue)
        KeaAnalytics.shared.track("onboarding_started", ["flow": .string(flow.rawValue), "variant": .string(variant.rawValue)])
        viewed()
    }

    /// The step order for each flow and variant. Referral installs always use the referral order.
    private func planSteps() {
        switch (flow, variant) {
        case (.referral, _), (_, .referral):
            steps = [.referralWelcome, .makeItYours, .firstWin, .email, .code, .firstName, .notifications]
        case (_, .valueFirst):
            steps = [.welcome, .goals, .makeItYours, .firstWin, .email, .code, .firstName, .notifications]
        case (_, .questionsFirst):
            steps = [.welcome, .experience, .goals, .horizon, .drawdown, .firstName, .email, .code, .makeItYours, .firstWin, .notifications]
        case (_, .accountFirst):
            steps = [.welcome, .email, .code, .experience, .goals, .horizon, .drawdown, .firstName, .makeItYours, .firstWin, .notifications]
        }
    }

    /// A signed-in user who hasn't finished onboarding resumes at the first step after the account.
    private func jumpPastAccount() {
        guard let codeIndex = steps.firstIndex(of: .code), codeIndex + 1 < steps.count else { return }
        stepIndex = codeIndex + 1
    }

    private func answered(_ step: Step) -> Bool { answers.contains { $0.questionKey == step.rawValue } }

    func go(to target: Step) {
        guard let index = steps.firstIndex(of: target) else { return }
        stepDirection = index >= stepIndex ? 1 : -1
        stepIndex = index
        stepStartedAt = .now
        viewed()
    }

    /// Advances one step, skipping the email and code steps when already signed in, and finishes
    /// onboarding after the last step.
    func next() {
        guard stepIndex + 1 < steps.count else { finish(); return }
        var target = stepIndex + 1
        // Account steps are skipped once signed in (questions-first users who signed in, returning users).
        while target < steps.count, steps[target].isAccount, session != nil { target += 1 }
        guard target < steps.count else { finish(); return }
        stepDirection = 1
        stepIndex = target
        stepStartedAt = .now
        viewed()
    }

    func back() {
        guard stepIndex > 0 else { return }
        var target = stepIndex - 1
        while target > 0, steps[target] == .code { target -= 1 }
        if session != nil, steps[target].isAccount { return }
        stepDirection = -1
        stepIndex = target
        stepStartedAt = .now
        errorMessage = nil
        viewed()
    }

    /// Records the answer for the current question and moves on.
    func answer(_ values: [String]) {
        record(values, skipped: false)
        next()
    }

    func skip() {
        record([], skipped: true)
        next()
    }

    private func record(_ values: [String], skipped: Bool) {
        let current = step
        let seconds = Date.now.timeIntervalSince(stepStartedAt)
        if current.isQuestion {
            answers.removeAll { $0.questionKey == current.rawValue }
            answers.append(OnboardingAnswer(questionKey: current.rawValue, answer: values, stepIndex: stepIndex,
                                            secondsOnStep: (seconds * 10).rounded() / 10, skipped: skipped))
            switch current {
            case .experience: profile.experience = values.first
            case .goals: profile.goals = values
            case .horizon: profile.horizon = values.first
            case .drawdown: profile.riskComfort = values.first
            case .firstName: break
            default: break
            }
            saveProfileLocally()
        }
        // First names are personal: analytics only learns whether one was given.
        let shown = current == .firstName ? (skipped ? "" : "given") : values.joined(separator: ",")
        KeaAnalytics.shared.track(skipped ? "onboarding_step_skipped" : "onboarding_step_completed",
                                  ["step": .string(current.rawValue), "step_index": .number(Double(stepIndex)),
                                   "answer": .string(shown), "seconds_on_step": .number((seconds * 10).rounded() / 10)])
    }

    private func viewed() {
        KeaAnalytics.shared.track("onboarding_step_viewed", ["step": .string(step.rawValue), "step_index": .number(Double(stepIndex))])
        KeaAnalytics.shared.screen("onboarding_" + step.rawValue)
    }

    // MARK: Account

    func sendEmailCode() async {
        guard let transport else { errorMessage = AccountAuthError.notConfigured.errorDescription; return }
        guard SupabaseAuthClient.normalizedEmail(email) != nil else {
            errorMessage = AccountAuthError.invalidEmail.errorDescription; return
        }
        KeaAnalytics.shared.track("signup_method_selected", ["method": "email"])
        await run {
            try await transport.requestEmailCode(self.email)
            self.codeSentAt = .now
            KeaAnalytics.shared.track("signup_code_sent", ["method": "email"])
            if self.step == .email { self.next() }
        }
    }

    func verify(code: String) async {
        guard let transport else { return }
        await run {
            let session = try await transport.verifyEmailCode(self.email, code)
            self.signedIn(session, method: "email")
        }
    }

    /// The sign-in link from the email (`kea://auth#access_token=…`), opened on this phone.
    func completeEmailLink(_ url: URL) async {
        guard let transport, session == nil else { return }
        KeaAnalytics.shared.track("signup_link_opened", ["method": "email"])
        await run {
            let session = try await transport.sessionFromLink(url)
            if self.email.isEmpty, let address = session.email { self.email = address }
            self.signedIn(session, method: "email_link")
        }
    }

    func signInWithApple(idToken: String, rawNonce: String) async {
        guard let transport, appleSignInEnabled else { errorMessage = AccountAuthError.appleSignInUnavailable.errorDescription; return }
        KeaAnalytics.shared.track("signup_method_selected", ["method": "apple"])
        await run {
            let session = try await transport.signInWithApple(idToken, rawNonce)
            self.signedIn(session, method: "apple")
        }
    }

    private func signedIn(_ new: AccountSession, method: String) {
        session = new
        vault.write(new)
        KeaAnalytics.shared.identify(userID: new.userID, traits: ["onboarding_variant": .string(variant.rawValue),
                                                                 "onboarding_flow": .string(flow.rawValue)])
        KeaAnalytics.shared.track("signup_completed", ["method": .string(method)])
        if defaults.bool(forKey: Self.onboardedKey(new.userID)) {
            state = .ready
            return
        }
        state = .needsOnboarding
        // Skip the code step (Apple) and anything already done.
        var target = stepIndex + 1
        while target < steps.count, steps[target].isAccount { target += 1 }
        stepDirection = 1
        stepIndex = min(target, steps.count - 1)
        stepStartedAt = .now
        viewed()
    }

    /// A valid access token, refreshed if it is about to expire.
    func validSession() async -> AccountSession? {
        guard let current = session, let transport else { return nil }
        guard current.needsRefresh() else { return current }
        do {
            let fresh = try await transport.refresh(current)
            session = fresh
            vault.write(fresh)
            return fresh
        } catch AccountAuthError.sessionExpired {
            signOutLocally()
            return nil
        } catch {
            return current
        }
    }

    func signOut() async {
        if let session, let transport { try? await transport.signOut(session) }
        KeaAnalytics.shared.track("signed_out")
        signOutLocally()
    }

    /// Deletes the account and its rows on the server, then signs out here.
    func deleteAccount() async throws {
        guard let transport, let current = await validSession() else { throw AccountAuthError.sessionExpired }
        try await transport.deleteMyAccount(current.accessToken)
        KeaAnalytics.shared.track("account_deleted")
        defaults.removeObject(forKey: Self.onboardedKey(current.userID))
        defaults.removeObject(forKey: Self.profileKey)
        profile = InvestorProfile()
        signOutLocally()
    }

    private func signOutLocally() {
        vault.remove()
        session = nil
        KeaAnalytics.shared.reset()
        guard transport != nil else { state = .disabled; return }
        state = .signedOut
        started = false
        flow = .standard
        planSteps()
        stepIndex = 0
    }

    // MARK: Referrals

    /// `kea://invite/CODE` or an https invite link. Existing members ignore invites.
    func handle(url: URL) {
        if SupabaseAuthClient.isAuthLink(url) { Task { await completeEmailLink(url) }; return }
        guard let code = InviteLink.code(from: url, inviteBase: KeaConfig.shared.inviteBaseURL) else { return }
        startReferral(code: code, source: .link)
    }

    /// The "Have an invite code?" field. Returns false (with a message) if the code isn't known.
    @discardableResult
    func applyInviteCode(_ raw: String) async -> Bool {
        guard let code = InviteLink.normalize(raw) else {
            errorMessage = "Invite codes are 4 to 16 letters or numbers."
            return false
        }
        guard let transport else { return false }
        busy = true
        defer { busy = false }
        let preview = try? await transport.referralPreview(code)
        guard let preview, preview.inviterFirstName != nil else {
            errorMessage = "We couldn't find that invite code. Check it with the person who sent it."
            return false
        }
        referralPreview = preview
        startReferral(code: code, source: .code)
        return true
    }

    private func startReferral(code: String, source: ReferralSource) {
        guard state == .signedOut || state == .needsOnboarding else { return }
        invite = (code, source)
        flow = .referral
        variant = .referral
        planSteps()
        stepIndex = session == nil ? 0 : (steps.firstIndex(of: .goals) ?? 0)
        started = false
        KeaAnalytics.shared.track("referral_opened", ["via": .string(source.rawValue)])
        if referralPreview == nil, let transport {
            Task { [weak self] in
                let preview = try? await transport.referralPreview(code)
                self?.referralPreview = preview
            }
        }
    }

    // MARK: Finish

    /// Marks onboarding done for this user, shows the app immediately, then syncs in the background.
    private func finish() {
        guard let session else { state = .signedOut; return }
        let seconds = funnelStartedAt.map { Date.now.timeIntervalSince($0) } ?? 0
        KeaAnalytics.shared.track("onboarding_completed", ["seconds_total": .number(seconds.rounded()),
                                                           "companies_chosen": .number(Double(chosenCompanies.count)),
                                                           "answered": .number(Double(answers.filter { !$0.skipped }.count))])
        defaults.set(true, forKey: Self.onboardedKey(session.userID))
        saveProfileLocally()
        state = .ready
        let payload = (answers, profile, chosenCompanies, invite, flow, variant, startWithInviterWatchlist, referralPreview)
        Task { [weak self] in await self?.sync(payload) }
    }

    /// Writes the profile columns, every answer, the investor profile, the default watchlist (chosen
    /// companies plus the inviter's tickers when kept) and the referral. On failure it sets
    /// `pendingSyncKey` and tracks `onboarding_sync_failed`; the user is never blocked.
    private func sync(_ payload: ([OnboardingAnswer], InvestorProfile, [String: String?], (code: String, source: ReferralSource)?,
                                  OnboardingFlow, OnboardingVariant, Bool, ReferralPreview?)) async {
        let (answers, profile, chosen, invite, flow, variant, inviterList, preview) = payload
        guard let transport, let current = await validSession() else { return }
        let token = current.accessToken
        let formatter = ISO8601DateFormatter()
        // The schema keeps flow and variant together: "<flow>/<variant>".
        let arm = String("\(flow.rawValue)/\(variant.rawValue)".prefix(40))
        do {
            try await transport.updateProfile(current.userID, .init(first_name: profile.firstName.map { String($0.prefix(40)) },
                                                                    onboarding_variant: arm,
                                                                    onboarding_completed_at: formatter.string(from: .now)), token)
            try await transport.insertResponses(answers.map {
                .init(user_id: current.userID, question_key: $0.questionKey, answer: $0.questionKey == Step.firstName.rawValue ? [] : $0.answer,
                      step_index: $0.stepIndex, seconds_on_step: $0.secondsOnStep, skipped: $0.skipped, variant: arm)
            }, token)
            try await transport.upsertInvestorProfile(.init(user_id: current.userID, experience: profile.experience, goals: profile.goals,
                                                            horizon: profile.horizon, risk_comfort: profile.riskComfort,
                                                            check_in_frequency: nil, holdings: profile.holdings,
                                                            brokerage_linked: profile.brokerageLinked), token)
            var items = chosen.map { (ticker: $0.key, cik: $0.value, source: "onboarding") }
            if inviterList, let preview {
                items += preview.tickers.filter { chosen[$0] == nil }.map { (ticker: $0, cik: nil, source: "inviter") }
            }
            try await transport.createDefaultWatchlist(current.userID, items, token)
            if let invite { try await transport.acceptReferral(invite.code, invite.source, token) }
            defaults.removeObject(forKey: Self.pendingSyncKey)
        } catch {
            // Kept for the next launch; the user is not blocked by a sync failure.
            defaults.set(true, forKey: Self.pendingSyncKey)
            KeaAnalytics.shared.track("onboarding_sync_failed", ["error": .string(String(describing: error))])
        }
    }

    // MARK: Helpers

    /// Runs one network action with `busy` set, turning errors into `errorMessage` for the screen.
    private func run(_ work: @escaping () async throws -> Void) async {
        busy = true
        errorMessage = nil
        defer { busy = false }
        do { try await work() }
        catch is CancellationError {}
        catch let error as AccountAuthError {
            errorMessage = error.errorDescription
            KeaAnalytics.shared.track("signup_error", ["step": .string(step.rawValue), "error": .string(String(describing: error))])
        } catch {
            errorMessage = AccountAuthError.invalidResponse.errorDescription
        }
    }

    func saveProfileLocally() {
        if let data = try? JSONEncoder().encode(profile) { defaults.set(data, forKey: Self.profileKey) }
    }

    static let installKey = "kea.account.installID"
    static let variantKey = "kea.account.onboardingVariant"
    static let profileKey = "kea.account.investorProfile"
    static let pendingSyncKey = "kea.account.pendingSync"
    static func onboardedKey(_ userID: String) -> String { "kea.account.onboarded." + userID }
}
