import Foundation
import IOBluetooth
import GAIA

setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
momentum-probe: talk GAIA to Sennheiser headphones over Bluetooth

USAGE
  momentum-probe devices                     List paired Bluetooth devices
  momentum-probe services                    List the headphones' RFCOMM services (looking for GAIA)
  momentum-probe battery                     Read battery %
  momentum-probe features                    Ask the core which GAIA features exist
  momentum-probe send CMD [PAYLOAD]          Send one frame and print everything that comes back
  momentum-probe listen                      Subscribe to notifications and print them as they arrive
  momentum-probe session                     Like listen, but also reads commands from stdin:
                                               send VVVV CCCC [PAYLOAD]   e.g. send 0495 1804 01
                                             (used by Tools/probe-ui; the server enforces an allowlist)

OPTIONS
  --device NAME     Part of the device name to match (default: MOMENTUM)
  --channel N       RFCOMM channel to use instead of looking up the GAIA service
  --vendor HEX      Vendor ID for `send` (default 0495 = Sennheiser; 001D = Qualcomm core)
  --wait SECS       How long `send` listens afterwards (default 3)
  --seconds SECS    How long `listen` runs (default 60)
  --features LIST   Feature IDs `listen` registers, decimal, comma-separated (default 3,8,12,13)

EXAMPLES
  momentum-probe send 0603                   battery GET
  momentum-probe send 1A04 01                ACCENTUM-style ANC on (may or may not work on M4)
  momentum-probe send 1A01                   try reading the M4 combined noise-control property
  momentum-probe send 0001 --vendor 001D     core: supported features
"""

// MARK: - Argument parsing

var positional: [String] = []
var options: [String: String] = [:]
do {
    var args = CommandLine.arguments.dropFirst().makeIterator()
    while let arg = args.next() {
        if arg == "-h" || arg == "--help" { print(usage); exit(0) }
        if arg.hasPrefix("--") {
            options[String(arg.dropFirst(2))] = args.next() ?? ""
        } else {
            positional.append(arg)
        }
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

func double(_ key: String, default value: Double) -> Double {
    guard let raw = options[key] else { return value }
    guard let parsed = Double(raw) else { fail("--\(key) needs a number") }
    return parsed
}

let deviceName = options["device"] ?? "MOMENTUM"

func timestamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss.SSS"
    return f.string(from: Date())
}

// MARK: - Connecting

func findDevice() -> IOBluetoothDevice {
    if let device = GAIAConnection.findDevice(nameContaining: deviceName) { return device }
    let names = GAIAConnection.pairedDevices().map { "  \($0.name ?? "?")  \($0.addressString ?? "")" }
    fail("""
    \(GAIAError.deviceNotFound(deviceName))
    Paired devices:
    \(names.isEmpty ? "  (none, or Bluetooth permission was denied)" : names.joined(separator: "\n"))
    """)
}

func connect() -> GAIAConnection {
    let device = findDevice()
    let channelID: BluetoothRFCOMMChannelID
    if let raw = options["channel"] {
        guard let n = UInt8(raw) else { fail("--channel needs a number") }
        channelID = n
    } else {
        do { channelID = try GAIAConnection.gaiaChannel(of: device) } catch { fail("\(error)") }
    }

    let connection = GAIAConnection(device: device)
    connection.onRawBytes = { print("\(timestamp()) << raw  \($0.hexString)") }
    connection.onFrame = { print("\(timestamp()) << \($0)") }
    connection.onClose = { print("\(timestamp()) channel closed by device") }

    do { try connection.open(channel: channelID) } catch { fail("\(error)") }
    print("Connected to \(device.name ?? "?") on RFCOMM channel \(channelID)")
    return connection
}

func send(_ connection: GAIAConnection, _ frame: GAIAFrame) {
    print("\(timestamp()) >> \(frame)")
    print("\(timestamp()) >> raw  \(frame.encoded.hexString)")
    do { try connection.send(frame) } catch { fail("\(error)") }
}

// MARK: - Commands

switch positional.first {
case "devices":
    let devices = GAIAConnection.pairedDevices()
    if devices.isEmpty { print("No paired devices (or Bluetooth permission was denied).") }
    for d in devices {
        print("\(d.name ?? "?")  \(d.addressString ?? "")  \(d.isConnected() ? "connected" : "not connected")")
    }

case "services":
    let device = findDevice()
    print("Querying SDP on \(device.name ?? "?")...")
    if !GAIAConnection.refreshServices(of: device) { print("(SDP refresh failed or timed out; showing cached records)") }
    let services = GAIAConnection.rfcommServices(of: device)
    if services.isEmpty { print("No RFCOMM services found.") }
    services.forEach { print("  \($0)") }

case "battery":
    let c = connect()
    let request = GAIAFrame(command: SennheiserCommand.batteryGet)
    print("\(timestamp()) >> \(request)")
    do {
        if let reply = try c.request(request), reply.kind == .response, let percent = reply.payload.first {
            print("Battery: \(percent)%")
        } else {
            print("No usable battery response.")
        }
    } catch { fail("\(error)") }
    c.close()

case "features":
    let c = connect()
    send(c, GAIAFrame(vendor: GAIAFrame.Vendor.qualcomm, command: CoreCommand.supportedFeatures))
    GAIAConnection.pump(seconds: double("wait", default: 3))
    c.close()

case "send":
    guard positional.count >= 2, let command = parseHex16(positional[1]) else {
        fail("usage: momentum-probe send CMD [PAYLOAD]   e.g. send 1A04 01")
    }
    let payload: [UInt8]
    if positional.count >= 3 {
        guard let p = [UInt8](hex: positional[2...].joined()) else { fail("payload must be hex bytes") }
        payload = p
    } else {
        payload = []
    }
    var vendor = GAIAFrame.Vendor.sennheiser
    if let v = options["vendor"] {
        guard let parsed = parseHex16(v) else { fail("--vendor must be 4 hex digits, e.g. 001D") }
        vendor = parsed
    }

    let c = connect()
    send(c, GAIAFrame(vendor: vendor, command: command, payload: payload))
    GAIAConnection.pump(seconds: double("wait", default: 3))
    c.close()

case "listen", "session":
    let c = connect()
    if positional.first == "session" {
        // Stdin arrives off the main thread.
        var pending = ""
        FileHandle.standardInput.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                pending += text
                while let nl = pending.firstIndex(of: "\n") {
                    let line = String(pending[..<nl]).trimmingCharacters(in: .whitespaces)
                    pending = String(pending[pending.index(after: nl)...])
                    let parts = line.split(separator: " ").map(String.init)
                    guard parts.first == "send", parts.count >= 3,
                          let vendor = parseHex16(parts[1]), let command = parseHex16(parts[2]),
                          let payload = [UInt8](hex: parts.dropFirst(3).joined())
                    else {
                        if !line.isEmpty { print("\(timestamp()) !! bad stdin command: \(line)") }
                        continue
                    }
                    send(c, GAIAFrame(vendor: vendor, command: command, payload: payload))
                }
            }
        }
    }
    var features = FeatureID.all
    if let raw = options["features"] {
        let parsed = raw.split(separator: ",").compactMap { UInt8($0.trimmingCharacters(in: .whitespaces)) }
        guard !parsed.isEmpty else { fail("--features needs a list like 2,3,4,8,12,13") }
        features = parsed
    }
    for feature in features {
        send(c, GAIAFrame(
            command: SennheiserCommand.registerNotification,
            payload: [feature]
        ))
        GAIAConnection.pump(seconds: 0.3)
    }
    let seconds = double("seconds", default: 60)
    print("""

    Listening for \(Int(seconds))s. Now change things on the headphones:
      - press the noise-control button / gesture a few times
      - take them off and put them back on
    Every notification shows up below. Note the time of each action.

    """)
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { GAIAConnection.pump(seconds: 0.1) }
    c.close()

default:
    print(usage)
    exit(positional.isEmpty ? 0 : 1)
}
