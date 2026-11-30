// Ícono de Conex Studio: el lente de una cámara sobre el azul de la app, con la luz roja de "al aire".
// Uso (desde la carpeta del proyecto):
//   swift scripts/generate_icon.swift && iconutil -c icns AppIcon.iconset -o AppIcon.icns
import AppKit
import CoreGraphics
import Foundation

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

func circle(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
    CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
}

/// Dibuja el ícono en un lienzo de 1024 × 1024 (y hacia arriba).
func drawIcon(_ ctx: CGContext) {
    let squircle = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: squircle, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Sombra del ícono.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 30, color: color(0, 0, 0, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0.04, 0.09, 0.22))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()

    // Fondo: el azul de Conex, más claro arriba.
    ctx.drawLinearGradient(
        gradient([color(0.13, 0.30, 0.62), color(0.05, 0.12, 0.30), color(0.02, 0.05, 0.14)], [0, 0.55, 1]),
        start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: []
    )
    let center = CGPoint(x: 512, y: 500)
    ctx.drawRadialGradient(
        gradient([color(0.35, 0.60, 1, 0.30), color(0.35, 0.60, 1, 0)], [0, 1]),
        startCenter: center, startRadius: 0, endCenter: center, endRadius: 470, options: []
    )

    // Sombra del lente sobre el fondo.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -22), blur: 40, color: color(0, 0, 0, 0.6))
    ctx.setFillColor(color(0.1, 0.1, 0.12))
    ctx.fillEllipse(in: circle(center, 338))
    ctx.restoreGState()

    // Anillo de agarre metálico con estrías.
    ctx.saveGState()
    ctx.addEllipse(in: circle(center, 338))
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(0.78, 0.80, 0.84), color(0.36, 0.38, 0.42), color(0.14, 0.15, 0.17)], [0, 0.45, 1]),
        start: CGPoint(x: 230, y: 820), end: CGPoint(x: 800, y: 180), options: []
    )
    ctx.restoreGState()
    ctx.saveGState()
    ctx.setLineCap(.butt)
    for i in 0..<144 {
        let angle = CGFloat(i) / 144 * .pi * 2
        let inner = CGPoint(x: center.x + cos(angle) * 306, y: center.y + sin(angle) * 306)
        let outer = CGPoint(x: center.x + cos(angle) * 336, y: center.y + sin(angle) * 336)
        ctx.setStrokeColor(i % 2 == 0 ? color(0, 0, 0, 0.32) : color(1, 1, 1, 0.10))
        ctx.setLineWidth(4)
        ctx.move(to: inner)
        ctx.addLine(to: outer)
        ctx.strokePath()
    }
    ctx.restoreGState()
    ctx.setStrokeColor(color(1, 1, 1, 0.35))
    ctx.setLineWidth(3)
    ctx.strokeEllipse(in: circle(center, 337))

    // Cuerpo negro del lente con un filo claro.
    ctx.setFillColor(color(0.05, 0.05, 0.07))
    ctx.fillEllipse(in: circle(center, 300))
    ctx.setStrokeColor(color(1, 1, 1, 0.22))
    ctx.setLineWidth(3)
    ctx.strokeEllipse(in: circle(center, 299))

    // Texto grabado alrededor, como en los lentes de verdad.
    let engraving = "CONEX STUDIO  •  LIVE 60 FPS  •  1:1.4  •  "
    let font = NSFont.systemFont(ofSize: 27, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.55), .kern: 2]
    let chars = Array(engraving)
    let ringRadius: CGFloat = 268
    let gfx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gfx
    let widths = chars.map { (String($0) as NSString).size(withAttributes: attrs).width }
    let total = widths.reduce(0, +)
    var travelled: CGFloat = 0
    for (index, char) in chars.enumerated() {
        let middle = travelled + widths[index] / 2
        // Empieza arriba y avanza en el sentido del reloj.
        let angle = .pi / 2 - middle / total * .pi * 2
        ctx.saveGState()
        ctx.translateBy(x: center.x + cos(angle) * ringRadius, y: center.y + sin(angle) * ringRadius)
        ctx.rotate(by: angle - .pi / 2)
        (String(char) as NSString).draw(at: NSPoint(x: -widths[index] / 2, y: -font.capHeight / 2), withAttributes: attrs)
        ctx.restoreGState()
        travelled += widths[index]
    }
    NSGraphicsContext.restoreGraphicsState()

    // Anillo interior negro y el vidrio.
    ctx.setFillColor(color(0.015, 0.015, 0.02))
    ctx.fillEllipse(in: circle(center, 236))
    ctx.saveGState()
    ctx.addEllipse(in: circle(center, 214))
    ctx.clip()
    ctx.drawRadialGradient(
        gradient([color(0.02, 0.03, 0.10), color(0.06, 0.10, 0.30), color(0.16, 0.28, 0.62)], [0, 0.6, 1]),
        startCenter: CGPoint(x: center.x + 20, y: center.y - 24), startRadius: 0,
        endCenter: center, endRadius: 214, options: []
    )

    // Diafragma: seis hojas alrededor de un agujero oscuro.
    let blades = 6
    let iris = CGMutablePath()
    for i in 0..<blades {
        let angle = CGFloat(i) / CGFloat(blades) * .pi * 2 + .pi / 12
        let point = CGPoint(x: center.x + cos(angle) * 118, y: center.y + sin(angle) * 118)
        if i == 0 { iris.move(to: point) } else { iris.addLine(to: point) }
    }
    iris.closeSubpath()
    ctx.addPath(iris)
    ctx.setFillColor(color(0.03, 0.04, 0.10, 0.85))
    ctx.fillPath()
    ctx.setStrokeColor(color(0.55, 0.70, 1, 0.22))
    ctx.setLineWidth(2.5)
    for i in 0..<blades {
        let angle = CGFloat(i) / CGFloat(blades) * .pi * 2 + .pi / 12
        let corner = CGPoint(x: center.x + cos(angle) * 118, y: center.y + sin(angle) * 118)
        let inner = CGPoint(x: center.x + cos(angle + 0.9) * 58, y: center.y + sin(angle + 0.9) * 58)
        ctx.move(to: corner)
        ctx.addLine(to: inner)
        ctx.strokePath()
    }
    ctx.addPath(iris)
    ctx.strokePath()
    ctx.drawRadialGradient(
        gradient([color(0, 0, 0, 1), color(0.02, 0.02, 0.06, 1), color(0.02, 0.02, 0.06, 0)], [0, 0.75, 1]),
        startCenter: center, startRadius: 0, endCenter: center, endRadius: 66, options: []
    )

    // Reflejos del tratamiento del vidrio: violeta abajo a la derecha, celeste arriba a la izquierda.
    ctx.drawRadialGradient(
        gradient([color(0.75, 0.30, 1, 0.55), color(0.75, 0.30, 1, 0)], [0, 1]),
        startCenter: CGPoint(x: center.x + 120, y: center.y - 120), startRadius: 0,
        endCenter: CGPoint(x: center.x + 120, y: center.y - 120), endRadius: 120, options: []
    )
    ctx.drawRadialGradient(
        gradient([color(0.25, 0.95, 1, 0.45), color(0.25, 0.95, 1, 0)], [0, 1]),
        startCenter: CGPoint(x: center.x - 110, y: center.y + 105), startRadius: 0,
        endCenter: CGPoint(x: center.x - 110, y: center.y + 105), endRadius: 105, options: []
    )
    // Brillo grande, como una ventana reflejada.
    ctx.saveGState()
    ctx.translateBy(x: center.x - 70, y: center.y + 85)
    ctx.rotate(by: .pi / 5)
    ctx.addEllipse(in: CGRect(x: -95, y: -42, width: 190, height: 84))
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(1, 1, 1, 0.55), color(1, 1, 1, 0.05)], [0, 1]),
        start: CGPoint(x: 0, y: 42), end: CGPoint(x: 0, y: -42), options: []
    )
    ctx.restoreGState()
    ctx.restoreGState() // fin del vidrio

    // Puntito de luz y filo del vidrio.
    ctx.setFillColor(color(1, 1, 1, 0.9))
    ctx.fillEllipse(in: circle(CGPoint(x: center.x + 70, y: center.y + 140), 11))
    ctx.setStrokeColor(color(0.6, 0.75, 1, 0.35))
    ctx.setLineWidth(3)
    ctx.strokeEllipse(in: circle(center, 214))

    // Luz roja de "al aire" arriba a la derecha.
    let tally = CGPoint(x: 806, y: 806)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 34, color: color(1, 0.15, 0.2, 0.9))
    ctx.setFillColor(color(0.95, 0.14, 0.18))
    ctx.fillEllipse(in: circle(tally, 38))
    ctx.restoreGState()
    ctx.drawRadialGradient(
        gradient([color(1, 0.75, 0.75, 0.8), color(1, 0.75, 0.75, 0)], [0, 1]),
        startCenter: CGPoint(x: tally.x - 10, y: tally.y + 12), startRadius: 0,
        endCenter: CGPoint(x: tally.x - 10, y: tally.y + 12), endRadius: 22, options: []
    )

    ctx.restoreGState() // fin del recorte del ícono
}

func render(size: Int) -> Data {
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    drawIcon(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, size) in sizes {
    try! render(size: size).write(to: iconset.appendingPathComponent(name))
}
print("Ícono listo en AppIcon.iconset")
