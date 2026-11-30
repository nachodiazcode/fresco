import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Un lente como elipse girada.
/// Centro en coordenadas de textura (0...1, origen arriba a la izquierda).
/// Radios como fracción del alto de la imagen, para que no dependan del aspecto.
public struct LensEllipse: Equatable {
    public var cx: Float
    public var cy: Float
    public var rx: Float
    public var ry: Float

    public init(cx: Float, cy: Float, rx: Float, ry: Float) {
        self.cx = cx
        self.cy = cy
        self.rx = rx
        self.ry = ry
    }
}

public struct LensPair: Equatable {
    public var a: LensEllipse
    public var b: LensEllipse
    /// Inclinación de la línea de los ojos, en radianes, en espacio de textura.
    public var angle: Float

    public init(a: LensEllipse, b: LensEllipse, angle: Float) {
        self.a = a
        self.b = b
        self.angle = angle
    }
}

public enum LensGeometry {
    /// Ancho de medio lente respecto de la distancia entre ojos (lente ~50 mm, ojos ~63 mm), con margen para el borde suave.
    static let halfWidth: CGFloat = 0.65
    static let halfHeight: CGFloat = 0.50
    /// El ojo suele quedar un poco arriba del centro del lente.
    static let dropBelowEye: CGFloat = 0.05

    /// Puntos de los ojos tal como los da Vision en `pointsInImage`: píxeles, origen abajo a la izquierda.
    public static func lenses(leftEye: [CGPoint], rightEye: [CGPoint], width: Int, height: Int) -> LensPair? {
        guard !leftEye.isEmpty, !rightEye.isEmpty, width > 0, height > 0 else { return nil }
        let w = CGFloat(width)
        let h = CGFloat(height)

        // Espacio de trabajo: x e y divididos por el alto, y hacia abajo como la textura.
        func center(_ pts: [CGPoint]) -> CGPoint {
            var sx: CGFloat = 0
            var sy: CGFloat = 0
            for p in pts {
                sx += p.x
                sy += p.y
            }
            let n = CGFloat(pts.count)
            return CGPoint(x: (sx / n) / h, y: (h - sy / n) / h)
        }
        var p = center(leftEye)
        var q = center(rightEye)
        if p.x > q.x { swap(&p, &q) }

        let dx = q.x - p.x
        let dy = q.y - p.y
        let d = (dx * dx + dy * dy).squareRoot()
        // Menos de ~10 px entre ojos en 1080p: cara demasiado chica o detección rota.
        guard d > 0.009 else { return nil }
        let angle = atan2(dy, dx)

        // "Abajo" perpendicular a la línea de los ojos.
        let downX = -sin(angle) * d * dropBelowEye
        let downY = cos(angle) * d * dropBelowEye

        func ellipse(_ c: CGPoint) -> LensEllipse {
            LensEllipse(
                cx: Float((c.x + downX) * h / w),
                cy: Float(c.y + downY),
                rx: Float(d * halfWidth),
                ry: Float(d * halfHeight)
            )
        }
        return LensPair(a: ellipse(p), b: ellipse(q), angle: Float(angle))
    }
}

/// Busca los ojos con Vision unas diez veces por segundo, fuera del hilo de captura.
/// Entre detecciones, el shader usa una posición suavizada; si se pierde la cara, el efecto se apaga solo.
final class EyeTracker {
    private let queue = DispatchQueue(label: "fresco.eyes", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var lastRequest: CFAbsoluteTime = 0
    private var target: LensPair?
    private var lastSeen: CFAbsoluteTime = 0
    private var smoothed: LensPair?
    private var weight: Float = 0

    private let interval: CFAbsoluteTime = 0.1
    private let holdAfterLoss: CFAbsoluteTime = 0.6

    /// Pide una detección si toca y no hay otra en curso. No bloquea.
    func feed(_ buffer: CVPixelBuffer, now: CFAbsoluteTime) {
        lock.lock()
        if busy || now - lastRequest < interval {
            lock.unlock()
            return
        }
        busy = true
        lastRequest = now
        lock.unlock()

        queue.async { [weak self] in
            let found = Self.detect(buffer)
            guard let self else { return }
            self.lock.lock()
            if let found {
                self.target = found
                self.lastSeen = CFAbsoluteTimeGetCurrent()
            }
            self.busy = false
            self.lock.unlock()
        }
    }

    /// Avanza el suavizado un cuadro. Devuelve los lentes y cuánto aplicar (0...1).
    func step(now: CFAbsoluteTime) -> (LensPair, Float)? {
        lock.lock()
        defer { lock.unlock() }
        let visible = target != nil && now - lastSeen < holdAfterLoss
        if let target {
            if let s = smoothed {
                smoothed = Self.lerp(s, target, 0.3)
            } else {
                smoothed = target
            }
        }
        weight = visible ? min(1, weight + 0.12) : max(0, weight - 0.06)
        if weight <= 0 {
            smoothed = nil
            target = nil
            return nil
        }
        guard let smoothed else { return nil }
        return (smoothed, weight)
    }

    func reset() {
        lock.lock()
        target = nil
        smoothed = nil
        weight = 0
        lock.unlock()
    }

    private static func detect(_ buffer: CVPixelBuffer) -> LensPair? {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let faces = request.results ?? []
        guard let face = faces.max(by: {
            $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
        }),
              let landmarks = face.landmarks,
              let left = landmarks.leftEye,
              let right = landmarks.rightEye else { return nil }

        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let size = CGSize(width: w, height: h)
        return LensGeometry.lenses(
            leftEye: left.pointsInImage(imageSize: size),
            rightEye: right.pointsInImage(imageSize: size),
            width: w,
            height: h
        )
    }

    private static func lerp(_ a: LensPair, _ b: LensPair, _ t: Float) -> LensPair {
        func m(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
        func e(_ p: LensEllipse, _ q: LensEllipse) -> LensEllipse {
            LensEllipse(cx: m(p.cx, q.cx), cy: m(p.cy, q.cy), rx: m(p.rx, q.rx), ry: m(p.ry, q.ry))
        }
        return LensPair(a: e(a.a, b.a), b: e(a.b, b.b), angle: m(a.angle, b.angle))
    }
}
