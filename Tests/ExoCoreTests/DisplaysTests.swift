// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import ExoCore
import Foundation
import Testing

private let laptop = DisplayID("laptop")
private let asus = DisplayID("asus")
private let lg = DisplayID("lg")

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// Windows on workspaces 1 and 2 (indices 0 and 1), workspace 1 active, on the laptop alone.
private func onTheLaptop() -> Workspaces {
    var workspaces = Workspaces()
    workspaces.addTiled(window(1), to: 0, width: 0.5)
    workspaces.addTiled(window(2), to: 1, width: 0.5)
    workspaces.setDisplays([laptop])
    return workspaces
}

@Suite("Displays")
struct DisplaysTests {
    @Test func twoDisplaysShareTheWorkspacesOut() {
        var workspaces = onTheLaptop()
        #expect(workspaces.range(of: laptop) == 0 ..< 9)
        workspaces.setDisplays([laptop, lg])
        #expect(workspaces.range(of: laptop) == 0 ..< 4)
        #expect(workspaces.range(of: lg) == 4 ..< 9)
        workspaces.setDisplays([asus, laptop, lg])
        #expect([asus, laptop, lg].map(workspaces.range(of:)) == [0 ..< 3, 3 ..< 6, 6 ..< 9])
    }

    @Test func theLastDisplayAlsoHoldsTheWorkspacesTheKeysDontOffer() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], limit: 5)
        #expect(workspaces.range(of: laptop) == 0 ..< 2)
        #expect(workspaces.range(of: lg) == 2 ..< 9)
        #expect(workspaces.home(of: 7) == lg)
    }

    @Test func aDisplayWithoutWorkspacesShowsNone() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], limit: 1)
        #expect(workspaces.shown == [lg: 0])
        #expect(workspaces.focusedDisplay == lg)
    }

    @Test func eachDisplayShowsOneOfItsOwn() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        #expect(workspaces.shown == [laptop: 0, lg: 4])
        #expect(workspaces.focusedDisplay == laptop)
        #expect(workspaces.active == 0)
    }

    @Test func anotherDisplaysWorkspaceShowsThereAndTakesFocus() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.activate(6)
        #expect(workspaces.shown == [laptop: 0, lg: 6])
        #expect(workspaces.focusedDisplay == lg)
        #expect(workspaces.active == 6)
        #expect(workspaces.previous == 0)
    }

    @Test func aWorkspaceOfTheSameDisplayReplacesItsWorkspace() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.activate(2)
        #expect(workspaces.shown == [laptop: 2, lg: 4])
        #expect(!workspaces.isVisible(0))
    }

    @Test func focusingAnotherDisplayFocusesItsWorkspace() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.activate(7)
        workspaces.focus(display: laptop)
        #expect(workspaces.active == 0)
        #expect(workspaces.previous == 7)
        #expect(workspaces.shown == [laptop: 0, lg: 7])
    }

    @Test func unpluggingADisplayBringsItsWorkspacesOntoTheOthers() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.activate(6)
        workspaces.setDisplays([laptop])
        #expect(workspaces.shown == [laptop: 6])
        #expect(workspaces.focusedDisplay == laptop)
        #expect(workspaces.active == 6)
    }

    @Test func aDisplayComingBackTakesBackTheOneOfItsOwnUsedLast() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.activate(1)
        workspaces.activate(6)
        workspaces.setDisplays([laptop])
        workspaces.activate(2)
        workspaces.setDisplays([laptop, lg])
        #expect(workspaces.shown == [laptop: 2, lg: 6])
        #expect(workspaces.focusedDisplay == laptop)
        #expect(workspaces.active == 2)
    }

    @Test func focusStaysOnTheWorkspaceYoureOnWhenItsDisplayComesBack() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.activate(6)
        workspaces.setDisplays([laptop])
        workspaces.setDisplays([laptop, lg])
        #expect(workspaces.shown == [laptop: 0, lg: 6])
        #expect(workspaces.focusedDisplay == lg)
    }

    @Test func closingTheLidAtTheLGKeepsTheWorkspaceYoureOn() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.setDisplays([lg])
        #expect(workspaces.shown == [lg: 0])
        #expect(workspaces.active == 0)
        #expect(workspaces.focusedDisplay == lg)
    }

    @Test func eachDisplaysWorkspaceSurvivesARestart() throws {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        workspaces.activate(7)
        workspaces.activate(2)
        let state = SavedState(workspaces: workspaces, minimumWidths: [:])
        var saved = try #require(SavedState.decode(JSONEncoder().encode(state))).workspaces
        #expect(saved.shown.isEmpty)
        saved = saved.restored(tiled: [window(1), window(2)], floating: [], home: { _ in nil }, width: { _ in 0.5 })
        saved.setDisplays([laptop, lg])
        #expect(saved.shown == [laptop: 2, lg: 7])
        #expect(saved.focusedDisplay == laptop)
    }

    @Test func aLayoutSavedBefore1_2StartsOnItsActiveWorkspace() throws {
        var before = Workspaces()
        before.activate(5)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(before)) as? [String: Any])
        json["recent"] = nil
        json["displays"] = ["lg": 2]
        var workspaces = try JSONDecoder().decode(Workspaces.self, from: JSONSerialization.data(withJSONObject: json))
        workspaces.setDisplays([laptop, lg])
        #expect(workspaces.shown == [laptop: 0, lg: 5])
        #expect(workspaces.focusedDisplay == lg)
    }

    @Test func nextAndPreviousStayOnTheDisplay() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg])
        #expect(workspaces.neighbour(1) == 1)
        #expect(workspaces.neighbour(-1) == 3)
        workspaces.activate(8)
        #expect(workspaces.neighbour(1) == 4)
        workspaces.setDisplays([laptop, lg], limit: 6)
        workspaces.activate(5)
        #expect(workspaces.neighbour(1) == 3)
    }

    @Test func beforeTheDisplaysAreKnownOnlyTheActiveWorkspaceIsVisible() {
        var workspaces = Workspaces()
        workspaces.activate(3)
        #expect(workspaces.isVisible(3))
        #expect(!workspaces.isVisible(0))
    }

    @Test func focusingAnotherDisplayKeepsAPresentationRunning() {
        #expect(Command.focusNextDisplay.keepsPresentation)
        #expect(!Command.sendToNextDisplay.keepsPresentation)
    }

    @Test func sendingTheWindowToTheNextDisplayTakesOptShiftD() {
        #expect(CommandCatalog.entry(named: "send.display.next")?.defaultKey == "opt+shift+d")
        #expect(CommandCatalog.entry(named: "display.move-workspace") == nil)
    }
}

/// The laptop below an external display (the ASUS), or beside one (the LG), in the global
/// top-left-origin coordinates windows use.
private let laptopArea = CGRect(x: 0, y: 37, width: 1728, height: 1080)
private let asusAbove = CGRect(x: -1457, y: -1080, width: 1920, height: 1080)
private let lgRight = CGRect(x: 1728, y: -300, width: 3008, height: 1692)
private let lgLeft = CGRect(x: -3008, y: -300, width: 3008, height: 1692)
/// As a CGFloat: `#expect` compares each side on its own, so a Double against a CGFloat fails.
private let sliver = CGFloat(Layout.parkedSliver)

@Suite("Parking beside other displays")
struct ParkingTests {
    private let offRight = CGRect(x: 1800, y: 53, width: 800, height: 1048)

    @Test func aDisplayAboveChangesNothing() {
        let placement = Layout.placement(offRight, area: laptopArea, avoiding: [asusAbove])
        #expect(placement.frame.minX == laptopArea.maxX - sliver)
        let spilling = CGRect(x: 1500, y: 53, width: 800, height: 1048)
        #expect(Layout.placement(spilling, area: laptopArea, avoiding: [asusAbove]).isParked == false)
    }

    @Test func aWindowParksAtTheEdgeNoDisplayTouches() {
        let placement = Layout.placement(offRight, area: laptopArea, avoiding: [lgRight])
        #expect(placement.isParked)
        #expect(placement.frame.maxX == laptopArea.minX + sliver)
    }

    @Test func aColumnThatWouldSpillOntoANeighbourParks() {
        let spilling = CGRect(x: 1500, y: 53, width: 800, height: 1048)
        let placement = Layout.placement(spilling, area: laptopArea, avoiding: [lgRight])
        #expect(placement.isParked)
        #expect(placement.frame.maxX == laptopArea.minX + sliver)
    }

    @Test func hiddenWorkspacesParkAwayFromNeighboursToo() {
        let hidden = Layout.hidden(Placement(frame: CGRect(x: 16, y: 53, width: 800, height: 1048), isParked: false), area: laptopArea, avoiding: [lgRight])
        #expect(hidden.frame.maxX == laptopArea.minX + sliver)
        let alone = Layout.hidden(Placement(frame: CGRect(x: 16, y: 53, width: 800, height: 1048), isParked: false), area: laptopArea)
        #expect(alone.frame.minX == laptopArea.maxX - sliver)
    }

    @Test func withDisplaysOnBothSidesItParksAtTheBottomCorner() {
        let placement = Layout.placement(offRight, area: laptopArea, avoiding: [lgLeft, lgRight])
        #expect(placement.frame.origin == CGPoint(x: laptopArea.maxX - sliver, y: laptopArea.maxY - sliver))
    }
}
