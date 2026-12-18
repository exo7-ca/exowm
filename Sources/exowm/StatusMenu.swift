// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoMac

/// The menu-bar item: a few status lines and commands.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    var onListWindows: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onMenuWillOpen: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onCheckForUpdates: (() -> Void)?
    var onOpenConfig: (() -> Void)?
    var onReloadConfig: (() -> Void)?
    var onSelectWorkspace: ((Int) -> Void)?
    var windowListFile: URL? {
        didSet { openListItem.isEnabled = windowListFile != nil }
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let permissionItem = NSMenuItem(title: "Accessibility: checking…", action: nil, keyEquivalent: "")
    private let managerItem = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let conflictItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let configItem = NSMenuItem(title: "Config: loading…", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: nil, keyEquivalent: "p")
    private let workspacesItem = NSMenuItem(title: "Workspaces", action: nil, keyEquivalent: "")
    private let openListItem = NSMenuItem(title: "Open Window List", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")
    private var hasPermission = true
    private var isPaused = false

    override init() {
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        menu.addItem(statusLine("\(AppInfo.name) \(AppInfo.version)"))
        permissionItem.target = self
        menu.addItem(permissionItem)
        managerItem.isEnabled = false
        menu.addItem(managerItem)
        conflictItem.isEnabled = false
        conflictItem.isHidden = true
        menu.addItem(conflictItem)
        configItem.isEnabled = false
        menu.addItem(configItem)
        menu.addItem(.separator())
        workspacesItem.submenu = NSMenu()
        menu.addItem(workspacesItem)
        pauseItem.action = #selector(togglePause)
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(command("Settings…", #selector(openSettings), key: ","))
        menu.addItem(command("Check for Updates…", #selector(checkForUpdates), key: ""))
        menu.addItem(command("Open Config File", #selector(openConfig), key: ""))
        menu.addItem(command("Reload Config", #selector(reloadConfig), key: "r"))
        menu.addItem(command("List Windows", #selector(listWindows), key: "l"))
        openListItem.action = #selector(openWindowList)
        openListItem.target = self
        openListItem.isEnabled = false
        menu.addItem(openListItem)
        menu.addItem(.separator())
        loginItem.action = #selector(toggleOpenAtLogin)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(command("Quit \(AppInfo.name)", #selector(quit), key: "q"))

        statusItem.menu = menu
        statusItem.button?.imagePosition = .imageLeading
        updateSymbol()
    }

    func showPermission(granted: Bool) {
        hasPermission = granted
        if granted {
            permissionItem.title = "Accessibility: granted"
            permissionItem.action = nil
            permissionItem.isEnabled = false
        } else {
            permissionItem.title = "Accessibility: not granted. Open Settings…"
            permissionItem.action = #selector(openAccessibilitySettings)
            permissionItem.isEnabled = true
        }
        updateSymbol()
    }

    /// `paused`: whether exowm is currently not managing windows; `pausedByUser` picks Pause or Resume.
    func showManager(_ text: String, paused: Bool, pausedByUser: Bool) {
        managerItem.title = text
        isPaused = paused
        pauseItem.title = pausedByUser ? "Resume" : "Pause"
        updateSymbol()
    }

    func showOtherWindowManagers(_ names: [String]) {
        conflictItem.title = "Also running: \(names.joined(separator: ", "))"
        conflictItem.isHidden = names.isEmpty
    }

    /// Each display's workspace next to the icon (its label, or its number), left to right like the
    /// displays, the focused display's brighter: macOS puts the same item on every display's menu bar.
    /// Every workspace is in a submenu, one section per display: a check for the active one, a dash
    /// for ones on other displays.
    func showWorkspaces(
        active: Int, count: Int, labels: [Int: String], windowCounts: [Int], shown: Set<Int>,
        displays: [WindowManager.DisplaySummary], focusedDisplay: Int
    ) {
        func name(_ index: Int) -> String { labels[index] ?? "\(index + 1)" }
        if displays.count > 1 {
            let title = NSMutableAttributedString(string: " ")
            for (position, display) in displays.enumerated() {
                if position > 0 { title.append(NSAttributedString(string: " · ", attributes: [.foregroundColor: NSColor.tertiaryLabelColor])) }
                let colour: NSColor = position == focusedDisplay ? .labelColor : .tertiaryLabelColor
                title.append(NSAttributedString(string: name(display.workspace), attributes: [.foregroundColor: colour]))
            }
            title.addAttribute(.font, value: NSFont.menuBarFont(ofSize: 0), range: NSRange(location: 0, length: title.length))
            statusItem.button?.attributedTitle = title
        } else {
            statusItem.button?.title = " " + name(active)
        }
        let starts = Set(displays.dropFirst().map(\.range.lowerBound))
        let submenu = NSMenu()
        for index in 0 ..< count {
            if starts.contains(index) { submenu.addItem(.separator()) }
            let windows = windowCounts.indices.contains(index) ? windowCounts[index] : 0
            let name = labels[index].map { "\(index + 1) \($0)" } ?? "\(index + 1)"
            let contents = windows == 0 ? "empty" : "\(windows) window\(windows == 1 ? "" : "s")"
            let item = NSMenuItem(title: "\(name) — \(contents)", action: #selector(selectWorkspace(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == active ? .on : shown.contains(index) ? .mixed : .off
            submenu.addItem(item)
        }
        workspacesItem.submenu = submenu
    }

    /// `details` (warnings, or the error) go in a submenu.
    func showConfig(_ title: String, details: [String]) {
        configItem.title = title
        if details.isEmpty {
            configItem.submenu = nil
            configItem.isEnabled = false
        } else {
            let submenu = NSMenu()
            for detail in details {
                submenu.addItem(statusLine(detail))
            }
            configItem.submenu = submenu
            configItem.isEnabled = true
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = LoginItem.isEnabled ? .on : .off
        onMenuWillOpen?()
    }

    @objc private func toggleOpenAtLogin() {
        if let problem = LoginItem.setEnabled(!LoginItem.isEnabled) {
            Log.app.error("couldn't change Open at Login: \(problem, privacy: .public)")
            NSSound.beep()
        }
        loginItem.state = LoginItem.isEnabled ? .on : .off
    }

    @objc private func selectWorkspace(_ sender: NSMenuItem) {
        onSelectWorkspace?(sender.tag)
    }

    @objc private func togglePause() {
        onTogglePause?()
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func checkForUpdates() {
        onCheckForUpdates?()
    }

    @objc private func openConfig() {
        onOpenConfig?()
    }

    @objc private func reloadConfig() {
        onReloadConfig?()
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

    /// The app icon's three columns, or a symbol for when exowm isn't managing windows.
    private func updateSymbol() {
        if !hasPermission || isPaused {
            let name = !hasPermission ? "exclamationmark.triangle" : "pause.circle"
            statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: AppInfo.name)
        } else {
            statusItem.button?.image = Self.columns
        }
    }

    /// The app icon (Scripts/icon.swift) as a template for the menu bar, which tints it: one colour, so
    /// shades stand for the icon's colours, the focused column in full.
    private static let columns: NSImage = {
        let width: CGFloat = 5, gap: CGFloat = 1.5, height: CGFloat = 14.5, half = (height - gap) / 2
        let image = NSImage(size: NSSize(width: 3 * width + 2 * gap, height: height), flipped: false) { _ in
            let blocks: [(NSRect, CGFloat)] = [
                (NSRect(x: 0, y: 0, width: width, height: height), 1),
                (NSRect(x: width + gap, y: half + gap, width: width, height: half), 0.75),
                (NSRect(x: width + gap, y: 0, width: width, height: half), 0.4),
                (NSRect(x: 2 * (width + gap), y: 0, width: width, height: height), 0.75),
            ]
            for (rect, alpha) in blocks {
                NSColor.black.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 1.2, yRadius: 1.2).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = AppInfo.name
        return image
    }()
}
