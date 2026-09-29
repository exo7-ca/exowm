// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import ExoCore
import Foundation
import Testing

private let window = WindowID(pid: 1, number: 1)
/// A ProMotion display's frame time.
private let frameTime = 1.0 / 120

/// Steps `motion` a frame at a time from `start`: every origin `window` went through, and when it arrived.
private func run(_ motion: WindowMotion, from start: TimeInterval = 0) -> (path: [CGPoint], arrival: TimeInterval?) {
    var path: [CGPoint] = []
    var time = start
    while time < start + 5 {
        time += frameTime
        for step in motion.step(to: time) where step.window == window {
            path.append(step.origin)
            if step.arrived { return (path, time) }
        }
    }
    return (path, nil)
}

@Suite("Window motion")
struct WindowMotionTests {
    @Test func aWindowGlidesToItsTargetInAThirdOfASecond() throws {
        let motion = WindowMotion()
        motion.move(window, from: CGPoint(x: 0, y: 46), to: CGPoint(x: 1000, y: 46), at: 0)
        let (path, arrival) = run(motion)
        let arrived = try #require(arrival)
        #expect(arrived > 0.3 && arrived < 0.4)
        #expect(path.last == CGPoint(x: 1000, y: 46))
        #expect(path.allSatisfy { $0.y == 46 && $0.x <= 1000 })
        #expect(zip(path, path.dropFirst()).allSatisfy { $0.x <= $1.x })
        #expect(!motion.isMoving)
        #expect(motion.step(to: 10).isEmpty)
    }

    @Test func itStartsQuicklyAndSettlesGently() throws {
        let motion = WindowMotion()
        motion.move(window, from: .zero, to: CGPoint(x: 1000, y: 0), at: 0)
        let path = [CGPoint.zero] + run(motion).path
        let steps = zip(path, path.dropFirst()).map { $1.x - $0.x }
        let fastest = try #require(steps.indices.max { steps[$0] < steps[$1] })
        #expect(fastest < steps.count / 3)
        #expect(steps.suffix(5).allSatisfy { $0 < 5 })
    }

    @Test func aNewTargetKeepsThePositionAndSpeed() throws {
        let motion = WindowMotion()
        motion.move(window, from: .zero, to: CGPoint(x: 1000, y: 0), at: 0)
        let now = 0.05
        let here = try #require(motion.origin(of: window, at: now))
        motion.move(window, from: here, to: CGPoint(x: -1000, y: 0), at: now)
        #expect(motion.origin(of: window, at: now) == here)
        // Carried on to the right for a moment before turning back.
        #expect(try #require(motion.origin(of: window, at: now + frameTime)).x > here.x)
        let (path, arrival) = run(motion, from: now)
        #expect(arrival != nil)
        #expect(path.last == CGPoint(x: -1000, y: 0))
    }

    @Test func aWindowAlreadyThereArrivesAtOnce() {
        let motion = WindowMotion()
        motion.move(window, from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5), at: 0)
        let steps = motion.step(to: frameTime)
        #expect(steps.map(\.origin) == [CGPoint(x: 5, y: 5)])
        #expect(steps.map(\.arrived) == [true])
    }

    @Test func stifferSpringsArriveSooner() throws {
        func arrival(stiffness: Double) throws -> TimeInterval {
            let motion = WindowMotion(settings: AnimationSettings(stiffness: stiffness))
            motion.move(window, from: .zero, to: CGPoint(x: 1000, y: 0), at: 0)
            return try #require(run(motion).arrival)
        }
        #expect(try arrival(stiffness: 2000) < arrival(stiffness: 800))
        #expect(try arrival(stiffness: 800) < arrival(stiffness: 300))
    }

    @Test func lowDampingOvershoots() {
        let motion = WindowMotion(settings: AnimationSettings(dampingRatio: 0.5))
        motion.move(window, from: .zero, to: CGPoint(x: 1000, y: 0), at: 0)
        let (path, arrival) = run(motion)
        #expect(path.contains { $0.x > 1000 })
        #expect(arrival != nil)
    }

    @Test func stoppedWindowsAreForgotten() {
        let motion = WindowMotion()
        let other = WindowID(pid: 1, number: 2)
        motion.move(window, from: .zero, to: CGPoint(x: 100, y: 0), at: 0)
        motion.move(other, from: .zero, to: CGPoint(x: 100, y: 0), at: 0)
        motion.stop(window)
        #expect(!motion.isMoving(window))
        #expect(motion.origin(of: window, at: 0.1) == nil)
        #expect(motion.stopAll() == [other])
        #expect(!motion.isMoving)
    }
}
