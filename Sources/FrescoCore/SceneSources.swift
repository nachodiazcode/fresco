import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

// MARK: - Fuentes de imagen y video por escena + orden estilo OBS

public enum SceneMediaKind: String, Codable, Equatable, Sendable {
    case image
    case video
}

public enum MediaFitMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fit = "Encajar"
    case fill = "Llenar"

    public var id: String { rawValue }
}

public enum MediaPlacementPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case besideRight = "Al lado derecho"
    case besideLeft = "Al lado izquierdo"
    case fullScreen = "Primer plano"
    case background = "Fondo (detrás de mí)"
    case custom = "Posición libre"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .besideRight: return "Al lado derecho"
        case .besideLeft: return "Al lado izquierdo"
        case .fullScreen: return "Primer plano"
        case .background: return "Fondo (detrás)"
        case .custom: return "Posición libre"
        }
    }
}

/// Una fuente de imagen o video agregada a una escena, con posición, tamaño y visibilidad propios.
public struct SceneMediaSource: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: SceneMediaKind
    public var path: String
    public var visible: Bool
    public var placement: MediaPlacementPreset
    /// Rectángulo normalizado (0..1, origen arriba a la izquierda) usado cuando `placement == .custom`
    /// y como respaldo para mantener la posición al cambiar a libre.
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Proporción natural ancho / alto del archivo.
    public var aspectRatio: Double
    public var fitMode: MediaFitMode
    /// Bordes redondeados y marco suave para tarjetas flotantes al lado de tu cara.
    public var rounded: Bool
    /// Si la imagen tiene transparencia real (PNG recortado): evita fondo oscuro en pantalla completa.
    public var hasTransparency: Bool
    /// Para videos: repetir en bucle.
    public var loop: Bool
    /// Para videos: pausar en el último cuadro.
    public var paused: Bool
    /// Opacidad (0.1...1.0).
    public var opacity: Double

    public init(
        id: UUID = UUID(),
        name: String,
        kind: SceneMediaKind,
        path: String,
        visible: Bool = true,
        placement: MediaPlacementPreset = .besideRight,
        x: Double = 0.58,
        y: Double = 0.14,
        width: Double = 0.38,
        height: Double = 0.50,
        aspectRatio: Double = 16.0 / 9.0,
        fitMode: MediaFitMode = .fit,
        rounded: Bool = true,
        hasTransparency: Bool = false,
        loop: Bool = true,
        paused: Bool = false,
        opacity: Double = 1.0
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.path = path
        self.visible = visible
        self.placement = placement
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.aspectRatio = max(0.1, min(10.0, aspectRatio))
        self.fitMode = fitMode
        self.rounded = rounded
        self.hasTransparency = hasTransparency
        self.loop = loop
        self.paused = paused
        self.opacity = max(0.1, min(1.0, opacity))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Medio"
        kind = try c.decodeIfPresent(SceneMediaKind.self, forKey: .kind) ?? .image
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        placement = try c.decodeIfPresent(MediaPlacementPreset.self, forKey: .placement) ?? .besideRight
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0.58
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0.14
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0.38
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0.50
        aspectRatio = max(0.1, min(10.0, try c.decodeIfPresent(Double.self, forKey: .aspectRatio) ?? (16.0 / 9.0)))
        fitMode = try c.decodeIfPresent(MediaFitMode.self, forKey: .fitMode) ?? .fit
        rounded = try c.decodeIfPresent(Bool.self, forKey: .rounded) ?? true
        hasTransparency = try c.decodeIfPresent(Bool.self, forKey: .hasTransparency) ?? false
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? true
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        opacity = max(0.1, min(1.0, try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0))
    }

    public var isFullFrame: Bool {
        placement == .fullScreen || placement == .background
    }
}

/// Identificador de cada fuente ordenable en el panel Fuentes (al estilo OBS: arriba = primer plano, abajo = fondo).
public enum SceneLayerID: Equatable, Hashable, Identifiable, Sendable {
    case camera
    case banner
    case logo
    case hashtag
    case liveBadge
    case chat
    case nowPlaying
    case media(UUID)

    public var rawKey: String {
        switch self {
        case .camera: return "camera"
        case .banner: return "banner"
        case .logo: return "logo"
        case .hashtag: return "hashtag"
        case .liveBadge: return "liveBadge"
        case .chat: return "chat"
        case .nowPlaying: return "nowPlaying"
        case .media(let id): return "media:\(id.uuidString)"
        }
    }

    public var id: String { rawKey }

    public var isMedia: Bool {
        if case .media = self { return true }
        return false
    }

    public var mediaID: UUID? {
        if case .media(let id) = self { return id }
        return nil
    }

    public init?(rawKey: String) {
        switch rawKey {
        case "camera": self = .camera
        case "banner": self = .banner
        case "logo": self = .logo
        case "hashtag": self = .hashtag
        case "liveBadge": self = .liveBadge
        case "chat": self = .chat
        case "nowPlaying": self = .nowPlaying
        default:
            let prefix = "media:"
            guard rawKey.hasPrefix(prefix),
                  let uuid = UUID(uuidString: String(rawKey.dropFirst(prefix.count))) else {
                return nil
            }
            self = .media(uuid)
        }
    }

    /// Orden predeterminado de arriba (primer plano) hacia abajo (fondo): coincide con el compositor clásico de Fresco.
    public static let defaultOrder: [SceneLayerID] = [
        .banner,
        .liveBadge,
        .hashtag,
        .logo,
        .chat,
        .nowPlaying,
        .camera,
    ]
}

extension SceneLayerID: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = SceneLayerID(rawKey: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "SceneLayerID desconocido: \(raw)")
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawKey)
    }
}

/// Operaciones puras sobre la pila de fuentes estilo OBS (índice 0 = arriba / frente; último índice = abajo / fondo).
public enum SceneSourceStack {
    /// Asegura que todas las capas base existan una sola vez, descarta medios eliminados y agrega medios nuevos.
    public static func normalized(order: [SceneLayerID], mediaSources: [SceneMediaSource]) -> [SceneLayerID] {
        let validMedia = Set(mediaSources.map(\.id))
        var result: [SceneLayerID] = []
        var seen = Set<SceneLayerID>()

        for item in order {
            if case .media(let id) = item, !validMedia.contains(id) { continue }
            if seen.insert(item).inserted {
                result.append(item)
            }
        }

        // Asegurar todas las capas base: los gráficos que falten entran justo encima de la cámara, nunca detrás.
        for base in SceneLayerID.defaultOrder where !seen.contains(base) {
            if base == .camera {
                result.append(base)
            } else if let camIdx = result.firstIndex(of: .camera) {
                result.insert(base, at: camIdx)
            } else {
                result.append(base)
            }
            seen.insert(base)
        }

        // Cualquier medio nuevo que aún no estaba en `order`: los de fondo van debajo de cámara, los demás al frente.
        for media in mediaSources {
            let layer = SceneLayerID.media(media.id)
            guard !seen.contains(layer) else { continue }
            if media.placement == .background {
                result.append(layer)
            } else {
                result.insert(layer, at: 0)
            }
            seen.insert(layer)
        }

        return result
    }

    /// Orden de pintado (de atrás hacia adelante): inverso al de la lista OBS.
    public static func backToFront(order: [SceneLayerID], mediaSources: [SceneMediaSource]) -> [SceneLayerID] {
        normalized(order: order, mediaSources: mediaSources).reversed()
    }

    public static func canMove(_ id: SceneLayerID, by offset: Int, in order: [SceneLayerID]) -> Bool {
        guard let at = order.firstIndex(of: id) else { return false }
        return order.indices.contains(at + offset)
    }

    public static func move(_ id: SceneLayerID, by offset: Int, in order: [SceneLayerID]) -> [SceneLayerID] {
        var next = order
        guard let at = next.firstIndex(of: id) else { return next }
        let to = at + offset
        guard next.indices.contains(to) else { return next }
        next.swapAt(at, to)
        return next
    }

    public static func move(_ id: SceneLayerID, toIndex target: Int, in order: [SceneLayerID]) -> [SceneLayerID] {
        var next = order
        guard let from = next.firstIndex(of: id) else { return next }
        let clamped = max(0, min(next.count - 1, target))
        guard from != clamped else { return next }
        let item = next.remove(at: from)
        next.insert(item, at: clamped)
        return next
    }

    public static func moveToFront(_ id: SceneLayerID, in order: [SceneLayerID]) -> [SceneLayerID] {
        move(id, toIndex: 0, in: order)
    }

    public static func moveAboveCamera(_ id: SceneLayerID, in order: [SceneLayerID]) -> [SceneLayerID] {
        var next = order
        guard id != .camera, let from = next.firstIndex(of: id) else { return next }
        next.remove(at: from)
        let camIndex = next.firstIndex(of: .camera) ?? next.count
        next.insert(id, at: camIndex)
        return next
    }

    public static func moveBelowCamera(_ id: SceneLayerID, in order: [SceneLayerID]) -> [SceneLayerID] {
        var next = order
        guard id != .camera, let from = next.firstIndex(of: id) else { return next }
        next.remove(at: from)
        if let camIndex = next.firstIndex(of: .camera) {
            next.insert(id, at: min(next.count, camIndex + 1))
        } else {
            next.append(id)
        }
        return next
    }

    public static func isAboveCamera(_ id: SceneLayerID, in order: [SceneLayerID]) -> Bool {
        guard let pos = order.firstIndex(of: id), let cam = order.firstIndex(of: .camera) else { return true }
        return pos < cam
    }
}

/// Calcula rectángulos limpios "al lado de mi cara" y de pantalla completa en coordenadas UV (0..1, y=0 arriba).
/// Es la única fuente de verdad compartida entre el compositor GPU, CoreGraphics y el editor sobre el monitor.
public enum MediaStageLayout {
    public static let frameAspect: CGFloat = 16.0 / 9.0

    /// Elige el mejor lado junto a la cara para una fuente nueva según el diseño y las fuentes ya visibles.
    public static func smartPlacement(
        for layout: SceneLayoutKind,
        existing: [SceneMediaSource],
        hostOnRight: Bool = true
    ) -> MediaPlacementPreset {
        if layout == .mediaBeside {
            return hostOnRight ? .besideLeft : .besideRight
        }
        let visible = existing.filter(\.visible)
        let preferred: MediaPlacementPreset = (layout == .chatStage) ? .besideLeft : .besideRight
        let alternate: MediaPlacementPreset = (preferred == .besideLeft) ? .besideRight : .besideLeft
        if visible.contains(where: { $0.placement == preferred }) && !visible.contains(where: { $0.placement == alternate }) {
            return alternate
        }
        return preferred
    }

    /// Rectángulo normalizado (0..1, y=0 arriba) donde se dibuja esta fuente en el cuadro.
    public static func resolvedRect(
        for media: SceneMediaSource,
        layout: SceneLayoutKind,
        bannerOn: Bool,
        frameAspect: CGFloat = MediaStageLayout.frameAspect,
        hostOnRight: Bool = true
    ) -> CGRect {
        switch media.placement {
        case .fullScreen, .background:
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .custom:
            return clampedRect(
                CGRect(x: media.x, y: media.y, width: media.width, height: media.height),
                aspectRatio: CGFloat(media.aspectRatio),
                preserveAspect: media.fitMode == .fit,
                frameAspect: frameAspect
            )
        case .besideRight, .besideLeft:
            let slot = sideSlot(side: media.placement, layout: layout, bannerOn: bannerOn, hostOnRight: hostOnRight)
            if layout == .mediaBeside && media.fitMode == .fill {
                return slot
            }
            return fittedRect(inside: slot, aspectRatio: CGFloat(media.aspectRatio), frameAspect: frameAspect)
        }
    }

    /// Área disponible al lado de la cara, respetando la cámara, el chat y el cintillo.
    public static func sideSlot(
        side: MediaPlacementPreset,
        layout: SceneLayoutKind,
        bannerOn: Bool,
        hostOnRight: Bool = true
    ) -> CGRect {
        let bottom: CGFloat = bannerOn ? 0.825 : 0.935
        switch layout {
        case .mediaBeside:
            // Escenario grande para navegador / imagen / video junto a la cámara: nunca tapa tu cara al invertir lados.
            return MediaBesideLayout.geometry(bannerOn: bannerOn, hostOnRight: hostOnRight).stage
        case .chatStage:
            // Cámara al centro (0.345...0.655), chat a la derecha (0.67...0.98), letrero abajo-izquierda (y: 0.52...0.82).
            // Al lado izquierdo dejamos el cielo oscuro sobre el letrero para no tapar tu cara, el chat ni el nombre del programa.
            if side == .besideLeft {
                let leftTop: CGFloat = 0.055
                let leftBottom: CGFloat = 0.505
                return CGRect(x: 0.022, y: leftTop, width: 0.305, height: leftBottom - leftTop)
            } else {
                let top: CGFloat = 0.110
                return CGRect(x: 0.673, y: top, width: 0.305, height: bottom - top)
            }
        case .sideStage:
            let top: CGFloat = 0.110
            if side == .besideRight {
                return CGRect(x: 0.715, y: top, width: 0.265, height: bottom - top)
            } else {
                return CGRect(x: 0.025, y: top, width: 0.315, height: bottom - top)
            }
        case .radioPanel:
            let top: CGFloat = bannerOn ? 0.058 : 0.068
            let radioBot: CGFloat = bannerOn ? 0.720 : 0.810
            if side == .besideRight {
                return CGRect(x: 0.464, y: top, width: 0.288, height: radioBot - top)
            } else {
                return CGRect(x: 0.234, y: top, width: 0.206, height: radioBot - top)
            }
        default:
            // En Solo Yo y el resto, la cara va centrada: dejamos la tarjeta bien armada al costado.
            let top: CGFloat = 0.115
            let w: CGFloat = 0.365
            if side == .besideRight {
                return CGRect(x: 0.968 - w, y: top, width: w, height: bottom - top)
            } else {
                return CGRect(x: 0.032, y: top, width: w, height: bottom - top)
            }
        }
    }

    /// Encaja un archivo con proporción `aspectRatio` (ancho/alto en píxeles) dentro de `slot` (coordenadas UV),
    /// centrado vertical y horizontalmente, sin recortar ni deformar.
    public static func fittedRect(inside slot: CGRect, aspectRatio: CGFloat, frameAspect: CGFloat = MediaStageLayout.frameAspect) -> CGRect {
        let safeAspect = max(0.1, min(10.0, aspectRatio))
        let safeFrame = max(0.1, frameAspect)
        let slotPixelW = slot.width * safeFrame
        let slotPixelH = slot.height
        guard slotPixelW > 0.001, slotPixelH > 0.001 else { return slot }

        let w: CGFloat
        let h: CGFloat
        if slotPixelW / slotPixelH > safeAspect {
            h = slotPixelH
            w = (h * safeAspect) / safeFrame
        } else {
            w = slot.width
            h = (w * safeFrame) / safeAspect
        }
        return CGRect(
            x: slot.midX - w * 0.5,
            y: slot.midY - h * 0.5,
            width: w,
            height: h
        )
    }

    public static func clampedRect(
        _ rect: CGRect,
        aspectRatio: CGFloat,
        preserveAspect: Bool,
        frameAspect: CGFloat = MediaStageLayout.frameAspect
    ) -> CGRect {
        let safeFrame = max(0.1, frameAspect)
        let safeAspect = max(0.1, min(10.0, aspectRatio))
        var w = max(0.06, min(1.0, rect.width))
        var h = max(0.06, min(1.0, rect.height))
        if preserveAspect {
            h = (w * safeFrame) / safeAspect
            if h > 1.0 {
                h = 1.0
                w = (h * safeAspect) / safeFrame
            } else if h < 0.06 {
                h = 0.06
                w = min(1.0, (h * safeAspect) / safeFrame)
            }
        }
        let x = max(0.0, min(1.0 - w, rect.origin.x))
        let y = max(0.0, min(1.0 - h, rect.origin.y))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

/// Inspecciona rápido una imagen o video al elegirlo (proporción real orientada y transparencia real en PNG).
public enum MediaProbe {
    public struct Info: Equatable, Sendable {
        public var aspectRatio: Double
        public var hasTransparency: Bool
    }

    public static func inspect(url: URL, kind: SceneMediaKind) -> Info {
        switch kind {
        case .image:
            return inspectImage(url: url)
        case .video:
            return inspectVideo(url: url)
        }
    }

    /// Carga una imagen ya orientada según EXIF y escalada hasta `maxEdge` preservando alfa.
    public static func loadOrientedImage(url: URL, maxEdge: Int = 1920) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxEdge),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func inspectImage(url: URL) -> Info {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return Info(aspectRatio: 16.0 / 9.0, hasTransparency: false)
        }
        var aspect = 16.0 / 9.0
        var maybeAlpha = false
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            var pw = (props[kCGImagePropertyPixelWidth] as? Double) ?? 0
            var ph = (props[kCGImagePropertyPixelHeight] as? Double) ?? 0
            if let orient = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(orient) {
                swap(&pw, &ph)
            }
            if pw > 1, ph > 1 {
                aspect = max(0.1, min(10.0, pw / ph))
            }
            maybeAlpha = (props[kCGImagePropertyHasAlpha] as? Bool) ?? false
        }
        var realTransparency = false
        if maybeAlpha, let thumb = loadOrientedImage(url: url, maxEdge: 64) {
            realTransparency = detectTransparency(in: thumb)
        }
        return Info(aspectRatio: aspect, hasTransparency: realTransparency)
    }

    private static func inspectVideo(url: URL) -> Info {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            return Info(aspectRatio: 16.0 / 9.0, hasTransparency: false)
        }
        let oriented = track.naturalSize.applying(track.preferredTransform)
        let w = abs(Double(oriented.width))
        let h = abs(Double(oriented.height))
        let aspect = (w > 1 && h > 1) ? max(0.1, min(10.0, w / h)) : (16.0 / 9.0)
        return Info(aspectRatio: aspect, hasTransparency: false)
    }

    /// Revisa una miniatura chica: los pantallazos de macOS tienen canal alfa pero opaco al 100 %.
    public static func detectTransparency(in image: CGImage) -> Bool {
        let w = min(image.width, 64)
        let h = min(image.height, 64)
        guard w > 1, h > 1 else { return false }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var transparentPixels = 0
        let total = w * h
        for i in 0..<total where bytes[i * 4 + 3] < 245 {
            transparentPixels += 1
        }
        return Double(transparentPixels) / Double(total) >= 0.01
    }
}

/// Un paso de composición de atrás hacia adelante, construido a partir del orden OBS de la escena.
public enum SceneCompositeStep: Equatable, Sendable {
    case graphics(layers: [SceneLayerID], includeStageBg: Bool, includeCameraChrome: Bool, includeFeatured: Bool)
    case media(SceneMediaSource)
}

/// Plan exacto de composición para un cuadro: qué va debajo de la cámara y qué va encima, en orden estricto.
public struct SceneRenderPlan: Equatable, Sendable {
    public var belowCamera: [SceneCompositeStep]
    public var aboveCamera: [SceneCompositeStep]
    /// Verdadero si hay un medio de fondo debajo de la cámara (en Solo Yo encoge la cámara a recuadro).
    public var hasBelowBackground: Bool
    /// Verdadero si hay cualquier medio o gráfico visible debajo de la cámara (se preserva detrás de tarjetas).
    public var hasBelowVisual: Bool

    /// Si no hay nada debajo de la cámara y arriba solo hay una capa de gráficos continua, se usa el paso rápido de 2 kernels.
    public var isSingleOverlayPass: Bool {
        guard belowCamera.isEmpty, aboveCamera.count == 1 else { return false }
        if case .graphics = aboveCamera[0] { return true }
        return false
    }

    public static func build(config: ConexCameraConfig, hasLegacyBed: Bool) -> SceneRenderPlan {
        let backToFront = SceneSourceStack.backToFront(order: config.sourceOrder, mediaSources: config.mediaSources)
        let mediaByID = Dictionary(config.mediaSources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let camIndex = backToFront.firstIndex(of: .camera) ?? 0
        let belowRaw = Array(backToFront[..<camIndex])
        let aboveRaw = camIndex + 1 < backToFront.count ? Array(backToFront[(camIndex + 1)...]) : []

        let belowSteps = group(layers: belowRaw, mediaByID: mediaByID)
        let hasCustomBg = belowRaw.contains { item in
            if case .media(let id) = item, let media = mediaByID[id], media.visible, media.placement == .background {
                return true
            }
            return false
        }
        let hasBelowVisual = !belowSteps.isEmpty
        let effectiveHasBed = hasLegacyBed || hasCustomBg
        let needsStageBg = !hasBelowVisual && !effectiveHasBed

        var aboveSteps = group(layers: aboveRaw, mediaByID: mediaByID)
        // Los marcos de diseño, el estadio (si aplica) y la tapa de cámara van justo encima del video de cámara.
        if let first = aboveSteps.first, case .graphics(let ls, _, _, let feat) = first {
            aboveSteps[0] = .graphics(layers: ls, includeStageBg: needsStageBg, includeCameraChrome: true, includeFeatured: feat)
        } else {
            aboveSteps.insert(.graphics(layers: [], includeStageBg: needsStageBg, includeCameraChrome: true, includeFeatured: false), at: 0)
        }

        // El comentario destacado siempre queda arriba de todo para leerse bien al aire.
        if config.featuredComment != nil {
            if let lastIdx = aboveSteps.indices.last,
               case .graphics(let ls, let bg, let chrome, _) = aboveSteps[lastIdx] {
                aboveSteps[lastIdx] = .graphics(layers: ls, includeStageBg: bg, includeCameraChrome: chrome, includeFeatured: true)
            } else {
                aboveSteps.append(.graphics(layers: [], includeStageBg: false, includeCameraChrome: false, includeFeatured: true))
            }
        }

        return SceneRenderPlan(
            belowCamera: belowSteps,
            aboveCamera: aboveSteps,
            hasBelowBackground: effectiveHasBed,
            hasBelowVisual: hasBelowVisual
        )
    }

    private static func group(layers: [SceneLayerID], mediaByID: [UUID: SceneMediaSource]) -> [SceneCompositeStep] {
        var steps: [SceneCompositeStep] = []
        var pendingGraphics: [SceneLayerID] = []

        func flushGraphics() {
            guard !pendingGraphics.isEmpty else { return }
            steps.append(.graphics(layers: pendingGraphics, includeStageBg: false, includeCameraChrome: false, includeFeatured: false))
            pendingGraphics.removeAll()
        }

        for item in layers {
            switch item {
            case .camera:
                continue
            case .media(let id):
                guard let media = mediaByID[id], media.visible, !media.path.isEmpty else { continue }
                flushGraphics()
                steps.append(.media(media))
            case .banner, .logo, .hashtag, .liveBadge, .chat, .nowPlaying:
                pendingGraphics.append(item)
            }
        }
        flushGraphics()
        return steps
    }
}

