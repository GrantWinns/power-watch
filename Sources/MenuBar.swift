import SwiftUI

struct MenuBarLabel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack {
            Image(systemName: monitor.menuSymbol)
            if !monitor.menuText.isEmpty { Text(monitor.menuText) }
            if monitor.awake.lidArmed {
                Image(systemName: "backpack.fill")
            } else if monitor.awake.isAwake {
                Image(systemName: "cup.and.saucer.fill")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openMainWindow)) { _ in
            open(openWindow, id: "main")
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
            open(openWindow, id: "settings")
        }
    }
}

@MainActor
func open(_ openWindow: OpenWindowAction, id: String) {
    NSApp.setActivationPolicy(.regular)
    openWindow(id: id)
    NSApp.activate(ignoringOtherApps: true)
}

struct MenuBarPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let r = monitor.current
        let onBattery = r?.external == false
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(watts(onBattery ? abs(min(r?.battery ?? 0, 0)) : (r?.wall ?? 0)))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text(onBattery ? "W out" : "W in").foregroundStyle(.secondary)
                Spacer()
                if let r {
                    Label("\(r.percent)%", systemImage: batterySymbol(r.percent))
                        .font(.title3.weight(.semibold))
                }
            }
            .monospacedDigit()

            if let r {
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.statusText).font(.callout).foregroundStyle(r.statusColor)
                    if let c = r.charger, c.watts > 0 {
                        Text([c.name ?? "\(c.watts) W charger", c.contract].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }

                if monitor.weakCharger {
                    WeakChargerBanner(reading: r, compact: true)
                }

                if r.external, let c = r.charger, c.watts > 0, r.telemetry {
                    FlowBar(mac: r.mac, battery: r.battery, capacity: Double(c.watts), height: 8)
                }

                HStack {
                    Label("\(watts(abs(r.battery))) W \(r.battery >= 0 ? "battery" : "from battery")", systemImage: "circle.fill")
                        .foregroundStyle(batteryColor)
                    Spacer()
                    Label("\(watts(r.mac)) W Mac", systemImage: "circle.fill")
                        .foregroundStyle(macColor)
                }
                .font(.caption)
                .labelStyle(DotLabelStyle())
                .monospacedDigit()
            }

            PowerChart(data: monitor.chartData(.m5, maxPoints: 90), compact: true)
                .frame(height: 70)

            if let s = monitor.session, s.seconds > 60 {
                Text(sessionLine(s))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }

            Divider()
            KeepAwakeSection(compact: true)
            Divider()
            AgentsSection(compact: true)
            Divider()

            VStack(spacing: 2) {
                PanelButton(title: "Open Power Watch", symbol: "macwindow") { open(openWindow, id: "main") }
                PanelButton(title: "Settings…", symbol: "gearshape") { open(openWindow, id: "settings") }
                PanelButton(title: "Quit", symbol: "power") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { monitor.viewAppeared() }
        .onDisappear { monitor.viewDisappeared() }
    }

    private func sessionLine(_ s: Session) -> String {
        let since = s.start.formatted(date: .omitted, time: .shortened)
        if s.external {
            return "Since \(since): \(wattHours(s.energyIn)) Wh in · peak \(watts(s.peak)) W"
        }
        return "Since \(since): \(wattHours(s.energyBattery)) Wh used · average \(watts(s.average)) W"
    }
}

struct PanelButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(hover ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
