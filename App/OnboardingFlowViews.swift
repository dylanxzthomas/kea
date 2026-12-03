import SwiftUI
import AuthenticationServices
import CryptoKit
import UserNotifications

/// The first-time experience for accounts: default and referral funnels, one step per screen on the
/// brand field, with a spring between steps. Every step reports to KeaAnalytics through AccountStore.
struct AccountGateView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The brand field is a background, so its aspect-fill size never sizes the layout, and the
        // funnel is pinned to the visible area (keyboard included) so no step can push it wider.
        GeometryReader { geo in
            VStack(spacing: 0) {
                OnboardingTopBar()
                ZStack {
                    stepView(account.step)
                        .id(account.step)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .move(edge: account.stepDirection > 0 ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: account.stepDirection > 0 ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { OnboardingBackdrop() }
        .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86), value: account.step)
        .environment(\.colorScheme, .dark)
        .onAppear { account.beginIfNeeded() }
    }

    @ViewBuilder private func stepView(_ step: AccountStore.Step) -> some View {
        switch step {
        case .welcome: OnboardingWelcome()
        case .referralWelcome: OnboardingReferralWelcome()
        case .email: OnboardingEmailStep()
        case .code: OnboardingCodeStep()
        case .experience:
            OnboardingChoiceStep(title: "How much investing have you done?", subtitle: "So Kea explains things at the right depth.",
                                 options: OnboardingOptions.experience, multiple: false)
        case .goals:
            OnboardingChoiceStep(title: "What do you want from Kea?", subtitle: "Pick as many as you like.",
                                 options: OnboardingOptions.goals, multiple: true)
        case .horizon:
            OnboardingChoiceStep(title: "How long do you usually hold a stock?", subtitle: nil,
                                 options: OnboardingOptions.horizon, multiple: false)
        case .drawdown:
            OnboardingChoiceStep(title: "A stock you own drops 20%. What do you do?", subtitle: "There's no wrong answer.",
                                 options: OnboardingOptions.drawdown, multiple: false)
        case .firstName: OnboardingNameStep()
        case .makeItYours: OnboardingCompaniesStep()
        case .firstWin: OnboardingFirstWin()
        case .notifications: OnboardingNotificationsStep()
        }
    }
}

// MARK: - Options

struct OnboardingOption: Identifiable, Hashable {
    let key: String
    let title: String
    let detail: String?
    let symbol: String
    var id: String { key }
}

enum OnboardingOptions {
    static let experience = [
        OnboardingOption(key: "just_starting", title: "Just starting", detail: "New to picking stocks", symbol: "leaf"),
        OnboardingOption(key: "few_years", title: "A few years", detail: "I've bought and held a handful", symbol: "chart.line.uptrend.xyaxis"),
        OnboardingOption(key: "seasoned", title: "Seasoned", detail: "I read filings and run my own numbers", symbol: "doc.text.magnifyingglass"),
    ]
    static let goals = [
        OnboardingOption(key: "find_stocks", title: "Find good stocks", detail: "Calls on companies worth a look", symbol: "sparkle.magnifyingglass"),
        OnboardingOption(key: "understand_holdings", title: "Understand what I own", detail: "What drives the companies I hold", symbol: "chart.pie"),
        OnboardingOption(key: "buy_sell_timing", title: "Know when to buy or sell", detail: "Prices worth acting on, and why", symbol: "arrow.left.arrow.right"),
        OnboardingOption(key: "learn_analysis", title: "Learn how to analyze", detail: "See how a call is built", symbol: "graduationcap"),
    ]
    static let horizon = [
        OnboardingOption(key: "months", title: "Months", detail: nil, symbol: "calendar"),
        OnboardingOption(key: "few_years", title: "A few years", detail: nil, symbol: "calendar.badge.clock"),
        OnboardingOption(key: "five_plus", title: "5+ years", detail: nil, symbol: "hourglass"),
    ]
    static let drawdown = [
        OnboardingOption(key: "sell", title: "Sell", detail: "Cut it before it falls further", symbol: "arrow.down.right"),
        OnboardingOption(key: "wait", title: "Wait and see", detail: "Find out what happened first", symbol: "pause"),
        OnboardingOption(key: "buy_more", title: "Buy more", detail: "If the reasons still hold, it's cheaper", symbol: "plus"),
    ]
}

// MARK: - Chrome

private struct OnboardingBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: 0x040525)
                Image("KeaWelcomeField").resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height).clipped().opacity(0.85)
                LinearGradient(colors: [Color(hex: 0x040525).opacity(0.2), Color(hex: 0x040525).opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct OnboardingTopBar: View {
    @EnvironmentObject private var account: AccountStore

    var body: some View {
        let step = account.step
        let showsChrome = step != .welcome && step != .referralWelcome && step != .firstWin
        HStack(spacing: 14) {
            Button { account.back() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40).background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .opacity(showsChrome && canGoBack ? 1 : 0)
            .disabled(!(showsChrome && canGoBack))
            .accessibilityLabel("Back")
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(LinearGradient(colors: [AnalystStyle.ice, Color(hex: 0x7C9EFF)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, geo.size.width * account.progress))
                }
            }
            .frame(height: 5)
            .opacity(showsChrome ? 1 : 0)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: account.progress)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue("\(Int(account.progress * 100)) percent")
            Button("Skip") { account.skip() }
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted)
                .frame(minWidth: 44, minHeight: 40)
                .opacity(step.isQuestion ? 1 : 0)
                .disabled(!step.isQuestion)
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .foregroundStyle(KeaBrand.ice)
    }

    private var canGoBack: Bool { account.stepIndex > 0 }
}

/// Title block shared by every step: a light display headline and a quiet line under it.
private struct StepHeading: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.display(size: 32, weight: .light)).foregroundStyle(KeaBrand.ice)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).font(.kea(.body)).foregroundStyle(KeaBrand.welcomeMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StepScaffold<Content: View, Footer: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    var body: some View {
        // The footer rides the bottom safe area (and the keyboard); the content scrolls above it.
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content }
                .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 24)
                .readableWidth(560)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) { footer }
                .padding(.horizontal, 24).padding(.bottom, 12).padding(.top, 8)
                .readableWidth(560)
        }
    }
}

private struct OnboardingPrimaryButton: View {
    let title: String
    var busy = false
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if busy { ProgressView().tint(KeaBrand.ink) }
                Text(title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PrimaryButtonStyle(ink: KeaBrand.ink, fill: KeaBrand.ice))
        .disabled(!enabled || busy)
        .opacity(enabled ? 1 : 0.5)
    }
}

private struct OnboardingError: View {
    @EnvironmentObject private var account: AccountStore
    var body: some View {
        if let message = account.errorMessage {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.kea(.footnote)).foregroundStyle(Color(hex: 0xFFB4A8))
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
        }
    }
}

// MARK: - Welcome

private struct OnboardingWelcome: View {
    @EnvironmentObject private var account: AccountStore
    @State private var showsInvite = false
    @State private var inviteCode = ""
    @FocusState private var inviteFocused: Bool

    var body: some View {
        StepScaffold {
            VStack(alignment: .leading, spacing: 26) {
                KeaBirdAvatar(size: 96, mood: .idle).padding(.top, 24)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Your own analyst.").font(.display(size: 42, weight: .light)).foregroundStyle(KeaBrand.ice)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text("Kea reads the filings, earnings calls and news, then tells you which stocks it would buy, which it would avoid, and exactly why.")
                        .font(.kea(.body)).foregroundStyle(KeaBrand.welcomeMuted).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    proof("checkmark.seal", "Every call shows its reasoning and sources")
                    proof("chart.line.uptrend.xyaxis", "Prices tracked against each call")
                    proof("lock", "Read-only: Kea never trades for you")
                }
            }
        } footer: {
            OnboardingError()
            if showsInvite {
                HStack(spacing: 10) {
                    TextField("", text: $inviteCode, prompt: Text("Invite code").foregroundStyle(KeaBrand.welcomeMuted))
                        .font(.mono(.body, weight: .medium)).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($inviteFocused).submitLabel(.go).onSubmit(apply)
                        .padding(.horizontal, 16).frame(height: 50)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Button("Use", action: apply).font(.kea(.body, weight: .semibold)).foregroundStyle(AnalystStyle.ice)
                        .disabled(account.busy || inviteCode.count < 4)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            OnboardingPrimaryButton(title: "Get started") { account.next() }
            HStack {
                Button(showsInvite ? "Hide invite code" : "Have an invite code?") {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showsInvite.toggle() }
                    if showsInvite { inviteFocused = true }
                }
                Spacer()
                Button("I have an account") { account.go(to: .email) }
            }
            .font(.kea(.subheadline, weight: .medium)).foregroundStyle(KeaBrand.welcomeMuted)
            .frame(minHeight: 40)
        }
    }

    private func apply() { Task { await account.applyInviteCode(inviteCode) } }

    private func proof(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(AnalystStyle.ice).frame(width: 24)
            Text(text).font(.kea(.subheadline)).foregroundStyle(KeaBrand.ice)
        }
    }
}

private struct OnboardingReferralWelcome: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var analyst: AnalystDeskStore

    var body: some View {
        let inviter = account.referralPreview?.inviterFirstName ?? "A friend"
        let tickers = account.referralPreview?.tickers ?? []
        StepScaffold {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: -12) {
                    KeaBirdAvatar(size: 72, mood: .celebrating)
                    Text(String(inviter.prefix(1)).uppercased())
                        .font(.display(size: 28, weight: .semibold)).foregroundStyle(KeaBrand.ink)
                        .frame(width: 60, height: 60).background(AnalystStyle.ice, in: Circle())
                        .overlay(Circle().strokeBorder(Color(hex: 0x040525), lineWidth: 4))
                }
                .padding(.top, 20)
                StepHeading(title: "\(inviter) invited you to Kea",
                            subtitle: "Kea is the analyst \(inviter) uses: real calls on real companies, with every reason shown.")
                if !tickers.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(inviter.uppercased()) FOLLOWS").font(.mono(.caption, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted)
                        FlowLayout(spacing: 8) {
                            ForEach(tickers, id: \.self) { ticker in
                                Text(ticker).font(.mono(.subheadline, weight: .semibold)).foregroundStyle(KeaBrand.ice)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }
                        }
                    }
                }
                if let call = tickers.compactMap({ analyst.desk?.company($0) }).first ?? analyst.calls.first {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ONE OF KEA'S CALLS TODAY").font(.mono(.caption, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted)
                        AnalystInlineCall(call: call).environment(\.colorScheme, .dark)
                    }
                }
            }
        } footer: {
            OnboardingError()
            OnboardingPrimaryButton(title: "Join \(inviter) on Kea") { account.next() }
        }
        .task { await analyst.loadIfNeeded() }
    }
}

// MARK: - Account

private struct OnboardingEmailStep: View {
    @EnvironmentObject private var account: AccountStore
    @FocusState private var focused: Bool
    @State private var nonce = ""

    var body: some View {
        StepScaffold {
            StepHeading(title: account.variant == .questionsFirst ? "Save your answers" : "Create your account",
                        subtitle: account.variant == .questionsFirst
                            ? "Kea keeps your answers and watchlist with your account. No password: we'll email you a code."
                            : "No password. We'll email you a sign-in link and code.")
            if account.appleSignInEnabled {
                SignInWithAppleButton(.continue) { request in
                    nonce = Self.randomNonce()
                    request.requestedScopes = [.email, .fullName]
                    request.nonce = Self.sha256(nonce)
                } onCompletion: { result in
                    guard case .success(let authorization) = result,
                          let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                          let tokenData = credential.identityToken, let token = String(data: tokenData, encoding: .utf8) else { return }
                    if let given = credential.fullName?.givenName, account.profile.firstName == nil { account.profile.firstName = given }
                    Task { await account.signInWithApple(idToken: token, rawNonce: nonce) }
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack {
                    Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                    Text("or").font(.kea(.footnote)).foregroundStyle(KeaBrand.welcomeMuted)
                    Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                }
            }
            TextField("", text: $account.email, prompt: Text("you@email.com").foregroundStyle(KeaBrand.welcomeMuted.opacity(0.7)))
                .font(.kea(.title3)).foregroundStyle(KeaBrand.ice)
                .keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.continue).onSubmit(send).focused($focused)
                .padding(.horizontal, 18).frame(height: 58)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(focused ? AnalystStyle.ice.opacity(0.7) : Color.white.opacity(0.12), lineWidth: 1))
            Text("By continuing you agree to Kea's terms and privacy policy.")
                .font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted.opacity(0.8))
        } footer: {
            OnboardingError()
            OnboardingPrimaryButton(title: "Email me a code", busy: account.busy,
                                    enabled: SupabaseAuthClient.normalizedEmail(account.email) != nil, action: send)
        }
        .onAppear { focused = !account.appleSignInEnabled }
    }

    private func send() { Task { await account.sendEmailCode() } }

    static func randomNonce(length: Int = 32) -> String {
        let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in characters[Int(generator.next() % UInt64(characters.count))] })
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

private struct OnboardingCodeStep: View {
    @EnvironmentObject private var account: AccountStore
    @State private var code = ""
    @FocusState private var focused: Bool
    @State private var now = Date.now
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        StepScaffold {
            StepHeading(title: "Check your email", subtitle: "Tap the link we sent to \(account.email) on this phone, or type the code. It expires in 10 minutes.")
            ZStack {
                // One hidden field drives six boxes, so paste and one-time-code autofill work.
                TextField("", text: $code)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .focused($focused).opacity(0.02)
                    .onChange(of: code) { _, value in
                        let digits = String(value.filter(\.isNumber).prefix(6))
                        if digits != value { code = digits }
                        if digits.count == 6 { Task { await account.verify(code: digits) } }
                    }
                HStack(spacing: 10) {
                    ForEach(0..<6, id: \.self) { index in
                        let characters = Array(code)
                        let filled = index < characters.count
                        Text(filled ? String(characters[index]) : "")
                            .font(.mono(.title, weight: .medium)).foregroundStyle(KeaBrand.ice)
                            .frame(maxWidth: .infinity).frame(height: 62)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(index == characters.count && focused ? AnalystStyle.ice.opacity(0.8) : Color.white.opacity(0.12),
                                              lineWidth: index == characters.count && focused ? 1.5 : 1))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Six-digit code")
            .accessibilityValue(code.isEmpty ? "Empty" : code.map(String.init).joined(separator: " "))
            if account.busy { HStack(spacing: 8) { ProgressView().tint(AnalystStyle.ice); Text("Checking…").font(.kea(.footnote)).foregroundStyle(KeaBrand.welcomeMuted) } }
        } footer: {
            OnboardingError()
            HStack {
                Button("Use a different email") { account.back() }
                Spacer()
                Button(resendTitle) {
                    code = ""
                    Task { await account.sendEmailCode() }
                }
                .disabled(resendWait > 0 || account.busy)
            }
            .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted)
            .frame(minHeight: 44)
        }
        .onAppear { focused = true }
        .onReceive(ticker) { now = $0 }
    }

    private var resendWait: Int {
        guard let sent = account.codeSentAt else { return 0 }
        return max(0, 30 - Int(now.timeIntervalSince(sent)))
    }
    private var resendTitle: String { resendWait > 0 ? "Resend in \(resendWait)s" : "Resend code" }
}

// MARK: - Questions

private struct OnboardingChoiceStep: View {
    @EnvironmentObject private var account: AccountStore
    let title: String
    let subtitle: String?
    let options: [OnboardingOption]
    let multiple: Bool
    @State private var picked: [String] = []

    var body: some View {
        StepScaffold {
            StepHeading(title: title, subtitle: subtitle)
            VStack(spacing: 12) {
                ForEach(options) { option in
                    let selected = picked.contains(option.key)
                    Button { toggle(option.key) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: option.symbol).font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(selected ? KeaBrand.ink : AnalystStyle.ice)
                                .frame(width: 42, height: 42)
                                .background(selected ? AnalystStyle.ice : Color.white.opacity(0.08), in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title).font(.kea(.headline)).foregroundStyle(KeaBrand.ice)
                                if let detail = option.detail { Text(detail).font(.kea(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted) }
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: selected ? (multiple ? "checkmark.square.fill" : "checkmark.circle.fill") : (multiple ? "square" : "circle"))
                                .font(.system(size: 20)).foregroundStyle(selected ? AnalystStyle.ice : Color.white.opacity(0.3))
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(selected ? AnalystStyle.ice.opacity(0.12) : Color.white.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(selected ? AnalystStyle.ice.opacity(0.8) : Color.white.opacity(0.1), lineWidth: selected ? 1.5 : 1))
                        .scaleEffect(selected ? 1.0 : 0.995)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .sensoryFeedback(.selection, trigger: selected)
                }
            }
        } footer: {
            if multiple {
                OnboardingPrimaryButton(title: "Continue", enabled: !picked.isEmpty) { account.answer(picked) }
            } else {
                // Single choice moves on by itself; the button is there for anyone who expects one.
                OnboardingPrimaryButton(title: "Continue", enabled: !picked.isEmpty) { account.answer(picked) }
            }
        }
    }

    private func toggle(_ key: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            if multiple {
                if let index = picked.firstIndex(of: key) { picked.remove(at: index) } else { picked.append(key) }
            } else {
                picked = [key]
            }
        }
        guard !multiple else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            if picked == [key] { account.answer(picked) }
        }
    }
}

private struct OnboardingNameStep: View {
    @EnvironmentObject private var account: AccountStore
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        StepScaffold {
            StepHeading(title: "What should Kea call you?", subtitle: "Just a first name. Kea uses it to greet you.")
            TextField("", text: $name, prompt: Text("First name").foregroundStyle(KeaBrand.welcomeMuted.opacity(0.7)))
                .font(.kea(.title3)).foregroundStyle(KeaBrand.ice)
                .textContentType(.givenName).textInputAutocapitalization(.words).autocorrectionDisabled()
                .submitLabel(.continue).onSubmit(save).focused($focused)
                .padding(.horizontal, 18).frame(height: 58)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(focused ? AnalystStyle.ice.opacity(0.7) : Color.white.opacity(0.12), lineWidth: 1))
        } footer: {
            OnboardingPrimaryButton(title: "Continue", enabled: !trimmed.isEmpty, action: save)
        }
        .onAppear {
            name = account.profile.firstName ?? ""
            focused = true
        }
    }

    private var trimmed: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)) }

    private func save() {
        guard !trimmed.isEmpty else { return }
        account.profile.firstName = trimmed
        account.answer(["given"])
    }
}

// MARK: - Make it yours

private struct OnboardingCompaniesStep: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var analyst: AnalystDeskStore
    private var following = CompanyFollowing()

    var body: some View {
        let inviter = account.referralPreview
        StepScaffold {
            StepHeading(title: inviter?.inviterFirstName != nil ? "Start your watchlist" : "Follow a few companies",
                        subtitle: "Kea watches these for new filings and puts its calls on them first. You can link a brokerage later from Portfolio.")
            if let inviter, let name = inviter.inviterFirstName, !inviter.tickers.isEmpty {
                Button { account.startWithInviterWatchlist.toggle() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: account.startWithInviterWatchlist ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22)).foregroundStyle(account.startWithInviterWatchlist ? AnalystStyle.ice : Color.white.opacity(0.3))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Start with \(name)'s watchlist").font(.kea(.headline)).foregroundStyle(KeaBrand.ice)
                            Text(inviter.tickers.joined(separator: " · ")).font(.mono(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(account.startWithInviterWatchlist ? AnalystStyle.ice.opacity(0.8) : Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
            }
            Text(suggestionTitle).font(.mono(.caption, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted)
            FlowLayout(spacing: 10) {
                ForEach(suggestions, id: \.ticker) { item in
                    let selected = account.chosenCompanies.keys.contains(item.ticker)
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                            if selected { account.chosenCompanies.removeValue(forKey: item.ticker) }
                            else { account.chosenCompanies.updateValue(item.cik, forKey: item.ticker) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.ticker).font(.mono(.subheadline, weight: .semibold))
                                Text(item.name).font(.kea(.caption)).lineLimit(1)
                                    .foregroundStyle(selected ? KeaBrand.ink.opacity(0.7) : KeaBrand.welcomeMuted)
                            }
                            if let label = item.label {
                                Circle().fill(KeaSignal.rating(label)).frame(width: 7, height: 7)
                                    .accessibilityLabel("Kea rates it \(label)")
                            }
                        }
                        .foregroundStyle(selected ? KeaBrand.ink : KeaBrand.ice)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(selected ? AnalystStyle.ice : Color.white.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .sensoryFeedback(.selection, trigger: selected)
                }
            }
        } footer: {
            let count = account.chosenCompanies.count + (account.startWithInviterWatchlist ? (inviter?.tickers.count ?? 0) : 0)
            OnboardingPrimaryButton(title: count == 0 ? "Skip for now" : "Follow \(count) \(count == 1 ? "company" : "companies")") {
                for company in following.directory where account.chosenCompanies.keys.contains(company.symbol) && !following.isFollowing(company) {
                    following.toggle(company)
                }
                KeaAnalytics.shared.track(count == 0 ? "onboarding_step_skipped" : "onboarding_step_completed",
                                          ["step": "make_it_yours", "answer": .string(account.chosenCompanies.keys.sorted().joined(separator: ","))])
                account.next()
            }
        }
        .task { await analyst.loadIfNeeded() }
    }

    private var suggestionTitle: String {
        account.profile.goals.contains("understand_holdings") ? "COMPANIES PEOPLE OFTEN OWN" : "KEA HAS CALLS ON THESE"
    }

    private struct Suggestion { let ticker: String; let name: String; let cik: String?; let label: String? }

    /// Companies Kea already has calls on come first (best value first), then the rest of the directory.
    private var suggestions: [Suggestion] {
        var seen = Set<String>()
        var list: [Suggestion] = []
        for call in analyst.calls where seen.insert(call.ticker).inserted {
            list.append(Suggestion(ticker: call.ticker, name: call.company, cik: call.cik, label: call.label))
        }
        for company in following.directory where seen.insert(company.symbol).inserted {
            list.append(Suggestion(ticker: company.symbol, name: company.displayName, cik: company.cik, label: nil))
        }
        return Array(list.prefix(14))
    }
}

// MARK: - First win

private struct OnboardingFirstWin: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var analyst: AnalystDeskStore

    var body: some View {
        StepScaffold {
            VStack(alignment: .leading, spacing: 22) {
                KeaBirdAvatar(size: 84, mood: .celebrating).padding(.top, 16)
                StepHeading(title: greeting, subtitle: lead)
                ForEach(picks) { call in
                    AnalystInlineCall(call: call).environment(\.colorScheme, .dark)
                }
                if picks.isEmpty {
                    Text("Ask me about any company and I'll read its latest filings, earnings call and news, then give you a call with every reason shown.")
                        .font(.kea(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted)
                }
            }
        } footer: {
            OnboardingPrimaryButton(title: "Meet Kea") { account.next() }
        }
        .task { await analyst.loadIfNeeded() }
        .onAppear { KeaAnalytics.shared.track("first_win_viewed", ["calls_shown": .number(Double(picks.count))]) }
    }

    private var greeting: String {
        if let name = account.profile.firstName { return "Hi \(name). I'm Kea." }
        return "Hi. I'm Kea."
    }

    /// The first line follows what the user said they want; the calls are the same for everyone.
    private var lead: String {
        let goals = account.profile.goals
        if goals.contains("buy_sell_timing") { return "You want to know when to buy or sell, so here's where your companies stand against my price levels." }
        if goals.contains("understand_holdings") { return "You want to understand what you own. Here's how I read the companies you picked." }
        if goals.contains("learn_analysis") { return "You want to learn how a call is built. Open any of these and tap How this call was built." }
        return "Here are the calls I'd start with today."
    }

    private var picks: [AnalystDesk.Company] {
        let chosen = Set(account.chosenCompanies.keys).union(account.startWithInviterWatchlist ? Set(account.referralPreview?.tickers ?? []) : [])
        let mine = analyst.calls.filter { chosen.contains($0.ticker) }
        return Array((mine.isEmpty ? analyst.calls : mine).prefix(2))
    }
}

// MARK: - Notifications

private struct OnboardingNotificationsStep: View {
    @EnvironmentObject private var account: AccountStore

    var body: some View {
        StepScaffold {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "bell.badge").font(.system(size: 40, weight: .light)).foregroundStyle(AnalystStyle.ice).padding(.top, 24)
                StepHeading(title: "Want a heads-up when a call changes?",
                            subtitle: "Kea tells you when a company you follow files results, or when one of its calls moves. Nothing else.")
            }
        } footer: {
            OnboardingPrimaryButton(title: "Turn on notifications") {
                Task {
                    let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
                    KeaAnalytics.shared.track("notifications_prompt_answered", ["granted": .bool(granted)])
                    account.next()
                }
            }
            Button("Not now") {
                KeaAnalytics.shared.track("notifications_prompt_answered", ["granted": false, "deferred": true])
                account.next()
            }
            .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaBrand.welcomeMuted).frame(minHeight: 44)
        }
    }
}
