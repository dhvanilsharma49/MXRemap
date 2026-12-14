import AppKit
import ApplicationServices
import CoreGraphics
import Combine

enum LearnTarget { case trigger, shortcut }
struct Shortcut: Hashable { var keyCode: Int; var mods: UInt64 }

/// Owns the event tap, the profiles and the permission state.
/// Entirely event-driven: the tap lives on the main run loop and only runs when the user
/// presses a mapped input. No timers, no polling.
final class InputManager: ObservableObject {
    static let shared = InputManager()
    /// Stamped on events we synthesise so our own tap ignores them.
    static let marker: Int64 = 0x4D585245

    @Published private(set) var profiles: [Profile] = [] {
        didSet { persist(); rebuildTable(); syncDiversions() }
    }
    @Published var enabled = true { didSet { guard !isPreview else { return }; defaults.set(enabled, forKey: "enabled.v1"); updateTap(); syncDiversions() } }
    /// Higher = fewer thumb-wheel ticks per action.
    @Published var thumbSensitivity = 2.0 { didSet { defaults.set(thumbSensitivity, forKey: "thumb.v1") } }

    @Published private(set) var accessibilityOK = false
    @Published private(set) var inputMonitoringOK = false
    @Published private(set) var tapRunning = false
    @Published private(set) var frontBundleID: String?
    @Published private(set) var frontAppName = ""

    @Published private(set) var learning: LearnTarget? { didSet { syncDiversions() } }
    @Published var capturedTrigger: Trigger?
    @Published var capturedShortcut: Shortcut?

    private let defaults = UserDefaults.standard
    private var isPreview = false          // README screenshots: no persistence, no tap, no HID
    private var table: [Trigger: Action] = [:]
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var swallowedButtons = Set<Int>()
    private var swallowedKeys = Set<Int>()
    private var thumbAccum = 0.0
    private var lastThumbFire = 0.0
    private var scrollQuietUntil = 0.0

    struct PreviewConfig {
        var profiles: [Profile]
        var frontID: String?
        var frontName = ""
        var accessibility = true
        var inputMonitoring = true
        var tapRunning = true
        var trigger: Trigger?
        var shortcut: Shortcut?
    }

    /// Inert instance used only by `--snapshot` to render documentation screenshots.
    static func preview(_ c: PreviewConfig) -> InputManager { InputManager(preview: c) }

    private init(preview c: PreviewConfig) {
        isPreview = true
        profiles = c.profiles
        frontBundleID = c.frontID
        frontAppName = c.frontName
        accessibilityOK = c.accessibility
        inputMonitoringOK = c.inputMonitoring
        tapRunning = c.tapRunning
        capturedTrigger = c.trigger
        capturedShortcut = c.shortcut
        rebuildTable()
    }

    private init() {
        if let d = defaults.data(forKey: "profiles.v1"),
           let p = try? JSONDecoder().decode([Profile].self, from: d), !p.isEmpty {
            profiles = p
        } else {
            profiles = Profile.defaults()
        }
        if defaults.object(forKey: "enabled.v1") != nil { enabled = defaults.bool(forKey: "enabled.v1") }
        if defaults.object(forKey: "thumb.v1") != nil { thumbSensitivity = defaults.double(forKey: "thumb.v1") }

        // Per-app profiles: only reacts when the frontmost app changes.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.frontAppChanged(app)
        }
        frontAppChanged(NSWorkspace.shared.frontmostApplication)

        // macOS posts this when Accessibility permission is toggled, so no polling is needed.
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.updateTap() }
        }
        updateTap()
    }

    // MARK: - Front app / resolved mapping table

    private func frontAppChanged(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        frontBundleID = app.bundleIdentifier
        frontAppName = app.localizedName ?? ""
        rebuildTable()
    }

    /// Global mappings, overridden by the frontmost app's profile.
    private func rebuildTable() {
        var t: [Trigger: Action] = [:]
        if let g = profiles.first(where: { $0.bundleID == nil }) {
            for m in g.mappings where m.enabled { t[m.trigger] = m.action }
        }
        if let id = frontBundleID, let p = profiles.first(where: { $0.bundleID == id }) {
            for m in p.mappings where m.enabled { t[m.trigger] = m.action }
        }
        table = t
    }

    private func persist() {
        guard !isPreview else { return }
        if let d = try? JSONEncoder().encode(profiles) { defaults.set(d, forKey: "profiles.v1") }
    }

    // MARK: - Profile editing

    func runningApps() -> [(id: String, name: String)] {
        let existing = Set(profiles.compactMap(\.bundleID))
        return NSWorkspace.shared.runningApplications
            .compactMap { a -> (String, String)? in
                guard a.activationPolicy == .regular, let id = a.bundleIdentifier,
                      id != Bundle.main.bundleIdentifier, !existing.contains(id) else { return nil }
                return (id, a.localizedName ?? id)
            }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
            .map { (id: $0.0, name: $0.1) }
    }

    @discardableResult
    func addProfile(bundleID: String, name: String) -> UUID {
        let p = Profile(name: name, bundleID: bundleID)
        profiles.append(p)
        return p.id
    }

    func deleteProfile(_ id: UUID) { profiles.removeAll { $0.id == id && $0.bundleID != nil } }

    func addMapping(to profileID: UUID, trigger: Trigger, action: Action) {
        guard let i = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[i].mappings.removeAll { $0.trigger == trigger }
        profiles[i].mappings.append(Mapping(trigger: trigger, action: action))
    }

    func deleteMapping(_ id: UUID, in profileID: UUID) {
        guard let i = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[i].mappings.removeAll { $0.id == id }
    }

    func setMapping(_ id: UUID, in profileID: UUID, enabled: Bool) {
        guard let i = profiles.firstIndex(where: { $0.id == profileID }),
              let j = profiles[i].mappings.firstIndex(where: { $0.id == id }) else { return }
        profiles[i].mappings[j].enabled = enabled
    }

    // MARK: - Mouse buttons the mouse itself handles (via HID++ diversion)

    /// Tell the mouse which of its internal buttons (top / gesture) to forward to us.
    private func syncDiversions() {
        guard !isPreview else { return }
        var cids = Set<Int>()
        if enabled {
            for p in profiles { for m in p.mappings where m.enabled && m.trigger.kind == .hidppControl { cids.insert(m.trigger.code) } }
            if learning == .trigger { cids.formUnion([0xC3, 0xC4]) }
        }
        ScrollWheelController.shared.setDiverted(cids)
    }

    /// Called by the HID++ layer when a diverted button is pressed.
    func hidppButtonPressed(_ cid: Int) {
        if learning == .trigger {
            capturedTrigger = Trigger(kind: .hidppControl, code: cid)
            learning = nil
            return
        }
        guard enabled, let a = table[Trigger(kind: .hidppControl, code: cid)], a.kind != .passthrough else { return }
        fire(a)
    }

    // MARK: - Learning

    func startLearning(_ target: LearnTarget) {
        if target == .trigger { capturedTrigger = nil } else { capturedShortcut = nil }
        learning = target
    }

    func cancelLearning() { learning = nil }

    // MARK: - Permissions

    func refreshPermissions() {
        accessibilityOK = AXIsProcessTrusted()
        inputMonitoringOK = CGPreflightListenEventAccess()
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        open("Privacy_Accessibility")
    }

    func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        open("Privacy_ListenEvent")
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Event tap lifecycle

    func updateTap() {
        refreshPermissions()
        if enabled && port == nil { installTap() }
        else if !enabled && port != nil { removeTap() }
        tapRunning = port != nil
        if inputMonitoringOK { ScrollWheelController.shared.start() }   // idempotent
    }

    private func installTap() {
        let types: [CGEventType] = [.otherMouseDown, .otherMouseUp, .scrollWheel, .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let p = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: inputEventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }   // no permission yet
        let src = CFMachPortCreateRunLoopSource(nil, p, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: p, enable: true)
        port = p
        source = src
    }

    private func removeTap() {
        if let p = port { CGEvent.tapEnable(tap: p, enable: false); CFMachPortInvalidate(p) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        port = nil; source = nil
        swallowedButtons.removeAll(); swallowedKeys.removeAll()
    }

    // MARK: - Event handling (runs on the main run loop; must stay fast)

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let p = port { CGEvent.tapEnable(tap: p, enable: true) }
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.marker { return pass }

        switch type {
        case .otherMouseDown, .otherMouseUp:
            let b = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            if type == .otherMouseUp { return swallowedButtons.remove(b) != nil ? nil : pass }
            if learning == .trigger {
                capturedTrigger = .button(b); learning = nil
                swallowedButtons.insert(b); return nil
            }
            guard let a = table[.button(b)], a.kind != .passthrough else { return pass }
            swallowedButtons.insert(b)
            fire(a)
            return nil

        case .scrollWheel:
            return handleScroll(event, pass)

        case .keyUp:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            return swallowedKeys.remove(code) != nil ? nil : pass

        case .keyDown:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let mods = event.flags.rawValue & Trigger.modMask
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

            if let target = learning, !isRepeat {
                if code == 53 && mods == 0 {                         // Esc cancels
                    learning = nil; swallowedKeys.insert(code); return nil
                }
                switch target {
                case .trigger:
                    // Plain letters would break typing; require a modifier or an F-key.
                    guard mods != 0 || KeyNames.functionKeys.contains(code) else { return pass }
                    capturedTrigger = Trigger(kind: .key, code: code, mods: mods)
                case .shortcut:
                    capturedShortcut = Shortcut(keyCode: code, mods: mods)
                }
                learning = nil
                swallowedKeys.insert(code)
                return nil
            }

            guard let a = table[Trigger(kind: .key, code: code, mods: mods)], a.kind != .passthrough
            else { return pass }
            swallowedKeys.insert(code)
            if !isRepeat { fire(a) }
            return nil

        default:
            return pass
        }
    }

    private func handleScroll(_ event: CGEvent, _ pass: Unmanaged<CGEvent>) -> Unmanaged<CGEvent>? {
        // Trackpads / Magic Mouse report scroll phases; a mouse wheel doesn't.
        guard event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else { return pass }
        // Only pure horizontal scrolling (the thumb wheel).
        guard event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == 0,
              event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 0 else { return pass }
        let dx = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        guard dx != 0 else { return pass }

        let kind: Trigger.Kind = dx > 0 ? .thumbWheelLeft : .thumbWheelRight
        let now = ProcessInfo.processInfo.systemUptime

        if learning == .trigger {
            capturedTrigger = Trigger(kind: kind); learning = nil
            scrollQuietUntil = now + 0.4
            return nil
        }
        if now < scrollQuietUntil { return nil }

        guard let a = table[Trigger(kind: kind)], a.kind != .passthrough else {
            thumbAccum = 0
            return pass
        }
        if (thumbAccum > 0) != (dx > 0) { thumbAccum = 0 }
        thumbAccum += dx
        let step = 3.0 / max(thumbSensitivity, 0.1)
        if abs(thumbAccum) >= step && now - lastThumbFire > 0.15 {
            thumbAccum = 0
            lastThumbFire = now
            fire(a)
        }
        return nil   // mapped: swallow the original horizontal scroll
    }

    // MARK: - Running actions

    private func fire(_ a: Action) {
        // Hop out of the tap callback so we never post events from inside it.
        DispatchQueue.main.async { [self] in
            switch a.kind {
            case .passthrough: break
            case .shortcut: postKey(a.keyCode, a.mods)
            case .system: runSystem(a.system)
            case .shell: runShell(a.command)
            }
        }
    }

    private func postKey(_ code: Int, _ mods: UInt64) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down) else { continue }
            var flags = CGEventFlags(rawValue: mods)
            if KeyNames.arrows.contains(code) { flags.insert(.maskSecondaryFn) }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            e.post(tap: .cghidEventTap)
        }
    }

    private func runSystem(_ s: SystemAction) {
        let ctrl = CGEventFlags.maskControl.rawValue
        switch s {
        case .missionControl:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        case .desktopLeft: postKey(123, ctrl)
        case .desktopRight: postKey(124, ctrl)
        case .playPause: postMedia(16)
        case .nextTrack: postMedia(17)
        case .previousTrack: postMedia(18)
        case .volumeUp: postMedia(0)
        case .volumeDown: postMedia(1)
        case .mute: postMedia(7)
        case .toggleScrollMode: ScrollWheelController.shared.toggle()
        }
    }

    /// NX_KEYTYPE_* media keys.
    private func postMedia(_ key: Int) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = (key << 16) | ((down ? 0xA : 0xB) << 8)
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                               timestamp: 0, windowNumber: 0, context: nil,
                               subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private func runShell(_ command: String) {
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", command]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }
}

private let inputEventCallback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<InputManager>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
}
