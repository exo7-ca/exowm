// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

private func parse(_ text: String) throws(ConfigError) -> (config: Config, warnings: [String]) {
    try Config.parse(text)
}

private func binding(_ text: String) -> KeyBinding {
    KeyBinding.parse(text)!
}

@Suite("Config file")
struct ConfigTests {
    @Test func anEmptyFileGivesTheDefaults() throws {
        let (config, warnings) = try parse("")
        #expect(config == Config())
        #expect(warnings.isEmpty)
        #expect(config.keyBindings.count == CommandCatalog.entries.filter { $0.defaultKey != nil }.count)
        #expect(config.keyBindings[binding("opt+left")] == .focus(.left))
    }

    @Test func theStarterFileParsesCleanly() throws {
        let (config, warnings) = try parse(Config.starterFile)
        #expect(warnings.isEmpty)
        #expect(config.layout == LayoutSettings())
        #expect(config.animation == AnimationSettings())
        #expect(config.border == BorderSettings())
        #expect(config.keyBindings == Config().keyBindings)
        #expect(config.rules.map(\.bundleID) == ["com.apple.finder", "com.apple.systempreferences"])
    }

    @Test func layoutSettingsAreRead() throws {
        let (config, warnings) = try parse("""
        [layout]
        gap = 8
        outer_gap = 4.5
        width_presets = [0.25, 0.5, 0.75]
        default_width = 0.75
        max_windows_per_column = 2
        reveal = "center"
        wrap_focus = false
        single_window = "keep"
        """)
        #expect(warnings.isEmpty)
        #expect(config.layout == LayoutSettings(
            gap: 8, outerGap: 4.5, widthPresets: [0.25, 0.5, 0.75], defaultWidth: 0.75, reveal: .center,
            wrapFocus: false, singleWindowFill: false, maxWindowsPerColumn: 2
        ))
    }

    @Test func thePresentationWidthIsReadAndChecked() throws {
        #expect(try parse("[layout]\npresentation_width = 0.8").config.layout.presentationWidth == 0.8)
        let (config, warnings) = try parse("[layout]\npresentation_width = 1.5")
        #expect(config.layout.presentationWidth == LayoutSettings().presentationWidth)
        #expect(warnings == ["layout.presentation_width must be between 0.2 and 1"])
    }

    @Test func aSyntaxErrorReportsItsLine() {
        #expect(throws: ConfigError.self) { try parse("[layout]\ngap = = 3") }
        do {
            _ = try parse("[layout]\ngap = = 3")
        } catch {
            #expect(error.line == 2)
        }
    }

    @Test func aValueOfTheWrongTypeIsAnError() {
        do {
            _ = try parse("[layout]\ngap = \"wide\"")
            Issue.record("expected an error")
        } catch {
            #expect(error.description == "layout.gap: expected a number")
        }
    }

    @Test func unknownSettingsAreWarningsNotErrors() throws {
        let (config, warnings) = try parse("""
        colour = "blue"
        [layout]
        gapp = 3
        gap = 8
        [[rules]]
        bundle_id = "com.example.app"
        flaot = true
        """)
        #expect(config.layout.gap == 8)
        #expect(warnings == [
            "unknown setting \"colour\"",
            "unknown setting \"layout.gapp\"",
            "unknown setting \"rules[1].flaot\"",
        ])
    }

    @Test func valuesOutOfRangeAreSkippedWithAWarning() throws {
        let (config, warnings) = try parse("""
        [layout]
        gap = -4
        width_presets = []
        reveal = "sideways"
        """)
        #expect(config.layout == LayoutSettings())
        #expect(warnings.count == 3)
    }

    @Test func sectionsForLaterMilestonesAreAcceptedQuietly() throws {
        let (_, warnings) = try parse("""
        [layout]
        tab_bar_height = 24
        """)
        #expect(warnings.isEmpty)
    }

    @Test func animationSettingsAreRead() throws {
        let (config, warnings) = try parse("""
        [animation]
        enabled = false
        stiffness = 1200
        damping_ratio = 0.8
        """)
        #expect(warnings.isEmpty)
        #expect(config.animation == AnimationSettings(enabled: false, stiffness: 1200, dampingRatio: 0.8))
    }

    @Test func badAnimationSettingsAreSkippedWithAWarning() throws {
        let (config, warnings) = try parse("""
        [animation]
        stiffness = 10
        damping_ratio = 0
        speed = 2
        """)
        #expect(config.animation == AnimationSettings())
        #expect(warnings == [
            "unknown setting \"animation.speed\"",
            "animation.stiffness must be between 50 and 5000",
            "animation.damping_ratio must be between 0.1 and 2",
        ])
    }

    @Test func borderSettingsAreRead() throws {
        let (config, warnings) = try parse("""
        [border]
        enabled = false
        width = 3
        color = "#FF880080"
        """)
        #expect(warnings.isEmpty)
        #expect(config.border == BorderSettings(
            enabled: false, width: 3, color: RGBAColor(red: 1, green: 0x88 / 255, blue: 0, alpha: 0x80 / 255)
        ))
    }

    @Test func badBorderSettingsAreSkippedWithAWarning() throws {
        let (config, warnings) = try parse("""
        [border]
        width = 40
        color = "blue"
        glow = true
        """)
        #expect(config.border == BorderSettings())
        #expect(warnings == [
            "unknown setting \"border.glow\"",
            "border.width must be between 1 and 20",
            "border.color must be \"#RRGGBB\" or \"#RRGGBBAA\"",
        ])
    }

    @Test func workspaceCountAndLabelsAreRead() throws {
        let (config, warnings) = try parse("""
        [workspaces]
        count = 7
        [workspaces.labels]
        "6" = "❤️"
        7 = "🚀"
        """)
        #expect(warnings.isEmpty)
        #expect(config.workspaceCount == 7)
        #expect(config.workspaceLabels == [5: "❤️", 6: "🚀"])
    }

    @Test func badWorkspaceSettingsAreSkippedWithAWarning() throws {
        let (config, warnings) = try parse("""
        [workspaces]
        count = 12
        [workspaces.labels]
        "0" = "zero"
        """)
        #expect(config.workspaceCount == 9)
        #expect(config.workspaceLabels.isEmpty)
        #expect(warnings.count == 2)
    }

    @Test func rulesCanPickAWorkspaceByNumberOrString() throws {
        let (config, warnings) = try parse("""
        [[rules]]
        bundle_id = "com.spotify.client"
        workspace = 6
        [[rules]]
        bundle_id = "com.hnc.Discord"
        workspace = "7"
        [[rules]]
        bundle_id = "com.example.app"
        workspace = 12
        """)
        #expect(config.rules.map(\.workspace) == [5, 6, nil])
        #expect(warnings == ["rules[3].workspace must be 1 to 9; ignored"])
    }

    @Test func keysCanBeChangedAndTurnedOff() throws {
        let (config, warnings) = try parse("""
        [keys]
        "focus.left" = "ctrl+h"
        "width.full" = "none"
        """)
        #expect(warnings.isEmpty)
        #expect(config.keyBindings[binding("ctrl+h")] == .focus(.left))
        #expect(config.keyBindings[binding("opt+left")] == nil)
        #expect(!config.keyBindings.values.contains(.toggleFullWidth))
    }

    @Test func unquotedDottedCommandNamesWorkToo() throws {
        let (config, warnings) = try parse("""
        [keys]
        focus.left = "ctrl+h"
        """)
        #expect(warnings.isEmpty)
        #expect(config.keyBindings[binding("ctrl+h")] == .focus(.left))
    }

    @Test func aConfiguredKeyTakesPrecedenceOverADefaultUsingIt() throws {
        let (config, warnings) = try parse("""
        [keys]
        "width.full" = "opt+left"
        """)
        #expect(warnings.isEmpty)
        #expect(config.keyBindings[binding("opt+left")] == .toggleFullWidth)
        #expect(!config.keyBindings.values.contains(.focus(.left)))
    }

    @Test func twoConfiguredCommandsOnOneKeyKeepTheFirstByName() throws {
        let (config, warnings) = try parse("""
        [keys]
        "width.full" = "ctrl+k"
        "focus.left" = "ctrl+k"
        """)
        #expect(config.keyBindings[binding("ctrl+k")] == .focus(.left))
        #expect(warnings == ["keys: ⌃K is set for both focus.left and width.full; keeping focus.left"])
    }

    @Test func badKeysAreSkippedWithAWarning() throws {
        let (config, warnings) = try parse("""
        [keys]
        "focus.sideways" = "opt+s"
        "focus.left" = "opt+nope"
        """)
        #expect(warnings == ["keys: can't read \"opt+nope\" for focus.left", "keys: unknown command \"focus.sideways\""])
        #expect(config.keyBindings[binding("opt+left")] == .focus(.left))
    }

    @Test func rulesAreReadInOrder() throws {
        let (config, warnings) = try parse("""
        [[rules]]
        bundle_id = "com.mitchellh.ghostty"
        float = true

        [[rules]]
        app = "Zed"
        title = "^Settings"
        width = 0.75
        """)
        #expect(warnings.isEmpty)
        #expect(config.rules == [
            WindowRule(bundleID: "com.mitchellh.ghostty", float: true),
            WindowRule(appName: "Zed", titlePattern: "^Settings", width: 0.75),
        ])
    }

    @Test func unusableRulesAreSkippedWithAWarning() throws {
        let (config, warnings) = try parse("""
        [[rules]]
        float = true

        [[rules]]
        title = "(unclosed"
        float = true

        [[rules]]
        bundle_id = "com.example.app"
        width = 3
        """)
        #expect(config.rules == [WindowRule(bundleID: "com.example.app")])
        #expect(warnings.count == 3)
    }
}

@Suite("Update checks")
struct UpdateCheckConfigTests {
    @Test func dailyChecksAreOnUnlessTheConfigTurnsThemOff() throws {
        #expect(Config().checkForUpdates)
        let (config, warnings) = try Config.parse("[updates]\ncheck = false\n")
        #expect(!config.checkForUpdates)
        #expect(warnings.isEmpty)
        let (_, unknown) = try Config.parse("[updates]\nchannel = \"beta\"\n")
        #expect(unknown == ["unknown setting \"updates.channel\""])
    }
}

@Suite("Following sent windows")
struct FollowSentWindowsTests {
    @Test func sendingAWindowTakesYouAlongUnlessTheConfigSaysNot() throws {
        #expect(Config().followSentWindows)
        let (config, warnings) = try Config.parse("[workspaces]\nfollow = false\n")
        #expect(!config.followSentWindows)
        #expect(warnings.isEmpty)
    }
}
