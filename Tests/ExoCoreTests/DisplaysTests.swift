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
    workspaces.setDisplays([laptop], main: laptop)
    return workspaces
}

@Suite("Displays")
struct DisplaysTests {
    @Test func aNewDisplayShowsTheFirstEmptyWorkspace() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        #expect(workspaces.shown == [laptop: 0, asus: 2])
        #expect(workspaces.focusedDisplay == laptop)
        #expect(workspaces.active == 0)
    }

    @Test func aWorkspaceOnAnotherDisplayIsWhereFocusGoes() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.activate(2)
        #expect(workspaces.focusedDisplay == asus)
        #expect(workspaces.active == 2)
        #expect(workspaces.shown == [laptop: 0, asus: 2])
        #expect(workspaces.previous == 0)
    }

    @Test func aHiddenWorkspaceComesToTheFocusedDisplay() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.activate(5)
        #expect(workspaces.shown == [laptop: 5, asus: 2])
        #expect(!workspaces.isVisible(0))
    }

    @Test func focusingAnotherDisplayFocusesItsWorkspace() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.focus(display: asus)
        #expect(workspaces.active == 2)
        #expect(workspaces.previous == 0)
    }

    @Test func unpluggingTheDisplayYoureOnBringsItsWorkspaceAlong() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.activate(2)
        workspaces.setDisplays([laptop], main: laptop)
        #expect(workspaces.shown == [laptop: 2])
        #expect(workspaces.focusedDisplay == laptop)
        #expect(workspaces.active == 2)
        #expect(workspaces.remembered[asus] == 2)
    }

    @Test func unpluggingAnotherDisplayJustHidesItsWorkspace() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.setDisplays([laptop], main: laptop)
        #expect(workspaces.shown == [laptop: 0])
        #expect(!workspaces.isVisible(2))
        #expect(workspaces.remembered[asus] == 2)
    }

    @Test func aDisplayComingBackShowsWhatItShowed() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.activate(2)
        workspaces.activate(6)
        workspaces.focus(display: laptop)
        workspaces.setDisplays([laptop], main: laptop)
        workspaces.setDisplays([asus, laptop], main: laptop)
        #expect(workspaces.shown[asus] == 6)
    }

    @Test func aDisplayComingBackTakesItsWorkspaceBackAndTheOtherGetsItsOwn() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], main: laptop)
        workspaces.activate(2)
        workspaces.setDisplays([laptop], main: laptop)
        #expect(workspaces.shown == [laptop: 2])
        workspaces.setDisplays([laptop, lg], main: laptop)
        #expect(workspaces.shown == [laptop: 0, lg: 2])
        #expect(workspaces.focusedDisplay == lg)
        #expect(workspaces.active == 2)
    }

    @Test func twoReturningDisplaysDontFightOverOneWorkspace() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], main: laptop)
        workspaces.activate(2)
        workspaces.setDisplays([laptop], main: laptop)
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.focus(display: laptop)
        workspaces.swapFocused(with: asus)
        workspaces.setDisplays([laptop], main: laptop)
        // The LG and the ASUS both last showed workspace 3.
        workspaces.setDisplays([asus, laptop, lg], main: laptop)
        #expect(workspaces.shown == [asus: 2, laptop: 0, lg: 3])
    }

    @Test func startingWithoutADisplayStillGivesTheMainOneItsOwnBack() throws {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], main: laptop)
        workspaces.activate(5)
        workspaces.focus(display: lg)
        let state = SavedState(workspaces: workspaces, minimumWidths: [:])
        var saved = try #require(SavedState.decode(JSONEncoder().encode(state))).workspaces
        saved = saved.restored(tiled: [window(1), window(2)], floating: [], home: { _ in nil }, width: { _ in 0.5 })
        saved.setDisplays([laptop], main: laptop)
        #expect(saved.shown == [laptop: 2])
        saved.setDisplays([laptop, lg], main: laptop)
        #expect(saved.shown == [laptop: 5, lg: 2])
    }

    @Test func movingTheWorkspaceSwapsTheDisplays() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], main: laptop)
        workspaces.addTiled(window(3), to: 2, width: 0.5)
        workspaces.swapFocused(with: lg)
        #expect(workspaces.shown == [laptop: 2, lg: 0])
        #expect(workspaces.focusedDisplay == lg)
        #expect(workspaces.active == 0)
    }

    @Test func movingOntoAnEmptyDisplayLeavesTheNextWorkspaceWithWindowsBehind() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], main: laptop)
        workspaces.swapFocused(with: lg)
        #expect(workspaces.shown == [laptop: 1, lg: 0])
        #expect(workspaces.active == 0)
    }

    @Test func withNothingElseToShowTheEmptyWorkspaceComesBack() {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1), to: 0, width: 0.5)
        workspaces.setDisplays([laptop, lg], main: laptop)
        workspaces.swapFocused(with: lg)
        #expect(workspaces.shown == [laptop: 1, lg: 0])
        #expect(workspaces.spaces[1].windows.isEmpty)
    }

    @Test func closingTheLidAtTheLGKeepsTheWorkspaceYoureOn() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([laptop, lg], main: laptop)
        #expect(workspaces.shown[lg] == 2)
        workspaces.setDisplays([lg], main: lg)
        #expect(workspaces.shown == [lg: 0])
        #expect(workspaces.active == 0)
        #expect(workspaces.focusedDisplay == lg)
    }

    @Test func newDisplaysStayWithinTheWorkspacesTheKeysOffer() {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop, limit: 2)
        #expect(workspaces.shown[asus] == 1)
    }

    @Test func eachDisplaysWorkspaceSurvivesARestart() throws {
        var workspaces = onTheLaptop()
        workspaces.setDisplays([asus, laptop], main: laptop)
        workspaces.activate(2)
        let state = SavedState(workspaces: workspaces, minimumWidths: [:])
        var saved = try #require(SavedState.decode(JSONEncoder().encode(state))).workspaces
        #expect(saved.shown.isEmpty)
        saved = saved.restored(tiled: [window(1), window(2)], floating: [], home: { _ in nil }, width: { _ in 0.5 })
        saved.setDisplays([laptop, asus], main: laptop)
        #expect(saved.shown == [laptop: 0, asus: 2])
        #expect(saved.focusedDisplay == asus)
    }

    @Test func beforeTheDisplaysAreKnownOnlyTheActiveWorkspaceIsVisible() {
        var workspaces = Workspaces()
        workspaces.activate(3)
        #expect(workspaces.isVisible(3))
        #expect(!workspaces.isVisible(0))
    }

    @Test func focusingAnotherDisplayOrMovingTheWorkspaceKeepsAPresentationRunning() {
        #expect(Command.focusNextDisplay.keepsPresentation)
        #expect(Command.moveWorkspaceToNextDisplay.keepsPresentation)
        #expect(!Command.sendToNextDisplay.keepsPresentation)
    }

    @Test func sendingOneWindowToTheNextDisplayHasNoKeyByDefault() {
        #expect(CommandCatalog.entry(named: "send.display.next")?.defaultKey == nil)
        #expect(CommandCatalog.entry(named: "display.move-workspace")?.defaultKey == "opt+shift+d")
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
