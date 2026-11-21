// Regenerate Kea's brand exports with: xcrun swift scripts/render_brand.swift
import AppKit
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let brand = "brand/assets"
let web = "web/assets"
let catalog = "App/Assets.xcassets"

let evergreen = "#0C2119"
let darkEvergreen = "#090E0B"
let moss = "#BFD358"
let deepMoss = "#405624"
let ember = "#FE8756"
let deepEmber = "#BA421D"
let ivory = "#F6F1E5"

// The beak, eye cutout and underwing share an original drawing in 112 units.
let head = """
M12 97 C13 80 17 65 27 53 L20 55 C28 34 45 19 63 17
C75 16 85 22 87 31 C97 35 103 43 102 54 C102 61 99 68 94 72
C96 64 93 58 87 54 L80 50 C81 54 84 56 85 59
C73 58 63 63 56 73 C42 77 26 87 12 97 Z
M73 40 A5 5 0 1 0 63 40 A5 5 0 1 0 73 40 Z
"""
let underwing = "M30 97 C38 90 46 83 54 78 L59 76 C54 83 52 91 51 98 C44 96 38 96 30 97 Z"
let lettering = """
M0 5 H11 V29 L33 5 H47 L24 31 L48 63 H34 L17 39 L11 46 V63 H0 Z
M73 19 C87 19 96 29 96 43 V46 H63 C64 52 68 55 74 55
C79 55 82 53 84 50 H95 C92 59 84 64 74 64 C60 64 52 54 52 42
C52 29 61 19 73 19 Z M63 38 H85 C84 32 80 28 73 28 C68 28 64 32 63 38 Z
M123 19 C136 19 143 26 143 38 V63 H133 V58
C130 62 125 64 119 64 C110 64 103 59 103 51 C103 42 110 38 122 37 L132 36
C132 30 129 28 123 28 C118 28 115 30 114 34 H104 C105 25 112 19 123 19 Z
M132 44 L123 45 C116 46 114 48 114 51 C114 54 117 56 121 56
C128 56 132 52 132 47 Z
"""

func bird(_ plume: String, _ wing: String) -> String {
    """
    <path fill="\(plume)" fill-rule="evenodd" d="\(head)"/>
    <path fill="\(wing)" d="\(underwing)"/>
    """
}

func wordmark(_ plume: String, _ wing: String, _ word: String) -> String {
    """
    \(bird(plume, wing))
    <path transform="translate(123 23)" fill="\(word)" fill-rule="evenodd" d="\(lettering)"/>
    """
}

func document(width: Int, height: Int, artwork: String) -> String {
    """
    <svg xmlns="http://www.w3.org/2000/svg" width="\(width)" height="\(height)" viewBox="0 0 \(width) \(height)">
    \(artwork)
    </svg>

    """
}

func icon(_ background: String, _ plume: String, _ wing: String, radius: Int = 0) -> String {
    """
    <rect width="1024" height="1024" rx="\(radius)" fill="\(background)"/>
    <g transform="translate(103 101) scale(7.15)">\(bird(plume, wing))</g>
    """
}

func save(_ relativePath: String, _ bytes: Data) throws {
    let destination = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try bytes.write(to: destination, options: .atomic)
}

func svg(_ relativePath: String, _ source: String) throws {
    try save(relativePath, Data(source.utf8))
}

func png(_ relativePath: String, _ source: String, width: Int, height: Int, opaque: Bool = false, grayscale: Bool = false) throws {
    let spaceName = grayscale ? CGColorSpace.genericGrayGamma2_2 : CGColorSpace.sRGB
    let rgbAlpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    let alpha: CGImageAlphaInfo = grayscale ? .none : rgbAlpha
    guard let vector = NSImage(data: Data(source.utf8)),
          let space = CGColorSpace(name: spaceName),
          let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * (grayscale ? 1 : 4), space: space, bitmapInfo: alpha.rawValue
          ) else {
        throw CocoaError(.fileWriteUnknown)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    vector.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    let bytes = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    try save(relativePath, bytes as Data)
}

let darkSurfaceLogo = document(width: 274, height: 112, artwork: wordmark(moss, ember, ivory))
let lightSurfaceLogo = document(width: 274, height: 112, artwork: wordmark(deepMoss, deepEmber, evergreen))
let darkSurfaceMark = document(width: 112, height: 112, artwork: bird(moss, ember))
let lightSurfaceMark = document(width: 112, height: 112, artwork: bird(deepMoss, deepEmber))
let defaultIcon = document(width: 1024, height: 1024, artwork: icon(evergreen, moss, ember))
let darkIcon = document(width: 1024, height: 1024, artwork: icon(darkEvergreen, moss, ember))
let tintedIcon = document(width: 1024, height: 1024, artwork: icon("#101010", "#F1F1F1", "#ABABAB"))

try svg("\(brand)/kea-mark-on-dark.svg", darkSurfaceMark)
try svg("\(brand)/kea-mark-on-light.svg", lightSurfaceMark)
try svg("\(brand)/kea-mark-ink.svg", document(width: 112, height: 112, artwork: bird(evergreen, evergreen)))
try svg("\(brand)/kea-mark-ivory.svg", document(width: 112, height: 112, artwork: bird(ivory, ivory)))
try svg("\(brand)/kea-wordmark-on-dark.svg", darkSurfaceLogo)
try svg("\(brand)/kea-wordmark-on-light.svg", lightSurfaceLogo)
try svg("\(brand)/kea-wordmark-ink.svg", document(width: 274, height: 112, artwork: wordmark(evergreen, evergreen, evergreen)))
try svg("\(brand)/kea-wordmark-ivory.svg", document(width: 274, height: 112, artwork: wordmark(ivory, ivory, ivory)))
try svg("\(brand)/kea-app-icon.svg", defaultIcon)
try png("\(brand)/kea-mark-on-dark.png", darkSurfaceMark, width: 448, height: 448)
try png("\(brand)/kea-mark-on-light.png", lightSurfaceMark, width: 448, height: 448)
try png("\(brand)/kea-wordmark-on-light.png", lightSurfaceLogo, width: 1096, height: 448)
try png("\(brand)/kea-wordmark-on-dark.png", darkSurfaceLogo, width: 1096, height: 448)

try svg("\(catalog)/KeaWordmark.imageset/MarkOnLight.svg", lightSurfaceLogo)
try svg("\(catalog)/KeaWordmark.imageset/MarkOnDark.svg", darkSurfaceLogo)
try png("\(catalog)/AppIcon.appiconset/AppIcon.png", defaultIcon, width: 1024, height: 1024, opaque: true)
try png("\(catalog)/AppIcon.appiconset/AppIconDark.png", darkIcon, width: 1024, height: 1024, opaque: true)
try png("\(catalog)/AppIcon.appiconset/AppIconTinted.png", tintedIcon, width: 1024, height: 1024, grayscale: true)

try svg("\(web)/kea-wordmark-on-dark.svg", darkSurfaceLogo)
try svg("\(web)/kea-wordmark-on-light.svg", lightSurfaceLogo)
let favicon = document(width: 1024, height: 1024, artwork: icon(evergreen, moss, ember, radius: 190))
try svg("\(web)/favicon.svg", favicon)
try png("\(web)/favicon.png", favicon, width: 32, height: 32)
try png("\(web)/apple-touch-icon.png", defaultIcon, width: 180, height: 180, opaque: true)

let social = document(width: 1200, height: 630, artwork: """
<rect width="1200" height="630" fill="\(evergreen)"/>
<path d="M728 630 L1200 292 V630 Z" fill="#152E22"/>
<path d="M860 630 L1200 399 V630 Z" fill="#1A3828"/>
<g transform="translate(737 135) scale(3.5)">\(bird(moss, ember))</g>
<path transform="translate(96 165) scale(2.6)" fill="\(ivory)" fill-rule="evenodd" d="\(lettering)"/>
<text x="96" y="388" fill="\(ivory)" font-size="49" font-family="Avenir Next, sans-serif" font-weight="600">See what changed.</text>
<text x="98" y="442" fill="#BECCBC" font-size="26" font-family="Avenir Next, sans-serif">Private investing research for iPhone</text>
""")
try svg("\(brand)/kea-social.svg", social)
try png("\(brand)/kea-social.png", social, width: 1200, height: 630, opaque: true)

let board = document(width: 1440, height: 900, artwork: """
<rect width="1440" height="900" fill="#080F0C"/>
<rect x="36" y="36" width="1368" height="375" rx="16" fill="\(evergreen)"/>
<g transform="translate(118 68) scale(2.7)">\(wordmark(moss, ember, ivory))</g>
<text x="945" y="187" fill="\(ivory)" font-family="Avenir Next, sans-serif" font-weight="600" font-size="39">See what changed.</text>
<text x="946" y="228" fill="#BECCBC" font-family="Avenir Next, sans-serif" font-size="20">Private investing research for iPhone</text>
<rect x="36" y="431" width="523" height="433" rx="16" fill="\(ivory)"/>
<g transform="translate(96 512) scale(1.48)">\(wordmark(deepMoss, deepEmber, evergreen))</g>
<g fill="\(evergreen)" font-family="Avenir Next, sans-serif">
  <text x="102" y="775" font-weight="600" font-size="27">Kea on light</text>
  <text x="103" y="812" font-size="18">Hooked bill, cutout eye, orange underwing</text>
</g>
<rect x="579" y="431" width="467" height="433" rx="16" fill="#14251D"/>
<g transform="translate(675 489) scale(0.266)">\(icon(evergreen, moss, ember, radius: 220))</g>
<text x="813" y="818" text-anchor="middle" fill="\(ivory)" font-family="Avenir Next, sans-serif" font-size="21">iPhone icon</text>
<rect x="1066" y="431" width="338" height="433" rx="16" fill="#111D17"/>
<g font-family="Avenir Next, sans-serif" font-size="21">
  <rect x="1098" y="475" width="72" height="64" rx="6" fill="\(evergreen)" stroke="#54685D"/>
  <text x="1190" y="514" fill="\(ivory)">Evergreen</text>
  <rect x="1098" y="565" width="72" height="64" rx="6" fill="\(moss)"/>
  <text x="1190" y="604" fill="\(ivory)">Moss</text>
  <rect x="1098" y="655" width="72" height="64" rx="6" fill="\(ember)"/>
  <text x="1190" y="694" fill="\(ivory)">Underwing</text>
  <rect x="1098" y="745" width="72" height="64" rx="6" fill="\(ivory)"/>
  <text x="1190" y="784" fill="\(ivory)">Ivory</text>
</g>
""")
try svg("\(brand)/kea-brand-preview.svg", board)
try png("\(brand)/kea-brand-preview.png", board, width: 1440, height: 900, opaque: true)
print("Rendered Kea brand assets.")
