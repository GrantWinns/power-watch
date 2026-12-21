import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.range) private var range: TimeRange = .m15

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    UpdateBanner()
                    if monitor.hasBattery {
                        dashboard(size: geometry.size)
                    } else {
                        ContentUnavailableView(
                            "No battery found",
                            systemImage: "battery.0percent",
                            description: Text("Power Watch needs a MacBook to read battery and charger data.")
                        )
                        .frame(minHeight: 320)
                    }
                }
                .padding(16)
            }
        }
        .frame(minWidth: 420, minHeight: 480)
        .toolbar {
            ToolbarItemGroup {
                Button { QuickPanelController.shared.toggle() } label: {
                    Label("Quick Controls", systemImage: "menubar.rectangle")
                }
                .help("Quick Controls (⇧⌘P)")
                Button { exportCSV(monitor) } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    .help("Export the last 24 hours as a CSV file")
                Button { open(openWindow, id: "settings") } label: { Label("Settings", systemImage: "gearshape") }
                    .help("Power Watch settings")
            }
        }
        .background { rangeShortcuts }
        .onAppear {
            Dock.windowOpened()
            monitor.viewAppeared()
        }
        .onDisappear {
            monitor.viewDisappeared()
            Dock.windowClosed()
        }
    }

    /// ⌘1 … ⌘6 select the chart range.
    private var rangeShortcuts: some View {
        ForEach(Array(TimeRange.allCases.enumerated()), id: \.offset) { i, r in
            Button("") { range = r }
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                .hidden()
        }
    }

    @ViewBuilder
    private func dashboard(size: CGSize) -> some View {
        let narrow = size.width < 720
        if let reading = monitor.current {
            PowerSummary(reading: reading, session: monitor.session, narrow: narrow)
            if monitor.weakCharger { WeakChargerBanner(reading: reading) }
        } else {
            ProgressView("Reading power…").frame(maxWidth: .infinity, minHeight: 100)
        }

        let layout = narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            KeepAwakeSection()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .powerPanel()
            AgentsSection()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .powerPanel()
        }
        .fixedSize(horizontal: false, vertical: true)

        history(height: min(narrow ? 220 : 360, max(160, size.height * 0.29)), narrow: narrow)
        batteryDetails(monitor.info, compact: size.width < 500)
    }

    private func history(height: CGFloat, narrow: Bool) -> some View {
        let data = monitor.chartData(range)
        let layout = narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                HStack(spacing: 10) {
                    Text("Power history").font(.headline)
                    if let peak = data.maxIn, peak > 0 {
                        Text("\(wattHours(data.energyIn)) Wh in · \(watts(peak)) W peak")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                Picker("Time range", selection: $range) {
                    ForEach(TimeRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: narrow ? nil : 280)
                .help("Select the time range with ⌘1 through ⌘6")
            }
            PowerChart(data: data)
                .frame(height: height)
        }
        .powerPanel()
    }

    @ViewBuilder
    private func batteryDetails(_ info: BatteryInfo, compact: Bool) -> some View {
        let hasCapacity = info.maxCapacity != nil && info.designCapacity != nil
        if hasCapacity || info.health != nil || info.cycles != nil || info.temperatureC != nil {
            HStack(spacing: compact ? 10 : 14) {
                if compact {
                    Image(systemName: "battery.100percent").accessibilityLabel("Battery")
                } else {
                    Label("Battery", systemImage: "battery.100percent").font(.headline)
                }
                Spacer(minLength: 0)
                if let h = info.health {
                    Meta(label: "Health", value: "\(Int((h * 100).rounded()))%",
                         help: "Maximum capacity as a percentage of original capacity")
                }
                if let m = info.maxCapacity, let d = info.designCapacity {
                    Meta(label: "Capacity", value: "\(m.formatted()) / \(d.formatted()) mAh")
                }
                if let c = info.cycles {
                    Meta(label: "Cycles", value: info.designCycles.map { "\(c.formatted()) / \($0.formatted())" } ?? "\(c)",
                         help: info.designCycles.map { "Rated for \($0.formatted()) charge cycles" })
                }
                if let t = info.temperatureC {
                    Meta(label: "Temp", value: String(format: "%.0f °C", t))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Live power and session totals

private struct PowerSummary: View {
    let reading: PowerReading
    let session: Session?
    let narrow: Bool
    private var reportsPower: Bool { !reading.external || reading.telemetry }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                livePower
                Spacer(minLength: 0)
                if !narrow {
                    breakdown.frame(maxWidth: 210)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 12) {
                    ChargeGauge(percent: reading.percent, color: reading.statusColor, size: narrow ? 52 : 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reading.statusHeading).font(.headline)
                        if let detail = reading.statusDetail {
                            Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if narrow { breakdown }
            if let charger = reading.charger, charger.watts > 0 { adapter(charger) }
            if let session {
                Divider()
                sessionStats(session)
            }
        }
        .powerPanel(16)
    }

    private var livePower: some View {
        let amount = reading.external ? reading.wall : max(-reading.battery, 0)
        return VStack(alignment: .leading, spacing: 2) {
            Label(reading.external ? "Charger input" : "Battery draw", systemImage: reading.statusSymbol)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(reportsPower ? watts(amount) : "—")
                    .font(.system(size: narrow ? 36 : 42, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("W").font(.title2.weight(.medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .help(reportsPower ? "Current power in watts" : "This Mac doesn’t report charger input.")
    }

    private var breakdown: some View {
        VStack(spacing: 8) {
            if reportsPower { row("Mac usage", value: reading.mac, color: macColor) }
            if reading.external {
                row(reading.battery >= 0 ? "To battery" : "From battery", value: abs(reading.battery), color: batteryColor)
            }
            if reportsPower, let session, session.seconds > 0 {
                row("Mac average", value: session.macAverage, color: nil)
                    .foregroundStyle(.secondary)
                    .help("Average Mac power since \(session.start.formatted(date: .omitted, time: .shortened))")
            }
        }
    }

    private func row(_ label: String, value: Double, color: Color?) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color ?? .clear).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(label)
            Spacer(minLength: 10)
            Text("\(watts(value)) W").monospacedDigit().fontWeight(.medium)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func adapter(_ charger: ChargerInfo) -> some View {
        let name = charger.name ?? "Power adapter"
        let description = [name, charger.contract].compactMap { $0 }.joined(separator: " · ")
        return VStack(spacing: 6) {
            if reading.telemetry {
                FlowBar(mac: reading.mac, battery: reading.battery, capacity: Double(charger.watts), height: 6)
                    .help("Orange shows Mac usage, green shows battery charging and gray shows unused capacity.")
            }
            HStack {
                Text(description).lineLimit(1).truncationMode(.middle).help(description)
                Spacer(minLength: 4)
                if reading.telemetry {
                    let load = Int((reading.wall / Double(charger.watts) * 100).rounded())
                    Text("\(load)% of \(charger.watts) W").fixedSize()
                } else {
                    Text("\(charger.watts) W").fixedSize()
                }
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func sessionStats(_ session: Session) -> some View {
        let start = session.start.formatted(date: .omitted, time: .shortened)
        let change = reading.percent - session.startPercent
        let energy = session.external ? session.energyIn : session.energyBattery
        let layout = narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Label("Since \(start)", systemImage: "clock")
                .foregroundStyle(.secondary)
                .help(session.start.formatted())
            HStack {
                if !narrow { Spacer() }
                if reportsPower {
                    stat(session.external ? "Energy in" : "Used", "\(wattHours(energy)) Wh")
                    Spacer()
                    stat("Peak", "\(watts(session.peak)) W")
                    Spacer()
                }
                stat("Charge", "\(change > 0 ? "+" : "")\(change)%")
                    .help("Battery charge went from \(session.startPercent)% to \(reading.percent)%")
            }
        }
        .font(.callout)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Export

@MainActor
func exportCSV(_ monitor: PowerMonitor) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    let stamp = Date.now.formatted(.iso8601.year().month().day())
    panel.nameFieldStringValue = "Power Watch \(stamp).csv"
    panel.message = "Export the power history (up to 24 hours)"
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
        try monitor.csv().write(to: url, atomically: true, encoding: .utf8)
    } catch {
        NSAlert(error: error).runModal()
    }
}

// MARK: - Dock icon

/// Shows the Dock icon while a window is open; menu bar only otherwise.
@MainActor
enum Dock {
    private static var open = 0
    static func windowOpened() {
        open += 1
        NSApp.setActivationPolicy(.regular)
    }
    static func windowClosed() {
        open = max(0, open - 1)
        if open == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}
