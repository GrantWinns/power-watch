import SwiftUI
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// True when the app was started automatically at login (open quietly in the menu bar).
    private var launchedAtLogin = false
    @MainActor static let monitor = PowerMonitor()
    private var sigterm: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginItemLaunch = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let justBooted = ProcessInfo.processInfo.systemUptime < 180
        launchedAtLogin = loginItemLaunch || justBooted
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Quit cleanly on SIGTERM (kill, updates, shutdown): save history, release keep-awake.
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { NSApp.terminate(nil) }
        src.resume()
        sigterm = src

        if launchedAtLogin {
            // Menu bar only: no Dock icon, close any restored window.
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                for w in NSApp.windows where w.isVisible && w.canBecomeMain { w.close() }
            }
        } else {
            // Opened by the user: always show the window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                WindowRouter.shared.show("main")
            }
        }

        QuickPanelController.shared.install(Self.monitor)
        UpdateChecker.shared.start()

        // First run: turn on "Open at login" one time. Settings can turn it off.
        let key = "loginItemConfigured"
        if !UserDefaults.standard.bool(forKey: key) {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    // powerwatch:// links (remote control). See Remote.swift.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(Remote.handle)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again (Spotlight, Finder, Dock) brings the window back.
        if !flag { WindowRouter.shared.show("main") }
        return true
    }

    // Show alerts as banners even when Power Watch is the active app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // Bring the release details forward without starting a download in the background.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        DispatchQueue.main.async {
            if UpdateChecker.isUpdateNotification(id) {
                SettingsNavigation.shared.tab = .updates
                WindowRouter.shared.show("settings")
            } else if id.hasPrefix("backpack.") {
                WindowRouter.shared.show("report")
            } else {
                WindowRouter.shared.show("main")
            }
            completionHandler()
        }
    }
}

struct AppCommands: Commands {
    let monitor: PowerMonitor
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Quick Controls") { QuickPanelController.shared.toggle() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Backpack Report…") { open(openWindow, id: "report") }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Check for Updates…") {
                SettingsNavigation.shared.tab = .updates
                open(openWindow, id: "settings")
                UpdateChecker.shared.checkNow()
            }
            .disabled(UpdateChecker.shared.isChecking)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { open(openWindow, id: "settings") }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Export CSV…") { exportCSV(monitor) }
                .keyboardShortcut("e")
        }
    }
}

@main
struct PowerWatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.openWindow) private var openWindow
    private let monitor = AppDelegate.monitor

    var body: some Scene {
        Window("Power Watch", id: "main") {
            MainView().environment(monitor)
        }
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])   // a powerwatch:// link must not open a window
        .defaultSize(width: 760, height: 720)
        .commands { AppCommands(monitor: monitor) }
        .onChange(of: WindowRouter.shared.request, initial: true) { _, request in
            guard let request else { return }
            open(openWindow, id: request.id)
        }

        Window("Backpack Report", id: "report") {
            BackpackReportView().environment(monitor)
        }
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 670, height: 540)

        Window("Power Watch Settings", id: "settings") {
            SettingsView().environment(monitor)
        }
        .windowResizability(.contentSize)
        .handlesExternalEvents(matching: [])
    }
}

/// The app scene outlives its windows. The AppKit popover and notification
/// callbacks can both request a window even when the dashboard is closed.
@MainActor @Observable
final class WindowRouter {
    static let shared = WindowRouter()
    struct Request: Equatable {
        let id: String
        let token = UUID()
    }
    private(set) var request: Request?

    func show(_ id: String) {
        QuickPanelController.shared.close()
        request = Request(id: id)
    }
}

@MainActor
func open(_ openWindow: OpenWindowAction, id: String) {
    NSApp.setActivationPolicy(.regular)
    openWindow(id: id)
    NSApp.activate(ignoringOtherApps: true)
}
