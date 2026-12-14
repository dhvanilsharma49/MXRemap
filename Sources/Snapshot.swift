import AppKit
import SwiftUI

/// `MXRemap --snapshot <dir>` renders the UI with sample data to PNG files for the README.
/// It never touches your real settings, the event tap or any hardware.
enum Snapshot {
    static func run(outDir: String) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        func scene(_ name: String, dark: Bool = true, front: (String, String)? = ("com.apple.Safari", "Safari"),
                   profileIndex: Int? = nil, adding: Bool = false,
                   perms: (Bool, Bool, Bool) = (true, true, true),
                   scroll: ScrollWheelController? = nil, trigger: Trigger? = nil, shortcut: Shortcut? = nil) {
            let profiles = sampleProfiles()
            let m = InputManager.preview(.init(
                profiles: profiles, frontID: front?.0, frontName: front?.1 ?? "",
                accessibility: perms.0, inputMonitoring: perms.1, tapRunning: perms.2,
                trigger: trigger, shortcut: shortcut))
            let sw = scroll ?? .preview(state: .ready("MX Master 3S"), mode: .smartShift, threshold: 12)
            let selected = profileIndex.map { profiles[$0].id }
            let view = ContentView(m: m, scroll: sw, selected: selected, startAdding: adding)
            render(view, dark: dark, to: "\(outDir)/\(name).png")
        }

        let cmdShift4 = CGEventFlags([.maskCommand, .maskShift]).rawValue
        scene("panel-dark")
        scene("panel-light", dark: false)
        scene("app-profile", front: ("com.apple.Terminal", "Terminal"), profileIndex: 1)
        scene("add-mapping", adding: true, trigger: Trigger(kind: .hidppControl, code: 0xC4),
              shortcut: Shortcut(keyCode: 21, mods: cmdShift4))
        scene("permissions", front: nil, perms: (false, false, false),
              scroll: .preview(state: .idle, mode: .ratchet, threshold: 10))
    }

    private static func sampleProfiles() -> [Profile] {
        var p = Profile.defaults()
        let cmdShift = CGEventFlags([.maskCommand, .maskShift]).rawValue
        // Top button -> screenshot, the recipe from the README.
        p[0].mappings.insert(Mapping(trigger: Trigger(kind: .hidppControl, code: 0xC4),
                                     action: Action(kind: .shortcut, keyCode: 21, mods: cmdShift)), at: 3)
        p.append(Profile(name: "Figma", bundleID: "com.figma.Desktop", mappings: [
            Mapping(trigger: Trigger(kind: .thumbWheelLeft), action: .passthrough),
            Mapping(trigger: Trigger(kind: .thumbWheelRight), action: .passthrough),
        ]))
        return p
    }

    private struct Frame<C: View>: View {
        let content: C
        let dark: Bool
        var body: some View {
            content
                .background(RoundedRectangle(cornerRadius: 16).fill(dark ? Color(white: 0.16) : Color(white: 0.97)))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.14)))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                .padding(36)
                .background(LinearGradient(
                    colors: dark ? [Color(red: 0.12, green: 0.14, blue: 0.24), Color(red: 0.25, green: 0.14, blue: 0.30)]
                                 : [Color(red: 0.70, green: 0.80, blue: 0.95), Color(red: 0.86, green: 0.78, blue: 0.95)],
                    startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.controlActiveState, .key)
                .ignoresSafeArea()
        }
    }

    private static func render<V: View>(_ view: V, dark: Bool, to path: String) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: Frame(content: view, dark: dark))
        host.appearance = appearance
        if #available(macOS 13.3, *) { host.safeAreaRegions = [] }
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)

        // Off-screen but "key", so controls draw in their active colours.
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        let scale = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
            print("wrote \(path) (\(Int(size.width))×\(Int(size.height)) pt)")
        }
        window.orderOut(nil)
    }
}
