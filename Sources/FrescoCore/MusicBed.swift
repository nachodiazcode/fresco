import AVFoundation
import Foundation

/// Pista de fondo. El archivo se decodifica en una cola aparte y el mezclador solo copia muestras ya listas.
final class MusicBed {
    private let queue = DispatchQueue(label: "fresco.music", qos: .userInitiated)
    private let lock = NSLock()
    private var ring: [Float] = []
    private var read = 0
    private var write = 0
    private var count = 0
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var looping = true
    private var filling = false
    private var stopped = false
    private let capacity = 48_000 * 2 * 3

    func load(_ url: URL, loop: Bool = true) {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.stopped = false
            self.looping = loop
            self.read = 0
            self.write = 0
            self.count = 0
            if self.ring.count != self.capacity {
                self.ring = [Float](repeating: 0, count: self.capacity)
            }
            self.lock.unlock()
            do {
                let audio = try AVAudioFile(forReading: url)
                guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false) else { return }
                self.file = audio
                self.converter = AVAudioConverter(from: audio.processingFormat, to: target)
                self.fill()
            } catch {
                self.file = nil
                self.converter = nil
            }
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        file = nil
        converter = nil
        count = 0
        read = 0
        write = 0
        lock.unlock()
    }

    /// Copiar `count` muestras estéreo intercaladas. Si todavía no hay audio, devuelve silencio.
    func pull(_ sampleCount: Int) -> [Float] {
        guard sampleCount > 0 else { return [] }
        lock.lock()
        var out = [Float](repeating: 0, count: sampleCount)
        let available = min(sampleCount, count)
        for i in 0..<available {
            out[i] = ring[read]
            read += 1
            if read >= ring.count { read = 0 }
        }
        if available < sampleCount && available >= 4 {
            // Desvanece suavemente los últimos cuadros disponibles para evitar clic en underrun.
            let framesAvail = available / 2
            let fadeFrames = min(framesAvail, 64)
            let startFrame = framesAvail - fadeFrames
            let denom = Float(max(fadeFrames, 1))
            for k in 0..<fadeFrames {
                let phase = Float(k + 1) / denom
                let gain = 0.5 * (1.0 + cos(Float.pi * phase))
                let idx = (startFrame + k) * 2
                out[idx] *= gain
                out[idx + 1] *= gain
            }
        }
        count -= available
        let shouldFill = !stopped && count < capacity / 2
        lock.unlock()
        if shouldFill {
            queue.async { [weak self] in self?.fill() }
        }
        return out
    }

    private func fill() {
        lock.lock()
        if filling || stopped {
            lock.unlock()
            return
        }
        filling = true
        let audio = file
        let conv = converter
        lock.unlock()
        guard let audio, let conv,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false) else {
            lock.lock()
            filling = false
            lock.unlock()
            return
        }
        var guardLoops = 0
        while guardLoops < 8 {
            guardLoops += 1
            lock.lock()
            let room = capacity - count
            let halted = stopped
            lock.unlock()
            if halted || room < 4096 { break }
            let srcRate = max(audio.processingFormat.sampleRate, 8_000)
            let ratio = 48_000.0 / srcRate
            let maxOutFrames = max(512, (room / 2) - 64)
            let inFrames = AVAudioFrameCount(max(256, min(8192, Int(floor(Double(maxOutFrames) / max(ratio, 1.0))))))
            let outCapacity = AVAudioFrameCount(ceil(Double(inFrames) * ratio)) + 64
            guard let input = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: inFrames),
                  let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else { break }
            do {
                try audio.read(into: input, frameCount: inFrames)
            } catch {
                if !rewind(audio) { break }
                continue
            }
            if input.frameLength == 0 {
                if !rewind(audio) { break }
                continue
            }
            var given = false
            var error: NSError?
            conv.convert(to: output, error: &error) { _, status in
                if given {
                    status.pointee = .noDataNow
                    return nil
                }
                given = true
                status.pointee = .haveData
                return input
            }
            if error != nil || output.frameLength == 0 { break }
            guard let left = output.floatChannelData?[0], let right = output.floatChannelData?[1] else { break }
            let n = Int(output.frameLength)
            lock.lock()
            let canWrite = min(n, max(0, (capacity - count) / 2))
            for i in 0..<canWrite {
                ring[write] = left[i]
                write += 1
                if write >= ring.count { write = 0 }
                ring[write] = right[i]
                write += 1
                if write >= ring.count { write = 0 }
            }
            count += canWrite * 2
            lock.unlock()
        }
        lock.lock()
        filling = false
        lock.unlock()
    }

    private func rewind(_ audio: AVAudioFile) -> Bool {
        lock.lock()
        let loop = looping
        lock.unlock()
        guard loop else { return false }
        audio.framePosition = 0
        return true
    }
}
