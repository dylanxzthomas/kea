// Regenerate Kea's brand exports with: xcrun swift scripts/render_brand.swift
import AppKit
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let brand = "brand/assets"
let web = "web/assets"
let catalog = "App/Assets.xcassets"

let ink = "#0B0C0F"
let ice = "#F1F8FF"
let midnight = "#05082B"
let ultramarine = "#121F9B"

// Approved one-piece feather cut and matching continuous contour for 16 px.
let silhouette = "M10 90 C25 72 41 53 57 38 C70 26 82 21 93 24 C103 27 109 34 109 44 C109 50 106 55 100 59 C101 54 98 48 94 46 C89 44 84 47 81 52 C75 66 66 74 51 80 L35 85 L55 69 Q57 67 54 68 C41 72 28 82 22 90 L14 94 C11 95 8 93 10 90 Z"
let microSilhouette = "M10 90 C25 72 41 53 57 38 C70 26 82 21 93 24 C103 27 109 34 109 44 C109 50 106 55 100 59 C101 54 98 48 94 46 C89 44 84 47 81 52 C75 66 66 74 51 80 L14 94 C11 95 8 93 10 90 Z"

// The custom k and the outlined ea keep the same geometry on every platform.
let letterK = "M129 22 H141 V61 L163 39 H179 L152 65 L180 89 H163 L144 72 L141 75 V89 H129 Z"
let lettersEA = """
M213.01 60.42Q212.82 57.89 211.93 55.54Q211.04 53.19 209.49 51.45Q207.93 49.71 205.72 48.63Q203.52 47.55 200.79 47.55Q197.97 47.55 195.67 48.53Q193.36 49.52 191.72 51.26Q190.07 53.00 189.09 55.35Q188.10 57.70 188.01 60.42ZM188.01 67.47Q188.01 70.29 188.81 72.93Q189.60 75.56 191.20 77.53Q192.80 79.51 195.24 80.68Q197.69 81.86 201.07 81.86Q205.77 81.86 208.64 79.84Q211.51 77.81 212.92 73.77L223.07 73.77Q222.22 77.72 220.15 80.82Q218.09 83.92 215.17 86.04Q212.26 88.15 208.64 89.23Q205.02 90.32 201.07 90.32Q195.34 90.32 190.92 88.44Q186.50 86.56 183.45 83.17Q180.39 79.79 178.84 75.09Q177.29 70.39 177.29 64.75Q177.29 59.58 178.94 54.92Q180.58 50.27 183.63 46.75Q186.69 43.22 191.01 41.15Q195.34 39.09 200.79 39.09Q206.52 39.09 211.08 41.48Q215.64 43.88 218.65 47.83Q221.66 51.78 223.02 56.90Q224.38 62.02 223.73 67.47ZM270.61 78.19Q270.61 80.16 271.12 81.01Q271.64 81.86 273.14 81.86Q273.61 81.86 274.27 81.86Q274.93 81.86 275.78 81.67L275.78 89.09Q275.21 89.28 274.32 89.52Q273.43 89.75 272.49 89.94Q271.55 90.13 270.61 90.22Q269.67 90.32 269.01 90.32Q265.72 90.32 263.56 89.00Q261.39 87.68 260.74 84.39Q257.54 87.50 252.89 88.91Q248.23 90.32 243.91 90.32Q240.62 90.32 237.61 89.42Q234.60 88.53 232.30 86.79Q230.00 85.05 228.64 82.37Q227.27 79.69 227.27 76.12Q227.27 71.61 228.92 68.79Q230.56 65.97 233.24 64.37Q235.92 62.77 239.26 62.07Q242.59 61.36 245.98 60.99Q248.89 60.42 251.52 60.19Q254.16 59.95 256.18 59.39Q258.20 58.83 259.37 57.65Q260.55 56.48 260.55 54.13Q260.55 52.06 259.56 50.74Q258.57 49.43 257.12 48.72Q255.66 48.02 253.87 47.78Q252.09 47.55 250.49 47.55Q245.98 47.55 243.06 49.43Q240.15 51.31 239.77 55.25L229.06 55.25Q229.34 50.55 231.31 47.45Q233.29 44.35 236.34 42.47Q239.40 40.59 243.25 39.84Q247.11 39.09 251.15 39.09Q254.72 39.09 258.20 39.84Q261.68 40.59 264.45 42.28Q267.22 43.97 268.91 46.65Q270.61 49.33 270.61 53.19ZM259.89 64.65Q257.45 66.25 253.87 66.58Q250.30 66.91 246.73 67.57Q245.04 67.85 243.44 68.37Q241.84 68.88 240.62 69.78Q239.40 70.67 238.69 72.13Q237.99 73.58 237.99 75.65Q237.99 77.44 239.02 78.66Q240.06 79.88 241.51 80.59Q242.97 81.29 244.71 81.57Q246.45 81.86 247.86 81.86Q249.64 81.86 251.71 81.39Q253.78 80.92 255.61 79.79Q257.45 78.66 258.67 76.92Q259.89 75.18 259.89 72.64Z
"""

func mark(_ fill: String, micro: Bool = false) -> String {
    "<path fill=\"\(fill)\" d=\"\(micro ? microSilhouette : silhouette)\"/>"
}

func wordmark(_ fill: String) -> String {
    """
    \(mark(fill))
    <path fill="\(fill)" d="\(letterK)"/>
    <path fill="\(fill)" fill-rule="evenodd" d="\(lettersEA)"/>
    """
}

func block(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ fill: String, radius: Int = 0) -> String {
    "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(width)\" height=\"\(height)\" rx=\"\(radius)\" fill=\"\(fill)\"/>"
}

func document(width: Int, height: Int, artwork: String) -> String {
    """
    <svg xmlns="http://www.w3.org/2000/svg" width="\(width)" height="\(height)" viewBox="0 0 \(width) \(height)">
    \(artwork)
    </svg>

    """
}

func frost(_ id: String, x: Int, y: Int, width: Int, height: Int, radius: Int = 0, night: Bool = false) -> String {
    let base = night ? "#030517" : "#040525"
    let royal = night ? "#081763" : "#112083"
    let ice = night ? "#2698EE" : "#24C5FA"
    let dim = night ? "0.72" : "0.94"
    return """
    <defs>
      <linearGradient id="blue-\(id)" x1="0%" y1="100%" x2="100%" y2="0%">
        <stop offset="0" stop-color="\(royal)"/>
        <stop offset="0.44" stop-color="\(base)"/>
        <stop offset="0.65" stop-color="\(base)"/>
        <stop offset="1" stop-color="\(royal)"/>
      </linearGradient>
      <radialGradient id="ice-left-\(id)" cx="0%" cy="110%" r="78%">
        <stop offset="0" stop-color="\(ice)" stop-opacity="\(dim)"/>
        <stop offset="0.23" stop-color="#0089E7" stop-opacity="0.69"/>
        <stop offset="0.57" stop-color="#1C31C0" stop-opacity="0.31"/>
        <stop offset="1" stop-color="#1C31C0" stop-opacity="0"/>
      </radialGradient>
      <radialGradient id="ice-right-\(id)" cx="102%" cy="-10%" r="73%">
        <stop offset="0" stop-color="\(ice)" stop-opacity="\(dim)"/>
        <stop offset="0.22" stop-color="#008EEB" stop-opacity="0.77"/>
        <stop offset="0.53" stop-color="#2040D4" stop-opacity="0.37"/>
        <stop offset="1" stop-color="#2040D4" stop-opacity="0"/>
      </radialGradient>
    </defs>
    \(block(x, y, width, height, "url(#blue-\(id))", radius: radius))
    \(block(x, y, width, height, "url(#ice-left-\(id))", radius: radius))
    \(block(x, y, width, height, "url(#ice-right-\(id))", radius: radius))
    """
}

func icon(_ background: String, _ fill: String, micro: Bool = false) -> String {
    document(width: 1024, height: 1024, artwork: """
    \(background)
    <g transform="translate(87 65) scale(7.20)">\(mark(fill, micro: micro))</g>
    """)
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


let darkSurfaceLogo = document(width: 320, height: 112, artwork: wordmark(ice))
let lightSurfaceLogo = document(width: 320, height: 112, artwork: wordmark(ink))
let darkSurfaceMark = document(width: 112, height: 112, artwork: mark(ice))
let lightSurfaceMark = document(width: 112, height: 112, artwork: mark(ink))
let defaultIcon = icon(frost("icon", x: 0, y: 0, width: 1024, height: 1024), ice)
let darkIcon = icon(frost("night-icon", x: 0, y: 0, width: 1024, height: 1024, night: true), ice)
let tintedIcon = icon(block(0, 0, 1024, 1024, "#101010"), "#F1F1F1")
let welcome = document(width: 720, height: 1280, artwork: frost("welcome", x: 0, y: 0, width: 720, height: 1280, night: true))
let field = document(width: 1600, height: 900, artwork: frost("field", x: 0, y: 0, width: 1600, height: 900))

try svg("\(brand)/kea-mark-on-dark.svg", darkSurfaceMark)
try svg("\(brand)/kea-mark-on-light.svg", lightSurfaceMark)
try svg("\(brand)/kea-mark-ink.svg", lightSurfaceMark)
try svg("\(brand)/kea-mark-ice.svg", darkSurfaceMark)
try svg("\(brand)/kea-mark-ultramarine.svg", document(width: 112, height: 112, artwork: mark(ultramarine)))
try svg("\(brand)/kea-mark-micro-black.svg", document(width: 112, height: 112, artwork: mark(ink, micro: true)))
try svg("\(brand)/kea-mark-micro-ice.svg", document(width: 112, height: 112, artwork: mark(ice, micro: true)))
try svg("\(brand)/kea-wordmark-on-dark.svg", darkSurfaceLogo)
try svg("\(brand)/kea-wordmark-on-light.svg", lightSurfaceLogo)
try svg("\(brand)/kea-wordmark-ink.svg", lightSurfaceLogo)
try svg("\(brand)/kea-wordmark-ice.svg", darkSurfaceLogo)
try svg("\(brand)/kea-wordmark-ultramarine.svg", document(width: 320, height: 112, artwork: wordmark(ultramarine)))
try svg("\(brand)/kea-app-icon.svg", defaultIcon)
try svg("\(brand)/kea-app-icon-dark.svg", darkIcon)
try svg("\(brand)/kea-ultramarine-field.svg", field)
try png("\(brand)/kea-mark-on-dark.png", darkSurfaceMark, width: 448, height: 448)
try png("\(brand)/kea-mark-on-light.png", lightSurfaceMark, width: 448, height: 448)
try png("\(brand)/kea-wordmark-on-light.png", lightSurfaceLogo, width: 960, height: 336)
try png("\(brand)/kea-wordmark-on-dark.png", darkSurfaceLogo, width: 960, height: 336)

try svg("\(catalog)/KeaWordmark.imageset/MarkOnLight.svg", lightSurfaceLogo)
try svg("\(catalog)/KeaWordmark.imageset/MarkOnDark.svg", darkSurfaceLogo)
try svg("\(catalog)/KeaWelcomeField.imageset/WelcomeField.svg", welcome)
// The system launch storyboard needs raster asset-catalog images: the bird (@3x) on a small solid
// near-black field. The living field in the app swirls in from this exact frame. A full-size
// artwork field here was read at 1x and overran the launch-screen limits (black launch screen).
try png("\(catalog)/KeaLaunchMark.imageset/LaunchMark.png", darkSurfaceMark, width: 336, height: 336)
let launchField = "<svg xmlns='http://www.w3.org/2000/svg' width='144' height='256' viewBox='0 0 144 256'><rect width='144' height='256' fill='#020313'/></svg>"
try png("\(catalog)/KeaLaunchField.imageset/LaunchField.png", launchField, width: 144, height: 256, opaque: true)
try png("\(catalog)/AppIcon.appiconset/AppIcon.png", defaultIcon, width: 1024, height: 1024, opaque: true)
try png("\(catalog)/AppIcon.appiconset/AppIconDark.png", darkIcon, width: 1024, height: 1024, opaque: true)
try png("\(catalog)/AppIcon.appiconset/AppIconTinted.png", tintedIcon, width: 1024, height: 1024, grayscale: true)

try svg("\(web)/kea-wordmark-on-dark.svg", darkSurfaceLogo)
try svg("\(web)/kea-wordmark-on-light.svg", lightSurfaceLogo)
try svg("\(web)/kea-ultramarine-field.svg", field)
let faviconBackground = block(0, 0, 1024, 1024, midnight, radius: 190)
let favicon = icon(faviconBackground, ice)
try svg("\(web)/favicon.svg", favicon)
try png("\(web)/favicon.png", favicon, width: 32, height: 32)
try png("\(web)/favicon-16.png", icon(faviconBackground, ice, micro: true), width: 16, height: 16)
try png("\(web)/apple-touch-icon.png", defaultIcon, width: 180, height: 180, opaque: true)
print("Rendered Kea brand assets.")
