import SwiftUI

/// Offline-first help: recovery paths work without a support server or account.
struct SupportHelpView: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Keep your research moving.")
                        .font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Saved reading stays available when a connection fails. You can return to companies or inspect a source from its brief.")
                        .font(.body).foregroundStyle(Palette.muted)
                }

                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button("Saved research") { open(.saved) }.buttonStyle(PrimaryButtonStyle())
                    Button("Companies") { open(.companies) }.buttonStyle(SecondaryButtonStyle())
                }

                answer("Read offline", "Open a saved brief to read the version you kept, including its saved evidence. Refreshing research or opening an original website needs a connection.")
                answer("Understand sample labels", "Fictional samples use invented scenarios and evidence. They do not report actual company performance. Sample labels stay with the research, including saved copies.")
                answer("Inspect the evidence", "Tap a source citation in a brief. The evidence sheet shows the supplied excerpt and source dates. When a real original link is available, you can open it and return to the same reading context.")
                answer("Published and retrieved dates", "Published is the source's publication date. Retrieved is when it was obtained. Refreshing the feed does not change the date of an older disclosure.")
                answer("Why a filing has no analysis", "A filing notice may identify a disclosure without analyzing its contents. Its coverage label tells you what was reviewed. A missing interpretation is not a buy or sell signal.")
                answer("Manage your local reading data", "In Settings, open Your reading data to inspect or export local records, or reset reading data with confirmation. These controls do not remove prior exports, device backups or public source documents.")
            }
            .padding(20)
            .readableWidth(640)
        }
        .canvasBackground()
        .navigationTitle("Help & support")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func answer(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text(message).font(.subheadline).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(Palette.hairline).frame(height: 0.6).padding(.top, 10).accessibilityHidden(true)
        }
    }

    private func open(_ tab: AppTab) {
        router.showSettings = false
        switch tab {
        case .today: router.today = []
        case .companies: router.companies = []
        case .saved: router.saved = []
        }
        router.show(tab)
    }
}
