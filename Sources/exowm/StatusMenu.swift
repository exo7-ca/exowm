// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import ExoMac

/// The menu-bar item: a few status lines and commands.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    var onListWindows: (() -> Void)?
    var onMenuWillOpen: (() -> Void)?
    var windowListFile: URL? {
        didSet { openListItem.isEnabled = windowListFile != nil }
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let permissionItem = NSMenuItem(title: "Accessibility: checking…", action: nil, keyEquivalent: "")
    private let conflictItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let windowsItem = NSMenuItem(title: "Windows: not listed yet", action: nil, keyEquivalent: "")
    private let openListItem = NSMenuItem(title: "Open Window List", action: nil, keyEquivalent: "")

    override init() {
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        menu.addItem(statusLine("\(AppInfo.name) \(AppInfo.version)"))
        permissionItem.target = self
        menu.addItem(permissionItem)
        conflictItem.isEnabled = false
        conflictItem.isHidden = true
        menu.addItem(conflictItem)
        windowsItem.isEnabled = false
        menu.addItem(windowsItem)
        menu.addItem(.separator())
        menu.addItem(command("List Windows", #selector(listWindows), key: "l"))
        openListItem.action = #selector(openWindowList)
        openListItem.target = self
        openListItem.isEnabled = false
        menu.addItem(openListItem)
        menu.addItem(.separator())
        menu.addItem(command("Quit \(AppInfo.name)", #selector(quit), key: "q"))

        statusItem.menu = menu
        setSymbol("rectangle.split.3x1")
    }

    func showPermission(granted: Bool) {
        if granted {
            permissionItem.title = "Accessibility: granted"
            permissionItem.action = nil
            permissionItem.isEnabled = false
        } else {
            permissionItem.title = "Accessibility: not granted. Open Settings…"
            permissionItem.action = #selector(openAccessibilitySettings)
            permissionItem.isEnabled = true
        }
        setSymbol(granted ? "rectangle.split.3x1" : "exclamationmark.triangle")
    }

    func showOtherWindowManagers(_ names: [String]) {
        conflictItem.title = "Also running: \(names.joined(separator: ", "))"
        conflictItem.isHidden = names.isEmpty
    }

    func showWindowCounts(_ counts: WindowReport.Counts) {
        windowsItem.title = "Windows: \(counts.total) (\(counts.tile) tile · \(counts.float) float · \(counts.ignore) ignore)"
    }

    func menuWillOpen(_ menu: NSMenu) {
        onMenuWillOpen?()
    }

    @objc private func listWindows() {
        onListWindows?()
    }

    @objc private func openWindowList() {
        if let windowListFile {
            NSWorkspace.shared.open(windowListFile)
        }
    }

    @objc private func openAccessibilitySettings() {
        NSWorkspace.shared.open(AccessibilityPermission.settingsURL)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func statusLine(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func command(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func setSymbol(_ name: String) {
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: AppInfo.name)
    }
}
