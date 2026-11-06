// Reads and edits CGEvents in their serialized form, for Dock swipe events.
//
// Layout (found by decoding real events on macOS 27): a 4-byte header, then entries of
// [count: UInt16][tag: UInt16][values], big-endian. The top 4 bits of the tag give the value type
// (0: Int64, 1: raw bytes, 4: Int32, 12: Float32) and the low 12 bits the field number.
// Dock swipes carry a raw IOHID record in field 109 (tag 0x106D) that macOS 27 checks against the
// event fields. Its numbers are little-endian and its positions have the opposite sign of the fields.
import CoreGraphics
import Foundation

struct SerializedEvent {
    private(set) var bytes: [UInt8]
    private var offsets: [Int: Int] = [:]

    static let fTimestamp = 58, fMachTime = 169, fIOHID = 109
    static let fProgress = 124, fPosX = 125, fPosY = 126
    // Offsets inside the IOHID record: queue header (28 bytes), then the fluid touch gesture event.
    static let hidTimestamp = 0, hidPosX = 44, hidPosY = 48, hidProgress = 64

    init?(_ e: CGEvent) {
        guard let d = e.data as Data?, d.count > 4 else { return nil }
        bytes = [UInt8](d)
        var i = 4
        while i + 4 <= bytes.count {
            let count = Int(bytes[i]) << 8 | Int(bytes[i + 1])
            let tag = Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            let size: Int
            switch tag >> 12 {
            case 0: size = 8
            case 1: size = 1
            case 4, 12: size = 4
            default: return nil
            }
            offsets[tag & 0x0FFF] = i + 4
            i += 4 + count * size
        }
        guard i == bytes.count else { return nil }
    }

    var hasIOHID: Bool { offsets[Self.fIOHID] != nil }

    func float(_ field: Int) -> Double? {
        guard let o = offsets[field] else { return nil }
        return Double(Float(bitPattern: UInt32(bigEndianBytes: bytes[o..<o + 4])))
    }

    mutating func setFloat(_ field: Int, _ v: Double) {
        guard let o = offsets[field] else { return }
        bytes.replaceSubrange(o..<o + 4, with: Float(v).bitPattern.bigEndianBytes)
    }

    mutating func setInt64(_ field: Int, _ v: UInt64) {
        guard let o = offsets[field] else { return }
        bytes.replaceSubrange(o..<o + 8, with: v.bigEndianBytes)
    }

    func hidInt32(_ at: Int) -> Double? {
        guard let o = offsets[Self.fIOHID] else { return nil }
        return Double(Int32(bitPattern: UInt32(littleEndianBytes: bytes[o + at..<o + at + 4])))
    }

    mutating func setHIDInt32(_ at: Int, _ v: Double) {
        guard let o = offsets[Self.fIOHID] else { return }
        bytes.replaceSubrange(o + at..<o + at + 4, with: UInt32(bitPattern: Int32(clamping: Int64(v.rounded()))).littleEndianBytes)
    }

    mutating func setHIDUInt64(_ at: Int, _ v: UInt64) {
        guard let o = offsets[Self.fIOHID] else { return }
        bytes.replaceSubrange(o + at..<o + at + 8, with: v.littleEndianBytes)
    }

    func event() -> CGEvent? { CGEvent(withDataAllocator: nil, data: Data(bytes) as CFData) }
}

private extension FixedWidthInteger {
    init<C: Collection>(bigEndianBytes b: C) where C.Element == UInt8 { self = b.reduce(0) { $0 << 8 | Self($1) } }
    init<C: Collection>(littleEndianBytes b: C) where C.Element == UInt8 { self = b.reversed().reduce(0) { $0 << 8 | Self($1) } }
    var bigEndianBytes: [UInt8] { (0..<bitWidth / 8).reversed().map { UInt8(truncatingIfNeeded: self >> ($0 * 8)) } }
    var littleEndianBytes: [UInt8] { (0..<bitWidth / 8).map { UInt8(truncatingIfNeeded: self >> ($0 * 8)) } }
}
