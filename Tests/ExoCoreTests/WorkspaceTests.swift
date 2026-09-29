// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation
import Testing

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

private func workspace(_ numbers: [UInt32], selected: UInt32? = nil, width: Double = 0.5) -> Workspace {
    var workspace = Workspace()
    for number in numbers {
        workspace.append(window(number), width: width)
    }
    if let selected {
        workspace.select(window(selected))
    }
    return workspace
}

private let presets = [1.0 / 3, 1.0 / 2, 2.0 / 3]

@Suite("Workspace")
struct WorkspaceTests {
    @Test func insertAddsAColumnRightOfTheSelectionAndSelectsIt() {
        var strip = workspace([1, 2, 3], selected: 1)
        strip.insert(window(4), width: 0.5)
        #expect(strip.windows == [window(1), window(4), window(2), window(3)])
        #expect(strip.selection == window(4))
    }

    @Test func insertIntoAnEmptyWorkspace() {
        var strip = Workspace()
        strip.insert(window(1), width: 0.5)
        #expect(strip.windows == [window(1)])
        #expect(strip.selection == window(1))
    }

    @Test func insertIgnoresAWindowThatIsAlreadyThere() {
        var strip = workspace([1, 2], selected: 2)
        strip.insert(window(1), width: 0.5)
        #expect(strip.windows == [window(1), window(2)])
        #expect(strip.selection == window(2))
    }

    @Test func removingTheSelectionSelectsThePreviouslySelectedWindow() {
        var strip = workspace([1, 2, 3], selected: 1)
        strip.select(window(3))
        strip.remove(window(3))
        #expect(strip.windows == [window(1), window(2)])
        #expect(strip.selection == window(1))
    }

    @Test func removingTheSelectionWithoutHistorySelectsTheColumnThatSlidIn() {
        var strip = workspace([1, 2, 3], selected: 2)
        strip.remove(window(2))
        #expect(strip.selection == window(3))
    }

    @Test func removingTheLastColumnSelectsTheOneLeftOfIt() {
        var strip = workspace([1, 2, 3], selected: 3)
        strip.remove(window(3))
        #expect(strip.selection == window(2))
    }

    @Test func removingAnotherWindowKeepsTheSelection() {
        var strip = workspace([1, 2, 3], selected: 1)
        strip.remove(window(2))
        #expect(strip.windows == [window(1), window(3)])
        #expect(strip.selection == window(1))
    }

    @Test func removingTheOnlyWindowEmptiesTheWorkspace() {
        var strip = workspace([1], selected: 1)
        strip.remove(window(1))
        #expect(strip.columns.isEmpty)
        #expect(strip.selection == nil)
    }

    @Test func focusMovesBetweenColumns() {
        var strip = workspace([1, 2, 3], selected: 2)
        strip.focus(.right, wrap: false)
        #expect(strip.selection == window(3))
        strip.focus(.left, wrap: false)
        #expect(strip.selection == window(2))
    }

    @Test func focusWrapsAroundOnlyWhenAsked() {
        var strip = workspace([1, 2, 3], selected: 3)
        strip.focus(.right, wrap: false)
        #expect(strip.selection == window(3))
        strip.focus(.right, wrap: true)
        #expect(strip.selection == window(1))
        strip.focus(.left, wrap: true)
        #expect(strip.selection == window(3))
    }

    @Test func focusWithoutASelectionPicksTheFirstColumn() {
        var strip = workspace([1, 2])
        strip.focus(.right, wrap: true)
        #expect(strip.selection == window(1))
    }

    @Test func moveColumnSwapsWithItsNeighbourAndStopsAtTheEnds() {
        var strip = workspace([1, 2, 3], selected: 1)
        strip.moveSelectedColumn(.right)
        #expect(strip.windows == [window(2), window(1), window(3)])
        strip.moveSelectedColumn(.left)
        strip.moveSelectedColumn(.left)
        #expect(strip.windows == [window(1), window(2), window(3)])
        #expect(strip.selection == window(1))
    }

    @Test func widthCyclesThroughThePresetsAndWraps() {
        var strip = workspace([1], selected: 1)
        strip.cycleSelectedWidth(forward: true, presets: presets)
        #expect(strip.columns[0].width == 2.0 / 3)
        strip.cycleSelectedWidth(forward: true, presets: presets)
        #expect(strip.columns[0].width == 1.0 / 3)
        strip.cycleSelectedWidth(forward: false, presets: presets)
        #expect(strip.columns[0].width == 2.0 / 3)
    }

    @Test func aWidthBetweenPresetsStepsToTheNextOneInThatDirection() {
        var wider = workspace([1], selected: 1, width: 0.4)
        wider.cycleSelectedWidth(forward: true, presets: presets)
        #expect(wider.columns[0].width == 0.5)

        var narrower = workspace([1], selected: 1, width: 0.4)
        narrower.cycleSelectedWidth(forward: false, presets: presets)
        #expect(narrower.columns[0].width == 1.0 / 3)
    }

    @Test func restoringKeepsTheSavedLayoutDropsGoneWindowsAndAppendsNewOnes() {
        var saved = workspace([1, 2, 3], selected: 2)
        saved.cycleSelectedWidth(forward: true, presets: presets)
        let restored = saved.restored(keeping: [window(4), window(3), window(2)]) { _ in 0.5 }
        #expect(restored.windows == [window(2), window(3), window(4)])
        #expect(restored.columns[0].width == 2.0 / 3)
        #expect(restored.selection == window(2))
    }

    @Test func savedStateSurvivesAJSONRoundTrip() throws {
        var strip = workspace([1, 2], selected: 2)
        _ = strip.stackSelected(.left, limit: 3)
        strip.adjustSelectedHeight(by: 0.1)
        let state = SavedState(workspace: strip, minimumWidths: [window(1): 600])
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(SavedState.self, from: data) == state)
    }

    @Test func fullWidthTogglesBackToThePreviousWidth() {
        var strip = workspace([1], selected: 1)
        strip.cycleSelectedWidth(forward: false, presets: presets)
        strip.toggleSelectedFullWidth(fallbackWidth: 0.5)
        #expect(strip.columns[0].width == 1)
        strip.toggleSelectedFullWidth(fallbackWidth: 0.5)
        #expect(strip.columns[0].width == 1.0 / 3)
    }
}
