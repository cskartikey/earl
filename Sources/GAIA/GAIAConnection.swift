import Foundation
import IOBluetooth

public enum GAIAError: Error, CustomStringConvertible {
    case deviceNotFound(String)
    case noGAIAService([GAIAConnection.Service])
    case io(String, IOReturn)
    case notOpen

    public var description: String {
        switch self {
        case .deviceNotFound(let name):
            return "No paired Bluetooth device whose name contains \"\(name)\"."
        case .noGAIAService(let services):
            let list = services.map { "  ch \($0.channel)  \($0.name ?? "(unnamed)")" }.joined(separator: "\n")
            return "No GAIA service found. RFCOMM services on the device:\n\(list.isEmpty ? "  (none)" : list)\nRetry with --channel N."
        case .io(let what, let code):
            return "\(what) failed: IOReturn 0x\(String(UInt32(bitPattern: code), radix: 16))"
        case .notOpen:
            return "Channel is not open."
        }
    }
}

/// Use from the main thread: IOBluetooth calls back on the opening thread's run loop.
public final class GAIAConnection: NSObject, IOBluetoothRFCOMMChannelDelegate {
    public struct Service: CustomStringConvertible {
        public let name: String?
        public let channel: BluetoothRFCOMMChannelID
        /// Matched by name or by the M4's GAIA class UUID (newer firmware leaves the name out).
        public let isGAIA: Bool
        public var description: String { "ch \(channel)  \(name ?? "(unnamed)")" }
    }

    public let device: IOBluetoothDevice
    private var channel: IOBluetoothRFCOMMChannel?
    private var parser = GAIAParser()
    private var openCompletion: ((IOReturn) -> Void)?

    public var onFrame: ((GAIAFrame) -> Void)?
    public var onRawBytes: (([UInt8]) -> Void)?
    public var onClose: (() -> Void)?

    public init(device: IOBluetoothDevice) {
        self.device = device
    }

    public var isOpen: Bool { channel?.isOpen() ?? false }

    // MARK: Discovery

    public static func pairedDevices() -> [IOBluetoothDevice] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
    }

    public static func findDevice(nameContaining needle: String) -> IOBluetoothDevice? {
        pairedDevices().first { ($0.name ?? "").localizedCaseInsensitiveContains(needle) }
    }

    /// SDP service class of the M4's GAIA record (channel 2).
    public static let gaiaServiceUUID = IOBluetoothSDPUUID(
        bytes: [0xA2, 0x12, 0x9F, 0xF3, 0x08, 0x1B, 0x4C, 0x45, 0x8A, 0xFE, 0x46, 0x9D, 0x9C, 0x48, 0x42, 0xEC] as [UInt8],
        length: 16)

    public static func rfcommServices(of device: IOBluetoothDevice) -> [Service] {
        let records = (device.services as? [IOBluetoothSDPServiceRecord]) ?? []
        return records.compactMap { record in
            var id: BluetoothRFCOMMChannelID = 0
            guard record.getRFCOMMChannelID(&id) == kIOReturnSuccess else { return nil }
            let name = record.getServiceName()
            let isGAIA = (name ?? "").localizedCaseInsensitiveContains("gaia")
                || record.matchesUUIDArray([gaiaServiceUUID])
            return Service(name: name, channel: id, isGAIA: isGAIA)
        }
    }

    /// Blocks up to `timeout`.
    @discardableResult
    public static func refreshServices(of device: IOBluetoothDevice, timeout: TimeInterval = 8) -> Bool {
        let waiter = SDPWaiter()
        guard device.performSDPQuery(waiter) == kIOReturnSuccess else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while !waiter.done && Date() < deadline { pump(seconds: 0.1) }
        return waiter.done && waiter.status == kIOReturnSuccess
    }

    public static func gaiaChannel(of device: IOBluetoothDevice) throws -> BluetoothRFCOMMChannelID {
        func lookup() -> BluetoothRFCOMMChannelID? {
            rfcommServices(of: device).first { $0.isGAIA }?.channel
        }
        if let ch = lookup() { return ch }
        refreshServices(of: device)
        if let ch = lookup() { return ch }
        throw GAIAError.noGAIAService(rfcommServices(of: device))
    }

    // MARK: Session

    public func open(channel id: BluetoothRFCOMMChannelID) throws {
        var opened: IOBluetoothRFCOMMChannel? = nil
        let result = device.openRFCOMMChannelSync(&opened, withChannelID: id, delegate: self)
        guard result == kIOReturnSuccess, let opened else {
            throw GAIAError.io("Opening RFCOMM channel \(id)", result)
        }
        channel = opened
    }

    public func openAsync(channel id: BluetoothRFCOMMChannelID, completion: @escaping (IOReturn) -> Void) {
        var opened: IOBluetoothRFCOMMChannel? = nil
        openCompletion = completion
        let result = device.openRFCOMMChannelAsync(&opened, withChannelID: id, delegate: self)
        guard result == kIOReturnSuccess else {
            openCompletion = nil
            completion(result)
            return
        }
        channel = opened
    }

    public func close() {
        channel?.close()
        channel = nil
    }

    public func send(_ frame: GAIAFrame) throws {
        guard let channel else { throw GAIAError.notOpen }
        var bytes = frame.encoded
        let result = channel.writeSync(&bytes, length: UInt16(bytes.count))
        guard result == kIOReturnSuccess else { throw GAIAError.io("Write", result) }
    }

    @discardableResult
    public func request(_ frame: GAIAFrame, timeout: TimeInterval = 2) throws -> GAIAFrame? {
        var reply: GAIAFrame?
        let previous = onFrame
        onFrame = { incoming in
            previous?(incoming)
            if incoming.vendor == frame.vendor,
               incoming.baseCommand == frame.command,
               incoming.kind == .response || incoming.kind == .error {
                reply = incoming
            }
        }
        defer { onFrame = previous }

        try send(frame)
        let deadline = Date().addingTimeInterval(timeout)
        while reply == nil && Date() < deadline { Self.pump(seconds: 0.05) }
        return reply
    }

    /// For CLIs without a running run loop.
    public static func pump(seconds: TimeInterval) {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(seconds))
    }

    // MARK: IOBluetoothRFCOMMChannelDelegate

    public func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data dataPointer: UnsafeMutableRawPointer!,
        length dataLength: Int
    ) {
        let bytes = Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        onRawBytes?(bytes)
        for frame in parser.feed(bytes) { onFrame?(frame) }
    }

    public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        if error != kIOReturnSuccess { channel = nil }
        let completion = openCompletion
        openCompletion = nil
        completion?(error)
    }

    public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        channel = nil
        onClose?()
    }
}

private final class SDPWaiter: NSObject {
    var done = false
    var status: IOReturn = kIOReturnSuccess

    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        self.status = status
        done = true
    }
}
