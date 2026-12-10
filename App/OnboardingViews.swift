//
//  OnboardingViews.swift
//  Kea
//
//  The older in-app welcome (`OnboardingView`) shown by `ResearchRootView` until
//  `ResearchStore.onboardingComplete` is set. It offers the private owner desk, the sample example and
//  the public feed. When the account funnel (OnboardingFlowViews.swift) finishes, KeaAccountRoot sets the
//  flag, so users who go through that funnel skip this screen. Flags live in UserDefaults.
//  Design: docs/ui/onboarding.md
//

import SwiftUI

/// Start with private company research. The fictional example and separate
/// public feed are available as secondary ways into the app.
struct OnboardingView: View {
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var showCompanies = false
    @State private var showConnection = false
    @State private var showPrivateDesk = false
    /// Opening the private desk here also keeps its entry on Today afterwards.
    @AppStorage("owner.showOnToday") private var showOwnerDesk = false
    /// Set once the private desk opened from Welcome has actually been used (a session was
    /// connected or a private save exists). Finishing onboarding at that moment would replace
    /// this screen and close the desk under the reader, so it is finished when the desk is
    /// closed, or at the next start if the app is quit from inside the desk. A plain flag:
    /// no token, address or source content.
    @AppStorage(Self.finishAtNextStartKey) private var finishAtNextStart = false
    /// Read once when this screen is created, so a flag set later in this run cannot
    /// replace the Welcome that is presenting the desk.
    @State private var finishesNow = UserDefaults.standard.bool(forKey: Self.finishAtNextStartKey)
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let finishAtNextStartKey = "owner.finishOnboardingAtNextStart"

    var body: some View {
        if finishesNow {
            // A returning owner proceeds to the app. Today offers Continue for a saved private brief.
            Palette.canvas.ignoresSafeArea().onAppear(perform: finishForOwner)
        } else {
            welcome
        }
    }

    private func finishForOwner() {
        finishAtNextStart = false
        showOwnerDesk = true
        store.completeOnboarding()
    }

    private func noteOwnerUse() {
        guard showPrivateDesk else { return }
        finishAtNextStart = true
        showOwnerDesk = true
    }

    private var welcome: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    Wordmark(onBrandField: true).padding(.top, 8)

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Understand what changed.")
                            .font(.display(.largeTitle))
                            .tracking(-0.8)
                            .foregroundStyle(KeaBrand.ice)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Read company research, check the original sources, and get cited answers.")
                            .font(.kea(.body))
                            .foregroundStyle(KeaBrand.welcomeMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Keep the primary action in reach at large text sizes while the
                    // extra routes scroll with the explanation.
                    if typeSize.isAccessibilitySize { secondaryActions }
                }
                .padding(24)
                .readableWidth(600)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { firstReadActions }
            .background {
                Image("KeaWelcomeField")
                    .resizable()
                    .background(KeaBrand.welcomeShadow)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showCompanies) { companyChoices }
            .sheet(isPresented: $showConnection) {
                NavigationStack { ConnectionView(showCancel: true) }
            }
            // Private research is available directly, without sample mode or Settings.
            // Closing a desk that was used finishes setup and keeps its entry on Today.
            // An unused desk returns to Welcome.
            .fullScreenCover(isPresented: $showPrivateDesk, onDismiss: {
                if finishAtNextStart { finishForOwner() }
            }) { OwnerWorkspaceView() }
            .onChange(of: showPrivateDesk) { _, shown in
                if shown, owner.isConnected || !owner.saved.isEmpty { noteOwnerUse() }
            }
            .onChange(of: owner.isConnected) { _, connected in if connected { noteOwnerUse() } }
            .onChange(of: owner.saved.count) { _, count in if count > 0 { noteOwnerUse() } }
        }
    }

    private var firstReadActions: some View {
        VStack(spacing: 8) {
            Button { showPrivateDesk = true } label: {
                HStack(spacing: 10) {
                    Text("Open private desk")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
            }
            .buttonStyle(PrimaryButtonStyle(ink: KeaBrand.ink, fill: KeaBrand.ice))
            .accessibilityIdentifier("onboarding.privateDesk")
            .accessibilityHint("Opens your research or lets you connect a private workspace")

            // Real company profiles with no setup, kept in the bottom bar at every text size.
            Button(action: browseCompanies) {
                HStack(spacing: 10) {
                    // At accessibility sizes the icon would split the label mid-word.
                    if !typeSize.isAccessibilitySize { Image(systemName: "list.bullet").accessibilityHidden(true) }
                    Text("Browse companies")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.kea(.body, weight: .semibold))
                .foregroundStyle(KeaBrand.ice)
                .padding(.horizontal, 20)
                .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                .frame(maxWidth: .infinity, minHeight: 50)
                .overlay(RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 20 : 25, style: .continuous)
                    .strokeBorder(KeaBrand.welcomeRule, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("onboarding.browseCompanies")
            .accessibilityHint("Opens real company profiles and their SEC filings, without connecting anything")

            if !typeSize.isAccessibilitySize { secondaryActions }
        }
        .padding(.horizontal, 24)
        .padding(.top, typeSize.isAccessibilitySize ? 10 : 18)
        .padding(.bottom, typeSize.isAccessibilitySize ? 6 : 12)
        .readableWidth(600)
        .background(KeaBrand.welcomeShadow)
        .overlay(alignment: .top) {
            Rectangle().fill(KeaBrand.welcomeRule).frame(height: 1).accessibilityHidden(true)
        }
    }

    private var secondaryActions: some View {
        VStack(spacing: 3) {
            Button(action: exploreSampleResearch) {
                Text("Explore a fictional sample")
                    .font(.kea(.subheadline, weight: .semibold))
                    .foregroundStyle(KeaBrand.ice)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("onboarding.exploreSampleResearch")
            .accessibilityHint("Opens a sample research brief without setup")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { optionalActions }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 0) { optionalActions }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var optionalActions: some View {
        Button { showCompanies = true } label: {
            Text("Feed companies").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
            .font(.kea(.subheadline, weight: .medium))
            .foregroundStyle(KeaBrand.welcomeMuted)
            .frame(minHeight: 44)
            .accessibilityIdentifier("onboarding.chooseCompanies")
            .accessibilityHint("Chooses companies for the sample and public research feed. Your private desk keeps its own companies.")
        Button { showConnection = true } label: {
            Text("Connect public feed").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
            .font(.kea(.subheadline, weight: .medium))
            .foregroundStyle(KeaBrand.welcomeMuted)
            .frame(minHeight: 44)
            .accessibilityIdentifier("onboarding.connectResearch")
            .accessibilityHint("Connects the separate public research feed. To open your own private research, use Private desk.")
    }

    private var companyChoices: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Make it yours, when you want.")
                        .font(.kea(.title2, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose companies to organize your reading. You can change them later. Sample scenarios remain fictional.")
                        .font(.kea(.subheadline))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(store.companies) { company in
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(company.name).font(.kea(.body, weight: .medium)).foregroundStyle(Palette.ink)
                                Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer(minLength: 8)
                            FollowButton(isFollowing: store.isFollowing(company.symbol), name: company.name, compact: true) {
                                store.toggleCompany(company)
                            }
                        }
                        .surface(padding: 12)
                    }
                }
                .padding(22)
                .readableWidth(600)
            }
            .canvasBackground()
            .navigationTitle("Companies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showCompanies = false }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    /// Finishes Welcome without configuring a feed or opening a session, and lands on the normal
    /// Companies tab, where each company page shows its sourced profile and original filings.
    private func browseCompanies() {
        router.companies = []
        router.show(.companies)
        store.completeOnboarding()
    }

    private func exploreSampleResearch() {
        store.exploreSamples()
        // A returning/incomplete setup may have no supported sample companies.
        // Seed one starter only for this explicit sample action, rather than
        // presenting an empty first feed or demanding a company-selection step.
        if !ResearchCompany.initial.contains(where: { store.symbols.contains($0.symbol) }),
           let starter = ResearchCompany.initial.first {
            store.toggleCompany(starter)
        }
        router.today = store.items.first.map { [Route.brief($0.id)] } ?? []
        router.show(.today)
        store.completeOnboarding()
    }
}
