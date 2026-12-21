import SwiftUI
import Charts

// MARK: - Shared formatting

extension PowerReading {
    var statusHeading: String {
        if !external { return "On battery" }
        if charging { return "Charging" }
        if fullyCharged || percent >= 99 { return "Fully charged" }
        return "Plugged in"
    }

    var statusDetail: String? {
        if !external { return minutesToEmpty.map { "\(Self.duration($0)) left" } }
        if charging { return minutesToFull.map { "Full in \(Self.duration($0))" } }
        return fullyCharged || percent >= 99 ? nil : "Not charging"
    }

    var statusText: String {
        [statusHeading, statusDetail].compactMap { $0 }.joined(separator: " · ")
    }

    var statusSymbol: String {
        charging ? "bolt.fill" : (external ? "powerplug.fill" : batterySymbol(percent))
    }

    var statusColor: Color {
        !external ? .orange : (charging ? .green : .blue)
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        if minutes % 60 == 0 { return "\(minutes / 60) h" }
        return "\(minutes / 60) h \(minutes % 60) min"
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

extension View {
    func powerPanel(_ padding: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return self
            .padding(padding)
            .background(.background.secondary, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.75) }
    }
}

struct ChargeGauge: View {
    let percent: Int
    let color: Color
    var size: CGFloat = 64

    var body: some View {
        let stroke = StrokeStyle(lineWidth: size * 0.083, lineCap: .round)
        ZStack {
            Circle().stroke(.primary.opacity(0.09), style: stroke)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                .stroke(color.gradient, style: stroke)
                .rotationEffect(.degrees(-90))
            Text("\(percent)%")
                .font(.system(size: size * 0.25, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(width: size * 0.75)
        }
        .padding(stroke.lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery charge")
        .accessibilityValue("\(percent)%")
    }
}

// MARK: - Chart

struct PowerChart: View {
    let data: ChartData
    var compact = false
    @State private var hoverDate: Date?

    private var hovered: PowerSample? {
        guard !compact, let hoverDate, (data.start...data.end).contains(hoverDate) else { return nil }
        let nearest = data.points.min { abs($0.date.timeIntervalSince(hoverDate)) < abs($1.date.timeIntervalSince(hoverDate)) }
        guard let nearest, !nearest.gap else { return nil }
        return nearest
    }

    private var yMax: Double {
        let top = data.points.map { max($0.mac + max($0.battery, 0), $0.ai) }.max() ?? 0
        return max(10, (max(top, data.averageIn ?? 0) * 1.08 / 10).rounded(.up) * 10)
    }

    var body: some View {
        let hasAI = data.points.contains { $0.ai > 0.05 }
        let charging = data.points.contains { $0.battery > 0 }
        let selected = hovered
        VStack(alignment: .leading, spacing: 8) {
            let plot = Chart {
                ForEach(data.points) { point in
                    marks(point, charging: charging, hasAI: hasAI)
                }
                if let avg = data.averageIn, avg > 0, !compact {
                    RuleMark(y: .value("Average input", avg))
                        .foregroundStyle(Color.secondary.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                if let selected {
                    RuleMark(x: .value("Time", selected.date))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Time", selected.date), y: .value("Mac", selected.mac))
                        .foregroundStyle(macColor)
                        .symbolSize(35)
                }
            }
            .chartXScale(domain: data.start...data.end)
            .chartYScale(domain: 0...yMax)
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6))
                    AxisValueLabel { if let w = v.as(Double.self) { Text("\(Int(w)) W") } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisValueLabel()
                }
            }
            .overlay {
                if data.points.isEmpty {
                    Text("No data for this period yet")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if compact {
                plot.chartXAxis(.hidden).chartYAxis(.hidden)
            } else {
                plot.chartXSelection(value: $hoverDate)
                legend(selected, charging: charging, hasAI: hasAI)
            }
        }
        .transaction { $0.animation = nil }
    }

    /// The green band adds charging power above the Mac's load. Agent use is already
    /// part of the Mac total, so the purple trace starts at zero and is never stacked.
    @ChartContentBuilder
    private func marks(_ point: PowerSample, charging: Bool, hasAI: Bool) -> some ChartContent {
        let x = PlottableValue.value("Time", point.date)
        let mac = PlottableValue.value("Mac usage", point.mac)
        let series = PlottableValue.value("Use", "Mac")
        AreaMark(x: x, y: mac, series: series, stacking: .unstacked)
            .foregroundStyle(LinearGradient(colors: [macColor.opacity(0.38), macColor.opacity(0.08)],
                                            startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
        if charging {
            AreaMark(x: x, yStart: mac, yEnd: .value("Total", point.mac + max(0, point.battery)),
                     series: .value("Use", "Charging"))
                .foregroundStyle(batteryColor.opacity(0.45))
                .accessibilityLabel("To battery")
                .accessibilityValue("\(watts(max(0, point.battery))) W")
        }
        LineMark(x: x, y: mac, series: series)
            .foregroundStyle(macColor)
            .lineStyle(StrokeStyle(lineWidth: compact ? 1.4 : 1.8, lineJoin: .round))
        if hasAI {
            LineMark(x: x, y: .value("AI agents", point.ai), series: .value("Use", "AI agents"))
                .foregroundStyle(aiColor)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }

    /// Keep the readout outside the plot so it never covers the selected point.
    private func legend(_ sample: PowerSample?, charging: Bool, hasAI: Bool) -> some View {
        HStack(spacing: 12) {
            if let sample {
                Text(sample.date, format: .dateTime.hour().minute().second())
                    .foregroundStyle(.secondary)
                if sample.wall > 0 { Text("\(watts(sample.wall)) W in") }
                key("Mac \(watts(sample.mac)) W", macColor)
                if sample.battery != 0 {
                    key("\(sample.battery > 0 ? "To" : "From") battery \(watts(abs(sample.battery))) W", batteryColor)
                }
                if hasAI { key("AI \(agentWatts(sample.ai)) W", aiColor) }
            } else {
                key("Mac", macColor)
                if charging { key("To battery", batteryColor) }
                if hasAI { key("AI agents", aiColor) }
                if let avg = data.averageIn, avg > 0 {
                    Text("– –  Avg. input \(watts(avg)) W").foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .accessibilityElement(children: .combine)
    }

    private func key(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(name)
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

// MARK: - Battery details

struct Meta: View {
    let label: String
    let value: String
    var help: String? = nil
    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .help(help ?? "")
    }
}

struct WeakChargerBanner: View {
    let reading: PowerReading
    var compact = false

    private var detail: String {
        if let c = reading.charger, c.watts > 0, c.watts < 15 {
            return "This connection supplies only \(c.watts) W\(c.volts.map { " (\(watts($0, digits: 0)) V)" } ?? ""). Plug a USB-C power adapter directly into your Mac."
        }
        return "Your Mac is drawing from the battery while plugged in. Connect a higher-wattage charger or quit power-intensive apps."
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
