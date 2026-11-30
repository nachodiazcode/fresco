import AppKit
import UniformTypeIdentifiers
import AVFoundation
import CoreGraphics
import FrescoCore
import SwiftUI

@MainActor
final class AudioLevelsMonitor: ObservableObject {
    @Published var levels = AudioLevels() {
        didSet { advanceHolds() }
    }
    /// Raya de pico y luz roja de cada canal. No se publica aparte: se lee en el mismo redibujo de `levels`.
    private(set) var holds: [KeyPath<AudioLevels, Float>: MeterHold] = [:]

    static let channels: [KeyPath<AudioLevels, Float>] = [
        \.voicePeak, \.guitarPeak, \.desktopPeak, \.macMicPeak, \.masterPeak, \.bedPeak, \.guestPeak
    ]

    func hold(_ key: KeyPath<AudioLevels, Float>) -> MeterHold {
        holds[key] ?? MeterHold()
    }

    /// Mientras un pico o una luz roja se están apagando hay que seguir redibujando aunque los niveles no cambien.
    var settled: Bool {
        holds.values.allSatisfy(\.settled)
    }

    private func advanceHolds() {
        let now = ProcessInfo.processInfo.systemUptime
        for key in Self.channels {
            holds[key, default: MeterHold()].update(level: levels[keyPath: key], now: now)
        }
    }
}

/// Lo que mide la barra de abajo cuando no estás al aire. Solo la barra lo observa, así el resto no se redibuja cada segundo.
final class IdleStatsMonitor: ObservableObject {
    @Published var stats = EngineStats()
}

@MainActor
final class StudioModel: ObservableObject {
    let audioLevels = AudioLevelsMonitor()
    var levels: AudioLevels {
        get { audioLevels.levels }
        set { audioLevels.levels = newValue }
    }
    @Published var sources: [CaptureSource] = []
    @Published var sourceID = ""
    @Published var presetID = StreamPreset.p1080.id
    @Published var systemAudio = true {
        didSet { if !loadingPrefs { audioChanged(); syncPreview() } }
    }
    @Published var cameraMic = true {
        didSet { if !loadingPrefs { audioChanged(); syncPreview() } }
    }
    @Published var macMic = false {
        didSet { if !loadingPrefs { audioChanged(); syncPreview() } }
    }
    @Published var showsCursor = true
    @Published var record = false
    @Published var audioConfig = ConexStudioAudioConfig() {
        didSet { if !loadingPrefs { audioChanged() } }
    }
    /// Pistas escondidas del mezclador. El audio sigue sonando.
    @Published var mixerHidden: Set<String> = []
    @Published var cameraConfig = ConexCameraConfig() {
        didSet {
            if !loadingPrefs {
                captureSceneLayers()
                cameraChanged()
            }
        }
    }
    /// Mientras se cambia de escena, los ojos de la escena anterior no se copian a la nueva.
    var applyingScene = false
    /// Quita el comentario destacado cuando se cumple su tiempo.
    var featuredHideTask: Task<Void, Never>?
    /// Chat tranquilo: qué mensajes ya salieron en pantalla y cuándo entra el siguiente.
    var chatPacer = ChatPacer()
    var chatPaceTimer: Timer?
    var programLines: [ChatOverlayLine] = []
    /// Pregunta antes de salir al aire con la voz silenciada.
    @Published var muteAlert = false
    var pendingGoLive: (() -> Void)?
    @Published var destinations: [StreamDestination] = []
    @Published var running = false
    @Published var busy = false
    /// Apretaste Transmitir y el motor todavía no sale al aire. El botón pasa a Cancelar.
    @Published var starting = false
    var startToken = 0
    /// Pausa sin cortar el directo: cartel de pausa, micrófonos callados, YouTube sigue conectado.
    @Published var paused = false
    /// La sesión puede estar transmitiendo, grabando o ambas cosas (como en OBS).
    @Published var publishing = false
    @Published var recording = false
    @Published var pausedSince: Date?
    var ytConnectTask: Task<Void, Never>?
    @Published var stats = EngineStats()
    @Published var logLines: [String] = []
    @Published var encoderReport = ""
    @Published var errorText = ""
    @Published var screenGranted = CGPreflightScreenCaptureAccess()
    @Published var askedScreenOnce = false
    @Published var scenes: [StudioSceneItem] = StudioSceneItem.defaultScenes()
    @Published var folders: [SceneFolder] = []
    @Published var activeFolderID = UUID()
    @Published var selectedSceneID: UUID = UUID()
    @Published var editingSceneID: UUID? = nil
    @Published var editingSceneName: String = ""
    @Published var editingFolderID: UUID? = nil
    @Published var editingFolderName: String = ""
    @Published var guestSourceID: String = ""
    @Published var showSettingsSheet = false
    @Published var settingsSection: SettingsSection = .destinations
    @Published var revealedKeys: Set<UUID> = []
    @Published var cameraAuth: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var micAuth: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published var layoutMode: StudioLayoutMode = .obs {
        didSet { if !loadingPrefs { defaults.set(layoutMode.rawValue, forKey: Key.layoutMode) } }
    }
    @Published var profiles: [StudioProfile] = []
    @Published var activeProfileID = "sendero"
    @Published var streamingDuration: TimeInterval = 0
    @Published var recordingDuration: TimeInterval = 0
    @Published var isCameraVisible = true
    @Published var isScreenVisible = true
    @Published var isMicVisible = true
    @Published var isDesktopAudioVisible = true
    @Published var isBannerVisible = false
    @Published var bannerTopic = "EN VIVO · COVERS STUDIO"
    @Published var bannerText = "Las opiniones vertidas en este programa son de exclusiva responsabilidad de quienes las emiten."

    let preview = PreviewSink()
    let idleSampler = IdleStatsSampler()
    let idleStats = IdleStatsMonitor()
    var idleStatsTimer: Timer?
    var excludeWindowID: UInt32?

    let engine = StreamEngine()
    let defaults = UserDefaults.standard
    let youtube = YouTubeLive()
    let invites = GuestInviteServer()
    @Published var chatLines: [ChatOverlayLine] = []
    @Published var twitchLogin = "elsenderodelchuncho"
    @Published var twitchStatus = "Twitch en espera"
    let twitchChat = TwitchChatClient()
    @Published var ytClientID = ""
    @Published var ytClientSecret = ""
    @Published var ytChannel = ""
    @Published var ytBroadcastID = ""
    @Published var ytCategoryID = "22"
    @Published var ytLiveChatID = ""
    @Published var ytTitle = ""
    @Published var ytDescription = ""
    @Published var ytViewers: Int? {
        // La pestaña de YouTube de "Yo al centro" muestra cuánta gente está viendo.
        didSet { if cameraConfig.liveViewers != ytViewers { cameraConfig.liveViewers = ytViewers } }
    }
    @Published var ytStatus = "Sin conectar"
    @Published var ytConnected = false
    @Published var ytBusy = false
    @Published var seats: [GuestSeat] = GuestSeat.emptyRoster()
    @Published var inviteURL = ""
    @Published var inviteStatus = "Crea el enlace cuando quieras invitar."
    @Published var inviteBusy = false
    @Published var musicTitle = ""
    @Published var backdropTitle = ""
    @Published var headlineDraft = ""
    @Published var tickerDraft = ""
    @Published var headlineShortcuts: [String] = []
    @Published var tickerPhrases: [String] = []
    /// Marcos de la previa. No se guardan ni se queman en el programa.
    @Published var editingGraphics = false
    /// Fuente seleccionada actualmente en el panel Fuentes (para ▲ ▼, - y propiedades estilo OBS).
    @Published var selectedSourceLayer: SceneLayerID? = nil
    /// Panel derecho: gráficos al aire, o el chat. No se guarda.
    @Published var showChatPanel = false
    var ytPoll: Task<Void, Never>?
    var ytSnippetData = Data()
    // Preparar y compartir el directo
    @Published var showLivePlanner = false
    @Published var ytPlan = YTPlan() {
        didSet { syncIntroCountdown() }
    }
    @Published var ytPlanned: YTBroadcast?
    @Published var plannerStatus = ""
    @Published var plannerKeyMissing = false
    @Published var shareNote = ""
    @Published var ytThumbPreview: NSImage?
    var shareNoteReset: DispatchWorkItem?
    private var userDidPick = false
    var loadingPrefs = false
    private var pendingSave: DispatchWorkItem?
    private var stopToken = 0

    /// Por ahora el estudio trabaja solo con YouTube: Twitch y Kick no aparecen ni transmiten.
    var youtubeOnly: Bool { cameraConfig.chatStyle.youtubeOnly }

    func destinationAllowed(_ destination: StreamDestination) -> Bool {
        guard youtubeOnly else { return true }
        return destination.name != "Twitch" && destination.name != "Kick"
    }

    func setYouTubeOnly(_ on: Bool) {
        guard on != youtubeOnly else { return }
        var next = cameraConfig
        next.chatStyle.youtubeOnly = on
        cameraConfig = next
        if on {
            twitchChat.stop()
            chatLines.removeAll { $0.platform == .twitch }
            twitchStatus = "Twitch apagado: solo YouTube"
        } else {
            startTwitchChat()
        }
        pushProgramChat()
    }

    var preset: StreamPreset {
        StreamPreset.all.first { $0.id == presetID } ?? .p1080
    }

    var selectedSource: CaptureSource? {
        sources.first { $0.id == sourceID }
    }

    var activeScene: StudioSceneItem? {
        scenes.first { $0.id == selectedSceneID } ?? scenes.first
    }

    var activeFolder: SceneFolder? {
        folders.first { $0.id == activeFolderID } ?? folders.first
    }

    /// Escenas de la carpeta abierta, en el orden de esa carpeta.
    var folderScenes: [StudioSceneItem] {
        guard let folder = activeFolder else { return scenes }
        let byID = Dictionary(scenes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return folder.sceneIDs.compactMap { byID[$0] }
    }

    /// Para mostrar: sin el "Escena N ·" del principio (el número ya lo da ⌘1…⌘9).
    var activeSceneName: String {
        SceneNaming.shortName(activeScene?.name ?? "Escena 1")
    }

    var enabledCount: Int {
        destinations.filter { $0.enabled && destinationAllowed($0) }.count
    }

    init() {
        loadPreferences()
        engine.onStats = { [weak self] stats in
            Task { @MainActor in self?.stats = stats }
        }
        engine.onPreview = { [weak self] buffer in
            self?.preview.store(buffer)
            self?.idleSampler.noteFrame()
        }
        startIdleStats()
        engine.onLog = { [weak self] line in
            Task { @MainActor in self?.pushLog(line) }
        }
        engine.onStopped = { [weak self] reason in
            Task { @MainActor in
                guard let self else { return }
                self.running = false
                self.publishing = false
                self.recording = false
                self.busy = false
                if self.paused {
                    self.paused = false
                    self.pausedSince = nil
                    self.cameraConfig.pauseSlate = false
                }
                self.clearFeatured()
                self.stats.running = false
                self.levels = AudioLevels()
                self.stopTimer()
                self.syncPreview()
                if let reason, !reason.isEmpty { self.errorText = reason }
            }
        }
        engine.onLevels = { [weak self] levels in
            Task { @MainActor in
                // En silencio los niveles se repiten: no vale la pena redibujar.
                guard let self, self.audioLevels.levels != levels || !self.audioLevels.settled else { return }
                self.levels = levels
            }
        }
        NotificationCenter.default.addObserver(
            forName: StudioLayoutMode.requestNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let raw = note.object as? String else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                let mode = raw == StudioLayoutMode.toggleRequest ? self.layoutMode.other : StudioLayoutMode(rawValue: raw)
                if let mode, self.layoutMode != mode { self.layoutMode = mode }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPreferences() }
        }
        NotificationCenter.default.addObserver(
            forName: .AVCaptureDeviceWasConnected,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let isIPhone = (note.object as? AVCaptureDevice)?.isContinuityCamera == true
            Task { @MainActor in
                await self?.reloadSources(preferContinuity: isIPhone)
            }
        }
        NotificationCenter.default.addObserver(
            forName: .AVCaptureDeviceWasDisconnected,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.reloadSources()
            }
        }
        Task { await reloadSources() }
        bootDesk()
    }

    func reloadSources(preferContinuity: Bool = false) async {
        let items = await SourceList.load(excludingWindowID: excludeWindowID)
        sources = items
        if preferContinuity, !running, let iphone = items.first(where: \.continuity) {
            userChoseSource(iphone.id)
            return
        }
        if !items.contains(where: { $0.id == sourceID }) {
            sourceID = items.first(where: \.continuity)?.id ?? items.first?.id ?? sourceID
        } else if !userDidPick, let iphone = items.first(where: \.continuity) {
            sourceID = iphone.id
        }
        applyMirror()
        screenGranted = CGPreflightScreenCaptureAccess()
        syncPreview()
        syncGuestSource()
    }

    func userChoseSource(_ id: String) {
        sourceID = id
        userDidPick = true
        defaults.set(true, forKey: Key.picked)
        defaults.set(sourceID, forKey: Key.source)
        applyMirror()
        syncPreview()
    }

    func syncPreview() {
        guard !running else { return }
        if let source = selectedSource, case .camera(let camID) = source.kind {
            engine.startPreview(
                cameraID: camID,
                cameraConfig: cameraConfig,
                audioConfig: audioConfig,
                systemAudio: systemAudio,
                cameraMic: cameraMic,
                macMic: macMic
            )
        } else {
            engine.startPreview(
                cameraID: nil,
                cameraConfig: cameraConfig,
                audioConfig: audioConfig,
                systemAudio: systemAudio,
                cameraMic: cameraMic,
                macMic: macMic
            )
        }
    }

    func hideMixerLane(_ id: String) {
        mixerHidden.insert(id)
        defaults.set(mixerHidden.sorted(), forKey: Key.mixerHidden)
    }

    func showMixerLane(_ id: String) {
        mixerHidden.remove(id)
        defaults.set(mixerHidden.sorted(), forKey: Key.mixerHidden)
    }

    func mixerShows(_ id: String) -> Bool {
        !mixerHidden.contains(id)
    }

    /// Antes cada movimiento de un fader o del logo reescribía todas las preferencias
    /// (escenas, perfiles, destinos) en el disco. Ahora se agrupan y se escriben 0,4 s después del último cambio.
    func savePreferences() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.writePreferences() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Escribe ya lo pendiente. Se llama al salir de la app y antes de transmitir.
    func flushPreferences() {
        guard let work = pendingSave else { return }
        work.cancel()
        pendingSave = nil
        writePreferences()
    }

    private func writePreferences() {
        pendingSave = nil
        defaults.set(presetID, forKey: Key.preset)
        defaults.set(systemAudio, forKey: Key.systemAudio)
        defaults.set(cameraMic, forKey: Key.cameraMic)
        defaults.set(macMic, forKey: Key.macMic)
        defaults.set(showsCursor, forKey: Key.cursor)
        defaults.set(record, forKey: Key.record)
        if let audioData = try? JSONEncoder().encode(audioConfig) {
            defaults.set(audioData, forKey: Key.audioConfig)
        }
        if let camData = try? JSONEncoder().encode(cameraConfig) {
            defaults.set(camData, forKey: Key.cameraConfig)
        }
        if let data = try? JSONEncoder().encode(destinations) {
            defaults.set(data, forKey: Key.destinations)
        }
        persistProfiles()
        if let scenesData = try? JSONEncoder().encode(scenes) {
            defaults.set(scenesData, forKey: Key.scenes)
        }
        if let folderData = try? JSONEncoder().encode(folders) {
            defaults.set(folderData, forKey: Key.sceneFolders)
        }
        defaults.set(activeFolderID.uuidString, forKey: Key.activeFolderID)
        defaults.set(selectedSceneID.uuidString, forKey: Key.selectedSceneID)
        defaults.set(guestSourceID, forKey: Key.guestSource)
        if let seatData = try? JSONEncoder().encode(seats.map { SavedSeat(name: $0.name, sourceID: $0.sourceID) }) {
            defaults.set(seatData, forKey: Key.seats)
        }
        defaults.set(ytClientID, forKey: Key.ytClient)
        defaults.set(ytClientSecret, forKey: Key.ytSecret)
        defaults.set(youtube.refreshToken, forKey: Key.ytRefresh)
        if let planData = try? JSONEncoder().encode(ytPlan) {
            defaults.set(planData, forKey: Key.ytPlan)
        }
        defaults.set(cameraConfig.chatStyle.showOnProgram, forKey: Key.chatOnProgram)
    }

    /// `recordFile`: grabar MP4 en esta sesión. Si no se dice, al transmitir se usa el ajuste «Grabar copia al transmitir».
    func transmit(publish: Bool, recordFile: Bool? = nil) {
        guard !running, !busy else { return }
        errorText = ""
        guard let source = selectedSource else {
            errorText = "No hay una fuente. Conecta el iPhone con un cable directo y refresca."
            return
        }
        let program: Program
        switch source.kind {
        case .camera(let id):
            program = .camera(id: id)
        case .display(let id):
            program = .display(id: id)
        case .window(let id):
            program = .window(id: id)
        }
        if publish, let problem = destinationsProblem() {
            errorText = problem
            return
        }
        let outgoing = outgoingDestinations(publish: publish)
        let recordNow = recordFile ?? (publish ? record : true)
        let config = StreamConfig(
            program: program,
            preset: preset,
            systemAudio: systemAudio,
            cameraMic: cameraMic && source.isCamera,
            macMic: macMic,
            showsCursor: showsCursor,
            record: recordNow,
            destinations: outgoing,
            excludeWindowID: excludeWindowID,
            audioConfig: audioConfig,
            cameraConfig: cameraConfig
        )
        savePreferences()
        flushPreferences()
        busy = true
        starting = true
        startToken &+= 1
        let token = startToken
        Task {
            do {
                try await engine.start(config)
                guard token == startToken else { return }
                running = true
                publishing = publish
                recording = recordNow
                startTimer()
            } catch {
                guard token == startToken else { return }
                errorText = error.localizedDescription
                running = false
                stopTimer()
            }
            starting = false
            busy = false
        }
        // Si la cámara o la captura no contestan, se avisa; el botón ya permite cancelar.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, token == self.startToken, self.starting else { return }
            self.errorText = "Arrancar está tardando. Si no avanza, aprieta Cancelar y revisa el iPhone."
        }
    }

    /// Corta un arranque que no termina. Nunca deja el directo saliendo por detrás.
    func cancelStart() {
        guard starting, !running else { return }
        startToken &+= 1
        starting = false
        busy = false
        errorText = "Arranque cancelado. Si la cámara no respondía, desconecta y conecta el iPhone y vuelve a intentar."
        Task {
            await engine.cancelStart()
            syncPreview()
        }
    }

    func recordOnly() {
        transmit(publish: false, recordFile: true)
    }

    private func destinationsProblem() -> String? {
        let ready = destinations.contains {
            $0.enabled && destinationAllowed($0) && !$0.streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !ready else { return nil }
        let name = profiles.first { $0.id == activeProfileID }?.name ?? "Este estudio"
        return youtubeOnly
            ? "\(name) no tiene YouTube encendido con su clave. Pégala en Destinos antes de transmitir."
            : "\(name) no tiene destinos con clave. Pégalas en Destinos antes de transmitir."
    }

    private func outgoingDestinations(publish: Bool) -> [StreamDestination] {
        var outgoing = destinations
        for index in outgoing.indices where !publish || !destinationAllowed(outgoing[index]) {
            outgoing[index].enabled = false
        }
        return outgoing
    }

    // MARK: Botones estilo OBS: transmitir y grabar van por separado

    func toggleStreaming() {
        if publishing {
            stopStreaming()
        } else if starting {
            cancelStart()
        } else {
            goLive { [weak self] in self?.startStreaming() }
        }
    }

    func startStreaming() {
        guard !publishing, !starting else { return }
        guard running else {
            transmit(publish: true)
            return
        }
        // Ya está grabando: se abren los destinos sin cortar la grabación.
        if let problem = destinationsProblem() {
            errorText = problem
            return
        }
        do {
            try engine.startPublishing(outgoingDestinations(publish: true))
            errorText = ""
            publishing = true
            streamingDuration = 0
        } catch {
            errorText = error.localizedDescription
        }
    }

    func stopStreaming() {
        guard publishing else { return }
        guard recording else {
            stop()
            return
        }
        setPause(false)
        engine.stopPublishing()
        publishing = false
        streamingDuration = 0
    }

    func toggleRecording() {
        if recording {
            stopRecording()
        } else if !starting {
            startRecording()
        }
    }

    func startRecording() {
        guard !recording else { return }
        // Los mensajes de ejemplo no quedan grabados.
        clearDemoChat()
        guard running else {
            recordOnly()
            return
        }
        do {
            try engine.startRecording()
            recording = true
            recordingDuration = 0
        } catch {
            errorText = "No pude empezar a grabar: \(error.localizedDescription)"
        }
    }

    func stopRecording() {
        guard recording else { return }
        guard publishing else {
            stop()
            return
        }
        engine.stopRecording()
        recording = false
        recordingDuration = 0
    }

    func stop() {
        if starting && !running {
            cancelStart()
            return
        }
        guard running || busy || recording || publishing else { return }
        if !running && !busy {
            // Recuperación defensiva: si el motor ya había parado pero la UI quedó marcada, limpiamos igual.
            publishing = false
            recording = false
            stopTimer()
            syncPreview()
            return
        }
        busy = true
        stopToken &+= 1
        let token = stopToken
        Task {
            await engine.stop()
            finishStop(token: token, slow: false)
        }
        // Si el motor no contesta en 8 s, la interfaz vuelve igual y avisa en vez de quedar pegada.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            self?.finishStop(token: token, slow: true)
        }
    }

    private func finishStop(token: Int, slow: Bool) {
        guard token == stopToken else { return }
        let stillActive = running || busy || publishing || recording
        stopToken &+= 1
        running = false
        publishing = false
        recording = false
        busy = false
        if paused {
            paused = false
            pausedSince = nil
            cameraConfig.pauseSlate = false
        }
        clearFeatured()
        stats.running = false
        levels = AudioLevels()
        stopTimer()
        if slow && stillActive {
            errorText = "El directo se cortó, pero algo tardó en cerrarse. Si ves algo raro, cierra y abre la app."
        } else {
            syncPreview()
        }
    }

    func probeEncoder() {
        guard !running, !busy else { return }
        busy = true
        encoderReport = "Probando el encoder de hardware…"
        Task.detached {
            let report = HardwareCheck.run(seconds: 2)
            await MainActor.run {
                self.encoderReport = report.text
                self.busy = false
            }
        }
    }

    func askCamera() {
        AVCaptureDevice.requestAccess(for: .video) { _ in
            Task { @MainActor in await self.reloadSources() }
        }
    }

    func askMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in self.refreshPermissions() }
        }
    }

    func refreshPermissions() {
        cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
        micAuth = AVCaptureDevice.authorizationStatus(for: .audio)
        screenGranted = CGPreflightScreenCaptureAccess()
    }

    func openSettings(_ section: SettingsSection) {
        refreshPermissions()
        settingsSection = section
        showSettingsSheet = true
    }

    func openPrivacyPane(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    func openRecordings() {
        let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fresco", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    func toggleReveal(_ id: UUID) {
        if revealedKeys.contains(id) { revealedKeys.remove(id) } else { revealedKeys.insert(id) }
    }

    /// Guarda y aplica el mezclador en caliente en previa y al aire.
    func audioChanged() {
        savePreferences()
        engine.updateAudio(audioConfig, systemAudio: systemAudio, cameraMic: cameraMic, macMic: macMic)
    }

    func writeLogoPlacement(_ placement: LogoPlacement) {
        let aspect = StationLogo.aspectRatio(path: cameraConfig.logoPath)
        let frameAspect = CGFloat(preset.width) / CGFloat(max(preset.height, 1))
        var next = cameraConfig
        var map = next.logoPlacements
        map[next.sceneLayout.rawValue] = placement.clamped(pixelAspect: aspect, frameAspect: frameAspect)
        next.logoPlacements = map
        cameraConfig = next
    }

    func chooseLogoFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Elige un PNG con fondo transparente."
        panel.prompt = "Usar logo"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fresco", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
        let dest = folder.appendingPathComponent("logo-programa.\(ext)")
        var stored = url.path
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: url, to: dest)
            stored = dest.path
        } catch {
            stored = url.path
        }
        var next = cameraConfig
        next.logoPath = stored
        next.logoVisible = true
        cameraConfig = next
    }

    func useBundledLogo() {
        var next = cameraConfig
        next.logoPath = ""
        cameraConfig = next
    }

    func resetLogoPlacement() {
        var next = cameraConfig
        next.logoPlacements.removeValue(forKey: next.sceneLayout.rawValue)
        cameraConfig = next
    }

    func writeHashtagPlacement(_ placement: LogoPlacement) {
        let frame = CGSize(width: CGFloat(preset.width), height: CGFloat(preset.height))
        var next = cameraConfig
        var map = next.hashtagPlacements
        map[next.sceneLayout.rawValue] = OnAirMarks.clampedHashtag(placement, width: frame.width, height: frame.height)
        next.hashtagPlacements = map
        cameraConfig = next
    }

    func writeLiveBadgePlacement(_ placement: LogoPlacement) {
        let frame = CGSize(width: CGFloat(preset.width), height: CGFloat(preset.height))
        var next = cameraConfig
        var map = next.liveBadgePlacements
        map[next.sceneLayout.rawValue] = OnAirMarks.clampedBadge(placement, width: frame.width, height: frame.height)
        next.liveBadgePlacements = map
        cameraConfig = next
    }

    func resetMarkPlacements() {
        var next = cameraConfig
        next.hashtagPlacements.removeValue(forKey: next.sceneLayout.rawValue)
        next.liveBadgePlacements.removeValue(forKey: next.sceneLayout.rawValue)
        cameraConfig = next
    }

    /// Guarda y aplica el procesador de cámara GPU en caliente (en previa y al aire).
    func cameraChanged() {
        savePreferences()
        engine.updateCamera(cameraConfig)
        pushProgramChat()
    }

    func selectCameraLook(_ look: CameraLookPreset) {
        cameraConfig.applyPreset(look)
        cameraChanged()
    }

    func askScreen() {
        askedScreenOnce = true
        if CGRequestScreenCaptureAccess() {
            screenGranted = true
            Task { await self.reloadSources() }
            return
        }
        screenGranted = CGPreflightScreenCaptureAccess()
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    func relaunch() {
        let appPath = Bundle.main.bundlePath
        let task = Process()
        task.launchPath = "/usr/bin/open"
        task.arguments = ["-n", appPath]
        try? task.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NSApp.terminate(nil)
        }
    }

    func addDestination() {
        destinations.append(StreamDestination(name: "RTMP", server: "rtmp://", streamKey: "", enabled: false))
        savePreferences()
    }

    func removeDestination(_ id: UUID) {
        destinations.removeAll { $0.id == id && $0.name == "RTMP" }
        savePreferences()
    }

    func selectScene(_ scene: StudioSceneItem) {
        if editingSceneID != nil && editingSceneID != scene.id {
            commitRenameScene()
        }
        applyingScene = true
        defer { applyingScene = false }
        let scene = scenes.first { $0.id == scene.id } ?? scene
        let changed = (selectedSceneID != scene.id) || (cameraConfig.sceneLayout != scene.layout)
        selectedSceneID = scene.id
        cameraConfig.sceneLayout = scene.layout
        if !scene.headlineOverride.trimmingCharacters(in: .whitespaces).isEmpty {
            cameraConfig.turnoHeadline = scene.headlineOverride
        }
        applySceneTicker()
        applySceneLayers()
        if changed {
            cameraConfig.transitionTriggerID &+= 1
        }
        if !scene.guestSourceIDs.allSatisfy(\.isEmpty) {
            for index in seats.indices where index < scene.guestSourceIDs.count {
                seats[index].sourceID = scene.guestSourceIDs[index]
                if !scene.guestNames[index].isEmpty { seats[index].name = scene.guestNames[index] }
            }
            guestSourceID = seats[0].sourceID
        } else if !scene.guestSourceID.isEmpty {
            guestSourceID = scene.guestSourceID
            seats[0].sourceID = scene.guestSourceID
        } else if scene.layout == .gamer {
            if let disp = sources.first(where: { if case .display = $0.kind { return true }; return false }) {
                guestSourceID = disp.id
                if !seats.isEmpty { seats[0].sourceID = disp.id }
            }
        }
        cameraChanged()
        syncGuestSource()
    }

    func triggerTestTransition() {
        cameraConfig.transitionTriggerID &+= 1
        cameraChanged()
    }

    func addScene() {
        if editingSceneID != nil { commitRenameScene() }
        let nextNum = scenes.count + 1
        let newScene = StudioSceneItem(
            name: "Escena \(nextNum)",
            layout: .soloHost
        )
        scenes.append(newScene)
        if let index = folders.firstIndex(where: { $0.id == activeFolderID }) {
            folders[index].sceneIDs.append(newScene.id)
        } else if folders.isEmpty {
            let folder = SceneFolder(name: SceneLibrary.senderoName, sceneIDs: scenes.map(\.id))
            folders = [folder]
            activeFolderID = folder.id
        }
        selectedSceneID = newScene.id
        applyingScene = true
        cameraConfig.sceneLayout = newScene.layout
        cameraConfig.mediaSources = []
        cameraConfig.sourceOrder = SceneLayerID.defaultOrder
        applyingScene = false
        selectedSourceLayer = nil
        engine.syncMediaSources([])
        cameraConfig.transitionTriggerID &+= 1
        editingSceneID = newScene.id
        editingSceneName = newScene.name
        cameraChanged()
    }

    func removeSelectedScene() {
        guard scenes.count > 1 else { return }
        if editingSceneID != nil { editingSceneID = nil }
        let removed = selectedSceneID
        let siblings = folderScenes.map(\.id).filter { $0 != removed }
        scenes.removeAll { $0.id == removed }
        for index in folders.indices {
            folders[index].sceneIDs.removeAll { $0 == removed }
        }
        if let nextID = siblings.first, let next = scenes.first(where: { $0.id == nextID }) {
            selectScene(next)
        } else {
            savePreferences()
        }
    }

    func selectFolder(_ id: UUID) {
        guard folders.contains(where: { $0.id == id }) else { return }
        if editingFolderID != nil { commitRenameFolder() }
        activeFolderID = id
        savePreferences()
        if folderScenes.contains(where: { $0.id == selectedSceneID }) { return }
        if let first = folderScenes.first {
            selectScene(first)
        }
    }

    func addFolder() {
        if editingFolderID != nil { commitRenameFolder() }
        let folder = SceneFolder(name: "Carpeta \(folders.count + 1)")
        folders.append(folder)
        activeFolderID = folder.id
        editingFolderID = folder.id
        editingFolderName = folder.name
        savePreferences()
    }

    func startRenamingFolder() {
        guard let folder = activeFolder else { return }
        editingFolderID = folder.id
        editingFolderName = folder.name
    }

    func commitRenameFolder() {
        guard let editID = editingFolderID else { return }
        let trimmed = editingFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = folders.firstIndex(where: { $0.id == editID }), !trimmed.isEmpty {
            folders[index].name = trimmed
        }
        editingFolderID = nil
        savePreferences()
    }

    func removeActiveFolder() {
        guard folders.count > 1, let index = folders.firstIndex(where: { $0.id == activeFolderID }) else { return }
        let moving = folders[index].sceneIDs
        folders.remove(at: index)
        let dest = min(index, folders.count - 1)
        for id in moving where !folders[dest].sceneIDs.contains(id) {
            folders[dest].sceneIDs.append(id)
        }
        activeFolderID = folders[dest].id
        savePreferences()
    }

    func moveScene(_ sceneID: UUID, to folderID: UUID) {
        guard folders.contains(where: { $0.id == folderID }) else { return }
        for index in folders.indices {
            folders[index].sceneIDs.removeAll { $0 == sceneID }
        }
        if let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].sceneIDs.append(sceneID)
        }
        activeFolderID = folderID
        savePreferences()
    }

    func startRenamingScene(_ scene: StudioSceneItem) {
        editingSceneID = scene.id
        editingSceneName = SceneNaming.shortName(scene.name)
    }

    func commitRenameScene() {
        guard let editID = editingSceneID else { return }
        let trimmed = editingSceneName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = scenes.firstIndex(where: { $0.id == editID }), !trimmed.isEmpty {
            scenes[idx].name = trimmed
        }
        editingSceneID = nil
        savePreferences()
    }

    func updateActiveSceneLayout(_ layout: SceneLayoutKind) {
        if let idx = scenes.firstIndex(where: { $0.id == selectedSceneID }) {
            scenes[idx].layout = layout
        }
        cameraConfig.sceneLayout = layout
        cameraConfig.transitionTriggerID &+= 1
        cameraChanged()
        syncGuestSource()
    }

    func resetDefaultScenes() {
        editingSceneID = nil
        editingFolderID = nil
        scenes = StudioSceneItem.defaultScenes()
        let folder = SceneFolder(name: SceneLibrary.senderoName, sceneIDs: scenes.map(\.id))
        folders = [folder]
        activeFolderID = folder.id
        if let first = scenes.first {
            selectScene(first)
        }
        savePreferences()
    }

    func userChoseGuestSource(_ id: String) {
        guestSourceID = id
        if seats.isEmpty { seats = GuestSeat.emptyRoster() }
        seats[0].sourceID = id
        storeSeatsOnScene()
        savePreferences()
        syncGuestSource()
    }

    func userChoseSeat(_ slot: Int, sourceID: String) {
        guard seats.indices.contains(slot) else { return }
        seats[slot].sourceID = sourceID
        if slot == 0 { guestSourceID = sourceID }
        storeSeatsOnScene()
        savePreferences()
        syncGuestSource()
    }

    func renameSeat(_ slot: Int, name: String) {
        guard seats.indices.contains(slot) else { return }
        seats[slot].name = name
        storeSeatsOnScene()
        savePreferences()
        syncGuestSource()
    }

    func storeSeatsOnScene() {
        guard let idx = scenes.firstIndex(where: { $0.id == selectedSceneID }) else { return }
        scenes[idx].guestSourceIDs = seats.map(\.sourceID)
        scenes[idx].guestSourceID = seats.first?.sourceID ?? ""
        scenes[idx].guestNames = seats.map(\.name)
    }

    func syncGuestSource() {
        let layout = cameraConfig.sceneLayout
        var activeSlots: [Int] = []
        if layout.guestIsScreen {
            activeSlots = [0]
        } else if layout.supportsStageScreen {
            activeSlots = [0]
        } else if layout == .radioPanel {
            let camCount = max(1, min(4, cameraConfig.radioCameraCount))
            if camCount > 1 {
                activeSlots.append(contentsOf: 0..<(camCount - 1))
            }
            if cameraConfig.radioShowPhone && camCount <= 3 && !activeSlots.contains(2) {
                activeSlots.append(2)
            }
        } else if layout.guestSlots > 0 {
            activeSlots = Array(0..<layout.guestSlots)
        }
        guard !activeSlots.isEmpty else {
            engine.updateGuestFeeds([])
            applyGuestNames()
            return
        }
        var feeds: [GuestFeed] = []
        if seats.count < 3 { seats = GuestSeat.emptyRoster() }
        for index in activeSlots {
            if seats[index].linked { continue }
            var targetID = seats[index].sourceID
            if layout.guestIsScreen && (targetID.isEmpty || targetID == sourceID) {
                if let disp = sources.first(where: { if case .display = $0.kind { return true }; return false }) {
                    targetID = disp.id
                    seats[index].sourceID = disp.id
                    guestSourceID = disp.id
                } else if let window = sources.first(where: { if case .window = $0.kind { return true }; return false }) {
                    targetID = window.id
                    seats[index].sourceID = window.id
                }
            }
            guard !targetID.isEmpty, targetID != sourceID,
                  let guestSrc = sources.first(where: { $0.id == targetID }) else { continue }
            let program: Program
            switch guestSrc.kind {
            case .camera(let cid): program = .camera(id: cid)
            case .display(let did): program = .display(id: did)
            case .window(let wid): program = .window(id: wid)
            }
            feeds.append(GuestFeed(slot: index, program: program))
        }
        engine.updateGuestFeeds(feeds, excludeWindowID: excludeWindowID)
        applyGuestNames()
    }

    func setRadioCameraCount(_ count: Int) {
        let clamped = max(1, min(4, count))
        guard cameraConfig.radioCameraCount != clamped else { return }
        cameraConfig.radioCameraCount = clamped
        syncGuestSource()
        savePreferences()
    }

    func addRadioWindow() {
        setRadioCameraCount(cameraConfig.radioCameraCount + 1)
    }

    func removeRadioWindow() {
        setRadioCameraCount(cameraConfig.radioCameraCount - 1)
    }

    func setRadioShowPhone(_ show: Bool) {
        guard cameraConfig.radioShowPhone != show else { return }
        cameraConfig.radioShowPhone = show
        syncGuestSource()
        savePreferences()
    }

    func setMediaBesideHostRight(_ right: Bool) {
        guard cameraConfig.mediaBesideHostRight != right else { return }
        cameraConfig.mediaBesideHostRight = right
        savePreferences()
    }

    func applyGuestNames() {
        guard seats.count >= 3 else { return }
        let names = seats.map { GuestRoster.displayName($0) }
        if cameraConfig.guest1Name != names[0] || cameraConfig.guest2Name != names[1] || cameraConfig.guest3Name != names[2] {
            cameraConfig.guest1Name = names[0]
            cameraConfig.guest2Name = names[1]
            cameraConfig.guest3Name = names[2]
        }
    }

    private var durationTimer: Timer?

    private func startTimer() {
        stopTimer()
        streamingDuration = 0
        recordingDuration = 0
        durationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running else { return }
                if self.publishing { self.streamingDuration += 1 }
                if self.recording { self.recordingDuration += 1 }
            }
        }
    }

    private func stopTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
        streamingDuration = 0
        recordingDuration = 0
    }

    private func pushLog(_ line: String) {
        logLines.append(line)
        if logLines.count > 6 { logLines.removeFirst(logLines.count - 6) }
    }

    private func applyMirror() {
        preview.mirror = selectedSource?.mirrorPreview ?? false
    }

    private func loadPreferences() {
        loadingPrefs = true
        defer { loadingPrefs = false }
        userDidPick = defaults.bool(forKey: Key.picked)
        sourceID = defaults.string(forKey: Key.source) ?? ""
        guestSourceID = defaults.string(forKey: Key.guestSource) ?? ""
        if let stored = defaults.string(forKey: Key.preset), StreamPreset.all.contains(where: { $0.id == stored }) {
            presetID = stored
        }
        if defaults.object(forKey: Key.systemAudio) != nil { systemAudio = defaults.bool(forKey: Key.systemAudio) }
        if defaults.object(forKey: Key.cameraMic) != nil { cameraMic = defaults.bool(forKey: Key.cameraMic) }
        if defaults.object(forKey: Key.macMic) != nil { macMic = defaults.bool(forKey: Key.macMic) }
        if defaults.object(forKey: Key.cursor) != nil { showsCursor = defaults.bool(forKey: Key.cursor) }
        if defaults.object(forKey: Key.record) != nil { record = defaults.bool(forKey: Key.record) }
        if let hidden = defaults.stringArray(forKey: Key.mixerHidden) {
            mixerHidden = Set(hidden)
        }
        if let audioData = defaults.data(forKey: Key.audioConfig),
           let storedAudio = try? JSONDecoder().decode(ConexStudioAudioConfig.self, from: audioData) {
            audioConfig = storedAudio
        }
        if let camData = defaults.data(forKey: Key.cameraConfig),
           let storedCam = try? JSONDecoder().decode(ConexCameraConfig.self, from: camData) {
            cameraConfig = storedCam
            if cameraConfig.turnoBrand.lowercased() == "turno" || cameraConfig.turnoBrand.isEmpty {
                cameraConfig.turnoBrand = "CONEX"
            }
            headlineDraft = cameraConfig.turnoHeadline
            tickerDraft = ""
        }
        headlineShortcuts = loadPhraseList(Key.headlines)
        tickerPhrases = loadPhraseList(Key.tickers)
        if headlineShortcuts.isEmpty {
            headlineShortcuts = [
                "EN VIVO",
                "GOL",
                "ROJA",
                "ENTRETIEMPO",
                "FINAL",
            ]
        }
        if let scenesData = defaults.data(forKey: Key.scenes),
           let storedScenes = try? JSONDecoder().decode([StudioSceneItem].self, from: scenesData),
           !storedScenes.isEmpty {
            scenes = storedScenes
        } else {
            scenes = StudioSceneItem.defaultScenes()
        }
        // Antes aquí se volvían a agregar las escenas de fábrica de cualquier diseño que faltara:
        // una escena borrada reaparecía al abrir. Ahora lo que borras queda borrado.
        // Una sola vez: los títulos de fábrica de Intro y Gamer ya no pisan el título que pones.
        if !defaults.bool(forKey: Key.titleStays) {
            for index in scenes.indices { scenes[index].headlineOverride = "" }
            defaults.set(true, forKey: Key.titleStays)
            if let data = try? JSONEncoder().encode(scenes) { defaults.set(data, forKey: Key.scenes) }
        }
        let storedFolders: [SceneFolder]
        if let folderData = defaults.data(forKey: Key.sceneFolders),
           let decoded = try? JSONDecoder().decode([SceneFolder].self, from: folderData) {
            storedFolders = decoded
        } else {
            storedFolders = []
        }
        let storedActive = defaults.string(forKey: Key.activeFolderID).flatMap(UUID.init(uuidString:))
        let library = SceneLibrary.ensure(folders: storedFolders, scenes: scenes, activeID: storedActive)
        folders = library.folders
        activeFolderID = library.activeID
        if let seatData = defaults.data(forKey: Key.seats),
           let stored = try? JSONDecoder().decode([SavedSeat].self, from: seatData),
           !stored.isEmpty {
            seats = GuestSeat.emptyRoster()
            for (index, seat) in stored.prefix(3).enumerated() {
                seats[index].name = seat.name.isEmpty ? seats[index].name : seat.name
                seats[index].sourceID = seat.sourceID
            }
            guestSourceID = seats[0].sourceID
        }
        if let selStr = defaults.string(forKey: Key.selectedSceneID),
           let selUUID = UUID(uuidString: selStr),
           let matched = scenes.first(where: { $0.id == selUUID }) {
            selectedSceneID = matched.id
            cameraConfig.sceneLayout = matched.layout
        } else if let second = scenes.dropFirst().first {
            // Por defecto arrancar en "Escena 2 · Yo" para que el usuario se vea de inmediato
            selectedSceneID = second.id
            cameraConfig.sceneLayout = second.layout
        } else if let first = scenes.first {
            selectedSceneID = first.id
            cameraConfig.sceneLayout = first.layout
        }
        if let folder = activeFolder, !folder.sceneIDs.contains(selectedSceneID),
           let owner = folders.first(where: { $0.sceneIDs.contains(selectedSceneID) }) {
            activeFolderID = owner.id
        }
        if let data = defaults.data(forKey: Key.destinations),
           let stored = try? JSONDecoder().decode([StreamDestination].self, from: data),
           !stored.isEmpty {
            destinations = stored
        } else {
            destinations = Self.defaultDestinations()
        }
        if let rawLayout = defaults.string(forKey: Key.layoutMode),
           let storedLayout = StudioLayoutMode(rawValue: rawLayout) {
            layoutMode = storedLayout
        }
        // Primero se copia la huincha que había a las escenas viejas, y recién después el estudio la toma de la escena.
        seedSceneTickers()
        loadProfiles()
        repairSceneTickers()
        applySceneTicker()
        seedSceneLayers()
    }

    /// Una vez: la versión del 24 de noviembre dejó todas las escenas sin mensajes al abrir.
    /// Se recupera el mensaje del estudio Sendero en las escenas de senderodelchuncho.
    private func repairSceneTickers() {
        guard !defaults.bool(forKey: Key.sceneTickerRepair) else { return }
        defaults.set(true, forKey: Key.sceneTickerRepair)
        guard scenes.allSatisfy({ $0.tickerMessages.isEmpty }) else { return }
        let candidates: [String?] = [profiles.first { $0.id == "sendero" }?.camera.turnoTicker]
            + profiles.map { Optional($0.camera.turnoTicker) }
            + [tickerPhrases.first]
        guard let text = candidates
            .compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) else { return }
        let senderoScenes = Set(folders.first { $0.name == SceneLibrary.senderoName }?.sceneIDs ?? scenes.map(\.id))
        for index in scenes.indices where senderoScenes.contains(scenes[index].id) {
            scenes[index].tickerMessages = [text]
        }
        savePreferences()
    }

    /// Escenas guardadas antes de las fuentes por escena: cada una parte con los gráficos que se veían.
    private func seedSceneLayers() {
        var changed = false
        for index in scenes.indices where scenes[index].layers == nil {
            scenes[index].layers = SceneLayers(config: cameraConfig, layout: scenes[index].layout)
            changed = true
        }
        if changed { savePreferences() }
    }

    /// Escenas guardadas antes de la huincha por escena: cada una parte con la huincha que se veía.
    private func seedSceneTickers() {
        let current = cameraConfig.turnoTicker.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = false
        for index in scenes.indices where !scenes[index].tickerSeeded {
            scenes[index].tickerMessages = current.isEmpty ? [] : [current]
            scenes[index].tickerSeeded = true
            changed = true
        }
        if changed { savePreferences() }
    }

    private func loadProfiles() {
        // Una sola vez: la reverb de voz parte en 0 en todos los estudios. Después se respeta lo que elijas.
        let resetReverb = !defaults.bool(forKey: Key.reverbZero)
        if resetReverb {
            audioConfig.voiceReverb = 0
            defaults.set(true, forKey: Key.reverbZero)
        }
        if let data = defaults.data(forKey: Key.profiles),
           var stored = try? JSONDecoder().decode([StudioProfile].self, from: data),
           !stored.isEmpty {
            if resetReverb {
                for index in stored.indices { stored[index].audio.voiceReverb = 0 }
                if let fixed = try? JSONEncoder().encode(stored) { defaults.set(fixed, forKey: Key.profiles) }
                if let audioData = try? JSONEncoder().encode(audioConfig) { defaults.set(audioData, forKey: Key.audioConfig) }
            }
            profiles = stored
            if !profiles.contains(where: { $0.id == "musica" }) {
                profiles.append(StudioProfile.musica(from: cameraConfig, audio: audioConfig, destinations: destinations))
            }
            let wanted = defaults.string(forKey: Key.activeProfile) ?? StudioProfile.sendero(camera: cameraConfig, audio: audioConfig, destinations: destinations).id
            if let active = profiles.first(where: { $0.id == wanted }) ?? profiles.first {
                applyProfile(active)
            }
            return
        }
        profiles = [
            StudioProfile.sendero(camera: cameraConfig, audio: audioConfig, destinations: destinations),
            StudioProfile.musica(from: cameraConfig, audio: audioConfig, destinations: destinations),
        ]
        activeProfileID = "sendero"
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Key.profiles)
        }
        defaults.set(activeProfileID, forKey: Key.activeProfile)
    }

    private func applyProfile(_ profile: StudioProfile) {
        activeProfileID = profile.id
        audioConfig = profile.audio
        destinations = profile.destinations
        headlineDraft = profile.camera.turnoHeadline
        tickerDraft = ""
        // La huincha, las fuentes de imagen/video y su orden OBS son de la escena, no del perfil.
        let featured = cameraConfig.featuredComment
        let sceneMedia = cameraConfig.mediaSources
        let sceneOrder = cameraConfig.sourceOrder
        cameraConfig = profile.camera
        cameraConfig.pauseSlate = paused
        cameraConfig.featuredComment = featured
        cameraConfig.mediaSources = sceneMedia
        cameraConfig.sourceOrder = sceneOrder
        // El diseño es de la escena, no del estudio: si no, el monitor mostraba otro diseño que el de la escena.
        if let scene = activeScene { cameraConfig.sceneLayout = scene.layout }
        applySceneTicker()
        applySceneLayers()
    }

    private func storeActiveSnapshot() {
        guard let index = profiles.firstIndex(where: { $0.id == activeProfileID }) else { return }
        profiles[index].camera = cameraConfig
        profiles[index].audio = audioConfig
        profiles[index].destinations = destinations
    }

    private func persistProfiles() {
        storeActiveSnapshot()
        if profiles.isEmpty { return }
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Key.profiles)
        }
        defaults.set(activeProfileID, forKey: Key.activeProfile)
    }

    func switchProfile(to id: String) {
        guard id != activeProfileID else { return }
        guard profiles.contains(where: { $0.id == id }) else { return }
        if running {
            errorText = "Detén el directo antes de cambiar de canal."
            return
        }
        errorText = ""
        storeActiveSnapshot()
        guard let next = profiles.first(where: { $0.id == id }) else { return }
        loadingPrefs = true
        applyProfile(next)
        loadingPrefs = false
        cameraChanged()
        audioChanged()
        syncPreview()
    }

    private static func defaultDestinations() -> [StreamDestination] {
        [
            StreamDestination(name: "YouTube", server: "rtmp://a.rtmp.youtube.com/live2", streamKey: "", enabled: false),
            StreamDestination(
                name: "Twitch",
                server: "rtmp://ingest.global-contribute.live-video.net/app",
                streamKey: "",
                enabled: false
            ),
            StreamDestination(name: "Kick", server: "", streamKey: "", enabled: false),
        ]
    }

    enum Key {
        static let source = "fresco.source"
        static let guestSource = "conex.guestSource"
        static let picked = "fresco.userPicked"
        static let preset = "fresco.preset"
        static let systemAudio = "fresco.systemAudio"
        static let cameraMic = "fresco.cameraMic"
        static let macMic = "fresco.macMic"
        static let cursor = "fresco.cursor"
        static let record = "fresco.record"
        static let audioConfig = "conex.audioConfig"
        static let mixerHidden = "conex.mixerHidden"
        static let cameraConfig = "conex.cameraConfig"
        static let destinations = "fresco.destinations"
        static let scenes = "conex.scenes"
        static let sceneFolders = "conex.sceneFolders"
        static let activeFolderID = "conex.activeFolderID"
        static let selectedSceneID = "conex.selectedSceneID"
        static let seats = "conex.seats"
        static let ytClient = "conex.yt.client"
        static let ytSecret = "conex.yt.secret"
        static let ytRefresh = "conex.yt.refresh"
        static let ytPlan = "conex.yt.plan"
        static let sceneTickerRepair = "conex.migration.sceneTickerRepair"
        static let titleStays = "conex.migration.titleStays"
        static let twitchLogin = "conex.twitch.login"
        static let chatOnProgram = "conex.chat.program"
        static let inviteToken = "conex.invite.token"
        static let musicPath = "conex.music.path"
        static let backdropPath = "conex.backdrop.path"
        static let backdropKind = "conex.backdrop.kind"
        static let headlines = "conex.headlines"
        static let tickers = "conex.tickers"
        static let profiles = "fresco.profiles"
        static let activeProfile = "fresco.activeProfile"
        static let layoutMode = "fresco.layoutMode"
        static let reverbZero = "conex.migration.reverbZero"
    }

    func applyHeadline(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        headlineDraft = text
        // El título que pones se queda al cambiar de escena: ninguna escena lo reemplaza por uno propio.
        for index in scenes.indices where !scenes[index].headlineOverride.isEmpty {
            scenes[index].headlineOverride = ""
        }
        cameraConfig.turnoHeadline = text
        cameraConfig.showTurnoOverlay = true
        rememberPhrase(text, into: &headlineShortcuts, key: Key.headlines)
    }

    private var activeSceneIndex: Int? {
        scenes.firstIndex { $0.id == selectedSceneID } ?? (scenes.isEmpty ? nil : 0)
    }

    // MARK: Fuentes por escena (los ojos de OBS)

    /// Si el gráfico se ve en la escena activa.
    func sceneLayer(_ key: WritableKeyPath<SceneLayers, Bool>) -> Bool {
        SceneLayers(config: cameraConfig)[keyPath: key]
    }

    /// Muestra u oculta un gráfico solo en la escena activa.
    func setSceneLayer(_ key: WritableKeyPath<SceneLayers, Bool>, _ on: Bool) {
        var layers = SceneLayers(config: cameraConfig)
        guard layers[keyPath: key] != on else { return }
        layers[keyPath: key] = on
        var next = cameraConfig
        layers.apply(to: &next)
        cameraConfig = next
    }

    /// Deja el gráfico igual en todas las escenas.
    func setSceneLayerEverywhere(_ key: WritableKeyPath<SceneLayers, Bool>, _ on: Bool) {
        for index in scenes.indices {
            var layers = scenes[index].layers ?? SceneLayers(config: cameraConfig, layout: scenes[index].layout)
            layers[keyPath: key] = on
            scenes[index].layers = layers
        }
        setSceneLayer(key, on)
        savePreferences()
    }

    /// Copia todos los ojos de esta escena a las demás.
    func copyLayersToAllScenes() {
        let now = SceneLayers(config: cameraConfig)
        for index in scenes.indices { scenes[index].layers = now }
        savePreferences()
    }

    /// Guarda en la escena activa lo que se ve ahora, venga de donde venga el cambio (Ajustes, el riel, el editor).
    private func captureSceneLayers() {
        guard !applyingScene, let index = activeSceneIndex else { return }
        let now = SceneLayers(config: cameraConfig)
        if scenes[index].layers != now {
            scenes[index].layers = now
        }
        // Cada escena recuerda su cintillo: elegir "Inclinado" en una no cambia las demás.
        if scenes[index].bannerStyle != cameraConfig.bannerStyle {
            scenes[index].bannerStyle = cameraConfig.bannerStyle
        }
        if scenes[index].mediaSources != cameraConfig.mediaSources {
            scenes[index].mediaSources = cameraConfig.mediaSources
        }
        let normOrder = cameraConfig.effectiveSourceOrder
        if scenes[index].sourceOrder != normOrder {
            scenes[index].sourceOrder = normOrder
        }
        if scenes[index].radioCameraCount != cameraConfig.radioCameraCount {
            scenes[index].radioCameraCount = cameraConfig.radioCameraCount
        }
        if scenes[index].radioShowPhone != cameraConfig.radioShowPhone {
            scenes[index].radioShowPhone = cameraConfig.radioShowPhone
        }
        if scenes[index].mediaBesideHostRight != cameraConfig.mediaBesideHostRight {
            scenes[index].mediaBesideHostRight = cameraConfig.mediaBesideHostRight
        }
    }

    /// Pone el cintillo de esta escena en todas.
    func useBannerStyleEverywhere() {
        let style = cameraConfig.bannerStyle
        for index in scenes.indices { scenes[index].bannerStyle = style }
        savePreferences()
    }

    /// Pone en el programa los gráficos, fuentes de imagen/video y orden OBS de la escena activa.
    func applySceneLayers() {
        guard let index = activeSceneIndex else { return }
        var next = cameraConfig
        if let style = scenes[index].bannerStyle {
            next.bannerStyle = style
        } else {
            scenes[index].bannerStyle = cameraConfig.bannerStyle
        }
        if let rc = scenes[index].radioCameraCount {
            next.radioCameraCount = max(1, min(4, rc))
        } else {
            scenes[index].radioCameraCount = cameraConfig.radioCameraCount
        }
        if let rp = scenes[index].radioShowPhone {
            next.radioShowPhone = rp
        } else {
            scenes[index].radioShowPhone = cameraConfig.radioShowPhone
        }
        if let hr = scenes[index].mediaBesideHostRight {
            next.mediaBesideHostRight = hr
        } else {
            scenes[index].mediaBesideHostRight = cameraConfig.mediaBesideHostRight
        }
        next.mediaSources = scenes[index].mediaSources
        let normOrder = SceneSourceStack.normalized(order: scenes[index].sourceOrder, mediaSources: scenes[index].mediaSources)
        next.sourceOrder = normOrder
        if scenes[index].sourceOrder != normOrder {
            scenes[index].sourceOrder = normOrder
        }
        if let selected = selectedSourceLayer, !normOrder.contains(selected) {
            selectedSourceLayer = nil
        }
        if let layers = scenes[index].layers {
            layers.apply(to: &next)
        } else {
            scenes[index].layers = SceneLayers(config: cameraConfig)
        }
        if next != cameraConfig {
            let wasApplying = applyingScene
            applyingScene = true
            cameraConfig = next
            applyingScene = wasApplying
        }
        engine.syncMediaSources(cameraConfig.mediaSources)
    }

    /// ⌘1…⌘9: la escena con ese número en la carpeta abierta.
    func selectSceneNumber(_ number: Int) {
        let list = folderScenes
        guard number >= 1, number <= list.count else { return }
        selectScene(list[number - 1])
    }

    /// Copia la escena (diseño, huincha, invitados, fuentes de imagen/video y orden OBS) justo debajo, y la deja al aire.
    func duplicateScene(_ scene: StudioSceneItem) {
        if editingSceneID != nil { commitRenameScene() }
        guard let source = scenes.first(where: { $0.id == scene.id }) else { return }
        var copy = source
        copy.id = UUID()
        copy.name = source.name + " (copia)"
        if source.id == selectedSceneID {
            copy.layers = SceneLayers(config: cameraConfig)
            copy.mediaSources = cameraConfig.mediaSources
            copy.sourceOrder = cameraConfig.effectiveSourceOrder
        }
        var idMap: [UUID: UUID] = [:]
        copy.mediaSources = copy.mediaSources.map { item in
            var clone = item
            let freshID = UUID()
            idMap[item.id] = freshID
            clone.id = freshID
            return clone
        }
        copy.sourceOrder = copy.sourceOrder.map { layer in
            if case .media(let oldID) = layer, let freshID = idMap[oldID] {
                return .media(freshID)
            }
            return layer
        }
        if let at = scenes.firstIndex(where: { $0.id == source.id }) {
            scenes.insert(copy, at: at + 1)
        } else {
            scenes.append(copy)
        }
        if let folder = folders.firstIndex(where: { $0.sceneIDs.contains(source.id) }),
           let at = folders[folder].sceneIDs.firstIndex(of: source.id) {
            folders[folder].sceneIDs.insert(copy.id, at: at + 1)
        }
        selectScene(copy)
        savePreferences()
    }

    /// Sube (-1) o baja (+1) la escena dentro de su carpeta.
    func moveSceneInFolder(_ sceneID: UUID, by offset: Int) {
        guard let folder = folders.firstIndex(where: { $0.sceneIDs.contains(sceneID) }),
              let at = folders[folder].sceneIDs.firstIndex(of: sceneID) else { return }
        let to = at + offset
        guard folders[folder].sceneIDs.indices.contains(to) else { return }
        folders[folder].sceneIDs.swapAt(at, to)
        savePreferences()
    }

    func canMoveScene(_ sceneID: UUID, by offset: Int) -> Bool {
        guard let folder = folders.first(where: { $0.sceneIDs.contains(sceneID) }),
              let at = folder.sceneIDs.firstIndex(of: sceneID) else { return false }
        return folder.sceneIDs.indices.contains(at + offset)
    }

    /// Mensajes de la huincha de la escena que está al aire.
    var sceneTickerMessages: [String] {
        activeScene?.tickerMessages ?? []
    }

    /// Pone en la huincha los mensajes de la escena activa (o la deja sin texto si no tiene).
    func applySceneTicker() {
        // Una escena guardada antes de la huincha por escena todavía no tiene sus mensajes: no se toca.
        guard let scene = activeScene, scene.tickerSeeded else { return }
        let line = scene.tickerLine
        if cameraConfig.turnoTicker != line {
            cameraConfig.turnoTicker = line
        }
    }

    /// Agrega un mensaje solo a la escena activa. Las demás escenas no cambian.
    func applyTicker(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let index = activeSceneIndex else { return }
        if !scenes[index].tickerMessages.contains(text) {
            scenes[index].tickerMessages.append(text)
        }
        tickerDraft = ""
        cameraConfig.showTurnoOverlay = true
        applySceneTicker()
        rememberPhrase(text, into: &tickerPhrases, key: Key.tickers)
        savePreferences()
    }

    func removeTicker(_ text: String) {
        guard let index = activeSceneIndex else { return }
        scenes[index].tickerMessages.removeAll { $0 == text }
        applySceneTicker()
        savePreferences()
    }

    func moveTickerUp(_ text: String) {
        guard let index = activeSceneIndex,
              let at = scenes[index].tickerMessages.firstIndex(of: text), at > 0 else { return }
        scenes[index].tickerMessages.swapAt(at, at - 1)
        applySceneTicker()
        savePreferences()
    }

    /// Copia los mensajes de esta escena a todas las demás.
    func copyTickerToAllScenes() {
        guard let index = activeSceneIndex else { return }
        let messages = scenes[index].tickerMessages
        for other in scenes.indices { scenes[other].tickerMessages = messages }
        savePreferences()
    }

    // MARK: Pausa

    func togglePause() {
        setPause(!paused)
    }

    func setPause(_ on: Bool) {
        guard !on || publishing else { return }
        guard on != paused else { return }
        paused = on
        pausedSince = on ? Date() : nil
        engine.setPaused(on)
        cameraConfig.pauseSlate = on
    }

    private func loadPhraseList(_ key: String) -> [String] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return list
    }

    private func rememberPhrase(_ text: String, into list: inout [String], key: String) {
        list.removeAll { $0.caseInsensitiveCompare(text) == .orderedSame }
        list.insert(text, at: 0)
        if list.count > 8 { list = Array(list.prefix(8)) }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: key)
        }
    }
}

struct SavedSeat: Codable {
    var name: String
    var sourceID: String
}

public enum StudioLayoutMode: String, CaseIterable, Identifiable {
    case obs = "Modo OBS Studio"
    case classic = "Modo Lateral"

    public var id: String { rawValue }

    static let requestNotification = Notification.Name("conex.layoutMode.request")

    /// Desde el menú Visualización, que no tiene acceso al modelo de la ventana.
    static func request(_ mode: StudioLayoutMode) {
        NotificationCenter.default.post(name: requestNotification, object: mode.rawValue)
    }

    static let toggleRequest = "toggle"

    /// ⌘0: pasa a la otra vista.
    static func requestToggle() {
        NotificationCenter.default.post(name: requestNotification, object: toggleRequest)
    }

    var other: StudioLayoutMode { self == .obs ? .classic : .obs }
}
