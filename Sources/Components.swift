import SwiftUI
import Charts

// MARK: - Shared formatting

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
        if fullyCharged || percent >= 99 { return "Fully charged" }
        return "Plugged in · not charging"
    }

    var statusSymbol: String {
        charging ? "bolt.fill" : (external ? "powerplug.fill" : batterySymbol(percent))
    }

    var statusColor: Color {
        !external ? .orange : (charging ? .green : .blue)
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

extension ChargerInfo {
    /// "20 V · 4.8 A"
    var contract: String? {
        guard let volts, let amps else { return nil }
        return String(format: "%.0f V · %.1f A", volts, amps)
    }
}

func watts(_ w: Double, digits: Int = 1) -> String {
    String(format: "%.\(digits)f", w)
}

func wattHours(_ wh: Double) -> String {
    wh < 10 ? watts(wh, digits: 2) : watts(wh, digits: 1)
}

let batteryColor = Color.green
let macColor = Color.orange
let warningColor = Color.red

extension Notification.Name {
    static let openMainWindow = Notification.Name("PowerWatch.openMainWindow")
    static let openSettings = Notification.Name("PowerWatch.openSettings")
}

// MARK: - Chart

struct PowerChart: View {
    let data: ChartData
    var compact = false
    @State private var hoverDate: Date?

    private var hovered: PowerSample? {
        guard let hoverDate else { return nil }
        let nearest = data.points.min { abs($0.date.timeIntervalSince(hoverDate)) < abs($1.date.timeIntervalSince(hoverDate)) }
        guard let nearest, !nearest.gap else { return nil }
        return nearest
    }

    private var hasAI: Bool { data.points.contains { $0.ai > 0.05 } }

    private var yMax: Double {
        let top = data.points.map { max($0.battery, 0) + $0.mac }.max() ?? 0
        return max(10, (top * 1.15 / 10).rounded(.up) * 10)
    }

    var body: some View {
        Chart {
            ForEach(data.points) { p in
                AreaMark(x: .value("Time", p.date), y: .value("Watts", max(p.battery, 0)))
                    .foregroundStyle(by: .value("Use", "Into battery"))
                AreaMark(x: .value("Time", p.date), y: .value("Watts", p.mac))
                    .foregroundStyle(by: .value("Use", "Running the Mac"))
                if hasAI {
                    LineMark(x: .value("Time", p.date), y: .value("Watts", p.ai), series: .value("Series", "AI"))
                        .foregroundStyle(by: .value("Use", "AI agents"))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
            if let avg = data.averageIn, avg > 0, !compact {
                RuleMark(y: .value("Average", avg))
                    .foregroundStyle(.secondary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .trailing, spacing: 2) {
                        Text("avg \(watts(avg)) W").font(.caption2).foregroundStyle(.secondary)
                    }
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
                            if h.ai > 0.05 {
                                Text("\(watts(h.ai)) W AI agents").font(.caption2).foregroundStyle(aiColor)
                            }
                        }
                        .monospacedDigit()
                        .padding(6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .chartForegroundStyleScale(domain: hasAI ? ["Into battery", "Running the Mac", "AI agents"] : ["Into battery", "Running the Mac"],
                                   range: hasAI ? [AnyShapeStyle(batteryColor.gradient), AnyShapeStyle(macColor.gradient), AnyShapeStyle(aiColor)]
                                                : [AnyShapeStyle(batteryColor.gradient), AnyShapeStyle(macColor.gradient)])
        .chartXScale(domain: data.start...data.end)
        .chartYScale(domain: 0...yMax)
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
        .overlay {
            if data.points.isEmpty {
                Text("No data for this period yet")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Power flow bar

/// Shows how the charger's power divides between the Mac and the battery, against the charger rating.
struct FlowBar: View {
    let mac: Double
    let battery: Double
    let capacity: Double
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { g in
            let total = max(capacity, mac + max(battery, 0), 1)
            let wm = g.size.width * mac / total
            let wb = g.size.width * max(battery, 0) / total
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                HStack(spacing: 0) {
                    Rectangle().fill(macColor.gradient).frame(width: wm)
                    Rectangle().fill(batteryColor.gradient).frame(width: wb)
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
        .animation(.smooth(duration: 0.6), value: mac)
        .animation(.smooth(duration: 0.6), value: battery)
    }
}

// MARK: - Cards and small views

struct StatCard: View {
    let title: String
    let value: String
    let unit: String
    let color: Color
    let symbol: String
    var footnote: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(color)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 26, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                Text(unit).font(.callout).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            if let footnote {
                Text(footnote).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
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
                    .frame(width: 160 * CGFloat(min(max(percent, 0), 100)) / 100)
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
    var help: String? = nil
    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit()
        }
        .help(help ?? "")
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

struct WeakChargerBanner: View {
    let reading: PowerReading
    var compact = false

    private var detail: String {
        if let c = reading.charger, c.watts > 0, c.watts < 15 {
            return "The Mac gets only \(c.watts) W from this connection\(c.volts.map { " (\(watts($0, digits: 0)) V)" } ?? ""). The battery charge decreases. Connect a USB-C power adapter directly to the Mac, not through a hub, monitor or USB-A port."
        }
        return "The Mac uses more power than the charger supplies. The battery charge decreases. Use a charger with more watts, or close apps that use much power."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(warningColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Charger too weak").font(.callout.weight(.semibold))
                if !compact {
                    Text(detail)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(warningColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}
