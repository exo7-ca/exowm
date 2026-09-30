// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import QuartzCore

/// Ticks once per refresh of the fastest display while started, with the time the coming frame will be
/// shown, so animations sample their springs for the moment the eye sees them (DESIGN.md §6.6).
/// Windows on a slower display just get steps it doesn't show.
@MainActor
public final class DisplayClock {
    /// The display link holds on to its target; this keeps it from holding the clock. It runs on the
    /// main run loop, so ticks arrive on the main thread.
    @MainActor
    private final class Target: NSObject {
        let tick: @MainActor (TimeInterval) -> Void

        init(tick: @escaping @MainActor (TimeInterval) -> Void) {
            self.tick = tick
        }

        @objc func step(_ link: CADisplayLink) {
            tick(link.targetTimestamp)
        }
    }

    private let target: Target
    private var link: CADisplayLink?

    public init(tick: @escaping @MainActor (TimeInterval) -> Void) {
        target = Target(tick: tick)
    }

    /// The clock's time now, for starting motions: the same timebase as the ticks.
    public var now: TimeInterval {
        CACurrentMediaTime()
    }

    public func start() {
        if link == nil, let screen = NSScreen.screens.max(by: { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }) {
            let link = screen.displayLink(target: target, selector: #selector(Target.step(_:)))
            // As fast as the display goes: 120 Hz on ProMotion, instead of a default that may be 60.
            let rate = Float(screen.maximumFramesPerSecond)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, rate), maximum: rate, preferred: rate)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        link?.isPaused = false
    }

    /// Stops ticking until the next `start()`.
    public func stop() {
        link?.isPaused = true
    }

    /// Follows the displays: the next `start()` ticks with whichever is now the fastest.
    public func reset() {
        link?.invalidate()
        link = nil
    }
}
