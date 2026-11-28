import Foundation

/// GAIA v3: `FF flags len(2) vendor(2) command(2) payload`, length counts the payload only.
public struct GAIAFrame: Equatable, CustomStringConvertible {
    public static let startByte: UInt8 = 0xFF
    public static let defaultFlags: UInt8 = 0x03
    public static let headerLength = 8
    public static let maxPayload = 1024

    public enum Vendor {
        public static let sennheiser: UInt16 = 0x0495
        public static let qualcomm: UInt16 = 0x001D
    }

    public enum Kind: String {
        case request, response, notification, error
    }

    public var flags: UInt8
    public var vendor: UInt16
    public var command: UInt16
    public var payload: [UInt8]

    public init(
        vendor: UInt16 = Vendor.sennheiser,
        command: UInt16,
        payload: [UInt8] = [],
        flags: UInt8 = GAIAFrame.defaultFlags
    ) {
        self.vendor = vendor
        self.command = command
        self.payload = payload
        self.flags = flags
    }

    public var kind: Kind {
        switch command & 0x0180 {
        case 0x0100: return .response
        case 0x0080: return .notification
        case 0x0180: return .error
        default: return .request
        }
    }

    public var baseCommand: UInt16 { command & ~UInt16(0x0180) }

    public var encoded: [UInt8] {
        let length = UInt16(payload.count)
        return [
            Self.startByte, flags,
            UInt8(length >> 8), UInt8(length & 0xFF),
            UInt8(vendor >> 8), UInt8(vendor & 0xFF),
            UInt8(command >> 8), UInt8(command & 0xFF),
        ] + payload
    }

    public var description: String {
        let body = payload.isEmpty ? "" : "  [\(payload.hexString)]"
        return "\(hex4(vendor)):\(hex4(command)) \(kind.rawValue)\(body)"
    }
}

public struct GAIAParser {
    private var buffer: [UInt8] = []

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) -> [GAIAFrame] {
        buffer += bytes
        var frames: [GAIAFrame] = []

        while true {
            guard let start = buffer.firstIndex(of: GAIAFrame.startByte) else {
                buffer.removeAll()
                break
            }
            if start > 0 { buffer.removeFirst(start) }
            guard buffer.count >= GAIAFrame.headerLength else { break }

            let length = Int(buffer[2]) << 8 | Int(buffer[3])
            if length > GAIAFrame.maxPayload {
                buffer.removeFirst()
                continue
            }
            let total = GAIAFrame.headerLength + length
            guard buffer.count >= total else { break }

            frames.append(GAIAFrame(
                vendor: UInt16(buffer[4]) << 8 | UInt16(buffer[5]),
                command: UInt16(buffer[6]) << 8 | UInt16(buffer[7]),
                payload: Array(buffer[GAIAFrame.headerLength..<total]),
                flags: buffer[1]
            ))
            buffer.removeFirst(total)
        }
        return frames
    }
}

// MARK: - Hex helpers

public func hex4(_ value: UInt16) -> String {
    let s = String(value, radix: 16, uppercase: true)
    return String(repeating: "0", count: max(0, 4 - s.count)) + s
}

extension Array where Element == UInt8 {
    public var hexString: String {
        map { byte in
            let s = String(byte, radix: 16, uppercase: true)
            return s.count == 1 ? "0" + s : s
        }.joined(separator: " ")
    }

    public init?(hex: String) {
        var clean = hex.filter { !$0.isWhitespace && $0 != ":" && $0 != "-" && $0 != "_" }
        if clean.lowercased().hasPrefix("0x") { clean = String(clean.dropFirst(2)) }
        guard clean.count % 2 == 0 else { return nil }

        var out: [UInt8] = []
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        self = out
    }
}

public func parseHex16(_ text: String) -> UInt16? {
    guard let bytes = [UInt8](hex: text), bytes.count == 2 else { return nil }
    return UInt16(bytes[0]) << 8 | UInt16(bytes[1])
}
