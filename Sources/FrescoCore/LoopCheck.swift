import CoreMedia
import CoreVideo
import Foundation

/// Prueba de punta a punta sin cámara: encoder de hardware real → bus → RTMP real hacia un servidor.
/// Mide cuánto tarda el encoder en devolver cada cuadro y cuánto espera cada cuadro en la cola antes de salir por la red.
/// Se corre con `FrescoCheck --rtmp rtmp://127.0.0.1:1935/live clave [segundos]`.
public enum LoopCheck {
    public static func run(server: String, key: String, seconds: Double = 8, width: Int = 1280, height: Int = 720, fps: Int = 60) -> String {
        guard let target = parseTarget(server: server, streamKey: key) else { return "destino inválido" }
        guard let encoder = try? HardwareEncoder(width: width, height: height, fps: fps, bitrate: 4_500_000) else {
            return "el encoder de hardware no arrancó"
        }
        guard let frames = makeFrames(width: width, height: height, count: 8) else { return "no pude crear cuadros de prueba" }

        let bus = MediaBus()
        bus.publish(MediaTag(
            kind: .script,
            timestamp: 0,
            payload: FLVFile.metadata(width: width, height: height, fps: fps, videoBitrate: 4_500_000, audioBitrate: 0),
            keyframe: false
        ))
        let lock = NSLock()
        var submitted: [Int: CFAbsoluteTime] = [:]
        var encodeDelays: [Double] = []
        var sentHeader = false
        var keyframes = 0
        var forceNext = true
        encoder.onFrame = { frame in
            let now = CFAbsoluteTimeGetCurrent()
            let index = Int((frame.pts.seconds * Double(fps)).rounded())
            lock.lock()
            if let start = submitted.removeValue(forKey: index) { encodeDelays.append((now - start) * 1000) }
            if frame.keyframe { keyframes += 1 }
            let first = !sentHeader
            sentHeader = true
            lock.unlock()
            let dts = UInt32(max(0, frame.dts.seconds * 1000))
            let cts = Int(frame.pts.seconds * 1000) - Int(dts)
            let tag = MediaTag(
                kind: .video,
                timestamp: dts,
                payload: FLVVideo.packet(avcc: frame.avcc, keyframe: frame.keyframe, compositionTime: cts),
                keyframe: frame.keyframe
            )
            if first, let format = frame.format, let header = FLVVideo.sequenceHeader(from: format) {
                bus.publishVideo(header: MediaTag(kind: .videoHeader, timestamp: 0, payload: header, keyframe: true), frame: tag)
            } else {
                bus.publish(tag)
            }
        }

        let connection = RTMPConnection(name: "prueba", target: target, bus: bus)
        var phases: [String] = []
        connection.onPhase = { phase in
            lock.lock()
            if phases.last != phase.label { phases.append(phase.label) }
            lock.unlock()
        }
        connection.onKeyframe = {
            lock.lock()
            forceNext = true
            lock.unlock()
        }
        connection.start()
        let deadline = Date().addingTimeInterval(10)
        while connection.phase != .publishing && Date() < deadline {
            if case .failed = connection.phase { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard connection.phase == .publishing else {
            connection.stop()
            encoder.finish()
            return "no llegó a publicar: \(phases.joined(separator: " → "))"
        }

        let total = Int(seconds * Double(fps))
        let start = CFAbsoluteTimeGetCurrent()
        for index in 0..<total {
            let due = start + Double(index) / Double(fps)
            let wait = due - CFAbsoluteTimeGetCurrent()
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            lock.lock()
            submitted[index] = CFAbsoluteTimeGetCurrent()
            let force = forceNext
            forceNext = false
            lock.unlock()
            let pts = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
            _ = encoder.encode(frames[index % frames.count], pts: pts, forceKeyframe: force, wait: false)
        }
        encoder.finish()
        Thread.sleep(forTimeInterval: 0.5)
        let send = connection.sendDelay()
        connection.stop()

        lock.lock()
        let delays = encodeDelays.sorted()
        let keys = keyframes
        let path = phases.joined(separator: " → ")
        lock.unlock()
        let avgEncode = delays.isEmpty ? 0 : delays.reduce(0, +) / Double(delays.count)
        let p95 = delays.isEmpty ? 0 : delays[min(delays.count - 1, Int(Double(delays.count) * 0.95))]
        return [
            "destino: \(target.host):\(target.port)/\(target.app)",
            "fases: \(path)",
            "cuadros: \(delays.count)/\(total) a \(fps) fps · keyframes \(keys)",
            String(format: "encoder: %.1f ms promedio · p95 %.1f ms · máx %.1f ms", avgEncode, p95, delays.last ?? 0),
            String(format: "cola de envío: %.1f ms promedio · máx %.1f ms (%d tags)", send.avgMs, send.maxMs, send.samples),
        ].joined(separator: "\n")
    }

    /// Cuadros NV12 con una franja que se mueve, para que el encoder no reciba siempre lo mismo.
    static func makeFrames(width: Int, height: Int, count: Int) -> [CVPixelBuffer]? {
        var out: [CVPixelBuffer] = []
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        for n in 0..<count {
            var buffer: CVPixelBuffer?
            guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &buffer) == kCVReturnSuccess,
                  let buffer else { return nil }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let y = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self) {
                let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                let band = width / count
                for row in 0..<height {
                    for col in 0..<width {
                        y[row * stride + col] = (col / max(band, 1)) == n ? 235 : UInt8(16 + (row + col) % 64)
                    }
                }
            }
            if let uv = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
                memset(uv, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            out.append(buffer)
        }
        return out
    }
}
