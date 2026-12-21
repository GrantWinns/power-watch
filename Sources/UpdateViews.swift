import SwiftUI

/// The same release and action appear everywhere, even after a restart offline.
struct UpdateBanner: View {
    var compact = false
    private let updates = UpdateChecker.shared

    var body: some View {
        if let release = updates.available {
            HStack(spacing: 9) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(compact ? .body : .title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(compact ? "Version \(release.version) available" : "Power Watch \(release.version) is available")
                    .font(compact ? .callout.weight(.medium) : .headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !compact && release.downloadURL != nil {
                    Button("What’s new") { updates.openReleaseNotes() }
                        .buttonStyle(.link)
                }
                DownloadButton(release: release)
                    .controlSize(compact ? .small : .regular)
            }
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 7 : 10)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

private struct DownloadButton: View {
    let release: PowerWatchRelease

    var body: some View {
        Button(release.downloadURL == nil ? "View Release" : "Download") {
            UpdateChecker.shared.openUpdate()
        }
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .help(release.downloadURL == nil ? "Open the GitHub release" : "Download the disk image from GitHub in your browser")
    }
}

struct UpdatesSection: View {
    private let updates = UpdateChecker.shared

    private var status: String {
        if updates.isChecking { return "Checking for updates…" }
        if let release = updates.available { return "Version \(release.version) is available" }
        if updates.errorMessage != nil { return "Couldn’t check for updates" }
        if updates.lastChecked != nil { return "Power Watch is up to date" }
        return "Check for a newer version"
    }

    var body: some View {
        @Bindable var checker = updates
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 54, height: 54)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Power Watch").font(.title2.weight(.semibold))
                    Text("Version \(updates.installedVersion)").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Now") { updates.checkNow() }.disabled(updates.isChecking)
            }
            .padding(.vertical, 5)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if updates.isChecking {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: updates.available != nil ? "arrow.down.circle.fill" :
                                updates.errorMessage != nil ? "exclamationmark.circle" :
                                updates.lastChecked == nil ? "arrow.clockwise" : "checkmark.circle.fill")
                            .foregroundStyle(updates.errorMessage != nil ? Color.orange : Color.accentColor)
                            .accessibilityHidden(true)
                    }
                    Text(status).font(.headline)
                    Spacer(minLength: 4)
                    if let release = updates.available { DownloadButton(release: release) }
                }
                if let release = updates.available {
                    if release.downloadURL != nil {
                        Text("Open the disk image, quit Power Watch and replace the app in Applications.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Read release notes") { updates.openReleaseNotes() }.buttonStyle(.link)
                }
                if let error = updates.errorMessage {
                    Text(error).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let last = updates.lastChecked {
                    Text("Last checked \(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 5)
        }
        Section {
            Toggle("Check for updates automatically", isOn: $checker.automaticChecks)
            Text("Power Watch checks GitHub daily and sends a notification when a new release is available. Your power history and agent activity stay on this Mac.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link("All releases on GitHub", destination: URL(string: "https://github.com/GrantWinns/power-watch/releases")!)
        }
    }
}
