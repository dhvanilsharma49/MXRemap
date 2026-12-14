import Foundation
import IOKit.hid

// Minimal HID++ 2.0 client, just enough to read and set the MX Master's SmartShift
// (ratchet / free-spin) wheel mode. Everything is callback-driven on the main run loop;
// the only timers are one-shot request timeouts.

enum ScrollMode: String, CaseIterable, Identifiable {
    case ratchet, freeSpin, smartShift
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ratchet: return "Ratchet"
        case .freeSpin: return "Free-spin"
        case .smartShift: return "SmartShift"
        }
    }
}

// MARK: - One HID++ capable HID interface

final class HIDPPChannel {
    let device: IOHIDDevice
    var devIndex: UInt8 = 0xFF                       // 0xFF = directly connected (Bluetooth / USB)
    var onEvent: (([UInt8]) -> Void)?

    fileprivate let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private static let sw: UInt8 = 0x07              // software id, identifies our replies
    private typealias Request = (feature: UInt8, function: UInt8, params: [UInt8], done: ([UInt8]?) -> Void)
    private var queue: [Request] = []
    private var pending: (feature: UInt8, fnsw: UInt8, done: ([UInt8]?) -> Void)?
    private var timeout: DispatchWorkItem?
    private var isOpen = false

    init(device: IOHIDDevice) { self.device = device }
    deinit { buffer.deallocate() }

    func open() -> IOReturn {
        let r = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard r == kIOReturnSuccess else { return r }
        isOpen = true
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, hidppInputCallback,
                                               Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        return r
    }

    /// Fire-and-forget send (used while quitting).
    func sendNow(feature: UInt8, function: UInt8, params: [UInt8]) {
        var pkt = [UInt8](repeating: 0, count: 20)
        pkt[0] = 0x11; pkt[1] = devIndex; pkt[2] = feature; pkt[3] = (function << 4) | Self.sw
        for (i, b) in params.prefix(16).enumerated() { pkt[4 + i] = b }
        _ = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x11, pkt, pkt.count)
    }

    func close() {
        timeout?.cancel()
        queue.removeAll()
        pending = nil
        guard isOpen else { return }
        isOpen = false
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// Sends one HID++ 2.0 long request. `done` gets the full reply, or nil on error/timeout.
    func request(feature: UInt8, function: UInt8, params: [UInt8] = [], done: @escaping ([UInt8]?) -> Void) {
        queue.append((feature, function, params, done))
        pump()
    }

    private func pump() {
        guard pending == nil, !queue.isEmpty else { return }
        let r = queue.removeFirst()
        var pkt = [UInt8](repeating: 0, count: 20)
        pkt[0] = 0x11; pkt[1] = devIndex; pkt[2] = r.feature
        pkt[3] = (r.function << 4) | Self.sw
        for (i, b) in r.params.prefix(16).enumerated() { pkt[4 + i] = b }
        let fnsw = pkt[3]
        pending = (r.feature, fnsw, r.done)

        guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x11, pkt, pkt.count) == kIOReturnSuccess else {
            finish(nil); return
        }
        let t = DispatchWorkItem { [weak self] in self?.finish(nil) }
        timeout = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: t)
    }

    private func finish(_ reply: [UInt8]?) {
        timeout?.cancel()
        let done = pending?.done
        pending = nil
        done?(reply)
        pump()
    }

    fileprivate func received(_ bytes: [UInt8]) {
        guard bytes.count >= 7, bytes[0] == 0x11 || bytes[0] == 0x10 else { return }
        if let p = pending {
            if bytes[2] == p.feature && bytes[3] == p.fnsw { finish(bytes); return }
            if bytes[2] == 0xFF && bytes[4] == p.feature && bytes[5] == p.fnsw { finish(nil); return }  // HID++ error
        }
        onEvent?(bytes)
    }
}

private let hidppInputCallback: IOHIDReportCallback = { context, _, _, _, reportID, report, length in
    guard let context else { return }
    let ch = Unmanaged<HIDPPChannel>.fromOpaque(context).takeUnretainedValue()
    var bytes = Array(UnsafeBufferPointer(start: report, count: length))
    if reportID != 0, bytes.first != UInt8(truncatingIfNeeded: reportID) { bytes.insert(UInt8(reportID), at: 0) }
    ch.received(bytes)
}

// MARK: - SmartShift controller

final class ScrollWheelController: ObservableObject {
    static let shared = ScrollWheelController()

    enum State: Equatable { case idle, searching, noPermission, unsupported, ready(String) }

    @Published private(set) var state: State = .idle
    @Published private(set) var mode: ScrollMode = .ratchet
    /// SmartShift sensitivity: wheel speed at which it flips to free-spin (lower = flips sooner).
    @Published var threshold = 10.0 { didSet { if !isPreview { defaults.set(threshold, forKey: "smartshift.threshold.v1") } } }

    private let defaults = UserDefaults.standard
    private var isPreview = false
    private var manager: IOHIDManager?
    private var channels: [UnsafeMutableRawPointer: HIDPPChannel] = [:]
    private var active: HIDPPChannel?
    private var featureIndex: UInt8 = 0
    private var enhanced = true            // 0x2111 vs legacy 0x2110 (the MX Master 3S uses 0x2110)

    // Button diversion (feature 0x1B04, "reprogrammable controls v4")
    private var reprogIndex: UInt8 = 0
    private var desiredDiverted = Set<Int>()
    private var appliedDiverted = Set<Int>()
    private var pressed = Set<Int>()

    /// Inert instance used only by `--snapshot` to render documentation screenshots.
    static func preview(state: State, mode: ScrollMode, threshold: Double) -> ScrollWheelController {
        let c = ScrollWheelController(preview: true)
        c.state = state; c.mode = mode; c.threshold = threshold
        return c
    }

    private init(preview: Bool) { isPreview = true }

    private init() {
        if defaults.object(forKey: "smartshift.threshold.v1") != nil {
            threshold = defaults.double(forKey: "smartshift.threshold.v1")
        }
    }

    /// Idempotent. Call once Input Monitoring is granted.
    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: 0x046D] as CFDictionary)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<ScrollWheelController>.fromOpaque(ctx).takeUnretainedValue().deviceAdded(device)
        }, me)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<ScrollWheelController>.fromOpaque(ctx).takeUnretainedValue().deviceRemoved(device)
        }, me)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let r = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if r == kIOReturnNotPermitted {
            state = .noPermission
            return                       // retried via start() on the next permission refresh
        }
        manager = mgr
        state = .searching
    }

    // MARK: Device lifecycle

    private func deviceAdded(_ device: IOHIDDevice) {
        // Only the HID++ long-report interface (usage page 0xFF43, usage 0x0202).
        guard let pairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Int]],
              pairs.contains(where: { $0[kIOHIDDeviceUsagePageKey] == 0xFF43 && $0[kIOHIDDeviceUsageKey] == 0x0202 })
        else { return }
        let key = Unmanaged.passUnretained(device).toOpaque()
        guard channels[key] == nil else { return }
        let ch = HIDPPChannel(device: device)
        let r = ch.open()
        guard r == kIOReturnSuccess else {
            if r == kIOReturnNotPermitted { state = .noPermission }
            return
        }
        channels[key] = ch
        probe(ch, key: key, indices: [0xFF, 0x01])
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        let key = Unmanaged.passUnretained(device).toOpaque()
        guard let ch = channels.removeValue(forKey: key) else { return }
        ch.close()
        if ch === active {
            active = nil
            reprogIndex = 0; appliedDiverted = []; pressed = []
            state = .searching
        }
    }

    private func drop(_ ch: HIDPPChannel, key: UnsafeMutableRawPointer) {
        ch.close()
        channels.removeValue(forKey: key)
        if active == nil && channels.isEmpty { state = .unsupported }
    }

    /// Finds the SmartShift feature index. Tries each device index (0xFF for direct BLE).
    private func probe(_ ch: HIDPPChannel, key: UnsafeMutableRawPointer, indices: [UInt8]) {
        guard let idx = indices.first else { drop(ch, key: key); return }
        ch.devIndex = idx
        // Root feature, function 0: GetFeature(featureID) -> [index, type, version]
        ch.request(feature: 0x00, function: 0, params: [0x21, 0x11]) { [weak self] r in
            guard let self else { return }
            guard let r else { self.probe(ch, key: key, indices: Array(indices.dropFirst())); return }   // no answer
            if r.count > 4, r[4] != 0 { self.adopt(ch, key: key, feature: r[4], enhanced: true); return }
            ch.request(feature: 0x00, function: 0, params: [0x21, 0x10]) { r2 in
                if let r2, r2.count > 4, r2[4] != 0 {
                    self.adopt(ch, key: key, feature: r2[4], enhanced: false)
                } else {
                    self.drop(ch, key: key)       // answered, but no SmartShift: e.g. the keyboard
                }
            }
        }
    }

    private func adopt(_ ch: HIDPPChannel, key: UnsafeMutableRawPointer, feature: UInt8, enhanced: Bool) {
        guard active == nil else { drop(ch, key: key); return }
        active = ch
        featureIndex = feature
        self.enhanced = enhanced
        // The wheel's hardware mode button (and Logitech software) announce changes as events.
        ch.onEvent = { [weak self] b in self?.handleEvent(b) }
        let name = IOHIDDeviceGetProperty(ch.device, kIOHIDProductKey as CFString) as? String ?? "MX Master"
        state = .ready(name)
        readMode(applySaved: true)
        discoverReprog()
    }

    private func handleEvent(_ b: [UInt8]) {
        guard b[3] == 0x00 else { return }                       // function 0 / software id 0 = event
        if b[2] == featureIndex {
            readMode(applySaved: false)
        } else if reprogIndex != 0 && b[2] == reprogIndex {
            // divertedButtonsEvent: the list of CIDs currently held down.
            var now = Set<Int>()
            var i = 4
            while i + 1 < b.count {
                let cid = Int(b[i]) << 8 | Int(b[i + 1])
                if cid == 0 { break }
                now.insert(cid); i += 2
            }
            let newlyPressed = now.subtracting(pressed)
            pressed = now
            for cid in newlyPressed { InputManager.shared.hidppButtonPressed(cid) }
        }
    }

    // MARK: Button diversion

    private func discoverReprog() {
        reprogIndex = 0; appliedDiverted = []; pressed = []
        active?.request(feature: 0x00, function: 0, params: [0x1B, 0x04]) { [weak self] r in
            guard let self, let r, r.count > 4 else { return }
            self.reprogIndex = r[4]
            self.applyDiversions()
        }
    }

    /// CIDs (e.g. 0xC3 gesture, 0xC4 top button) the mouse should forward to us instead of handling itself.
    func setDiverted(_ cids: Set<Int>) {
        desiredDiverted = cids
        applyDiversions()
    }

    private func applyDiversions() {
        guard let ch = active, reprogIndex != 0 else { return }
        for cid in desiredDiverted.subtracting(appliedDiverted) { setDivert(ch, cid, true) }
        for cid in appliedDiverted.subtracting(desiredDiverted) { setDivert(ch, cid, false) }
        appliedDiverted = desiredDiverted
    }

    private func setDivert(_ ch: HIDPPChannel, _ cid: Int, _ on: Bool) {
        let hi = UInt8(cid >> 8), lo = UInt8(cid & 0xFF)
        // flags: bit0 = divert, bit1 = "divert value is valid". Remap target = itself.
        ch.request(feature: reprogIndex, function: 3, params: [hi, lo, on ? 0x03 : 0x02, hi, lo]) { _ in }
    }

    /// Give the buttons back to the mouse. Called when the app quits.
    func releaseDiversions() {
        guard let ch = active, reprogIndex != 0 else { return }
        for cid in appliedDiverted {
            ch.sendNow(feature: reprogIndex, function: 3,
                       params: [UInt8(cid >> 8), UInt8(cid & 0xFF), 0x02, UInt8(cid >> 8), UInt8(cid & 0xFF)])
        }
        appliedDiverted = []
    }

    // MARK: Read / write

    private func readMode(applySaved: Bool) {
        guard let ch = active else { return }
        ch.request(feature: featureIndex, function: enhanced ? 1 : 0) { [weak self] r in
            guard let self, let r, r.count > 6 else { return }
            let wheelMode = r[4], auto = r[5]
            let current: ScrollMode = wheelMode == 1 ? .freeSpin : (auto == 255 || auto == 0 ? .ratchet : .smartShift)
            if current == .smartShift { self.threshold = Double(min(max(Int(auto), 1), 50)) }
            self.mode = current
            if applySaved, let raw = self.defaults.string(forKey: "scrollmode.v1"),
               let saved = ScrollMode(rawValue: raw), saved != current {
                self.set(saved)
            }
        }
    }

    func set(_ newMode: ScrollMode) {
        guard let ch = active else { return }
        let params: [UInt8]
        switch newMode {
        case .ratchet:    params = [2, 255, 0]
        case .freeSpin:   params = [1, 0, 0]
        case .smartShift: params = [2, UInt8(min(max(threshold, 1), 50)), 0]
        }
        mode = newMode
        defaults.set(newMode.rawValue, forKey: "scrollmode.v1")
        ch.request(feature: featureIndex, function: enhanced ? 2 : 1, params: params) { [weak self] r in
            if r == nil { self?.readMode(applySaved: false) }       // failed: show the real state
        }
    }

    /// Bound to the "Toggle ratchet / free-spin" action.
    func toggle() {
        guard case .ready = state else { return }
        set(mode == .freeSpin ? .ratchet : .freeSpin)
    }
}
