import CoreVideo
import Foundation

public struct CameraFormatOption: Equatable {
    public var width: Int
    public var height: Int
    public var maxFPS: Double
    public var minFPS: Double
    public var pixel: UInt32

    public init(width: Int, height: Int, maxFPS: Double, minFPS: Double, pixel: UInt32) {
        self.width = width
        self.height = height
        self.maxFPS = maxFPS
        self.minFPS = minFPS
        self.pixel = pixel
    }
}

public enum FormatPicker {
    /// Prefers the encode size at the target frame rate. A smaller 60 fps format
    /// beats a larger 30 fps one. Formats above the target size lose, so a 4K
    /// sensor mode is not decoded just to be thrown away.
    public static func choose(_ options: [CameraFormatOption], width: Int, height: Int, fps: Int) -> CameraFormatOption? {
        ranked(options, width: width, height: height, fps: fps).first
    }

    public static func ranked(_ options: [CameraFormatOption], width: Int, height: Int, fps: Int) -> [CameraFormatOption] {
        options
            .filter { $0.width >= 2 && $0.height >= 2 && $0.width.isMultiple(of: 2) && $0.height.isMultiple(of: 2) }
            .sorted { score($0, width: width, height: height, fps: fps) > score($1, width: width, height: height, fps: fps) }
    }

    public static func appliedFPS(_ option: CameraFormatOption, target: Int) -> Int {
        let cap = Int(option.maxFPS.rounded(.down))
        let floor = max(1, Int(option.minFPS.rounded(.up)))
        return min(max(target, floor), max(cap, floor))
    }

    private static func score(_ option: CameraFormatOption, width: Int, height: Int, fps: Int) -> Int {
        var score = 0
        let hasRate = option.maxFPS + 0.05 >= Double(fps) && option.minFPS <= Double(fps) + 0.05
        if hasRate {
            score += 100_000_000
        } else {
            score += Int(option.maxFPS.rounded(.down)) * 1_000
        }
        let fits = option.width <= width && option.height <= height
        if fits {
            score += 50_000_000
            score += option.width * option.height / 100
            if option.width == width && option.height == height {
                score += 5_000_000
            }
        } else {
            score -= option.width * option.height / 100
        }
        let aspect = Double(option.width) / Double(option.height)
        let targetAspect = Double(width) / Double(max(height, 1))
        if abs(aspect - targetAspect) < 0.08 {
            score += 2_000_000
        }
        if option.pixel == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
            score += 1_000_000
        } else if option.pixel == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
            score += 800_000
        }
        return score
    }
}
