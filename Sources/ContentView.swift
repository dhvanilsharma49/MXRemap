import SwiftUI

struct ContentView: View {
    @ObservedObject var m: InputManager
    @ObservedObject var scroll: ScrollWheelController
    @State private var selectedID: UUID?          // nil = Global
    @State private var adding = false

    init(m: InputManager, scroll: ScrollWheelController, selected: UUID? = nil, startAdding: Bool = false) {
        _m = ObservedObject(wrappedValue: m)
        _scroll = ObservedObject(wrappedValue: scroll)
        _selectedID = State(initialValue: selected)
        _adding = State(initialValue: startAdding)
    }

    private var profile: Profile? {
        m.profiles.first { $0.id == selectedID } ?? m.profiles.first { $0.bundleID == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            if m.enabled && !(m.tapRunning && m.inputMonitoringOK) { permissionsCard.padding(.horizontal, 14).padding(.bottom, 8) }
            profileBar
            if let profile {
                mappingList(profile)
                if adding {
                    AddMappingView(m: m, profileID: profile.id, isPresented: $adding)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                } else {
                    VStack(spacing: 0) {
                        MenuRow(icon: "plus", title: "Add Mapping…") { adding = true }
                        if profile.bundleID != nil {
                            MenuRow(icon: "trash", title: "Delete “\(profile.name)” Profile") {
                                m.deleteProfile(profile.id); selectedID = nil
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
            divider
            scrollSection
            divider
            sensitivity
            divider
            MenuRow(icon: nil, title: "Quit MX Remap", trailing: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q").padding(.horizontal, 6).padding(.bottom, 6)
        }
        .frame(width: 352)
        .animation(.easeOut(duration: 0.15), value: adding)
    }

    private var divider: some View {
        Divider().opacity(0.6).padding(.horizontal, 14).padding(.vertical, 6)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("MX Remap").font(.system(size: 15, weight: .semibold))
            Circle().fill(m.tapRunning ? Color.green : Color.orange).frame(width: 7, height: 7)
                .help(m.tapRunning ? "Active" : "Not running")
            Spacer()
            Toggle("", isOn: $m.enabled).toggleStyle(SlimSwitchStyle()).labelsHidden()
        }
    }

    // MARK: Permissions

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Permissions needed", systemImage: "lock.shield")
                .font(.system(size: 12, weight: .semibold))
            PermRow(title: "Accessibility", ok: m.accessibilityOK) { m.requestAccessibility() }
            PermRow(title: "Input Monitoring", ok: m.inputMonitoringOK) { m.requestInputMonitoring() }
            HStack {
                Text("Turn both on for MX Remap. If it doesn't start, quit and reopen the app.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Check again") { m.updateTap() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    // MARK: Profiles

    private var profileBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(m.profiles) { p in
                        Chip(title: p.name, selected: p.id == profile?.id,
                             live: p.bundleID != nil && p.bundleID == m.frontBundleID) {
                            selectedID = p.id; adding = false; m.cancelLearning()
                        }
                    }
                    Menu {
                        let apps = m.runningApps()
                        if apps.isEmpty { Text("No other running apps") }
                        ForEach(apps, id: \.id) { app in
                            Button(app.name) { selectedID = m.addProfile(bundleID: app.id, name: app.name) }
                        }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .medium))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.primary.opacity(0.09)))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Add a profile for a running app")
                }
                .padding(.horizontal, 14)
            }
            if !m.frontAppName.isEmpty {
                Text("Active app: \(m.frontAppName)")
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
        }
        .padding(.bottom, 6)
    }

    // MARK: Mappings

    private func mappingList(_ p: Profile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if p.mappings.isEmpty {
                Text("No mappings yet.").font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
            }
            ForEach(p.mappings) { map in
                MappingRow(mapping: map,
                           toggle: { m.setMapping(map.id, in: p.id, enabled: $0) },
                           delete: { m.deleteMapping(map.id, in: p.id) })
            }
            if p.bundleID != nil {
                Text("Inputs not listed here use the Global profile.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
                    .padding(.horizontal, 8).padding(.top, 2)
            }
        }
        .padding(.horizontal, 6)
    }

    // MARK: Scroll wheel (HID++)

    private var scrollSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Scroll wheel").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if case .ready(let name) = scroll.state {
                    Text(name).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            switch scroll.state {
            case .ready:
                Segmented(options: ScrollMode.allCases, title: { $0.title },
                          selection: Binding(get: { scroll.mode }, set: { scroll.set($0) }))
                if scroll.mode == .smartShift {
                    HStack(spacing: 8) {
                        Text("Switches to free-spin at").font(.system(size: 11)).foregroundStyle(.secondary)
                        Slider(value: $scroll.threshold, in: 1...50, step: 1) { editing in
                            if !editing { scroll.set(.smartShift) }
                        }
                        .controlSize(.small)
                    }
                }
            case .noPermission:
                note("Grant Input Monitoring above to control the wheel.")
            case .unsupported:
                note("Found a Logitech device, but it doesn't expose SmartShift over this connection.")
            case .idle where !m.inputMonitoringOK:
                note("Grant Input Monitoring above to control the wheel.")
            case .idle, .searching:
                note("Looking for an MX Master… Quit Logi Options+ if it's running.")
            }
        }
        .padding(.horizontal, 14)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private var sensitivity: some View {
        HStack(spacing: 8) {
            Text("Thumb wheel sensitivity").font(.system(size: 12)).foregroundStyle(.secondary)
            Slider(value: $m.thumbSensitivity, in: 0.5...6).controlSize(.small)
        }
        .padding(.horizontal, 14)
    }
}

// MARK: - Rows

struct MappingRow: View {
    let mapping: Mapping
    let toggle: (Bool) -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: mapping.trigger.symbol).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 16)
            Text(mapping.trigger.title).font(.system(size: 13)).lineLimit(1)
            Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(.tertiary)
            Text(mapping.action.title).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Button(action: delete) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).opacity(hovering ? 1 : 0).help("Delete mapping")
            Toggle("", isOn: Binding(get: { mapping.enabled }, set: toggle))
                .toggleStyle(SlimSwitchStyle()).labelsHidden()
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .opacity(mapping.enabled ? 1 : 0.5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering ? 0.09 : 0)))
        .onHover { hovering = $0 }
    }
}

struct PermRow: View {
    let title: String
    let ok: Bool
    let action: () -> Void
    var body: some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(title).font(.system(size: 13))
            Spacer()
            if !ok {
                Button("Grant…", action: action).buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor)
            }
        }
    }
}

struct Chip: View {
    let title: String
    let selected: Bool
    let live: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if live { Circle().fill(Color.green).frame(width: 5, height: 5) }
                Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(selected ? 0.16 : 0.06)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Add mapping

struct AddMappingView: View {
    @ObservedObject var m: InputManager
    let profileID: UUID
    @Binding var isPresented: Bool
    @State private var kind: Action.Kind = .shortcut
    @State private var system: SystemAction = .missionControl
    @State private var command = ""

    private var valid: Bool {
        guard m.capturedTrigger != nil else { return false }
        switch kind {
        case .shortcut: return m.capturedShortcut != nil
        case .shell: return !command.trimmingCharacters(in: .whitespaces).isEmpty
        default: return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            step("1  When I use…") {
                if let t = m.capturedTrigger {
                    HStack {
                        Label(t.title, systemImage: t.symbol).font(.system(size: 13, weight: .medium))
                        Spacer()
                        link("Change") { m.startLearning(.trigger) }
                    }
                } else if m.learning == .trigger {
                    Label("Listening… press a mouse button, a shortcut with ⌘ ⌥ ⌃ ⇧ or an F-key, or turn the thumb wheel. Esc cancels.",
                          systemImage: "waveform")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    link("Start listening") { m.startLearning(.trigger) }
                }
            }
            step("2  Do…") {
                Picker("", selection: $kind) {
                    ForEach(Action.Kind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden()
                switch kind {
                case .shortcut:
                    HStack {
                        Text(m.capturedShortcut.map { KeyNames.shortcut($0.keyCode, $0.mods) } ?? "Not recorded")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        link(m.learning == .shortcut ? "Press keys…" : "Record") { m.startLearning(.shortcut) }
                    }
                case .system:
                    Picker("", selection: $system) {
                        ForEach(SystemAction.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden()
                case .shell:
                    TextField("e.g. open -a Safari", text: $command)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                case .passthrough:
                    Text("Restores the normal behaviour of this input in this profile.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            HStack {
                link("Cancel") { finish() }
                Spacer()
                Button("Add") { add() }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(valid ? Color.accentColor : Color.secondary.opacity(0.5))
                    .disabled(!valid)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .onAppear { if m.capturedTrigger == nil { m.startLearning(.trigger) } }
        .onChange(of: kind) { _ in if m.learning == .shortcut { m.cancelLearning() } }
        .onDisappear { m.cancelLearning() }
    }

    private func add() {
        guard let t = m.capturedTrigger else { return }
        var a = Action(kind: kind)
        switch kind {
        case .shortcut:
            guard let s = m.capturedShortcut else { return }
            a.keyCode = s.keyCode; a.mods = s.mods
        case .system: a.system = system
        case .shell: a.command = command.trimmingCharacters(in: .whitespaces)
        case .passthrough: break
        }
        m.addMapping(to: profileID, trigger: t, action: a)
        finish()
    }

    private func finish() {
        m.cancelLearning()
        m.capturedTrigger = nil
        m.capturedShortcut = nil
        isPresented = false
    }

    private func step<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func link(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(text, action: action).buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor)
    }
}

// MARK: - Shared pieces (same look as Arranger)

struct MenuRow: View {
    let icon: String?
    let title: String
    var trailing: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 16)
                }
                Text(title).font(.system(size: 13))
                Spacer()
                if let trailing { Text(trailing).font(.system(size: 13)).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering ? 0.09 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Custom switch and segmented control (identical live and in documentation screenshots)

struct SlimSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.22))
                Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).padding(2)
            }
            .frame(width: 30, height: 17)
            .animation(.easeOut(duration: 0.12), value: configuration.isOn)
        }
        .buttonStyle(.plain)
    }
}

struct Segmented<T: Hashable & Identifiable>: View {
    let options: [T]
    let title: (T) -> String
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { opt in
                Button { selection = opt } label: {
                    Text(title(opt)).font(.system(size: 12, weight: selection == opt ? .semibold : .regular))
                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                        .foregroundStyle(selection == opt ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(selection == opt ? Color.accentColor : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)))
        .animation(.easeOut(duration: 0.12), value: selection)
    }
}
