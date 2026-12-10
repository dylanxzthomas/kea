//
//  EvidenceViews.swift
//  Kea
//
//  The evidence sheet shown over the brief reader (`EvidenceSheet`), the in-app Safari wrapper and
//  links to original SEC filings (`CompactSECFilingLink`, `SafariLinkButton`). Shows only what the
//  service supplied for a source.
//  Design: docs/ui/today-and-updates.md
//

import SwiftUI
import SafariServices

/// Evidence sheet over the reader. Shows only what the service supplied: no passage anchors,
/// page numbers or replacement quotations are invented. Dismissal returns to the same
/// reading position because the reader underneath is never torn down.
struct EvidenceSheet: View {
    let brief: ResearchBrief
    let startID: String
    let linksEnabled: Bool
    let onViewed: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String = ""

    private var source: ResearchEvidence? { brief.evidence(selectedID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if brief.sources.count > 1 { picker }
                    if let source {
                        content(source)
                    } else {
                        SectionStatusView(status: .unavailable, title: "This citation isn't in this brief", message: "The citation doesn't match a supplied source. No replacement was shown.")
                        Button("Back to brief") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(20)
                .readableWidth(640)
            }
            .canvasBackground()
            .navigationTitle("Evidence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { if selectedID.isEmpty { selectedID = startID } }
        .onChange(of: selectedID) { _, id in if brief.evidence(id) != nil { onViewed(id) } }
    }

    private var picker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(brief.sources) { item in
                    FilterChip(title: brief.evidenceLabel(item.id), isSelected: item.id == selectedID) { selectedID = item.id }
                        .accessibilityLabel("Source \(brief.evidenceLabel(item.id)): \(item.title)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Evidence sources")
    }

    @ViewBuilder private func content(_ source: ResearchEvidence) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Kicker(text: "Source \(brief.evidenceLabel(source.id))")
            Text(source.title).font(.display(.title2)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Label(brief.isDemo ? "No real source · fictional" : source.ownerLabel, systemImage: brief.isDemo ? "flask" : "doc.text")
                .font(.kea(.footnote)).foregroundStyle(brief.isDemo ? Palette.sample : Palette.muted)
        }

        VStack(alignment: .leading, spacing: 12) {
            sourceDate("Published", value: source.publishedAt)
            sourceDate("Retrieved", value: source.retrievedAt)
        }
        .foregroundStyle(Palette.ink)

        VStack(alignment: .leading, spacing: 10) {
            Kicker(text: excerptKicker)
            Text(source.excerpt)
                .font(brief.isMetadataOnly ? .mono(.title3, weight: .semibold) : .body)
                .foregroundStyle(Palette.ink)
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(brief.isDemo ? Palette.sample : Palette.accent).frame(width: 3) }
        }
        .surface()

        Text(scopeNote).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)

        let citing = brief.claims(citing: source.id)
        if !citing.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(kicker: "How it's used", title: "Cited by")
                ForEach(Array(citing.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 4) {
                        Kicker(text: item.section == "Our analysis" ? "Our analysis · AI-assisted interpretation" : item.section,
                               tint: item.claim.isFact ? Palette.ink : Palette.accent)
                        if let comparisonID = item.comparisonID,
                           let comparison = brief.comparisons.first(where: { $0.id == comparisonID }) {
                            calculationBacklink(comparison, citing: source.id)
                        } else {
                            Text(item.claim.text).font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
                    .accessibilityElement(children: .combine)
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            Kicker(text: "Original")
            if brief.isDemo {
                Text("There is no original document for fictional evidence.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            } else if !linksEnabled {
                Text("Links in synthetic fixtures are disabled.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            } else if let url = URL(string: source.url), url.scheme == "https" {
                SafariLinkButton(title: "Open original", url: url)
                    .accessibilityLabel("Open original: \(source.title)")
                Text("Opens in an in-app browser. Close it to come back to this sheet and your place in the brief.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                Text(source.url).font(.mono(.caption2)).foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                Text("The source link isn't a secure web address, so it isn't opened.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            }
        }
    }

    /// A comparison backlink states which of its figures this source supports. It is a calculation
    /// from cited figures, not a quotation and not AI analysis; exact supplied strings only.
    private func calculationBacklink(_ comparison: ResearchComparison, citing evidenceID: String) -> some View {
        let roles = [("previous", comparison.previous), ("current", comparison.current)]
            .filter { $0.1.citations.contains { $0.evidenceId == evidenceID } }.map(\.0)
        let supports = roles.count == 2 ? "Supports both the previous and current figures." : "Supports the \(roles.first ?? "cited") figure."
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(comparison.current.metric): \(comparison.signedResult)% year over year")
                .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            ForEach([("Previous", comparison.previous), ("Current", comparison.current)], id: \.0) { role, figure in
                Text("\(role): \(figure.value) \(figure.scaleLabel), \(ResearchDate.display(figure.periodStart)) – \(ResearchDate.display(figure.periodEnd))")
                    .font(.kea(.footnote)).foregroundStyle(Palette.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(supports) Calculated from the figures, not quoted.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sourceDate(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Kicker(text: title)
            Text(ResearchDate.displayWithTime(value)).font(.kea(.footnote)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(ResearchDate.displayWithTime(value))")
    }

    private var excerptKicker: String {
        switch brief.coverageValue {
        case .metadataOnly: "Supplied metadata value"
        case .sourceExcerpt: "Supplied excerpt"
        case .illustrative, .none: "Fictional text"
        }
    }

    private var scopeNote: String {
        switch brief.coverageValue {
        case .metadataOnly: "Filing metadata only. The document itself has not been analyzed."
        case .sourceExcerpt: "Excerpt only. Open the original for the surrounding context. No page locator is available."
        case .illustrative, .none: "Invented for demonstration. It doesn't quote any real document or company."
        }
    }
}

/// Opens an https URL in SFSafariViewController so returning keeps the app's context.
struct SafariLinkButton: View {
    let title: String
    let url: URL
    var prominent = true
    @State private var presented = false
    var body: some View {
        let link = Button { presented = true } label: {
            Label(title, systemImage: "safari")
        }
        return Group {
            if prominent {
                link.buttonStyle(PrimaryButtonStyle())
            } else {
                link.buttonStyle(SecondaryButtonStyle())
            }
        }
        .fullScreenCover(isPresented: $presented) {
            SafariView(url: url).ignoresSafeArea()
        }
        .accessibilityHint("Opens \(url.host ?? "the source") in an in-app browser")
    }
}

/// `SFSafariViewController` for opening a source inside the app.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// Read an original from the private watch or company figures, then return to that exact view.
struct CompactSECFilingLink: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @State private var showingSource = false
    let title: String
    let url: URL
    var open: ((URL) -> Void)? = nil

    var body: some View {
        Button {
            if let open { open(url) }
            else { showingSource = true }
        } label: {
            Label(title, systemImage: "arrow.up.right")
                .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.focus)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the original SEC document")
        .fullScreenCover(isPresented: $showingSource) { SafariView(url: url).ignoresSafeArea() }
        .onChange(of: owner.sessionID) { _, _ in showingSource = false }
        .onChange(of: url) { _, _ in showingSource = false }
    }
}
