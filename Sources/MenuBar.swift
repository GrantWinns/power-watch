import SwiftUI

struct MenuBarLabel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // The menu bar shows only one image and one text from a label, so draw everything as one image.
        Image(nsImage: menuBarImage(symbol: monitor.menuSymbol, text: monitor.menuText, badges: badges))
            .accessibilityLabel([monitor.menuText, badgeName].compactMap { $0 }.joined(separator: ", "))
        .onReceive(NotificationCenter.default.publisher(for: .openMainWindow)) { _ in
            open(openWindow, id: "main")
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
            open(openWindow, id: "settings")
        }
    }
}

extension MenuBarLabel {
    private var badges: [String] {
        if monitor.awake.hotspotWarning { return ["backpack.fill", "wifi.exclamationmark"] }
        if monitor.awake.lidArmed { return ["backpack.fill"] }
        if monitor.awake.isAwake { return ["cup.and.saucer.fill"] }
        return []
    }
    private var badgeName: String? {
        if monitor.awake.hotspotWarning { return "Backpack mode on, not on a phone hotspot" }
        if monitor.awake.lidArmed { return "Backpack mode on" }
        if monitor.awake.isAwake { return "Keep awake on" }
        return nil
    }
}

/// Renders the menu bar item (status icon, value, keep-awake badge) as one template image.
@MainActor
func menuBarImage(symbol: String, text: String, badges: [String]) -> NSImage {
    let content = HStack(spacing: 4) {
        Image(systemName: symbol)
        if !text.isEmpty { Text(text).monospacedDigit() }
        ForEach(badges, id: \.self) { badge in
            Image(systemName: badge)
                .padding(.leading, text.isEmpty ? 0 : 1)
        }
    }
    .font(.system(size: 13, weight: .medium))
    .foregroundStyle(.black)
    .frame(height: 18)
    .fixedSize()

    let renderer = ImageRenderer(content: content)
    renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
    let image = renderer.nsImage ?? NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
    image.isTemplate = true   // macOS colors it for light/dark menu bars
    return image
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
                    Label {
                        Text(r.statusText).foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: r.statusSymbol).foregroundStyle(r.statusColor)
                    }
                    .font(.callout.weight(.medium))
                    if let c = r.charger, c.watts > 0 {
                        Text([c.name ?? "\(c.watts) W charger", c.contract].compactMap { $0 }.joined(separator: " · "))
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                }

                if monitor.weakCharger {
                    WeakChargerBanner(reading: r, compact: true)
                }

                if r.external, let c = r.charger, c.watts > 0, r.telemetry {
                    FlowBar(mac: r.mac, battery: r.battery, capacity: Double(c.watts), height: 8)
                }

                HStack {
                    DotText(color: batteryColor, text: "\(watts(abs(r.battery))) W \(r.battery >= 0 ? "into battery" : "from battery")")
                    Spacer()
                    DotText(color: macColor, text: "\(watts(r.mac)) W Mac")
                }
                .font(.callout)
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
        .frame(width: 320)
        // Solid background: the default see-through material makes text hard to read on some wallpapers.
        .background(Color(nsColor: .windowBackgroundColor))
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

/// Colored dot with primary-color text (color is only on the dot, for contrast).
struct DotText: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).foregroundStyle(.primary)
        }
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
