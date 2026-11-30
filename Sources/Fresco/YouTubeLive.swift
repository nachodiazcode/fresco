import AppKit
import ImageIO
import Foundation
import FrescoCore
import Network

struct YTListing: Sendable {
    var id: String
    var title: String
    var description: String
    var categoryID: String
    var liveChatID: String
    var viewers: Int?
    var life: String
    var snippetData: Data
}

struct YTChatPage: Sendable {
    var lines: [ChatOverlayLine]
    var nextToken: String
    var waitSeconds: Double
}

struct YTChannel: Sendable {
    var title: String
    var handle: String
}

struct YTError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum YouTubeChannelTarget {
    static let handle = "elsenderodelchuncho"
    static let title = "El Sendero del Chuncho"
    static let streamsURL = URL(string: "https://www.youtube.com/@elsenderodelchuncho/streams")!
    /// Siempre lleva al directo en curso del canal, o al próximo programado.
    static let liveURL = URL(string: "https://www.youtube.com/@elsenderodelchuncho/live")!
}

final class YouTubeLive: @unchecked Sendable {
    var clientID = ""
    var clientSecret = ""
    var refreshToken = ""
    private var access = ""
    private var expiry = Date.distantPast
    private let session = URLSession(configuration: .ephemeral)

    func connect() async throws -> YTChannel {
        let (code, redirect) = try await browserCode()
        let token = try await exchange(code: code, redirect: redirect)
        access = token.access
        expiry = Date().addingTimeInterval(token.expires)
        if let refresh = token.refresh, !refresh.isEmpty { refreshToken = refresh }
        return try await channel()
    }

    func channel() async throws -> YTChannel {
        let json = try await getJSON("https://www.googleapis.com/youtube/v3/channels?part=snippet&mine=true")
        let items = json["items"] as? [[String: Any]] ?? []
        let snippet = items.first?["snippet"] as? [String: Any]
        let title = snippet?["title"] as? String ?? ""
        let handle = snippet?["customUrl"] as? String ?? ""
        if title.isEmpty { throw YTError(message: "No encontré un canal en esta cuenta.") }
        return YTChannel(title: title, handle: handle)
    }

    func listing() async throws -> YTListing {
        var items = try await broadcasts(status: "active")
        if items.isEmpty { items = try await broadcasts(status: "upcoming") }
        guard let first = items.first else {
            throw YTError(message: "No hay un directo activo ni uno programado en el canal.")
        }
        let id = first["id"] as? String ?? ""
        let snippet = first["snippet"] as? [String: Any] ?? [:]
        let liveChat = snippet["liveChatId"] as? String ?? ""
        let life = (first["status"] as? [String: Any])?["lifeCycleStatus"] as? String ?? ""
        let video = try await getJSON("https://www.googleapis.com/youtube/v3/videos?part=snippet,liveStreamingDetails,statistics&id=\(id)")
        let videoItem = (video["items"] as? [[String: Any]])?.first
        let videoSnippet = videoItem?["snippet"] as? [String: Any] ?? snippet
        let details = videoItem?["liveStreamingDetails"] as? [String: Any] ?? [:]
        let viewersText = details["concurrentViewers"] as? String
        let data = try JSONSerialization.data(withJSONObject: videoSnippet)
        return YTListing(
            id: id,
            title: videoSnippet["title"] as? String ?? "",
            description: videoSnippet["description"] as? String ?? "",
            categoryID: videoSnippet["categoryId"] as? String ?? "22",
            liveChatID: liveChat,
            viewers: viewersText.flatMap(Int.init),
            life: life,
            snippetData: data
        )
    }

    func publish(id: String, title: String, description: String, categoryID: String, snippetData: Data) async throws {
        var snippet = (try? JSONSerialization.jsonObject(with: snippetData) as? [String: Any]) ?? [:]
        snippet["title"] = title
        snippet["description"] = description
        snippet["categoryId"] = categoryID.isEmpty ? "22" : categoryID
        let body: [String: Any] = ["id": id, "snippet": snippet]
        let data = try JSONSerialization.data(withJSONObject: body)
        _ = try await send("https://www.googleapis.com/youtube/v3/videos?part=snippet", method: "PUT", body: data)
    }

    func chat(liveChatID: String, pageToken: String) async throws -> YTChatPage {
        var url = "https://www.googleapis.com/youtube/v3/liveChat/messages?liveChatId=\(liveChatID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? liveChatID)&part=snippet,authorDetails&maxResults=200"
        if !pageToken.isEmpty {
            url += "&pageToken=\(pageToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pageToken)"
        }
        let json = try await getJSON(url)
        let wait = Double(json["pollingIntervalMillis"] as? Int ?? 5000) / 1000
        let next = json["nextPageToken"] as? String ?? ""
        let items = json["items"] as? [[String: Any]] ?? []
        let lines: [ChatOverlayLine] = items.compactMap { item in
            let id = item["id"] as? String ?? UUID().uuidString
            let snippet = item["snippet"] as? [String: Any] ?? [:]
            let author = item["authorDetails"] as? [String: Any] ?? [:]
            let text = snippet["displayMessage"] as? String ?? ""
            guard !text.isEmpty else { return nil }
            let kind = snippet["type"] as? String ?? ""
            let amount = (snippet["superChatDetails"] as? [String: Any])?["amountDisplayString"] as? String ?? ""
            let role: ChatAuthorRole
            if kind == "superChatEvent" || kind == "superStickerEvent" || !amount.isEmpty {
                role = .superChat
            } else if author["isChatOwner"] as? Bool == true {
                role = .owner
            } else if author["isChatModerator"] as? Bool == true {
                role = .moderator
            } else if author["isChatSponsor"] as? Bool == true {
                role = .member
            } else {
                role = .viewer
            }
            return ChatOverlayLine(
                id: id,
                author: author["displayName"] as? String ?? "Alguien",
                text: text,
                role: role,
                superAmount: amount
            )
        }
        return YTChatPage(lines: lines, nextToken: next, waitSeconds: max(4, wait))
    }

    private func broadcasts(status: String) async throws -> [[String: Any]] {
        let json = try await getJSON("https://www.googleapis.com/youtube/v3/liveBroadcasts?part=snippet,status&broadcastStatus=\(status)&broadcastType=all&maxResults=5")
        return json["items"] as? [[String: Any]] ?? []
    }

    private func browserCode() async throws -> (String, String) {
        let listener = try NWListener(using: .tcp, on: .any)
        let pending = PendingCode(listener: listener)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(String, String), Error>) in
                pending.attach(cont)
                listener.stateUpdateHandler = { state in
                    if case .ready = state {
                        let port = listener.port?.rawValue ?? 0
                        let redirect = "http://127.0.0.1:\(port)"
                        let query = [
                            "client_id=\(self.clientID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
                            "redirect_uri=\(redirect.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
                            "response_type=code",
                            "scope=https://www.googleapis.com/auth/youtube",
                            "access_type=offline",
                            "prompt=consent",
                        ].joined(separator: "&")
                        if let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?\(query)") {
                            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                        }
                    } else if case .failed(let error) = state {
                        pending.finish(.failure(error))
                    }
                }
                listener.newConnectionHandler = { conn in
                    conn.start(queue: .global(qos: .userInitiated))
                    self.readHead(conn) { raw in
                        let head = HTTPHead.parse(raw)
                        let code = head.flatMap { HTTPHead.queryValue($0.path, name: "code") }
                        let denied = head.flatMap { HTTPHead.queryValue($0.path, name: "error") }
                        let page = code == nil
                            ? "<html><body style='font-family:sans-serif;background:#111;color:#eee;padding:32px'><p>No se autorizó el canal.</p></body></html>"
                            : "<html><body style='font-family:sans-serif;background:#111;color:#eee;padding:32px'><h1>Conex Studio</h1><p>El canal quedó conectado. Puedes cerrar esta pestaña.</p></body></html>"
                        self.replyHTML(conn, page)
                        let port = listener.port?.rawValue ?? 0
                        if let code {
                            pending.finish(.success((code, "http://127.0.0.1:\(port)")))
                        } else {
                            pending.finish(.failure(YTError(message: denied ?? "Google no devolvió el permiso.")))
                        }
                    }
                }
                listener.start(queue: .global(qos: .userInitiated))
                DispatchQueue.global().asyncAfter(deadline: .now() + 120) {
                    pending.finish(.failure(YTError(message: "Se agotó la espera. Si Google mostró un error en el navegador, revisa el ID y el secreto.")))
                }
            }
        } onCancel: {
            pending.finish(.failure(YTError(message: "Conexión cancelada.")))
        }
    }

    private func exchange(code: String, redirect: String) async throws -> (access: String, refresh: String?, expires: TimeInterval) {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = [
            "code=\(code.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
            "client_id=\(clientID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
            "client_secret=\(clientSecret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
            "redirect_uri=\(redirect.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
            "grant_type=authorization_code",
        ].joined(separator: "&")
        request.httpBody = form.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        try throwIfBad(data, response)
        let json = try jsonObject(data)
        guard let access = json["access_token"] as? String else {
            throw YTError(message: "Google no entregó un acceso.")
        }
        return (access, json["refresh_token"] as? String, TimeInterval(json["expires_in"] as? Int ?? 3500))
    }

    private func ensureAccess() async throws {
        if !access.isEmpty, expiry.timeIntervalSinceNow > 60 { return }
        guard !refreshToken.isEmpty else { throw YTError(message: "Conecta el canal primero.") }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = [
            "client_id=\(clientID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
            "client_secret=\(clientSecret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
            "refresh_token=\(refreshToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")",
            "grant_type=refresh_token",
        ].joined(separator: "&")
        request.httpBody = form.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        try throwIfBad(data, response)
        let json = try jsonObject(data)
        guard let token = json["access_token"] as? String else {
            throw YTError(message: "No pude renovar el acceso al canal.")
        }
        access = token
        expiry = Date().addingTimeInterval(TimeInterval(json["expires_in"] as? Int ?? 3500))
    }

    private func getJSON(_ url: String) async throws -> [String: Any] {
        try jsonObject(try await send(url, method: "GET", body: nil))
    }

    private func send(_ url: String, method: String, body: Data?, contentType: String = "application/json") async throws -> Data {
        try await ensureAccess()
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        try throwIfBad(data, response)
        return data
    }

    private func throwIfBad(_ data: Data, _ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200...299).contains(code) else { return }
        let json = (try? jsonObject(data)) ?? [:]
        let message = (json["error"] as? [String: Any])?["message"] as? String ?? "YouTube respondió \(code)."
        throw YTError(message: message)
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func readHead(_ conn: NWConnection, done: @escaping (String) -> Void) {
        var buffer = Data()
        func pull() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, error in
                if let data { buffer.append(data) }
                if let text = String(data: buffer, encoding: .utf8), text.contains("\r\n\r\n") {
                    done(text)
                    return
                }
                if error != nil || data == nil {
                    done("")
                    return
                }
                pull()
            }
        }
        pull()
    }

    private func replyHTML(_ conn: NWConnection, _ html: String) {
        let body = html.data(using: .utf8) ?? Data()
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var packet = head.data(using: .utf8) ?? Data()
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { _ in conn.cancel() })
    }
}

// MARK: - Directo programado

enum YTPrivacy: String, CaseIterable, Identifiable, Codable, Sendable {
    case publico = "public"
    case noListado = "unlisted"
    case privado = "private"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .publico: return "Público"
        case .noListado: return "No listado"
        case .privado: return "Privado"
        }
    }

    var hint: String {
        switch self {
        case .publico: return "Aparece en tu canal y en las búsquedas."
        case .noListado: return "Solo entra quien tenga el enlace. Ideal para probar."
        case .privado: return "Solo tú. El enlace no le sirve a nadie más."
        }
    }
}

enum YTLatency: String, CaseIterable, Identifiable, Codable, Sendable {
    case ultraLow
    case low
    case normal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ultraLow: return "Ultrabaja · 2 a 5 s"
        case .low: return "Baja · unos 10 s"
        case .normal: return "Normal · 15 a 30 s"
        }
    }
}

/// Lo que el usuario deja preparado antes de salir al aire. Se guarda aunque el canal no esté conectado.
struct YTPlan: Codable, Equatable, Sendable {
    var title = ""
    var description = ""
    var privacy: YTPrivacy = .noListado
    var latency: YTLatency = .ultraLow
    var scheduled = false
    var start = YTPlan.nextHalfHour()
    var madeForKids = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        privacy = (try? c.decodeIfPresent(YTPrivacy.self, forKey: .privacy)) ?? .noListado
        latency = (try? c.decodeIfPresent(YTLatency.self, forKey: .latency)) ?? .ultraLow
        scheduled = try c.decodeIfPresent(Bool.self, forKey: .scheduled) ?? false
        start = try c.decodeIfPresent(Date.self, forKey: .start) ?? YTPlan.nextHalfHour()
        madeForKids = try c.decodeIfPresent(Bool.self, forKey: .madeForKids) ?? false
    }

    /// La próxima hora en punto o y media, al menos 10 minutos adelante.
    static func nextHalfHour(after now: Date = Date()) -> Date {
        let base = now.addingTimeInterval(10 * 60)
        let calendar = Calendar.current
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: base)
        let minute = parts.minute ?? 0
        parts.minute = minute == 0 ? 0 : (minute <= 30 ? 30 : 60)
        return calendar.date(from: parts) ?? base
    }
}

/// Un directo tal como lo tiene YouTube.
struct YTBroadcast: Sendable, Equatable {
    var id: String
    var plan: YTPlan
    /// created, ready, testing, live, complete, revoked
    var life: String
    var boundStreamID: String
    /// El directo de «Transmitir ahora» (clave predeterminada). YouTube le copia título, descripción y miniatura del anterior.
    var isDefault: Bool = false

    var url: URL { URL(string: "https://youtu.be/\(id)") ?? YouTubeChannelTarget.liveURL }
    var onAir: Bool { life == "live" || life == "liveStarting" || life == "testing" || life == "testStarting" }
    var finished: Bool { life == "complete" || life == "revoked" }
}

extension YouTubeLive {
    /// El directo al aire, o el próximo programado (el más cercano).
    /// Primero lo que esté al aire; si no, el próximo programado; si no hay, el de «Transmitir ahora».
    func nextBroadcast() async throws -> YTBroadcast? {
        for status in ["active", "upcoming"] {
            let json = try await getJSON("https://www.googleapis.com/youtube/v3/liveBroadcasts?part=snippet,status,contentDetails&broadcastStatus=\(status)&broadcastType=all&maxResults=10")
            let items = json["items"] as? [[String: Any]] ?? []
            let found = items.compactMap(Self.broadcast(from:))
            if status == "active", let live = found.first { return live }
            let events = found.filter { !$0.isDefault }.sorted { $0.plan.start < $1.plan.start }
            if let first = events.first { return first }
            if let standing = found.first(where: \.isDefault) { return standing }
        }
        return nil
    }

    /// Título, descripción y privacidad del directo de «Transmitir ahora»: se cambian en su video.
    /// La latencia se intenta aparte; si YouTube no la deja cambiar, se avisa sin perder lo demás.
    func updateDefaultBroadcast(_ broadcast: YTBroadcast, plan: YTPlan) async throws -> (YTBroadcast, latencyNote: String?) {
        let json = try await getJSON("https://www.googleapis.com/youtube/v3/videos?part=snippet,status&id=\(broadcast.id)")
        guard let item = (json["items"] as? [[String: Any]])?.first else {
            throw YTError(message: "No encontré el video de ese directo.")
        }
        let oldSnippet = item["snippet"] as? [String: Any] ?? [:]
        let oldStatus = item["status"] as? [String: Any] ?? [:]
        // Al actualizar un video, lo que no se manda se borra: se copian los campos editables que ya tenía.
        var snippet: [String: Any] = [:]
        for key in ["tags", "defaultLanguage", "defaultAudioLanguage"] {
            if let value = oldSnippet[key] { snippet[key] = value }
        }
        snippet["title"] = Self.cleanTitle(plan.title)
        snippet["description"] = Self.cleanDescription(plan.description)
        snippet["categoryId"] = oldSnippet["categoryId"] as? String ?? "17"
        var status: [String: Any] = [:]
        for key in ["embeddable", "license", "publicStatsViewable", "containsSyntheticMedia"] {
            if let value = oldStatus[key] { status[key] = value }
        }
        status["privacyStatus"] = plan.privacy.rawValue
        status["selfDeclaredMadeForKids"] = plan.madeForKids
        let body: [String: Any] = ["id": broadcast.id, "snippet": snippet, "status": status]
        let data = try JSONSerialization.data(withJSONObject: body)
        _ = try await send("https://www.googleapis.com/youtube/v3/videos?part=snippet,status", method: "PUT", body: data)

        var updated = broadcast
        updated.plan.title = Self.cleanTitle(plan.title)
        updated.plan.description = Self.cleanDescription(plan.description)
        updated.plan.privacy = plan.privacy
        updated.plan.madeForKids = plan.madeForKids
        var note: String?
        if !broadcast.onAir, plan.latency != broadcast.plan.latency {
            do {
                try await updateLatency(id: broadcast.id, latency: plan.latency)
                updated.plan.latency = plan.latency
            } catch {
                note = "La latencia no se pudo cambiar desde aquí: déjala en \(plan.latency.label) en Studio (Configuración de la emisión)."
            }
        }
        return (updated, note)
    }

    private func updateLatency(id: String, latency: YTLatency) async throws {
        let json = try await getJSON("https://www.googleapis.com/youtube/v3/liveBroadcasts?part=contentDetails&id=\(id)")
        guard let item = (json["items"] as? [[String: Any]])?.first else { return }
        var details = item["contentDetails"] as? [String: Any] ?? [:]
        for readOnly in ["boundStreamId", "boundStreamLastUpdateTimeMs", "enableLowLatency"] {
            details.removeValue(forKey: readOnly)
        }
        var monitor = details["monitorStream"] as? [String: Any] ?? [:]
        monitor.removeValue(forKey: "embedHtml")
        if monitor["enableMonitorStream"] == nil { monitor["enableMonitorStream"] = false }
        if monitor["broadcastStreamDelayMs"] == nil { monitor["broadcastStreamDelayMs"] = 0 }
        details["monitorStream"] = monitor
        if details["closedCaptionsType"] != nil { details.removeValue(forKey: "enableClosedCaptions") }
        details["latencyPreference"] = latency.rawValue
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "contentDetails": details])
        _ = try await send("https://www.googleapis.com/youtube/v3/liveBroadcasts?part=contentDetails", method: "PUT", body: data)
    }

    /// Sube la miniatura del directo. YouTube acepta JPG o PNG de hasta 2 MB; se recomienda 1280×720.
    func setThumbnail(videoID: String, jpeg: Data) async throws {
        guard jpeg.count <= 2_000_000 else { throw YTError(message: "La miniatura pesa más de 2 MB.") }
        _ = try await send(
            "https://www.googleapis.com/upload/youtube/v3/thumbnails/set?videoId=\(videoID)&uploadType=media",
            method: "POST",
            body: jpeg,
            contentType: "image/jpeg"
        )
    }

    /// Ajusta cualquier imagen a 1280×720 (rellena y recorta al centro) y la deja en JPG bajo 2 MB.
    static func thumbnailJPEG(from url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = 1280
        let height = 720
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let drawW = CGFloat(image.width) * scale
        let drawH = CGFloat(image.height) * scale
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (CGFloat(width) - drawW) / 2, y: (CGFloat(height) - drawH) / 2, width: drawW, height: drawH))
        guard let scaled = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: scaled)
        for quality in [0.9, 0.8, 0.7, 0.6, 0.5] {
            if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]), data.count <= 2_000_000 {
                return data
            }
        }
        return nil
    }

    /// Crea el directo con todo listo: título, privacidad, latencia y hora.
    func createBroadcast(_ plan: YTPlan) async throws -> YTBroadcast {
        let body: [String: Any] = [
            "snippet": [
                "title": Self.cleanTitle(plan.title),
                "description": Self.cleanDescription(plan.description),
                "scheduledStartTime": Self.isoString(Self.startDate(plan)),
            ],
            "status": [
                "privacyStatus": plan.privacy.rawValue,
                "selfDeclaredMadeForKids": plan.madeForKids,
            ],
            "contentDetails": [
                "latencyPreference": plan.latency.rawValue,
                // Sale al aire solo cuando llega la señal de Conex, y termina cuando la detienes.
                "enableAutoStart": true,
                "enableAutoStop": true,
                "enableDvr": true,
                "recordFromStart": true,
                "monitorStream": ["enableMonitorStream": false],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let reply = try jsonObject(try await send("https://www.googleapis.com/youtube/v3/liveBroadcasts?part=snippet,status,contentDetails", method: "POST", body: data))
        guard let made = Self.broadcast(from: reply) else {
            throw YTError(message: "YouTube no devolvió el directo creado.")
        }
        return made
    }

    /// Cambia un directo ya creado. Al aire no se puede tocar la latencia ni la hora: eso se deja igual.
    func updateBroadcast(id: String, plan: YTPlan) async throws -> YTBroadcast {
        let json = try await getJSON("https://www.googleapis.com/youtube/v3/liveBroadcasts?part=snippet,status,contentDetails&id=\(id)")
        guard let item = (json["items"] as? [[String: Any]])?.first,
              let current = Self.broadcast(from: item) else {
            throw YTError(message: "Ese directo ya no existe en YouTube. Crea uno nuevo.")
        }
        let oldSnippet = item["snippet"] as? [String: Any] ?? [:]
        var snippet: [String: Any] = [
            "title": Self.cleanTitle(plan.title),
            "description": Self.cleanDescription(plan.description),
        ]
        snippet["scheduledStartTime"] = current.onAir
            ? (oldSnippet["scheduledStartTime"] ?? Self.isoString(Date()))
            : Self.isoString(Self.startDate(plan))
        var body: [String: Any] = [
            "id": id,
            "snippet": snippet,
            "status": [
                "privacyStatus": plan.privacy.rawValue,
                "selfDeclaredMadeForKids": plan.madeForKids,
            ],
        ]
        var parts = "snippet,status"
        if !current.onAir {
            // Al actualizar, YouTube borra lo que no se manda: se copia todo y se cambia solo la latencia.
            var details = item["contentDetails"] as? [String: Any] ?? [:]
            for readOnly in ["boundStreamId", "boundStreamLastUpdateTimeMs", "enableLowLatency"] {
                details.removeValue(forKey: readOnly)
            }
            // YouTube exige estos dos al actualizar; si faltan, la actualización falla.
            var monitor = details["monitorStream"] as? [String: Any] ?? [:]
            monitor.removeValue(forKey: "embedHtml")
            if monitor["enableMonitorStream"] == nil { monitor["enableMonitorStream"] = false }
            if monitor["broadcastStreamDelayMs"] == nil { monitor["broadcastStreamDelayMs"] = 0 }
            details["monitorStream"] = monitor
            if details["closedCaptionsType"] != nil { details.removeValue(forKey: "enableClosedCaptions") }
            details["latencyPreference"] = plan.latency.rawValue
            body["contentDetails"] = details
            parts += ",contentDetails"
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        let reply = try jsonObject(try await send("https://www.googleapis.com/youtube/v3/liveBroadcasts?part=\(parts)", method: "PUT", body: data))
        var updated = Self.broadcast(from: reply) ?? current
        if updated.boundStreamID.isEmpty { updated.boundStreamID = current.boundStreamID }
        return updated
    }

    /// La transmisión del canal que recibe esta clave RTMP, si existe.
    func streamID(forKey key: String) async throws -> String? {
        var token = ""
        repeat {
            var url = "https://www.googleapis.com/youtube/v3/liveStreams?part=id,cdn&mine=true&maxResults=50"
            if !token.isEmpty { url += "&pageToken=\(token)" }
            let json = try await getJSON(url)
            for item in json["items"] as? [[String: Any]] ?? [] {
                let cdn = item["cdn"] as? [String: Any] ?? [:]
                let ingestion = cdn["ingestionInfo"] as? [String: Any] ?? [:]
                if (ingestion["streamName"] as? String) == key, let id = item["id"] as? String {
                    return id
                }
            }
            token = json["nextPageToken"] as? String ?? ""
        } while !token.isEmpty
        return nil
    }

    /// Una clave RTMP nueva y reutilizable para Conex.
    func makeStream() async throws -> (id: String, key: String) {
        let body: [String: Any] = [
            "snippet": ["title": "Conex Studio"],
            "cdn": ["ingestionType": "rtmp", "resolution": "variable", "frameRate": "variable"],
            "contentDetails": ["isReusable": true],
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let reply = try jsonObject(try await send("https://www.googleapis.com/youtube/v3/liveStreams?part=snippet,cdn,contentDetails,status", method: "POST", body: data))
        let cdn = reply["cdn"] as? [String: Any] ?? [:]
        let ingestion = cdn["ingestionInfo"] as? [String: Any] ?? [:]
        guard let id = reply["id"] as? String, let key = ingestion["streamName"] as? String, !key.isEmpty else {
            throw YTError(message: "YouTube no entregó la clave nueva.")
        }
        return (id, key)
    }

    /// Une el directo a la clave: así lo que manda Conex sale en ese directo y no en otro.
    func bind(broadcastID: String, streamID: String) async throws {
        _ = try await send("https://www.googleapis.com/youtube/v3/liveBroadcasts/bind?id=\(broadcastID)&part=id,contentDetails&streamId=\(streamID)", method: "POST", body: nil)
    }

    private static func broadcast(from item: [String: Any]) -> YTBroadcast? {
        guard let id = item["id"] as? String, !id.isEmpty else { return nil }
        let snippet = item["snippet"] as? [String: Any] ?? [:]
        let status = item["status"] as? [String: Any] ?? [:]
        let details = item["contentDetails"] as? [String: Any] ?? [:]
        var plan = YTPlan()
        plan.title = snippet["title"] as? String ?? ""
        plan.description = snippet["description"] as? String ?? ""
        plan.privacy = YTPrivacy(rawValue: status["privacyStatus"] as? String ?? "") ?? .noListado
        plan.latency = YTLatency(rawValue: details["latencyPreference"] as? String ?? "") ?? .normal
        plan.madeForKids = status["selfDeclaredMadeForKids"] as? Bool ?? status["madeForKids"] as? Bool ?? false
        if let text = snippet["scheduledStartTime"] as? String, let date = isoDate(text) {
            plan.start = date
            plan.scheduled = date > Date().addingTimeInterval(120)
        }
        return YTBroadcast(
            id: id,
            plan: plan,
            life: status["lifeCycleStatus"] as? String ?? "",
            boundStreamID: details["boundStreamId"] as? String ?? "",
            isDefault: snippet["isDefaultBroadcast"] as? Bool ?? false
        )
    }

    private static func startDate(_ plan: YTPlan) -> Date {
        plan.scheduled ? plan.start : Date().addingTimeInterval(60)
    }

    /// YouTube no acepta < ni > en el título y corta en 100 caracteres.
    static func cleanTitle(_ text: String) -> String {
        let clean = text
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(clean.prefix(100))
    }

    static func cleanDescription(_ text: String) -> String {
        let clean = text
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
        return String(clean.prefix(5000))
    }

    private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func isoDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

/// La espera del permiso de Google: termina una sola vez, sea por respuesta, error, tiempo o Cancelar.
private final class PendingCode: @unchecked Sendable {
    private let lock = NSLock()
    private let listener: NWListener
    private var continuation: CheckedContinuation<(String, String), Error>?
    private var result: Result<(String, String), Error>?

    init(listener: NWListener) {
        self.listener = listener
    }

    func attach(_ continuation: CheckedContinuation<(String, String), Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func finish(_ outcome: Result<(String, String), Error>) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = outcome
        let waiting = continuation
        continuation = nil
        lock.unlock()
        listener.cancel()
        waiting?.resume(with: outcome)
    }
}
