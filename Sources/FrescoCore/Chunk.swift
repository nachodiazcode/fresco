import Foundation

public struct RTMPMessage: Equatable {
    public var csid: Int
    public var type: UInt8
    public var streamID: UInt32
    public var timestamp: UInt32
    public var payload: Data

    public init(csid: Int, type: UInt8, streamID: UInt32, timestamp: UInt32, payload: Data) {
        self.csid = csid
        self.type = type
        self.streamID = streamID
        self.timestamp = timestamp
        self.payload = payload
    }
}

public struct RTMPChunkWriter {
    public var chunkSize = 128

    public init() {}

    public mutating func setChunkSize(_ size: Int) -> Data {
        var payload = Data()
        Bytes.append32(UInt32(size), to: &payload)
        let bytes = message(csid: 2, type: 1, streamID: 0, timestamp: 0, payload: payload)
        chunkSize = size
        return bytes
    }

    public mutating func message(csid: Int, type: UInt8, streamID: UInt32, timestamp: UInt32, payload: Data) -> Data {
        var out = Data()
        let extended = timestamp >= 0x00FF_FFFF
        let total = payload.count
        if total == 0 {
            writeHeader(fmt: 0, csid: csid, timestamp: timestamp, length: 0, type: type, streamID: streamID, extended: extended, into: &out)
            return out
        }
        var offset = 0
        var first = true
        while offset < total {
            let n = min(chunkSize, total - offset)
            if first {
                writeHeader(fmt: 0, csid: csid, timestamp: timestamp, length: total, type: type, streamID: streamID, extended: extended, into: &out)
                first = false
            } else {
                out.append(basic(fmt: 3, csid: csid))
                if extended {
                    Bytes.append32(timestamp, to: &out)
                }
            }
            let end = offset + n
            out.append(payload[payload.index(payload.startIndex, offsetBy: offset)..<payload.index(payload.startIndex, offsetBy: end)])
            offset = end
        }
        return out
    }

    private func writeHeader(fmt: Int, csid: Int, timestamp: UInt32, length: Int, type: UInt8, streamID: UInt32, extended: Bool, into data: inout Data) {
        data.append(basic(fmt: fmt, csid: csid))
        if extended {
            data.append(contentsOf: [0xFF, 0xFF, 0xFF])
        } else {
            Bytes.append24(Int(timestamp), to: &data)
        }
        Bytes.append24(length, to: &data)
        data.append(type)
        Bytes.append32LE(streamID, to: &data)
        if extended {
            Bytes.append32(timestamp, to: &data)
        }
    }

    private func basic(fmt: Int, csid: Int) -> Data {
        if csid < 64 {
            return Data([UInt8((fmt << 6) | csid)])
        }
        if csid < 320 {
            return Data([UInt8(fmt << 6), UInt8(csid - 64)])
        }
        let n = csid - 64
        return Data([UInt8((fmt << 6) | 1), UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF)])
    }
}

public struct RTMPChunkReader {
    public var chunkSize = 128
    public private(set) var failed = false
    private var buf = Data()
    private var off = 0
    private var channels: [Int: Chan] = [:]

    public init() {}

    private struct Chan {
        var timestamp: UInt32 = 0
        var delta: UInt32 = 0
        var length = 0
        var type: UInt8 = 0
        var streamID: UInt32 = 0
        var body = Data()
        var extended = false
        var collecting = false
    }

    private enum Step {
        case needMore
        case partial
        case message(RTMPMessage)
    }

    public mutating func append(_ data: Data) -> [RTMPMessage] {
        if failed { return [] }
        buf.append(data)
        var out: [RTMPMessage] = []
        while !failed {
            let mark = off
            switch step() {
            case .needMore:
                off = mark
                compact()
                return out
            case .partial:
                break
            case .message(let message):
                out.append(message)
                if message.type == 1, message.payload.count >= 4 {
                    let size = Int(Bytes.read32(message.payload, 0) & 0x7FFF_FFFF)
                    if size >= 1 { chunkSize = size }
                }
            }
        }
        return out
    }

    private mutating func step() -> Step {
        guard has(1) else { return .needMore }
        let first = byte(off)
        let fmt = Int(first >> 6)
        var csid = Int(first & 0x3F)
        var consumed = 1
        if csid == 0 {
            guard has(2) else { return .needMore }
            csid = Int(byte(off + 1)) + 64
            consumed = 2
        } else if csid == 1 {
            guard has(3) else { return .needMore }
            csid = Int(byte(off + 1)) | (Int(byte(off + 2)) << 8)
            csid += 64
            consumed = 3
        }

        let headerLen: Int
        switch fmt {
        case 0: headerLen = 11
        case 1: headerLen = 7
        case 2: headerLen = 3
        default: headerLen = 0
        }
        guard has(consumed + headerLen) else { return .needMore }

        var chan = channels[csid] ?? Chan()
        var cursor = off + consumed
        var tsField: UInt32 = 0
        var extendedNow = false
        if headerLen >= 3 {
            tsField = UInt32(read24(cursor))
            cursor += 3
        }
        if fmt == 0 || fmt == 1 {
            let length = read24(cursor)
            cursor += 3
            let type = byte(cursor)
            cursor += 1
            if length > 4_000_000 {
                failed = true
                return .needMore
            }
            chan.length = length
            chan.type = type
            chan.body.removeAll(keepingCapacity: true)
            chan.collecting = false
        }
        if fmt == 0 {
            chan.streamID = read32LE(cursor)
            cursor += 4
            chan.delta = 0
            if tsField == 0x00FF_FFFF {
                extendedNow = true
            } else {
                chan.timestamp = tsField
                chan.extended = false
            }
        } else if fmt == 1 || fmt == 2 {
            if tsField == 0x00FF_FFFF {
                extendedNow = true
            } else {
                chan.delta = tsField
                chan.timestamp &+= tsField
                chan.extended = false
            }
        } else if !chan.collecting {
            chan.timestamp &+= chan.delta
        }

        if extendedNow || (fmt == 3 && chan.extended) {
            guard has(cursor - off + 4) else { return .needMore }
            let ext = read32(cursor)
            cursor += 4
            if fmt == 0 {
                chan.timestamp = ext
            } else if fmt == 3 && chan.collecting {
                // Continuation repeats the absolute timestamp.
            } else if fmt == 3 {
                chan.delta = ext
                chan.timestamp &+= ext
            } else {
                chan.delta = ext
                chan.timestamp &+= ext
            }
            chan.extended = true
        }

        let need = chan.length - chan.body.count
        if need < 0 {
            failed = true
            return .needMore
        }
        let takeN = min(chunkSize, need)
        guard buf.count - cursor >= takeN else { return .needMore }
        if takeN > 0 {
            chan.body.append(buf[buf.index(buf.startIndex, offsetBy: cursor)..<buf.index(buf.startIndex, offsetBy: cursor + takeN)])
        }
        off = cursor + takeN
        if chan.body.count < chan.length {
            chan.collecting = true
            channels[csid] = chan
            return .partial
        }
        let message = RTMPMessage(csid: csid, type: chan.type, streamID: chan.streamID, timestamp: chan.timestamp, payload: chan.body)
        chan.body.removeAll(keepingCapacity: true)
        chan.collecting = false
        channels[csid] = chan
        return .message(message)
    }

    private func has(_ n: Int) -> Bool { buf.count - off >= n }

    private func byte(_ index: Int) -> UInt8 {
        buf[buf.index(buf.startIndex, offsetBy: index)]
    }

    private func read24(_ index: Int) -> Int {
        (Int(byte(index)) << 16) | (Int(byte(index + 1)) << 8) | Int(byte(index + 2))
    }

    private func read32(_ index: Int) -> UInt32 {
        (UInt32(byte(index)) << 24) | (UInt32(byte(index + 1)) << 16) | (UInt32(byte(index + 2)) << 8) | UInt32(byte(index + 3))
    }

    private func read32LE(_ index: Int) -> UInt32 {
        UInt32(byte(index)) | (UInt32(byte(index + 1)) << 8) | (UInt32(byte(index + 2)) << 16) | (UInt32(byte(index + 3)) << 24)
    }

    private mutating func compact() {
        if off > 65_536 {
            buf.removeFirst(off)
            off = 0
        }
    }
}
