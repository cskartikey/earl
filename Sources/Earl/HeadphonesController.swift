import AppKit
import Combine
import GAIA
import IOBluetooth

/// Main thread only.
final class HeadphonesController: NSObject, ObservableObject {
    enum Status: Equatable {
        case notPaired, waiting, connecting, connected
        case failed(String)

        var text: String {
            switch self {
            case .notPaired: return "MOMENTUM 4 isn't paired with this Mac"
            case .waiting: return "Waiting for headphones…"
            case .connecting: return "Connecting…"
            case .connected: return "Connected"
            case .failed(let why): return why
            }
        }
    }

    @Published private(set) var state = M4State()
    @Published private(set) var status: Status = .waiting
    /// Debounced so mode changes don't flicker.
    @Published private(set) var mode: NoiseMode?

    @Published var catchDoubleTap: Bool {
        didSet { UserDefaults.standard.set(catchDoubleTap, forKey: "catchDoubleTap") }
    }
    @Published private(set) var transparencyLevel: Int {
        didSet { UserDefaults.standard.set(transparencyLevel, forKey: "transparencyLevel") }
    }
    /// Restored when returning to noise cancelling; transparency forces adaptive off.
    @Published private(set) var preferAdaptive: Bool {
        didSet { UserDefaults.standard.set(preferAdaptive, forKey: "preferAdaptive") }
    }

    private let deviceName = "MOMENTUM 4"
    private var connection: GAIAConnection?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotification: IOBluetoothUserNotification?
    private var retryTimer: Timer?
    private var modeWork: DispatchWorkItem?
    private var holdModeUntil = Date.distantPast
    private var levelWork: DispatchWorkItem?

    override init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["catchDoubleTap": true, "transparencyLevel": 100, "preferAdaptive": true])
        catchDoubleTap = defaults.bool(forKey: "catchDoubleTap")
        transparencyLevel = defaults.integer(forKey: "transparencyLevel")
        preferAdaptive = defaults.bool(forKey: "preferAdaptive")
        super.init()

        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self, selector: #selector(bluetoothDeviceConnected(_:device:)))
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.connectIfNeeded() }
        RunLoop.main.add(timer, forMode: .common) // keep retrying while the menu is open
        retryTimer = timer
        connectIfNeeded()
    }

    var isConnected: Bool { status == .connected }

    // MARK: Connection

    @objc private func bluetoothDeviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard (device.name ?? "").localizedCaseInsensitiveContains(deviceName) else { return }
        disconnectNotification?.unregister()
        disconnectNotification = device.register(
            forDisconnectNotification: self, selector: #selector(bluetoothDeviceDisconnected(_:device:)))
        // GAIA isn't ready the instant the headset connects.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.connectIfNeeded() }
    }

    /// The RFCOMM close callback doesn't always arrive when the headset powers off.
    @objc private func bluetoothDeviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        note.unregister()
        disconnectNotification = nil
        connection?.close()
        channelClosed()
    }

    @objc private func didWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.reconnect() }
    }

    func reconnect() {
        connection?.close()
        connection = nil
        connectIfNeeded()
    }

    func connectIfNeeded() {
        if let c = connection, !c.isOpen, status != .connecting {
            // Stale: the channel died without telling us.
            c.close()
            connection = nil
        }
        guard connection == nil else { return }
        guard let device = GAIAConnection.findDevice(nameContaining: deviceName) else {
            status = .notPaired
            return
        }
        guard device.isConnected() else {
            status = .waiting
            return
        }
        let channelID: BluetoothRFCOMMChannelID
        do {
            channelID = try GAIAConnection.gaiaChannel(of: device)
        } catch {
            status = .failed("Headphones have no GAIA service")
            return
        }

        let c = GAIAConnection(device: device)
        c.onFrame = { [weak self] in self?.handle($0) }
        c.onClose = { [weak self] in self?.channelClosed() }
        connection = c
        status = .connecting
        c.openAsync(channel: channelID) { [weak self, weak c] result in
            guard let self, let c, self.connection === c else { return }
            if result == kIOReturnSuccess {
                self.didOpen()
            } else {
                self.connection = nil
                self.status = .failed("Couldn't connect. Is Probe Lab or momentum-probe running?")
            }
        }
    }

    private func didOpen() {
        status = .connected
        for feature in M4.notificationFeatures { send(M4.register(feature)) }
        send(M4.getBattery)
        send(M4.getCombined)
    }

    private func channelClosed() {
        connection = nil
        state = M4State()
        mode = nil
        status = .waiting
    }

    private func send(_ frame: GAIAFrame) {
        do { try connection?.send(frame) } catch { NSLog("Earl: send failed: \(error)") }
    }

    // MARK: Incoming

    private func handle(_ frame: GAIAFrame) {
        let modeBefore = mode
        let switchTurnedOn = frame.command == 0x1885 && frame.payload.first == 1
        state.apply(frame)

        if switchTurnedOn && catchDoubleTap {
            // Double-tap: undo the switch before it pauses music, toggle via the level instead.
            let target: NoiseMode = modeBefore == .transparency ? .anc : .transparency
            NSLog("Earl: caught double-tap, switching to \(target)")
            setMode(target)
            return
        }
        settleMode()
    }

    private func settleMode() {
        if Date() > holdModeUntil, state.mode == .anc, let adaptive = state.adaptive, adaptive != preferAdaptive {
            preferAdaptive = adaptive
        }
        modeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let m = self.state.mode { self.mode = m }
        }
        modeWork = work
        let delay = max(0.25, holdModeUntil.timeIntervalSinceNow)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Commands

    func setMode(_ target: NoiseMode) {
        guard isConnected else { return }
        mode = target
        var steps = M4.steps(for: target, transparencyLevel: transparencyLevel, adaptive: preferAdaptive)
        if state.transparencySwitch == true {
            // Switching off resets the level ~250 ms later.
            steps.insert([M4.setTransparencySwitch(false)], at: 0)
            state.transparencySwitch = false // the M4 doesn't send `1885 00` after this SET
        }
        holdModeUntil = Date().addingTimeInterval(0.4 * Double(steps.count) + 1.0)
        for (i, group) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 * Double(i)) { [weak self] in
                group.forEach { self?.send($0) }
            }
        }
        settleMode()
    }

    func setTransparencyLevel(_ level: Int) {
        transparencyLevel = max(5, min(100, level))
        guard isConnected, mode == .transparency else { return }
        holdModeUntil = Date().addingTimeInterval(0.6)
        levelWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.send(M4.setTransparencyLevel(self.transparencyLevel))
        }
        levelWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func setAdaptive(_ on: Bool) {
        preferAdaptive = on
        guard isConnected, mode == .anc else { return }
        state.adaptive = on
        send(M4.setAdaptive(on))
    }

    func setAntiWind(_ value: UInt8) {
        guard isConnected else { return }
        state.antiWind = value
        send(M4.setAntiWind(value))
    }

    // MARK: Menu bar icon

    var menuBarSymbol: String {
        guard isConnected else { return "headphones.circle" }
        switch mode {
        case .transparency: return "ear"
        case .off: return "headphones.circle"
        default: return "headphones"
        }
    }
}
