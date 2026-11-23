import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(PowerMonitor.self) private var monitor
    @AppStorage(Prefs.range) private var range: TimeRange = .m15

    var body: some View {
        Group {
            if monitor.hasBattery {
                ScrollView { dashboard }
            } else {
                ContentUnavailableView(
                    "No battery found",
                    systemImage: "battery.0percent",
                    description: Text("Power Watch reads the battery and charger of a MacBook. This Mac does not have a battery.")
                )
            }
        }
        .frame(minWidth: 720, minHeight: 640)
        .toolbar {
            ToolbarItem {
                Button { exportCSV(monitor) } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    .help("Export the history as a CSV file")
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

    private var dashboard: some View {
        let r = monitor.current
        let onBattery = r?.external == false
        return VStack(alignment: .leading, spacing: 16) {
            header(r)

            if let r, r.external, let c = r.charger, c.watts > 0, r.telemetry {
                flow(r, charger: c)
            }

            if let r, monitor.weakCharger {
                WeakChargerBanner(reading: r)
            }

            cards(r, onBattery: onBattery)

            HStack(alignment: .top, spacing: 12) {
                KeepAwakeSection()
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                AgentsSection()
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            }
            .fixedSize(horizontal: false, vertical: true)

            chart

            if let r { battery(r) }
        }
        .padding(22)
    }

    // MARK: Sections

    private func header(_ r: PowerReading?) -> some View {
        let onBattery = r?.external == false
        let value = onBattery ? abs(min(r?.battery ?? 0, 0)) : (r?.wall ?? 0)
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(onBattery ? "Power from the battery" : "Power coming in")
                    .font(.headline).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(watts(value))
                        .font(.system(size: 56, weight: .bold, design: .rounded))
                        .contentTransition(.numericText(value: value))
                        .animation(.snappy, value: value)
                    Text("W").font(.title).foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if let r {
                    Label(r.statusText, systemImage: r.statusSymbol)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(r.statusColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(r.statusColor)
                    if let c = r.charger, c.watts > 0 {
                        Text(c.name ?? "\(c.watts) W charger")
                            .font(.callout).foregroundStyle(.secondary)
                        if let contract = c.contract {
                            Text(contract)
                                .font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                                .help("The voltage and current that the Mac and the charger agreed on")
                        }
                    }
                }
            }
        }
    }

    private func flow(_ r: PowerReading, charger c: ChargerInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowBar(mac: r.mac, battery: r.battery, capacity: Double(c.watts))
            HStack {
                Text("\(watts(r.wall, digits: 0)) W of \(c.watts) W")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                let pct = Int((r.wall / Double(c.watts) * 100).rounded())
                Text("Charger load \(pct)%")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .help("Orange: power that the Mac uses. Green: power that goes into the battery. Gray: unused charger power.")
    }

    private func cards(_ r: PowerReading?, onBattery: Bool) -> some View {
        let s = monitor.session
        let since = s.map { "Since \($0.start.formatted(date: .omitted, time: .shortened))" }
        return HStack(spacing: 12) {
            StatCard(title: (r?.battery ?? 0) >= 0 ? "Into battery" : "From battery",
                     value: watts(abs(r?.battery ?? 0)), unit: "W", color: batteryColor, symbol: "battery.100percent.bolt",
                     footnote: percentChange(r, s))
            StatCard(title: "Running the Mac", value: watts(r?.mac ?? 0), unit: "W", color: macColor, symbol: "laptopcomputer",
                     footnote: s.map { "Average \(watts($0.macAverage)) W" })
            if onBattery {
                StatCard(title: "Energy used", value: wattHours(s?.energyBattery ?? 0), unit: "Wh", color: .teal,
                         symbol: "clock.arrow.circlepath", footnote: since)
            } else {
                StatCard(title: "Energy in", value: wattHours(s?.energyIn ?? 0), unit: "Wh", color: .teal,
                         symbol: "clock.arrow.circlepath", footnote: since)
            }
            StatCard(title: onBattery ? "Peak out" : "Peak in", value: watts(s?.peak ?? 0), unit: "W", color: .pink,
                     symbol: "arrow.up.to.line", footnote: since)
        }
    }

    private func percentChange(_ r: PowerReading?, _ s: Session?) -> String? {
        guard let r, let s else { return nil }
        let d = r.percent - s.startPercent
        return d == 0 ? "Charge \(r.percent)%" : "Charge \(d > 0 ? "+" : "")\(d)% (now \(r.percent)%)"
    }

    private var chart: some View {
        let data = monitor.chartData(range)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Over time").font(.headline)
                if let peak = data.maxIn, peak > 0 {
                    Text("max \(watts(peak)) W · \(wattHours(data.energyIn)) Wh in")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(TimeRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }
            PowerChart(data: data)
                .frame(minHeight: 220)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func battery(_ r: PowerReading) -> some View {
        let info = monitor.info
        return HStack(spacing: 18) {
            BatteryBar(percent: r.percent, color: r.statusColor)
            Spacer()
            if let h = info.health {
                Meta(label: "Health", value: "\(Int((h * 100).rounded()))%",
                     help: "Maximum capacity now, as a percentage of the capacity when new")
            }
            if let m = info.maxCapacity, let d = info.designCapacity {
                Meta(label: "Capacity", value: "\(m.formatted()) / \(d.formatted()) mAh")
            }
            if let c = info.cycles {
                Meta(label: "Cycles", value: info.designCycles.map { "\(c.formatted()) / \($0.formatted())" } ?? "\(c)",
                     help: info.designCycles.map { "The battery is rated for \($0.formatted()) charge cycles" })
            }
            if let t = info.temperatureC { Meta(label: "Temp", value: String(format: "%.0f °C", t)) }
        }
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
