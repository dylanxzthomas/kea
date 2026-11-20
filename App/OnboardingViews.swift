import SwiftUI

/// First value comes before setup: one welcome can open a fictional brief.
/// Company selection and an existing research connection remain optional.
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
            // A returning owner: no fictional-sample Welcome again. Today carries the
            // private desk entry and, when there is one, "Continue" for the saved draft.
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
                    Wordmark().padding(.top, 8)

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Get to the research.")
                            .font(.largeTitle.weight(.semibold))
                            .tracking(-0.8)
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("A short brief gets you oriented. The evidence is one tap away.")
                            .font(.body)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    readingPreview

                    // At accessibility sizes only the primary action stays pinned; the optional
                    // actions and note scroll with the content so the welcome stays readable
                    // on narrow phones (the full inset covered ~80% of an iPhone 17e at AX5).
                    if typeSize.isAccessibilitySize { secondaryActions }

                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "arrow.up.right")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                        Text("Open a fictional sample to see how a brief works, or your private desk for your own research.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(24)
                .readableWidth(600)
            }
            .canvasBackground()
            .safeAreaInset(edge: .bottom, spacing: 0) { firstReadActions }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showCompanies) { companyChoices }
            .sheet(isPresented: $showConnection) {
                NavigationStack { ConnectionView(showCancel: true) }
            }
            // The owner's own unpublished drafts, reached without sample mode or Settings.
            // Closing a desk that was used lands on Today, where it keeps its own labeled
            // entry. Closing one that was only looked at returns here, to the ordinary first use.
            .fullScreenCover(isPresented: $showPrivateDesk, onDismiss: {
                if finishAtNextStart { finishForOwner() }
            }) { OwnerWorkspaceView() }
            .onChange(of: showPrivateDesk) { _, shown in
                // Someone who already has private saves is a returning owner as soon as they open it.
                if shown, !owner.saved.isEmpty { noteOwnerUse() }
            }
            .onChange(of: owner.isConnected) { _, connected in if connected { noteOwnerUse() } }
            .onChange(of: owner.saved.count) { _, count in if count > 0 { noteOwnerUse() } }
        }
    }

    private var readingPreview: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .accessibilityHidden(true)
                Text("Inside a research brief")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }

            Text("Growth is only part of the story.")
                .font(.title2.weight(.semibold))
                .tracking(-0.4)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)

            Text("Explore how a brief separates what was reported from what it might mean. Read the original evidence without losing your place.")
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle().fill(Palette.hairline).frame(height: 1).accessibilityHidden(true)

            Label("Fictional learning example", systemImage: "flask")
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.muted)
            Text("The sample uses invented company scenarios and evidence. It is not real company research.")
                .font(.caption)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .surface(padding: 22)
        .accessibilityElement(children: .contain)
    }

    private var firstReadActions: some View {
        VStack(spacing: 12) {
            Button(action: exploreSampleResearch) {
                HStack(spacing: 10) {
                    Text("Explore sample research")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("onboarding.exploreSampleResearch")
            .accessibilityHint("Opens a fictional research brief immediately. No setup is required.")

            if !typeSize.isAccessibilitySize { secondaryActions }
        }
        .padding(.horizontal, 24)
        .padding(.top, typeSize.isAccessibilitySize ? 10 : 18)
        .padding(.bottom, typeSize.isAccessibilitySize ? 6 : 12)
        .readableWidth(600)
        .background(Palette.canvas)
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.hairline).frame(height: 1).accessibilityHidden(true)
        }
    }

    /// Real research first: the private desk sits directly under the sample button, then the
    /// optional public-feed setup, then a caption that names the sample it describes.
    private var secondaryActions: some View {
        VStack(spacing: 12) {
            privateDeskEntry
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { optionalActions }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 0) { optionalActions }
            }
            Text("Sample research is fictional and needs no account or connection. The public feed is separate from your private desk.")
                .font(.caption2)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// Separate from the fictional sample and labeled as private: real, unpublished, not reviewed.
    private var privateDeskEntry: some View {
        Button { showPrivateDesk = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "lock.doc").foregroundStyle(Palette.caution).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Private desk").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Text("Your own unpublished AI drafts · not reviewed")
                        .font(.caption).foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.privateDesk")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Private desk. Your own unpublished AI drafts, not reviewed.")
        .accessibilityHint("Opens your private workspace, where you can connect with a session file")
    }

    @ViewBuilder
    private var optionalActions: some View {
        Button { showCompanies = true } label: {
            Text("Feed companies").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Palette.muted)
            .frame(minHeight: 44)
            .accessibilityIdentifier("onboarding.chooseCompanies")
            .accessibilityHint("Chooses companies for the sample and public research feed. Your private desk keeps its own companies.")
        Button { showConnection = true } label: {
            Text("Connect public feed").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Palette.muted)
            .frame(minHeight: 44)
            .accessibilityIdentifier("onboarding.connectResearch")
            .accessibilityHint("Connects the separate public research feed. To open your own private research, use Private desk.")
    }

    private var companyChoices: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Make it yours, when you want.")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose companies to organize your reading. You can change them later. Sample scenarios remain fictional.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(store.companies) { company in
                        HStack(spacing: 14) {
                            Text(company.symbol)
                                .font(.mono(.subheadline, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                                .frame(width: 62, height: 46)
                                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .accessibilityHidden(true)
                            Text(company.name).font(.body.weight(.medium)).foregroundStyle(Palette.ink)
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
