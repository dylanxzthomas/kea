// Original geometric R mark. No external typeface, copied logo, or source image.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let destination = CommandLine.arguments[1]
let colors = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096, space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(red: 0.047, green: 0.051, blue: 0.063, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
context.setFillColor(CGColor(red: 0.949, green: 0.953, blue: 0.961, alpha: 1))
let glyph = CGMutablePath()
glyph.move(to: CGPoint(x: 285, y: 220))
glyph.addLine(to: CGPoint(x: 380, y: 220))
glyph.addLine(to: CGPoint(x: 380, y: 460))
glyph.addLine(to: CGPoint(x: 480, y: 460))
glyph.addLine(to: CGPoint(x: 650, y: 220))
glyph.addLine(to: CGPoint(x: 770, y: 220))
glyph.addLine(to: CGPoint(x: 570, y: 485))
glyph.addCurve(to: CGPoint(x: 650, y: 765), control1: CGPoint(x: 730, y: 540), control2: CGPoint(x: 745, y: 700))
glyph.addCurve(to: CGPoint(x: 450, y: 800), control1: CGPoint(x: 600, y: 795), control2: CGPoint(x: 545, y: 800))
glyph.addLine(to: CGPoint(x: 285, y: 800))
glyph.closeSubpath()
glyph.move(to: CGPoint(x: 380, y: 550))
glyph.addLine(to: CGPoint(x: 475, y: 550))
glyph.addCurve(to: CGPoint(x: 620, y: 655), control1: CGPoint(x: 570, y: 550), control2: CGPoint(x: 620, y: 585))
glyph.addCurve(to: CGPoint(x: 475, y: 710), control1: CGPoint(x: 620, y: 720), control2: CGPoint(x: 570, y: 710))
glyph.addLine(to: CGPoint(x: 380, y: 710))
glyph.closeSubpath()
context.addPath(glyph)
context.drawPath(using: .eoFill)
context.setFillColor(CGColor(red: 0.631, green: 0.710, blue: 0.886, alpha: 1))
context.fillEllipse(in: CGRect(x: 185, y: 744, width: 42, height: 42))
let image = context.makeImage()!
let output = CGImageDestinationCreateWithURL(URL(fileURLWithPath: destination) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(output, image, nil)
guard CGImageDestinationFinalize(output) else { fatalError("Could not save icon") }
print("Saved original 1024px opaque app icon.")
