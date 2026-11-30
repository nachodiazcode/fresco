import AppKit
import CoreVideo
import Darwin
import Foundation
import FrescoCore

var failures = 0

// FrescoCheck --voz <in.f32> <out.f32>: procesa PCM stereo Float32 48 kHz por la cadena vocal + AutoMaster para pruebas reales.
if let flag = CommandLine.arguments.firstIndex(of: "--voz"), CommandLine.arguments.count > flag + 2 {
    let inURL = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    let outURL = URL(fileURLWithPath: CommandLine.arguments[flag + 2])
    let raw = try Data(contentsOf: inURL)
    var floats = [Float](repeating: 0, count: raw.count / 4)
    _ = floats.withUnsafeMutableBytes { raw.copyBytes(to: $0) }
    let chain = BroadcastVoiceChain(sampleRate: 48_000)
    let master = YouTubeAutoMaster()
    let block = 2048 // 1024 stereo frames
    var offset = 0
    while offset < floats.count {
        let end = min(offset + block, floats.count)
        var slice = Array(floats[offset..<end])
        chain.processStereoInterleaved(&slice)
        master.process(&slice)
        floats.replaceSubrange(offset..<end, with: slice)
        offset = end
    }
    let outData = floats.withUnsafeBytes { Data($0) }
    try outData.write(to: outURL)
    print("ok \(floats.count / 2) cuadros")
    Darwin.exit(0)
}

// FrescoCheck --rtmp <servidor> <clave> [segundos]: prueba de punta a punta contra un servidor RTMP.
if CommandLine.arguments.contains("--grabacion") {
    print(RecordCheck.run())
    Darwin.exit(0)
}

// FrescoCheck --graficos <carpeta>: guarda fotos del comentario destacado en distintos diseños.
if let flag = CommandLine.arguments.firstIndex(of: "--graficos"), CommandLine.arguments.count > flag + 1 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var base = ConexCameraConfig()
    base.showTurnoOverlay = true
    base.turnoHeadline = "EL SENDERO DEL CHUNCHO"
    base.turnoTicker = "Saludos a todos los que nos ven"
    base.chatStyle.showOnProgram = true
    let chat = (0..<4).map { ChatOverlayLine(id: "c\($0)", author: "Hincha \($0)", text: "vamos la U \($0)", role: .viewer) }
    let shots: [(String, SceneLayoutKind, ChatOverlayLine)] = [
        ("1-solo-miembro", .soloHost, ChatOverlayLine(id: "a", author: "Ana Pérez", text: "¡Saludos desde Temuco! Qué buen directo, aguante el Chuncho", role: .member)),
        ("2-super-largo", .soloHost, ChatOverlayLine(id: "b", author: "Don Leo", text: String(repeating: "Este es un comentario bien largo para ver cómo se corta. ", count: 5), role: .superChat, superAmount: "$5.000")),
        ("3-invitado-abajo", .pipHost, ChatOverlayLine(id: "c", author: "Moderador", text: "Recuerden suscribirse", role: .moderator)),
        ("4-chat-en-escena", .chatStage, ChatOverlayLine(id: "d", author: "Pepe", text: "hola desde Santiago", role: .viewer)),
    ]
    for (name, layout, line) in shots {
        var config = base
        config.sceneLayout = layout
        config.featuredComment = line
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: chat) {
            try? data.write(to: file)
            print(file.path)
        } else {
            print("no se pudo dibujar \(name)")
        }
    }
    // Cintillo estilo Turno con los dos colores que más se usan.
    for (name, style) in [("9-cintillo-rojo", TVBannerStyle.redNews), ("10-cintillo-la-u", TVBannerStyle.laU)] {
        var config = base
        config.sceneLayout = .soloHost
        config.bannerStyle = style
        config.turnoHeadline = "Estamos haciendo el Sendero del Chuncho"
        config.turnoTicker = "¿Debe seguir Gago para el 2027? Comenta en el chat"
        config.turnoHashtag = "#SENDERO\nDEL CHUNCHO"
        config.hashtagPlacements[SceneLayoutKind.soloHost.rawValue] = LogoPlacement(x: 0.04, y: 0.05, height: 54.0 / 1080.0)
        config.chatStyle.showOnProgram = false
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: []) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    // Cintillo "Sendero inclinado": quieto y a la mitad de un cambio de título.
    var slanted = base
    slanted.sceneLayout = .soloHost
    slanted.bannerStyle = .sendero
    slanted.chatStyle.showOnProgram = false
    slanted.turnoHeadline = "¿Debe seguir Gago para el 2027?"
    slanted.turnoTicker = "Comenta en el chat · Hazte miembro del canal"
    slanted.turnoHashtag = "#SENDERODELCHUNCHO"
    slanted.hashtagPlacements[SceneLayoutKind.soloHost.rawValue] = LogoPlacement(x: 0.80, y: 0.05, height: 40.0 / 1080.0)
    slanted.headlineRotation = ["¡Hazte miembro en YouTube!"]
    for (name, time) in [("16-inclinado", 8.0 * 1001 + 4), ("17-inclinado-rota", 8.0 * 1001 + 0.4)] {
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: slanted, chat: [], at: time) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    // Todas las escenas con recuadros, con el estilo nuevo.
    let layouts: [(String, SceneLayoutKind)] = [
        ("20-dos", .twoUp), ("21-grilla", .multiGrid), ("22-entrevista", .interview),
        ("23-trio", .trio), ("24-protagonista", .pipHost), ("25-gamer", .gamer),
    ]
    for (name, layout) in layouts {
        var config = base
        config.sceneLayout = layout
        config.chatStyle.showOnProgram = false
        config.hashtagPlacements = [:]
        config.turnoHeadline = "Volvió el Sendero con todo"
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: []) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    // Portada con cuenta regresiva, y "Yo al centro" con el chat vacío.
    for (name, banner) in [("26-intro-cuenta", true), ("27-intro-cuenta-sin-cintillo", false)] {
        var config = base
        config.sceneLayout = .intro
        config.showTurnoOverlay = banner
        config.chatStyle.showOnProgram = false
        config.turnoHeadline = "Comenzamos en breve · En vivo"
        config.hashtagPlacements = [:]
        config.introCountdownTo = Date().addingTimeInterval(4 * 60 + 32)
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: []) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    var emptyStage = base
    emptyStage.sceneLayout = .chatStage
    emptyStage.chatStyle.showOnProgram = true
    emptyStage.hashtagPlacements = [:]
    if let data = OverlaySnapshot.png(config: emptyStage, chat: []) {
        let file = folder.appendingPathComponent("28-estadio-chat-vacio.png")
        try? data.write(to: file)
        print(file.path)
    }
    // Portada nueva, con y sin cintillo.
    for (name, banner) in [("18-intro", true), ("19-intro-sin-cintillo", false)] {
        var config = base
        config.sceneLayout = .intro
        config.showTurnoOverlay = banner
        config.chatStyle.showOnProgram = false
        config.turnoHeadline = "Comenzamos en breve · En vivo"
        config.hashtagPlacements = [:]
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: []) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    // "Yo al centro" estilo Balong, con y sin cintillo.
    for (name, banner) in [("14-balong", true), ("15-balong-sin-cintillo", false)] {
        var config = base
        config.sceneLayout = .chatStage
        config.showTurnoOverlay = banner
        config.chatStyle.showOnProgram = true
        config.chatStyle.youtubeOnly = true
        config.liveViewers = 1234
        config.hashtagPlacements = [:]
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: DemoChat.lines) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    // "Mesa Radio" estilo Balong Radio: sin cintillo (puro), con chat en el teléfono, y con cintillo.
    for (name, banner, showChat) in [
        ("29-mesa-radio-puro", false, false),
        ("30-mesa-radio-chat", false, true),
        ("31-mesa-radio-cintillo", true, true),
    ] {
        var config = base
        config.sceneLayout = .radioPanel
        config.showTurnoOverlay = banner
        config.chatStyle.showOnProgram = showChat
        config.hostName = "Nacho"
        config.guest1Name = "Javier"
        config.guest2Name = "Manoel"
        config.liveViewers = 1669
        config.showHashtag = false
        config.bannerShowLiveBadge = false
        config.hashtagPlacements = [:]
        config.liveBadgePlacements = [:]
        config.logoPlacements = [:]
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: showChat ? DemoChat.lines : []) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    // Títulos que rotan: tres cuadros de la animación (empieza, a la mitad, casi listo).
    var rotating = base
    rotating.sceneLayout = .soloHost
    rotating.bannerStyle = .redNews
    rotating.chatStyle.showOnProgram = false
    rotating.turnoHeadline = "Estamos haciendo el Sendero del Chuncho"
    rotating.headlineRotation = ["¡Hazte miembro en YouTube!", "Síguenos en @senderodelchuncho"]
    rotating.headlineSeconds = 8
    for (name, phase) in [("11-rota-inicio", 0.12), ("12-rota-mitad", 0.40), ("13-rota-final", 0.62)] {
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: rotating, chat: [], at: 8 * 1000 + 8 + phase) {
            try? data.write(to: file)
            print(file.path)
        }
    }
    // Ojo de la cámara apagado: solo se tapa el recuadro de la cámara.
    let covers: [(String, SceneLayoutKind)] = [
        ("5-camara-tapada-solo", .soloHost),
        ("6-camara-tapada-dos", .twoUp),
        ("7-camara-tapada-protagonista", .pipHost),
        ("8-camara-tapada-gamer", .gamer),
    ]
    for (name, layout) in covers {
        var config = base
        config.sceneLayout = layout
        config.cameraHidden = true
        config.chatStyle.showOnProgram = false
        let file = folder.appendingPathComponent(name + ".png")
        if let data = OverlaySnapshot.png(config: config, chat: []) {
            try? data.write(to: file)
            print(file.path)
        } else {
            print("no se pudo dibujar \(name)")
        }
    }
    // Fuentes de imagen al lado de la cara y orden OBS real.
    let sampleImgURL = folder.appendingPathComponent("_sample_card.png")
    let sampleImg2URL = folder.appendingPathComponent("_sample_card_2.png")
    let writeCardPNG: (URL, NSColor, String) -> Void = { url, bg, title in
        let w = 640
        let h = 400
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        if let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            bg.setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            NSColor.white.withAlphaComponent(0.16).setFill()
            NSRect(x: 24, y: 24, width: w - 48, height: h - 48).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 44, weight: .heavy),
                .foregroundColor: NSColor.white,
            ]
            (title as NSString).draw(at: NSPoint(x: 48, y: h / 2 - 26), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
            }
        }
    }
    writeCardPNG(sampleImgURL, NSColor(calibratedRed: 0.14, green: 0.44, blue: 0.88, alpha: 1), "IMAGEN AL LADO")
    writeCardPNG(sampleImg2URL, NSColor(calibratedRed: 0.88, green: 0.25, blue: 0.18, alpha: 1), "CAPA AL FRENTE")
    do {
        var soloImg = base
        soloImg.sceneLayout = .soloHost
        soloImg.chatStyle.showOnProgram = false
        soloImg.hashtagPlacements = [:]
        let m1 = SceneMediaSource(
            name: "Tabla posiciones",
            kind: .image,
            path: sampleImgURL.path,
            placement: .besideRight,
            aspectRatio: 1.6,
            hasTransparency: false
        )
        soloImg.mediaSources = [m1]
        soloImg.sourceOrder = SceneSourceStack.normalized(order: [], mediaSources: soloImg.mediaSources)
        let file = folder.appendingPathComponent("32-imagen-al-lado-solo.png")
        if let data = OverlaySnapshot.png(config: soloImg, chat: []) {
            try? data.write(to: file)
            print(file.path)
        }

        var centerImg = base
        centerImg.sceneLayout = .chatStage
        centerImg.chatStyle.showOnProgram = true
        centerImg.chatStyle.youtubeOnly = true
        centerImg.liveViewers = 1234
        centerImg.hashtagPlacements = [:]
        let mCenter = SceneMediaSource(
            name: "Estadísticas",
            kind: .image,
            path: sampleImgURL.path,
            placement: .besideLeft,
            aspectRatio: 1.6,
            hasTransparency: false
        )
        centerImg.mediaSources = [mCenter]
        centerImg.sourceOrder = SceneSourceStack.normalized(order: [], mediaSources: centerImg.mediaSources)
        let file2 = folder.appendingPathComponent("33-imagen-al-lado-centro.png")
        if let data = OverlaySnapshot.png(config: centerImg, chat: DemoChat.lines) {
            try? data.write(to: file2)
            print(file2.path)
        }

        var zOrderCfg = base
        zOrderCfg.sceneLayout = .soloHost
        zOrderCfg.chatStyle.showOnProgram = false
        zOrderCfg.hashtagPlacements = [:]
        let mFront = SceneMediaSource(
            name: "Sobre cintillo",
            kind: .image,
            path: sampleImg2URL.path,
            placement: .custom,
            x: 0.56,
            y: 0.62,
            width: 0.36,
            height: 0.34,
            aspectRatio: 1.6,
            hasTransparency: false
        )
        let mBehindBanner = SceneMediaSource(
            name: "Bajo cintillo",
            kind: .image,
            path: sampleImgURL.path,
            placement: .custom,
            x: 0.08,
            y: 0.62,
            width: 0.36,
            height: 0.34,
            aspectRatio: 1.6,
            hasTransparency: false
        )
        zOrderCfg.mediaSources = [mFront, mBehindBanner]
        zOrderCfg.sourceOrder = [
            .media(mFront.id),
            .banner,
            .liveBadge,
            .hashtag,
            .logo,
            .media(mBehindBanner.id),
            .chat,
            .nowPlaying,
            .camera,
        ]
        let file3 = folder.appendingPathComponent("34-orden-obs-cintillo.png")
        if let data = OverlaySnapshot.png(config: zOrderCfg, chat: []) {
            try? data.write(to: file3)
            print(file3.path)
        }

        // Mesa Radio dinámica: 1, 2 y 4 ventanas (con y sin teléfono)
        let radioCases: [(String, Int, Bool)] = [
            ("35-mesa-radio-1-con-tel", 1, true),
            ("36-mesa-radio-1-solo", 1, false),
            ("37-mesa-radio-2-con-tel", 2, true),
            ("38-mesa-radio-4-con-tel", 4, true),
            ("39-mesa-radio-4-sin-tel", 4, false),
        ]
        for (name, count, phone) in radioCases {
            var rCfg = base
            rCfg.sceneLayout = .radioPanel
            rCfg.showTurnoOverlay = false
            rCfg.radioCameraCount = count
            rCfg.radioShowPhone = phone
            rCfg.chatStyle.showOnProgram = true
            rCfg.hostName = "Nacho"
            rCfg.guest1Name = "Javier"
            rCfg.guest2Name = "Manoel"
            rCfg.guest3Name = "Diego"
            rCfg.showHashtag = false
            rCfg.bannerShowLiveBadge = false
            rCfg.hashtagPlacements = [:]
            rCfg.liveBadgePlacements = [:]
            rCfg.logoPlacements = [:]
            let f = folder.appendingPathComponent(name + ".png")
            if let data = OverlaySnapshot.png(config: rCfg, chat: DemoChat.lines) {
                try? data.write(to: f)
                print(f.path)
            }
        }

        // Diseño Navegando: vacío, con imagen al lado y con cámara a la izquierda
        var navEmpty = base
        navEmpty.sceneLayout = .mediaBeside
        navEmpty.showTurnoOverlay = true
        navEmpty.hostName = "Nacho"
        navEmpty.chatStyle.showOnProgram = false
        navEmpty.showHashtag = false
        navEmpty.hashtagPlacements = [:]
        navEmpty.logoPlacements = [:]
        navEmpty.liveBadgePlacements = [:]
        if let data = OverlaySnapshot.png(config: navEmpty, chat: []) {
            let f = folder.appendingPathComponent("40-navegando-vacio.png")
            try? data.write(to: f)
            print(f.path)
        }

        var navImg = navEmpty
        let mNav = SceneMediaSource(name: "Noticia web", kind: .image, path: sampleImgURL.path, placement: .besideLeft, aspectRatio: 1.6, hasTransparency: false)
        navImg.mediaSources = [mNav]
        navImg.sourceOrder = SceneSourceStack.normalized(order: [], mediaSources: navImg.mediaSources)
        if let data = OverlaySnapshot.png(config: navImg, chat: []) {
            let f = folder.appendingPathComponent("41-navegando-con-imagen.png")
            try? data.write(to: f)
            print(f.path)
        }

        var navFlip = navImg
        navFlip.mediaBesideHostRight = false
        if let data = OverlaySnapshot.png(config: navFlip, chat: []) {
            let f = folder.appendingPathComponent("42-navegando-cam-izq.png")
            try? data.write(to: f)
            print(f.path)
        }
    }
    try? FileManager.default.removeItem(at: sampleImgURL)
    try? FileManager.default.removeItem(at: sampleImg2URL)
    Darwin.exit(0)
}

if let flag = CommandLine.arguments.firstIndex(of: "--rtmp"), CommandLine.arguments.count > flag + 2 {
    let args = CommandLine.arguments
    let seconds = args.count > flag + 3 ? Double(args[flag + 3]) ?? 8 : 8
    print(LoopCheck.run(server: args[flag + 1], key: args[flag + 2], seconds: seconds))
    Darwin.exit(0)
}

func expect(_ condition: Bool, _ message: String) {
    if condition { return }
    failures += 1
    fputs("falla: \(message)\n", stderr)
}

func same<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    expect(actual == expected, "\(message) · obtuvo \(actual)")
}

func amf() throws {
    let connect = AMF.encode([.string("connect")])
    same(Array(connect), [0x02, 0x00, 0x07, 0x63, 0x6F, 0x6E, 0x6E, 0x65, 0x63, 0x74], "amf connect")
    let one = AMF.encode([.number(1)])
    same(Array(one), [0x00, 0x3F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], "amf 1.0")
    same(try AMF.decode(connect).first, .string("connect"), "amf decode connect")
    same(try AMF.decode(one).first, .number(1), "amf decode 1")
}

func chunks() {
    var writer = RTMPChunkWriter()
    let bytes = writer.setChunkSize(4096)
    same(
        Array(bytes),
        [0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00],
        "set chunk size"
    )
    same(writer.chunkSize, 4096, "writer chunk")
    var reader = RTMPChunkReader()
    let messages = reader.append(bytes)
    same(messages.count, 1, "chunk messages")
    if let first = messages.first {
        same(first.type, 1, "chunk type")
    }
    same(reader.chunkSize, 4096, "reader chunk")

    writer.chunkSize = 8
    let payload = Data(repeating: 0xAB, count: 20)
    let encoded = writer.message(csid: 4, type: 9, streamID: 1, timestamp: 1000, payload: payload)
    var split = RTMPChunkReader()
    split.chunkSize = 8
    var rebuilt: [RTMPMessage] = []
    for byte in encoded {
        rebuilt.append(contentsOf: split.append(Data([byte])))
    }
    same(rebuilt.count, 1, "split count")
    if let first = rebuilt.first {
        same(first.payload, payload, "split payload")
        same(first.timestamp, 1000, "split timestamp")
        same(first.type, 9, "split type")
        same(first.streamID, 1, "split stream")
    }
}

func flv() {
    same(Array(FLVAudio.header()), [0xAF, 0x00, 0x11, 0x88], "aac header")
    let header = FLVVideo.sequenceHeader(
        sps: Data([0x67, 0x64, 0x00, 0x1F]),
        pps: Data([0x68, 0xEE, 0x3C, 0x80])
    )
    same(Array(header.prefix(10)), [0x17, 0x00, 0x00, 0x00, 0x00, 0x01, 0x64, 0x00, 0x1F, 0xFF], "avc prefix")
    let tag = FLVFile.tag(type: 9, timestamp: 1000, payload: Data([0xAA, 0xBB, 0xCC]))
    same(tag.first, 9, "flv type")
    same(Array(tag.suffix(4)), [0x00, 0x00, 0x00, 0x0E], "flv previous size")
    let start = tag.startIndex
    same(tag[tag.index(start, offsetBy: 4)], 0x00, "ts hi")
    same(tag[tag.index(start, offsetBy: 5)], 0x03, "ts mid")
    same(tag[tag.index(start, offsetBy: 6)], 0xE8, "ts lo")
}

func targets() {
    let youtube = parseTarget(server: "rtmp://a.rtmp.youtube.com/live2", streamKey: "yt-key")
    same(youtube?.host, "a.rtmp.youtube.com", "yt host")
    same(youtube?.app, "live2", "yt app")
    same(youtube?.streamKey, "yt-key", "yt key")
    same(youtube?.tls, false, "yt tls")
    same(youtube?.tcURL, "rtmp://a.rtmp.youtube.com/live2", "yt tcurl")

    let twitch = parseTarget(server: "rtmp://ingest.global-contribute.live-video.net/app", streamKey: "live_x")
    same(twitch?.app, "app", "twitch app")
    same(twitch?.streamKey, "live_x", "twitch key")

    let kick = parseTarget(server: "rtmps://fa723fc1b171.global-contribute.live-video.net:443/app", streamKey: "kick-key")
    same(kick?.tls, true, "kick tls")
    same(kick?.port, 443, "kick port")
    same(kick?.app, "app", "kick app")
    same(kick?.tcURL, "rtmps://fa723fc1b171.global-contribute.live-video.net/app", "kick tcurl")

    let bare = parseTarget(server: "rtmps://fa723fc1b171.global-contribute.live-video.net", streamKey: "kick-key")
    same(bare?.app, "app", "kick bare app")
    same(bare?.tls, true, "kick bare tls")

    let embedded = parseTarget(server: "rtmp://live.twitch.tv/app/live_secret", streamKey: "  ")
    same(embedded?.app, "app", "embedded app")
    same(embedded?.streamKey, "live_secret", "embedded key")

    expect(parseTarget(server: "rtmp://live.twitch.tv/app", streamKey: "") == nil, "empty key")
    expect(parseTarget(server: "http://example.com/app", streamKey: "key") == nil, "http scheme")
    expect(parseTarget(server: "", streamKey: "key") == nil, "empty server")
}

func formats() {
    let video = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let full = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    func option(_ width: Int, _ height: Int, _ max: Double, _ pixel: OSType) -> CameraFormatOption {
        CameraFormatOption(width: width, height: height, maxFPS: max, minFPS: 1, pixel: pixel)
    }
    let fourK60 = option(3840, 2160, 60, video)
    let full60 = option(1920, 1080, 60, video)
    let full30 = option(1920, 1080, 30, video)
    let hd60 = option(1280, 720, 60, video)
    let fullRange = option(1920, 1080, 60, full)
    same(FormatPicker.choose([fourK60, full60, full30], width: 1920, height: 1080, fps: 60), full60, "1080p60 beats 4k")
    same(FormatPicker.choose([fourK60, hd60], width: 1920, height: 1080, fps: 60), hd60, "720p60 beats 4k")
    same(FormatPicker.choose([full30, hd60], width: 1920, height: 1080, fps: 60), hd60, "60 beats 30")
    same(FormatPicker.choose([fullRange, full60], width: 1920, height: 1080, fps: 60), full60, "420v beats 420f")
    same(FormatPicker.choose([full60, hd60], width: 1280, height: 720, fps: 60), hd60, "720 preset")
}

func bus() {
    let media = MediaBus()
    media.publish(MediaTag(kind: .script, timestamp: 0, payload: Data([1]), keyframe: false))
    media.publish(MediaTag(kind: .audioHeader, timestamp: 0, payload: Data([2]), keyframe: false))
    let total = MediaBus.maxQueued + 40
    for index in 0..<total {
        media.publish(MediaTag(kind: .video, timestamp: UInt32(index), payload: Data([UInt8(index & 0xFF)]), keyframe: index % 60 == 0))
    }
    let fresh = media.wait(after: 0, timeout: 0.2)
    expect(!fresh.gap, "cursor 0 no es hueco")
    expect(MediaBus.maxQueued >= 400, "cola RTMP con colchón suficiente (\(MediaBus.maxQueued))")
    expect(fresh.tags.count <= MediaBus.maxQueued, "cola acotada a \(fresh.tags.count)")
    expect((fresh.tags.first?.0 ?? 0) > 1, "se descartó el principio")
    expect(fresh.tags.first?.1.keyframe == true, "al recortar queda alineado en un keyframe")
    let gapped = media.wait(after: 1, timeout: 0.2)
    expect(gapped.gap, "cursor viejo detecta hueco")
    same(media.headers().script?.payload, Data([1]), "script header")
    same(media.headers().audio?.payload, Data([2]), "audio header")
}

func desk() throws {
    same(SceneLayoutKind.soloHost.shaderIndex, 0, "solo yo")
    same(SceneLayoutKind.screenOnly.shaderIndex, 0, "solo pantalla")
    same(SceneLayoutKind.intro.shaderIndex, 1, "intro")
    same(SceneLayoutKind.twoUp.shaderIndex, 2, "dos")
    same(SceneLayoutKind.multiGrid.shaderIndex, 3, "grid")
    same(SceneLayoutKind.gamer.shaderIndex, 4, "gamer")
    same(SceneLayoutKind.pipHost.shaderIndex, 5, "pip")
    same(SceneLayoutKind.interview.shaderIndex, 6, "entrevista")
    same(SceneLayoutKind.trio.shaderIndex, 7, "trio")
    same(SceneLayoutKind.letterbox.shaderIndex, 8, "cine")
    same(SceneLayoutKind.sideStage.shaderIndex, 9, "escenario")
    same(SceneLayoutKind.chatStage.shaderIndex, 10, "centro")
    same(SceneLayoutKind.radioPanel.shaderIndex, 11, "mesa radio")
    expect(SceneLayoutKind.chatStage.guestSlots == 0, "centro sin invitados")
    same(SceneLayoutKind.radioPanel.guestSlots, 3, "mesa radio con tres asientos")
    expect(StudioSceneItem.defaultScenes().contains(where: { $0.layout == .chatStage }), "escena centro")
    expect(StudioSceneItem.defaultScenes().contains(where: { $0.layout == .radioPanel }), "escena mesa radio")
    same(TwitchIRC.login("https://www.twitch.tv/ElSenderoDelChuncho"), "elsenderodelchuncho", "login twitch")
    same(TwitchIRC.login("@elsenderodelchuncho"), "elsenderodelchuncho", "login con arroba")
    expect(TwitchIRC.privmsg("PING :tmi.twitch.tv") == nil, "ping no es chat")
    let sample = "@badge-info=;badges=broadcaster/1;display-name=Nacho;id=abc-1 :nacho!nacho@nacho.tmi.twitch.tv PRIVMSG #elsenderodelchuncho :vamos la U"
    let parsed = TwitchIRC.privmsg(sample)
    expect(parsed?.author == "Nacho", "autor twitch")
    expect(parsed?.text == "vamos la U", "texto twitch")
    expect(parsed?.role == .owner, "dueno twitch")
    expect(parsed?.channel == "elsenderodelchuncho", "canal twitch")
    same(SceneLayoutKind.twoUp.guestSlots, 1, "un invitado")
    same(SceneLayoutKind.trio.guestSlots, 2, "dos invitados")
    same(SceneLayoutKind.multiGrid.guestSlots, 3, "tres invitados")
    expect(SceneLayoutKind.gamer.guestIsScreen, "gamer es pantalla")
    expect(SceneLayoutKind.soloHost.guestSlots == 0, "solo yo sin asientos")

    var style = YouTubeChatStyle()
    style.hideCommands = true
    let command = ChatOverlayLine(id: "c", author: "a", text: "!play", role: .viewer)
    expect(!YouTubeChatFilter.accepts(command, style: style), "oculta comando")
    style.blockedWords = "spoiler"
    let blocked = ChatOverlayLine(id: "b", author: "a", text: "tiene spoiler", role: .viewer)
    expect(!YouTubeChatFilter.accepts(blocked, style: style), "oculta palabra")
    style.blockedWords = ""
    style.hideCommands = false
    style.onlySuper = true
    let viewer = ChatOverlayLine(id: "v", author: "a", text: "hola", role: .viewer)
    let superChat = ChatOverlayLine(id: "s", author: "a", text: "bravo", role: .superChat, superAmount: "$2")
    expect(!YouTubeChatFilter.accepts(viewer, style: style), "solo super")
    expect(YouTubeChatFilter.accepts(superChat, style: style), "pasa super")
    style.onlySuper = false
    style.maxLines = 2
    let many = (0..<5).map { ChatOverlayLine(id: "\($0)", author: "a", text: "m\($0)", role: .viewer) }
    let kept = YouTubeChatFilter.programLines(many, style: style)
    same(kept.map(\.id), ["3", "4"], "ultimas lineas")
    var framed = YouTubeChatStyle()
    framed.frame = .magenta
    let framedData = try JSONEncoder().encode(framed)
    let framedBack = try JSONDecoder().decode(YouTubeChatStyle.self, from: framedData)
    expect(framedBack.frame == .magenta, "marco neon")
    let classicBack = try JSONDecoder().decode(YouTubeChatStyle.self, from: Data("{}".utf8))
    expect(classicBack.frame == .classic, "marco clasico si falta")

    // Comentario destacado
    same(classicBack.featuredSeconds, 0, "el destacado no se quita solo si no se eligió")
    let picked = ChatOverlayLine(id: "f1", author: "Ana", text: "¡Saludos desde Temuco!", role: .member)
    let other = ChatOverlayLine(id: "f2", author: "Leo", text: "vamos la U", role: .viewer)
    let blank = ChatOverlayLine(id: "f3", author: "x", text: "   ", role: .viewer)
    same(YouTubeChatFilter.toggleFeatured(current: nil, picked: picked)?.id, "f1", "clic en un mensaje lo destaca")
    expect(YouTubeChatFilter.toggleFeatured(current: picked, picked: picked) == nil, "otro clic en el mismo lo quita")
    same(YouTubeChatFilter.toggleFeatured(current: picked, picked: other)?.id, "f2", "clic en otro lo reemplaza")
    same(YouTubeChatFilter.toggleFeatured(current: picked, picked: blank)?.id, "f1", "un mensaje vacío no entra")
    var withFeatured = ConexCameraConfig()
    withFeatured.featuredComment = picked
    let featuredData = try JSONEncoder().encode(withFeatured)
    let featuredBack = try JSONDecoder().decode(ConexCameraConfig.self, from: featuredData)
    expect(featuredBack.featuredComment == nil, "al abrir la app no queda un comentario viejo en pantalla")
    same(FeaturedCommentLayout.cleanText("  hola \n\n  mundo  "), "hola mundo", "el destacado va sin saltos de línea")

    let frameW: CGFloat = 1920
    let frameH: CGFloat = 1080
    var stage = ConexCameraConfig()
    stage.sceneLayout = .soloHost
    stage.showTurnoOverlay = true
    stage.featuredComment = picked
    if let plan = FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH) {
        expect(plan.card.minY >= 154, "el destacado queda sobre el cintillo")
        expect(plan.card.minX >= 0 && plan.card.maxX <= frameW && plan.card.maxY <= frameH, "el destacado cabe en el cuadro")
        expect(plan.bodyRect.minX > plan.card.minX && plan.bodyRect.maxX < plan.card.maxX, "el texto va dentro del recuadro")
        expect(plan.authorOrigin.y >= plan.bodyRect.maxY, "el nombre va sobre el comentario")
    } else {
        expect(false, "hay recuadro con un comentario destacado")
    }
    stage.showTurnoOverlay = false
    let low = FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH)
    expect((low?.card.minY ?? 999) < 60, "sin cintillo el destacado baja")
    stage.showNowPlaying = true
    stage.nowPlayingTitle = "Canción"
    let lifted = FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH)
    expect((lifted?.card.minY ?? 0) >= 28 + 78, "el destacado no tapa «Ahora suena»")
    stage.showNowPlaying = false
    stage.sceneLayout = .pipHost
    let besideGuest = FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH)
    expect((besideGuest?.card.minX ?? 0) >= 0.300 * frameW, "el destacado no tapa al invitado de abajo")
    expect((besideGuest?.card.maxX ?? frameW + 1) <= frameW, "con invitado abajo también cabe")
    stage.sceneLayout = .chatStage
    let underHost = FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH)
    expect((underHost?.card.minX ?? 0) >= 0.345 * frameW - 1 && (underHost?.card.maxX ?? frameW) <= 0.655 * frameW + 1, "en Chat en escena va entre las columnas")
    stage.sceneLayout = .soloHost
    let short = FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH)
    stage.featuredComment = ChatOverlayLine(id: "long", author: "Ana", text: String(repeating: "comentario larguísimo ", count: 30), role: .viewer)
    let long = FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH)
    expect((long?.card.height ?? 0) > (short?.card.height ?? 0), "un comentario largo usa más alto")
    expect((long?.card.height ?? 999) < 0.30 * frameH, "pero no más de tres líneas")
    expect((long?.bodySize ?? 99) < (short?.bodySize ?? 0), "y achica la letra para caber")
    stage.featuredComment = blank
    expect(FeaturedCommentLayout.plan(config: stage, width: frameW, height: frameH) == nil, "sin texto no hay recuadro")

    var seats = GuestSeat.emptyRoster()
    same(GuestRoster.claimIndex(seats), 0, "primer asiento")
    seats[0].sourceID = "cam"
    same(GuestRoster.claimIndex(seats), 1, "siguiente vacio")
    seats[1].sourceID = "b"
    seats[2].sourceID = "c"
    seats[0].linked = true
    same(GuestRoster.claimIndex(seats), 1, "salta el vinculado")
    seats[1].linked = true
    seats[2].linked = true
    expect(GuestRoster.claimIndex(seats) == nil, "sala llena")

    var pcm = Data()
    for _ in 0..<48 {
        var sample = Int16(16384).littleEndian
        withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
    }
    same(GuestAudio.stereo48k(fromPCM16k: pcm).count, 48 * 3 * 2, "pcm a 48 kHz")

    var cursor = 0
    let pulled = LoopPull.pull(samples: [1, 2, 3], cursor: &cursor, count: 5, loop: true)
    same(pulled, [1, 2, 3, 1, 2], "buffer circular")

    let head = HTTPHead.parse("GET /i/abc?x=1 HTTP/1.1\r\nHost: h\r\n\r\n")
    same(head?.method, "GET", "metodo")
    same(HTTPHead.queryValue(head?.path ?? "", name: "x"), "1", "query")
    same(WSHandshake.accept(key: "dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", "ws accept")

    var packet = Data([0x81, 0x85, 0x01, 0x02, 0x03, 0x04])
    let mask: [UInt8] = [1, 2, 3, 4]
    for (index, byte) in Array("hola!".utf8).enumerated() {
        packet.append(byte ^ mask[index % 4])
    }
    var decoder = WSDecoder()
    let frames = decoder.append(packet)
    same(frames.count, 1, "un frame")
    same(frames.first?.payload, Data("hola!".utf8), "payload desenmascarado")

    let id = UUID()
    let json = """
    {"id":"\(id.uuidString)","name":"A","layout":"Solo Yo (Cámara)","guestSourceID":"cam-1"}
    """.data(using: .utf8)!
    let scene = try JSONDecoder().decode(StudioSceneItem.self, from: json)
    same(scene.guestSourceIDs.first, "cam-1", "fuente vieja en el asiento 1")

    let libraryScenes = StudioSceneItem.defaultScenes()
    let seeded = SceneLibrary.ensure(folders: [], scenes: libraryScenes, activeID: nil)
    same(seeded.folders.count, 1, "una carpeta inicial")
    same(seeded.folders[0].name, "senderodelchuncho", "la carpeta del sendero")
    same(seeded.folders[0].sceneIDs, libraryScenes.map(\.id), "todas las escenas dentro")
    let musicID = UUID()
    var two = seeded.folders
    two.append(SceneFolder(id: musicID, name: "musica", sceneIDs: []))
    let opened = SceneLibrary.ensure(folders: two, scenes: libraryScenes, activeID: musicID)
    same(opened.folders.count, 2, "se puede agregar otra carpeta")
    same(opened.activeID, musicID, "la carpeta activa se recuerda")
    same(opened.folders[0].sceneIDs.count, libraryScenes.count, "las escenas siguen en el sendero")
    let orphan = StudioSceneItem(name: "Nueva", layout: .soloHost)
    let withOrphan = SceneLibrary.ensure(folders: opened.folders, scenes: libraryScenes + [orphan], activeID: musicID)
    expect(withOrphan.folders[0].sceneIDs.contains(orphan.id), "una escena suelta entra en la primera carpeta")
    expect(!withOrphan.folders[1].sceneIDs.contains(orphan.id), "la carpeta nueva sigue vacía")
    let roundFolder = try JSONDecoder().decode(SceneFolder.self, from: try JSONEncoder().encode(seeded.folders[0]))
    same(roundFolder.name, "senderodelchuncho", "la carpeta se guarda")

    // Huincha por escena
    expect(!scene.tickerSeeded, "una escena guardada antes no tiene huincha propia todavía")
    var withTicker = StudioSceneItem(name: "Con huincha", layout: .soloHost, tickerMessages: ["Hola", " ", "Comenta en el chat"])
    same(withTicker.tickerLine, "Hola     •     Comenta en el chat", "los mensajes se juntan y se saltan los vacíos")
    withTicker.tickerMessages = []
    same(withTicker.tickerLine, "", "sin mensajes la huincha va vacía")
    let roundScene = try JSONDecoder().decode(StudioSceneItem.self, from: try JSONEncoder().encode(
        StudioSceneItem(name: "B", layout: .soloHost, tickerMessages: ["Solo aquí"])
    ))
    same(roundScene.tickerMessages, ["Solo aquí"], "la huincha de la escena se guarda")
    expect(roundScene.tickerSeeded, "una escena guardada con huincha no se vuelve a sembrar")

    // Fuentes por escena (los ojos)
    expect(scene.layers == nil, "una escena guardada antes no tiene ojos propios todavía")
    var program = ConexCameraConfig()
    program.sceneLayout = .soloHost
    program.logoHiddenLayouts = [SceneLayoutKind.soloHost.rawValue]
    let seen = SceneLayers(config: program)
    expect(!seen.logo, "el logo escondido en el diseño cuenta como oculto")
    var wanted = seen
    wanted.logo = true
    wanted.chat = true
    wanted.banner = false
    wanted.apply(to: &program)
    same(SceneLayers(config: program), wanted, "lo que se aplica es lo que se ve")
    expect(!program.logoHiddenLayouts.contains(SceneLayoutKind.soloHost.rawValue), "mostrar el logo lo saca de los diseños escondidos")
    var otherLayout = program
    otherLayout.sceneLayout = .intro
    expect(SceneLayers(config: program, layout: .intro).logo == SceneLayers(config: otherLayout).logo, "el logo se mide en el diseño de cada escena")
    var withLayers = StudioSceneItem(name: "C", layout: .soloHost)
    withLayers.layers = wanted
    let roundLayers = try JSONDecoder().decode(StudioSceneItem.self, from: try JSONEncoder().encode(withLayers))
    same(roundLayers.layers, wanted, "los ojos de la escena se guardan")
    let partial = try JSONDecoder().decode(SceneLayers.self, from: Data(#"{"chat":true}"#.utf8))
    expect(partial.chat && partial.logo && !partial.banner, "un guardado incompleto toma valores por defecto")

    // La pausa nunca queda guardada
    var paused = ConexCameraConfig()
    paused.pauseSlate = true
    paused.pauseTitle = "YA VOLVEMOS"
    let reopened = try JSONDecoder().decode(ConexCameraConfig.self, from: try JSONEncoder().encode(paused))
    expect(!reopened.pauseSlate, "al abrir la app nunca parte en pausa")
    same(reopened.pauseTitle, "YA VOLVEMOS", "el texto de la pausa sí se guarda")

    let fit = NV12Converter.evenFit(width: 1920, height: 1080, maxEdge: 1280)
    expect(fit.width % 2 == 0 && fit.height % 2 == 0, "medidas pares")
    expect(max(fit.width, fit.height) <= 1280, "tope 1280")

    var cam = ConexCameraConfig()
    cam.turnoHashtag = "#SENDERODELCHUNCHO"
    cam.turnoHeadline = "U DE CHILE LUCHA POR OHHIGGINS"
    let dest = StreamDestination(name: "YouTube", server: "rtmp://a.rtmp.youtube.com/live2", streamKey: "clave-de-prueba", enabled: true)
    let sendero = StudioProfile.sendero(camera: cam, audio: ConexStudioAudioConfig(), destinations: [dest])
    let music = StudioProfile.musica(from: cam, audio: ConexStudioAudioConfig(), destinations: [dest])
    same(sendero.camera.turnoHeadline, "U DE CHILE LUCHA POR OHHIGGINS", "sendero conserva el titulo")
    same(sendero.destinations.first?.streamKey, "clave-de-prueba", "sendero conserva la clave")
    expect(music.camera.turnoHashtag == "#MULTICANALES", "hashtag de musica")
    expect(music.camera.showNowPlaying, "ahora suena en musica")
    expect(music.destinations.allSatisfy { $0.streamKey.isEmpty && $0.enabled == false }, "musica sin claves")
    let musicJSON = String(data: try JSONEncoder().encode(music), encoding: .utf8) ?? ""
    expect(!musicJSON.contains("clave-de-prueba"), "la clave no pasa al otro estudio")
    let round = try JSONDecoder().decode(StudioProfile.self, from: try JSONEncoder().encode(sendero))
    same(round.camera.turnoHashtag, "#SENDERODELCHUNCHO", "perfil ida y vuelta")

    let tagWidth = HashtagLayout.maxWidth(frameWidth: 1920, scale: 1, showLiveBadge: true)
    let one = HashtagLayout.lines(from: "#SENDERODELCHUNCHO")
    same(one.count, 1, "hashtag en una linea")
    let fitted = HashtagLayout.fitted(text: one[0], maxWidth: tagWidth, scale: 1)
    expect(fitted.width <= tagWidth + 0.5, "hashtag cabe junto a en vivo")
    same(HashtagLayout.lines(from: "#CONEX\nEN VIVO"), ["#CONEX", "EN VIVO"], "respeta el salto")
    expect(StationLogo.image != nil, "logo del sendero")
    expect(StationLogo.transparencyCheck(), "logo con fondo transparente")
    expect(StationLogo.shows(brand: "CONEX", hashtag: "#SENDERODELCHUNCHO"), "logo en las escenas del sendero")
    expect(!StationLogo.shows(brand: "MULTICANAL", hashtag: "#MULTICANALES"), "musica no usa este logo")
    if let intro = StationLogo.introMark(width: 1920, height: 1080, scale: 1, liftForBanner: true, brand: "CONEX", hashtag: "#SENDERODELCHUNCHO") {
        expect(intro.logo.maxY < 1080 - 72, "logo de la intro bajo el hashtag")
        expect(intro.logo.minY > intro.card.minY && intro.logo.maxX < intro.card.maxX, "logo grande dentro del cartel")
        expect(intro.card.minY > 160, "cartel de intro sobre el cintillo")
    } else {
        expect(false, "la intro tiene el logo del chuncho")
    }
    expect(StationLogo.introMark(width: 1920, height: 1080, scale: 1, liftForBanner: true, brand: "MULTICANAL", hashtag: "#MULTICANALES") == nil, "intro de musica sin este logo")
    var moved = ConexCameraConfig()
    moved.turnoBrand = "CONEX"
    moved.turnoHashtag = "#SENDERODELCHUNCHO"
    moved.sceneLayout = .soloHost
    moved.logoVisible = true
    moved.logoPlacements[SceneLayoutKind.soloHost.rawValue] = LogoPlacement(x: 0.5, y: 0.1, height: 0.2)
    if let rect = StationLogo.placedRect(config: moved, width: 1920, height: 1080) {
        expect(abs(rect.minX - 960) < 1, "el logo se mueve a la mitad")
        expect(abs((1080 - rect.maxY) - 108) < 2, "el logo respeta el borde de arriba")
    } else {
        expect(false, "el logo movido se dibuja")
    }
    let parked = NSRect(x: 1400, y: 200, width: 180, height: 180)
    same(StationLogo.tagX(logo: parked, width: 1920, height: 1080, scale: 1), CGFloat(68), "el hashtag no se corre si el logo está a un lado")
    var hidden = moved
    hidden.logoVisible = false
    expect(StationLogo.placedRect(config: hidden, width: 1920, height: 1080) == nil, "logo oculto")
    hidden.logoVisible = true
    hidden.turnoBrand = "MULTICANAL"
    hidden.turnoHashtag = "#MULTICANALES"
    hidden.logoPlacements = [:]
    expect(StationLogo.placedRect(config: hidden, width: 1920, height: 1080) == nil, "musica sigue sin este logo")
    let stored = try JSONDecoder().decode(ConexCameraConfig.self, from: try JSONEncoder().encode(moved))
    same(stored.logoPlacements[SceneLayoutKind.soloHost.rawValue]?.x ?? -1.0, 0.5, "el lugar del logo se guarda")
    var marks = ConexCameraConfig()
    marks.showTurnoOverlay = true
    marks.bannerShowLiveBadge = true
    marks.turnoHashtag = "#SENDERODELCHUNCHO"
    marks.sceneLayout = .soloHost
    if let tag = OnAirMarks.hashtagBlock(config: marks, width: 1920, height: 1080) {
        expect(tag.rect.minX < 80, "hashtag a la izquierda")
        expect(tag.rect.minY > 880, "hashtag arriba")
    } else {
        expect(false, "el hashtag se dibuja")
    }
    if let badge = OnAirMarks.liveBadgeBlock(config: marks, width: 1920, height: 1080) {
        expect(badge.minX > 1600, "en vivo a la derecha")
        expect(badge.minY > 880, "en vivo arriba")
    } else {
        expect(false, "la pastilla en vivo se dibuja")
    }
    marks.showHashtag = false
    expect(OnAirMarks.hashtagBlock(config: marks, width: 1920, height: 1080) == nil, "hashtag oculto")
    marks.showHashtag = true
    marks.bannerShowLiveBadge = false
    expect(OnAirMarks.liveBadgeBlock(config: marks, width: 1920, height: 1080) == nil, "en vivo oculto")
    marks.bannerShowLiveBadge = true
    marks.hashtagPlacements[SceneLayoutKind.soloHost.rawValue] = LogoPlacement(x: 0.2, y: 0.3, height: 40.0 / 1080.0)
    if let movedTag = OnAirMarks.hashtagBlock(config: marks, width: 1920, height: 1080) {
        expect(abs(movedTag.rect.minX - 384) < 2, "el hashtag se mueve")
        expect(abs((1080 - movedTag.rect.maxY) - 324) < 3, "el hashtag respeta el borde de arriba")
    } else {
        expect(false, "el hashtag movido se dibuja")
    }
    let storedMarks = try JSONDecoder().decode(ConexCameraConfig.self, from: try JSONEncoder().encode(marks))
    same(storedMarks.hashtagPlacements[SceneLayoutKind.soloHost.rawValue]?.x ?? -1.0, 0.2, "el lugar del hashtag se guarda")
    if let box = StationLogo.box(width: 1920, height: 1080, scale: 1, brand: "CONEX", hashtag: "#SENDERO") {
        let beside = HashtagLayout.maxWidth(frameWidth: 1920, scale: 1, showLiveBadge: true, left: box.maxX + 14)
        let tag = HashtagLayout.fitted(text: "#SENDERODELCHUNCHO", maxWidth: beside, scale: 1)
        expect(tag.width <= beside + 0.5, "hashtag cabe al lado del logo")
    } else {
        expect(false, "el logo tiene lugar en el programa")
    }
}

func lenses() {
    // 1920x1080, ojos a la misma altura (y de Vision hacia arriba), 200 px entre centros.
    let left = [CGPoint(x: 850, y: 600), CGPoint(x: 870, y: 600)]
    let right = [CGPoint(x: 1050, y: 600), CGPoint(x: 1070, y: 600)]
    guard let pair = LensGeometry.lenses(leftEye: right, rightEye: left, width: 1920, height: 1080) else {
        expect(false, "lentes con dos ojos")
        return
    }
    expect(pair.a.cx < pair.b.cx, "lente a queda a la izquierda")
    expect(abs(pair.angle) < 0.0001, "ojos parejos sin giro")
    expect(abs(pair.a.cx - 860.0 / 1920.0) < 0.001, "centro x en textura")
    // y de textura hacia abajo: 1 - 600/1080, más la caída bajo el ojo.
    expect(pair.a.cy > 1 - 600.0 / 1080.0, "centro y en textura, un poco abajo del ojo")
    expect(abs(pair.a.rx - Float(200.0 / 1080.0 * 0.65)) < 0.001, "radio relativo al alto")
    expect(LensGeometry.lenses(leftEye: [], rightEye: right, width: 1920, height: 1080) == nil, "sin ojo no hay lentes")
    expect(LensGeometry.lenses(leftEye: left, rightEye: left, width: 1920, height: 1080) == nil, "ojos encimados")
}

func meters() {
    // Escala: cada marca en su lugar real. Antes −30 dB quedaba junto a la marca "−18".
    expect(abs(MeterScale.fraction(db: -30) - 0.5) < 0.001, "−30 dB a media altura")
    expect(abs(MeterScale.fraction(level: 0.031_623) - 0.5) < 0.005, "un sonido a −30 dB llega a la marca −30")
    same(MeterScale.fraction(level: 1), 1, "0 dBFS arriba del todo")
    same(MeterScale.fraction(level: 3), 1, "pasado de 0 dB no se sale")
    same(MeterScale.fraction(level: 0), 0, "silencio abajo")
    same(MeterScale.fraction(level: .nan), 0, "un nivel roto no dibuja nada")
    expect(MeterScale.fraction(db: MeterScale.redDB) > MeterScale.fraction(db: MeterScale.yellowDB), "el rojo va arriba del amarillo")
    expect(MeterScale.ticks == MeterScale.ticks.sorted(by: >), "marcas de arriba a abajo")

    // Pico: se queda 1,5 s y luego baja al nivel actual. La luz roja dura 2 s.
    var hold = MeterHold()
    hold.update(level: 0.5, now: 10)
    hold.update(level: 0.1, now: 10.5)
    same(hold.peak, 0.5, "el pico se queda arriba")
    expect(!hold.settled, "mientras el pico espera hay que redibujar")
    hold.update(level: 0.1, now: 12.1)
    same(hold.peak, 0.1, "pasado el tiempo, el pico baja")
    expect(hold.settled, "sin pico ni luz roja ya no hay que redibujar")
    hold.update(level: 0.99, now: 20)
    expect(hold.clipping, "saturar enciende la luz roja")
    hold.update(level: 0.2, now: 21.5)
    expect(hold.clipping, "la luz roja sigue un momento")
    hold.update(level: 0.2, now: 22.1)
    expect(!hold.clipping, "la luz roja se apaga sola")
    hold.update(level: .infinity, now: 30)
    same(hold.level, 0, "un nivel roto cuenta como silencio")

    // Fader: curva que da recorrido a la parte útil, ida y vuelta exacta, imán en 0 dB.
    let unity = FaderLaw.position(gain: 1, max: 2)
    expect(unity > 0.75 && unity < 0.82, "0 dB queda a unas tres cuartas partes del fader de 0 a 2")
    expect(FaderLaw.position(gain: 0.1, max: 2) > 0.3, "−20 dB no queda aplastado abajo")
    for gain: Float in [0.05, 0.3, 0.7, 1.3, 1.9] {
        let back = FaderLaw.gain(position: FaderLaw.position(gain: gain, max: 2), max: 2)
        expect(abs(back - gain) < 0.0001, "ida y vuelta del fader \(gain)")
    }
    same(FaderLaw.gain(position: 1.4, max: 1.5), 1.5, "el fader no pasa del máximo")
    same(FaderLaw.gain(position: -0.2, max: 2), 0, "ni baja de cero")
    same(FaderLaw.gain(position: unity + 0.004, max: 2, snapToUnity: true), 1, "cerca de 0 dB se pega")
    expect(FaderLaw.gain(position: unity + 0.05, max: 2, snapToUnity: true) > 1.1, "lejos de 0 dB no se pega")
    same(FaderLaw.dbText(gain: 1), "+0.0 dB", "0 dB")
    same(FaderLaw.dbText(gain: 0), "-inf dB", "fader abajo")
    same(FaderLaw.dbText(gain: 2), "+6.0 dB", "fader arriba")

    // Aviso de voz silenciada: solo micrófonos para hablar que están encendidos.
    var audio = ConexStudioAudioConfig()
    expect(MicMuteCheck.muted(audio: audio, cameraMic: true, macMic: false).isEmpty, "todo encendido: sin aviso")
    audio.guitarMuted = true
    expect(MicMuteCheck.muted(audio: audio, cameraMic: true, macMic: false).isEmpty, "guitarra silenciada sola no avisa")
    audio.voiceMuted = true
    same(MicMuteCheck.muted(audio: audio, cameraMic: true, macMic: false).map(\.name), ["Voz"], "voz silenciada avisa")
    expect(MicMuteCheck.muted(audio: audio, cameraMic: false, macMic: false).isEmpty, "voz apagada a propósito no avisa")
    audio.macMicGain = 0
    let both = MicMuteCheck.muted(audio: audio, cameraMic: true, macMic: true)
    same(both.map(\.id), ["voice", "macMic"], "fader abajo también cuenta como silencio")
    same(MicMuteCheck.phrase(both), "Voz y Mic Mac", "frase de dos micrófonos")
    MicMuteCheck.unmute(&audio, cameraMic: true, macMic: true)
    expect(!audio.voiceMuted, "activar enciende la voz")
    same(audio.macMicGain, 1, "activar sube a 0 dB un fader que estaba abajo")
    same(audio.voiceGain, 1, "activar no toca un fader que estaba bien")
    expect(audio.guitarMuted, "activar no toca la guitarra")
    expect(MicMuteCheck.muted(audio: audio, cameraMic: true, macMic: true).isEmpty, "después de activar no hay aviso")
    var classic = ConexStudioAudioConfig(um2Mode: false)
    classic.voiceMuted = true
    same(MicMuteCheck.muted(audio: classic, cameraMic: true, macMic: false).map(\.name), ["Mic cámara"], "sin UM2 se llama Mic cámara")

    // Barra de abajo: mide sin transmitir y con la temperatura en palabras.
    same(EngineStats.thermalLabel(.nominal), "normal", "temperatura normal")
    same(EngineStats.thermalLabel(.serious), "caliente", "temperatura caliente")
    expect(!EngineStats().measured, "sin medir, la barra muestra rayas")
    let sampler = IdleStatsSampler()
    for _ in 0..<12 { sampler.noteFrame() }
    var spin = 0.0
    for i in 0..<300_000 { spin += sqrt(Double(i)) }
    let sample = sampler.sample()
    expect(spin > 0, "trabajo de prueba")
    expect(sample.measured && !sample.running, "la previa cuenta como medida, no como al aire")
    expect(sample.captureFPS > 0, "cuenta los cuadros de la previa")
    expect(sample.memoryMB > 1, "mide la memoria")
    expect(sample.cpuPercent >= 0, "CPU nunca negativa")
    same(sampler.sample().captureFPS, 0, "los cuadros se cuentan una sola vez")

    // Cadena vocal de estudio: sube voz baja, atenúa retumbe <85 Hz y jamás satura en seco.
    let chain = BroadcastVoiceChain(sampleRate: 48_000)
    var quietVoice = [Float](repeating: 0, count: 4800)
    for i in 0..<quietVoice.count {
        // Voz suave a 1 kHz (-32 dBFS)
        quietVoice[i] = 0.025 * sin(2 * .pi * 1000 * Float(i) / 48_000)
    }
    chain.processMono(&quietVoice)
    let quietRMS = sqrt(quietVoice.suffix(2400).reduce(Float(0)) { $0 + $1 * $1 } / 2400)
    expect(quietRMS > 0.06, "cadena vocal levanta voz suave (\(quietRMS))")

    chain.reset()
    var rumble = [Float](repeating: 0, count: 9600)
    for i in 0..<rumble.count {
        // Golpe/retumbe grave de 30 Hz
        rumble[i] = 0.5 * sin(2 * .pi * 30 * Float(i) / 48_000)
    }
    chain.processMono(&rumble)
    let rumblePeak = rumble.suffix(4800).map { abs($0) }.max() ?? 1
    expect(rumblePeak < 0.30, "pasa-altos 85 Hz atenúa retumbe grave (\(rumblePeak))")

    var loud = [Float](repeating: 2.5, count: 2048)
    YouTubeAutoMaster.softLimit(&loud)
    let limitedMax = loud.map { abs($0) }.max() ?? 2
    expect(limitedMax < 0.96 && limitedMax >= 0.85, "limitador suave siempre mantiene picos bajo 0 dBFS (\(limitedMax))")
}

func styles() {
    // Chat tranquilo: entra uno a la vez, los Super Chats primero, y nunca queda muy atrás.
    func line(_ id: String, _ role: ChatAuthorRole = .viewer) -> ChatOverlayLine {
        ChatOverlayLine(id: id, author: "a" + id, text: "hola " + id, role: role)
    }
    var pacer = ChatPacer(interval: 3)
    var shown = pacer.update([line("1"), line("2"), line("3")], now: 100)
    same(shown.map(\.id), ["1"], "entra solo el primero")
    same(pacer.pending, 2, "los otros esperan")
    shown = pacer.update([line("1"), line("2"), line("3")], now: 101)
    same(shown.map(\.id), ["1"], "antes de 3 s no entra otro")
    shown = pacer.update([line("1"), line("2"), line("3"), line("4", .superChat)], now: 103.1)
    same(shown.map(\.id), ["1", "4"], "el Super Chat pasa primero")
    var crowd = ChatPacer(interval: 3)
    let many = (0..<40).map { line("m\($0)") }
    _ = crowd.update(many, now: 0)
    expect(crowd.pending <= crowd.maxBacklog, "con mucha gente no se acumula una fila eterna")
    var instant = ChatPacer(interval: 0)
    same(instant.update(many, now: 0).count, 40, "sin ritmo salen todos")
    expect(ChatPacer(interval: 3).wait(now: 0) > 0, "siempre espera algo")
    same(YouTubeChatStyle().paceSeconds, 3, "el chat tranquilo viene puesto")

    // Títulos que rotan.
    var config = ConexCameraConfig()
    config.turnoHeadline = "Uno"
    expect(!HeadlineCycle.rotates(config), "sin más títulos no rota")
    config.headlineRotation = ["Dos", "uno", " ", "Tres"]
    same(HeadlineCycle.titles(config), ["Uno", "Dos", "Tres"], "sin repetidos ni vacíos")
    config.headlineSeconds = 8
    expect(HeadlineCycle.rotates(config), "con más títulos rota")
    let still = HeadlineCycle.state(config, now: 8 * 30 + 4)
    expect(!still.animating && still.current == "Uno", "a la mitad del turno está quieto")
    let moving = HeadlineCycle.state(config, now: 8 * 31 + 0.3)
    expect(moving.animating && moving.current == "Dos" && moving.previous == "Uno", "al cambiar entra el siguiente")
    expect(HeadlineCycle.letterProgress(0.1, index: 0, count: 10) == 0, "al principio no entra ninguna letra")
    expect(HeadlineCycle.letterProgress(1, index: 9, count: 10) > 0.99, "al final entraron todas")
    expect(HeadlineCycle.letterProgress(0.5, index: 0, count: 10) > HeadlineCycle.letterProgress(0.5, index: 9, count: 10), "la primera letra va adelante")
    config.headlineSeconds = 0
    expect(!HeadlineCycle.rotates(config), "en 0 no rota")

    // Nombre en neón y números.
    same(StageTitle.lines("El Sendero\ndel\nChuncho"), ["EL SENDERO", "DEL", "CHUNCHO"], "un renglón por línea")
    same(StageTitle.lines("Tarde pero al Balong"), ["TARDE PERO", "AL BALONG"], "una línea larga se parte")
    expect(StageTitle.isConnector("DEL") && StageTitle.isConnector("PERO AL"), "conectores chicos")
    expect(!StageTitle.isConnector("CHUNCHO"), "palabra grande")
    // Cintillo inclinado.
    same(SlantedBanner.nameLines("El Sendero\ndel\nChuncho"), ["EL SENDERO", "DEL CHUNCHO"], "el nombre en dos renglones")
    same(SlantedBanner.nameLines("Picadito"), ["PICADITO"], "un nombre corto queda en uno")
    let slant = SlantedBanner.geometry(width: 1920, barY: 50, barH: 104, scale: 1)
    expect(slant.bar.minX < slant.name.maxX && slant.bar.maxX > slant.corner.minX, "la barra blanca queda entre el nombre y la esquina")
    for part in [slant.name, slant.bar, slant.corner] {
        expect(part.minY >= 50 && part.maxY <= 154 && part.minX >= 0 && part.maxX <= 1920, "todo cabe en el alto del cintillo de siempre")
    }
    expect(TVBannerStyle.allCases.contains(.sendero), "el estilo inclinado se puede elegir")
    // Monitor sin deformar.
    let square = AspectFit.rect(content: CGSize(width: 1920, height: 1080), in: CGSize(width: 1400, height: 1400))
    same(square.width, 1400, "en un espacio cuadrado usa todo el ancho")
    expect(abs(square.width / square.height - 16.0 / 9.0) < 0.01, "y guarda la forma 16:9")
    same(square.minY, ((1400 - square.height) / 2).rounded(), "centrado con bordes arriba y abajo")
    let tall = AspectFit.rect(content: CGSize(width: 1920, height: 1080), in: CGSize(width: 1600, height: 900))
    same(tall, CGRect(x: 0, y: 0, width: 1600, height: 900), "si ya es 16:9 llena todo")
    let wide = AspectFit.rect(content: CGSize(width: 1920, height: 1080), in: CGSize(width: 3000, height: 900))
    expect(wide.height == 900 && wide.minX > 0, "en un espacio ancho deja bordes a los lados")
    // Cada escena guarda su cintillo; las guardadas antes toman el que haya al abrirlas.
    var styled = StudioSceneItem(name: "Gamer", layout: .gamer)
    styled.bannerStyle = .sendero
    if let data = try? JSONEncoder().encode(styled), let back = try? JSONDecoder().decode(StudioSceneItem.self, from: data) {
        same(back.bannerStyle, .sendero, "la escena recuerda su cintillo")
    } else {
        expect(false, "no se pudo guardar la escena")
    }
    var plain = StudioSceneItem(name: "Yo", layout: .soloHost)
    plain.bannerStyle = nil
    if let data = try? JSONEncoder().encode(plain),
       var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        json.removeValue(forKey: "bannerStyle")
        let old = try? JSONDecoder().decode(StudioSceneItem.self, from: JSONSerialization.data(withJSONObject: json))
        expect(old != nil && old?.bannerStyle == nil, "una escena guardada antes se abre sin cintillo propio")
    }
    // Los cuatro diseños.
    same(ProgramLook.current(layout: .chatStage, banner: .laU), .estadio, "Yo al centro es Estadio")
    same(ProgramLook.current(layout: .radioPanel, banner: .laU), .radio, "Mesa Radio es Radio")
    same(ProgramLook.current(layout: .soloHost, banner: .sendero), .inclinado, "cintillo inclinado es Inclinado")
    same(ProgramLook.current(layout: .soloHost, banner: .laU), .noticiero, "cintillo recto es Noticiero")
    let toRadio = ProgramLook.radio.applied(layout: .soloHost, banner: .laU)
    expect(toRadio.layout == .radioPanel && toRadio.banner == .laU, "Mesa Radio cambia solo el diseño")
    let radioPlain = RadioStageLayout.geometry(bannerOn: false)
    let radioBanner = RadioStageLayout.geometry(bannerOn: true)
    expect(radioPlain.host.maxX < radioPlain.guest1.minX && radioPlain.guest1.maxX < radioPlain.phoneOuter.minX && radioPlain.phoneOuter.maxX < radioPlain.guest2.minX, "las cuatro columnas de Mesa Radio no se tocan")
    expect(radioBanner.phoneOuter.maxY < 0.855, "con cintillo el teléfono queda sobre la barra")
    var radioCfg = ConexCameraConfig()
    radioCfg.radioLeftTitle = "BALONG"
    radioCfg.radioRightTitle = "RADIO"
    if let rData = try? JSONEncoder().encode(radioCfg), let rBack = try? JSONDecoder().decode(ConexCameraConfig.self, from: rData) {
        same(rBack.radioLeftTitle, "BALONG", "encabezado izquierdo se guarda")
        same(rBack.radioRightTitle, "RADIO", "encabezado derecho se guarda")
    } else {
        expect(false, "no se pudo guardar la config de Mesa Radio")
    }
    let toStadium = ProgramLook.estadio.applied(layout: .soloHost, banner: .laU)
    expect(toStadium.layout == .chatStage && toStadium.banner == .laU, "Estadio cambia solo el diseño")
    let toSlanted = ProgramLook.inclinado.applied(layout: .chatStage, banner: .laU)
    expect(toSlanted.layout == .soloHost && toSlanted.banner == .sendero, "Inclinado sale del estadio y pone el cintillo inclinado")
    let toNews = ProgramLook.noticiero.applied(layout: .gamer, banner: .sendero)
    expect(toNews.layout == .gamer && toNews.banner == .laU, "Noticiero deja el diseño y vuelve al cintillo recto")
    for look in ProgramLook.allCases {
        let applied = look.applied(layout: .soloHost, banner: .redNews)
        same(ProgramLook.current(layout: applied.layout, banner: applied.banner), look, "elegir \(look.title) lo deja marcado")
    }
    // Cuenta regresiva de la portada.
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    same(IntroCountdown.text(until: now.addingTimeInterval(272), now: now), "04:32", "minutos y segundos")
    same(IntroCountdown.text(until: now.addingTimeInterval(3909), now: now), "1:05:09", "con horas")
    same(IntroCountdown.text(until: now.addingTimeInterval(-5), now: now), nil, "a la hora ya no cuenta")
    expect(IntroCountdown.target(scheduled: true, start: now.addingTimeInterval(600), now: now) != nil, "programado en 10 min cuenta")
    expect(IntroCountdown.target(scheduled: false, start: now.addingTimeInterval(600), now: now) == nil, "sin programar no cuenta")
    expect(IntroCountdown.target(scheduled: true, start: now.addingTimeInterval(30 * 3600), now: now) == nil, "para pasado mañana todavía no cuenta")
    same(StageNumbers.format(524734), "524.734", "miles con punto")
    same(StageNumbers.format(12), "12", "número chico")
}

func sourcesAndScenes() throws {
    // Nombres cortos: el número ya lo da ⌘1…⌘9.
    same(SceneNaming.shortName("Escena 11 · Solo Pantalla"), "Solo Pantalla", "sin el número de escena")
    same(SceneNaming.shortName("Escena 3 · Gameplay (Yo + Escritorio)"), "Gameplay (Yo + Escritorio)", "con paréntesis")
    same(SceneNaming.shortName("escena 2 - Yo"), "Yo", "con guion y minúscula")
    same(SceneNaming.shortName("Escena 12"), "Escena 12", "sin nada más queda igual")
    same(SceneNaming.shortName("Escena 1 · "), "Escena 1 ·", "sin nombre después no queda vacío")
    same(SceneNaming.shortName("Mi escena 4 · rara"), "Mi escena 4 · rara", "solo se quita al principio")

    // Chat de ejemplo.
    expect(!DemoChat.lines.isEmpty, "hay mensajes de ejemplo")
    expect(DemoChat.lines.allSatisfy(DemoChat.isDemo), "todos marcados como ejemplo")
    same(Set(DemoChat.lines.map(\.id)).count, DemoChat.lines.count, "sin ids repetidos")
    expect(!DemoChat.isDemo(ChatOverlayLine(id: "yt-1", author: "a", text: "b", role: .viewer)), "un mensaje real no es de ejemplo")

    // Ojos de cámara y fondo por escena.
    var config = ConexCameraConfig()
    expect(SceneLayers(config: config).camera && SceneLayers(config: config).backdrop, "por defecto se ven")
    config.cameraHidden = true
    config.backdropHidden = true
    var layers = SceneLayers(config: config)
    expect(!layers.camera && !layers.backdrop, "los ojos leen la configuración")
    layers.camera = true
    layers.apply(to: &config)
    expect(!config.cameraHidden && config.backdropHidden, "los ojos se aplican")
    let oldLayers = try JSONDecoder().decode(SceneLayers.self, from: Data(#"{"banner":true}"#.utf8))
    expect(oldLayers.camera && oldLayers.backdrop, "escenas guardadas antes muestran cámara y fondo")
    var hidden = ConexCameraConfig()
    hidden.cameraHidden = true
    let again = try JSONDecoder().decode(ConexCameraConfig.self, from: JSONEncoder().encode(hidden))
    expect(again.cameraHidden, "la tapa de la cámara se guarda con la escena")

    // La tapa cubre justo donde sale la cámara.
    for layout in SceneLayoutKind.allCases {
        for bed in [false, true] {
            let region = CameraCover.region(layout: layout, showTurnoOverlay: true, hasBed: bed)
            let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
            expect(unit.contains(region.rect) && region.rect.width > 0.1, "tapa dentro del cuadro en \(layout.rawValue)")
            if let hole = region.hole { expect(region.rect.contains(hole), "el hueco está dentro de la tapa") }
        }
    }
    same(CameraCover.region(layout: .soloHost, showTurnoOverlay: true, hasBed: false).rect.width, 1, "solo yo: todo el cuadro")
    expect(CameraCover.region(layout: .soloHost, showTurnoOverlay: true, hasBed: true).rect.width < 0.3, "con fondo, solo el recuadro")
    expect(CameraCover.region(layout: .twoUp, showTurnoOverlay: true, hasBed: false).rect.maxX < 0.5, "dos: solo la mitad izquierda")
    expect(CameraCover.region(layout: .pipHost, showTurnoOverlay: true, hasBed: false).hole != nil, "protagonista: el invitado queda a la vista")
    expect(CameraCover.region(layout: .gamer, showTurnoOverlay: true, hasBed: false).rect.minX >= 0.7, "gamer: solo la esquina")

    // Luz automática.
    let keep = AutoLight.exposure(current: 0.18, measured: AutoLight.target)
    expect(abs(keep.exposure - 0.18) < 0.02 && !keep.limited, "si ya está bien, no cambia")
    let dark = AutoLight.exposure(current: 0.18, measured: 0.06)
    same(dark.exposure, AutoLight.exposureRange.upperBound, "pieza muy oscura: luz al máximo")
    expect(dark.limited && dark.darkRoom, "y avisa que falta luz")
    let some = AutoLight.exposure(current: 0.0, measured: 0.30)
    expect(some.exposure > 0.1 && some.exposure < 0.8 && !some.limited, "un poco oscuro: sube sin llegar al tope")
    expect(AutoLight.exposure(current: 0.2, measured: 0.85).exposure < 0, "muy claro: baja la luz")
    same(AutoLight.exposure(current: 0.2, measured: .nan).exposure.isFinite, true, "una medida rota no rompe nada")
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &buffer)
    if let buffer {
        CVPixelBufferLockBaseAddress(buffer, [])
        if let y = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            memset(y, 126, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * CVPixelBufferGetHeightOfPlane(buffer, 0))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let mean = AutoLight.meanLuma(of: buffer) ?? -1
        expect(abs(mean - Float(110) / 219) < 0.01, "mide el brillo del cuadro")
    } else {
        expect(false, "no se pudo crear el cuadro de prueba")
    }
}

func audioAntiCrackle() throws {
    // 1. AudioChannelBuffer bajo jitter irregular (512 / 1024 / 2048 cuadros) sin clics ni saltos.
    let buf = AudioChannelBuffer(capacityFrames: 8192, targetFrames: 2048, maxFrames: 6144, fadeInFrames: 192)
    let freq = 440.0
    let sr = 48_000.0
    var phase = 0
    func sine(frames: Int, amp: Float = 0.5) -> [Float] {
        var out = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let s = Float(sin(2.0 * Double.pi * freq * Double(phase) / sr)) * amp
            phase += 1
            out[i * 2] = s
            out[i * 2 + 1] = s
        }
        return out
    }
    // Máxima derivada teórica de una senoide de 440 Hz amp 0.5 a 48 kHz: 2*pi*440/48000*0.5 ≈ 0.0288.
    let maxAllowedStep: Float = 0.055
    let chunks = [512, 512, 1024, 512, 1536, 512, 2048, 512, 512, 1024, 512, 1024]
    var collected: [Float] = []
    var chunkCursor = 0
    // Pre-llenado y lectura alternando bloques irregulares.
    buf.push(sine(frames: 2048))
    for _ in 0..<60 {
        let block = buf.read(frames: 1024)
        collected.append(contentsOf: block)
        // Empujamos entre 512 y 1536 cuadros en ráfagas desparejas manteniendo promedio 1024.
        let n = chunks[chunkCursor % chunks.count]
        chunkCursor += 1
        buf.push(sine(frames: n))
        if buf.availableFrames < 1536 {
            buf.push(sine(frames: 1024))
        }
    }
    var maxDelta: Float = 0
    let totalFrames = collected.count / 2
    for i in 1..<totalFrames {
        let dl = abs(collected[i * 2] - collected[(i - 1) * 2])
        if dl > maxDelta { maxDelta = dl }
    }
    expect(maxDelta < maxAllowedStep, "buffer con jitter no produce clics (delta máx \(maxDelta))")

    // 2. Underrun extremo (corte de USB): desvanece suave a cero en vez de caer en escalón.
    let underrunBuf = AudioChannelBuffer(capacityFrames: 8192, targetFrames: 2048, maxFrames: 6144, fadeInFrames: 192)
    underrunBuf.push(sine(frames: 2560, amp: 0.6))
    let p1 = underrunBuf.read(frames: 1024)
    let p2 = underrunBuf.read(frames: 1024)
    let p3 = underrunBuf.read(frames: 1024) // solo quedan 512 -> debe hacer fade-out suave
    let seq = p1 + p2 + p3
    var maxUnderrunDelta: Float = 0
    for i in 1..<(seq.count / 2) {
        let d = abs(seq[i * 2] - seq[(i - 1) * 2])
        if d > maxUnderrunDelta { maxUnderrunDelta = d }
    }
    expect(maxUnderrunDelta < 0.08, "underrun extremo desvanece sin chasquido (delta máx \(maxUnderrunDelta))")
    expect(abs(p3.last ?? 1) < 0.0001, "tras underrun termina en silencio")

    // 3. Deriva de reloj (+300 ppm durante 200 bloques) absorbida sin desbordar ni vaciarse.
    let driftBuf = AudioChannelBuffer(capacityFrames: 8192, targetFrames: 2048, maxFrames: 6144, fadeInFrames: 192)
    driftBuf.push(sine(frames: 2048, amp: 0.4))
    var driftMaxDelta: Float = 0
    var prevDrift: Float = 0
    var hadPrev = false
    for blockIdx in 0..<250 {
        let out = driftBuf.read(frames: 1024)
        for i in 0..<1024 {
            let s = out[i * 2]
            if hadPrev {
                let d = abs(s - prevDrift)
                if d > driftMaxDelta { driftMaxDelta = d }
            }
            prevDrift = s
            hadPrev = true
        }
        // Emisor ligeramente más rápido (~+1% cada 3 bloques para forzar compensación real).
        let extra = (blockIdx % 3 == 0) ? 1036 : 1024
        driftBuf.push(sine(frames: extra, amp: 0.4))
    }
    expect(driftMaxDelta < 0.05, "compensación de deriva de reloj sin clics (delta máx \(driftMaxDelta))")
    expect(driftBuf.availableFrames >= 1024 && driftBuf.availableFrames <= 6144, "deriva controlada dentro del colchón (\(driftBuf.availableFrames))")

    // 4. YouTubeAutoMaster cruzando el umbral -36 dBFS (0.015) sin escalón de ganancia.
    let master = YouTubeAutoMaster()
    var prevMaster: Float = 0
    var maxMasterDelta: Float = 0
    var masterPhase = 0
    for blockIdx in 0..<80 {
        // Sube gradualmente de 0.002 a 0.08 atravesando 0.015 muchas veces.
        let amp: Float = 0.002 + Float(blockIdx) * 0.001
        var block = [Float](repeating: 0, count: 2048)
        for i in 0..<1024 {
            let s = Float(sin(2.0 * Double.pi * 300.0 * Double(masterPhase) / sr)) * amp
            masterPhase += 1
            block[i * 2] = s
            block[i * 2 + 1] = s
        }
        master.process(&block)
        for i in 0..<1024 {
            let s = block[i * 2]
            if blockIdx > 0 || i > 0 {
                let d = abs(s - prevMaster)
                if d > maxMasterDelta { maxMasterDelta = d }
            }
            prevMaster = s
        }
    }
    expect(maxMasterDelta < 0.02, "AutoMaster cruza el umbral sin salto ni clic (delta máx \(maxMasterDelta))")

    // 5. StereoResampler 44.1 kHz -> 48 kHz (Capzule / salida Mac a 44.1 kHz) continuo sin chasquidos.
    let resampler = StereoResampler(targetRate: 48_000)
    var srcPhase = 0
    var resampledAll: [Float] = []
    for _ in 0..<20 {
        var in44 = [Float](repeating: 0, count: 512 * 2)
        for i in 0..<512 {
            let s = Float(sin(2.0 * Double.pi * 440.0 * Double(srcPhase) / 44_100.0)) * 0.5
            srcPhase += 1
            in44[i * 2] = s
            in44[i * 2 + 1] = s
        }
        resampledAll.append(contentsOf: resampler.process(in44, sampleRate: 44_100))
    }
    let expectedOutFrames = Int(Double(20 * 512) * 48_000.0 / 44_100.0)
    let actualOutFrames = resampledAll.count / 2
    expect(abs(actualOutFrames - expectedOutFrames) < 128, "resampler 44.1→48 entrega cantidad esperada (\(actualOutFrames) vs \(expectedOutFrames))")
    var maxResampDelta: Float = 0
    if actualOutFrames > 200 {
        for i in 100..<(actualOutFrames - 10) {
            let d = abs(resampledAll[i * 2] - resampledAll[(i - 1) * 2])
            if d > maxResampDelta { maxResampDelta = d }
        }
    }
    expect(maxResampDelta < 0.055, "resampler 44.1→48 continuo entre buffers sin clics (delta máx \(maxResampDelta))")

    // 6. AACEncoder codifica bloques continuos de 1024 cuadros sin fallar.
    let aac = try AACEncoder()
    var encodedCount = 0
    for _ in 0..<10 {
        let block = sine(frames: 1024, amp: 0.4)
        if let pkt = aac.encode(block), !pkt.isEmpty {
            encodedCount += 1
        }
    }
    same(encodedCount, 10, "AACEncoder produce un paquete válido por cada bloque de 1024 cuadros")

    // 7. LockFreeAudioRing SPSC concurrente: 150 000 cuadros en ráfagas irregulares con cero pérdida ni corrupción.
    let spsc = LockFreeAudioRing(capacityFrames: 16384)
    let spscTotal = 150_000
    let doneSem = DispatchSemaphore(value: 0)
    var spscMismatch = 0
    var spscReadTotal = 0
    DispatchQueue.global(qos: .userInteractive).async {
        let sizes = [64, 128, 333, 512, 777, 1024]
        var written = 0
        var idx = 0
        var tmp = [Float](repeating: 0, count: 1024 * 2)
        while written < spscTotal {
            let chunk = min(sizes[idx % sizes.count], spscTotal - written)
            idx += 1
            for i in 0..<chunk {
                let v = Float((written + i) % 997) / 1000.0
                tmp[i * 2] = v
                tmp[i * 2 + 1] = -v
            }
            var off = 0
            while off < chunk {
                let n = tmp.withUnsafeBufferPointer { buf in
                    spsc.write(buf.baseAddress!.advanced(by: off * 2), frames: chunk - off)
                }
                if n > 0 {
                    off += n
                } else {
                    Thread.sleep(forTimeInterval: 0.0002)
                }
            }
            written += chunk
        }
        doneSem.signal()
    }
    let drainSizes = [256, 512, 384, 1024]
    var drainTmp = [Float](repeating: 0, count: 1024 * 2)
    var dIdx = 0
    while spscReadTotal < spscTotal {
        let want = min(drainSizes[dIdx % drainSizes.count], spscTotal - spscReadTotal)
        dIdx += 1
        let got = drainTmp.withUnsafeMutableBufferPointer { dst in
            spsc.read(into: dst.baseAddress!, maxFrames: want)
        }
        if got == 0 {
            Thread.sleep(forTimeInterval: 0.0002)
            continue
        }
        for i in 0..<got {
            let expected = Float((spscReadTotal + i) % 997) / 1000.0
            if abs(drainTmp[i * 2] - expected) > 1e-6 || abs(drainTmp[i * 2 + 1] + expected) > 1e-6 {
                spscMismatch += 1
            }
        }
        spscReadTotal += got
    }
    _ = doneSem.wait(timeout: .now() + 5)
    same(spscMismatch, 0, "LockFreeAudioRing SPSC concurrente sin corrupción")
    same(spscReadTotal, spscTotal, "LockFreeAudioRing SPSC entrega todos los cuadros")

    // 8. Anti-falso-underrun: con step > 1.0 y caída súbita a 1024 o 1016 cuadros, cero cortes ni silencios.
    let guardBuf = AudioChannelBuffer(capacityFrames: 16384, targetFrames: 3072, maxFrames: 9216, fadeInFrames: 192)
    guardBuf.push(sine(frames: 5120, amp: 0.5))
    var prevGuard: Float = 0
    var maxGuardDelta: Float = 0
    var guardStarted = false
    // Drenamos hasta acercarnos exactamente a 1024 cuadros (antes esto fallaba por minRequired > 1024).
    for _ in 0..<4 {
        let out = guardBuf.read(frames: 1024)
        for i in 0..<1024 {
            let s = out[i * 2]
            if guardStarted {
                maxGuardDelta = max(maxGuardDelta, abs(s - prevGuard))
            }
            prevGuard = s
            guardStarted = true
        }
    }
    // Ahora empujamos solo lo justo para quedar en 1016 cuadros (micro-faltante de 8 cuadros = 0,16 ms).
    let toReach1016 = max(0, 1016 - guardBuf.availableFrames)
    if toReach1016 > 0 { guardBuf.push(sine(frames: toReach1016, amp: 0.5)) }
    let microOut = guardBuf.read(frames: 1024)
    for i in 0..<1024 {
        let s = microOut[i * 2]
        maxGuardDelta = max(maxGuardDelta, abs(s - prevGuard))
        prevGuard = s
    }
    same(guardBuf.underrunCount, 0, "micro-faltante y borde de 1024 cuadros no dispara underrun")
    expect(maxGuardDelta < 0.06, "micro-estiramiento sin clic (delta máx \(maxGuardDelta))")

    // 9. Ráfagas pesadas de 65 ms + deriva +500 ppm durante 400 paquetes: el control elástico absorbe sin saltar.
    let elasticBuf = AudioChannelBuffer(capacityFrames: 16384, targetFrames: 3072, maxFrames: 9216, fadeInFrames: 192)
    elasticBuf.push(sine(frames: 3072, amp: 0.45))
    var prevElastic: Float = 0
    var maxElasticDelta: Float = 0
    for blockIdx in 0..<400 {
        // Cada 80 bloques entra una ráfaga de +3072 cuadros (64 ms acumulados) y se pausa el bloque previo.
        if blockIdx % 80 == 39 {
            // pausa de 1 tick (jitter de USB/CPU)
        } else if blockIdx % 80 == 40 {
            elasticBuf.push(sine(frames: 2048, amp: 0.45))
        } else if blockIdx % 80 == 60 {
            elasticBuf.push(sine(frames: 3072, amp: 0.45))
        } else if blockIdx % 80 == 61 || blockIdx % 80 == 62 {
            // nada: la ráfaga llegó junta
        } else {
            let driftExtra = (blockIdx % 2 == 0) ? 1025 : 1024
            elasticBuf.push(sine(frames: driftExtra, amp: 0.45))
        }
        let out = elasticBuf.read(frames: 1024)
        for i in 0..<1024 {
            let s = out[i * 2]
            if blockIdx > 0 || i > 0 {
                maxElasticDelta = max(maxElasticDelta, abs(s - prevElastic))
            }
            prevElastic = s
        }
    }
    same(elasticBuf.underrunCount, 0, "control elástico con ráfagas de 64 ms: cero underruns")
    same(elasticBuf.overflowJumpCount, 0, "control elástico con ráfagas de 64 ms: cero saltones de overflow")
    expect(maxElasticDelta < 0.055, "Catmull-Rom bajo ráfagas y deriva sin clics (delta máx \(maxElasticDelta))")

    // 10. Recuperación rápida tras underrun real: retoma a medio colchón (1536) en vez de esperar 3072.
    let fastRec = AudioChannelBuffer(capacityFrames: 16384, targetFrames: 3072, maxFrames: 9216, fadeInFrames: 192)
    fastRec.push(sine(frames: 3072, amp: 0.5))
    _ = fastRec.read(frames: 1024)
    _ = fastRec.read(frames: 1024)
    _ = fastRec.read(frames: 1024)
    _ = fastRec.read(frames: 1024) // underrun real (0 cuadros)
    same(fastRec.underrunCount, 1, "registra el underrun real")
    fastRec.push(sine(frames: 1536, amp: 0.5))
    let resumed = fastRec.read(frames: 1024)
    var resumedPeak: Float = 0
    for s in resumed { resumedPeak = max(resumedPeak, abs(s)) }
    expect(resumedPeak > 0.1, "retoma el audio apenas llegan 1536 cuadros sin silenciar 64 ms")
}

func mediaAndOrder() throws {
    // 1. Pila estilo OBS (SceneSourceStack)
    let imgID = UUID()
    let vidID = UUID()
    let bgID = UUID()
    let orphanID = UUID()
    let img = SceneMediaSource(id: imgID, name: "Foto", kind: .image, path: "/tmp/a.png", placement: .besideRight, aspectRatio: 1.5)
    let vid = SceneMediaSource(id: vidID, name: "Clip", kind: .video, path: "/tmp/b.mp4", placement: .besideLeft, aspectRatio: 16.0 / 9.0)
    let bg = SceneMediaSource(id: bgID, name: "Fondo", kind: .video, path: "/tmp/bg.mp4", placement: .background, aspectRatio: 16.0 / 9.0)

    let normalized = SceneSourceStack.normalized(
        order: [.media(orphanID), .camera, .camera, .banner],
        mediaSources: [img, vid, bg]
    )
    expect(!normalized.contains(.media(orphanID)), "descarta medios eliminados del orden")
    same(Set(normalized).count, normalized.count, "sin capas duplicadas")
    expect(normalized.contains(.media(imgID)) && normalized.contains(.media(vidID)) && normalized.contains(.media(bgID)), "incluye todos los medios activos")
    expect(SceneSourceStack.isAboveCamera(.media(imgID), in: normalized), "imagen al lado entra sobre la cámara")
    expect(!SceneSourceStack.isAboveCamera(.media(bgID), in: normalized), "medio de fondo entra debajo de la cámara")

    var stack = SceneSourceStack.normalized(order: [], mediaSources: [img, vid])
    let topBefore = stack[0]
    expect(!SceneSourceStack.canMove(topBefore, by: -1, in: stack), "la capa superior no sube más")
    expect(SceneSourceStack.canMove(topBefore, by: 1, in: stack), "la capa superior puede bajar")
    stack = SceneSourceStack.move(topBefore, by: 1, in: stack)
    same(stack[1], topBefore, "bajar intercambia con la capa siguiente")
    stack = SceneSourceStack.moveBelowCamera(.media(imgID), in: stack)
    expect(!SceneSourceStack.isAboveCamera(.media(imgID), in: stack), "enviar detrás de cámara queda abajo de cámara")
    stack = SceneSourceStack.moveAboveCamera(.media(imgID), in: stack)
    expect(SceneSourceStack.isAboveCamera(.media(imgID), in: stack), "subir sobre cámara la deja arriba de cámara")
    stack = SceneSourceStack.moveToFront(.media(imgID), in: stack)
    same(stack.first, .media(imgID), "traer al frente la deja en índice 0")
    same(SceneSourceStack.backToFront(order: stack, mediaSources: [img, vid]).last, .media(imgID), "backToFront pinta el frente al final")

    // 2. Compatibilidad hacia atrás en Codable + ida y vuelta
    let legacySceneJSON = Data(#"{"id":"\#(UUID().uuidString)","name":"Vieja","layout":"Solo Yo (Cámara)"}"#.utf8)
    let legacyScene = try JSONDecoder().decode(StudioSceneItem.self, from: legacySceneJSON)
    expect(legacyScene.mediaSources.isEmpty && legacyScene.sourceOrder.isEmpty, "escena antigua abre sin medios ni orden propio")
    let legacyCfg = try JSONDecoder().decode(ConexCameraConfig.self, from: Data("{}".utf8))
    expect(legacyCfg.mediaSources.isEmpty && legacyCfg.effectiveSourceOrder == SceneLayerID.defaultOrder, "config antigua conserva orden clásico")

    var richScene = StudioSceneItem(name: "Con medios", layout: .chatStage)
    richScene.mediaSources = [img, vid]
    richScene.sourceOrder = stack
    let roundRichScene = try JSONDecoder().decode(StudioSceneItem.self, from: try JSONEncoder().encode(richScene))
    same(roundRichScene.mediaSources, [img, vid], "medios de la escena se guardan y recuperan")
    same(roundRichScene.sourceOrder, stack, "orden OBS de la escena se guarda y recupera")

    var richCfg = ConexCameraConfig()
    richCfg.mediaSources = [img, vid]
    richCfg.sourceOrder = stack
    let roundRichCfg = try JSONDecoder().decode(ConexCameraConfig.self, from: try JSONEncoder().encode(richCfg))
    same(roundRichCfg.mediaSources, [img, vid], "medios en ConexCameraConfig ida y vuelta")
    same(roundRichCfg.sourceOrder, stack, "orden en ConexCameraConfig ida y vuelta")

    // 3. Ubicación automática al lado de la cara (MediaStageLayout)
    same(MediaStageLayout.smartPlacement(for: .soloHost, existing: []), .besideRight, "Solo Yo agrega a la derecha de la cara")
    same(MediaStageLayout.smartPlacement(for: .soloHost, existing: [img]), .besideLeft, "segundo medio en Solo Yo alterna a la izquierda")
    same(MediaStageLayout.smartPlacement(for: .chatStage, existing: []), .besideLeft, "Yo al centro agrega a la izquierda sin tapar cara ni chat")
    same(MediaStageLayout.resolvedRect(for: bg, layout: .soloHost, bannerOn: true), CGRect(x: 0, y: 0, width: 1, height: 1), "fondo llena todo el cuadro")

    let unit = CGRect(x: 0, y: 0, width: 1.0001, height: 1.0001)
    for layout in SceneLayoutKind.allCases {
        for bannerOn in [false, true] {
            for aspect in [16.0 / 9.0, 1.0, 9.0 / 16.0] {
                for preset in [MediaPlacementPreset.besideRight, .besideLeft] {
                    let probeMedia = SceneMediaSource(name: "P", kind: .image, path: "/tmp/p.png", placement: preset, aspectRatio: aspect)
                    let rect = MediaStageLayout.resolvedRect(for: probeMedia, layout: layout, bannerOn: bannerOn)
                    expect(unit.contains(rect) && rect.width > 0.05 && rect.height > 0.05, "medio cabe en \(layout.rawValue) (\(preset.rawValue))")
                    if bannerOn {
                        expect(rect.maxY <= 0.83, "con cintillo el medio no lo tapa en \(layout.rawValue)")
                    }
                }
            }
        }
    }
    let chatLeftRect = MediaStageLayout.resolvedRect(
        for: SceneMediaSource(name: "Izq", kind: .image, path: "/tmp/i.png", placement: .besideLeft, aspectRatio: 16.0 / 9.0),
        layout: .chatStage,
        bannerOn: true
    )
    expect(chatLeftRect.maxX <= 0.34, "en Yo al centro queda a la izquierda de la cámara (\(chatLeftRect.maxX))")

    // 4. SceneRenderPlan (camino rápido vs multi-capa OBS)
    var planCfg = ConexCameraConfig()
    let fastPlan = SceneRenderPlan.build(config: planCfg, hasLegacyBed: false)
    expect(fastPlan.isSingleOverlayPass && fastPlan.belowCamera.isEmpty && !fastPlan.hasBelowBackground, "sin medios usa camino rápido de 1 pasada")

    planCfg.mediaSources = [img, bg]
    planCfg.sourceOrder = [.banner, .media(imgID), .logo, .camera, .media(bgID)]
    let multiPlan = SceneRenderPlan.build(config: planCfg, hasLegacyBed: false)
    expect(!multiPlan.isSingleOverlayPass, "con medios intercalados usa compositor multi-capa")
    expect(multiPlan.hasBelowBackground && multiPlan.hasBelowVisual, "detecta medio de fondo debajo de la cámara")
    same(multiPlan.belowCamera, [.media(bg)], "fondo debajo de cámara en plan")
    // Arriba de cámara (back-to-front): .logo -> .media(img) -> .banner (y capas base restantes)
    let mediaPos = multiPlan.aboveCamera.firstIndex(of: .media(img))
    expect(mediaPos != nil && (mediaPos ?? 0) > 0 && (mediaPos ?? 99) < multiPlan.aboveCamera.count - 1, "medio intercalado divide los gráficos antes y después")

    // 5. MediaProbe (transparencia real vs PNG opaco) + pruebas reales del compositor GPU Metal
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("fresco-media-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    func writePNG(name: String, width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8, transparentCorner: Bool = false) throws -> URL {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let clear = transparentCorner && x < width / 4 && y < height / 4
                bytes[idx + 0] = clear ? 0 : r
                bytes[idx + 1] = clear ? 0 : g
                bytes[idx + 2] = clear ? 0 : b
                bytes[idx + 3] = clear ? 0 : a
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo.rawValue),
              let cg = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            throw NSError(domain: "FrescoCheck", code: 1)
        }
        let url = tmpDir.appendingPathComponent(name)
        try png.write(to: url)
        return url
    }

    func makeNV12(width: Int, height: Int, yValue: UInt8) -> CVPixelBuffer? {
        var buf: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &buf) == kCVReturnSuccess,
              let buf else { return nil }
        CVPixelBufferLockBaseAddress(buf, [])
        if let y = CVPixelBufferGetBaseAddressOfPlane(buf, 0) {
            memset(y, Int32(yValue), CVPixelBufferGetBytesPerRowOfPlane(buf, 0) * CVPixelBufferGetHeightOfPlane(buf, 0))
        }
        if let uv = CVPixelBufferGetBaseAddressOfPlane(buf, 1) {
            memset(uv, 128, CVPixelBufferGetBytesPerRowOfPlane(buf, 1) * CVPixelBufferGetHeightOfPlane(buf, 1))
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        return buf
    }

    let brightPNG = try writePNG(name: "bright.png", width: 160, height: 90, r: 245, g: 245, b: 245, a: 255)
    let cutoutPNG = try writePNG(name: "cutout.png", width: 120, height: 120, r: 240, g: 240, b: 240, a: 255, transparentCorner: true)

    let opaqueInfo = MediaProbe.inspect(url: brightPNG, kind: .image)
    expect(!opaqueInfo.hasTransparency, "PNG opaco no se marca transparente")
    expect(abs(opaqueInfo.aspectRatio - (16.0 / 9.0)) < 0.02, "MediaProbe lee proporción 16:9 (\(opaqueInfo.aspectRatio))")
    let cutoutInfo = MediaProbe.inspect(url: cutoutPNG, kind: .image)
    expect(cutoutInfo.hasTransparency, "PNG con transparencia real sí se detecta")
    expect(abs(cutoutInfo.aspectRatio - 1.0) < 0.02, "MediaProbe lee proporción 1:1")

    // Metal GPU Test A: Imagen al lado de la cara en Solo Yo
    var metalImgCfg = ConexCameraConfig()
    metalImgCfg.sceneLayout = .soloHost
    metalImgCfg.showTurnoOverlay = false
    metalImgCfg.logoVisible = false
    metalImgCfg.showHashtag = false
    metalImgCfg.bannerShowLiveBadge = false
    metalImgCfg.chatStyle.showOnProgram = false
    let rightImg = SceneMediaSource(name: "Blanca", kind: .image, path: brightPNG.path, placement: .besideRight, aspectRatio: 16.0 / 9.0, hasTransparency: false)
    metalImgCfg.mediaSources = [rightImg]
    metalImgCfg.sourceOrder = SceneSourceStack.normalized(order: [], mediaSources: [rightImg])
    let rightRect = MediaStageLayout.resolvedRect(for: rightImg, layout: .soloHost, bannerOn: false)
    let rightSample = rightRect.insetBy(dx: rightRect.width * 0.25, dy: rightRect.height * 0.25)
    if let rightLuma = OverlaySnapshot.metalTestLuma(cameraY: 24, config: metalImgCfg, sampleRegion: rightSample),
       let leftLuma = OverlaySnapshot.metalTestLuma(cameraY: 24, config: metalImgCfg, sampleRegion: CGRect(x: 0.12, y: 0.35, width: 0.2, height: 0.2)) {
        expect(rightLuma > 180, "GPU dibuja la imagen brillante al lado derecho (Y=\(rightLuma))")
        expect(leftLuma < 50, "GPU deja la cámara libre a la izquierda (Y=\(leftLuma))")
    } else {
        expect(false, "compositor Metal produjo cuadro de prueba con imagen")
    }

    // Metal GPU Test B: Video al lado de la cara en Yo al centro (chatStage)
    if let brightVidBuf = makeNV12(width: 160, height: 90, yValue: 224),
       let darkVidBuf = makeNV12(width: 160, height: 90, yValue: 24) {
        var metalVidCfg = metalImgCfg
        metalVidCfg.sceneLayout = .chatStage
        let leftVid = SceneMediaSource(name: "Clip", kind: .video, path: "/tmp/clip.mp4", placement: .besideLeft, aspectRatio: 16.0 / 9.0)
        metalVidCfg.mediaSources = [leftVid]
        metalVidCfg.sourceOrder = SceneSourceStack.normalized(order: [], mediaSources: [leftVid])
        let leftRect = MediaStageLayout.resolvedRect(for: leftVid, layout: .chatStage, bannerOn: false)
        let leftSample = leftRect.insetBy(dx: leftRect.width * 0.25, dy: leftRect.height * 0.25)
        if let vidLuma = OverlaySnapshot.metalTestLuma(cameraY: 24, config: metalVidCfg, videoFrames: [leftVid.id: brightVidBuf], sampleRegion: leftSample),
           let camLuma = OverlaySnapshot.metalTestLuma(cameraY: 24, config: metalVidCfg, videoFrames: [leftVid.id: brightVidBuf], sampleRegion: CGRect(x: 0.44, y: 0.38, width: 0.12, height: 0.22)) {
            expect(vidLuma > 170, "GPU dibuja el video al lado izquierdo en Yo al centro (Y=\(vidLuma))")
            expect(camLuma < 55, "GPU deja tu cara libre al centro (Y=\(camLuma))")
        } else {
            expect(false, "compositor Metal produjo cuadro de prueba con video")
        }

        // Metal GPU Test C: Reordenamiento OBS real (Imagen brillante vs Video oscuro superpuestos)
        var zCfg = metalImgCfg
        zCfg.sceneLayout = .soloHost
        let brightLayer = SceneMediaSource(name: "Brillo", kind: .image, path: brightPNG.path, placement: .custom, x: 0.25, y: 0.20, width: 0.50, height: 0.60, aspectRatio: 16.0 / 9.0, fitMode: .fill, rounded: false)
        let darkLayer = SceneMediaSource(name: "Oscuro", kind: .video, path: "/tmp/dark.mp4", placement: .custom, x: 0.25, y: 0.20, width: 0.50, height: 0.60, aspectRatio: 16.0 / 9.0, fitMode: .fill, rounded: false)
        zCfg.mediaSources = [brightLayer, darkLayer]
        let centerSample = CGRect(x: 0.40, y: 0.40, width: 0.20, height: 0.20)

        zCfg.sourceOrder = [.media(brightLayer.id), .media(darkLayer.id), .camera]
        let brightOnTop = OverlaySnapshot.metalTestLuma(cameraY: 110, config: zCfg, videoFrames: [darkLayer.id: darkVidBuf], sampleRegion: centerSample) ?? -1
        expect(brightOnTop > 180, "orden OBS: imagen arriba tapa al video (Y=\(brightOnTop))")

        zCfg.sourceOrder = [.media(darkLayer.id), .media(brightLayer.id), .camera]
        let darkOnTop = OverlaySnapshot.metalTestLuma(cameraY: 110, config: zCfg, videoFrames: [darkLayer.id: darkVidBuf], sampleRegion: centerSample) ?? 999
        expect(darkOnTop < 55, "orden OBS: al subir el video, tapa a la imagen (Y=\(darkOnTop))")

        // Metal GPU Test D: Video de fondo debajo de la cámara en Solo Yo (cámara pasa a PiP)
        var bgCfg = metalImgCfg
        bgCfg.sceneLayout = .soloHost
        let bgVid = SceneMediaSource(name: "Fondo", kind: .video, path: "/tmp/bg.mp4", placement: .background, aspectRatio: 16.0 / 9.0, fitMode: .fill, rounded: false)
        bgCfg.mediaSources = [bgVid]
        bgCfg.sourceOrder = [.camera, .media(bgVid.id)]
        let pipRegion = CameraCover.region(layout: .soloHost, showTurnoOverlay: false, hasBed: true).rect
        let pipSample = pipRegion.insetBy(dx: pipRegion.width * 0.25, dy: pipRegion.height * 0.25)
        let bgLuma = OverlaySnapshot.metalTestLuma(cameraY: 24, config: bgCfg, videoFrames: [bgVid.id: brightVidBuf], sampleRegion: CGRect(x: 0.15, y: 0.25, width: 0.25, height: 0.25)) ?? -1
        let pipLuma = OverlaySnapshot.metalTestLuma(cameraY: 24, config: bgCfg, videoFrames: [bgVid.id: brightVidBuf], sampleRegion: pipSample) ?? 999
        expect(bgLuma > 180, "video detrás de cámara llena el fondo (Y=\(bgLuma))")
        expect(pipLuma < 55, "cámara en primer plano se dibuja encima del fondo en recuadro PiP (Y=\(pipLuma))")
    } else {
        expect(false, "no se pudieron crear cuadros NV12 de prueba")
    }

    // 6. Mesa Radio dinámica (1..4 ventanas + teléfono opcional) y diseño Navegando (mediaBeside)
    same(SceneLayoutKind.mediaBeside.shaderIndex, 12, "diseño Navegando usa shader 12")
    same(ProgramLook.current(layout: .mediaBeside, banner: .laU), .navegando, "mediaBeside corresponde a Navegando")
    let legacyRadioLayout = try JSONDecoder().decode(SceneLayoutKind.self, from: Data(#""Mesa Radio (3 + Teléfono)""#.utf8))
    same(legacyRadioLayout, .radioPanel, "nombre anterior de Mesa Radio sigue decodificando bien")

    for count in 1...4 {
        for showPhone in [false, true] {
            for bannerOn in [false, true] {
                let g = RadioStageLayout.geometry(cameraCount: count, showPhone: showPhone, bannerOn: bannerOn)
                same(g.cameras.count, count, "Mesa Radio \(count) cámaras (tel=\(showPhone))")
                same(g.showPhone, showPhone, "Mesa Radio teléfono=\(showPhone)")
                for i in 0..<g.cameras.count {
                    expect(unit.contains(g.cameras[i]) && g.cameras[i].width > 0.14, "cámara \(i) cabe en Mesa Radio \(count)")
                    if i + 1 < g.cameras.count {
                        expect(g.cameras[i].maxX < g.cameras[i + 1].minX, "cámaras \(i) y \(i+1) no se pisan en Mesa Radio \(count)")
                    }
                    if showPhone {
                        expect(!g.cameras[i].intersects(g.phoneOuter), "cámara \(i) no pisa teléfono en Mesa Radio \(count)")
                    }
                }
                if showPhone {
                    expect(unit.contains(g.phoneOuter) && g.phoneOuter.contains(g.phoneScreen), "teléfono válido en Mesa Radio \(count)")
                }
            }
        }
    }

    for hostRight in [true, false] {
        for bannerOn in [false, true] {
            let nb = MediaBesideLayout.geometry(bannerOn: bannerOn, hostOnRight: hostRight)
            expect(unit.contains(nb.host) && unit.contains(nb.stage), "Navegando cabe dentro del cuadro")
            expect(!nb.host.intersects(nb.stage), "cámara y escenario no se pisan en Navegando")
            if hostRight {
                expect(nb.stage.maxX < nb.host.minX, "en Navegando normal el contenido va a la izquierda y tú a la derecha")
            } else {
                expect(nb.host.maxX < nb.stage.minX, "al invertir Navegando tu cámara pasa a la izquierda")
            }
        }
    }

    var dynCfg = ConexCameraConfig()
    dynCfg.radioCameraCount = 4
    dynCfg.radioShowPhone = false
    dynCfg.mediaBesideHostRight = false
    let dynBack = try JSONDecoder().decode(ConexCameraConfig.self, from: try JSONEncoder().encode(dynCfg))
    same(dynBack.radioCameraCount, 4, "cantidad de ventanas de Mesa Radio se guarda")
    same(dynBack.radioShowPhone, false, "estado del teléfono de Mesa Radio se guarda")
    same(dynBack.mediaBesideHostRight, false, "lado de cámara en Navegando se guarda")

    // Metal GPU Test E: Mesa Radio dinámica (1 ventana sin teléfono + 4 ventanas con teléfono)
    var r1Cfg = metalImgCfg
    r1Cfg.sceneLayout = .radioPanel
    r1Cfg.radioCameraCount = 1
    r1Cfg.radioShowPhone = false
    let r1Center = OverlaySnapshot.metalTestLuma(cameraY: 210, config: r1Cfg, sampleRegion: CGRect(x: 0.42, y: 0.35, width: 0.16, height: 0.20)) ?? -1
    expect(r1Center > 170, "GPU Mesa Radio 1 ventana dibuja cámara protagonista al centro (Y=\(r1Center))")

    var r4Cfg = metalImgCfg
    r4Cfg.sceneLayout = .radioPanel
    r4Cfg.radioCameraCount = 4
    r4Cfg.radioShowPhone = true
    let r4Geo = RadioStageLayout.geometry(cameraCount: 4, showPhone: true, bannerOn: false)
    let r4HostLuma = OverlaySnapshot.metalTestLuma(cameraY: 210, config: r4Cfg, sampleRegion: r4Geo.cameras[0].insetBy(dx: 0.03, dy: 0.12)) ?? -1
    let r4RightLuma = OverlaySnapshot.metalTestLuma(cameraY: 210, config: r4Cfg, sampleRegion: r4Geo.cameras[3].insetBy(dx: 0.03, dy: 0.12)) ?? 999
    expect(r4HostLuma > 165, "GPU Mesa Radio 4 ventanas dibuja tu cámara en ventana 1 (Y=\(r4HostLuma))")
    expect(r4RightLuma < 80, "GPU Mesa Radio 4 ventanas deja ventana 4 en placeholder sin invitado (Y=\(r4RightLuma))")

    // Metal GPU Test F: Diseño Navegando con imagen al lado + invertir izquierda/derecha
    var navGpuCfg = metalImgCfg
    navGpuCfg.sceneLayout = .mediaBeside
    navGpuCfg.mediaBesideHostRight = true
    let navImgSource = SceneMediaSource(name: "Web", kind: .image, path: brightPNG.path, placement: .besideLeft, aspectRatio: 16.0 / 9.0, fitMode: .fill, rounded: false)
    navGpuCfg.mediaSources = [navImgSource]
    navGpuCfg.sourceOrder = SceneSourceStack.normalized(order: [], mediaSources: [navImgSource])
    let navGeoR = MediaBesideLayout.geometry(bannerOn: false, hostOnRight: true)
    let navStageR = OverlaySnapshot.metalTestLuma(cameraY: 24, config: navGpuCfg, sampleRegion: navGeoR.stage.insetBy(dx: 0.15, dy: 0.20)) ?? -1
    let navHostR = OverlaySnapshot.metalTestLuma(cameraY: 24, config: navGpuCfg, sampleRegion: navGeoR.host.insetBy(dx: 0.06, dy: 0.20)) ?? 999
    expect(navStageR > 180, "GPU Navegando dibuja imagen brillante en escenario izquierdo (Y=\(navStageR))")
    expect(navHostR < 60, "GPU Navegando deja tu cámara limpia a la derecha (Y=\(navHostR))")

    navGpuCfg.mediaBesideHostRight = false
    let navGeoL = MediaBesideLayout.geometry(bannerOn: false, hostOnRight: false)
    let navStageL = OverlaySnapshot.metalTestLuma(cameraY: 24, config: navGpuCfg, sampleRegion: navGeoL.stage.insetBy(dx: 0.15, dy: 0.20)) ?? -1
    let navHostL = OverlaySnapshot.metalTestLuma(cameraY: 24, config: navGpuCfg, sampleRegion: navGeoL.host.insetBy(dx: 0.06, dy: 0.20)) ?? 999
    expect(navStageL > 180, "GPU Navegando invertido pasa la imagen a la derecha automáticamente (Y=\(navStageL))")
    expect(navHostL < 60, "GPU Navegando invertido pasa tu cámara a la izquierda (Y=\(navHostL))")
}

do {
    try amf()
    chunks()
    flv()
    targets()
    formats()
    bus()
    try desk()
    lenses()
    meters()
    try sourcesAndScenes()
    styles()
    try audioAntiCrackle()
    try mediaAndOrder()
} catch {
    failures += 1
    fputs("falla: \(error)\n", stderr)
}

if failures == 0 {
    print("protocolo ok")
    Darwin.exit(0)
}
fputs("\(failures) fallas\n", stderr)
Darwin.exit(1)
