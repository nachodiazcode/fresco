import Foundation

public enum AMFValue: Equatable {
    case number(Double)
    case bool(Bool)
    case string(String)
    case object([(String, AMFValue)])
    case ecma([(String, AMFValue)])
    case array([AMFValue])
    case null
    case undefined

    // Un arreglo de tuplas no sintetiza Equatable. La comparación es explícita.
    public static func == (lhs: AMFValue, rhs: AMFValue) -> Bool {
        switch (lhs, rhs) {
        case (.number(let a), .number(let b)):
            return a == b
        case (.bool(let a), .bool(let b)):
            return a == b
        case (.string(let a), .string(let b)):
            return a == b
        case (.object(let a), .object(let b)), (.ecma(let a), .ecma(let b)):
            guard a.count == b.count else { return false }
            for index in a.indices where a[index].0 != b[index].0 || a[index].1 != b[index].1 {
                return false
            }
            return true
        case (.array(let a), .array(let b)):
            return a == b
        case (.null, .null), (.undefined, .undefined):
            return true
        default:
            return false
        }
    }
}

public enum AMFError: Error, Equatable {
    case truncated
    case unknown(UInt8)
}

public enum AMF {
    public static func encode(_ values: [AMFValue]) -> Data {
        var data = Data()
        for value in values {
            append(value, to: &data)
        }
        return data
    }

    public static func decode(_ data: Data) throws -> [AMFValue] {
        var offset = 0
        var values: [AMFValue] = []
        while offset < data.count {
            let (value, next) = try readValue(data, offset)
            values.append(value)
            offset = next
        }
        return values
    }

    public static func commandName(_ values: [AMFValue]) -> String? {
        guard case .string(let name) = values.first else { return nil }
        return name
    }

    public static func transaction(_ values: [AMFValue]) -> Double? {
        guard values.count > 1, case .number(let id) = values[1] else { return nil }
        return id
    }

    /// First number after the transaction id. createStream puts the stream id there.
    public static func streamID(_ values: [AMFValue]) -> Double? {
        var skippedTransaction = false
        for value in values {
            guard case .number(let number) = value else { continue }
            if !skippedTransaction {
                skippedTransaction = true
                continue
            }
            return number
        }
        return nil
    }

    public static func statusCode(_ values: [AMFValue]) -> String? {
        for value in values {
            if let code = code(in: value) { return code }
        }
        return nil
    }

    private static func code(in value: AMFValue) -> String? {
        let fields: [(String, AMFValue)]
        switch value {
        case .object(let pairs), .ecma(let pairs):
            fields = pairs
        case .array(let items):
            for item in items {
                if let code = code(in: item) { return code }
            }
            return nil
        default:
            return nil
        }
        for (key, field) in fields where key == "code" {
            if case .string(let code) = field { return code }
        }
        for (_, field) in fields {
            if let code = code(in: field) { return code }
        }
        return nil
    }

    private static func append(_ value: AMFValue, to data: inout Data) {
        switch value {
        case .number(let number):
            data.append(0x00)
            Bytes.appendDouble(number, to: &data)
        case .bool(let flag):
            data.append(0x01)
            data.append(flag ? 1 : 0)
        case .string(let string):
            let bytes = Array(string.utf8)
            if bytes.count < 0x1_0000 {
                data.append(0x02)
                data.append(UInt8((bytes.count >> 8) & 0xFF))
                data.append(UInt8(bytes.count & 0xFF))
            } else {
                data.append(0x0C)
                Bytes.append32(UInt32(bytes.count), to: &data)
            }
            data.append(contentsOf: bytes)
        case .object(let fields):
            data.append(0x03)
            appendFields(fields, to: &data)
        case .null:
            data.append(0x05)
        case .undefined:
            data.append(0x06)
        case .ecma(let fields):
            data.append(0x08)
            Bytes.append32(UInt32(fields.count), to: &data)
            appendFields(fields, to: &data)
        case .array(let items):
            data.append(0x0A)
            Bytes.append32(UInt32(items.count), to: &data)
            for item in items {
                append(item, to: &data)
            }
        }
    }

    private static func appendFields(_ fields: [(String, AMFValue)], to data: inout Data) {
        for (key, value) in fields {
            let bytes = Array(key.utf8.prefix(0xFFFF))
            data.append(UInt8((bytes.count >> 8) & 0xFF))
            data.append(UInt8(bytes.count & 0xFF))
            data.append(contentsOf: bytes)
            append(value, to: &data)
        }
        data.append(contentsOf: [0x00, 0x00, 0x09])
    }

    private static func readValue(_ data: Data, _ offset: Int) throws -> (AMFValue, Int) {
        guard offset < data.count else { throw AMFError.truncated }
        let marker = data[data.index(data.startIndex, offsetBy: offset)]
        let start = offset + 1
        switch marker {
        case 0x00:
            guard data.count >= start + 8 else { throw AMFError.truncated }
            return (.number(Bytes.readDouble(data, start)), start + 8)
        case 0x01:
            guard start < data.count else { throw AMFError.truncated }
            let flag = data[data.index(data.startIndex, offsetBy: start)] != 0
            return (.bool(flag), start + 1)
        case 0x02:
            let (text, next) = try readSizedString(data, start, width: 2)
            return (.string(text), next)
        case 0x0C:
            let (text, next) = try readSizedString(data, start, width: 4)
            return (.string(text), next)
        case 0x03:
            let (fields, next) = try readFields(data, start)
            return (.object(fields), next)
        case 0x05:
            return (.null, start)
        case 0x06:
            return (.undefined, start)
        case 0x08:
            guard data.count >= start + 4 else { throw AMFError.truncated }
            let (fields, next) = try readFields(data, start + 4)
            return (.ecma(fields), next)
        case 0x0A:
            guard data.count >= start + 4 else { throw AMFError.truncated }
            let count = Int(Bytes.read32(data, start))
            var cursor = start + 4
            var items: [AMFValue] = []
            items.reserveCapacity(count)
            for _ in 0..<count {
                let (item, next) = try readValue(data, cursor)
                items.append(item)
                cursor = next
            }
            return (.array(items), cursor)
        default:
            throw AMFError.unknown(marker)
        }
    }

    private static func readSizedString(_ data: Data, _ offset: Int, width: Int) throws -> (String, Int) {
        let length: Int
        if width == 2 {
            guard data.count >= offset + 2 else { throw AMFError.truncated }
            let hi = Int(data[data.index(data.startIndex, offsetBy: offset)])
            let lo = Int(data[data.index(data.startIndex, offsetBy: offset + 1)])
            length = (hi << 8) | lo
        } else {
            guard data.count >= offset + 4 else { throw AMFError.truncated }
            length = Int(Bytes.read32(data, offset))
        }
        let begin = offset + width
        guard data.count >= begin + length else { throw AMFError.truncated }
        let slice = data.subdata(in: begin..<(begin + length))
        let text = String(decoding: slice, as: UTF8.self)
        return (text, begin + length)
    }

    private static func readFields(_ data: Data, _ offset: Int) throws -> ([(String, AMFValue)], Int) {
        var cursor = offset
        var fields: [(String, AMFValue)] = []
        while cursor + 3 <= data.count {
            let hi = Int(data[data.index(data.startIndex, offsetBy: cursor)])
            let lo = Int(data[data.index(data.startIndex, offsetBy: cursor + 1)])
            let marker = data[data.index(data.startIndex, offsetBy: cursor + 2)]
            if hi == 0, lo == 0, marker == 0x09 {
                return (fields, cursor + 3)
            }
            let (key, keyEnd) = try readSizedString(data, cursor, width: 2)
            let (value, next) = try readValue(data, keyEnd)
            fields.append((key, value))
            cursor = next
        }
        throw AMFError.truncated
    }
}
