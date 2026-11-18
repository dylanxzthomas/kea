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
                        SectionStatusView(status: .unavailable, title: "Evidence \(selectedID) isn't in this brief", message: "The citation doesn't match a supplied source. No replacement was shown.")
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
        .onChange(of: selectedID) { _, id in if !id.isEmpty { onViewed(id) } }
    }

    private var picker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(brief.sources) { item in
                    FilterChip(title: item.id, isSelected: item.id == selectedID) { selectedID = item.id }
                        .accessibilityLabel("Source \(item.id): \(item.title)")
                }
            }
        }
    }

    @ViewBuilder private func content(_ source: ResearchEvidence) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Kicker(text: "Source \(source.id)", tint: Palette.accent)
            Text(source.title).font(.serif(.title2)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Label(brief.isDemo ? "No real source · fictional" : source.ownerLabel, systemImage: brief.isDemo ? "flask" : "building.columns")
                .font(.footnote).foregroundStyle(brief.isDemo ? Palette.sample : Palette.muted)
        }

        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            GridRow {
                Kicker(text: "Published")
                Text(ResearchDate.displayWithTime(source.publishedAt)).font(.footnote).monospacedDigit()
            }
            GridRow {
                Kicker(text: "Retrieved")
                Text(ResearchDate.displayWithTime(source.retrievedAt)).font(.footnote).monospacedDigit()
            }
        }
        .foregroundStyle(Palette.ink)
        .accessibilityElement(children: .combine)

        VStack(alignment: .leading, spacing: 10) {
            Kicker(text: excerptKicker)
            Text(source.excerpt)
                .font(brief.isMetadataOnly ? .mono(.title3, weight: .semibold) : .serif(.body))
                .foregroundStyle(Palette.ink)
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(brief.isDemo ? Palette.sample : Palette.accent).frame(width: 3) }
        }
        .surface()

        NoticeView(text: scopeNote, symbol: brief.isDemo ? "flask" : "ruler", tone: brief.isDemo ? .sample : .neutral)

        let citing = brief.claims(citing: source.id)
        if !citing.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(kicker: "How it's used", title: "Cited by")
                ForEach(Array(citing.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 4) {
                        Kicker(text: item.section, tint: item.claim.isFact ? Palette.ink : Palette.accent)
                        Text(item.claim.text).font(.subheadline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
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
                Text("There is no original document for fictional evidence.").font(.subheadline).foregroundStyle(Palette.muted)
            } else if !linksEnabled {
                Text("Links in synthetic fixtures are disabled.").font(.subheadline).foregroundStyle(Palette.muted)
            } else if let url = URL(string: source.url), url.scheme == "https" {
                SafariLinkButton(title: "Open original", url: url)
                Text("Opens in an in-app browser. Close it to come back to this sheet and your place in the brief.")
                    .font(.caption).foregroundStyle(Palette.muted)
                Text(source.url).font(.mono(.caption2)).foregroundStyle(Palette.muted).textSelection(.enabled)
            } else {
                Text("The source link isn't a secure web address, so it isn't opened.").font(.subheadline).foregroundStyle(Palette.muted)
            }
        }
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
        case .metadataOnly: "This is a field from SEC filing metadata, not a passage from the filing. The document hasn't been read."
        case .sourceExcerpt: "Excerpt supplied by the research service. Its location in the document wasn't provided, so no page or paragraph is shown. Read the surrounding text in the original before relying on it."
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
        Button { presented = true } label: {
            Label(title, systemImage: "safari")
        }
        .buttonStyle(LinkButtonStyle(prominent: prominent))
        .fullScreenCover(isPresented: $presented) {
            SafariView(url: url).ignoresSafeArea()
        }
        .accessibilityHint("Opens \(url.host ?? "the source") in an in-app browser")
    }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct LinkButtonStyle: ButtonStyle {
    let prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        if prominent { PrimaryButtonStyle().makeBody(configuration: configuration) }
        else { SecondaryButtonStyle().makeBody(configuration: configuration) }
    }
}
