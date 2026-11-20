import SwiftUI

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
                    Text(sourceLabel ?? "Selected SEC filing").font(.footnote).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let filedAt {
                    Text("Source date \(ResearchDate.displayWithTimeZone(filedAt))")
                        .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let entry {
                status(entry.current)
            } else if OwnerResearchJobStore.key(company: company, filingID: filingID, previousVersionID: previousVersionID) == nil {
                Text("This filing's identity could not be verified. Read the original filing or the company's existing research.")
                    .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
                Text("Checking whether private research is available…").font(.footnote).foregroundStyle(Palette.muted)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
        case .enabled:
            Text("Uses your private research allowance. Creates an AI draft to inspect and save separately.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button("Create a private brief from this filing") {
                store.create(company: company, filingID: filingID, previousVersionID: previousVersionID)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!store.canCreate(company: company, filingID: filingID, previousVersionID: previousVersionID))
            .accessibilityHint("Submits one explicit research request for this filing. It uses the private research allowance.")
            if !store.canCreate(company: company, filingID: filingID, previousVersionID: previousVersionID) {
                Text("This connection has reached its local request limit. Existing briefs and original filings remain available.")
                    .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        case .disabled:
            Text("This connection offers stored research only. You can read an existing brief or the original filing.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button("Check research availability") { store.prepare(force: true) }.buttonStyle(SecondaryButtonStyle())
            originalAction
        case .failed(let message):
            Text(message).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Text(resultDetail(result)).font(.footnote).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Private · AI-written · not reviewed · unpublished")
                        .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Text("Source evaluated \(ResearchDate.displayWithTimeZone(result.sourceCheckedAt))")
                        .font(.caption).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Button("Read the private brief") { didComplete(result) }.buttonStyle(PrimaryButtonStyle())
                        .accessibilityHint("Opens this exact research version. Your earlier saved versions remain separate.")
                }
            }
        case .notSent(let message):
            problem(message)
            Text("The server may already have this request. Sending again uses its original identity.")
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            originalAction
        case .failed(let error), .blocked(let error):
            problem(error.message)
            if error.code == "needs_source_selection" {
                Text("This server needs a supported source selection for this filing. You can still read the original or an existing brief.")
                    .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Text("No automatic retry was made. A new request may use your research allowance if the server can run it.")
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
                Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
            }.frame(minHeight: 44).accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
            Text("You can keep reading. This request stays available in this connection.")
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func problem(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
        case .changedSourceSnapshot: "Updated source, new draft"
        case .sameSourceNewDraft: "New draft from the same filing"
        case .unchanged: "Existing private brief available"
        }
    }

    private func resultDetail(_ result: OwnerResearchJobResult) -> String {
        switch result.changeKind {
        case .initialResearch: "A source-backed draft is ready to inspect. It has not been published or approved."
        case .newFiling: "This draft uses a different filing from the earlier version you selected. Inspect its evidence to understand what changed."
        case .changedSourceSnapshot: "The source document differs from the one behind your earlier version. Inspect the new draft and its sources."
        case .sameSourceNewDraft: "This draft uses the same filing as your earlier version."
        case .unchanged: "The server returned an existing exact version. Its original research and source dates are retained."
        }
    }
}
