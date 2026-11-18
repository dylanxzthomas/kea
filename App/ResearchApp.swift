import SwiftUI

@main
struct ResearchApp: App {
    @StateObject private var store = ResearchStore()

    var body: some Scene {
        WindowGroup {
            ResearchRootView()
                .environmentObject(store)
                .tint(ResearchStyle.green)
                .preferredColorScheme(.light)
                .task { store.bootstrap() }
        }
    }
}
