import AppKit
import CoreGraphics
import CoreVideo
import Foundation
import Metal
import VideoToolbox

/// El hashtag cabe en una línea. Un salto de línea se respeta.
public enum HashtagLayout {
    public struct Line: Equatable {
        public var text: String
        public var fontSize: CGFloat
        public var width: CGFloat
        public var height: CGFloat
    }

    public static func lines(from raw: String) -> [String] {
        raw.uppercased()
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Ancho útil, dejando libre la pastilla EN VIVO.
    /// `left` es el borde izquierdo ya ocupado (el logo). Si no viene, se usa el margen de siempre.
    public static func maxWidth(frameWidth: CGFloat, scale: CGFloat, showLiveBadge: Bool, left: CGFloat? = nil) -> CGFloat {
        let leftInset = left ?? (68 * scale)
        let reserve: CGFloat = showLiveBadge ? (212 * scale) : (48 * scale)
        let cap = min(frameWidth * 0.46, 720 * scale)
        return max(120 * scale, min(cap, frameWidth - leftInset - reserve))
    }

    public static func fitted(text: String, maxWidth: CGFloat, scale: CGFloat, fontSize: CGFloat? = nil) -> Line {
        let floor = 16 * scale
        var size = max(floor, fontSize ?? (34 * scale))
        var measured = measure(text, size: size)
        while measured.width > maxWidth && size > floor + 0.01 {
            let next = max(floor, size - max(scale, 0.5))
            if next >= size { break }
            size = next
            measured = measure(text, size: size)
        }
        return Line(text: text, fontSize: size, width: measured.width, height: measured.height)
    }

    private static func measure(_ text: String, size: CGFloat) -> CGSize {
        let font = TVType.hashtag(size)
        return (text as NSString).size(withAttributes: [.font: font])
    }
}

/// Letra de noticiero, como el cintillo de Turno: alta, angosta y gruesa.
/// Impact viene en todos los Mac; si faltara, se usa la del sistema.
public enum TVType {
    public static func headline(_ size: CGFloat) -> NSFont {
        NSFont(name: "Impact", size: size) ?? NSFont.systemFont(ofSize: size, weight: .black)
    }

    public static func hashtag(_ size: CGFloat) -> NSFont {
        NSFont(name: "Impact", size: size) ?? NSFont.systemFont(ofSize: size, weight: .black)
    }

    /// Dónde dibujar para que las MAYÚSCULAS queden centradas en la barra (no la caja de la línea,
    /// que en las letras condensadas tiene mucho aire arriba).
    public static func capCenteredY(font: NSFont, barMinY: CGFloat, barHeight: CGFloat) -> CGFloat {
        let baseline = barMinY + (barHeight - font.capHeight) * 0.5
        return baseline + font.descender
    }
}

/// Hashtag y pastilla EN VIVO. El lugar es por escena. Sin lugar guardado quedan arriba, bajo el borde.
public enum OnAirMarks {
    public struct HashtagBlock: Equatable {
        public var rect: NSRect
        public var lines: [HashtagLayout.Line]
    }

    public static let badgeAspect: CGFloat = 124.0 / 28.0

    public static func defaultHashtag(width W: CGFloat, height H: CGFloat) -> LogoPlacement {
        let scale = H / 1080
        let font = 34 * scale
        let top = 120 * scale
        return LogoPlacement(x: Double((36 * scale) / max(W, 1)), y: Double(top / max(H, 1)), height: Double(font / max(H, 1)))
    }

    public static func defaultBadge(width W: CGFloat, height H: CGFloat) -> LogoPlacement {
        let scale = H / 1080
        let h = 28 * scale
        let w = h * badgeAspect
        let x = max(0, W - w - 48 * scale)
        let top = 120 * scale
        return LogoPlacement(x: Double(x / max(W, 1)), y: Double(top / max(H, 1)), height: Double(h / max(H, 1)))
    }

    public static func activeHashtag(_ config: ConexCameraConfig, width W: CGFloat, height H: CGFloat) -> LogoPlacement {
        if let saved = config.hashtagPlacements[config.sceneLayout.rawValue] { return saved }
        if config.sceneLayout == .chatStage {
            return LogoPlacement(x: 0.355, y: 0.758, height: 30.0 / 1080.0)
        }
        if config.sceneLayout == .radioPanel {
            return LogoPlacement(x: 0.236, y: 0.018, height: 24.0 / 1080.0)
        }
        if config.sceneLayout == .mediaBeside {
            let g = MediaBesideLayout.geometry(bannerOn: config.showTurnoOverlay, hostOnRight: config.mediaBesideHostRight)
            return LogoPlacement(x: Double(g.host.minX + 0.012), y: Double(g.host.minY + 0.014), height: 24.0 / 1080.0)
        }
        return defaultHashtag(width: W, height: H)
    }

    public static func activeBadge(_ config: ConexCameraConfig, width W: CGFloat, height H: CGFloat) -> LogoPlacement {
        if let saved = config.liveBadgePlacements[config.sceneLayout.rawValue] { return saved }
        if config.sceneLayout == .chatStage {
            return LogoPlacement(x: 0.575, y: 0.062, height: 26.0 / 1080.0)
        }
        if config.sceneLayout == .radioPanel {
            return LogoPlacement(x: 0.378, y: 0.020, height: 22.0 / 1080.0)
        }
        if config.sceneLayout == .mediaBeside {
            let g = MediaBesideLayout.geometry(bannerOn: config.showTurnoOverlay, hostOnRight: config.mediaBesideHostRight)
            return LogoPlacement(x: Double(g.host.maxX - 0.075), y: Double(g.host.minY + 0.014), height: 24.0 / 1080.0)
        }
        return defaultBadge(width: W, height: H)
    }

    public static func hashtagBlock(config: ConexCameraConfig, width W: CGFloat, height H: CGFloat) -> HashtagBlock? {
        let raw = HashtagLayout.lines(from: config.turnoHashtag)
        guard config.showHashtag, !raw.isEmpty, W > 1, H > 1 else { return nil }
        let place = activeHashtag(config, width: W, height: H)
        let scale = H / 1080
        let font = min(max(CGFloat(place.height) * H, 16 * scale), 72 * scale)
        let x = min(max(0, CGFloat(place.x) * W), W - 40 * scale)
        let maxW = max(80 * scale, W - x - 24 * scale)
        let measured = measuredHashtag(text: config.turnoHashtag, font: font, maxWidth: maxW, scale: scale)
        let top = min(max(0, CGFloat(place.y) * H), max(0, H - measured.height))
        let rect = NSRect(x: x, y: H - top - measured.height, width: max(measured.width, 8), height: measured.height)
        return HashtagBlock(rect: rect, lines: measured.lines)
    }

    public static func liveBadgeBlock(config: ConexCameraConfig, width W: CGFloat, height H: CGFloat) -> NSRect? {
        guard config.bannerShowLiveBadge, W > 1, H > 1 else { return nil }
        let place = activeBadge(config, width: W, height: H)
        let scale = H / 1080
        let h = min(max(CGFloat(place.height) * H, 18 * scale), 56 * scale)
        let w = h * badgeAspect
        let x = min(max(0, CGFloat(place.x) * W), max(0, W - w))
        let top = min(max(0, CGFloat(place.y) * H), max(0, H - h))
        return NSRect(x: x, y: H - top - h, width: w, height: h)
    }

    public static func clampedHashtag(_ placement: LogoPlacement, width W: CGFloat, height H: CGFloat) -> LogoPlacement {
        var copy = placement
        let scale = H / 1080
        copy.height = min(Double(72 * scale / H), max(Double(16 * scale / H), copy.height))
        copy.x = min(0.92, max(0, copy.x))
        copy.y = min(0.96, max(0, copy.y))
        return copy
    }

    public static func clampedBadge(_ placement: LogoPlacement, width W: CGFloat, height H: CGFloat) -> LogoPlacement {
        var copy = placement
        let scale = H / 1080
        copy.height = min(Double(56 * scale / H), max(Double(18 * scale / H), copy.height))
        let widthFrac = copy.height * Double(badgeAspect) * Double(H / max(W, 1))
        copy.x = min(max(0, 1 - widthFrac), max(0, copy.x))
        copy.y = min(max(0, 1 - copy.height), max(0, copy.y))
        return copy
    }

    private static func measuredHashtag(text: String, font: CGFloat, maxWidth: CGFloat, scale: CGFloat) -> (lines: [HashtagLayout.Line], width: CGFloat, height: CGFloat) {
        let raw = HashtagLayout.lines(from: text)
        let lines = raw.map { HashtagLayout.fitted(text: $0, maxWidth: maxWidth, scale: scale, fontSize: font) }
        let gap = 4 * scale
        let width = lines.map(\.width).max() ?? 0
        let height = lines.reduce(CGFloat(0)) { $0 + $1.height } + gap * CGFloat(max(0, lines.count - 1))
        return (lines, width, height)
    }
}

/// Recuadros de video de los diseños con tarjetas (en coordenadas del cuadro, y = 0 arriba).
/// Son los del compositor: ahí no se pinta el estadio de fondo.
public enum StageCards {
    public static func videoRects(_ layout: SceneLayoutKind) -> [CGRect]? {
        func uv(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> CGRect {
            CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
        }
        switch layout {
        case .twoUp:
            return [uv(0.040, 0.130, 0.488, 0.810), uv(0.512, 0.130, 0.960, 0.810)]
        case .multiGrid:
            return [uv(0.120, 0.120, 0.488, 0.455), uv(0.512, 0.120, 0.880, 0.455),
                    uv(0.120, 0.485, 0.488, 0.820), uv(0.512, 0.485, 0.880, 0.820)]
        case .interview:
            return [uv(0.028, 0.095, 0.688, 0.860), uv(0.712, 0.170, 0.972, 0.785)]
        case .trio:
            return [uv(0.026, 0.090, 0.628, 0.870), uv(0.652, 0.090, 0.974, 0.465), uv(0.652, 0.495, 0.974, 0.870)]
        default:
            return nil
        }
    }
}

/// Dónde sale la cámara en cada diseño, en coordenadas del cuadro (0 a 1, con y = 0 arriba).
/// Son los mismos rectángulos que usa el compositor; la tapa del ojo de la cámara cubre justo eso.
public enum CameraCover {
    public struct Region: Equatable, Sendable {
        public var rect: CGRect
        /// Un recuadro de otra fuente dentro de la cámara que queda a la vista (el invitado en "Yo protagonista").
        public var hole: CGRect?
    }

    static func uv(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> CGRect {
        CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }

    static func cornerPip(showTurnoOverlay: Bool) -> CGRect {
        showTurnoOverlay ? uv(0.700, 0.510, 0.965, 0.830) : uv(0.700, 0.620, 0.965, 0.940)
    }

    public static func region(layout: SceneLayoutKind, showTurnoOverlay: Bool, hasBed: Bool) -> Region {
        let full = uv(0, 0, 1, 1)
        switch layout {
        case .intro:
            return Region(rect: full)
        case .soloHost, .screenOnly:
            return Region(rect: hasBed ? cornerPip(showTurnoOverlay: showTurnoOverlay) : full)
        case .gamer:
            return Region(rect: cornerPip(showTurnoOverlay: showTurnoOverlay))
        case .twoUp:
            return Region(rect: uv(0.040, 0.130, 0.488, 0.810))
        case .multiGrid:
            return Region(rect: uv(0.120, 0.120, 0.488, 0.455))
        case .pipHost:
            let guest = showTurnoOverlay ? uv(0.035, 0.500, 0.300, 0.830) : uv(0.035, 0.620, 0.300, 0.945)
            return Region(rect: full, hole: guest)
        case .interview:
            return Region(rect: uv(0.028, 0.095, 0.688, 0.860))
        case .trio:
            return Region(rect: uv(0.026, 0.090, 0.628, 0.870))
        case .letterbox:
            return Region(rect: uv(0, 0.119, 1, 0.881))
        case .sideStage:
            return Region(rect: uv(0, 0, 0.70, 1))
        case .chatStage:
            return Region(rect: uv(0.345, 0.050, 0.655, 0.735))
        case .radioPanel:
            return Region(rect: RadioStageLayout.geometry(bannerOn: showTurnoOverlay).host)
        case .mediaBeside:
            return Region(rect: MediaBesideLayout.geometry(bannerOn: showTurnoOverlay, hostOnRight: true).host)
        }
    }

    public static func region(config: ConexCameraConfig, hasBed: Bool) -> Region {
        switch config.sceneLayout {
        case .radioPanel:
            return Region(rect: RadioStageLayout.geometry(cameraCount: config.radioCameraCount, showPhone: config.radioShowPhone, bannerOn: config.showTurnoOverlay).host)
        case .mediaBeside:
            return Region(rect: MediaBesideLayout.geometry(bannerOn: config.showTurnoOverlay, hostOnRight: config.mediaBesideHostRight).host)
        default:
            return region(layout: config.sceneLayout, showTurnoOverlay: config.showTurnoOverlay, hasBed: hasBed)
        }
    }
}

/// El comentario destacado: un recuadro grande abajo, sobre el cintillo y «Ahora suena».
/// Mientras está puesto, el chat chico del programa se esconde para que no se amontonen.
public enum FeaturedCommentLayout {
    public struct Plan: Equatable {
        public var card: NSRect
        public var authorOrigin: NSPoint
        public var bodyRect: NSRect
        public var bodySize: CGFloat
        public var authorSize: CGFloat
    }

    public static let maxBodyLines: CGFloat = 3

    /// El texto que se ve, sin espacios de sobra ni saltos de línea.
    public static func cleanText(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func bodyFont(_ size: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: .semibold)
    }

    public static func authorFont(_ size: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: .heavy)
    }

    public static func plan(config: ConexCameraConfig, width W: CGFloat, height H: CGFloat) -> Plan? {
        guard let line = config.featuredComment else { return nil }
        let text = cleanText(line.text)
        guard !text.isEmpty, W > 0, H > 0 else { return nil }
        let scale = H / 1080.0
        let margin = 28 * scale
        let pad = 22 * scale
        let accentW = 9 * scale

        // Ancho y lado según el diseño, para no tapar al invitado ni las columnas del chat.
        var x = margin
        var cardW = min(W * 0.46, 860 * scale)
        switch config.sceneLayout {
        case .pipHost:
            // El invitado va abajo a la izquierda: el recuadro sale a su derecha.
            x = 0.300 * W + 24 * scale
        case .chatStage:
            // Bajo la cámara, entre las dos columnas del chat.
            x = 0.345 * W
            cardW = 0.310 * W
        case .sideStage:
            cardW = min(cardW, 0.70 * W - margin - 16 * scale)
        case .radioPanel:
            cardW = min(W * 0.50, 920 * scale)
            x = (W - cardW) * 0.5
        case .mediaBeside:
            let g = MediaBesideLayout.geometry(bannerOn: config.showTurnoOverlay, hostOnRight: config.mediaBesideHostRight)
            x = g.stage.minX * W + 14 * scale
            cardW = min(g.stage.width * W - 28 * scale, 860 * scale)
        default:
            break
        }
        cardW = max(220 * scale, min(cardW, W - x - margin))

        let textW = cardW - accentW - pad * 2
        var bodySize: CGFloat = 32 * scale
        var bodyH = bodyHeight(text, size: bodySize, width: textW)
        while bodyH > lineHeight(bodySize) * maxBodyLines + 1, bodySize > 22 * scale {
            bodySize -= 2 * scale
            bodyH = bodyHeight(text, size: bodySize, width: textW)
        }
        bodyH = min(bodyH, ceil(lineHeight(bodySize) * maxBodyLines))
        let authorSize: CGFloat = 21 * scale
        let authorH = ceil(lineHeight(authorSize, font: authorFont(authorSize)))
        let gap = 6 * scale
        let cardH = pad + authorH + gap + bodyH + pad

        let bannerLift: CGFloat = config.showTurnoOverlay ? 168 * scale : 0
        let songVisible = config.showNowPlaying
            && !config.nowPlayingTitle.trimmingCharacters(in: .whitespaces).isEmpty
            && !config.pauseSlate
            && config.sceneLayout != .sideStage
            && config.sceneLayout != .chatStage
        let songRight = 28 * scale + min(560 * scale, W * 0.42)
        let songLift: CGFloat = songVisible && x < songRight ? 86 * scale : 0
        let y = 24 * scale + bannerLift + songLift

        let card = NSRect(x: x, y: y, width: cardW, height: cardH)
        let textX = card.minX + accentW + pad
        let bodyRect = NSRect(x: textX, y: card.minY + pad, width: textW, height: bodyH)
        let authorOrigin = NSPoint(x: textX, y: bodyRect.maxY + gap)
        return Plan(card: card, authorOrigin: authorOrigin, bodyRect: bodyRect, bodySize: bodySize, authorSize: authorSize)
    }

    static func lineHeight(_ size: CGFloat, font: NSFont? = nil) -> CGFloat {
        let f = font ?? bodyFont(size)
        return f.ascender - f.descender + f.leading
    }

    static func bodyHeight(_ text: String, size: CGFloat, width: CGFloat) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: bodyFont(size)]
        let box = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return ceil(box.height)
    }
}

/// Foto de los gráficos que dibuja el motor, para revisarlos sin salir al aire (FrescoCheck --graficos).
public enum OverlaySnapshot {
    /// `at`: segundo del reloj para fotografiar un cuadro de la animación de los títulos que rotan.
    public static func png(config: ConexCameraConfig, chat: [ChatOverlayLine] = [], width: Int = 1920, height: Int = 1080, at time: Double? = nil) -> Data? {
        let adapter = NV12Adapter(width: width, height: height, isCamera: true, cameraConfig: config)
        let headline = time.map { HeadlineCycle.state(config, now: $0) }
        guard let image = adapter.overlayImage(config: config, chat: chat, headline: headline) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Corre el compositor Metal real sobre un cuadro NV12 de prueba y devuelve la luminancia promedio de una región normalizada (0..1).
    public static func metalTestLuma(
        cameraY: UInt8,
        config: ConexCameraConfig,
        videoFrames: [UUID: CVPixelBuffer] = [:],
        sampleRegion: CGRect,
        width: Int = 320,
        height: Int = 180
    ) -> Double? {
        var src: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &src) == kCVReturnSuccess,
              let src else { return nil }
        CVPixelBufferLockBaseAddress(src, [])
        if let y = CVPixelBufferGetBaseAddressOfPlane(src, 0) {
            memset(y, Int32(cameraY), CVPixelBufferGetBytesPerRowOfPlane(src, 0) * CVPixelBufferGetHeightOfPlane(src, 0))
        }
        if let uv = CVPixelBufferGetBaseAddressOfPlane(src, 1) {
            memset(uv, 128, CVPixelBufferGetBytesPerRowOfPlane(src, 1) * CVPixelBufferGetHeightOfPlane(src, 1))
        }
        CVPixelBufferUnlockBaseAddress(src, [])

        let adapter = NV12Adapter(width: width, height: height, isCamera: true, cameraConfig: config)
        adapter.updateMediaFrames(videoFrames)
        guard let out = adapter.adapt(src, syncMediaLoad: true) else { return nil }

        CVPixelBufferLockBaseAddress(out, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(out, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(out, 0)
        let x0 = max(0, min(width - 1, Int(sampleRegion.minX * CGFloat(width))))
        let x1 = max(x0 + 1, min(width, Int(sampleRegion.maxX * CGFloat(width))))
        let y0 = max(0, min(height - 1, Int(sampleRegion.minY * CGFloat(height))))
        let y1 = max(y0 + 1, min(height, Int(sampleRegion.maxY * CGFloat(height))))
        var sum: Double = 0
        var count = 0
        for row in y0..<y1 {
            let rowPtr = yBase.advanced(by: row * stride)
            for col in x0..<x1 {
                sum += Double(rowPtr[col])
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : nil
    }
}

/// Logo del Sendero, con el fondo ya transparente. No entra en el estudio de música.
public enum StationLogo {
    private static let bundled: CGImage? = {
        guard let url = Bundle.module.url(forResource: "sendero-logo", withExtension: "png"),
              let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else { return nil }
        return rep.cgImage
    }()

    private static let cacheLock = NSLock()
    private static var cachedRevision = ""
    private static var cachedImage: CGImage?
    private static var cachedCustom = false

    public static var image: NSImage? {
        guard let bundled else { return nil }
        return NSImage(cgImage: bundled, size: NSSize(width: bundled.width, height: bundled.height))
    }

    /// Vacío usa el chuncho del estudio. Una ruta carga ese archivo una sola vez por modificación.
    public static func resolve(_ path: String) -> (image: CGImage?, custom: Bool) {
        let rev = revision(path: path)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if rev == cachedRevision { return (cachedImage, cachedCustom) }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty,
           let data = try? Data(contentsOf: URL(fileURLWithPath: trimmed)),
           let rep = NSBitmapImageRep(data: data),
           let cg = rep.cgImage, cg.width > 1, cg.height > 1 {
            cachedRevision = rev
            cachedImage = cg
            cachedCustom = true
            return (cg, true)
        }
        cachedRevision = rev
        cachedImage = bundled
        cachedCustom = false
        return (bundled, false)
    }

    public static func revision(path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "sendero" }
        let modified = (try? FileManager.default.attributesOfItem(atPath: trimmed)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        return "\(trimmed)|\(modified)"
    }

    public static func aspectRatio(path: String) -> CGFloat {
        let image = resolve(path).image ?? bundled
        guard let image, image.height > 0 else { return 584.0 / 640.0 }
        return CGFloat(image.width) / CGFloat(image.height)
    }

    public static func draw(in ctx: CGContext, rect: CGRect, path: String = "") {
        guard let cgImage = resolve(path).image else { return }
        let image = scaled(cgImage, path: path, width: Int(rect.width.rounded()), height: Int(rect.height.rounded())) ?? cgImage
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: rect)
        ctx.restoreGState()
    }

    private static let scaledLock = NSLock()
    private static var scaledCache: [String: CGImage] = [:]

    /// Reescalar el PNG original en alta calidad era la mitad del costo de dibujar los gráficos,
    /// y se hacía 10 veces por segundo. Ahora se guarda ya escalado y solo se rehace si cambia el logo o su tamaño.
    private static func scaled(_ image: CGImage, path: String, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let key = "\(revision(path: path))|\(width)x\(height)"
        scaledLock.lock()
        if let hit = scaledCache[key] {
            scaledLock.unlock()
            return hit
        }
        scaledLock.unlock()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let made = ctx.makeImage() else { return nil }
        scaledLock.lock()
        if scaledCache.count >= 6 { scaledCache.removeAll() }
        scaledCache[key] = made
        scaledLock.unlock()
        return made
    }

    public static func shows(brand: String, hashtag: String) -> Bool {
        let mark = (brand + " " + hashtag)
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "es"))
            .uppercased()
        return !mark.contains("MULTICANAL")
    }

    public static func shouldDraw(_ config: ConexCameraConfig) -> Bool {
        guard config.logoVisible, !config.logoHiddenLayouts.contains(config.sceneLayout.rawValue) else { return false }
        let resolved = resolve(config.logoPath)
        guard resolved.image != nil else { return false }
        if resolved.custom { return true }
        return shows(brand: config.turnoBrand, hashtag: config.turnoHashtag)
    }

    /// La Intro deja el chuncho grande dentro del cartel solo mientras no lo hayan movido ni cambiado.
    public static func usesIntroHero(_ config: ConexCameraConfig) -> Bool {
        guard config.sceneLayout == .intro, shouldDraw(config) else { return false }
        guard config.logoPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard config.logoPlacements[SceneLayoutKind.intro.rawValue] == nil else { return false }
        return shows(brand: config.turnoBrand, hashtag: config.turnoHashtag)
    }

    public static func box(width W: CGFloat, height H: CGFloat, scale: CGFloat, brand: String, hashtag: String) -> NSRect? {
        guard let size = fittedSize(height: 188 * scale, brand: brand, hashtag: hashtag) else { return nil }
        return NSRect(x: 24 * scale, y: H - size.height - 22 * scale, width: size.width, height: size.height)
    }

    public static func defaultPlacement(for layout: SceneLayoutKind, width W: CGFloat, height H: CGFloat, liftForBanner: Bool) -> LogoPlacement {
        if layout == .intro,
           let mark = introMark(width: W, height: H, scale: H / 1080, liftForBanner: liftForBanner, brand: "CONEX", hashtag: "#SENDERO") {
            return LogoPlacement(
                x: Double(mark.logo.minX / W),
                y: Double((H - mark.logo.maxY) / H),
                height: Double(mark.logo.height / H)
            )
        }
        if layout == .chatStage {
            return LogoPlacement(x: 0.358, y: 0.062, height: 0.10)
        }
        if layout == .radioPanel {
            return liftForBanner
                ? LogoPlacement(x: 0.952, y: 0.794, height: 0.058)
                : LogoPlacement(x: 0.942, y: 0.916, height: 0.068)
        }
        if layout == .mediaBeside {
            return LogoPlacement(x: 0.706, y: 0.068, height: 0.095)
        }
        return .corner
    }

    public static func activePlacement(_ config: ConexCameraConfig, width W: CGFloat, height H: CGFloat) -> LogoPlacement {
        if let saved = config.logoPlacements[config.sceneLayout.rawValue] { return saved }
        if config.sceneLayout == .mediaBeside {
            let g = MediaBesideLayout.geometry(bannerOn: config.showTurnoOverlay, hostOnRight: config.mediaBesideHostRight)
            return LogoPlacement(x: Double(g.host.minX + 0.012), y: Double(g.host.minY + 0.014), height: 0.095)
        }
        return defaultPlacement(for: config.sceneLayout, width: W, height: H, liftForBanner: config.showTurnoOverlay)
    }

    /// Logo libre. En la Intro sin mover, devuelve nil: lo pinta el cartel.
    public static func placedRect(config: ConexCameraConfig, width W: CGFloat, height H: CGFloat) -> NSRect? {
        guard shouldDraw(config), !usesIntroHero(config) else { return nil }
        let placement = activePlacement(config, width: W, height: H)
        return rect(for: placement, width: W, height: H, path: config.logoPath)
    }

    public static func rect(for placement: LogoPlacement, width W: CGFloat, height H: CGFloat, path: String) -> NSRect? {
        guard W > 1, H > 1, let image = resolve(path).image, image.width > 1, image.height > 1 else { return nil }
        let frameAspect = W / H
        let pixelAspect = CGFloat(image.width) / CGFloat(image.height)
        let placed = placement.clamped(pixelAspect: pixelAspect, frameAspect: frameAspect)
        let height = CGFloat(placed.height) * H
        let width = height * pixelAspect
        let top = CGFloat(placed.y) * H
        return NSRect(x: CGFloat(placed.x) * W, y: H - top - height, width: width, height: height)
    }

    /// El hashtag se corre solo si el logo tapa la esquina superior izquierda.
    public static func tagX(logo: NSRect?, width W: CGFloat, height H: CGFloat, scale: CGFloat) -> CGFloat {
        let base = 68 * scale
        guard let logo else { return base }
        let coversTag = logo.maxY > H - 80 * scale && logo.minX < W * 0.42
        if coversTag { return max(base, logo.maxX + 14 * scale) }
        return base
    }

    /// Cartel de la Intro: el chuncho grande, centrado, sobre el título.
    public static func introMark(width W: CGFloat, height H: CGFloat, scale: CGFloat, liftForBanner: Bool, brand: String, hashtag: String) -> (card: NSRect, logo: NSRect)? {
        guard let size = fittedSize(height: 236 * scale, brand: brand, hashtag: hashtag) else { return nil }
        let cardW = min(W - 120 * scale, 1040 * scale)
        let cardH = min(H * 0.60, 600 * scale)
        let nudge: CGFloat = liftForBanner ? 28 * scale : 0
        let card = NSRect(x: (W - cardW) * 0.5, y: (H - cardH) * 0.5 + nudge, width: cardW, height: cardH)
        let logo = NSRect(
            x: card.midX - size.width * 0.5,
            y: card.maxY - size.height - 28 * scale,
            width: size.width,
            height: size.height
        )
        guard card.minY > 150 * scale, logo.maxY < H - 72 * scale, logo.minX > card.minX else { return nil }
        return (card, logo)
    }

    private static func fittedSize(height: CGFloat, brand: String, hashtag: String) -> NSSize? {
        guard shows(brand: brand, hashtag: hashtag), let bundled, bundled.width > 1, bundled.height > 1 else { return nil }
        let width = height * (CGFloat(bundled.width) / CGFloat(bundled.height))
        return NSSize(width: width, height: height)
    }

    /// La esquina del archivo es transparente y el centro del chuncho sigue opaco.
    /// Se lee el PNG directo: NSImage aplana el alfa sobre blanco al pedir un CGImage.
    public static func transparencyCheck() -> Bool {
        guard let url = Bundle.module.url(forResource: "sendero-logo", withExtension: "png"),
              let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data),
              rep.pixelsWide > 8, rep.pixelsHigh > 8,
              let corner = rep.colorAt(x: 0, y: 0),
              let mid = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2) else { return false }
        return corner.alphaComponent < 0.05 && mid.alphaComponent > 0.8
    }
}

private let cameraEnhancerShader = """
#include <metal_stdlib>
using namespace metal;

struct CamParams {
    float denoise;
    float blackCrush;
    float contrast;
    float exposure;
    float sharpness;
    float warmth;
    float saturation;
    float vignette;
    float glareReduction;
    float showOverlay;
    int layoutMode;
    int transitionKind;
    float transitionProgress;
    float hasSecondary;
    float isCameraMain;
    float lensCos;
    float lensSin;
    float lensAspect;
    float lensWeight;
    float4 lensA;
    float4 lensB;
    float hasGuest2;
    float hasGuest3;
    float hasBed;
    float bannerOn;
    float preserveBg;
    float dynCount;
    float dynPhoneVideo;
    float dynCornerY;
    float4 dynSlot0;
    float4 dynSlot1;
    float4 dynSlot2;
    float4 dynSlot3;
    float4 dynPhone;
    float dynPhoneCornerY;
    float dynPad0;
    float dynPad1;
    float dynPad2;
};

struct MediaLayerGPU {
    float4 rect;
    uint2 origin;
    uint2 fullSize;
    float frameAspect;
    float texAspect;
    float cornerY;
    float opacity;
    float fitMode;
    float drawBorder;
    float fillMatte;
    float fullHeight;
};

struct TransitionGPU {
    int transitionKind;
    float transitionProgress;
    float pad0;
    float pad1;
};

// 1 dentro de los lentes detectados por Vision, 0 fuera, con borde suave.
// Sin cara detectada vale 0: el anti-reflejo no toca el resto de la imagen.
static inline float lensMaskAt(float2 uv, constant CamParams &p) {
    if (p.lensWeight < 0.001) return 0.0;
    float best = 0.0;
    for (int i = 0; i < 2; i++) {
        float4 L = (i == 0) ? p.lensA : p.lensB;
        float2 d = (uv - L.xy) * float2(p.lensAspect, 1.0);
        float2 r = float2(d.x * p.lensCos + d.y * p.lensSin, -d.x * p.lensSin + d.y * p.lensCos);
        float e = length(r / max(L.zw, float2(0.0001)));
        best = max(best, 1.0 - smoothstep(0.72, 1.0, e));
    }
    return best * p.lensWeight;
}

static inline float sampleEnhancedLuma(
    texture2d<float, access::sample> yIn,
    sampler s,
    float2 uv,
    constant CamParams &p
) {
    float2 texel = 1.25 / float2(yIn.get_width(), yIn.get_height());
    float c = yIn.sample(s, uv).r;
    float rawLuma = clamp((c - 0.062745) * 1.164384, 0.0, 1.0);
    float y = c;
    float lensMask = (p.glareReduction > 0.01) ? lensMaskAt(uv, p) : 0.0;
    float strength = clamp(p.glareReduction, 0.0, 1.0);
    float glareMask = smoothstep(0.60, 0.92, rawLuma) * strength * lensMask;

    // Relleno: el reflejo es una mancha más clara que lo que la rodea dentro del lente.
    // Se compara con dos anillos de muestras y se baja hacia ese fondo; los ojos (oscuros) quedan.
    float fillMask = 0.0;
    float glareBase = rawLuma;
    if (lensMask > 0.005) {
        float R = p.lensA.w;
        float2 toUV = float2(1.0 / max(p.lensAspect, 0.01), 1.0);
        float mn = 1.0;
        float sum = 0.0;
        for (int k = 0; k < 16; k++) {
            float ang = float(k & 7) * 0.785398 + (k >= 8 ? 0.392699 : 0.0);
            float rad = (k < 8) ? R * 0.30 : R * 0.62;
            float2 o = float2(cos(ang), sin(ang)) * rad * toUV;
            float v = clamp((yIn.sample(s, uv + o).r - 0.062745) * 1.164384, 0.0, 1.0);
            mn = min(mn, v);
            sum += v;
        }
        glareBase = mix(mn, sum / 16.0, 0.45);
        float lift = rawLuma - glareBase;
        fillMask = smoothstep(0.03, 0.15, lift) * smoothstep(0.36, 0.66, rawLuma) * strength * lensMask;
    }

    if (p.denoise > 0.01 || p.sharpness > 0.01 || glareMask > 0.005) {
        float n  = yIn.sample(s, uv + float2(0.0, -texel.y)).r;
        float so = yIn.sample(s, uv + float2(0.0,  texel.y)).r;
        float e  = yIn.sample(s, uv + float2( texel.x, 0.0)).r;
        float we = yIn.sample(s, uv + float2(-texel.x, 0.0)).r;
        float avgCross = 0.25 * (n + so + e + we);
        float detail = c - avgCross;

        if (p.denoise > 0.01) {
            float shadowBoost = 1.45 - 0.65 * rawLuma;
            float invThresh = 1.0 / max(0.008, (0.028 + p.denoise * 0.085) * shadowBoost);
            float wn  = 1.0 / (1.0 + abs(n  - c) * invThresh);
            float ws  = 1.0 / (1.0 + abs(so - c) * invThresh);
            float wew = 1.0 / (1.0 + abs(e  - c) * invThresh);
            float ww  = 1.0 / (1.0 + abs(we - c) * invThresh);
            float sumW = 1.0 + wn + ws + wew + ww;
            float smoothY = (c + n * wn + so * ws + e * wew + we * ww) / sumW;
            float effDenoise = clamp(p.denoise * (1.0 - glareMask * 0.75), 0.0, 1.0);
            y = mix(c, smoothY, effDenoise);
        }

        if (p.sharpness > 0.01) {
            float edgeGate = smoothstep(0.014, 0.055, abs(detail));
            y += detail * p.sharpness * 1.65 * edgeGate;
        }

        if (glareMask > 0.005) {
            float2 wideTex = texel * 3.2;
            float wn1 = yIn.sample(s, uv + float2(0.0, -wideTex.y)).r;
            float ws1 = yIn.sample(s, uv + float2(0.0,  wideTex.y)).r;
            float we1 = yIn.sample(s, uv + float2( wideTex.x, 0.0)).r;
            float ww1 = yIn.sample(s, uv + float2(-wideTex.x, 0.0)).r;
            float wideAvg = 0.25 * (wn1 + ws1 + we1 + ww1);
            float wideDetail = c - wideAvg;
            float eyeContrast = (wideDetail < 0.0 ? wideDetail * 3.4 : -wideDetail * 0.85) + (detail < 0.0 ? detail * 2.2 : -detail * 0.65);
            y += eyeContrast * glareMask;
        }
    }

    float luma = clamp((y - 0.062745) * 1.164384, 0.0, 1.0);

    if (fillMask > 0.005) {
        // Queda un cuarto del brillo extra para que no parezca un parche plano.
        float target = glareBase + max(0.0, luma - glareBase) * 0.25;
        luma = mix(luma, target, fillMask);
    }

    if (glareMask > 0.005) {
        // Lo que sigue muy blanco (mancha más grande que los anillos) se comprime.
        float excess = max(0.0, luma - 0.45);
        float compressed = 0.45 + excess / (1.0 + excess * 2.6 * strength);
        luma = mix(luma, compressed, glareMask);
    }

    float floorVal = p.blackCrush * 0.145;
    luma = clamp((luma - floorVal) / max(1.0 - floorVal, 0.001), 0.0, 1.0);
    float toe = luma * luma / max(luma + 0.06 * p.blackCrush, 0.001);
    luma = mix(luma, toe, clamp(p.blackCrush * 0.65, 0.0, 1.0));

    float safeExposure = p.exposure * (1.0 - glareMask * 0.85);
    luma = pow(luma, max(0.38, 1.0 - safeExposure * 0.48));

    float centered = luma - 0.5;
    luma = clamp(0.5 + centered * p.contrast, 0.0, 1.0);
    float sCurve = luma * luma * (3.0 - 2.0 * luma);
    luma = mix(luma, sCurve, clamp((p.contrast - 1.0) * 0.85, 0.0, 0.65));

    float2 d = (uv - 0.5) * float2(1.0, 0.78);
    float vig = clamp(1.0 - dot(d, d) * p.vignette * 1.65, 0.12, 1.0);
    luma *= vig;

    return luma;
}

static inline float2 sampleEnhancedChroma(
    texture2d<float, access::sample> uvIn,
    sampler s,
    float2 uv,
    constant CamParams &p
) {
    float2 texel = 1.5 / float2(uvIn.get_width(), uvIn.get_height());
    float2 c  = uvIn.sample(s, uv).rg;
    float2 n  = uvIn.sample(s, uv + float2(0.0, -texel.y)).rg;
    float2 so = uvIn.sample(s, uv + float2(0.0,  texel.y)).rg;
    float2 e  = uvIn.sample(s, uv + float2( texel.x, 0.0)).rg;
    float2 we = uvIn.sample(s, uv + float2(-texel.x, 0.0)).rg;

    float2 avg = (c * 2.0 + n + so + e + we) / 6.0;
    float2 cbcr = mix(c, avg, clamp(p.denoise * 0.9, 0.0, 1.0)) - float2(0.501961);

    float lensGlare = (p.glareReduction > 0.01) ? lensMaskAt(uv, p) * p.glareReduction : 0.0;
    if (lensGlare > 0.005) {
        // El antirreflejo de los lentes devuelve un tinte azul o violeta: dentro del lente se corre hacia la piel.
        float blueExcess = max(0.0, cbcr.x + 0.015);
        cbcr.x -= blueExcess * lensGlare * 0.68;
        cbcr.y += blueExcess * lensGlare * 0.35;
    }

    cbcr.x -= p.warmth * 0.045;
    cbcr.y += p.warmth * 0.055;
    cbcr *= p.saturation;
    return cbcr;
}

static inline bool insideRect(float2 uv, float4 r) {
    return uv.x >= r.x && uv.x <= r.z && uv.y >= r.y && uv.y <= r.w;
}

static inline float2 mapRectUV(float2 uv, float4 r, float aspectCropX) {
    float lx = (uv.x - r.x) / max(r.z - r.x, 0.0001);
    float ly = (uv.y - r.y) / max(r.w - r.y, 0.0001);
    return float2(0.5 + (lx - 0.5) * aspectCropX, ly);
}

static inline bool insideRoundedRect(float2 uv, float4 r, float radiusY, float frameAspect) {
    if (!insideRect(uv, r)) return false;
    float2 halfSize = (r.zw - r.xy) * 0.5;
    float2 center = (r.xy + r.zw) * 0.5;
    float2 p = (abs(uv - center) - halfSize) * float2(frameAspect, 1.0);
    float rad = min(radiusY, min(halfSize.x * frameAspect, halfSize.y));
    float2 q = p + float2(rad);
    return (length(max(q, float2(0.0))) - rad) <= 0.0;
}

static inline float2 mapCoverUV(float2 uv, float4 r, float frameAspect, float texAspect) {
    float lx = (uv.x - r.x) / max(r.z - r.x, 0.0001);
    float ly = (uv.y - r.y) / max(r.w - r.y, 0.0001);
    float boxAspect = ((r.z - r.x) * frameAspect) / max(r.w - r.y, 0.0001);
    if (texAspect >= boxAspect) {
        float cropX = boxAspect / max(texAspect, 0.001);
        return float2(0.5 + (lx - 0.5) * cropX, ly);
    } else {
        float cropY = texAspect / max(boxAspect, 0.001);
        return float2(lx, 0.5 + (ly - 0.5) * cropY);
    }
}

static inline float planeLuma(texture2d<float, access::sample> tex, sampler s, float2 uv) {
    return clamp((tex.sample(s, uv).r - 0.062745) * 1.164384, 0.0, 1.0);
}

static inline float2 planeChroma(texture2d<float, access::sample> tex, sampler s, float2 uv) {
    return tex.sample(s, uv).rg - float2(0.501961);
}

kernel void enhance_luma(
    texture2d<float, access::sample> yIn [[texture(0)]],
    texture2d<float, access::read_write> yOut [[texture(1)]],
    texture2d<float, access::sample> overlayTex [[texture(2)]],
    texture2d<float, access::sample> fromY [[texture(3)]],
    texture2d<float, access::sample> secY [[texture(4)]],
    texture2d<float, access::sample> g2Y [[texture(5)]],
    texture2d<float, access::sample> g3Y [[texture(6)]],
    texture2d<float, access::sample> bedY [[texture(7)]],
    constant CamParams &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = yOut.get_width();
    uint h = yOut.get_height();
    if (gid.x >= w || gid.y >= h) return;

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float t = clamp(p.transitionProgress, 0.0, 1.0);
    float st = t * t * (3.0 - 2.0 * t);

    // Transición Slide: si estamos a la izquierda del borde deslizante, dibujar escena saliente
    float2 sceneUV = uv;
    if (p.transitionKind == 2 && t < 0.999) {
        float splitX = 1.0 - st;
        if (uv.x < splitX) {
            float prev = fromY.sample(s, float2(uv.x + st, uv.y)).r;
            yOut.write(float4(prev, 0.0, 0.0, 1.0), gid);
            return;
        }
        sceneUV.x = uv.x - splitX;
    } else if (p.transitionKind == 3 && t < 0.999) {
        float z = mix(1.18, 1.0, st);
        sceneUV = clamp((uv - 0.5) / z + 0.5, 0.0, 1.0);
    }

    float luma = 0.05;
    bool writePixel = true;

    if (p.layoutMode == 1) {
        // Intro / Portada: cámara con zoom suave y oscurecida detrás del cartel de inicio
        float2 introUV = clamp((sceneUV - 0.5) * 0.90 + 0.5, 0.0, 1.0);
        luma = sampleEnhancedLuma(yIn, s, introUV, p) * 0.34;
    } else if (p.layoutMode == 2) {
        // Yo + Invitado (Split 2 estilo Restream / Zoom)
        float4 leftCard  = float4(0.040, 0.130, 0.488, 0.810);
        float4 rightCard = float4(0.512, 0.130, 0.960, 0.810);
        float bgGlow = 0.065 - 0.035 * length(sceneUV - 0.5);
        luma = max(0.025, bgGlow);
        if (insideRect(sceneUV, leftCard)) {
            float2 cUV = mapRectUV(sceneUV, leftCard, 0.66);
            luma = sampleEnhancedLuma(yIn, s, cUV, p);
        } else if (insideRect(sceneUV, rightCard)) {
            if (p.hasSecondary > 0.5) {
                float2 gUV = mapRectUV(sceneUV, rightCard, 0.66);
                float gy = secY.sample(s, gUV).r;
                luma = clamp((gy - 0.062745) * 1.164384, 0.0, 1.0);
            } else {
                float2 local = (sceneUV - rightCard.xy) / (rightCard.zw - rightCard.xy);
                luma = 0.095 - 0.03 * length(local - 0.5);
            }
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 3) {
        // Más Invitados: cada recuadro es un invitado distinto.
        float4 c1 = float4(0.120, 0.120, 0.488, 0.455);
        float4 c2 = float4(0.512, 0.120, 0.880, 0.455);
        float4 c3 = float4(0.120, 0.485, 0.488, 0.820);
        float4 c4 = float4(0.512, 0.485, 0.880, 0.820);
        luma = p.hasBed > 0.5 ? planeLuma(bedY, s, sceneUV) : max(0.025, 0.06 - 0.03 * length(sceneUV - 0.5));
        if (insideRect(sceneUV, c1)) {
            luma = sampleEnhancedLuma(yIn, s, mapRectUV(sceneUV, c1, 1.0), p);
        } else if (insideRect(sceneUV, c2)) {
            luma = (p.hasSecondary > 0.5) ? planeLuma(secY, s, mapRectUV(sceneUV, c2, 1.0)) : 0.09;
        } else if (insideRect(sceneUV, c3)) {
            luma = (p.hasGuest2 > 0.5) ? planeLuma(g2Y, s, mapRectUV(sceneUV, c3, 1.0)) : 0.085;
        } else if (insideRect(sceneUV, c4)) {
            luma = (p.hasGuest3 > 0.5) ? planeLuma(g3Y, s, mapRectUV(sceneUV, c4, 1.0)) : 0.09;
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 4) {
        // Gamer / Streamer: Fondo = Pantalla/Juego completo · Esquina = Mi Cámara (Facecam con look cine)
        float4 pipRect = (p.bannerOn > 0.5)
            ? float4(0.700, 0.510, 0.965, 0.830)
            : float4(0.700, 0.620, 0.965, 0.940);
        if (insideRect(sceneUV, pipRect)) {
            float2 cUV = mapRectUV(sceneUV, pipRect, 1.0);
            if (p.isCameraMain > 0.5) {
                luma = sampleEnhancedLuma(yIn, s, cUV, p);
            } else if (p.hasSecondary > 0.5) {
                luma = clamp((secY.sample(s, cUV).r - 0.062745) * 1.164384, 0.0, 1.0);
            } else {
                luma = sampleEnhancedLuma(yIn, s, cUV, p);
            }
        } else {
            if (p.isCameraMain > 0.5) {
                if (p.hasSecondary > 0.5) {
                    luma = clamp((secY.sample(s, sceneUV).r - 0.062745) * 1.164384, 0.0, 1.0);
                } else {
                    luma = sampleEnhancedLuma(yIn, s, sceneUV, p) * 0.40;
                }
            } else {
                luma = clamp((yIn.sample(s, sceneUV).r - 0.062745) * 1.164384, 0.0, 1.0);
            }
        }
    } else if (p.layoutMode == 5) {
        // Yo protagonista: cámara completa y el invitado en un recuadro.
        float4 pip = (p.bannerOn > 0.5) ? float4(0.035, 0.500, 0.300, 0.830) : float4(0.035, 0.620, 0.300, 0.945);
        if (insideRect(sceneUV, pip)) {
            luma = (p.hasSecondary > 0.5) ? planeLuma(secY, s, mapRectUV(sceneUV, pip, 1.0)) : 0.09;
        } else {
            luma = sampleEnhancedLuma(yIn, s, sceneUV, p);
        }
    } else if (p.layoutMode == 6) {
        float4 host = float4(0.028, 0.095, 0.688, 0.860);
        float4 guest = float4(0.712, 0.170, 0.972, 0.785);
        luma = p.hasBed > 0.5 ? planeLuma(bedY, s, sceneUV) : max(0.025, 0.055 - 0.02 * length(sceneUV - 0.5));
        if (insideRect(sceneUV, host)) {
            luma = sampleEnhancedLuma(yIn, s, mapRectUV(sceneUV, host, 0.78), p);
        } else if (insideRect(sceneUV, guest)) {
            luma = (p.hasSecondary > 0.5) ? planeLuma(secY, s, mapRectUV(sceneUV, guest, 0.72)) : 0.09;
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 7) {
        float4 host = float4(0.026, 0.090, 0.628, 0.870);
        float4 g1 = float4(0.652, 0.090, 0.974, 0.465);
        float4 g2 = float4(0.652, 0.495, 0.974, 0.870);
        luma = p.hasBed > 0.5 ? planeLuma(bedY, s, sceneUV) : 0.04;
        if (insideRect(sceneUV, host)) {
            luma = sampleEnhancedLuma(yIn, s, mapRectUV(sceneUV, host, 0.82), p);
        } else if (insideRect(sceneUV, g1)) {
            luma = (p.hasSecondary > 0.5) ? planeLuma(secY, s, mapRectUV(sceneUV, g1, 1.0)) : 0.09;
        } else if (insideRect(sceneUV, g2)) {
            luma = (p.hasGuest2 > 0.5) ? planeLuma(g2Y, s, mapRectUV(sceneUV, g2, 1.0)) : 0.085;
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 8) {
        if (sceneUV.y < 0.119 || sceneUV.y > 0.881) {
            if (p.preserveBg > 0.5) {
                writePixel = false;
            } else {
                luma = p.hasBed > 0.5 ? planeLuma(bedY, s, sceneUV) * 0.35 : 0.018;
            }
        } else {
            float ly = (sceneUV.y - 0.119) / 0.762;
            luma = sampleEnhancedLuma(yIn, s, float2(sceneUV.x, ly), p);
        }
    } else if (p.layoutMode == 9) {
        if (sceneUV.x < 0.70) {
            luma = sampleEnhancedLuma(yIn, s, float2(sceneUV.x / 0.70, sceneUV.y), p);
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        } else {
            luma = 0.032;
        }
    } else if (p.layoutMode == 10) {
        // Yo al centro. El mismo rectángulo está en drawChatStage.
        float4 host = float4(0.345, 0.050, 0.655, 0.735);
        luma = 0.028;
        if (insideRect(sceneUV, host)) {
            luma = sampleEnhancedLuma(yIn, s, mapRectUV(sceneUV, host, 0.45), p);
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 11) {
        // Mesa Radio dinámica: 1 a 4 cámaras + teléfono opcional desde RadioStageLayout.
        float frameAspect = float(w) / max(1.0, float(h));
        float cardRad = p.dynCornerY;
        float phoneRad = p.dynPhoneCornerY;
        luma = p.hasBed > 0.5 ? planeLuma(bedY, s, sceneUV) : 0.025;
        if (p.dynSlot0.z > p.dynSlot0.x && insideRoundedRect(sceneUV, p.dynSlot0, cardRad, frameAspect)) {
            float ta = float(yIn.get_width()) / max(1.0, float(yIn.get_height()));
            luma = sampleEnhancedLuma(yIn, s, mapCoverUV(sceneUV, p.dynSlot0, frameAspect, ta), p);
        } else if (p.dynCount >= 1.5 && p.dynSlot1.z > p.dynSlot1.x && insideRoundedRect(sceneUV, p.dynSlot1, cardRad, frameAspect)) {
            if (p.hasSecondary > 0.5) {
                float ta = float(secY.get_width()) / max(1.0, float(secY.get_height()));
                luma = planeLuma(secY, s, mapCoverUV(sceneUV, p.dynSlot1, frameAspect, ta));
            } else {
                luma = 0.055;
            }
        } else if (p.dynCount >= 2.5 && p.dynSlot2.z > p.dynSlot2.x && insideRoundedRect(sceneUV, p.dynSlot2, cardRad, frameAspect)) {
            if (p.hasGuest2 > 0.5) {
                float ta = float(g2Y.get_width()) / max(1.0, float(g2Y.get_height()));
                luma = planeLuma(g2Y, s, mapCoverUV(sceneUV, p.dynSlot2, frameAspect, ta));
            } else {
                luma = 0.055;
            }
        } else if (p.dynCount >= 3.5 && p.dynSlot3.z > p.dynSlot3.x && insideRoundedRect(sceneUV, p.dynSlot3, cardRad, frameAspect)) {
            if (p.hasGuest3 > 0.5) {
                float ta = float(g3Y.get_width()) / max(1.0, float(g3Y.get_height()));
                luma = planeLuma(g3Y, s, mapCoverUV(sceneUV, p.dynSlot3, frameAspect, ta));
            } else {
                luma = 0.055;
            }
        } else if (p.dynPhone.z > p.dynPhone.x && insideRoundedRect(sceneUV, p.dynPhone, phoneRad, frameAspect)) {
            if (p.dynPhoneVideo > 0.5 && p.hasGuest3 > 0.5) {
                float ta = float(g3Y.get_width()) / max(1.0, float(g3Y.get_height()));
                luma = planeLuma(g3Y, s, mapCoverUV(sceneUV, p.dynPhone, frameAspect, ta));
            } else {
                luma = 0.045;
            }
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 12) {
        // Navegando: escenario grande (navegador/ventana en secY, o imagen/video encima) + tu cámara al lado.
        float frameAspect = float(w) / max(1.0, float(h));
        float cardRad = p.dynCornerY;
        luma = p.hasBed > 0.5 ? planeLuma(bedY, s, sceneUV) : 0.028;
        if (p.dynSlot0.z > p.dynSlot0.x && insideRoundedRect(sceneUV, p.dynSlot0, cardRad, frameAspect)) {
            float ta = float(yIn.get_width()) / max(1.0, float(yIn.get_height()));
            luma = sampleEnhancedLuma(yIn, s, mapCoverUV(sceneUV, p.dynSlot0, frameAspect, ta), p);
        } else if (p.dynSlot1.z > p.dynSlot1.x && insideRoundedRect(sceneUV, p.dynSlot1, cardRad, frameAspect)) {
            if (p.hasSecondary > 0.5) {
                float4 r = p.dynSlot1;
                float2 local = (sceneUV - r.xy) / max(r.zw - r.xy, float2(0.0001));
                float boxAspect = ((r.z - r.x) * frameAspect) / max(0.0001, (r.w - r.y));
                float ta = float(secY.get_width()) / max(1.0, float(secY.get_height()));
                float2 fitUV = local;
                if (boxAspect > ta) {
                    float scale = boxAspect / max(0.01, ta);
                    fitUV.x = (local.x - 0.5) * scale + 0.5;
                } else {
                    float scale = ta / max(0.01, boxAspect);
                    fitUV.y = (local.y - 0.5) * scale + 0.5;
                }
                if (fitUV.x >= 0.0 && fitUV.x <= 1.0 && fitUV.y >= 0.0 && fitUV.y <= 1.0) {
                    luma = planeLuma(secY, s, fitUV);
                } else {
                    luma = 0.042;
                }
            } else {
                luma = 0.045;
            }
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else {
        // Solo Yo o Solo Pantalla. Con fondo, la cámara pasa a un recuadro.
        if (p.hasBed > 0.5) {
            float4 pip = (p.bannerOn > 0.5) ? float4(0.700, 0.510, 0.965, 0.830) : float4(0.700, 0.620, 0.965, 0.940);
            if (insideRect(sceneUV, pip)) {
                luma = sampleEnhancedLuma(yIn, s, mapRectUV(sceneUV, pip, 1.0), p);
            } else if (p.preserveBg > 0.5) {
                writePixel = false;
            } else {
                luma = planeLuma(bedY, s, sceneUV);
            }
        } else {
            luma = sampleEnhancedLuma(yIn, s, sceneUV, p);
        }
    }

    if (!writePixel) return;

    float outY = clamp(luma / 1.164384 + 0.062745, 0.062745, 0.921569);

    if (p.showOverlay > 0.5) {
        float4 ov = overlayTex.sample(s, sceneUV);
        if (ov.a > 0.005) {
            float3 rgb = clamp(ov.rgb / ov.a, 0.0, 1.0);
            float ovY = 0.062745 + (0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b) * 0.858824;
            outY = mix(outY, ovY, ov.a);
        }
    }

    // Mezcla de Transición de Escena en GPU (60 FPS)
    if (p.transitionKind > 0 && t < 0.999) {
        if (p.transitionKind == 1) {
            // Disolvencia (Fade)
            float prevY = fromY.sample(s, uv).r;
            outY = mix(prevY, outY, st);
        } else if (p.transitionKind == 2) {
            // Borde luminoso sutil en el corte del Slide
            float splitX = 1.0 - st;
            if (abs(uv.x - splitX) < 0.003) {
                outY = 0.85;
            }
        } else if (p.transitionKind == 3) {
            // Zoom Dinámico
            float2 outZoomUV = clamp((uv - 0.5) / mix(1.0, 0.82, st) + 0.5, 0.0, 1.0);
            float prevY = fromY.sample(s, outZoomUV).r;
            outY = mix(prevY, outY, st);
        } else if (p.transitionKind == 4) {
            // Fundido a Negro (Dip to Black)
            float blackY = 0.062745;
            if (st < 0.5) {
                float prevY = fromY.sample(s, uv).r;
                outY = mix(prevY, blackY, st * 2.0);
            } else {
                outY = mix(blackY, outY, (st - 0.5) * 2.0);
            }
        } else if (p.transitionKind == 5) {
            // Cortina TV (Wipe diagonal)
            float diag = uv.x * 0.92 + uv.y * 0.08;
            float edge = st * 1.08 - 0.04;
            float wMask = smoothstep(edge - 0.015, edge + 0.015, diag);
            float prevY = fromY.sample(s, uv).r;
            outY = mix(outY, prevY, wMask);
            if (abs(diag - edge) < 0.004) {
                outY = 0.82;
            }
        }
    }

    yOut.write(float4(outY, 0.0, 0.0, 1.0), gid);
}

kernel void enhance_chroma(
    texture2d<float, access::sample> uvIn [[texture(0)]],
    texture2d<float, access::read_write> uvOut [[texture(1)]],
    texture2d<float, access::sample> overlayTex [[texture(2)]],
    texture2d<float, access::sample> fromUV [[texture(3)]],
    texture2d<float, access::sample> secUV [[texture(4)]],
    texture2d<float, access::sample> g2UV [[texture(5)]],
    texture2d<float, access::sample> g3UV [[texture(6)]],
    texture2d<float, access::sample> bedUV [[texture(7)]],
    constant CamParams &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = uvOut.get_width();
    uint h = uvOut.get_height();
    if (gid.x >= w || gid.y >= h) return;

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float t = clamp(p.transitionProgress, 0.0, 1.0);
    float st = t * t * (3.0 - 2.0 * t);

    float2 sceneUV = uv;
    if (p.transitionKind == 2 && t < 0.999) {
        float splitX = 1.0 - st;
        if (uv.x < splitX) {
            float2 prev = fromUV.sample(s, float2(uv.x + st, uv.y)).rg;
            uvOut.write(float4(prev.x, prev.y, 0.0, 1.0), gid);
            return;
        }
        sceneUV.x = uv.x - splitX;
    } else if (p.transitionKind == 3 && t < 0.999) {
        float z = mix(1.18, 1.0, st);
        sceneUV = clamp((uv - 0.5) / z + 0.5, 0.0, 1.0);
    }

    float2 cbcr = float2(0.012, -0.008);
    bool writePixel = true;

    if (p.layoutMode == 1) {
        float2 introUV = clamp((sceneUV - 0.5) * 0.90 + 0.5, 0.0, 1.0);
        cbcr = sampleEnhancedChroma(uvIn, s, introUV, p) * 0.65;
    } else if (p.layoutMode == 2) {
        float4 leftCard  = float4(0.040, 0.130, 0.488, 0.810);
        float4 rightCard = float4(0.512, 0.130, 0.960, 0.810);
        if (insideRect(sceneUV, leftCard)) {
            float2 cUV = mapRectUV(sceneUV, leftCard, 0.66);
            cbcr = sampleEnhancedChroma(uvIn, s, cUV, p);
        } else if (insideRect(sceneUV, rightCard)) {
            if (p.hasSecondary > 0.5) {
                float2 gUV = mapRectUV(sceneUV, rightCard, 0.66);
                cbcr = secUV.sample(s, gUV).rg - float2(0.501961);
            } else {
                cbcr = float2(0.016, -0.010);
            }
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 3) {
        float4 c1 = float4(0.120, 0.120, 0.488, 0.455);
        float4 c2 = float4(0.512, 0.120, 0.880, 0.455);
        float4 c3 = float4(0.120, 0.485, 0.488, 0.820);
        float4 c4 = float4(0.512, 0.485, 0.880, 0.820);
        if (insideRect(sceneUV, c1)) {
            float2 cUV = mapRectUV(sceneUV, c1, 1.0);
            cbcr = sampleEnhancedChroma(uvIn, s, cUV, p);
        } else if (insideRect(sceneUV, c2)) {
            cbcr = (p.hasSecondary > 0.5) ? planeChroma(secUV, s, mapRectUV(sceneUV, c2, 1.0)) : float2(0.015, -0.009);
        } else if (insideRect(sceneUV, c3)) {
            cbcr = (p.hasGuest2 > 0.5) ? planeChroma(g2UV, s, mapRectUV(sceneUV, c3, 1.0)) : float2(0.015, -0.009);
        } else if (insideRect(sceneUV, c4)) {
            cbcr = (p.hasGuest3 > 0.5) ? planeChroma(g3UV, s, mapRectUV(sceneUV, c4, 1.0)) : float2(0.015, -0.009);
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        } else if (p.hasBed > 0.5) {
            cbcr = planeChroma(bedUV, s, sceneUV);
        }
    } else if (p.layoutMode == 4) {
        float4 pipRect = (p.bannerOn > 0.5)
            ? float4(0.700, 0.510, 0.965, 0.830)
            : float4(0.700, 0.620, 0.965, 0.940);
        if (insideRect(sceneUV, pipRect)) {
            float2 cUV = mapRectUV(sceneUV, pipRect, 1.0);
            if (p.isCameraMain > 0.5) {
                cbcr = sampleEnhancedChroma(uvIn, s, cUV, p);
            } else if (p.hasSecondary > 0.5) {
                cbcr = secUV.sample(s, cUV).rg - float2(0.501961);
            } else {
                cbcr = sampleEnhancedChroma(uvIn, s, cUV, p);
            }
        } else {
            if (p.isCameraMain > 0.5) {
                if (p.hasSecondary > 0.5) {
                    cbcr = secUV.sample(s, sceneUV).rg - float2(0.501961);
                } else {
                    cbcr = sampleEnhancedChroma(uvIn, s, sceneUV, p) * 0.6;
                }
            } else {
                cbcr = uvIn.sample(s, sceneUV).rg - float2(0.501961);
            }
        }
    } else if (p.layoutMode == 5) {
        float4 pip = (p.bannerOn > 0.5) ? float4(0.035, 0.500, 0.300, 0.830) : float4(0.035, 0.620, 0.300, 0.945);
        if (insideRect(sceneUV, pip) && p.hasSecondary > 0.5) {
            cbcr = planeChroma(secUV, s, mapRectUV(sceneUV, pip, 1.0));
        } else if (!insideRect(sceneUV, pip)) {
            cbcr = sampleEnhancedChroma(uvIn, s, sceneUV, p);
        }
    } else if (p.layoutMode == 6) {
        float4 host = float4(0.028, 0.095, 0.688, 0.860);
        float4 guest = float4(0.712, 0.170, 0.972, 0.785);
        if (insideRect(sceneUV, host)) {
            cbcr = sampleEnhancedChroma(uvIn, s, mapRectUV(sceneUV, host, 0.78), p);
        } else if (insideRect(sceneUV, guest) && p.hasSecondary > 0.5) {
            cbcr = planeChroma(secUV, s, mapRectUV(sceneUV, guest, 0.72));
        } else if (insideRect(sceneUV, guest)) {
            cbcr = float2(0.015, -0.009);
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        } else if (p.hasBed > 0.5) {
            cbcr = planeChroma(bedUV, s, sceneUV);
        }
    } else if (p.layoutMode == 7) {
        float4 host = float4(0.026, 0.090, 0.628, 0.870);
        float4 g1 = float4(0.652, 0.090, 0.974, 0.465);
        float4 g2 = float4(0.652, 0.495, 0.974, 0.870);
        if (insideRect(sceneUV, host)) {
            cbcr = sampleEnhancedChroma(uvIn, s, mapRectUV(sceneUV, host, 0.82), p);
        } else if (insideRect(sceneUV, g1) && p.hasSecondary > 0.5) {
            cbcr = planeChroma(secUV, s, mapRectUV(sceneUV, g1, 1.0));
        } else if (insideRect(sceneUV, g1)) {
            cbcr = float2(0.015, -0.009);
        } else if (insideRect(sceneUV, g2) && p.hasGuest2 > 0.5) {
            cbcr = planeChroma(g2UV, s, mapRectUV(sceneUV, g2, 1.0));
        } else if (insideRect(sceneUV, g2)) {
            cbcr = float2(0.015, -0.009);
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        } else if (p.hasBed > 0.5) {
            cbcr = planeChroma(bedUV, s, sceneUV);
        }
    } else if (p.layoutMode == 8) {
        if (sceneUV.y < 0.119 || sceneUV.y > 0.881) {
            if (p.preserveBg > 0.5) {
                writePixel = false;
            } else {
                cbcr = p.hasBed > 0.5 ? planeChroma(bedUV, s, sceneUV) * 0.35 : float2(0.0, 0.0);
            }
        } else {
            float ly = (sceneUV.y - 0.119) / 0.762;
            cbcr = sampleEnhancedChroma(uvIn, s, float2(sceneUV.x, ly), p);
        }
    } else if (p.layoutMode == 9) {
        if (sceneUV.x < 0.70) {
            cbcr = sampleEnhancedChroma(uvIn, s, float2(sceneUV.x / 0.70, sceneUV.y), p);
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 10) {
        float4 host = float4(0.345, 0.050, 0.655, 0.735);
        if (insideRect(sceneUV, host)) {
            cbcr = sampleEnhancedChroma(uvIn, s, mapRectUV(sceneUV, host, 0.45), p);
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        }
    } else if (p.layoutMode == 11) {
        float frameAspect = float(w) / max(1.0, float(h));
        float cardRad = p.dynCornerY;
        float phoneRad = p.dynPhoneCornerY;
        if (p.dynSlot0.z > p.dynSlot0.x && insideRoundedRect(sceneUV, p.dynSlot0, cardRad, frameAspect)) {
            float ta = float(uvIn.get_width()) / max(1.0, float(uvIn.get_height()));
            cbcr = sampleEnhancedChroma(uvIn, s, mapCoverUV(sceneUV, p.dynSlot0, frameAspect, ta), p);
        } else if (p.dynCount >= 1.5 && p.dynSlot1.z > p.dynSlot1.x && insideRoundedRect(sceneUV, p.dynSlot1, cardRad, frameAspect)) {
            if (p.hasSecondary > 0.5) {
                float ta = float(secUV.get_width()) / max(1.0, float(secUV.get_height()));
                cbcr = planeChroma(secUV, s, mapCoverUV(sceneUV, p.dynSlot1, frameAspect, ta));
            }
        } else if (p.dynCount >= 2.5 && p.dynSlot2.z > p.dynSlot2.x && insideRoundedRect(sceneUV, p.dynSlot2, cardRad, frameAspect)) {
            if (p.hasGuest2 > 0.5) {
                float ta = float(g2UV.get_width()) / max(1.0, float(g2UV.get_height()));
                cbcr = planeChroma(g2UV, s, mapCoverUV(sceneUV, p.dynSlot2, frameAspect, ta));
            }
        } else if (p.dynCount >= 3.5 && p.dynSlot3.z > p.dynSlot3.x && insideRoundedRect(sceneUV, p.dynSlot3, cardRad, frameAspect)) {
            if (p.hasGuest3 > 0.5) {
                float ta = float(g3UV.get_width()) / max(1.0, float(g3UV.get_height()));
                cbcr = planeChroma(g3UV, s, mapCoverUV(sceneUV, p.dynSlot3, frameAspect, ta));
            }
        } else if (p.dynPhone.z > p.dynPhone.x && insideRoundedRect(sceneUV, p.dynPhone, phoneRad, frameAspect)) {
            if (p.dynPhoneVideo > 0.5 && p.hasGuest3 > 0.5) {
                float ta = float(g3UV.get_width()) / max(1.0, float(g3UV.get_height()));
                cbcr = planeChroma(g3UV, s, mapCoverUV(sceneUV, p.dynPhone, frameAspect, ta));
            }
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        } else if (p.hasBed > 0.5) {
            cbcr = planeChroma(bedUV, s, sceneUV);
        }
    } else if (p.layoutMode == 12) {
        float frameAspect = float(w) / max(1.0, float(h));
        float cardRad = p.dynCornerY;
        if (p.dynSlot0.z > p.dynSlot0.x && insideRoundedRect(sceneUV, p.dynSlot0, cardRad, frameAspect)) {
            float ta = float(uvIn.get_width()) / max(1.0, float(uvIn.get_height()));
            cbcr = sampleEnhancedChroma(uvIn, s, mapCoverUV(sceneUV, p.dynSlot0, frameAspect, ta), p);
        } else if (p.dynSlot1.z > p.dynSlot1.x && insideRoundedRect(sceneUV, p.dynSlot1, cardRad, frameAspect)) {
            if (p.hasSecondary > 0.5) {
                float4 r = p.dynSlot1;
                float2 local = (sceneUV - r.xy) / max(r.zw - r.xy, float2(0.0001));
                float boxAspect = ((r.z - r.x) * frameAspect) / max(0.0001, (r.w - r.y));
                float ta = float(secUV.get_width()) / max(1.0, float(secUV.get_height()));
                float2 fitUV = local;
                if (boxAspect > ta) {
                    float scale = boxAspect / max(0.01, ta);
                    fitUV.x = (local.x - 0.5) * scale + 0.5;
                } else {
                    float scale = ta / max(0.01, boxAspect);
                    fitUV.y = (local.y - 0.5) * scale + 0.5;
                }
                if (fitUV.x >= 0.0 && fitUV.x <= 1.0 && fitUV.y >= 0.0 && fitUV.y <= 1.0) {
                    cbcr = planeChroma(secUV, s, fitUV);
                }
            }
        } else if (p.preserveBg > 0.5) {
            writePixel = false;
        } else if (p.hasBed > 0.5) {
            cbcr = planeChroma(bedUV, s, sceneUV);
        }
    } else {
        if (p.hasBed > 0.5) {
            float4 pip = (p.bannerOn > 0.5) ? float4(0.700, 0.510, 0.965, 0.830) : float4(0.700, 0.620, 0.965, 0.940);
            if (insideRect(sceneUV, pip)) {
                cbcr = sampleEnhancedChroma(uvIn, s, mapRectUV(sceneUV, pip, 1.0), p);
            } else if (p.preserveBg > 0.5) {
                writePixel = false;
            } else {
                cbcr = planeChroma(bedUV, s, sceneUV);
            }
        } else {
            cbcr = sampleEnhancedChroma(uvIn, s, sceneUV, p);
        }
    }

    if (!writePixel) return;

    float2 outUV = clamp(cbcr + float2(0.501961), 0.062745, 0.941176);

    if (p.showOverlay > 0.5) {
        float4 ov = overlayTex.sample(s, sceneUV);
        if (ov.a > 0.005) {
            float3 rgb = clamp(ov.rgb / ov.a, 0.0, 1.0);
            float ovCb = 0.501961 + (-0.114572 * rgb.r - 0.385428 * rgb.g + 0.5 * rgb.b) * 0.878431;
            float ovCr = 0.501961 + (0.5 * rgb.r - 0.454153 * rgb.g - 0.045847 * rgb.b) * 0.878431;
            outUV = mix(outUV, float2(ovCb, ovCr), ov.a);
        }
    }

    if (p.transitionKind > 0 && t < 0.999) {
        if (p.transitionKind == 1) {
            float2 prevUV = fromUV.sample(s, uv).rg;
            outUV = mix(prevUV, outUV, st);
        } else if (p.transitionKind == 3) {
            float2 outZoomUV = clamp((uv - 0.5) / mix(1.0, 0.82, st) + 0.5, 0.0, 1.0);
            float2 prevUV = fromUV.sample(s, outZoomUV).rg;
            outUV = mix(prevUV, outUV, st);
        } else if (p.transitionKind == 4) {
            float2 neutralUV = float2(0.501961, 0.501961);
            if (st < 0.5) {
                float2 prevUV = fromUV.sample(s, uv).rg;
                outUV = mix(prevUV, neutralUV, st * 2.0);
            } else {
                outUV = mix(neutralUV, outUV, (st - 0.5) * 2.0);
            }
        } else if (p.transitionKind == 5) {
            float diag = uv.x * 0.92 + uv.y * 0.08;
            float edge = st * 1.08 - 0.04;
            float wMask = smoothstep(edge - 0.015, edge + 0.015, diag);
            float2 prevUV = fromUV.sample(s, uv).rg;
            outUV = mix(outUV, prevUV, wMask);
        }
    }

    uvOut.write(float4(outUV.x, outUV.y, 0.0, 1.0), gid);
}

// MARK: - Kernels modulares para composición por capas (orden OBS + fuentes de imagen y video)

static inline float roundedBoxSDF(float2 uv, float4 r, float radiusY, float frameAspect) {
    float2 halfSize = (r.zw - r.xy) * 0.5;
    float2 center = (r.xy + r.zw) * 0.5;
    float2 q = (abs(uv - center) - halfSize) * float2(frameAspect, 1.0);
    float rad = min(radiusY, min(halfSize.x * frameAspect, halfSize.y));
    float2 qc = q + float2(rad);
    return length(max(qc, float2(0.0))) + min(max(qc.x, qc.y), 0.0) - rad;
}

static inline bool computeMediaTexUV(float2 uv, constant MediaLayerGPU &m, thread float2 &outUV) {
    float4 r = m.rect;
    float lx = (uv.x - r.x) / max(r.z - r.x, 0.0001);
    float ly = (uv.y - r.y) / max(r.w - r.y, 0.0001);
    float boxAspect = ((r.z - r.x) * m.frameAspect) / max(r.w - r.y, 0.0001);
    if (m.fitMode > 0.5) {
        // Cover / Llenar
        outUV = mapCoverUV(uv, r, m.frameAspect, m.texAspect);
        return true;
    }
    // Fit / Encajar sin recortar
    if (m.texAspect >= boxAspect) {
        float scaleY = boxAspect / max(m.texAspect, 0.001);
        outUV = float2(lx, (ly - 0.5) / max(scaleY, 0.001) + 0.5);
    } else {
        float scaleX = m.texAspect / max(boxAspect, 0.001);
        outUV = float2((lx - 0.5) / max(scaleX, 0.001) + 0.5, ly);
    }
    return outUV.x >= 0.0 && outUV.x <= 1.0 && outUV.y >= 0.0 && outUV.y <= 1.0;
}

kernel void clear_canvas_luma(
    texture2d<float, access::read_write> yOut [[texture(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= yOut.get_width() || gid.y >= yOut.get_height()) return;
    yOut.write(float4(0.088, 0.0, 0.0, 1.0), gid);
}

kernel void clear_canvas_chroma(
    texture2d<float, access::read_write> uvOut [[texture(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= uvOut.get_width() || gid.y >= uvOut.get_height()) return;
    uvOut.write(float4(0.514, 0.494, 0.0, 1.0), gid);
}

kernel void blend_rgba_luma(
    texture2d<float, access::read_write> yOut [[texture(0)]],
    texture2d<float, access::sample> overlayTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = yOut.get_width();
    uint h = yOut.get_height();
    if (gid.x >= w || gid.y >= h) return;
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float4 ov = overlayTex.sample(s, uv);
    if (ov.a <= 0.005) return;
    float3 rgb = clamp(ov.rgb / ov.a, 0.0, 1.0);
    float ovY = 0.062745 + (0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b) * 0.858824;
    float curY = yOut.read(gid).r;
    yOut.write(float4(mix(curY, ovY, ov.a), 0.0, 0.0, 1.0), gid);
}

kernel void blend_rgba_chroma(
    texture2d<float, access::read_write> uvOut [[texture(0)]],
    texture2d<float, access::sample> overlayTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = uvOut.get_width();
    uint h = uvOut.get_height();
    if (gid.x >= w || gid.y >= h) return;
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float4 ov = overlayTex.sample(s, uv);
    if (ov.a <= 0.005) return;
    float3 rgb = clamp(ov.rgb / ov.a, 0.0, 1.0);
    float ovCb = 0.501961 + (-0.114572 * rgb.r - 0.385428 * rgb.g + 0.5 * rgb.b) * 0.878431;
    float ovCr = 0.501961 + (0.5 * rgb.r - 0.454153 * rgb.g - 0.045847 * rgb.b) * 0.878431;
    float2 curUV = uvOut.read(gid).rg;
    float2 outUV = mix(curUV, float2(ovCb, ovCr), ov.a);
    uvOut.write(float4(outUV.x, outUV.y, 0.0, 1.0), gid);
}

kernel void blend_media_rgba_luma(
    texture2d<float, access::read_write> yOut [[texture(0)]],
    texture2d<float, access::sample> mediaTex [[texture(1)]],
    constant MediaLayerGPU &m [[buffer(0)]],
    uint2 tid [[thread_position_in_grid]]
) {
    uint2 gid = m.origin + tid;
    if (gid.x >= m.fullSize.x || gid.y >= m.fullSize.y) return;

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(m.fullSize);
    float d = roundedBoxSDF(uv, m.rect, m.cornerY, m.frameAspect);
    float aa = 1.25 / max(1.0, m.fullHeight);
    float cardMask = (m.cornerY > 0.0001) ? (1.0 - smoothstep(-aa, aa, d)) : (d <= 0.0 ? 1.0 : 0.0);

    float curY = yOut.read(gid).r;
    if (m.drawBorder > 0.5 && d > 0.0) {
        float shadowR = 0.022;
        if (d < shadowR) {
            float sh = exp(-d / (shadowR * 0.32)) * (1.0 - smoothstep(shadowR * 0.72, shadowR, d)) * 0.44 * m.opacity;
            yOut.write(float4(mix(curY, 0.062745, sh), 0.0, 0.0, 1.0), gid);
        }
        return;
    }
    if (cardMask <= 0.002) return;

    float2 texUV;
    bool inMedia = computeMediaTexUV(uv, m, texUV);
    float srcY = 0.095;
    float alpha = 0.0;
    if (inMedia) {
        float4 tex = mediaTex.sample(s, clamp(texUV, 0.0, 1.0));
        if (tex.a > 0.005) {
            float3 rgb = clamp(tex.rgb / tex.a, 0.0, 1.0);
            srcY = 0.062745 + (0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b) * 0.858824;
            alpha = tex.a * cardMask * m.opacity;
        } else if (m.fillMatte > 0.5) {
            srcY = 0.095;
            alpha = cardMask * m.opacity;
        }
    } else if (m.fillMatte > 0.5) {
        srcY = 0.095;
        alpha = cardMask * m.opacity;
    }

    float outY = (alpha > 0.002) ? mix(curY, srcY, alpha) : curY;
    if (m.drawBorder > 0.5 && d <= aa) {
        float rimW = 2.6 / max(1.0, m.fullHeight);
        float rim = smoothstep(-rimW * 1.5, -rimW * 0.15, d) * cardMask * 0.65 * m.opacity;
        outY = mix(outY, 0.84, rim);
    }
    yOut.write(float4(outY, 0.0, 0.0, 1.0), gid);
}

kernel void blend_media_rgba_chroma(
    texture2d<float, access::read_write> uvOut [[texture(0)]],
    texture2d<float, access::sample> mediaTex [[texture(1)]],
    constant MediaLayerGPU &m [[buffer(0)]],
    uint2 tid [[thread_position_in_grid]]
) {
    uint2 gid = m.origin + tid;
    if (gid.x >= m.fullSize.x || gid.y >= m.fullSize.y) return;

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(m.fullSize);
    float d = roundedBoxSDF(uv, m.rect, m.cornerY, m.frameAspect);
    float aa = 1.25 / max(1.0, m.fullHeight);
    float cardMask = (m.cornerY > 0.0001) ? (1.0 - smoothstep(-aa, aa, d)) : (d <= 0.0 ? 1.0 : 0.0);

    float2 curUV = uvOut.read(gid).rg;
    if (m.drawBorder > 0.5 && d > 0.0) {
        float shadowR = 0.022;
        if (d < shadowR) {
            float sh = exp(-d / (shadowR * 0.32)) * (1.0 - smoothstep(shadowR * 0.72, shadowR, d)) * 0.22 * m.opacity;
            float2 outUV = mix(curUV, float2(0.501961), sh);
            uvOut.write(float4(outUV.x, outUV.y, 0.0, 1.0), gid);
        }
        return;
    }
    if (cardMask <= 0.002) return;

    float2 texUV;
    bool inMedia = computeMediaTexUV(uv, m, texUV);
    float2 srcUV = float2(0.518, 0.492);
    float alpha = 0.0;
    if (inMedia) {
        float4 tex = mediaTex.sample(s, clamp(texUV, 0.0, 1.0));
        if (tex.a > 0.005) {
            float3 rgb = clamp(tex.rgb / tex.a, 0.0, 1.0);
            float cb = 0.501961 + (-0.114572 * rgb.r - 0.385428 * rgb.g + 0.5 * rgb.b) * 0.878431;
            float cr = 0.501961 + (0.5 * rgb.r - 0.454153 * rgb.g - 0.045847 * rgb.b) * 0.878431;
            srcUV = float2(cb, cr);
            alpha = tex.a * cardMask * m.opacity;
        } else if (m.fillMatte > 0.5) {
            alpha = cardMask * m.opacity;
        }
    } else if (m.fillMatte > 0.5) {
        alpha = cardMask * m.opacity;
    }

    float2 outUV = (alpha > 0.002) ? mix(curUV, srcUV, alpha) : curUV;
    if (m.drawBorder > 0.5 && d <= aa) {
        float rimW = 2.6 / max(1.0, m.fullHeight);
        float rim = smoothstep(-rimW * 1.5, -rimW * 0.15, d) * cardMask * 0.65 * m.opacity;
        outUV = mix(outUV, float2(0.57, 0.45), rim);
    }
    uvOut.write(float4(outUV.x, outUV.y, 0.0, 1.0), gid);
}

kernel void blend_media_nv12_luma(
    texture2d<float, access::read_write> yOut [[texture(0)]],
    texture2d<float, access::sample> mediaY [[texture(1)]],
    constant MediaLayerGPU &m [[buffer(0)]],
    uint2 tid [[thread_position_in_grid]]
) {
    uint2 gid = m.origin + tid;
    if (gid.x >= m.fullSize.x || gid.y >= m.fullSize.y) return;

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(m.fullSize);
    float d = roundedBoxSDF(uv, m.rect, m.cornerY, m.frameAspect);
    float aa = 1.25 / max(1.0, m.fullHeight);
    float cardMask = (m.cornerY > 0.0001) ? (1.0 - smoothstep(-aa, aa, d)) : (d <= 0.0 ? 1.0 : 0.0);

    float curY = yOut.read(gid).r;
    if (m.drawBorder > 0.5 && d > 0.0) {
        float shadowR = 0.022;
        if (d < shadowR) {
            float sh = exp(-d / (shadowR * 0.32)) * (1.0 - smoothstep(shadowR * 0.72, shadowR, d)) * 0.44 * m.opacity;
            yOut.write(float4(mix(curY, 0.062745, sh), 0.0, 0.0, 1.0), gid);
        }
        return;
    }
    if (cardMask <= 0.002) return;

    float2 texUV;
    bool inMedia = computeMediaTexUV(uv, m, texUV);
    float srcY = 0.095;
    float alpha = 0.0;
    if (inMedia) {
        srcY = mediaY.sample(s, clamp(texUV, 0.0, 1.0)).r;
        alpha = cardMask * m.opacity;
    } else if (m.fillMatte > 0.5) {
        alpha = cardMask * m.opacity;
    }

    float outY = (alpha > 0.002) ? mix(curY, srcY, alpha) : curY;
    if (m.drawBorder > 0.5 && d <= aa) {
        float rimW = 2.6 / max(1.0, m.fullHeight);
        float rim = smoothstep(-rimW * 1.5, -rimW * 0.15, d) * cardMask * 0.65 * m.opacity;
        outY = mix(outY, 0.84, rim);
    }
    yOut.write(float4(outY, 0.0, 0.0, 1.0), gid);
}

kernel void blend_media_nv12_chroma(
    texture2d<float, access::read_write> uvOut [[texture(0)]],
    texture2d<float, access::sample> mediaUV [[texture(1)]],
    constant MediaLayerGPU &m [[buffer(0)]],
    uint2 tid [[thread_position_in_grid]]
) {
    uint2 gid = m.origin + tid;
    if (gid.x >= m.fullSize.x || gid.y >= m.fullSize.y) return;

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(m.fullSize);
    float d = roundedBoxSDF(uv, m.rect, m.cornerY, m.frameAspect);
    float aa = 1.25 / max(1.0, m.fullHeight);
    float cardMask = (m.cornerY > 0.0001) ? (1.0 - smoothstep(-aa, aa, d)) : (d <= 0.0 ? 1.0 : 0.0);

    float2 curUV = uvOut.read(gid).rg;
    if (m.drawBorder > 0.5 && d > 0.0) {
        float shadowR = 0.022;
        if (d < shadowR) {
            float sh = exp(-d / (shadowR * 0.32)) * (1.0 - smoothstep(shadowR * 0.72, shadowR, d)) * 0.22 * m.opacity;
            float2 outUV = mix(curUV, float2(0.501961), sh);
            uvOut.write(float4(outUV.x, outUV.y, 0.0, 1.0), gid);
        }
        return;
    }
    if (cardMask <= 0.002) return;

    float2 texUV;
    bool inMedia = computeMediaTexUV(uv, m, texUV);
    float2 srcUV = float2(0.518, 0.492);
    float alpha = 0.0;
    if (inMedia) {
        srcUV = mediaUV.sample(s, clamp(texUV, 0.0, 1.0)).rg;
        alpha = cardMask * m.opacity;
    } else if (m.fillMatte > 0.5) {
        alpha = cardMask * m.opacity;
    }

    float2 outUV = (alpha > 0.002) ? mix(curUV, srcUV, alpha) : curUV;
    if (m.drawBorder > 0.5 && d <= aa) {
        float rimW = 2.6 / max(1.0, m.fullHeight);
        float rim = smoothstep(-rimW * 1.5, -rimW * 0.15, d) * cardMask * 0.65 * m.opacity;
        outUV = mix(outUV, float2(0.57, 0.45), rim);
    }
    uvOut.write(float4(outUV.x, outUV.y, 0.0, 1.0), gid);
}

kernel void apply_transition_luma(
    texture2d<float, access::sample> curY [[texture(0)]],
    texture2d<float, access::sample> fromY [[texture(1)]],
    texture2d<float, access::write> dstY [[texture(2)]],
    constant TransitionGPU &tr [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = dstY.get_width();
    uint h = dstY.get_height();
    if (gid.x >= w || gid.y >= h) return;
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float t = clamp(tr.transitionProgress, 0.0, 1.0);
    float st = t * t * (3.0 - 2.0 * t);
    float outY = curY.sample(s, uv).r;

    if (tr.transitionKind == 1) {
        outY = mix(fromY.sample(s, uv).r, outY, st);
    } else if (tr.transitionKind == 2) {
        float splitX = 1.0 - st;
        if (uv.x < splitX) {
            outY = fromY.sample(s, float2(uv.x + st, uv.y)).r;
        } else {
            outY = curY.sample(s, float2(uv.x - splitX, uv.y)).r;
        }
        if (abs(uv.x - splitX) < 0.003) outY = 0.85;
    } else if (tr.transitionKind == 3) {
        float zIn = mix(1.18, 1.0, st);
        float2 inUV = clamp((uv - 0.5) / zIn + 0.5, 0.0, 1.0);
        float2 outZoomUV = clamp((uv - 0.5) / mix(1.0, 0.82, st) + 0.5, 0.0, 1.0);
        outY = mix(fromY.sample(s, outZoomUV).r, curY.sample(s, inUV).r, st);
    } else if (tr.transitionKind == 4) {
        float blackY = 0.062745;
        outY = (st < 0.5) ? mix(fromY.sample(s, uv).r, blackY, st * 2.0) : mix(blackY, outY, (st - 0.5) * 2.0);
    } else if (tr.transitionKind == 5) {
        float diag = uv.x * 0.92 + uv.y * 0.08;
        float edge = st * 1.08 - 0.04;
        float wMask = smoothstep(edge - 0.015, edge + 0.015, diag);
        outY = mix(outY, fromY.sample(s, uv).r, wMask);
        if (abs(diag - edge) < 0.004) outY = 0.82;
    }
    dstY.write(float4(outY, 0.0, 0.0, 1.0), gid);
}

kernel void apply_transition_chroma(
    texture2d<float, access::sample> curUV [[texture(0)]],
    texture2d<float, access::sample> fromUV [[texture(1)]],
    texture2d<float, access::write> dstUV [[texture(2)]],
    constant TransitionGPU &tr [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = dstUV.get_width();
    uint h = dstUV.get_height();
    if (gid.x >= w || gid.y >= h) return;
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float t = clamp(tr.transitionProgress, 0.0, 1.0);
    float st = t * t * (3.0 - 2.0 * t);
    float2 outUV = curUV.sample(s, uv).rg;

    if (tr.transitionKind == 1) {
        outUV = mix(fromUV.sample(s, uv).rg, outUV, st);
    } else if (tr.transitionKind == 2) {
        float splitX = 1.0 - st;
        if (uv.x < splitX) {
            outUV = fromUV.sample(s, float2(uv.x + st, uv.y)).rg;
        } else {
            outUV = curUV.sample(s, float2(uv.x - splitX, uv.y)).rg;
        }
    } else if (tr.transitionKind == 3) {
        float zIn = mix(1.18, 1.0, st);
        float2 inUV = clamp((uv - 0.5) / zIn + 0.5, 0.0, 1.0);
        float2 outZoomUV = clamp((uv - 0.5) / mix(1.0, 0.82, st) + 0.5, 0.0, 1.0);
        outUV = mix(fromUV.sample(s, outZoomUV).rg, curUV.sample(s, inUV).rg, st);
    } else if (tr.transitionKind == 4) {
        float2 neutral = float2(0.501961, 0.501961);
        outUV = (st < 0.5) ? mix(fromUV.sample(s, uv).rg, neutral, st * 2.0) : mix(neutral, outUV, (st - 0.5) * 2.0);
    } else if (tr.transitionKind == 5) {
        float diag = uv.x * 0.92 + uv.y * 0.08;
        float edge = st * 1.08 - 0.04;
        float wMask = smoothstep(edge - 0.015, edge + 0.015, diag);
        outUV = mix(outUV, fromUV.sample(s, uv).rg, wMask);
    }
    dstUV.write(float4(outUV.x, outUV.y, 0.0, 1.0), gid);
}
"""

/// Qué subconjunto de gráficos dibuja una capa RGBA (cuando hay imágenes o videos intercalados en el orden OBS).
private struct OverlaySliceSpec: Equatable {
    var layers: [SceneLayerID]
    var includeStageBg: Bool
    var includeCameraChrome: Bool
    var includeFeatured: Bool

    var hasBanner: Bool { layers.contains(.banner) }
    var isEmpty: Bool { layers.isEmpty && !includeStageBg && !includeCameraChrome && !includeFeatured }

    var keyPart: String {
        let ids = layers.map(\.rawKey).joined(separator: ",")
        return "\(ids)|\(includeStageBg ? 1 : 0)\(includeCameraChrome ? 1 : 0)\(includeFeatured ? 1 : 0)"
    }

    static let fullDefault = OverlaySliceSpec(
        layers: SceneLayerID.defaultOrder.reversed().filter { $0 != .camera },
        includeStageBg: true,
        includeCameraChrome: true,
        includeFeatured: true
    )
}

/// Lo que define dónde van los recuadros: el diseño, el cintillo y los parámetros dinámicos de Mesa Radio / Navegando.
private struct OverlayShape: Equatable {
    var layout: SceneLayoutKind
    var bannerOn: Bool
    var radioCameraCount: Int = 3
    var radioShowPhone: Bool = true
    var mediaBesideHostRight: Bool = true
}

/// Todo lo que necesita un dibujo de gráficos, copiado para poder hacerlo en otra cola.
private struct OverlayJob {
    var key: String
    /// La clave sin el reloj ni el paso de la huincha. Si no cambió, basta con redibujar la franja de abajo.
    var staticKey: String
    /// Alto en píxeles de la franja de la huincha y el reloj. 0 si no hay huincha o es la intro (el reloj va en otro lado).
    var stripRows: Int
    var slice: OverlaySliceSpec
    var config: ConexCameraConfig
    var hasSecondary: Bool
    var hasGuest2: Bool
    var hasGuest3: Bool
    var hasBed: Bool
    var chat: [ChatOverlayLine]
    var clock: String
    var headline: HeadlineCycle.State
    var width: Int
    var height: Int
}

/// Caché independiente por capa RGBA (cuando un medio se intercala entre dos grupos de gráficos, cada grupo se cachea aparte).
private final class OverlaySliceCache {
    let lock = NSLock()
    let queue = DispatchQueue(label: "fresco.overlay.slice", qos: .userInitiated)
    var readyOverlay: MTLTexture?
    var readyOverlayKey = ""
    var overlayRendering = false
    var readyOverlayShape: OverlayShape?
    var overlayRing: [MTLTexture] = []
    var overlayRingIndex = 0
    var overlayBytes: [UInt8] = []
    var lastStaticKey = ""

    func nextTexture(device: MTLDevice, width: Int, height: Int) -> MTLTexture? {
        if overlayRing.count != 3 || overlayRing[0].width != width || overlayRing[0].height != height {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
            desc.usage = .shaderRead
            overlayRing = (0..<3).compactMap { _ in device.makeTexture(descriptor: desc) }
            overlayRingIndex = 0
        }
        guard overlayRing.count == 3 else { return nil }
        let tex = overlayRing[overlayRingIndex]
        overlayRingIndex = (overlayRingIndex + 1) % 3
        return tex
    }
}

private struct CamParamsGPU {
    var denoise: Float
    var blackCrush: Float
    var contrast: Float
    var exposure: Float
    var sharpness: Float
    var warmth: Float
    var saturation: Float
    var vignette: Float
    var glareReduction: Float
    var showOverlay: Float
    var layoutMode: Int32
    var transitionKind: Int32
    var transitionProgress: Float
    var hasSecondary: Float
    var isCameraMain: Float
    var lensCos: Float = 1
    var lensSin: Float = 0
    var lensAspect: Float = 1
    var lensWeight: Float = 0
    var lensA = SIMD4<Float>(repeating: 0)
    var lensB = SIMD4<Float>(repeating: 0)
    var hasGuest2: Float = 0
    var hasGuest3: Float = 0
    var hasBed: Float = 0
    /// Cintillo prendido: los recuadros suben para no quedar debajo. Antes se usaba "hay gráficos",
    /// y con el cintillo apagado pero el logo prendido la cámara y su marco quedaban a distinta altura.
    var bannerOn: Float = 0
    /// 1 cuando ya se pintaron fuentes debajo de la cámara y hay que conservarlas fuera de las tarjetas.
    var preserveBg: Float = 0
    var dynCount: Float = 0
    var dynPhoneVideo: Float = 0
    var dynCornerY: Float = 0
    var dynSlot0 = SIMD4<Float>(repeating: 0)
    var dynSlot1 = SIMD4<Float>(repeating: 0)
    var dynSlot2 = SIMD4<Float>(repeating: 0)
    var dynSlot3 = SIMD4<Float>(repeating: 0)
    var dynPhone = SIMD4<Float>(repeating: 0)
    var dynPhoneCornerY: Float = 0
    var dynPad0: Float = 0
    var dynPad1: Float = 0
    var dynPad2: Float = 0
}

private struct MediaLayerGPU {
    var rect: SIMD4<Float>
    var origin: SIMD2<UInt32>
    var fullSize: SIMD2<UInt32>
    var frameAspect: Float
    var texAspect: Float
    var cornerY: Float
    var opacity: Float
    var fitMode: Float
    var drawBorder: Float
    var fillMatte: Float
    var fullHeight: Float
}

private struct TransitionGPU {
    var transitionKind: Int32
    var transitionProgress: Float
    var pad0: Float = 0
    var pad1: Float = 0
}

/// Passes 420v frames straight through or runs the zero-CPU Metal Camera Studio ISP + Scene Compositor + 60fps Transitions.
final class NV12Adapter {
    let width: Int
    let height: Int
    var isCamera: Bool = false
    private let configLock = NSLock()
    private var cameraConfig = ConexCameraConfig()
    private var secondaryBuffer: CVPixelBuffer?
    private var guest2Buffer: CVPixelBuffer?
    private var guest3Buffer: CVPixelBuffer?
    private var bedBuffer: CVPixelBuffer?
    private var mediaFrames: [UUID: CVPixelBuffer] = [:]
    private var chatLines: [ChatOverlayLine] = []
    private var transfer: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var device: MTLDevice?
    private var queue: MTLCommandQueue?
    private var cache: CVMetalTextureCache?
    private var lumaPipe: MTLComputePipelineState?
    private var chromaPipe: MTLComputePipelineState?
    private var clearLumaPipe: MTLComputePipelineState?
    private var clearChromaPipe: MTLComputePipelineState?
    private var blendRgbaLumaPipe: MTLComputePipelineState?
    private var blendRgbaChromaPipe: MTLComputePipelineState?
    private var blendMediaRgbaLumaPipe: MTLComputePipelineState?
    private var blendMediaRgbaChromaPipe: MTLComputePipelineState?
    private var blendMediaNv12LumaPipe: MTLComputePipelineState?
    private var blendMediaNv12ChromaPipe: MTLComputePipelineState?
    private var transLumaPipe: MTLComputePipelineState?
    private var transChromaPipe: MTLComputePipelineState?
    private var sliceCaches: [OverlaySliceCache] = [OverlaySliceCache()]
    private let mediaImageCache = MediaImageTextureCache()
    /// El diseño de los gráficos que se usaron en este cuadro (solo lo toca la cola de la cámara).
    private var drawnOverlayShape: OverlayShape?
    private var dummyOverlayTex: MTLTexture?
    private var dummyFromYTex: MTLTexture?
    private var dummyFromUVTex: MTLTexture?
    private var fromYTex: MTLTexture?
    private var fromUVTex: MTLTexture?
    private var fromYRef: CVMetalTexture?
    private var fromUVRef: CVMetalTexture?
    private var lastRenderedBuffer: CVPixelBuffer?
    private var lastTransitionTriggerID: Int = 0
    private var transitionStartTime: CFAbsoluteTime = 0
    private var activeTransitionKind: SceneTransitionKind = .cut
    private var activeTransitionDuration: Double = 0.32
    private var frameCounter: UInt = 0
    private let eyeTracker = EyeTracker()
    private let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private(set) var usedTransfer = false

    init(width: Int, height: Int, isCamera: Bool = false, cameraConfig: ConexCameraConfig = ConexCameraConfig()) {
        self.width = width
        self.height = height
        self.isCamera = isCamera
        self.cameraConfig = cameraConfig
        self.lastTransitionTriggerID = cameraConfig.transitionTriggerID
        setupMetal()
    }

    func update(_ newConfig: ConexCameraConfig) {
        configLock.lock()
        cameraConfig = newConfig
        configLock.unlock()
    }

    func updateSecondaryFrame(_ buffer: CVPixelBuffer?) {
        configLock.lock()
        secondaryBuffer = buffer
        configLock.unlock()
    }

    func updateGuests(_ frames: [CVPixelBuffer?]) {
        configLock.lock()
        secondaryBuffer = frames.count > 0 ? frames[0] : nil
        guest2Buffer = frames.count > 1 ? frames[1] : nil
        guest3Buffer = frames.count > 2 ? frames[2] : nil
        configLock.unlock()
    }

    func updateBed(_ buffer: CVPixelBuffer?) {
        configLock.lock()
        bedBuffer = buffer
        configLock.unlock()
    }

    func updateMediaFrames(_ frames: [UUID: CVPixelBuffer]) {
        configLock.lock()
        mediaFrames = frames
        configLock.unlock()
    }

    func updateChat(_ lines: [ChatOverlayLine]) {
        configLock.lock()
        chatLines = lines
        configLock.unlock()
    }

    private func setupMetal() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let cmdQueue = dev.makeCommandQueue() else { return }
        var texCache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &texCache) == kCVReturnSuccess,
              let texCache else { return }
        guard let lib = try? dev.makeLibrary(source: cameraEnhancerShader, options: nil) else { return }
        func pipe(_ name: String) -> MTLComputePipelineState? {
            guard let fn = lib.makeFunction(name: name) else { return nil }
            return try? dev.makeComputePipelineState(function: fn)
        }
        guard let lPipe = pipe("enhance_luma"),
              let cPipe = pipe("enhance_chroma") else { return }
        self.device = dev
        self.queue = cmdQueue
        self.cache = texCache
        self.lumaPipe = lPipe
        self.chromaPipe = cPipe
        self.clearLumaPipe = pipe("clear_canvas_luma")
        self.clearChromaPipe = pipe("clear_canvas_chroma")
        self.blendRgbaLumaPipe = pipe("blend_rgba_luma")
        self.blendRgbaChromaPipe = pipe("blend_rgba_chroma")
        self.blendMediaRgbaLumaPipe = pipe("blend_media_rgba_luma")
        self.blendMediaRgbaChromaPipe = pipe("blend_media_rgba_chroma")
        self.blendMediaNv12LumaPipe = pipe("blend_media_nv12_luma")
        self.blendMediaNv12ChromaPipe = pipe("blend_media_nv12_chroma")
        self.transLumaPipe = pipe("apply_transition_luma")
        self.transChromaPipe = pipe("apply_transition_chroma")
    }

    private func ensureDummyTransitionTextures(width dstW: Int, height dstH: Int) {
        guard let device else { return }
        if dummyFromYTex == nil {
            let yDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 4, height: 4, mipmapped: false)
            yDesc.usage = .shaderRead
            dummyFromYTex = device.makeTexture(descriptor: yDesc)

            let uvDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: 2, height: 2, mipmapped: false)
            uvDesc.usage = .shaderRead
            dummyFromUVTex = device.makeTexture(descriptor: uvDesc)
        }
    }

    func adapt(_ source: CVPixelBuffer, syncMediaLoad: Bool = false) -> CVPixelBuffer? {
        configLock.lock()
        let cfg = cameraConfig
        let secBuf = secondaryBuffer
        let g2Buf = guest2Buffer
        let g3Buf = guest3Buffer
        // Con el ojo del fondo apagado en esta escena, el fondo no existe para el compositor.
        let bedBuf = cfg.backdropHidden ? nil : bedBuffer
        let activeMedia = mediaFrames
        let lines = chatLines
        configLock.unlock()

        let format = CVPixelBufferGetPixelFormatType(source)
        let sourceWidth = CVPixelBufferGetWidth(source)
        let sourceHeight = CVPixelBufferGetHeight(source)
        let isBiPlanar = (format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)

        // ¿Necesitamos el compositor GPU? Solo si hay look de cámara activo, cintillo Turno, fuentes de imagen/video, layout o transición.
        let chatOn = cfg.chatStyle.showOnProgram && !YouTubeChatFilter.programLines(lines, style: cfg.chatStyle).isEmpty
        let hasMedia = cfg.mediaSources.contains(where: { $0.visible && !$0.path.isEmpty })
        let needsMetal = ((isCamera && cfg.preset != .raw)
            || cfg.showTurnoOverlay
            || cfg.pauseSlate
            || cfg.cameraHidden
            || cfg.showNowPlaying
            || cfg.sceneLayout != .soloHost
            || bedBuf != nil
            || hasMedia
            || StationLogo.shouldDraw(cfg)
            || cfg.showHashtag
            || cfg.bannerShowLiveBadge
            || chatOn
            || cfg.featuredComment != nil
            || activeTransitionKind != .cut)

        if needsMetal && isBiPlanar,
           let destination = makeBuffer(),
           runMetalISP(
               source: source,
               secondary: secBuf,
               guest2: g2Buf,
               guest3: g3Buf,
               bed: bedBuf,
               mediaFrames: activeMedia,
               chat: lines,
               destination: destination,
               config: cfg,
               syncMediaLoad: syncMediaLoad
           ) {
            usedTransfer = (sourceWidth != width || sourceHeight != height)
            return destination
        }

        if format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && sourceWidth == width && sourceHeight == height {
            lastRenderedBuffer = source
            return source
        }
        usedTransfer = true
        guard let destination = makeBuffer() else { return nil }
        if transfer == nil {
            var session: VTPixelTransferSession?
            guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session) == noErr,
                  let session else { return nil }
            transfer = session
        }
        guard let transfer else { return nil }
        let status = VTPixelTransferSessionTransferImage(transfer, from: source, to: destination)
        if status == noErr {
            lastRenderedBuffer = destination
            return destination
        }
        return nil
    }

    private func runMetalISP(
        source: CVPixelBuffer,
        secondary: CVPixelBuffer?,
        guest2: CVPixelBuffer?,
        guest3: CVPixelBuffer?,
        bed: CVPixelBuffer?,
        mediaFrames: [UUID: CVPixelBuffer],
        chat: [ChatOverlayLine],
        destination: CVPixelBuffer,
        config: ConexCameraConfig,
        syncMediaLoad: Bool
    ) -> Bool {
        guard let cache, let queue, let device, let lumaPipe, let chromaPipe else { return false }

        let srcW = CVPixelBufferGetWidthOfPlane(source, 0)
        let srcH = CVPixelBufferGetHeightOfPlane(source, 0)
        let dstW = CVPixelBufferGetWidthOfPlane(destination, 0)
        let dstH = CVPixelBufferGetHeightOfPlane(destination, 0)

        ensureDummyTransitionTextures(width: dstW, height: dstH)
        guard let dummyFromYTex, let dummyFromUVTex else { return false }

        // ¿Se disparó una nueva transición de escena?
        let now = CFAbsoluteTimeGetCurrent()
        if config.transitionTriggerID != lastTransitionTriggerID {
            lastTransitionTriggerID = config.transitionTriggerID
            if let prevBuf = lastRenderedBuffer, config.transitionKind != .cut {
                let pW = CVPixelBufferGetWidthOfPlane(prevBuf, 0)
                let pH = CVPixelBufferGetHeightOfPlane(prevBuf, 0)
                var yRef: CVMetalTexture?
                var uvRef: CVMetalTexture?
                if CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, prevBuf, nil, .r8Unorm, pW, pH, 0, &yRef) == kCVReturnSuccess,
                   CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, prevBuf, nil, .rg8Unorm, pW / 2, pH / 2, 1, &uvRef) == kCVReturnSuccess,
                   let yT = yRef.flatMap(CVMetalTextureGetTexture),
                   let uvT = uvRef.flatMap(CVMetalTextureGetTexture) {
                    fromYRef = yRef
                    fromUVRef = uvRef
                    fromYTex = yT
                    fromUVTex = uvT
                    transitionStartTime = now
                    activeTransitionKind = config.transitionKind
                    activeTransitionDuration = max(0.08, Double(config.transitionDurationMs) / 1000.0)
                } else {
                    activeTransitionKind = .cut
                }
            } else {
                activeTransitionKind = .cut
            }
        }

        var transProgress: Float = 1.0
        var transKindIndex: Int32 = 0
        if activeTransitionKind != .cut {
            let elapsed = now - transitionStartTime
            if elapsed < activeTransitionDuration {
                transProgress = Float(max(0.0, min(1.0, elapsed / activeTransitionDuration)))
                transKindIndex = activeTransitionKind.shaderIndex
            } else {
                activeTransitionKind = .cut
                fromYRef = nil
                fromUVRef = nil
                fromYTex = nil
                fromUVTex = nil
            }
        }

        let curFromY = fromYTex ?? dummyFromYTex
        let curFromUV = fromUVTex ?? dummyFromUVTex
        let rwAttrs: CFDictionary = [
            kCVMetalTextureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue | MTLTextureUsage.shaderWrite.rawValue),
        ] as CFDictionary

        var yInRef: CVMetalTexture?
        var uvInRef: CVMetalTexture?
        var yOutRef: CVMetalTexture?
        var uvOutRef: CVMetalTexture?

        guard CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, source, nil, .r8Unorm, srcW, srcH, 0, &yInRef) == kCVReturnSuccess,
              CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, source, nil, .rg8Unorm, srcW / 2, srcH / 2, 1, &uvInRef) == kCVReturnSuccess,
              CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, destination, rwAttrs, .r8Unorm, dstW, dstH, 0, &yOutRef) == kCVReturnSuccess,
              CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, destination, rwAttrs, .rg8Unorm, dstW / 2, dstH / 2, 1, &uvOutRef) == kCVReturnSuccess,
              let yIn = yInRef.flatMap(CVMetalTextureGetTexture),
              let uvIn = uvInRef.flatMap(CVMetalTextureGetTexture),
              let destY = yOutRef.flatMap(CVMetalTextureGetTexture),
              let destUV = uvOutRef.flatMap(CVMetalTextureGetTexture),
              let cmd = queue.makeCommandBuffer() else {
            return false
        }

        var held: [CVMetalTexture] = []
        var secYTex: MTLTexture = yIn
        var secUVTex: MTLTexture = uvIn
        var hasSec: Float = 0.0
        if let pair = metalPair(secondary) {
            secYTex = pair.y
            secUVTex = pair.uv
            held.append(pair.yRef)
            held.append(pair.uvRef)
            hasSec = 1.0
        }
        var g2YTex = dummyFromYTex
        var g2UVTex = dummyFromUVTex
        var g3YTex = dummyFromYTex
        var g3UVTex = dummyFromUVTex
        var bedYTex = dummyFromYTex
        var bedUVTex = dummyFromUVTex
        var hasG2: Float = 0
        var hasG3: Float = 0
        var hasLegacyBedFlag: Float = 0
        if let pair = metalPair(guest2) {
            g2YTex = pair.y
            g2UVTex = pair.uv
            held.append(pair.yRef)
            held.append(pair.uvRef)
            hasG2 = 1
        }
        if let pair = metalPair(guest3) {
            g3YTex = pair.y
            g3UVTex = pair.uv
            held.append(pair.yRef)
            held.append(pair.uvRef)
            hasG3 = 1
        }
        if let pair = metalPair(bed) {
            bedYTex = pair.y
            bedUVTex = pair.uv
            held.append(pair.yRef)
            held.append(pair.uvRef)
            hasLegacyBedFlag = 1
        }

        let plan = SceneRenderPlan.build(config: config, hasLegacyBed: hasLegacyBedFlag > 0.5)
        let effectiveHasBed = plan.hasBelowBackground
        let multiPass = !plan.isSingleOverlayPass
            && clearLumaPipe != nil
            && blendRgbaLumaPipe != nil
            && blendMediaRgbaLumaPipe != nil
            && blendMediaNv12LumaPipe != nil

        let needsAnyGraphics = config.showTurnoOverlay
            || config.pauseSlate
            || config.cameraHidden
            || config.showNowPlaying
            || config.sceneLayout.drawsOverlay
            || effectiveHasBed
            || StationLogo.shouldDraw(config)
            || config.showHashtag
            || config.bannerShowLiveBadge
            || (config.chatStyle.showOnProgram && !YouTubeChatFilter.programLines(chat, style: config.chatStyle).isEmpty)
            || config.featuredComment != nil

        // En el modo multi-capa con transición activa, componemos en un buffer temporal del pool y luego aplicamos la transición al destino.
        let needsTransitionPass = multiPass && transKindIndex > 0 && transProgress < 0.999 && transLumaPipe != nil && transChromaPipe != nil
        var workY = destY
        var workUV = destUV
        var scratchHolder: CVPixelBuffer? = nil
        if needsTransitionPass, let scratch = makeBuffer() {
            var sYRef: CVMetalTexture?
            var sUVRef: CVMetalTexture?
            if CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, scratch, rwAttrs, .r8Unorm, dstW, dstH, 0, &sYRef) == kCVReturnSuccess,
               CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, scratch, rwAttrs, .rg8Unorm, dstW / 2, dstH / 2, 1, &sUVRef) == kCVReturnSuccess,
               let sYRef, let sUVRef,
               let sY = CVMetalTextureGetTexture(sYRef),
               let sUV = CVMetalTextureGetTexture(sUVRef) {
                scratchHolder = scratch
                held.append(sYRef)
                held.append(sUVRef)
                workY = sY
                workUV = sUV
            }
        }
        _ = scratchHolder

        // Preparar texturas de gráficos (slice 0 en modo rápido, o 1 por cada grupo contiguo en modo multi-capa).
        var singleOverlay: MTLTexture? = dummyOverlay()
        var belowSliceTextures: [Int: MTLTexture] = [:]
        var aboveSliceTextures: [Int: MTLTexture] = [:]
        var sliceSlot = 0

        if !multiPass {
            let sliceSpec: OverlaySliceSpec
            if case .graphics(let ls, let bg, let chrome, let feat) = plan.aboveCamera.first {
                sliceSpec = OverlaySliceSpec(layers: ls, includeStageBg: bg, includeCameraChrome: chrome, includeFeatured: feat)
            } else {
                sliceSpec = .fullDefault
            }
            singleOverlay = updateSliceTextureIfNeeded(
                slot: 0,
                slice: sliceSpec,
                config: config,
                needsOverlay: needsAnyGraphics,
                hasSecondary: hasSec > 0.5,
                hasGuest2: hasG2 > 0.5,
                hasGuest3: hasG3 > 0.5,
                hasBed: effectiveHasBed,
                chat: chat,
                width: dstW,
                height: dstH,
                trackShape: true,
                syncRender: syncMediaLoad
            )
            guard singleOverlay != nil else { return false }
        } else {
            for (idx, step) in plan.belowCamera.enumerated() {
                if case .graphics(let ls, let bg, let chrome, let feat) = step {
                    let spec = OverlaySliceSpec(layers: ls, includeStageBg: bg, includeCameraChrome: chrome, includeFeatured: feat)
                    if sliceNeedsDraw(spec, config: config, chat: chat, hasBed: effectiveHasBed),
                       let tex = updateSliceTextureIfNeeded(
                           slot: sliceSlot,
                           slice: spec,
                           config: config,
                           needsOverlay: true,
                           hasSecondary: hasSec > 0.5,
                           hasGuest2: hasG2 > 0.5,
                           hasGuest3: hasG3 > 0.5,
                           hasBed: effectiveHasBed,
                           chat: chat,
                           width: dstW,
                           height: dstH,
                           trackShape: false,
                           syncRender: syncMediaLoad
                       ) {
                        belowSliceTextures[idx] = tex
                        sliceSlot += 1
                    }
                }
            }
            var trackedShape = false
            for (idx, step) in plan.aboveCamera.enumerated() {
                if case .graphics(let ls, let bg, let chrome, let feat) = step {
                    let spec = OverlaySliceSpec(layers: ls, includeStageBg: bg, includeCameraChrome: chrome, includeFeatured: feat)
                    let active = sliceNeedsDraw(spec, config: config, chat: chat, hasBed: effectiveHasBed)
                    if active,
                       let tex = updateSliceTextureIfNeeded(
                           slot: sliceSlot,
                           slice: spec,
                           config: config,
                           needsOverlay: true,
                           hasSecondary: hasSec > 0.5,
                           hasGuest2: hasG2 > 0.5,
                           hasGuest3: hasG3 > 0.5,
                           hasBed: effectiveHasBed,
                           chat: chat,
                           width: dstW,
                           height: dstH,
                           trackShape: !trackedShape,
                           syncRender: syncMediaLoad
                       ) {
                        aboveSliceTextures[idx] = tex
                        sliceSlot += 1
                        trackedShape = true
                    }
                }
            }
            if !trackedShape {
                drawnOverlayShape = OverlayShape(
                    layout: config.sceneLayout,
                    bannerOn: config.showTurnoOverlay,
                    radioCameraCount: config.radioCameraCount,
                    radioShowPhone: config.radioShowPhone,
                    mediaBesideHostRight: config.mediaBesideHostRight
                )
            }
        }

        guard let enc = cmd.makeComputeCommandEncoder() else { return false }
        let tgSize = MTLSize(width: 16, height: 16, depth: 1)
        let lumaGroups = MTLSize(width: (dstW + 15) / 16, height: (dstH + 15) / 16, depth: 1)
        let cW = dstW / 2
        let cH = dstH / 2
        let chromaGroups = MTLSize(width: (cW + 15) / 16, height: (cH + 15) / 16, depth: 1)
        let activeLayout = drawnOverlayShape?.layout ?? config.sceneLayout
        let activeBannerOn = drawnOverlayShape?.bannerOn ?? config.showTurnoOverlay
        let activeRadioCount = drawnOverlayShape?.radioCameraCount ?? config.radioCameraCount
        let activeRadioPhone = drawnOverlayShape?.radioShowPhone ?? config.radioShowPhone
        let activeHostRight = drawnOverlayShape?.mediaBesideHostRight ?? config.mediaBesideHostRight
        let frameAspect = Float(dstW) / Float(max(dstH, 1))

        // Helper para componer una fuente de imagen o video directamente en GPU solo sobre su caja.
        func encodeMedia(_ media: SceneMediaSource) {
            let uvRect = MediaStageLayout.resolvedRect(
                for: media,
                layout: activeLayout,
                bannerOn: activeBannerOn,
                frameAspect: CGFloat(frameAspect),
                hostOnRight: activeHostRight
            )
            let isCard = !media.isFullFrame && media.rounded
            let drawBorder: Float = isCard ? 1.0 : 0.0
            let cornerY: Float = isCard ? Float(18.0 / 1080.0) : 0.0
            let fillMatte: Float = (media.isFullFrame && media.fitMode == .fit && !media.hasTransparency) ? 1.0 : 0.0
            let shadowPadY: CGFloat = isCard ? 0.028 : 0.0
            let shadowPadX: CGFloat = shadowPadY / CGFloat(max(frameAspect, 0.1))

            let x1 = max(0.0, uvRect.minX - shadowPadX)
            let y1 = max(0.0, uvRect.minY - shadowPadY)
            let x2 = min(1.0, uvRect.maxX + shadowPadX)
            let y2 = min(1.0, uvRect.maxY + shadowPadY)
            let px0 = max(0, Int(floor(x1 * CGFloat(dstW))))
            let py0 = max(0, Int(floor(y1 * CGFloat(dstH))))
            let px1 = min(dstW, Int(ceil(x2 * CGFloat(dstW))))
            let py1 = min(dstH, Int(ceil(y2 * CGFloat(dstH))))
            let boxW = px1 - px0
            let boxH = py1 - py0
            guard boxW > 0, boxH > 0 else { return }

            let cx0 = max(0, px0 / 2)
            let cy0 = max(0, py0 / 2)
            let cx1 = min(cW, (px1 + 1) / 2)
            let cy1 = min(cH, (py1 + 1) / 2)
            let cBoxW = cx1 - cx0
            let cBoxH = cy1 - cy0
            guard cBoxW > 0, cBoxH > 0 else { return }

            switch media.kind {
            case .image:
                guard let loaded = mediaImageCache.texture(for: media.path, device: device, syncFallback: syncMediaLoad),
                      let mlPipe = blendMediaRgbaLumaPipe,
                      let mcPipe = blendMediaRgbaChromaPipe else { return }
                let texAspect = Float(loaded.width) / Float(max(loaded.height, 1))
                var lumaM = MediaLayerGPU(
                    rect: SIMD4(Float(uvRect.minX), Float(uvRect.minY), Float(uvRect.maxX), Float(uvRect.maxY)),
                    origin: SIMD2(UInt32(px0), UInt32(py0)),
                    fullSize: SIMD2(UInt32(dstW), UInt32(dstH)),
                    frameAspect: frameAspect,
                    texAspect: texAspect,
                    cornerY: cornerY,
                    opacity: Float(media.opacity),
                    fitMode: media.fitMode == .fill ? 1.0 : 0.0,
                    drawBorder: drawBorder,
                    fillMatte: fillMatte,
                    fullHeight: Float(dstH)
                )
                enc.setComputePipelineState(mlPipe)
                enc.setTexture(workY, index: 0)
                enc.setTexture(loaded.texture, index: 1)
                enc.setBytes(&lumaM, length: MemoryLayout<MediaLayerGPU>.stride, index: 0)
                enc.dispatchThreadgroups(MTLSize(width: (boxW + 15) / 16, height: (boxH + 15) / 16, depth: 1), threadsPerThreadgroup: tgSize)

                var chromaM = lumaM
                chromaM.origin = SIMD2(UInt32(cx0), UInt32(cy0))
                chromaM.fullSize = SIMD2(UInt32(cW), UInt32(cH))
                enc.setComputePipelineState(mcPipe)
                enc.setTexture(workUV, index: 0)
                enc.setTexture(loaded.texture, index: 1)
                enc.setBytes(&chromaM, length: MemoryLayout<MediaLayerGPU>.stride, index: 0)
                enc.dispatchThreadgroups(MTLSize(width: (cBoxW + 15) / 16, height: (cBoxH + 15) / 16, depth: 1), threadsPerThreadgroup: tgSize)

            case .video:
                guard let buf = mediaFrames[media.id],
                      let pair = metalPair(buf),
                      let vlPipe = blendMediaNv12LumaPipe,
                      let vcPipe = blendMediaNv12ChromaPipe else { return }
                held.append(pair.yRef)
                held.append(pair.uvRef)
                let texAspect = Float(pair.y.width) / Float(max(pair.y.height, 1))
                var lumaM = MediaLayerGPU(
                    rect: SIMD4(Float(uvRect.minX), Float(uvRect.minY), Float(uvRect.maxX), Float(uvRect.maxY)),
                    origin: SIMD2(UInt32(px0), UInt32(py0)),
                    fullSize: SIMD2(UInt32(dstW), UInt32(dstH)),
                    frameAspect: frameAspect,
                    texAspect: texAspect,
                    cornerY: cornerY,
                    opacity: Float(media.opacity),
                    fitMode: media.fitMode == .fill ? 1.0 : 0.0,
                    drawBorder: drawBorder,
                    fillMatte: fillMatte,
                    fullHeight: Float(dstH)
                )
                enc.setComputePipelineState(vlPipe)
                enc.setTexture(workY, index: 0)
                enc.setTexture(pair.y, index: 1)
                enc.setBytes(&lumaM, length: MemoryLayout<MediaLayerGPU>.stride, index: 0)
                enc.dispatchThreadgroups(MTLSize(width: (boxW + 15) / 16, height: (boxH + 15) / 16, depth: 1), threadsPerThreadgroup: tgSize)

                var chromaM = lumaM
                chromaM.origin = SIMD2(UInt32(cx0), UInt32(cy0))
                chromaM.fullSize = SIMD2(UInt32(cW), UInt32(cH))
                enc.setComputePipelineState(vcPipe)
                enc.setTexture(workUV, index: 0)
                enc.setTexture(pair.uv, index: 1)
                enc.setBytes(&chromaM, length: MemoryLayout<MediaLayerGPU>.stride, index: 0)
                enc.dispatchThreadgroups(MTLSize(width: (cBoxW + 15) / 16, height: (cBoxH + 15) / 16, depth: 1), threadsPerThreadgroup: tgSize)
            }
        }

        func encodeRgbaOverlay(_ tex: MTLTexture) {
            guard let blPipe = blendRgbaLumaPipe, let bcPipe = blendRgbaChromaPipe else { return }
            enc.setComputePipelineState(blPipe)
            enc.setTexture(workY, index: 0)
            enc.setTexture(tex, index: 1)
            enc.dispatchThreadgroups(lumaGroups, threadsPerThreadgroup: tgSize)

            enc.setComputePipelineState(bcPipe)
            enc.setTexture(workUV, index: 0)
            enc.setTexture(tex, index: 1)
            enc.dispatchThreadgroups(chromaGroups, threadsPerThreadgroup: tgSize)
        }

        // Paso 0 (multi-capa): si hay fuentes debajo de la cámara, se limpia el lienzo y se pintan de atrás hacia adelante.
        if multiPass && plan.hasBelowVisual, let clPipe = clearLumaPipe, let ccPipe = clearChromaPipe {
            enc.setComputePipelineState(clPipe)
            enc.setTexture(workY, index: 0)
            enc.dispatchThreadgroups(lumaGroups, threadsPerThreadgroup: tgSize)

            enc.setComputePipelineState(ccPipe)
            enc.setTexture(workUV, index: 0)
            enc.dispatchThreadgroups(chromaGroups, threadsPerThreadgroup: tgSize)

            for (idx, step) in plan.belowCamera.enumerated() {
                switch step {
                case .media(let media):
                    encodeMedia(media)
                case .graphics:
                    if let tex = belowSliceTextures[idx] {
                        encodeRgbaOverlay(tex)
                    }
                }
            }
        }

        let applyCamLook = isCamera && config.preset != .raw
        var params = CamParamsGPU(
            denoise: applyCamLook ? config.denoise : 0,
            blackCrush: applyCamLook ? config.blackCrush : 0,
            contrast: applyCamLook ? config.contrast : 1,
            exposure: applyCamLook ? config.exposure : 0,
            sharpness: applyCamLook ? config.sharpness : 0,
            warmth: applyCamLook ? config.warmth : 0,
            saturation: applyCamLook ? config.saturation : 1,
            vignette: applyCamLook ? config.vignette : 0,
            glareReduction: applyCamLook ? config.glareReduction : 0,
            showOverlay: (!multiPass && needsAnyGraphics) ? 1.0 : 0.0,
            layoutMode: activeLayout.shaderIndex,
            transitionKind: multiPass ? 0 : transKindIndex,
            transitionProgress: transProgress,
            hasSecondary: hasSec,
            isCameraMain: isCamera ? 1.0 : 0.0,
            hasGuest2: hasG2,
            hasGuest3: hasG3,
            hasBed: effectiveHasBed ? 1.0 : 0.0,
            bannerOn: activeBannerOn ? 1.0 : 0.0,
            preserveBg: (multiPass && plan.hasBelowVisual) ? 1.0 : 0.0
        )

        func rect4(_ r: CGRect) -> SIMD4<Float> {
            SIMD4(Float(r.minX), Float(r.minY), Float(r.maxX), Float(r.maxY))
        }
        if activeLayout == .radioPanel {
            let g = RadioStageLayout.geometry(cameraCount: activeRadioCount, showPhone: activeRadioPhone, bannerOn: activeBannerOn)
            params.dynCount = Float(g.cameras.count)
            params.dynPhoneVideo = (g.showPhone && g.cameras.count <= 3) ? 1.0 : 0.0
            params.dynCornerY = Float(g.cardCornerY)
            params.dynPhoneCornerY = Float(g.phoneScreenCornerY)
            if g.cameras.count > 0 { params.dynSlot0 = rect4(g.cameras[0]) }
            if g.cameras.count > 1 { params.dynSlot1 = rect4(g.cameras[1]) }
            if g.cameras.count > 2 { params.dynSlot2 = rect4(g.cameras[2]) }
            if g.cameras.count > 3 { params.dynSlot3 = rect4(g.cameras[3]) }
            if g.showPhone { params.dynPhone = rect4(g.phoneScreen) }
        } else if activeLayout == .mediaBeside {
            let g = MediaBesideLayout.geometry(bannerOn: activeBannerOn, hostOnRight: activeHostRight)
            params.dynCount = 1
            params.dynCornerY = Float(g.cornerY)
            params.dynSlot0 = rect4(g.host)
            params.dynSlot1 = rect4(g.stage)
        }

        // Anti-reflejo: solo dentro de los lentes que encuentra Vision.
        if applyCamLook && config.glareReduction > 0.01 {
            eyeTracker.feed(source, now: now)
            if let (lenses, weight) = eyeTracker.step(now: now) {
                params.lensCos = cos(lenses.angle)
                params.lensSin = sin(lenses.angle)
                params.lensAspect = Float(srcW) / Float(max(srcH, 1))
                params.lensWeight = weight
                params.lensA = SIMD4(lenses.a.cx, lenses.a.cy, lenses.a.rx, lenses.a.ry)
                params.lensB = SIMD4(lenses.b.cx, lenses.b.cy, lenses.b.rx, lenses.b.ry)
            }
        } else {
            eyeTracker.reset()
        }

        let baseOverlay = singleOverlay ?? dummyOverlay()!

        // Paso 1: Cámara / Diseño (Luma + Chroma)
        enc.setComputePipelineState(lumaPipe)
        enc.setTexture(yIn, index: 0)
        enc.setTexture(workY, index: 1)
        enc.setTexture(baseOverlay, index: 2)
        enc.setTexture(curFromY, index: 3)
        enc.setTexture(secYTex, index: 4)
        enc.setTexture(g2YTex, index: 5)
        enc.setTexture(g3YTex, index: 6)
        enc.setTexture(bedYTex, index: 7)
        enc.setBytes(&params, length: MemoryLayout<CamParamsGPU>.stride, index: 0)
        enc.dispatchThreadgroups(lumaGroups, threadsPerThreadgroup: tgSize)

        enc.setComputePipelineState(chromaPipe)
        enc.setTexture(uvIn, index: 0)
        enc.setTexture(workUV, index: 1)
        enc.setTexture(baseOverlay, index: 2)
        enc.setTexture(curFromUV, index: 3)
        enc.setTexture(secUVTex, index: 4)
        enc.setTexture(g2UVTex, index: 5)
        enc.setTexture(g3UVTex, index: 6)
        enc.setTexture(bedUVTex, index: 7)
        enc.setBytes(&params, length: MemoryLayout<CamParamsGPU>.stride, index: 0)
        enc.dispatchThreadgroups(chromaGroups, threadsPerThreadgroup: tgSize)

        // Paso 2 (multi-capa): capas sobre la cámara en orden OBS exacto (de atrás hacia adelante).
        if multiPass {
            for (idx, step) in plan.aboveCamera.enumerated() {
                switch step {
                case .media(let media):
                    encodeMedia(media)
                case .graphics:
                    if let tex = aboveSliceTextures[idx] {
                        encodeRgbaOverlay(tex)
                    }
                }
            }
        }

        // Paso 3 (multi-capa): transición sobre la escena ya compuesta.
        if needsTransitionPass, let tlPipe = transLumaPipe, let tcPipe = transChromaPipe {
            var tr = TransitionGPU(transitionKind: transKindIndex, transitionProgress: transProgress)
            enc.setComputePipelineState(tlPipe)
            enc.setTexture(workY, index: 0)
            enc.setTexture(curFromY, index: 1)
            enc.setTexture(destY, index: 2)
            enc.setBytes(&tr, length: MemoryLayout<TransitionGPU>.stride, index: 0)
            enc.dispatchThreadgroups(lumaGroups, threadsPerThreadgroup: tgSize)

            enc.setComputePipelineState(tcPipe)
            enc.setTexture(workUV, index: 0)
            enc.setTexture(curFromUV, index: 1)
            enc.setTexture(destUV, index: 2)
            enc.setBytes(&tr, length: MemoryLayout<TransitionGPU>.stride, index: 0)
            enc.dispatchThreadgroups(chromaGroups, threadsPerThreadgroup: tgSize)
        }

        enc.endEncoding()
        _ = held.count

        cmd.commit()
        // El encoder y la previa leen este buffer apenas vuelve. Sin esperar a la GPU
        // podrían leer un cuadro a medio escribir. A 720p/1080p son ~1–2 ms.
        cmd.waitUntilCompleted()
        lastRenderedBuffer = destination
        frameCounter &+= 1
        if frameCounter % 60 == 0 {
            CVMetalTextureCacheFlush(cache, 0)
        }
        return true
    }

    private func sliceNeedsDraw(_ slice: OverlaySliceSpec, config: ConexCameraConfig, chat: [ChatOverlayLine], hasBed: Bool) -> Bool {
        if slice.includeStageBg && !config.pauseSlate {
            if config.sceneLayout == .chatStage || config.sceneLayout == .radioPanel || config.sceneLayout == .mediaBeside || StageCards.videoRects(config.sceneLayout) != nil {
                return true
            }
        }
        if slice.includeCameraChrome {
            if config.pauseSlate || config.cameraHidden || config.sceneLayout.drawsOverlay || hasBed {
                return true
            }
        }
        if slice.includeFeatured && config.featuredComment != nil {
            return true
        }
        for layer in slice.layers {
            switch layer {
            case .banner:
                if config.showTurnoOverlay { return true }
            case .logo:
                if StationLogo.shouldDraw(config) { return true }
            case .hashtag:
                if config.showHashtag && !HashtagLayout.lines(from: config.turnoHashtag).isEmpty { return true }
            case .liveBadge:
                if config.bannerShowLiveBadge { return true }
            case .chat:
                if config.sceneLayout == .chatStage || (config.chatStyle.showOnProgram && !YouTubeChatFilter.programLines(chat, style: config.chatStyle).isEmpty) {
                    return true
                }
            case .nowPlaying:
                if config.showNowPlaying && !config.nowPlayingTitle.trimmingCharacters(in: .whitespaces).isEmpty { return true }
            case .camera, .media:
                break
            }
        }
        return false
    }

    private func metalPair(_ buffer: CVPixelBuffer?) -> (y: MTLTexture, uv: MTLTexture, yRef: CVMetalTexture, uvRef: CVMetalTexture)? {
        guard let buffer, let cache, CVPixelBufferGetPlaneCount(buffer) >= 2 else { return nil }
        let sW = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let sH = CVPixelBufferGetHeightOfPlane(buffer, 0)
        guard sW > 1, sH > 1 else { return nil }
        var yRef: CVMetalTexture?
        var uvRef: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, buffer, nil, .r8Unorm, sW, sH, 0, &yRef) == kCVReturnSuccess,
              CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, buffer, nil, .rg8Unorm, sW / 2, sH / 2, 1, &uvRef) == kCVReturnSuccess,
              let yRef, let uvRef,
              let y = CVMetalTextureGetTexture(yRef),
              let uv = CVMetalTextureGetTexture(uvRef) else { return nil }
        return (y, uv, yRef, uvRef)
    }

    private func cacheForSlot(_ slot: Int) -> OverlaySliceCache {
        while sliceCaches.count <= slot {
            sliceCaches.append(OverlaySliceCache())
        }
        return sliceCaches[slot]
    }

    private func updateSliceTextureIfNeeded(
        slot: Int,
        slice: OverlaySliceSpec,
        config: ConexCameraConfig,
        needsOverlay: Bool,
        hasSecondary: Bool,
        hasGuest2: Bool,
        hasGuest3: Bool,
        hasBed: Bool,
        chat: [ChatOverlayLine],
        width: Int,
        height: Int,
        trackShape: Bool,
        syncRender: Bool = false
    ) -> MTLTexture? {
        guard let device else { return nil }
        let shape = OverlayShape(
            layout: config.sceneLayout,
            bannerOn: config.showTurnoOverlay,
            radioCameraCount: config.radioCameraCount,
            radioShowPhone: config.radioShowPhone,
            mediaBesideHostRight: config.mediaBesideHostRight
        )
        if !needsOverlay {
            if trackShape { drawnOverlayShape = nil }
            return dummyOverlay()
        }

        let sliceHasBanner = slice.hasBanner && config.showTurnoOverlay
        let introClock = slice.includeCameraChrome && config.sceneLayout == .intro
        let showClockNow = (sliceHasBanner && config.turnoShowClock) || introClock || (slice.includeCameraChrome && config.sceneLayout == .radioPanel && config.radioShowPhone)
        let nowStr = showClockNow ? clockFormatter.string(from: Date()) : ""
        let tickerMoves = sliceHasBanner && !config.turnoTicker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let crawlStep = tickerMoves ? Int(Date().timeIntervalSinceReferenceDate * 10) : 0
        let visibleChat = YouTubeChatFilter.programLines(chat, style: config.chatStyle)
        let featuredKey = (slice.includeFeatured ? config.featuredComment : nil).map { "\($0.id):\($0.author):\($0.text):\($0.role.rawValue):\($0.superAmount)" } ?? ""
        let chatKey = visibleChat.map { "\($0.platform.rawValue):\($0.author):\($0.text):\($0.role.rawValue):\($0.superAmount)" }.joined(separator: "¦")
        let logoPlace = config.logoPlacements[config.sceneLayout.rawValue]
        let logoHidden = config.logoHiddenLayouts.contains(config.sceneLayout.rawValue)
        let tagPlace = config.hashtagPlacements[config.sceneLayout.rawValue]
        let badgePlace = config.liveBadgePlacements[config.sceneLayout.rawValue]
        let hasStageMedia = config.mediaSources.contains { $0.visible && !$0.isFullFrame }
        let staticKey = "\(slice.keyPart)|\(width)x\(height)|\(config.sceneLayout.rawValue)|\(config.showTurnoOverlay)|\(hasSecondary)|\(hasGuest2)|\(hasGuest3)|\(hasBed)|\(config.bannerStyle.rawValue)|\(config.bannerShowArrows)|\(config.bannerShowLiveBadge)|\(config.turnoHashtag)|\(config.turnoBrand)|\(config.turnoHeadline)|\(config.turnoTicker)|\(config.hostName)|\(config.guest1Name)|\(config.guest2Name)|\(config.guest3Name)|\(config.introTitle)|\(config.introSubtitle)|\(config.showNowPlaying)|\(config.nowPlayingTitle)|\(config.nowPlayingArtist)|\(config.chatStyle.showOnProgram)|\(config.chatStyle.corner.rawValue)|\(config.chatStyle.frame.rawValue)|\(config.chatStyle.opacity)|\(config.chatStyle.fontScale)|\(chatKey)|\(config.logoVisible)|\(config.showHashtag)|\(logoHidden)|\(StationLogo.revision(path: config.logoPath))|\(logoPlace?.x ?? -1)|\(logoPlace?.y ?? -1)|\(logoPlace?.height ?? -1)|\(tagPlace?.x ?? -1)|\(tagPlace?.y ?? -1)|\(tagPlace?.height ?? -1)|\(badgePlace?.x ?? -1)|\(badgePlace?.y ?? -1)|\(badgePlace?.height ?? -1)|\(config.chatStyle.youtubeOnly)|\(config.pauseSlate)|\(config.pauseTitle)|\(config.pauseSubtitle)|\(featuredKey)|\(config.cameraHidden)|\(config.headlineRotation.joined(separator: "¦"))|\(config.headlineSeconds)|\(config.stageTitle)|\(config.radioLeftTitle)|\(config.radioRightTitle)|\(config.radioCameraCount)|\(config.radioShowPhone)|\(config.mediaBesideHostRight)|\(hasStageMedia)|\(config.liveViewers ?? -1)|\(config.introCountdownTo != nil)"
        let bannerOn = sliceHasBanner && config.sceneLayout != .intro
        let rotating = sliceHasBanner && HeadlineCycle.rotates(config)
        let headline = HeadlineCycle.state(config, now: Date().timeIntervalSinceReferenceDate)
        let headlineKey = rotating ? "h\(headline.index)-\(headline.step)-\(headline.animating)" : ""
        let key = staticKey + "|\(nowStr)|\(crawlStep)|\(headlineKey)"
        var stripBase: CGFloat = rotating ? 50.0 + 104.0 + 8.0 : 50.0
        if introClock && config.introCountdownTo != nil {
            stripBase = max(stripBase, IntroLayout.countdownTop(bannerOn: config.showTurnoOverlay) + 8)
        }
        let job = OverlayJob(
            key: key,
            staticKey: staticKey,
            stripRows: bannerOn || introClock
                ? min(height, Int((stripBase * CGFloat(height) / 1080.0).rounded(.up)) + 2)
                : 0,
            slice: slice,
            config: config,
            hasSecondary: hasSecondary,
            hasGuest2: hasGuest2,
            hasGuest3: hasGuest3,
            hasBed: hasBed,
            chat: visibleChat,
            clock: nowStr,
            headline: headline,
            width: width,
            height: height
        )

        let slotCache = cacheForSlot(slot)
        slotCache.lock.lock()
        if slotCache.readyOverlayKey == key, let ready = slotCache.readyOverlay {
            if trackShape { drawnOverlayShape = slotCache.readyOverlayShape }
            slotCache.lock.unlock()
            return ready
        }
        let current = slotCache.readyOverlay
        let currentShape = slotCache.readyOverlayShape
        let sizeOK = current.map { $0.width == width && $0.height == height } ?? false
        let busy = slotCache.overlayRendering
        if !busy { slotCache.overlayRendering = true }
        slotCache.lock.unlock()

        if busy {
            if trackShape { drawnOverlayShape = sizeOK ? currentShape : nil }
            return sizeOK ? current : dummyOverlay()
        }
        if !sizeOK || syncRender {
            let tex = renderSlice(job, into: slotCache, device: device)
            finishSlice(slotCache, tex: tex, key: key, shape: shape)
            if trackShape { drawnOverlayShape = tex == nil ? nil : shape }
            return tex ?? dummyOverlay()
        }
        slotCache.queue.async { [weak self] in
            guard let self else { return }
            self.finishSlice(slotCache, tex: self.renderSlice(job, into: slotCache, device: device), key: job.key, shape: shape)
        }
        if trackShape { drawnOverlayShape = currentShape }
        return current
    }

    private func finishSlice(_ slotCache: OverlaySliceCache, tex: MTLTexture?, key: String, shape: OverlayShape) {
        slotCache.lock.lock()
        if let tex {
            slotCache.readyOverlay = tex
            slotCache.readyOverlayKey = key
            slotCache.readyOverlayShape = shape
        }
        slotCache.overlayRendering = false
        slotCache.lock.unlock()
    }

    private func dummyOverlay() -> MTLTexture? {
        if dummyOverlayTex == nil, let device {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 4, height: 4, mipmapped: false)
            desc.usage = .shaderRead
            dummyOverlayTex = device.makeTexture(descriptor: desc)
        }
        return dummyOverlayTex
    }

    /// Solo corre en una cola a la vez por caché (lo asegura `overlayRendering`).
    private func renderSlice(_ job: OverlayJob, into slotCache: OverlaySliceCache, device: MTLDevice) -> MTLTexture? {
        let width = job.width
        let height = job.height
        guard let tex = slotCache.nextTexture(device: device, width: width, height: height) else { return nil }

        let totalBytes = width * height * 4
        let strip = job.stripRows > 0 && job.staticKey == slotCache.lastStaticKey && slotCache.overlayBytes.count == totalBytes
        if slotCache.overlayBytes.count != totalBytes {
            slotCache.overlayBytes = [UInt8](repeating: 0, count: totalBytes)
        } else if strip {
            let rowBytes = width * 4
            slotCache.overlayBytes.withUnsafeMutableBufferPointer { buf in
                buf.baseAddress?.advanced(by: (height - job.stripRows) * rowBytes).initialize(repeating: 0, count: job.stripRows * rowBytes)
            }
        } else {
            slotCache.overlayBytes.withUnsafeMutableBufferPointer { buf in
                buf.baseAddress?.initialize(repeating: 0, count: totalBytes)
            }
        }
        slotCache.lastStaticKey = job.staticKey

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        slotCache.overlayBytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else { return }
            if strip {
                ctx.clip(to: CGRect(x: 0, y: 0, width: width, height: job.stripRows))
            }
            drawSceneAndTurnoGraphics(
                in: ctx,
                width: CGFloat(width),
                height: CGFloat(height),
                config: job.config,
                slice: job.slice,
                hasSecondary: job.hasSecondary,
                hasGuest2: job.hasGuest2,
                hasGuest3: job.hasGuest3,
                hasBed: job.hasBed,
                chat: job.chat,
                clock: job.clock,
                headline: job.headline
            )
        }

        slotCache.overlayBytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: width * 4
                )
            }
        }
        return tex
    }

    /// Convierte un rectángulo en coordenadas UV de shader (origen arriba-izquierda 0..1) a CGContext (origen abajo-izquierda).
    private func cgRectFromShaderUV(x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat, W: CGFloat, H: CGFloat) -> NSRect {
        let rx = x1 * W
        let rw = (x2 - x1) * W
        let ry = (1.0 - y2) * H
        let rh = (y2 - y1) * H
        return NSRect(x: rx, y: ry, width: rw, height: rh)
    }

    /// Marco de un recuadro con el estilo del Sendero: neón celeste el tuyo y rojo los invitados,
    /// el nombre en una etiqueta oscura con letra de TV, y un "se suma en un momento" si el invitado aún no está.
    private func drawCardFrame(
        in rect: NSRect,
        scale: CGFloat,
        borderColor: NSColor,
        label: String,
        isHost: Bool,
        showGuestPlaceholder: Bool,
        guestHint: String
    ) {
        let cyan = NSColor(calibratedRed: 0.25, green: 0.95, blue: 1, alpha: 1)
        let red = NSColor(calibratedRed: 1, green: 0.20, blue: 0.28, alpha: 1)
        let accent = isHost ? cyan : red
        let radius = 14 * scale

        if showGuestPlaceholder {
            fillRound(rect, radius: radius, color: NSColor(calibratedRed: 0.02, green: 0.04, blue: 0.09, alpha: 0.92))
            let iconSide = min(rect.width, rect.height) * 0.22
            if let symbol = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: iconSide, weight: .regular)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(calibratedWhite: 1, alpha: 0.28)]))
                ) {
                let size = symbol.size
                symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height * 0.15, width: size.width, height: size.height))
            }
            let titleFont = TVType.headline(max(18 * scale, min(34 * scale, rect.height * 0.075)))
            let title = label.uppercased()
            let titleAttrs: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.88), .kern: 1 * scale]
            let titleW = (title as NSString).size(withAttributes: titleAttrs).width
            let titleY = rect.midY - iconSide * 0.15 - 18 * scale - titleFont.capHeight
            (title as NSString).draw(at: NSPoint(x: rect.midX - titleW / 2, y: titleY + titleFont.descender), withAttributes: titleAttrs)
            let note = "SE SUMA EN UN MOMENTO"
            let noteFont = TVType.headline(max(12 * scale, titleFont.pointSize * 0.55))
            let noteAttrs: [NSAttributedString.Key: Any] = [.font: noteFont, .foregroundColor: accent.withAlphaComponent(0.9), .kern: 2 * scale]
            let noteW = (note as NSString).size(withAttributes: noteAttrs).width
            (note as NSString).draw(at: NSPoint(x: rect.midX - noteW / 2, y: titleY - 12 * scale - noteFont.capHeight + noteFont.descender), withAttributes: noteAttrs)
        }

        neonStroke(rect, radius: radius, color: accent, scale: scale, alpha: 0.9, bloom: 1)

        // Nombre abajo a la izquierda: etiqueta oscura con un filo de color.
        let text = label.uppercased()
        let font = TVType.headline(min(26 * scale, max(16 * scale, rect.height * 0.06)))
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white, .kern: 1 * scale]
        let textW = min((text as NSString).size(withAttributes: attrs).width, rect.width - 70 * scale)
        let tagH = font.capHeight + 20 * scale
        let tag = NSRect(x: rect.minX + 16 * scale, y: rect.minY + 16 * scale, width: textW + 34 * scale, height: tagH)
        fillRound(tag, radius: 6 * scale, color: NSColor(calibratedRed: 0.02, green: 0.04, blue: 0.09, alpha: 0.9))
        fillRound(NSRect(x: tag.minX, y: tag.minY, width: 6 * scale, height: tag.height), radius: 3 * scale, color: accent)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: tag.minX + 18 * scale, y: tag.minY, width: textW, height: tag.height)).addClip()
        (text as NSString).draw(at: NSPoint(x: tag.minX + 18 * scale, y: TVType.capCenteredY(font: font, barMinY: tag.minY, barHeight: tag.height)), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Los gráficos de un cuadro sobre un fondo gris, sin cámara, para revisarlos a ojo (incluyendo imágenes y orden OBS).
    func overlayImage(config: ConexCameraConfig, chat: [ChatOverlayLine], headline: HeadlineCycle.State? = nil) -> CGImage? {
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let W = CGFloat(width)
        let H = CGFloat(height)
        ctx.setFillColor(CGColor(red: 0.30, green: 0.34, blue: 0.38, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let plan = SceneRenderPlan.build(config: config, hasLegacyBed: false)
        let programChat = YouTubeChatFilter.programLines(chat, style: config.chatStyle)
        let clock = (config.showTurnoOverlay && config.turnoShowClock) || config.sceneLayout == .intro ? "21:30:00" : ""

        func runSteps(_ steps: [SceneCompositeStep]) {
            for step in steps {
                switch step {
                case .media(let media):
                    drawMediaSnapshot(media, in: ctx, width: W, height: H, config: config)
                case .graphics(let ls, let bg, let chrome, let feat):
                    let spec = OverlaySliceSpec(layers: ls, includeStageBg: bg, includeCameraChrome: chrome, includeFeatured: feat)
                    drawSceneAndTurnoGraphics(
                        in: ctx,
                        width: W,
                        height: H,
                        config: config,
                        slice: spec,
                        hasSecondary: false,
                        hasGuest2: false,
                        hasGuest3: false,
                        hasBed: plan.hasBelowBackground,
                        chat: programChat,
                        clock: clock,
                        headline: headline
                    )
                }
            }
        }

        runSteps(plan.belowCamera)
        // Si hay fondo debajo de cámara, pintamos una silueta gris del cuadro de cámara para ver qué queda encima y qué queda detrás.
        if plan.hasBelowVisual {
            let camRegion = CameraCover.region(config: config, hasBed: plan.hasBelowBackground)
            let camRect = cgRectFromShaderUV(x1: camRegion.rect.minX, y1: camRegion.rect.minY, x2: camRegion.rect.maxX, y2: camRegion.rect.maxY, W: W, H: H)
            ctx.setFillColor(CGColor(red: 0.30, green: 0.34, blue: 0.38, alpha: 1))
            ctx.fill(camRect)
        }
        runSteps(plan.aboveCamera)
        return ctx.makeImage()
    }

    /// Dibuja una fuente de imagen estática en CoreGraphics (usado por OverlaySnapshot / FrescoCheck).
    private func drawMediaSnapshot(_ media: SceneMediaSource, in ctx: CGContext, width W: CGFloat, height H: CGFloat, config: ConexCameraConfig) {
        guard media.visible, media.kind == .image, !media.path.isEmpty,
              let cg = MediaProbe.loadOrientedImage(url: URL(fileURLWithPath: media.path), maxEdge: 1920) else { return }
        let uvRect = MediaStageLayout.resolvedRect(
            for: media,
            layout: config.sceneLayout,
            bannerOn: config.showTurnoOverlay,
            frameAspect: W / max(H, 1),
            hostOnRight: config.mediaBesideHostRight
        )
        let rect = cgRectFromShaderUV(x1: uvRect.minX, y1: uvRect.minY, x2: uvRect.maxX, y2: uvRect.maxY, W: W, H: H)
        let isCard = !media.isFullFrame && media.rounded
        let radius = isCard ? (18.0 * H / 1080.0) : 0
        ctx.saveGState()
        ctx.setAlpha(CGFloat(media.opacity))
        if radius > 0 {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: rect)
        if isCard {
            ctx.setStrokeColor(CGColor(red: 0.82, green: 0.94, blue: 1.0, alpha: 0.65))
            ctx.setLineWidth(2.5 * H / 1080.0)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func drawSceneAndTurnoGraphics(
        in ctx: CGContext,
        width W: CGFloat,
        height H: CGFloat,
        config: ConexCameraConfig,
        slice: OverlaySliceSpec = .fullDefault,
        hasSecondary: Bool,
        hasGuest2: Bool,
        hasGuest3: Bool,
        hasBed: Bool,
        chat: [ChatOverlayLine],
        clock: String,
        headline: HeadlineCycle.State? = nil
    ) {
        let scale = H / 1080.0
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        defer { NSGraphicsContext.restoreGraphicsState() }

        let hostAccent = NSColor(calibratedRed: 0.49, green: 0.72, blue: 0.67, alpha: 0.96)
        let guestAccent = NSColor(calibratedRed: 0.96, green: 0.76, blue: 0.24, alpha: 0.92)

        if slice.includeStageBg {
            // "Yo al centro" estilo Balong: estadio de noche detrás de todo menos de la cámara.
            if config.sceneLayout == .chatStage && !config.pauseSlate {
                let host = cgRectFromShaderUV(x1: 0.345, y1: 0.050, x2: 0.655, y2: 0.735, W: W, H: H)
                drawStadium(in: ctx, width: W, height: H, scale: scale, hole: host)
            }

            // "Mesa Radio" dinámica: fondo nocturno con resplandor verde de cancha abajo.
            if config.sceneLayout == .radioPanel && !hasBed && !config.pauseSlate {
                drawRadioStageBackground(in: ctx, width: W, height: H, scale: scale, config: config)
            }

            // "Navegando": estudio nocturno recortando tu cámara y el escenario principal.
            if config.sceneLayout == .mediaBeside && !hasBed && !config.pauseSlate {
                drawMediaBesideBackground(in: ctx, width: W, height: H, scale: scale, config: config)
            }

            // Escenas con recuadros: el mismo estadio de noche detrás, salvo que tengas un fondo propio puesto.
            if !hasBed && !config.pauseSlate, let cards = StageCards.videoRects(config.sceneLayout) {
                let holes = cards.map { cgRectFromShaderUV(x1: $0.minX, y1: $0.minY, x2: $0.maxX, y2: $0.maxY, W: W, H: H) }
                drawStadium(in: ctx, width: W, height: H, scale: scale, holes: holes)
            }
        }

        if slice.includeCameraChrome {
            // Ojo de la cámara apagado: se tapa tu recuadro antes de los marcos, así los nombres y gráficos quedan encima.
            if config.cameraHidden && !config.pauseSlate {
                drawCameraCover(in: ctx, width: W, height: H, scale: scale, config: config, hasBed: hasBed)
            }

            // A. LAYOUTS DE ESCENA (Intro, Yo + Invitado Split 2, Más Invitados Grid 4, PiP)
            switch config.sceneLayout {
            case .intro:
                drawIntro(in: ctx, width: W, height: H, scale: scale, config: config, clock: clock)

            case .twoUp:
                let leftRect = cgRectFromShaderUV(x1: 0.040, y1: 0.130, x2: 0.488, y2: 0.810, W: W, H: H)
                let rightRect = cgRectFromShaderUV(x1: 0.512, y1: 0.130, x2: 0.960, y2: 0.810, W: W, H: H)
                drawCardFrame(
                    in: leftRect,
                    scale: scale,
                    borderColor: hostAccent,
                    label: config.hostName.isEmpty ? "Tú (Host)" : config.hostName,
                    isHost: true,
                    showGuestPlaceholder: false,
                    guestHint: ""
                )
                drawCardFrame(
                    in: rightRect,
                    scale: scale,
                    borderColor: guestAccent,
                    label: config.guest1Name.isEmpty ? "Invitado" : config.guest1Name,
                    isHost: false,
                    showGuestPlaceholder: !hasSecondary,
                    guestHint: "Ventana Zoom / Meet / 2da Cámara"
                )

            case .multiGrid:
                let r1 = cgRectFromShaderUV(x1: 0.120, y1: 0.120, x2: 0.488, y2: 0.455, W: W, H: H)
                let r2 = cgRectFromShaderUV(x1: 0.512, y1: 0.120, x2: 0.880, y2: 0.455, W: W, H: H)
                let r3 = cgRectFromShaderUV(x1: 0.120, y1: 0.485, x2: 0.488, y2: 0.820, W: W, H: H)
                let r4 = cgRectFromShaderUV(x1: 0.512, y1: 0.485, x2: 0.880, y2: 0.820, W: W, H: H)
                drawCardFrame(
                    in: r1,
                    scale: scale,
                    borderColor: hostAccent,
                    label: config.hostName.isEmpty ? "Tú (Host)" : config.hostName,
                    isHost: true,
                    showGuestPlaceholder: false,
                    guestHint: ""
                )
                drawCardFrame(
                    in: r2,
                    scale: scale,
                    borderColor: guestAccent,
                    label: config.guest1Name.isEmpty ? "Invitado 1" : config.guest1Name,
                    isHost: false,
                    showGuestPlaceholder: !hasSecondary,
                    guestHint: "Restream / Zoom"
                )
                drawCardFrame(
                    in: r3,
                    scale: scale,
                    borderColor: guestAccent,
                    label: config.guest2Name.isEmpty ? "Invitado 2" : config.guest2Name,
                    isHost: false,
                    showGuestPlaceholder: !hasGuest2,
                    guestHint: "Segundo invitado"
                )
                drawCardFrame(
                    in: r4,
                    scale: scale,
                    borderColor: guestAccent,
                    label: config.guest3Name.isEmpty ? "Invitado 3" : config.guest3Name,
                    isHost: false,
                    showGuestPlaceholder: !hasGuest3,
                    guestHint: "Tercer invitado"
                )

            case .gamer:
                let pipUV = config.showTurnoOverlay
                    ? (x1: CGFloat(0.700), y1: CGFloat(0.510), x2: CGFloat(0.965), y2: CGFloat(0.830))
                    : (x1: CGFloat(0.700), y1: CGFloat(0.620), x2: CGFloat(0.965), y2: CGFloat(0.940))
                let pipRect = cgRectFromShaderUV(x1: pipUV.x1, y1: pipUV.y1, x2: pipUV.x2, y2: pipUV.y2, W: W, H: H)

                // Marco gamer neón cian / magenta brillante estilo streamer de Twitch / YouTube Gaming
                let gamerBorderColor = NSColor(calibratedRed: 0.05, green: 0.90, blue: 0.96, alpha: 0.98)
                drawCardFrame(
                    in: pipRect,
                    scale: scale,
                    borderColor: gamerBorderColor,
                    label: config.hostName.isEmpty ? "🎮 Gamer" : "🎮 " + config.hostName,
                    isHost: true,
                    showGuestPlaceholder: false,
                    guestHint: ""
                )

                if !hasSecondary {
                    let noticeText = "🖥️ Compartiendo Pantalla / Juego (Elige en Fuentes → Pantalla/Juego)"
                    let noticeFont = NSFont.systemFont(ofSize: 22 * scale, weight: .bold)
                    let noticeAttrs: [NSAttributedString.Key: Any] = [
                        .font: noticeFont,
                        .foregroundColor: NSColor.white,
                    ]
                    let nSize = (noticeText as NSString).size(withAttributes: noticeAttrs)
                    let nRect = NSRect(
                        x: (W - nSize.width) * 0.5 - 20 * scale,
                        y: H * 0.5 - 20 * scale,
                        width: nSize.width + 40 * scale,
                        height: nSize.height + 20 * scale
                    )
                    let nPath = NSBezierPath(roundedRect: nRect, xRadius: 10 * scale, yRadius: 10 * scale)
                    NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.12, alpha: 0.82).setFill()
                    nPath.fill()
                    gamerBorderColor.withAlphaComponent(0.6).setStroke()
                    nPath.lineWidth = 1.5 * scale
                    nPath.stroke()
                    (noticeText as NSString).draw(
                        at: NSPoint(x: nRect.minX + 20 * scale, y: nRect.minY + 10 * scale),
                        withAttributes: noticeAttrs
                    )
                }

            case .pipHost:
                let pipUV = config.showTurnoOverlay
                    ? (x1: CGFloat(0.035), y1: CGFloat(0.500), x2: CGFloat(0.300), y2: CGFloat(0.830))
                    : (x1: CGFloat(0.035), y1: CGFloat(0.620), x2: CGFloat(0.300), y2: CGFloat(0.945))
                let pipRect = cgRectFromShaderUV(x1: pipUV.x1, y1: pipUV.y1, x2: pipUV.x2, y2: pipUV.y2, W: W, H: H)
                drawCardFrame(
                    in: pipRect,
                    scale: scale,
                    borderColor: guestAccent,
                    label: config.guest1Name.isEmpty ? "Invitado" : config.guest1Name,
                    isHost: false,
                    showGuestPlaceholder: !hasSecondary,
                    guestHint: "Enlace o ventana del invitado"
                )

            case .interview:
                let hostRect = cgRectFromShaderUV(x1: 0.028, y1: 0.095, x2: 0.688, y2: 0.860, W: W, H: H)
                let guestRect = cgRectFromShaderUV(x1: 0.712, y1: 0.170, x2: 0.972, y2: 0.785, W: W, H: H)
                drawCardFrame(in: hostRect, scale: scale, borderColor: hostAccent, label: config.hostName.isEmpty ? "Tú" : config.hostName, isHost: true, showGuestPlaceholder: false, guestHint: "")
                drawCardFrame(in: guestRect, scale: scale, borderColor: guestAccent, label: config.guest1Name.isEmpty ? "Invitado" : config.guest1Name, isHost: false, showGuestPlaceholder: !hasSecondary, guestHint: "Enlace o ventana")

            case .trio:
                let hostRect = cgRectFromShaderUV(x1: 0.026, y1: 0.090, x2: 0.628, y2: 0.870, W: W, H: H)
                let g1 = cgRectFromShaderUV(x1: 0.652, y1: 0.090, x2: 0.974, y2: 0.465, W: W, H: H)
                let g2 = cgRectFromShaderUV(x1: 0.652, y1: 0.495, x2: 0.974, y2: 0.870, W: W, H: H)
                drawCardFrame(in: hostRect, scale: scale, borderColor: hostAccent, label: config.hostName.isEmpty ? "Tú" : config.hostName, isHost: true, showGuestPlaceholder: false, guestHint: "")
                drawCardFrame(in: g1, scale: scale, borderColor: guestAccent, label: config.guest1Name.isEmpty ? "Invitado 1" : config.guest1Name, isHost: false, showGuestPlaceholder: !hasSecondary, guestHint: "Enlace o ventana")
                drawCardFrame(in: g2, scale: scale, borderColor: guestAccent, label: config.guest2Name.isEmpty ? "Invitado 2" : config.guest2Name, isHost: false, showGuestPlaceholder: !hasGuest2, guestHint: "Segundo invitado")

            case .letterbox:
                let yTop = (1.0 - 0.881) * H
                let yBot = 0.119 * H
                let line = NSColor(calibratedRed: 0.96, green: 0.78, blue: 0.28, alpha: 0.85)
                line.setFill()
                NSRect(x: 0, y: yBot - 2 * scale, width: W, height: 2 * scale).fill()
                NSRect(x: 0, y: H - yTop, width: W, height: 2 * scale).fill()

            case .sideStage:
                drawSideStagePanel(width: W, height: H, scale: scale, config: config, accent: hostAccent)

            case .chatStage:
                let host = cgRectFromShaderUV(x1: 0.345, y1: 0.050, x2: 0.655, y2: 0.735, W: W, H: H)
                let magenta = NSColor(calibratedRed: 1, green: 0.18, blue: 0.72, alpha: 1)
                let cyan = NSColor(calibratedRed: 0.25, green: 0.98, blue: 1, alpha: 1)
                neonStroke(host.insetBy(dx: -5 * scale, dy: -5 * scale), radius: 18 * scale, color: magenta, scale: scale, alpha: 0.55, bloom: 2)
                neonStroke(host, radius: 16 * scale, color: cyan, scale: scale, alpha: 0.9, bloom: 2)
                if config.chatStyle.youtubeOnly {
                    drawChatStageLeftTitle(width: W, height: H, scale: scale, config: config)
                }

            case .radioPanel:
                drawRadioPanel(
                    in: ctx,
                    width: W,
                    height: H,
                    scale: scale,
                    config: config,
                    hasSecondary: hasSecondary,
                    hasGuest2: hasGuest2,
                    hasGuest3: hasGuest3,
                    chat: chat,
                    clock: clock
                )

            case .mediaBeside:
                drawMediaBesideChrome(
                    in: ctx,
                    width: W,
                    height: H,
                    scale: scale,
                    config: config,
                    hasSecondary: hasSecondary
                )

            case .soloHost, .screenOnly:
                if hasBed {
                    let pipUV = config.showTurnoOverlay
                        ? (x1: CGFloat(0.700), y1: CGFloat(0.510), x2: CGFloat(0.965), y2: CGFloat(0.830))
                        : (x1: CGFloat(0.700), y1: CGFloat(0.620), x2: CGFloat(0.965), y2: CGFloat(0.940))
                    let pipRect = cgRectFromShaderUV(x1: pipUV.x1, y1: pipUV.y1, x2: pipUV.x2, y2: pipUV.y2, W: W, H: H)
                    drawCardFrame(in: pipRect, scale: scale, borderColor: hostAccent, label: config.hostName.isEmpty ? "Tú" : config.hostName, isHost: true, showGuestPlaceholder: false, guestHint: "")
                }
            }

            if config.pauseSlate {
                drawPauseCard(in: ctx, width: W, height: H, scale: scale, config: config)
            }
        }

        // B. CAPAS ORDENABLES AL ESTILO OBS (se pintan en el orden exacto de la escena, de atrás hacia adelante).
        for layer in slice.layers {
            switch layer {
            case .nowPlaying:
                if !config.pauseSlate && config.sceneLayout != .sideStage && config.sceneLayout != .chatStage && config.sceneLayout != .radioPanel {
                    drawNowPlaying(width: W, height: H, scale: scale, config: config)
                }
            case .chat:
                let phoneShowsChat = config.sceneLayout == .radioPanel
                    && config.radioShowPhone
                    && !(config.radioCameraCount <= 3 && hasGuest3)
                if !phoneShowsChat {
                    drawChat(width: W, height: H, scale: scale, config: config, lines: chat)
                }
            case .logo:
                if let logoBox = StationLogo.placedRect(config: config, width: W, height: H) {
                    StationLogo.draw(in: ctx, rect: logoBox, path: config.logoPath)
                }
            case .hashtag:
                drawHashtag(width: W, height: H, scale: scale, config: config)
            case .liveBadge:
                drawLiveBadge(width: W, height: H, scale: scale, config: config)
            case .banner:
                drawBannerAndTicker(in: ctx, width: W, height: H, scale: scale, config: config, clock: clock, headline: headline)
            case .camera, .media:
                break
            }
        }

        if slice.includeFeatured {
            // Encima de todo: es lo que importa mientras está puesto. Nunca toca el cintillo.
            drawFeaturedComment(in: ctx, width: W, height: H, scale: scale, config: config)
        }
    }

    /// B. GRÁFICOS DE TV EN VIVO (Cintillo + Ticker)
    private func drawBannerAndTicker(
        in ctx: CGContext,
        width W: CGFloat,
        height H: CGFloat,
        scale: CGFloat,
        config: ConexCameraConfig,
        clock: String,
        headline: HeadlineCycle.State?
    ) {
        guard config.showTurnoOverlay else { return }

        let style = config.bannerStyle

        // 1. BARRA INFERIOR (Ticker de noticias, redes, covers + Marca + Reloj en vivo)
        let tickerH: CGFloat = 50.0 * scale
        let tb = style.tickerBackgroundColor
        ctx.setFillColor(CGColor(red: tb.r, green: tb.g, blue: tb.b, alpha: tb.a))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: tickerH))

        let rawBrand = config.turnoBrand.trimmingCharacters(in: .whitespacesAndNewlines)
        let brandText = (rawBrand.isEmpty || rawBrand.lowercased() == "turno") ? "CONEX" : rawBrand
        let brandFont = NSFont.systemFont(ofSize: 28 * scale, weight: .black)
        let tbc = style.tickerBrandColor
        let brandAttrs: [NSAttributedString.Key: Any] = [
            .font: brandFont,
            .foregroundColor: NSColor(calibratedRed: tbc.r, green: tbc.g, blue: tbc.b, alpha: 1.0),
        ]
        let brandSize = (brandText as NSString).size(withAttributes: brandAttrs)
        let brandX: CGFloat = 78 * scale
        let brandY: CGFloat = (tickerH - brandSize.height) * 0.5
        (brandText as NSString).draw(at: NSPoint(x: brandX, y: brandY), withAttributes: brandAttrs)

        let divX = brandX + brandSize.width + 22 * scale
        let divColor = style.isDarkTicker ? CGColor(red: 0.35, green: 0.35, blue: 0.40, alpha: 0.7) : CGColor(red: 0.15, green: 0.15, blue: 0.18, alpha: 0.85)
        ctx.setFillColor(divColor)
        ctx.fill(CGRect(x: divX, y: 8 * scale, width: 3 * scale, height: tickerH - 16 * scale))

        var rightLimit = W - 40 * scale
        let ttc = style.tickerTextColor
        if !clock.isEmpty {
            let clockStr = "🕒 \(clock)"
            let clockFont = NSFont.monospacedDigitSystemFont(ofSize: 27 * scale, weight: .bold)
            let clockAttrs: [NSAttributedString.Key: Any] = [
                .font: clockFont,
                .foregroundColor: NSColor(calibratedRed: ttc.r, green: ttc.g, blue: ttc.b, alpha: 0.95),
            ]
            let clockSize = (clockStr as NSString).size(withAttributes: clockAttrs)
            let clockX = W - clockSize.width - 42 * scale
            let clockY = (tickerH - clockSize.height) * 0.5
            (clockStr as NSString).draw(at: NSPoint(x: clockX, y: clockY), withAttributes: clockAttrs)
            rightLimit = clockX - 24 * scale
        }

        let tickerX = divX + 24 * scale
        let tickerFont = NSFont.systemFont(ofSize: 22 * scale, weight: .semibold)
        let tickerStyle = NSMutableParagraphStyle()
        tickerStyle.lineBreakMode = .byTruncatingTail
        let tickerAttrs: [NSAttributedString.Key: Any] = [
            .font: tickerFont,
            .foregroundColor: NSColor(calibratedRed: ttc.r, green: ttc.g, blue: ttc.b, alpha: 0.92),
            .paragraphStyle: tickerStyle,
        ]
        let tickerText = config.turnoTicker.trimmingCharacters(in: .whitespacesAndNewlines)
        let tickerSize = (tickerText as NSString).size(withAttributes: tickerAttrs)
        let slotW = max(40, rightLimit - tickerX)
        let textY = (tickerH - tickerSize.height) * 0.5
        if tickerSize.width <= slotW {
            (tickerText as NSString).draw(at: NSPoint(x: tickerX, y: textY), withAttributes: tickerAttrs)
        } else {
            let loop = tickerSize.width + 72 * scale
            let shift = CGFloat(Date().timeIntervalSinceReferenceDate * 72 * Double(scale))
                .truncatingRemainder(dividingBy: loop)
            let clip = NSRect(x: tickerX, y: 2 * scale, width: slotW, height: tickerH - 4 * scale)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: clip).addClip()
            (tickerText as NSString).draw(at: NSPoint(x: tickerX - shift, y: textY), withAttributes: tickerAttrs)
            (tickerText as NSString).draw(at: NSPoint(x: tickerX - shift + loop, y: textY), withAttributes: tickerAttrs)
            NSGraphicsContext.restoreGraphicsState()
        }

        // 2. CINTILLO PRINCIPAL (Color y efectos según el estilo visual)
        let redH: CGFloat = 104.0 * scale
        let redY: CGFloat = tickerH
        if style == .sendero {
            drawSlantedBanner(width: W, barY: redY, barH: redH, scale: scale, config: config, headline: headline)
            return
        }
        let bc = style.bannerColor
        ctx.setFillColor(CGColor(red: bc.r, green: bc.g, blue: bc.b, alpha: bc.a))
        ctx.fill(CGRect(x: 0, y: redY, width: W, height: redH))

        // Borde o línea de acento superior
        let ac = style.accentLineColor
        ctx.setFillColor(CGColor(red: ac.r, green: ac.g, blue: ac.b, alpha: ac.a))
        ctx.fill(CGRect(x: 0, y: redY + redH - 3.5 * scale, width: W, height: 3.5 * scale))

        if config.sceneLayout == .chatStage {
            neonLine(
                from: NSPoint(x: 18 * scale, y: redY + redH + 1 * scale),
                to: NSPoint(x: W - 18 * scale, y: redY + redH + 1 * scale),
                color: NSColor(calibratedRed: 0.25, green: 0.98, blue: 1, alpha: 1),
                scale: scale
            )
        }

        // Si es estilo Gamer Neón, agregar un sutil resplandor cian abajo también
        if style == .neonGamer {
            ctx.setFillColor(CGColor(red: ac.r, green: ac.g, blue: ac.b, alpha: 0.4))
            ctx.fill(CGRect(x: 0, y: redY, width: W, height: 2 * scale))
        }

        // Flechas decorativas opcionales. Suaves, como en Turno: acompañan, no compiten con el título.
        if config.bannerShowArrows {
            let chevFont = NSFont.systemFont(ofSize: 64 * scale, weight: .heavy)
            let chevAttrs: [NSAttributedString.Key: Any] = [
                .font: chevFont,
                .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: (style == .breakingYellow ? 0.22 : 0.30)),
            ]
            let chevSize = ("»»" as NSString).size(withAttributes: chevAttrs)
            let chevY = redY + (redH - chevSize.height) * 0.5 + 3 * scale
            ("»»" as NSString).draw(at: NSPoint(x: 18 * scale, y: chevY), withAttributes: chevAttrs)
            ("««" as NSString).draw(at: NSPoint(x: W - chevSize.width - 18 * scale, y: chevY), withAttributes: chevAttrs)
        }

        let state = headline ?? HeadlineCycle.State(current: config.turnoHeadline, previous: nil, progress: 1, index: 0, step: 0)
        let bar = NSRect(x: 0, y: redY, width: W, height: redH - 3.5 * scale)
        if state.animating, let previous = state.previous {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: bar).addClip()
            // El título viejo sale hacia la izquierda y se apaga.
            let out = min(1, state.progress / 0.42)
            drawHeadlineText(previous, offsetX: -out * out * W * 0.32, alpha: 1 - out, span: 0...W, barY: redY, barH: redH, scale: scale, style: style)
            // Las letras del nuevo entran de lado, una tras otra.
            drawHeadlineLetters(state.current, progress: state.progress, span: 0...W, barY: redY, barH: redH, scale: scale, style: style)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            drawHeadlineText(state.current, offsetX: 0, alpha: 1, span: 0...W, barY: redY, barH: redH, scale: scale, style: style)
        }
    }

    /// Cintillo "Sendero inclinado": bloque azul con el nombre del programa, barra blanca inclinada
    /// con el título en cursiva y una esquina roja con el hashtag. La huincha con el reloj sigue abajo.
    private func drawSlantedBanner(width W: CGFloat, barY: CGFloat, barH: CGFloat, scale: CGFloat, config: ConexCameraConfig, headline: HeadlineCycle.State?) {
        let blue = NSColor(calibratedRed: 0.03, green: 0.13, blue: 0.40, alpha: 1)
        let red = NSColor(calibratedRed: 0.86, green: 0.10, blue: 0.16, alpha: 1)
        let skew = 24 * scale
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.45)
        shadow.shadowOffset = NSSize(width: 0, height: -3 * scale)
        shadow.shadowBlurRadius = 8 * scale

        let geometry = SlantedBanner.geometry(width: W, barY: barY, barH: barH, scale: scale)
        let bar = geometry.bar
        let left = geometry.name
        let corner = geometry.corner

        // Barra blanca, con una línea roja arriba.
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
        slantPath(bar, skew: skew).fill()
        NSGraphicsContext.restoreGraphicsState()
        red.setFill()
        slantPath(NSRect(x: bar.minX + skew * (1 - 5 * scale / bar.height), y: bar.maxY - 5 * scale, width: bar.width, height: 5 * scale), skew: 5 * scale * skew / bar.height).fill()

        // Título en cursiva, adentro de la barra (y con la animación de los títulos que rotan).
        let state = headline ?? HeadlineCycle.State(current: config.turnoHeadline, previous: nil, progress: 1, index: 0, step: 0)
        let span = (bar.minX + skew + 26 * scale)...(bar.maxX - skew - 26 * scale)
        let textBarH = bar.height - 5 * scale
        NSGraphicsContext.saveGraphicsState()
        slantPath(bar, skew: skew).addClip()
        if state.animating, let previous = state.previous {
            let out = min(1, state.progress / 0.42)
            drawHeadlineText(previous, offsetX: -out * out * bar.width * 0.4, alpha: 1 - out, span: span, barY: bar.minY, barH: textBarH, scale: scale, style: .sendero)
            drawHeadlineLetters(state.current, progress: state.progress, span: span, barY: bar.minY, barH: textBarH, scale: scale, style: .sendero)
        } else {
            drawHeadlineText(state.current, offsetX: 0, alpha: 1, span: span, barY: bar.minY, barH: textBarH, scale: scale, style: .sendero)
        }
        NSGraphicsContext.restoreGraphicsState()

        // Bloque azul con el nombre del programa y un filo rojo.
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        blue.setFill()
        slantPath(left, skew: skew).fill()
        NSGraphicsContext.restoreGraphicsState()
        red.setFill()
        slantPath(NSRect(x: left.maxX - skew - 6 * scale, y: left.minY, width: 12 * scale + skew, height: left.height), skew: skew).fill()
        let nameLines = SlantedBanner.nameLines(config.stageTitle)
        let nameRoom = left.width - skew - 48 * scale
        var fonts: [NSFont] = []
        for line in nameLines {
            var size = (nameLines.count > 1 ? 40 : 54) * scale
            var font = TVType.headline(size)
            while (line as NSString).size(withAttributes: [.font: font, .kern: 1 * scale]).width > nameRoom && size > 16 * scale {
                size -= 1 * scale
                font = TVType.headline(size)
            }
            fonts.append(font)
        }
        let gap = 8 * scale
        let blockH = fonts.reduce(0) { $0 + $1.capHeight } + gap * CGFloat(max(0, fonts.count - 1))
        var baseline = left.midY + blockH / 2
        for (line, font) in zip(nameLines, fonts) {
            baseline -= font.capHeight
            let x = left.minX + skew * ((baseline - left.minY) / left.height) + 20 * scale
            (line as NSString).draw(at: NSPoint(x: x, y: baseline + font.descender), withAttributes: [
                .font: font, .foregroundColor: NSColor.white, .obliqueness: 0.14, .kern: 1 * scale,
            ])
            baseline -= gap
        }

        // Esquina roja con el hashtag (o EN VIVO si no hay).
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        red.setFill()
        slantPath(corner, skew: skew).fill()
        NSGraphicsContext.restoreGraphicsState()
        let tag = config.turnoHashtag
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let room = corner.width - skew - 40 * scale
        let mainText = tag.isEmpty ? "EN VIVO" : tag
        var size = 34 * scale
        var font = TVType.headline(size)
        while (mainText as NSString).size(withAttributes: [.font: font]).width > room && size > 14 * scale {
            size -= 1 * scale
            font = TVType.headline(size)
        }
        let small = TVType.headline(17 * scale)
        let label = tag.isEmpty ? "" : "SÍGUENOS"
        let totalH = font.capHeight + (label.isEmpty ? 0 : small.capHeight + 7 * scale)
        let mainBaseline = corner.midY - totalH / 2
        let cx = corner.midX + skew * 0.5 * ((corner.midY - corner.minY) / corner.height - 0.5)
        let mainW = (mainText as NSString).size(withAttributes: [.font: font]).width
        (mainText as NSString).draw(at: NSPoint(x: cx - mainW / 2, y: mainBaseline + font.descender), withAttributes: [
            .font: font, .foregroundColor: NSColor.white, .obliqueness: 0.14,
        ])
        if !label.isEmpty {
            let labelW = (label as NSString).size(withAttributes: [.font: small, .kern: 2 * scale]).width
            (label as NSString).draw(at: NSPoint(x: cx - labelW / 2, y: mainBaseline + font.capHeight + 7 * scale + small.descender), withAttributes: [
                .font: small, .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.82), .kern: 2 * scale, .obliqueness: 0.14,
            ])
        }
    }

    /// Paralelogramo con los lados inclinados como "/".
    private func slantPath(_ rect: NSRect, skew: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX - skew, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.minX + skew, y: rect.maxY))
        path.close()
        return path
    }

    /// Letra, tamaño y lugar del título del cintillo. Se achica hasta caber.
    /// `span`: de dónde a dónde puede ir el título (todo el ancho en el cintillo recto, solo la barra blanca en el inclinado).
    private func headlineLayout(_ raw: String, span: ClosedRange<CGFloat>, barY: CGFloat, barH: CGFloat, scale: CGFloat, style: TVBannerStyle) -> (text: String, attrs: [NSAttributedString.Key: Any], origin: NSPoint) {
        let text = raw.uppercased()
        let slanted = style == .sendero
        var size: CGFloat = (slanted ? 70 : 86) * scale
        var font = TVType.headline(size)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: (style == .breakingYellow ? 1.0 : 0.0), alpha: slanted ? 0.18 : 0.65)
        shadow.shadowOffset = NSSize(width: 2 * scale, height: -3 * scale)
        shadow.shadowBlurRadius = (slanted ? 2 : 4) * scale
        let btc = style.bannerTextColor
        let color = slanted
            ? NSColor(calibratedRed: 0.03, green: 0.12, blue: 0.36, alpha: 1)
            : NSColor(calibratedRed: btc.r, green: btc.g, blue: btc.b, alpha: 1.0)
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .shadow: shadow,
            .kern: 0.5 * scale,
        ]
        if slanted { attrs[.obliqueness] = 0.16 }
        var measured = (text as NSString).size(withAttributes: attrs)
        let spanW = span.upperBound - span.lowerBound
        let maxW = slanted ? spanW : spanW - 210 * scale
        while measured.width > maxW && size > 26 * scale {
            size -= 2 * scale
            font = TVType.headline(size)
            attrs[.font] = font
            measured = (text as NSString).size(withAttributes: attrs)
        }
        let origin = NSPoint(x: span.lowerBound + (spanW - measured.width) * 0.5, y: TVType.capCenteredY(font: font, barMinY: barY, barHeight: barH))
        return (text, attrs, origin)
    }

    private func drawHeadlineText(_ raw: String, offsetX: CGFloat, alpha: CGFloat, span: ClosedRange<CGFloat>, barY: CGFloat, barH: CGFloat, scale: CGFloat, style: TVBannerStyle) {
        guard alpha > 0.01 else { return }
        var layout = headlineLayout(raw, span: span, barY: barY, barH: barH, scale: scale, style: style)
        if alpha < 1, let color = layout.attrs[.foregroundColor] as? NSColor {
            layout.attrs[.foregroundColor] = color.withAlphaComponent(alpha)
        }
        (layout.text as NSString).draw(at: NSPoint(x: layout.origin.x + offsetX, y: layout.origin.y), withAttributes: layout.attrs)
    }

    private func drawHeadlineLetters(_ raw: String, progress: Double, span: ClosedRange<CGFloat>, barY: CGFloat, barH: CGFloat, scale: CGFloat, style: TVBannerStyle) {
        let layout = headlineLayout(raw, span: span, barY: barY, barH: barH, scale: scale, style: style)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: layout.text, attributes: layout.attrs))
        let ns = layout.text as NSString
        let total = layout.text.count
        let color = (layout.attrs[.foregroundColor] as? NSColor) ?? NSColor.white
        var index = 0
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byComposedCharacterSequences) { piece, range, _, _ in
            defer { index += 1 }
            guard let piece, !piece.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            let p = CGFloat(HeadlineCycle.letterProgress(progress, index: index, count: total))
            guard p > 0.01 else { return }
            var attrs = layout.attrs
            attrs[.foregroundColor] = color.withAlphaComponent(p)
            let x = CTLineGetOffsetForStringIndex(line, range.location, nil)
            (piece as NSString).draw(at: NSPoint(x: layout.origin.x + x + (1 - p) * 110 * scale, y: layout.origin.y), withAttributes: attrs)
        }
    }

    private func drawHashtag(width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        let shadow = NSShadow()
        if config.sceneLayout == .chatStage {
            shadow.shadowColor = NSColor(calibratedRed: 0.25, green: 0.98, blue: 1, alpha: 0.7)
            shadow.shadowOffset = .zero
            shadow.shadowBlurRadius = 7 * scale
        } else {
            shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.65)
            shadow.shadowOffset = NSSize(width: 0, height: -2 * scale)
            shadow.shadowBlurRadius = 3 * scale
        }

        if let block = OnAirMarks.hashtagBlock(config: config, width: W, height: H) {
            var top = block.rect.maxY
            for line in block.lines {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: TVType.hashtag(line.fontSize),
                    .foregroundColor: NSColor.white,
                    .shadow: shadow,
                ]
                let drawY = top - line.height
                (line.text as NSString).draw(at: NSPoint(x: block.rect.minX, y: drawY), withAttributes: attrs)
                top = drawY - 4 * scale
            }
        }
    }

    private func drawLiveBadge(width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        if let pill = OnAirMarks.liveBadgeBlock(config: config, width: W, height: H) {
            let pillPath = NSBezierPath(roundedRect: pill, xRadius: pill.height * 0.22, yRadius: pill.height * 0.22)
            NSColor.white.setFill()
            pillPath.fill()

            let dotSize = pill.height * (11.0 / 28.0)
            let inset = pill.height * (11.0 / 28.0)
            let dotPath = NSBezierPath(ovalIn: NSRect(x: pill.minX + inset, y: pill.minY + (pill.height - dotSize) * 0.5, width: dotSize, height: dotSize))
            NSColor(calibratedRed: 0.88, green: 0.10, blue: 0.12, alpha: 1.0).setFill()
            dotPath.fill()

            let liveFont = NSFont.systemFont(ofSize: pill.height * (15.0 / 28.0), weight: .black)
            let liveAttrs: [NSAttributedString.Key: Any] = [
                .font: liveFont,
                .foregroundColor: NSColor.black,
            ]
            let liveSize = ("EN VIVO" as NSString).size(withAttributes: liveAttrs)
            ("EN VIVO" as NSString).draw(
                at: NSPoint(x: pill.minX + pill.height, y: pill.minY + (pill.height - liveSize.height) * 0.5),
                withAttributes: liveAttrs
            )
            if config.sceneLayout == .chatStage {
                neonStroke(
                    pill,
                    radius: pill.height * 0.22,
                    color: NSColor(calibratedRed: 1, green: 0.12, blue: 0.28, alpha: 1),
                    scale: scale,
                    alpha: 0.75,
                    bloom: 1
                )
            }
        }
    }

    private func drawSideStagePanel(width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig, accent: NSColor) {
        let panel = NSRect(x: W * 0.70, y: 0, width: W * 0.30, height: H)
        NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.08, alpha: 0.55).setFill()
        panel.fill()
        accent.setFill()
        NSRect(x: panel.minX, y: 0, width: 4 * scale, height: H).fill()

        let brand = (config.turnoBrand.isEmpty ? "CONEX" : config.turnoBrand).uppercased()
        let brandFont = NSFont.systemFont(ofSize: 28 * scale, weight: .black)
        let brandAttrs: [NSAttributedString.Key: Any] = [.font: brandFont, .foregroundColor: accent]
        (brand as NSString).draw(at: NSPoint(x: panel.minX + 28 * scale, y: H - 90 * scale), withAttributes: brandAttrs)

        let host = config.hostName.isEmpty ? "Tú" : config.hostName
        let hostFont = NSFont.systemFont(ofSize: 40 * scale, weight: .bold)
        let hostAttrs: [NSAttributedString.Key: Any] = [.font: hostFont, .foregroundColor: NSColor.white]
        (host as NSString).draw(at: NSPoint(x: panel.minX + 28 * scale, y: H - 160 * scale), withAttributes: hostAttrs)

        if config.showNowPlaying, !config.nowPlayingTitle.isEmpty {
            drawSongBlock(at: NSPoint(x: panel.minX + 28 * scale, y: H * 0.42), scale: scale, config: config, maxWidth: panel.width - 56 * scale)
        }
    }

    private func drawSongBlock(at origin: NSPoint, scale: CGFloat, config: ConexCameraConfig, maxWidth: CGFloat) {
        let kicker = "AHORA SUENA"
        let kickerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16 * scale, weight: .bold),
            .foregroundColor: NSColor(calibratedRed: 0.96, green: 0.78, blue: 0.28, alpha: 1),
        ]
        (kicker as NSString).draw(at: origin, withAttributes: kickerAttrs)
        let title = config.nowPlayingTitle
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 28 * scale, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        (title as NSString).draw(at: NSPoint(x: origin.x, y: origin.y - 36 * scale), withAttributes: titleAttrs)
        if !config.nowPlayingArtist.isEmpty {
            let artistAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 20 * scale, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: 1),
            ]
            (config.nowPlayingArtist as NSString).draw(at: NSPoint(x: origin.x, y: origin.y - 66 * scale), withAttributes: artistAttrs)
        }
        _ = maxWidth
    }

    /// Tapa toda la imagen con un cartel de pausa. Lo que va encima (chat, logo, cintillo y huincha) sigue igual.
    /// Tapa de la cámara: el mismo azul de la pausa, solo donde sale la cámara, con un ícono de cámara apagada al centro.
    private func drawCameraCover(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig, hasBed: Bool) {
        let region = CameraCover.region(config: config, hasBed: hasBed)
        let rect = cgRectFromShaderUV(x1: region.rect.minX, y1: region.rect.minY, x2: region.rect.maxX, y2: region.rect.maxY, W: W, H: H)
        ctx.saveGState()
        ctx.addRect(rect)
        if let hole = region.hole {
            ctx.addRect(cgRectFromShaderUV(x1: hole.minX, y1: hole.minY, x2: hole.maxX, y2: hole.maxY, W: W, H: H))
        }
        ctx.clip(using: .evenOdd)
        let colors = [
            CGColor(red: 0.05, green: 0.13, blue: 0.27, alpha: 1),
            CGColor(red: 0.09, green: 0.22, blue: 0.42, alpha: 1),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
        }
        ctx.restoreGState()

        // Ícono al centro de la parte visible (en el Intro el cartel ya ocupa el centro).
        guard config.sceneLayout != .intro else { return }
        let lift: CGFloat = (rect.height > H * 0.9 && config.showTurnoOverlay) ? 154 * scale : 0
        let visible = NSRect(x: rect.minX, y: rect.minY + lift, width: rect.width, height: rect.height - lift)
        let side = min(visible.width, visible.height) * 0.20
        guard side > 12,
              let symbol = NSImage(systemSymbolName: "video.slash.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: side, weight: .semibold)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(white: 1, alpha: 0.30)]))
                ) else { return }
        let size = symbol.size
        symbol.draw(in: NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height))
    }

    private func drawPauseCard(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        let colors = [
            CGColor(red: 0.05, green: 0.13, blue: 0.27, alpha: 1),
            CGColor(red: 0.09, green: 0.22, blue: 0.42, alpha: 1),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: H), options: [])
        }
        let bannerLift: CGFloat = config.showTurnoOverlay ? 154 * scale : 0
        let centerY = bannerLift + (H - bannerLift) * 0.5

        // Ícono de pausa
        let iconR: CGFloat = 46 * scale
        let iconCenter = CGPoint(x: W * 0.5, y: centerY + 120 * scale)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
        ctx.fillEllipse(in: CGRect(x: iconCenter.x - iconR, y: iconCenter.y - iconR, width: iconR * 2, height: iconR * 2))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
        let barW: CGFloat = 11 * scale
        let barH: CGFloat = 38 * scale
        ctx.fill(CGRect(x: iconCenter.x - barW - 6 * scale, y: iconCenter.y - barH * 0.5, width: barW, height: barH))
        ctx.fill(CGRect(x: iconCenter.x + 6 * scale, y: iconCenter.y - barH * 0.5, width: barW, height: barH))

        let center = NSMutableParagraphStyle()
        center.alignment = .center
        center.lineBreakMode = .byTruncatingTail
        let title = config.pauseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 84 * scale, weight: .black),
            .foregroundColor: NSColor.white,
            .paragraphStyle: center,
            .kern: 1.5 * scale,
        ]
        let titleH: CGFloat = 104 * scale
        (title as NSString).draw(
            in: NSRect(x: 60 * scale, y: centerY - titleH * 0.5 + 6 * scale, width: W - 120 * scale, height: titleH),
            withAttributes: titleAttrs
        )
        let subtitle = config.pauseSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subtitle.isEmpty {
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 36 * scale, weight: .semibold),
                .foregroundColor: NSColor(calibratedRed: 0.70, green: 0.80, blue: 0.95, alpha: 1),
                .paragraphStyle: center,
            ]
            (subtitle as NSString).draw(
                in: NSRect(x: 60 * scale, y: centerY - 110 * scale, width: W - 120 * scale, height: 50 * scale),
                withAttributes: subAttrs
            )
        }
    }

    private func drawNowPlaying(width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        guard config.showNowPlaying, !config.nowPlayingTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let lift: CGFloat = config.showTurnoOverlay ? 168 * scale : 28 * scale
        let card = NSRect(x: 28 * scale, y: lift, width: min(560 * scale, W * 0.42), height: 78 * scale)
        let path = NSBezierPath(roundedRect: card, xRadius: 12 * scale, yRadius: 12 * scale)
        NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.09, alpha: 0.88).setFill()
        path.fill()
        drawSongBlock(at: NSPoint(x: card.minX + 18 * scale, y: card.maxY - 28 * scale), scale: scale, config: config, maxWidth: card.width - 36 * scale)
    }

    private func drawFeaturedComment(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        guard let line = config.featuredComment,
              let plan = FeaturedCommentLayout.plan(config: config, width: W, height: H) else { return }
        let card = plan.card
        let radius = 14 * scale
        let path = NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius)
        let isSuper = line.role == .superChat || !line.superAmount.isEmpty
        let orange = NSColor(calibratedRed: 1, green: 0.55, blue: 0.15, alpha: 1)
        let bc = config.bannerStyle.bannerColor
        let accent = isSuper ? orange : NSColor(calibratedRed: bc.r, green: bc.g, blue: bc.b, alpha: 1)

        // Sombra suave para que se lea sobre cualquier fondo.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.45)
        shadow.shadowOffset = NSSize(width: 0, height: -5 * scale)
        shadow.shadowBlurRadius = 18 * scale
        shadow.set()
        NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.09, alpha: 0.98).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Franja de color a la izquierda, dentro de las esquinas redondas.
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        accent.setFill()
        NSRect(x: card.minX, y: card.minY, width: 9 * scale, height: card.height).fill()
        if isSuper {
            orange.withAlphaComponent(0.16).setFill()
            NSRect(x: card.minX + 9 * scale, y: card.minY, width: card.width - 9 * scale, height: card.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        accent.withAlphaComponent(0.55).setStroke()
        path.lineWidth = 1.5 * scale
        path.stroke()

        // Nombre, con su marca de rol y el monto si es Super Chat.
        let viewerTint = NSColor(calibratedRed: 0.72, green: 0.84, blue: 1, alpha: 1)
        let nameColor = line.role == .viewer ? viewerTint : roleColor(line.role)
        let name = roleMark(line.role) + line.author.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameStyle = NSMutableParagraphStyle()
        nameStyle.lineBreakMode = .byTruncatingTail
        let nameAttrs: [NSAttributedString.Key: Any] = [
            .font: FeaturedCommentLayout.authorFont(plan.authorSize),
            .foregroundColor: nameColor,
            .paragraphStyle: nameStyle,
        ]
        var nameRoom = plan.bodyRect.width
        if !line.superAmount.isEmpty {
            let amountAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: plan.authorSize * 0.9, weight: .black),
                .foregroundColor: NSColor(calibratedRed: 0.10, green: 0.06, blue: 0.02, alpha: 1),
            ]
            let amountSize = (line.superAmount as NSString).size(withAttributes: amountAttrs)
            let pillW = amountSize.width + 18 * scale
            let pillH = amountSize.height + 4 * scale
            let pill = NSRect(x: plan.bodyRect.maxX - pillW, y: plan.authorOrigin.y, width: pillW, height: pillH)
            fillRound(pill, radius: pillH * 0.5, color: orange)
            (line.superAmount as NSString).draw(
                at: NSPoint(x: pill.minX + 9 * scale, y: pill.minY + 2 * scale),
                withAttributes: amountAttrs
            )
            nameRoom = max(40 * scale, pill.minX - plan.bodyRect.minX - 12 * scale)
        }
        let nameH = FeaturedCommentLayout.lineHeight(plan.authorSize, font: FeaturedCommentLayout.authorFont(plan.authorSize))
        (name as NSString).draw(
            in: NSRect(x: plan.authorOrigin.x, y: plan.authorOrigin.y, width: nameRoom, height: ceil(nameH)),
            withAttributes: nameAttrs
        )

        // El comentario, hasta tres líneas. Si no cabe, termina en «…».
        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.lineBreakMode = .byWordWrapping
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: FeaturedCommentLayout.bodyFont(plan.bodySize),
            .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.97),
            .paragraphStyle: bodyStyle,
        ]
        (FeaturedCommentLayout.cleanText(line.text) as NSString).draw(
            with: plan.bodyRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
            attributes: bodyAttrs,
            context: nil
        )
    }

    private func drawChat(width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig, lines: [ChatOverlayLine]) {
        if config.sceneLayout == .chatStage {
            drawChatStage(width: W, height: H, scale: scale, config: config, lines: lines)
            return
        }
        guard config.chatStyle.showOnProgram, config.featuredComment == nil else { return }
        let youtube = lines.filter { $0.platform == .youtube }
        guard !youtube.isEmpty else { return }
        let style = config.chatStyle
        let fontScale = CGFloat(max(0.8, min(1.4, style.fontScale)))
        let alpha = CGFloat(max(0.35, min(1, style.opacity)))
        let boxW = min(W * 0.36, 620 * scale)
        let lineH = 48 * scale * fontScale
        let columnPad: CGFloat = style.frame == .column ? 12 * scale : 0
        let boxH = lineH * CGFloat(youtube.count) + 10 * scale + columnPad * 2
        let bannerLift: CGFloat = config.showTurnoOverlay ? 168 * scale : 0
        let songLift: CGFloat = (config.showNowPlaying && !config.nowPlayingTitle.isEmpty && config.sceneLayout != .sideStage) ? 86 * scale : 0
        var x = 28 * scale
        var y = 24 * scale + bannerLift + songLift
        let logoClearance = StationLogo.placedRect(config: config, width: W, height: H).flatMap { box -> NSRect? in
            guard box.maxY > H - 80 * scale, box.minX < W * 0.42 else { return nil }
            return box
        }
        switch style.corner {
        case .bottomLeft:
            break
        case .bottomRight:
            x = W - boxW - 28 * scale
        case .topLeft:
            let belowLogo = (logoClearance?.minY ?? H) - 12 * scale
            y = min(H - boxH - 36 * scale, belowLogo - boxH)
        case .topRight:
            x = W - boxW - 28 * scale
            y = H - boxH - 36 * scale
        }
        if config.sceneLayout == .sideStage {
            x = min(x, W * 0.70 - boxW - 16 * scale)
            x = max(12 * scale, x)
        }
        if style.frame == .column {
            let outer = NSRect(x: x, y: y, width: boxW, height: boxH)
            fillRound(outer, radius: 16 * scale, color: NSColor(calibratedWhite: 0.04, alpha: 0.78 * alpha))
            neonStroke(outer, radius: 16 * scale, color: neonColor(style.frame), scale: scale, alpha: alpha)
        }
        let bc = config.bannerStyle.bannerColor
        for (index, line) in youtube.enumerated() {
            let row = NSRect(
                x: x,
                y: y + columnPad + CGFloat(index) * lineH,
                width: boxW,
                height: lineH - 6 * scale
            )
            let card = style.frame == .column
                ? row.insetBy(dx: 10 * scale, dy: 2 * scale)
                : row
            let superCard = line.role == .superChat || !line.superAmount.isEmpty
            if style.frame == .classic {
                let path = NSBezierPath(roundedRect: card, xRadius: 8 * scale, yRadius: 8 * scale)
                NSColor(calibratedRed: bc.r, green: bc.g, blue: bc.b, alpha: bc.a * alpha).setFill()
                path.fill()
            } else if superCard {
                fillRound(card, radius: 10 * scale, color: NSColor(calibratedRed: 0.25, green: 0.86, blue: 0.96, alpha: 0.96 * alpha))
            } else if style.frame != .column {
                fillRound(card, radius: 10 * scale, color: NSColor(calibratedWhite: 0.05, alpha: 0.82 * alpha))
                neonStroke(card, radius: 10 * scale, color: neonColor(style.frame), scale: scale, alpha: alpha)
            }
            let role = style.showRoles ? roleMark(line.role) : ""
            let amount = line.superAmount.isEmpty ? "" : " \(line.superAmount)"
            let author = role + line.author + amount
            let onCyan = style.frame != .classic && superCard
            let authorColor = onCyan
                ? NSColor(calibratedRed: 0.05, green: 0.1, blue: 0.16, alpha: 1)
                : roleColor(line.role)
            let authorFont = NSFont.systemFont(ofSize: 16 * scale * fontScale, weight: .bold)
            let authorAttrs: [NSAttributedString.Key: Any] = [.font: authorFont, .foregroundColor: authorColor]
            (author as NSString).draw(at: NSPoint(x: card.minX + 10 * scale, y: card.maxY - 20 * scale * fontScale), withAttributes: authorAttrs)
            let bodyFont = NSFont.systemFont(ofSize: 16 * scale * fontScale, weight: .medium)
            let bodyColor = onCyan
                ? NSColor(calibratedRed: 0.05, green: 0.1, blue: 0.16, alpha: 0.92)
                : NSColor(calibratedWhite: 1, alpha: 0.95)
            let bodyAttrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: bodyColor]
            let bodyRect = NSRect(x: card.minX + 10 * scale, y: card.minY + 4 * scale, width: card.width - 20 * scale, height: 18 * scale * fontScale)
            (line.text as NSString).draw(in: bodyRect, withAttributes: bodyAttrs)
        }
    }

    /// Nombre del programa a la izquierda de "Yo al centro": va con el escenario para que una imagen/video al lado de tu cara pueda ir encima.
    private func drawChatStageLeftTitle(width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        let host = cgRectFromShaderUV(x1: 0.345, y1: 0.050, x2: 0.655, y2: 0.735, W: W, H: H)
        let bottom = config.showTurnoOverlay ? 176 * scale : 28 * scale
        let colTop = H - 104 * scale
        let colH = max(80 * scale, colTop - bottom)
        let leftX = 22 * scale
        let leftW = max(80 * scale, host.minX - leftX - 18 * scale)
        let area = NSRect(x: leftX + 8 * scale, y: bottom + 18 * scale, width: leftW - 8 * scale, height: colH * 0.62)
        drawStageTitle(config.stageTitle, in: area, scale: scale)
    }

    /// Cámara al centro. Twitch a la izquierda, YouTube a la derecha. Los recuadros se ven aunque el chat esté vacío.
    /// "Yo al centro" estilo Balong: tú al medio en neón, el chat de YouTube a la derecha en una columna roja
    /// con su pestaña, y el nombre del programa en neón a la izquierda. Con Twitch, su chat va a la izquierda.
    private func drawChatStage(width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig, lines: [ChatOverlayLine]) {
        let host = cgRectFromShaderUV(x1: 0.345, y1: 0.050, x2: 0.655, y2: 0.735, W: W, H: H)
        let bottom = config.showTurnoOverlay ? 176 * scale : 28 * scale
        let colTop = H - 104 * scale
        let colH = max(80 * scale, colTop - bottom)
        let leftX = 22 * scale
        let leftW = max(80 * scale, host.minX - leftX - 18 * scale)
        let rightX = host.maxX + 18 * scale
        let rightW = max(80 * scale, W - rightX - 22 * scale)
        let right = NSRect(x: rightX, y: bottom, width: rightW, height: colH)
        let youtubeRed = NSColor(calibratedRed: 1, green: 0.16, blue: 0.22, alpha: 1)
        let twitchColor = NSColor(calibratedRed: 0.78, green: 0.30, blue: 1, alpha: 1)

        drawStageColumn(right, color: youtubeRed, lines: stageLines(lines, platform: .youtube, style: config.chatStyle), scale: scale, config: config)
        drawYouTubeTab(at: NSPoint(x: right.minX, y: colTop + 22 * scale), color: youtubeRed, viewers: config.liveViewers, scale: scale)

        if !config.chatStyle.youtubeOnly {
            let left = NSRect(x: leftX, y: bottom + colH * 0.42, width: leftW, height: colH * 0.58)
            drawStageColumn(left, color: twitchColor, lines: stageLines(lines, platform: .twitch, style: config.chatStyle), scale: scale, config: config)
            drawTabLabel("TWITCH", at: NSPoint(x: left.minX + 18 * scale, y: left.minY - 50 * scale), color: twitchColor, scale: scale)
            let area = NSRect(x: leftX + 8 * scale, y: bottom + 10 * scale, width: leftW - 8 * scale, height: colH * 0.42 - 70 * scale)
            drawStageTitle(config.stageTitle, in: area, scale: scale)
        }
    }

    // MARK: - Mesa Radio dinámica (1 a 4 cámaras verticales + teléfono opcional)

    private func cgRect(fromUV r: CGRect, W: CGFloat, H: CGFloat) -> NSRect {
        cgRectFromShaderUV(x1: r.minX, y1: r.minY, x2: r.maxX, y2: r.maxY, W: W, H: H)
    }

    /// Fondo nocturno con resplandor verde de cancha abajo, recortando las cámaras activas y la pantalla del teléfono con esquinas redondas.
    private func drawRadioStageBackground(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        let bannerOn = config.showTurnoOverlay
        let g = RadioStageLayout.geometry(cameraCount: config.radioCameraCount, showPhone: config.radioShowPhone, bannerOn: bannerOn)
        let camRects = g.cameras.map { cgRect(fromUV: $0, W: W, H: H) }
        let phone = g.showPhone ? cgRect(fromUV: g.phoneScreen, W: W, H: H) : .zero
        let cardR = g.cardCornerY * H
        let phoneR = g.phoneScreenCornerY * H

        let space = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        ctx.addRect(CGRect(x: 0, y: 0, width: W, height: H))
        for rect in camRects {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cardR, cornerHeight: cardR, transform: nil))
        }
        if g.showPhone && phone.width > 1 {
            ctx.addPath(CGPath(roundedRect: phone, cornerWidth: phoneR, cornerHeight: phoneR, transform: nil))
        }
        ctx.clip(using: .evenOdd)

        // Fondo oscuro profundo tipo estudio nocturno.
        let topGradColors = [
            CGColor(red: 0.012, green: 0.014, blue: 0.018, alpha: 1),
            CGColor(red: 0.022, green: 0.026, blue: 0.032, alpha: 1),
        ] as CFArray
        if let grad = CGGradient(colorsSpace: space, colors: topGradColors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])
        }

        // Resplandor verde de césped nocturno en la franja inferior, bajo las tarjetas y detrás de los nombres.
        let floorY: CGFloat = bannerOn ? 154 * scale : 0
        let turfH: CGFloat = bannerOn ? 235 * scale : 295 * scale
        let turfColors = [
            CGColor(red: 0.14, green: 0.36, blue: 0.09, alpha: 0.92),
            CGColor(red: 0.08, green: 0.24, blue: 0.06, alpha: 0.65),
            CGColor(red: 0.02, green: 0.05, blue: 0.02, alpha: 0.0),
        ] as CFArray
        if let turfGrad = CGGradient(colorsSpace: space, colors: turfColors, locations: [0, 0.45, 1]) {
            ctx.drawLinearGradient(
                turfGrad,
                start: CGPoint(x: 0, y: floorY),
                end: CGPoint(x: 0, y: floorY + turfH),
                options: [.drawsBeforeStartLocation]
            )
        }

        // Luz cálida/verde centrada bajo las pastillas de nombre para dar profundidad de estadio.
        for rect in camRects {
            let spot = [
                CGColor(red: 0.28, green: 0.62, blue: 0.16, alpha: 0.34),
                CGColor(red: 0.14, green: 0.38, blue: 0.09, alpha: 0.0),
            ] as CFArray
            if let radial = CGGradient(colorsSpace: space, colors: spot, locations: [0, 1]) {
                let center = CGPoint(x: rect.midX, y: floorY + (bannerOn ? 78 * scale : 96 * scale))
                ctx.drawRadialGradient(radial, startCenter: center, startRadius: 0, endCenter: center, endRadius: 230 * scale, options: [])
            }
        }

        // Sutiles haces de foco en las esquinas superiores.
        for cx in [W * 0.12, W * 0.88] {
            let haze = [
                CGColor(red: 0.82, green: 0.90, blue: 1.0, alpha: 0.07),
                CGColor(red: 0.82, green: 0.90, blue: 1.0, alpha: 0.0),
            ] as CFArray
            if let radial = CGGradient(colorsSpace: space, colors: haze, locations: [0, 1]) {
                let center = CGPoint(x: cx, y: H * 0.98)
                ctx.drawRadialGradient(radial, startCenter: center, startRadius: 0, endCenter: center, endRadius: W * 0.22, options: [])
            }
        }
        ctx.restoreGState()
    }

    /// Escenario completo "Mesa Radio" dinámica (1 a 4 ventanas con nombres editables + teléfono opcional).
    private func drawRadioPanel(
        in ctx: CGContext,
        width W: CGFloat,
        height H: CGFloat,
        scale: CGFloat,
        config: ConexCameraConfig,
        hasSecondary: Bool,
        hasGuest2: Bool,
        hasGuest3: Bool,
        chat: [ChatOverlayLine],
        clock: String
    ) {
        let bannerOn = config.showTurnoOverlay
        let g = RadioStageLayout.geometry(cameraCount: config.radioCameraCount, showPhone: config.radioShowPhone, bannerOn: bannerOn)
        let camRects = g.cameras.map { cgRect(fromUV: $0, W: W, H: H) }
        let cardR = g.cardCornerY * H

        // 1. Encabezados superiores (sobre extremos izquierdo y derecho).
        if let firstRect = camRects.first {
            let headerBandY = firstRect.maxY
            let headerBandH = max(24 * scale, H - headerBandY)
            let leftTitle = config.radioLeftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let rightTitle = config.radioRightTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let leftCenterX: CGFloat
            let rightCenterX: CGFloat
            if camRects.count >= 2, let lastRect = camRects.last {
                leftCenterX = firstRect.midX
                rightCenterX = lastRect.midX
            } else if g.showPhone {
                leftCenterX = firstRect.minX + firstRect.width * 0.28
                rightCenterX = firstRect.maxX - firstRect.width * 0.22
            } else {
                leftCenterX = firstRect.minX + firstRect.width * 0.24
                rightCenterX = firstRect.maxX - firstRect.width * 0.24
            }
            drawRadioHeader(
                text: leftTitle.isEmpty ? "SENDERO" : leftTitle,
                centerX: leftCenterX,
                bandY: headerBandY,
                bandH: headerBandH,
                kind: .liveDot,
                scale: scale
            )
            drawRadioHeader(
                text: rightTitle.isEmpty ? "RADIO" : rightTitle,
                centerX: rightCenterX,
                bandY: headerBandY,
                bandH: headerBandH,
                kind: .signalBars,
                scale: scale
            )
        }

        // 2. Datos por ventana (1 a 4): nombre editable y si tiene video activo.
        let slots: [(name: String, live: Bool)] = [
            (radioDisplayName(config.hostName, fallback: "ANFITRIÓN"), true),
            (radioDisplayName(config.guest1Name, fallback: "INVITADO 1"), hasSecondary),
            (radioDisplayName(config.guest2Name, fallback: "INVITADO 2"), hasGuest2),
            (radioDisplayName(config.guest3Name, fallback: "INVITADO 3"), hasGuest3),
        ]

        for (index, rect) in camRects.enumerated() where index < slots.count {
            let info = slots[index]
            if !info.live {
                drawRadioCardPlaceholder(in: ctx, rect: rect, radius: cardR, name: info.name, scale: scale)
            }
            // Marco blanco nítido alrededor de cada cámara.
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.55)
            shadow.shadowOffset = NSSize(width: 0, height: -4 * scale)
            shadow.shadowBlurRadius = 14 * scale
            shadow.set()
            let border = NSBezierPath(roundedRect: rect, xRadius: cardR, yRadius: cardR)
            NSColor(calibratedWhite: 0.98, alpha: 0.96).setStroke()
            border.lineWidth = 3.5 * scale
            border.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }

        // 3. Pastillas de nombre editables debajo de cada cámara activa (con ondas rojas en los extremos).
        if let firstRect = camRects.first {
            let compact = camRects.count == 4 && g.showPhone
            let pillH = (bannerOn ? (compact ? 52 : 58) : (compact ? 62 : 70)) * scale
            let pillGap = (bannerOn ? 18 : 28) * scale
            let pillY = firstRect.minY - pillGap - pillH
            for (index, rect) in camRects.enumerated() where index < slots.count {
                let wave: RadioWaveSide
                if camRects.count == 1 {
                    wave = .both
                } else if index == 0 {
                    wave = .left
                } else if index == camRects.count - 1 {
                    wave = .right
                } else {
                    wave = .none
                }
                let maxPillW = min(rect.width * (compact ? 0.92 : 0.84), 460 * scale)
                drawRadioPill(name: slots[index].name, centerX: rect.midX, y: pillY, width: maxPillW, height: pillH, wave: wave, scale: scale)
            }
        }

        // 4. Marco realista de smartphone opcional (en 1–3 cámaras puede mostrar video g3; en 4 cámaras muestra chat/portada).
        if g.showPhone {
            let phoneOuter = cgRect(fromUV: g.phoneOuter, W: W, H: H)
            let phoneScreen = cgRect(fromUV: g.phoneScreen, W: W, H: H)
            let phoneR = g.phoneScreenCornerY * H
            let phoneHasVideo = (camRects.count <= 3) && hasGuest3
            drawRadioPhone(
                in: ctx,
                outer: phoneOuter,
                screen: phoneScreen,
                screenRadius: phoneR,
                hasVideo: phoneHasVideo,
                config: config,
                chat: chat,
                clock: clock,
                scale: scale
            )
        }
    }

    // MARK: - Diseño "Navegando" (escenario grande para navegador / imagen / video + tu cámara al lado)

    private func drawMediaBesideBackground(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig) {
        let g = MediaBesideLayout.geometry(bannerOn: config.showTurnoOverlay, hostOnRight: config.mediaBesideHostRight)
        let host = cgRect(fromUV: g.host, W: W, H: H)
        let stage = cgRect(fromUV: g.stage, W: W, H: H)
        let r = g.cornerY * H

        let space = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        ctx.addRect(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.addPath(CGPath(roundedRect: host, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.addPath(CGPath(roundedRect: stage, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.clip(using: .evenOdd)

        let bgColors = [
            CGColor(red: 0.020, green: 0.042, blue: 0.095, alpha: 1),
            CGColor(red: 0.012, green: 0.022, blue: 0.052, alpha: 1),
        ] as CFArray
        if let grad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])
        }

        // Sutil brillo de estudio detrás de la cámara y del escenario principal.
        let glowColors = [
            CGColor(red: 0.14, green: 0.56, blue: 0.92, alpha: 0.24),
            CGColor(red: 0.14, green: 0.56, blue: 0.92, alpha: 0.0),
        ] as CFArray
        if let radial = CGGradient(colorsSpace: space, colors: glowColors, locations: [0, 1]) {
            let center = CGPoint(x: host.midX, y: host.midY)
            ctx.drawRadialGradient(radial, startCenter: center, startRadius: 0, endCenter: center, endRadius: max(host.width, host.height) * 0.85, options: [])
        }
        ctx.restoreGState()
    }

    private func drawMediaBesideChrome(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig, hasSecondary: Bool) {
        let g = MediaBesideLayout.geometry(bannerOn: config.showTurnoOverlay, hostOnRight: config.mediaBesideHostRight)
        let host = cgRect(fromUV: g.host, W: W, H: H)
        let stage = cgRect(fromUV: g.stage, W: W, H: H)
        let r = g.cornerY * H

        let hasVisibleStageMedia = config.mediaSources.contains { $0.visible && !$0.isFullFrame }

        // Escenario principal (navegador/pantalla en secY o imagen/video superpuesto).
        if !hasSecondary && !hasVisibleStageMedia {
            let space = CGColorSpaceCreateDeviceRGB()
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: stage, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.clip()
            let colors = [
                CGColor(red: 0.045, green: 0.070, blue: 0.125, alpha: 0.94),
                CGColor(red: 0.022, green: 0.036, blue: 0.072, alpha: 0.98),
            ] as CFArray
            if let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: stage.midX, y: stage.maxY), end: CGPoint(x: stage.midX, y: stage.minY), options: [])
            }
            ctx.restoreGState()

            let iconSize = min(stage.width, stage.height) * 0.16
            if let symbol = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: nil)?
                .withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: iconSize, weight: .regular)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(calibratedRed: 0.35, green: 0.86, blue: 0.98, alpha: 0.35)]))
                ) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: stage.midX - s.width * 0.5, y: stage.midY + 12 * scale, width: s.width, height: s.height))
            }
            let title = "NAVEGADOR, IMAGEN O VIDEO"
            let titleFont = TVType.headline(32 * scale)
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.86),
                .kern: 1.4 * scale,
            ]
            let tSize = (title as NSString).size(withAttributes: titleAttrs)
            (title as NSString).draw(at: NSPoint(x: stage.midX - tSize.width * 0.5, y: stage.midY - 38 * scale), withAttributes: titleAttrs)

            let hint = "Elige tu navegador en Al aire › Navegando, o usa + Imagen / + Video"
            let hintFont = NSFont.systemFont(ofSize: 18 * scale, weight: .semibold)
            let hintAttrs: [NSAttributedString.Key: Any] = [
                .font: hintFont,
                .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.86, blue: 0.98, alpha: 0.88),
            ]
            let hSize = (hint as NSString).size(withAttributes: hintAttrs)
            (hint as NSString).draw(at: NSPoint(x: stage.midX - hSize.width * 0.5, y: stage.midY - 72 * scale), withAttributes: hintAttrs)
        }

        // Borde sutil del escenario principal.
        let stageBorder = NSBezierPath(roundedRect: stage, xRadius: r, yRadius: r)
        NSColor(calibratedWhite: 0.94, alpha: 0.28).setStroke()
        stageBorder.lineWidth = 2.2 * scale
        stageBorder.stroke()

        // Marco pro de tu cámara al lado + pastilla opcional con tu nombre.
        let cyan = NSColor(calibratedRed: 0.28, green: 0.88, blue: 0.98, alpha: 0.95)
        let hostName = radioDisplayName(config.hostName, fallback: "")
        drawCardFrame(
            in: host,
            scale: scale,
            borderColor: cyan,
            label: hostName.isEmpty ? "EN VIVO" : hostName,
            isHost: true,
            showGuestPlaceholder: false,
            guestHint: ""
        )
    }

    private enum RadioHeaderBadge { case liveDot, signalBars }
    private enum RadioWaveSide { case none, left, right, both }

    private func radioDisplayName(_ raw: String, fallback: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "(Anfitrión)", with: "")
            .replacingOccurrences(of: "(Host)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned.isEmpty ? fallback : cleaned).uppercased()
    }

    private func drawRadioHeader(text: String, centerX: CGFloat, bandY: CGFloat, bandH: CGFloat, kind: RadioHeaderBadge, scale: CGFloat) {
        let title = text.uppercased()
        let font = NSFont.systemFont(ofSize: min(26 * scale, bandH * 0.44), weight: .black)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .kern: 1.4 * scale,
        ]
        let textSize = (title as NSString).size(withAttributes: attrs)
        let iconW: CGFloat = 20 * scale
        let gap: CGFloat = 9 * scale
        let totalW = textSize.width + gap + iconW
        let startX = centerX - totalW * 0.5
        let textY = TVType.capCenteredY(font: font, barMinY: bandY, barHeight: bandH)
        (title as NSString).draw(at: NSPoint(x: startX, y: textY), withAttributes: attrs)

        let iconCenterY = bandY + bandH * 0.5
        let iconX = startX + textSize.width + gap
        let red = NSColor(calibratedRed: 0.94, green: 0.16, blue: 0.20, alpha: 1)
        switch kind {
        case .liveDot:
            let outerR = 8.5 * scale
            let innerR = 4.2 * scale
            red.withAlphaComponent(0.32).setFill()
            NSBezierPath(ovalIn: NSRect(x: iconX + iconW * 0.5 - outerR, y: iconCenterY - outerR, width: outerR * 2, height: outerR * 2)).fill()
            red.setFill()
            NSBezierPath(ovalIn: NSRect(x: iconX + iconW * 0.5 - innerR, y: iconCenterY - innerR, width: innerR * 2, height: innerR * 2)).fill()
            NSColor.white.withAlphaComponent(0.85).setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: iconX + iconW * 0.5 - 6.5 * scale, y: iconCenterY - 6.5 * scale, width: 13 * scale, height: 13 * scale))
            ring.lineWidth = 1.4 * scale
            ring.stroke()
        case .signalBars:
            drawWaveBars(
                in: NSRect(x: iconX, y: iconCenterY - 9 * scale, width: 18 * scale, height: 18 * scale),
                color: red,
                heights: [0.45, 0.95, 0.65],
                scale: scale
            )
        }
    }

    private func drawRadioCardPlaceholder(in ctx: CGContext, rect: NSRect, radius: CGFloat, name: String, scale: CGFloat) {
        let space = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        let colors = [
            CGColor(red: 0.055, green: 0.075, blue: 0.115, alpha: 0.96),
            CGColor(red: 0.025, green: 0.032, blue: 0.050, alpha: 0.98),
        ] as CFArray
        if let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
        }
        ctx.restoreGState()

        let iconSide = min(rect.width * 0.34, 120 * scale)
        if let symbol = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: iconSide, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(calibratedWhite: 1, alpha: 0.20)]))
            ) {
            let s = symbol.size
            symbol.draw(in: NSRect(x: rect.midX - s.width * 0.5, y: rect.midY - s.height * 0.1, width: s.width, height: s.height))
        }
        let titleFont = TVType.headline(28 * scale)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: titleFont,
            .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.82),
            .kern: 1.2 * scale,
        ]
        let tSize = (name as NSString).size(withAttributes: titleAttrs)
        let tY = rect.midY - 46 * scale
        (name as NSString).draw(at: NSPoint(x: rect.midX - min(tSize.width, rect.width - 28 * scale) * 0.5, y: tY), withAttributes: titleAttrs)

        let note = "SE SUMA EN UN MOMENTO"
        let noteFont = NSFont.systemFont(ofSize: 13 * scale, weight: .bold)
        let noteAttrs: [NSAttributedString.Key: Any] = [
            .font: noteFont,
            .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.88, blue: 0.45, alpha: 0.85),
            .kern: 1.4 * scale,
        ]
        let nSize = (note as NSString).size(withAttributes: noteAttrs)
        (note as NSString).draw(at: NSPoint(x: rect.midX - nSize.width * 0.5, y: tY - 26 * scale), withAttributes: noteAttrs)
    }

    private func drawRadioPill(name: String, centerX: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, wave: RadioWaveSide, scale: CGFloat) {
        let rect = NSRect(x: centerX - width * 0.5, y: y, width: width, height: height)
        let r = height * 0.5
        let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)

        // Sombra suave para despegar la pastilla del césped.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.65)
        shadow.shadowOffset = NSSize(width: 0, height: -4 * scale)
        shadow.shadowBlurRadius = 12 * scale
        shadow.set()
        NSColor(calibratedRed: 0.025, green: 0.032, blue: 0.045, alpha: 0.92).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Borde blanco nítido.
        NSColor(calibratedWhite: 0.98, alpha: 0.96).setStroke()
        path.lineWidth = 2.8 * scale
        path.stroke()

        // Detalle deportivo característico: finos arcos exteriores en las curvas opuestas de la pastilla.
        let arcOffset = 5.5 * scale
        let arcR = r + arcOffset
        NSColor(calibratedWhite: 1.0, alpha: 0.72).setStroke()
        let topLeftArc = NSBezierPath()
        topLeftArc.appendArc(withCenter: NSPoint(x: rect.minX + r, y: rect.midY), radius: arcR, startAngle: 102, endAngle: 165, clockwise: false)
        topLeftArc.lineWidth = 1.8 * scale
        topLeftArc.lineCapStyle = .round
        topLeftArc.stroke()

        let botRightArc = NSBezierPath()
        botRightArc.appendArc(withCenter: NSPoint(x: rect.maxX - r, y: rect.midY), radius: arcR, startAngle: 282, endAngle: 345, clockwise: false)
        botRightArc.lineWidth = 1.8 * scale
        botRightArc.lineCapStyle = .round
        botRightArc.stroke()

        // Barras rojas de onda de audio dentro de la pastilla.
        let waveColor = NSColor(calibratedRed: 0.95, green: 0.22, blue: 0.24, alpha: 0.95)
        let waveW = 24 * scale
        let waveH = height * 0.42
        let waveY = rect.midY - waveH * 0.5
        switch wave {
        case .left:
            drawWaveBars(in: NSRect(x: rect.minX + 18 * scale, y: waveY, width: waveW, height: waveH), color: waveColor, heights: [0.35, 0.88, 0.58, 0.30], scale: scale)
        case .right:
            drawWaveBars(in: NSRect(x: rect.maxX - 18 * scale - waveW, y: waveY, width: waveW, height: waveH), color: waveColor, heights: [0.30, 0.58, 0.88, 0.35], scale: scale)
        case .both:
            drawWaveBars(in: NSRect(x: rect.minX + 18 * scale, y: waveY, width: waveW, height: waveH), color: waveColor, heights: [0.35, 0.88, 0.58, 0.30], scale: scale)
            drawWaveBars(in: NSRect(x: rect.maxX - 18 * scale - waveW, y: waveY, width: waveW, height: waveH), color: waveColor, heights: [0.30, 0.58, 0.88, 0.35], scale: scale)
        case .none:
            break
        }

        // Texto del nombre en mayúsculas, negrita e inclinada (autoajustado para que siempre quepa).
        let sidePad: CGFloat = wave == .none ? 22 * scale : 48 * scale
        let availW = max(60 * scale, rect.width - sidePad * 2)
        var fontSize = height * 0.54
        var font = TVType.headline(fontSize)
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .kern: 1.6 * scale,
            .obliqueness: 0.16,
        ]
        var measured = (name as NSString).size(withAttributes: attrs)
        while measured.width > availW && fontSize > 16 * scale {
            fontSize -= 1.5 * scale
            font = TVType.headline(fontSize)
            attrs[.font] = font
            measured = (name as NSString).size(withAttributes: attrs)
        }
        let textX = rect.midX - measured.width * 0.5
        let textY = TVType.capCenteredY(font: font, barMinY: rect.minY, barHeight: rect.height)
        (name as NSString).draw(at: NSPoint(x: textX, y: textY), withAttributes: attrs)
    }

    private func drawWaveBars(in rect: NSRect, color: NSColor, heights: [CGFloat], scale: CGFloat) {
        guard !heights.isEmpty else { return }
        let count = CGFloat(heights.count)
        let gap = 3.2 * scale
        let barW = max(2 * scale, (rect.width - gap * (count - 1)) / count)
        color.setFill()
        for (i, hFrac) in heights.enumerated() {
            let bh = max(barW, rect.height * hFrac)
            let bx = rect.minX + CGFloat(i) * (barW + gap)
            let by = rect.midY - bh * 0.5
            fillRound(NSRect(x: bx, y: by, width: barW, height: bh), radius: barW * 0.5, color: color)
        }
    }

    /// Marco de smartphone realista (bisel metálico, botones laterales, barra de estado, Dynamic Island y barra inferior).
    /// Si no hay video asignado en el asiento 3, muestra el chat en vivo o la portada del programa dentro de la pantalla.
    private func drawRadioPhone(
        in ctx: CGContext,
        outer: NSRect,
        screen: NSRect,
        screenRadius: CGFloat,
        hasVideo: Bool,
        config: ConexCameraConfig,
        chat: [ChatOverlayLine],
        clock: String,
        scale: CGFloat
    ) {
        let outerRadius = screenRadius + 14 * scale
        let space = CGColorSpaceCreateDeviceRGB()

        // Botones laterales metálicos del teléfono.
        let btnColor = NSColor(calibratedRed: 0.28, green: 0.30, blue: 0.34, alpha: 0.95)
        let btnW = 3.5 * scale
        // Volumen arriba / abajo a la izquierda
        fillRound(NSRect(x: outer.minX - btnW + 0.5 * scale, y: outer.maxY - outer.height * 0.24, width: btnW, height: 34 * scale), radius: 1.5 * scale, color: btnColor)
        fillRound(NSRect(x: outer.minX - btnW + 0.5 * scale, y: outer.maxY - outer.height * 0.35, width: btnW, height: 64 * scale), radius: 1.5 * scale, color: btnColor)
        fillRound(NSRect(x: outer.minX - btnW + 0.5 * scale, y: outer.maxY - outer.height * 0.44, width: btnW, height: 64 * scale), radius: 1.5 * scale, color: btnColor)
        // Botón lateral a la derecha
        fillRound(NSRect(x: outer.maxX - 0.5 * scale, y: outer.maxY - outer.height * 0.36, width: btnW, height: 86 * scale), radius: 1.5 * scale, color: btnColor)

        // Si no hay video en el teléfono, dibujamos contenido dentro de la pantalla primero.
        if !hasVideo {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: screen, cornerWidth: screenRadius, cornerHeight: screenRadius, transform: nil))
            ctx.clip()
            let screenBg = [
                CGColor(red: 0.035, green: 0.065, blue: 0.145, alpha: 1),
                CGColor(red: 0.015, green: 0.025, blue: 0.060, alpha: 1),
            ] as CFArray
            if let grad = CGGradient(colorsSpace: space, colors: screenBg, locations: [0, 1]) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: screen.midX, y: screen.maxY), end: CGPoint(x: screen.midX, y: screen.minY), options: [])
            }
            if config.chatStyle.showOnProgram {
                drawRadioPhoneChat(in: screen, lines: chat, config: config, scale: scale)
            } else {
                drawRadioPhoneStandby(in: ctx, screen: screen, config: config, scale: scale)
            }
            ctx.restoreGState()
        }

        // Barra de estado superior y Dynamic Island (encima de la pantalla).
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: screen, cornerWidth: screenRadius, cornerHeight: screenRadius, transform: nil))
        ctx.clip()

        let topShade = [
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.62),
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.0),
        ] as CFArray
        if let shadeGrad = CGGradient(colorsSpace: space, colors: topShade, locations: [0, 1]) {
            ctx.drawLinearGradient(shadeGrad, start: CGPoint(x: screen.midX, y: screen.maxY), end: CGPoint(x: screen.midX, y: screen.maxY - 56 * scale), options: [])
        }

        // Dynamic Island / muesca superior.
        let islandW = min(screen.width * 0.28, 138 * scale)
        let islandH = 26 * scale
        let island = NSRect(x: screen.midX - islandW * 0.5, y: screen.maxY - 12 * scale - islandH, width: islandW, height: islandH)
        fillRound(island, radius: islandH * 0.5, color: NSColor(calibratedWhite: 0.02, alpha: 0.98))
        let lensR = 5 * scale
        NSColor(calibratedRed: 0.10, green: 0.15, blue: 0.25, alpha: 0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: island.maxX - 22 * scale, y: island.midY - lensR, width: lensR * 2, height: lensR * 2)).fill()

        // Hora / indicador izquierdo en la barra de estado.
        let statusY = island.midY
        let statusText = clock.count >= 5 ? String(clock.prefix(5)) : "LIVE"
        let statusFont = NSFont.monospacedDigitSystemFont(ofSize: 15 * scale, weight: .bold)
        let statusAttrs: [NSAttributedString.Key: Any] = [.font: statusFont, .foregroundColor: NSColor.white]
        let statusSize = (statusText as NSString).size(withAttributes: statusAttrs)
        (statusText as NSString).draw(at: NSPoint(x: screen.minX + 26 * scale, y: statusY - statusSize.height * 0.5), withAttributes: statusAttrs)

        // Iconos de señal y batería a la derecha de la barra de estado.
        let batW = 24 * scale
        let batH = 12 * scale
        let batRect = NSRect(x: screen.maxX - 26 * scale - batW, y: statusY - batH * 0.5, width: batW, height: batH)
        let batPath = NSBezierPath(roundedRect: batRect, xRadius: 3 * scale, yRadius: 3 * scale)
        NSColor.white.withAlphaComponent(0.9).setStroke()
        batPath.lineWidth = 1.4 * scale
        batPath.stroke()
        fillRound(batRect.insetBy(dx: 2.5 * scale, dy: 2.5 * scale), radius: 1.5 * scale, color: NSColor.white.withAlphaComponent(0.92))
        fillRound(NSRect(x: batRect.maxX + 1.5 * scale, y: batRect.midY - 2.5 * scale, width: 2.2 * scale, height: 5 * scale), radius: 1 * scale, color: NSColor.white.withAlphaComponent(0.8))
        drawWaveBars(
            in: NSRect(x: batRect.minX - 28 * scale, y: statusY - 6 * scale, width: 18 * scale, height: 12 * scale),
            color: NSColor.white.withAlphaComponent(0.9),
            heights: [0.35, 0.58, 0.78, 1.0],
            scale: scale
        )

        // Barra inferior Home Indicator.
        let homeW = min(screen.width * 0.34, 160 * scale)
        let homeH = 5 * scale
        fillRound(
            NSRect(x: screen.midX - homeW * 0.5, y: screen.minY + 11 * scale, width: homeW, height: homeH),
            radius: homeH * 0.5,
            color: NSColor.white.withAlphaComponent(0.68)
        )
        ctx.restoreGState()

        // Bisel metálico exterior (anillo entre outer y screen usando evenOdd para no tapar el video).
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: outer, cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil))
        ctx.addPath(CGPath(roundedRect: screen, cornerWidth: screenRadius, cornerHeight: screenRadius, transform: nil))
        ctx.clip(using: .evenOdd)
        let bezelColors = [
            CGColor(red: 0.24, green: 0.25, blue: 0.28, alpha: 1),
            CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1),
            CGColor(red: 0.18, green: 0.19, blue: 0.22, alpha: 1),
        ] as CFArray
        if let bezelGrad = CGGradient(colorsSpace: space, colors: bezelColors, locations: [0, 0.5, 1]) {
            ctx.drawLinearGradient(bezelGrad, start: CGPoint(x: outer.minX, y: outer.maxY), end: CGPoint(x: outer.maxX, y: outer.minY), options: [])
        }
        ctx.restoreGState()

        // Brillo metálico del borde exterior e interior del marco del smartphone.
        let outerPath = NSBezierPath(roundedRect: outer, xRadius: outerRadius, yRadius: outerRadius)
        NSColor(calibratedWhite: 0.78, alpha: 0.55).setStroke()
        outerPath.lineWidth = 2.4 * scale
        outerPath.stroke()

        let innerRim = NSBezierPath(roundedRect: outer.insetBy(dx: 3 * scale, dy: 3 * scale), xRadius: outerRadius - 3 * scale, yRadius: outerRadius - 3 * scale)
        NSColor(calibratedWhite: 0.04, alpha: 0.95).setStroke()
        innerRim.lineWidth = 4 * scale
        innerRim.stroke()

        let screenRim = NSBezierPath(roundedRect: screen, xRadius: screenRadius, yRadius: screenRadius)
        NSColor(calibratedWhite: 1.0, alpha: 0.18).setStroke()
        screenRim.lineWidth = 1.4 * scale
        screenRim.stroke()
    }

    /// Chat en vivo estilizado dentro de la pantalla del teléfono cuando no hay fuente de pantalla conectada.
    private func drawRadioPhoneChat(in screen: NSRect, lines: [ChatOverlayLine], config: ConexCameraConfig, scale: CGFloat) {
        let headerH = 54 * scale
        let headerY = screen.maxY - 52 * scale - headerH
        let headerRect = NSRect(x: screen.minX + 16 * scale, y: headerY, width: screen.width - 32 * scale, height: headerH)
        fillRound(headerRect, radius: 14 * scale, color: NSColor(calibratedWhite: 1, alpha: 0.07))

        // Logo YouTube + título "CHAT EN VIVO" o espectadores.
        let playBox = NSRect(x: headerRect.minX + 14 * scale, y: headerRect.midY - 12 * scale, width: 34 * scale, height: 24 * scale)
        fillRound(playBox, radius: 7 * scale, color: NSColor(calibratedRed: 0.95, green: 0.10, blue: 0.14, alpha: 1))
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: playBox.midX - 4 * scale, y: playBox.midY - 6 * scale))
        tri.line(to: NSPoint(x: playBox.midX - 4 * scale, y: playBox.midY + 6 * scale))
        tri.line(to: NSPoint(x: playBox.midX + 7 * scale, y: playBox.midY))
        tri.close()
        NSColor.white.setFill()
        tri.fill()

        let titleText: String
        if let viewers = config.liveViewers {
            titleText = "CHAT · \(StageNumbers.format(viewers)) VIENDO"
        } else {
            titleText = "CHAT EN VIVO"
        }
        let hFont = TVType.headline(24 * scale)
        (titleText as NSString).draw(
            at: NSPoint(x: playBox.maxX + 12 * scale, y: TVType.capCenteredY(font: hFont, barMinY: headerRect.minY, barHeight: headerRect.height)),
            withAttributes: [.font: hFont, .foregroundColor: NSColor.white, .kern: 1 * scale]
        )

        let bodyRect = NSRect(
            x: screen.minX + 10 * scale,
            y: screen.minY + 26 * scale,
            width: screen.width - 20 * scale,
            height: max(80 * scale, headerY - screen.minY - 38 * scale)
        )
        let kept = Array(lines.filter { YouTubeChatFilter.accepts($0, style: config.chatStyle) }.suffix(10))
        guard !kept.isEmpty else {
            drawChatInvite(in: bodyRect, color: NSColor(calibratedRed: 0.25, green: 0.92, blue: 1.0, alpha: 1), scale: scale)
            return
        }

        let fontScale = CGFloat(max(0.85, min(1.3, config.chatStyle.fontScale)))
        let size = 19 * scale * fontScale
        let avatar = 32 * scale * fontScale
        let pad = 12 * scale
        let textX = bodyRect.minX + pad + avatar + 10 * scale
        let textW = max(40 * scale, bodyRect.maxX - pad - textX)
        let lineHeight = ceil(size * 1.28)
        var y = bodyRect.minY + pad
        for line in kept.reversed() {
            let superCard = line.role == .superChat || !line.superAmount.isEmpty
            let text = stageAttributed(line, size: size, superCard: superCard, showRoles: config.chatStyle.showRoles)
            let measured = text.boundingRect(with: NSSize(width: textW, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading])
            let textH = min(ceil(measured.height) + 4 * scale, lineHeight * 3 + 4 * scale)
            let rowH = max(avatar, textH)
            if y + rowH > bodyRect.maxY - 6 * scale { break }
            let cardBg = superCard
                ? NSColor(calibratedRed: 0.82, green: 0.12, blue: 0.18, alpha: 0.92)
                : NSColor(calibratedWhite: 1, alpha: 0.06)
            fillRound(NSRect(x: bodyRect.minX + 4 * scale, y: y - 6 * scale, width: bodyRect.width - 8 * scale, height: rowH + 12 * scale), radius: 12 * scale, color: cardBg)
            let avatarRect = NSRect(x: bodyRect.minX + pad, y: y + rowH - avatar, width: avatar, height: avatar)
            avatarColor(line.author).setFill()
            NSBezierPath(ovalIn: avatarRect).fill()
            let initial = line.author.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "?"
            let initialAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: avatar * 0.46, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let iSize = (initial as NSString).size(withAttributes: initialAttrs)
            (initial as NSString).draw(at: NSPoint(x: avatarRect.midX - iSize.width * 0.5, y: avatarRect.midY - iSize.height * 0.5), withAttributes: initialAttrs)
            text.draw(
                with: NSRect(x: textX, y: y + rowH - textH, width: textW, height: textH),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
            )
            y += rowH + 18 * scale
        }
    }

    /// Portada limpia dentro del teléfono cuando no hay pantalla compartida ni chat activo.
    private func drawRadioPhoneStandby(in ctx: CGContext, screen: NSRect, config: ConexCameraConfig, scale: CGFloat) {
        // Resplandor central azul de estadio.
        let space = CGColorSpaceCreateDeviceRGB()
        let glow = [
            CGColor(red: 0.08, green: 0.30, blue: 0.78, alpha: 0.38),
            CGColor(red: 0.04, green: 0.12, blue: 0.36, alpha: 0.0),
        ] as CFArray
        if let radial = CGGradient(colorsSpace: space, colors: glow, locations: [0, 1]) {
            let center = CGPoint(x: screen.midX, y: screen.midY + 40 * scale)
            ctx.drawRadialGradient(radial, startCenter: center, startRadius: 0, endCenter: center, endRadius: screen.width * 0.75, options: [])
        }

        let logoH = min(screen.width * 0.42, 200 * scale)
        let aspect = max(0.3, StationLogo.aspectRatio(path: config.logoPath))
        let logoW = logoH * aspect
        let logoRect = NSRect(x: screen.midX - logoW * 0.5, y: screen.midY + 34 * scale, width: logoW, height: logoH)
        StationLogo.draw(in: ctx, rect: logoRect, path: config.logoPath)

        let rawHeading = config.turnoHeadline.trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = (rawHeading.isEmpty ? config.stageTitle.replacingOccurrences(of: "\n", with: " ") : rawHeading).uppercased()
        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .center
        pStyle.lineBreakMode = .byWordWrapping
        let hFont = TVType.headline(34 * scale)
        let hAttrs: [NSAttributedString.Key: Any] = [
            .font: hFont,
            .foregroundColor: NSColor.white,
            .paragraphStyle: pStyle,
            .kern: 1 * scale,
        ]
        let textW = screen.width - 56 * scale
        let measured = (heading as NSString).boundingRect(
            with: NSSize(width: textW, height: 150 * scale),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: hAttrs
        )
        let textH = min(ceil(measured.height) + 4 * scale, 140 * scale)
        let textTop = logoRect.minY - 26 * scale
        let textBox = NSRect(x: screen.minX + 28 * scale, y: textTop - textH, width: textW, height: textH)
        (heading as NSString).draw(with: textBox, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: hAttrs, context: nil)

        let trail = NSRect(x: screen.midX - 96 * scale, y: textBox.minY - 26 * scale, width: 192 * scale, height: 8 * scale)
        drawTrail(trail, scale: scale)

        let hint = "ELIGE PANTALLA O VENTANA EN FUENTES"
        let hintFont = NSFont.systemFont(ofSize: 13 * scale, weight: .bold)
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: hintFont,
            .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.55),
            .paragraphStyle: pStyle,
            .kern: 1.2 * scale,
        ]
        (hint as NSString).draw(
            in: NSRect(x: screen.minX + 20 * scale, y: screen.minY + 42 * scale, width: screen.width - 40 * scale, height: 34 * scale),
            withAttributes: hintAttrs
        )
    }

    /// Portada "Comenzamos en breve" con estilo propio: estadio de noche con haces de luz, el logo grande,
    /// el título en letras de estadio con relieve azul, la franja del sendero y la frase en una barra roja inclinada.
    private func drawIntro(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, config: ConexCameraConfig, clock: String) {
        drawStadium(in: ctx, width: W, height: H, scale: scale, hole: nil)
        drawLightBeams(in: ctx, width: W, height: H, scale: scale)

        let bannerTop = config.showTurnoOverlay ? 168 * scale : 0
        let countdown = config.introCountdownTo
        let floor = countdown != nil
            ? IntroLayout.countdownTop(bannerOn: config.showTurnoOverlay) * scale + 34 * scale
            : bannerTop + (config.showTurnoOverlay ? 26 * scale : 96 * scale)
        let ceiling = H - 46 * scale
        let room = ceiling - floor

        // Medidas primero, para centrar todo el bloque en el alto que queda.
        let logoH = min(240 * scale, room * 0.34)
        let title = (config.introTitle.trimmingCharacters(in: .whitespaces).isEmpty ? "COMENZAMOS EN BREVE" : config.introTitle).uppercased()
        let kern = 2 * scale
        var size = 150 * scale
        var font = TVType.headline(size)
        while (title as NSString).size(withAttributes: [.font: font, .kern: kern]).width > W * 0.84 && size > 40 * scale {
            size -= 2 * scale
            font = TVType.headline(size)
        }
        let depth = max(4 * scale, size * 0.055)
        let subtitleH = config.introSubtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : TVType.headline(40 * scale).capHeight + 34 * scale + 30 * scale
        let block = logoH + 34 * scale + font.capHeight + depth + 26 * scale + 12 * scale + subtitleH
        let top = min(ceiling, floor + (room + block) / 2)

        // Logo grande arriba al centro.
        let aspect = max(0.3, StationLogo.aspectRatio(path: config.logoPath))
        let logoRect = NSRect(x: (W - logoH * aspect) / 2, y: top - logoH, width: logoH * aspect, height: logoH)
        StationLogo.draw(in: ctx, rect: logoRect, path: config.logoPath)
        let titleW = (title as NSString).size(withAttributes: [.font: font, .kern: kern]).width
        let titleBaseline = logoRect.minY - 34 * scale - font.capHeight
        drawExtruded(title, font: font, at: NSPoint(x: (W - titleW) / 2 - depth / 2, y: titleBaseline + font.descender), depth: depth, kern: kern, scale: scale)

        // Franja del sendero bajo el título.
        let trailH = 12 * scale
        let trail = NSRect(x: (W - titleW) / 2, y: titleBaseline - depth - 26 * scale - trailH, width: titleW, height: trailH)
        drawTrail(trail, scale: scale)

        // La frase en una barra roja inclinada.
        let subtitle = config.introSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subtitle.isEmpty {
            var subSize = 40 * scale
            var subFont = TVType.headline(subSize)
            while (subtitle as NSString).size(withAttributes: [.font: subFont, .kern: 1 * scale]).width > W * 0.7 && subSize > 18 * scale {
                subSize -= 1 * scale
                subFont = TVType.headline(subSize)
            }
            let textW = (subtitle as NSString).size(withAttributes: [.font: subFont, .kern: 1 * scale]).width
            let barH = subFont.capHeight + 34 * scale
            let skew = 20 * scale
            let bar = NSRect(x: (W - textW) / 2 - 40 * scale, y: trail.minY - 30 * scale - barH, width: textW + 80 * scale, height: barH)
            NSColor(calibratedRed: 0.86, green: 0.10, blue: 0.16, alpha: 1).setFill()
            slantPath(bar, skew: skew).fill()
            (subtitle as NSString).draw(
                at: NSPoint(x: bar.midX - textW / 2, y: TVType.capCenteredY(font: subFont, barMinY: bar.minY, barHeight: bar.height)),
                withAttributes: [.font: subFont, .foregroundColor: NSColor.white, .kern: 1 * scale, .obliqueness: 0.14]
            )
        }

        // Cuenta regresiva al directo programado, en una barra blanca inclinada.
        if let countdown {
            let pillY = IntroLayout.countdownBottom(bannerOn: config.showTurnoOverlay) * scale
            let pillH = IntroLayout.countdownHeight * scale
            let label = "EMPEZAMOS EN"
            let time = IntroCountdown.text(until: countdown, now: Date())
            let labelFont = TVType.headline(32 * scale)
            let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 54 * scale, weight: .heavy)
            let blue = NSColor(calibratedRed: 0.04, green: 0.13, blue: 0.40, alpha: 1)
            let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: blue, .kern: 2 * scale]
            let timeAttrs: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: NSColor(calibratedRed: 0.86, green: 0.10, blue: 0.16, alpha: 1)]
            let soon = "¡EN INSTANTES!"
            let labelW = time == nil ? 0 : (label as NSString).size(withAttributes: labelAttrs).width
            let timeText = time ?? soon
            let timeW = time == nil
                ? (soon as NSString).size(withAttributes: [.font: TVType.headline(48 * scale), .kern: 2 * scale]).width
                : (timeText as NSString).size(withAttributes: timeAttrs).width
            let gap = time == nil ? 0 : 22 * scale
            let contentW = labelW + gap + timeW
            let bar = NSRect(x: (W - contentW) / 2 - 46 * scale, y: pillY, width: contentW + 92 * scale, height: pillH)
            NSGraphicsContext.saveGraphicsState()
            let shade = NSShadow()
            shade.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.45)
            shade.shadowOffset = NSSize(width: 0, height: -4 * scale)
            shade.shadowBlurRadius = 10 * scale
            shade.set()
            NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
            slantPath(bar, skew: 22 * scale).fill()
            NSGraphicsContext.restoreGraphicsState()
            var x = bar.midX - contentW / 2
            if let time {
                (label as NSString).draw(at: NSPoint(x: x, y: TVType.capCenteredY(font: labelFont, barMinY: bar.minY, barHeight: bar.height)), withAttributes: labelAttrs)
                x += labelW + gap
                let timeY = bar.minY + (bar.height - timeFont.capHeight) / 2 + timeFont.descender
                (time as NSString).draw(at: NSPoint(x: x, y: timeY), withAttributes: timeAttrs)
            } else {
                let font = TVType.headline(48 * scale)
                (soon as NSString).draw(at: NSPoint(x: x, y: TVType.capCenteredY(font: font, barMinY: bar.minY, barHeight: bar.height)), withAttributes: [
                    .font: font, .foregroundColor: NSColor(calibratedRed: 0.86, green: 0.10, blue: 0.16, alpha: 1), .kern: 2 * scale,
                ])
            }
        }

        // Sin cintillo ni cuenta regresiva, el reloj va abajo al centro (en la franja que se redibuja cada segundo).
        if !config.showTurnoOverlay && countdown == nil && !clock.isEmpty {
            let clockFont = NSFont.monospacedDigitSystemFont(ofSize: 30 * scale, weight: .bold)
            let text = "🕒 " + clock
            let attrs: [NSAttributedString.Key: Any] = [.font: clockFont, .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.92)]
            let w = (text as NSString).size(withAttributes: attrs).width
            (text as NSString).draw(at: NSPoint(x: (W - w) / 2, y: 12 * scale), withAttributes: attrs)
        }
    }

    /// Dos haces de luz que bajan cruzados desde los focos del estadio.
    private func drawLightBeams(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat) {
        let space = CGColorSpaceCreateDeviceRGB()
        let colors = [CGColor(red: 0.85, green: 0.92, blue: 1, alpha: 0.16), CGColor(red: 0.85, green: 0.92, blue: 1, alpha: 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) else { return }
        for (fromX, toX) in [(W * 0.11, W * 0.62), (W * 0.89, W * 0.38)] {
            let from = CGPoint(x: fromX, y: H * 0.92)
            let spread = W * 0.16
            ctx.saveGState()
            ctx.move(to: CGPoint(x: from.x - 18 * scale, y: from.y))
            ctx.addLine(to: CGPoint(x: from.x + 18 * scale, y: from.y))
            ctx.addLine(to: CGPoint(x: toX + spread, y: 0))
            ctx.addLine(to: CGPoint(x: toX - spread, y: 0))
            ctx.closePath()
            ctx.clip()
            ctx.drawLinearGradient(gradient, start: from, end: CGPoint(x: toX, y: 0), options: [])
            ctx.restoreGState()
        }
    }

    /// Letras blancas con relieve azul de la U (capas corridas hacia abajo a la derecha).
    private func drawExtruded(_ text: String, font: NSFont, at point: NSPoint, depth: CGFloat, kern: CGFloat, scale: CGFloat) {
        let blue = NSColor(calibratedRed: 0.04, green: 0.13, blue: 0.40, alpha: 1)
        let steps = max(1, Int(depth / max(1, scale)))
        for step in stride(from: steps, through: 1, by: -1) {
            let offset = CGFloat(step) * depth / CGFloat(steps)
            (text as NSString).draw(at: NSPoint(x: point.x + offset, y: point.y - offset), withAttributes: [
                .font: font, .foregroundColor: blue, .kern: kern,
            ])
        }
        (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: NSColor.white, .kern: kern])
    }

    /// La franja del sendero: roja, con líneas blancas al medio.
    private func drawTrail(_ trail: NSRect, scale: CGFloat) {
        fillRound(trail, radius: trail.height / 2, color: NSColor(calibratedRed: 0.86, green: 0.10, blue: 0.16, alpha: 1))
        NSColor(calibratedWhite: 1, alpha: 0.9).setFill()
        let dash = 26 * scale
        var dx = trail.minX + trail.height
        while dx + dash < trail.maxX - trail.height {
            NSRect(x: dx, y: trail.midY - 1.5 * scale, width: dash, height: 3 * scale).fill()
            dx += dash * 1.8
        }
    }

    /// Estadio de noche detrás de todo, menos donde sale la cámara: cielo oscuro, focos, galería y cancha con franjas.
    private func drawStadium(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, hole: NSRect?) {
        drawStadium(in: ctx, width: W, height: H, scale: scale, holes: hole.map { [$0] } ?? [])
    }

    /// `holes`: donde sale video (tu cámara, los invitados): ahí no se pinta el estadio.
    private func drawStadium(in ctx: CGContext, width W: CGFloat, height H: CGFloat, scale: CGFloat, holes: [NSRect]) {
        let space = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        ctx.addRect(CGRect(x: 0, y: 0, width: W, height: H))
        if !holes.isEmpty {
            for hole in holes { ctx.addRect(hole) }
            ctx.clip(using: .evenOdd)
        }

        let sky = [CGColor(red: 0.012, green: 0.025, blue: 0.06, alpha: 1), CGColor(red: 0.035, green: 0.075, blue: 0.12, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: sky, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: H * 0.40), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        // Focos: un halo grande y una fila de luces.
        for cx in [W * 0.11, W * 0.89] {
            let glow = [CGColor(red: 0.78, green: 0.88, blue: 1, alpha: 0.20), CGColor(red: 0.78, green: 0.88, blue: 1, alpha: 0)] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: glow, locations: [0, 1]) {
                let center = CGPoint(x: cx, y: H * 0.91)
                ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: W * 0.30, options: [])
            }
            // Torre de luces: una carcasa oscura con dos filas de focos encendidos.
            let housing = CGRect(x: cx - 74 * scale, y: H * 0.885, width: 148 * scale, height: 56 * scale)
            ctx.setFillColor(CGColor(red: 0.09, green: 0.10, blue: 0.13, alpha: 1))
            ctx.addPath(CGPath(roundedRect: housing, cornerWidth: 8 * scale, cornerHeight: 8 * scale, transform: nil))
            ctx.fillPath()
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 14 * scale, color: CGColor(red: 0.85, green: 0.92, blue: 1, alpha: 0.95))
            ctx.setFillColor(CGColor(red: 0.97, green: 0.99, blue: 1, alpha: 1))
            for row in 0..<2 {
                for i in 0..<5 {
                    let lamp = CGRect(
                        x: housing.minX + 9 * scale + CGFloat(i) * 27 * scale,
                        y: housing.minY + 7 * scale + CGFloat(row) * 23 * scale,
                        width: 22 * scale,
                        height: 18 * scale
                    )
                    ctx.addPath(CGPath(roundedRect: lamp, cornerWidth: 3 * scale, cornerHeight: 3 * scale, transform: nil))
                    ctx.fillPath()
                }
            }
            ctx.restoreGState()
        }

        // Galería: banda oscura con lucecitas del público (siempre las mismas).
        let standsBottom = H * 0.27
        let standsTop = H * 0.42
        ctx.setFillColor(CGColor(red: 0.018, green: 0.035, blue: 0.055, alpha: 0.92))
        ctx.fill(CGRect(x: 0, y: standsBottom, width: W, height: standsTop - standsBottom))
        var seed: UInt64 = 0x5EED
        for _ in 0..<260 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let fx = CGFloat((seed >> 33) % 10_000) / 10_000
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let fy = CGFloat((seed >> 33) % 10_000) / 10_000
            let alpha = 0.10 + 0.25 * fy
            ctx.setFillColor(CGColor(red: 0.85, green: 0.9, blue: 1, alpha: alpha))
            ctx.fillEllipse(in: CGRect(x: fx * W, y: standsBottom + fy * (standsTop - standsBottom), width: 2.6 * scale, height: 2.6 * scale))
        }

        // Cancha: verde que se aclara hacia adelante, con franjas de corte y la línea de cal.
        let grass = [CGColor(red: 0.09, green: 0.36, blue: 0.13, alpha: 1), CGColor(red: 0.03, green: 0.17, blue: 0.07, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: grass, locations: [0, 1]) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: standsBottom))
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: standsBottom), options: [])
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.035))
            var x: CGFloat = 0
            var stripe = false
            while x < W {
                if stripe { ctx.fill(CGRect(x: x, y: 0, width: 120 * scale, height: standsBottom)) }
                stripe.toggle()
                x += 120 * scale
            }
            ctx.restoreGState()
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.32))
        ctx.fill(CGRect(x: 0, y: standsBottom - 3 * scale, width: W, height: 3 * scale))
        ctx.restoreGState()
    }

    /// Columna de chat en neón. Mensajes grandes, con avatar y el nombre en color, de abajo hacia arriba.
    private func drawStageColumn(_ rect: NSRect, color: NSColor, lines: [ChatOverlayLine], scale: CGFloat, config: ConexCameraConfig) {
        fillRound(rect, radius: 18 * scale, color: NSColor(calibratedWhite: 0.02, alpha: 0.86))
        neonStroke(rect, radius: 18 * scale, color: color, scale: scale, alpha: 0.92, bloom: 2)
        let fontScale = CGFloat(max(0.8, min(1.4, config.chatStyle.fontScale)))
        let size = 21 * scale * fontScale
        let avatar = 34 * scale * fontScale
        let pad = 18 * scale
        let textX = rect.minX + pad + avatar + 12 * scale
        let textW = max(40 * scale, rect.maxX - pad - textX)
        let top = rect.maxY - pad
        guard !lines.isEmpty else {
            drawChatInvite(in: rect, color: color, scale: scale)
            return
        }
        let lineHeight = ceil(size * 1.28)
        var y = rect.minY + pad
        for line in lines.reversed() {
            let superCard = line.role == .superChat || !line.superAmount.isEmpty
            let text = stageAttributed(line, size: size, superCard: superCard, showRoles: config.chatStyle.showRoles)
            let measured = text.boundingRect(with: NSSize(width: textW, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading])
            // Un poco de aire: al dibujar, cada línea redondea hacia arriba y la última no cabía.
            let textH = min(ceil(measured.height) + 4 * scale, lineHeight * 3 + 4 * scale)
            let rowH = max(avatar, textH)
            if y + rowH > top { break }
            if superCard {
                fillRound(NSRect(x: rect.minX + 8 * scale, y: y - 7 * scale, width: rect.width - 16 * scale, height: rowH + 14 * scale),
                          radius: 10 * scale, color: NSColor(calibratedRed: 0.82, green: 0.10, blue: 0.16, alpha: 0.92))
            }
            let avatarRect = NSRect(x: rect.minX + pad, y: y + rowH - avatar, width: avatar, height: avatar)
            avatarColor(line.author).setFill()
            NSBezierPath(ovalIn: avatarRect).fill()
            let initial = line.author.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "?"
            let initialAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: avatar * 0.46, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let initialSize = (initial as NSString).size(withAttributes: initialAttrs)
            (initial as NSString).draw(at: NSPoint(x: avatarRect.midX - initialSize.width / 2, y: avatarRect.midY - initialSize.height / 2), withAttributes: initialAttrs)
            text.draw(with: NSRect(x: textX, y: y + rowH - textH, width: textW, height: textH),
                      options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
            y += rowH + 16 * scale
        }
    }

    /// Columna sin mensajes: una invitación grande a escribir, en vez de una caja negra vacía.
    private func drawChatInvite(in rect: NSRect, color: NSColor, scale: CGFloat) {
        let side = min(rect.width * 0.30, 130 * scale)
        var y = rect.midY + side * 0.25
        if let symbol = NSImage(systemSymbolName: "bubble.left.and.bubble.right.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: side, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [color.withAlphaComponent(0.55)]))
            ) {
            let size = symbol.size
            symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: y, width: size.width, height: size.height))
        }
        var size = 46 * scale
        var font = TVType.headline(size)
        let title = "ESCRIBE EN EL CHAT"
        while (title as NSString).size(withAttributes: [.font: font, .kern: 2 * scale]).width > rect.width - 60 * scale && size > 20 * scale {
            size -= 2 * scale
            font = TVType.headline(size)
        }
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white, .kern: 2 * scale]
        let titleW = (title as NSString).size(withAttributes: titleAttrs).width
        y -= 26 * scale + font.capHeight
        (title as NSString).draw(at: NSPoint(x: rect.midX - titleW / 2, y: y + font.descender), withAttributes: titleAttrs)
        let note = "Tu comentario puede salir en pantalla"
        let noteFont = NSFont.systemFont(ofSize: max(13 * scale, size * 0.42), weight: .semibold)
        let noteAttrs: [NSAttributedString.Key: Any] = [.font: noteFont, .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.62)]
        let noteW = (note as NSString).size(withAttributes: noteAttrs).width
        y -= 18 * scale + noteFont.capHeight
        (note as NSString).draw(at: NSPoint(x: rect.midX - noteW / 2, y: y + noteFont.descender), withAttributes: noteAttrs)
    }

    /// "@nombre  mensaje", como el chat de YouTube: el nombre en color y el mensaje sigue en la misma línea.
    private func stageAttributed(_ line: ChatOverlayLine, size: CGFloat, superCard: Bool, showRoles: Bool) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineHeightMultiple = 1.05
        let nameColor: NSColor = superCard ? .white : stageNameColor(line.role)
        let result = NSMutableAttributedString()
        let mark = showRoles ? roleMark(line.role) : ""
        result.append(NSAttributedString(string: mark + line.author, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .bold),
            .foregroundColor: nameColor,
            .paragraphStyle: paragraph,
        ]))
        if !line.superAmount.isEmpty {
            result.append(NSAttributedString(string: "  " + line.superAmount, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .heavy),
                .foregroundColor: NSColor(calibratedRed: 1, green: 0.9, blue: 0.4, alpha: 1),
                .paragraphStyle: paragraph,
            ]))
        }
        result.append(NSAttributedString(string: "  " + line.text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.96),
            .paragraphStyle: paragraph,
        ]))
        return result
    }

    private func stageNameColor(_ role: ChatAuthorRole) -> NSColor {
        switch role {
        case .viewer: return NSColor(calibratedRed: 0.45, green: 0.88, blue: 0.45, alpha: 1)
        case .member: return NSColor(calibratedRed: 0.40, green: 0.95, blue: 0.70, alpha: 1)
        default: return roleColor(role)
        }
    }

    /// Color fijo por persona, para que cada uno tenga siempre el mismo avatar.
    private func avatarColor(_ name: String) -> NSColor {
        let palette: [(CGFloat, CGFloat, CGFloat)] = [
            (0.86, 0.36, 0.36), (0.33, 0.58, 0.92), (0.38, 0.72, 0.44),
            (0.88, 0.60, 0.22), (0.60, 0.44, 0.86), (0.28, 0.68, 0.74),
        ]
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        let c = palette[abs(sum) % palette.count]
        return NSColor(calibratedRed: c.0, green: c.1, blue: c.2, alpha: 1)
    }

    /// Pestaña sobre la columna de YouTube: el logo y la gente viendo (o "CHAT EN VIVO" si no hay dato).
    private func drawYouTubeTab(at origin: NSPoint, color: NSColor, viewers: Int?, scale: CGFloat) {
        let tab = NSRect(x: origin.x, y: origin.y, width: 86 * scale, height: 58 * scale)
        fillRound(tab, radius: 12 * scale, color: NSColor(calibratedWhite: 0.02, alpha: 0.9))
        neonStroke(tab, radius: 12 * scale, color: color, scale: scale, alpha: 0.9, bloom: 1)
        let logo = NSRect(x: tab.midX - 23 * scale, y: tab.midY - 16 * scale, width: 46 * scale, height: 32 * scale)
        fillRound(logo, radius: 9 * scale, color: NSColor(calibratedRed: 1, green: 0.05, blue: 0.1, alpha: 1))
        let play = NSBezierPath()
        play.move(to: NSPoint(x: logo.midX - 6 * scale, y: logo.midY - 9 * scale))
        play.line(to: NSPoint(x: logo.midX - 6 * scale, y: logo.midY + 9 * scale))
        play.line(to: NSPoint(x: logo.midX + 10 * scale, y: logo.midY))
        play.close()
        NSColor.white.setFill()
        play.fill()

        let glow = NSShadow()
        glow.shadowColor = NSColor(calibratedWhite: 1, alpha: 0.35)
        glow.shadowOffset = .zero
        glow.shadowBlurRadius = 8 * scale
        if let viewers {
            let number = StageNumbers.format(viewers)
            let big: [NSAttributedString.Key: Any] = [.font: TVType.headline(50 * scale), .foregroundColor: NSColor.white, .shadow: glow]
            let small: [NSAttributedString.Key: Any] = [.font: TVType.headline(24 * scale), .foregroundColor: NSColor(calibratedWhite: 0.8, alpha: 1)]
            let bigFont = TVType.headline(50 * scale)
            let x = tab.maxX + 18 * scale
            let y = TVType.capCenteredY(font: bigFont, barMinY: tab.minY, barHeight: tab.height)
            (number as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: big)
            let width = (number as NSString).size(withAttributes: big).width
            ("VIENDO" as NSString).draw(at: NSPoint(x: x + width + 10 * scale, y: y), withAttributes: small)
        } else {
            drawTabLabel("CHAT EN VIVO", at: NSPoint(x: tab.maxX + 18 * scale, y: tab.minY), color: .white, scale: scale, height: tab.height)
        }
    }

    private func drawTabLabel(_ text: String, at origin: NSPoint, color: NSColor, scale: CGFloat, height: CGFloat? = nil) {
        let font = TVType.headline(34 * scale)
        let glow = NSShadow()
        glow.shadowColor = color.withAlphaComponent(0.6)
        glow.shadowOffset = .zero
        glow.shadowBlurRadius = 8 * scale
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .shadow: glow, .kern: 1.5 * scale]
        let y = height.map { TVType.capCenteredY(font: font, barMinY: origin.y, barHeight: $0) } ?? origin.y
        (text as NSString).draw(at: NSPoint(x: origin.x, y: y), withAttributes: attrs)
    }

    /// El nombre del programa como letrero de estadio, con identidad propia del Sendero:
    /// letras blancas con relieve azul de la U, los conectores ("DEL") en una etiqueta roja
    /// y abajo una franja roja con líneas blancas, como un sendero.
    private func drawStageTitle(_ raw: String, in area: NSRect, scale: CGFloat) {
        let lines = StageTitle.lines(raw)
        guard !lines.isEmpty, area.width > 40 * scale, area.height > 40 * scale else { return }
        let blue = NSColor(calibratedRed: 0.04, green: 0.13, blue: 0.40, alpha: 1)
        let red = NSColor(calibratedRed: 0.86, green: 0.10, blue: 0.16, alpha: 1)
        let depth = 7 * scale
        let kern = 1.5 * scale
        struct Piece { var text: String; var font: NSFont; var small: Bool }
        var pieces: [Piece] = []
        for line in lines {
            let small = StageTitle.isConnector(line) && lines.count > 1
            var size: CGFloat = small ? 44 * scale : 118 * scale
            var font = TVType.headline(size)
            let room = area.width - depth - (small ? 28 * scale : 0)
            while (line as NSString).size(withAttributes: [.font: font, .kern: kern]).width > room && size > 22 * scale {
                size -= 2 * scale
                font = TVType.headline(size)
            }
            pieces.append(Piece(text: line, font: font, small: small))
        }
        let gap = 14 * scale
        let trailH = 12 * scale
        func height(of piece: Piece) -> CGFloat { piece.small ? piece.font.capHeight + 18 * scale : piece.font.capHeight + depth }
        var total = pieces.reduce(0) { $0 + height(of: $1) } + gap * CGFloat(pieces.count) + trailH
        if total > area.height {
            let factor = area.height / total
            pieces = pieces.map { Piece(text: $0.text, font: TVType.headline($0.font.pointSize * factor), small: $0.small) }
            total = area.height
        }

        // Franja del sendero, abajo de todo: roja, con líneas blancas al medio.
        let widest = pieces.filter { !$0.small }
            .map { ($0.text as NSString).size(withAttributes: [.font: $0.font, .kern: kern]).width }
            .max() ?? area.width * 0.6
        let trail = NSRect(x: area.minX, y: area.minY, width: min(area.width, widest + depth), height: trailH)
        fillRound(trail, radius: trailH / 2, color: red)
        NSColor(calibratedWhite: 1, alpha: 0.9).setFill()
        let dash = 26 * scale
        var dx = trail.minX + trailH
        while dx + dash < trail.maxX - trailH {
            NSRect(x: dx, y: trail.midY - 1.5 * scale, width: dash, height: 3 * scale).fill()
            dx += dash * 1.8
        }

        var bottom = trail.maxY + gap
        for piece in pieces.reversed() {
            if piece.small {
                // Conector en etiqueta roja, recto.
                let attrs: [NSAttributedString.Key: Any] = [.font: piece.font, .foregroundColor: NSColor.white, .kern: kern * 2]
                let textW = (piece.text as NSString).size(withAttributes: attrs).width
                let tag = NSRect(x: area.minX, y: bottom, width: textW + 28 * scale, height: piece.font.capHeight + 18 * scale)
                fillRound(tag, radius: 6 * scale, color: red)
                let y = TVType.capCenteredY(font: piece.font, barMinY: tag.minY, barHeight: tag.height)
                (piece.text as NSString).draw(at: NSPoint(x: tag.minX + 14 * scale, y: y), withAttributes: attrs)
                bottom = tag.maxY + gap
            } else {
                // Relieve azul (capas corridas hacia abajo a la derecha) y la cara blanca encima.
                let baseline = bottom + depth
                let point = NSPoint(x: area.minX, y: baseline + piece.font.descender)
                let steps = max(1, Int(depth / max(1, scale)))
                for step in stride(from: steps, through: 1, by: -1) {
                    let offset = CGFloat(step) * depth / CGFloat(steps)
                    (piece.text as NSString).draw(at: NSPoint(x: point.x + offset, y: point.y - offset), withAttributes: [
                        .font: piece.font, .foregroundColor: blue, .kern: kern,
                    ])
                }
                (piece.text as NSString).draw(at: point, withAttributes: [
                    .font: piece.font, .foregroundColor: NSColor.white, .kern: kern,
                ])
                bottom = baseline + piece.font.capHeight + gap
            }
        }
    }

    private func stageLines(_ lines: [ChatOverlayLine], platform: ChatPlatform, style: YouTubeChatStyle) -> [ChatOverlayLine] {
        let kept = lines.filter { $0.platform == platform && YouTubeChatFilter.accepts($0, style: style) }
        return Array(kept.suffix(8))
    }

    private func drawChatColumn(
        _ rect: NSRect,
        title: String,
        color: NSColor,
        lines: [ChatOverlayLine],
        scale: CGFloat,
        config: ConexCameraConfig
    ) {
        fillRound(rect, radius: 16 * scale, color: NSColor(calibratedWhite: 0.04, alpha: 0.82))
        neonStroke(rect, radius: 16 * scale, color: color, scale: scale, alpha: 0.85, bloom: 2)
        let titleGlow = NSShadow()
        titleGlow.shadowColor = color.withAlphaComponent(0.7)
        titleGlow.shadowOffset = .zero
        titleGlow.shadowBlurRadius = 5 * scale
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16 * scale, weight: .black),
            .foregroundColor: color,
            .shadow: titleGlow,
        ]
        (title as NSString).draw(at: NSPoint(x: rect.minX + 14 * scale, y: rect.maxY - 28 * scale), withAttributes: titleAttrs)
        let fontScale = CGFloat(max(0.8, min(1.4, config.chatStyle.fontScale)))
        let lineH = 42 * scale * fontScale
        let header: CGFloat = 36 * scale
        let fit = max(1, Int((rect.height - header - 12 * scale) / lineH))
        let shown = Array(lines.suffix(fit))
        if shown.isEmpty {
            let hintAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15 * scale, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 0.72, alpha: 0.9),
            ]
            ("Esperando el chat" as NSString).draw(
                at: NSPoint(x: rect.minX + 14 * scale, y: rect.maxY - 56 * scale),
                withAttributes: hintAttrs
            )
            return
        }
        for (index, line) in shown.enumerated() {
            let fromBottom = CGFloat(shown.count - 1 - index)
            let row = NSRect(
                x: rect.minX + 10 * scale,
                y: rect.minY + 10 * scale + fromBottom * lineH,
                width: rect.width - 20 * scale,
                height: lineH - 6 * scale
            )
            let superCard = line.role == .superChat || !line.superAmount.isEmpty
            if superCard {
                fillRound(row, radius: 8 * scale, color: NSColor(calibratedRed: 0.25, green: 0.86, blue: 0.96, alpha: 0.96))
            }
            let onCyan = superCard
            let authorColor = onCyan
                ? NSColor(calibratedRed: 0.05, green: 0.1, blue: 0.16, alpha: 1)
                : roleColor(line.role)
            let amount = line.superAmount.isEmpty ? "" : " \(line.superAmount)"
            let author = (config.chatStyle.showRoles ? roleMark(line.role) : "") + line.author + amount
            let authorAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14 * scale * fontScale, weight: .bold),
                .foregroundColor: authorColor,
            ]
            (author as NSString).draw(at: NSPoint(x: row.minX + 8 * scale, y: row.maxY - 16 * scale * fontScale), withAttributes: authorAttrs)
            let bodyColor = onCyan
                ? NSColor(calibratedRed: 0.05, green: 0.1, blue: 0.16, alpha: 0.92)
                : NSColor(calibratedWhite: 1, alpha: 0.95)
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14 * scale * fontScale, weight: .medium),
                .foregroundColor: bodyColor,
            ]
            let body = NSRect(x: row.minX + 8 * scale, y: row.minY + 2 * scale, width: row.width - 16 * scale, height: 16 * scale * fontScale)
            (line.text as NSString).draw(in: body, withAttributes: bodyAttrs)
        }
    }

    private func fillRound(_ rect: NSRect, radius: CGFloat, color: NSColor) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.setFill()
        path.fill()
    }

    private func neonStroke(_ rect: NSRect, radius: CGFloat, color: NSColor, scale: CGFloat, alpha: CGFloat, bloom: CGFloat = 1) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let rings: [(CGFloat, CGFloat)] = bloom >= 1.8
            ? [(16, 0.22), (7, 0.48), (2.6, 1)]
            : [(9, 0.32), (2.4, 1)]
        for (width, gain) in rings {
            color.withAlphaComponent(min(1, gain * alpha)).setStroke()
            path.lineWidth = width * scale
            path.stroke()
        }
    }

    private func neonLine(from start: NSPoint, to end: NSPoint, color: NSColor, scale: CGFloat) {
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        path.lineCapStyle = .round
        for (width, gain) in [(11 as CGFloat, 0.22 as CGFloat), (4, 0.5), (2, 1)] {
            color.withAlphaComponent(gain).setStroke()
            path.lineWidth = width * scale
            path.stroke()
        }
    }

    private func neonColor(_ frame: ChatFrameStyle) -> NSColor {
        switch frame {
        case .classic, .cyan:
            return NSColor(calibratedRed: 0.2, green: 0.95, blue: 0.98, alpha: 1)
        case .magenta:
            return NSColor(calibratedRed: 0.86, green: 0.28, blue: 1, alpha: 1)
        case .red, .column:
            return NSColor(calibratedRed: 1, green: 0.16, blue: 0.28, alpha: 1)
        }
    }

    private func roleMark(_ role: ChatAuthorRole) -> String {
        switch role {
        case .owner: return "● "
        case .moderator: return "✦ "
        case .member: return "★ "
        case .superChat: return "◆ "
        case .viewer: return ""
        }
    }

    private func roleColor(_ role: ChatAuthorRole) -> NSColor {
        switch role {
        case .owner: return NSColor(calibratedRed: 0.96, green: 0.78, blue: 0.28, alpha: 1)
        case .moderator: return NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.95, alpha: 1)
        case .member: return NSColor(calibratedRed: 0.45, green: 0.9, blue: 0.55, alpha: 1)
        case .superChat: return NSColor(calibratedRed: 1, green: 0.55, blue: 0.15, alpha: 1)
        case .viewer: return NSColor.white
        }
    }

    private func makeBuffer() -> CVPixelBuffer? {
        if pool == nil {
            let poolAttrs: [CFString: Any] = [kCVPixelBufferPoolMinimumBufferCountKey: 6]
            let bufferAttrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: NSNumber(value: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                kCVPixelBufferMetalCompatibilityKey: true,
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, bufferAttrs as CFDictionary, &created)
            pool = created
        }
        var buffer: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess else {
            return nil
        }
        return buffer
    }
}
