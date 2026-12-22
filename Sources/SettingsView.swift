import SwiftUI
import ServiceManagement

@MainActor @Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    enum Tab { case general, awake, backpack, updates }
    var tab: Tab = .general
}

struct SettingsView: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmClear = false
    @State private var confirmRemove = false
    @State private var preflight = InternetCheck()

    var body: some View {
        @Bindable var navigation = SettingsNavigation.shared
        VStack(spacing: 0) {
            Picker("Settings", selection: $navigation.tab) {
                Text("General").tag(SettingsNavigation.Tab.general)
                Text("Keep Awake").tag(SettingsNavigation.Tab.awake)
                Text("Backpack").tag(SettingsNavigation.Tab.backpack)
                Text("Updates").tag(SettingsNavigation.Tab.updates)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 458)
            .padding(.vertical, 12)
            if navigation.tab != .updates, UpdateChecker.shared.available != nil {
                UpdateBanner().padding(.horizontal, 18).padding(.bottom, 10)
            }
            Divider()
            Form {
                switch navigation.tab {
                case .general: general
                case .awake: awakeSettings
                case .backpack: backpackSettings
                case .updates: UpdatesSection()
                }
            }
            .formStyle(.grouped)
            .id(navigation.tab)
        }
        .frame(width: 510, height: 525)
        .confirmationDialog("Delete power history and the Backpack report?", isPresented: $confirmClear) {
            Button("Delete History", role: .destructive) { monitor.clearHistory() }
        } message: {
            Text("This clears the chart, readings and connection history on this Mac. This can’t be undone.")
        }
        .confirmationDialog("Remove the Backpack helper?", isPresented: $confirmRemove) {
            Button("Remove Helper", role: .destructive) { monitor.awake.removeHelper() }
        } message: {
            Text("You’ll need administrator approval to set up Backpack mode again.")
        }
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            Dock.windowOpened()
        }
        .onDisappear {
            preflight.update(enabled: false, pathAvailable: false, now: .now)
            Dock.windowClosed()
        }
    }

    @ViewBuilder private var general: some View {
        @Bindable var m = monitor
        Section {
            Toggle("Open at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            Picker("Menu bar", selection: $m.menuStyle) {
                ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
            }
            .help("Live power shows charger input when plugged in and battery draw when unplugged.")
            HStack {
                Button("Quick Controls") { QuickPanelController.shared.toggle() }
                Spacer()
                Text("⇧⌘P in Power Watch").foregroundStyle(.secondary)
            }
        }
        Section("Alerts") {
            Toggle("Charger is too weak", isOn: $m.alertWeakCharger)
            HStack {
                Toggle("Battery reaches", isOn: $m.alertChargeLimit)
                Spacer()
                Picker("Charge threshold", selection: $m.chargeLimit) {
                    ForEach([80, 85, 90, 95, 100], id: \.self) { Text("\($0)%").tag($0) }
                }
                .labelsHidden().fixedSize().disabled(!m.alertChargeLimit)
            }
        }
        Section("History") {
            Toggle("Save the last 24 hours on this Mac", isOn: $m.keepHistory)
            HStack {
                Button("Export CSV…") { exportCSV(monitor) }
                Spacer()
                Button("Delete History…", role: .destructive) { confirmClear = true }
            }
        }
    }

    @ViewBuilder private var awakeSettings: some View {
        @Bindable var m = monitor
        @Bindable var awake = monitor.awake
        Section("Sleep limits") {
            Picker("Stop at battery level", selection: $awake.minBattery) {
                ForEach([5, 10, 15, 20, 30, 50], id: \.self) { Text("\($0)%").tag($0) }
            }
            Picker("Allow sleep after agents are idle for", selection: $m.agentIdleMinutes) {
                ForEach([2, 5, 10, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
            }
            Toggle("Keep the display on", isOn: $awake.keepDisplayOn)
        }
        Section {
            Button("Backpack settings and alerts…") { SettingsNavigation.shared.tab = .backpack }
        }
    }

    @ViewBuilder private var backpackSettings: some View {
        @Bindable var awake = monitor.awake
        @Bindable var b = monitor.backpack
        Section("Connection") {
            Toggle("Check internet access", isOn: $b.checkInternet)
            Text("While Backpack is on, check Apple about once a minute and try Google if Apple doesn’t respond. No readings are sent.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                let check = awake.lidArmed ? b.internet : preflight
                Button("Check Now") {
                    if awake.lidArmed {
                        b.internet.checkNow()
                    } else {
                        preflight.update(enabled: false, pathAvailable: false, now: .now)
                        preflight.update(enabled: true, pathAvailable: awake.network.online, now: .now)
                    }
                }
                .disabled(check.isChecking || !b.checkInternet)
                Spacer()
                if check.isChecking {
                    ProgressView().controlSize(.small)
                } else if let time = check.lastChecked, b.checkInternet {
                    Text(check.state == .online ? "Reachable" : "Check failed")
                        .foregroundStyle(check.state == .online ? Color.green : warningColor)
                    Text(time, style: .time).foregroundStyle(.secondary)
                }
            }
            Toggle("Automatically refresh Wi-Fi", isOn: $b.repairWiFi)
                .disabled(!b.checkInternet)
            Text("After two minutes offline, ask macOS to refresh built-in Wi-Fi. Skips tunnel routes. Retries persistent outages at most once every 15 minutes.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Track Codex and Claude connections", isOn: $b.watchAgents)
            Text("Reads new connection events from local desktop app logs. Reports store status changes only. Task progress stays private.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Alerts") {
            Toggle("Power, connection and morning alerts", isOn: $b.alerts)
            Toggle("Warn if Backpack starts on battery", isOn: $b.expectAC)
            Toggle("Remind me to use a phone hotspot", isOn: $awake.requireHotspot)
        }
        Section {
            Button("Open Backpack Report…") { WindowRouter.shared.show("report") }
            Text("Reports use the 24-hour history setting in General. Turn off saved history to keep new readings only until you quit.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Helper") {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label(awake.helperInstalled ? "Helper installed" : awake.helperPresent ? "Helper needs approval" : "Set up the helper",
                          systemImage: awake.helperInstalled ? "checkmark.circle.fill" : "backpack")
                        .font(.headline)
                    Spacer()
                    if awake.lidBusy { ProgressView().controlSize(.small) }
                    Button(awake.helperInstalled ? "Repair…" : awake.helperPresent ? "Update Helper…" : "Set Up…") {
                        awake.setupHelper()
                    }
                    .disabled(awake.lidBusy || awake.lidArmed)
                    if awake.helperPresent {
                        Button("Remove…") { confirmRemove = true }
                            .disabled(awake.lidBusy || awake.lidArmed)
                    }
                }
                Text(awake.helperInstalled
                     ? "Toggle Backpack mode without a password. Turn it off before removing the helper."
                     : "Approve this build once to keep the Mac awake with its lid closed. A new build may need approval again.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let reason = awake.stopReason {
                    Text(reason).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }
}
