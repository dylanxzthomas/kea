//
//  KeaApp.swift
//  Kea
//
//  The app entry point and navigation shell. `KeaApp` creates the long-lived stores (ResearchStore,
//  OwnerResearchStore, AnalystDeskStore, AccountStore, price/filing alert stores), injects them into
//  the environment, picks the analyst transport (owner server, sample desk or Supabase cloud), and
//  schedules filing-alert checks in the foreground and as a BGAppRefreshTask. It also defines `Route`,
//  `AppTab`, `AppRouter` (one NavigationStack path per tab, persisted in SceneStorage) and the root views.
//  Design: docs/design/ios-app.md
//  Design: docs/ui/navigation.md
//

import SwiftUI
import UserNotifications
import BackgroundTasks

// MARK: - App entry point

/// The `@main` scene. Owns every app-lifetime store and wires their cross-store reactions
/// (session changes reset alert checks, analyst transport follows connection and mode).
@main
struct KeaApp: App {
    @UIApplicationDelegateAdaptor(ReportingNotificationDelegate.self) private var reportingNotifications
    @StateObject private var store = ResearchStore()
    @StateObject private var ownerStore = OwnerResearchStore(connectionVault: .device)
    @StateObject private var router = AppRouter()
    @StateObject private var analystStore = AnalystDeskStore()
    @StateObject private var account: AccountStore
    @StateObject private var priceAlertChecks = PriceAlertChecks()
    @StateObject private var linkedFilingStore = LinkedHoldingsFilingStore()
    @ObservedObject private var filingAlerts = FilingAlertStore.shared
    @AppStorage("appearance") private var appearance = AppAppearance.dark.rawValue
    @Environment(\.scenePhase) private var scenePhase
    private static let filingRefreshID = "com.dylanszeto.kea.filing-refresh"

    init() {
        KeaSession.markFirstFrame("app_init")
        KeaChrome.applyTypography()
        #if DEBUG
        _account = StateObject(wrappedValue: AccountStore.debugStore() ?? AccountStore())
        #else
        _account = StateObject(wrappedValue: AccountStore())
        #endif
    }

    var body: some Scene {
        WindowGroup {
            KeaAccountRoot()
                // Inside the owner store's environment, which the modifiers below provide.
                .ownerMarketSource()
                .environmentObject(store)
                .environmentObject(ownerStore)
                .environmentObject(router)
                .environmentObject(analystStore)
                .environmentObject(account)
                // Invite links: kea://invite/CODE, or the https invite page once a domain is set.
                .onOpenURL { account.handle(url: $0) }
                // Shake anywhere, or Settings › Report a problem.
                .keaFeedbackReporter()
                .task {
                    KeaAnalyticsSetup.configure()
                    connectAccountHooks()
                    KeaActivation.afterFirstActivation = { Task { await KeaReferralActivation.record() } }
                    KeaSession.analyticsReady = true
                    if scenePhase == .active { KeaSession.didBecomeActive() }
                }
                .onChange(of: account.session) { previous, session in
                    connectAccountHooks()
                    // Signing in opens memos, news and chat on the cloud analyst.
                    if (previous == nil) != (session == nil) { adoptAnalyst() }
                }
                // Friends (signed-in members) reach Kea's public route with their own sign-in.
                .task(id: account.session?.accessToken) { await keepMemberConnected() }
                .environmentObject(priceAlertChecks)
                .environmentObject(linkedFilingStore)
                .environmentObject(reportingNotifications)
                .tint(Palette.accent)
                // Text without its own font reads in Geist rather than the system face.
                .font(.kea(.body))
                .preferredColorScheme(AppAppearance(rawValue: appearance)?.colorScheme)
                .task {
                    observeFilingReads()
                    observeMarketReads()
                    store.bootstrap()
                }
                .onChange(of: ownerStore.sessionID) { _, session in
                    priceAlertChecks.reset()
                    linkedFilingStore.reset(for: session)
                    adoptAnalyst()
                }
                .onChange(of: ownerStore.isConnected) { _, _ in adoptAnalyst() }
                .onChange(of: store.mode) { _, _ in adoptAnalyst() }
                .onAppear { adoptAnalyst() }
                .onReceive(ownerStore.brokeragePortfolioUpdates) { result in
                    guard ownerStore.isConnected, result.session == ownerStore.sessionID else { return }
                    linkedFilingStore.accept(result.receipt, session: result.session, directory: ownerStore.companies)
                }
                .onReceive(ownerStore.$recentBrokeragePortfolio) { receipt in
                    if receipt == nil { linkedFilingStore.discard(in: ownerStore.sessionID) }
                }
                .onChange(of: store.mode) { _, _ in priceAlertChecks.reset() }
                .task(id: filingAlertReadKey) {
                    guard let key = filingAlertReadKey else { return }
                    observeFilingReads()
                    await checkFilingsInForeground(key)
                }
                .task(id: recordedBalanceReadSession) {
                    guard recordedBalanceReadSession != nil else { return }
                    await ownerStore.refreshRecordedBrokerageBalances()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { KeaSession.didBecomeActive() }
            if phase == .background { KeaSession.didEnterBackground() }
            if phase != .active { store.flush() }
            else { ownerStore.refreshAccess() }
            if phase == .background { Task { await scheduleFilingRefresh() } }
        }
        .onChange(of: filingRefreshEnabled) { _, enabled in
            if !enabled { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.filingRefreshID) }
        }
        .backgroundTask(.appRefresh(Self.filingRefreshID)) {
            await checkFilingsInBackground()
        }
    }

    /// The analyst follows the connected private server; sample mode gets a labeled sample desk.
    @MainActor private func adoptAnalyst() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-kea.analystFixture") {
            analystStore.adopt(AnalystSampleDesk.transport(live: true), sample: false)
            Task { await analystStore.loadIfNeeded() }
            return
        }
        #endif
        if let transport = ownerStore.analystTransport {
            analystStore.adopt(transport, sample: false)
        } else if store.mode == .demo {
            analystStore.adopt(AnalystSampleDesk.transport(live: false), sample: true)
        } else if let cloud = KeaCloudAnalyst.transport() {
            // Launch: everyone else reads Kea's published calls from Supabase; nobody reaches the Mac.
            analystStore.adopt(cloud, sample: false)
        } else {
            analystStore.adopt(nil, sample: false)
        }
        // Calls appear on company rows and pages too, so the desk loads with the app, not with the tab.
        Task { await analystStore.loadIfNeeded() }
    }

    /// Hands the signed-in account to analytics, the Supabase event mirror, the bug reporter and Settings.
    @MainActor private func connectAccountHooks() {
        let hooks = KeaAccountHooks.shared
        let store = account
        hooks.userID = store.session?.userID
        hooks.email = store.session?.email
        hooks.accessToken = { [weak store] in await store?.validSession()?.accessToken }
        hooks.signOut = { [weak store] in await store?.signOut() }
        hooks.deleteAccount = { [weak store] in try await store?.deleteAccount() }
    }

    /// Connects a signed-in member to the public analyst route and refreshes their token before it
    /// expires. The owner's own private connection always wins on the owner's phone.
    /// Dormant while KeaConfig.plist's AnalystURL is empty (the shipped value): the guard returns at once.
    @MainActor private func keepMemberConnected() async {
        guard let url = KeaConfig.shared.analystURL, let session = account.session else { return }
        if !ownerStore.isMemberConnection {
            await ownerStore.loadRememberedConnection()
            if ownerStore.isConnected || ownerStore.rememberedConnectionOrigin != nil { return }
        }
        try? ownerStore.connectMember(analystURL: url, accessToken: session.accessToken)
        let wait = max(60, session.expiresAt - Date().timeIntervalSince1970 - 120)
        do { try await Task.sleep(for: .seconds(wait)) } catch { return }
        // Refreshing publishes a new session, which restarts this task with the new token.
        _ = await account.validSession()
    }

    // MARK: Filing-alert refresh

    /// Background filing checks only run with alerts on, at least one topic, a connected owner
    /// server, finished onboarding, and not in sample mode.
    private var filingRefreshEnabled: Bool {
        filingAlerts.enabled && !filingAlerts.topics.isEmpty && ownerStore.isConnected
            && store.onboardingComplete && store.mode != .demo
    }

    /// Submits a BGAppRefreshTask no earlier than 30 minutes out. With `keepPending`, an
    /// already-queued request is left alone so repeated backgrounding doesn't push it back.
    @MainActor private func scheduleFilingRefresh(keepPending: Bool = true) async {
        guard filingRefreshEnabled, UIApplication.shared.backgroundRefreshStatus == .available else { return }
        let scheduler = BGTaskScheduler.shared
        if keepPending {
            let pending = await scheduler.pendingTaskRequests()
            if pending.contains(where: { $0.identifier == Self.filingRefreshID }) { return }
        }
        guard !Task.isCancelled, filingRefreshEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.filingRefreshID)
        request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
        if #available(iOS 27, *) { try? await scheduler.submitTaskRequest(request) }
        else { try? scheduler.submit(request) }
        if !filingRefreshEnabled { scheduler.cancel(taskRequestWithIdentifier: Self.filingRefreshID) }
    }

    @MainActor private final class BackgroundCheck {
        var cancelled = false
    }

    /// The BGAppRefreshTask body: re-reads alert permission, re-schedules the next refresh, then reads
    /// the owner's filing watch and listing watch. `isCurrent` drops results if the session, alert
    /// scope or app state changed mid-read, so alerts never post for a stale connection.
    @MainActor private func checkFilingsInBackground() async {
        guard filingRefreshEnabled, UIApplication.shared.applicationState != .active,
              let scope = Self.alertScope(owner: ownerStore, reader: store, foregroundOnly: false) else { return }
        let session = ownerStore.sessionID
        let check = BackgroundCheck()
        let isCurrent: () -> Bool = {
            !check.cancelled && filingRefreshEnabled && ownerStore.sessionID == session
                && UIApplication.shared.applicationState != .active
                && Self.alertScope(owner: ownerStore, reader: store, foregroundOnly: false) == scope
        }
        await withTaskCancellationHandler {
            await filingAlerts.refresh()
            guard !Task.isCancelled, isCurrent(), filingAlerts.authorization == .allowed else { return }
            Task { await scheduleFilingRefresh(keepPending: false) }
            async let monitored = try? ownerStore.readFilingWatch()
            async let listed = try? ownerStore.readListingWatch()
            let (current, wider) = await (monitored, listed)
            guard !Task.isCancelled, isCurrent() else { return }
            if let current { await filingAlerts.observe(current, scope: scope, isCurrent: isCurrent) }
            if let wider { await filingAlerts.observeListed(wider, scope: scope, monthlyWatch: current, isCurrent: isCurrent) }
        } onCancel: {
            Task { @MainActor in check.cancelled = true }
        }
    }

    private struct ForegroundFilingAlertKey: Equatable {
        let session: UUID
        let enablement: UUID
    }

    private var filingAlertReadKey: ForegroundFilingAlertKey? {
        guard filingAlerts.enabled, scenePhase == .active, ownerStore.isConnected,
              store.onboardingComplete, store.mode != .demo else { return nil }
        return .init(session: ownerStore.sessionID, enablement: filingAlerts.enablementVersion)
    }

    /// Foreground poll loop. The owner store returns the delay until the next check (or nil to stop);
    /// the loop ends when the task is cancelled or `filingAlertReadKey` changes.
    @MainActor private func checkFilingsInForeground(_ key: ForegroundFilingAlertKey) async {
        while !Task.isCancelled, filingAlertReadKey == key {
            guard let delay = await ownerStore.refreshForegroundFilingAlerts(session: key.session, enablement: key.enablement) else { return }
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
        }
    }

    private var recordedBalanceReadSession: UUID? {
        guard scenePhase == .active, ownerStore.isConnected, store.onboardingComplete, store.mode != .demo else { return nil }
        return ownerStore.sessionID
    }

    /// Hooks the owner store's filing/listing read callbacks so any read (not just alert checks)
    /// can post filing alerts for the current scope.
    private func observeFilingReads() {
        ownerStore.didReadFilingWatch = { [weak ownerStore, weak store] receipt, session in
            guard let ownerStore, let store, let scope = Self.alertScope(owner: ownerStore, reader: store) else { return }
            Task { @MainActor [weak ownerStore, weak store] in
                await FilingAlertStore.shared.observe(receipt, scope: scope) {
                    guard let ownerStore, let store, ownerStore.sessionID == session else { return false }
                    return Self.alertScope(owner: ownerStore, reader: store) == scope
                }
                // The original monthly exhibit may finish verification after the exact listing check.
                guard let ownerStore, let store, ownerStore.sessionID == session, let listed = ownerStore.listingWatchState,
                      listed.session == session, listed.receipt.results.contains(where: { FilingAlert.isTSMCListing($0.listing) }),
                      !FilingAlert.monthlyEvidence(in: receipt, now: .now).isEmpty else { return }
                await Self.observeListedAlerts(listed.receipt, monthlyWatch: receipt, scope: scope, owner: ownerStore,
                                               reader: store, session: session, revision: listed.revision)
            }
        }
        ownerStore.didReadListingWatch = { [weak ownerStore, weak store] receipt, session, revision in
            guard let ownerStore, let store, let scope = Self.alertScope(owner: ownerStore, reader: store) else { return }
            Task { @MainActor [weak ownerStore, weak store] in
                guard let ownerStore, let store else { return }
                await Self.observeListedAlerts(receipt, monthlyWatch: ownerStore.currentFilingWatch, scope: scope,
                                               owner: ownerStore, reader: store, session: session, revision: revision)
            }
        }
    }

    @MainActor private static func observeListedAlerts(_ receipt: SECListingWatchReceipt, monthlyWatch: OwnerFilingWatch?,
                                                      scope: FilingAlert.Scope, owner: OwnerResearchStore,
                                                      reader: ResearchStore, session: UUID, revision: Int) async {
        await FilingAlertStore.shared.observeListed(receipt, scope: scope, monthlyWatch: monthlyWatch) {
            guard owner.sessionID == session, owner.listingWatchState?.revision == revision,
                  owner.currentListingWatch?.results.map({ "\($0.id)|\($0.followedAt)" })
                    == receipt.results.map({ "\($0.id)|\($0.followedAt)" }) else { return false }
            return alertScope(owner: owner, reader: reader)?.origin == scope.origin
        }
    }

    /// Evaluates saved price-alert rules against each live quote the owner store reads, while the
    /// app is active, onboarded and not in sample mode. Rules come from UserDefaults.
    private func observeMarketReads() {
        ownerStore.didReadMarketQuote = { [weak ownerStore, weak store, weak priceAlertChecks] quote, listing, session in
            guard let ownerStore, let store, let priceAlertChecks, ownerStore.sessionID == session,
                  store.mode != .demo, store.onboardingComplete, UIApplication.shared.applicationState == .active,
                  let data = UserDefaults.standard.data(forKey: StoredPriceAlerts.liveStorageKey),
                  let rules = StoredPriceAlerts.read(data),
                  let observation = PriceAlertCheckResult.fromAppQuote(quote, listing: listing, rules: rules, at: .now)
            else { return }
            let scope = PriceAlertChecks.Scope(session: session, source: ownerStore.canReadMarket ? session.uuidString : nil, sample: false)
            priceAlertChecks.store(observation.result, for: observation.key, in: scope)
        }
    }

    /// Who alerts are for right now: owner origin, connection, sample mode, setup state and the
    /// followed watchlist (UserDefaults). Returns nil while backgrounded when `foregroundOnly`.
    private static func alertScope(owner: OwnerResearchStore, reader: ResearchStore, foregroundOnly: Bool = true) -> FilingAlert.Scope? {
        guard !foregroundOnly || UIApplication.shared.applicationState == .active else { return nil }
        let watchlist = UserDefaults.standard.data(forKey: PrivateWatchlistSelection.storageKey) ?? Data()
        let followed = PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
        return FilingAlert.Scope.make(origin: owner.returnOrigin, connected: owner.isConnected,
                                      sampleMode: reader.mode == .demo, setupComplete: reader.onboardingComplete, followed: followed)
    }
}

// MARK: - Notifications

/// App delegate and notification-center delegate. Turns a tapped reporting-reminder or filing-alert
/// notification into a `Route`, which `ResearchRootView` opens in the Updates stack via `takePendingRoute()`.
/// Foreground banners are shown only for Kea's own reminder and filing identifiers.
@MainActor
final class ReportingNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published private(set) var pendingRoute: Route?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let route = Self.notificationRoute(identifier: request.identifier, userInfo: request.content.userInfo) else { return }
        await MainActor.run {
            KeaSession.pendingSource = "notification"
            KeaAnalytics.shared.track("notification_opened", ["kind": .string(request.content.categoryIdentifier.isEmpty ? "filing" : request.content.categoryIdentifier)])
            pendingRoute = route
        }
    }

    nonisolated static func notificationRoute(identifier: String, userInfo: [AnyHashable: Any]) -> Route? {
        if let event = ReportingReminder.route(from: userInfo),
           identifier == ReportingReminder.identifier(symbol: event.symbol, eventID: event.eventID) {
            return event.snapshot.map(Route.reportingReminder) ?? .reportingEvent(symbol: event.symbol, eventID: event.eventID)
        }
        if let event = FilingAlert.route(from: userInfo), identifier == FilingAlert.identifier(eventID: event.eventID) {
            return .filingUpdate(symbol: event.symbol, eventID: event.eventID)
        }
        if let report = FilingAlert.listedReport(from: userInfo), identifier == FilingAlert.identifier(eventID: report.eventID) {
            return .listedFilingNotice(report)
        }
        return nil
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let identifier = notification.request.identifier
        return identifier.hasPrefix(ReportingReminder.prefix) || identifier.hasPrefix(FilingAlert.prefix) ? [.banner, .list, .sound] : []
    }

    func takePendingRoute() -> Route? {
        defer { pendingRoute = nil }
        return pendingRoute
    }
}

/// The Settings appearance choice, stored under the "appearance" AppStorage key.
enum AppAppearance: String, CaseIterable, Identifiable {
    // Dark is the brand's first impression; light and system remain a choice in Settings.
    case dark, light, system
    var id: String { rawValue }
    var label: String { switch self { case .system: "Match system"; case .light: "Light"; case .dark: "Dark (default)" } }
    var colorScheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

// MARK: - Routing
// Logical routes (docs/WORKFLOWS.md), not registered URL schemes. Codable so each tab's
// stack survives scene restoration; resolution happens against the store at render time.

enum Route: Hashable, Codable {
    case earningsCalendar
    case reportingEvent(symbol: String, eventID: String)
    case reportingReminder(ReportingReminder.Snapshot)
    case filingUpdate(symbol: String, eventID: String, original: FilingAlert.ListedReport? = nil)
    case corporateTransaction(String)
    case listedFilingNotice(FilingAlert.ListedReport)
    case filingNotifications
    case investorDigest
    case priceAlerts(symbol: String?)
    case listingPriceAlerts(SECListing)
    case companyNotebook(symbol: String)
    case notebook
    case reportedStockScreen
    case reportedIndustryScreen(code: String)
    case secListing(SECListing)
    case listingFinancialStatement(SECListing, statement: FinancialHistorySelection.Statement)
    case includedSECListing(SECListing)
    case includedSECComparison(SECListing)
    case includedSECComparisonPair(first: SECListing, second: SECListing)
    case includedSECQuarterlyComparisonPair(first: SECListing, second: SECListing)
    case company(String)
    case companySection(symbol: String, section: HubTab)
    case companyFinancials(symbol: String, selection: FinancialHistorySelection)
    /// Current feed version first, then the saved snapshot.
    case brief(String)
    /// The saved snapshot first — the version the reader kept.
    case savedBrief(String)
    case analystMemo(String)
    case analystCalls
    case characterSheet
    case analystTrace(String)
    case analystLens(String)
}

/// Updates lives inside the Today tab and Saved has no tab of its own; both cases remain so
/// older saved navigation and existing routes keep working.
/// `.saved` is compatibility-only: nothing shows a Saved stack and `show(.saved)` lands on Today.
/// `.updates` is not a tab-bar item; it selects the Updates page inside Today (notification routes open there).
enum AppTab: String, Codable { case portfolio, today, companies, updates, saved, analyst, settings }

/// Lets a screen hosted outside a tab stack (e.g. a side panel) supply its own company navigation path.
private struct LocalCompanyNavigationKey: EnvironmentKey {
    static let defaultValue: Binding<[Route]>? = nil
}

extension EnvironmentValues {
    var localCompanyNavigation: Binding<[Route]>? {
        get { self[LocalCompanyNavigationKey.self] }
        set { self[LocalCompanyNavigationKey.self] = newValue }
    }
}

/// Navigation state: the selected tab, one `[Route]` path per tab, and the Settings/comparison panels.
/// `snapshot`/`restore` round-trip through SceneStorage; older snapshots without portfolio, updates or
/// analyst paths still decode.
@MainActor
final class AppRouter: ObservableObject {
    struct Snapshot: Codable {
        var tab: AppTab
        var today: [Route]
        var companies: [Route]
        var saved: [Route]
        // Scenes saved before Updates have no entry for this navigation stack.
        var updates: [Route]? = nil
        var portfolio: [Route]? = nil
        var analyst: [Route]? = nil
    }

    @Published var tab: AppTab = .portfolio
    @Published var portfolio: [Route] = []
    @Published var today: [Route] = []
    @Published var companies: [Route] = []
    @Published var updates: [Route] = []
    @Published var saved: [Route] = []
    @Published var analyst: [Route] = []
    @Published var settings: [Route] = []
    @Published var showSettings = false
    @Published var showComparison = false
    struct ComparisonStart {
        let ticker: String?
        let period: FinancialHistorySelection.Period
        let openFinancials: (String, FinancialHistorySelection.Period) -> Void
    }
    var comparisonStart: ComparisonStart?

    func presentComparison(ticker: String? = nil, period: FinancialHistorySelection.Period = .annual,
                           openFinancials: @escaping (String, FinancialHistorySelection.Period) -> Void) {
        comparisonStart = .init(ticker: ticker, period: period, openFinancials: openFinancials)
        showComparison = true
    }

    func push(_ route: Route, in originTab: AppTab? = nil) {
        let path = path(for: originTab ?? tab)
        self[keyPath: path].append(route)
    }

    /// Replace the company in place so Back still leads to the original list or brief.
    func switchCompany(to symbol: String, in tab: AppTab, keeping section: HubTab = .overview,
                       financials: FinancialHistorySelection? = nil) {
        let path = path(for: tab)
        switch self[keyPath: path].last {
        case .company(let current)?, .companySection(let current, _)?, .companyFinancials(let current, _)?:
            guard current != symbol else { return }
            let destination: Route
            if section == .financials, let financials {
                destination = .companyFinancials(symbol: symbol, selection: financials)
            } else if section == .overview {
                destination = .company(symbol)
            } else {
                destination = .companySection(symbol: symbol, section: section)
            }
            self[keyPath: path][self[keyPath: path].count - 1] = destination
        default:
            return
        }
    }

    func switchListing(to listing: SECListing, from current: SECListing, in tab: AppTab) {
        guard listing.valid, current.id != listing.id else { return }
        let path = path(for: tab)
        switch self[keyPath: path].last {
        case .secListing(let shown)?, .includedSECListing(let shown)?:
            guard shown.id == current.id else { return }
            self[keyPath: path][self[keyPath: path].count - 1] = .secListing(listing)
        default:
            return
        }
    }

    func currentRoute(in tab: AppTab) -> Route? { self[keyPath: path(for: tab)].last }

    private func path(for tab: AppTab) -> ReferenceWritableKeyPath<AppRouter, [Route]> {
        switch tab {
        case .portfolio: \.portfolio
        case .today: \.today
        case .companies: \.companies
        case .updates: \.updates
        case .saved: \.saved
        case .analyst: \.analyst
        case .settings: \.settings
        }
    }

    func show(_ tab: AppTab) { self.tab = tab == .saved ? .today : tab }

    /// The tab bar item a tab belongs to: Updates is a page of Today.
    var tabBarSelection: AppTab {
        get { tab == .updates || tab == .saved ? .today : tab }
        set {
            if newValue == .today && tab == .updates { return }
            tab = newValue
        }
    }

    var snapshot: Snapshot {
        Snapshot(tab: tab, today: today, companies: companies, saved: saved, updates: updates, portfolio: portfolio, analyst: analyst)
    }

    func restore(_ snapshot: Snapshot) {
        portfolio = snapshot.portfolio ?? []
        today = snapshot.today
        companies = snapshot.companies
        updates = snapshot.updates ?? []
        saved = snapshot.saved
        analyst = snapshot.analyst ?? []
        let opensOldHome = snapshot.portfolio == nil && snapshot.tab == .today && snapshot.today.isEmpty
        tab = opensOldHome ? .portfolio : snapshot.tab == .saved ? .today : snapshot.tab
    }
}

// MARK: - Root views

/// The signed-in app: onboarding until complete, then the five tabs with Kea's custom tab bar over a
/// hidden system bar. Restores and persists navigation, and opens pending notification routes.
struct ResearchRootView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var reportingNotifications: ReportingNotificationDelegate
    @SceneStorage("research.navigation") private var navigationData: Data?
    @State private var restored = false
    @State private var showPlayingBriefing = false
    @State private var keyboardShown = false
    @State private var selectedComparison: (ticker: String, period: FinancialHistorySelection.Period)?
    @ObservedObject private var speech = DigestSpeechSession.shared

    var body: some View {
        Group {
            if store.onboardingComplete {
                tabs
            } else {
                OnboardingView()
            }
        }

        .keaSidePanel(isPresented: $router.showComparison, onDismiss: finishComparison) { close in
            if let start = router.comparisonStart {
                CompanyComparisonDesk(initialTicker: start.ticker, initialPeriod: start.period, close: close) { ticker, period in
                    selectedComparison = (ticker, period)
                    close()
                }
                .id("\(owner.sessionID)|\(store.mode == .demo)")
            }
        }
        .settingsPanel(isPresented: $router.showSettings)
        .onAppear {
            restoreNavigation()
            openReportingReminder()
        }
        .onChange(of: reportingNotifications.pendingRoute) { _, _ in openReportingReminder() }
        .onChange(of: store.onboardingComplete) { _, complete in
            if !complete && speech.script != nil { speech.stop() }
            openReportingReminder()
        }
        .onChange(of: owner.sessionID) { _, _ in if speech.script != nil { speech.stop() } }
        .onChange(of: store.mode) { _, _ in if speech.script != nil { speech.stop() } }
        .sheet(isPresented: $showPlayingBriefing) { PlayingBriefingView(speech: speech) }
        .onChange(of: router.portfolio) { _, _ in persistNavigation() }
        .onChange(of: router.today) { _, _ in persistNavigation() }
        .onChange(of: router.companies) { _, _ in persistNavigation() }
        .onChange(of: router.updates) { _, _ in persistNavigation() }
        .onChange(of: router.saved) { _, _ in persistNavigation() }
        .onChange(of: router.analyst) { _, _ in persistNavigation() }
        .onChange(of: router.tab) { _, _ in persistNavigation() }
    }

    @ViewBuilder private var tabs: some View {
        // The system tab bar is hidden; each tab reserves room for Kea's bar so content and the
        // analyst's composer end above it. The bar itself sits on top.
        ZStack(alignment: .bottom) {
            tabStacks.environment(\.keaTabBarReserve, tabBarReserve)
            VStack(spacing: 0) {
                if speech.script != nil { briefingBar.padding(.horizontal, 12).padding(.bottom, 6) }
                if !keyboardShown { KeaTabBar() }
            }
        }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardShown = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardShown = false }
    }

    private var tabBarReserve: CGFloat {
        (keyboardShown ? 0 : KeaTabBar.reservedHeight) + (speech.script != nil ? 62 : 0)
    }

    private var tabStacks: some View {
        TabView(selection: $router.tabBarSelection) {
            NavigationStack(path: $router.portfolio) {
                PortfolioHomeView().withRouteDestinations(in: .portfolio)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("Portfolio", systemImage: "chart.pie") }
            .tag(AppTab.portfolio)

            Group {
                if router.tab == .updates {
                    NavigationStack(path: $router.updates) {
                        UpdatesView().withRouteDestinations(in: .updates)
                            .safeAreaInset(edge: .top, spacing: 0) { TodayPageSwitch() }
                            // The Today/Updates switch names the page; a second title above it only competed.
                            .toolbar(.hidden, for: .navigationBar)
                    }
                } else {
                    NavigationStack(path: $router.today) {
                        TodayView().withRouteDestinations(in: .today)
                            .safeAreaInset(edge: .top, spacing: 0) { TodayPageSwitch() }
                    }
                }
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("Today", systemImage: "newspaper") }
            .tag(AppTab.today)

            NavigationStack(path: $router.analyst) {
                AnalystTabView().withRouteDestinations(in: .analyst)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("Kea", systemImage: "bird") }
            .tag(AppTab.analyst)

            NavigationStack(path: $router.companies) {
                CompaniesView().withRouteDestinations(in: .companies)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("Companies", systemImage: "list.bullet") }
            .tag(AppTab.companies)

            SettingsView(close: { router.show(.today) }, isTab: true)
                .toolbar(.hidden, for: .tabBar)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
    }

    private var briefingBar: some View {
        BriefingMiniPlayer(speech: speech) { showPlayingBriefing = true }
    }

    private func finishComparison() {
        let original = router.comparisonStart
        router.comparisonStart = nil
        if let selectedComparison {
            self.selectedComparison = nil
            original?.openFinancials(selectedComparison.ticker, selectedComparison.period)
        }
    }

    private func restoreNavigation() {
        guard !restored else { return }
        restored = true
        #if DEBUG
        if let start = UserDefaults.standard.string(forKey: "kea.startTab"), let tab = AppTab(rawValue: start) {
            router.tab = tab
            if let memo = UserDefaults.standard.string(forKey: "kea.startMemo") { router.analyst = [.analystMemo(memo)] }
            if UserDefaults.standard.bool(forKey: "kea.characterSheet") { router.analyst = [.characterSheet] }
            if UserDefaults.standard.bool(forKey: "kea.allCalls") { router.analyst = [.analystCalls] }
            if let trace = UserDefaults.standard.string(forKey: "kea.startTrace") { router.analyst = [.analystTrace(trace)] }
            if let lens = UserDefaults.standard.string(forKey: "kea.startLens") { router.analyst = [.analystLens(lens)] }
            if UserDefaults.standard.bool(forKey: "kea.cycleTabs") {
                Task { @MainActor in
                    for tab in [AppTab.today, .analyst, .companies, .settings, .portfolio, .analyst] {
                        try? await Task.sleep(for: .seconds(1.6))
                        router.tabBarSelection = tab
                    }
                }
            }
            if let route = UserDefaults.standard.string(forKey: "kea.startCompany") { router.push(.company(route), in: tab) }
            return
        }
        #endif
        guard let navigationData, let snapshot = try? JSONDecoder().decode(AppRouter.Snapshot.self, from: navigationData) else { return }
        router.restore(snapshot)
    }

    private func persistNavigation() {
        guard restored else { return }
        navigationData = try? JSONEncoder().encode(router.snapshot)
    }

    private func openReportingReminder() {
        guard restored, store.onboardingComplete, let route = reportingNotifications.takePendingRoute() else { return }
        router.showSettings = false
        router.updates = [route]
        router.show(.updates)
    }
}

// MARK: - Tab bar reserve and route destinations
private struct KeaTabBarReserveKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// Height of Kea's tab bar that screens keep clear at the bottom (0 while the keyboard is up).
    var keaTabBarReserve: CGFloat {
        get { self[KeaTabBarReserveKey.self] }
        set { self[KeaTabBarReserveKey.self] = newValue }
    }
}

private struct KeaTabBarReserve: ViewModifier {
    @Environment(\.keaTabBarReserve) private var reserve
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: reserve).allowsHitTesting(false) }
    }
}

extension View {
    func keaTabBarReserve() -> some View { modifier(KeaTabBarReserve()) }

    /// Maps every `Route` to its destination view for the stack in `tab`. Each tab's root view calls
    /// this once; `tab` is passed on so pages know which stack to push into.
    func withRouteDestinations(in tab: AppTab, localCompanyNavigation: Binding<[Route]>? = nil) -> some View {
        keaTabBarReserve().navigationDestination(for: Route.self) { route in
            Group {
                switch route {
                case .earningsCalendar: EarningsCalendarView()
                case .reportingEvent(let symbol, let eventID): ReportingEventPage(symbol: symbol, eventID: eventID, origin: tab)
                case .reportingReminder(let snapshot):
                    ReportingEventPage(symbol: snapshot.symbol, eventID: snapshot.eventID, origin: tab, reminder: snapshot)
                case .filingUpdate(let symbol, let eventID, let original):
                    FilingUpdatePage(symbol: symbol, eventID: eventID, origin: tab, original: original)
                case .corporateTransaction(let id): CorporateTransactionPage(id: id)
                case .listedFilingNotice(let report): ListedFilingNotificationPage(report: report, origin: tab)
                case .filingNotifications: FilingNotificationsView()
                case .investorDigest: InvestorDigestView()
                case .priceAlerts(let symbol): PriceAlertsView(initialSymbol: symbol)
                case .listingPriceAlerts(let listing): PriceAlertsView(initialListing: listing)
                case .companyNotebook(let symbol): CompanyNotebookView(symbol: symbol)
                case .notebook: CompanyNotebookIndexView()
                case .reportedStockScreen: ReportedStockScreenView(originTab: tab)
                case .reportedIndustryScreen(let code): ReportedStockScreenView(originTab: tab, startingIndustry: code).id(code)
                case .secListing(let listing): SECListingView(listing: listing, originTab: tab).id(listing)
                case .listingFinancialStatement(let listing, let statement):
                    ListedCompanyStatementPage(listing: listing, statement: statement, originTab: tab).id("\(listing.id)|\(statement.rawValue)")
                case .includedSECListing(let listing): SECListingView(listing: listing, prefersIncluded: true, originTab: tab).id(listing)
                case .includedSECComparison(let listing): IncludedSECComparisonPage(listing: listing).id(listing.id)
                case .includedSECComparisonPair(let first, let second):
                    IncludedSECComparisonPage(listing: first, suggestedPeer: second).id(first.id + "|" + second.id)
                case .includedSECQuarterlyComparisonPair(let first, let second):
                    IncludedSECComparisonPage(listing: first, suggestedPeer: second, startingPeriod: .quarterly)
                        .id(first.id + "|" + second.id + "|quarterly")
                case .company(let symbol): CompanyView(symbol: symbol, originTab: tab).id(symbol)
                case .companySection(let symbol, let section):
                    CompanyView(symbol: symbol, originTab: tab, startingSection: section).id(symbol)
                case .companyFinancials(let symbol, let selection):
                    CompanyView(symbol: symbol, originTab: tab, startingSection: .financials, startingFinancials: selection).id(symbol)
                case .brief(let id): BriefRouteView(id: id, preferSaved: false)
                case .savedBrief(let id): BriefRouteView(id: id, preferSaved: true)
                case .analystMemo(let ticker): AnalystMemoRouteView(ticker: ticker).id(ticker)
                case .analystCalls: AnalystCallsLedgerView()
                case .characterSheet: KeaCharacterSheet()
                case .analystTrace(let ticker): AnalystTraceView(ticker: ticker).id(ticker)
                case .analystLens(let key): AnalystLensView(key: key).id(key)
                }
            }
            .environment(\.localCompanyNavigation, localCompanyNavigation)
            .keaTabBarReserve()
        }
    }
}

// MARK: - Shared root pieces

/// Settings has its own tab now; the old per-screen gear is no longer drawn.
/// `body` renders EmptyView; `legacyBody` is unused and kept only for reference. Call sites
/// (CompanyViews, SavedViews, UpdatesViews) still place it in toolbars.
struct SettingsToolbarButton: View {
    @EnvironmentObject private var router: AppRouter
    var body: some View { EmptyView() }

    private var legacyBody: some View {
        Button { router.show(.settings) } label: {
            Image(systemName: "gearshape").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Settings")
    }
}

/// Recoverable screen for an unknown or no-longer-available route.
struct RouteUnavailableView: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "questionmark.folder").font(.system(size: 44, weight: .light)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            Text(title).font(.display(.title2)).multilineTextAlignment(.center).foregroundStyle(Palette.ink)
            Text(message).font(.kea(.subheadline)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            if typeSize.isAccessibilitySize {
                VStack(spacing: 12) { recoveryActions }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { recoveryActions }
                    VStack(spacing: 12) { recoveryActions }
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .canvasBackground()
    }

    @ViewBuilder private var recoveryActions: some View {
        Button("Go to Today") { router.today = []; router.show(.today) }.buttonStyle(SecondaryButtonStyle())
        Button("Companies") { router.companies = []; router.show(.companies) }.buttonStyle(SecondaryButtonStyle())
    }
}


/// Accounts first: while someone is signed out or mid-onboarding, the funnel is the whole window
/// (outside the app's panels and tab chrome); afterwards the app as before.
struct KeaAccountRoot: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        Group {
            if account.showsGate {
                AccountGateView().transition(.opacity)
            } else {
                ResearchRootView().transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: account.showsGate)
        .onAppear { KeaSession.markFirstFrame("first_frame") }
        .onChange(of: account.state) { previous, state in
            // Finishing the account funnel replaces the old welcome and opens on Kea.
            guard state == .ready, previous == .needsOnboarding else { return }
            if !store.onboardingComplete { store.completeOnboarding() }
            router.analyst = []
            router.show(.analyst)
        }
    }
}
