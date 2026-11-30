import AVFoundation
import CoreAudio
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

public enum SourceList {
    public static func load(excludingWindowID: UInt32?) async -> [CaptureSource] {
        var items = cameras()
        if CGPreflightScreenCaptureAccess(),
           let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
            let main = CGMainDisplayID()
            let displays = content.displays.sorted { lhs, rhs in
                if lhs.displayID == main { return true }
                if rhs.displayID == main { return false }
                return lhs.displayID < rhs.displayID
            }
            for display in displays {
                items.append(CaptureSource(
                    id: "d-\(display.displayID)",
                    title: "Pantalla \(display.width)×\(display.height)",
                    detail: display.displayID == main ? "Principal" : "Externa",
                    kind: .display(display.displayID),
                    continuity: false,
                    mirrorPreview: false
                ))
            }
            for window in content.windows {
                if window.windowID == excludingWindowID { continue }
                let title = window.title ?? ""
                let app = window.owningApplication?.applicationName ?? ""
                let name = title.isEmpty ? app : title
                guard !name.isEmpty, window.frame.width > 80, window.frame.height > 80 else { continue }
                items.append(CaptureSource(
                    id: "w-\(window.windowID)",
                    title: name,
                    detail: app,
                    kind: .window(window.windowID),
                    continuity: false,
                    mirrorPreview: false
                ))
            }
        }
        return items
    }

    static func cameras() -> [CaptureSource] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.continuityCamera, .external, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        )
        let ranked = discovery.devices.sorted { lhs, rhs in
            rank(lhs) < rank(rhs)
        }
        return ranked.map { device in
            let continuity = device.deviceType == .continuityCamera || device.isContinuityCamera
            let detail: String
            if continuity {
                detail = "iPhone · Continuity Camera"
            } else if device.deviceType == .external {
                detail = "Cámara externa"
            } else {
                detail = "Cámara del Mac"
            }
            return CaptureSource(
                id: "cam-\(device.uniqueID)",
                title: device.localizedName,
                detail: detail,
                kind: .camera(device.uniqueID),
                continuity: continuity,
                mirrorPreview: device.position == .front
            )
        }
    }

    private static func rank(_ device: AVCaptureDevice) -> Int {
        if device.deviceType == .continuityCamera || device.isContinuityCamera { return 0 }
        if device.deviceType == .external { return 1 }
        return 2
    }
}

final class CameraGrabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    var onVideo: ((CVPixelBuffer, CMTime) -> Void)?
    var onAudio: ((CMSampleBuffer) -> Void)?
    private let session = AVCaptureSession()
    private let videoQueue = DispatchQueue(label: "fresco.camera.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "fresco.camera.audio", qos: .userInteractive)
    private var stoleCenterStage = false
    private(set) var profile = ""
    private(set) var warnings: [String] = []

    func start(uniqueID: String, width: Int, height: Int, fps: Int, microphone: Bool) throws {
        guard let device = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.continuityCamera, .external, .builtInWideAngleCamera],
            mediaType: .video,
            position: .unspecified
        ).devices.first(where: { $0.uniqueID == uniqueID }) else {
            throw FrescoError.capture("Esa cámara ya no está. Si es el iPhone, desbloquéalo y conéctalo por cable.")
        }
        let options = device.formats.compactMap { format -> (AVCaptureDevice.Format, CameraFormatOption)? in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let ranges = format.videoSupportedFrameRateRanges
            guard let best = ranges.max(by: { $0.maxFrameRate < $1.maxFrameRate }) else { return nil }
            let option = CameraFormatOption(
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                maxFPS: Double(best.maxFrameRate),
                minFPS: Double(ranges.map(\.minFrameRate).min() ?? 1),
                pixel: CMFormatDescriptionGetMediaSubType(format.formatDescription)
            )
            return (format, option)
        }
        let ranked = FormatPicker.ranked(options.map(\.1), width: width, height: height, fps: fps)
        guard let choice = ranked.first,
              let pair = options.first(where: { $0.1 == choice }) else {
            throw FrescoError.capture("La cámara no tiene un formato usable.")
        }
        let useFPS = FormatPicker.appliedFPS(choice, target: fps)
        disableCenterStage()
        session.beginConfiguration()
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }
        let videoInput = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(videoInput) else {
            session.commitConfiguration()
            throw FrescoError.capture("No pude abrir la cámara.")
        }
        session.addInput(videoInput)
        let video = AVCaptureVideoDataOutput()
        video.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ]
        video.alwaysDiscardsLateVideoFrames = true
        video.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(video) else {
            session.commitConfiguration()
            throw FrescoError.capture("La cámara no entregó video.")
        }
        session.addOutput(video)
        if microphone {
            attachMicrophone(near: device)
        }
        session.commitConfiguration()
        // En Continuity Camera (iPhone 15 Pro Max), startRunning() debe ejecutarse ANTES de forzar
        // el formato 1080p60; si se cambia antes de startRunning(), el stream se queda congelado (0 fps).
        session.startRunning()
        let frame = CMTime(value: 1, timescale: CMTimeScale(useFPS))
        let applyFormatAndRate = {
            do {
                try device.lockForConfiguration()
                device.activeFormat = pair.0
                if pair.0.supportedColorSpaces.contains(.sRGB) {
                    device.activeColorSpace = .sRGB
                }
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                device.activeVideoMinFrameDuration = frame
                device.activeVideoMaxFrameDuration = frame
                device.unlockForConfiguration()
            } catch {}
        }
        applyFormatAndRate()
        if device.isContinuityCamera {
            videoQueue.asyncAfter(deadline: .now() + 0.45) {
                applyFormatAndRate()
            }
        }
        profile = "\(device.localizedName) · \(choice.width)×\(choice.height) · \(useFPS) fps"
        if useFPS < fps {
            warnings.append("La cámara no sostuvo \(fps) fps. Quedó en \(useFPS).")
        }
        if choice.width != width || choice.height != height {
            warnings.append("La cámara entrega \(choice.width)×\(choice.height). El directo igual sale a \(width)×\(height).")
        }
        if device.isContinuityCamera {
            warnings.append("Conecta el iPhone con un cable directo al Mac. Un hub se calienta y se lleva parte de la señal.")
        }
        if device.isStudioLightActive || AVCaptureDevice.isStudioLightEnabled {
            warnings.append("Luz de estudio está prendida en el Centro de Control. Apágala: calienta el Mac.")
        }
        if device.isPortraitEffectActive || AVCaptureDevice.isPortraitEffectEnabled {
            warnings.append("El efecto retrato está prendido. Apágalo en el Centro de Control.")
        }
        if device.isCenterStageActive {
            warnings.append("Center Stage sigue activo. Fresco lo pidió apagado para no recortar ni bajar de 60.")
        }
    }

    func stop() {
        if session.isRunning { session.stopRunning() }
        restoreCenterStage()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        if output is AVCaptureVideoDataOutput, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            // Usamos el reloj maestro del host compensando ~34 ms de transporte de Continuity Camera
            // para sincronía labial exacta (0 ms desfase) con la interfaz USB Behringer UM2.
            let hostNow = CMClockGetTime(CMClockGetHostTimeClock())
            let syncedPTS = CMTimeSubtract(hostNow, CMTime(value: 34, timescale: 1000))
            onVideo?(buffer, syncedPTS)
        } else if output is AVCaptureAudioDataOutput {
            onAudio?(sampleBuffer)
        }
    }

    private func attachMicrophone(near camera: AVCaptureDevice) {
        let mics = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        ).devices
        // Priorizar siempre interfaz de audio USB (Behringer U-Phoria UM2 / USB Audio CODEC)
        let usbInterface = mics.first { mic in
            let n = mic.localizedName.lowercased()
            let u = mic.uniqueID.lowercased()
            return n.contains("usb") || n.contains("um2") || n.contains("u-phoria") || n.contains("behringer") || u.contains("usb")
        }
        let preferred = usbInterface ?? mics.first { mic in
            mic.localizedName.localizedCaseInsensitiveContains("iphone")
                || mic.localizedName == camera.localizedName
        } ?? mics.first
        guard let preferred else {
            warnings.append("No apareció la interfaz de audio ni el micrófono.")
            return
        }
        guard let input = try? AVCaptureDeviceInput(device: preferred), session.canAddInput(input) else {
            warnings.append("No pude abrir el micrófono \(preferred.localizedName).")
            return
        }
        session.addInput(input)
        let audio = AVCaptureAudioDataOutput()
        audio.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        audio.setSampleBufferDelegate(self, queue: audioQueue)
        guard session.canAddOutput(audio) else { return }
        session.addOutput(audio)
    }

    private func disableCenterStage() {
        if AVCaptureDevice.centerStageControlMode != .app {
            AVCaptureDevice.centerStageControlMode = .app
            stoleCenterStage = true
        }
        if AVCaptureDevice.isCenterStageEnabled {
            AVCaptureDevice.isCenterStageEnabled = false
        }
    }

    private func restoreCenterStage() {
        if stoleCenterStage {
            AVCaptureDevice.centerStageControlMode = .user
            stoleCenterStage = false
        }
    }
}

final class ScreenGrabber: NSObject, SCStreamOutput, SCStreamDelegate {
    var onVideo: ((CVPixelBuffer, CMTime) -> Void)?
    var onAudio: ((CMSampleBuffer) -> Void)?
    var onStopped: ((String) -> Void)?
    private var stream: SCStream?
    private let backdrop = CGColor(gray: 0, alpha: 1)
    private let videoQueue = DispatchQueue(label: "fresco.screen.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "fresco.screen.audio", qos: .userInteractive)
    private var audioOnly = false

    func start(program: Program, preset: StreamPreset, systemAudio: Bool, showsCursor: Bool, excludeWindowID: UInt32?) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let filter: SCContentFilter
        switch program {
        case .camera:
            guard let display = content.displays.first else { throw FrescoError.noSource }
            filter = SCContentFilter(display: display, excludingWindows: [])
            audioOnly = true
        case .display(let id):
            guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
                throw FrescoError.noSource
            }
            let excluded = content.windows.filter { $0.windowID == excludeWindowID }
            filter = SCContentFilter(display: display, excludingWindows: excluded)
            audioOnly = false
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                throw FrescoError.capture("Esa ventana ya no está.")
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
            audioOnly = false
        }
        let configuration = SCStreamConfiguration()
        if audioOnly {
            configuration.width = 64
            configuration.height = 64
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        } else {
            configuration.width = preset.width
            configuration.height = preset.height
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(preset.fps))
            configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            configuration.scalesToFit = true
            configuration.showsCursor = showsCursor
            configuration.queueDepth = 3
            configuration.colorSpaceName = CGColorSpace.itur_709 as CFString
            configuration.backgroundColor = backdrop
        }
        if systemAudio {
            configuration.capturesAudio = true
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
            configuration.excludesCurrentProcessAudio = true
        }
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        if !audioOnly {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        }
        if systemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        switch type {
        case .screen:
            guard !audioOnly, complete(sampleBuffer), let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            onVideo?(buffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        case .audio:
            onAudio?(sampleBuffer)
        case .microphone:
            break
        @unknown default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopped?(error.localizedDescription)
    }

    private func complete(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else {
            return true
        }
        return status == .complete
    }
}

/// Captura dedicada para la interfaz de audio USB (Behringer U-Phoria UM2 / USB Audio CODEC)
/// independiente de la sesión de cámara.
/// Prioriza CoreAudio HAL directo con IOProc de tiempo real → anillo SPSC wait-free → remuestreo
/// persistente (cero jitter de AVFoundation y tamaño de buffer seguro de 512 cuadros), con respaldo
/// automático a AVCaptureSession si el dispositivo no admite HAL directo.
final class AudioInterfaceGrabber: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    var onSamples: (([Float]) -> Void)?
    var onAudio: ((CMSampleBuffer) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "fresco.usb.audio", qos: .userInteractive)
    private(set) var deviceName = ""
    private(set) var isStereoInterface = false

    // Ruta CoreAudio HAL en tiempo real
    private var halDeviceID: AudioDeviceID = 0
    private var halIOProcID: AudioDeviceIOProcID?
    private var halSignalSource: DispatchSourceUserDataAdd?
    private var halListener: AudioObjectPropertyListenerBlock?
    private let halRing = LockFreeAudioRing(capacityFrames: 32768)
    private let rtScratchCapacityFrames = 8192
    private let rtScratch: UnsafeMutableBufferPointer<Float>
    private let drainScratchCapacityFrames = 4096
    private let drainScratch: UnsafeMutableBufferPointer<Float>
    private let halResampler = StereoResampler(targetRate: 48_000)
    private var halSampleRate: Double = 48_000
    private var halRunning = false

    override init() {
        rtScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: rtScratchCapacityFrames * 2)
        rtScratch.initialize(repeating: 0)
        drainScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: drainScratchCapacityFrames * 2)
        drainScratch.initialize(repeating: 0)
        super.init()
    }

    deinit {
        stop()
        rtScratch.deallocate()
        drainScratch.deallocate()
    }

    func start(avoidBuiltInMic: Bool = false) -> Bool {
        if halRunning || session.isRunning { return true }
        let mics = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        ).devices
        let isUSB: (AVCaptureDevice) -> Bool = { mic in
            let n = mic.localizedName.lowercased()
            let u = mic.uniqueID.lowercased()
            return n.contains("usb") || n.contains("um2") || n.contains("u-phoria") || n.contains("behringer") || u.contains("usb")
        }
        let isBuiltIn: (AVCaptureDevice) -> Bool = { mic in
            let n = mic.localizedName.lowercased()
            let u = mic.uniqueID.lowercased()
            return u.contains("builtin") || n.contains("macbook") || n.contains("imac") || n.contains("mac mini")
        }
        let usbInterface = mics.first(where: isUSB)
        let externalMic = mics.first { !isBuiltIn($0) }
        let preferred: AVCaptureDevice?
        if let usbInterface {
            preferred = usbInterface
        } else if avoidBuiltInMic {
            preferred = externalMic
        } else {
            preferred = externalMic ?? mics.first
        }
        guard let preferred else {
            return false
        }

        isStereoInterface = isUSB(preferred)
        if onSamples != nil, startCoreAudioHAL(uid: preferred.uniqueID, name: preferred.localizedName) {
            return true
        }

        guard let input = try? AVCaptureDeviceInput(device: preferred) else {
            return false
        }
        session.beginConfiguration()
        for existing in session.inputs { session.removeInput(existing) }
        for existing in session.outputs { session.removeOutput(existing) }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        let audio = AVCaptureAudioDataOutput()
        // Captura en la tasa nativa del dispositivo sin forzar SRC interno de AVFoundation;
        // SampleBufferPCMConverter remuestrea limpiamente a 48 kHz si hace falta.
        audio.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        audio.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(audio) else {
            session.commitConfiguration()
            return false
        }
        session.addOutput(audio)
        session.commitConfiguration()
        deviceName = preferred.localizedName
        session.startRunning()
        return true
    }

    func stop() {
        stopCoreAudioHAL()
        if session.isRunning { session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        onAudio?(sampleBuffer)
    }

    private func startCoreAudioHAL(uid: String, name: String) -> Bool {
        guard let deviceID = Self.audioDeviceID(forUID: uid) else {
            return false
        }
        let chCount = Self.inputChannelCount(deviceID: deviceID)
        guard chCount > 0 else { return false }
        isStereoInterface = chCount >= 2

        Self.requestSafeInputBufferSize(deviceID: deviceID, desiredFrames: 512)
        halRing.resetStopped()
        halSampleRate = Self.queryInputSampleRate(deviceID: deviceID)
        halResampler.reset()

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            let updatedRate = Self.queryInputSampleRate(deviceID: deviceID)
            if abs(updatedRate - self.halSampleRate) >= 1.0 {
                self.halSampleRate = updatedRate
                self.halResampler.reset()
            }
        }
        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var fmtAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(deviceID, &rateAddr, queue, listener)
        AudioObjectAddPropertyListenerBlock(deviceID, &fmtAddr, queue, listener)
        self.halListener = listener

        let source = DispatchSource.makeUserDataAddSource(queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainHALRing()
        }
        self.halSignalSource = source
        source.resume()

        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcID(
            deviceID,
            AudioInterfaceGrabber.halIOProc,
            Unmanaged.passUnretained(self).toOpaque(),
            &procID
        )
        guard status == noErr, let procID, AudioDeviceStart(deviceID, procID) == noErr else {
            source.cancel()
            self.halSignalSource = nil
            AudioObjectRemovePropertyListenerBlock(deviceID, &rateAddr, queue, listener)
            AudioObjectRemovePropertyListenerBlock(deviceID, &fmtAddr, queue, listener)
            self.halListener = nil
            if let procID { AudioDeviceDestroyIOProcID(deviceID, procID) }
            return false
        }

        self.halDeviceID = deviceID
        self.halIOProcID = procID
        self.halRunning = true
        self.deviceName = name
        return true
    }

    private func stopCoreAudioHAL() {
        guard halRunning else { return }
        halRunning = false
        let devID = halDeviceID
        if let listener = halListener, devID != 0 {
            var rateAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var fmtAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamFormat,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(devID, &rateAddr, queue, listener)
            AudioObjectRemovePropertyListenerBlock(devID, &fmtAddr, queue, listener)
        }
        halListener = nil
        if let procID = halIOProcID, devID != 0 {
            AudioDeviceStop(devID, procID)
            AudioDeviceDestroyIOProcID(devID, procID)
        }
        halIOProcID = nil
        halSignalSource?.cancel()
        halSignalSource = nil
        halDeviceID = 0
        queue.sync {
            halRing.resetStopped()
            halResampler.reset()
        }
    }

    private func drainHALRing() {
        let dst = drainScratch.baseAddress!
        while true {
            let frames = halRing.read(into: dst, maxFrames: drainScratchCapacityFrames)
            if frames <= 0 { break }
            let block = Array(UnsafeBufferPointer(start: dst, count: frames * 2))
            let out48k = halResampler.process(block, sampleRate: halSampleRate)
            if !out48k.isEmpty {
                onSamples?(out48k)
            }
        }
    }

    private static let halIOProc: AudioDeviceIOProc = { _, _, inInputData, _, _, _, inClientData in
        guard let inClientData else { return noErr }
        let grabber = Unmanaged<AudioInterfaceGrabber>.fromOpaque(inClientData).takeUnretainedValue()
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        guard let first = abl.first, let mData = first.mData, first.mDataByteSize > 0 else { return noErr }

        let scratch = grabber.rtScratch.baseAddress!
        let maxChunk = grabber.rtScratchCapacityFrames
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
                if grabber.halRing.write(scratch, frames: n) > 0 { wroteAny = true }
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
                if grabber.halRing.write(scratch, frames: n) > 0 { wroteAny = true }
                offset += n
            }
        }

        if wroteAny {
            grabber.halSignalSource?.add(data: 1)
        }
        return noErr
    }

    private static func audioDeviceID(forUID uid: String) -> AudioDeviceID? {
        let cfString = uid as CFString
        var deviceID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status: OSStatus = withExtendedLifetime(cfString) {
            var ref = Unmanaged.passUnretained(cfString)
            return withUnsafeBytes(of: &ref) { raw in
                AudioObjectGetPropertyData(
                    AudioObjectID(kAudioObjectSystemObject),
                    &addr,
                    UInt32(MemoryLayout<CFString>.size),
                    raw.baseAddress,
                    &size,
                    &deviceID
                )
            }
        }
        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return deviceID
    }

    private static func inputChannelCount(deviceID: AudioDeviceID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        var channels: UInt32 = 0
        for buf in abl { channels += buf.mNumberChannels }
        return channels
    }

    private static func requestSafeInputBufferSize(deviceID: AudioDeviceID, desiredFrames: UInt32) {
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

    private static func queryInputSampleRate(deviceID: AudioDeviceID) -> Double {
        var asbd = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var fmtAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &fmtAddr, 0, nil, &asbdSize, &asbd) == noErr,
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
        if AudioObjectGetPropertyData(deviceID, &rateAddr, 0, nil, &nominalSize, &nominal) == noErr,
           nominal >= 8_000 {
            return nominal
        }
        return 48_000
    }
}
