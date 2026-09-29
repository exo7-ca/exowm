// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

@Suite("Key bindings")
struct KeyBindingTests {
    @Test func readsModifiersAndKey() throws {
        let binding = try #require(KeyBinding.parse("ctrl+opt+shift+left"))
        #expect(binding.modifiers == [.control, .option, .shift])
        #expect(binding.keyCode == 0x7B)
        #expect(binding.description == "⌃⌥⇧←")
    }

    @Test func namesAreCaseInsensitiveAndHaveAliases() {
        #expect(KeyBinding.parse("Option+Shift+F") == KeyBinding.parse("opt+shift+f"))
        #expect(KeyBinding.parse("alt+enter") == KeyBinding.parse("opt+return"))
        #expect(KeyBinding.parse("cmd + [") == KeyBinding.parse("command+["))
    }

    @Test func rejectsWhatItCantRead() {
        #expect(KeyBinding.parse("left") == nil)
        #expect(KeyBinding.parse("hyper+left") == nil)
        #expect(KeyBinding.parse("opt+nope") == nil)
        #expect(KeyBinding.parse("") == nil)
    }

    @Test func everyDefaultKeyParses() {
        for entry in CommandCatalog.entries {
            guard let key = entry.defaultKey else { continue }
            #expect(KeyBinding.parse(key) != nil, "\(entry.name): \(key)")
        }
    }

    @Test func noTwoCommandsShareADefaultKey() {
        let keys = CommandCatalog.entries.compactMap { $0.defaultKey.flatMap(KeyBinding.parse) }
        #expect(Set(keys).count == keys.count)
    }

    @Test func workspaceCommandsUseTheOmniWMKeys() {
        let bindings = Config().keyBindings
        #expect(bindings[KeyBinding.parse("opt+1")!] == .switchWorkspace(0))
        #expect(bindings[KeyBinding.parse("opt+shift+9")!] == .sendToWorkspace(8))
        #expect(bindings[KeyBinding.parse("ctrl+opt+tab")!] == .workspaceBackAndForth)
        #expect(bindings[KeyBinding.parse("opt+cmd+right")!] == .nextWorkspace)
        #expect(!bindings.values.contains(.previousWorkspace))
    }
}
