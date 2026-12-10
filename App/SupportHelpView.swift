//
//  SupportHelpView.swift
//  Kea
//
//  The Help & support screen: a card that opens the private desk, shortcuts to the public feed screens,
//  and offline answers to common questions. No network or support server is involved.
//  Design: docs/ui/settings.md
//

import SwiftUI

/// Offline-first help: recovery paths work without a support server or account.
/// The private desk comes first: it holds the owner's real research, separate from the
/// sample and public feed.
struct SupportHelpView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The same Today entry Settings › Open private desk turns on.
    @AppStorage("owner.showOnToday") private var showOwnerOnToday = false
    @State private var privateDesk: OwnerWorkspaceStart?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Keep your research moving.")
                        .font(.kea(.title2, weight: .semibold)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Your own research is on the private desk. The sample and public feed are separate, and saved reading stays available when a connection fails.")
                        .font(.kea(.body)).foregroundStyle(Palette.muted)
                }

                privateDeskCard

                VStack(alignment: .leading, spacing: 10) {
                    Text("Sample and public feed").font(.kea(.headline)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Button("Saved public research") { open(.saved) }.buttonStyle(SecondaryButtonStyle())
                            .accessibilityHint("Opens the Saved tab. Private saves are on the private desk and in Settings.")
                        Button("Feed companies") { open(.companies) }.buttonStyle(SecondaryButtonStyle())
                            .accessibilityHint("Opens the Companies tab for the sample and public feed.")
                    }
                }

                answer("Save and continue private research",
                       "In a private brief, tap the box icon to save that exact version and its evidence on this device. Continue, on Today and the private desk, reopens it where you were reading, even without a connection. Settings › Privately saved versions lists every private save. Saving doesn't keep its question conversation, which stays in memory for the connection. Private saves are kept apart from Saved public research.")
                answer("Reconnect after the app restarts", reconnectHelp)
                answer("What's free and what's paid",
                       "Reading briefs and sources, saving, Continue and Check SEC filings are free. Check SEC filings reads filing metadata only (form, date and a link to the original); it doesn't analyze the filing. Ask and Create a private brief each send one request to your owner server and can use its model budget, only when you tap them. Nothing retries or runs on its own.")
                answer("Inspect the evidence", "Tap a source chip such as E1 in a brief or answer. The evidence sheet shows the exact excerpt and its dates. When a real original link is available, you can open it and return to the same reading place.")
                answer("Filing, published and retrieved dates", "For private SEC sources, the filing date is a calendar day. Published is the recorded publication time, shown in your time zone, so its day can differ from the filing date. Retrieved is when the source was obtained. Checking filings or reading again doesn't make an older disclosure new, and a filing date alone doesn't explain its contents.")
                answer("Read saved public research offline", "Open a saved public brief to read the version you kept, including its saved evidence. Refreshing research or opening an original website needs a connection.")
                answer("Understand sample labels", "Fictional samples use invented scenarios and evidence. They do not report actual company performance. Sample labels stay with the research, including saved copies.")
                answer("Why a filing has no analysis", "A filing notice may identify a disclosure without analyzing its contents. Its coverage label tells you what was reviewed. A missing interpretation is not a buy or sell signal.")
                answer("Manage your local reading data", "In Settings, open Your reading data to inspect or export local records, or reset reading data with confirmation. Private saves are kept separately and are not part of that export. These controls do not remove prior exports, device backups or public source documents.")
            }
            .padding(20)
            .readableWidth(640)
        }
        .canvasBackground()
        .navigationTitle("Help & support")
        .navigationBarTitleDisplayMode(.inline)
        // The existing private workspace, with the owner store this screen inherits.
        .fullScreenCover(item: $privateDesk) { OwnerWorkspaceView(start: $0) }
    }

    /// The route to real research: opens the private workspace over Help.
    private var privateDeskCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Title and status share a row; at accessibility sizes the status goes underneath.
            let header = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            header {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "lock.doc").foregroundStyle(Palette.caution).accessibilityHidden(true)
                    Text("Private desk").font(.kea(.headline)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(status).font(.kea(.caption)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Your own companies' AI-written briefs, with their SEC sources. Private and not reviewed.")
                .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button {
                showOwnerOnToday = true
                privateDesk = .desk
            } label: {
                HStack(spacing: 10) {
                    Text("Open private desk").fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("help.openPrivateDesk")
            .accessibilityHint("Opens your private workspace, where you can connect with your session file and read your saves")
        }
        .surface()
    }

    private var status: String {
        let saves = owner.saved.isEmpty ? nil : "\(owner.saved.count) saved"
        let connection: String = switch owner.connection {
        case .connected: "connected"
        case .connecting: "connecting"
        case .failed: "needs attention"
        case .disconnected: "not connected"
        }
        return [saves, connection].compactMap { $0 }.joined(separator: " · ")
    }

    private var reconnectHelp: String {
        owner.canRememberConnection
            ? "The private connection is kept in memory. After the app restarts, open the private desk and choose your session file again. Before connecting, you can turn on Remember to keep the connection on this iPhone; it is off unless you choose it, and reconnecting is always a tap you make."
            : "The private connection is kept in memory only on this device. After the app restarts, open the private desk and choose your session file again. Your private saves stay readable without a connection."
    }

    private func answer(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.kea(.headline)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text(message).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(Palette.hairline).frame(height: 0.6).padding(.top, 10).accessibilityHidden(true)
        }
    }

    /// Clears the target tab's stack and switches to it. `.saved` lands on Today (see `AppRouter.show`),
    /// so the "Saved public research" button no longer opens a Saved screen as its hint says.
    private func open(_ tab: AppTab) {
        router.showSettings = false
        switch tab {
        case .portfolio: router.portfolio = []
        case .today: router.today = []
        case .companies: router.companies = []
        case .updates: router.updates = []
        case .saved: router.saved = []
        case .analyst: router.analyst = []
        case .settings: break
        }
        router.show(tab)
    }
}
