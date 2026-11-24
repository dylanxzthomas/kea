#if canImport(UIKit)
import SwiftUI

/// A compact shortcut card (the reference home's glance cards, the Cosmos board's small bento tiles):
/// an icon, a title and what it opens. It shows no figure of its own.
struct KeaGlanceCard: View {
    let title: String
    let detail: String
    let symbol: String
    var width: CGFloat = 150
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.focus)
                    .frame(height: 22, alignment: .leading)   // one icon slot, so titles share a baseline
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: width, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background { shape.fill(Palette.surface) }
            .overlay { shape.strokeBorder(Palette.raised, lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// A horizontal rail of glance cards that bleeds past the page edge, signalling it scrolls.
struct KeaGlanceRail<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Equal heights, content from the top, however the titles and details wrap.
            HStack(alignment: .top, spacing: 10) { content }
                .fixedSize(horizontal: false, vertical: true)
        }
        .scrollClipDisabled()
    }
}
#endif
