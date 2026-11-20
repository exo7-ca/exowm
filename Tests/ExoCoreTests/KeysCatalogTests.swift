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

@Suite("The modifier of the default keys")
struct KeyModifierTests {
    @Test func controlOptionTakesOverFromOption() {
        let modifier = KeyModifier.controlOption
        #expect(modifier.applied(to: "opt+left") == "ctrl+opt+left")
        #expect(modifier.applied(to: "opt+shift+1") == "ctrl+opt+shift+1")
        // Keys that already add ⌃ or ⌘ to ⌥ take all three.
        #expect(modifier.applied(to: "ctrl+opt+tab") == "ctrl+opt+cmd+tab")
        #expect(modifier.applied(to: "opt+cmd+right") == "ctrl+opt+cmd+right")
        #expect(KeyModifier.option.applied(to: "opt+left") == "opt+left")
    }

    @Test func noTwoDefaultsShareAKeyEitherWay() {
        for modifier in KeyModifier.allCases {
            #expect(CommandCatalog.clashes(overrides: [:], modifier: modifier).isEmpty, "\(modifier)")
        }
    }

    @Test func theConfigSetsItAndKeysSetByHandStayAsTheyAre() throws {
        let (config, warnings) = try Config.parse("[keys]\nmodifier = \"ctrl+opt\"\n\"focus.right\" = \"opt+l\"\n")
        #expect(warnings.isEmpty)
        #expect(config.keyModifier == .controlOption)
        #expect(config.keyBindings[KeyBinding.parse("ctrl+opt+left")!] == .focus(.left))
        #expect(config.keyBindings[KeyBinding.parse("opt+left")!] == nil)
        #expect(config.keyBindings[KeyBinding.parse("opt+l")!] == .focus(.right))
        let (_, bad) = try Config.parse("[keys]\nmodifier = \"hyper\"\n")
        #expect(bad == ["keys.modifier must be \"opt\" or \"ctrl+opt\""])
    }
}
