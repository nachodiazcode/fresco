import Foundation

enum RTMPError: Error {
    case transient(String)
    case permanent(String)
}

public final class RTMPConnection {
    public enum Phase: Equatable {
        case idle
        case connecting
        case publishing
        case failed(String)
        case stopped

        public var label: String {
            switch self {
            case .idle: return "en espera"
            case .connecting: return "conectando"
            case .publishing: return "al aire"
            case .failed(let reason): return reason
            case .stopped: return "detenido"
            }
        }
    }

    public let name: String
    private let target: PublishTarget
    private let bus: MediaBus
    private let phaseLock = NSLock()
    private var storedPhase: Phase = .idle
    public var onPhase: ((Phase) -> Void)?
    public var onKeyframe: (() -> Void)?

    private var pipe: TCPPipe?
    private let pipeLock = NSLock()
    private var writer = RTMPChunkWriter()
    private var reader = RTMPChunkReader()
    private let flag = NSLock()
    private var stopped = false
    private var didExit = false
    private var stopRequested = false
    private let exitSem = DispatchSemaphore(value: 0)
    private var received = 0
    private var window = 2_500_000
    private var nextAck = 2_500_000
    private var sentWindow = false
    private var publishStream: UInt32 = 1
    private let delayLock = NSLock()
    private var delaySum = 0.0
    private var delayCount = 0
    private var delayMax = 0.0
    private var totalSum = 0.0
    private var totalCount = 0
    private var totalMax = 0.0

    public init(name: String, target: PublishTarget, bus: MediaBus) {
        self.name = name
        self.target = target
        self.bus = bus
    }

    public var phase: Phase {
        phaseLock.lock()
        defer { phaseLock.unlock() }
        return storedPhase
    }

    /// Además de la fase, cuánto esperó en promedio cada cuadro desde que salió del encoder hasta que se escribió en la red.
    public var statusLine: String {
        let current = phase
        guard current == .publishing else { return "\(name) · \(current.label)" }
        delayLock.lock()
        let avg = delayCount > 0 ? delaySum / Double(delayCount) : 0
        delaySum = 0
        delayCount = 0
        delayLock.unlock()
        return "\(name) · \(current.label) · cola \(Int(avg.rounded())) ms"
    }

    /// Espera en la cola de envío desde que empezó la conexión: promedio, máximo y cuántos tags.
    public func sendDelay() -> (avgMs: Double, maxMs: Double, samples: Int) {
        delayLock.lock()
        defer { delayLock.unlock() }
        return (totalCount > 0 ? totalSum / Double(totalCount) : 0, totalMax, totalCount)
    }

    private func noteSent(_ times: ArraySlice<CFAbsoluteTime>) {
        guard !times.isEmpty else { return }
        let now = CFAbsoluteTimeGetCurrent()
        delayLock.lock()
        for time in times {
            let ms = (now - time) * 1000
            delaySum += ms
            delayCount += 1
            delayMax = max(delayMax, ms)
            totalSum += ms
            totalCount += 1
            totalMax = max(totalMax, ms)
        }
        delayLock.unlock()
    }

    public func start() {
        let thread = Thread { [weak self] in
            self?.run()
            self?.markExit()
        }
        thread.name = "fresco.rtmp.\(name)"
        thread.start()
    }

    public func stop() {
        flag.lock()
        stopped = true
        let shouldWait = !stopRequested
        stopRequested = true
        flag.unlock()
        pipeLock.lock()
        pipe?.cancel()
        pipeLock.unlock()
        if shouldWait {
            _ = exitSem.wait(timeout: .now() + 2)
        }
        setPhase(.stopped)
    }

    private func markExit() {
        flag.lock()
        if !didExit {
            didExit = true
            exitSem.signal()
        }
        flag.unlock()
    }

    private func isStopped() -> Bool {
        flag.lock()
        defer { flag.unlock() }
        return stopped
    }

    private func setPhase(_ phase: Phase) {
        phaseLock.lock()
        storedPhase = phase
        phaseLock.unlock()
        onPhase?(phase)
    }

    private func run() {
        var delay = 1.0
        while !isStopped() {
            setPhase(.connecting)
            do {
                try session()
                delay = 1
                if isStopped() { break }
            } catch let error as RTMPError {
                switch error {
                case .permanent(let reason):
                    setPhase(.failed(reason))
                    return
                case .transient(let reason):
                    if isStopped() { break }
                    setPhase(.failed(reason))
                    Thread.sleep(forTimeInterval: delay)
                    delay = min(delay * 2, 12)
                }
            } catch {
                if isStopped() { break }
                setPhase(.failed(error.localizedDescription))
                Thread.sleep(forTimeInterval: delay)
                delay = min(delay * 2, 12)
            }
        }
    }

    private func session() throws {
        reader = RTMPChunkReader()
        writer = RTMPChunkWriter()
        received = 0
        window = 2_500_000
        nextAck = window
        sentWindow = false
        let pipe = TCPPipe(host: target.host, port: UInt16(target.port), tls: target.tls)
        pipeLock.lock()
        self.pipe = pipe
        pipeLock.unlock()
        defer {
            pipe.cancel()
            pipeLock.lock()
            if self.pipe === pipe { self.pipe = nil }
            pipeLock.unlock()
        }
        try pipe.start()
        if isStopped() { return }
        try handshake(pipe)
        var hello = writer.setChunkSize(4096)
        hello.append(command(connectBody(), streamID: 0))
        try pipe.write(hello)
        _ = try readUntil(Date().addingTimeInterval(10)) { message in
            guard message.type == 20, let values = try? AMF.decode(message.payload) else { return false }
            return AMF.commandName(values) == "_result" && AMF.transaction(values) == 1
        }
        var setup = Data()
        setup.append(command(call("releaseStream", txn: 2, arg: .string(target.streamKey)), streamID: 0))
        setup.append(command(call("FCPublish", txn: 3, arg: .string(target.streamKey)), streamID: 0))
        setup.append(command(call("createStream", txn: 4, arg: nil), streamID: 0))
        try pipe.write(setup)
        let created = try readUntil(Date().addingTimeInterval(10)) { message in
            guard message.type == 20, let values = try? AMF.decode(message.payload) else { return false }
            return AMF.commandName(values) == "_result" && AMF.transaction(values) == 4
        }
        if let values = try? AMF.decode(created.payload), let id = AMF.streamID(values) {
            publishStream = UInt32(id)
        }
        let publish = AMF.encode([
            .string("publish"),
            .number(5),
            .null,
            .string(target.streamKey),
            .string("live"),
        ])
        try pipe.write(command(publish, streamID: publishStream))
        _ = try readUntil(Date().addingTimeInterval(8)) { message in
            guard message.type == 20, let values = try? AMF.decode(message.payload) else { return false }
            return AMF.statusCode(values)?.contains("Publish.Start") == true
        }
        if isStopped() { return }
        let cursorStart = bus.latestSeq
        setPhase(.publishing)
        try pump(pipe, cursor: cursorStart)
    }

    private func pump(_ pipe: TCPPipe, cursor start: UInt64) throws {
        var cursor = start
        var synced = false
        var asked = false
        while !isStopped() {
            // Lo que mandó el servidor (acks, pings) se atiende sin esperar.
            // Antes esta lectura esperaba hasta 50 ms antes de mirar si había cuadros nuevos:
            // cada cuadro esperaba ~29 ms en promedio y salían en ráfagas.
            do {
                let data = try pipe.drain()
                if !data.isEmpty {
                    received += data.count
                    for message in reader.append(data) {
                        if let extra = control(message) { try pipe.write(extra) }
                        if let failure = failure(in: message) { throw failure }
                    }
                }
            } catch let error as RTMPError {
                throw error
            } catch let error as PipeError {
                throw RTMPError.transient(String(describing: error))
            }
            if reader.failed { throw RTMPError.transient("respuesta RTMP inválida") }
            // Despierta apenas el encoder publica un cuadro. El tope de 20 ms solo sirve para volver a leer la red.
            let batch = bus.wait(after: cursor, timeout: 0.02)
            if batch.gap { synced = false }
            var blob = Data()
            var firstSent = synced ? 0 : batch.tags.count
            for (index, (seq, tag)) in batch.tags.enumerated() {
                cursor = seq
                if !synced {
                    guard tag.kind == .video, tag.keyframe else { continue }
                    firstSent = index
                    let headers = bus.headers()
                    if let script = headers.script { blob.append(media(script)) }
                    if let video = headers.video { blob.append(media(video)) }
                    if let audio = headers.audio { blob.append(media(audio)) }
                    synced = true
                }
                blob.append(media(tag))
            }
            if !blob.isEmpty {
                do { try pipe.write(blob) }
                catch { throw RTMPError.transient("no pude enviar el video") }
                if firstSent < batch.times.count { noteSent(batch.times[firstSent...]) }
            }
            if synced {
                asked = false
            } else if !asked {
                asked = true
                onKeyframe?()
            }
        }
    }

    private func handshake(_ pipe: TCPPipe) throws {
        var c1 = Data(count: 1536)
        c1.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            arc4random_buf(base.advanced(by: 8), 1528)
        }
        var hello = Data([0x03])
        hello.append(c1)
        try pipe.write(hello)
        let s0 = try pipe.read(min: 1, max: 1, timeout: 10)
        guard s0.first == 3 else { throw RTMPError.transient("el servidor no habla RTMP") }
        let s1 = try pipe.read(min: 1536, max: 1536, timeout: 10)
        _ = try pipe.read(min: 1536, max: 1536, timeout: 10)
        try pipe.write(s1)
    }

    private func readUntil(_ deadline: Date, match: (RTMPMessage) -> Bool) throws -> RTMPMessage {
        guard let pipe else { throw RTMPError.transient("sin conexión") }
        while Date() < deadline {
            if isStopped() { throw RTMPError.transient("detenido") }
            let data: Data
            do {
                let slice = max(0.05, min(0.5, deadline.timeIntervalSinceNow))
                data = try pipe.read(min: 1, max: 65_536, timeout: slice)
            } catch PipeError.timeout {
                continue
            } catch {
                throw RTMPError.transient("se cortó la conexión")
            }
            received += data.count
            for message in reader.append(data) {
                if let extra = control(message) { try pipe.write(extra) }
                if let failure = failure(in: message) { throw failure }
                if match(message) { return message }
            }
            if reader.failed { throw RTMPError.transient("respuesta RTMP inválida") }
        }
        throw RTMPError.transient("el servidor no confirmó")
    }

    private func control(_ message: RTMPMessage) -> Data? {
        var out = Data()
        if message.type == 5 || message.type == 6, message.payload.count >= 4 {
            let value = Int(Bytes.read32(message.payload, 0))
            if value > 0 {
                window = value
                nextAck = received + value
            }
            if !sentWindow {
                sentWindow = true
                var payload = Data()
                Bytes.append32(2_500_000, to: &payload)
                out.append(writer.message(csid: 2, type: 5, streamID: 0, timestamp: 0, payload: payload))
            }
        }
        if message.type == 4, message.payload.count >= 6 {
            let event = (UInt16(message.payload[message.payload.startIndex]) << 8)
                | UInt16(message.payload[message.payload.index(message.payload.startIndex, offsetBy: 1)])
            if event == 6 {
                var pong = Data([0x00, 0x07])
                pong.append(message.payload.subdata(in: 2..<6))
                out.append(writer.message(csid: 2, type: 4, streamID: 0, timestamp: 0, payload: pong))
            }
        }
        if received >= nextAck {
            var payload = Data()
            Bytes.append32(UInt32(truncatingIfNeeded: received), to: &payload)
            out.append(writer.message(csid: 2, type: 3, streamID: 0, timestamp: 0, payload: payload))
            nextAck = received + window
        }
        return out.isEmpty ? nil : out
    }

    private func failure(in message: RTMPMessage) -> RTMPError? {
        guard message.type == 20, let values = try? AMF.decode(message.payload),
              let code = AMF.statusCode(values) else { return nil }
        let permanent = [
            "NetConnection.Connect.Rejected",
            "NetStream.Publish.BadName",
            "NetStream.Publish.Denied",
            "NetStream.Publish.Unauthorized",
        ]
        if permanent.contains(where: { code.contains($0) }) {
            return .permanent("clave o servidor rechazado")
        }
        return nil
    }

    private func connectBody() -> Data {
        AMF.encode([
            .string("connect"),
            .number(1),
            .object([
                ("app", .string(target.app)),
                ("type", .string("nonprivate")),
                ("flashVer", .string("FMLE/3.0 (compatible; Fresco/1.0)")),
                ("tcUrl", .string(target.tcURL)),
                ("fpad", .bool(false)),
            ]),
        ])
    }

    private func call(_ name: String, txn: Double, arg: AMFValue?) -> Data {
        var values: [AMFValue] = [.string(name), .number(txn), .null]
        if let arg { values.append(arg) }
        return AMF.encode(values)
    }

    private func command(_ payload: Data, streamID: UInt32) -> Data {
        writer.message(csid: 3, type: 20, streamID: streamID, timestamp: 0, payload: payload)
    }

    private func media(_ tag: MediaTag) -> Data {
        let type: UInt8
        switch tag.kind {
        case .script: type = 18
        case .audio, .audioHeader: type = 8
        case .video, .videoHeader: type = 9
        }
        return writer.message(csid: 8, type: type, streamID: publishStream, timestamp: tag.timestamp, payload: tag.payload)
    }
}
