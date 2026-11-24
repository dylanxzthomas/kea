
/// Authored checks for Kea's type roles (CLAUDE-108): text-style sizes, Geist Sans faces and Geist Mono instances.
@main enum KeaTypeCheck {
    static func main() {
        let sizes: [(Font.TextStyle, CGFloat)] = [(.largeTitle, 34), (.title, 28), (.title2, 22), (.title3, 20), (.headline, 17), (.body, 17),
                                                  (.callout, 16), (.subheadline, 15), (.footnote, 13), (.caption, 12), (.caption2, 11)]
        for (style, points) in sizes { precondition(KeaType.points(style) == points, "\(style) is \(points) pt by default on iOS") }
        precondition(KeaType.textFace(.regular) == "Geist-Regular" && KeaType.textFace(.light) == "Geist-Light")
        precondition(KeaType.textFace(.thin) == "Geist-Light", "no static Thin cut: Light is the lightest bundled face")
        precondition(KeaType.textFace(.medium) == "Geist-SemiBold" && KeaType.textFace(.semibold) == "Geist-SemiBold",
                     "Medium has no static cut and keeps its emphasis")
        precondition(KeaType.textFace(.bold) == "Geist-Bold" && KeaType.textFace(.black) == "Geist-Bold")
        precondition(KeaType.monoFace(.medium) == "GeistMono-Medium" && KeaType.monoFace(.semibold) == "GeistMono-SemiBold")
        precondition(KeaType.monoFace(.regular) == "GeistMono-Regular" && KeaType.monoFace(.bold) == "GeistMono-Bold")
        print("Kea type checks passed.")
    }
}
