import Foundation

public struct PublishTarget: Equatable {
    public var host: String
    public var port: Int
    public var app: String
    public var streamKey: String
    public var tls: Bool

    public var tcURL: String {
        let scheme = tls ? "rtmps" : "rtmp"
        let defaultPort = tls ? 443 : 1935
        if port == defaultPort {
            return "\(scheme)://\(host)/\(app)"
        }
        return "\(scheme)://\(host):\(port)/\(app)"
    }
}

public func parseTarget(server: String, streamKey: String) -> PublishTarget? {
    var raw = server.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return nil }
    if !raw.contains("://") { raw = "rtmp://\(raw)" }
    guard let parts = URL(string: raw), let host = parts.host, !host.isEmpty else { return nil }
    let scheme = (parts.scheme ?? "rtmp").lowercased()
    guard scheme == "rtmp" || scheme == "rtmps" else { return nil }
    let tls = scheme == "rtmps"
    let port = parts.port ?? (tls ? 443 : 1935)
    let segments = parts.path.split(separator: "/").map(String.init)
    // Kick often hands back a host with no path. The application name is "app".
    let app = segments.first ?? "app"
    guard !app.isEmpty else { return nil }
    let explicit = streamKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let pathKey = segments.dropFirst().joined(separator: "/")
    let key = explicit.isEmpty ? pathKey : explicit
    guard !key.isEmpty else { return nil }
    return PublishTarget(host: host, port: port, app: app, streamKey: key, tls: tls)
}
