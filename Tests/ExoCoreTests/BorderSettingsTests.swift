// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

@Suite("Border colours")
struct BorderSettingsTests {
    @Test func theDefaultIsOmniWMsBlue() {
        #expect(BorderSettings().color == RGBAColor(hex: "#0091FF"))
        #expect(BorderSettings().width == 5)
    }

    @Test func hexColoursReadWithOrWithoutOpacity() {
        #expect(RGBAColor(hex: "#FF0000") == RGBAColor(red: 1, green: 0, blue: 0))
        #expect(RGBAColor(hex: "00ff0080") == RGBAColor(red: 0, green: 1, blue: 0, alpha: 0x80 / 255))
        #expect(RGBAColor(hex: "#0091ff") == RGBAColor(hex: "#0091FF"))
    }

    @Test func anythingElseIsRejected() {
        for text in ["", "#", "#FFF", "#FFFFF", "#FFFFFFF", "#FFFFFFFFF", "#GGGGGG", "#+FFFFF", "blue", "##FFFFFF"] {
            #expect(RGBAColor(hex: text) == nil, "\(text)")
        }
    }
}
