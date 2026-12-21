import AppKit
import Observation
import SwiftUI

/// Own the status item independently of the dashboard's visibility and activation policy.
@MainActor
final class QuickPanelController: NSObject, NSPopoverDelegate {
    static let shared = QuickPanelController()

    private var monitor: PowerMonitor?
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var fallbackAnchor: NSPanel?
    private let width: CGFloat = 340

    var isShown: Bool { popover.isShown }
    var isInstalled: Bool { item?.button != nil }
    var hasVisibleAnchor: Bool { visibleButton != nil }

    private override init() {
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    func install(_ monitor: PowerMonitor) {
        guard self.monitor !== monitor else { return }
        close()
        self.monitor = monitor
        if item == nil {
            let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item = status
            status.autosaveName = "Power Watch Quick Panel"
            status.button?.isEnabled = true
            status.button?.setAccessibilityLabel("Power Watch")
            status.button?.setAccessibilityHelp("Open the quick panel")
            #if compiler(>=6.4)
            if #available(macOS 27, *) {
                status.expandedInterfaceDelegate = self
            } else {
                setButtonAction(status.button)
            }
            #else
            setButtonAction(status.button)
            #endif
        }
        updateButton(monitor)
    }

    private func setButtonAction(_ button: NSStatusBarButton?) {
        button?.target = self
        button?.action = #selector(toggle)
        button?.sendAction(on: .leftMouseDown)
    }

    /// Observation fires before a change. Read the new values on the next main-queue turn.
    private func updateButton(_ monitor: PowerMonitor) {
        guard self.monitor === monitor, let button = item?.button else { return }
        withObservationTracking {
            let awake = monitor.awake
            let text = monitor.menuText
            let both = monitor.menuStyle == .both
            let compact = text.replacingOccurrences(of: " W", with: "W")
                .replacingOccurrences(of: " · ", with: " ")
            let issue = awake.lidArmed ? monitor.backpack.issue : nil
            let symbol = issue != nil ? "exclamationmark.triangle.fill" : awake.lidArmed ? "backpack.fill"
                : awake.isAwake && !monitor.weakCharger ? "cup.and.saucer.fill" : monitor.menuSymbol
            let detail = [text, awake.lidArmed ? "Backpack mode on" : nil, awake.statusText,
                          issue, awake.hotspotWarning ? "No phone hotspot" : nil,
                          monitor.weakCharger ? "Weak charger" : nil].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: ", ")
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)
            let configuration = NSImage.SymbolConfiguration(pointSize: both ? 10 : 12, weight: .medium)
            button.image = image?.withSymbolConfiguration(configuration)
            button.imagePosition = compact.isEmpty ? .imageOnly : .imageLeading
            button.font = both
                ? .systemFont(ofSize: 11, weight: .medium, width: compact.count > 7 ? .compressed : .condensed)
                : .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.title = compact
            button.toolTip = "Power Watch · \(detail)"
            button.setAccessibilityValue(detail)
        } onChange: { [weak self, weak monitor] in
            DispatchQueue.main.async {
                if let monitor { self?.updateButton(monitor) }
            }
        }
    }

    @objc func toggle() {
        if isShown { close() } else { show() }
    }

    func show() {
        guard !isShown, let monitor else { return }
        let root = MenuBarPanel()
            .environment(monitor)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { [weak self] geometry in
                    Color.clear.onChange(of: geometry.size.height) { _, height in
                        self?.resize(to: height)
                    }
                }
            }
        let host = NSHostingController(rootView: root)
        host.sizingOptions = [.intrinsicContentSize, .preferredContentSize]
        popover.contentViewController = host
        resize(to: host.sizeThatFits(in: NSSize(width: width, height: .greatestFiniteMagnitude)).height)

        if let button = visibleButton {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        // AppKit can ignore a request anchored to an obscured or off-screen status item.
        if !isShown { showFromWindow() }
        if isShown {
            host.view.window?.makeKey()
            Remote.writeStatus()
        } else {
            clearPresentation()
        }
    }

    func close() {
        if isShown { popover.close() }
    }

    private func resize(to height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let size = NSSize(width: width, height: ceil(height))
        if popover.contentSize != size { popover.contentSize = size }
    }

    private var visibleButton: NSStatusBarButton? {
        guard let item, item.isVisible, let button = item.button,
              let window = button.window, window.isVisible,
              let screen = window.screen, window.frame.intersects(screen.frame) else { return nil }
        return button
    }

    /// A keyboard command must still work when the menu bar has no room beside the camera.
    private func showFromWindow() {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.isVisible,
           let view = window.contentView, !view.visibleRect.isEmpty {
            let bounds = view.visibleRect
            let point = NSRect(x: bounds.midX, y: view.isFlipped ? bounds.minY : bounds.maxY - 1,
                               width: 1, height: 1)
            popover.show(relativeTo: point, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
            if isShown { return }
        }

        // An accessory app can have no visible windows. Use a 1-point anchor only while open.
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        let rect = NSRect(x: frame.maxX - width / 2 - 18, y: frame.maxY - 2, width: 1, height: 1)
        let anchor = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        anchor.isOpaque = false
        anchor.backgroundColor = .clear
        anchor.hasShadow = false
        anchor.ignoresMouseEvents = true
        anchor.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        anchor.level = .floating
        fallbackAnchor = anchor
        anchor.orderFrontRegardless()
        if let view = anchor.contentView {
            popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        clearPresentation()
        Remote.writeStatus()
    }

    private func clearPresentation() {
        fallbackAnchor?.orderOut(nil)
        fallbackAnchor = nil
        popover.contentViewController = nil
        #if compiler(>=6.4)
        if #available(macOS 27, *) { item?.expandedInterfaceSession?.cancel() }
        #endif
    }
}

#if compiler(>=6.4)
/// On macOS 27 AppKit tracks the click, keyboard focus and dismissal as one session.
@available(macOS 27, *)
extension QuickPanelController: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) {
        toggle()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        close()
    }
}
#endif
