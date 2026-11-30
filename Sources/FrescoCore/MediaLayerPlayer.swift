import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Metal

/// Reproduce una fuente de video por escena en una cola propia (NV12 listo para Metal).
/// Tolera pausa, reinicio, bucle y rotación vertical del iPhone sin frenar el encode ni el hilo principal.
final class MediaVideoTrackPlayer {
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let queue: DispatchQueue
    private let converter = NV12Converter()
    private let stateLock = NSLock()
    private var token = UUID()
    private var paused = false
    private var looping = true
    private var restartCount = 0

    init(id: UUID) {
        self.queue = DispatchQueue(label: "fresco.media.\(id.uuidString.prefix(8))", qos: .utility)
    }

    func start(url: URL, loop: Bool, paused: Bool) {
        let mine = UUID()
        stateLock.lock()
        token = mine
        looping = loop
        self.paused = paused
        restartCount = 0
        stateLock.unlock()
        queue.async { [weak self] in
            self?.runVideo(url, token: mine)
        }
    }

    func setLoop(_ loop: Bool) {
        stateLock.lock()
        looping = loop
        stateLock.unlock()
    }

    func setPaused(_ paused: Bool) {
        stateLock.lock()
        self.paused = paused
        stateLock.unlock()
    }

    func restart() {
        stateLock.lock()
        restartCount &+= 1
        stateLock.unlock()
    }

    func stop() {
        stateLock.lock()
        token = UUID()
        stateLock.unlock()
    }

    private func currentState() -> (token: UUID, paused: Bool, loop: Bool, restart: Int) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (token, paused, looping, restartCount)
    }

    private func runVideo(_ url: URL, token mine: UUID) {
        let asset = AVURLAsset(url: url)
        let tracks = asset.tracks(withMediaType: .video)
        guard let track = tracks.first else { return }
        let preferred = track.preferredTransform
        let needsTransform = !preferred.isIdentity
        let natural = track.naturalSize.applying(preferred)
        let rawW = Int(abs(natural.width).rounded())
        let rawH = Int(abs(natural.height).rounded())
        let fitted = NV12Converter.evenFit(width: max(rawW, 2), height: max(rawH, 2), maxEdge: 1280)
        let nominal = track.nominalFrameRate > 1 ? Double(track.nominalFrameRate) : 30
        let fps = min(30, nominal)
        let frameTime = 1.0 / fps

        while currentState().token == mine {
            let runRestart = currentState().restart
            guard let (reader, output) = makeReader(asset: asset, track: track, fitted: fitted, needsTransform: needsTransform) else {
                return
            }
            guard reader.startReading() else { return }

            var anchor = CFAbsoluteTimeGetCurrent()
            var index = 0
            var deliveredAny = false

            while reader.status == .reading {
                let st = currentState()
                if st.token != mine {
                    reader.cancelReading()
                    return
                }
                if st.restart != runRestart {
                    reader.cancelReading()
                    break
                }
                if st.paused && deliveredAny {
                    // En pausa mantiene el último cuadro sin consumir CPU y reancla el reloj al volver.
                    Thread.sleep(forTimeInterval: 0.05)
                    anchor = CFAbsoluteTimeGetCurrent() - Double(index) * frameTime
                    continue
                }

                guard let sample = output.copyNextSampleBuffer(),
                      let image = CMSampleBufferGetImageBuffer(sample) else { break }

                let target = anchor + Double(index) * frameTime
                let now = CFAbsoluteTimeGetCurrent()
                if deliveredAny && now - target > 0.20 {
                    index += 1
                    continue
                }
                if target > now {
                    Thread.sleep(forTimeInterval: min(0.05, target - now))
                }
                let afterSleep = currentState()
                if afterSleep.token != mine {
                    reader.cancelReading()
                    return
                }
                if afterSleep.restart != runRestart {
                    reader.cancelReading()
                    break
                }

                let fmt = CVPixelBufferGetPixelFormatType(image)
                if fmt == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    || fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
                    onFrame?(image)
                    deliveredAny = true
                } else if let converted = converter.bgra(image, maxEdge: 1280) {
                    onFrame?(converted)
                    deliveredAny = true
                }
                index += 1
            }

            let endState = currentState()
            if endState.token != mine { return }
            if endState.restart != runRestart { continue }
            if !deliveredAny { return }

            // Si no está en bucle, queda congelado en el último cuadro hasta que lo reinicien o activen el bucle.
            while true {
                let waitState = currentState()
                if waitState.token != mine { return }
                if waitState.loop || waitState.restart != runRestart { break }
                Thread.sleep(forTimeInterval: 0.08)
            }
        }
    }

    private func makeReader(
        asset: AVURLAsset,
        track: AVAssetTrack,
        fitted: (width: Int, height: Int),
        needsTransform: Bool
    ) -> (AVAssetReader, AVAssetReaderOutput)? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        if needsTransform {
            // Videos verticales del iPhone traen preferredTransform: AVVideoComposition los entrega ya derechos.
            let settings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: settings)
            let comp = AVMutableVideoComposition(propertiesOf: asset)
            let scaleX = CGFloat(fitted.width) / max(1, comp.renderSize.width)
            let scaleY = CGFloat(fitted.height) / max(1, comp.renderSize.height)
            let scale = min(scaleX, scaleY)
            if scale < 0.99 {
                comp.renderSize = CGSize(width: fitted.width, height: fitted.height)
                if let instruction = comp.instructions.first as? AVMutableVideoCompositionInstruction,
                   let layer = instruction.layerInstructions.first as? AVMutableVideoCompositionLayerInstruction {
                    var start = CGAffineTransform.identity
                    var end = CGAffineTransform.identity
                    var range = CMTimeRange.zero
                    if layer.getTransformRamp(for: .zero, start: &start, end: &end, timeRange: &range) {
                        layer.setTransform(start.concatenating(CGAffineTransform(scaleX: scale, y: scale)), at: .zero)
                    } else {
                        layer.setTransform(track.preferredTransform.concatenating(CGAffineTransform(scaleX: scale, y: scale)), at: .zero)
                    }
                }
            }
            output.videoComposition = comp
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            return (reader, output)
        } else {
            let settings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: fitted.width,
                kCVPixelBufferHeightKey as String: fitted.height,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            return (reader, output)
        }
    }
}

/// Administra los reproductores activos de fuentes de video de la escena actual.
final class MediaDeck {
    var onFrames: (([UUID: CVPixelBuffer]) -> Void)?

    private struct Entry {
        var path: String
        var player: MediaVideoTrackPlayer
    }

    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]
    private var frames: [UUID: CVPixelBuffer] = [:]
    private let maxSimultaneousVideos = 6

    func sync(_ sources: [SceneMediaSource]) {
        let wanted = sources
            .filter { $0.kind == .video && $0.visible && !$0.path.isEmpty && FileManager.default.fileExists(atPath: $0.path) }
            .prefix(maxSimultaneousVideos)
        let wantedByID = Dictionary(wanted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var toStop: [MediaVideoTrackPlayer] = []
        var toStart: [(UUID, MediaVideoTrackPlayer, URL, Bool, Bool)] = []
        var snapshot: [UUID: CVPixelBuffer]? = nil

        lock.lock()
        // Detener videos que ya no están visibles o cuya ruta cambió.
        for (id, entry) in entries {
            if let match = wantedByID[id], match.path == entry.path {
                entry.player.setLoop(match.loop)
                entry.player.setPaused(match.paused)
            } else {
                toStop.append(entry.player)
                entries.removeValue(forKey: id)
                if frames.removeValue(forKey: id) != nil {
                    snapshot = frames
                }
            }
        }

        // Arrancar videos nuevos.
        for source in wanted where entries[source.id] == nil {
            let player = MediaVideoTrackPlayer(id: source.id)
            let id = source.id
            player.onFrame = { [weak self] buffer in
                self?.receiveFrame(id: id, buffer: buffer)
            }
            entries[id] = Entry(path: source.path, player: player)
            toStart.append((id, player, URL(fileURLWithPath: source.path), source.loop, source.paused))
        }
        lock.unlock()

        for old in toStop { old.stop() }
        for (_, player, url, loop, paused) in toStart {
            player.start(url: url, loop: loop, paused: paused)
        }
        if let snapshot {
            onFrames?(snapshot)
        }
    }

    func restart(id: UUID) {
        lock.lock()
        let player = entries[id]?.player
        lock.unlock()
        player?.restart()
    }

    func stopAll() {
        lock.lock()
        let all = entries.values.map(\.player)
        entries.removeAll()
        let hadFrames = !frames.isEmpty
        frames.removeAll()
        lock.unlock()
        for player in all { player.stop() }
        if hadFrames { onFrames?([:]) }
    }

    func latestFrames() -> [UUID: CVPixelBuffer] {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }

    private func receiveFrame(id: UUID, buffer: CVPixelBuffer) {
        lock.lock()
        guard entries[id] != nil else {
            lock.unlock()
            return
        }
        frames[id] = buffer
        let copy = frames
        lock.unlock()
        onFrames?(copy)
    }
}

/// Caché de texturas GPU RGBA8 para fuentes de imagen (PNG con alfa, JPG, HEIC).
/// Carga y escala una sola vez en una cola de fondo; mover o redimensionar la imagen cuesta 0 CPU.
final class MediaImageTextureCache {
    struct LoadedTexture {
        var texture: MTLTexture
        var width: Int
        var height: Int
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "fresco.media-images", qos: .userInitiated)
    private var textures: [String: LoadedTexture] = [:]
    private var loading: Set<String> = []
    private var failed: Set<String> = []

    func texture(for path: String, device: MTLDevice, syncFallback: Bool = false) -> LoadedTexture? {
        let key = revisionKey(path: path)
        guard !key.isEmpty else { return nil }

        lock.lock()
        if let hit = textures[key] {
            lock.unlock()
            return hit
        }
        if failed.contains(key) {
            lock.unlock()
            return nil
        }
        if !syncFallback {
            if loading.contains(key) {
                lock.unlock()
                return nil
            }
            loading.insert(key)
            lock.unlock()
            queue.async { [weak self] in
                self?.loadAndStore(path: path, key: key, device: device)
            }
            return nil
        }
        lock.unlock()
        return loadAndStore(path: path, key: key, device: device)
    }

    @discardableResult
    private func loadAndStore(path: String, key: String, device: MTLDevice) -> LoadedTexture? {
        let url = URL(fileURLWithPath: path)
        guard let cg = MediaProbe.loadOrientedImage(url: url, maxEdge: 1920),
              cg.width > 1, cg.height > 1 else {
            lock.lock()
            loading.remove(key)
            failed.insert(key)
            if failed.count > 48 { failed.removeAll() }
            lock.unlock()
            return nil
        }

        let w = cg.width
        let h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            lock.lock()
            loading.remove(key)
            lock.unlock()
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else {
            lock.lock()
            loading.remove(key)
            lock.unlock()
            return nil
        }
        bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, w, h),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: w * 4
                )
            }
        }
        let loaded = LoadedTexture(texture: tex, width: w, height: h)
        lock.lock()
        loading.remove(key)
        if textures.count >= 20 { textures.removeAll() }
        textures[key] = loaded
        lock.unlock()
        return loaded
    }

    private func revisionKey(path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let modified = (try? FileManager.default.attributesOfItem(atPath: trimmed)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        return "\(trimmed)|\(modified)"
    }
}
