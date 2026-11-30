import CommonCrypto
import Foundation

// MARK: - Comentarios

public enum ChatAuthorRole: String, Codable, Sendable {
    case viewer
    case member
    case moderator
    case owner
    case superChat
}

public enum ChatPlatform: String, Codable, Sendable {
    case youtube
    case twitch
}

public struct ChatOverlayLine: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var author: String
    public var text: String
    public var role: ChatAuthorRole
    public var superAmount: String
    public var platform: ChatPlatform

    public init(
        id: String,
        author: String,
        text: String,
        role: ChatAuthorRole,
        superAmount: String = "",
        platform: ChatPlatform = .youtube
    ) {
        self.id = id
        self.author = author
        self.text = text
        self.role = role
        self.superAmount = superAmount
        self.platform = platform
    }
}

public enum ChatFrameStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case classic = "Clásico"
    case cyan = "Neón cian"
    case magenta = "Neón magenta"
    case red = "Neón rojo"
    case column = "Columna roja"

    public var id: String { rawValue }
}

public enum ChatDockCorner: String, Codable, CaseIterable, Identifiable, Sendable {
    case bottomLeft = "Abajo izquierda"
    case bottomRight = "Abajo derecha"
    case topLeft = "Arriba izquierda"
    case topRight = "Arriba derecha"

    public var id: String { rawValue }
}

public struct YouTubeChatStyle: Codable, Equatable, Sendable {
    public var showOnProgram: Bool
    public var corner: ChatDockCorner
    public var maxLines: Int
    public var opacity: Float
    public var showRoles: Bool
    public var hideCommands: Bool
    public var onlySuper: Bool
    public var fontScale: Float
    public var blockedWords: String
    public var frame: ChatFrameStyle
    /// Solo YouTube: el chat de Twitch no entra ni se dibuja.
    public var youtubeOnly: Bool
    /// Segundos que dura un comentario destacado. 0 = hasta que lo quites.
    public var featuredSeconds: Int
    /// Chat tranquilo: en pantalla entra un mensaje nuevo cada tantos segundos. 0 = todos al tiro.
    public var paceSeconds: Int

    public init(
        showOnProgram: Bool = false,
        corner: ChatDockCorner = .bottomRight,
        maxLines: Int = 4,
        opacity: Float = 0.88,
        showRoles: Bool = true,
        hideCommands: Bool = true,
        onlySuper: Bool = false,
        fontScale: Float = 1,
        blockedWords: String = "",
        frame: ChatFrameStyle = .classic,
        youtubeOnly: Bool = true,
        featuredSeconds: Int = 0,
        paceSeconds: Int = 3
    ) {
        self.youtubeOnly = youtubeOnly
        self.featuredSeconds = featuredSeconds
        self.paceSeconds = paceSeconds
        self.showOnProgram = showOnProgram
        self.corner = corner
        self.maxLines = maxLines
        self.opacity = opacity
        self.showRoles = showRoles
        self.hideCommands = hideCommands
        self.onlySuper = onlySuper
        self.fontScale = fontScale
        self.blockedWords = blockedWords
        self.frame = frame
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = YouTubeChatStyle()
        showOnProgram = try c.decodeIfPresent(Bool.self, forKey: .showOnProgram) ?? base.showOnProgram
        corner = try c.decodeIfPresent(ChatDockCorner.self, forKey: .corner) ?? base.corner
        maxLines = try c.decodeIfPresent(Int.self, forKey: .maxLines) ?? base.maxLines
        opacity = try c.decodeIfPresent(Float.self, forKey: .opacity) ?? base.opacity
        showRoles = try c.decodeIfPresent(Bool.self, forKey: .showRoles) ?? base.showRoles
        hideCommands = try c.decodeIfPresent(Bool.self, forKey: .hideCommands) ?? base.hideCommands
        onlySuper = try c.decodeIfPresent(Bool.self, forKey: .onlySuper) ?? base.onlySuper
        fontScale = try c.decodeIfPresent(Float.self, forKey: .fontScale) ?? base.fontScale
        blockedWords = try c.decodeIfPresent(String.self, forKey: .blockedWords) ?? base.blockedWords
        frame = try c.decodeIfPresent(ChatFrameStyle.self, forKey: .frame) ?? base.frame
        youtubeOnly = try c.decodeIfPresent(Bool.self, forKey: .youtubeOnly) ?? base.youtubeOnly
        featuredSeconds = max(0, try c.decodeIfPresent(Int.self, forKey: .featuredSeconds) ?? base.featuredSeconds)
        paceSeconds = max(0, try c.decodeIfPresent(Int.self, forKey: .paceSeconds) ?? base.paceSeconds)
    }
}

public enum YouTubeChatFilter {
    public static func accepts(_ line: ChatOverlayLine, style: YouTubeChatStyle) -> Bool {
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if style.youtubeOnly && line.platform != .youtube { return false }
        if style.onlySuper && line.role != .superChat && line.superAmount.isEmpty { return false }
        if style.hideCommands && text.hasPrefix("!") { return false }
        let blocked = style.blockedWords
            .split { $0 == "," || $0 == "\n" || $0 == ";" }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        if blocked.isEmpty { return true }
        let hay = (line.author + " " + text).lowercased()
        return !blocked.contains { hay.contains($0) }
    }

    /// Duraciones que ofrece el panel para el comentario destacado. 0 = hasta que lo quites.
    public static let featuredDurations = [0, 15, 30, 60]

    /// Clic en un comentario: si ya está en pantalla se quita, si no, entra en su lugar.
    public static func toggleFeatured(current: ChatOverlayLine?, picked: ChatOverlayLine) -> ChatOverlayLine? {
        if current?.id == picked.id { return nil }
        let text = picked.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? current : picked
    }

    /// Las últimas N que sí se pintan. El orden queda del más viejo al más nuevo.
    public static func programLines(_ lines: [ChatOverlayLine], style: YouTubeChatStyle) -> [ChatOverlayLine] {
        let kept = lines.filter { accepts($0, style: style) }
        let n = min(6, max(1, style.maxLines))
        return Array(kept.suffix(n))
    }
}

public enum TwitchIRC {
    public struct Message: Equatable, Sendable {
        public var id: String
        public var channel: String
        public var author: String
        public var text: String
        public var role: ChatAuthorRole
        public var bits: String
    }

    /// Login de un canal. Acepta el nombre, @nombre o la URL de Twitch.
    public static func login(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let site = text.range(of: "twitch.tv/") {
            text = String(text[site.upperBound...])
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "@/"))
        let head = text.split(separator: "/").first.map(String.init) ?? ""
        return isLogin(head) ? head : ""
    }

    public static func isLogin(_ name: String) -> Bool {
        let ok = name.count >= 3 && name.count <= 25
        return ok && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// Un PRIVMSG de Twitch IRC. Nil si la línea es PING, JOIN u otra cosa.
    public static func privmsg(_ raw: String) -> Message? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !line.hasPrefix("PING") else { return nil }
        var tags: [String: String] = [:]
        var body = line
        if body.hasPrefix("@") {
            guard let space = body.firstIndex(of: " ") else { return nil }
            let tagPart = body[body.index(after: body.startIndex)..<space]
            body = String(body[body.index(after: space)...])
            for pair in tagPart.split(separator: ";") {
                let bits = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard bits.count == 2 else { continue }
                tags[String(bits[0])] = unescape(String(bits[1]))
            }
        }
        guard let range = body.range(of: " PRIVMSG #") else { return nil }
        let tail = body[range.upperBound...]
        guard let space = tail.firstIndex(of: " ") else { return nil }
        let channel = String(tail[..<space]).lowercased()
        guard isLogin(channel) else { return nil }
        var text = String(tail[tail.index(after: space)...])
        if text.hasPrefix(":") { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let named = tags["display-name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let author = named.isEmpty ? nick(in: body) : named
        guard !author.isEmpty else { return nil }
        let badges = tags["badges"] ?? ""
        let bits = tags["bits"] ?? ""
        let role: ChatAuthorRole
        if !bits.isEmpty {
            role = .superChat
        } else if badges.contains("broadcaster/") {
            role = .owner
        } else if badges.contains("moderator/") {
            role = .moderator
        } else if badges.contains("subscriber/") || badges.contains("founder/") || badges.contains("vip/") {
            role = .member
        } else {
            role = .viewer
        }
        let id = tags["id"].map { "tw-\($0)" } ?? "tw-\(channel)-\(author)-\(text)"
        return Message(id: id, channel: channel, author: author, text: text, role: role, bits: bits)
    }

    private static func nick(in body: String) -> String {
        guard body.hasPrefix(":") else { return "" }
        let rest = body.dropFirst()
        let end = rest.firstIndex(of: "!") ?? rest.firstIndex(of: " ") ?? rest.endIndex
        return String(rest[..<end])
    }

    private static func unescape(_ raw: String) -> String {
        var out = ""
        var escaped = false
        for ch in raw {
            if escaped {
                switch ch {
                case "s": out.append(" ")
                case ":": out.append(";")
                case "\\": out.append("\\")
                case "r": out.append("\r")
                case "n": out.append("\n")
                default: out.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                out.append(ch)
            }
        }
        return out
    }
}

// MARK: - Invitados

public struct GuestSeat: Identifiable, Equatable, Sendable {
    public var id: Int
    public var name: String
    public var sourceID: String
    public var linked: Bool

    public init(id: Int, name: String, sourceID: String = "", linked: Bool = false) {
        self.id = id
        self.name = name
        self.sourceID = sourceID
        self.linked = linked
    }

    public static func emptyRoster() -> [GuestSeat] {
        [
            GuestSeat(id: 0, name: "Invitado 1"),
            GuestSeat(id: 1, name: "Invitado 2"),
            GuestSeat(id: 2, name: "Invitado 3"),
        ]
    }
}

public struct GuestFeed: Equatable, Sendable {
    public var slot: Int
    public var program: Program

    public init(slot: Int, program: Program) {
        self.slot = slot
        self.program = program
    }
}

public enum GuestRoster {
    public static let limit = 3

    /// Primero un asiento libre de cámara. Si no hay, uno que todavía no tenga un teléfono conectado.
    public static func claimIndex(_ seats: [GuestSeat]) -> Int? {
        if let open = seats.first(where: { !$0.linked && $0.sourceID.isEmpty }) { return open.id }
        return seats.first(where: { !$0.linked })?.id
    }

    public static func displayName(_ seat: GuestSeat) -> String {
        let trimmed = seat.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Invitado \(seat.id + 1)" : trimmed
    }
}

public enum GuestAudio {
    /// PCM 16 kHz mono Int16 → float estéreo 48 kHz. Repite cada muestra 3 veces: barato y estable.
    public static func stereo48k(fromPCM16k data: Data) -> [Float] {
        guard data.count >= 2 else { return [] }
        let samples = data.count / 2
        var out = [Float]()
        out.reserveCapacity(samples * 3 * 2)
        data.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            for i in 0..<samples {
                let v = Float(Int16(littleEndian: ptr[i])) / 32768
                let s = max(-1, min(1, v))
                for _ in 0..<3 {
                    out.append(s)
                    out.append(s)
                }
            }
        }
        return out
    }
}

public enum LoopPull {
    /// Lee `count` muestras de un buffer circular. Si `loop` es falso, rellena con silencio al llegar al final.
    public static func pull(samples: [Float], cursor: inout Int, count: Int, loop: Bool) -> [Float] {
        guard count > 0 else { return [] }
        var out = [Float](repeating: 0, count: count)
        guard !samples.isEmpty else { return out }
        var index = cursor % samples.count
        if index < 0 { index = 0 }
        for i in 0..<count {
            if !loop && cursor >= samples.count { break }
            out[i] = samples[index]
            index += 1
            if index >= samples.count {
                if loop { index = 0 } else { cursor = samples.count; return out }
            }
            cursor += 1
        }
        cursor = loop ? index : min(cursor, samples.count)
        return out
    }
}

// MARK: - HTTP y WebSocket (el teléfono del invitado)

public struct HTTPRequestHead: Equatable {
    public var method: String
    public var path: String
    public var headers: [String: String]
}

public enum HTTPHead {
    public static func parse(_ raw: String) -> HTTPRequestHead? {
        let lines = raw.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { headers[key] = value }
        }
        return HTTPRequestHead(method: String(parts[0]), path: String(parts[1]), headers: headers)
    }

    public static func queryValue(_ path: String, name: String) -> String? {
        guard let q = path.split(separator: "?", maxSplits: 1).last, path.contains("?") else { return nil }
        for pair in q.split(separator: "&") {
            let bits = pair.split(separator: "=", maxSplits: 1)
            if bits.first == Substring(name) {
                return bits.count > 1 ? String(bits[1]).removingPercentEncoding : ""
            }
        }
        return nil
    }
}

public struct WSFrame: Equatable {
    public var opcode: UInt8
    public var payload: Data
    public var fin: Bool
}

public struct WSDecoder {
    private var buffer = Data()
    private var fragOpcode: UInt8 = 0
    private var frag = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [WSFrame] {
        buffer.append(data)
        var finished: [WSFrame] = []
        while let frame = pop() {
            if frame.opcode == 0 {
                frag.append(frame.payload)
                if frame.fin {
                    finished.append(WSFrame(opcode: fragOpcode, payload: frag, fin: true))
                    frag.removeAll(keepingCapacity: true)
                    fragOpcode = 0
                }
            } else if frame.fin {
                finished.append(frame)
            } else {
                fragOpcode = frame.opcode
                frag = frame.payload
            }
        }
        return finished
    }

    private mutating func pop() -> WSFrame? {
        guard buffer.count >= 2 else { return nil }
        let b0 = buffer[buffer.startIndex]
        let b1 = buffer[buffer.startIndex + 1]
        let fin = b0 & 0x80 != 0
        let opcode = b0 & 0x0F
        let masked = b1 & 0x80 != 0
        var len = Int(b1 & 0x7F)
        var offset = 2
        if len == 126 {
            guard buffer.count >= 4 else { return nil }
            len = Int(buffer[buffer.startIndex + 2]) << 8 | Int(buffer[buffer.startIndex + 3])
            offset = 4
        } else if len == 127 {
            guard buffer.count >= 10 else { return nil }
            var big: UInt64 = 0
            for i in 0..<8 {
                big = (big << 8) | UInt64(buffer[buffer.startIndex + 2 + i])
            }
            if big > 1_000_000 { 
                buffer.removeAll(keepingCapacity: false)
                return nil
            }
            len = Int(big)
            offset = 10
        }
        let maskLen = masked ? 4 : 0
        guard buffer.count >= offset + maskLen + len else { return nil }
        var payload = Data(buffer[(buffer.startIndex + offset + maskLen)..<(buffer.startIndex + offset + maskLen + len)])
        if masked {
            let maskStart = buffer.startIndex + offset
            for i in 0..<payload.count {
                payload[i] ^= buffer[maskStart + (i % 4)]
            }
        }
        buffer.removeFirst(offset + maskLen + len)
        return WSFrame(opcode: opcode, payload: payload, fin: fin)
    }
}

public enum WSHandshake {
    public static func accept(key: String) -> String {
        let magic = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        magic.withCString { ptr in
            _ = CC_SHA1(ptr, CC_LONG(strlen(ptr)), &digest)
        }
        return Data(digest).base64EncodedString()
    }

    public static func serverFrame(opcode: UInt8, payload: Data) -> Data {
        var out = Data()
        out.append(0x80 | opcode)
        let n = payload.count
        if n < 126 {
            out.append(UInt8(n))
        } else if n <= 65535 {
            out.append(126)
            out.append(UInt8((n >> 8) & 0xFF))
            out.append(UInt8(n & 0xFF))
        } else {
            out.append(127)
            let len = UInt64(n)
            for shift in stride(from: 56, through: 0, by: -8) {
                out.append(UInt8((len >> shift) & 0xFF))
            }
        }
        out.append(payload)
        return out
    }
}
