import AppKit
import CoreGraphics
import Foundation

// Window size in logical points: 660 x 380
// Retina 2x: 1320 x 760
let ptWidth = 660
let ptHeight = 380
let width = ptWidth * 2
let height = ptHeight * 2
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Failed to create context")
}

// 1. Sleek Background (Deep Obsidian & Navy Gradient)
let bgColors = [
    CGColor(red: 0.08, green: 0.11, blue: 0.16, alpha: 1.0),
    CGColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
] as CFArray
if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: width / 2, y: height), end: CGPoint(x: width / 2, y: 0), options: [])
}

// 2. Subtle Radial Light Accent at the top center
let glowCenter = CGPoint(x: width / 2, y: height - 60)
let glowColors = [
    CGColor(red: 0.1, green: 0.55, blue: 0.95, alpha: 0.22),
    CGColor(red: 0.1, green: 0.55, blue: 0.95, alpha: 0.0)
] as CFArray
if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(glowGrad, startCenter: glowCenter, startRadius: 0, endCenter: glowCenter, endRadius: 500, options: [])
}

// 3. Header Title: "Fresco Studio"
let titleFont = NSFont.systemFont(ofSize: 50, weight: .bold)
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: titleFont,
    .foregroundColor: NSColor(calibratedRed: 0.95, green: 0.98, blue: 1.0, alpha: 0.95)
]
let titleStr = NSAttributedString(string: "Fresco Studio", attributes: titleAttrs)
let titleLine = CTLineCreateWithAttributedString(titleStr)
let titleBounds = CTLineGetBoundsWithOptions(titleLine, .useGlyphPathBounds)
ctx.textPosition = CGPoint(x: CGFloat(width) / 2 - titleBounds.width / 2, y: CGFloat(height) - 105)
CTLineDraw(titleLine, ctx)

// Subtitle: "Arrastra Fresco a la carpeta Aplicaciones para instalar"
let subFont = NSFont.systemFont(ofSize: 26, weight: .regular)
let subAttrs: [NSAttributedString.Key: Any] = [
    .font: subFont,
    .foregroundColor: NSColor(calibratedRed: 0.58, green: 0.68, blue: 0.8, alpha: 0.9)
]
let subStr = NSAttributedString(string: "Arrastra Fresco a la carpeta Aplicaciones", attributes: subAttrs)
let subLine = CTLineCreateWithAttributedString(subStr)
let subBounds = CTLineGetBoundsWithOptions(subLine, .useGlyphPathBounds)
ctx.textPosition = CGPoint(x: CGFloat(width) / 2 - subBounds.width / 2, y: CGFloat(height) - 150)
CTLineDraw(subLine, ctx)

// 4. Elegant Minimalist Center Arrow (Right in the middle between left and right)
// Icons will sit at logical x: 160 and x: 500. Center is x: 330 (retina: 660).
// In Finder, y=190 from top is y = (380 - 190) * 2 = 380 in CG coordinates.
let arrowY: CGFloat = 360
let arrowLeft: CGFloat = 560
let arrowRight: CGFloat = 760

let arrowPath = CGMutablePath()
arrowPath.move(to: CGPoint(x: arrowLeft, y: arrowY))
arrowPath.addLine(to: CGPoint(x: arrowRight - 20, y: arrowY))
arrowPath.move(to: CGPoint(x: arrowRight - 42, y: arrowY + 22))
arrowPath.addLine(to: CGPoint(x: arrowRight, y: arrowY))
arrowPath.addLine(to: CGPoint(x: arrowRight - 42, y: arrowY - 22))

ctx.saveGState()
// Neon glow on arrow
ctx.setShadow(offset: .zero, blur: 24, color: CGColor(red: 0.2, green: 0.75, blue: 1.0, alpha: 0.6))
ctx.addPath(arrowPath)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setLineWidth(10)
ctx.setStrokeColor(CGColor(red: 0.2, green: 0.8, blue: 1.0, alpha: 0.95))
ctx.strokePath()
ctx.restoreGState()

// 5. Bottom Status Badge
let footFont = NSFont.monospacedSystemFont(ofSize: 20, weight: .medium)
let footAttrs: [NSAttributedString.Key: Any] = [
    .font: footFont,
    .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.55, blue: 0.65, alpha: 0.85)
]
let footStr = NSAttributedString(string: "4K60 · 1080p120 · MP4 NATIVO · APPLE SILICON", attributes: footAttrs)
let footLine = CTLineCreateWithAttributedString(footStr)
let footBounds = CTLineGetBoundsWithOptions(footLine, .useGlyphPathBounds)
ctx.textPosition = CGPoint(x: CGFloat(width) / 2 - footBounds.width / 2, y: 55)
CTLineDraw(footLine, ctx)

guard let img = ctx.makeImage() else { fatalError("Could not make image") }
let rep = NSBitmapImageRep(cgImage: img)
guard let pngData = rep.representation(using: .png, properties: [:]) else { fatalError("Could not make PNG") }

let outURL = URL(fileURLWithPath: "scripts/dmg_background.png")
try! pngData.write(to: outURL)
print("New clean background generated successfully!")
