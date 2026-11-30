import AVFoundation
import CoreMedia
import Foundation

public final class MP4Recorder {
    private let queue = DispatchQueue(label: "fresco.record.mp4")
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var audioFormat: CMAudioFormatDescription?
    private var sessionStarted = false
    private var isClosed = false
    private let stateLock = NSLock()
    public private(set) var url: URL?

    public init() {}

    public func start(width: Int, height: Int) throws -> URL {
        let directory = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fresco", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let values = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = values.volumeAvailableCapacityForImportantUsage, free < 2_000_000_000 {
            throw FrescoError.capture("Quedan menos de 2 GB libres en disco. No grabo para proteger el sistema.")
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let fileURL = directory.appendingPathComponent("Fresco-\(formatter.string(from: Date())).mp4")

        // 1. Video format hint for passthrough H.264
        var videoFormat: CMFormatDescription?
        let vStatus = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCMVideoCodecType_H264,
            width: Int32(width),
            height: Int32(height),
            extensions: nil,
            formatDescriptionOut: &videoFormat
        )
        guard vStatus == noErr, let videoFormat else {
            throw FrescoError.capture("No pude configurar el contenedor de video MP4.")
        }

        // 2. Audio format for uncompressed 48 kHz stereo PCM input
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var audioFormatDesc: CMAudioFormatDescription?
        let aStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &audioFormatDesc
        )
        guard aStatus == noErr, let audioFormatDesc else {
            throw FrescoError.capture("No pude configurar el canal de audio para la grabación.")
        }
        self.audioFormat = audioFormatDesc

        // 3. Initialize AVAssetWriter with fragmenting for crash recovery
        let assetWriter = try AVAssetWriter(outputURL: fileURL, fileType: .mp4)
        assetWriter.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)

        // Video passthrough input (Zero CPU re-encoding)
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: videoFormat)
        vInput.expectsMediaDataInRealTime = true
        guard assetWriter.canAdd(vInput) else {
            throw FrescoError.capture("No pude inicializar la pista de video en el archivo MP4.")
        }
        assetWriter.add(vInput)
        self.videoInput = vInput

        // Audio AAC encoding input
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192000
        ]
        let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        aInput.expectsMediaDataInRealTime = true
        guard assetWriter.canAdd(aInput) else {
            throw FrescoError.capture("No pude inicializar la pista de audio en el archivo MP4.")
        }
        assetWriter.add(aInput)
        self.audioInput = aInput

        guard assetWriter.startWriting() else {
            throw FrescoError.capture("Error iniciando la escritura del archivo MP4: \(assetWriter.error?.localizedDescription ?? "desconocido")")
        }

        self.writer = assetWriter
        self.url = fileURL
        self.sessionStarted = false
        self.isClosed = false
        return fileURL
    }

    public func writeVideo(_ sample: CMSampleBuffer) {
        queue.async { [weak self] in
            guard let self, let writer = self.writer, let input = self.videoInput else { return }
            self.stateLock.lock()
            if self.isClosed || writer.status != .writing {
                self.stateLock.unlock()
                return
            }
            if !self.sessionStarted {
                // Si la grabación parte con la transmisión ya andando, se espera un cuadro clave:
                // un MP4 que empieza en un cuadro intermedio se ve roto hasta el siguiente.
                guard Self.isKeyframe(sample) else {
                    self.stateLock.unlock()
                    return
                }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                writer.startSession(atSourceTime: pts)
                self.sessionStarted = true
            }
            self.stateLock.unlock()

            if input.isReadyForMoreMediaData {
                input.append(sample)
            }
        }
    }

    private static func isKeyframe(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else { return true }
        return (first[kCMSampleAttachmentKey_NotSync] as? Bool) != true
    }

    public func writeAudio(_ floats: [Float], pts: CMTime) {
        guard !floats.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, let writer = self.writer, let input = self.audioInput, let format = self.audioFormat else { return }
            self.stateLock.lock()
            guard !self.isClosed, self.sessionStarted, writer.status == .writing else {
                self.stateLock.unlock()
                return
            }
            self.stateLock.unlock()

            guard input.isReadyForMoreMediaData else { return }

            let frameCount = floats.count / 2
            let byteCount = floats.count * MemoryLayout<Float>.size
            var block: CMBlockBuffer?
            let bStatus = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: byteCount,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: byteCount,
                flags: 0,
                blockBufferOut: &block
            )
            guard bStatus == noErr, let block else { return }

            floats.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
                }
            }

            var timing = CMSampleTimingInfo(
                duration: CMTime(value: CMTimeValue(frameCount), timescale: 48000),
                presentationTimeStamp: pts,
                decodeTimeStamp: .invalid
            )
            var sampleBuffer: CMSampleBuffer?
            let sStatus = CMSampleBufferCreate(
                allocator: kCFAllocatorDefault,
                dataBuffer: block,
                dataReady: true,
                makeDataReadyCallback: nil,
                refcon: nil,
                formatDescription: format,
                sampleCount: frameCount,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleSizeEntryCount: 0,
                sampleSizeArray: nil,
                sampleBufferOut: &sampleBuffer
            )
            guard sStatus == noErr, let sampleBuffer else { return }
            input.append(sampleBuffer)
        }
    }

    public func stop() {
        stateLock.lock()
        guard !isClosed, let writer = writer else {
            stateLock.unlock()
            return
        }
        isClosed = true
        stateLock.unlock()

        queue.sync {
            videoInput?.markAsFinished()
            audioInput?.markAsFinished()
            let sem = DispatchSemaphore(value: 0)
            writer.finishWriting {
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 2)
            self.writer = nil
            self.videoInput = nil
            self.audioInput = nil
        }
    }
}
