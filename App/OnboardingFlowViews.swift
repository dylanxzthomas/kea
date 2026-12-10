//
//  OnboardingFlowViews.swift
//  Kea
//
//  The account funnel shown by `KeaAccountRoot` while the user is signed out or mid-onboarding.
//  `AccountGateView` renders whichever step `AccountStore` is on (welcome or referral welcome, email
//  and code sign-in, profile questions, name, company picks, first-win calls, notification ask) over
//  the `KeaAurora` field. All state and analytics go through AccountStore; the first-win step reads
//  calls from AnalystDeskStore. Also holds shared onboarding chrome (top bar, scaffold, buttons).
//  Design: docs/design/accounts-analytics-growth.md
//  Design: docs/ui/onboarding.md
//

import SwiftUI
import AuthenticationServices
import CryptoKit
import UserNotifications

/// The first-time experience for accounts: default and referral funnels, one step per screen on the
/// brand field, with a spring between steps. Every step reports to KeaAnalytics through AccountStore.
struct AccountGateView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var brand
    /// 0 is the launch screen (near-black, the bird centred); 1 is the full living field.
    @State private var ignition: Double = 0
    @State private var introDone = false

    var body: some View {
        // The field is a background, so its size never drives the layout, and the funnel is
        // pinned to the visible area (keyboard included) so no step can push it wider.
        GeometryReader { geo in
            VStack(spacing: 0) {
                OnboardingTopBar().opacity(introDone ? 1 : 0)
                ZStack {
                    if introDone {
                        stepView(account.step)
                            .id(account.step)
                            .transition(reduceMotion ? .opacity : (account.stepDirection > 0 ? .keaRise : .keaFall))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .overlay {
            // The launch screen's bird, in the same place, until it glides into the welcome.
            if !introDone {
                GeometryReader { full in
                    KeaBirdGlyph(size: 112)
                        .matchedGeometryEffect(id: "kea.bird", in: brand)
                        .position(x: full.size.width / 2, y: full.size.height / 2)
                }
                .ignoresSafeArea()
            }
        }
        .background { KeaAurora(mood: mood(for: account.step), ignition: ignition) }
        .environment(\.keaBrandNamespace, brand)
        .animation(reduceMotion ? nil : .spring(response: 0.62, dampingFraction: 0.88), value: account.step)
        .environment(\.colorScheme, .dark)
        .onAppear {
            account.beginIfNeeded()
            startIntro()
        }
    }

    /// Launch screen → living field: the light swirls in from black, then the bird lifts into place.
    private func startIntro() {
        guard !introDone else { return }
        let opensOnWelcome = account.step == .welcome || account.step == .referralWelcome
        if reduceMotion || !opensOnWelcome {
            ignition = 1
            introDone = true
            return
        }
        withAnimation(.easeOut(duration: 1.1)) { ignition = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.84)) { introDone = true }
        }
    }

    private func mood(for step: AccountStore.Step) -> KeaAuroraMood {
        guard introDone || ignition > 0 else { return .launch }
        switch step {
        case .welcome, .referralWelcome: return .welcome
        case .experience, .goals, .horizon, .drawdown, .firstName: return .question
        case .makeItYours: return .picks
        case .firstWin: return .win
        case .email, .code: return .account
        case .notifications: return .alerts
        }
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

/// One answer on a question step. `key` is what AccountStore stores and syncs; `title`/`detail` are display only.
struct OnboardingOption: Identifiable, Hashable {
    let key: String
    let title: String
    let detail: String?
    var id: String { key }
}

/// The fixed answer sets for the profile questions (experience, goals, horizon, drawdown reaction).
enum OnboardingOptions {
    static let experience = [
        OnboardingOption(key: "just_starting", title: "Just starting", detail: "New to picking stocks"),
        OnboardingOption(key: "few_years", title: "A few years", detail: "I've bought and held a handful"),
        OnboardingOption(key: "seasoned", title: "Seasoned", detail: "I read filings and run my own numbers"),
    ]
    static let goals = [
        OnboardingOption(key: "find_stocks", title: "Find good stocks", detail: "Calls on companies worth a look"),
        OnboardingOption(key: "understand_holdings", title: "Understand what I own", detail: "What drives the companies I hold"),
        OnboardingOption(key: "buy_sell_timing", title: "Know when to buy or sell", detail: "Prices worth acting on, and why"),
        OnboardingOption(key: "learn_analysis", title: "Learn how to analyze", detail: "See how a call is built"),
    ]
    static let horizon = [
        OnboardingOption(key: "months", title: "Months", detail: nil),
        OnboardingOption(key: "few_years", title: "A few years", detail: nil),
        OnboardingOption(key: "five_plus", title: "5+ years", detail: nil),
    ]
    static let drawdown = [
        OnboardingOption(key: "sell", title: "Sell", detail: "Cut it before it falls further"),
        OnboardingOption(key: "wait", title: "Wait and see", detail: "Find out what happened first"),
        OnboardingOption(key: "buy_more", title: "Buy more", detail: "If the reasons still hold, it's cheaper"),
    ]
}

// MARK: - Chrome

/// Kea's bird as a bare glyph with a soft cyan halo, floating a few points on a slow breath.
struct KeaBirdGlyph: View {
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            KeaBirdShape()
                .fill(LinearGradient(colors: [Color.white, KeaRGB.ice.color], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .shadow(color: KeaRGB.cyan.color.opacity(0.55), radius: size * 0.18)
                .offset(y: CGFloat(sin(t * 2 * .pi / 4.2)) * size * 0.03)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct KeaBrandNamespaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var keaBrandNamespace: Namespace.ID? {
        get { self[KeaBrandNamespaceKey.self] }
        set { self[KeaBrandNamespaceKey.self] = newValue }
    }
}

/// Progress and back control above every step after the welcome.
private struct OnboardingTopBar: View {
    @EnvironmentObject private var account: AccountStore

    var body: some View {
        let step = account.step
        let showsChrome = step != .welcome && step != .referralWelcome && step != .firstWin
        HStack(spacing: 14) {
            Button { account.back() } label: {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 40).keaGlass(cornerRadius: 20)
            }
            .buttonStyle(.plain)
            .opacity(showsChrome && canGoBack ? 1 : 0)
            .disabled(!(showsChrome && canGoBack))
            .accessibilityLabel("Back")
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule().fill(LinearGradient(colors: [KeaRGB.cyan.color, Color.white], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, geo.size.width * account.progress))
                        .shadow(color: KeaRGB.cyan.color.opacity(0.8), radius: 6)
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

/// Layout shared by every step: scrolling content above a pinned footer (usually the primary button).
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
        .shadow(color: KeaRGB.cyan.color.opacity(enabled ? 0.45 : 0), radius: 18, y: 4)
        .disabled(!enabled || busy)
        .opacity(enabled ? 1 : 0.45)
        .animation(.easeOut(duration: 0.25), value: enabled)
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

/// The default first screen, with an optional invite-code field for users who arrived without a link.
private struct OnboardingWelcome: View {
    @EnvironmentObject private var account: AccountStore
    @State private var showsInvite = false
    @State private var inviteCode = ""
    @FocusState private var inviteFocused: Bool

    var body: some View {
        StepScaffold {
            VStack(alignment: .leading, spacing: 26) {
                welcomeBird
                VStack(alignment: .leading, spacing: 14) {
                    Text("KEA").font(.kea(.caption, weight: .semibold)).tracking(4).foregroundStyle(KeaRGB.cyan.color)
                    Text("Your own\nanalyst.").font(.display(size: 54, weight: .light)).foregroundStyle(KeaBrand.ice)
                        .lineSpacing(-4)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text("Kea reads the filings, earnings calls and news, then tells you which stocks it would buy, which it would avoid, and exactly why.")
                        .font(.kea(.body)).foregroundStyle(KeaBrand.welcomeMuted).fixedSize(horizontal: false, vertical: true)
                }
                .keaEntrance(1)
                OnboardingLiveCall(caption: "ONE OF KEA'S CALLS TODAY").keaEntrance(3)
                Text("Read-only. Kea never trades for you.")
                    .font(.kea(.footnote)).foregroundStyle(KeaBrand.welcomeMuted).keaEntrance(4)
            }
        } footer: {
            OnboardingError()
            if showsInvite {
                HStack(spacing: 10) {
                    TextField("", text: $inviteCode, prompt: Text("Invite code").foregroundStyle(KeaBrand.welcomeMuted))
                        .font(.mono(.body, weight: .medium)).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($inviteFocused).submitLabel(.go).onSubmit(apply)
                        .padding(.horizontal, 16).frame(height: 50)
                        .keaGlass(cornerRadius: 14)
                    Button("Use", action: apply).font(.kea(.body, weight: .semibold)).foregroundStyle(AnalystStyle.ice)
                        .disabled(account.busy || inviteCode.count < 4)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            OnboardingPrimaryButton(title: "See today's calls") { account.next() }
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

    @Environment(\.keaBrandNamespace) private var brand
    @ViewBuilder private var welcomeBird: some View {
        if let brand { KeaBirdGlyph(size: 64).matchedGeometryEffect(id: "kea.bird", in: brand).padding(.top, 8) }
        else { KeaBirdGlyph(size: 64).padding(.top, 8) }
    }
}

/// The first screen for invited users: the inviter's initial and the tickers from their watchlist preview.
private struct OnboardingReferralWelcome: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var analyst: AnalystDeskStore

    var body: some View {
        let inviter = account.referralPreview?.inviterFirstName ?? "A friend"
        let tickers = account.referralPreview?.tickers ?? []
        StepScaffold {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: -12) {
                    KeaBirdGlyph(size: 64)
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
                                    .keaGlass(cornerRadius: 18)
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

/// The product on the first screen: the strongest call Kea has published, as Kea would show it.
/// While the desk loads it holds its shape (no empty moment); offline, it says what Kea does instead.
private struct OnboardingLiveCall: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(caption).font(.kea(.caption, weight: .semibold)).tracking(0.8).foregroundStyle(KeaBrand.welcomeMuted)
            if let call = featured {
                OnboardingCallCard(call: call).transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else if case .unavailable = analyst.deskState {
                Text("Kea's calls load when you're online. Each one comes with the price it would buy at, and why.")
                    .font(.kea(.subheadline)).foregroundStyle(KeaBrand.ice)
            } else {
                OnboardingCallPlaceholder()
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: featured?.ticker)
        .task { await analyst.loadIfNeeded() }
    }

    /// The highest-conviction buy, else the first call on the desk.
    private var featured: AnalystDesk.Company? {
        let calls = analyst.calls
        return calls.first { $0.label == "Strong Buy" } ?? calls.first { $0.label == "Buy" } ?? calls.first
    }
}

/// One call, large: who, the call in its signal color, the line of reasoning, and the price levels.
struct OnboardingCallCard: View {
    let call: AnalystDesk.Company

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(call.company).font(.kea(.headline)).foregroundStyle(KeaBrand.ice).lineLimit(1)
                Text(call.ticker).font(.kea(.subheadline, weight: .medium)).foregroundStyle(KeaBrand.welcomeMuted)
                Spacer(minLength: 8)
                Text(call.label).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(KeaSignal.rating(call.label))
            }
            if let line = call.summary ?? call.business {
                Text(line).font(.kea(.subheadline)).foregroundStyle(KeaBrand.ice.opacity(0.86))
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 18) {
                if let implied = call.impliedAnnualReturn {
                    figure(AnalystMemoFormat.percent(implied, decimals: 1), "a year at today's price")
                }
                if let buy = call.buyBelow {
                    figure(Self.price(buy), "buys below")
                }
            }
        }
        .padding(18)
        .keaGlass(cornerRadius: 24)
        .accessibilityElement(children: .combine)
    }

    /// Whole dollars from $100 up; cents below, so a $3.40 level never reads as "$3".
    static func price(_ value: Double) -> String {
        "$" + String(format: value >= 100 ? "%.0f" : "%.2f", value)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.kea(.title3, weight: .semibold)).monospacedDigit().foregroundStyle(KeaBrand.ice)
            Text(label).font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted)
        }
    }
}

/// The card's shape while the desk loads, breathing softly.
private struct OnboardingCallPlaceholder: View {
    @State private var dim = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().frame(width: 180, height: 14)
            Capsule().frame(height: 10)
            Capsule().frame(width: 220, height: 10)
            HStack(spacing: 18) { Capsule().frame(width: 70, height: 20); Capsule().frame(width: 60, height: 20) }
        }
        .foregroundStyle(Color.white.opacity(dim ? 0.08 : 0.18))
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .keaGlass(cornerRadius: 24)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true } }
        .accessibilityLabel("Loading Kea's calls")
    }
}

/// The selection mark on answer rows: a ring that fills, with a drawn check. Circle for one answer, rounded square for many.
struct KeaSelectMark: View {
    let selected: Bool
    var square = false

    var body: some View {
        ZStack {
            shape.strokeBorder(selected ? Color.clear : Color.white.opacity(0.28), lineWidth: 1.5)
            shape.fill(AnalystStyle.ice).scaleEffect(selected ? 1 : 0.4).opacity(selected ? 1 : 0)
            KeaCheck().trim(from: 0, to: selected ? 1 : 0)
                .stroke(KeaBrand.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .frame(width: 10, height: 8)
        }
        .frame(width: 22, height: 22)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
        .accessibilityHidden(true)
    }

    private var shape: AnyInsettableShape { square ? AnyInsettableShape(RoundedRectangle(cornerRadius: 6, style: .continuous)) : AnyInsettableShape(Circle()) }
}

private struct KeaCheck: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.width * 0.38, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

/// Type-erased insettable shape, so the mark can switch between circle and square.
struct AnyInsettableShape: InsettableShape {
    private let base: (CGRect) -> Path
    private let inset: (CGFloat) -> AnyInsettableShape
    init<S: InsettableShape>(_ shape: S) {
        base = { shape.path(in: $0) }
        inset = { AnyInsettableShape(shape.inset(by: $0)) }
    }
    func path(in rect: CGRect) -> Path { base(rect) }
    func inset(by amount: CGFloat) -> AnyInsettableShape { inset(amount) }
}

/// Rows press in slightly and spring back, like the rest of Cosmos.
struct OnboardingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension View {
    /// Content rises into place in order on each step: 60 ms apart, nothing when Reduce Motion is on.
    func keaEntrance(_ order: Int) -> some View { modifier(KeaEntrance(order: order)) }
}

private struct KeaEntrance: ViewModifier {
    let order: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .onAppear {
                guard !shown else { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86).delay(0.08 + Double(order) * 0.06)) { shown = true }
            }
    }
}

// MARK: - Account

/// Email entry (and Sign in with Apple when KeaConfig enables it). Copy changes with the funnel variant.
private struct OnboardingEmailStep: View {
    @EnvironmentObject private var account: AccountStore
    @FocusState private var focused: Bool
    @State private var nonce = ""

    var body: some View {
        StepScaffold {
            StepHeading(title: account.variant == .accountFirst ? "Create your account" : "Save your watchlist",
                        subtitle: account.variant == .accountFirst
                            ? "No password. We'll email you a 6-digit code."
                            : "Free. Your account opens Kea's full memos and lets you ask Kea anything. No password: we'll email you a code.")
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
                .keaGlass(cornerRadius: 18, lit: focused)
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

/// Six-digit email code entry with a once-a-second clock for the expiry/resend countdown.
private struct OnboardingCodeStep: View {
    @EnvironmentObject private var account: AccountStore
    @State private var code = ""
    @FocusState private var focused: Bool
    @State private var now = Date.now
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        StepScaffold {
            StepHeading(title: "Check your email", subtitle: "Type the 6-digit code we sent to \(account.email). It expires in 10 minutes.")
            ZStack {
                // One hidden field drives six boxes, so paste and one-time-code autofill work.
                TextField("", text: $code)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .foregroundStyle(.clear).tint(.clear)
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
                            .keaGlass(cornerRadius: 16, lit: index == characters.count && focused)
                            .scaleEffect(filled ? 1 : 0.96)
                            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: filled)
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

/// A single- or multi-select profile question built from `OnboardingOptions`.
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
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    let selected = picked.contains(option.key)
                    Button { toggle(option.key) } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title).font(.kea(.headline)).foregroundStyle(KeaBrand.ice)
                                if let detail = option.detail { Text(detail).font(.kea(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted) }
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            KeaSelectMark(selected: selected, square: multiple)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 17)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .keaGlass(cornerRadius: 20, lit: selected)
                    }
                    .buttonStyle(OnboardingPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .sensoryFeedback(.selection, trigger: selected)
                    .keaEntrance(index + 1)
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

/// Optional first name Kea uses in greetings.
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
                .keaGlass(cornerRadius: 18, lit: focused)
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

/// Company picks that seed the watchlist; invited users can start from the inviter's tickers instead.
private struct OnboardingCompaniesStep: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var analyst: AnalystDeskStore
    private var following = CompanyFollowing()

    var body: some View {
        let inviter = account.referralPreview
        StepScaffold {
            StepHeading(title: inviter?.inviterFirstName != nil ? "Start your watchlist" : "Pick a few companies",
                        subtitle: "Kea watches these for new filings and shows you its calls on them first.")
            if let inviter, let name = inviter.inviterFirstName, !inviter.tickers.isEmpty {
                Button { account.startWithInviterWatchlist.toggle() } label: {
                    HStack(spacing: 14) {
                        KeaSelectMark(selected: account.startWithInviterWatchlist)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Start with \(name)'s watchlist").font(.kea(.headline)).foregroundStyle(KeaBrand.ice)
                            Text(inviter.tickers.joined(separator: " · ")).font(.mono(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .keaGlass(cornerRadius: 20, lit: account.startWithInviterWatchlist)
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
                                Text(label).font(.kea(.caption2, weight: .semibold))
                                    .foregroundStyle(selected ? KeaBrand.ink.opacity(0.75) : KeaSignal.rating(label))
                                    .accessibilityLabel("Kea rates it \(label)")
                            }
                        }
                        .foregroundStyle(selected ? KeaBrand.ink : KeaBrand.ice)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background { if selected { Capsule().fill(KeaBrand.ice) } }
                        .keaGlass(cornerRadius: 24, lit: selected)
                        .scaleEffect(selected ? 1.04 : 1)
                    }
                    .buttonStyle(OnboardingPressStyle())
                    .sensoryFeedback(.selection, trigger: selected)
                }
            }
            .keaEntrance(1)
        } footer: {
            let count = account.chosenCompanies.count + (account.startWithInviterWatchlist ? (inviter?.tickers.count ?? 0) : 0)
            OnboardingPrimaryButton(title: count == 0 ? "Show me Kea's calls" : "See Kea's calls on \(count == 1 ? "it" : "these \(count)")") {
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

/// The payoff screen: up to two analyst calls (see `cards`) with a greeting tuned to the stated goal.
/// Tracks `first_win_viewed` with how many calls were shown.
private struct OnboardingFirstWin: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var analyst: AnalystDeskStore

    var body: some View {
        StepScaffold {
            VStack(alignment: .leading, spacing: 22) {
                KeaBirdGlyph(size: 56).keaEntrance(0)
                StepHeading(title: greeting, subtitle: lead).keaEntrance(1)
                let shown = cards
                ForEach(Array(shown.mine.enumerated()), id: \.element.id) { index, call in
                    OnboardingCallCard(call: call).keaEntrance(index + 2)
                }
                if !shown.extra.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        if !shown.mine.isEmpty {
                            Text("ALSO ON MY DESK").font(.kea(.caption, weight: .semibold)).tracking(1)
                                .foregroundStyle(KeaBrand.welcomeMuted)
                        }
                        ForEach(shown.extra) { call in OnboardingCallCard(call: call) }
                    }
                    .keaEntrance(shown.mine.count + 2)
                }
                if shown.mine.isEmpty && shown.extra.isEmpty {
                    Text("Ask me about any company and I'll read its latest filings, earnings call and news, then give you a call with every reason shown.")
                        .font(.kea(.subheadline)).foregroundStyle(KeaBrand.welcomeMuted)
                }
            }
        } footer: {
            OnboardingPrimaryButton(title: account.session == nil ? "Save my watchlist" : "Meet Kea") { account.next() }
            if account.session == nil {
                Text("Free account. Opens every memo and lets you ask Kea anything.")
                    .font(.kea(.caption)).foregroundStyle(KeaBrand.ice.opacity(0.9)).frame(maxWidth: .infinity)
            }
        }
        .task { await analyst.loadIfNeeded() }
        .onAppear {
            let shown = cards
            KeaAnalytics.shared.track("first_win_viewed", ["calls_shown": .number(Double(shown.mine.count + shown.extra.count)),
                                                           "picked_shown": .number(Double(shown.mine.count))])
        }
    }

    private var greeting: String {
        if let name = account.profile.firstName { return "Hi \(name). I'm Kea." }
        return cards.mine.count > 1 ? "Here's where I stand." : "Hi. I'm Kea."
    }

    /// The first line follows what the user said they want; the calls are the same for everyone.
    private var lead: String {
        let goals = account.profile.goals
        if goals.contains("buy_sell_timing") { return "You want to know when to buy or sell, so here's where your companies stand against my price levels." }
        if goals.contains("understand_holdings") { return "You want to understand what you own. Here's how I read the companies you picked." }
        if goals.contains("learn_analysis") { return "You want to learn how a call is built. Open any of these and tap How this call was built." }
        return "Here are the calls I'd start with today."
    }

    /// Two cards: the user's own picks first; if they picked fewer than two, a call they didn't pick fills in,
    /// from the other side of the desk (an avoid beside a buy, a buy beside a hold or avoid), so the first
    /// screen shows Kea's range rather than one card and empty space.
    private var cards: (mine: [AnalystDesk.Company], extra: [AnalystDesk.Company]) {
        let chosen = Set(account.chosenCompanies.keys).union(account.startWithInviterWatchlist ? Set(account.referralPreview?.tickers ?? []) : [])
        let calls = analyst.calls
        let mine = Array(calls.filter { chosen.contains($0.ticker) }.prefix(2))
        guard mine.count < 2, let anchor = mine.first ?? calls.first else { return (mine, []) }
        let others = calls.filter { call in call.ticker != anchor.ticker && !mine.contains { $0.ticker == call.ticker } }
        let leansBuy = anchor.label.hasSuffix("Buy")
        let contrast = others.first { leansBuy ? $0.label.hasSuffix("Avoid") : $0.label.hasSuffix("Buy") }
        let fill = (contrast.map { [$0] } ?? []) + others.filter { $0.ticker != contrast?.ticker }
        let extra = mine.isEmpty ? [anchor] + fill.prefix(1) : Array(fill.prefix(2 - mine.count))
        return (mine, Array(extra))
    }
}

// MARK: - Notifications

/// What a Kea alert looks like, using one of the user's own companies. Labeled as an example.
private struct OnboardingNotificationPreview: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var analyst: AnalystDeskStore

    var body: some View {
        let call = analyst.calls.first { account.chosenCompanies.keys.contains($0.ticker) } ?? analyst.calls.first
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                KeaBirdAvatar(size: 38, mood: .idle)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Kea").font(.kea(.subheadline, weight: .semibold))
                        Spacer()
                        Text("now").font(.kea(.caption)).foregroundStyle(KeaBrand.welcomeMuted)
                    }
                    Text(call.map { "\($0.company) just filed its quarterly results. I read them: my \($0.label) call holds, and here's what changed." }
                         ?? "A company you follow just filed its quarterly results. I read them: here's what changed and whether my call moved.")
                        .font(.kea(.subheadline)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(KeaBrand.ice)
            .padding(14)
            .keaGlass(cornerRadius: 24)
            Text("EXAMPLE").font(.kea(.caption2, weight: .semibold)).tracking(0.8).foregroundStyle(KeaBrand.welcomeMuted)
                .padding(.leading, 6)
        }
    }
}

/// Asks for notification permission after a preview of what an alert looks like.
private struct OnboardingNotificationsStep: View {
    @EnvironmentObject private var account: AccountStore

    var body: some View {
        StepScaffold {
            VStack(alignment: .leading, spacing: 22) {
                StepHeading(title: "Want a heads-up when a call changes?",
                            subtitle: "Kea tells you when a company you follow files results, or when one of its calls moves. Nothing else.")
                    .padding(.top, 24).keaEntrance(0)
                OnboardingNotificationPreview().keaEntrance(1)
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
