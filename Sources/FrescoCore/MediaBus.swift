import Foundation

public struct MediaTag: Equatable {
    public enum Kind: Equatable {
        case script
        case audioHeader
        case audio
        case videoHeader
        case video
    }

    public var kind: Kind
    public var timestamp: UInt32
    public var payload: Data
    public var keyframe: Bool

    public init(kind: Kind, timestamp: UInt32, payload: Data, keyframe: Bool) {
        self.kind = kind
        self.timestamp = timestamp
        self.payload = payload
        self.keyframe = keyframe
    }
}

public struct BusBatch {
    public var tags: [(UInt64, MediaTag)]
    public var gap: Bool
    /// Cuándo se publicó cada tag (CFAbsoluteTime), en el mismo orden que `tags`.
    public var times: [CFAbsoluteTime] = []
}

public final class MediaBus {
    /// ~4,5 s a 60 fps video + 47 fps audio (~107 tags/s): absorbe micro-cortes de Wi-Fi/subida
    /// sin desincronizar RTMP ni provocar saltos de 2 s esperando el próximo keyframe.
    public static let maxQueued = 480
    private let maxQueuedLimit: Int
    private let trimTarget: Int
    private let cond = NSCondition()
    private var seq: UInt64 = 0
    private var items: [(UInt64, MediaTag)] = []
    private var stamps: [CFAbsoluteTime] = []
    private var scriptTag: MediaTag?
    private var audioHeaderTag: MediaTag?
    private var videoHeaderTag: MediaTag?

    public init(maxQueued: Int = MediaBus.maxQueued) {
        let clamped = max(16, maxQueued)
        self.maxQueuedLimit = clamped
        self.trimTarget = max(8, (clamped * 3) / 4)
    }

    public func publish(_ tag: MediaTag) {
        cond.lock()
        store(tag)
        cond.broadcast()
        cond.unlock()
    }

    public func publishVideo(header: MediaTag?, frame: MediaTag) {
        cond.lock()
        if let header { videoHeaderTag = header }
        store(frame)
        cond.broadcast()
        cond.unlock()
    }

    public var latestSeq: UInt64 {
        cond.lock()
        defer { cond.unlock() }
        return seq
    }

    public func headers() -> (script: MediaTag?, video: MediaTag?, audio: MediaTag?) {
        cond.lock()
        defer { cond.unlock() }
        return (scriptTag, videoHeaderTag, audioHeaderTag)
    }

    public func wait(after cursor: UInt64, timeout: TimeInterval) -> BusBatch {
        cond.lock()
        defer { cond.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let first = items.firstIndex(where: { $0.0 > cursor }) {
                let gap = cursor != 0 && items[0].0 > cursor + 1
                return BusBatch(tags: Array(items[first...]), gap: gap, times: Array(stamps[first...]))
            }
            if Date() >= deadline {
                return BusBatch(tags: [], gap: false)
            }
            cond.wait(until: deadline)
        }
    }

    private func store(_ tag: MediaTag) {
        switch tag.kind {
        case .script:
            scriptTag = tag
        case .audioHeader:
            audioHeaderTag = tag
        case .videoHeader:
            videoHeaderTag = tag
        case .audio, .video:
            seq += 1
            items.append((seq, tag))
            stamps.append(CFAbsoluteTimeGetCurrent())
            if items.count > maxQueuedLimit {
                let minDrop = items.count - trimTarget
                // Si hay un keyframe de video cerca del punto de recorte, recortamos justo ahí
                // para que RTMP enganche de inmediato sin descartar otros 2 segundos extra.
                var dropCount = minDrop
                if let keyIdx = items[minDrop...].firstIndex(where: { $0.1.kind == .video && $0.1.keyframe }),
                   items.count - keyIdx >= max(8, trimTarget / 3) {
                    dropCount = keyIdx
                }
                items.removeFirst(dropCount)
                stamps.removeFirst(dropCount)
            }
        }
    }
}
