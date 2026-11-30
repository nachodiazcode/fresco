import Foundation

/// Escala de los vúmetros, igual que OBS: de −60 dB abajo a 0 dB arriba, en línea recta.
/// Las marcas se dibujan en su lugar real: un sonido a −30 dB queda justo en la marca "−30".
public enum MeterScale {
    public static let floorDB: Float = -60
    /// Desde aquí el vúmetro se pone amarillo.
    public static let yellowDB: Float = -20
    /// Desde aquí se pone rojo.
    public static let redDB: Float = -9
    public static let ticks: [Float] = [0, -10, -20, -30, -45]

    public static func db(level: Float) -> Float {
        guard level.isFinite, level > 0.001 else { return floorDB }
        return min(0, max(floorDB, 20 * log10(level)))
    }

    /// Altura de 0 a 1 para un valor en dB.
    public static func fraction(db: Float) -> Float {
        let clamped = min(0, max(floorDB, db))
        return (clamped - floorDB) / -floorDB
    }

    /// Altura de 0 a 1 para un nivel lineal (1.0 = 0 dBFS).
    public static func fraction(level: Float) -> Float {
        guard level.isFinite, level > 0.001 else { return 0 }
        return fraction(db: db(level: level))
    }
}

/// La raya de pico de cada vúmetro y su luz de saturación.
/// El pico se queda arriba un rato para que alcances a verlo; la luz roja se queda encendida un poco más.
public struct MeterHold: Equatable, Sendable {
    public static let holdSeconds = 1.5
    public static let clipSeconds = 2.0
    /// Casi 0 dBFS: de aquí para arriba el sonido se rompe.
    public static let clipLevel: Float = 0.98

    public private(set) var peak: Float = 0
    public private(set) var level: Float = 0
    private var peakAt: Double = 0
    private var clipAt: Double = -.infinity
    private var now: Double = 0

    public init() {}

    public mutating func update(level raw: Float, now: Double) {
        let value = raw.isFinite ? max(0, raw) : 0
        level = value
        self.now = now
        if value >= peak || now - peakAt > Self.holdSeconds {
            peak = value
            peakAt = now
        }
        if value >= Self.clipLevel {
            clipAt = now
        }
    }

    public var clipping: Bool { now - clipAt < Self.clipSeconds }

    /// Ya no hay nada que se esté apagando: no hace falta seguir redibujando.
    public var settled: Bool { !clipping && peak <= level }
}

/// Recorrido del fader. Usa una curva (cúbica) para que la parte útil, de −20 a +6 dB, ocupe casi todo el recorrido,
/// en vez de quedar apretada arriba como en un slider lineal.
public enum FaderLaw {
    public static func position(gain: Float, max maxGain: Float) -> Float {
        guard maxGain > 0, gain.isFinite, gain > 0 else { return 0 }
        return min(1, cbrt(gain / maxGain))
    }

    /// Cerca de 0 dB el fader se pega a 0 dB, como un imán.
    public static func gain(position: Float, max maxGain: Float, snapToUnity: Bool = false) -> Float {
        let p = min(1, max(0, position.isFinite ? position : 0))
        var gain = maxGain * p * p * p
        if snapToUnity, maxGain >= 1, gain > 0, abs(20 * log10(gain)) < 0.4 {
            gain = 1
        }
        return gain
    }

    public static func dbText(gain: Float) -> String {
        guard gain.isFinite, gain > 0.001 else { return "-inf dB" }
        let db = 20 * log10(gain)
        return String(format: "%+.1f dB", abs(db) < 0.05 ? 0 : db)
    }
}

/// Micrófonos para hablar que están encendidos pero no se escuchan (silenciados o con el fader abajo).
/// La guitarra no cuenta: es normal silenciarla mientras no tocas.
public enum MicMuteCheck {
    public struct Input: Equatable, Sendable {
        public let id: String
        public let name: String
    }

    public static func muted(audio: ConexStudioAudioConfig, cameraMic: Bool, macMic: Bool) -> [Input] {
        var out: [Input] = []
        if cameraMic, silent(audio.voiceMuted, audio.voiceGain) {
            out.append(Input(id: "voice", name: audio.um2Mode ? "Voz" : "Mic cámara"))
        }
        if macMic, silent(audio.macMicMuted, audio.macMicGain) {
            out.append(Input(id: "macMic", name: "Mic Mac"))
        }
        return out
    }

    /// Vuelve a encender lo silenciado. Si el fader estaba abajo del todo, lo deja en 0 dB.
    public static func unmute(_ audio: inout ConexStudioAudioConfig, cameraMic: Bool, macMic: Bool) {
        for input in muted(audio: audio, cameraMic: cameraMic, macMic: macMic) {
            switch input.id {
            case "voice":
                audio.voiceMuted = false
                if audio.voiceGain <= 0.001 { audio.voiceGain = 1 }
            case "macMic":
                audio.macMicMuted = false
                if audio.macMicGain <= 0.001 { audio.macMicGain = 1 }
            default:
                break
            }
        }
    }

    /// "Voz", "Voz y Mic Mac".
    public static func phrase(_ inputs: [Input]) -> String {
        let names = inputs.map(\.name)
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " y " + names[names.count - 1]
    }

    private static func silent(_ muted: Bool, _ gain: Float) -> Bool {
        muted || !(gain > 0.001)
    }
}
