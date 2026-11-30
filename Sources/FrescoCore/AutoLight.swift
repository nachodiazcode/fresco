import CoreVideo
import Foundation

/// "Luz automática" de la cámara: mira el brillo de la cara en la previa y ajusta la exposición del look.
/// Corre una sola vez al tocar el botón; no queda midiendo en segundo plano.
public enum AutoLight {
    /// Brillo que buscamos en la zona de la cara (0 a 1).
    public static let target: Float = 0.42
    public static let exposureRange: ClosedRange<Float> = -0.3...0.8

    public struct Result: Equatable, Sendable {
        public var exposure: Float
        /// Aunque suba al máximo no alcanza: falta luz en la pieza.
        public var limited: Bool
        /// Muy oscuro: conviene no hundir los negros ni oscurecer las esquinas.
        public var darkRoom: Bool
    }

    /// Brillo promedio (0 a 1) del centro del cuadro, donde suele estar la cara.
    /// Lee el plano Y de un NV12; si no es NV12, devuelve nil.
    public static func meanLuma(of buffer: CVPixelBuffer) -> Float? {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard fullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard width > 8, height > 8 else { return nil }
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let step = max(1, min(width, height) / 90)
        var sum = 0
        var count = 0
        for y in Swift.stride(from: height * 15 / 100, to: height * 75 / 100, by: step) {
            let row = pixels + y * stride
            for x in Swift.stride(from: width * 25 / 100, to: width * 75 / 100, by: step) {
                sum += Int(row[x])
                count += 1
            }
        }
        guard count > 0 else { return nil }
        let mean = Float(sum) / Float(count)
        let normalized = fullRange ? mean / 255 : (mean - 16) / 219
        return min(1, max(0, normalized))
    }

    /// El shader aplica la exposición como curva: salida = entrada ^ (1 − 0,48 · exposición).
    /// Con lo que se ve ahora y la exposición actual se despeja la que deja la cara en `target`.
    public static func exposure(current: Float, measured: Float) -> Result {
        let darkRoom = measured < 0.22
        let currentGamma = max(0.38, 1 - current * 0.48)
        let seen = min(0.98, max(0.005, measured))
        let input = pow(seen, 1 / currentGamma)
        let wantedGamma = log(target) / log(max(0.0001, min(0.999, input)))
        let raw = (1 - wantedGamma) / 0.48
        guard raw.isFinite else {
            return Result(exposure: current, limited: false, darkRoom: darkRoom)
        }
        let clamped = min(exposureRange.upperBound, max(exposureRange.lowerBound, raw))
        let rounded = (clamped * 100).rounded() / 100
        return Result(exposure: rounded, limited: raw > exposureRange.upperBound + 0.01, darkRoom: darkRoom)
    }
}
