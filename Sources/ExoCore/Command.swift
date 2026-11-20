// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// Everything a key can do (DESIGN.md §4).
public enum Command: Hashable, Sendable {
    case focus(Direction)
    /// Left and right stack or pop depending on the window; up and down reorder the stack.
    case moveWindow(Direction)
    case stack(Direction)
    case pop(Direction)
    case moveColumn(Direction)
    case cycleWidth(forward: Bool)
    case adjustWidth(Double)
    case toggleFullWidth
    case adjustHeight(Double)
    case resetHeight
    case balanceColumn
    /// Centre the selected column, or scroll back (DESIGN.md §3.12).
    case centerColumn
    /// Show the selected window alone in the middle of the screen, or put everything back.
    case togglePresentation
    /// Workspace indices are zero-based; config names count from 1.
    case switchWorkspace(Int)
    case sendToWorkspace(Int)
    case workspaceBackAndForth
    case nextWorkspace
    case previousWorkspace
    /// Focus the next display, left to right then top to bottom (DESIGN.md §3.11).
    case focusNextDisplay
    /// Send the focused window to the workspace on the next display; focus follows it.
    case sendToNextDisplay
    /// Open the workspace switcher, or move along its cards (DESIGN.md §3.13).
    case switcher(forward: Bool)
    /// Open the column switcher, or move along its cards (DESIGN.md §3.15).
    case columnSwitcher(forward: Bool)
    /// Every column of the focused display at full width, or at its own width again (DESIGN.md §3.14).
    case toggleFullWidthDisplay
    /// New widths for every workspace's columns, or the old ones back (DESIGN.md §3.16).
    case rebalance
    /// The focused window from floating to tiled, or back (DESIGN.md §3.17).
    case toggleFloating
    /// The workspace's floating windows to the front, or tucked away (DESIGN.md §3.17).
    case floatingWindows

    /// Whether a presentation keeps running through this command: only its own toggle, switching
    /// workspaces and focusing another display do. Any other command ends it first, then does its job
    /// (DESIGN.md §3.12).
    public var keepsPresentation: Bool {
        switch self {
        case .togglePresentation, .switchWorkspace, .workspaceBackAndForth, .nextWorkspace, .previousWorkspace,
             .focusNextDisplay, .switcher: true
        default: false
        }
    }
}

/// The name each command has in config.toml, and its default key.
public enum CommandCatalog {
    public struct Entry: Sendable {
        public let name: String
        public let command: Command
        /// `nil`: no key unless the config sets one.
        public let defaultKey: String?
        public let summary: String
    }

    public static let entries: [Entry] = layoutEntries + workspaceEntries

    private static let workspaceEntries: [Entry] =
        (1 ... Workspaces.count).map {
            Entry(name: "workspace.\($0)", command: .switchWorkspace($0 - 1), defaultKey: "opt+\($0)", summary: "switch to workspace \($0)")
        } + (1 ... Workspaces.count).map {
            Entry(name: "send.\($0)", command: .sendToWorkspace($0 - 1), defaultKey: "opt+shift+\($0)", summary: "send the window to workspace \($0)")
        } + [
            Entry(name: "workspace.back-and-forth", command: .workspaceBackAndForth, defaultKey: "ctrl+opt+tab", summary: "the workspace shown before this one"),
            Entry(name: "workspace.switcher", command: .switcher(forward: true), defaultKey: "opt+w", summary: "every workspace at a glance: hold the modifier, tap to move on, let go to switch"),
            Entry(name: "workspace.switcher-back", command: .switcher(forward: false), defaultKey: "opt+shift+w", summary: "the switcher, moving back"),
            Entry(name: "workspace.next", command: .nextWorkspace, defaultKey: "opt+cmd+right", summary: "the display's next workspace"),
            Entry(name: "workspace.previous", command: .previousWorkspace, defaultKey: nil, summary: "the display's previous workspace"),
            Entry(name: "display.next", command: .focusNextDisplay, defaultKey: "opt+d", summary: "focus the next display"),
            Entry(name: "send.display.next", command: .sendToNextDisplay, defaultKey: "opt+shift+d", summary: "send the window to the next display, and follow it"),
        ]

    private static let layoutEntries: [Entry] = [
        Entry(name: "focus.left", command: .focus(.left), defaultKey: "opt+left", summary: "focus the column to the left"),
        Entry(name: "focus.right", command: .focus(.right), defaultKey: "opt+right", summary: "focus the column to the right"),
        Entry(name: "focus.up", command: .focus(.up), defaultKey: "opt+up", summary: "focus the window above"),
        Entry(name: "focus.down", command: .focus(.down), defaultKey: "opt+down", summary: "focus the window below"),
        Entry(name: "column.switcher", command: .columnSwitcher(forward: true), defaultKey: "opt+tab", summary: "the workspace's columns at a glance: hold the modifier, tap to move on, let go to go there"),
        Entry(name: "column.switcher-back", command: .columnSwitcher(forward: false), defaultKey: "opt+shift+tab", summary: "the column switcher, moving back"),
        Entry(name: "move.left", command: .moveWindow(.left), defaultKey: "opt+shift+left", summary: "stack a lone window, or pop a stacked one"),
        Entry(name: "move.right", command: .moveWindow(.right), defaultKey: "opt+shift+right", summary: "stack a lone window, or pop a stacked one"),
        Entry(name: "move.up", command: .moveWindow(.up), defaultKey: "opt+shift+up", summary: "move the window up its stack"),
        Entry(name: "move.down", command: .moveWindow(.down), defaultKey: "opt+shift+down", summary: "move the window down its stack"),
        Entry(name: "stack.left", command: .stack(.left), defaultKey: "opt+[", summary: "stack into the column to the left"),
        Entry(name: "stack.right", command: .stack(.right), defaultKey: "opt+]", summary: "stack into the column to the right"),
        Entry(name: "pop.left", command: .pop(.left), defaultKey: "opt+shift+[", summary: "pop out to a new column on the left"),
        Entry(name: "pop.right", command: .pop(.right), defaultKey: "opt+shift+]", summary: "pop out to a new column on the right"),
        Entry(name: "column.left", command: .moveColumn(.left), defaultKey: "ctrl+opt+shift+left", summary: "move the column left"),
        Entry(name: "column.right", command: .moveColumn(.right), defaultKey: "ctrl+opt+shift+right", summary: "move the column right"),
        Entry(name: "width.next", command: .cycleWidth(forward: true), defaultKey: "opt+.", summary: "next width preset"),
        Entry(name: "width.previous", command: .cycleWidth(forward: false), defaultKey: "opt+,", summary: "previous width preset"),
        Entry(name: "width.grow", command: .adjustWidth(0.1), defaultKey: "opt+=", summary: "column 10 % wider"),
        Entry(name: "width.shrink", command: .adjustWidth(-0.1), defaultKey: "opt+-", summary: "column 10 % narrower"),
        Entry(name: "width.full", command: .toggleFullWidth, defaultKey: "opt+shift+f", summary: "toggle full width"),
        Entry(name: "width.full-display", command: .toggleFullWidthDisplay, defaultKey: "ctrl+opt+f", summary: "every column on this display full width, or each at its own width again"),
        Entry(name: "width.rebalance", command: .rebalance, defaultKey: "ctrl+opt+b", summary: "new widths for every workspace's columns, or the old ones back"),
        Entry(name: "height.grow", command: .adjustHeight(0.1), defaultKey: "opt+shift+=", summary: "window taller"),
        Entry(name: "height.shrink", command: .adjustHeight(-0.1), defaultKey: "opt+shift+-", summary: "window shorter"),
        Entry(name: "height.reset", command: .resetHeight, defaultKey: "ctrl+opt+r", summary: "reset the window's height"),
        Entry(name: "height.balance", command: .balanceColumn, defaultKey: "opt+shift+b", summary: "even out the column's heights"),
        Entry(name: "column.center", command: .centerColumn, defaultKey: "opt+c", summary: "centre the column, or scroll back"),
        Entry(name: "present", command: .togglePresentation, defaultKey: "opt+v", summary: "show the window alone in the middle, or everything again"),
        Entry(name: "float.toggle", command: .toggleFloating, defaultKey: "opt+t", summary: "float the window, or tile it"),
        Entry(name: "float.show", command: .floatingWindows, defaultKey: "opt+f", summary: "the workspace's floating windows to the front, or tucked away"),
    ]

    /// The commands under a heading each, in the catalog's order, for the settings window.
    public static var groups: [(name: String, entries: [Entry])] {
        var groups: [(name: String, entries: [Entry])] = []
        for entry in entries {
            if let index = groups.firstIndex(where: { $0.name == entry.group }) {
                groups[index].entries.append(entry)
            } else {
                groups.append((entry.group, [entry]))
            }
        }
        return groups
    }

    /// Each command's key with `overrides` from config.toml applied: `nil` for none, or for one that
    /// can't be read.
    public static func keys(overrides: [String: String], modifier: KeyModifier = .option) -> [String: KeyBinding?] {
        var keys: [String: KeyBinding?] = [:]
        for entry in entries {
            keys[entry.name] = (overrides[entry.name] ?? entry.defaultKey(modifier)).flatMap(KeyBinding.parse)
        }
        return keys
    }

    /// The commands that share their key with others, with those others.
    public static func clashes(overrides: [String: String], modifier: KeyModifier = .option) -> [String: [String]] {
        let keys = keys(overrides: overrides, modifier: modifier)
        var byKey: [KeyBinding: [String]] = [:]
        for entry in entries {
            if let key = keys[entry.name] ?? nil { byKey[key, default: []].append(entry.name) }
        }
        var clashes: [String: [String]] = [:]
        for names in byKey.values where names.count > 1 {
            for name in names {
                clashes[name] = names.filter { $0 != name }
            }
        }
        return clashes
    }

    public static func entry(named name: String) -> Entry? {
        entries.first { $0.name == name }
    }

    /// Default keys, with `overrides` from config.toml applied ("none" unbinds a command).
    /// A key set in the config takes precedence over a default using the same key; two config
    /// entries fighting over one key keep the first by name, with a warning.
    public static func bindings(
        overrides: [String: String], modifier: KeyModifier = .option, warnings: inout [String]
    ) -> [KeyBinding: Command] {
        var chosen: [String: KeyBinding?] = [:]
        for entry in entries {
            chosen[entry.name] = entry.defaultKey(modifier).flatMap(KeyBinding.parse)
        }
        var configured = Set<String>()
        for (name, text) in overrides.sorted(by: { $0.key < $1.key }) {
            guard entry(named: name) != nil else {
                warnings.append("keys: unknown command \"\(name)\"")
                continue
            }
            if text.isEmpty || text.lowercased() == "none" {
                chosen[name] = .some(nil)
            } else if let binding = KeyBinding.parse(text) {
                chosen[name] = binding
            } else {
                warnings.append("keys: can't read \"\(text)\" for \(name)")
                continue
            }
            configured.insert(name)
        }

        var bindings: [KeyBinding: (name: String, command: Command)] = [:]
        let ordered = entries.filter { configured.contains($0.name) }.sorted { $0.name < $1.name }
            + entries.filter { !configured.contains($0.name) }
        for entry in ordered {
            guard let binding = chosen[entry.name] ?? nil else { continue }
            if let owner = bindings[binding] {
                if configured.contains(entry.name) {
                    warnings.append("keys: \(binding) is set for both \(owner.name) and \(entry.name); keeping \(owner.name)")
                }
                continue
            }
            bindings[binding] = (entry.name, entry.command)
        }
        return bindings.mapValues(\.command)
    }
}

extension CommandCatalog.Entry {
    /// Its default key with `modifier` in place of ⌥.
    public func defaultKey(_ modifier: KeyModifier) -> String? {
        defaultKey.map(modifier.applied(to:))
    }

    /// What the settings window calls it.
    public var title: String {
        switch name {
        case "move.left": return "Move the window left"
        case "move.right": return "Move the window right"
        case "workspace.switcher": return "Workspace switcher"
        case "workspace.switcher-back": return "Workspace switcher, backwards"
        case "column.switcher": return "Column switcher"
        case "column.switcher-back": return "Column switcher, backwards"
        case "width.full-display": return "Every column full width"
        case "width.rebalance": return "Rebalance every workspace"
        case "float.toggle": return "Float or tile the window"
        case "float.show": return "Floating windows to the front, or away"
        case "column.center": return "Centre the column"
        case "present": return "Present the window"
        default: return summary.prefix(1).uppercased() + summary.dropFirst()
        }
    }

    /// The heading it comes under in the settings window.
    public var group: String {
        let parts = name.split(separator: ".")
        switch (parts.first ?? "", parts.count > 1 ? parts[1] : "") {
        case ("focus", _), ("column", "switcher"), ("column", "switcher-back"): return "Focus"
        case ("move", _), ("column", "left"), ("column", "right"): return "Move"
        case ("stack", _), ("pop", _): return "Stack"
        case ("width", _), ("height", _): return "Size"
        case ("column", _), ("present", _): return "Centre and present"
        case ("float", _): return "Floating windows"
        case let ("workspace", second) where Int(second) != nil: return "Switch to a workspace"
        case let ("send", second) where Int(second) != nil: return "Send the window to a workspace"
        case ("workspace", _): return "Workspaces"
        default: return "Displays"
        }
    }
}
