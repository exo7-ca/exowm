// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

extension Config {
    /// What exowm writes to config.toml the first time it runs: every setting, commented out at its
    /// default, and the rules carried over from the OmniWM setup (DESIGN.md §3.8).
    public static var starterFile: String {
        let keyWidth = CommandCatalog.entries.map { $0.name.count + ($0.defaultKey ?? "none").count }.max() ?? 0
        let keyLines = CommandCatalog.entries.map { entry in
            let key = entry.defaultKey ?? "none"
            let assignment = "# \"\(entry.name)\" = \"\(key)\""
            let padding = String(repeating: " ", count: keyWidth - entry.name.count - key.count + 2)
            return assignment + padding + "# " + entry.summary + (entry.defaultKey == nil ? " (no key by default)" : "")
        }
        return """
        # exowm configuration. Changes apply as soon as you save.
        # Every setting is optional: a commented-out line shows the default.

        [layout]
        # gap = 16                                  # between columns, and at the screen edges
        # outer_gap = 0                             # extra margin at the screen edges
        # width_presets = [0.3333, 0.5, 0.6667]     # what ⌥. and ⌥, cycle through
        # default_width = 0.5                       # width of new columns
        # max_windows_per_column = 3
        # reveal = "minimal"                        # "minimal" scrolls as little as possible, "center" centres
        # wrap_focus = true                         # focus wraps from the last column to the first
        # single_window = "fill"                    # a lone window fills the screen ("fill"), or not ("keep")
        # presentation_width = 0.6667               # the window ⌥V shows alone, in the middle

        [animation]
        # enabled = true                            # macOS "Reduce motion" turns animations off too
        # stiffness = 800                           # higher is faster
        # damping_ratio = 1.0                       # 1 stops without overshooting; lower bounces

        [border]
        # enabled = true                            # a ring around the focused window
        # width = 5                                 # drawn in the gap around the window
        # color = "#0091FF"                         # "#RRGGBB", or "#RRGGBBAA" with opacity

        [workspaces]
        # count = 9                                 # how many of workspaces 1-9 the keys and menu offer

        [workspaces.labels]
        # "6" = "❤️"                                 # shown in the menu bar instead of the number

        [keys]
        # "command" = "modifiers+key", with modifiers ctrl, opt, shift and cmd.
        # Keys: letters, digits, left, right, up, down, [ ] . , = - ; ' / \\ `, return, tab, space,
        # escape, delete, home, end, pageup, pagedown, f1-f12. "none" turns a command's key off.
        \(keyLines.joined(separator: "\n"))

        # Rules match windows by bundle_id, app (name), title (a regular expression), role or subrole.
        # float = true leaves a window alone; float = false tiles one exowm would float; width = 0.5
        # sets the width of its new column; workspace = 3 puts it on workspace 3. When several rules
        # match, later ones win. "List Windows" in the menu shows each window's bundle_id.

        [[rules]]
        bundle_id = "com.mitchellh.ghostty"
        float = true

        [[rules]]
        bundle_id = "com.apple.finder"
        float = true

        """
    }
}
