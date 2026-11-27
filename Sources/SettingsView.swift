import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmClear = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        @Bindable var m = monitor
        @Bindable var awake = monitor.awake
        Form {
            Section("General") {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Picker("Menu bar shows", selection: $m.menuStyle) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
                Text("When the charger is disconnected, \"Power in\" shows the battery charge.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Alerts") {
                Toggle("Tell me when the charger is too weak", isOn: $m.alertWeakCharger)
                HStack {
                    Toggle("Tell me when the battery charge is at", isOn: $m.alertChargeLimit)
                    Spacer()
                    Picker("", selection: $m.chargeLimit) {
                        ForEach([80, 85, 90, 95, 100], id: \.self) { Text("\($0)%").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!m.alertChargeLimit)
                }
                Text("macOS asks for permission one time when you turn on an alert.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Keep awake") {
                Picker("Stop at battery charge", selection: $awake.minBattery) {
                    ForEach([5, 10, 15, 20, 30, 50], id: \.self) { Text("\($0)%").tag($0) }
                }
                Picker("AI agents are idle after", selection: $m.agentIdleMinutes) {
                    ForEach([2, 5, 10, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
                }
                Toggle("Keep the display on too", isOn: $awake.keepDisplayOn)
                Toggle("Warn when Backpack mode is on without a phone hotspot", isOn: $awake.requireHotspot)
                Text("\"While AI agents work\" keeps the Mac awake until no agent uses the processor for this time. In Backpack mode, the Mac then sleeps to save the battery.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("History") {
                Toggle("Keep history after Power Watch quits", isOn: $m.keepHistory)
                Text("Power Watch keeps 24 hours of data on this Mac only. It does not send data.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Export CSV…") { exportCSV(monitor) }
                    Button("Delete History…", role: .destructive) { confirmClear = true }
                }
            }

            Section("About") {
                LabeledContent("Version", value: version)
                Link("Get a newer version on GitHub", destination: URL(string: "https://github.com/GrantWinns/power-watch/releases/latest")!)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Delete the power history?", isPresented: $confirmClear) {
            Button("Delete", role: .destructive) { monitor.clearHistory() }
        } message: {
            Text("The chart data for the last 24 hours goes away. You cannot undo this.")
        }
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            Dock.windowOpened()
        }
        .onDisappear { Dock.windowClosed() }
    }
}
