import Foundation

/// Transparency uses the level, never the switch: the switch pauses music.
public enum NoiseMode: String, CaseIterable, Identifiable {
    case anc, transparency, off
    public var id: String { rawValue }
}

/// `nil` = not reported yet.
public struct M4State: Equatable {
    public var battery: Int?
    public var onHead: Bool?
    public var ancOn: Bool?
    public var transparencySwitch: Bool?
    public var transparencyLevel: Int?
    public var adaptive: Bool?
    /// 0 off, 1 on, 2 auto.
    public var antiWind: UInt8?

    public init() {}

    public var mode: NoiseMode? {
        guard let anc = ancOn else { return nil }
        if transparencySwitch == true || (transparencyLevel ?? 0) > 0 { return .transparency }
        return anc ? .anc : .off
    }

    @discardableResult
    public mutating func apply(_ frame: GAIAFrame) -> Bool {
        guard frame.vendor == GAIAFrame.Vendor.sennheiser,
              frame.kind == .notification || frame.kind == .response else { return false }
        let before = self
        let p = frame.payload
        switch frame.command {
        case 0x0683, 0x0703:
            if let b = p.last { battery = Int(b) }
        case 0x0482, 0x0502:
            if p.first == 0x03 { onHead = true } else if p.first == 0x02 { onHead = false }
        case 0x1A85, 0x1B05:
            if let b = p.first { ancOn = b != 0 }
        case 0x1885, 0x1905:
            if let b = p.first { transparencySwitch = b != 0 }
        case 0x1A83, 0x1B03:
            if let b = p.first { transparencyLevel = Int(b) }
        case 0x1A81, 0x1B01:
            var i = 0
            while i + 1 < p.count {
                switch p[i] {
                case 1: antiWind = p[i + 1]
                case 3: adaptive = p[i + 1] != 0
                default: break // mode 2 (combined transparency) always reads 0 on M4
                }
                i += 2
            }
        default:
            break
        }
        return self != before
    }
}

public enum M4 {
    private static func frame(_ command: UInt16, _ payload: [UInt8] = []) -> GAIAFrame {
        GAIAFrame(vendor: GAIAFrame.Vendor.sennheiser, command: command, payload: payload)
    }

    public static let notificationFeatures: [UInt8] = [2, 3, 4, 12, 13]
    public static func register(_ feature: UInt8) -> GAIAFrame { frame(SennheiserCommand.registerNotification, [feature]) }

    public static let getBattery = frame(0x0603)
    public static let getCombined = frame(0x1A01)
    public static let getANC = frame(0x1A05)
    public static let getTransparencySwitch = frame(0x1805)
    public static let getTransparencyLevel = frame(0x1A03)

    public static func setANC(_ on: Bool) -> GAIAFrame { frame(0x1A04, [on ? 1 : 0]) }
    /// Only used to turn the switch off.
    public static func setTransparencySwitch(_ on: Bool) -> GAIAFrame { frame(0x1804, [on ? 1 : 0]) }
    public static func setTransparencyLevel(_ level: Int) -> GAIAFrame { frame(0x1A02, [UInt8(clamping: max(0, min(100, level)))]) }
    public static func setAdaptive(_ on: Bool) -> GAIAFrame { frame(0x1A00, [3, on ? 1 : 0]) }
    public static func setAntiWind(_ value: UInt8) -> GAIAFrame { frame(0x1A00, [1, value]) }

    /// Groups to send ~300 ms apart. Adaptive must be off before the level sticks.
    public static func steps(for mode: NoiseMode, transparencyLevel: Int, adaptive: Bool) -> [[GAIAFrame]] {
        switch mode {
        case .anc:
            return [[setANC(true), setTransparencyLevel(0), setAdaptive(adaptive)]]
        case .transparency:
            return [[setAdaptive(false)], [setANC(true), setTransparencyLevel(transparencyLevel)]]
        case .off:
            return [[setANC(false), setTransparencyLevel(0)]]
        }
    }
}
