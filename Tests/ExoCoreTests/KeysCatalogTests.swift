// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

@Suite("Keys in the settings window")
struct KeysCatalogTests {
    @Test func aRecordedKeyIsWrittenTheWayTheFileReadsIt() throws {
        let key = try #require(KeyBinding(keyCode: 0x7B, modifiers: [.shift, .option, .control]))
        #expect(key.text == "ctrl+opt+shift+left")
        #expect(KeyBinding.parse(key.text) == key)
        #expect(KeyBinding(keyCode: 0x24, modifiers: .command)?.text == "cmd+return")
        #expect(KeyBinding(keyCode: 0x2F, modifiers: .option)?.description == "⌥.")
    }

    @Test func aBareKeyOrOneWithoutANameIsNotAShortcut() {
        #expect(KeyBinding(keyCode: 0x00, modifiers: []) == nil)
        #expect(KeyBinding(keyCode: 0x3F, modifiers: .option) == nil)
    }

    @Test func everyKeyTheFileNamesComesBackTheSame() throws {
        for entry in CommandCatalog.entries {
            guard let text = entry.defaultKey else { continue }
            let key = try #require(KeyBinding.parse(text))
            #expect(KeyBinding.parse(key.text) == key)
        }
        #expect(KeyBinding.parse("opt+enter")?.text == "opt+return")
    }

    @Test func commandsComeInGroupsInTheCatalogsOrder() {
        let groups = CommandCatalog.groups
        #expect(groups.map(\.name) == [
            "Focus", "Move", "Stack", "Size", "Centre and present", "Floating windows", "Switch to a workspace",
            "Send the window to a workspace", "Workspaces", "Displays",
        ])
        #expect(Set(groups.flatMap(\.entries).map(\.name)) == Set(CommandCatalog.entries.map(\.name)))
        #expect(Set(CommandCatalog.entries.map(\.title)).count == CommandCatalog.entries.count)
    }

    @Test func keysTakeTheFilesOverrides() {
        let keys = CommandCatalog.keys(overrides: ["focus.left": "ctrl+h", "present": "none", "column.center": "nonsense"])
        #expect(keys["focus.left"] == KeyBinding.parse("ctrl+h"))
        #expect(keys["present"] == .some(nil))
        #expect(keys["column.center"] == .some(nil))
        #expect(keys["focus.right"] == KeyBinding.parse("opt+right"))
    }

    @Test func twoCommandsOnOneKeyClash() {
        #expect(CommandCatalog.clashes(overrides: [:]).isEmpty)
        let clashes = CommandCatalog.clashes(overrides: ["width.shrink": "opt+shift+-"])
        #expect(clashes == ["width.shrink": ["height.shrink"], "height.shrink": ["width.shrink"]])
    }
}

@Suite("Floating windows keys")
struct FloatingKeysTests {
    @Test func optTFloatsOrTilesAndOptFShowsOrTucksThemAway() {
        #expect(CommandCatalog.entry(named: "float.toggle")?.defaultKey == "opt+t")
        #expect(CommandCatalog.entry(named: "float.show")?.defaultKey == "opt+f")
        #expect(CommandCatalog.entry(named: "float.toggle")?.group == "Floating windows")
        #expect(CommandCatalog.clashes(overrides: [:]).isEmpty)
        #expect(WindowDisposition.float(.chosen).label == "float: floated with ⌥T")
    }
}
