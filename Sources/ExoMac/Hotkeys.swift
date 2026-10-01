// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Carbon
import ExoCore
import Foundation

/// A key plus Carbon modifier flags (`optionKey`, `shiftKey`, `controlKey`, `cmdKey`).
public struct KeyCombo: Hashable, Sendable, CustomStringConvertible {
    public let keyCode: UInt32
    public let modifiers: UInt32

    public init(_ keyCode: Int, _ modifiers: Int) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers)
    }

    public init(_ binding: KeyBinding) {
        let flags: [(KeyBinding.Modifiers, Int)] = [
            (.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey),
        ]
        let modifiers = flags.filter { binding.modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 }
        self.init(Int(binding.keyCode), modifiers)
    }

    public var description: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }
            .map(\.1)
            .joined()
        return symbols + (Self.keyNames[Int(keyCode)] ?? "key \(keyCode)")
    }

    private static let keyNames: [Int: String] = [
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_ANSI_Period: ".", kVK_ANSI_Comma: ",", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Equal: "=", kVK_ANSI_Minus: "-", kVK_ANSI_F: "F", kVK_ANSI_R: "R", kVK_ANSI_B: "B",
    ]
}

/// Global hotkeys through Carbon's `RegisterEventHotKey`, which needs no permission (DESIGN.md §4).
@MainActor
public final class HotkeyCenter {
    private var handler: EventHandlerRef?
    private var hotkeys: [UInt32: (ref: EventHotKeyRef?, action: @MainActor () -> Void)] = [:]
    private var nextID: UInt32 = 1
    private static let signature: OSType = 0x6578_6F77 // "exow"

    public init() {}

    /// Returns false when macOS refuses the combination, for example because another app holds it.
    @discardableResult
    public func register(_ combo: KeyCombo, action: @escaping @MainActor () -> Void) -> Bool {
        add(combo, action: action) != nil
    }

    /// Like `register`, returning an ID that `remove` takes: for keys that only work for a moment,
    /// like Esc while the switcher is open.
    public func add(_ combo: KeyCombo, action: @escaping @MainActor () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode, combo.modifiers, EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &ref
        )
        guard status == noErr else { return nil }
        hotkeys[id] = (ref, action)
        return id
    }

    public func remove(_ id: UInt32) {
        if let ref = hotkeys.removeValue(forKey: id)?.ref { UnregisterEventHotKey(ref) }
    }

    public func unregisterAll() {
        for hotkey in hotkeys.values {
            if let ref = hotkey.ref { UnregisterEventHotKey(ref) }
        }
        hotkeys.removeAll()
    }

    fileprivate func fire(_ id: UInt32) {
        hotkeys[id]?.action()
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(), hotkeyEventHandler, 1, &spec,
            Unmanaged.passUnretained(self).toOpaque(), &handler
        )
    }
}

/// Carbon delivers hotkey events on the main thread.
private func hotkeyEventHandler(
    _: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotkeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID
    )
    guard status == noErr else { return status }
    let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated { center.fire(hotkeyID.id) }
    return noErr
}
