import AudioToolbox
import AVFoundation
import CFrescoAtomics
import CoreAudio
import CoreMedia
import Foundation
import os

/// Candado rápido de baja sobrecarga para proteger accesos muy breves por canal.
final class FastLock {
    private let raw: UnsafeMutablePointer<os_unfair_lock>

    init() {
        raw = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        raw.initialize(to: os_unfair_lock())
    }

    deinit {
        raw.deallocate()
    }

    @inline(__always)
    func lock() {
        os_unfair_lock_lock(raw)
    }

    @inline(__always)
    func unlock() {
        os_unfair_lock_unlock(raw)
    }
}

/// Anillo SPSC (un productor, un consumidor) 100 % sin candados (wait-free) para hilos
/// de tiempo real de CoreAudio: cero bloqueos, cero asignaciones y cero descartes por `trylock`.
public final class LockFreeAudioRing {
    public let capacityFrames: Int
    private let mask: Int
    private let storage: UnsafeMutableBufferPointer<Float>
    private let writeIndex: UnsafeMutablePointer<FrescoAtomicI64>
    private let readIndex: UnsafeMutablePointer<FrescoAtomicI64>
    private let droppedCounter: UnsafeMutablePointer<FrescoAtomicI64>

    public init(capacityFrames: Int = 16384) {
        var pow2 = 1024
        let target = max(capacityFrames, 1024)
        while pow2 < target { pow2 <<= 1 }
        self.capacityFrames = pow2
        self.mask = pow2 - 1
        self.storage = UnsafeMutableBufferPointer<Float>.allocate(capacity: pow2 * 2)
        self.storage.initialize(repeating: 0)
        self.writeIndex = UnsafeMutablePointer<FrescoAtomicI64>.allocate(capacity: 1)
        self.readIndex = UnsafeMutablePointer<FrescoAtomicI64>.allocate(capacity: 1)
        self.droppedCounter = UnsafeMutablePointer<FrescoAtomicI64>.allocate(capacity: 1)
        fresco_atomic_i64_init(self.writeIndex, 0)
        fresco_atomic_i64_init(self.readIndex, 0)
        fresco_atomic_i64_init(self.droppedCounter, 0)
    }

    deinit {
        storage.deallocate()
        writeIndex.deallocate()
        readIndex.deallocate()
        droppedCounter.deallocate()
    }

    public var availableFrames: Int {
        let w = fresco_atomic_i64_load_acquire(writeIndex)
        let r = fresco_atomic_i64_load_acquire(readIndex)
        return max(0, Int(w - r))
    }

    public var droppedFrames: Int64 {
        fresco_atomic_i64_load_acquire(droppedCounter)
    }

    @discardableResult
    public func write(_ interleaved: [Float]) -> Int {
        let frames = interleaved.count / 2
        guard frames > 0 else { return 0 }
        return interleaved.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return 0 }
            return write(base, frames: frames)
        }
    }

    @discardableResult
    public func write(_ src: UnsafePointer<Float>, frames: Int) -> Int {
        guard frames > 0 else { return 0 }
        let w = fresco_atomic_i64_load_relaxed(writeIndex)
        let r = fresco_atomic_i64_load_acquire(readIndex)
        let used = Int(w - r)
        let free = max(0, capacityFrames - used)
        let toWrite = min(frames, free)
        if toWrite < frames {
            _ = fresco_atomic_i64_fetch_add(droppedCounter, Int64(frames - toWrite))
        }
        guard toWrite > 0 else { return 0 }
        let writePos = Int(w) & mask
        let firstPart = min(toWrite, capacityFrames - writePos)
        storage.baseAddress!.advanced(by: writePos * 2).update(from: src, count: firstPart * 2)
        let secondPart = toWrite - firstPart
        if secondPart > 0 {
            storage.baseAddress!.update(from: src.advanced(by: firstPart * 2), count: secondPart * 2)
        }
        fresco_atomic_i64_store_release(writeIndex, w + Int64(toWrite))
        return toWrite
    }

    @discardableResult
    public func read(into dest: UnsafeMutablePointer<Float>, maxFrames: Int) -> Int {
        guard maxFrames > 0 else { return 0 }
        let r = fresco_atomic_i64_load_relaxed(readIndex)
        let w = fresco_atomic_i64_load_acquire(writeIndex)
        let avail = Int(w - r)
        let toRead = min(maxFrames, avail)
        guard toRead > 0 else { return 0 }
        let readPos = Int(r) & mask
        let firstPart = min(toRead, capacityFrames - readPos)
        dest.update(from: storage.baseAddress!.advanced(by: readPos * 2), count: firstPart * 2)
        let secondPart = toRead - firstPart
        if secondPart > 0 {
            dest.advanced(by: firstPart * 2).update(from: storage.baseAddress!, count: secondPart * 2)
        }
        fresco_atomic_i64_store_release(readIndex, r + Int64(toRead))
        return toRead
    }

    /// Solo desde el hilo consumidor: descarta lo pendiente sin bloquear al productor.
    public func discardAll() {
        let w = fresco_atomic_i64_load_acquire(writeIndex)
        fresco_atomic_i64_store_release(readIndex, w)
    }

    /// Solo cuando productor y consumidor están detenidos.
    public func resetStopped() {
        fresco_atomic_i64_store_release(readIndex, 0)
        fresco_atomic_i64_store_release(writeIndex, 0)
        fresco_atomic_i64_store_release(droppedCounter, 0)
    }
}

enum PCM {
    static func sampleRate(of sample: CMSampleBuffer) -> Double? {
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return nil }
        return asbd.mSampleRate > 0 ? asbd.mSampleRate : nil
    }

    static func stereoFloat(from sample: CMSampleBuffer) -> [Float]? {
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return nil }
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0 else { return nil }
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let isInt16 = !isFloat && asbd.mBitsPerChannel == 16
        let isInt32 = !isFloat && asbd.mBitsPerChannel == 32
        guard isFloat || isInt16 || isInt32 else { return nil }
        let channels = Int(asbd.mChannelsPerFrame)
        guard channels >= 1 else { return nil }
        var listSize = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sample, bufferListSizeNeededOut: &listSize, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil
        )
        guard listSize > 0 else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: listSize, alignment: 16)
        defer { raw.deallocate() }
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sample, bufferListSizeNeededOut: nil,
            bufferListOut: raw.assumingMemoryBound(to: AudioBufferList.self),
            bufferListSize: listSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &block
        )
        guard status == noErr else { return nil }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        guard let first = buffers.first?.mData else { return nil }
        var out = [Float](repeating: 0, count: frames * 2)
        let planar = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        if isFloat {
            if planar {
                let left = first.assumingMemoryBound(to: Float.self)
                let right = (channels >= 2 && buffers.count > 1 ? buffers[1].mData : first)!.assumingMemoryBound(to: Float.self)
                for index in 0..<frames {
                    let l = left[index]
                    let r = right[index]
                    out[index * 2] = l.isFinite ? l : 0
                    out[index * 2 + 1] = r.isFinite ? r : 0
                }
            } else if channels == 2 {
                let src = first.assumingMemoryBound(to: Float.self)
                for index in 0..<(frames * 2) {
                    let s = src[index]
                    out[index] = s.isFinite ? s : 0
                }
            } else {
                let src = first.assumingMemoryBound(to: Float.self)
                for index in 0..<frames {
                    let l = src[index * channels]
                    let r = channels >= 2 ? src[index * channels + 1] : l
                    out[index * 2] = l.isFinite ? l : 0
                    out[index * 2 + 1] = r.isFinite ? r : 0
                }
            }
        } else if isInt16 {
            let scale: Float = 1.0 / 32768.0
            if planar {
                let left = first.assumingMemoryBound(to: Int16.self)
                let right = (channels >= 2 && buffers.count > 1 ? buffers[1].mData : first)!.assumingMemoryBound(to: Int16.self)
                for index in 0..<frames {
                    out[index * 2] = Float(left[index]) * scale
                    out[index * 2 + 1] = Float(right[index]) * scale
                }
            } else {
                let src = first.assumingMemoryBound(to: Int16.self)
                for index in 0..<frames {
                    let l = Float(src[index * channels]) * scale
                    let r = channels >= 2 ? Float(src[index * channels + 1]) * scale : l
                    out[index * 2] = l
                    out[index * 2 + 1] = r
                }
            }
        } else {
            let scale: Float = 1.0 / 2_147_483_648.0
            if planar {
                let left = first.assumingMemoryBound(to: Int32.self)
                let right = (channels >= 2 && buffers.count > 1 ? buffers[1].mData : first)!.assumingMemoryBound(to: Int32.self)
                for index in 0..<frames {
                    out[index * 2] = Float(left[index]) * scale
                    out[index * 2 + 1] = Float(right[index]) * scale
                }
            } else {
                let src = first.assumingMemoryBound(to: Int32.self)
                for index in 0..<frames {
                    let l = Float(src[index * channels]) * scale
                    let r = channels >= 2 ? Float(src[index * channels + 1]) * scale : l
                    out[index * 2] = l
                    out[index * 2 + 1] = r
                }
            }
        }
        return out
    }
}

/// Conversor de frecuencia persistente hacia 48 kHz estéreo Float32 intercalado.
/// Mantiene el estado del filtro polifásico y reutiliza buffers entre callbacks para evitar asignaciones y chasquidos.
public final class StereoResampler {
    private let targetRate: Double
    private let targetFormat: AVAudioFormat
    private var sourceRate: Double = 0
    private var sourceFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var cachedInput: AVAudioPCMBuffer?
    private var cachedOutput: AVAudioPCMBuffer?

    public init(targetRate: Double = 48_000) {
        self.targetRate = targetRate
        self.targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 2, interleaved: false)!
    }

    public func reset() {
        converter?.reset()
    }

    public func process(_ interleaved: [Float], sampleRate: Double) -> [Float] {
        guard !interleaved.isEmpty, sampleRate > 0 else { return [] }
        if abs(sampleRate - targetRate) < 1.0 {
            return interleaved
        }
        let inFrames = interleaved.count / 2
        guard inFrames > 0 else { return [] }

        if converter == nil || abs(sourceRate - sampleRate) >= 1.0 {
            guard let srcFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false),
                  let conv = AVAudioConverter(from: srcFmt, to: targetFormat) else {
                return interleaved
            }
            conv.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            sourceRate = sampleRate
            sourceFormat = srcFmt
            converter = conv
            cachedInput = nil
            cachedOutput = nil
        }

        guard let srcFmt = sourceFormat, let conv = converter else {
            return interleaved
        }
        let inCap = AVAudioFrameCount(inFrames)
        let inputBuffer: AVAudioPCMBuffer
        if let existing = cachedInput, existing.frameCapacity >= inCap {
            inputBuffer = existing
        } else {
            let allocCap = max(inCap, 2048)
            guard let created = AVAudioPCMBuffer(pcmFormat: srcFmt, frameCapacity: allocCap) else {
                return interleaved
            }
            cachedInput = created
            inputBuffer = created
        }
        inputBuffer.frameLength = inCap
        if let ch = inputBuffer.floatChannelData {
            let l = ch[0]
            let r = ch[1]
            for i in 0..<inFrames {
                l[i] = interleaved[i * 2]
                r[i] = interleaved[i * 2 + 1]
            }
        }

        let ratio = targetRate / sampleRate
        let outCap = AVAudioFrameCount(ceil(Double(inFrames) * ratio)) + 64
        let outputBuffer: AVAudioPCMBuffer
        if let existing = cachedOutput, existing.frameCapacity >= outCap {
            outputBuffer = existing
        } else {
            let allocCap = max(outCap, 2048)
            guard let created = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: allocCap) else {
                return interleaved
            }
            cachedOutput = created
            outputBuffer = created
        }
        outputBuffer.frameLength = 0

        var supplied = false
        var error: NSError?
        conv.convert(to: outputBuffer, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return inputBuffer
        }

        let outFrames = Int(outputBuffer.frameLength)
        guard error == nil, outFrames > 0, let outCh = outputBuffer.floatChannelData else { return [] }
        let outL = outCh[0]
        let outR = outCh[1]
        var result = [Float](repeating: 0, count: outFrames * 2)
        for i in 0..<outFrames {
            result[i * 2] = outL[i]
            result[i * 2 + 1] = outR[i]
        }
        return result
    }
}

/// Convierte un CMSampleBuffer a estéreo 48 kHz Float32, remuestreando solo si el dispositivo entrega otra tasa.
final class SampleBufferPCMConverter {
    private let lock = NSLock()
    private let resampler = StereoResampler(targetRate: 48_000)

    func convert(_ sample: CMSampleBuffer) -> [Float]? {
        guard let pcm = PCM.stereoFloat(from: sample) else { return nil }
        guard let rate = PCM.sampleRate(of: sample), abs(rate - 48_000) >= 1.0 else {
            return pcm
        }
        lock.lock()
        let resampled = resampler.process(pcm, sampleRate: rate)
        lock.unlock()
        return resampled.isEmpty ? nil : resampled
    }

    func reset() {
        lock.lock()
        resampler.reset()
        lock.unlock()
    }
}

/// Buffer circular estéreo elástico anti-saltones:
/// - Controlador PI + zona elástica que absorbe deriva de reloj y ráfagas sin saltar muestras ni vaciarse.
/// - Interpolación cúbica Catmull-Rom (4 puntos) para preservar agudos limpios al compensar velocidad.
/// - Protección contra falsos underruns (jamás corta cuando hay cuadros suficientes) y recuperación rápida
///   con curvas cosenoidales (Hann) para eliminar tanto chasquidos como silencios largos.
public final class AudioChannelBuffer {
    public let capacityFrames: Int
    public let targetFrames: Int
    public let maxFrames: Int
    private let fadeInFrames: Int
    private let crossfadeFrames = 256

    private let storage: UnsafeMutableBufferPointer<Float>
    private let xfadeOld: UnsafeMutableBufferPointer<Float>

    private var readFrame = 0
    private var writeFrame = 0
    public private(set) var availableFrames = 0
    public private(set) var underrunCount = 0
    public private(set) var overflowJumpCount = 0
    private var priming = true
    private var recovering = false
    private var avgFill: Double = 0
    private var driftIntegral: Double = 0
    private var fracPhase: Double = 0
    private var prevL: Float = 0
    private var prevR: Float = 0
    private var fadeInRemaining = 0
    private var fadeInTotal = 1
    private var pendingCrossfade = 0
    private var crossfadeOffset = 0

    public var isIdle: Bool {
        (priming || recovering) && availableFrames == 0 && pendingCrossfade == 0
    }

    public init(
        capacityFrames: Int = 12288,
        targetFrames: Int = 3072,
        maxFrames: Int = 9216,
        fadeInFrames: Int = 192
    ) {
        self.capacityFrames = max(capacityFrames, 2048)
        self.targetFrames = min(max(targetFrames, 512), self.capacityFrames / 2)
        self.maxFrames = min(max(maxFrames, self.targetFrames + 1024), self.capacityFrames - 256)
        self.fadeInFrames = max(fadeInFrames, 16)
        self.storage = UnsafeMutableBufferPointer<Float>.allocate(capacity: self.capacityFrames * 2)
        self.storage.initialize(repeating: 0)
        self.xfadeOld = UnsafeMutableBufferPointer<Float>.allocate(capacity: crossfadeFrames * 2)
        self.xfadeOld.initialize(repeating: 0)
        self.avgFill = Double(self.targetFrames)
    }

    deinit {
        storage.deallocate()
        xfadeOld.deallocate()
    }

    public func reset() {
        readFrame = 0
        writeFrame = 0
        availableFrames = 0
        priming = true
        recovering = false
        avgFill = Double(targetFrames)
        driftIntegral = 0
        fracPhase = 0
        prevL = 0
        prevR = 0
        fadeInRemaining = 0
        pendingCrossfade = 0
        crossfadeOffset = 0
    }

    public func push(_ interleaved: [Float]) {
        let frames = interleaved.count / 2
        guard frames > 0 else { return }
        interleaved.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            push(base, frames: frames)
        }
    }

    public func push(_ src: UnsafePointer<Float>, frames rawFrames: Int) {
        guard rawFrames > 0 else { return }
        var sourcePtr = src
        var frames = rawFrames

        // Si entra un bloque gigantesco más grande que toda la capacidad, nos quedamos con la cola reciente.
        if frames >= capacityFrames {
            let skip = frames - (capacityFrames - 1)
            sourcePtr = sourcePtr.advanced(by: skip * 2)
            frames = capacityFrames - 1
            if !priming && !recovering && pendingCrossfade == 0 && availableFrames >= crossfadeFrames {
                captureCrossfadeOld()
                pendingCrossfade = crossfadeFrames
                crossfadeOffset = 0
            }
            readFrame = 0
            writeFrame = 0
            availableFrames = 0
            fracPhase = 0
            prevL = 0
            prevR = 0
            driftIntegral = 0
            overflowJumpCount += 1
        }

        // Si el nuevo bloque supera la capacidad física del anillo, avanzamos con crossfade cosenoidal.
        if availableFrames + frames > capacityFrames {
            let desiredKeep = max(0, min(targetFrames, capacityFrames - frames))
            if !priming && !recovering && pendingCrossfade == 0 && availableFrames >= crossfadeFrames {
                captureCrossfadeOld()
                pendingCrossfade = crossfadeFrames
                crossfadeOffset = 0
            }
            let drop = max(0, availableFrames - desiredKeep)
            if drop > 0 {
                let lastDropped = (readFrame + drop - 1) % capacityFrames
                prevL = storage[lastDropped * 2]
                prevR = storage[lastDropped * 2 + 1]
                readFrame = (readFrame + drop) % capacityFrames
                availableFrames -= drop
                overflowJumpCount += 1
            }
            fracPhase = 0
            avgFill = Double(availableFrames + frames)
        }

        let firstPart = min(frames, capacityFrames - writeFrame)
        storage.baseAddress!.advanced(by: writeFrame * 2).update(from: sourcePtr, count: firstPart * 2)
        let secondPart = frames - firstPart
        if secondPart > 0 {
            storage.baseAddress!.update(from: sourcePtr.advanced(by: firstPart * 2), count: secondPart * 2)
        }
        writeFrame = (writeFrame + frames) % capacityFrames
        availableFrames += frames
    }

    public func read(frames needed: Int) -> [Float] {
        guard needed > 0 else { return [] }
        var out = [Float](repeating: 0, count: needed * 2)
        out.withUnsafeMutableBufferPointer { dst in
            if let base = dst.baseAddress {
                read(frames: needed, into: base)
            }
        }
        return out
    }

    public func read(frames needed: Int, into dest: UnsafeMutablePointer<Float>) {
        guard needed > 0 else { return }
        let totalFloats = needed * 2

        if priming {
            if availableFrames < targetFrames {
                dest.initialize(repeating: 0, count: totalFloats)
                return
            }
            priming = false
            recovering = false
            avgFill = Double(availableFrames)
            driftIntegral = 0
            fracPhase = 0
            prevL = 0
            prevR = 0
            fadeInRemaining = fadeInFrames
            fadeInTotal = fadeInFrames
        } else if recovering {
            // Recuperación rápida tras un corte real: retoma a medio colchón y el control elástico
            // vuelve a llenar hasta targetFrames de forma imperceptible (evita huecos de 64–85 ms).
            let resumeFrames = min(targetFrames, max(needed + 256, targetFrames / 2))
            if availableFrames < resumeFrames {
                dest.initialize(repeating: 0, count: totalFloats)
                return
            }
            recovering = false
            avgFill = Double(availableFrames)
            fracPhase = 0
            prevL = 0
            prevR = 0
            fadeInRemaining = fadeInFrames
            fadeInTotal = fadeInFrames
        }

        // Solo ante una ráfaga extrema (p. ej. congelamiento del sistema >190 ms) recortamos parcialmente
        // con crossfade cosenoidal, dejando que el control elástico termine de drenar suavemente.
        if availableFrames > maxFrames {
            let softTarget = min(maxFrames - needed, targetFrames + (maxFrames - targetFrames) / 3)
            let drop = max(0, availableFrames - max(targetFrames, softTarget))
            if drop > 0 {
                if pendingCrossfade == 0 && availableFrames >= crossfadeFrames {
                    captureCrossfadeOld()
                    pendingCrossfade = crossfadeFrames
                    crossfadeOffset = 0
                }
                let lastDropped = (readFrame + drop - 1) % capacityFrames
                prevL = storage[lastDropped * 2]
                prevR = storage[lastDropped * 2 + 1]
                readFrame = (readFrame + drop) % capacityFrames
                availableFrames -= drop
                fracPhase = 0
                avgFill = Double(availableFrames)
                overflowJumpCount += 1
            }
        }

        // Controlador PI + zona elástica: absorbe deriva de reloj USB/CoreAudio y ráfagas sin saltar.
        avgFill = avgFill * 0.88 + Double(availableFrames) * 0.12
        let error = avgFill - Double(targetFrames)
        let deadband = Double(max(256, targetFrames / 6))
        if abs(error) > 128.0 {
            driftIntegral = max(-0.003, min(0.003, driftIntegral + error * 1e-8))
        }

        var rateAdjust: Double
        if error > deadband {
            rateAdjust = min(0.006, (error - deadband) / 80_000.0) + max(0.0, driftIntegral)
        } else if error < -deadband {
            rateAdjust = -min(0.006, (-error - deadband) / 80_000.0) + min(0.0, driftIntegral)
        } else {
            rateAdjust = abs(driftIntegral) >= 0.00005 ? driftIntegral : 0.0
        }

        // Zona elástica alta: si una ráfaga empuja el llenado pasado el punto medio entre target y max,
        // acelera suavemente hasta +2,0 % para drenar sin tocar nunca la pared de maxFrames.
        let highZoneStart = targetFrames + (maxFrames - targetFrames) / 2
        if availableFrames > highZoneStart {
            let span = Double(max(1, maxFrames - highZoneStart))
            let u = min(1.0, Double(availableFrames - highZoneStart) / span)
            rateAdjust = max(rateAdjust, 0.006 + 0.014 * u)
        }

        // Zona elástica baja: jamás acelerar cuando hay pocos cuadros; frenar suavemente hasta -1,5 %
        // para reconstruir el colchón antes de acercarse a un underrun.
        let lowZoneStart = max(needed + 384, targetFrames / 2)
        if availableFrames < lowZoneStart {
            let span = Double(max(1, lowZoneStart - needed))
            let u = min(1.0, max(0.0, Double(lowZoneStart - availableFrames) / span))
            rateAdjust = min(rateAdjust, -(0.004 + 0.011 * u))
        }

        let step = 1.0 + rateAdjust
        let endPos = fracPhase + Double(needed) * step
        let consumedIfNormal = Int(endPos)
        let maxIndexRead = Int(fracPhase + Double(needed - 1) * step)
        let minRequiredCubic = max(consumedIfNormal, maxIndexRead + 3)

        if step == 1.0 && fracPhase < 1e-4 && availableFrames >= needed {
            fracPhase = 0
            copyDirect(frames: needed, into: dest)
        } else if availableFrames >= minRequiredCubic {
            readCubic(frames: needed, step: step, endPos: endPos, consumed: consumedIfNormal, into: dest)
        } else if availableFrames >= needed {
            // Protección anti-falso-underrun: hay al menos `needed` cuadros reales disponibles,
            // nunca silenciamos ni disparamos recovery por pedir 1–3 cuadros extra de lookahead.
            if availableFrames >= needed + 1 && fracPhase >= 1e-4 {
                let linEnd = fracPhase + Double(needed)
                let linConsumed = Int(linEnd)
                let linMax = Int(fracPhase + Double(needed - 1)) + 1
                if availableFrames >= max(linConsumed, linMax + 1) {
                    readLinear(frames: needed, step: 1.0, endPos: linEnd, consumed: linConsumed, into: dest)
                } else {
                    fracPhase = 0
                    copyDirect(frames: needed, into: dest)
                }
            } else {
                fracPhase = 0
                copyDirect(frames: needed, into: dest)
            }
        } else if availableFrames >= 64 && (needed - availableFrames) <= 16 {
            // Micro-faltante de ≤16 cuadros (~0,33 ms): estiramiento lineal suave (<1,6 %)
            // sin cortar a silencio ni abrir un hueco de recuperación.
            let maxSpan = max(1.0, Double(availableFrames - 1) - fracPhase)
            let microStep = max(0.95, min(1.0, maxSpan / Double(needed)))
            let microEnd = fracPhase + Double(needed) * microStep
            let microConsumed = min(availableFrames - 1, Int(microEnd))
            readLinear(frames: needed, step: microStep, endPos: microEnd, consumed: microConsumed, into: dest)
        } else {
            // Underrun real (ej. desconexión o pausa larga del USB): fade-out cosenoidal limpio a cero.
            let avail = min(needed, availableFrames)
            if avail > 0 {
                let firstPart = min(avail, capacityFrames - readFrame)
                dest.update(from: storage.baseAddress!.advanced(by: readFrame * 2), count: firstPart * 2)
                let secondPart = avail - firstPart
                if secondPart > 0 {
                    dest.advanced(by: firstPart * 2).update(from: storage.baseAddress!, count: secondPart * 2)
                }
                let fadeLen = min(avail, crossfadeFrames)
                let fadeStart = avail - fadeLen
                let denom = Float(max(fadeLen, 1))
                for k in 0..<fadeLen {
                    let phase = Float(k + 1) / denom
                    let gain = 0.5 * (1.0 + cos(Float.pi * phase))
                    let idx = (fadeStart + k) * 2
                    dest[idx] *= gain
                    dest[idx + 1] *= gain
                }
            }
            if avail < needed {
                dest.advanced(by: avail * 2).initialize(repeating: 0, count: (needed - avail) * 2)
            }
            readFrame = writeFrame
            availableFrames = 0
            fracPhase = 0
            prevL = 0
            prevR = 0
            recovering = true
            pendingCrossfade = 0
            crossfadeOffset = 0
            underrunCount += 1
            return
        }

        if pendingCrossfade > 0 {
            let count = min(pendingCrossfade, needed)
            let denom = Float(crossfadeFrames)
            for i in 0..<count {
                let stepIdx = crossfadeOffset + i
                let alpha = 0.5 * (1.0 - cos(Float.pi * Float(stepIdx + 1) / denom))
                let inv = 1.0 - alpha
                let oldIdx = stepIdx * 2
                let outIdx = i * 2
                dest[outIdx] = xfadeOld[oldIdx] * inv + dest[outIdx] * alpha
                dest[outIdx + 1] = xfadeOld[oldIdx + 1] * inv + dest[outIdx + 1] * alpha
            }
            crossfadeOffset += count
            pendingCrossfade -= count
            if pendingCrossfade == 0 {
                crossfadeOffset = 0
            }
        }

        if fadeInRemaining > 0 {
            let count = min(fadeInRemaining, needed)
            let done = fadeInTotal - fadeInRemaining
            let denom = Float(fadeInTotal)
            for i in 0..<count {
                let gain = 0.5 * (1.0 - cos(Float.pi * Float(done + i + 1) / denom))
                dest[i * 2] *= gain
                dest[i * 2 + 1] *= gain
            }
            fadeInRemaining -= count
        }
    }

    @inline(__always)
    private func copyDirect(frames needed: Int, into dest: UnsafeMutablePointer<Float>) {
        let lastIdx = (readFrame + needed - 1) % capacityFrames
        prevL = storage[lastIdx * 2]
        prevR = storage[lastIdx * 2 + 1]
        let firstPart = min(needed, capacityFrames - readFrame)
        dest.update(from: storage.baseAddress!.advanced(by: readFrame * 2), count: firstPart * 2)
        let secondPart = needed - firstPart
        if secondPart > 0 {
            dest.advanced(by: firstPart * 2).update(from: storage.baseAddress!, count: secondPart * 2)
        }
        readFrame = (readFrame + needed) % capacityFrames
        availableFrames -= needed
    }

    @inline(__always)
    private func readLinear(frames needed: Int, step: Double, endPos: Double, consumed: Int, into dest: UnsafeMutablePointer<Float>) {
        let base = storage.baseAddress!
        let cap = capacityFrames
        let r0 = readFrame
        for i in 0..<needed {
            let pos = fracPhase + Double(i) * step
            let idxOffset = Int(pos)
            let frac = Float(pos - Double(idxOffset))
            var i0 = r0 + idxOffset
            if i0 >= cap { i0 -= cap }
            var i1 = i0 + 1
            if i1 >= cap { i1 = 0 }
            let l0 = base[i0 * 2]
            let r0s = base[i0 * 2 + 1]
            let l1 = base[i1 * 2]
            let r1s = base[i1 * 2 + 1]
            dest[i * 2] = l0 + (l1 - l0) * frac
            dest[i * 2 + 1] = r0s + (r1s - r0s) * frac
        }
        if consumed > 0 {
            let lastIdx = (r0 + consumed - 1) % cap
            prevL = base[lastIdx * 2]
            prevR = base[lastIdx * 2 + 1]
            readFrame = (r0 + consumed) % cap
            availableFrames -= consumed
        }
        fracPhase = max(0.0, endPos - Double(consumed))
        if fracPhase < 1e-4 && step == 1.0 { fracPhase = 0 }
    }

    @inline(__always)
    private func readCubic(frames needed: Int, step: Double, endPos: Double, consumed: Int, into dest: UnsafeMutablePointer<Float>) {
        let base = storage.baseAddress!
        let cap = capacityFrames
        let r0 = readFrame
        for i in 0..<needed {
            let pos = fracPhase + Double(i) * step
            let idxOffset = Int(pos)
            let t = Float(pos - Double(idxOffset))
            var i1 = r0 + idxOffset
            if i1 >= cap { i1 -= cap }
            let l0: Float
            let r0s: Float
            if idxOffset == 0 {
                l0 = prevL
                r0s = prevR
            } else {
                var i0 = i1 - 1
                if i0 < 0 { i0 = cap - 1 }
                l0 = base[i0 * 2]
                r0s = base[i0 * 2 + 1]
            }
            var i2 = i1 + 1
            if i2 >= cap { i2 = 0 }
            var i3 = i2 + 1
            if i3 >= cap { i3 = 0 }
            dest[i * 2] = Self.catmullRom(l0, base[i1 * 2], base[i2 * 2], base[i3 * 2], t)
            dest[i * 2 + 1] = Self.catmullRom(r0s, base[i1 * 2 + 1], base[i2 * 2 + 1], base[i3 * 2 + 1], t)
        }
        if consumed > 0 {
            let lastIdx = (r0 + consumed - 1) % cap
            prevL = base[lastIdx * 2]
            prevR = base[lastIdx * 2 + 1]
            readFrame = (r0 + consumed) % cap
            availableFrames -= consumed
        }
        fracPhase = max(0.0, endPos - Double(consumed))
        if fracPhase < 1e-4 && step == 1.0 { fracPhase = 0 }
    }

    @inline(__always)
    private static func catmullRom(_ y0: Float, _ y1: Float, _ y2: Float, _ y3: Float, _ t: Float) -> Float {
        let a0 = -0.5 * y0 + 1.5 * y1 - 1.5 * y2 + 0.5 * y3
        let a1 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3
        let a2 = -0.5 * y0 + 0.5 * y2
        return ((a0 * t + a1) * t + a2) * t + y1
    }

    private func captureCrossfadeOld() {
        let firstPart = min(crossfadeFrames, capacityFrames - readFrame)
        xfadeOld.baseAddress!.update(from: storage.baseAddress!.advanced(by: readFrame * 2), count: firstPart * 2)
        let secondPart = crossfadeFrames - firstPart
        if secondPart > 0 {
            xfadeOld.baseAddress!.advanced(by: firstPart * 2).update(from: storage.baseAddress!, count: secondPart * 2)
        }
    }
}

/// Monitor de audífonos 100 % libre de candados en el hilo de tiempo real de CoreAudio:
/// FIFOs SPSC wait-free por fuente (`voiceFIFO`, `bedFIFO`), cero `trylock` con silencios,
/// cero asignaciones en `renderProc` y suma con limitador suave.
final class AudioOutputMonitor {
    private var unit: AudioComponentInstance?
    private let lifeLock = NSLock()
    private let voiceWriteLock = FastLock()
    private let bedWriteLock = FastLock()
    private let voiceFIFO = LockFreeAudioRing(capacityFrames: 16384)
    private let bedFIFO = LockFreeAudioRing(capacityFrames: 16384)
    private let clearGeneration: UnsafeMutablePointer<FrescoAtomicI64>
    private var lastClearGeneration: Int64 = 0
    /// Bloquea el monitoreo del micrófono cuando la salida del Mac son los parlantes internos (evita acople brutal).
    private let micBlockedFlag: UnsafeMutablePointer<FrescoAtomicI64>
    private var outputDeviceListener: AudioObjectPropertyListenerBlock?
    private var outputSourceListener: AudioObjectPropertyListenerBlock?
    private var observedOutputDevice: AudioDeviceID = 0
    private let routeQueue = DispatchQueue(label: "fresco.monitor.route", qos: .utility)
    // Propiedad exclusiva del hilo de renderizado mientras la AudioUnit corre.
    private let voiceRing = AudioChannelBuffer(capacityFrames: 16384, targetFrames: 1024, maxFrames: 4096, fadeInFrames: 64)
    private let bedRing = AudioChannelBuffer(capacityFrames: 16384, targetFrames: 2048, maxFrames: 6144, fadeInFrames: 64)
    private let scratchCapacityFrames = 4096
    private let drainScratch: UnsafeMutableBufferPointer<Float>
    private let voiceScratch: UnsafeMutableBufferPointer<Float>
    private let bedScratch: UnsafeMutableBufferPointer<Float>
    private var started = false

    init() {
        clearGeneration = UnsafeMutablePointer<FrescoAtomicI64>.allocate(capacity: 1)
        fresco_atomic_i64_init(clearGeneration, 0)
        micBlockedFlag = UnsafeMutablePointer<FrescoAtomicI64>.allocate(capacity: 1)
        fresco_atomic_i64_init(micBlockedFlag, Self.isBuiltInSpeakerOutput() ? 1 : 0)
        drainScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: scratchCapacityFrames * 2)
        drainScratch.initialize(repeating: 0)
        voiceScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: scratchCapacityFrames * 2)
        voiceScratch.initialize(repeating: 0)
        bedScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: scratchCapacityFrames * 2)
        bedScratch.initialize(repeating: 0)
    }

    /// Devuelve true si la salida predeterminada del Mac son las bocinas internas (sin audífonos conectados).
    static func isBuiltInSpeakerOutput() -> Bool {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &outAddr, 0, nil, &size, &deviceID) == noErr,
              deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return false
        }
        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &tAddr, 0, nil, &tSize, &transport) == noErr else {
            return false
        }
        guard transport == kAudioDeviceTransportTypeBuiltIn else {
            return false
        }
        var source: UInt32 = 0
        var sSize = UInt32(MemoryLayout<UInt32>.size)
        var sAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &sAddr, 0, nil, &sSize, &source) == noErr {
            // 'hdpn' = audífonos en el jack de 3.5 mm (seguro para monitorear).
            let headphonesFourCC: UInt32 = 0x6864706E
            if source == headphonesFourCC { return false }
        }
        return true
    }

    private func refreshSpeakerGuard() {
        let blocked = Self.isBuiltInSpeakerOutput()
        fresco_atomic_i64_store_release(micBlockedFlag, blocked ? 1 : 0)
        if blocked {
            voiceWriteLock.lock()
            voiceFIFO.discardAll()
            voiceWriteLock.unlock()
        }
        installSourceListenerOnDefaultOutput()
    }

    private func installRouteListeners() {
        removeRouteListeners()
        let devListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.refreshSpeakerGuard()
        }
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &outAddr, routeQueue, devListener)
        outputDeviceListener = devListener
        installSourceListenerOnDefaultOutput()
    }

    private func installSourceListenerOnDefaultOutput() {
        var srcAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if let prev = outputSourceListener, observedOutputDevice != 0 {
            AudioObjectRemovePropertyListenerBlock(observedOutputDevice, &srcAddr, routeQueue, prev)
            outputSourceListener = nil
            observedOutputDevice = 0
        }
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &outAddr, 0, nil, &size, &deviceID) == noErr,
              deviceID != AudioDeviceID(kAudioObjectUnknown) else { return }
        let srcListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            let blocked = Self.isBuiltInSpeakerOutput()
            guard let self else { return }
            fresco_atomic_i64_store_release(self.micBlockedFlag, blocked ? 1 : 0)
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &srcAddr, routeQueue, srcListener) == noErr {
            outputSourceListener = srcListener
            observedOutputDevice = deviceID
        }
    }

    private func removeRouteListeners() {
        if let listener = outputDeviceListener {
            var outAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &outAddr, routeQueue, listener)
            outputDeviceListener = nil
        }
        if let listener = outputSourceListener, observedOutputDevice != 0 {
            var srcAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDataSource,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedOutputDevice, &srcAddr, routeQueue, listener)
            outputSourceListener = nil
            observedOutputDevice = 0
        }
    }

    func start() {
        lifeLock.lock()
        if started {
            lifeLock.unlock()
            return
        }
        lifeLock.unlock()

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_DefaultOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let comp = AudioComponentFindNext(nil, &desc) else { return }
        var instance: AudioComponentInstance?
        guard AudioComponentInstanceNew(comp, &instance) == noErr, let unit = instance else { return }

        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &asbd,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )

        var cb = AURenderCallbackStruct(
            inputProc: AudioOutputMonitor.renderProc,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &cb,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )

        voiceFIFO.resetStopped()
        bedFIFO.resetStopped()
        voiceRing.reset()
        bedRing.reset()
        lastClearGeneration = fresco_atomic_i64_load_acquire(clearGeneration)

        if AudioUnitInitialize(unit) == noErr, AudioOutputUnitStart(unit) == noErr {
            fresco_atomic_i64_store_release(micBlockedFlag, Self.isBuiltInSpeakerOutput() ? 1 : 0)
            installRouteListeners()
            lifeLock.lock()
            self.unit = unit
            self.started = true
            lifeLock.unlock()
        } else {
            AudioComponentInstanceDispose(unit)
        }
    }

    func stop() {
        removeRouteListeners()
        lifeLock.lock()
        let current = unit
        unit = nil
        started = false
        lifeLock.unlock()
        if let current {
            AudioOutputUnitStop(current)
            AudioUnitUninitialize(current)
            AudioComponentInstanceDispose(current)
        }
        voiceWriteLock.lock()
        voiceFIFO.resetStopped()
        voiceWriteLock.unlock()
        bedWriteLock.lock()
        bedFIFO.resetStopped()
        bedWriteLock.unlock()
        voiceRing.reset()
        bedRing.reset()
    }

    func clear() {
        _ = fresco_atomic_i64_fetch_add(clearGeneration, 1)
    }

    func push(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        // Nunca sacamos el micrófono por los parlantes internos del Mac (evita acople a 0 dBFS).
        guard fresco_atomic_i64_load_acquire(micBlockedFlag) == 0 else { return }
        lifeLock.lock()
        let isStarted = started
        lifeLock.unlock()
        guard isStarted else { return }
        voiceWriteLock.lock()
        voiceFIFO.write(samples)
        voiceWriteLock.unlock()
    }

    func pushBed(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lifeLock.lock()
        let isStarted = started
        lifeLock.unlock()
        guard isStarted else { return }
        bedWriteLock.lock()
        bedFIFO.write(samples)
        bedWriteLock.unlock()
    }

    deinit {
        stop()
        drainScratch.deallocate()
        voiceScratch.deallocate()
        bedScratch.deallocate()
        clearGeneration.deallocate()
        micBlockedFlag.deallocate()
    }

    private static let renderProc: AURenderCallback = { inRefCon, _, _, _, inNumberFrames, ioData in
        let monitor = Unmanaged<AudioOutputMonitor>.fromOpaque(inRefCon).takeUnretainedValue()
        guard let ioData else { return noErr }
        let abl = UnsafeMutableAudioBufferListPointer(ioData)
        guard let first = abl.first, let mData = first.mData else { return noErr }
        let out = mData.assumingMemoryBound(to: Float.self)
        let requested = Int(inNumberFrames)
        let scratchCap = monitor.scratchCapacityFrames
        let drainPtr = monitor.drainScratch.baseAddress!

        let gen = fresco_atomic_i64_load_acquire(monitor.clearGeneration)
        if gen != monitor.lastClearGeneration {
            monitor.lastClearGeneration = gen
            monitor.voiceFIFO.discardAll()
            monitor.bedFIFO.discardAll()
            monitor.voiceRing.reset()
            monitor.bedRing.reset()
        }

        // Vaciamos ambos FIFOs sin candado hacia los anillos privados del hilo RT.
        for _ in 0..<4 {
            let n = monitor.voiceFIFO.read(into: drainPtr, maxFrames: scratchCap)
            if n <= 0 { break }
            monitor.voiceRing.push(drainPtr, frames: n)
        }
        for _ in 0..<4 {
            let n = monitor.bedFIFO.read(into: drainPtr, maxFrames: scratchCap)
            if n <= 0 { break }
            monitor.bedRing.push(drainPtr, frames: n)
        }

        var offsetFrames = 0
        while offsetFrames < requested {
            let chunk = min(requested - offsetFrames, scratchCap)
            let floats = chunk * 2
            let dst = out.advanced(by: offsetFrames * 2)
            let hasVoice = !monitor.voiceRing.isIdle
            let hasBed = !monitor.bedRing.isIdle
            if hasVoice {
                monitor.voiceRing.read(frames: chunk, into: monitor.voiceScratch.baseAddress!)
            }
            if hasBed {
                monitor.bedRing.read(frames: chunk, into: monitor.bedScratch.baseAddress!)
            }
            if hasVoice && hasBed {
                let v = monitor.voiceScratch.baseAddress!
                let b = monitor.bedScratch.baseAddress!
                for i in 0..<floats {
                    let sum = v[i] + b[i]
                    if abs(sum) <= 0.95 {
                        dst[i] = sum
                    } else {
                        let sign: Float = sum > 0 ? 1 : -1
                        dst[i] = sign * (0.95 + 0.05 * tanh((abs(sum) - 0.95) / 0.05))
                    }
                }
            } else if hasVoice {
                dst.update(from: monitor.voiceScratch.baseAddress!, count: floats)
            } else if hasBed {
                dst.update(from: monitor.bedScratch.baseAddress!, count: floats)
            } else {
                dst.initialize(repeating: 0, count: floats)
            }
            offsetFrames += chunk
        }
        return noErr
    }
}

public final class AACEncoder {
    private var converter: AudioConverterRef?
    private let lock = NSLock()

    public init() throws {
        var input = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var output = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: UInt32(MPEG4ObjectID.AAC_LC.rawValue),
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        var converter: AudioConverterRef?
        let status = AudioConverterNew(&input, &output, &converter)
        guard status == noErr, let converter else {
            throw FrescoError.capture("No pude preparar el audio AAC (\(status)).")
        }
        var bitrate: UInt32 = 160_000
        AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &bitrate)
        self.converter = converter
    }

    public func reset() {
        lock.lock()
        if let converter { AudioConverterReset(converter) }
        lock.unlock()
    }

    public func encode(_ frames: [Float]) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let converter, frames.count >= 2048 else { return nil }
        let source = PCMSource(frames: frames)
        var ioPackets: UInt32 = 1
        var output = Data(count: 2048)
        var description = AudioStreamPacketDescription()
        var status: OSStatus = noErr
        // El puntero de entrada tiene que seguir vivo después de que vuelve el callback.
        // AudioConverter lee mData al retornar de inputProc, no dentro de él.
        source.frames.withUnsafeBufferPointer { src in
            source.base = src.baseAddress
            output.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress, source.base != nil else { return }
                let list = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)
                defer { list.deallocate() }
                list.pointee.mNumberBuffers = 1
                list.pointee.mBuffers.mNumberChannels = 2
                list.pointee.mBuffers.mDataByteSize = UInt32(raw.count)
                list.pointee.mBuffers.mData = base
                let context = Unmanaged.passUnretained(source)
                status = AudioConverterFillComplexBuffer(
                    converter,
                    AACEncoder.inputProc,
                    context.toOpaque(),
                    &ioPackets,
                    list,
                    &description
                )
            }
            source.base = nil
        }
        guard status == noErr, ioPackets == 1, description.mDataByteSize > 0 else { return nil }
        return output.prefix(Int(description.mDataByteSize))
    }

    deinit {
        if let converter { AudioConverterDispose(converter) }
    }

    private final class PCMSource {
        let frames: [Float]
        var offset = 0
        var base: UnsafePointer<Float>?
        init(frames: [Float]) { self.frames = frames }
        var remaining: Int { (frames.count / 2) - offset }
    }

    private static let inputProc: AudioConverterComplexInputDataProc = { _, ioNumberDataPackets, ioData, _, userData in
        guard let userData else { return -1 }
        let source = Unmanaged<PCMSource>.fromOpaque(userData).takeUnretainedValue()
        let frames = min(Int(ioNumberDataPackets.pointee), source.remaining)
        guard frames > 0, let base = source.base else {
            ioNumberDataPackets.pointee = 0
            return -1
        }
        ioNumberDataPackets.pointee = UInt32(frames)
        ioData.pointee.mNumberBuffers = 1
        ioData.pointee.mBuffers.mNumberChannels = 2
        ioData.pointee.mBuffers.mDataByteSize = UInt32(frames * 8)
        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: base.advanced(by: source.offset * 2))
        source.offset += frames
        return noErr
    }
}

final class VocalReverb {
    private var delays: [[Float]]
    private var indices: [Int]
    private var allpass: [[Float]]
    private var apIndices: [Int]
    private let combTuning = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private let allpassTuning = [225, 341, 441, 556]

    init() {
        delays = combTuning.map { [Float](repeating: 0, count: $0) }
        indices = [Int](repeating: 0, count: combTuning.count)
        allpass = allpassTuning.map { [Float](repeating: 0, count: $0) }
        apIndices = [Int](repeating: 0, count: allpassTuning.count)
    }

    func reset() {
        for c in 0..<delays.count {
            delays[c] = [Float](repeating: 0, count: combTuning[c])
            indices[c] = 0
        }
        for a in 0..<allpass.count {
            allpass[a] = [Float](repeating: 0, count: allpassTuning[a])
            apIndices[a] = 0
        }
    }

    func process(_ input: [Float], mix: Float) -> [Float] {
        guard mix > 0.01 else { return input }
        let wetGain = min(mix * 0.7, 0.6)
        let dryGain = 1.0 - (wetGain * 0.4)
        var out = [Float](repeating: 0, count: input.count)

        for i in 0..<input.count {
            let x = input[i].isFinite ? input[i] : 0
            var combSum: Float = 0
            for c in 0..<combTuning.count {
                let dSize = combTuning[c]
                let idx = indices[c]
                let y = delays[c][idx]
                combSum += y
                let fb = x + y * 0.80
                delays[c][idx] = abs(fb) < 1e-20 ? 0 : fb
                let next = idx + 1
                indices[c] = (next == dSize) ? 0 : next
            }
            combSum *= 0.125
            var ap = combSum
            for a in 0..<allpassTuning.count {
                let apSize = allpassTuning[a]
                let idx = apIndices[a]
                let buf = allpass[a][idx]
                let y = -ap + buf
                let nextAp = ap + buf * 0.5
                allpass[a][idx] = abs(nextAp) < 1e-20 ? 0 : nextAp
                ap = y
                let next = idx + 1
                apIndices[a] = (next == apSize) ? 0 : next
            }
            out[i] = x * dryGain + ap * wetGain
        }
        return out
    }
}

/// Filtro biquad Direct Form II Transposed para EQ y pasa-altos de estudio sin asignaciones.
private struct BiquadFilter {
    private let b0: Float
    private let b1: Float
    private let b2: Float
    private let a1: Float
    private let a2: Float
    private var z1: Float = 0
    private var z2: Float = 0

    static func highPass(frequency: Double, q: Double = 0.7071, sampleRate: Double = 48_000) -> BiquadFilter {
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        return BiquadFilter(
            b0: Float(((1.0 + cosW) * 0.5) / a0),
            b1: Float(-(1.0 + cosW) / a0),
            b2: Float(((1.0 + cosW) * 0.5) / a0),
            a1: Float((-2.0 * cosW) / a0),
            a2: Float((1.0 - alpha) / a0)
        )
    }

    static func peaking(frequency: Double, gainDB: Double, q: Double, sampleRate: Double = 48_000) -> BiquadFilter {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha / a
        return BiquadFilter(
            b0: Float((1.0 + alpha * a) / a0),
            b1: Float((-2.0 * cosW) / a0),
            b2: Float((1.0 - alpha * a) / a0),
            a1: Float((-2.0 * cosW) / a0),
            a2: Float((1.0 - alpha / a) / a0)
        )
    }

    mutating func reset() {
        z1 = 0
        z2 = 0
    }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Cadena vocal de estudio para transmisión (48 kHz):
/// 1) Pasa-altos 85 Hz (elimina retumbes, aire y golpes de escritorio),
/// 2) EQ vocal musical (−2.5 dB a 280 Hz contra eco de pieza, +2.5 dB a 3.2 kHz para claridad),
/// 3) Expansor suave de ruido bajo −48 dBFS (limpia siseo entre frases sin cortar inicios de palabra),
/// 4) Compresor vocal 3.5:1 con rodilla suave y +11 dB de ganancia limpia (sube voces bajas a nivel radio),
/// 5) Limitador suave de seguridad a −1.5 dBFS.
public final class BroadcastVoiceChain {
    private var hpf: BiquadFilter
    private var deMud: BiquadFilter
    private var presence: BiquadFilter
    private var gateEnv: Float = 0
    private var gateGain: Float = 1
    private var compEnv: Float = 0

    // Constantes a 48 kHz
    private let gateAttack: Float
    private let gateRelease: Float
    private let gateGainAttack: Float
    private let gateGainRelease: Float
    private let compAttack: Float
    private let compRelease: Float
    private let gateThreshold: Float = 0.0040   // -48 dBFS
    private let gateFloor: Float = 0.25         // -12 dB (natural, nunca corta a silencio brusco)
    private let compThresholdDB: Float = -28.0
    private let compRatio: Float = 3.5
    private let compKneeDB: Float = 6.0
    private let makeupLinear: Float = 3.55      // +11.0 dB de ganancia limpia de estudio
    private let safetyCeiling: Float = 0.84     // -1.5 dBFS

    public init(sampleRate: Double = 48_000) {
        hpf = BiquadFilter.highPass(frequency: 85.0, q: 0.7071, sampleRate: sampleRate)
        deMud = BiquadFilter.peaking(frequency: 280.0, gainDB: -2.5, q: 1.1, sampleRate: sampleRate)
        presence = BiquadFilter.peaking(frequency: 3200.0, gainDB: 2.5, q: 0.9, sampleRate: sampleRate)
        gateAttack = Float(1.0 - exp(-1.0 / (0.003 * sampleRate)))
        gateRelease = Float(1.0 - exp(-1.0 / (0.180 * sampleRate)))
        gateGainAttack = Float(1.0 - exp(-1.0 / (0.004 * sampleRate)))
        gateGainRelease = Float(1.0 - exp(-1.0 / (0.160 * sampleRate)))
        compAttack = Float(1.0 - exp(-1.0 / (0.006 * sampleRate)))
        compRelease = Float(1.0 - exp(-1.0 / (0.120 * sampleRate)))
    }

    public func reset() {
        hpf.reset()
        deMud.reset()
        presence.reset()
        gateEnv = 0
        gateGain = 1
        compEnv = 0
    }

    @inline(__always)
    public func processSample(_ raw: Float) -> Float {
        let clean = raw.isFinite ? raw : 0
        // 1. Pasa-altos + EQ vocal
        var x = hpf.process(clean)
        x = deMud.process(x)
        x = presence.process(x)

        // 2. Expansor suave contra ruido de fondo entre frases
        let absX = abs(x)
        let gCoef = absX > gateEnv ? gateAttack : gateRelease
        gateEnv += gCoef * (absX - gateEnv)
        let targetGate: Float
        if gateEnv >= gateThreshold {
            targetGate = 1.0
        } else {
            let ratio = max(0, gateEnv / gateThreshold)
            targetGate = gateFloor + (1.0 - gateFloor) * (ratio * ratio)
        }
        let ggCoef = targetGate > gateGain ? gateGainAttack : gateGainRelease
        gateGain += ggCoef * (targetGate - gateGain)
        x *= gateGain

        // 3. Compresor vocal de rodilla suave + ganancia de maquillaje
        let ax = abs(x)
        let cCoef = ax > compEnv ? compAttack : compRelease
        compEnv += cCoef * (ax - compEnv)
        let envDB: Float = compEnv > 1e-6 ? 20.0 * log10(compEnv) : -120.0
        let over = envDB - compThresholdDB
        let gainReductionDB: Float
        let halfKnee = compKneeDB * 0.5
        if over <= -halfKnee {
            gainReductionDB = 0
        } else if over >= halfKnee {
            gainReductionDB = over * (1.0 - 1.0 / compRatio)
        } else {
            let k = over + halfKnee
            gainReductionDB = (1.0 - 1.0 / compRatio) * (k * k) / (2.0 * compKneeDB)
        }
        let compGain = pow(10.0, -gainReductionDB / 20.0) * makeupLinear
        let out = x * compGain

        // 4. Limitador suave de seguridad (evita recortes digitales ante golpes o gritos)
        let ao = abs(out)
        if ao <= safetyCeiling {
            return out
        }
        let sign: Float = out > 0 ? 1 : -1
        let headroom = 1.0 - safetyCeiling
        return sign * (safetyCeiling + headroom * tanh((ao - safetyCeiling) / headroom))
    }

    public func processMono(_ samples: inout [Float]) {
        for i in 0..<samples.count {
            samples[i] = processSample(samples[i])
        }
    }

    public func processStereoInterleaved(_ samples: inout [Float]) {
        let frames = samples.count / 2
        for i in 0..<frames {
            let mono = (samples[i * 2] + samples[i * 2 + 1]) * 0.5
            let y = processSample(mono)
            samples[i * 2] = y
            samples[i * 2 + 1] = y
        }
    }
}

final class GuitarWarmth {
    private var dcPrevIn: Float = 0
    private var dcPrevOut: Float = 0

    func reset() {
        dcPrevIn = 0
        dcPrevOut = 0
    }

    func process(_ input: [Float], warmth: Float) -> [Float] {
        guard warmth > 0.01 else { return input }
        var out = [Float](repeating: 0, count: input.count)
        let drive: Float = 1.0 + warmth * 1.4
        let norm = tanh(drive)
        let wet = warmth * 0.45
        for i in 0..<input.count {
            let x = input[i].isFinite ? input[i] : 0
            // Bloqueador de DC suave (~35 Hz) que conserva todo el cuerpo y calidez de la guitarra.
            let clean = x - dcPrevIn + 0.995 * dcPrevOut
            dcPrevIn = x
            dcPrevOut = abs(clean) < 1e-20 ? 0 : clean
            let saturated = tanh(clean * drive) / norm
            out[i] = clean * (1.0 - wet) + saturated * wet
        }
        return out
    }
}

public final class YouTubeAutoMaster {
    private var envelope: Float = 0.15
    private var currentGain: Float = 1.0
    private let targetRMS: Float = 0.17 // ~ -14.5 LUFS en voz, limpio sin aplastar picos
    private let maxBoost: Float = 2.8   // hasta +9 dB de maquillaje limpio para señales bajas
    private let minGain: Float = 0.25
    private let ceiling: Float = 0.85   // -1.4 dBFS inicio de rodilla suave

    public init() {}

    public func reset() {
        envelope = 0.15
        currentGain = 1.0
    }

    /// Limitador suave true-peak a -0.45 dBFS (techo asintótico 0.95): se aplica SIEMPRE en la salida maestra.
    @inline(__always)
    public static func softLimit(_ samples: inout [Float], ceiling: Float = 0.85, maxPeak: Float = 0.95) {
        let headroom = max(0.01, maxPeak - ceiling)
        for i in 0..<samples.count {
            let raw = samples[i]
            let s = raw.isFinite ? raw : 0
            let a = abs(s)
            if a <= ceiling {
                samples[i] = s
            } else {
                let sign: Float = s > 0 ? 1 : -1
                samples[i] = sign * (ceiling + headroom * tanh((a - ceiling) / headroom))
            }
        }
    }

    public func process(_ samples: inout [Float]) {
        let frames = samples.count / 2
        guard frames > 0 else { return }

        var sumSquares: Float = 0
        for s in samples {
            let clean = s.isFinite ? s : 0
            sumSquares += clean * clean
        }
        let currentRMS = sqrt(sumSquares / Float(max(samples.count, 1)))

        // Envolvente asimétrica: reacciona rápido cuando entra algo fuerte (ej. video del Mac)
        // y sube despacio cuando baja la voz para nunca bombear el ruido de la pieza.
        if currentRMS > envelope {
            envelope = envelope * 0.78 + currentRMS * 0.22
        } else {
            envelope = envelope * 0.975 + currentRMS * 0.025
        }

        // Bajo -42 dBFS (silencio / ruido de pieza) no empuja ganancia; sobre eso nivela suave hacia -14 LUFS.
        let targetGain: Float
        if envelope <= 0.008 {
            targetGain = 1.0
        } else if envelope < 0.024 {
            let blend = (envelope - 0.008) / 0.016
            let fullBoost = min(maxBoost, max(minGain, targetRMS / envelope))
            targetGain = 1.0 + (fullBoost - 1.0) * blend
        } else {
            targetGain = min(maxBoost, max(minGain, targetRMS / envelope))
        }

        // Suavizamos el cambio de ganancia entre bloques (máximo desplazamiento gradual sin bombeo).
        let smoothedTarget = currentGain + (targetGain - currentGain) * (targetGain < currentGain ? 0.35 : 0.12)
        let startGain = currentGain
        let gainDelta = (smoothedTarget - startGain) / Float(frames)

        let headroom: Float = 0.95 - ceiling
        for frame in 0..<frames {
            let g = startGain + gainDelta * Float(frame + 1)
            for ch in 0..<2 {
                let idx = frame * 2 + ch
                let raw = samples[idx]
                let amplified = (raw.isFinite ? raw : 0) * g
                if abs(amplified) <= ceiling {
                    samples[idx] = amplified
                } else {
                    let sign: Float = amplified > 0 ? 1 : -1
                    let excess = abs(amplified) - ceiling
                    samples[idx] = sign * (ceiling + headroom * tanh(excess / headroom))
                }
            }
        }
        currentGain = smoothedTarget
    }
}

final class AudioMix {
    enum Source {
        case desktop
        case voice
        case mac
        case guest
    }

    var onPacket: ((Data, CMTime) -> Void)?
    var onPCM: (([Float], CMTime) -> Void)?
    var onLevels: ((AudioLevels) -> Void)?
    public var config: ConexStudioAudioConfig = ConexStudioAudioConfig()

    private let encoder: AACEncoder
    private let monitor = AudioOutputMonitor()
    private let lock = NSLock()
    private let fxLock = NSLock()
    private let desktopLock = FastLock()
    private let voiceLock = FastLock()
    private let macLock = FastLock()
    private let guestLock = FastLock()

    // Colchón elástico de 64 ms por canal (3072 cuadros) con 192 ms de tolerancia a ráfagas:
    // candado independiente por canal para evitar contención entre captura y mezclador.
    private static let mixTargetFrames = 3072
    private let desktopBuf = AudioChannelBuffer(capacityFrames: 16384, targetFrames: mixTargetFrames, maxFrames: 9216, fadeInFrames: 192)
    private let voiceBuf = AudioChannelBuffer(capacityFrames: 16384, targetFrames: mixTargetFrames, maxFrames: 9216, fadeInFrames: 192)
    private let macBuf = AudioChannelBuffer(capacityFrames: 16384, targetFrames: mixTargetFrames, maxFrames: 9216, fadeInFrames: 192)
    private let guestBuf = AudioChannelBuffer(capacityFrames: 16384, targetFrames: mixTargetFrames, maxFrames: 9216, fadeInFrames: 192)

    private var latestVoicePeak: Float = 0
    private var latestGuitarPeak: Float = 0
    private var latestDesktopPeak: Float = 0
    private var latestGuestPeak: Float = 0
    private var latestBedPeak: Float = 0
    private var lastLevelReportTime: CFAbsoluteTime = 0

    // Ganancias suavizadas para evitar clics al mover faders, silenciar o pausar.
    private var smoothVoiceGain: Float = 1.0
    private var smoothGuitarGain: Float = 1.0
    private var smoothGuestGain: Float = 0.85
    private var smoothMacMonitorGain: Float = 1.0
    private var smoothDesktopGain: Float = 1.0
    private var smoothMacMixGain: Float = 1.0
    private var smoothBedGain: Float = 0.45
    private var smoothLiveScale: Float = 1.0

    private var _encodingEnabled = false
    public var encodingEnabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _encodingEnabled }
        set {
            lock.lock()
            let changed = _encodingEnabled != newValue
            _encodingEnabled = newValue
            if !newValue {
                encodeOriginPTS = nil
                encodedSamples = 0
            } else if changed {
                encodeOriginPTS = nil
                encodedSamples = 0
            }
            lock.unlock()
            if changed && newValue {
                encoder.reset()
            }
        }
    }

    private var _desktopOn = false
    var desktopOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _desktopOn }
        set {
            lock.lock()
            let turningOff = _desktopOn && !newValue
            _desktopOn = newValue
            lock.unlock()
            if turningOff {
                desktopLock.lock()
                desktopBuf.reset()
                desktopLock.unlock()
            }
        }
    }

    private var _voiceOn = false
    var voiceOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _voiceOn }
        set {
            lock.lock()
            let turningOff = _voiceOn && !newValue
            _voiceOn = newValue
            lock.unlock()
            if turningOff {
                voiceLock.lock()
                voiceBuf.reset()
                voiceLock.unlock()
            }
        }
    }

    /// Verdadero solo cuando el dispositivo conectado tiene 2+ canales reales (ej. Behringer UM2).
    /// Con micrófono mono (MacBook/iPhone) evita duplicar la voz en el canal de guitarra.
    private var _voiceIsStereoInterface = false
    var voiceIsStereoInterface: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _voiceIsStereoInterface }
        set {
            lock.lock()
            _voiceIsStereoInterface = newValue
            lock.unlock()
        }
    }

    private var _macOn = false
    var macOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _macOn }
        set {
            lock.lock()
            let turningOff = _macOn && !newValue
            _macOn = newValue
            lock.unlock()
            if turningOff {
                macLock.lock()
                macBuf.reset()
                macLock.unlock()
            }
        }
    }

    private var _guestOn = false
    var guestOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _guestOn }
        set {
            lock.lock()
            let turningOff = _guestOn && !newValue
            _guestOn = newValue
            lock.unlock()
            if turningOff {
                guestLock.lock()
                guestBuf.reset()
                guestLock.unlock()
            }
        }
    }

    private var _bedOn = false
    var bedOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _bedOn }
        set {
            lock.lock()
            _bedOn = newValue
            lock.unlock()
        }
    }

    /// En pausa salen al aire solo la música de fondo y silencio: micrófonos, guitarra, Mac e invitados se callan.
    private var paused = false
    var pullBed: ((Int) -> [Float])?
    private var timer: DispatchSourceTimer?
    private var running = false
    private let queue = DispatchQueue(label: "fresco.mix", qos: .userInteractive)
    private let voiceChain = BroadcastVoiceChain()
    private let macVoiceChain = BroadcastVoiceChain()
    private let reverb = VocalReverb()
    private let warmth = GuitarWarmth()
    private let autoMaster = YouTubeAutoMaster()

    // Reloj monotónico exacto del host a 1024/48000 s por paquete: inmune a ajustes NTP de reloj de pared.
    private let packetDuration: Double = 1024.0 / 48_000.0
    private var nextTickTime: Double = 0
    private var encodeOriginPTS: CMTime?
    private var encodedSamples: Int64 = 0

    @inline(__always)
    private static func monotonicSeconds() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    init() throws {
        encoder = try AACEncoder()
    }

    func setPaused(_ on: Bool) {
        lock.lock()
        paused = on
        lock.unlock()
    }

    func start() {
        lock.lock()
        if running {
            lock.unlock()
            return
        }
        running = true
        nextTickTime = Self.monotonicSeconds() + packetDuration
        let shouldMonitor = config.monitorEnabled
        lock.unlock()
        if shouldMonitor {
            monitor.start()
        }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + packetDuration, repeating: packetDuration, leeway: .microseconds(500))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    func flush() {
        desktopLock.lock(); desktopBuf.reset(); desktopLock.unlock()
        voiceLock.lock(); voiceBuf.reset(); voiceLock.unlock()
        macLock.lock(); macBuf.reset(); macLock.unlock()
        guestLock.lock(); guestBuf.reset(); guestLock.unlock()
        lock.lock()
        encodeOriginPTS = nil
        encodedSamples = 0
        nextTickTime = Self.monotonicSeconds() + packetDuration
        lock.unlock()
        fxLock.lock()
        voiceChain.reset()
        macVoiceChain.reset()
        reverb.reset()
        warmth.reset()
        fxLock.unlock()
        queue.async { [weak self] in
            self?.autoMaster.reset()
        }
        encoder.reset()
        monitor.clear()
    }

    func stop() {
        lock.lock()
        running = false
        encodeOriginPTS = nil
        encodedSamples = 0
        latestVoicePeak = 0
        latestGuitarPeak = 0
        latestDesktopPeak = 0
        latestGuestPeak = 0
        latestBedPeak = 0
        lastLevelReportTime = 0
        lock.unlock()
        desktopLock.lock(); desktopBuf.reset(); desktopLock.unlock()
        voiceLock.lock(); voiceBuf.reset(); voiceLock.unlock()
        macLock.lock(); macBuf.reset(); macLock.unlock()
        guestLock.lock(); guestBuf.reset(); guestLock.unlock()
        timer?.cancel()
        timer = nil
        monitor.stop()
        onLevels?(AudioLevels())
    }

    /// Cambia faders, mutes y efectos en caliente, sin reiniciar la transmisión.
    func update(_ newConfig: ConexStudioAudioConfig) {
        lock.lock()
        let wasMonitoring = config.monitorEnabled
        let isRunning = running
        config = newConfig
        lock.unlock()
        if isRunning {
            if newConfig.monitorEnabled && !wasMonitoring {
                monitor.start()
            } else if !newConfig.monitorEnabled && wasMonitoring {
                monitor.stop()
            }
        }
    }

    func push(_ source: Source, _ samples: [Float]) {
        guard !samples.isEmpty else { return }
        switch source {
        case .desktop:
            lock.lock()
            let cfg = config
            let isDesktopOn = _desktopOn
            lock.unlock()
            guard isDesktopOn else { return }
            let desktopGain = cfg.desktopMuted ? 0 : cfg.desktopGain
            var dPeak: Float = 0
            for s in samples {
                let a = abs(s * desktopGain)
                if a > dPeak { dPeak = a }
            }
            desktopLock.lock()
            desktopBuf.push(samples)
            desktopLock.unlock()
            lock.lock()
            latestDesktopPeak = max(latestDesktopPeak * 0.6, dPeak)
            lock.unlock()
        case .mac:
            lock.lock()
            let cfg = config
            let isMacOn = _macOn
            let monitorMac = cfg.monitorEnabled && isMacOn && !_voiceOn
            lock.unlock()
            guard isMacOn else { return }
            var cleaned = samples
            fxLock.lock()
            macVoiceChain.processStereoInterleaved(&cleaned)
            fxLock.unlock()
            macLock.lock()
            macBuf.push(cleaned)
            macLock.unlock()
            if monitorMac {
                let frames = cleaned.count / 2
                guard frames > 0 else { return }
                let targetGain = cfg.macMicMuted ? 0 : cfg.macMicGain
                fxLock.lock()
                let startGain = smoothMacMonitorGain
                smoothMacMonitorGain = targetGain
                fxLock.unlock()
                if startGain > 0.0001 || targetGain > 0.0001 {
                    var monitored = [Float](repeating: 0, count: frames * 2)
                    let delta = (targetGain - startGain) / Float(frames)
                    for i in 0..<frames {
                        let g = startGain + delta * Float(i + 1)
                        monitored[i * 2] = cleaned[i * 2] * g
                        monitored[i * 2 + 1] = cleaned[i * 2 + 1] * g
                    }
                    monitor.push(monitored)
                }
            }
        case .voice:
            lock.lock()
            let isVoiceOn = _voiceOn
            let stereoSplit = config.um2Mode && _voiceIsStereoInterface
            let cfg = config
            lock.unlock()
            guard isVoiceOn else { return }

            let frames = samples.count / 2
            guard frames > 0 else { return }
            let targetVoiceGain = cfg.voiceMuted ? 0 : cfg.voiceGain
            let targetGuitarGain = cfg.guitarMuted ? 0 : cfg.guitarGain
            var vPeak: Float = 0
            var gPeak: Float = 0
            var processed = [Float](repeating: 0, count: frames * 2)

            fxLock.lock()
            let startVoiceGain = smoothVoiceGain
            let startGuitarGain = smoothGuitarGain
            smoothVoiceGain = targetVoiceGain
            smoothGuitarGain = targetGuitarGain
            let vDelta = (targetVoiceGain - startVoiceGain) / Float(frames)
            let gDelta = (targetGuitarGain - startGuitarGain) / Float(frames)

            if stereoSplit {
                var mic = [Float](repeating: 0, count: frames)
                var guitar = [Float](repeating: 0, count: frames)
                for i in 0..<frames {
                    let vg = startVoiceGain + vDelta * Float(i + 1)
                    let gg = startGuitarGain + gDelta * Float(i + 1)
                    let mVal = voiceChain.processSample(samples[i * 2]) * vg
                    let gVal = samples[i * 2 + 1] * gg
                    mic[i] = mVal
                    guitar[i] = gVal
                    vPeak = max(vPeak, abs(mVal))
                    gPeak = max(gPeak, abs(gVal))
                }
                // Con la reverb en 0 la voz pasa seca y no se gasta CPU en el efecto.
                if (targetVoiceGain > 0.001 || startVoiceGain > 0.001) && cfg.voiceReverb > 0.001 {
                    mic = reverb.process(mic, mix: cfg.voiceReverb)
                }
                if targetGuitarGain > 0.001 || startGuitarGain > 0.001 {
                    guitar = warmth.process(guitar, warmth: cfg.guitarWarmth)
                }
                for i in 0..<frames {
                    let sum = mic[i] + guitar[i]
                    let clean = abs(sum) <= 0.95 ? sum : (sum > 0 ? 1 : -1) * (0.95 + 0.05 * tanh((abs(sum) - 0.95) / 0.05))
                    processed[i * 2] = clean
                    processed[i * 2 + 1] = clean
                }
            } else {
                var mic = [Float](repeating: 0, count: frames)
                for i in 0..<frames {
                    let vg = startVoiceGain + vDelta * Float(i + 1)
                    let monoIn = (samples[i * 2] + samples[i * 2 + 1]) * 0.5
                    let mVal = voiceChain.processSample(monoIn) * vg
                    mic[i] = mVal
                    vPeak = max(vPeak, abs(mVal))
                }
                if (targetVoiceGain > 0.001 || startVoiceGain > 0.001) && cfg.voiceReverb > 0.001 {
                    mic = reverb.process(mic, mix: cfg.voiceReverb)
                }
                for i in 0..<frames {
                    let clean = abs(mic[i]) <= 0.95 ? mic[i] : (mic[i] > 0 ? 1 : -1) * (0.95 + 0.05 * tanh((abs(mic[i]) - 0.95) / 0.05))
                    processed[i * 2] = clean
                    processed[i * 2 + 1] = clean
                }
            }
            fxLock.unlock()

            if cfg.monitorEnabled {
                monitor.push(processed)
            }

            voiceLock.lock()
            voiceBuf.push(processed)
            voiceLock.unlock()
            lock.lock()
            latestVoicePeak = max(latestVoicePeak * 0.6, vPeak)
            latestGuitarPeak = max(latestGuitarPeak * 0.6, gPeak)
            lock.unlock()
        case .guest:
            lock.lock()
            let guestEnabled = _guestOn
            let cfg = config
            lock.unlock()
            guard guestEnabled else { return }
            let frames = samples.count / 2
            guard frames > 0 else { return }
            let targetGain = cfg.guestMuted ? 0 : cfg.guestGain
            fxLock.lock()
            let startGain = smoothGuestGain
            smoothGuestGain = targetGain
            fxLock.unlock()
            let delta = (targetGain - startGain) / Float(frames)
            var peak: Float = 0
            var scaled = [Float](repeating: 0, count: frames * 2)
            for i in 0..<frames {
                let g = startGain + delta * Float(i + 1)
                let l = samples[i * 2] * g
                let r = samples[i * 2 + 1] * g
                scaled[i * 2] = l
                scaled[i * 2 + 1] = r
                peak = max(peak, max(abs(l), abs(r)))
            }
            guestLock.lock()
            guestBuf.push(scaled)
            guestLock.unlock()
            lock.lock()
            latestGuestPeak = max(latestGuestPeak * 0.6, peak)
            lock.unlock()
        }
    }

    private func tick() {
        let now = Self.monotonicSeconds()
        lock.lock()
        guard running else {
            lock.unlock()
            return
        }
        if nextTickTime == 0 || now - nextTickTime > 0.50 {
            nextTickTime = now
        }
        var iterations = 0
        while nextTickTime <= now + 0.002 && iterations < 6 {
            nextTickTime += packetDuration
            iterations += 1
        }
        lock.unlock()

        guard iterations > 0 else { return }
        for _ in 0..<iterations {
            emitOnePacket()
        }
    }

    private func emitOnePacket() {
        let frames = 1024
        let need = frames * 2

        lock.lock()
        guard running else {
            lock.unlock()
            return
        }
        let desktopEnabled = _desktopOn
        let voiceEnabled = _voiceOn
        let macEnabled = _macOn
        let guestEnabled = _guestOn
        let bedEnabled = _bedOn && !config.bedMuted
        let hasAny = desktopEnabled || voiceEnabled || macEnabled || guestEnabled || bedEnabled
        guard hasAny else {
            lock.unlock()
            return
        }

        let vPeak = voiceEnabled ? latestVoicePeak : 0
        let gPeak = (voiceEnabled && config.um2Mode) ? latestGuitarPeak : 0
        var dPeak = desktopEnabled ? latestDesktopPeak : 0
        let guestPeak = guestEnabled ? latestGuestPeak : 0
        latestVoicePeak *= 0.75
        latestGuitarPeak *= 0.75
        latestDesktopPeak *= 0.75
        latestGuestPeak *= 0.75
        let cfg = config
        let doEncode = _encodingEnabled
        let pull = pullBed
        let useBed = bedEnabled
        let hush = paused

        var packetPTS = CMTime.invalid
        if doEncode {
            // Descontamos la latencia del colchón del mezclador (64 ms) para mantener sincronía labial exacta con video.
            let bufferLatency = CMTime(value: CMTimeValue(Self.mixTargetFrames), timescale: 48_000)
            let alignedNow = CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), bufferLatency)
            if let origin = encodeOriginPTS {
                let expected = CMTimeAdd(origin, CMTime(value: encodedSamples, timescale: 48_000))
                let drift = CMTimeSubtract(alignedNow, expected).seconds
                // Solo re-anclamos si el equipo se suspendió o se congeló más de 500 ms; nunca retrocede.
                if drift > 0.50 {
                    encodeOriginPTS = alignedNow
                    encodedSamples = 0
                    packetPTS = alignedNow
                } else {
                    packetPTS = expected
                }
            } else {
                encodeOriginPTS = alignedNow
                encodedSamples = 0
                packetPTS = alignedNow
            }
            encodedSamples += Int64(frames)
        }
        lock.unlock()

        // Cada canal lee su buffer con su propio candado rápido: cero bloqueo entre fuentes.
        let desktopSamples: [Float]? = desktopEnabled ? {
            desktopLock.lock()
            defer { desktopLock.unlock() }
            return desktopBuf.read(frames: frames)
        }() : nil
        let voiceSamples: [Float]? = voiceEnabled ? {
            voiceLock.lock()
            defer { voiceLock.unlock() }
            return voiceBuf.read(frames: frames)
        }() : nil
        let macSamples: [Float]? = macEnabled ? {
            macLock.lock()
            defer { macLock.unlock() }
            return macBuf.read(frames: frames)
        }() : nil
        let guestSamples: [Float]? = guestEnabled ? {
            guestLock.lock()
            defer { guestLock.unlock() }
            return guestBuf.read(frames: frames)
        }() : nil

        var mixed = [Float](repeating: 0, count: need)
        var micPeak: Float = 0
        var mPeak: Float = 0

        let targetLiveScale: Float = hush ? 0.0 : 1.0
        let startLiveScale = smoothLiveScale
        let liveDelta = (targetLiveScale - startLiveScale) / Float(frames)
        smoothLiveScale = targetLiveScale

        let targetDesktopGain = cfg.desktopMuted ? 0 : cfg.desktopGain
        let startDesktopGain = smoothDesktopGain
        let desktopDelta = (targetDesktopGain - startDesktopGain) / Float(frames)
        smoothDesktopGain = targetDesktopGain

        let targetMacGain = cfg.macMicMuted ? 0 : cfg.macMicGain
        let startMacGain = smoothMacMixGain
        let macDelta = (targetMacGain - startMacGain) / Float(frames)
        smoothMacMixGain = targetMacGain

        let targetBedGain = useBed ? cfg.bedGain : 0
        let startBedGain = smoothBedGain
        let bedDelta = (targetBedGain - startBedGain) / Float(frames)
        smoothBedGain = targetBedGain

        if startLiveScale > 0.0001 || targetLiveScale > 0.0001 {
            if let v = voiceSamples {
                for f in 0..<frames {
                    let ls = startLiveScale + liveDelta * Float(f + 1)
                    mixed[f * 2] += v[f * 2] * ls
                    mixed[f * 2 + 1] += v[f * 2 + 1] * ls
                }
            }

            if let m = macSamples {
                for f in 0..<frames {
                    let ls = startLiveScale + liveDelta * Float(f + 1)
                    let mg = (startMacGain + macDelta * Float(f + 1)) * 0.85 * ls
                    let sl = m[f * 2] * mg
                    let sr = m[f * 2 + 1] * mg
                    mixed[f * 2] += sl
                    mixed[f * 2 + 1] += sr
                    micPeak = max(micPeak, max(abs(sl), abs(sr)))
                }
            }

            if let d = desktopSamples {
                for f in 0..<frames {
                    let ls = startLiveScale + liveDelta * Float(f + 1)
                    let dg = (startDesktopGain + desktopDelta * Float(f + 1)) * 0.85 * ls
                    let sl = d[f * 2] * dg
                    let sr = d[f * 2 + 1] * dg
                    mixed[f * 2] += sl
                    mixed[f * 2 + 1] += sr
                    dPeak = max(dPeak, max(abs(sl), abs(sr)))
                }
            }

            if let g = guestSamples {
                for f in 0..<frames {
                    let ls = startLiveScale + liveDelta * Float(f + 1)
                    mixed[f * 2] += g[f * 2] * ls
                    mixed[f * 2 + 1] += g[f * 2 + 1] * ls
                }
            }
        }

        var bedPeak: Float = 0
        if (useBed || startBedGain > 0.0001), let pull {
            let bed = pull(need)
            var monitored = [Float](repeating: 0, count: need)
            for f in 0..<frames {
                let bg = startBedGain + bedDelta * Float(f + 1)
                let sl = (f * 2 < bed.count ? bed[f * 2] : 0) * bg
                let sr = (f * 2 + 1 < bed.count ? bed[f * 2 + 1] : 0) * bg
                mixed[f * 2] += sl
                mixed[f * 2 + 1] += sr
                monitored[f * 2] = sl
                monitored[f * 2 + 1] = sr
                bedPeak = max(bedPeak, max(abs(sl), abs(sr)))
            }
            if cfg.monitorEnabled && (targetBedGain > 0.001 || startBedGain > 0.001) {
                monitor.pushBed(monitored)
            }
        }

        if cfg.autoMaster {
            autoMaster.process(&mixed)
        } else {
            // Limitador suave siempre activo a -1 dBFS: jamás recorta en seco (evita distorsión digital).
            YouTubeAutoMaster.softLimit(&mixed)
        }

        for i in 0..<need {
            let a = abs(mixed[i])
            if a > mPeak { mPeak = a }
        }

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastLevelReportTime >= 0.05 {
            lastLevelReportTime = now
            onLevels?(AudioLevels(voicePeak: vPeak, guitarPeak: gPeak, desktopPeak: dPeak, macMicPeak: micPeak, masterPeak: mPeak, bedPeak: bedPeak, guestPeak: guestPeak))
        }

        guard doEncode, packetPTS.isValid else { return }
        onPCM?(mixed, packetPTS)
        guard let packet = encoder.encode(mixed) else { return }
        onPacket?(Data(packet), packetPTS)
    }
}

final class MacMic {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    var onSamples: (([Float]) -> Void)?

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw FrescoError.capture("No hay un micrófono del Mac disponible.")
        }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false) else {
            throw FrescoError.capture("No pude preparar el micrófono.")
        }
        converter = AVAudioConverter(from: format, to: target)
        converter?.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.convert(buffer, target: target)
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func convert(_ buffer: AVAudioPCMBuffer, target: AVAudioFormat) {
        let srcRate = max(buffer.format.sampleRate, 8_000)
        let neededCap = max(4096, AVAudioFrameCount(ceil(Double(buffer.frameLength) * 48_000.0 / srcRate)) + 64)
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: neededCap) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        let frames = Int(output.frameLength)
        guard error == nil, frames > 0, let channels = output.floatChannelData else { return }
        var samples = [Float](repeating: 0, count: frames * 2)
        let left = channels[0]
        let right = output.format.channelCount > 1 ? channels[1] : channels[0]
        for index in 0..<frames {
            samples[index * 2] = left[index]
            samples[index * 2 + 1] = right[index]
        }
        onSamples?(samples)
    }
}

/// Captura directa por hardware CoreAudio HAL (CATapDescription) de todo el audio del escritorio
/// (Capzule, YouTube, Apple Music, navegador) excluyendo el propio proceso de Conex Studio.
/// Usa un IOProc nativo en el hilo de tiempo real de CoreAudio → anillo SPSC wait-free (32 768 cuadros)
/// → cola de remuestreo dedicada: cero asignaciones, cero candados y cero saltos de buffer incluso
/// bajo carga térmica o callbacks chicos (64/128 cuadros).
final class DesktopAudioTap {
    var onSamples: (([Float]) -> Void)?
    private var tapID: AudioObjectID = 0
    private var aggID: AudioDeviceID = 0
    private var ioProcID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "fresco.desktop.tap", qos: .userInteractive)
    private var signalSource: DispatchSourceUserDataAdd?
    private let ring = LockFreeAudioRing(capacityFrames: 32768)
    private let rtScratchCapacityFrames = 8192
    private let rtScratch: UnsafeMutableBufferPointer<Float>
    private let drainScratchCapacityFrames = 4096
    private let drainScratch: UnsafeMutableBufferPointer<Float>
    private let resampler = StereoResampler(targetRate: 48_000)
    private var staging: [Float] = []
    private let minBatchFloats = 512 // Agrupa callbacks chicos (64/128 cuadros de Capzule) antes de remuestrear
    private var tapSampleRate: Double = 48_000
    private var formatListener: AudioObjectPropertyListenerBlock?
    private var running = false

    init() {
        rtScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: rtScratchCapacityFrames * 2)
        rtScratch.initialize(repeating: 0)
        drainScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: drainScratchCapacityFrames * 2)
        drainScratch.initialize(repeating: 0)
    }

    func start() -> Bool {
        if running { return true }
        guard #available(macOS 14.2, *) else { return false }
        var myPID = ProcessInfo.processInfo.processIdentifier
        var procObjID: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            UInt32(MemoryLayout<pid_t>.size),
            &myPID,
            &size,
            &procObjID
        )

        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: procObjID != 0 ? [procObjID] : [])
        let tapUUID = UUID()
        tapDesc.uuid = tapUUID
        tapDesc.isPrivate = true

        var createdTapID: AudioObjectID = 0
        guard AudioHardwareCreateProcessTap(tapDesc, &createdTapID) == noErr, createdTapID != 0 else {
            return false
        }

        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ConexStudioDesktopTap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ],
            ],
        ]
        var createdAggID: AudioDeviceID = 0
        guard AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &createdAggID) == noErr, createdAggID != 0 else {
            AudioHardwareDestroyProcessTap(createdTapID)
            return false
        }

        Self.requestSafeBufferSize(deviceID: createdAggID, desiredFrames: 512)
        ring.resetStopped()
        tapSampleRate = Self.querySampleRate(tapID: createdTapID, aggID: createdAggID)
        resampler.reset()
        staging.removeAll(keepingCapacity: true)
        staging.reserveCapacity(4096)

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            let updatedRate = Self.querySampleRate(tapID: createdTapID, aggID: createdAggID)
            if abs(updatedRate - self.tapSampleRate) >= 1.0 {
                self.tapSampleRate = updatedRate
                self.resampler.reset()
                self.staging.removeAll(keepingCapacity: true)
            }
        }
        var tapFmtAddr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var fmtAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var defaultOutAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(createdTapID, &tapFmtAddr, queue, listener)
        AudioObjectAddPropertyListenerBlock(createdAggID, &rateAddr, queue, listener)
        AudioObjectAddPropertyListenerBlock(createdAggID, &fmtAddr, queue, listener)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultOutAddr, queue, listener)
        self.formatListener = listener

        let source = DispatchSource.makeUserDataAddSource(queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainRing()
        }
        self.signalSource = source
        source.resume()

        var createdProcID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcID(
            createdAggID,
            DesktopAudioTap.ioProc,
            Unmanaged.passUnretained(self).toOpaque(),
            &createdProcID
        )
        guard status == noErr, let createdProcID, AudioDeviceStart(createdAggID, createdProcID) == noErr else {
            source.cancel()
            self.signalSource = nil
            AudioObjectRemovePropertyListenerBlock(createdTapID, &tapFmtAddr, queue, listener)
            AudioObjectRemovePropertyListenerBlock(createdAggID, &rateAddr, queue, listener)
            AudioObjectRemovePropertyListenerBlock(createdAggID, &fmtAddr, queue, listener)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultOutAddr, queue, listener)
            self.formatListener = nil
            if let createdProcID { AudioDeviceDestroyIOProcID(createdAggID, createdProcID) }
            AudioHardwareDestroyAggregateDevice(createdAggID)
            AudioHardwareDestroyProcessTap(createdTapID)
            return false
        }

        // Volvemos a verificar la tasa tras arrancar el dispositivo agregado, cuando el tap ya enganchó el reloj real.
        queue.async { [weak self] in
            guard let self else { return }
            let liveRate = Self.querySampleRate(tapID: createdTapID, aggID: createdAggID)
            if abs(liveRate - self.tapSampleRate) >= 1.0 {
                self.tapSampleRate = liveRate
                self.resampler.reset()
                self.staging.removeAll(keepingCapacity: true)
            }
        }

        self.tapID = createdTapID
        self.aggID = createdAggID
        self.ioProcID = createdProcID
        self.running = true
        return true
    }

    func stop() {
        guard running else { return }
        running = false
        if let listener = formatListener {
            var tapFmtAddr = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var rateAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var fmtAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamFormat,
                mScope: kAudioObjectPropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var defaultOutAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if tapID != 0 {
                AudioObjectRemovePropertyListenerBlock(tapID, &tapFmtAddr, queue, listener)
            }
            if aggID != 0 {
                AudioObjectRemovePropertyListenerBlock(aggID, &rateAddr, queue, listener)
                AudioObjectRemovePropertyListenerBlock(aggID, &fmtAddr, queue, listener)
            }
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultOutAddr, queue, listener)
        }
        formatListener = nil
        if let ioProcID, aggID != 0 {
            AudioDeviceStop(aggID, ioProcID)
            AudioDeviceDestroyIOProcID(aggID, ioProcID)
        }
        ioProcID = nil
        signalSource?.cancel()
        signalSource = nil
        if aggID != 0 {
            AudioHardwareDestroyAggregateDevice(aggID)
            aggID = 0
        }
        if tapID != 0 {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = 0
        }
        queue.sync {
            ring.resetStopped()
            staging.removeAll(keepingCapacity: true)
            resampler.reset()
        }
    }

    private func drainRing() {
        let dst = drainScratch.baseAddress!
        while true {
            let frames = ring.read(into: dst, maxFrames: drainScratchCapacityFrames)
            if frames <= 0 { break }
            let floats = frames * 2
            if staging.isEmpty && floats >= minBatchFloats {
                let block = Array(UnsafeBufferPointer(start: dst, count: floats))
                let out48k = resampler.process(block, sampleRate: tapSampleRate)
                if !out48k.isEmpty {
                    onSamples?(out48k)
                }
            } else {
                staging.append(contentsOf: UnsafeBufferPointer(start: dst, count: floats))
                if staging.count >= minBatchFloats {
                    let batch = staging
                    staging.removeAll(keepingCapacity: true)
                    let out48k = resampler.process(batch, sampleRate: tapSampleRate)
                    if !out48k.isEmpty {
                        onSamples?(out48k)
                    }
                }
            }
        }
    }

    /// Callback nativo en el hilo de tiempo real de CoreAudio: cero allocs, cero candados.
    private static let ioProc: AudioDeviceIOProc = { _, _, inInputData, _, _, _, inClientData in
        guard let inClientData else { return noErr }
        let tap = Unmanaged<DesktopAudioTap>.fromOpaque(inClientData).takeUnretainedValue()
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        guard let first = abl.first, let mData = first.mData, first.mDataByteSize > 0 else { return noErr }

        let scratch = tap.rtScratch.baseAddress!
        let maxChunk = tap.rtScratchCapacityFrames
        var wroteAny = false

        if abl.count == 1 {
            let channels = max(1, Int(first.mNumberChannels))
            let totalFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let frames = totalFloats / channels
            guard frames > 0 else { return noErr }
            let ptr = mData.assumingMemoryBound(to: Float.self)
            var offset = 0
            while offset < frames {
                let n = min(frames - offset, maxChunk)
                if channels == 2 {
                    let srcOff = offset * 2
                    for i in 0..<(n * 2) {
                        let s = ptr[srcOff + i]
                        scratch[i] = s.isFinite ? s : 0
                    }
                } else if channels == 1 {
                    for i in 0..<n {
                        let raw = ptr[offset + i]
                        let s = raw.isFinite ? raw : 0
                        scratch[i * 2] = s
                        scratch[i * 2 + 1] = s
                    }
                } else {
                    for i in 0..<n {
                        let baseIdx = (offset + i) * channels
                        let l = ptr[baseIdx]
                        let r = ptr[baseIdx + 1]
                        scratch[i * 2] = l.isFinite ? l : 0
                        scratch[i * 2 + 1] = r.isFinite ? r : 0
                    }
                }
                if tap.ring.write(scratch, frames: n) > 0 { wroteAny = true }
                offset += n
            }
        } else if abl.count >= 2, let secondData = abl[1].mData {
            let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            guard frames > 0 else { return noErr }
            let left = mData.assumingMemoryBound(to: Float.self)
            let right = secondData.assumingMemoryBound(to: Float.self)
            var offset = 0
            while offset < frames {
                let n = min(frames - offset, maxChunk)
                for i in 0..<n {
                    let l = left[offset + i]
                    let r = right[offset + i]
                    scratch[i * 2] = l.isFinite ? l : 0
                    scratch[i * 2 + 1] = r.isFinite ? r : 0
                }
                if tap.ring.write(scratch, frames: n) > 0 { wroteAny = true }
                offset += n
            }
        }

        if wroteAny {
            tap.signalSource?.add(data: 1)
        }
        return noErr
    }

    private static func requestSafeBufferSize(deviceID: AudioDeviceID, desiredFrames: UInt32) {
        var range = AudioValueRange(mMinimum: 0, mMaximum: 0)
        var rangeSize = UInt32(MemoryLayout<AudioValueRange>.size)
        var rangeAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSizeRange,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var target = desiredFrames
        if AudioObjectGetPropertyData(deviceID, &rangeAddr, 0, nil, &rangeSize, &range) == noErr,
           range.mMaximum >= range.mMinimum, range.mMaximum > 0 {
            let clamped = min(max(Double(desiredFrames), range.mMinimum), range.mMaximum)
            target = UInt32(clamped.rounded())
        }
        var sizeAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectSetPropertyData(deviceID, &sizeAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &target)
    }

    private static func querySampleRate(tapID: AudioObjectID, aggID: AudioDeviceID) -> Double {
        if tapID != 0 {
            var tapASBD = AudioStreamBasicDescription()
            var tapSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            var tapFmtAddr = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(tapID, &tapFmtAddr, 0, nil, &tapSize, &tapASBD) == noErr,
               tapASBD.mSampleRate >= 8_000 {
                return tapASBD.mSampleRate
            }
        }
        var asbd = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var fmtAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(aggID, &fmtAddr, 0, nil, &asbdSize, &asbd) == noErr,
           asbd.mSampleRate >= 8_000 {
            return asbd.mSampleRate
        }
        var nominal: Float64 = 48_000
        var nominalSize = UInt32(MemoryLayout<Float64>.size)
        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(aggID, &rateAddr, 0, nil, &nominalSize, &nominal) == noErr,
           nominal >= 8_000 {
            return nominal
        }
        return 48_000
    }

    deinit {
        stop()
        rtScratch.deallocate()
        drainScratch.deallocate()
    }
}
