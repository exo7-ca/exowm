// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation
import Testing

@Suite("Window report")
struct WindowReportTests {
    @Test func countsEachDisposition() {
        let windows = [
            makeWindow(id: 1),
            makeWindow(id: 2, subrole: "AXDialog"),
            makeWindow(id: 3, isMinimized: true),
            makeWindow(id: 4),
        ]
        #expect(WindowReport.counts(windows) == WindowReport.Counts(tile: 2, float: 1, ignore: 1))
    }

    @Test func listsTiledWindowsBeforeFloatingOnes() {
        let report = WindowReport.render(
            [makeWindow(id: 1, title: "A dialog", subrole: "AXDialog"), makeWindow(id: 2, title: "Main")],
            at: .now,
            elapsedMilliseconds: 5
        )
        let rows = report.split(separator: "\n").dropFirst(2).map(String.init)
        #expect(rows.count == 2)
        #expect(rows[0].hasPrefix("tile"))
        #expect(rows[1].hasPrefix("float: not a standard window"))
    }

    @Test func showsEachBundleIDInFullForWritingRules() {
        var long = makeWindow(id: 1, appName: "Firefox Developer Edition")
        long.bundleID = "org.mozilla.firefoxdeveloperedition"
        let report = WindowReport.render([long, makeWindow(id: 2)], at: .now, elapsedMilliseconds: 0)
        let lines = report.split(separator: "\n").map(String.init)
        #expect(lines[1].contains("BUNDLE ID"))
        #expect(lines.contains { $0.contains("org.mozilla.firefoxdeveloperedition  ") })
        #expect(lines.contains { $0.contains("com.example.test") })
    }

    @Test func truncatesLongTitlesToKeepColumnsAligned() {
        let title = String(repeating: "x", count: 100)
        let report = WindowReport.render([makeWindow(title: title)], at: .now, elapsedMilliseconds: 0)
        let row = String(report.split(separator: "\n")[2])
        #expect(row.contains("…"))
        #expect(!row.contains(title))
    }
}
