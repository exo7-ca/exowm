// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import Foundation

/// The `[animation]` options of config.toml (DESIGN.md §6.6).
public struct AnimationSettings: Equatable, Sendable {
    public var enabled: Bool
    /// Higher is faster. 800 is niri's feel, and OmniWM's.
    public var stiffness: Double
    /// 1 stops without overshooting; lower values bounce.
    public var dampingRatio: Double

    public init(enabled: Bool = true, stiffness: Double = 800, dampingRatio: Double = 1) {
        self.enabled = enabled
        self.stiffness = stiffness
        self.dampingRatio = dampingRatio
    }
}

/// Windows on their way to new positions (DESIGN.md §6.6): a spring per axis, sampled at the times
/// frames will be shown. A window sent somewhere else while moving keeps its speed, so quick commands
/// blend into one motion.
public final class WindowMotion {
    public struct Step: Equatable, Sendable {
        public let window: WindowID
        public let origin: CGPoint
        /// Reached its target: this is the last step for it.
        public let arrived: Bool
    }

    private struct Motion {
        let x: SpringAnimation
        let y: SpringAnimation

        func origin(at time: TimeInterval) -> CGPoint {
            CGPoint(x: x.value(at: time), y: y.value(at: time))
        }

        func hasArrived(at time: TimeInterval) -> Bool {
            x.isComplete(at: time) && y.isComplete(at: time)
        }
    }

    public var settings: AnimationSettings
    private var motions: [WindowID: Motion] = [:]

    public init(settings: AnimationSettings = AnimationSettings()) {
        self.settings = settings
    }

    public var isMoving: Bool {
        !motions.isEmpty
    }

    public func isMoving(_ window: WindowID) -> Bool {
        motions[window] != nil
    }

    /// Where a moving window is at `time`, or `nil` if it isn't moving.
    public func origin(of window: WindowID, at time: TimeInterval) -> CGPoint? {
        motions[window]?.origin(at: time)
    }

    /// Sends `window` from `origin` towards `target`. A window that was already moving keeps its speed.
    public func move(_ window: WindowID, from origin: CGPoint, to target: CGPoint, at time: TimeInterval) {
        let current = motions[window]
        let config = SpringConfig(
            dampingRatio: settings.dampingRatio, stiffness: settings.stiffness, epsilon: 0.0001, velocityEpsilon: 0.01
        )
        func spring(_ from: Double, _ to: Double, _ velocity: Double?) -> SpringAnimation {
            SpringAnimation(from: from, to: to, initialVelocity: velocity ?? 0, startTime: time, config: config)
        }
        motions[window] = Motion(
            x: spring(origin.x, target.x, current?.x.velocity(at: time)),
            y: spring(origin.y, target.y, current?.y.velocity(at: time))
        )
    }

    public func stop(_ window: WindowID) {
        motions[window] = nil
    }

    /// Stops every window, returning the ones that were moving.
    @discardableResult
    public func stopAll() -> [WindowID] {
        defer { motions = [:] }
        return Array(motions.keys)
    }

    /// Every moving window's origin at `time`. A window that has arrived gets one last step, then stops.
    public func step(to time: TimeInterval) -> [Step] {
        var steps: [Step] = []
        for (window, motion) in motions {
            let arrived = motion.hasArrived(at: time)
            steps.append(Step(window: window, origin: motion.origin(at: time), arrived: arrived))
            if arrived { motions[window] = nil }
        }
        return steps
    }
}
