// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

/// The laptop (1728 pt) and the LG (3008 pt), with the default gaps: half the laptop is 848 pt.
private let laptop = 1728.0
private let lg = 3008.0
private let settings = LayoutSettings()

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

private func strip(_ widths: [Double]) -> Workspace {
    var workspace = Workspace()
    for (index, width) in widths.enumerated() {
        workspace.append(window(UInt32(index + 1)), width: width)
    }
    return workspace
}

private func rebalanced(_ widths: [Double], on display: Double, _ preferences: [Rebalance.Preference] = []) -> [Double] {
    Rebalance.widths(for: strip(widths), areaWidth: display, settings: settings, preferences: preferences)
}

@Suite("Rebalancing")
struct RebalanceTests {
    @Test func theDefaultWidthGrowsToAComfortableOne() {
        // Half the LG is 1480 pt, comfortable already; half the laptop is 848, so two thirds (1133)
        // isn't enough either, and columns go full width.
        #expect(rebalanced([0.3333, 0.3333, 0.3333], on: lg) == [0.5, 0.5, 0.5])
        #expect(rebalanced([0.3333, 0.5, 0.6667], on: laptop) == [1, 1, 1])
        var lower = settings
        lower.comfortableWidth = 1100
        #expect(Rebalance.widths(for: strip([0.5, 0.5, 0.5]), areaWidth: laptop, settings: lower, preferences: []) == [0.6667, 0.6667, 0.6667])
    }

    @Test func columnsThatComeShortOfTheScreenFillIt() {
        #expect(rebalanced([0.3333], on: lg) == [1])
        let widths = rebalanced([0.5, 0.5], on: lg, [Rebalance.Preference(rule: 0.3333), Rebalance.Preference()])
        #expect(widths == [0.4, 0.6])
    }

    @Test func aRulesWidthIsUsedAsItIs() {
        let widths = rebalanced([0.5, 0.5, 0.5], on: laptop, [Rebalance.Preference(rule: 0.3333), Rebalance.Preference(), Rebalance.Preference()])
        #expect(widths == [0.3333, 1, 1])
    }

    @Test func aWidthChosenForAnAppFollowsItToAnyDisplay() {
        // Slack made 550 pt wide: a third on the laptop (555 pt), still a third (981 pt) on the LG;
        // an editor made 1100 pt wide: two thirds of the laptop (1125 pt), half the LG (1480 pt).
        let slack = Rebalance.Preference(remembered: 550)
        let editor = Rebalance.Preference(remembered: 1100)
        #expect(rebalanced([0.5, 0.5, 0.5], on: laptop, [slack, editor, Rebalance.Preference()]) == [0.3333, 0.6667, 1])
        #expect(rebalanced([0.5, 0.5, 0.5], on: lg, [slack, editor, Rebalance.Preference()]) == [0.3333, 0.5, 0.5])
    }

    @Test func theConfigSetsTheComfortableWidth() throws {
        let (config, warnings) = try Config.parse("[layout]\ncomfortable_width = 1000\n")
        #expect(config.layout.comfortableWidth == 1000)
        #expect(warnings.isEmpty)
        #expect(CommandCatalog.entry(named: "width.rebalance")?.defaultKey == "ctrl+opt+b")
    }
}
