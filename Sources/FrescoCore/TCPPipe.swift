import Foundation
import Network

enum PipeError: Error {
    case timeout
    case closed
    case failed(String)
}

final class TCPPipe {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let cond = NSCondition()
    private var buffer = Data()
    private var ready = false
    private var pumped = false
    private var closed = false
    private var failedText: String?
    private let writeLock = NSLock()

    init(host: String, port: UInt16, tls: Bool) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 8
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        let parameters = tls
            ? NWParameters(tls: NWProtocolTLS.Options(), tcp: tcp)
            : NWParameters(tls: nil, tcp: tcp)
        queue = DispatchQueue(label: "fresco.tcp.\(host).\(port)")
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port)!,
            using: parameters
        )
    }

    func start() throws {
        connection.stateUpdateHandler = { [weak self] state in
            self?.apply(state)
        }
        connection.start(queue: queue)
        let deadline = Date().addingTimeInterval(10)
        cond.lock()
        while !ready && !closed && Date() < deadline {
            cond.wait(until: deadline)
        }
        let ok = ready
        let err = failedText
        cond.unlock()
        if !ok {
            cancel()
            throw PipeError.failed(err ?? "tiempo de conexión agotado")
        }
    }

    func read(min minCount: Int, max maxCount: Int, timeout: TimeInterval) throws -> Data {
        let deadline = Date().addingTimeInterval(max(timeout, 0.01))
        cond.lock()
        defer { cond.unlock() }
        while buffer.count < minCount && !closed && Date() < deadline {
            cond.wait(until: deadline)
        }
        if buffer.isEmpty {
            if closed { throw failedText.map(PipeError.failed) ?? .closed }
            throw PipeError.timeout
        }
        let n = min(max(maxCount, 1), buffer.count)
        let out = Data(buffer.prefix(n))
        buffer.removeFirst(n)
        return out
    }

    /// Lo que ya llegó, sin esperar. Vacío si no hay nada; falla si la conexión se cerró.
    func drain(max maxCount: Int = 65_536) throws -> Data {
        cond.lock()
        defer { cond.unlock() }
        if buffer.isEmpty {
            if closed { throw failedText.map(PipeError.failed) ?? .closed }
            return Data()
        }
        let n = min(max(maxCount, 1), buffer.count)
        let out = Data(buffer.prefix(n))
        buffer.removeFirst(n)
        return out
    }

    func write(_ data: Data) throws {
        if data.isEmpty { return }
        writeLock.lock()
        defer { writeLock.unlock() }
        var errorText: String?
        let sem = DispatchSemaphore(value: 0)
        connection.send(content: data, completion: .contentProcessed { error in
            errorText = error.map { $0.localizedDescription }
            sem.signal()
        })
        if sem.wait(timeout: .now() + 8) == .timedOut {
            throw PipeError.timeout
        }
        if let errorText { throw PipeError.failed(errorText) }
    }

    func cancel() {
        connection.cancel()
        cond.lock()
        closed = true
        cond.broadcast()
        cond.unlock()
    }

    private func apply(_ state: NWConnection.State) {
        var shouldPump = false
        cond.lock()
        switch state {
        case .ready:
            ready = true
            if !pumped {
                pumped = true
                shouldPump = true
            }
        case .failed(let error):
            failedText = error.localizedDescription
            closed = true
        case .cancelled:
            closed = true
        default:
            break
        }
        cond.broadcast()
        cond.unlock()
        if shouldPump { pump() }
    }

    private func pump() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            self.cond.lock()
            if let data, !data.isEmpty { self.buffer.append(data) }
            if complete || error != nil {
                self.closed = true
                if let error { self.failedText = error.localizedDescription }
            }
            let stop = self.closed
            self.cond.broadcast()
            self.cond.unlock()
            if !stop { self.pump() }
        }
    }
}
