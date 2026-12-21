import SwiftUI

struct BackpackReportView: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var overnight = false

    var body: some View {
        let report = monitor.backpack.report(overnight: overnight)
        VStack(spacing: 0) {
            HStack {
                Text(report.start.formatted(.dateTime.month().day().hour().minute()) + " – " +
                     report.end.formatted(.dateTime.month().day().hour().minute()))
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Picker("Report period", selection: $overnight) {
                    Text("Last 24 hours").tag(false)
                    Text("Overnight").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 208)
                .help("Overnight covers the latest 8 PM to 9 AM period in local time.")
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            Divider()

            if let first = report.segments.first, let last = report.segments.last {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 22) {
                            metric("Recorded", duration(report.segments.reduce(0) { $0 + $1.length }))
                            metric("Lid closed", duration(report.segments.filter(\.lidClosed).reduce(0) { $0 + $1.length }))
                            metric("Battery", "\(first.startPercent)% → \(last.endPercent)%")
                            Spacer(minLength: 0)
                            if report.isLive {
                                Label("Live", systemImage: "dot.radiowaves.left.and.right")
                                    .font(.callout.weight(.medium)).foregroundStyle(.green)
                            }
                        }
                        .padding(.horizontal, 4)
                        ReportTimeline(segments: report.segments, start: first.start, end: last.end)
                        ReportEvents(report: report)
                    }
                    .padding(16)
                }
            } else {
                ContentUnavailableView {
                    Label(overnight ? "No overnight readings" : "No Backpack readings yet", systemImage: "backpack")
                } description: {
                    Text("Turn on Backpack mode to record power and internet status. You can also enable agent connection checks in Backpack settings.")
                        .frame(maxWidth: 345)
                } actions: {
                    Button("Backpack Settings…", action: settings)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 560, minHeight: 400)
        .toolbar {
            Button(action: settings) { Label("Backpack Settings", systemImage: "gearshape") }
                .help("Backpack settings")
        }
        .onAppear { Dock.windowOpened() }
        .onDisappear { Dock.windowClosed() }
    }

    private func settings() {
        SettingsNavigation.shared.tab = .backpack
        WindowRouter.shared.show("settings")
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private func duration(_ seconds: TimeInterval) -> String {
    if seconds <= 0 { return "0 min" }
    if seconds < 60 { return "<1 min" }
    return PowerReading.duration(Int(seconds / 60))
}

private extension BackpackSegment {
    var length: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

private enum Reading {
    case connected, offline, external, battery, draining, unknown

    init(_ signal: AgentConnections.State) {
        switch signal {
        case .connected: self = .connected
        case .disconnected: self = .offline
        case .unknown: self = .unknown
        }
    }

    var color: Color {
        switch self {
        case .connected: .green
        case .offline, .draining: warningColor
        case .external: .blue
        case .battery: .orange
        case .unknown: .secondary.opacity(0.3)
        }
    }

    var label: String {
        switch self {
        case .connected: "Connected"
        case .offline: "Disconnected"
        case .external: "Plugged in"
        case .battery: "On battery"
        case .draining: "Draining on AC"
        case .unknown: "Unknown"
        }
    }
}

private enum Track: String, CaseIterable {
    case internet = "Internet", power = "Power", codex = "Codex", claude = "Claude"

    func value(_ s: BackpackSegment) -> Reading {
        switch self {
        case .internet:
            switch s.internet {
            case .online: .connected
            case .offline: .offline
            case .off, .checking: .unknown
            }
        case .power:
            switch s.power {
            case .external: .external
            case .battery: .battery
            case .draining: .draining
            case .unknown: .unknown
            }
        case .codex: Reading(s.codex)
        case .claude: Reading(s.claude)
        }
    }

    func summary(_ segments: [BackpackSegment]) -> String {
        guard segments.contains(where: { value($0) != .unknown }) else { return "Unknown" }
        let issue: Reading = self == .power ? .battery : .offline
        let total = segments.reduce(0.0) { $0 + (value($1) == issue ? $1.length : 0) }
        if self == .power { return "\(duration(total)) on battery" }
        if total > 0 { return "\(duration(total)) offline" }
        let connected = segments.reduce(0.0) { $0 + (value($1) == .connected ? $1.length : 0) }
        return "\(duration(connected)) online"
    }
}

private struct ReportTimeline: View {
    let segments: [BackpackSegment]
    let start: Date
    let end: Date
    @State private var cursor: CGFloat?

    var body: some View {
        let span = max(1, end.timeIntervalSince(start))
        let time = cursor.map { start.addingTimeInterval(span * $0) }
        let hit = time.flatMap { date in segments.last { $0.start <= date && $0.end >= date } }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ForEach([Reading.connected, .external, .battery, .offline, .unknown], id: \.self) { reading in
                    HStack(spacing: 4) {
                        Circle().fill(reading.color).frame(width: 7, height: 7)
                        Text(reading == .offline ? "Interruption" : reading.label)
                    }
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            ForEach(Track.allCases, id: \.self) { track in
                HStack {
                    Text(track.rawValue).fontWeight(.medium).frame(width: 60, alignment: .leading)
                    GeometryReader { g in
                        Canvas { context, size in
                            let scale = size.width / span
                            for s in segments {
                                let x = s.start.timeIntervalSince(start) * scale
                                let rect = CGRect(x: x, y: 0, width: max(1, s.length * scale), height: size.height)
                                context.fill(Path(rect), with: .color(track.value(s).color))
                            }
                        }
                        .background(.primary.opacity(0.045))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(alignment: .leading) {
                            if let cursor { Rectangle().frame(width: 1).offset(x: cursor * g.size.width) }
                        }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case let .active(point) = phase {
                                cursor = min(1, max(0, point.x / max(1, g.size.width)))
                            } else { cursor = nil }
                        }
                    }
                    .frame(height: 14)
                    Text(time == nil ? track.summary(segments) : hit.map { track.value($0).label } ?? "No recording")
                        .font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                        .frame(width: 141, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                Text(start, format: .dateTime.hour().minute())
                Spacer()
                if let time { Text(time, format: .dateTime.hour().minute().second()).foregroundStyle(.primary) }
                Spacer()
                Text(end, format: .dateTime.hour().minute())
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .padding(.leading, 68).padding(.trailing, 149)
            Divider()
            Text("Gaps are unrecorded. Codex and Claude show the last connection event observed, which can differ from task status.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .powerPanel()
    }
}

private struct ReportEvents: View {
    let report: BackpackReport

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            Text("Activity").font(.headline)
            ForEach(report.segments.indices.reversed(), id: \.self) { i in
                let s = report.segments[i]
                if i + 1 < report.segments.count ? s.end < report.segments[i + 1].start : !report.isLive {
                    row(s.end, "Last reading", s.endPercent)
                }
                let prior = i > 0 ? report.segments[i - 1] : nil
                let changes = changes(s, from: prior?.end == s.start ? prior : nil)
                if !changes.isEmpty { row(s.start, changes, s.startPercent) }
            }
        }
        .padding(.horizontal, 4)
    }

    private func changes(_ s: BackpackSegment, from previous: BackpackSegment?) -> String {
        var details: [String] = []
        if previous == nil { details.append("First reading") }
        if previous?.lidClosed != s.lidClosed { details.append(s.lidClosed ? "Lid closed" : "Lid open") }
        for track in Track.allCases {
            let current = track.value(s)
            if let previous {
                if track.value(previous) == current { continue }
            } else if current == .unknown { continue }
            details.append(track == .power ? current.label : "\(track.rawValue) \(current.label.lowercased())")
        }
        if let sent = s.refreshSent {
            details.append(sent ? "Wi-Fi refresh requested" : "Wi-Fi refresh unavailable")
        }
        return details.joined(separator: " · ")
    }

    private func row(_ time: Date, _ text: String, _ percent: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(time, format: .dateTime.month().day().hour().minute().second())
                .font(.caption).foregroundStyle(.secondary).frame(width: 142, alignment: .leading)
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(percent)%").foregroundStyle(.secondary)
        }
        .monospacedDigit().font(.callout).accessibilityElement(children: .combine)
    }
}
