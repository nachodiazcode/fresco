import Darwin
import Foundation

public struct StreamPreset: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var detail: String
    public var width: Int
    public var height: Int
    public var fps: Int
    public var videoBitrate: Int
    public var audioBitrate: Int

    public static let p4k = StreamPreset(
        id: "4k60",
        name: "4K60",
        detail: "Ultra HD a 60 fps (3840×2160). Calidad máxima para YouTube y grabación maestra.",
        width: 3840,
        height: 2160,
        fps: 60,
        videoBitrate: 24_000_000,
        audioBitrate: 192_000
    )

    public static let p1080_120 = StreamPreset(
        id: "1080p120",
        name: "1080p120",
        detail: "Fluidez extrema a 120 fps. Modo ultra suave para grabación local en MP4.",
        width: 1920,
        height: 1080,
        fps: 120,
        videoBitrate: 12_000_000,
        audioBitrate: 192_000
    )

    public static let p1080 = StreamPreset(
        id: "1080p60",
        name: "1080p60",
        detail: "El iPhone entrega este tamaño. El media engine del M1 lo codifica.",
        width: 1920,
        height: 1080,
        fps: 60,
        videoBitrate: 6_000_000,
        audioBitrate: 128_000
    )

    public static let p720 = StreamPreset(
        id: "720p60",
        name: "720p60",
        detail: "Sigue a 60 fps, con menos pixeles por el cable y por el encoder.",
        width: 1280,
        height: 720,
        fps: 60,
        videoBitrate: 4_500_000,
        audioBitrate: 128_000
    )

    public static let all = [p1080, p720, p1080_120, p4k]
}

public func estimatedUploadMbps(preset: StreamPreset, destinations: Int) -> Double {
    let count = Double(max(destinations, 1))
    return Double(preset.videoBitrate + preset.audioBitrate) * count / 1_000_000
}

public struct StreamDestination: Identifiable, Codable, Equatable {
    public var id: UUID
    public var name: String
    public var server: String
    public var streamKey: String
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, server: String, streamKey: String, enabled: Bool) {
        self.id = id
        self.name = name
        self.server = server
        self.streamKey = streamKey
        self.enabled = enabled
    }
}

/// Un estudio guardado: gráfica, audio y destinos. Cada canal tiene el suyo.
public struct StudioProfile: Identifiable, Codable, Equatable {
    public var id: String
    public var name: String
    public var camera: ConexCameraConfig
    public var audio: ConexStudioAudioConfig
    public var destinations: [StreamDestination]

    public init(
        id: String,
        name: String,
        camera: ConexCameraConfig,
        audio: ConexStudioAudioConfig,
        destinations: [StreamDestination]
    ) {
        self.id = id
        self.name = name
        self.camera = camera
        self.audio = audio
        self.destinations = destinations
    }

    public static func sendero(
        camera: ConexCameraConfig,
        audio: ConexStudioAudioConfig,
        destinations: [StreamDestination]
    ) -> StudioProfile {
        StudioProfile(id: "sendero", name: "Sendero", camera: camera, audio: audio, destinations: destinations)
    }

    /// Misma cámara y el mismo audio, gráfica de música, destinos apagados y sin clave.
    public static func musica(
        from camera: ConexCameraConfig,
        audio: ConexStudioAudioConfig,
        destinations: [StreamDestination]
    ) -> StudioProfile {
        var cam = camera
        cam.turnoHashtag = "#MULTICANALES"
        cam.turnoBrand = "MULTICANAL"
        cam.turnoHeadline = "EN VIVO · MÚSICA"
        cam.turnoTicker = "Tocando y conversando en vivo"
        cam.showNowPlaying = true
        cam.showTurnoOverlay = true
        let cleared = destinations.map { dest -> StreamDestination in
            var copy = dest
            copy.streamKey = ""
            copy.enabled = false
            return copy
        }
        return StudioProfile(id: "musica", name: "Música", camera: cam, audio: audio, destinations: cleared)
    }
}

public struct CaptureSource: Identifiable, Equatable {
    public enum Kind: Equatable {
        case camera(String)
        case display(UInt32)
        case window(UInt32)
    }

    public var id: String
    public var title: String
    public var detail: String
    public var kind: Kind
    public var continuity: Bool
    public var mirrorPreview: Bool

    public var isCamera: Bool {
        if case .camera = kind { return true }
        return false
    }

    public init(id: String, title: String, detail: String, kind: Kind, continuity: Bool, mirrorPreview: Bool) {
        self.id = id
        self.title = title
        self.detail = detail
        self.kind = kind
        self.continuity = continuity
        self.mirrorPreview = mirrorPreview
    }
}

public enum Program: Equatable, Sendable {
    case camera(id: String)
    case display(id: UInt32)
    case window(id: UInt32)
}

public struct ConexStudioAudioConfig: Codable, Equatable {
    public var um2Mode: Bool
    public var voiceGain: Float
    public var guitarGain: Float
    public var desktopGain: Float
    public var macMicGain: Float
    public var voiceReverb: Float
    public var guitarWarmth: Float
    public var autoMaster: Bool
    public var voiceMuted: Bool
    public var guitarMuted: Bool
    public var desktopMuted: Bool
    public var macMicMuted: Bool
    public var monitorEnabled: Bool
    public var bedGain: Float
    public var bedMuted: Bool
    public var guestGain: Float
    public var guestMuted: Bool

    public init(
        um2Mode: Bool = true,
        voiceGain: Float = 1.0,
        guitarGain: Float = 1.0,
        desktopGain: Float = 1.0,
        macMicGain: Float = 1.0,
        voiceReverb: Float = 0,
        guitarWarmth: Float = 0.3,
        autoMaster: Bool = true,
        voiceMuted: Bool = false,
        guitarMuted: Bool = false,
        desktopMuted: Bool = false,
        macMicMuted: Bool = false,
        monitorEnabled: Bool = false,
        bedGain: Float = 0.45,
        bedMuted: Bool = false,
        guestGain: Float = 0.85,
        guestMuted: Bool = false
    ) {
        self.um2Mode = um2Mode
        self.voiceGain = voiceGain
        self.guitarGain = guitarGain
        self.desktopGain = desktopGain
        self.macMicGain = macMicGain
        self.voiceReverb = voiceReverb
        self.guitarWarmth = guitarWarmth
        self.autoMaster = autoMaster
        self.voiceMuted = voiceMuted
        self.guitarMuted = guitarMuted
        self.desktopMuted = desktopMuted
        self.macMicMuted = macMicMuted
        self.monitorEnabled = monitorEnabled
        self.bedGain = bedGain
        self.bedMuted = bedMuted
        self.guestGain = guestGain
        self.guestMuted = guestMuted
    }

    /// Tolera preferencias guardadas por versiones anteriores (sin los campos nuevos).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = ConexStudioAudioConfig()
        um2Mode = try c.decodeIfPresent(Bool.self, forKey: .um2Mode) ?? base.um2Mode
        voiceGain = try c.decodeIfPresent(Float.self, forKey: .voiceGain) ?? base.voiceGain
        guitarGain = try c.decodeIfPresent(Float.self, forKey: .guitarGain) ?? base.guitarGain
        desktopGain = try c.decodeIfPresent(Float.self, forKey: .desktopGain) ?? base.desktopGain
        macMicGain = try c.decodeIfPresent(Float.self, forKey: .macMicGain) ?? base.macMicGain
        voiceReverb = try c.decodeIfPresent(Float.self, forKey: .voiceReverb) ?? base.voiceReverb
        guitarWarmth = try c.decodeIfPresent(Float.self, forKey: .guitarWarmth) ?? base.guitarWarmth
        autoMaster = try c.decodeIfPresent(Bool.self, forKey: .autoMaster) ?? base.autoMaster
        voiceMuted = try c.decodeIfPresent(Bool.self, forKey: .voiceMuted) ?? false
        guitarMuted = try c.decodeIfPresent(Bool.self, forKey: .guitarMuted) ?? false
        desktopMuted = try c.decodeIfPresent(Bool.self, forKey: .desktopMuted) ?? false
        macMicMuted = try c.decodeIfPresent(Bool.self, forKey: .macMicMuted) ?? false
        monitorEnabled = try c.decodeIfPresent(Bool.self, forKey: .monitorEnabled) ?? false
        bedGain = try c.decodeIfPresent(Float.self, forKey: .bedGain) ?? base.bedGain
        bedMuted = try c.decodeIfPresent(Bool.self, forKey: .bedMuted) ?? base.bedMuted
        guestGain = try c.decodeIfPresent(Float.self, forKey: .guestGain) ?? base.guestGain
        guestMuted = try c.decodeIfPresent(Bool.self, forKey: .guestMuted) ?? base.guestMuted
    }
}

public struct AudioLevels: Sendable, Equatable {
    public var voicePeak: Float
    public var guitarPeak: Float
    public var desktopPeak: Float
    public var macMicPeak: Float
    public var masterPeak: Float
    public var bedPeak: Float
    public var guestPeak: Float

    public init(
        voicePeak: Float = 0,
        guitarPeak: Float = 0,
        desktopPeak: Float = 0,
        macMicPeak: Float = 0,
        masterPeak: Float = 0,
        bedPeak: Float = 0,
        guestPeak: Float = 0
    ) {
        self.voicePeak = voicePeak
        self.guitarPeak = guitarPeak
        self.desktopPeak = desktopPeak
        self.macMicPeak = macMicPeak
        self.masterPeak = masterPeak
        self.bedPeak = bedPeak
        self.guestPeak = guestPeak
    }
}

public enum CameraLookPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case studioPro = "Estudio Pro (Rescate M1)"
    case warmCinema = "Cine Cálido (Tiny Desk)"
    case moodyPodcast = "Podcast Nocturno"
    case bwAcoustic = "Blanco y Negro Estudio"
    case raw = "Natural (Sin procesar)"

    public var id: String { rawValue }
}

public enum SceneLayoutKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case intro = "Intro / Portada"
    case soloHost = "Solo Yo (Cámara)"
    case gamer = "Gamer (Yo + Escritorio)"
    case twoUp = "Yo + Invitado (Split 2)"
    case multiGrid = "Más Invitados (Grid 4)"
    case pipHost = "Yo protagonista (PiP)"
    case interview = "Entrevista (70/30)"
    case trio = "Trío (Yo + 2)"
    case letterbox = "Cine 21:9"
    case sideStage = "Escenario (panel)"
    case chatStage = "Yo al centro"
    case screenOnly = "Solo Pantalla"
    case radioPanel = "Mesa Radio (Dinámica)"
    case mediaBeside = "Navegando (Yo + Imagen / Pantalla)"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .intro: return "sparkles.tv.fill"
        case .soloHost: return "person.crop.rectangle.fill"
        case .gamer: return "gamecontroller.fill"
        case .twoUp: return "person.2.crop.square.stack.fill"
        case .multiGrid: return "rectangle.grid.2x2.fill"
        case .pipHost: return "person.crop.rectangle"
        case .interview: return "rectangle.split.2x1"
        case .trio: return "person.3.fill"
        case .letterbox: return "film"
        case .sideStage: return "rectangle.lefthalf.filled"
        case .chatStage: return "bubble.left.and.bubble.right"
        case .screenOnly: return "display"
        case .radioPanel: return "rectangle.split.3x1.fill"
        case .mediaBeside: return "macwindow.on.rectangle"
        }
    }

    /// Cuántos invitados pinta este diseño. El gamer usa la pantalla, no un invitado.
    public var guestSlots: Int {
        switch self {
        case .twoUp, .pipHost, .interview: return 1
        case .trio: return 2
        case .multiGrid, .radioPanel: return 3
        default: return 0
        }
    }

    public var guestIsScreen: Bool { self == .gamer }
    /// Permite mostrar opcionalmente una ventana/navegador/pantalla en el escenario principal (sin forzar captura si está vacío).
    public var supportsStageScreen: Bool { self == .mediaBeside }

    public var drawsOverlay: Bool {
        switch self {
        case .soloHost, .screenOnly: return false
        default: return true
        }
    }

    public var shaderIndex: Int32 {
        switch self {
        case .soloHost, .screenOnly: return 0
        case .intro: return 1
        case .twoUp: return 2
        case .multiGrid: return 3
        case .gamer: return 4
        case .pipHost: return 5
        case .interview: return 6
        case .trio: return 7
        case .letterbox: return 8
        case .sideStage: return 9
        case .chatStage: return 10
        case .radioPanel: return 11
        case .mediaBeside: return 12
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let str = try container.decode(String.self)
        if str == "Pantalla + Cámara (PiP)" || str == "pip" || str.contains("Gamer") {
            self = .gamer
        } else if str == "Mesa Radio (3 + Teléfono)" || str.hasPrefix("Mesa Radio") {
            self = .radioPanel
        } else if let val = SceneLayoutKind(rawValue: str) {
            self = val
        } else {
            self = .soloHost
        }
    }
}

public enum SceneTransitionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case fade = "Disolvencia (Fade)"
    case slide = "Deslizar (Slide)"
    case zoom = "Zoom Dinámico"
    case dipToBlack = "Fundido a Negro"
    case wipe = "Cortina TV (Wipe)"
    case cut = "Corte Rápido (0 ms)"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .fade: return "circle.lefthalf.filled"
        case .slide: return "rectangle.lefthalf.inset.filled.arrow.left"
        case .zoom: return "arrow.up.left.and.arrow.down.right"
        case .dipToBlack: return "moon.circle.fill"
        case .wipe: return "rectangle.split.2x1.fill"
        case .cut: return "bolt.fill"
        }
    }

    public var shaderIndex: Int32 {
        switch self {
        case .cut: return 0
        case .fade: return 1
        case .slide: return 2
        case .zoom: return 3
        case .dipToBlack: return 4
        case .wipe: return 5
        }
    }
}

/// Qué gráficos se ven en una escena: el ojo de cada fuente, como en OBS.
/// Cada escena guarda los suyos; al cambiar de escena se aplican al programa.
public struct SceneLayers: Codable, Equatable, Sendable {
    public var banner: Bool
    public var clock: Bool
    public var logo: Bool
    public var hashtag: Bool
    public var liveBadge: Bool
    public var chat: Bool
    public var nowPlaying: Bool
    public var camera: Bool
    public var backdrop: Bool

    public init(banner: Bool = false, clock: Bool = true, logo: Bool = true, hashtag: Bool = true,
                liveBadge: Bool = true, chat: Bool = false, nowPlaying: Bool = false,
                camera: Bool = true, backdrop: Bool = true) {
        self.camera = camera
        self.backdrop = backdrop
        self.banner = banner
        self.clock = clock
        self.logo = logo
        self.hashtag = hashtag
        self.liveBadge = liveBadge
        self.chat = chat
        self.nowPlaying = nowPlaying
    }

    /// Lo que se ve ahora con esta configuración. El logo depende del diseño de la escena.
    public init(config: ConexCameraConfig, layout: SceneLayoutKind? = nil) {
        let kind = layout ?? config.sceneLayout
        self.init(
            banner: config.showTurnoOverlay,
            clock: config.turnoShowClock,
            logo: config.logoVisible && !config.logoHiddenLayouts.contains(kind.rawValue),
            hashtag: config.showHashtag,
            liveBadge: config.bannerShowLiveBadge,
            chat: config.chatStyle.showOnProgram,
            nowPlaying: config.showNowPlaying,
            camera: !config.cameraHidden,
            backdrop: !config.backdropHidden
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = SceneLayers()
        banner = try c.decodeIfPresent(Bool.self, forKey: .banner) ?? base.banner
        clock = try c.decodeIfPresent(Bool.self, forKey: .clock) ?? base.clock
        logo = try c.decodeIfPresent(Bool.self, forKey: .logo) ?? base.logo
        hashtag = try c.decodeIfPresent(Bool.self, forKey: .hashtag) ?? base.hashtag
        liveBadge = try c.decodeIfPresent(Bool.self, forKey: .liveBadge) ?? base.liveBadge
        chat = try c.decodeIfPresent(Bool.self, forKey: .chat) ?? base.chat
        nowPlaying = try c.decodeIfPresent(Bool.self, forKey: .nowPlaying) ?? base.nowPlaying
        camera = try c.decodeIfPresent(Bool.self, forKey: .camera) ?? base.camera
        backdrop = try c.decodeIfPresent(Bool.self, forKey: .backdrop) ?? base.backdrop
    }

    /// Pone estos ojos en la configuración del programa (en el diseño que ya tiene).
    public func apply(to config: inout ConexCameraConfig) {
        config.showTurnoOverlay = banner
        config.turnoShowClock = clock
        config.logoVisible = logo
        if logo { config.logoHiddenLayouts.removeAll { $0 == config.sceneLayout.rawValue } }
        config.showHashtag = hashtag
        config.bannerShowLiveBadge = liveBadge
        config.chatStyle.showOnProgram = chat
        config.showNowPlaying = nowPlaying
        config.cameraHidden = !camera
        config.backdropHidden = !backdrop
    }
}

public struct StudioSceneItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var layout: SceneLayoutKind
    public var sourceID: String
    public var guestSourceID: String
    public var guestSourceIDs: [String]
    public var guestNames: [String]
    public var headlineOverride: String
    /// Mensajes de la huincha de esta escena. Cada escena tiene los suyos; vacía = huincha sin texto.
    public var tickerMessages: [String] = []
    /// Falso en escenas guardadas antes de que existiera la huincha por escena: se les copia la huincha que había.
    public var tickerSeeded: Bool = true
    /// Gráficos visibles en esta escena. Nil en escenas guardadas antes de las fuentes por escena.
    public var layers: SceneLayers? = nil
    /// Estilo del cintillo de esta escena. Nil en escenas guardadas antes: toman el que haya al abrirlas.
    public var bannerStyle: TVBannerStyle? = nil
    /// Imágenes y videos agregados a esta escena (al lado de tu cara, en primer plano o de fondo).
    public var mediaSources: [SceneMediaSource] = []
    /// Orden de las fuentes en esta escena, al estilo OBS (índice 0 = arriba / al frente).
    public var sourceOrder: [SceneLayerID] = []
    /// Cuántas ventanas de cámara muestra esta escena cuando usa Mesa Radio (1...4).
    public var radioCameraCount: Int? = nil
    /// Si muestra o esconde el teléfono central en Mesa Radio.
    public var radioShowPhone: Bool? = nil
    /// En el diseño Navegando: true = tu cámara a la derecha (contenido a la izquierda), false = invertido.
    public var mediaBesideHostRight: Bool? = nil

    /// El texto que corre en la huincha: los mensajes uno tras otro.
    public var tickerLine: String {
        tickerMessages
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "     •     ")
    }

    public init(
        id: UUID = UUID(),
        name: String,
        layout: SceneLayoutKind,
        sourceID: String = "",
        guestSourceID: String = "",
        guestSourceIDs: [String] = [],
        guestNames: [String] = [],
        headlineOverride: String = "",
        tickerMessages: [String] = []
    ) {
        self.id = id
        self.name = name
        self.layout = layout
        self.sourceID = sourceID
        self.guestSourceID = guestSourceID
        if guestSourceIDs.isEmpty {
            self.guestSourceIDs = guestSourceID.isEmpty ? ["", "", ""] : [guestSourceID, "", ""]
        } else {
            var ids = guestSourceIDs
            while ids.count < 3 { ids.append("") }
            self.guestSourceIDs = Array(ids.prefix(3))
        }
        var names = guestNames
        while names.count < 3 { names.append("") }
        self.guestNames = Array(names.prefix(3))
        self.headlineOverride = headlineOverride
        self.tickerMessages = tickerMessages
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        layout = try c.decode(SceneLayoutKind.self, forKey: .layout)
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID) ?? ""
        let legacy = try c.decodeIfPresent(String.self, forKey: .guestSourceID) ?? ""
        var ids = try c.decodeIfPresent([String].self, forKey: .guestSourceIDs) ?? []
        if ids.allSatisfy(\.isEmpty), !legacy.isEmpty { ids = [legacy] }
        while ids.count < 3 { ids.append("") }
        guestSourceIDs = Array(ids.prefix(3))
        guestSourceID = guestSourceIDs.first ?? legacy
        var names = try c.decodeIfPresent([String].self, forKey: .guestNames) ?? []
        while names.count < 3 { names.append("") }
        guestNames = Array(names.prefix(3))
        headlineOverride = try c.decodeIfPresent(String.self, forKey: .headlineOverride) ?? ""
        let messages = try c.decodeIfPresent([String].self, forKey: .tickerMessages)
        tickerMessages = messages ?? []
        tickerSeeded = messages != nil
        layers = try c.decodeIfPresent(SceneLayers.self, forKey: .layers)
        bannerStyle = try c.decodeIfPresent(TVBannerStyle.self, forKey: .bannerStyle)
        mediaSources = try c.decodeIfPresent([SceneMediaSource].self, forKey: .mediaSources) ?? []
        sourceOrder = try c.decodeIfPresent([SceneLayerID].self, forKey: .sourceOrder) ?? []
        radioCameraCount = try c.decodeIfPresent(Int.self, forKey: .radioCameraCount).map { max(1, min(4, $0)) }
        radioShowPhone = try c.decodeIfPresent(Bool.self, forKey: .radioShowPhone)
        mediaBesideHostRight = try c.decodeIfPresent(Bool.self, forKey: .mediaBesideHostRight)
    }

    public static func defaultScenes() -> [StudioSceneItem] {
        [
            StudioSceneItem(
                name: "Escena 1 · Intro",
                layout: .intro,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 2 · Yo",
                layout: .soloHost,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 3 · Gamer (Yo + Escritorio)",
                layout: .gamer,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 4 · Yo + Invitado",
                layout: .twoUp,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 5 · Más Invitados",
                layout: .multiGrid,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 6 · Yo protagonista",
                layout: .pipHost,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 7 · Entrevista",
                layout: .interview,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 8 · Trío",
                layout: .trio,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 9 · Cine",
                layout: .letterbox,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 10 · Escenario",
                layout: .sideStage,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 11 · Solo Pantalla",
                layout: .screenOnly,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 12 · Centro",
                layout: .chatStage,
                headlineOverride: ""
            ),
            StudioSceneItem(
                name: "Escena 13 · Mesa Radio",
                layout: .radioPanel,
                headlineOverride: ""
            ),
        ]
    }
}

/// Carpeta de escenas. El orden de `sceneIDs` es el orden en el dock y en la barra.
public struct SceneFolder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var sceneIDs: [UUID]

    public init(id: UUID = UUID(), name: String, sceneIDs: [UUID] = []) {
        self.id = id
        self.name = name
        self.sceneIDs = sceneIDs
    }
}

public enum SceneLibrary {
    public static let senderoName = "senderodelchuncho"

    /// Si no hay carpetas, junta todas las escenas en senderodelchuncho.
    /// Una escena suelta entra en la primera carpeta. Una id que ya no existe se descarta.
    public static func ensure(folders: [SceneFolder], scenes: [StudioSceneItem], activeID: UUID?) -> (folders: [SceneFolder], activeID: UUID) {
        let live = scenes.map(\.id)
        let liveSet = Set(live)
        if folders.isEmpty {
            let id = UUID()
            return ([SceneFolder(id: id, name: senderoName, sceneIDs: live)], id)
        }
        var next = folders
        var known = Set<UUID>()
        for index in next.indices {
            var kept: [UUID] = []
            for id in next[index].sceneIDs where liveSet.contains(id) && !known.contains(id) {
                kept.append(id)
                known.insert(id)
            }
            next[index].sceneIDs = kept
        }
        let orphans = live.filter { !known.contains($0) }
        if !orphans.isEmpty {
            next[0].sceneIDs.append(contentsOf: orphans)
        }
        let active = next.contains(where: { $0.id == activeID }) ? activeID! : next[0].id
        return (next, active)
    }
}

public enum TVBannerStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case redNews = "Noticiero Clásico (Rojo)"
    case neonGamer = "Gamer Cyberpunk (Neón & Morado)"
    case goldenAcoustic = "Cine Acústico (Dorado & Carbón)"
    case minimalDark = "Minimal Studio (Gris Grafito)"
    case electricBlue = "Streamer Pro (Azul Eléctrico)"
    case breakingYellow = "Alerta Noticias (Amarillo & Negro)"
    case laU = "La U (Azul & Rojo)"
    case sendero = "Sendero inclinado (Azul, Blanco & Rojo)"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .redNews: return "newspaper.fill"
        case .neonGamer: return "gamecontroller.fill"
        case .goldenAcoustic: return "guitars.fill"
        case .minimalDark: return "macstudio.fill"
        case .electricBlue: return "play.tv.fill"
        case .breakingYellow: return "exclamationmark.triangle.fill"
        case .laU: return "soccerball"
        case .sendero: return "figure.hiking"
        }
    }

    /// Nombre corto para el menú bajo el monitor.
    public var shortName: String {
        switch self {
        case .redNews: return "Noticiero rojo"
        case .neonGamer: return "Gamer neón"
        case .goldenAcoustic: return "Cine dorado"
        case .minimalDark: return "Minimal"
        case .electricBlue: return "Azul eléctrico"
        case .breakingYellow: return "Alerta amarilla"
        case .laU: return "La U"
        case .sendero: return "Sendero inclinado"
        }
    }

    public var isDarkTicker: Bool {
        switch self {
        case .goldenAcoustic, .neonGamer, .minimalDark, .sendero:
            return true
        default:
            return false
        }
    }

    public var bannerColor: (r: Double, g: Double, b: Double, a: Double) {
        switch self {
        case .redNews: return (0.84, 0.06, 0.08, 0.97)
        case .neonGamer: return (0.32, 0.08, 0.58, 0.96)
        case .goldenAcoustic: return (0.12, 0.12, 0.14, 0.97)
        case .minimalDark: return (0.16, 0.17, 0.19, 0.95)
        case .electricBlue: return (0.05, 0.38, 0.88, 0.97)
        case .breakingYellow: return (0.95, 0.78, 0.12, 0.98)
        // Azul profundo de la U, no el celeste eléctrico.
        case .laU: return (0.03, 0.13, 0.40, 0.98)
        // La barra es blanca y se dibuja aparte; este azul es el del bloque del nombre y los acentos.
        case .sendero: return (0.03, 0.13, 0.40, 0.98)
        }
    }

    public var bannerTextColor: (r: Double, g: Double, b: Double) {
        switch self {
        case .breakingYellow: return (0.08, 0.08, 0.10)
        default: return (1.0, 1.0, 1.0)
        }
    }

    public var accentLineColor: (r: Double, g: Double, b: Double, a: Double) {
        switch self {
        case .redNews: return (1.0, 0.35, 0.35, 0.70)
        case .neonGamer: return (0.15, 0.95, 0.95, 0.92)
        case .goldenAcoustic: return (0.96, 0.78, 0.28, 0.90)
        case .minimalDark: return (0.40, 0.42, 0.46, 0.60)
        case .electricBlue: return (0.40, 0.75, 1.00, 0.80)
        case .breakingYellow: return (0.10, 0.10, 0.10, 0.90)
        case .laU: return (0.86, 0.06, 0.15, 0.98)
        case .sendero: return (0.86, 0.10, 0.16, 0.98)
        }
    }

    public var tickerBackgroundColor: (r: Double, g: Double, b: Double, a: Double) {
        switch self {
        case .goldenAcoustic: return (0.08, 0.08, 0.09, 0.98)
        case .neonGamer: return (0.07, 0.06, 0.12, 0.98)
        case .minimalDark: return (0.10, 0.10, 0.12, 0.98)
        case .sendero: return (0.02, 0.08, 0.26, 0.98)
        default: return (0.93, 0.94, 0.95, 0.98)
        }
    }

    public var tickerTextColor: (r: Double, g: Double, b: Double) {
        switch self {
        case .goldenAcoustic, .neonGamer, .minimalDark, .sendero:
            return (0.92, 0.93, 0.95)
        case .laU:
            return (0.03, 0.12, 0.34)
        default:
            return (0.10, 0.11, 0.13)
        }
    }

    public var tickerBrandColor: (r: Double, g: Double, b: Double) {
        switch self {
        case .goldenAcoustic: return (0.96, 0.78, 0.28)
        case .neonGamer: return (0.20, 0.92, 0.92)
        case .minimalDark: return (0.95, 0.95, 0.95)
        case .breakingYellow: return (0.84, 0.12, 0.12)
        case .laU: return (0.80, 0.05, 0.13)
        case .sendero: return (1.0, 0.36, 0.40)
        default: return (0.06, 0.06, 0.08)
        }
    }
}

/// Lugar del logo en el cuadro. `x` e `y` son el borde superior izquierdo, de 0 a 1. `y` 0 es arriba.
public struct LogoPlacement: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var height: Double

    public static let corner = LogoPlacement(x: 24.0 / 1920.0, y: 22.0 / 1080.0, height: 188.0 / 1080.0)

    public init(x: Double, y: Double, height: Double) {
        self.x = x
        self.y = y
        self.height = height
    }

    public func clamped(pixelAspect: CGFloat, frameAspect: CGFloat) -> LogoPlacement {
        var copy = self
        let frame = frameAspect > 0.05 ? frameAspect : (16.0 / 9.0)
        let pixel = pixelAspect > 0.05 ? pixelAspect : (584.0 / 640.0)
        copy.height = min(0.62, max(0.06, copy.height))
        let widthFrac = Double(CGFloat(copy.height) * pixel / frame)
        copy.x = min(max(0, 1 - widthFrac), max(0, copy.x))
        copy.y = min(max(0, 1 - copy.height), max(0, copy.y))
        return copy
    }

    /// Rectángulo en una vista con origen arriba a la izquierda.
    public func viewRect(in view: CGSize, pixelAspect: CGFloat) -> CGRect {
        let h = CGFloat(height) * view.height
        let w = h * max(pixelAspect, 0.05)
        return CGRect(x: CGFloat(x) * view.width, y: CGFloat(y) * view.height, width: w, height: h)
    }
}

public struct ConexCameraConfig: Codable, Equatable, Sendable {
    public var preset: CameraLookPreset
    public var denoise: Float
    public var blackCrush: Float
    public var contrast: Float
    public var exposure: Float
    public var sharpness: Float
    public var warmth: Float
    public var saturation: Float
    public var vignette: Float
    public var glareReduction: Float
    public var showTurnoOverlay: Bool
    public var bannerStyle: TVBannerStyle
    public var bannerShowArrows: Bool
    public var bannerShowLiveBadge: Bool
    public var showHashtag: Bool
    public var turnoHashtag: String
    public var turnoBrand: String
    public var turnoHeadline: String
    public var turnoTicker: String
    public var turnoShowClock: Bool
    /// Pantalla de pausa: tapa la cámara y deja la huincha. No se lee al abrir: la app nunca parte en pausa.
    public var pauseSlate: Bool = false
    public var pauseTitle: String = "VOLVEMOS EN UN MOMENTO"
    public var pauseSubtitle: String = "No te vayas: el chat sigue abierto"
    /// Comentario del chat que sale grande en pantalla. No se lee al abrir: la app nunca parte con uno puesto.
    public var featuredComment: ChatOverlayLine? = nil
    /// Ojo de la cámara en la escena: tapa solo el recuadro donde sales tú. Los gráficos siguen encima.
    public var cameraHidden: Bool = false
    /// Ojo del fondo en la escena: sin la imagen o el video de fondo.
    public var backdropHidden: Bool = false
    /// Títulos que van rotando en el cintillo junto al principal, como en Turno.
    public var headlineRotation: [String] = []
    /// Segundos que queda cada título antes de rotar. 0 = no rota.
    public var headlineSeconds: Int = 8
    /// Nombre del programa en neón a la izquierda de "Yo al centro". Una línea por renglón.
    public var stageTitle: String = "EL SENDERO\nDEL\nCHUNCHO"
    /// Encabezados superiores de "Mesa Radio" (sobre la cámara izquierda y la derecha).
    public var radioLeftTitle: String = "SENDERO"
    public var radioRightTitle: String = "RADIO"
    /// Ventanas de cámara activas en Mesa Radio dinámica (1 a 4).
    public var radioCameraCount: Int = 3
    /// Mostrar el teléfono (chat o pantalla) en Mesa Radio dinámica.
    public var radioShowPhone: Bool = true
    /// En el diseño Navegando: true = contenido a la izquierda y tú a la derecha; false = tú a la izquierda.
    public var mediaBesideHostRight: Bool = true
    /// Gente viendo ahora, para la pestaña de YouTube de "Yo al centro". No se lee al abrir: llega de YouTube.
    public var liveViewers: Int? = nil
    /// Hora del directo programado en "Preparar directo": la portada cuenta hacia atrás. No se lee al abrir.
    public var introCountdownTo: Date? = nil
    public var sceneLayout: SceneLayoutKind
    public var transitionKind: SceneTransitionKind
    public var transitionDurationMs: Int
    public var transitionTriggerID: Int
    public var hostName: String
    public var guest1Name: String
    public var guest2Name: String
    public var guest3Name: String
    public var introTitle: String
    public var introSubtitle: String
    public var chatStyle: YouTubeChatStyle
    public var showNowPlaying: Bool
    public var nowPlayingTitle: String
    public var nowPlayingArtist: String
    public var logoVisible: Bool
    public var logoPath: String
    /// Lugar guardado por diseño de escena. La clave es `SceneLayoutKind.rawValue`.
    public var logoPlacements: [String: LogoPlacement]
    /// Diseños donde el logo está apagado. La clave es `SceneLayoutKind.rawValue`.
    public var logoHiddenLayouts: [String]
    /// Lugar del hashtag por diseño. `height` es el tamaño de la letra respecto al alto.
    public var hashtagPlacements: [String: LogoPlacement]
    /// Lugar de la pastilla EN VIVO por diseño. `height` es el alto de la pastilla respecto al cuadro.
    public var liveBadgePlacements: [String: LogoPlacement]
    /// Fuentes de imagen y video activas en la escena actual.
    public var mediaSources: [SceneMediaSource] = []
    /// Orden OBS de las capas visuales en la escena actual (arriba = primer plano, abajo = fondo).
    public var sourceOrder: [SceneLayerID] = []

    /// Orden normalizado listo para la UI y el compositor.
    public var effectiveSourceOrder: [SceneLayerID] {
        SceneSourceStack.normalized(order: sourceOrder, mediaSources: mediaSources)
    }

    public init(
        preset: CameraLookPreset = .studioPro,
        denoise: Float = 0.70,
        blackCrush: Float = 0.42,
        contrast: Float = 1.24,
        exposure: Float = 0.18,
        sharpness: Float = 0.55,
        warmth: Float = 0.14,
        saturation: Float = 1.10,
        vignette: Float = 0.28,
        glareReduction: Float = 0,
        showTurnoOverlay: Bool = false,
        bannerStyle: TVBannerStyle = .redNews,
        bannerShowArrows: Bool = true,
        bannerShowLiveBadge: Bool = true,
        showHashtag: Bool = true,
        turnoHashtag: String = "#CONEX\nEN VIVO",
        turnoBrand: String = "CONEX",
        turnoHeadline: String = "EN VIVO · SESIÓN DE COVERS & ESTUDIO",
        turnoTicker: String = "Las opiniones vertidas en este programa son de exclusiva responsabilidad de quienes las emiten.",
        turnoShowClock: Bool = true,
        sceneLayout: SceneLayoutKind = .soloHost,
        transitionKind: SceneTransitionKind = .fade,
        transitionDurationMs: Int = 320,
        transitionTriggerID: Int = 0,
        hostName: String = "Tú (Anfitrión)",
        guest1Name: String = "Invitado 1",
        guest2Name: String = "Invitado 2",
        guest3Name: String = "Invitado 3",
        introTitle: String = "COMENZAMOS EN BREVE",
        introSubtitle: String = "Prepara tus audífonos · Estamos saliendo en vivo",
        chatStyle: YouTubeChatStyle = YouTubeChatStyle(),
        showNowPlaying: Bool = false,
        nowPlayingTitle: String = "",
        nowPlayingArtist: String = "",
        logoVisible: Bool = true,
        logoPath: String = "",
        logoPlacements: [String: LogoPlacement] = [:],
        logoHiddenLayouts: [String] = [],
        hashtagPlacements: [String: LogoPlacement] = [:],
        liveBadgePlacements: [String: LogoPlacement] = [:]
    ) {
        self.preset = preset
        self.denoise = denoise
        self.blackCrush = blackCrush
        self.contrast = contrast
        self.exposure = exposure
        self.sharpness = sharpness
        self.warmth = warmth
        self.saturation = saturation
        self.vignette = vignette
        self.glareReduction = glareReduction
        self.showTurnoOverlay = showTurnoOverlay
        self.bannerStyle = bannerStyle
        self.bannerShowArrows = bannerShowArrows
        self.bannerShowLiveBadge = bannerShowLiveBadge
        self.showHashtag = showHashtag
        self.turnoHashtag = turnoHashtag
        self.turnoBrand = turnoBrand
        self.turnoHeadline = turnoHeadline
        self.turnoTicker = turnoTicker
        self.turnoShowClock = turnoShowClock
        self.sceneLayout = sceneLayout
        self.transitionKind = transitionKind
        self.transitionDurationMs = transitionDurationMs
        self.transitionTriggerID = transitionTriggerID
        self.hostName = hostName
        self.guest1Name = guest1Name
        self.guest2Name = guest2Name
        self.guest3Name = guest3Name
        self.introTitle = introTitle
        self.introSubtitle = introSubtitle
        self.chatStyle = chatStyle
        self.showNowPlaying = showNowPlaying
        self.nowPlayingTitle = nowPlayingTitle
        self.nowPlayingArtist = nowPlayingArtist
        self.logoVisible = logoVisible
        self.logoPath = logoPath
        self.logoPlacements = logoPlacements
        self.logoHiddenLayouts = logoHiddenLayouts
        self.hashtagPlacements = hashtagPlacements
        self.liveBadgePlacements = liveBadgePlacements
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = ConexCameraConfig()
        preset = try c.decodeIfPresent(CameraLookPreset.self, forKey: .preset) ?? base.preset
        denoise = try c.decodeIfPresent(Float.self, forKey: .denoise) ?? base.denoise
        blackCrush = try c.decodeIfPresent(Float.self, forKey: .blackCrush) ?? base.blackCrush
        contrast = try c.decodeIfPresent(Float.self, forKey: .contrast) ?? base.contrast
        exposure = try c.decodeIfPresent(Float.self, forKey: .exposure) ?? base.exposure
        sharpness = try c.decodeIfPresent(Float.self, forKey: .sharpness) ?? base.sharpness
        warmth = try c.decodeIfPresent(Float.self, forKey: .warmth) ?? base.warmth
        saturation = try c.decodeIfPresent(Float.self, forKey: .saturation) ?? base.saturation
        vignette = try c.decodeIfPresent(Float.self, forKey: .vignette) ?? base.vignette
        glareReduction = 0
        showTurnoOverlay = try c.decodeIfPresent(Bool.self, forKey: .showTurnoOverlay) ?? base.showTurnoOverlay
        bannerStyle = try c.decodeIfPresent(TVBannerStyle.self, forKey: .bannerStyle) ?? base.bannerStyle
        bannerShowArrows = try c.decodeIfPresent(Bool.self, forKey: .bannerShowArrows) ?? base.bannerShowArrows
        bannerShowLiveBadge = try c.decodeIfPresent(Bool.self, forKey: .bannerShowLiveBadge) ?? base.bannerShowLiveBadge
        showHashtag = try c.decodeIfPresent(Bool.self, forKey: .showHashtag) ?? base.showHashtag
        turnoHashtag = try c.decodeIfPresent(String.self, forKey: .turnoHashtag) ?? base.turnoHashtag
        let decodedBrand = try c.decodeIfPresent(String.self, forKey: .turnoBrand) ?? base.turnoBrand
        turnoBrand = (decodedBrand.lowercased() == "turno") ? "CONEX" : decodedBrand
        turnoHeadline = try c.decodeIfPresent(String.self, forKey: .turnoHeadline) ?? base.turnoHeadline
        turnoTicker = try c.decodeIfPresent(String.self, forKey: .turnoTicker) ?? base.turnoTicker
        turnoShowClock = try c.decodeIfPresent(Bool.self, forKey: .turnoShowClock) ?? base.turnoShowClock
        pauseTitle = try c.decodeIfPresent(String.self, forKey: .pauseTitle) ?? base.pauseTitle
        pauseSubtitle = try c.decodeIfPresent(String.self, forKey: .pauseSubtitle) ?? base.pauseSubtitle
        cameraHidden = try c.decodeIfPresent(Bool.self, forKey: .cameraHidden) ?? false
        backdropHidden = try c.decodeIfPresent(Bool.self, forKey: .backdropHidden) ?? false
        stageTitle = try c.decodeIfPresent(String.self, forKey: .stageTitle) ?? base.stageTitle
        radioLeftTitle = try c.decodeIfPresent(String.self, forKey: .radioLeftTitle) ?? base.radioLeftTitle
        radioRightTitle = try c.decodeIfPresent(String.self, forKey: .radioRightTitle) ?? base.radioRightTitle
        radioCameraCount = max(1, min(4, try c.decodeIfPresent(Int.self, forKey: .radioCameraCount) ?? base.radioCameraCount))
        radioShowPhone = try c.decodeIfPresent(Bool.self, forKey: .radioShowPhone) ?? base.radioShowPhone
        mediaBesideHostRight = try c.decodeIfPresent(Bool.self, forKey: .mediaBesideHostRight) ?? base.mediaBesideHostRight
        headlineRotation = try c.decodeIfPresent([String].self, forKey: .headlineRotation) ?? base.headlineRotation
        headlineSeconds = max(0, try c.decodeIfPresent(Int.self, forKey: .headlineSeconds) ?? base.headlineSeconds)
        sceneLayout = try c.decodeIfPresent(SceneLayoutKind.self, forKey: .sceneLayout) ?? base.sceneLayout
        transitionKind = try c.decodeIfPresent(SceneTransitionKind.self, forKey: .transitionKind) ?? base.transitionKind
        transitionDurationMs = try c.decodeIfPresent(Int.self, forKey: .transitionDurationMs) ?? base.transitionDurationMs
        transitionTriggerID = 0
        hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? base.hostName
        guest1Name = try c.decodeIfPresent(String.self, forKey: .guest1Name) ?? base.guest1Name
        guest2Name = try c.decodeIfPresent(String.self, forKey: .guest2Name) ?? base.guest2Name
        guest3Name = try c.decodeIfPresent(String.self, forKey: .guest3Name) ?? base.guest3Name
        introTitle = try c.decodeIfPresent(String.self, forKey: .introTitle) ?? base.introTitle
        introSubtitle = try c.decodeIfPresent(String.self, forKey: .introSubtitle) ?? base.introSubtitle
        chatStyle = try c.decodeIfPresent(YouTubeChatStyle.self, forKey: .chatStyle) ?? base.chatStyle
        showNowPlaying = try c.decodeIfPresent(Bool.self, forKey: .showNowPlaying) ?? base.showNowPlaying
        nowPlayingTitle = try c.decodeIfPresent(String.self, forKey: .nowPlayingTitle) ?? base.nowPlayingTitle
        nowPlayingArtist = try c.decodeIfPresent(String.self, forKey: .nowPlayingArtist) ?? base.nowPlayingArtist
        logoVisible = try c.decodeIfPresent(Bool.self, forKey: .logoVisible) ?? base.logoVisible
        logoPath = try c.decodeIfPresent(String.self, forKey: .logoPath) ?? base.logoPath
        logoPlacements = try c.decodeIfPresent([String: LogoPlacement].self, forKey: .logoPlacements) ?? base.logoPlacements
        logoHiddenLayouts = try c.decodeIfPresent([String].self, forKey: .logoHiddenLayouts) ?? base.logoHiddenLayouts
        hashtagPlacements = try c.decodeIfPresent([String: LogoPlacement].self, forKey: .hashtagPlacements) ?? base.hashtagPlacements
        liveBadgePlacements = try c.decodeIfPresent([String: LogoPlacement].self, forKey: .liveBadgePlacements) ?? base.liveBadgePlacements
        mediaSources = try c.decodeIfPresent([SceneMediaSource].self, forKey: .mediaSources) ?? []
        sourceOrder = try c.decodeIfPresent([SceneLayerID].self, forKey: .sourceOrder) ?? []
    }

    public mutating func applyPreset(_ look: CameraLookPreset) {
        preset = look
        switch look {
        case .studioPro:
            denoise = 0.70
            blackCrush = 0.42
            contrast = 1.24
            exposure = 0.18
            sharpness = 0.55
            warmth = 0.14
            saturation = 1.10
            vignette = 0.28
            glareReduction = 0
        case .warmCinema:
            denoise = 0.65
            blackCrush = 0.36
            contrast = 1.18
            exposure = 0.22
            sharpness = 0.45
            warmth = 0.34
            saturation = 1.16
            vignette = 0.35
            glareReduction = 0
        case .moodyPodcast:
            denoise = 0.80
            blackCrush = 0.58
            contrast = 1.34
            exposure = 0.10
            sharpness = 0.60
            warmth = 0.18
            saturation = 1.05
            vignette = 0.48
            glareReduction = 0
        case .bwAcoustic:
            denoise = 0.75
            blackCrush = 0.50
            contrast = 1.38
            exposure = 0.16
            sharpness = 0.65
            warmth = 0.0
            saturation = 0.0
            vignette = 0.42
            glareReduction = 0
        case .raw:
            denoise = 0.0
            blackCrush = 0.0
            contrast = 1.0
            exposure = 0.0
            sharpness = 0.0
            warmth = 0.0
            saturation = 1.0
            vignette = 0.0
            glareReduction = 0.0
        }
    }
}

public struct StreamConfig {
    public var program: Program
    public var preset: StreamPreset
    public var systemAudio: Bool
    public var cameraMic: Bool
    public var macMic: Bool
    public var showsCursor: Bool
    public var record: Bool
    public var destinations: [StreamDestination]
    public var excludeWindowID: UInt32?
    public var audioConfig: ConexStudioAudioConfig
    public var cameraConfig: ConexCameraConfig

    public init(
        program: Program,
        preset: StreamPreset,
        systemAudio: Bool,
        cameraMic: Bool,
        macMic: Bool,
        showsCursor: Bool,
        record: Bool,
        destinations: [StreamDestination],
        excludeWindowID: UInt32?,
        audioConfig: ConexStudioAudioConfig = ConexStudioAudioConfig(),
        cameraConfig: ConexCameraConfig = ConexCameraConfig()
    ) {
        self.program = program
        self.preset = preset
        self.systemAudio = systemAudio
        self.cameraMic = cameraMic
        self.macMic = macMic
        self.showsCursor = showsCursor
        self.record = record
        self.destinations = destinations
        self.excludeWindowID = excludeWindowID
        self.audioConfig = audioConfig
        self.cameraConfig = cameraConfig
    }
}

public struct EngineStats: Equatable {
    public var hardwareEncoder = false
    public var capturePath = "en espera"
    public var captureFPS = 0.0
    public var encodeFPS = 0.0
    public var dropped = 0
    public var cpuPercent = 0.0
    public var memoryMB = 0.0
    public var bitrateKbps = 0.0
    public var thermal = "normal"
    public var destinations: [String] = []
    public var running = false
    /// Hay números reales (del motor al aire o de la vista previa).
    public var measured = false

    public init() {}

    /// Cómo está de caliente el Mac, según macOS.
    public static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "normal"
        case .fair: return "templado"
        case .serious: return "caliente"
        case .critical: return "crítico"
        @unknown default: return "normal"
        }
    }
}

/// Mide CPU, memoria y cuadros de la vista previa cuando no estás al aire.
/// El motor solo mide mientras transmite o graba; sin esto la barra de abajo decía "CPU 0.0 %" con la cámara funcionando.
public final class IdleStatsSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    private var previous = ProcessSample.now()
    private var at = CFAbsoluteTimeGetCurrent()

    public init() {}

    /// Se llama con cada cuadro de la vista previa (desde la cola de captura).
    public func noteFrame() {
        lock.lock()
        frames += 1
        lock.unlock()
    }

    /// Una vez por segundo, desde el hilo principal.
    public func sample() -> EngineStats {
        let now = ProcessSample.now()
        let time = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let count = frames
        frames = 0
        lock.unlock()
        let wall = max(0.001, time - at)
        var stats = EngineStats()
        stats.capturePath = "vista previa"
        stats.cpuPercent = now.cpuPercent(since: previous, wall: wall)
        stats.memoryMB = now.memoryMB
        stats.captureFPS = Double(count) / wall
        stats.thermal = EngineStats.thermalLabel(ProcessInfo.processInfo.thermalState)
        stats.measured = true
        previous = now
        at = time
        return stats
    }
}

public enum FrescoError: Error, CustomStringConvertible, LocalizedError {
    case hardwareUnavailable
    case noSource
    case badDestination(String)
    case capture(String)
    case encoder(OSStatus)

    public var description: String {
        switch self {
        case .hardwareUnavailable:
            return "Este Mac no ofreció el encoder de hardware. Fresco no pasa a software: eso es lo que calienta un M1."
        case .noSource:
            return "No hay una fuente para el directo."
        case .badDestination(let name):
            if name.contains(":") { return name }
            return "Revisa el servidor o la clave de \(name)."
        case .capture(let reason):
            return reason
        case .encoder(let status):
            return "El encoder de hardware rechazó la sesión (\(status)). No hay reemplazo por software."
        }
    }

    public var errorDescription: String? { description }
}

struct ProcessSample {
    var cpuNanos: UInt64
    var memoryMB: Double

    static func now() -> ProcessSample {
        var info = rusage_info_v4()
        let rc: Int32 = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rebound)
            }
        }
        if rc != 0 {
            return ProcessSample(cpuNanos: 0, memoryMB: 0)
        }
        let nanos = info.ri_user_time &+ info.ri_system_time
        let mb = Double(info.ri_phys_footprint) / 1_048_576
        return ProcessSample(cpuNanos: nanos, memoryMB: mb)
    }

    func cpuPercent(since previous: ProcessSample, wall: Double) -> Double {
        guard wall > 0, cpuNanos >= previous.cpuNanos else { return 0 }
        let delta = Double(cpuNanos - previous.cpuNanos) / 1_000_000_000
        return delta / wall * 100
    }
}

func machineChip() -> String {
    var size = 0
    sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
    guard size > 1 else { return "desconocido" }
    var buffer = [CChar](repeating: 0, count: size)
    sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
    return String(cString: buffer)
}

func machineRAMGB() -> Int {
    var bytes: UInt64 = 0
    var size = MemoryLayout<UInt64>.size
    sysctlbyname("hw.memsize", &bytes, &size, nil, 0)
    return Int((Double(bytes) / 1_073_741_824).rounded())
}
