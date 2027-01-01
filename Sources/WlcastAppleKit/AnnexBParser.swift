import Foundation

/// Parsed H.264 NAL units from a single Annex-B Access Unit.
public struct ParsedAccessUnit: Equatable, Sendable {
    public let sps: Data?
    public let pps: Data?
    /// Length-prefixed (4-byte big-endian AVCC) VCL NALUs ready for VideoToolbox.
    public let avccPayload: Data
    public let isKeyframe: Bool

    public init(sps: Data?, pps: Data?, avccPayload: Data, isKeyframe: Bool) {
        self.sps = sps
        self.pps = pps
        self.avccPayload = avccPayload
        self.isKeyframe = isKeyframe
    }
}

/// Zero-dependency H.264 Annex-B parser that splits 3-byte (`00 00 01`) and
/// 4-byte (`00 00 00 01`) start-code NAL units, extracts SPS/PPS, and converts
/// VCL NAL units into 4-byte big-endian AVCC format for `CMSampleBuffer`.
public enum AnnexBParser {
    public static func splitNALUs(_ annexB: Data) -> [Data] {
        let bytes = [UInt8](annexB)
        let count = bytes.count
        guard count >= 4 else { return [] }

        var ranges: [(start: Int, end: Int)] = []
        var i = 0
        var currentStart: Int?

        while i < count {
            let startCodeLen: Int
            if i + 3 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
                startCodeLen = 4
            } else if i + 2 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
                startCodeLen = 3
            } else {
                startCodeLen = 0
            }

            if startCodeLen > 0 {
                if let prevStart = currentStart, i > prevStart {
                    ranges.append((prevStart, i))
                }
                i += startCodeLen
                currentStart = i
            } else {
                i += 1
            }
        }

        if let prevStart = currentStart, count > prevStart {
            ranges.append((prevStart, count))
        }

        return ranges.compactMap { range in
            guard range.end > range.start else { return nil }
            return Data(bytes[range.start..<range.end])
        }
    }

    public static func parseAccessUnit(_ annexB: Data) -> ParsedAccessUnit {
        let nalus = splitNALUs(annexB)
        var sps: Data?
        var pps: Data?
        var avcc = Data()
        var isKeyframe = false

        for nalu in nalus {
            guard let firstByte = nalu.first else { continue }
            let nalType = firstByte & 0x1F
            switch nalType {
            case 7:
                sps = nalu
            case 8:
                pps = nalu
            case 6, 9:
                // Skip SEI (6) and AUD (9) — layout_epoch was already extracted by wlcast-core.
                continue
            default:
                if nalType == 5 {
                    isKeyframe = true
                }
                var length = UInt32(nalu.count).bigEndian
                withUnsafeBytes(of: &length) { avcc.append(contentsOf: $0) }
                avcc.append(nalu)
            }
        }

        return ParsedAccessUnit(
            sps: sps,
            pps: pps,
            avccPayload: avcc,
            isKeyframe: isKeyframe
        )
    }
}
