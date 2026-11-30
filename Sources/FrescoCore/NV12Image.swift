import CoreGraphics
import CoreVideo
import ImageIO
import VideoToolbox

/// Convierte una foto o un JPEG del invitado a NV12 con superficie de Metal.
/// Una sola sesión de transferencia, reutilizada, para no crear objetos en cada cuadro.
public final class NV12Converter {
    private var transfer: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var poolW = 0
    private var poolH = 0

    public init() {}

    public func jpeg(_ data: Data, maxEdge: Int) -> CVPixelBuffer? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return make(from: image, maxEdge: maxEdge)
    }

    public func file(_ url: URL, maxEdge: Int) -> CVPixelBuffer? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return make(from: image, maxEdge: maxEdge)
    }

    public func bgra(_ source: CVPixelBuffer, maxEdge: Int) -> CVPixelBuffer? {
        let sw = CVPixelBufferGetWidth(source)
        let sh = CVPixelBufferGetHeight(source)
        let fitted = Self.evenFit(width: sw, height: sh, maxEdge: maxEdge)
        guard ensurePool(width: fitted.width, height: fitted.height),
              let destination = makeOutput() else { return nil }
        if transfer == nil {
            var session: VTPixelTransferSession?
            guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session) == noErr,
                  let session else { return nil }
            transfer = session
        }
        guard let transfer else { return nil }
        return VTPixelTransferSessionTransferImage(transfer, from: source, to: destination) == noErr ? destination : nil
    }

    public func make(from image: CGImage, maxEdge: Int) -> CVPixelBuffer? {
        let fitted = Self.evenFit(width: image.width, height: image.height, maxEdge: maxEdge)
        let w = fitted.width
        let h = fitted.height
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var bgra: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &bgra) == kCVReturnSuccess,
              let bgra else { return nil }
        CVPixelBufferLockBaseAddress(bgra, [])
        defer { CVPixelBufferUnlockBaseAddress(bgra, []) }
        guard let base = CVPixelBufferGetBaseAddress(bgra) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(bgra)
        let color = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: base,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: row,
            space: color,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.interpolationQuality = CGInterpolationQuality.medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return self.bgra(bgra, maxEdge: maxEdge)
    }

    public static func evenFit(width: Int, height: Int, maxEdge: Int) -> (width: Int, height: Int) {
        let edge = max(width, height)
        let scale = edge > maxEdge && edge > 0 ? Double(maxEdge) / Double(edge) : 1
        let w = max(2, Int((Double(width) * scale).rounded(.down)) & ~1)
        let h = max(2, Int((Double(height) * scale).rounded(.down)) & ~1)
        return (w, h)
    }

    private func ensurePool(width: Int, height: Int) -> Bool {
        if pool != nil, poolW == width, poolH == height { return true }
        let poolAttrs: [CFString: Any] = [kCVPixelBufferPoolMinimumBufferCountKey: 3]
        let bufferAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: NSNumber(value: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var created: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, bufferAttrs as CFDictionary, &created) == kCVReturnSuccess,
              let created else { return false }
        pool = created
        poolW = width
        poolH = height
        return true
    }

    private func makeOutput() -> CVPixelBuffer? {
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }
}
