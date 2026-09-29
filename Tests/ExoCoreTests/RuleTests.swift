// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

private func ghostty(title: String = "~/code", subrole: String = "AXStandardWindow") -> WindowSnapshot {
    var window = makeWindow(appName: "Ghostty", title: title, subrole: subrole)
    window.bundleID = "com.mitchellh.ghostty"
    return window
}

@Suite("Rules")
struct RuleTests {
    @Test func aBundleIDRuleFloatsTheApp() {
        let rules = [WindowRule(bundleID: "com.mitchellh.ghostty", float: true)]
        #expect(Eligibility.classify(ghostty(), rules: rules) == .float(.rule))
        #expect(Eligibility.classify(makeWindow(), rules: rules) == .tile)
    }

    @Test func titlesMatchAsRegularExpressions() {
        let rule = WindowRule(titlePattern: "^Settings")
        #expect(rule.matches(ghostty(title: "Settings — General")))
        #expect(!rule.matches(ghostty(title: "Open Settings")))
    }

    @Test func everyCriterionMustMatch() {
        let rule = WindowRule(bundleID: "com.mitchellh.ghostty", appName: "Not Ghostty")
        #expect(!rule.matches(ghostty()))
    }

    @Test func aRuleWithNothingToMatchMatchesNothing() {
        #expect(!WindowRule(float: true).matches(ghostty()))
    }

    @Test func laterRulesWin() {
        let rules = [
            WindowRule(bundleID: "com.mitchellh.ghostty", float: true, width: 0.5),
            WindowRule(titlePattern: "code", float: false),
        ]
        #expect(rules.effects(for: ghostty()) == RuleEffects(float: false, width: 0.5))
    }

    @Test func floatFalseTilesAWindowExowmWouldFloat() {
        let rules = [WindowRule(bundleID: "com.mitchellh.ghostty", float: false)]
        #expect(Eligibility.classify(ghostty(subrole: "AXDialog"), rules: rules) == .tile)
    }

    @Test func rulesCantManageIgnoredWindows() {
        var minimized = ghostty()
        minimized.isMinimized = true
        let rules = [WindowRule(bundleID: "com.mitchellh.ghostty", float: false)]
        #expect(Eligibility.classify(minimized, rules: rules) == .ignore(.minimized))
    }
}
