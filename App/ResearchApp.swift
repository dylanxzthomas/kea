import SwiftUI

@main
struct ResearchApp: App {
    @StateObject private var store = ResearchStore()
    @StateObject private var ownerStore = OwnerResearchStore(connectionVault: .device)
    @StateObject private var router = AppRouter()
    @AppStorage("appearance") private var appearance = AppAppearance.dark.rawValue
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ResearchRootView()
                .environmentObject(store)
                .environmentObject(ownerStore)
                .environmentObject(router)
                .tint(Palette.accent)
                .preferredColorScheme(AppAppearance(rawValue: appearance)?.colorScheme)
                .task { store.bootstrap() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.flush() }
            else { ownerStore.refreshAccess() }
        }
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
    case company(String)
    /// Current feed version first, then the saved snapshot.
    case brief(String)
    /// The saved snapshot first — the version the reader kept.
    case savedBrief(String)
}

enum AppTab: String, Codable { case today, companies, saved }

@MainActor
final class AppRouter: ObservableObject {
    struct Snapshot: Codable { var tab: AppTab; var today: [Route]; var companies: [Route]; var saved: [Route] }

    @Published var tab: AppTab = .today
    @Published var today: [Route] = []
    @Published var companies: [Route] = []
    @Published var saved: [Route] = []
    @Published var showSettings = false

    func push(_ route: Route) {
        switch tab {
        case .today: today.append(route)
        case .companies: companies.append(route)
        case .saved: saved.append(route)
        }
    }

    func show(_ tab: AppTab) { self.tab = tab }

    var snapshot: Snapshot { Snapshot(tab: tab, today: today, companies: companies, saved: saved) }

    func restore(_ snapshot: Snapshot) {
        tab = snapshot.tab; today = snapshot.today; companies = snapshot.companies; saved = snapshot.saved
    }
}

struct ResearchRootView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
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
        .onAppear(perform: restoreNavigation)
        .onChange(of: router.today) { _, _ in persistNavigation() }
        .onChange(of: router.companies) { _, _ in persistNavigation() }
        .onChange(of: router.saved) { _, _ in persistNavigation() }
        .onChange(of: router.tab) { _, _ in persistNavigation() }
    }

    private var tabs: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.today) {
                TodayView().withRouteDestinations()
            }
            .tabItem { Label("Today", systemImage: "newspaper") }
            .tag(AppTab.today)

            NavigationStack(path: $router.companies) {
                CompaniesView().withRouteDestinations()
            }
            .tabItem { Label("Companies", systemImage: "building.columns") }
            .tag(AppTab.companies)

            NavigationStack(path: $router.saved) {
                SavedView().withRouteDestinations()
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
}

extension View {
    func withRouteDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .company(let symbol): CompanyView(symbol: symbol)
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
            Text(message).font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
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
