import SwiftUI
import UserNotifications

@main
struct KeaApp: App {
    @UIApplicationDelegateAdaptor(ReportingNotificationDelegate.self) private var reportingNotifications
    @StateObject private var store = ResearchStore()
    @StateObject private var ownerStore = OwnerResearchStore(connectionVault: .device)
    @StateObject private var router = AppRouter()
    @ObservedObject private var filingAlerts = FilingAlertStore.shared
    @AppStorage("appearance") private var appearance = AppAppearance.dark.rawValue
    @Environment(\.scenePhase) private var scenePhase

    init() { KeaChrome.applyTypography() }

    var body: some Scene {
        WindowGroup {
            ResearchRootView()
                // Inside the owner store's environment, which the modifiers below provide.
                .ownerMarketSource()
                .environmentObject(store)
                .environmentObject(ownerStore)
                .environmentObject(router)
                .environmentObject(reportingNotifications)
                .tint(Palette.accent)
                // Text without its own font reads in Geist rather than the system face.
                .font(.kea(.body))
                .preferredColorScheme(AppAppearance(rawValue: appearance)?.colorScheme)
                .task {
                    observeFilingReads()
                    store.bootstrap()
                }
                .task(id: filingAlertReadSession) {
                    guard filingAlertReadSession != nil else { return }
                    observeFilingReads()
                    async let monitored = try? ownerStore.readFilingWatch()
                    async let listed = try? ownerStore.readListingWatch()
                    _ = await (monitored, listed)
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.flush() }
            else { ownerStore.refreshAccess() }
        }
    }

    private var filingAlertReadSession: UUID? {
        guard filingAlerts.enabled, scenePhase == .active, ownerStore.isConnected,
              store.onboardingComplete, store.mode != .demo else { return nil }
        return ownerStore.sessionID
    }

    private func observeFilingReads() {
        ownerStore.didReadFilingWatch = { [weak ownerStore, weak store] receipt, session in
            guard let ownerStore, let store, let scope = Self.alertScope(owner: ownerStore, reader: store) else { return }
            Task { @MainActor [weak ownerStore, weak store] in
                await FilingAlertStore.shared.observe(receipt, scope: scope) {
                    guard let ownerStore, let store, ownerStore.sessionID == session else { return false }
                    return Self.alertScope(owner: ownerStore, reader: store) == scope
                }
            }
        }
        ownerStore.didReadListingWatch = { [weak ownerStore, weak store] receipt, session, revision in
            guard let ownerStore, let store, let scope = Self.alertScope(owner: ownerStore, reader: store) else { return }
            Task { @MainActor [weak ownerStore, weak store] in
                await FilingAlertStore.shared.observeListed(receipt, scope: scope) {
                    guard let ownerStore, let store, ownerStore.sessionID == session,
                          ownerStore.listingWatchState?.revision == revision else { return false }
                    return Self.alertScope(owner: ownerStore, reader: store)?.origin == scope.origin
                }
            }
        }
    }

    private static func alertScope(owner: OwnerResearchStore, reader: ResearchStore) -> FilingAlert.Scope? {
        guard UIApplication.shared.applicationState == .active else { return nil }
        let watchlist = UserDefaults.standard.data(forKey: PrivateWatchlistSelection.storageKey) ?? Data()
        let followed = PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
        return FilingAlert.Scope.make(origin: owner.returnOrigin, connected: owner.isConnected,
                                      sampleMode: reader.mode == .demo, setupComplete: reader.onboardingComplete, followed: followed)
    }
}

@MainActor
final class ReportingNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published private(set) var pendingRoute: Route?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let route: Route
        if let event = ReportingReminder.route(from: request.content.userInfo),
           request.identifier == ReportingReminder.identifier(symbol: event.symbol, eventID: event.eventID) {
            route = .reportingEvent(symbol: event.symbol, eventID: event.eventID)
        } else if let event = FilingAlert.route(from: request.content.userInfo),
                  request.identifier == FilingAlert.identifier(eventID: event.eventID) {
            route = .filingUpdate(symbol: event.symbol, eventID: event.eventID)
        } else if let report = FilingAlert.listedReport(from: request.content.userInfo),
                  request.identifier == FilingAlert.identifier(eventID: report.eventID) {
            route = .listedFilingNotice(report)
        } else { return }
        await MainActor.run { pendingRoute = route }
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
    case filingUpdate(symbol: String, eventID: String)
    case listedFilingNotice(FilingAlert.ListedReport)
    case investorDigest
    case priceAlerts(symbol: String?)
    case companyNotebook(symbol: String)
    case notebook
    case reportedStockScreen
    case reportedIndustryScreen(code: String)
    case secListing(SECListing)
    case company(String)
    case companySection(symbol: String, section: HubTab)
    case companyFinancials(symbol: String, selection: FinancialHistorySelection)
    /// Current feed version first, then the saved snapshot.
    case brief(String)
    /// The saved snapshot first — the version the reader kept.
    case savedBrief(String)
}

enum AppTab: String, Codable { case portfolio, today, companies, updates, saved }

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
    }

    @Published var tab: AppTab = .portfolio
    @Published var portfolio: [Route] = []
    @Published var today: [Route] = []
    @Published var companies: [Route] = []
    @Published var updates: [Route] = []
    @Published var saved: [Route] = []
    @Published var showSettings = false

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

    private func path(for tab: AppTab) -> ReferenceWritableKeyPath<AppRouter, [Route]> {
        switch tab {
        case .portfolio: \.portfolio
        case .today: \.today
        case .companies: \.companies
        case .updates: \.updates
        case .saved: \.saved
        }
    }

    func show(_ tab: AppTab) { self.tab = tab }

    var snapshot: Snapshot {
        Snapshot(tab: tab, today: today, companies: companies, saved: saved, updates: updates, portfolio: portfolio)
    }

    func restore(_ snapshot: Snapshot) {
        portfolio = snapshot.portfolio ?? []
        today = snapshot.today
        companies = snapshot.companies
        updates = snapshot.updates ?? []
        saved = snapshot.saved
        let opensOldHome = snapshot.portfolio == nil && snapshot.tab == .today && snapshot.today.isEmpty
        tab = opensOldHome ? .portfolio : snapshot.tab
    }
}

struct ResearchRootView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var reportingNotifications: ReportingNotificationDelegate
    @SceneStorage("research.navigation") private var navigationData: Data?
    @State private var restored = false

    var body: some View {
        Group {
            if store.onboardingComplete {
                tabs
            } else {
                OnboardingView()
            }
        }
        .settingsPanel(isPresented: $router.showSettings)
        .onAppear {
            restoreNavigation()
            openReportingReminder()
        }
        .onChange(of: reportingNotifications.pendingRoute) { _, _ in openReportingReminder() }
        .onChange(of: store.onboardingComplete) { _, _ in openReportingReminder() }
        .onChange(of: router.portfolio) { _, _ in persistNavigation() }
        .onChange(of: router.today) { _, _ in persistNavigation() }
        .onChange(of: router.companies) { _, _ in persistNavigation() }
        .onChange(of: router.updates) { _, _ in persistNavigation() }
        .onChange(of: router.saved) { _, _ in persistNavigation() }
        .onChange(of: router.tab) { _, _ in persistNavigation() }
    }

    private var tabs: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.portfolio) {
                PortfolioHomeView().withRouteDestinations(in: .portfolio)
            }
            .tabItem { Label("Portfolio", systemImage: "chart.pie") }
            .tag(AppTab.portfolio)

            NavigationStack(path: $router.today) {
                TodayView().withRouteDestinations(in: .today)
            }
            .tabItem { Label("Today", systemImage: "newspaper") }
            .tag(AppTab.today)

            NavigationStack(path: $router.companies) {
                CompaniesView().withRouteDestinations(in: .companies)
            }
            .tabItem { Label("Companies", systemImage: "list.bullet") }
            .tag(AppTab.companies)

            NavigationStack(path: $router.updates) {
                UpdatesView().withRouteDestinations(in: .updates)
            }
            .tabItem { Label("Updates", systemImage: "bell") }
            .tag(AppTab.updates)

            NavigationStack(path: $router.saved) {
                SavedView().withRouteDestinations(in: .saved)
            }
            .tabItem { Label("Saved", systemImage: "bookmark") }
            .badge(store.saved.count)
            .tag(AppTab.saved)
        }
    }

    private func restoreNavigation() {
        guard !restored else { return }
        restored = true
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

extension View {
    func withRouteDestinations(in tab: AppTab) -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .earningsCalendar: EarningsCalendarView()
            case .reportingEvent(let symbol, let eventID): ReportingEventPage(symbol: symbol, eventID: eventID, origin: tab)
            case .filingUpdate(let symbol, let eventID): FilingUpdatePage(symbol: symbol, eventID: eventID)
            case .listedFilingNotice(let report): ListedFilingNotificationPage(report: report)
            case .investorDigest: InvestorDigestView()
            case .priceAlerts(let symbol): PriceAlertsView(initialSymbol: symbol)
            case .companyNotebook(let symbol): CompanyNotebookView(symbol: symbol)
            case .notebook: CompanyNotebookIndexView()
            case .reportedStockScreen: ReportedStockScreenView(originTab: tab)
            case .reportedIndustryScreen(let code): ReportedStockScreenView(originTab: tab, startingIndustry: code).id(code)
            case .secListing(let listing): SECListingView(listing: listing).id(listing)
            case .company(let symbol): CompanyView(symbol: symbol, originTab: tab).id(symbol)
            case .companySection(let symbol, let section):
                CompanyView(symbol: symbol, originTab: tab, startingSection: section).id(symbol)
            case .companyFinancials(let symbol, let selection):
                CompanyView(symbol: symbol, originTab: tab, startingSection: .financials, startingFinancials: selection).id(symbol)
            case .brief(let id): BriefRouteView(id: id, preferSaved: false)
            case .savedBrief(let id): BriefRouteView(id: id, preferSaved: true)
            }
        }
    }
}

struct SettingsToolbarButton: View {
    @EnvironmentObject private var router: AppRouter
    var body: some View {
        Button { router.showSettings = true } label: {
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
