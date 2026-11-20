// Authored geometry; the production OwnerReaderLayout declaration is injected verbatim.
// This is not a SwiftUI gesture or device-performance check.
@main struct OwnerReaderLayoutCheck {
    static func main() async {
        var checks = 0
        func check(_ ok: Bool, _ label: String) { precondition(ok, label); checks += 1 }
        let order = ["top", "comparisons", "interpretation", "facts", "questions", "sources", "next", "record", "end"]
        let layout = OwnerReaderLayout()
        check(layout.section(in: order) == nil, "Unmeasured layout names no section")
        // Content-space tops: header 0, hero 260, interpretation 620, facts 1000 (after a long table), ...
        layout.tops = ["top": 0, "comparisons": 260, "interpretation": 620, "facts": 1000, "questions": 2600, "sources": 2900, "record": 3200, "end": 3500]
        layout.viewportTop = 44; layout.viewportBottom = 760; layout.contentBottom = 44 + 12 + 3560
        func scrolled(_ y: CGFloat) { layout.contentTop = 44 + 12 - y; layout.contentBottom = 44 + 12 - y + 3560 }
        scrolled(0); check(layout.section(in: order) == "top", "At rest the header is the section")
        scrolled(-80); check(layout.section(in: order) == "top", "Pulled down past the top is still the top")
        scrolled(200); check(layout.section(in: order) == "top", "Hero visible but header still spans the line")
        scrolled(260 + 12); check(layout.section(in: order) == "comparisons", "Hero scrolled exactly to the top is the hero")
        // FABLE-18 case: interpretation chips mid-screen, next heading visible in the lower half.
        scrolled(1000 + 12 - 400); check(layout.section(in: order) == "interpretation", "Next heading visible lower down does not take the section")
        check(layout.offset(of: "facts") == 400, "Offset is measured from the strip")
        scrolled(1000 + 12 - 30); check(layout.section(in: order) == "interpretation", "A gap above the next heading keeps the preceding section")
        scrolled(1000 + 12 - 24); check(layout.section(in: order) == "facts", "A heading within the line's allowance is its section")
        // Restoring a section puts its top at the strip: the same section must be read back.
        for id in order where id != "next" {
            scrolled(layout.tops[id]! + 12)
            check(layout.section(in: order) == id, "Restored \(id) reads back as \(id)")
        }
        scrolled(1000); check(!layout.atEnd, "Mid-draft is not the end")
        scrolled(3560 + 12 + 40 - (760 - 44)); check(layout.atEnd, "Content end on screen is the end")
        check(layout.section(in: order) == "sources", "At the end, the section spanning the line is kept")
        // Coalescing: many changes before the consumer runs are one event; a new listener ends the old stream.
        let first = layout.listen()
        for _ in 0..<10 { layout.changed() }
        var seen = 0
        let second = layout.listen()
        for await _ in first { seen += 1 }
        check(seen == 1, "Changes in one pass are one event and an earlier stream ends")
        layout.changed(); layout.changed()
        var iterator = second.makeAsyncIterator()
        _ = await iterator.next()
        checks += 1
        layout.pendingAnchor = "facts"; layout.current = "facts"; layout.resumed = "facts"; layout.returningToTop = true
        layout.begin("v2", restoring: "interpretation")
        check(layout.version == "v2" && layout.restoreTarget == "interpretation" && !layout.restored && layout.current == "top" && layout.resumed == nil && layout.pendingAnchor == nil && !layout.returningToTop, "Another version starts from nothing")
        layout.visible = true; layout.foreground = true; layout.covered = false
        check(!layout.tracking && layout.inFront, "Nothing is recorded while a saved section is still to be shown")
        layout.begin("v3", restoring: nil)
        check(layout.tracking, "A draft with no saved section is followed at once")
        layout.covered = true; check(!layout.tracking && !layout.inFront, "A sheet over the reader stops recording")
        layout.covered = false; layout.foreground = false; check(!layout.tracking, "An inactive app stops recording")
        print("PASS: \(checks) reading-section cases; authored geometry, no app/simulator.")
    }
}
