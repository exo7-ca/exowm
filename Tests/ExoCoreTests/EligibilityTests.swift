// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

@Suite("Eligibility")
struct EligibilityTests {
    @Test func standardResizableWindowOfRegularAppIsTiled() {
        #expect(Eligibility.classify(makeWindow()) == .tile)
    }

    @Test func dialogFloats() {
        #expect(Eligibility.classify(makeWindow(subrole: "AXDialog")) == .float(.notStandard))
    }

    @Test func fixedSizeWindowFloats() {
        #expect(Eligibility.classify(makeWindow(isResizable: false)) == .float(.notResizable))
    }

    @Test func backgroundAppWindowIsIgnored() {
        #expect(Eligibility.classify(makeWindow(appIsRegular: false)) == .ignore(.backgroundApp))
    }

    @Test func minimizedWindowIsIgnored() {
        #expect(Eligibility.classify(makeWindow(isMinimized: true)) == .ignore(.minimized))
    }

    @Test func fullscreenWindowIsIgnored() {
        #expect(Eligibility.classify(makeWindow(isFullscreen: true)) == .ignore(.fullscreen))
    }

    @Test func nonWindowElementIsIgnored() {
        #expect(Eligibility.classify(makeWindow(role: "AXSheet")) == .ignore(.notAWindow))
    }

    @Test func alwaysOnTopWindowIsIgnored() {
        #expect(Eligibility.classify(makeWindow(level: 3)) == .ignore(.notNormalLevel))
    }

    @Test func menuBarLevelWindowIsIgnored() {
        #expect(Eligibility.classify(makeWindow(appIsRegular: false, level: 24)) == .ignore(.notNormalLevel))
    }

    @Test func unknownLevelFallsBackToAccessibility() {
        #expect(Eligibility.classify(makeWindow(level: nil)) == .tile)
    }

    @Test func aWindowNeverShownIsIgnored() {
        #expect(Eligibility.classify(makeWindow(isOnScreen: false)) == .ignore(.notOnScreen))
        #expect(Eligibility.classify(makeWindow(subrole: "AXDialog", isOnScreen: false)) == .ignore(.notOnScreen))
    }

    @Test func aMinimizedWindowSaysSoRatherThanNotOnScreen() {
        #expect(Eligibility.classify(makeWindow(isMinimized: true, isOnScreen: false)) == .ignore(.minimized))
    }

    @Test func aDialogThatCanGoFullScreenIsAMainWindow() {
        // JetBrains IDEs describe their main windows as dialogs, and hide the minimize button.
        #expect(Eligibility.classify(makeWindow(subrole: "AXDialog", canMinimize: false, canGoFullscreen: true)) == .tile)
    }

    @Test func aStandardWindowThatCanNeitherGoFullScreenNorMinimizeIsADialog() {
        // JetBrains IDEs describe their dialogs, like Run/Debug Configurations, as standard windows.
        let dialog = makeWindow(subrole: "AXStandardWindow", canMinimize: false, canGoFullscreen: false)
        #expect(Eligibility.classify(dialog) == .float(.dialogLike))
    }

    @Test func aStandardWindowThatCanStillMinimizeIsTiled() {
        #expect(Eligibility.classify(makeWindow(canMinimize: true, canGoFullscreen: false)) == .tile)
    }

    @Test func minimizedDialogIsIgnoredRatherThanFloated() {
        #expect(Eligibility.classify(makeWindow(subrole: "AXDialog", isMinimized: true)) == .ignore(.minimized))
    }
}
