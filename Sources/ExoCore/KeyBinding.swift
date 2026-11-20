// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation

/// A key with modifiers, as written in config.toml: `"ctrl+opt+shift+left"`, `"opt+["`.
/// Keys are physical positions (macOS virtual key codes), named after a US layout.
public struct KeyBinding: Hashable, Sendable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    public let modifiers: Modifiers
    /// The macOS virtual key code (`kVK_…` in Carbon).
    public let keyCode: UInt16
    private let keyName: String

    /// Needs at least one modifier: a bare key would stop typing it anywhere.
    public static func parse(_ text: String) -> KeyBinding? {
        let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = parts.last, let key = keys[name] else { return nil }
        var modifiers: Modifiers = []
        for part in parts.dropLast() {
            switch part {
            case "ctrl", "control": modifiers.insert(.control)
            case "opt", "option", "alt": modifiers.insert(.option)
            case "shift": modifiers.insert(.shift)
            case "cmd", "command": modifiers.insert(.command)
            default: return nil
            }
        }
        guard !modifiers.isEmpty else { return nil }
        return KeyBinding(modifiers: modifiers, keyCode: key.code, keyName: key.display)
    }

    /// A key pressed with modifiers, as the settings window records it; `nil` for a key config.toml
    /// has no name for, or without a modifier.
    public init?(keyCode: UInt16, modifiers: Modifiers) {
        guard !modifiers.isEmpty, let name = Self.names[keyCode], let key = Self.keys[name] else { return nil }
        self.init(modifiers: modifiers, keyCode: keyCode, keyName: key.display)
    }

    private init(modifiers: Modifiers, keyCode: UInt16, keyName: String) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.keyName = keyName
    }

    /// As config.toml writes it: "ctrl+opt+shift+left".
    public var text: String {
        let words = [(Modifiers.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd")]
            .filter { modifiers.contains($0.0) }
            .map(\.1)
        return (words + [Self.names[keyCode] ?? "?"]).joined(separator: "+")
    }

    public var description: String {
        let symbols = [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { modifiers.contains($0.0) }
            .map(\.1)
            .joined()
        return symbols + keyName
    }

    public static func == (lhs: KeyBinding, rhs: KeyBinding) -> Bool {
        lhs.modifiers == rhs.modifiers && lhs.keyCode == rhs.keyCode
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(modifiers.rawValue)
        hasher.combine(keyCode)
    }

    /// Virtual key code → config name, the first spelling where there are several.
    private static let names: [UInt16: String] = {
        let aliases: Set = ["enter", "backspace", "esc"]
        var names: [UInt16: String] = [:]
        for (name, key) in keys where !aliases.contains(name) {
            names[key.code] = name
        }
        return names
    }()

    /// Config name → (virtual key code, how to show it).
    private static let keys: [String: (code: UInt16, display: String)] = {
        var keys: [String: (UInt16, String)] = [
            "left": (0x7B, "←"), "right": (0x7C, "→"), "down": (0x7D, "↓"), "up": (0x7E, "↑"),
            "return": (0x24, "↩"), "enter": (0x24, "↩"), "tab": (0x30, "⇥"), "space": (0x31, "Space"),
            "delete": (0x33, "⌫"), "backspace": (0x33, "⌫"), "forwarddelete": (0x75, "⌦"),
            "escape": (0x35, "⎋"), "esc": (0x35, "⎋"),
            "home": (0x73, "↖"), "end": (0x77, "↘"), "pageup": (0x74, "⇞"), "pagedown": (0x79, "⇟"),
            "[": (0x21, "["), "]": (0x1E, "]"), ".": (0x2F, "."), ",": (0x2B, ","), "=": (0x18, "="),
            "-": (0x1B, "-"), ";": (0x29, ";"), "'": (0x27, "'"), "/": (0x2C, "/"), "\\": (0x2A, "\\"),
            "`": (0x32, "`"),
        ]
        let letters: [(String, UInt16)] = [
            ("a", 0x00), ("s", 0x01), ("d", 0x02), ("f", 0x03), ("h", 0x04), ("g", 0x05), ("z", 0x06),
            ("x", 0x07), ("c", 0x08), ("v", 0x09), ("b", 0x0B), ("q", 0x0C), ("w", 0x0D), ("e", 0x0E),
            ("r", 0x0F), ("y", 0x10), ("t", 0x11), ("o", 0x1F), ("u", 0x20), ("i", 0x22), ("p", 0x23),
            ("l", 0x25), ("j", 0x26), ("k", 0x28), ("n", 0x2D), ("m", 0x2E),
        ]
        for (letter, code) in letters {
            keys[letter] = (code, letter.uppercased())
        }
        let digits: [UInt16] = [0x1D, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]
        for (digit, code) in digits.enumerated() {
            keys[String(digit)] = (code, String(digit))
        }
        let functionKeys: [UInt16] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
        for (index, code) in functionKeys.enumerated() {
            keys["f\(index + 1)"] = (code, "F\(index + 1)")
        }
        return keys
    }()
}

/// The modifier of every default key (DESIGN.md §4). ⌥ suits a US layout; on many others, like
/// German or French ones, ⌥ with a letter or digit types a character (⌥L is @ on a German Mac
/// keyboard), so ⌃⌥ leaves those to the keyboard.
public enum KeyModifier: String, Sendable, CaseIterable {
    case option = "opt"
    case controlOption = "ctrl+opt"

    /// `key`, a default key, with this modifier: ⌥ becomes ⌃⌥, and keys that already add ⌃ or ⌘ to
    /// ⌥ take all three, so no two defaults end up on one key.
    public func applied(to key: String) -> String {
        guard self == .controlOption, let binding = KeyBinding.parse(key), binding.modifiers.contains(.option) else { return key }
        var modifiers = binding.modifiers.union(.control)
        if !binding.modifiers.isDisjoint(with: [.control, .command]) { modifiers.formUnion([.control, .command]) }
        return KeyBinding(keyCode: binding.keyCode, modifiers: modifiers)?.text ?? key
    }
}
