//
//  OwnerResearchJobViews.swift
//  Kea
//
//  Controls that let the owner request new research on a filing or company source
//  (`OwnerFilingResearchAction`, `OwnerResearchJobAction`) and show the job's progress and result.
//  State lives in OwnerResearchJobStore; nothing is submitted until the inner Create button is tapped.
//  Design: docs/design/analyst.md
//  Design: docs/ui/company.md
//

import SwiftUI

/// A filing notice or company source opts in to the same session-owned request.
/// Expanding this control can read free availability; only its inner Create button
/// submits research. The selected baseline stays attached to an existing request.
struct OwnerFilingResearchAction: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.ownerNavigate) private var navigate
    @Environment(\.ownerSyntheticFixture) private var fixture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let company: ResearchCompany
    let filingID: String
    var sourceLabel: String? = nil
    var filedAt: String? = nil
    var originalURL: URL? = nil
    @State private var expanded = false
    @State private var showOriginal = false

    private var original: URL? {
        guard fixture == nil, let originalURL, originalURL.scheme == "https", originalURL.host == "www.sec.gov" else { return nil }
        return originalURL
    }

    var body: some View {
        if fixture == nil, let selection = owner.researchSelection(symbol: company.symbol, filingID: filingID) {
            let session = owner.sessionID
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withMotion(Motion.disclose, reduceMotion: reduceMotion) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text("Research this filing").font(.kea(.footnote, weight: .semibold))
                        Image(systemName: "chevron.down").font(.kea(.caption2, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0)).accessibilityHidden(true)
                    }.foregroundStyle(Palette.ink).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows the option to create a brief or the status of an existing request")
                if expanded {
                    OwnerResearchJobAction(company: company, filingID: selection.filingID,
                        sourceLabel: sourceLabel, filedAt: filedAt, previousVersionID: selection.previousVersionID,
                        store: owner.researchJobs, didComplete: { result in
                            guard owner.isConnected, owner.sessionID == session else { return }
                            navigate?(.draft(symbol: company.symbol, versionID: result.versionId, preferSaved: false))
                        }, originalSourceAction: original == nil ? nil : { showOriginal = true })
                        .transition(Motion.disclosure(reduceMotion: reduceMotion))
                }
            }
            .fullScreenCover(isPresented: $showOriginal) {
                if let original { SafariView(url: original).ignoresSafeArea() }
            }
        }
    }
}

/// Explicit research creation for a selected filing. The parent owns the research store for
/// the owner session, so closing/reopening a company or filing panel keeps the same request.
/// The completion closure is a Read action only; it is never called merely when work finishes.
struct OwnerResearchJobAction: View {
    let company: ResearchCompany
    let filingID: String
    var sourceLabel: String? = nil
    var filedAt: String? = nil
    let previousVersionID: String?
    @ObservedObject var store: OwnerResearchJobStore
    let didComplete: (OwnerResearchJobResult) -> Void
    var originalSourceAction: (() -> Void)? = nil

    private var entry: OwnerResearchJobStore.Entry? {
        store.entry(company: company, filingID: filingID, previousVersionID: previousVersionID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Research this filing").font(.display(.title3)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(company.symbol).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(sourceLabel ?? "Selected SEC filing").font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let filedAt {
                    Text("Source date \(ResearchDate.displayWithTimeZone(filedAt))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let entry {
                status(entry.current)
            } else if OwnerResearchJobStore.key(company: company, filingID: filingID, previousVersionID: previousVersionID) == nil {
                Text("This filing's identity could not be verified. Read the original filing or the company's existing research.")
                    .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                originalAction
            } else {
                availability
            }
        }
        .onAppear { store.prepare() } // capability GET only, never submission
    }

    @ViewBuilder private var availability: some View {
        switch store.availability {
        case .unknown, .checking:
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text("Checking whether private research is available…").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
        case .enabled:
            Text("Uses your research allowance to prepare a private brief with citations.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button("Create a private brief from this filing") {
                store.create(company: company, filingID: filingID, previousVersionID: previousVersionID)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!store.canCreate(company: company, filingID: filingID, previousVersionID: previousVersionID))
            .accessibilityHint("Submits one explicit research request for this filing. It uses the private research allowance.")
            if !store.canCreate(company: company, filingID: filingID, previousVersionID: previousVersionID) {
                Text("This connection has reached its local request limit. Existing briefs and original filings remain available.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        case .disabled:
            Text("This connection offers stored research only. You can read an existing brief or the original filing.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button("Check research availability") { store.prepare(force: true) }.buttonStyle(SecondaryButtonStyle())
            originalAction
        case .failed(let message):
            Text(message).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button("Check research availability") { store.prepare(force: true) }.buttonStyle(SecondaryButtonStyle())
            originalAction
        }
    }

    @ViewBuilder private func status(_ attempt: OwnerResearchJobStore.Attempt) -> some View {
        switch attempt.phase {
        case .sending:
            pending("Submitting your research request…")
        case .queued:
            pending("Research request queued")
        case .running:
            pending("Preparing your private brief…")
        case .ready:
            if let result = attempt.result {
                VStack(alignment: .leading, spacing: 8) {
                    Label(resultTitle(result), systemImage: "doc.text")
                        .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(resultDetail(result)).font(.kea(.footnote)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Private · AI-generated · review unverified")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Text("Source evaluated \(ResearchDate.displayWithTimeZone(result.sourceCheckedAt))")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Button("Read the private brief") { didComplete(result) }.buttonStyle(PrimaryButtonStyle())
                        .accessibilityHint("Opens this exact research version. Your earlier saved versions remain separate.")
                }
            }
        case .notSent(let message):
            problem(message)
            Text("The server may already have this request. Sending again uses its original identity.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button("Send the same request again") {
                store.resend(company: company, filingID: filingID, previousVersionID: previousVersionID)
            }.buttonStyle(SecondaryButtonStyle())
            originalAction
        case .lostContact(let message):
            problem(message)
            checkStatus
            originalAction
        case .stillPending:
            problem("This request is still pending. Checking its status does not submit another research attempt.")
            checkStatus
            originalAction
        case .rejected(let message):
            problem(message)
            if attempt.jobID != nil { checkStatus }
            Text("Its request identity is kept. No replacement request was submitted.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            originalAction
        case .failed(let error), .blocked(let error):
            problem(error.message)
            if error.code == "needs_source_selection" {
                Text("This server needs a supported source selection for this filing. You can still read the original or an existing brief.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Text("No automatic retry was made. A new request may use your research allowance if the server can run it.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button("Request again") {
                store.requestAgain(company: company, filingID: filingID, previousVersionID: previousVersionID)
            }.buttonStyle(SecondaryButtonStyle())
                .disabled(store.availability != .enabled)
            originalAction
        }
    }

    private func pending(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(text).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
            }.frame(minHeight: 44).accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
            Text("You can keep reading. This request stays available in this connection.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func problem(_ text: String) -> some View {
        Text(text).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var checkStatus: some View {
        Button("Check request status") {
            store.checkAgain(company: company, filingID: filingID, previousVersionID: previousVersionID)
        }.buttonStyle(SecondaryButtonStyle())
    }

    @ViewBuilder private var originalAction: some View {
        if let originalSourceAction {
            Button("Read the original filing", action: originalSourceAction).buttonStyle(SecondaryButtonStyle())
        }
    }

    private func resultTitle(_ result: OwnerResearchJobResult) -> String {
        switch result.changeKind {
        case .initialResearch: "Private brief ready"
        case .newFiling: "Research from a different filing"
        case .changedSourceSnapshot: "New brief from an updated source"
        case .sameSourceNewDraft: "New brief from the same filing"
        case .unchanged: "Existing private brief available"
        }
    }

    private func resultDetail(_ result: OwnerResearchJobResult) -> String {
        switch result.changeKind {
        case .initialResearch: "Read the finding and follow its citations to the source."
        case .newFiling: "Open the evidence to see what this filing reports."
        case .changedSourceSnapshot: "The source changed since your earlier version. Read the brief to see what it cites."
        case .sameSourceNewDraft: "Open the citations to review which passages this version uses."
        case .unchanged: "This keeps the original research and source dates."
        }
    }
}
