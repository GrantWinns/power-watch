import SwiftUI

/// Keep the two everyday actions in fixed positions even as readings and alerts change.
struct MenuBarPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                if let reading = monitor.current {
                    glance(reading)
                    Divider()
                    controls
                    BackpackStatusRow()
                    SleepWarnings()
                    if monitor.weakCharger { WeakChargerBanner(reading: reading, compact: true) }
                } else {
                    Label(monitor.hasBattery ? "Reading battery…" : "No battery detected", systemImage: "battery.0percent")
                        .foregroundStyle(.secondary)
                }
                UpdateBanner(compact: true)
            }
            .padding(16)
            Divider()
            footer
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { monitor.viewAppeared() }
        .onDisappear { monitor.viewDisappeared() }
    }

    private func glance(_ r: PowerReading) -> some View {
        let measured = !r.external || r.telemetry
        let history = monitor.chartData(.m5, maxPoints: 80)
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(r.external ? "Charger input" : "Battery draw")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(measured ? watts(r.sourceWatts) : "—")
                            .font(.system(size: 35, weight: .semibold, design: .rounded))
                        Text("W").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .help(measured ? "Live power" : "Charger input is unavailable on this Mac")
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(r.statusHeading).font(.headline)
                    if let detail = r.statusDetail {
                        Text(detail).font(.callout).foregroundStyle(.secondary)
                    }
                }
                ChargeGauge(percent: r.percent, color: r.statusColor, size: 50)
            }
            PowerChart(data: history, compact: true)
                .frame(height: 46)
            HStack(spacing: 10) {
                if measured { key("Mac \(watts(r.mac)) W", macColor) }
                if r.external, r.battery != 0 {
                    key("\(r.battery > 0 ? "Charge" : "Draw") \(watts(abs(r.battery))) W", batteryColor)
                }
                if history.points.contains(where: { $0.ai > 0.05 }) {
                    key("AI \(agentWatts(monitor.agentWatts)) W", aiColor)
                        .help("Estimated local power used by AI agents")
                }
                Spacer(minLength: 0)
                Text("5 min").foregroundStyle(.secondary)
            }
            .font(.caption).lineLimit(1).minimumScaleFactor(0.85)
        }
        .monospacedDigit()
    }

    private func key(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
        }
    }

    private var controls: some View {
        let a = monitor.awake
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Keep awake").font(.headline)
                Spacer(minLength: 4)
                Text(sessionStatus).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            HStack(spacing: 9) {
                QuickToggle(title: "Persistent", detail: "Until turned off", icon: "infinity",
                            isOn: a.mode == .always) {
                    a.setMode(a.mode.togglingPersistent(backpack: a.lidArmed))
                }
                .help(a.mode == .always && a.lidArmed
                      ? "Switch to Agents and keep Backpack on" : "Keep this Mac awake without a timer")
                QuickToggle(title: "Backpack", detail: backpackDetail, icon: "backpack.fill",
                            isOn: a.lidArmed, busy: a.lidBusy) {
                    a.setLidMode(!a.lidArmed)
                }
                .help("Keep running with the lid closed. If no mode is selected, Backpack starts in Agents mode.")
            }
            HStack(spacing: 5) {
                modeButton(.off, "Off")
                modeButton(.agents, "Agents")
                modeButton(.h1, "1h")
                modeButton(.h3, "3h")
                modeButton(.h8, "8h")
            }
            if a.lidArmed {
                HStack {
                    Label(a.network.kind, systemImage: a.network.symbol)
                    Spacer()
                    Text("Stop at \(a.minBattery)% battery")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(a.lidBusy)
    }

    private var sessionStatus: String {
        let a = monitor.awake
        if a.lidBusy { return a.statusText }
        if let until = a.until {
            return "Awake until \(until.formatted(date: .omitted, time: .shortened))"
        }
        if a.mode == .agents && a.holding {
            return monitor.agentsWorking ? "Agents active" : "Agents idle · \(monitor.agentIdleMinutes) min limit"
        }
        if a.lidArmed { return a.lidClosed ? "Awake with lid closed" : "Lid sleep disabled" }
        return a.statusText
    }

    private var backpackDetail: String {
        let a = monitor.awake
        if a.lidBusy { return "Updating…" }
        if !a.helperInstalled { return a.helperPresent ? "Approve new build" : "Set up once" }
        if a.mode == .off { return "Start with Agents" }
        return "Run with lid closed"
    }

    private func modeButton(_ mode: AwakeMode, _ label: String) -> some View {
        let a = monitor.awake
        let selected = a.mode == mode
        return Button {
            a.setMode(mode)
        } label: {
            Text(label)
                .font(.callout.weight(selected ? .semibold : .medium))
                .frame(maxWidth: .infinity, minHeight: 26)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(mode == .off ? "End all Keep awake and Backpack sessions" : mode.title)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { WindowRouter.shared.show("main") } label: {
                Label("Dashboard", systemImage: "macwindow")
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
            }
            Spacer()
            Button { WindowRouter.shared.show("settings") } label: {
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .help("Power Watch settings")
            .keyboardShortcut(",")
            Button { NSApp.terminate(nil) } label: {
                Label("Quit Power Watch", systemImage: "power").labelStyle(.iconOnly)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .help("Quit Power Watch")
            .keyboardShortcut("q")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// The complete surface is one target. The checkmark also conveys state without color.
private struct QuickToggle: View {
    let title: String
    let detail: String
    let icon: String
    let isOn: Bool
    var busy = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: icon).font(.system(size: 19, weight: .medium))
                    Spacer()
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .opacity(isOn ? 1 : 0.5)
                    }
                }
                .frame(height: 22)
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                Text(title).font(.headline).padding(.top, 2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isOn ? Color.accentColor : Color.primary).opacity(isOn ? 0.14 : 0.055), in: shape)
            .overlay(shape.strokeBorder(isOn ? Color.accentColor.opacity(0.55) : Color.primary.opacity(hovered ? 0.25 : 0.08)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint(detail)
    }
}
