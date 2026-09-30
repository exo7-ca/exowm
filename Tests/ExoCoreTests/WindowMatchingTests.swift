// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation
import Testing

private func window(_ pid: Int32, _ number: UInt32) -> WindowID {
    WindowID(pid: pid, number: number)
}

private let code = "com.microsoft.VSCode"
private let firefox = "org.mozilla.firefox"

@Suite("Recognising windows after their app restarts")
struct WindowMatchingTests {
    @Test func sameAppAndTitleFirstThenOrder() {
        let saved = [
            (window(1, 10), SavedWindow(bundleID: code, title: "exowm")),
            (window(1, 11), SavedWindow(bundleID: code, title: "notes")),
            (window(1, 12), SavedWindow(bundleID: code, title: "scratch")),
        ].map { (window: $0.0, info: $0.1) }
        let current = [
            (window(2, 20), SavedWindow(bundleID: code, title: "Welcome")),
            (window(2, 21), SavedWindow(bundleID: code, title: "notes")),
            (window(2, 22), SavedWindow(bundleID: code, title: "exowm")),
        ].map { (window: $0.0, info: $0.1) }
        let names = WindowMatching.match(saved: saved, current: current)
        #expect(names == [window(1, 10): window(2, 22), window(1, 11): window(2, 21), window(1, 12): window(2, 20)])
    }

    @Test func windowsOfOtherAppsNeverPair() {
        let saved = [(window: window(1, 10), info: SavedWindow(bundleID: code, title: "exowm"))]
        let current = [(window: window(3, 30), info: SavedWindow(bundleID: firefox, title: "exowm"))]
        #expect(WindowMatching.match(saved: saved, current: current).isEmpty)
    }

    @Test func extraWindowsOnEitherSideAreLeftAlone() {
        let saved = [
            (window(1, 10), SavedWindow(bundleID: code, title: "a")),
            (window(1, 11), SavedWindow(bundleID: code, title: "b")),
        ].map { (window: $0.0, info: $0.1) }
        let current = [(window: window(2, 20), info: SavedWindow(bundleID: code, title: "b"))]
        #expect(WindowMatching.match(saved: saved, current: current) == [window(1, 11): window(2, 20)])
    }

    @Test func savedStateKeepsWhatItKnowsOfEachWindow() throws {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1, 10), to: 0, width: 0.5)
        let state = SavedState(workspaces: workspaces, minimumWidths: [:], windows: [window(1, 10): SavedWindow(bundleID: code, title: "exowm")])
        let decoded = try #require(SavedState.decode(JSONEncoder().encode(state)))
        #expect(decoded.windows?[window(1, 10)] == SavedWindow(bundleID: code, title: "exowm"))
    }
}
