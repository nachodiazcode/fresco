import Darwin
import Foundation
import FrescoCore
import Network

final class GuestInviteServer: @unchecked Sendable {
    var claim: ((String, @escaping (Int?) -> Void) -> Void)?
    var onLeave: ((Int) -> Void)?
    var onJPEG: ((Int, Data) -> Void)?
    var onPCM: ((Int, Data) -> Void)?
    var onPublicURL: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    private let queue = DispatchQueue(label: "conex.invite")
    private var listener: NWListener?
    private var token = ""
    private(set) var port: UInt16 = 8771
    private var connections: [ObjectIdentifier: InviteConn] = [:]
    private var tunnel: Process?
    private var tunnelLog = ""

    func start(token: String) {
        self.token = token
        queue.async { [weak self] in self?.listen() }
    }

    func lanURL() -> String {
        "http://\(Self.lanIPv4()):\(port)/i/\(token)"
    }

    func localURL() -> String {
        "http://127.0.0.1:\(port)/i/\(token)"
    }

    func startTunnel() {
        queue.async { [weak self] in self?.launchTunnel() }
    }

    func stopTunnel() {
        queue.async { [weak self] in
            self?.tunnel?.terminate()
            self?.tunnel = nil
            self?.tunnelLog = ""
        }
    }

    static func findCloudflared() -> String? {
        let candidates = [
            "/opt/homebrew/bin/cloudflared",
            "/usr/local/bin/cloudflared",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) { return path }
        return nil
    }

    private func listen() {
        if listener != nil { return }
        for candidate in UInt16(8771)...8780 {
            do {
                let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: candidate)!)
                listener.newConnectionHandler = { [weak self] conn in
                    self?.accept(conn)
                }
                listener.start(queue: queue)
                self.listener = listener
                port = candidate
                return
            } catch {
                continue
            }
        }
        onStatus?("No pude abrir el puerto del enlace de invitados.")
    }

    private func accept(_ conn: NWConnection) {
        let item = InviteConn(conn: conn)
        connections[ObjectIdentifier(conn)] = item
        conn.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.drop(conn) }
            if case .cancelled = state { self?.drop(conn) }
        }
        conn.start(queue: queue)
        readHead(item)
    }

    private func readHead(_ item: InviteConn) {
        item.conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, error in
            guard let self else { return }
            if let data { item.buffer.append(data) }
            guard let text = String(data: item.buffer, encoding: .utf8), let range = text.range(of: "\r\n\r\n") else {
                if error != nil { self.drop(item.conn); return }
                self.readHead(item)
                return
            }
            let headText = String(text[..<range.upperBound])
            guard let head = HTTPHead.parse(headText) else {
                self.drop(item.conn)
                return
            }
            if head.method == "GET", self.pathMatches(head.path, prefix: "/i/") {
                self.send(item.conn, status: "200 OK", type: "text/html; charset=utf-8", body: GuestPage.html.data(using: .utf8) ?? Data())
                return
            }
            if head.headers["upgrade"]?.lowercased() == "websocket", self.pathMatches(head.path, prefix: "/ws/") {
                let key = head.headers["sec-websocket-key"] ?? ""
                let accept = WSHandshake.accept(key: key)
                let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
                item.conn.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                    self.readFrames(item)
                })
                return
            }
            self.send(item.conn, status: "404 Not Found", type: "text/plain", body: Data("no".utf8))
        }
    }

    private func readFrames(_ item: InviteConn) {
        item.conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self else { return }
            if let data {
                let frames = item.decoder.append(data)
                for frame in frames { self.handle(frame, item: item) }
            }
            if error != nil || data == nil {
                self.drop(item.conn)
                return
            }
            self.readFrames(item)
        }
    }

    private func handle(_ frame: WSFrame, item: InviteConn) {
        switch frame.opcode {
        case 0x8:
            drop(item.conn)
        case 0x9:
            let pong = WSHandshake.serverFrame(opcode: 0xA, payload: frame.payload)
            item.conn.send(content: pong, completion: .idempotent)
        case 0x1:
            guard let text = String(data: frame.payload, encoding: .utf8),
                  let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["t"] as? String == "hola" else { return }
            let raw = (json["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = String(raw.prefix(32))
            claim?(name) { [weak self] slot in
                self?.queue.async {
                    if let slot {
                        item.slot = slot
                        let reply = #"{"t":"ok","slot":\#(slot)}"#
                        let packet = WSHandshake.serverFrame(opcode: 0x1, payload: Data(reply.utf8))
                        item.conn.send(content: packet, completion: .idempotent)
                    } else {
                        let packet = WSHandshake.serverFrame(opcode: 0x1, payload: Data(#"{"t":"llena"}"#.utf8))
                        item.conn.send(content: packet, completion: .idempotent)
                    }
                }
            }
        case 0x2:
            guard frame.payload.count > 2, let slot = item.slot else { return }
            let kind = frame.payload[frame.payload.startIndex]
            let body = frame.payload.dropFirst(2)
            if kind == 1, body.count < 500_000 {
                onJPEG?(slot, Data(body))
            } else if kind == 2, body.count < 16_000 {
                onPCM?(slot, Data(body))
            }
        default:
            break
        }
    }

    private func drop(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        if let item = connections.removeValue(forKey: id), let slot = item.slot {
            onLeave?(slot)
        }
        conn.cancel()
    }

    private func pathMatches(_ path: String, prefix: String) -> Bool {
        let clean = path.split(separator: "?").first.map(String.init) ?? path
        return clean == prefix + token || clean == prefix + token + "/"
    }

    private func send(_ conn: NWConnection, status: String, type: String, body: Data) {
        var packet = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func launchTunnel() {
        guard tunnel == nil else { return }
        guard let bin = Self.findCloudflared() else {
            onStatus?("Para WhatsApp desde cualquier red instala cloudflared: brew install cloudflared. Sin eso el iPhone bloquea la cámara en un enlace http.")
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["tunnel", "--url", "http://127.0.0.1:\(port)", "--no-autoupdate"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            self?.queue.async {
                guard let self else { return }
                self.tunnelLog += text
                if self.tunnelLog.count > 8000 { self.tunnelLog = String(self.tunnelLog.suffix(4000)) }
                if let range = self.tunnelLog.range(of: #"https://[a-z0-9-]+\.trycloudflare\.com"#, options: .regularExpression) {
                    self.onPublicURL?(String(self.tunnelLog[range]))
                }
            }
        }
        proc.terminationHandler = { [weak self] _ in
            self?.queue.async {
                self?.tunnel = nil
            }
        }
        do {
            try proc.run()
            tunnel = proc
            onStatus?("Creando el enlace público…")
        } catch {
            onStatus?("No pude abrir cloudflared.")
        }
    }

    static func lanIPv4() -> String {
        var address: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&address) == 0, let first = address else { return "127.0.0.1" }
        defer { freeifaddrs(address) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        var fallback = "127.0.0.1"
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard let sa = item.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: item.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if ip.hasPrefix("127.") { continue }
                if name == "en0" { return ip }
                fallback = ip
            }
        }
        return fallback
    }
}

private final class InviteConn {
    let conn: NWConnection
    var buffer = Data()
    var decoder = WSDecoder()
    var slot: Int?
    init(conn: NWConnection) { self.conn = conn }
}

enum GuestPage {
    static let html = """
    <!doctype html><html lang="es"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <title>Entra al vivo</title>
    <style>
    body{margin:0;background:#0c0e12;color:#f4f1ea;font-family:-apple-system,sans-serif;min-height:100vh;display:flex;align-items:center;justify-content:center}
    main{width:min(440px,100%);padding:28px 22px 40px}
    p.kicker{letter-spacing:.18em;font-size:12px;color:#7dbaab;margin:0 0 8px}
    h1{font-size:34px;line-height:1;margin:0 0 10px}
    p{color:#c8c2b8;line-height:1.4}
    input,button{width:100%;box-sizing:border-box;border-radius:14px;font-size:18px}
    input{padding:14px 16px;border:1px solid #2c313a;background:#161920;color:white;margin:14px 0}
    button{padding:16px;border:0;background:#7dbaab;color:#10211c;font-weight:700}
    video{width:100%;border-radius:18px;background:#000;margin-top:16px;transform:scaleX(-1)}
    .bad{color:#ffb4a8}
    </style></head><body><main>
    <p class="kicker">CONEX STUDIO</p>
    <h1>Entra al vivo</h1>
    <p>Tu cámara y tu voz salen en el programa. Un toque y quedas dentro.</p>
    <input id="name" placeholder="Tu nombre" maxlength="32" autocomplete="name">
    <button id="go">Entrar con la cámara</button>
    <p id="status"></p>
    <video id="view" playsinline autoplay muted></video>
    <script>
    const token = location.pathname.split('/').filter(Boolean).pop();
    const status = document.getElementById('status');
    const view = document.getElementById('view');
    document.getElementById('go').onclick = async () => {
      const name = document.getElementById('name').value.trim() || 'Invitado';
      try {
        const stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: 'user', width: 640, height: 480 },
          audio: true
        });
        view.srcObject = stream;
        const proto = location.protocol === 'https:' ? 'wss' : 'ws';
        const ws = new WebSocket(proto + '://' + location.host + '/ws/' + token);
        ws.binaryType = 'arraybuffer';
        ws.onmessage = (ev) => {
          try {
            const msg = JSON.parse(ev.data);
            status.textContent = msg.t === 'llena' ? 'La sala está llena.' : 'Ya estás en el programa.';
            status.className = msg.t === 'llena' ? 'bad' : '';
          } catch (e) {}
        };
        ws.onopen = () => {
          ws.send(JSON.stringify({ t: 'hola', name }));
          const canvas = document.createElement('canvas');
          canvas.width = 640; canvas.height = 360;
          const ctx = canvas.getContext('2d');
          setInterval(() => {
            if (ws.readyState !== 1) return;
            ctx.drawImage(view, 0, 0, 640, 360);
            canvas.toBlob(async (blob) => {
              if (!blob || ws.readyState !== 1) return;
              const raw = new Uint8Array(await blob.arrayBuffer());
              const packet = new Uint8Array(2 + raw.length);
              packet[0] = 1;
              packet.set(raw, 2);
              ws.send(packet);
            }, 'image/jpeg', 0.5);
          }, 140);
          const audio = new AudioContext();
          const src = audio.createMediaStreamSource(stream);
          const proc = audio.createScriptProcessor(2048, 1, 1);
          const mute = audio.createGain(); mute.gain.value = 0;
          src.connect(proc); proc.connect(mute); mute.connect(audio.destination);
          proc.onaudioprocess = (e) => {
            if (ws.readyState !== 1) return;
            const input = e.inputBuffer.getChannelData(0);
            const step = audio.sampleRate / 16000;
            const out = new Int16Array(Math.floor(input.length / step));
            for (let i = 0, j = 0; j < out.length; i += step, j++) {
              const s = Math.max(-1, Math.min(1, input[Math.floor(i)]));
              out[j] = s < 0 ? s * 0x8000 : s * 0x7fff;
            }
            const bytes = new Uint8Array(out.buffer);
            const packet = new Uint8Array(2 + bytes.length);
            packet[0] = 2;
            packet.set(bytes, 2);
            ws.send(packet);
          };
        };
        ws.onclose = () => { status.textContent = 'Se cortó la conexión.'; status.className = 'bad'; };
      } catch (err) {
        status.textContent = location.protocol === 'https:'
          ? 'El teléfono no dejó usar la cámara.'
          : 'Este enlace es http. El iPhone solo abre la cámara con el enlace https de WhatsApp.';
        status.className = 'bad';
      }
    };
    </script></main></body></html>
    """
}
