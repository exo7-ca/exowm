// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

/// Every setting set, some of them to values exowm can't use, which are kept as written.
private func everything() -> ConfigDocument {
    var document = ConfigDocument()
    document.gap = 8
    document.outerGap = 4.5
    document.widthPresets = [0.25, 0.5, 0.75]
    document.defaultWidth = 0.6667
    document.maxWindowsPerColumn = 2
    document.reveal = "center"
    document.wrapFocus = false
    document.circular = true
    document.comfortableWidth = 1100
    document.singleWindow = "keep"
    document.presentationWidth = 0.8
    document.animationEnabled = false
    document.stiffness = 1200
    document.dampingRatio = 0.75
    document.borderEnabled = true
    document.borderWidth = 300
    document.borderColor = "#90C290"
    document.workspaceCount = 6
    document.followSentWindows = false
    document.workspaceLabels = ["1": "code", "6": "⚡️", "10": "nowhere"]
    document.checkForUpdates = false
    document.keyModifier = "ctrl+opt"
    document.keys = ["focus.left": "ctrl+h", "present": "none", "no.such.command": "opt+z"]
    document.rules = [
        ConfigDocument.Rule(bundleID: "com.apple.finder", float: true),
        ConfigDocument.Rule(app: "IntelliJ IDEA", title: #"^Run/Debug "Configurations"\s"#, float: false, width: 0.6667, workspace: "1"),
        ConfigDocument.Rule(role: "AXWindow", subrole: "AXDialog", workspace: "work"),
    ]
    return document
}

@Suite("Config document")
struct ConfigDocumentTests {
    @Test func whatsWrittenReadsBackTheSame() throws {
        let document = everything()
        #expect(try ConfigDocument.parse(document.toml) == document)
        #expect(try ConfigDocument.parse(ConfigDocument().toml) == ConfigDocument())
        #expect(try ConfigDocument.parse(Config.starterFile) == ConfigDocument.starter)
    }

    @Test func settingsLeftAtTheirDefaultStayCommentedOut() {
        var document = ConfigDocument()
        document.gap = 8
        let text = document.toml
        #expect(text.contains("\ngap = 8 "))
        #expect(text.contains("\n# outer_gap = 0 "))
        #expect(text.contains("\n# \"focus.left\" = \"opt+left\" "))
        #expect(text.contains("\n# \"6\" = \"❤️\" "))
    }

    @Test func exowmReadsWhatsWritten() throws {
        let (config, warnings) = try Config.parse(everything().toml)
        #expect(config.layout.gap == 8)
        #expect(config.layout.reveal == .center)
        #expect(config.border.color == RGBAColor(hex: "#90C290"))
        #expect(config.workspaceLabels[5] == "⚡️")
        #expect(config.rules.count == 3)
        // Kept as written, and still reported.
        #expect(warnings.contains("border.width must be between 1 and 20"))
        #expect(warnings.contains { $0.contains("no.such.command") })
    }

    @Test func aFileItWroteIsOneItCanRewriteSafely() throws {
        let document = everything()
        let spacedOut = document.toml.replacingOccurrences(of: " = ", with: "   =   ") + "\n\n"
        #expect(try ConfigDocument.parse(spacedOut).isWritten(as: spacedOut))
        let commented = document.toml.replacingOccurrences(of: "[border]", with: "[border]\n# my green ring")
        #expect(try !ConfigDocument.parse(commented).isWritten(as: commented))
        let reordered = document.toml.replacingOccurrences(of: "gap = 8", with: "").replacingOccurrences(of: "[border]", with: "[border]\ngap = 8")
        #expect(try !ConfigDocument.parse(reordered).isWritten(as: reordered))
    }

    @Test func aFileFromBeforeASettingWasAddedCanStillBeRewritten() throws {
        // As 1.8 wrote it: no [updates] section.
        let written = ConfigDocument.starter.toml
        let older = written.replacingOccurrences(of: "[updates]\n", with: "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("# check = ") }
            .joined(separator: "\n")
        #expect(older != written)
        #expect(try ConfigDocument.parse(older).isWritten(as: older))
    }

    @Test func numbersAreWrittenShort() {
        var document = ConfigDocument()
        document.widthPresets = [1.0 / 3, 0.5, 1]
        document.stiffness = 800.0
        #expect(document.toml.contains("width_presets = [0.3333, 0.5, 1]"))
        #expect(document.toml.contains("stiffness = 800 "))
    }

    @Test func coloursComeOutAsHex() {
        #expect(RGBAColor(red: 0, green: 0x91 / 255, blue: 1).hex == "#0091FF")
        #expect(RGBAColor(hex: "#90C29080")?.hex == "#90C29080")
    }
}
