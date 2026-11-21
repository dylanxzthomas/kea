// Regenerate Kea's brand exports with: xcrun swift scripts/render_brand.swift
import AppKit
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let brand = "brand/assets"
let web = "web/assets"
let catalog = "App/Assets.xcassets"

let ink = "#1B1C29"
let darkInk = "#11121B"
let glacier = "#BCC9F4"
let deepGlacier = "#46568E"
let copper = "#F2A17E"
let deepCopper = "#A84B30"
let ivory = "#F6F1E9"
let mist = "#B4B6C7"

// A swept crown and hooked bill sit above the underwing, with an open diagonal seam.
let head = """
M24 69 C42 51 54 37 67 27 C79 18 92 20 100 27
C106 32 108 40 105 47 C103 41 99 39 94 40
C91 40 90 42 88 46 C85 53 80 56 72 58 Z
"""
let underwing = """
M8 92 C15 84 22 78 29 75 C33 73 38 72 44 70
L84 60 C79 69 75 75 66 78 C51 82 26 87 8 92 Z
"""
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
    <path fill="\(plume)" d="\(head)"/>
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
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    let alpha: CGImageAlphaInfo = opaque || grayscale ? .noneSkipLast : .premultipliedLast
    guard let vector = NSImage(data: Data(source.utf8)),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: space, bitmapInfo: alpha.rawValue
          ) else {
        throw CocoaError(.fileWriteUnknown)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    vector.draw(in: bounds)
    NSGraphicsContext.restoreGraphicsState()
    guard let rgbImage = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    let image: CGImage
    if grayscale {
        // AppKit's SVG renderer needs an RGB destination. Convert the finished raster.
        guard let graySpace = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              let grayContext = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        grayContext.draw(rgbImage, in: bounds)
        guard let grayImage = grayContext.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        image = grayImage
    } else {
        image = rgbImage
    }
    let bytes = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    try save(relativePath, bytes as Data)
}

let darkSurfaceLogo = document(width: 274, height: 112, artwork: wordmark(glacier, copper, ivory))
let lightSurfaceLogo = document(width: 274, height: 112, artwork: wordmark(deepGlacier, deepCopper, ink))
let darkSurfaceMark = document(width: 112, height: 112, artwork: bird(glacier, copper))
let lightSurfaceMark = document(width: 112, height: 112, artwork: bird(deepGlacier, deepCopper))
let defaultIcon = document(width: 1024, height: 1024, artwork: icon(ink, glacier, copper))
let darkIcon = document(width: 1024, height: 1024, artwork: icon(darkInk, glacier, copper))
let tintedIcon = document(width: 1024, height: 1024, artwork: icon("#101010", "#F1F1F1", "#ABABAB"))

try svg("\(brand)/kea-mark-on-dark.svg", darkSurfaceMark)
try svg("\(brand)/kea-mark-on-light.svg", lightSurfaceMark)
try svg("\(brand)/kea-mark-ink.svg", document(width: 112, height: 112, artwork: bird(ink, ink)))
try svg("\(brand)/kea-mark-ivory.svg", document(width: 112, height: 112, artwork: bird(ivory, ivory)))
try svg("\(brand)/kea-wordmark-on-dark.svg", darkSurfaceLogo)
try svg("\(brand)/kea-wordmark-on-light.svg", lightSurfaceLogo)
try svg("\(brand)/kea-wordmark-ink.svg", document(width: 274, height: 112, artwork: wordmark(ink, ink, ink)))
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
let favicon = document(width: 1024, height: 1024, artwork: icon(ink, glacier, copper, radius: 190))
try svg("\(web)/favicon.svg", favicon)
try png("\(web)/favicon.png", favicon, width: 32, height: 32)
try png("\(web)/apple-touch-icon.png", defaultIcon, width: 180, height: 180, opaque: true)

let social = document(width: 1200, height: 630, artwork: """
<rect width="1200" height="630" fill="\(ink)"/>
<path d="M728 630 L1200 292 V630 Z" fill="#242737"/>
<path d="M860 630 L1200 399 V630 Z" fill="#2A2E40"/>
<g transform="translate(737 135) scale(3.5)">\(bird(glacier, copper))</g>
<path transform="translate(96 165) scale(2.6)" fill="\(ivory)" fill-rule="evenodd" d="\(lettering)"/>
<text x="96" y="388" fill="\(ivory)" font-size="49" font-family="Avenir Next, sans-serif" font-weight="600">See what changed.</text>
<text x="98" y="442" fill="\(mist)" font-size="26" font-family="Avenir Next, sans-serif">Private investing research for iPhone</text>
""")
try svg("\(brand)/kea-social.svg", social)
try png("\(brand)/kea-social.png", social, width: 1200, height: 630, opaque: true)

let board = document(width: 1440, height: 900, artwork: """
<rect width="1440" height="900" fill="\(darkInk)"/>
<rect x="36" y="36" width="1368" height="375" rx="16" fill="\(ink)"/>
<g transform="translate(118 68) scale(2.7)">\(wordmark(glacier, copper, ivory))</g>
<text x="945" y="187" fill="\(ivory)" font-family="Avenir Next, sans-serif" font-weight="600" font-size="39">See what changed.</text>
<text x="946" y="228" fill="\(mist)" font-family="Avenir Next, sans-serif" font-size="20">Private investing research for iPhone</text>
<rect x="36" y="431" width="523" height="433" rx="16" fill="\(ivory)"/>
<g transform="translate(96 512) scale(1.48)">\(wordmark(deepGlacier, deepCopper, ink))</g>
<g fill="\(ink)" font-family="Avenir Next, sans-serif">
  <text x="102" y="775" font-weight="600" font-size="27">Kea on light</text>
  <text x="103" y="812" font-size="18">Swept crown, hooked bill and copper underwing</text>
</g>
<rect x="579" y="431" width="467" height="433" rx="16" fill="#292C3E"/>
<g transform="translate(675 489) scale(0.266)">\(icon(ink, glacier, copper, radius: 220))</g>
<text x="813" y="818" text-anchor="middle" fill="\(ivory)" font-family="Avenir Next, sans-serif" font-size="21">iPhone icon</text>
<rect x="1066" y="431" width="338" height="433" rx="16" fill="#222433"/>
<g font-family="Avenir Next, sans-serif" font-size="21">
  <rect x="1098" y="475" width="72" height="64" rx="6" fill="\(ink)" stroke="#696B7C"/>
  <text x="1190" y="514" fill="\(ivory)">Midnight slate</text>
  <rect x="1098" y="565" width="72" height="64" rx="6" fill="\(glacier)"/>
  <text x="1190" y="604" fill="\(ivory)">Glacier</text>
  <rect x="1098" y="655" width="72" height="64" rx="6" fill="\(copper)"/>
  <text x="1190" y="694" fill="\(ivory)">Copper</text>
  <rect x="1098" y="745" width="72" height="64" rx="6" fill="\(ivory)"/>
  <text x="1190" y="784" fill="\(ivory)">Ivory</text>
</g>
""")
try svg("\(brand)/kea-brand-preview.svg", board)
try png("\(brand)/kea-brand-preview.png", board, width: 1440, height: 900, opaque: true)
print("Rendered Kea brand assets.")
