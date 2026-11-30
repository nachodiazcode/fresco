import Foundation
import FrescoCore

/// Lee el chat público de Twitch por IRC anónimo. No usa la clave de transmisión.
final class TwitchChatClient {
    private let queue = DispatchQueue(label: "cl.ignacio.fresco.twitch")
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var generation = 0
    private var channel = ""
    private var onLine: ((ChatOverlayLine) -> Void)?
    private var onStatus: ((String) -> Void)?

    func start(login: String, onLine: @escaping (ChatOverlayLine) -> Void, onStatus: @escaping (String) -> Void) {
        let name = TwitchIRC.login(login)
        queue.async { [weak self] in
            guard let self else { return }
            self.stopLocked()
            self.onLine = onLine
            self.onStatus = onStatus
            guard TwitchIRC.isLogin(name) else {
                onStatus("Escribe el canal de Twitch y pulsa retorno.")
                return
            }
            self.channel = name
            self.generation += 1
            self.openLocked(generation: self.generation)
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    private func stopLocked() {
        generation += 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func openLocked(generation gen: Int) {
        guard gen == generation, TwitchIRC.isLogin(channel) else { return }
        guard let url = URL(string: "wss://irc-ws.chat.twitch.tv:443") else { return }
        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: url)
        self.session = session
        self.task = task
        task.resume()
        let nick = "justinfan\(Int.random(in: 10_000...99_999))"
        sendLocked("CAP REQ :twitch.tv/tags")
        sendLocked("PASS SCHMOOPIIE")
        sendLocked("NICK \(nick)")
        sendLocked("JOIN #\(channel)")
        onStatus?("Twitch #\(channel)")
        receiveLocked(generation: gen)
    }

    private func sendLocked(_ text: String) {
        task?.send(.string(text)) { _ in }
    }

    private func receiveLocked(generation gen: Int) {
        task?.receive { [weak self] result in
            self?.queue.async {
                guard let self, gen == self.generation else { return }
                switch result {
                case .failure:
                    self.onStatus?("Twitch desconectado. Reintento…")
                    self.task?.cancel(with: .goingAway, reason: nil)
                    self.task = nil
                    self.session?.invalidateAndCancel()
                    self.session = nil
                    self.queue.asyncAfter(deadline: .now() + 12) { [weak self] in
                        guard let self, gen == self.generation else { return }
                        self.openLocked(generation: gen)
                    }
                case .success(let message):
                    if case .string(let text) = message {
                        self.consumeLocked(text)
                    }
                    self.receiveLocked(generation: gen)
                }
            }
        }
    }

    private func consumeLocked(_ text: String) {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.hasPrefix("PING") {
                sendLocked("PONG :tmi.twitch.tv")
                continue
            }
            guard let message = TwitchIRC.privmsg(line), message.channel == channel else { continue }
            onLine?(ChatOverlayLine(
                id: message.id,
                author: message.author,
                text: message.text,
                role: message.role,
                superAmount: message.bits.isEmpty ? "" : "\(message.bits) bits",
                platform: .twitch
            ))
        }
    }
}
