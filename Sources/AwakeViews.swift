import SwiftUI

let aiColor = Color.purple

/// Dashboard controls for idle sleep and Backpack mode.
struct KeepAwakeSection: View {
    @Environment(PowerMonitor.self) private var monitor

    private var awakeHelp: String {
        "Prevent idle sleep with the lid open. In agent mode, the Mac can sleep after \(monitor.agentIdleMinutes) minutes of inactivity."
    }

    private var backpackHelp: String {
        "Keep the Mac running with the lid closed. Backpack mode ends when Keep awake ends, battery charge reaches \(monitor.awake.minBattery)%, the Mac gets too hot, or Power Watch quits."
    }

    var body: some View {
        let a = monitor.awake
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: a.isAwake ? "cup.and.saucer.fill" : "moon.zzz.fill")
                    .foregroundStyle(a.isAwake ? Color.accentColor : .secondary)
                    .frame(width: 17)
                    .accessibilityHidden(true)
                Text("Keep awake").font(.headline)
                Spacer(minLength: 4)
                Picker("Keep awake", selection: Binding(get: { a.mode }, set: { a.setMode($0) })) {
                    ForEach(AwakeMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.regular)
                .disabled(a.lidBusy)
            }
            .help(awakeHelp)

            HStack(spacing: 7) {
                Image(systemName: a.lidArmed ? "backpack.fill" : "backpack")
                    .foregroundStyle(a.lidArmed ? Color.accentColor : .secondary)
                    .frame(width: 17)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Backpack mode").font(.body.weight(.medium))
                    if !a.helperInstalled && !a.lidBusy {
                        Text(a.helperPresent ? "Approve this build once to resume Backpack mode." : "Approve the helper once to run with the lid closed.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !a.lidArmed {
                        Text("Keep running with the lid closed.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if a.lidBusy {
                    ProgressView().controlSize(.small).accessibilityLabel("Updating Backpack mode")
                }
                Toggle("Backpack mode", isOn: Binding(get: { a.lidArmed }, set: { a.setLidMode($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.regular)
                    .disabled(a.lidBusy)
                    .accessibilityHint(backpackHelp)
            }
            .help(backpackHelp)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(a.statusText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Label(a.network.kind, systemImage: a.network.symbol)
                    .fixedSize()
                    .foregroundStyle(a.network.online ? Color.secondary : warningColor)
                    .help(a.network.hotspot ? "Connected to a phone hotspot" :
                          a.network.online ? "Connected without a phone hotspot" : "No network connection")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            BackpackStatusRow()
            SleepWarnings()
        }
    }
}

/// These rows inherit the spacing of the dashboard or menu panel and collapse
/// entirely when there is nothing to report.
struct SleepWarnings: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let a = monitor.awake
        if a.hotspotWarning {
            Label {
                Text(a.network.online
                     ? "Switch to a phone hotspot before you leave."
                     : "Connect to a hotspot to get back online.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(a.network.online ? Color.orange : warningColor)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((a.network.online ? Color.orange : warningColor).opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 8))
        }

        if let reason = a.stopReason {
            Label {
                Text(reason).font(.callout).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            }
        }

        if a.sleepDisabled, !a.lidArmed, !a.lidBusy {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(warningColor)
                Text("Closing the lid won’t put the Mac to sleep. It can overheat in a bag.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Restore sleep") { a.restoreSleep() }
                    .controlSize(.small)
                    .fixedSize()
            }
            .padding(8)
            .background(warningColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        } else if a.lidArmed {
            Text("Keep the Mac ventilated while it’s running.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct AgentsSection: View {
    @Environment(PowerMonitor.self) private var monitor

    private var share: String {
        let fraction = min(monitor.agentWatts / max(monitor.current?.mac ?? 0, 0.1), 1)
        if fraction > 0 && fraction < 0.01 { return "Under 1%" }
        return fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        let agents = monitor.agents
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "sparkles")
                    .foregroundStyle(aiColor)
                    .frame(width: 17)
                    .accessibilityHidden(true)
                Text("AI agents").font(.headline)
                Spacer()
                if !agents.isEmpty {
                    Text("\(agentWatts(monitor.agentWatts)) W")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
            }
            .help("Estimated local processor power, including processes started by each agent.")
            if agents.isEmpty {
                Text("No agents detected")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Power Watch tracks Codex, Claude Code, Gemini CLI, Cursor Agent, OpenCode, Aider, Goose, Ollama, LM Studio, llama.cpp and MLX.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(agents) { group in
                    agentRow(group)
                }
                if monitor.current?.mac ?? 0 > 0 {
                    Text("\(share) of Mac power, estimated from CPU use")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func agentRow(_ group: AgentGroup) -> some View {
        let processes = "\(group.processes) \(group.processes == 1 ? "process" : "processes")"
        return HStack(spacing: 6) {
            Circle()
                .fill(group.working ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(group.name).fontWeight(.medium)
            Text(processes).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(group.working ? "Active" : "Idle").foregroundStyle(.secondary)
            Text("\(agentWatts(group.watts)) W")
                .monospacedDigit()
                .frame(minWidth: 50, alignment: .trailing)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
        .help("\(group.name) · \(processes) · \(Int(group.cpu.rounded()))% CPU")
    }
}

/// Two decimals make the low local power of cloud-based agents visible.
func agentWatts(_ w: Double) -> String { watts(w, digits: w < 1 ? 2 : 1) }

/// The network label is a route. This row separately shows the result of a
/// real request and keeps the report accessible after a session ends.
struct BackpackStatusRow: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let b = monitor.backpack
        if monitor.awake.lidArmed || b.hasReport {
            HStack(spacing: 7) {
                if monitor.awake.lidArmed {
                    if let issue = b.issue {
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(warningColor)
                    } else {
                        switch b.internet.state {
                        case .online:
                            Label("Internet verified", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        case .checking:
                            Label("Checking internet…", systemImage: "globe")
                        case .off:
                            Text("Internet checks off").foregroundStyle(.secondary)
                        case .offline:
                            Text("Offline").foregroundStyle(warningColor)
                        }
                    }
                    if b.checkInternet {
                        Button { b.internet.checkNow() } label: {
                            Label("Check now", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .disabled(b.internet.isChecking)
                        .help("Check internet access now")
                    }
                } else {
                    Label("Backpack history", systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                Button("Report") { WindowRouter.shared.show("report") }
                    .controlSize(.small)
                    .help("Review power, internet and agent connections")
            }
            .font(.callout)
        }
    }
}
