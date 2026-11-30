import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

struct EncodedFrame {
    var avcc: Data
    var pts: CMTime
    var dts: CMTime
    var keyframe: Bool
    var format: CMFormatDescription?
    var sample: CMSampleBuffer?
}

/// Hardware H.264 only. A software fallback is refused: on an 8 GB M1 that is the heat.
final class HardwareEncoder {
    let width: Int
    let height: Int
    let fps: Int
    private var session: VTCompressionSession?
    private let cond = NSCondition()
    private var inFlight = 0
    private let limit: Int
    private var closed = false
    private(set) var hardware = false
    private(set) var encoded = 0
    private(set) var dropped = 0
    var onFrame: ((EncodedFrame) -> Void)?
    private(set) var warnings: [String] = []

    init(width: Int, height: Int, fps: Int, bitrate: Int, inFlight limit: Int = 5) throws {
        self.width = width
        self.height = height
        self.fps = max(1, fps)
        self.limit = max(1, limit)
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
        ]
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: NSNumber(value: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var raw: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: attrs as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &raw
        )
        guard status == noErr, let raw else { throw FrescoError.encoder(status) }
        session = raw
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue as Any)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse as Any)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_AverageBitRate, bitrate as CFNumber)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, (fps * 2) as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 2 as CFNumber)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        let bytesPerSecond = Double(bitrate) / 8.0 * 1.25
        set(kVTCompressionPropertyKey_DataRateLimits, [NSNumber(value: bytesPerSecond), NSNumber(value: 1)] as CFArray)
        VTCompressionSessionPrepareToEncodeFrames(raw)
        hardware = readHardware(raw)
    }

    func encode(_ buffer: CVPixelBuffer, pts: CMTime, forceKeyframe: Bool, wait: Bool) -> Bool {
        guard let session else { return false }
        cond.lock()
        if closed {
            cond.unlock()
            return false
        }
        if wait {
            let deadline = Date().addingTimeInterval(2)
            while inFlight >= limit && !closed {
                if !cond.wait(until: deadline) {
                    cond.unlock()
                    return false
                }
            }
        } else if inFlight >= limit {
            dropped += 1
            cond.unlock()
            return false
        }
        inFlight += 1
        cond.unlock()

        var properties: CFDictionary?
        if forceKeyframe {
            properties = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }
        var flags = VTEncodeInfoFlags()
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: buffer,
            presentationTimeStamp: pts,
            duration: duration,
            frameProperties: properties,
            infoFlagsOut: &flags
        ) { [weak self] status, info, sample in
            self?.finish(status: status, flags: info, sample: sample)
        }
        if status != noErr {
            finish(status: status, flags: flags, sample: nil)
            return false
        }
        return true
    }

    func finish() {
        guard let session else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        cond.lock()
        closed = true
        self.session = nil
        cond.broadcast()
        cond.unlock()
    }

    private func finish(status: OSStatus, flags: VTEncodeInfoFlags, sample: CMSampleBuffer?) {
        cond.lock()
        inFlight = max(0, inFlight - 1)
        if flags.rawValue & 1 != 0 { dropped += 1 }
        if status == noErr { encoded += 1 }
        cond.signal()
        cond.unlock()
        guard status == noErr, let sample, let buffer = CMSampleBufferGetDataBuffer(sample) else { return }
        if !hardware, let session {
            hardware = readHardware(session)
        }
        let length = CMBlockBufferGetDataLength(buffer)
        guard length > 0 else { return }
        var data = Data(count: length)
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: length, destination: base)
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        var dts = CMSampleBufferGetDecodeTimeStamp(sample)
        if !dts.isValid { dts = pts }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        onFrame?(EncodedFrame(
            avcc: data,
            pts: pts,
            dts: dts,
            keyframe: !notSync,
            format: CMSampleBufferGetFormatDescription(sample),
            sample: sample
        ))
    }

    private func set(_ key: CFString, _ value: Any) {
        guard let session else { return }
        let status = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
        if status != noErr {
            warnings.append("propiedad \(status)")
        }
    }

    private func readHardware(_ session: VTCompressionSession) -> Bool {
        var raw: Unmanaged<CFTypeRef>?
        let status = VTSessionCopyProperty(
            session,
            key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
            allocator: kCFAllocatorDefault,
            valueOut: &raw
        )
        guard status == noErr, let raw else { return false }
        let value = raw.takeRetainedValue()
        if let flag = value as? Bool { return flag }
        return CFGetTypeID(value) == CFBooleanGetTypeID() && CFBooleanGetValue((value as! CFBoolean))
    }
}

public struct HardwareReport: Equatable {
    public var hardware: Bool
    public var frames: Int
    public var expected: Int
    public var cpuPercent: Double
    public var memoryMB: Double
    public var seconds: Double
    public var chip: String
    public var ramGB: Int
    public var passed: Bool
    public var text: String
}

public enum HardwareCheck {
    public static func run(seconds: Double = 2) -> HardwareReport {
        let width = 1920
        let height = 1080
        let fps = 60
        let expected = max(1, Int((seconds * Double(fps)).rounded()))
        let chip = machineChip()
        let ram = machineRAMGB()
        guard let buffer = makeBuffer(width: width, height: height) else {
            return report(hardware: false, frames: 0, expected: expected, cpu: 0, memory: 0, seconds: 0, chip: chip, ram: ram, note: "no pude crear un cuadro de prueba")
        }
        guard let encoder = try? HardwareEncoder(width: width, height: height, fps: fps, bitrate: 6_000_000, inFlight: 1) else {
            return report(hardware: false, frames: 0, expected: expected, cpu: 0, memory: 0, seconds: 0, chip: chip, ram: ram, note: "el encoder de hardware no arrancó")
        }
        let before = ProcessSample.now()
        let start = CFAbsoluteTimeGetCurrent()
        var misses = 0
        for index in 0..<expected {
            let target = start + Double(index) / Double(fps)
            let now = CFAbsoluteTimeGetCurrent()
            if target > now { Thread.sleep(forTimeInterval: target - now) }
            let pts = CMTime(value: Int64(index), timescale: CMTimeScale(fps))
            if !encoder.encode(buffer, pts: pts, forceKeyframe: index == 0, wait: true) {
                misses += 1
                if misses > 5 { break }
            }
        }
        encoder.finish()
        let wall = max(0.001, CFAbsoluteTimeGetCurrent() - start)
        let after = ProcessSample.now()
        let cpu = after.cpuPercent(since: before, wall: wall)
        return report(
            hardware: encoder.hardware,
            frames: encoder.encoded,
            expected: expected,
            cpu: cpu,
            memory: after.memoryMB,
            seconds: wall,
            chip: chip,
            ram: ram,
            note: nil
        )
    }

    private static func report(hardware: Bool, frames: Int, expected: Int, cpu: Double, memory: Double, seconds: Double, chip: String, ram: Int, note: String?) -> HardwareReport {
        let passed = hardware && frames >= expected - 3 && cpu < 150
        var lines = [
            "Fresco",
            "chip: \(chip)",
            "ram: \(ram) GB",
            "encoder: \(hardware ? "hardware" : "no")",
            "cuadros: \(frames)/\(expected)",
            String(format: "cpu del proceso: %.1f%%", cpu),
            String(format: "memoria: %.0f MB", memory),
            String(format: "pared: %.2f s", seconds),
            "esto mide solo el encoder, sin el iPhone y sin la red",
            "resultado: \(passed ? "frio" : "revisar")",
        ]
        if let note { lines.append(note) }
        return HardwareReport(
            hardware: hardware,
            frames: frames,
            expected: expected,
            cpuPercent: cpu,
            memoryMB: memory,
            seconds: seconds,
            chip: chip,
            ramGB: ram,
            passed: passed,
            text: lines.joined(separator: "\n")
        )
    }

    private static func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let y = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            let bytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * CVPixelBufferGetHeightOfPlane(buffer, 0)
            memset(y, 16, bytes)
        }
        if let uv = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
            let bytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1)
            memset(uv, 128, bytes)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }
}
