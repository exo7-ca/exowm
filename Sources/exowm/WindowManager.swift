// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import Carbon
import ExoCore
import ExoMac

/// M1's controller: one workspace on the main display (DESIGN.md §6.2). Everything here runs on the
/// main actor; ExoCore does the maths and ExoMac talks to macOS.
@MainActor
final class WindowManager {
    enum Status: Equatable {
        case starting
        case managing(windows: Int)
        /// `nil` reason: paused from the menu.
        case paused(reason: String?)
    }

    enum Command {
        case focus(Direction)
        case moveColumn(Direction)
        /// Left and right stack or pop depending on the window; up and down reorder the stack.
        case moveWindow(Direction)
        case stack(Direction)
        case pop(Direction)
        case cycleWidth(forward: Bool)
        case adjustWidth(Double)
        case toggleFullWidth
        case adjustHeight(Double)
        case resetHeight
        case balanceColumn
    }

    var onStatusChange: ((Status) -> Void)?
    private(set) var status = Status.starting {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }
    private(set) var isPausedByUser = false

    private let settings = LayoutSettings()
    private let queues = AppQueues()
    private let accessibility: AccessibilityService
    private let hotkeys = HotkeyCenter()
    private lazy var writer = FrameWriter(queues: queues) { [weak self] outcomes in
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.record(outcomes) }
        }
    }

    private var workspace = Workspace()
    private var area: CGRect?
    private var isManaging = false
    private var isAdopting = false
    /// A tiling window manager that is running; exowm waits for it to quit.
    private var blocker: String?

    /// The last placement sent to each window, and where the window really ended up.
    private var targets: [WindowID: Placement] = [:]
    private var settled: [WindowID: CGRect] = [:]
    /// Widths windows refused to go below; their columns are made at least this wide (DESIGN.md D11).
    private var minimumWidths: [WindowID: Double] = [:]
    private var appNames: [WindowID: String] = [:]
    private var lastWrite: [WindowID: ContinuousClock.Instant] = [:]
    private var driftChecks: Set<WindowID> = []
    private var snapBacks: [WindowID: [ContinuousClock.Instant]] = [:]

    private var focusIntent: (window: WindowID, deadline: ContinuousClock.Instant)?
    private var lastFocused: WindowID?
    private var rescanTimer: Timer?

    /// Moves reported this soon after exowm's own write are echoes of it (DESIGN.md §6.5).
    private static let echoWindow: Duration = .milliseconds(800)

    init() {
        accessibility = AccessibilityService(queues: queues)
    }

    /// Call once the Accessibility permission is granted.
    func start() {
        accessibility.onEvent = { [weak self] event in self?.handle(event) }
        accessibility.start()
        startRescanTimer()
        updateBlocker()
        updateManagement()
    }

    func setPaused(_ paused: Bool) {
        isPausedByUser = paused
        updateManagement()
    }

    /// Unparks every window before quitting; `completion` runs once the writes are done.
    func prepareToQuit(completion: @escaping @Sendable @MainActor () -> Void) {
        guard isManaging else {
            completion()
            return
        }
        stopManaging(completion: completion)
    }

    // MARK: Managing or not

    private func updateManagement() {
        if isPausedByUser || blocker != nil {
            if isManaging { stopManaging {} }
            status = .paused(reason: isPausedByUser ? nil : "\(blocker ?? "another window manager") is running")
        } else if !isManaging, !isAdopting {
            adoptWindows()
        }
    }

    private func updateBlocker() {
        let running = ConflictDetector.runningWindowManagers().first(where: \.blocksManagement)?.name
        if running != blocker {
            Log.app.notice("tiling window manager running: \(running ?? "none", privacy: .public)")
        }
        blocker = running
    }

    /// Takes over every eligible window on screen, in their current left-to-right order.
    private func adoptWindows() {
        isAdopting = true
        status = .starting
        accessibility.scanAll { [weak self] windows in
            guard let self else { return }
            self.isAdopting = false
            guard !self.isPausedByUser, self.blocker == nil else { return }
            self.area = ScreenGeometry.workingArea()
            self.workspace = Workspace()
            self.resetFrames()
            let tiled = windows
                .filter { Eligibility.classify($0.snapshot) == .tile }
                .sorted { ($0.snapshot.frame.minX, $0.snapshot.windowID) < ($1.snapshot.frame.minX, $1.snapshot.windowID) }
            for window in tiled {
                self.workspace.append(window.id, width: self.settings.defaultWidth)
                self.appNames[window.id] = window.snapshot.appName
            }
            self.isManaging = true
            self.registerHotkeys()
            Log.layout.notice("managing \(tiled.count) windows")
            self.selectFrontmostWindow()
        }
    }

    private func selectFrontmostWindow() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            relayout()
            return
        }
        accessibility.focusedWindow(of: pid) { [weak self] window in
            guard let self else { return }
            if let window, self.workspace.contains(window) {
                self.workspace.select(window)
                self.lastFocused = window
            } else if let first = self.workspace.windows.first {
                self.workspace.select(first)
            }
            self.relayout()
        }
    }

    private func stopManaging(completion: @escaping @Sendable @MainActor () -> Void) {
        isManaging = false
        hotkeys.unregisterAll()
        unparkAll()
        resetFrames()
        Log.layout.notice("stopped managing; parked windows moved back on screen")
        writer.whenIdle {
            MainActor.assumeIsolated { completion() }
        }
    }

    /// Moves every parked window fully back on screen, moving it as little as possible.
    private func unparkAll() {
        guard let area else { return }
        for (window, placement) in targets where placement.isParked {
            guard let element = accessibility.element(for: window) else { continue }
            var frame = placement.frame
            frame.origin.x = min(max(frame.minX, area.minX), max(area.maxX - frame.width, area.minX))
            writer.write(frame, to: window, element: element)
        }
    }

    private func resetFrames() {
        targets = [:]
        settled = [:]
        minimumWidths = [:]
        lastWrite = [:]
        driftChecks = []
        snapBacks = [:]
    }

    // MARK: Commands

    private func registerHotkeys() {
        // DESIGN.md §4; built in until the config file lands (M3).
        let bindings: [(KeyCombo, Command)] = [
            (KeyCombo(kVK_LeftArrow, optionKey), .focus(.left)),
            (KeyCombo(kVK_RightArrow, optionKey), .focus(.right)),
            (KeyCombo(kVK_UpArrow, optionKey), .focus(.up)),
            (KeyCombo(kVK_DownArrow, optionKey), .focus(.down)),
            (KeyCombo(kVK_LeftArrow, optionKey | shiftKey), .moveWindow(.left)),
            (KeyCombo(kVK_RightArrow, optionKey | shiftKey), .moveWindow(.right)),
            (KeyCombo(kVK_UpArrow, optionKey | shiftKey), .moveWindow(.up)),
            (KeyCombo(kVK_DownArrow, optionKey | shiftKey), .moveWindow(.down)),
            (KeyCombo(kVK_ANSI_LeftBracket, optionKey), .stack(.left)),
            (KeyCombo(kVK_ANSI_RightBracket, optionKey), .stack(.right)),
            (KeyCombo(kVK_ANSI_LeftBracket, optionKey | shiftKey), .pop(.left)),
            (KeyCombo(kVK_ANSI_RightBracket, optionKey | shiftKey), .pop(.right)),
            (KeyCombo(kVK_LeftArrow, controlKey | optionKey | shiftKey), .moveColumn(.left)),
            (KeyCombo(kVK_RightArrow, controlKey | optionKey | shiftKey), .moveColumn(.right)),
            (KeyCombo(kVK_ANSI_Period, optionKey), .cycleWidth(forward: true)),
            (KeyCombo(kVK_ANSI_Comma, optionKey), .cycleWidth(forward: false)),
            (KeyCombo(kVK_ANSI_Equal, optionKey), .adjustWidth(0.1)),
            (KeyCombo(kVK_ANSI_Minus, optionKey), .adjustWidth(-0.1)),
            (KeyCombo(kVK_ANSI_F, optionKey | shiftKey), .toggleFullWidth),
            (KeyCombo(kVK_ANSI_Equal, optionKey | shiftKey), .adjustHeight(0.1)),
            (KeyCombo(kVK_ANSI_Minus, optionKey | shiftKey), .adjustHeight(-0.1)),
            (KeyCombo(kVK_ANSI_R, controlKey | optionKey), .resetHeight),
            (KeyCombo(kVK_ANSI_B, optionKey | shiftKey), .balanceColumn),
        ]
        for (combo, command) in bindings {
            let registered = hotkeys.register(combo) { [weak self] in self?.perform(command) }
            if !registered {
                Log.app.error("couldn't register \(combo.description, privacy: .public); another app may hold it")
            }
        }
    }

    private func perform(_ command: Command) {
        guard isManaging else { return }
        switch command {
        case let .focus(direction):
            workspace.focus(direction, wrap: settings.wrapFocus)
            relayout()
            focusSelection()
        case let .moveColumn(direction):
            workspace.moveSelectedColumn(direction)
            relayout()
        case let .moveWindow(direction):
            finishMove(workspace.moveSelectedWindow(direction, limit: settings.maxWindowsPerColumn))
        case let .stack(direction):
            finishMove(workspace.stackSelected(direction, limit: settings.maxWindowsPerColumn))
        case let .pop(direction):
            finishMove(workspace.popSelected(direction))
        case let .cycleWidth(forward):
            workspace.cycleSelectedWidth(forward: forward, presets: settings.widthPresets)
            relayout()
        case let .adjustWidth(delta):
            workspace.adjustSelectedWidth(by: delta)
            relayout()
        case .toggleFullWidth:
            workspace.toggleSelectedFullWidth(fallbackWidth: settings.defaultWidth)
            relayout()
        case let .adjustHeight(delta):
            workspace.adjustSelectedHeight(by: delta)
            relayout()
        case .resetHeight:
            workspace.resetSelectedHeight()
            relayout()
        case .balanceColumn:
            workspace.balanceSelectedColumn()
            relayout()
        }
    }

    /// The moved window keeps focus, so only the layout changes. A full column says no with a beep,
    /// until the focus border can flash instead (M6).
    private func finishMove(_ result: MoveResult) {
        switch result {
        case .moved: relayout()
        case .refused: NSSound.beep()
        case .unchanged: break
        }
    }

    // MARK: Layout

    /// Scrolls to reveal the selection, then sends every window whose placement changed to the writer.
    private func relayout() {
        guard isManaging, let area else { return }
        workspace.scrollOffset = Layout.revealOffset(
            for: workspace, area: area, settings: settings, minimumWidths: minimumWidths
        )
        for (window, placement) in Layout.placements(
            for: workspace, area: area, settings: settings, minimumWidths: minimumWidths
        ) where targets[window] != placement {
            guard let element = accessibility.element(for: window) else { continue }
            targets[window] = placement
            lastWrite[window] = .now
            writer.write(placement.frame, to: window, element: element)
        }
        status = .managing(windows: workspace.windows.count)
    }

    private func record(_ outcomes: [FrameWriter.Outcome]) {
        var learnedWidth = false
        for outcome in outcomes where targets[outcome.window]?.frame == outcome.target {
            settled[outcome.window] = outcome.observed
            lastWrite[outcome.window] = .now
            if let observed = outcome.observed, learnMinimumWidth(of: outcome.window, target: outcome.target, observed: observed) {
                learnedWidth = true
            }
        }
        if learnedWidth { relayout() }
    }

    /// A window that stays wider than asked has a minimum width: remember it, so its column makes room.
    /// Differences under 16 pt are apps rounding to their own grid, like a terminal's character cells.
    private func learnMinimumWidth(of window: WindowID, target: CGRect, observed: CGRect) -> Bool {
        guard observed.width > target.width + 16, observed.width > minimumWidths[window] ?? 0 else { return false }
        minimumWidths[window] = observed.width
        let app = appNames[window] ?? "pid \(window.pid)"
        Log.layout.notice(
            "\(app, privacy: .public) \(window, privacy: .public) won't go below \(Int(observed.width)) pt wide; widening its column"
        )
        return true
    }

    // MARK: Events

    private func handle(_ event: WindowEvent) {
        if case .appLaunched = event { recheckBlocker() }
        if case .appTerminated = event { recheckBlocker() }
        guard isManaging else { return }

        switch event {
        case let .appeared(window):
            admit(window)
        case let .disappeared(window):
            remove(window)
        case let .moved(window):
            windowMoved(window)
        case let .focused(window):
            focusChanged(to: window)
        case let .scanned(pid, windows):
            reconcile(pid, windows)
        case let .appActivated(pid):
            accessibility.focusedWindow(of: pid) { [weak self] window in
                if let window { self?.focusChanged(to: window) }
            }
        case let .appTerminated(pid), let .appHidden(pid):
            removeWindows(of: pid)
        case let .appUnhidden(pid):
            accessibility.scan(pid)
        case .appLaunched:
            break
        case .spaceChanged, .woke:
            accessibility.scanEveryApp()
        case .screensChanged:
            area = ScreenGeometry.workingArea()
            targets = [:]
            relayout()
        }
    }

    /// Apps take a moment to appear in (or leave) the running-apps list.
    private func recheckBlocker() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.updateBlocker()
            self?.updateManagement()
        }
    }

    private func admit(_ window: DiscoveredWindow) {
        guard Eligibility.classify(window.snapshot) == .tile, !workspace.contains(window.id) else { return }
        workspace.insert(window.id, width: settings.defaultWidth)
        appNames[window.id] = window.snapshot.appName
        Log.windows.info("admitted \(window.id, privacy: .public) (\(window.snapshot.appName, privacy: .public))")
        relayout()
    }

    private func remove(_ window: WindowID) {
        guard workspace.contains(window) else { return }
        let wasSelected = workspace.selection == window
        workspace.remove(window)
        targets[window] = nil
        settled[window] = nil
        minimumWidths[window] = nil
        appNames[window] = nil
        lastWrite[window] = nil
        snapBacks[window] = nil
        relayout()
        if wasSelected { recoverFocus() }
    }

    private func removeWindows(of pid: pid_t) {
        for window in workspace.windows where window.pid == pid {
            remove(window)
        }
    }

    /// Brings the strip in line with a fresh list of an app's windows.
    private func reconcile(_ pid: pid_t, _ windows: [DiscoveredWindow]) {
        let listed = Set(windows.map(\.id))
        for window in workspace.windows where window.pid == pid && !listed.contains(window) {
            remove(window)
        }
        for window in windows {
            if Eligibility.classify(window.snapshot) == .tile {
                admit(window)
            } else {
                remove(window.id)
            }
        }
    }

    // MARK: Focus

    /// Focuses the selected window, and remembers that macOS will report it back (DESIGN.md §6.5).
    private func focusSelection() {
        guard let window = workspace.selection, let element = accessibility.element(for: window) else { return }
        focusIntent = (window, .now + .milliseconds(600))
        WindowFocus.focus(window, element: element, current: lastFocused, queues: queues)
        lastFocused = window
    }

    private func focusChanged(to window: WindowID) {
        lastFocused = window
        if let intent = focusIntent {
            if intent.window == window {
                focusIntent = nil
                return
            }
            // Other focus changes while exowm's own request settles are noise from the hand-off.
            if ContinuousClock.now < intent.deadline { return }
            focusIntent = nil
        }
        guard workspace.contains(window), workspace.selection != window else { return }
        workspace.select(window)
        relayout()
    }

    /// When the focused window closes, macOS may focus another window of the same app, or nothing.
    /// Follow macOS if it picked a managed window; otherwise focus exowm's new selection.
    private func recoverFocus() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, self.isManaging,
                  let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
            self.accessibility.focusedWindow(of: pid) { [weak self] focused in
                guard let self else { return }
                if let focused, self.workspace.contains(focused) {
                    self.focusChanged(to: focused)
                } else {
                    self.focusSelection()
                }
            }
        }
    }

    // MARK: Windows moved by someone else

    private func windowMoved(_ window: WindowID) {
        guard targets[window] != nil else { return }
        if let last = lastWrite[window], last.duration(to: .now) < Self.echoWindow { return }
        guard driftChecks.insert(window).inserted else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.checkDrift(window)
        }
    }

    /// Puts a window back where the layout wants it, once the user lets go of the mouse.
    private func checkDrift(_ window: WindowID) {
        accessibility.frame(of: window) { [weak self] frame in
            guard let self else { return }
            guard self.isManaging, let frame, let target = self.targets[window] else {
                self.driftChecks.remove(window)
                return
            }
            if frame.isClose(to: self.settled[window] ?? target.frame) {
                self.driftChecks.remove(window)
                return
            }
            if NSEvent.pressedMouseButtons != 0 {
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(250))
                    self?.checkDrift(window)
                }
                return
            }
            self.driftChecks.remove(window)
            self.snapBack(window)
        }
    }

    private func snapBack(_ window: WindowID) {
        let now = ContinuousClock.now
        let recent = (snapBacks[window] ?? []).filter { $0.duration(to: now) < .seconds(10) }
        guard recent.count < 5 else {
            Log.layout.notice("\(window, privacy: .public) keeps moving by itself; leaving it alone for now")
            return
        }
        snapBacks[window] = recent + [now]
        Log.layout.info("\(window, privacy: .public) was moved; putting it back")
        targets[window] = nil
        relayout()
    }

    /// A safety net for notifications that never arrive (DESIGN.md §7).
    private func startRescanTimer() {
        rescanTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isManaging else { return }
                self.accessibility.scanEveryApp()
            }
        }
    }
}
