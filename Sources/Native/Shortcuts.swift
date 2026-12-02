import AppKit
import Carbon.HIToolbox
import SwiftUI

enum ClipAction: String, CaseIterable, Identifiable, Codable {
    case toggleWindow, settings, pause, search, save, copy, paste, pin, delete, selectAll, closeWindow, quit
    var id: String { rawValue }
    var title: String {
        switch self {
        case .toggleWindow: return "显示 / 隐藏主窗口"
        case .settings: return "打开设置"
        case .pause: return "暂停 / 恢复记录"
        case .search: return "聚焦搜索"
        case .save: return "保存当前编辑"
        case .copy: return "复制所选记录"
        case .paste: return "粘贴所选记录"
        case .pin: return "置顶 / 取消置顶"
        case .delete: return "删除所选记录"
        case .selectAll: return "全选当前页"
        case .closeWindow: return "关闭当前窗口"
        case .quit: return "退出应用"
        }
    }
    var allowsGlobal: Bool { true }
    static let requested = Notification.Name("Clip.actionRequested")
}

struct ClipKey: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let key: String
    static let allowedModifiers = UInt32(cmdKey | controlKey | optionKey | shiftKey)
    init(code: UInt32, modifiers: UInt32, key: String) {
        self.code = code; self.modifiers = modifiers & Self.allowedModifiers; self.key = key
    }
    init(_ event: NSEvent) {
        var mods: UInt32 = 0
        if event.modifierFlags.contains(.command) { mods |= UInt32(cmdKey) }
        if event.modifierFlags.contains(.control) { mods |= UInt32(controlKey) }
        if event.modifierFlags.contains(.option) { mods |= UInt32(optionKey) }
        if event.modifierFlags.contains(.shift) { mods |= UInt32(shiftKey) }
        self.init(code: UInt32(event.keyCode), modifiers: mods,
                  key: Self.named[UInt32(event.keyCode)] ?? (event.charactersIgnoringModifiers ?? "").uppercased())
    }
    /// Keys shown by name: one table for a recorded key's label and for a chord written out as text.
    static let named: [UInt32: String] = [
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"]
    /// The printable keys by their position on the US layout (the key code is a position, not a character).
    static let printable: [String: UInt32] = [
        "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13, "E": 14, "R": 15,
        "Y": 16, "T": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "O": 31, "U": 32, "[": 33, "I": 34, "P": 35, "L": 37, "J": 38, "'": 39, "K": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "N": 45, "M": 46, ".": 47, "`": 50]
    private static let modifierNames: [String: Int] = [
        "⌘": cmdKey, "cmd": cmdKey, "command": cmdKey, "⌃": controlKey, "ctrl": controlKey, "control": controlKey,
        "⌥": optionKey, "opt": optionKey, "option": optionKey, "alt": optionKey, "⇧": shiftKey, "shift": shiftKey]
    private static let keyAliases: [String: String] = ["ENTER": "RETURN", "ESCAPE": "ESC", "BACKSPACE": "DELETE",
                                                       "LEFT": "←", "RIGHT": "→", "DOWN": "↓", "UP": "↑"]
    /// A chord written out, for a caller that names the keys instead of pressing them (`clip shortcut set`):
    /// the label form `list` prints ("⌃⇧⌘V", "⌘,") or names joined by "+" ("ctrl+shift+cmd+v", "opt+cmd+space", "ctrl+f5").
    /// nil for an unknown key or modifier name. What may be bound is still decided by `validationError`.
    init?(parsing text: String) {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        var mods = 0
        while let first = rest.first, let flag = Self.modifierNames[String(first)] { mods |= flag; rest = rest.dropFirst() }
        if rest.count > 1, rest.first == "+" { rest = rest.dropFirst() }
        var parts = rest.count > 1 ? rest.split(separator: "+", omittingEmptySubsequences: false).map(String.init) : [String(rest)]
        guard let last = parts.popLast(), !last.isEmpty else { return nil }
        for name in parts {
            guard let flag = Self.modifierNames[name.lowercased()] else { return nil }
            mods |= flag
        }
        let upper = last.uppercased(), wanted = Self.keyAliases[upper] ?? upper
        if let code = Self.named.first(where: { $0.value.uppercased() == wanted })?.key {
            self.init(code: code, modifiers: UInt32(mods), key: Self.named[code] ?? wanted)
        } else if let code = Self.printable[wanted] {
            self.init(code: code, modifiers: UInt32(mods), key: wanted)
        } else { return nil }
    }
    var label: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }
    func matches(_ other: ClipKey) -> Bool { code == other.code && modifiers == other.modifiers }
    var isStandardCopy: Bool { code == 8 && modifiers == UInt32(cmdKey) }
    var validationError: String? {
        guard code < 128, !key.isEmpty, modifiers & ~Self.allowedModifiers == 0 else { return "无法识别这个组合，请重新录制。" }
        guard modifiers & UInt32(cmdKey | controlKey | optionKey) != 0 else { return "请至少包含 ⌘、⌃ 或 ⌥，避免影响正常输入。" }
        if code == 9 && modifiers == UInt32(cmdKey | shiftKey) { return "⌘⇧V 已用于你的 Keyboard Maestro 操作，请换一个组合。" }
        if modifiers == UInt32(cmdKey), [0, 6, 7, 8, 9].contains(code) { return "请保留系统的全选、撤销、剪切、复制与粘贴组合。" }
        return nil
    }
}

struct ClipBinding: Codable, Equatable {
    enum Scope: String, Codable, CaseIterable { case application, global }
    let chord: ClipKey
    let scope: Scope
}

@MainActor
protocol ClipKeyRegistration: AnyObject {
    var onPress: ((UInt32) -> Void)? { get set }
    func register(_ chord: ClipKey, id: UInt32) -> OSStatus
    func unregister(_ id: UInt32)
}

@MainActor
final class CarbonClipKeys: ClipKeyRegistration {
    var onPress: ((UInt32) -> Void)?
    private var handler: EventHandlerRef?
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private static let signature: OSType = 0x434C_4950

    func register(_ chord: ClipKey, id: UInt32) -> OSStatus {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyPressed))
            let rc = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let rc = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard rc == noErr, key.signature == 0x434C_4950 else { return OSStatus(eventNotHandledErr) }
                let center = Unmanaged<CarbonClipKeys>.fromOpaque(context).takeUnretainedValue()
                let id = key.id
                MainActor.assumeIsolated { center.onPress?(id) }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard rc == noErr else { return rc }
        }
        var ref: EventHotKeyRef?
        let rc = RegisterEventHotKey(chord.code, chord.modifiers, EventHotKeyID(signature: Self.signature, id: id),
                                    GetApplicationEventTarget(), 0, &ref)
        if rc == noErr, let ref { refs[id] = ref }
        return rc
    }
    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        if refs.isEmpty, let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}

@MainActor
final class ClipShortcuts: ObservableObject {
    static let defaultBindings: [String: ClipBinding] = [:]
    static let storageKey = "shortcuts.v1"
    @Published private(set) var bindings: [String: ClipBinding]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var recording = false
    @Published private(set) var recordingAction: ClipAction?
    private let defaults: UserDefaults
    private let backend: ClipKeyRegistration
    private let perform: (ClipAction) -> Void
    private var live: [String: UInt32] = [:]
    private var serial: UInt32 = 0
    private var monitor: Any?
    private let monitorsEnabled: Bool

    init(defaults: UserDefaults = AppPreferences.defaults, backend: ClipKeyRegistration? = nil,
         monitorsEnabled: Bool = true, perform: @escaping (ClipAction) -> Void) {
        self.defaults = defaults; self.backend = backend ?? CarbonClipKeys(); self.perform = perform; self.monitorsEnabled = monitorsEnabled
        if let data = defaults.data(forKey: Self.storageKey) {
            do { bindings = try JSONDecoder().decode([String: ClipBinding].self, from: data) }
            catch { bindings = Self.defaultBindings; errors["load"] = "快捷键配置无法读取，未注册任何快捷键。请重新设置。" }
        } else { bindings = Self.defaultBindings }
        self.backend.onPress = { [weak self] id in
            guard let self, !self.recording, let raw = self.live.first(where: { $0.value == id })?.key,
                  let action = ClipAction(rawValue: raw) else { return }
            self.perform(action)
        }
        resume()
    }

    func binding(_ action: ClipAction) -> ClipBinding? { bindings[action.rawValue] }
    /// A global key the system accepted and that is live right now (not suspended for recording).
    func isRegistered(_ action: ClipAction) -> Bool { live[action.rawValue] != nil }
    func reload() {
        let restored: [String: ClipBinding]
        if let data = defaults.data(forKey: Self.storageKey) {
            guard let value = try? JSONDecoder().decode([String: ClipBinding].self, from: data) else { errors["load"] = "快捷键配置无法读取，原绑定保留。"; return }
            restored = value
        } else { restored = Self.defaultBindings }
        guard restored != bindings else { return }
        suspend(); bindings = restored; errors = [:]; resume()
    }
    func status(_ action: ClipAction) -> String {
        if let error = errors[action.rawValue] { return error }
        guard let b = binding(action) else { return action == .copy ? "标准拷贝：选中文字优先，否则复制所选记录" : "未设置" }
        return b.scope == .global ? "已启用 · 全局" : "已启用 · 仅 Clip 内"
    }
    private func invalid(_ action: ClipAction, _ binding: ClipBinding) -> String? { refusal(action, binding)?.message }
    /// Why `set` would refuse this binding, without storing or registering anything; `holder` is the action (raw value)
    /// that already has the chord when that is the reason. The order is the window's: the chord itself, then duplicates.
    func refusal(_ action: ClipAction, _ binding: ClipBinding) -> (message: String, holder: String?)? {
        if !(action == .copy && binding.scope == .application && binding.chord.isStandardCopy),
           let error = binding.chord.validationError { return (error, nil) }
        if binding.scope == .global && !action.allowsGlobal { return ("此操作只能在 Clip 窗口内使用。", nil) }
        if let duplicate = bindings.first(where: { $0.key != action.rawValue && $0.value.chord.matches(binding.chord) }) {
            return ("已用于「\(ClipAction(rawValue: duplicate.key)?.title ?? duplicate.key)」，请先清除原绑定。", duplicate.key)
        }
        return nil
    }
    @discardableResult
    func set(_ action: ClipAction, to binding: ClipBinding?) -> Bool {
        if let binding, let error = invalid(action, binding) { errors[action.rawValue] = error; return false }
        if bindings[action.rawValue] == binding,
           binding?.scope != .global || live[action.rawValue] != nil {
            errors[action.rawValue] = nil
            return true
        }
        var newID: UInt32?
        if let binding, binding.scope == .global, !recording {
            serial += 1
            let rc = backend.register(binding.chord, id: serial)
            guard rc == noErr else { errors[action.rawValue] = "未启用：系统拒绝注册（\(rc)）；原绑定保留。"; return false }
            newID = serial
        }
        if let old = live.removeValue(forKey: action.rawValue) { backend.unregister(old) }
        if let newID { live[action.rawValue] = newID }
        bindings[action.rawValue] = binding
        errors[action.rawValue] = nil
        // All fields are primitive Codable values; persistence never invents a default binding.
        if let data = try? JSONEncoder().encode(bindings) { defaults.set(data, forKey: Self.storageKey) }
        refreshMonitor()
        return true
    }
    func clearAll() {
        suspend(); recording = false; recordingAction = nil; bindings = Self.defaultBindings; errors = [:]
        defaults.removeObject(forKey: Self.storageKey)
    }
    func beginRecording(action: ClipAction? = nil) { recording = true; recordingAction = action; suspend() }
    func endRecording() { guard recording else { return }; recording = false; recordingAction = nil; resume() }
    func suspend() {
        for id in live.values { backend.unregister(id) }; live = [:]
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }
    private func resume() {
        guard !recording else { return }
        for action in ClipAction.allCases {
            guard let binding = binding(action) else { continue }
            if let error = invalid(action, binding) { errors[action.rawValue] = error; continue }
            if binding.scope == .global {
                serial += 1
                let rc = backend.register(binding.chord, id: serial)
                if rc == noErr { live[action.rawValue] = serial; errors[action.rawValue] = nil }
                else { errors[action.rawValue] = "未启用：系统拒绝注册（\(rc)）。可重新录制或清除。" }
            }
        }
        refreshMonitor()
    }
    @discardableResult
    func handleLocal(_ chord: ClipKey, isRepeat: Bool = false) -> Bool {
        guard !recording, !isRepeat, let action = ClipAction.allCases.first(where: {
            guard let b = binding($0), b.scope == .application, invalid($0, b) == nil else { return false }
            return b.chord.matches(chord)
        }) else { return false }
        perform(action); return true
    }
    private func refreshMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard monitorsEnabled, !recording, bindings.values.contains(where: { $0.scope == .application }) else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard NSApp.isActive, NSApp.keyWindow != nil else { return false }
                return self?.handleLocal(ClipKey(event), isRepeat: event.isARepeat) == true
            }
            return handled ? nil : event
        }
    }
}

#if !APP_STORE
/// 「配置与更新…」→ 菜单栏 →「弹出菜单栏面板」: the one global key that comes with a default (⌃⌥V). The key itself is the
/// shared `MenuBarHotKey`; this is what Clip adds: which defaults it lives in, the name `clip shortcut` uses for it,
/// following a change another process stored, and what the running app reports about it.
@MainActor
enum ClipPanelKey {
    /// Beside the ClipAction names in `clip shortcut set|clear`.
    nonisolated static let name = "menuBarPanel"
    nonisolated static let title = "弹出菜单栏面板"
    nonisolated static let defaultLabel = "⌃⌥V"
    /// The binding the running app last handed to the system.
    private static var applied: MenuBarHotKey.Chord?

    /// The chord as `MenuBarHotKey.chord` reads it: nothing stored means the default, "" means it was cleared.
    static func chord(_ defaults: UserDefaults) -> MenuBarHotKey.Chord? {
        guard let text = defaults.string(forKey: MenuBarHotKey.bindingKey) else { return MenuBarHotKey.Chord(defaultLabel) }
        return text.isEmpty ? nil : MenuBarHotKey.Chord(text)
    }
    /// The running app only: registers the key and gives the shared window its row.
    static func install() {
        applied = MenuBarHotKey.install(default: defaultLabel, defaults: AppPreferences.defaults).chord
    }
    /// `clip shortcut set|clear menuBarPanel` stored another binding: register it (the shared window's row follows).
    /// An unchanged binding is left alone, so other preference changes never drop and retake the key.
    static func follow() {
        guard let hotKey = MenuBarHotKey.shared, hotKey.chord != applied else { return }
        applied = hotKey.chord
        hotKey.register()
    }
    /// What only this process knows, for `clip shortcut list`. nil when this process installed no key.
    static func report() -> ClipRuntimeState.Shortcut? {
        guard let hotKey = MenuBarHotKey.shared else { return nil }
        guard let chord = hotKey.chord else { return .init(keys: "", registered: false, status: "未设置") }
        // The row's reason follows the interface language; what `clip` prints does not, so it is the row's Chinese sentence.
        let refused = chord.isUsable ? "\(chord.label) 已被别的 App 或系统占用，请换一个组合。" : "请用 ⌘、⌃ 或 ⌥ 加字母、数字或 F 键。"
        return .init(keys: chord.label, registered: hotKey.error == nil, status: hotKey.error == nil ? "已启用 · 全局" : refused)
    }
}
#endif

private struct KeyCapture: NSViewRepresentable {
    let active: Bool
    let captured: (ClipKey?) -> Void
    func makeNSView(context: Context) -> CaptureView { CaptureView() }
    static func dismantleNSView(_ view: CaptureView, coordinator: ()) { view.active = false }
    func updateNSView(_ view: CaptureView, context: Context) {
        view.captured = captured; view.active = active
        if active, view.window?.firstResponder !== view {
            DispatchQueue.main.async { if view.active { view.window?.makeFirstResponder(view) } }
        }
    }
    final class CaptureView: NSView {
        private var monitor: Any?
        var active = false {
            didSet {
                guard active != oldValue else { return }
                if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
                if active {
                    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                        let handled = MainActor.assumeIsolated {
                            guard let self, self.active, self.window?.isKeyWindow == true else { return false }
                            self.keyDown(with: event); return true
                        }
                        return handled ? nil : event
                    }
                }
            }
        }
        var captured: ((ClipKey?) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            guard active else { super.keyDown(with: event); return }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            captured?(event.keyCode == 53 && flags.isEmpty ? nil : ClipKey(event))
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard active else { return false }; keyDown(with: event); return true
        }
        override func resignFirstResponder() -> Bool {
            if active { captured?(nil) }
            return super.resignFirstResponder()
        }
    }
}

struct ShortcutSettingsPane: View {
    @ObservedObject var center: ClipShortcuts
    var body: some View {
        Form {
            Section {
                Text("自定义快捷键由你选择，默认不绑定全局键。").font(.headline)
                Text("⌘C 在 Clip 内复制所选内容，支持多选。每项都可选择「仅 Clip 内」或「全局」；全局操作使用 Clip 中保留的选择。点击录制后按组合键，Esc 取消。")
                    .font(.callout).foregroundStyle(.secondary)
                if let error = center.errors["load"] { Text(L10n.display(error)).foregroundStyle(.red) }
            }
            Section("应用操作") {
                ForEach(ClipAction.allCases) { action in ShortcutRow(center: center, action: action) }
            }
            Section {
                Button("清除所有快捷键") { center.clearAll() }.disabled(center.bindings.isEmpty)
                Text("文本框沿用 macOS 的复制、粘贴等编辑操作；这里不会替你注册任何全局默认键。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onDisappear { center.endRecording() }
    }
}

private struct ShortcutRow: View {
    @ObservedObject var center: ClipShortcuts
    let action: ClipAction
    private var capturing: Bool { center.recordingAction == action }
    @State private var scope: ClipBinding.Scope = .application
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L10n.display(action.title))
                Spacer()
                if action.allowsGlobal {
                    Picker("作用范围", selection: $scope) {
                        Text("仅 Clip 内").tag(ClipBinding.Scope.application)
                        Text("全局").tag(ClipBinding.Scope.global)
                    }.labelsHidden().frame(width: 105)
                    .accessibilityIdentifier("shortcut.scope." + action.rawValue)
                    .onChange(of: scope) { _, value in
                        if let binding = center.binding(action), binding.scope != value {
                            if !center.set(action, to: ClipBinding(chord: binding.chord, scope: value)) { scope = binding.scope }
                        }
                    }
                }
                Button(capturing ? String(localized: "按下组合键…") : center.binding(action)?.chord.label ?? (action == .copy ? "⌘C" : String(localized: "点击录制"))) {
                    if capturing { stop(nil) } else { center.beginRecording(action: action) }
                }.frame(width: 130).accessibilityIdentifier("shortcut.\(action.rawValue)")
                    .background(KeyCapture(active: capturing, captured: stop).frame(width: 1, height: 1))
                Button { _ = center.set(action, to: nil); if capturing { stop(nil) } } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.plain).help("清除绑定").disabled(center.binding(action) == nil)
                    .accessibilityIdentifier("shortcut.clear." + action.rawValue)
            }
            Text(L10n.display(center.status(action))).font(.caption)
                .foregroundStyle(center.errors[action.rawValue] == nil ? Color.secondary : .red)
        }
        .onAppear { scope = center.binding(action)?.scope ?? .application }
        // The stored binding changed while this row is on screen (`clip shortcut scope|set|clear`, a configuration
        // import, another window): the picker shows what is stored, as a window opened now would.
        .onChange(of: center.binding(action)?.scope) { _, stored in scope = stored ?? .application }
        .onDisappear { if capturing { stop(nil) } }
    }
    private func stop(_ chord: ClipKey?) {
        guard center.recordingAction == action else { return }
        center.endRecording()
        if let chord { _ = center.set(action, to: ClipBinding(chord: chord, scope: scope)) }
    }
}
