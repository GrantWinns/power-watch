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
                InfoTip(text: "Keeps the Mac awake when you do not use it. The lid must stay open; for a closed lid, also turn on Backpack mode. Select how long: while AI agents work, for 1, 3 or 8 hours, or until you turn it off.")
                Spacer()
                Picker("Keep awake", selection: Binding(get: { a.mode }, set: { a.setMode($0) })) {
                    ForEach(AwakeMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(compact ? .small : .regular)
                .help("Keeps the Mac awake when you do not use it. The lid must stay open; for a closed lid, also turn on Backpack mode. Select how long: while AI agents work, for 1, 3 or 8 hours, or until you turn it off.")
            }

            Toggle(isOn: Binding(get: { a.lidArmed }, set: { a.setLidMode($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Label("Backpack mode", systemImage: "backpack.fill")
                        InfoTip(text: "Keeps the Mac awake and online with the lid closed, so AI agents keep working in your bag. Connect to your phone hotspot first. macOS asks for your password. Sleep comes back automatically when the mode ends, when the battery gets to the limit in Settings, when the Mac gets too hot, or when Power Watch quits.")
                    }
                    if !compact {
                        Text("Keep running with the lid closed. Asks for your password.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.switch)
            .controlSize(compact ? .small : .regular)
            .help("Keeps the Mac awake and online with the lid closed, so AI agents keep working in your bag. Connect to your phone hotspot first. macOS asks for your password. Sleep comes back automatically when the mode ends, when the battery gets to the limit in Settings, when the Mac gets too hot, or when Power Watch quits.")

            if a.hotspotWarning {
                HotspotWarning(online: a.network.online, kind: a.network.kind, compact: compact)
            }

            HStack(spacing: 10) {
                Text(a.statusText)
                    .foregroundStyle(a.isAwake ? .primary : .secondary)
                Spacer()
                Label(a.network.kind, systemImage: a.network.symbol)
                    .foregroundStyle(a.hotspotWarning || !a.network.online ? warningColor : Color.secondary)
                    .help(a.network.hotspot ? "The Mac is on a phone hotspot. It stays online when you leave."
                          : a.network.online ? "The Mac is online, but not on a phone hotspot"
                          : "The Mac is not connected to a network")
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
                Text("Do not keep a very busy Mac in a closed bag for a long time. It can get hot.")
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

/// Small info icon that shows an explanation when you hold the pointer on it.
struct InfoTip: View {
    let text: String
    var body: some View {
        Image(systemName: "info.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .help(text)
            .accessibilityLabel(text)
    }
}

/// Stays on screen while Backpack mode is on and the Mac is not on a phone hotspot.
struct HotspotWarning: View {
    let online: Bool
    let kind: String
    var compact = false
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(warningColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Not on a phone hotspot").font(.callout.weight(.semibold))
                Text(online
                     ? "The Mac is on \(kind). When you leave, it goes offline and the AI agents stop. Connect to your phone hotspot before you close the lid."
                     : "The Mac is offline. Connect to your phone hotspot before you close the lid.")
                    .font(compact ? .caption : .callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(warningColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(warningColor.opacity(0.5)))
    }
}
