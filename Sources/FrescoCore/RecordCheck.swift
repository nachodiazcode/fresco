import CoreMedia
import CoreVideo
import Foundation

/// Prueba de la grabación que parte con la transmisión ya andando: el MP4 tiene que empezar en un cuadro clave.
/// Se corre con `FrescoCheck --grabacion`. Devuelve la ruta del MP4 de prueba para revisarlo con ffprobe.
public enum RecordCheck {
    public static func run(width: Int = 1280, height: Int = 720, fps: Int = 60, seconds: Int = 4, startAt: Int = 30) -> String {
        guard let encoder = try? HardwareEncoder(width: width, height: height, fps: fps, bitrate: 4_500_000),
              let frames = LoopCheck.makeFrames(width: width, height: height, count: 8) else {
            return "no pude preparar el encoder"
        }
        let lock = NSLock()
        var recorder: MP4Recorder?
        var written = 0
        var keyframesSeen: [Int] = []
        encoder.onFrame = { frame in
            let index = Int((frame.pts.seconds * Double(fps)).rounded())
            lock.lock()
            if frame.keyframe { keyframesSeen.append(index) }
            let current = recorder
            lock.unlock()
            if let sample = frame.sample, let current {
                current.writeVideo(sample)
                lock.lock()
                written += 1
                lock.unlock()
            }
        }
        var path = ""
        for index in 0..<(fps * seconds) {
            if index == startAt {
                let fresh = MP4Recorder()
                guard let url = try? fresh.start(width: width, height: height) else { return "no pude crear el MP4" }
                path = url.path
                lock.lock()
                recorder = fresh
                lock.unlock()
            }
            let pts = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
            _ = encoder.encode(frames[index % frames.count], pts: pts, forceKeyframe: false, wait: true)
        }
        encoder.finish()
        Thread.sleep(forTimeInterval: 0.3)
        lock.lock()
        let done = recorder
        let keys = keyframesSeen
        let handed = written
        lock.unlock()
        done?.stop()
        Thread.sleep(forTimeInterval: 1.0)
        return "mp4: \(path)\ncuadros entregados desde el \(startAt): \(handed) · cuadros clave en: \(keys.map(String.init).joined(separator: ", "))"
    }
}
