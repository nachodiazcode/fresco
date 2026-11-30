import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import os

/// Se ve con: log show --predicate 'subsystem == "cl.ignacio.fresco"' --last 10m
private let trace = Logger(subsystem: "cl.ignacio.fresco", category: "motor")

/// Deja pasar una sola vez, desde cualquier hilo.
private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

public final class StreamEngine {
    public var onStats: ((EngineStats) -> Void)?
    public var onPreview: ((CVPixelBuffer) -> Void)?
    public var onLog: ((String) -> Void)?
    public var onStopped: ((String?) -> Void)?
    public var onLevels: ((AudioLevels) -> Void)?

    private let life = NSLock()
    private let sessionQueue = DispatchQueue(label: "fresco.session", qos: .userInitiated)
    private var running = false
    /// Sube cada vez que empieza o se cancela un arranque. Un arranque viejo que despierta tarde ve que no es el suyo y no sale al aire.
    private var startTicket = 0
    private var camera: CameraGrabber?
    private var previewCamera: CameraGrabber?
    private var previewAdapter: NV12Adapter?
    private var previewCameraID: String?
    private var guestCaptures: [(camera: CameraGrabber?, screen: ScreenGrabber?, program: Program?)] = [
        (nil, nil, nil), (nil, nil, nil), (nil, nil, nil),
    ]
    private var guestGeneration = [0, 0, 0]
    private var captureBuffers: [CVPixelBuffer?] = [nil, nil, nil]
    private var linkBuffers: [CVPixelBuffer?] = [nil, nil, nil]
    private var latestChat: [ChatOverlayLine] = []
    private var latestBed: CVPixelBuffer?
    private var latestMediaFrames: [UUID: CVPixelBuffer] = [:]
    private let guestDecode = DispatchQueue(label: "fresco.guest-decode", qos: .userInitiated)
    private let jpegConverter = NV12Converter()
    private var guestDecodeBusy = [false, false, false]
    private let music = MusicBed()
    private let backdrop = BackdropPlayer()
    private let mediaDeck = MediaDeck()
    private var bedActive = false
    private var usbAudio: AudioInterfaceGrabber?
    private var desktopTap: DesktopAudioTap?
    private var lastAudioSources: (system: Bool, camMic: Bool, macMic: Bool)?
    private let voiceConverter = SampleBufferPCMConverter()
    private let desktopConverter = SampleBufferPCMConverter()
    private var screen: ScreenGrabber?
    private var mix: AudioMix?
    private var macMic: MacMic?
    private var encoder: HardwareEncoder?
    private var adapter: NV12Adapter?
    private var recorderStore: MP4Recorder?
    private let recorderLock = NSLock()
    /// La grabación puede empezar o terminar con la transmisión al aire: se lee y cambia con candado.
    private var recorder: MP4Recorder? {
        get { recorderLock.lock(); defer { recorderLock.unlock() }; return recorderStore }
        set { recorderLock.lock(); recorderStore = newValue; recorderLock.unlock() }
    }
    private var linkStore: [RTMPConnection] = []
    private let linksLock = NSLock()
    /// Los destinos pueden abrirse o cerrarse en plena sesión (grabar primero y transmitir después).
    private var connections: [RTMPConnection] {
        get { linksLock.lock(); defer { linksLock.unlock() }; return linkStore }
        set { linksLock.lock(); linkStore = newValue; linksLock.unlock() }
    }
    private let bus = MediaBus()
    private var statsTimer: DispatchSourceTimer?
    private var activity: NSObjectProtocol?
    private let statsLock = NSLock()
    private var capturedCount = 0
    private var encodedCount = 0
    private var droppedCount = 0
    private var bytesOut = 0
    private var capturePath = "en espera"
    private var hardware = false
    private let clockLock = NSLock()
    private var origin: CMTime?
    private var lastVideoTS: UInt32 = 0
    private var lastAudioTS: UInt32 = 0
    private var sentVideoHeader = false
    private let forceLock = NSLock()
    private var forceNext = false
    private let presetFPS: Int
    private var presetWidth = 1920
    private var presetHeight = 1080
    private var presetVideoBitrate = 6_000_000
    private var presetAudioBitrate = 128_000
    private var presetFPSValue = 60

    public init() {
        presetFPS = 60
        mediaDeck.onFrames = { [weak self] frames in
            self?.storeMediaFrames(frames)
        }
    }

    /// Aplica el mezclador en vivo (faders, mutes, reverb, tono, auto-master, monitoreo).
    public func updateAudio(
        _ config: ConexStudioAudioConfig,
        systemAudio: Bool = true,
        cameraMic: Bool = true,
        macMic: Bool = false
    ) {
        life.lock()
        let current = mix
        let desiredSources = (system: systemAudio, camMic: cameraMic, macMic: macMic)
        let sourcesChanged: Bool
        if let prev = lastAudioSources {
            sourcesChanged = (prev.system != desiredSources.system
                || prev.camMic != desiredSources.camMic
                || prev.macMic != desiredSources.macMic)
        } else {
            sourcesChanged = true
        }
        if sourcesChanged {
            lastAudioSources = desiredSources
        }
        life.unlock()
        guard let current else { return }
        current.desktopOn = systemAudio
        current.voiceOn = cameraMic
        current.macOn = macMic
        current.update(config)
        if sourcesChanged {
            sessionQueue.async { [weak self] in
                self?.ensureAudioMonitoringOnSessionQueue(
                    audioConfig: config,
                    systemAudio: systemAudio,
                    cameraMic: cameraMic,
                    macMic: macMic
                )
            }
        }
    }

    /// Aplica el procesador de cámara GPU Metal en caliente (presets, layouts y transiciones).
    /// Pausa sin cortar: la conexión con YouTube sigue viva, la imagen muestra el cartel de pausa
    /// (lo dibuja el compositor a partir de cameraConfig.pauseSlate) y el audio queda solo con la música.
    public func setPaused(_ on: Bool) {
        life.lock()
        let currentMix = mix
        life.unlock()
        currentMix?.setPaused(on)
        trace.notice("pausa: \(on ? "activada" : "quitada", privacy: .public)")
    }

    public func updateCamera(_ config: ConexCameraConfig) {
        life.lock()
        let current = adapter
        let prev = previewAdapter
        life.unlock()
        current?.update(config)
        prev?.update(config)
    }

    /// Una fuente de captura por asiento. El teléfono que entra por el enlace no pasa por aquí.
    public func updateGuestFeeds(_ feeds: [GuestFeed], excludeWindowID: UInt32? = nil) {
        sessionQueue.async { [weak self] in
            self?.applyGuestFeeds(feeds, excludeWindowID: excludeWindowID)
        }
    }

    public func updateGuestSource(_ program: Program?, excludeWindowID: UInt32? = nil) {
        if let program {
            updateGuestFeeds([GuestFeed(slot: 0, program: program)], excludeWindowID: excludeWindowID)
        } else {
            updateGuestFeeds([], excludeWindowID: excludeWindowID)
        }
    }

    public func updateChat(_ lines: [ChatOverlayLine]) {
        life.lock()
        latestChat = lines
        let cur = adapter
        let prev = previewAdapter
        life.unlock()
        cur?.updateChat(lines)
        prev?.updateChat(lines)
    }

    public func setMusic(url: URL?) {
        if let url {
            music.load(url)
        } else {
            music.stop()
        }
        life.lock()
        bedActive = url != nil
        let current = mix
        life.unlock()
        current?.bedOn = url != nil
    }

    public func setGuestMix(active: Bool) {
        life.lock()
        let current = mix
        life.unlock()
        current?.guestOn = active
    }

    public func pushGuestPCM(_ data: Data) {
        let samples = GuestAudio.stereo48k(fromPCM16k: data)
        guard !samples.isEmpty else { return }
        life.lock()
        let current = mix
        life.unlock()
        current?.push(.guest, samples)
    }

    /// El JPEG se decodifica fuera del hilo de video. Si el asiento ya está ocupado, se tira el cuadro.
    public func pushGuestJPEG(slot: Int, data: Data) {
        guard (0..<3).contains(slot), data.count < 500_000 else { return }
        guestDecode.async { [weak self] in
            guard let self else { return }
            self.life.lock()
            if self.guestDecodeBusy[slot] {
                self.life.unlock()
                return
            }
            self.guestDecodeBusy[slot] = true
            self.life.unlock()
            let buffer = self.jpegConverter.jpeg(data, maxEdge: 640)
            self.life.lock()
            self.guestDecodeBusy[slot] = false
            if let buffer { self.linkBuffers[slot] = buffer }
            let frames = self.resolvedGuestsLocked()
            let cur = self.adapter
            let prev = self.previewAdapter
            self.life.unlock()
            cur?.updateGuests(frames)
            prev?.updateGuests(frames)
        }
    }

    public func clearLinkedGuest(slot: Int) {
        guard (0..<3).contains(slot) else { return }
        life.lock()
        linkBuffers[slot] = nil
        let frames = resolvedGuestsLocked()
        let cur = adapter
        let prev = previewAdapter
        life.unlock()
        cur?.updateGuests(frames)
        prev?.updateGuests(frames)
    }

    public func showBackdropImage(_ url: URL) {
        backdrop.onFrame = { [weak self] buffer in self?.storeBed(buffer) }
        backdrop.showImage(url)
    }

    public func showBackdropVideo(_ url: URL) {
        backdrop.onFrame = { [weak self] buffer in self?.storeBed(buffer) }
        backdrop.playVideo(url)
    }

    public func clearBackdrop() {
        backdrop.stop()
        storeBed(nil)
    }

    /// Sincroniza los reproductores de video de las fuentes de la escena activa.
    public func syncMediaSources(_ sources: [SceneMediaSource]) {
        mediaDeck.sync(sources)
    }

    /// Reinicia una fuente de video desde el inicio.
    public func restartMediaVideo(id: UUID) {
        mediaDeck.restart(id: id)
    }

    private func storeMediaFrames(_ frames: [UUID: CVPixelBuffer]) {
        life.lock()
        latestMediaFrames = frames
        let cur = adapter
        let prev = previewAdapter
        life.unlock()
        cur?.updateMediaFrames(frames)
        prev?.updateMediaFrames(frames)
    }

    private func storeBed(_ buffer: CVPixelBuffer?) {
        life.lock()
        latestBed = buffer
        let cur = adapter
        let prev = previewAdapter
        life.unlock()
        cur?.updateBed(buffer)
        prev?.updateBed(buffer)
    }

    private func resolvedGuestsLocked() -> [CVPixelBuffer?] {
        (0..<3).map { linkBuffers[$0] ?? captureBuffers[$0] }
    }

    private func publishGuestFrames() {
        life.lock()
        let frames = resolvedGuestsLocked()
        let cur = adapter
        let prev = previewAdapter
        life.unlock()
        cur?.updateGuests(frames)
        prev?.updateGuests(frames)
    }

    private func prime(_ item: NV12Adapter) {
        life.lock()
        let chat = latestChat
        let bed = latestBed
        let media = latestMediaFrames
        let frames = resolvedGuestsLocked()
        life.unlock()
        item.updateChat(chat)
        item.updateBed(bed)
        item.updateMediaFrames(media)
        item.updateGuests(frames)
    }

    private func applyGuestFeeds(_ feeds: [GuestFeed], excludeWindowID: UInt32?) {
        let heavy = feeds.count > 1
        for slot in 0..<3 {
            let desired = feeds.first { $0.slot == slot }?.program
            life.lock()
            let current = guestCaptures[slot].program
            life.unlock()
            if current == desired { continue }
            life.lock()
            guestGeneration[slot] += 1
            let gen = guestGeneration[slot]
            let oldCam = guestCaptures[slot].camera
            let oldScreen = guestCaptures[slot].screen
            guestCaptures[slot] = (nil, nil, desired)
            captureBuffers[slot] = nil
            life.unlock()
            oldCam?.stop()
            if let oldScreen {
                Task { await oldScreen.stop() }
            }
            guard let desired else { continue }
            let preset = StreamPreset(
                id: "guest\(slot)",
                name: "Guest",
                detail: "",
                width: heavy ? 960 : 1280,
                height: heavy ? 540 : 720,
                fps: heavy ? 15 : 30,
                videoBitrate: 1_500_000,
                audioBitrate: 96_000
            )
            switch desired {
            case .camera(let camID):
                let grabber = CameraGrabber()
                grabber.onVideo = { [weak self] buf, _ in
                    self?.receiveCapture(slot: slot, buffer: buf)
                }
                do {
                    try grabber.start(uniqueID: camID, width: preset.width, height: preset.height, fps: preset.fps, microphone: false)
                    life.lock()
                    if guestGeneration[slot] == gen {
                        guestCaptures[slot].camera = grabber
                    } else {
                        life.unlock()
                        grabber.stop()
                        continue
                    }
                    life.unlock()
                } catch {
                    grabber.stop()
                }
            case .display, .window:
                guard CGPreflightScreenCaptureAccess() else { continue }
                let grabber = ScreenGrabber()
                grabber.onVideo = { [weak self] buf, _ in
                    self?.receiveCapture(slot: slot, buffer: buf)
                }
                Task { [weak self] in
                    do {
                        try await grabber.start(
                            program: desired,
                            preset: preset,
                            systemAudio: false,
                            showsCursor: true,
                            excludeWindowID: excludeWindowID
                        )
                        guard let self else {
                            await grabber.stop()
                            return
                        }
                        self.life.lock()
                        let still = self.guestGeneration[slot] == gen
                        if still { self.guestCaptures[slot].screen = grabber }
                        self.life.unlock()
                        if !still { await grabber.stop() }
                    } catch {
                        await grabber.stop()
                    }
                }
            }
        }
        publishGuestFrames()
    }

    private func receiveCapture(slot: Int, buffer: CVPixelBuffer) {
        life.lock()
        captureBuffers[slot] = buffer
        let frames = resolvedGuestsLocked()
        let cur = adapter
        let prev = previewAdapter
        life.unlock()
        cur?.updateGuests(frames)
        prev?.updateGuests(frames)
    }

    /// Mantiene encendida la vista previa de cámara y el monitoreo de guitarra/voz/escritorio en segundo plano sin bloquear la UI.
    public func startPreview(
        cameraID: String?,
        cameraConfig: ConexCameraConfig,
        audioConfig: ConexStudioAudioConfig = ConexStudioAudioConfig(),
        systemAudio: Bool = true,
        cameraMic: Bool = true,
        macMic: Bool = false
    ) {
        sessionQueue.async { [weak self] in
            self?.configurePreviewOnSessionQueue(
                cameraID: cameraID,
                cameraConfig: cameraConfig,
                audioConfig: audioConfig,
                systemAudio: systemAudio,
                cameraMic: cameraMic,
                macMic: macMic
            )
        }
    }

    private func configurePreviewOnSessionQueue(
        cameraID: String?,
        cameraConfig: ConexCameraConfig,
        audioConfig: ConexStudioAudioConfig,
        systemAudio: Bool,
        cameraMic: Bool,
        macMic: Bool
    ) {
        ensureAudioMonitoringOnSessionQueue(
            audioConfig: audioConfig,
            systemAudio: systemAudio,
            cameraMic: cameraMic,
            macMic: macMic
        )

        life.lock()
        if running {
            life.unlock()
            return
        }
        guard let cameraID, !cameraID.isEmpty else {
            let oldCam = previewCamera
            previewCamera = nil
            previewAdapter = nil
            previewCameraID = nil
            life.unlock()
            oldCam?.stop()
            return
        }
        if previewCameraID == cameraID, previewCamera != nil {
            let prev = previewAdapter
            life.unlock()
            prev?.update(cameraConfig)
            return
        }
        let oldCam = previewCamera
        previewCamera = nil
        previewAdapter = nil
        previewCameraID = nil
        life.unlock()
        oldCam?.stop()

        let pAdapter = NV12Adapter(width: 1920, height: 1080, isCamera: true, cameraConfig: cameraConfig)
        prime(pAdapter)
        let grabber = CameraGrabber()
        grabber.onVideo = { [weak self] buffer, pts in
            self?.handleCameraFrame(buffer, pts: pts)
        }
        do {
            try grabber.start(uniqueID: cameraID, width: 1920, height: 1080, fps: 60, microphone: false)
            life.lock()
            if running {
                life.unlock()
                grabber.stop()
                return
            }
            previewCamera = grabber
            previewAdapter = pAdapter
            previewCameraID = cameraID
            life.unlock()
        } catch {
            grabber.stop()
        }
    }

    private func ensureAudioMonitoringOnSessionQueue(
        audioConfig: ConexStudioAudioConfig,
        systemAudio: Bool,
        cameraMic: Bool,
        macMic: Bool
    ) {
        life.lock()
        lastAudioSources = (system: systemAudio, camMic: cameraMic, macMic: macMic)
        var currentMix = mix
        life.unlock()

        if currentMix == nil {
            if let newMix = try? AudioMix() {
                newMix.onPacket = { [weak self] packet, pts in
                    self?.encodedAudio(packet, pts: pts)
                }
                newMix.onPCM = { [weak self] samples, pts in
                    self?.recorder?.writeAudio(samples, pts: pts)
                }
                newMix.onLevels = { [weak self] levels in
                    self?.onLevels?(levels)
                }
                newMix.pullBed = { [weak self] count in
                    self?.music.pull(count) ?? [Float](repeating: 0, count: count)
                }
                life.lock()
                mix = newMix
                currentMix = newMix
                life.unlock()
            }
        }

        if let currentMix {
            currentMix.desktopOn = systemAudio
            currentMix.voiceOn = cameraMic
            currentMix.macOn = macMic
            currentMix.pullBed = { [weak self] count in
                self?.music.pull(count) ?? [Float](repeating: 0, count: count)
            }
            life.lock()
            let musicOn = bedActive
            life.unlock()
            currentMix.bedOn = musicOn
            currentMix.update(audioConfig)
            currentMix.start()
        }

        if systemAudio {
            life.lock()
            let existingDesktopTap = desktopTap
            life.unlock()
            if existingDesktopTap == nil {
                let tap = DesktopAudioTap()
                tap.onSamples = { [weak self] samples in
                    self?.mix?.push(.desktop, samples)
                }
                if tap.start() {
                    life.lock()
                    desktopTap = tap
                    life.unlock()
                }
            }
        } else {
            life.lock()
            let oldTap = desktopTap
            desktopTap = nil
            life.unlock()
            oldTap?.stop()
        }

        if cameraMic {
            life.lock()
            let existingUSB = usbAudio
            life.unlock()
            if existingUSB == nil {
                let grabber = AudioInterfaceGrabber()
                grabber.onSamples = { [weak self] samples in
                    self?.mix?.push(.voice, samples)
                }
                grabber.onAudio = { [weak self] sample in
                    self?.pushVoice(sample)
                }
                if grabber.start(avoidBuiltInMic: macMic) {
                    life.lock()
                    usbAudio = grabber
                    let curMix = mix
                    life.unlock()
                    curMix?.voiceIsStereoInterface = grabber.isStereoInterface
                }
            } else if let existingUSB {
                life.lock()
                let curMix = mix
                life.unlock()
                curMix?.voiceIsStereoInterface = existingUSB.isStereoInterface
            }
        } else {
            life.lock()
            let oldUSB = usbAudio
            usbAudio = nil
            life.unlock()
            oldUSB?.stop()
            voiceConverter.reset()
        }

        if macMic {
            life.lock()
            let existingMacMic = self.macMic
            life.unlock()
            if existingMacMic == nil {
                let mic = MacMic()
                mic.onSamples = { [weak self] samples in self?.mix?.push(.mac, samples) }
                if (try? mic.start()) != nil {
                    life.lock()
                    self.macMic = mic
                    life.unlock()
                }
            }
        } else {
            life.lock()
            let oldMacMic = self.macMic
            self.macMic = nil
            life.unlock()
            oldMacMic?.stop()
        }
    }

    private func handleCameraFrame(_ buffer: CVPixelBuffer, pts: CMTime) {
        life.lock()
        let isLive = running
        let prevAd = previewAdapter
        let hasPrev = previewCamera != nil
        life.unlock()

        if isLive {
            submit(buffer, pts: pts)
        } else if hasPrev, let out = prevAd?.adapt(buffer) {
            onPreview?(out)
        }
    }

    public func stopPreview() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.life.lock()
            if self.running {
                self.life.unlock()
                return
            }
            let oldCam = self.previewCamera
            self.previewCamera = nil
            self.previewAdapter = nil
            self.previewCameraID = nil
            self.life.unlock()
            oldCam?.stop()
        }
    }

    public func start(_ config: StreamConfig) async throws {
        guard claimIdle() else { return }
        life.lock()
        startTicket &+= 1
        let ticket = startTicket
        life.unlock()
        let enabled = config.destinations.filter(\.enabled)
        for destination in enabled {
            if destination.name == "Kick" && destination.server.trimmingCharacters(in: .whitespaces).isEmpty {
                throw FrescoError.badDestination("Kick: pega la URL del panel, cada cuenta tiene la suya")
            }
            guard parseTarget(server: destination.server, streamKey: destination.streamKey) != nil else {
                throw FrescoError.badDestination(destination.name)
            }
        }
        resetSessionCounters()

        let encoder = try HardwareEncoder(
            width: config.preset.width,
            height: config.preset.height,
            fps: config.preset.fps,
            bitrate: config.preset.videoBitrate
        )
        self.encoder = encoder
        hardware = encoder.hardware
        if !encoder.hardware {
            encoder.finish()
            self.encoder = nil
            throw FrescoError.hardwareUnavailable
        }
        let liveAdapter = NV12Adapter(
            width: config.preset.width,
            height: config.preset.height,
            isCamera: isCamera(config.program),
            cameraConfig: config.cameraConfig
        )
        prime(liveAdapter)
        adapter = liveAdapter
        presetWidth = config.preset.width
        presetHeight = config.preset.height
        presetVideoBitrate = config.preset.videoBitrate
        presetAudioBitrate = config.preset.audioBitrate
        presetFPSValue = config.preset.fps
        encoder.onFrame = { [weak self] frame in
            self?.encoded(frame)
        }
        let script = MediaTag(
            kind: .script,
            timestamp: 0,
            payload: FLVFile.metadata(
                width: config.preset.width,
                height: config.preset.height,
                fps: config.preset.fps,
                videoBitrate: config.preset.videoBitrate,
                audioBitrate: config.preset.audioBitrate
            ),
            keyframe: false
        )
        bus.publish(script)

        if config.record {
            let recorder = MP4Recorder()
            do {
                let url = try recorder.start(width: config.preset.width, height: config.preset.height)
                self.recorder = recorder
                log("Grabando copia MP4 en \(url.path)")
            } catch {
                log("Error al iniciar grabación MP4: \(error.localizedDescription)")
            }
        }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Transmitiendo"
        )

        // Preparar cámara y audio en sessionQueue reutilizando la sesión de vista previa sin pegarse
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    cont.resume()
                    return
                }
                self.ensureAudioMonitoringOnSessionQueue(
                    audioConfig: config.audioConfig,
                    systemAudio: config.systemAudio,
                    cameraMic: config.cameraMic,
                    macMic: config.macMic
                )
                if let currentMix = self.mix {
                    currentMix.desktopOn = config.systemAudio
                    currentMix.voiceOn = config.cameraMic
                    currentMix.macOn = config.macMic
                    currentMix.update(config.audioConfig)
                    currentMix.flush()
                    currentMix.encodingEnabled = true
                    currentMix.start()
                    self.bus.publish(MediaTag(kind: .audioHeader, timestamp: 0, payload: FLVAudio.header(), keyframe: false))
                }

                if case .camera(let id) = config.program {
                    self.life.lock()
                    let existingPrev = self.previewCamera
                    let existingID = self.previewCameraID
                    self.life.unlock()

                    if let existingPrev, existingID == id {
                        // ¡Reutilización instantánea! Cero reinicio de Cámara de iPhone.
                        self.life.lock()
                        self.camera = existingPrev
                        self.capturePath = existingPrev.profile
                        self.life.unlock()
                        cont.resume()
                        return
                    }

                    existingPrev?.stop()
                    self.life.lock()
                    self.previewCamera = nil
                    self.previewAdapter = nil
                    self.previewCameraID = nil
                    self.life.unlock()

                    let grabber = CameraGrabber()
                    grabber.onVideo = { [weak self] buffer, pts in self?.handleCameraFrame(buffer, pts: pts) }
                    do {
                        try grabber.start(
                            uniqueID: id,
                            width: config.preset.width,
                            height: config.preset.height,
                            fps: config.preset.fps,
                            microphone: false
                        )
                        self.life.lock()
                        self.camera = grabber
                        self.previewCamera = grabber
                        self.previewCameraID = id
                        let preview = NV12Adapter(width: 1920, height: 1080, isCamera: true, cameraConfig: config.cameraConfig)
                        self.previewAdapter = preview
                        self.capturePath = grabber.profile
                        self.life.unlock()
                        self.prime(preview)
                        grabber.warnings.forEach { self.log($0) }
                        cont.resume()
                    } catch {
                        grabber.stop()
                        cont.resume(throwing: error)
                    }
                } else {
                    cont.resume()
                }
            }
        }

        guard stillStarting(ticket) else { throw FrescoError.capture("Arranque cancelado.") }

        life.lock()
        let hasDesktopTap = (desktopTap != nil)
        life.unlock()
        let screenAuthorized = CGPreflightScreenCaptureAccess()
        let needsScreenAudio = config.systemAudio && !hasDesktopTap && screenAuthorized
        let needsScreen = needsScreenAudio || !isCamera(config.program)
        if needsScreen {
            let grabber = ScreenGrabber()
            grabber.onVideo = { [weak self] buffer, pts in self?.submit(buffer, pts: pts) }
            grabber.onAudio = { [weak self] sample in
                guard !hasDesktopTap else { return }
                self?.pushDesktop(sample)
            }
            grabber.onStopped = { [weak self] reason in
                self?.fail(reason)
            }
            do {
                try await grabber.start(
                    program: config.program,
                    preset: config.preset,
                    systemAudio: needsScreenAudio,
                    showsCursor: config.showsCursor,
                    excludeWindowID: config.excludeWindowID
                )
                guard stillStarting(ticket) else {
                    _ = await Self.within(seconds: 2) { await grabber.stop() }
                    throw FrescoError.capture("Arranque cancelado.")
                }
                screen = grabber
                if !isCamera(config.program) {
                    capturePath = "Pantalla · \(config.preset.width)×\(config.preset.height) · \(config.preset.fps) fps"
                }
            } catch {
                if !stillStarting(ticket) { throw FrescoError.capture("Arranque cancelado.") }
                if isCamera(config.program) {
                    log("El iPhone sigue al aire.")
                } else {
                    await abandon()
                    throw FrescoError.capture("No pude capturar. \(error.localizedDescription)")
                }
            }
        }
        // Revisar y marcar al aire en un solo paso: así un Cancelar nunca se cruza con la salida al aire.
        life.lock()
        guard startTicket == ticket else {
            life.unlock()
            throw FrescoError.capture("Arranque cancelado.")
        }
        running = true
        life.unlock()
        openDestinations(enabled)
        trace.notice("transmitir: al aire, \(enabled.count, privacy: .public) destinos, \(config.preset.width, privacy: .public)x\(config.preset.height, privacy: .public)@\(config.preset.fps, privacy: .public)")
        requestKeyframe()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "fresco.stats"))
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.sampleStats() }
        statsTimer = timer
        timer.resume()
        log(enabled.isEmpty
            ? "Grabando en vivo con encoder de hardware."
            : "Un encode. \(enabled.count) \(enabled.count == 1 ? "destino" : "destinos").")
    }

    /// Orden pensado para que nada se quede colgado:
    /// 1. deja de entrar video, 2. cierra el encoder, 3. cierra el MP4,
    /// 4. corta los destinos en paralelo, 5. cierra la captura de pantalla con un tope de 2 s.
    /// Antes la pantalla iba primero y sin tope: si ScreenCaptureKit no respondía, nada más se cerraba.
    public func stop() async {
        guard markStopped() else { return }
        let started = CFAbsoluteTimeGetCurrent()
        trace.notice("detener: inicio")
        setPaused(false)
        let grabber = screen
        screen = nil
        pauseLiveSessionKeepPreview()
        encoder?.finish()
        encoder = nil
        trace.notice("detener: encoder cerrado \(Self.elapsed(since: started), privacy: .public)")
        recorder?.stop()
        recorder = nil
        trace.notice("detener: grabación cerrada \(Self.elapsed(since: started), privacy: .public)")
        let links = connections
        connections = []
        Self.stopAll(links)
        trace.notice("detener: \(links.count, privacy: .public) destinos cerrados \(Self.elapsed(since: started), privacy: .public)")
        if let grabber {
            let closed = await Self.within(seconds: 2) { await grabber.stop() }
            trace.notice("detener: pantalla \(closed ? "cerrada" : "sin respuesta, se sigue", privacy: .public) \(Self.elapsed(since: started), privacy: .public)")
        }
        statsTimer?.cancel()
        statsTimer = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        trace.notice("detener: listo \(Self.elapsed(since: started), privacy: .public)")
        onStopped?(nil)
    }

    private static func elapsed(since start: CFAbsoluteTime) -> String {
        String(format: "%.0f ms", (CFAbsoluteTimeGetCurrent() - start) * 1000)
    }

    /// Cada conexión espera hasta 2 s a que su hilo termine. En paralelo, el total también es 2 s.
    private static func stopAll(_ links: [RTMPConnection]) {
        guard !links.isEmpty else { return }
        DispatchQueue.concurrentPerform(iterations: links.count) { index in
            links[index].stop()
        }
    }

    /// Corre `work` y devuelve true si terminó antes del tope. Si no, sigue sin esperarlo.
    private static func within(seconds: Double, _ work: @escaping () async -> Void) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let gate = OnceGate()
            Task {
                await work()
                if gate.claim() { cont.resume(returning: true) }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) {
                if gate.claim() { cont.resume(returning: false) }
            }
        }
    }

    private func resetSessionCounters() {
        clockLock.lock()
        origin = nil
        lastVideoTS = 0
        lastAudioTS = 0
        clockLock.unlock()
        sentVideoHeader = false
        statsLock.lock()
        capturedCount = 0
        encodedCount = 0
        droppedCount = 0
        bytesOut = 0
        statsLock.unlock()
    }

    private func pauseLiveSessionKeepPreview() {
        life.lock()
        camera = nil
        let currentMix = mix
        life.unlock()
        currentMix?.encodingEnabled = false
    }

    public func requestKeyframe() {
        forceLock.lock()
        forceNext = true
        forceLock.unlock()
    }

    private func claimIdle() -> Bool {
        life.lock()
        defer { life.unlock() }
        if running { return false }
        return true
    }

    private func stillStarting(_ ticket: Int) -> Bool {
        life.lock()
        defer { life.unlock() }
        return startTicket == ticket
    }

    /// Corta un arranque que no termina (la cámara o la captura no responden). Si alcanzó a salir al aire, lo detiene.
    public func cancelStart() async {
        life.lock()
        startTicket &+= 1
        let wasRunning = running
        life.unlock()
        trace.notice("transmitir: arranque cancelado")
        if wasRunning {
            await stop()
        } else {
            await abandon()
        }
    }

    private func markStopped() -> Bool {
        life.lock()
        defer { life.unlock() }
        let was = running
        running = false
        return was
    }

    private func isCamera(_ program: Program) -> Bool {
        if case .camera = program { return true }
        return false
    }

    private func submit(_ buffer: CVPixelBuffer, pts: CMTime) {
        life.lock()
        let live = running || camera != nil || screen != nil
        life.unlock()
        guard live, let adapted = adapter?.adapt(buffer) else {
            bumpDrops()
            return
        }
        clockLock.lock()
        if origin == nil { origin = pts }
        clockLock.unlock()
        onPreview?(adapted)
        forceLock.lock()
        let force = forceNext
        forceNext = false
        forceLock.unlock()
        let accepted = encoder?.encode(adapted, pts: pts, forceKeyframe: force, wait: false) ?? false
        statsLock.lock()
        capturedCount += 1
        if !accepted { droppedCount += 1 }
        if adapter?.usedTransfer == true {
            capturePath = capturePath.replacingOccurrences(of: " · conversión", with: "") + " · conversión"
        }
        statsLock.unlock()
    }

    private func encoded(_ frame: EncodedFrame) {
        guard let timestamp = millis(frame.dts, last: &lastVideoTS) else { return }
        let pts = millis(frame.pts, last: nil) ?? timestamp
        let cts = Int(pts) - Int(timestamp)
        if let sample = frame.sample {
            recorder?.writeVideo(sample)
        }
        if !sentVideoHeader, let format = frame.format, let header = FLVVideo.sequenceHeader(from: format) {
            sentVideoHeader = true
            let headerTag = MediaTag(kind: .videoHeader, timestamp: 0, payload: header, keyframe: true)
            let picture = MediaTag(
                kind: .video,
                timestamp: timestamp,
                payload: FLVVideo.packet(avcc: frame.avcc, keyframe: frame.keyframe, compositionTime: cts),
                keyframe: frame.keyframe
            )
            bus.publishVideo(header: headerTag, frame: picture)
            noteEncoded(picture.payload.count, video: true)
            return
        }
        let payload = FLVVideo.packet(avcc: frame.avcc, keyframe: frame.keyframe, compositionTime: cts)
        let tag = MediaTag(kind: .video, timestamp: timestamp, payload: payload, keyframe: frame.keyframe)
        bus.publish(tag)
        noteEncoded(payload.count, video: true)
    }

    private func encodedAudio(_ packet: Data, pts: CMTime) {
        guard let timestamp = millis(pts, last: &lastAudioTS) else { return }
        let payload = FLVAudio.packet(packet)
        bus.publish(MediaTag(kind: .audio, timestamp: timestamp, payload: payload, keyframe: false))
        noteEncoded(payload.count, video: false)
    }

    private func millis(_ time: CMTime, last: UnsafeMutablePointer<UInt32>?) -> UInt32? {
        guard time.isValid else { return nil }
        clockLock.lock()
        defer { clockLock.unlock() }
        guard let origin = self.origin else { return nil }
        let seconds = CMTimeSubtract(time, origin).seconds
        if seconds < 0 {
            return last?.pointee ?? 0
        }
        var value = UInt32(min((seconds * 1000).rounded(), Double(UInt32.max)))
        if let last {
            if value < last.pointee { value = last.pointee }
            last.pointee = value
        }
        return value
    }

    private func pushVoice(_ sample: CMSampleBuffer) {
        guard let samples = voiceConverter.convert(sample) else { return }
        mix?.push(.voice, samples)
    }

    private func pushDesktop(_ sample: CMSampleBuffer) {
        guard let samples = desktopConverter.convert(sample) else { return }
        mix?.push(.desktop, samples)
    }

    private func openDestinations(_ destinations: [StreamDestination]) {
        for destination in destinations {
            guard let target = parseTarget(server: destination.server, streamKey: destination.streamKey) else { continue }
            let connection = RTMPConnection(name: destination.name, target: target, bus: bus)
            connection.onPhase = { [weak self] phase in
                if case .publishing = phase { self?.requestKeyframe() }
                self?.log("\(destination.name) · \(phase.label)")
            }
            connection.onKeyframe = { [weak self] in self?.requestKeyframe() }
            connection.start()
            linksLock.lock()
            linkStore.append(connection)
            linksLock.unlock()
        }
    }

    /// Empieza a transmitir en una sesión que ya está grabando.
    public func startPublishing(_ destinations: [StreamDestination]) throws {
        let enabled = destinations.filter(\.enabled)
        for destination in enabled {
            guard parseTarget(server: destination.server, streamKey: destination.streamKey) != nil else {
                throw FrescoError.badDestination(destination.name)
            }
        }
        life.lock()
        let live = running
        life.unlock()
        guard live, connections.isEmpty else { return }
        openDestinations(enabled)
        requestKeyframe()
        trace.notice("transmitir: \(enabled.count, privacy: .public) destinos abiertos con la grabación en curso")
    }

    /// Deja de transmitir y sigue grabando. Cerrar las conexiones va aparte para no trabar la ventana.
    public func stopPublishing() {
        let links = connections
        connections = []
        trace.notice("transmitir: destinos cerrados, la grabación sigue")
        DispatchQueue.global(qos: .userInitiated).async {
            Self.stopAll(links)
        }
    }

    /// Empieza a grabar MP4 en una sesión que ya está transmitiendo. Parte en el próximo cuadro clave.
    @discardableResult
    public func startRecording() throws -> URL? {
        life.lock()
        let live = running
        life.unlock()
        guard live, recorder == nil else { return nil }
        let fresh = MP4Recorder()
        let url = try fresh.start(width: presetWidth, height: presetHeight)
        recorder = fresh
        requestKeyframe()
        log("Grabando copia MP4 en \(url.path)")
        trace.notice("grabar: empezó con la transmisión al aire")
        return url
    }

    /// Termina la grabación y deja la transmisión al aire. Cierra el MP4 fuera del hilo principal para no trabar la interfaz.
    public func stopRecording() {
        let current = recorder
        recorder = nil
        trace.notice("grabar: terminó, la transmisión sigue")
        if let current {
            DispatchQueue.global(qos: .userInitiated).async {
                current.stop()
            }
        }
    }

    private func sampleStats() {
        struct Holder { static var previous = ProcessSample.now(); static var at = CFAbsoluteTimeGetCurrent() }
        let now = ProcessSample.now()
        let time = CFAbsoluteTimeGetCurrent()
        let wall = max(0.001, time - Holder.at)
        let cpu = now.cpuPercent(since: Holder.previous, wall: wall)
        Holder.previous = now
        Holder.at = time
        statsLock.lock()
        let captured = capturedCount
        let encoded = encodedCount
        let dropped = droppedCount
        let bytes = bytesOut
        capturedCount = 0
        encodedCount = 0
        bytesOut = 0
        let path = capturePath
        statsLock.unlock()
        var stats = EngineStats()
        stats.hardwareEncoder = hardware
        stats.capturePath = path
        stats.captureFPS = Double(captured) / wall
        stats.encodeFPS = Double(encoded) / wall
        stats.dropped = dropped
        stats.cpuPercent = cpu
        stats.memoryMB = now.memoryMB
        stats.bitrateKbps = Double(bytes * 8) / wall / 1000
        stats.thermal = EngineStats.thermalLabel(ProcessInfo.processInfo.thermalState)
        stats.destinations = connections.map(\.statusLine)
        stats.running = true
        stats.measured = true
        onStats?(stats)
    }

    /// Solo los cuadros de video cuentan como FPS. Antes también sumaba los ~47 paquetes de audio por segundo.
    private func noteEncoded(_ bytes: Int, video: Bool) {
        statsLock.lock()
        if video { encodedCount += 1 }
        bytesOut += bytes
        statsLock.unlock()
    }

    private func bumpDrops() {
        statsLock.lock()
        droppedCount += 1
        statsLock.unlock()
    }

    private func log(_ text: String) {
        onLog?(text)
    }

    private func fail(_ reason: String) {
        Task { [weak self] in
            await self?.stop()
            self?.onStopped?(reason)
        }
    }

    private func abandon() async {
        await screen?.stop()
        screen = nil
        cleanupEncoder()
        let links = connections
        connections = []
        for connection in links { connection.stop() }
        recorder?.stop()
        recorder = nil
    }

    private func cleanupEncoder() {
        life.lock()
        camera = nil
        let currentMix = mix
        life.unlock()
        currentMix?.encodingEnabled = false
        currentMix?.desktopOn = false
        encoder?.finish()
        encoder = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
