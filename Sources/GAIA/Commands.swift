import Foundation

/// Vendor 0x0495. See PROTOCOL.md.
public enum SennheiserCommand {
    /// Must be vendor 0x0495; on 0x001D the M4 accepts it but never notifies.
    public static let registerNotification: UInt16 = 0x0007

    public static let batteryGet: UInt16 = 0x0603

    public static let ancSet: UInt16 = 0x1A04
    public static let ancGet: UInt16 = 0x1A05

    /// Turning this on pauses music.
    public static let transparencySet: UInt16 = 0x1804
    public static let transparencyGet: UInt16 = 0x1805

    /// Ignored while adaptive ANC is on.
    public static let transparencyLevelSet: UInt16 = 0x1A02
    public static let transparencyLevelGet: UInt16 = 0x1A03

    /// (mode, state) pairs: 1 anti-wind, 2 transparency, 3 adaptive.
    public static let noiseControlSet: UInt16 = 0x1A00
    public static let noiseControlGet: UInt16 = 0x1A01
}

public enum CoreCommand {
    public static let supportedFeatures: UInt16 = 0x0001
}

public enum FeatureID {
    public static let battery: UInt8 = 3
    public static let userEQ: UInt8 = 8
    public static let transparentHearing: UInt8 = 12
    public static let anc: UInt8 = 13

    public static let all: [UInt8] = [battery, userEQ, transparentHearing, anc]
}
