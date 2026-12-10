//
//  StatePreviewViews.swift
//  Kea
//
//  DEBUG-only gallery that renders the synthetic contract fixtures (contracts/fixtures) through the real
//  feed card, reader and evidence components, so connected-feed states can be reviewed without a server.
//  Not compiled into Release.
//  Design: docs/design/ios-app.md
//

#if DEBUG
import SwiftUI

/// Debug-only gallery rendering the canonical synthetic contract fixtures through the real
/// card/reader/evidence components, so connected-mode states (metadata-only, partial errors,
/// empty error, source excerpt) can be reviewed without a server. Everything here is labeled
/// synthetic, read-only, untracked and never enters the store.
struct StatePreviewGallery: View {
    var body: some View {
        List {
            Section {
                Text("These wrap payloads in `{fixture_description, payload}`. Only the payload is rendered, under the fixture's own description. Accession numbers, dates and text are invented.")
                    .font(.kea(.footnote)).foregroundStyle(.secondary)
            }
            ForEach(ContractFixture.all) { fixture in
                switch Result(catching: { try fixture.decode() }) {
                case .success(let envelope):
                    NavigationLink { StatePreviewFeed(name: fixture.name, envelope: envelope) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fixture.name).font(.mono(.subheadline, weight: .semibold))
                            Text("mode \(envelope.payload.mode.rawValue) · \(envelope.payload.items.count) items · \(envelope.payload.warnings.count) warnings")
                                .font(.kea(.caption)).foregroundStyle(.secondary).monospacedDigit()
                            validation(envelope)
                        }
                    }
                case .failure(let error):
                    Label("\(fixture.name) failed to decode: \(error.localizedDescription)", systemImage: "xmark.octagon").foregroundStyle(Palette.caution)
                }
            }
        }
        .navigationTitle("Contract states")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func validation(_ envelope: ResearchFixtureEnvelope) -> some View {
        switch Result(catching: { try ResearchFeedValidator.validate(envelope.payload, requestedMode: envelope.payload.mode) }) {
        case .success: Label("Passes app validation", systemImage: "checkmark.seal").font(.kea(.caption2)).foregroundStyle(Palette.accent)
        case .failure(let error): Label(error.localizedDescription, systemImage: "xmark.seal").font(.kea(.caption2)).foregroundStyle(Palette.caution)
        }
    }
}

/// One fixture's briefs rendered as a feed, opening the normal reader.
struct StatePreviewFeed: View {
    let name: String
    let envelope: ResearchFixtureEnvelope
    @State private var selected: ResearchBrief?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                NoticeView(text: "SYNTHETIC CONTRACT FIXTURE · \(name). \(envelope.fixtureDescription)", symbol: "testtube.2", tone: .sample)
                Kicker(text: "Payload mode · \(envelope.payload.mode.rawValue) · generated \(ResearchDate.displayWithTime(envelope.payload.generatedAt))")
                ForEach(envelope.payload.warnings, id: \.self) { NoticeView(text: $0, symbol: "exclamationmark.triangle", tone: .caution) }
                if envelope.payload.items.isEmpty {
                    SectionStatusView(status: .empty, title: "No items in this payload", message: "This is how a connected refresh with only warnings renders: warnings stay visible and nothing is substituted.")
                }
                ForEach(envelope.payload.items) { brief in
                    BriefCard(brief: brief, openBrief: { selected = brief })
                }
            }
            .padding(18)
            .readableWidth()
        }
        .canvasBackground()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selected) { brief in
            BriefReader(brief: brief, context: .preview(envelope.fixtureDescription))
        }
    }
}
#endif
