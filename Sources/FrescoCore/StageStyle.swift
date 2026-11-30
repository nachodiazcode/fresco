import Foundation

/// Chat tranquilo: en programas con mucha gente el chat pasa tan rápido que no se lee.
/// En pantalla entra un mensaje nuevo cada `interval` segundos; los Super Chats pasan primero
/// y, si se juntan muchos, los más viejos se saltan para que la pantalla nunca quede minutos atrás.
/// El panel sigue mostrando todo: esto es solo para lo que sale al aire.
public struct ChatPacer: Sendable {
    public var interval: Double = 0
    /// Cuántos pueden esperar turno. Los que sobran (los más viejos) no salen.
    public var maxBacklog = 5
    public private(set) var pending = 0

    private var shown: Set<String> = []
    private var handled: Set<String> = []
    private var lastRelease = -Double.infinity

    public init(interval: Double = 0) {
        self.interval = interval
    }

    /// `candidates`: los mensajes que podrían salir, del más viejo al más nuevo. Devuelve los que ya salieron.
    public mutating func update(_ candidates: [ChatOverlayLine], now: Double) -> [ChatOverlayLine] {
        let ids = Set(candidates.map(\.id))
        shown.formIntersection(ids)
        handled.formIntersection(ids)
        guard interval > 0 else {
            shown = ids
            handled = ids
            pending = 0
            return candidates
        }
        var waiting = candidates.filter { !handled.contains($0.id) }
        if waiting.count > maxBacklog {
            for old in waiting.prefix(waiting.count - maxBacklog) {
                handled.insert(old.id)
            }
            waiting = Array(waiting.suffix(maxBacklog))
        }
        if !waiting.isEmpty, now - lastRelease >= interval {
            let next = waiting.first(where: { $0.role == .superChat || !$0.superAmount.isEmpty }) ?? waiting[0]
            shown.insert(next.id)
            handled.insert(next.id)
            lastRelease = now
            waiting.removeAll { $0.id == next.id }
        }
        pending = waiting.count
        return candidates.filter { shown.contains($0.id) }
    }

    /// Segundos hasta que pueda salir el siguiente.
    public func wait(now: Double) -> Double {
        max(0.05, interval - (now - lastRelease))
    }
}

/// El nombre del programa en el letrero de "Yo al centro": renglones grandes y conectores chicos.
public enum StageTitle {
    public static func lines(_ text: String) -> [String] {
        let manual = text
            .uppercased()
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard manual.count == 1, let only = manual.first, only.count > 12 else { return Array(manual.prefix(4)) }
        // Una sola línea larga: se parte por palabras, dejando chicas las palabras cortas del medio.
        let words = only.split(separator: " ").map(String.init)
        var out: [String] = []
        var current = ""
        for word in words {
            let joined = current.isEmpty ? word : current + " " + word
            if joined.count > 10, !current.isEmpty {
                out.append(current)
                current = word
            } else {
                current = joined
            }
        }
        if !current.isEmpty { out.append(current) }
        return Array(out.prefix(4))
    }

    /// "DEL", "PERO AL": van chicos, en una etiqueta aparte.
    public static func isConnector(_ line: String) -> Bool {
        line.count <= 7 && line.split(separator: " ").allSatisfy { $0.count <= 4 }
    }
}

/// Títulos que rotan en el cintillo, como en Turno: cada tantos segundos entra el siguiente,
/// con el viejo saliendo hacia la izquierda y las letras del nuevo entrando de lado una tras otra.
/// Todo sale de la hora: no hay estado que se pueda desordenar entre la previa y el directo.
public enum HeadlineCycle {
    /// Lo que dura la animación de cambio.
    public static let transition: Double = 0.8
    /// Cuadros por segundo de la animación (los gráficos se redibujan solo mientras dura).
    public static let animationFPS: Double = 30

    public struct State: Equatable, Sendable {
        public var current: String
        public var previous: String?
        /// 0 a 1 mientras entra el título nuevo; 1 cuando ya está quieto.
        public var progress: Double
        public var index: Int
        public var step: Int

        public var animating: Bool { progress < 1 && previous != nil }
    }

    public static func titles(_ config: ConexCameraConfig) -> [String] {
        var seen = Set<String>()
        return ([config.turnoHeadline] + config.headlineRotation)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.uppercased()).inserted }
    }

    public static func rotates(_ config: ConexCameraConfig) -> Bool {
        config.headlineSeconds > 0 && titles(config).count > 1
    }

    public static func state(_ config: ConexCameraConfig, now: Double) -> State {
        let list = titles(config)
        guard rotates(config), now.isFinite else {
            return State(current: list.first ?? config.turnoHeadline, previous: nil, progress: 1, index: 0, step: 0)
        }
        let period = Double(max(3, config.headlineSeconds))
        let turn = Int(floor(now / period))
        let index = ((turn % list.count) + list.count) % list.count
        let phase = now - Double(turn) * period
        if phase < transition {
            let previous = list[(index - 1 + list.count) % list.count]
            let progress = phase / transition
            return State(current: list[index], previous: previous, progress: progress, index: index, step: Int(progress * transition * animationFPS))
        }
        return State(current: list[index], previous: nil, progress: 1, index: index, step: 0)
    }

    /// Cuánto entró una letra (0 a 1). Cada letra parte un poco después que la anterior.
    public static func letterProgress(_ progress: Double, index: Int, count: Int) -> Double {
        let start = 0.22 + 0.48 * Double(index) / Double(max(1, count))
        let local = min(1, max(0, (progress - start) / 0.30))
        return 1 - pow(1 - local, 3)
    }
}

/// Números como se escriben en Chile: 1.234 y 524.734.
public enum StageNumbers {
    public static func format(_ value: Int) -> String {
        let digits = String(abs(value))
        var out = ""
        for (index, char) in digits.reversed().enumerated() {
            if index > 0 && index % 3 == 0 { out.append(".") }
            out.append(char)
        }
        return (value < 0 ? "-" : "") + String(out.reversed())
    }
}

/// Medidas del cintillo "Sendero inclinado". Todo cabe en el mismo alto que el cintillo recto,
/// así el comentario destacado, «Ahora suena» y los recuadros no se mueven.
public enum SlantedBanner {
    public struct Geometry: Equatable, Sendable {
        public var name: CGRect
        public var bar: CGRect
        public var corner: CGRect
    }

    public static func geometry(width W: CGFloat, barY: CGFloat, barH: CGFloat, scale: CGFloat) -> Geometry {
        let skew = 24 * scale
        let nameW = min(W * 0.21, 400 * scale)
        let name = CGRect(x: 18 * scale, y: barY + 4 * scale, width: nameW, height: barH - 4 * scale)
        let cornerW = min(W * 0.17, 330 * scale)
        let low = barY + 12 * scale
        let high = barY + barH - 10 * scale
        let corner = CGRect(x: W - 18 * scale - cornerW, y: low, width: cornerW, height: high - low)
        let barX = name.maxX - skew - 10 * scale
        let bar = CGRect(x: barX, y: low, width: corner.minX + skew + 10 * scale - barX, height: high - low)
        return Geometry(name: name, bar: bar, corner: corner)
    }

    /// El nombre del programa en dos renglones: las palabras cortas se juntan con la siguiente ("DEL CHUNCHO").
    public static func nameLines(_ text: String) -> [String] {
        let lines = StageTitle.lines(text)
        var out: [String] = []
        var carry = ""
        for line in lines {
            if StageTitle.isConnector(line) {
                carry = carry.isEmpty ? line : carry + " " + line
            } else {
                out.append(carry.isEmpty ? line : carry + " " + line)
                carry = ""
            }
        }
        if !carry.isEmpty {
            if out.isEmpty { out.append(carry) } else { out[out.count - 1] += " " + carry }
        }
        return Array(out.prefix(3))
    }
}

/// Encajar un cuadro sin deformarlo: lo más grande que quepa, centrado, en píxeles enteros.
public enum AspectFit {
    public static func rect(content: CGSize, in box: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0, box.width > 0, box.height > 0 else {
            return CGRect(origin: .zero, size: box)
        }
        let scale = min(box.width / content.width, box.height / content.height)
        let width = (content.width * scale).rounded()
        let height = (content.height * scale).rounded()
        return CGRect(x: ((box.width - width) / 2).rounded(), y: ((box.height - height) / 2).rounded(), width: width, height: height)
    }
}

/// Los cinco diseños del programa que se eligen de un clic en "Al aire".
/// Noticiero = cintillo recto con letra de TV; Estadio = "Yo al centro" con el chat;
/// Inclinado = cintillo inclinado; Radio = Mesa Radio dinámica (1–4 cámaras + teléfono);
/// Navegando = contenido grande (navegador, imagen o video) + tú al lado.
public enum ProgramLook: String, CaseIterable, Identifiable, Sendable {
    case noticiero
    case estadio
    case inclinado
    case radio
    case navegando

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .noticiero: return "Noticiero"
        case .estadio: return "Estadio"
        case .inclinado: return "Inclinado"
        case .radio: return "Mesa Radio"
        case .navegando: return "Navegando"
        }
    }

    public var inspiration: String {
        switch self {
        case .noticiero: return "como Turno"
        case .estadio: return "como Balong"
        case .inclinado: return "como Picado"
        case .radio: return "1–4 + teléfono"
        case .navegando: return "tú + web, foto o video"
        }
    }

    public static func current(layout: SceneLayoutKind, banner: TVBannerStyle) -> ProgramLook {
        if layout == .mediaBeside { return .navegando }
        if layout == .radioPanel { return .radio }
        if layout == .chatStage { return .estadio }
        return banner == .sendero ? .inclinado : .noticiero
    }

    /// Diseño de escena y estilo de cintillo para este look, cambiando lo mínimo.
    public func applied(layout: SceneLayoutKind, banner: TVBannerStyle) -> (layout: SceneLayoutKind, banner: TVBannerStyle) {
        switch self {
        case .estadio:
            return (.chatStage, banner)
        case .radio:
            return (.radioPanel, banner)
        case .navegando:
            return (.mediaBeside, banner)
        case .noticiero:
            let next = (layout == .chatStage || layout == .radioPanel || layout == .mediaBeside) ? .soloHost : layout
            return (next, banner == .sendero ? .laU : banner)
        case .inclinado:
            let next = (layout == .chatStage || layout == .radioPanel || layout == .mediaBeside) ? .soloHost : layout
            return (next, .sendero)
        }
    }
}

/// Medidas normalizadas (UV 0..1 con y = 0 arriba) del escenario "Mesa Radio" dinámica (1 a 4 cámaras + teléfono opcional).
/// Compartidas entre el shader Metal, los gráficos CoreGraphics y CameraCover.
public enum RadioStageLayout {
    public struct Geometry: Equatable, Sendable {
        public var cameras: [CGRect]
        public var phoneOuter: CGRect
        public var phoneScreen: CGRect
        public var showPhone: Bool
        public var cardCornerY: CGFloat
        public var phoneScreenCornerY: CGFloat

        public var host: CGRect { cameras.first ?? .zero }
        public var guest1: CGRect { cameras.count > 1 ? cameras[1] : .zero }
        public var guest2: CGRect { cameras.count > 2 ? cameras[2] : .zero }
        public var guest3: CGRect { cameras.count > 3 ? cameras[3] : .zero }
    }

    private static func uv(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> CGRect {
        CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }

    public static func geometry(bannerOn: Bool) -> Geometry {
        geometry(cameraCount: 3, showPhone: true, bannerOn: bannerOn)
    }

    public static func geometry(cameraCount: Int, showPhone: Bool, bannerOn: Bool) -> Geometry {
        let count = max(1, min(4, cameraCount))
        let cardTop: CGFloat = bannerOn ? 0.056 : 0.066
        let cardBot: CGFloat = bannerOn ? 0.718 : 0.808
        let phoneTop: CGFloat = bannerOn ? 0.010 : 0.008
        let phoneBot: CGFloat = bannerOn ? 0.844 : 0.992
        let screenTop: CGFloat = bannerOn ? 0.025 : 0.024
        let screenBot: CGFloat = bannerOn ? 0.829 : 0.976
        let cardR: CGFloat = 24.0 / 1080.0
        let phoneR: CGFloat = 36.0 / 1080.0

        if showPhone {
            switch count {
            case 1:
                return Geometry(
                    cameras: [uv(0.036, cardTop, 0.620, cardBot)],
                    phoneOuter: uv(0.646, phoneTop, 0.958, phoneBot),
                    phoneScreen: uv(0.658, screenTop, 0.946, screenBot),
                    showPhone: true,
                    cardCornerY: cardR,
                    phoneScreenCornerY: phoneR
                )
            case 2:
                return Geometry(
                    cameras: [
                        uv(0.022, cardTop, 0.324, cardBot),
                        uv(0.676, cardTop, 0.978, cardBot),
                    ],
                    phoneOuter: uv(0.344, phoneTop, 0.656, phoneBot),
                    phoneScreen: uv(0.356, screenTop, 0.644, screenBot),
                    showPhone: true,
                    cardCornerY: cardR,
                    phoneScreenCornerY: phoneR
                )
            case 4:
                return Geometry(
                    cameras: [
                        uv(0.014, cardTop, 0.186, cardBot),
                        uv(0.196, cardTop, 0.368, cardBot),
                        uv(0.632, cardTop, 0.804, cardBot),
                        uv(0.814, cardTop, 0.986, cardBot),
                    ],
                    phoneOuter: uv(0.378, phoneTop, 0.622, phoneBot),
                    phoneScreen: uv(0.388, screenTop, 0.612, screenBot),
                    showPhone: true,
                    cardCornerY: cardR,
                    phoneScreenCornerY: 30.0 / 1080.0
                )
            default:
                // Clásico 3 + teléfono (Balong Radio)
                return Geometry(
                    cameras: [
                        uv(0.018, cardTop, 0.224, cardBot),
                        uv(0.234, cardTop, 0.440, cardBot),
                        uv(0.776, cardTop, 0.982, cardBot),
                    ],
                    phoneOuter: uv(0.452, phoneTop, 0.764, phoneBot),
                    phoneScreen: uv(0.464, screenTop, 0.752, screenBot),
                    showPhone: true,
                    cardCornerY: cardR,
                    phoneScreenCornerY: phoneR
                )
            }
        } else {
            let cameras: [CGRect]
            switch count {
            case 1:
                cameras = [uv(0.110, cardTop, 0.890, cardBot)]
            case 2:
                cameras = [
                    uv(0.024, cardTop, 0.492, cardBot),
                    uv(0.508, cardTop, 0.976, cardBot),
                ]
            case 4:
                cameras = [
                    uv(0.018, cardTop, 0.249, cardBot),
                    uv(0.262, cardTop, 0.493, cardBot),
                    uv(0.507, cardTop, 0.738, cardBot),
                    uv(0.751, cardTop, 0.982, cardBot),
                ]
            default:
                cameras = [
                    uv(0.020, cardTop, 0.330, cardBot),
                    uv(0.345, cardTop, 0.655, cardBot),
                    uv(0.670, cardTop, 0.980, cardBot),
                ]
            }
            return Geometry(
                cameras: cameras,
                phoneOuter: .zero,
                phoneScreen: .zero,
                showPhone: false,
                cardCornerY: cardR,
                phoneScreenCornerY: phoneR
            )
        }
    }
}

/// Medidas normalizadas (UV 0..1 con y = 0 arriba) del diseño "Navegando":
/// escenario grande para navegador / imagen / video + cámara del anfitrión al lado.
public enum MediaBesideLayout {
    public struct Geometry: Equatable, Sendable {
        public var host: CGRect
        public var stage: CGRect
        public var cornerY: CGFloat
    }

    public static func geometry(bannerOn: Bool, hostOnRight: Bool = true) -> Geometry {
        let top: CGFloat = bannerOn ? 0.052 : 0.058
        let bot: CGFloat = bannerOn ? 0.822 : 0.935
        let margin: CGFloat = 0.022
        let gap: CGFloat = 0.018
        let hostW: CGFloat = 0.292
        let stageW: CGFloat = 1.0 - margin * 2 - hostW - gap
        let host: CGRect
        let stage: CGRect
        if hostOnRight {
            stage = CGRect(x: margin, y: top, width: stageW, height: bot - top)
            host = CGRect(x: margin + stageW + gap, y: top, width: hostW, height: bot - top)
        } else {
            host = CGRect(x: margin, y: top, width: hostW, height: bot - top)
            stage = CGRect(x: margin + hostW + gap, y: top, width: stageW, height: bot - top)
        }
        return Geometry(host: host, stage: stage, cornerY: 22.0 / 1080.0)
    }
}

/// Cuenta regresiva de la portada: "EMPEZAMOS EN 04:32".
public enum IntroCountdown {
    /// Solo si el directo es dentro de las próximas 24 horas.
    public static func target(scheduled: Bool, start: Date, now: Date) -> Date? {
        let left = start.timeIntervalSince(now)
        return scheduled && left > 0 && left <= 24 * 3600 ? start : nil
    }

    /// "04:32", "1:05:09", o nil cuando ya es la hora.
    public static func text(until target: Date, now: Date) -> String? {
        let left = Int(ceil(target.timeIntervalSince(now)))
        guard left > 0 else { return nil }
        let h = left / 3600
        let m = (left % 3600) / 60
        let s = left % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

/// Medidas de la portada (en píxeles de un cuadro de 1080 de alto).
public enum IntroLayout {
    public static let countdownHeight: CGFloat = 84

    public static func countdownBottom(bannerOn: Bool) -> CGFloat {
        bannerOn ? 168 + 18 : 44
    }

    public static func countdownTop(bannerOn: Bool) -> CGFloat {
        countdownBottom(bannerOn: bannerOn) + countdownHeight
    }
}
