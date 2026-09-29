// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import QuartzCore

/// The ring around the focused window (DESIGN.md §6.7): a click-through panel ordered right below
/// the window, so the ring shows in the gap around it and never covers the window itself.
@MainActor
public final class FocusBorder {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        /// Windows reaching past the screen edge keep their ring there too.
        override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
            frameRect
        }
    }

    public var settings = BorderSettings() {
        didSet {
            guard settings != oldValue else { return }
            restyle()
            if !settings.enabled { hide() }
        }
    }

    /// The window the ring is around, while it shows.
    public private(set) var window: UInt32?
    private var panel: Panel?
    private let ring = CALayer()

    public init() {
        // No implicit animations: the ring moves with the window, frame by frame.
        ring.actions = [
            "bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull(), "borderWidth": NSNull(),
            "borderColor": NSNull(),
        ]
        ring.cornerCurve = .continuous
        restyle()
    }

    /// Puts the ring around `frame`, in global top-left-origin coordinates, of `window`, whose
    /// corners are rounded by `cornerRadius`. `reorder` tucks the ring right below the window
    /// again, in case the window was raised since.
    public func show(around frame: CGRect, of window: UInt32, cornerRadius: Double, reorder: Bool) {
        guard settings.enabled else { return }
        let width = settings.width
        let panelFrame = ScreenGeometry.appKitFrame(frame.insetBy(dx: -width, dy: -width))
        let panel = panel ?? makePanel(frame: panelFrame)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if panel.frame.size != panelFrame.size {
            panel.setFrame(panelFrame, display: false)
        } else if panel.frame.origin != panelFrame.origin {
            panel.setFrameOrigin(panelFrame.origin)
        }
        ring.frame = CGRect(origin: .zero, size: panelFrame.size)
        // Around a corner of radius r, the ring's outer edge has radius r + width.
        ring.cornerRadius = cornerRadius + width
        CATransaction.commit()
        if reorder || self.window != window || !panel.isVisible {
            panel.order(.below, relativeTo: Int(window))
        }
        self.window = window
    }

    public func hide() {
        panel?.orderOut(nil)
        window = nil
    }

    /// Blinks the ring to say no. Returns false if no ring is showing.
    public func flash() -> Bool {
        guard window != nil else { return false }
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 0, 1, 0, 1]
        blink.duration = 0.4
        ring.add(blink, forKey: "flash")
        return true
    }

    private func makePanel(frame: CGRect) -> Panel {
        let panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        // The level of the windows exowm manages, so it can sit right below one of them.
        panel.level = .normal
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.addSublayer(ring)
        panel.contentView = view
        self.panel = panel
        return panel
    }

    private func restyle() {
        let color = settings.color
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.borderWidth = settings.width
        ring.borderColor = CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        CATransaction.commit()
    }
}
