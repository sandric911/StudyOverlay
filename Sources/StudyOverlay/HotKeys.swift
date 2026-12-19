import Carbon.HIToolbox
import SwiftUI

enum HotAction: String, CaseIterable, Codable {
    case request, toggle, settings
}

struct Shortcut: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32

    static func standard(_ action: HotAction) -> Shortcut {
        let controlOption = UInt32(controlKey | optionKey)
        switch action {
        case .request: return Shortcut(keyCode: UInt32(kVK_Space), modifiers: controlOption)
        case .toggle: return Shortcut(keyCode: UInt32(kVK_F6), modifiers: 0)
        case .settings: return Shortcut(keyCode: UInt32(kVK_ANSI_Comma), modifiers: controlOption)
        }
    }

    var label: String {
        var prefix = ""
        if modifiers & UInt32(controlKey) != 0 { prefix += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { prefix += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { prefix += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { prefix += "⌘" }
        return prefix + (Self.keys[keyCode] ?? "Код \(keyCode)")
    }

    fileprivate var valid: Bool {
        let mask = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        return Self.keys[keyCode] != nil && modifiers & ~mask == 0
            && (modifiers != 0 || Self.functions.contains(Int(keyCode)))
    }

    private static let functions = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]

    // Carbon registers physical keys. Use stable ANSI legends across input sources.
    private static let keys: [UInt32: String] = {
        var names: [UInt32: String] = [
            48: "⇥", 49: "Space", 50: "`", 51: "⌫", 65: "Num .", 67: "Num ×",
            69: "Num +", 71: "Clear", 75: "Num /", 76: "⌤", 78: "Num −", 81: "Num =",
            91: "Num 8", 92: "Num 9", 93: "¥", 94: "_", 95: "Num ,", 114: "Help",
            115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        for (code, key) in "ASDFHGZXCV§BQWERYT123465=97-80]OU[IP↩LJ'K;\\,/NM.".enumerated() {
            names[UInt32(code)] = String(key)
        }
        for i in 0...7 { names[UInt32(82 + i)] = "Num \(i)" }
        for (i, code) in functions.enumerated() { names[UInt32(code)] = "F\(i + 1)" }
        return names
    }()
}

@MainActor
final class HotKeys {
    private struct Registration {
        let shortcut: Shortcut
        let id: UInt32
        let ref: EventHotKeyRef
    }

    private let onAction: (HotAction) -> Void
    private var handler: EventHandlerRef?
    private var registrations: [HotAction: Registration] = [:]
    private var nextID: UInt32 = 0
    private let signature: OSType = 0x53744F76 // StOv

    init(onAction: @escaping (HotAction) -> Void) {
        self.onAction = onAction
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                let owner = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
                guard key.signature == owner.signature,
                      let action = owner.registrations.first(where: { $0.value.id == key.id })?.key
                else { return OSStatus(eventNotHandledErr) }
                owner.onAction(action)
                return noErr
            }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    deinit {
        for registration in registrations.values { UnregisterEventHotKey(registration.ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    @discardableResult
    func apply(_ bindings: [HotAction: Shortcut]) -> [HotAction: String] {
        // Release changed keys before registering any replacements, including swaps.
        for (action, registration) in registrations where bindings[action] != registration.shortcut {
            UnregisterEventHotKey(registration.ref)
            registrations.removeValue(forKey: action)
        }

        var errors: [HotAction: String] = [:]
        for action in HotAction.allCases {
            guard let key = bindings[action], registrations[action] == nil else { continue }
            guard handler != nil else {
                errors[action] = "Не удалось подключить обработчик горячих клавиш."
                continue
            }
            guard key.valid else {
                errors[action] = "Выберите F1–F20 или сочетание с модификатором."
                continue
            }
            if registrations.values.contains(where: { $0.shortcut == key }) {
                errors[action] = "\(key.label) уже назначено другому действию."
                continue
            }
            nextID &+= 1
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature, id: nextID)
            let status = RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(),
                                             UInt32(kEventHotKeyExclusive), &ref)
            if status == noErr, let ref {
                registrations[action] = Registration(shortcut: key, id: nextID, ref: ref)
            } else if status == eventHotKeyExistsErr {
                errors[action] = "\(key.label) уже занято. Выберите другое сочетание."
            } else {
                errors[action] = "macOS не приняла \(key.label) (код \(status))."
            }
        }
        return errors
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: Shortcut
    var onRecording: (Bool) -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = RecordingButton()
        button.bezelStyle = .rounded
        button.target = button
        button.action = #selector(RecordingButton.toggleRecording)
        button.toolTip = "Нажмите для записи. Esc отменяет запись."
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        guard let button = nsView as? RecordingButton else { return }
        button.shortcut = shortcut
        button.onRecording = onRecording
        button.onChange = { shortcut = $0 }
        button.isEnabled = context.environment.isEnabled
        if !button.recording { button.title = shortcut.label }
    }

    static func dismantleNSView(_ nsView: NSButton, coordinator: ()) {
        (nsView as? RecordingButton)?.stop()
    }
}

private final class RecordingButton: NSButton {
    var shortcut = Shortcut.standard(.request)
    var onRecording: ((Bool) -> Void)?
    var onChange: ((Shortcut) -> Void)?
    private var monitor: Any?
    var recording: Bool { monitor != nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 142, height: super.intrinsicContentSize.height)
    }

    @objc func toggleRecording() {
        if recording { stop(); return }
        guard let window else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, self.recording else { return event }
            guard event.window === self.window, self.window?.isKeyWindow == true else {
                self.stop()
                return event
            }
            if event.type != .keyDown {
                if !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.stop() }
                return event
            }
            if !event.isARepeat { self.record(event) }
            return nil
        }
        guard recording else { return }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(focusLost(_:)), name: name, object: window)
        }
        title = "Нажмите клавиши"
        onRecording?(true)
    }

    private func record(_ event: NSEvent) {
        if event.keyCode == kVK_Escape { stop(); return }
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        let key = Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers)
        guard key.valid else {
            title = "F1–F20 или ⌃ + …"
            NSSound.beep()
            return
        }
        shortcut = key
        onChange?(key)
        stop()
    }

    @objc private func focusLost(_ notification: Notification) {
        stop()
    }

    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        title = shortcut.label
        onRecording?(false)
    }
}
