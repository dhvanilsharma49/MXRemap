import AppKit
import SwiftUI

/// Borderless panel that can take keyboard focus (for the shell-command field).
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }   // Esc closes
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var host: NSHostingController<ContentView>!
    private var sizeObservation: NSKeyValueObservation?
    private var lastHide = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        let manager = InputManager.shared   // installs the event tap if permissions allow

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "MX Remap")
            button.target = self
            button.action = #selector(toggle)
        }

        host = NSHostingController(rootView: ContentView(m: manager, scroll: ScrollWheelController.shared))
        host.sizingOptions = [.preferredContentSize]

        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true
        host.view.frame = effect.bounds
        host.view.autoresizingMask = [.width, .height]
        effect.addSubview(host.view)

        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 352, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        panel.contentView = effect
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            self?.hide()
        }
        sizeObservation = host.observe(\.preferredContentSize) { [weak self] _, _ in
            DispatchQueue.main.async { self?.resizeKeepingTop() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ScrollWheelController.shared.releaseDiversions()   // hand the buttons back to the mouse
    }

    @objc private func toggle() {
        if panel.isVisible { hide(); return }
        if Date().timeIntervalSince(lastHide) < 0.25 { return }
        InputManager.shared.updateTap()          // pick up permission changes
        resizeKeepingTop()
        position()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func hide() {
        guard panel.isVisible else { return }
        InputManager.shared.cancelLearning()
        panel.orderOut(nil)
        lastHide = Date()
    }

    /// Opens under the menu bar icon, on whichever screen the icon is on.
    private func position() {
        guard let bw = statusItem.button?.window else { return }
        let screen = bw.screen ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        let size = panel.frame.size
        var x = bw.frame.midX - size.width / 2
        x = min(max(x, vf.minX + 10), vf.maxX - size.width - 10)
        panel.setFrameOrigin(NSPoint(x: x, y: vf.maxY - size.height - 6))
    }

    private func resizeKeepingTop() {
        let size = host.preferredContentSize
        guard size.width > 0, size.height > 0 else { return }
        var f = panel.frame
        let top = f.maxY
        f.size = size
        f.origin.y = top - size.height
        panel.setFrame(f, display: true, animate: panel.isVisible)
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {
    Snapshot.run(outDir: CommandLine.arguments.dropFirst(i + 1).first ?? "docs")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // no Dock icon (belt and braces with LSUIElement)
app.run()
