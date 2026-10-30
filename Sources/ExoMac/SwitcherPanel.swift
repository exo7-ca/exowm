// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore

/// One workspace, or one column, in a switcher.
public struct SwitcherCard: Sendable {
    public let index: Int
    /// The number, and the label if there is one.
    public let title: String
    /// "here", the display showing it, "empty", or how many windows it has.
    public let status: String
    public let miniature: Miniature
    public let isEmpty: Bool

    public init(index: Int, title: String, status: String, miniature: Miniature, isEmpty: Bool) {
        self.index = index
        self.title = title
        self.status = status
        self.miniature = miniature
        self.isEmpty = isEmpty
    }
}

/// The ⌥W workspace switcher (DESIGN.md §3.13): a row of cards in the middle of a display, each a
/// miniature of a workspace. It never takes keyboard focus away from the window in use: exowm drives
/// it with its own keys.
@MainActor
public final class SwitcherPanel {
    /// A card was clicked.
    public var onChoose: ((Int) -> Void)?
    public private(set) var isShowing = false
    private var panel: NSPanel?
    private let view = SwitcherView()

    public init() {}

    /// Shows `cards` in the middle of `area` (a display's visible frame, in AppKit coordinates), in
    /// the display's proportions or `cardAspect` (height over width).
    public func show(
        _ cards: [SwitcherCard], selected: Int, icons: [pid_t: NSImage], accent: NSColor, in area: CGRect, cardAspect: CGFloat? = nil
    ) {
        view.cards = cards
        view.selected = selected
        view.icons = icons
        view.accent = accent
        view.iconSide = cardAspect == nil ? 30 : 48
        let size = view.layout(maxWidth: area.width * 0.92, screenAspect: cardAspect ?? area.height / max(area.width, 1))
        let panel = panel ?? makePanel()
        panel.setFrame(
            CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height),
            display: false
        )
        view.needsDisplay = true
        panel.orderFrontRegardless()
        isShowing = true
    }

    public func select(_ index: Int) {
        view.selected = index
        view.needsDisplay = true
    }

    public func hide() {
        panel?.orderOut(nil)
        isShowing = false
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .vibrantDark)
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 20
        background.layer?.masksToBounds = true
        view.autoresizingMask = [.width, .height]
        background.addSubview(view)
        panel.contentView = background
        view.frame = background.bounds
        view.onClick = { [weak self] index in self?.onChoose?(index) }
        self.panel = panel
        return panel
    }
}

/// Draws the cards: each workspace's columns at their proportions, its windows as their apps' icons,
/// the part on screen outlined, and its number and status underneath.
private final class SwitcherView: NSView {
    var cards: [SwitcherCard] = []
    var selected = 0
    var icons: [pid_t: NSImage] = [:]
    var accent = NSColor.controlAccentColor
    /// The largest an app icon gets in a window's tile.
    var iconSide: CGFloat = 30
    var onClick: ((Int) -> Void)?
    private var cardRects: [CGRect] = []

    private static let padding: CGFloat = 22
    private static let spacing: CGFloat = 14
    private static let labelHeight: CGFloat = 42

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    /// Sizes the cards to fit `maxWidth` in the screen's proportions; returns the panel's size.
    func layout(maxWidth: CGFloat, screenAspect: CGFloat) -> CGSize {
        let count = CGFloat(max(cards.count, 1))
        let width = min(190, max(90, ((maxWidth - 2 * Self.padding - (count - 1) * Self.spacing) / count).rounded(.down)))
        let height = (width * screenAspect).rounded()
        cardRects = cards.indices.map { index in
            CGRect(x: Self.padding + CGFloat(index) * (width + Self.spacing), y: Self.padding, width: width, height: height)
        }
        return CGSize(width: 2 * Self.padding + count * width + (count - 1) * Self.spacing, height: 2 * Self.padding + height + Self.labelHeight)
    }

    override func draw(_: NSRect) {
        for (card, rect) in zip(cards, cardRects) {
            draw(card, in: rect, isSelected: card.index == selected)
        }
    }

    private func draw(_ card: SwitcherCard, in rect: CGRect, isSelected: Bool) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSColor.white.withAlphaComponent(isSelected ? 0.16 : 0.07).setFill()
        shape.fill()

        let inside = rect.insetBy(dx: 6, dy: 6)
        func place(_ frame: CGRect) -> CGRect {
            CGRect(
                x: inside.minX + frame.minX * inside.width, y: inside.minY + frame.minY * inside.height,
                width: frame.width * inside.width, height: frame.height * inside.height
            )
        }
        for tile in card.miniature.tiles {
            let tileRect = place(tile.frame).insetBy(dx: 0.5, dy: 0.5)
            guard tileRect.width > 2, tileRect.height > 2 else { continue }
            NSColor.white.withAlphaComponent(0.2).setFill()
            NSBezierPath(roundedRect: tileRect, xRadius: 3, yRadius: 3).fill()
            let side = min(iconSide, tileRect.width - 6, tileRect.height - 6)
            if side >= 10, let icon = icons[tile.window.pid] {
                icon.draw(
                    in: CGRect(x: tileRect.midX - side / 2, y: tileRect.midY - side / 2, width: side, height: side),
                    from: .zero, operation: .sourceOver, fraction: card.isEmpty ? 0.5 : 1, respectFlipped: true, hints: nil
                )
            }
        }
        if card.miniature.viewport.width < 0.999 {
            let viewport = NSBezierPath(roundedRect: place(card.miniature.viewport), xRadius: 4, yRadius: 4)
            NSColor.white.withAlphaComponent(0.45).setStroke()
            viewport.lineWidth = 1.5
            viewport.stroke()
        }
        if isSelected {
            accent.setStroke()
            shape.lineWidth = 3
            shape.stroke()
        }

        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: card.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(card.isEmpty ? 0.55 : 0.95),
            .paragraphStyle: centred,
        ]).draw(in: CGRect(x: rect.minX, y: rect.maxY + 6, width: rect.width, height: 18))
        NSAttributedString(string: card.status, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.white.withAlphaComponent(0.55),
            .paragraphStyle: centred,
        ]).draw(in: CGRect(x: rect.minX, y: rect.maxY + 24, width: rect.width, height: 16))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = zip(cards, cardRects).first(where: { $0.1.insetBy(dx: -6, dy: -6).contains(point) })?.0.index {
            onClick?(index)
        }
    }
}
