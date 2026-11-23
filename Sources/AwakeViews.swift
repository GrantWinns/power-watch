import SwiftUI

let aiColor = Color.purple

/// Keep-awake controls: mode, lid-closed (Backpack) mode, network and status.
struct KeepAwakeSection: View {
    @Environment(PowerMonitor.self) private var monitor
    var compact = false

    var body: some View {
        let a = monitor.awake
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack {
                Label {
                    Text("Keep awake").foregroundStyle(.primary)
                } icon: {
                    Image(systemName: a.isAwake ? "cup.and.saucer.fill" : "moon.zzz.fill")
                        .foregroundStyle(a.isAwake ? Color.accentColor : .secondary)
                }
                .font(.headline)
                Spacer()
                Picker("Keep awake", selection: Binding(get: { a.mode }, set: { a.setMode($0) })) {
                    ForEach(AwakeMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(compact ? .small : .regular)
            }

            Toggle(isOn: Binding(get: { a.lidArmed }, set: { a.setLidMode($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Label("Backpack mode", systemImage: "backpack.fill")
                    if !compact {
                        Text("Keep running with the lid closed. Asks for your password.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.switch)
            .controlSize(compact ? .small : .regular)
            .help("macOS sleeps when you close the lid. Backpack mode stops this, so AI agents keep working and the Mac stays online. Sleep comes back when you turn it off, when Power Watch quits, when the battery gets to \(a.minBattery)%, or when the Mac gets too hot.")

            HStack(spacing: 10) {
                Text(a.statusText)
                    .foregroundStyle(a.isAwake ? .primary : .secondary)
                Spacer()
                Label(a.network.kind, systemImage: a.network.symbol)
                    .foregroundStyle(a.network.online ? Color.secondary : warningColor)
                    .help(a.network.online ? "The Mac is online" : "The Mac is not connected to a network")
            }
            .font(.callout)

            if let reason = a.stopReason {
                Text("Stopped: \(reason)")
                    .font(.caption).foregroundStyle(.orange)
            }

            if a.sleepDisabled, !a.lidArmed {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(warningColor)
                    Text("Sleep is off when the lid closes. The Mac can get hot in a bag.")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Turn sleep on") { a.restoreSleep() }
                        .controlSize(.small)
                }
                .padding(8)
                .background(warningColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if a.lidArmed, !compact {
                Text("Before you close the lid: connect to Wi-Fi or your phone hotspot. Do not put the Mac in a closed bag for a long time if it is very busy.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// AI agent processes and their power.
struct AgentsSection: View {
    @Environment(PowerMonitor.self) private var monitor
    var compact = false

    var body: some View {
        let agents = monitor.agents
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text("AI agents").foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(aiColor)
                }
                .font(.headline)
                Spacer()
                if !agents.isEmpty {
                    Text("\(agentWatts(monitor.agentWatts)) W")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
            }
            if agents.isEmpty {
                Text("No AI agents are running.")
                    .font(.caption).foregroundStyle(.secondary)
                if !compact {
                    Text("Power Watch finds Claude Code, Codex, Gemini CLI, Cursor Agent, OpenCode, Aider, Goose, Ollama, LM Studio, llama.cpp and MLX.")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(compact ? Array(agents.prefix(3)) : agents) { g in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(g.working ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 7, height: 7)
                        Text(g.name)
                        if !compact {
                            Text("\(g.processes) \(g.processes == 1 ? "process" : "processes")")
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(g.working ? "working" : "idle")
                            .foregroundStyle(.secondary)
                        Text("\(agentWatts(g.watts)) W")
                            .monospacedDigit()
                            .frame(minWidth: 48, alignment: .trailing)
                    }
                    .font(.callout)
                    .help("\(g.name): \(g.processes) processes, \(Int(g.cpu.rounded()))% processor")
                }
                if !compact, monitor.current?.mac ?? 0 > 0 {
                    let share = min(monitor.agentWatts / max(monitor.current?.mac ?? 1, 0.1), 1)
                    Text("About \(Int((share * 100).rounded()))% of the power that the Mac uses (processor estimate)")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// Agents often use very little local power (the model runs in the cloud), so show 2 decimals below 1 W.
func agentWatts(_ w: Double) -> String { watts(w, digits: w < 1 ? 2 : 1) }
