// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoMac
import SwiftUI

/// The settings window (DESIGN.md §6.9): a tab per part of config.toml, in the toolbar.
@MainActor
final class SettingsWindow {
    let model: SettingsModel
    private lazy var window: NSWindow = makeWindow()

    init(store: ConfigStore) {
        model = SettingsModel(store: store)
    }

    func show() {
        model.reloaded()
        NSApp.activate()
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(tab("Layout", "rectangle.split.3x1", LayoutTab(model: model)))
        tabs.addTabViewItem(tab("Animation", "wind", AnimationTab(model: model)))
        tabs.addTabViewItem(tab("Border", "square.dashed", BorderTab(model: model)))
        tabs.addTabViewItem(tab("Workspaces", "square.grid.3x3", WorkspacesTab(model: model)))
        tabs.addTabViewItem(tab("Keys", "keyboard", KeysTab(model: model)))
        tabs.addTabViewItem(tab("Rules", "checklist", RulesTab(model: model)))
        tabs.addTabViewItem(tab("Updates", "arrow.down.circle", UpdatesTab(model: model)))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.toolbarStyle = .preference
        window.setContentSize(NSSize(width: 560, height: 470))
        window.contentMinSize = NSSize(width: 520, height: 300)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("Settings")
        // A shortcut being recorded gives exowm its keys back once the window closes or exowm
        // goes to the background.
        let center = NotificationCenter.default
        for (name, object) in [(NSWindow.willCloseNotification, window as AnyObject), (NSApplication.didResignActiveNotification, NSApp)] {
            center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.stopRecording() }
            }
        }
        return window
    }

    private func tab(_ title: String, _ symbol: String, _ view: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: view)
        // The window keeps its size from tab to tab; forms scroll.
        controller.sizingOptions = []
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
}
