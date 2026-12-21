import SwiftUI
import ServiceManagement

@MainActor @Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    enum Tab { case general, awake, updates }
    var tab: Tab = .general
}

struct SettingsView: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmClear = false
    @State private var confirmRemove = false

    var body: some View {
        @Bindable var navigation = SettingsNavigation.shared
        VStack(spacing: 0) {
            Picker("Settings", selection: $navigation.tab) {
                Text("General").tag(SettingsNavigation.Tab.general)
                Text("Keep Awake").tag(SettingsNavigation.Tab.awake)
                Text("Updates").tag(SettingsNavigation.Tab.updates)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 380)
            .padding(.vertical, 12)
            if navigation.tab != .updates, UpdateChecker.shared.available != nil {
                UpdateBanner().padding(.horizontal, 18).padding(.bottom, 10)
            }
            Divider()
            Form {
                switch navigation.tab {
                case .general: general
                case .awake: awakeSettings
                case .updates: UpdatesSection()
                }
            }
            .formStyle(.grouped)
            .id(navigation.tab)
        }
        .frame(width: 510, height: 525)
        .confirmationDialog("Delete the last 24 hours of power history?", isPresented: $confirmClear) {
            Button("Delete History", role: .destructive) { monitor.clearHistory() }
        } message: {
            Text("This clears the chart and saved samples on this Mac. This can’t be undone.")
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
        .onDisappear { Dock.windowClosed() }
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
        Section("Backpack mode") {
            Toggle("Warn when a phone hotspot isn’t connected", isOn: $awake.requireHotspot)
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
