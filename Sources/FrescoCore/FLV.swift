import CoreMedia
import Foundation

public enum FLVAudio {
    /// AAC-LC, 48 kHz, stereo. The FLV rate bits are informational; the config is this ASC.
    public static let audioSpecificConfig = Data([0x11, 0x88])

    public static func header() -> Data {
        Data([0xAF, 0x00]) + audioSpecificConfig
    }

    public static func packet(_ aac: Data) -> Data {
        var data = Data([0xAF, 0x01])
        data.append(aac)
        return data
    }
}

public enum FLVVideo {
    public static func sequenceHeader(sps: Data, pps: Data) -> Data {
        var data = Data([0x17, 0x00, 0x00, 0x00, 0x00])
        data.append(0x01)
        data.append(sps.count > 1 ? sps[sps.index(sps.startIndex, offsetBy: 1)] : 0x64)
        data.append(sps.count > 2 ? sps[sps.index(sps.startIndex, offsetBy: 2)] : 0x00)
        data.append(sps.count > 3 ? sps[sps.index(sps.startIndex, offsetBy: 3)] : 0x1F)
        data.append(0xFF)
        data.append(0xE1)
        data.append(UInt8((sps.count >> 8) & 0xFF))
        data.append(UInt8(sps.count & 0xFF))
        data.append(sps)
        data.append(0x01)
        data.append(UInt8((pps.count >> 8) & 0xFF))
        data.append(UInt8(pps.count & 0xFF))
        data.append(pps)
        return data
    }

    public static func sequenceHeader(from description: CMFormatDescription) -> Data? {
        var count = 0
        var nalLength: Int32 = 4
        guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            description, parameterSetIndex: 0,
            parameterSetPointerOut: nil, parameterSetSizeOut: nil,
            parameterSetCountOut: &count, nalUnitHeaderLengthOut: &nalLength
        ) == noErr, count >= 2 else { return nil }

        func set(at index: Int) -> Data? {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                description, parameterSetIndex: index,
                parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
            )
            guard status == noErr, let pointer, size > 0 else { return nil }
            return Data(bytes: pointer, count: size)
        }
        guard let sps = set(at: 0), let pps = set(at: 1) else { return nil }
        return sequenceHeader(sps: sps, pps: pps)
    }

    public static func packet(avcc: Data, keyframe: Bool, compositionTime: Int) -> Data {
        var data = Data()
        data.append(keyframe ? 0x17 : 0x27)
        data.append(0x01)
        Bytes.append24signed(compositionTime, to: &data)
        data.append(avcc)
        return data
    }
}

public enum FLVFile {
    public static func header() -> Data {
        Data([0x46, 0x4C, 0x56, 0x01, 0x05, 0x00, 0x00, 0x00, 0x09, 0x00, 0x00, 0x00, 0x00])
    }

    public static func tag(type: UInt8, timestamp: UInt32, payload: Data) -> Data {
        var data = Data()
        data.append(type)
        Bytes.append24(payload.count, to: &data)
        Bytes.append24(Int(timestamp & 0x00FF_FFFF), to: &data)
        data.append(UInt8((timestamp >> 24) & 0xFF))
        data.append(contentsOf: [0, 0, 0])
        data.append(payload)
        Bytes.append32(UInt32(11 + payload.count), to: &data)
        return data
    }

    public static func metadata(width: Int, height: Int, fps: Int, videoBitrate: Int, audioBitrate: Int) -> Data {
        AMF.encode([
            .string("@setDataFrame"),
            .string("onMetaData"),
            .ecma([
                ("duration", .number(0)),
                ("width", .number(Double(width))),
                ("height", .number(Double(height))),
                ("videocodecid", .number(7)),
                ("audiocodecid", .number(10)),
                ("framerate", .number(Double(fps))),
                ("videodatarate", .number(Double(videoBitrate / 1000))),
                ("audiodatarate", .number(Double(audioBitrate / 1000))),
                ("audiosamplerate", .number(48000)),
                ("audiosamplesize", .number(16)),
                ("stereo", .bool(true)),
                ("encoder", .string("Fresco")),
            ]),
        ])
    }
}
