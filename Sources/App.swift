import SwiftUI
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// True when the app was started automatically at login (open quietly in the menu bar).
    private var launchedAtLogin = false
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
                NotificationCenter.default.post(name: .openMainWindow, object: nil)
            }
        }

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
        if !flag { NotificationCenter.default.post(name: .openMainWindow, object: nil) }
        return true
    }

    // Show alerts as banners even when Power Watch is the active app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // Clicking an alert opens the main window.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .openMainWindow, object: nil) }
        completionHandler()
    }
}

struct AppCommands: Commands {
    let monitor: PowerMonitor
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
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
    @State private var monitor = PowerMonitor()

    var body: some Scene {
        Window("Power Watch", id: "main") {
            MainView().environment(monitor)
        }
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])   // a powerwatch:// link must not open a window
        .defaultSize(width: 760, height: 720)
        .commands { AppCommands(monitor: monitor) }

        Window("Power Watch Settings", id: "settings") {
            SettingsView().environment(monitor)
        }
        .windowResizability(.contentSize)
        .handlesExternalEvents(matching: [])

        MenuBarExtra {
            MenuBarPanel().environment(monitor)
        } label: {
            MenuBarLabel().environment(monitor)
        }
        .menuBarExtraStyle(.window)
    }
}
