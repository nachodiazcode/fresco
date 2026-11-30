import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Imagen fija o video de fondo. Lee en una cola propia y tira cuadros si se atrasa, para no frenar el encode.
final class BackdropPlayer {
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let queue = DispatchQueue(label: "fresco.backdrop", qos: .utility)
    private let converter = NV12Converter()
    private var token = UUID()

    func showImage(_ url: URL) {
        let mine = UUID()
        token = mine
        queue.async { [weak self] in
            guard let self, self.token == mine else { return }
            if let buffer = self.converter.file(url, maxEdge: 1280) {
                self.onFrame?(buffer)
            }
        }
    }

    func playVideo(_ url: URL) {
        let mine = UUID()
        token = mine
        queue.async { [weak self] in
            self?.runVideo(url, token: mine)
        }
    }

    func stop() {
        token = UUID()
    }

    private func runVideo(_ url: URL, token mine: UUID) {
        let asset = AVURLAsset(url: url)
        let tracks = asset.tracks(withMediaType: .video)
        guard let track = tracks.first else { return }
        let natural = track.naturalSize.applying(track.preferredTransform)
        let rawW = Int(abs(natural.width).rounded())
        let rawH = Int(abs(natural.height).rounded())
        let fitted = NV12Converter.evenFit(width: max(rawW, 2), height: max(rawH, 2), maxEdge: 1280)
        let nominal = track.nominalFrameRate > 1 ? Double(track.nominalFrameRate) : 30
        let fps = min(30, nominal)
        let frameTime = 1.0 / fps

        while token == mine {
            let reader: AVAssetReader
            do {
                reader = try AVAssetReader(asset: asset)
            } catch {
                return
            }
            let settings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: fitted.width,
                kCVPixelBufferHeightKey as String: fitted.height,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return }
            reader.add(output)
            guard reader.startReading() else { return }
            let started = CFAbsoluteTimeGetCurrent()
            var index = 0
            while token == mine, reader.status == .reading {
                guard let sample = output.copyNextSampleBuffer(),
                      let image = CMSampleBufferGetImageBuffer(sample) else { break }
                let target = started + Double(index) * frameTime
                let now = CFAbsoluteTimeGetCurrent()
                if now - target > 0.20 {
                    index += 1
                    continue
                }
                if target > now {
                    Thread.sleep(forTimeInterval: min(0.05, target - now))
                }
                if token != mine { break }
                if CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    || CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
                    onFrame?(image)
                } else if let converted = converter.bgra(image, maxEdge: 1280) {
                    onFrame?(converted)
                }
                index += 1
            }
            if token != mine { return }
            if index == 0 {
                return
            }
        }
    }
}
