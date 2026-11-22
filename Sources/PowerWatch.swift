import SwiftUI
import Charts
import IOKit
import ServiceManagement
import Observation

// MARK: - Reading the battery
//
// Efficiency notes:
// - Reads only the ~10 registry keys it needs (not the whole battery dictionary).
// - Health / cycles / temperature change slowly, so they are read once a minute.
// - Samples every 1 s while a window or the menu bar panel is open, every 5 s otherwise.
// - Timers carry tolerance so macOS can coalesce wakeups.

struct PowerReading: Equatable {
    var wall: Double          // W coming in from the charger
    var battery: Double       // W into (+) or out of (-) the battery
    var mac: Double           // W the Mac itself is using
    var chargerWatts: Int
    var external: Bool
    var charging: Bool
    var percent: Int
    var minutesToFull: Int?
    var minutesToEmpty: Int?
}

struct BatteryInfo: Equatable {
    var health: Double?       // 0...1 of design capacity
    var cycles: Int?
    var temperatureC: Double?
}

final class PowerReader {
    private var service: io_service_t = 0

    init() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    }

    deinit { if service != 0 { IOObjectRelease(service) } }

    var available: Bool { service != 0 }

    private func prop(_ key: String) -> Any? {
        guard service != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private func number(_ key: String) -> NSNumber? { prop(key) as? NSNumber }

    func read() -> PowerReading? {
        guard service != 0 else { return nil }
        let telemetry = prop("PowerTelemetryData") as? [String: Any] ?? [:]
        let adapter = prop("AdapterDetails") as? [String: Any] ?? [:]

        let volts = (number("Voltage")?.doubleValue ?? 0) / 1000
        let amps = Double(number("Amperage")?.int64Value ?? 0) / 1000
        let battery = volts * amps
        let external = (prop("ExternalConnected") as? Bool) ?? false
        let wall = external ? ((telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue ?? 0) / 1000 : 0
        var mac = ((telemetry["SystemLoad"] as? NSNumber)?.doubleValue ?? 0) / 1000
        if mac == 0 { mac = max(wall - battery, 0) }

        func minutes(_ key: String) -> Int? {
            guard let v = number(key)?.intValue, v > 0, v < 65535 else { return nil }
            return v
        }
        return PowerReading(
            wall: wall,
            battery: battery,
            mac: mac,
            chargerWatts: (adapter["Watts"] as? NSNumber)?.intValue ?? 0,
            external: external,
            charging: (prop("IsCharging") as? Bool) ?? false,
            percent: number("CurrentCapacity")?.intValue ?? 0,
            minutesToFull: minutes("AvgTimeToFull"),
            minutesToEmpty: minutes("AvgTimeToEmpty")
        )
    }

    func readInfo() -> BatteryInfo {
        let data = prop("BatteryData") as? [String: Any] ?? [:]
        func num(_ key: String) -> NSNumber? { number(key) ?? (data[key] as? NSNumber) }
        var health: Double?
        if let raw = num("AppleRawMaxCapacity")?.doubleValue, let design = num("DesignCapacity")?.doubleValue, design > 0 {
            health = raw / design
        }
        return BatteryInfo(
            health: health,
            cycles: num("CycleCount")?.intValue,
            temperatureC: num("Temperature").map { $0.doubleValue / 100 }
        )
    }
}

// MARK: - Model

struct PowerSample: Identifiable {
    var id: Date { date }
    let date: Date
    let wall: Double
    let battery: Double
    let mac: Double
}

enum TimeRange: String, CaseIterable, Identifiable {
    case m1 = "1m", m5 = "5m", m15 = "15m", h1 = "1h", h6 = "6h"
    var id: String { rawValue }
    var seconds: TimeInterval {
        switch self {
        case .m1: 60
        case .m5: 300
        case .m15: 900
        case .h1: 3600
        case .h6: 21600
        }
    }
}

@Observable
@MainActor
final class PowerMonitor {
    private(set) var current: PowerReading?
    private(set) var info = BatteryInfo()
    private(set) var peak: Double = 0
    /// Bumped once per sample; views that chart history read it to refresh.
    private(set) var revision = 0
    // Menu bar label state, only written when it actually changes.
    private(set) var menuText = ""
    private(set) var menuSymbol = "bolt.fill"

    @ObservationIgnored private var samples: [PowerSample] = []
    @ObservationIgnored private let reader = PowerReader()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var interval: TimeInterval = 0
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var visibleViews = 0

    static let foregroundInterval: TimeInterval = 1
    static let backgroundInterval: TimeInterval = 5

    /// False on Macs without a battery (iMac, Mac mini, Mac Studio, Mac Pro).
    var hasBattery: Bool { reader.available }

    init() {
        info = reader.readInfo()
        tick()
        schedule()
    }

    func viewAppeared() { visibleViews += 1; schedule(); tick() }
    func viewDisappeared() { visibleViews = max(0, visibleViews - 1); schedule() }

    private func schedule() {
        let wanted = visibleViews > 0 ? Self.foregroundInterval : Self.backgroundInterval
        guard wanted != interval else { return }
        interval = wanted
        timer?.invalidate()
        let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = wanted * 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let r = reader.read() else { return }
        ticks += 1
        if ticks % 60 == 0 {
            let i = reader.readInfo()
            if i != info { info = i }
        }
        if r != current { current = r }
        if r.wall > peak { peak = r.wall }

        let text = r.external ? "\(Int(r.wall.rounded())) W" : "\(r.percent)%"
        let symbol = r.external ? (r.charging ? "bolt.fill" : "powerplug.fill") : "battery.50percent"
        if text != menuText { menuText = text }
        if symbol != menuSymbol { menuSymbol = symbol }

        samples.append(PowerSample(date: .now, wall: r.wall, battery: r.battery, mac: r.mac))
        // Trim history older than 6 h, in batches rather than every tick.
        if samples.count % 120 == 0 {
            let cutoff = Date.now.addingTimeInterval(-TimeRange.h6.seconds)
            if let idx = samples.firstIndex(where: { $0.date >= cutoff }), idx > 0 {
                samples.removeFirst(idx)
            }
        }
        if visibleViews > 0 { revision &+= 1 }
    }

    /// Samples in range, averaged into at most `maxPoints` buckets.
    func series(_ range: TimeRange, maxPoints: Int = 120) -> [PowerSample] {
        _ = revision  // register dependency for Observation
        let start = Date.now.addingTimeInterval(-range.seconds)
        let lo = samples.firstIndex(where: { $0.date >= start }) ?? samples.count
        let inRange = samples[lo...]
        guard inRange.count > maxPoints else { return Array(inRange) }
        let size = Int((Double(inRange.count) / Double(maxPoints)).rounded(.up))
        return stride(from: inRange.startIndex, to: inRange.endIndex, by: size).map { i in
            let chunk = inRange[i..<min(i + size, inRange.endIndex)]
            let n = Double(chunk.count)
            return PowerSample(
                date: chunk.last!.date,
                wall: chunk.reduce(0) { $0 + $1.wall } / n,
                battery: chunk.reduce(0) { $0 + $1.battery } / n,
                mac: chunk.reduce(0) { $0 + $1.mac } / n
            )
        }
    }
}

// MARK: - Shared bits

extension PowerReading {
    var statusText: String {
        if !external {
            if let m = minutesToEmpty { return "On battery · \(Self.duration(m)) left" }
            return "On battery"
        }
        if charging {
            if let m = minutesToFull { return "Charging · full in \(Self.duration(m))" }
            return "Charging"
        }
        return percent >= 99 ? "Fully charged" : "Plugged in · not charging"
    }

    var statusColor: Color {
        !external ? .orange : (charging ? .green : .blue)
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

func watts(_ w: Double, digits: Int = 1) -> String {
    String(format: "%.\(digits)f", w)
}

let batteryColor = Color.green
let macColor = Color.orange

extension Notification.Name {
    static let openMainWindow = Notification.Name("PowerWatch.openMainWindow")
}

struct PowerChart: View {
    let points: [PowerSample]
    var compact = false
    @State private var hoverDate: Date?

    private var hovered: PowerSample? {
        guard let hoverDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(hoverDate)) < abs($1.date.timeIntervalSince(hoverDate)) }
    }

    var body: some View {
        Chart {
            ForEach(points) { p in
                AreaMark(x: .value("Time", p.date), y: .value("Watts", max(p.battery, 0)))
                    .foregroundStyle(by: .value("Use", "Into battery"))
                AreaMark(x: .value("Time", p.date), y: .value("Watts", p.mac))
                    .foregroundStyle(by: .value("Use", "Running the Mac"))
            }
            if let h = hovered, !compact {
                RuleMark(x: .value("Time", h.date))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.date, format: .dateTime.hour().minute().second())
                                .font(.caption2).foregroundStyle(.secondary)
                            Text("\(watts(h.wall)) W in").font(.caption.bold())
                            Text("\(watts(max(h.battery, 0))) W battery").font(.caption2).foregroundStyle(batteryColor)
                            Text("\(watts(h.mac)) W Mac").font(.caption2).foregroundStyle(macColor)
                        }
                        .monospacedDigit()
                        .padding(6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .chartForegroundStyleScale([
            "Into battery": batteryColor.gradient,
            "Running the Mac": macColor.gradient,
        ])
        .chartLegend(compact ? .hidden : .visible)
        .chartLegend(position: .bottom, alignment: .leading)
        .chartYAxis {
            AxisMarks(position: .leading) { v in
                AxisGridLine()
                AxisValueLabel { if let w = v.as(Double.self) { Text("\(Int(w)) W") } }
            }
        }
        .chartXAxis(compact ? .hidden : .automatic)
        .chartYAxis(compact ? .hidden : .automatic)
        .chartXSelection(value: $hoverDate)
        .transaction { $0.animation = nil }
    }
}

// MARK: - Main window

struct StatCard: View {
    let title: String
    let value: String
    let unit: String
    let color: Color
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(color)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 26, weight: .semibold, design: .rounded))
                Text(unit).font(.callout).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct MainView: View {
    @Environment(PowerMonitor.self) private var monitor
    @AppStorage("range") private var range: TimeRange = .m5

    var body: some View {
        Group {
            if monitor.hasBattery {
                dashboard
            } else {
                ContentUnavailableView(
                    "No battery found",
                    systemImage: "battery.0percent",
                    description: Text("Power Watch reads a MacBook's battery and charger. This Mac doesn't report one.")
                )
            }
        }
        .frame(minWidth: 620, minHeight: 560)
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            monitor.viewAppeared()
        }
        .onDisappear {
            monitor.viewDisappeared()
            // No window open: hide the Dock icon, keep the menu bar item.
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private var dashboard: some View {
        let r = monitor.current
        let info = monitor.info
        return VStack(alignment: .leading, spacing: 18) {
            // Hero
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(r?.external == false ? "Running on battery" : "Power coming in")
                        .font(.headline).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(watts(r?.external == false ? abs(min(r?.battery ?? 0, 0)) : (r?.wall ?? 0)))
                            .font(.system(size: 56, weight: .bold, design: .rounded))
                        Text("W").font(.title).foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    if let r {
                        Label(r.statusText, systemImage: r.charging ? "bolt.fill" : (r.external ? "powerplug.fill" : "battery.50percent"))
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(r.statusColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(r.statusColor)
                        if r.external && r.chargerWatts > 0 {
                            Text("\(r.chargerWatts) W charger")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // Stats
            HStack(spacing: 12) {
                StatCard(title: (r?.battery ?? 0) >= 0 ? "Into battery" : "From battery",
                         value: watts(abs(r?.battery ?? 0)), unit: "W", color: batteryColor, symbol: "battery.100percent.bolt")
                StatCard(title: "Running the Mac", value: watts(r?.mac ?? 0), unit: "W", color: macColor, symbol: "laptopcomputer")
                StatCard(title: "Peak in", value: watts(monitor.peak), unit: "W", color: .purple, symbol: "arrow.up.to.line")
            }

            // Chart
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Over time").font(.headline)
                    Spacer()
                    Picker("Range", selection: $range) {
                        ForEach(TimeRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                PowerChart(points: monitor.series(range))
                    .frame(minHeight: 200)
            }
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))

            // Battery
            if let r {
                HStack(spacing: 16) {
                    BatteryBar(percent: r.percent, color: r.statusColor)
                    Spacer()
                    if let h = info.health { Meta(label: "Health", value: "\(Int((h * 100).rounded()))%") }
                    if let c = info.cycles { Meta(label: "Cycles", value: "\(c)") }
                    if let t = info.temperatureC, t > 0 { Meta(label: "Temp", value: String(format: "%.0f°C", t)) }
                }
            }
        }
        .padding(22)
    }
}

struct BatteryBar: View {
    let percent: Int
    let color: Color
    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color.gradient)
                    .frame(width: 160 * CGFloat(percent) / 100)
            }
            .frame(width: 160, height: 10)
            Text("\(percent)%").font(.callout.weight(.semibold)).monospacedDigit()
                .fixedSize()
        }
    }
}

struct Meta: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit()
        }
    }
}

// MARK: - Menu bar

struct MenuBarLabel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack {
            Image(systemName: monitor.menuSymbol)
            if !monitor.menuText.isEmpty { Text(monitor.menuText) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openMainWindow)) { _ in
            openMain(openWindow)
        }
    }
}

@MainActor
func openMain(_ openWindow: OpenWindowAction) {
    NSApp.setActivationPolicy(.regular)
    openWindow(id: "main")
    NSApp.activate(ignoringOtherApps: true)
}

struct MenuBarPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        let r = monitor.current
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(watts(r?.wall ?? 0))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("W in").foregroundStyle(.secondary)
                Spacer()
                if let r { Text("\(r.percent)%").font(.title3.weight(.semibold)) }
            }
            .monospacedDigit()

            if let r {
                Text(r.statusText).font(.callout).foregroundStyle(r.statusColor)
                HStack {
                    Label("\(watts(max(r.battery, 0))) W battery", systemImage: "circle.fill")
                        .foregroundStyle(batteryColor)
                    Spacer()
                    Label("\(watts(r.mac)) W Mac", systemImage: "circle.fill")
                        .foregroundStyle(macColor)
                }
                .font(.caption)
                .labelStyle(DotLabelStyle())
                .monospacedDigit()
            }

            PowerChart(points: monitor.series(.m5, maxPoints: 60), compact: true)
                .frame(height: 70)

            Divider()

            Button {
                openMain(openWindow)
            } label: {
                Label("Open Power Watch", systemImage: "macwindow")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)

            Toggle("Open at login", isOn: $launchAtLogin)
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("q")
        }
        .padding(16)
        .frame(width: 300)
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            monitor.viewAppeared()
        }
        .onDisappear { monitor.viewDisappeared() }
    }
}

struct DotLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 7))
            configuration.title.foregroundStyle(.primary)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// True when the app was started automatically at login (open quietly in the menu bar).
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginItemLaunch = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let justBooted = ProcessInfo.processInfo.systemUptime < 180
        launchedAtLogin = loginItemLaunch || justBooted
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if launchedAtLogin {
            // Menu bar only: no Dock icon, close any restored window.
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                for w in NSApp.windows where w.isVisible && w.canBecomeMain { w.close() }
            }
        } else {
            // Opened by the user: always show the window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NotificationCenter.default.post(name: .openMainWindow, object: nil)
            }
        }

        // First run: turn on "Open at login" once. The menu bar switch can turn it off.
        let key = "loginItemConfigured"
        if !UserDefaults.standard.bool(forKey: key) {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again (Spotlight, Finder, Dock) brings the window back.
        if !flag { NotificationCenter.default.post(name: .openMainWindow, object: nil) }
        return true
    }
}

@main
struct PowerWatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var monitor = PowerMonitor()

    var body: some Scene {
        Window("Power Watch", id: "main") {
            MainView().environment(monitor)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 680, height: 620)

        MenuBarExtra {
            MenuBarPanel().environment(monitor)
        } label: {
            MenuBarLabel().environment(monitor)
        }
        .menuBarExtraStyle(.window)
    }
}
