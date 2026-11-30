import Foundation

enum Bytes {
    static func append24(_ value: Int, to data: inout Data) {
        let v = value & 0xFF_FFFF
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8(v & 0xFF))
    }

    static func append24signed(_ value: Int, to data: inout Data) {
        let clamped = max(-0x80_0000, min(0x7F_FFFF, value))
        let bits = UInt32(bitPattern: Int32(clamped)) & 0xFF_FFFF
        data.append(UInt8((bits >> 16) & 0xFF))
        data.append(UInt8((bits >> 8) & 0xFF))
        data.append(UInt8(bits & 0xFF))
    }

    static func append32(_ value: UInt32, to data: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    static func append32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    static func appendDouble(_ value: Double, to data: inout Data) {
        var be = value.bitPattern.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    static func read24(_ data: Data, _ offset: Int) -> Int {
        let b0 = Int(data[data.index(data.startIndex, offsetBy: offset)])
        let b1 = Int(data[data.index(data.startIndex, offsetBy: offset + 1)])
        let b2 = Int(data[data.index(data.startIndex, offsetBy: offset + 2)])
        return (b0 << 16) | (b1 << 8) | b2
    }

    static func read32(_ data: Data, _ offset: Int) -> UInt32 {
        let i = data.index(data.startIndex, offsetBy: offset)
        let b0 = UInt32(data[i])
        let b1 = UInt32(data[data.index(after: i)])
        let b2 = UInt32(data[data.index(i, offsetBy: 2)])
        let b3 = UInt32(data[data.index(i, offsetBy: 3)])
        return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
    }

    static func read32LE(_ data: Data, _ offset: Int) -> UInt32 {
        let i = data.index(data.startIndex, offsetBy: offset)
        let b0 = UInt32(data[i])
        let b1 = UInt32(data[data.index(after: i)])
        let b2 = UInt32(data[data.index(i, offsetBy: 2)])
        let b3 = UInt32(data[data.index(i, offsetBy: 3)])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }

    static func readDouble(_ data: Data, _ offset: Int) -> Double {
        let bits = UInt64(read32(data, offset)) << 32 | UInt64(read32(data, offset + 4))
        return Double(bitPattern: bits)
    }
}
