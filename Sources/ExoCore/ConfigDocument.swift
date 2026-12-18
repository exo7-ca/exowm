// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation

/// config.toml as written, for the settings window (DESIGN.md §6.9): each setting `nil` while it's left
/// at its default (commented out), and values kept as they are even where exowm can't use them. Writing
/// one back gives the starter file's layout: every setting with its explanation, the ones set uncommented.
public struct ConfigDocument: Equatable, Sendable {
    public var gap: Double?
    public var outerGap: Double?
    public var widthPresets: [Double]?
    public var defaultWidth: Double?
    public var maxWindowsPerColumn: Int?
    /// "minimal" or "center".
    public var reveal: String?
    public var wrapFocus: Bool?
    public var circular: Bool?
    public var comfortableWidth: Double?
    /// "fill" or "keep".
    public var singleWindow: String?
    public var presentationWidth: Double?

    public var animationEnabled: Bool?
    public var stiffness: Double?
    public var dampingRatio: Double?

    public var borderEnabled: Bool?
    public var borderWidth: Double?
    /// "#RRGGBB" or "#RRGGBBAA".
    public var borderColor: String?

    public var workspaceCount: Int?
    public var followSentWindows: Bool?
    /// By workspace number as written, "1" to "9".
    public var workspaceLabels: [String: String] = [:]

    public var checkForUpdates: Bool?

    /// "opt" or "ctrl+opt": the modifier of every default key.
    public var keyModifier: String?
    /// Command name to key, as written: "opt+left", or "none".
    public var keys: [String: String] = [:]
    public var rules: [Rule] = []

    public struct Rule: Equatable, Sendable {
        public var bundleID: String?
        public var app: String?
        public var title: String?
        public var role: String?
        public var subrole: String?
        public var float: Bool?
        public var width: Double?
        /// As written: `workspace = 3` and `workspace = "3"` both work.
        public var workspace: String?

        public init(
            bundleID: String? = nil, app: String? = nil, title: String? = nil, role: String? = nil, subrole: String? = nil,
            float: Bool? = nil, width: Double? = nil, workspace: String? = nil
        ) {
            self.bundleID = bundleID
            self.app = app
            self.title = title
            self.role = role
            self.subrole = subrole
            self.float = float
            self.width = width
            self.workspace = workspace
        }
    }

    public init() {}

    /// What exowm writes the first time it runs: nothing set but two rules, Finder and System
    /// Settings floating (DESIGN.md §3.8).
    public static var starter: ConfigDocument {
        var document = ConfigDocument()
        document.rules = [
            Rule(bundleID: "com.apple.finder", float: true),
            Rule(bundleID: "com.apple.systempreferences", float: true),
        ]
        return document
    }

    /// Whether writing this document in place of `text` loses nothing, give or take spacing: every
    /// line of `text` is in what's written, in the same order. A file written by an older exowm,
    /// before a setting was added, is one; a file with comments of your own isn't.
    public func isWritten(as text: String) -> Bool {
        var written = Self.significant(toml)[...]
        for line in Self.significant(text) {
            guard let found = written.firstIndex(of: line) else { return false }
            written = written[(found + 1)...]
        }
        return true
    }

    private static func significant(_ text: String) -> [String] {
        text.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
    }

    // MARK: Writing

    public var toml: String {
        var lines = [
            "# exowm configuration. Changes apply as soon as you save, here or in exowm's settings.",
            "# Every setting is optional: a commented-out line shows the default.",
            "",
            "[layout]",
            setting("gap", gap.map(Self.number), default: "16", "between columns, and at the screen edges"),
            setting("outer_gap", outerGap.map(Self.number), default: "0", "extra margin at the screen edges"),
            setting("width_presets", widthPresets.map(Self.list), default: "[0.3333, 0.5, 0.6667]", "what ⌥. and ⌥, cycle through"),
            setting("default_width", defaultWidth.map(Self.number), default: "0.5", "width of new columns"),
            setting("max_windows_per_column", maxWindowsPerColumn.map(String.init), default: "3", nil),
            setting("reveal", reveal.map(Self.quoted), default: "\"minimal\"", "\"minimal\" scrolls as little as possible, \"center\" centres"),
            setting("wrap_focus", wrapFocus.map(String.init), default: "true", "focus wraps from the last column to the first"),
            setting("circular", circular.map(String.init), default: "true", "a strip wider than the screen is a ring: no scrolling back to the start"),
            setting("single_window", singleWindow.map(Self.quoted), default: "\"fill\"", "a lone window fills the screen (\"fill\"), or not (\"keep\")"),
            setting("presentation_width", presentationWidth.map(Self.number), default: "0.6667", "the window ⌥V shows alone, in the middle"),
            setting("comfortable_width", comfortableWidth.map(Self.number), default: "1200", "in points: the narrowest ⌃⌥B makes a column at the default width"),
            "",
            "[animation]",
            setting("enabled", animationEnabled.map(String.init), default: "true", "macOS \"Reduce motion\" turns animations off too"),
            setting("stiffness", stiffness.map(Self.number), default: "800", "higher is faster"),
            setting("damping_ratio", dampingRatio.map(Self.number), default: "1.0", "1 stops without overshooting; lower bounces"),
            "",
            "[border]",
            setting("enabled", borderEnabled.map(String.init), default: "true", "a ring around the focused window"),
            setting("width", borderWidth.map(Self.number), default: "5", "drawn in the gap around the window"),
            setting("color", borderColor.map(Self.quoted), default: "\"#0091FF\"", "\"#RRGGBB\", or \"#RRGGBBAA\" with opacity"),
            "",
            "[workspaces]",
            setting("count", workspaceCount.map(String.init), default: "9", "how many of workspaces 1-9 the keys and menu offer"),
            setting("follow", followSentWindows.map(String.init), default: "true", "sending a window to another workspace takes you there with it"),
            "",
            "[workspaces.labels]",
        ]
        if workspaceLabels.isEmpty {
            lines.append(setting("\"6\"", nil, default: "\"❤️\"", "shown in the menu bar instead of the number"))
        } else {
            let numbered = workspaceLabels.sorted { (Int($0.key) ?? .max, $0.key) < (Int($1.key) ?? .max, $1.key) }
            lines += numbered.map { "\(Self.quoted($0.key)) = \(Self.quoted($0.value))" }
        }
        lines += [
            "",
            "[updates]",
            setting("check", checkForUpdates.map(String.init), default: "true", "look for a new release on GitHub once a day"),
            "",
            "[keys]",
            "# \"command\" = \"modifiers+key\", with modifiers ctrl, opt, shift and cmd.",
            "# Keys: letters, digits, left, right, up, down, [ ] . , = - ; ' / \\ `, return, tab, space,",
            "# escape, delete, home, end, pageup, pagedown, f1-f12. \"none\" turns a command's key off.",
        ]
        lines.append(setting("modifier", keyModifier.map(Self.quoted), default: "\"opt\"", "for every default key; \"ctrl+opt\" if ⌥ types characters on your keyboard"))
        lines += keyLines
        lines += [
            "",
            "# Rules match windows by bundle_id, app (name), title (a regular expression), role or subrole.",
            "# float = true leaves a window alone; float = false tiles one exowm would float; width = 0.5",
            "# sets the width of its new column; workspace = 3 puts it on workspace 3. When several rules",
            "# match, later ones win. \"List Windows\" in the menu shows each window's bundle_id.",
        ]
        for rule in rules {
            lines += ["", "[[rules]]"]
            lines += [
                rule.bundleID.map { "bundle_id = \(Self.quoted($0))" },
                rule.app.map { "app = \(Self.quoted($0))" },
                rule.title.map { "title = \(Self.quoted($0))" },
                rule.role.map { "role = \(Self.quoted($0))" },
                rule.subrole.map { "subrole = \(Self.quoted($0))" },
                rule.float.map { "float = \($0)" },
                rule.width.map { "width = \(Self.number($0))" },
                rule.workspace.map { "workspace = \(Int($0).map(String.init) ?? Self.quoted($0))" },
            ].compactMap(\.self)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Every command in the catalog's order, then any other names the file has.
    private var keyLines: [String] {
        let entries = CommandCatalog.entries
        let modifier = keyModifier.flatMap(KeyModifier.init(rawValue:)) ?? .option
        let width = entries.map { $0.name.count + ($0.defaultKey(modifier) ?? "none").count }.max() ?? 0
        let lines = entries.map { entry in
            let key = keys[entry.name] ?? entry.defaultKey(modifier) ?? "none"
            let prefix = keys[entry.name] == nil ? "# " : ""
            let assignment = "\(prefix)\(Self.quoted(entry.name)) = \(Self.quoted(key))"
            let padding = String(repeating: " ", count: max(width - entry.name.count - key.count + 2 + 2 - prefix.count, 2))
            return assignment + padding + "# " + entry.summary + (entry.defaultKey == nil ? " (no key by default)" : "")
        }
        let known = Set(entries.map(\.name))
        let others = keys.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }
        return lines + others.map { "\(Self.quoted($0.key)) = \(Self.quoted($0.value))" }
    }

    /// `name = value` if set, else the default commented out, with the explanation lined up after it.
    private func setting(_ name: String, _ value: String?, default defaultValue: String, _ comment: String?) -> String {
        let assignment = value.map { "\(name) = \($0)" } ?? "# \(name) = \(defaultValue)"
        guard let comment else { return assignment }
        return assignment.padding(toLength: max(assignment.count + 2, 44), withPad: " ", startingAt: 0) + "# " + comment
    }

    /// Whole numbers without a fraction, others to four places at most: 8, 0.5, 0.3333.
    static func number(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    private static func list(_ values: [Double]) -> String {
        "[" + values.map(number).joined(separator: ", ") + "]"
    }

    /// A TOML basic string.
    static func quoted(_ text: String) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": escaped += "\\\""
            case "\\": escaped += "\\\\"
            case "\n": escaped += "\\n"
            case "\t": escaped += "\\t"
            case "\r": escaped += "\\r"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F:
                escaped += String(format: "\\u%04X", scalar.value)
            default: escaped.unicodeScalars.append(scalar)
            }
        }
        return "\"\(escaped)\""
    }
}

extension RGBAColor {
    /// "#RRGGBB", or "#RRGGBBAA" when it isn't opaque.
    public var hex: String {
        func byte(_ value: Double) -> String { String(format: "%02X", Int((min(max(value, 0), 1) * 255).rounded())) }
        return "#" + byte(red) + byte(green) + byte(blue) + (alpha < 1 ? byte(alpha) : "")
    }
}
