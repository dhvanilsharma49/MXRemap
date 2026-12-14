import Foundation
import CoreGraphics

// MARK: - Key names

enum KeyNames {
    static let map: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4",
        22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O",
        32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`",
        51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    static let functionKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
    static let arrows: Set<Int> = [123, 124, 125, 126]

    static func name(_ code: Int) -> String { map[code] ?? "Key \(code)" }

    static func modsString(_ mods: UInt64) -> String {
        let f = CGEventFlags(rawValue: mods)
        var s = ""
        if f.contains(.maskControl) { s += "⌃" }
        if f.contains(.maskAlternate) { s += "⌥" }
        if f.contains(.maskShift) { s += "⇧" }
        if f.contains(.maskCommand) { s += "⌘" }
        return s
    }

    static func shortcut(_ code: Int, _ mods: UInt64) -> String { modsString(mods) + name(code) }
}

// MARK: - Trigger

struct Trigger: Codable, Hashable {
    enum Kind: String, Codable { case mouseButton, thumbWheelLeft, thumbWheelRight, key, hidppControl }
    var kind: Kind
    var code: Int = 0        // mouse button number or key code
    var mods: UInt64 = 0     // normalised ⌃⌥⇧⌘ flags (key triggers only)

    static let modMask: UInt64 = CGEventFlags([.maskCommand, .maskAlternate, .maskControl, .maskShift]).rawValue

    static func button(_ n: Int) -> Trigger { Trigger(kind: .mouseButton, code: n) }

    var title: String {
        switch kind {
        case .mouseButton:
            switch code {
            case 2: return "Middle click"
            case 3: return "Back button"
            case 4: return "Forward button"
            default: return "Button \(code)"
            }
        case .thumbWheelLeft: return "Thumb wheel ←"
        case .thumbWheelRight: return "Thumb wheel →"
        case .key: return KeyNames.shortcut(code, mods)
        case .hidppControl:
            switch code {
            case 0xC3: return "Gesture button"
            case 0xC4: return "Top button"
            case 0x52: return "Middle click"
            default: return String(format: "Mouse control 0x%X", code)
            }
        }
    }

    var symbol: String {
        switch kind {
        case .mouseButton, .hidppControl: return "computermouse"
        case .thumbWheelLeft, .thumbWheelRight: return "arrow.left.arrow.right"
        case .key: return "keyboard"
        }
    }
}

// MARK: - Action

enum SystemAction: String, Codable, CaseIterable, Identifiable {
    case missionControl, desktopLeft, desktopRight
    case playPause, nextTrack, previousTrack, volumeUp, volumeDown, mute
    case toggleScrollMode
    var id: String { rawValue }
    var title: String {
        switch self {
        case .missionControl: return "Mission Control"
        case .desktopLeft: return "Desktop left"
        case .desktopRight: return "Desktop right"
        case .playPause: return "Play / Pause"
        case .nextTrack: return "Next track"
        case .previousTrack: return "Previous track"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .mute: return "Mute"
        case .toggleScrollMode: return "Toggle ratchet / free-spin"
        }
    }
}

struct Action: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case shortcut, system, shell, passthrough
        var id: String { rawValue }
        var label: String {
            switch self {
            case .shortcut: return "Keyboard shortcut"
            case .system: return "System action"
            case .shell: return "Shell command"
            case .passthrough: return "Default behaviour (pass through)"
            }
        }
    }
    var kind: Kind
    var keyCode: Int = 0
    var mods: UInt64 = 0
    var system: SystemAction = .missionControl
    var command: String = ""

    static func shortcut(_ code: Int, _ mods: CGEventFlags...) -> Action {
        Action(kind: .shortcut, keyCode: code, mods: mods.reduce(0) { $0 | $1.rawValue })
    }
    static func system(_ s: SystemAction) -> Action { Action(kind: .system, system: s) }
    static func shell(_ c: String) -> Action { Action(kind: .shell, command: c) }
    static let passthrough = Action(kind: .passthrough)

    var title: String {
        switch kind {
        case .shortcut: return KeyNames.shortcut(keyCode, mods)
        case .system: return system.title
        case .shell: return "Run: " + command
        case .passthrough: return "Default behaviour"
        }
    }
}

// MARK: - Mapping / Profile

struct Mapping: Codable, Identifiable, Hashable {
    var id = UUID()
    var trigger: Trigger
    var action: Action
    var enabled = true
}

struct Profile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var bundleID: String?        // nil = the Global profile
    var mappings: [Mapping] = []

    static func defaults() -> [Profile] {
        let global = Profile(name: "Global", bundleID: nil, mappings: [
            Mapping(trigger: .button(3), action: .shortcut(33, .maskCommand)),                 // Back → ⌘[
            Mapping(trigger: .button(4), action: .shortcut(30, .maskCommand)),                 // Forward → ⌘]
            Mapping(trigger: Trigger(kind: .thumbWheelLeft), action: .system(.desktopLeft)),
            Mapping(trigger: Trigger(kind: .thumbWheelRight), action: .system(.desktopRight)),
            Mapping(trigger: Trigger(kind: .key, code: 17,                                     // ⌃⌥⌘T
                                     mods: CGEventFlags([.maskControl, .maskAlternate, .maskCommand]).rawValue),
                    action: .shell("open -a Terminal")),
        ])
        let terminal = Profile(name: "Terminal", bundleID: "com.apple.Terminal", mappings: [
            Mapping(trigger: .button(3), action: .shortcut(33, .maskShift, .maskCommand)),     // previous tab
            Mapping(trigger: .button(4), action: .shortcut(30, .maskShift, .maskCommand)),     // next tab
        ])
        return [global, terminal]
    }
}
