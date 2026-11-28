import AppKit
import GAIA
import SwiftUI

@main
struct EarlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var headphones = HeadphonesController()

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(headphones)
        } label: {
            Image(systemName: headphones.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - Panel

struct PanelView: View {
    @EnvironmentObject private var hp: HeadphonesController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Header()
            if hp.isConnected {
                NoiseModule()
                Options()
            } else {
                DisconnectedModule()
                QuitButton()
            }
        }
        .padding(14)
        .frame(width: 320)
        .animation(.easeInOut(duration: 0.18), value: hp.mode)
        .animation(.easeInOut(duration: 0.18), value: hp.isConnected)
    }
}

private struct Header: View {
    @EnvironmentObject private var hp: HeadphonesController

    var body: some View {
        HStack(spacing: 10) {
            BatteryRing(percent: hp.isConnected ? hp.state.battery : nil)
            VStack(alignment: .leading, spacing: 1) {
                Text("MOMENTUM 4").font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { hp.reconnect() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(HoverCircleStyle())
            .help("Reconnect")
            .accessibilityLabel("Reconnect")
        }
    }

    private var subtitle: String {
        guard hp.isConnected else {
            switch hp.status {
            case .connecting: return "Connecting…"
            case .notPaired: return "Not paired"
            default: return "Not connected"
            }
        }
        var parts: [String] = []
        if let b = hp.state.battery { parts.append("\(b)%") }
        switch hp.state.onHead {
        case true?: parts.append("On your head")
        case false?: parts.append("Not being worn")
        case nil: parts.append("Connected")
        }
        return parts.joined(separator: " · ")
    }
}

private struct BatteryRing: View {
    let percent: Int?

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
            if let percent {
                Circle()
                    .trim(from: 0, to: CGFloat(percent) / 100)
                    .stroke(color(percent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: "headphones")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(percent == nil ? Color.secondary : Color.primary)
        }
        .frame(width: 36, height: 36)
        .accessibilityElement()
        .accessibilityLabel(percent.map { "Battery \($0) percent" } ?? "Battery unknown")
    }

    private func color(_ p: Int) -> Color { p <= 15 ? .red : p <= 30 ? .orange : .green }
}

// MARK: Noise control

private struct NoiseModule: View {
    @EnvironmentObject private var hp: HeadphonesController

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ModeButton(mode: .anc, title: "Noise Cancel", symbol: "headphones")
                ModeButton(mode: .transparency, title: "Transparency", symbol: "ear")
                ModeButton(mode: .off, title: "Off", symbol: "speaker.wave.1")
            }
            ModeDetail()
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .padding(.horizontal, 4)
        }
        .padding(.top, 12)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

private struct ModeButton: View {
    @EnvironmentObject private var hp: HeadphonesController
    let mode: NoiseMode
    let title: String
    let symbol: String

    private var selected: Bool { hp.mode == mode }

    var body: some View {
        Button { hp.setMode(mode) } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.85))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(selected ? Color.accentColor : Color.primary.opacity(0.12)))
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ModeDetail: View {
    @EnvironmentObject private var hp: HeadphonesController

    var body: some View {
        switch hp.mode {
        case .anc?:
            HStack {
                Text("Adaptive").font(.system(size: 12))
                Spacer()
                Toggle("Adaptive", isOn: Binding(get: { hp.preferAdaptive }, set: { hp.setAdaptive($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        case .transparency?:
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                Slider(
                    value: Binding(get: { Double(hp.transparencyLevel) },
                                   set: { hp.setTransparencyLevel(Int($0.rounded())) }),
                    in: 5...100
                )
                .controlSize(.small)
                .accessibilityLabel("Ambient sound level")
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        case .off?:
            Text("Plain sound, longest battery life.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        case nil:
            Text("Reading headphone state…")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

// MARK: Options

private struct Options: View {
    @EnvironmentObject private var hp: HeadphonesController
    @AppStorage("optionsExpanded") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text("Options")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "Hide options" : "Show options")

            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    OptionRow(title: "Wind reduction", isOn: Binding(
                        get: { (hp.state.antiWind ?? 0) != 0 }, set: { hp.setAntiWind($0 ? 2 : 0) }))
                    OptionRow(
                        title: "Smart double-tap",
                        detail: "Double-tapping your headphones normally pauses your music when transparency turns on. Earl catches the tap and switches modes for you, so the music keeps playing.",
                        isOn: $hp.catchDoubleTap
                    )
                    QuitButton().padding(.top, 6)
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)
                .transition(.opacity)
            }
        }
    }
}

private struct OptionRow: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
        .padding(.vertical, 5)
    }
}

private struct QuitButton: View {
    var body: some View {
        Button { NSApp.terminate(nil) } label: {
            HStack {
                Text("Quit Earl")
                Spacer()
                Text("⌘Q").foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .keyboardShortcut("q")
    }
}

// MARK: Disconnected

private struct DisconnectedModule: View {
    @EnvironmentObject private var hp: HeadphonesController

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: hp.status == .connecting ? "antenna.radiowaves.left.and.right" : "headphones")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            Text(hp.status.text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if hp.status != .connecting {
                Button("Try again") { hp.reconnect() }.controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

private struct HoverCircleStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.16 : hovering ? 0.1 : 0)))
            .onHover { hovering = $0 }
    }
}
