// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import ExoMac

/// The controller: nine workspaces shown across the displays (DESIGN.md §6.2, §3.11). Everything here
/// runs on the main actor; ExoCore does the maths and ExoMac talks to macOS.
@MainActor
final class WindowManager {
    enum Status: Equatable {
        case starting
        case managing(windows: Int)
        /// `nil` reason: paused from the menu.
        case paused(reason: String?)
    }

    /// What the menu bar shows about workspaces.
    struct WorkspaceSummary: Equatable {
        var active = 0
        /// How many workspaces the keys and menu offer.
        var count = Workspaces.count
        var labels: [Int: String] = [:]
        /// Tiled and floating windows in each workspace.
        var windowCounts = Array(repeating: 0, count: Workspaces.count)
        /// The workspaces on screen, one per display.
        var shown: Set<Int> = []
    }

    var onStatusChange: ((Status) -> Void)?
    var onWorkspacesChange: ((WorkspaceSummary) -> Void)?
    private(set) var status = Status.starting {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }
    private(set) var summary = WorkspaceSummary() {
        didSet { if summary != oldValue { onWorkspacesChange?(summary) } }
    }
    private(set) var isPausedByUser = false

    /// From config.toml (DESIGN.md §6.8).
    private var settings = LayoutSettings()
    private var rules: [WindowRule] = []
    private var keyBindings = Config().keyBindings
    private var workspaceCount = Workspaces.count
    private var workspaceLabels: [Int: String] = [:]

    private let queues = AppQueues()
    private let stateStore = StateStore()
    private let accessibility: AccessibilityService
    private let hotkeys = HotkeyCenter()
    private lazy var writer = FrameWriter(queues: queues) { [weak self] outcomes in
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.record(outcomes) }
        }
    }
    /// Windows gliding to their new places, stepped on every refresh of the display (DESIGN.md §6.6).
    private let motion = WindowMotion()
    private lazy var clock = DisplayClock { [weak self] time in self?.tick(time) }
    /// The ring around the focused window (DESIGN.md §6.7).
    private let border = FocusBorder()
    private var isBorderUpdateScheduled = false

    private var workspaces = Workspaces()
    /// The workspace on screen.
    private var workspace: Workspace {
        get { workspaces.current }
        set { workspaces.current = newValue }
    }
    /// The connected displays, left to right then top to bottom (DESIGN.md §3.11).
    private var screens: [Screen] = []
    /// Waits for a burst of display changes to settle.
    private var displayChange: Task<Void, Never>?
    private var isManaging = false
    private var isAdopting = false
    /// A tiling window manager that is running; exowm waits for it to quit.
    private var blocker: String?

    /// The last placement sent to each window, and where the window really ended up.
    private var targets: [WindowID: Placement] = [:]
    private var settled: [WindowID: CGRect] = [:]
    /// Where each window of the shown workspace is headed on the strip, before parking: its next
    /// animation starts from there.
    private var strip: [WindowID: CGRect] = [:]
    /// The origin each moving window was last sent to, from the start of its glide.
    private var rendered: [WindowID: CGPoint] = [:]
    /// How rounded each window's corners are, for the border.
    private var cornerRadii: [WindowID: Double] = [:]
    /// Widths windows refused to go below; their columns are made at least this wide (DESIGN.md D11).
    private var minimumWidths: [WindowID: Double] = [:]
    private var appNames: [WindowID: String] = [:]
    private var lastWrite: [WindowID: ContinuousClock.Instant] = [:]
    private var driftChecks: Set<WindowID> = []
    /// Windows that came out wider than asked, looked at again before a minimum width is learned.
    private var widthChecks: Set<WindowID> = []
    private var snapBacks: [WindowID: [ContinuousClock.Instant]] = [:]
    /// Where each parked floating window goes back to when its workspace is shown again.
    private var floatingFrames: [WindowID: CGRect] = [:]
    /// The workspace of windows that left because they were minimized or their app was hidden,
    /// so they come back to it.
    private var homes: [WindowID: Int] = [:]
    /// Floating windows a presentation hid, by workspace: they come back when it ends (DESIGN.md §3.12).
    private var hiddenForPresentation: [Int: Set<WindowID>] = [:]

    private var focusIntent: (window: WindowID, deadline: ContinuousClock.Instant)?
    private var lastFocused: WindowID?
    /// When exowm last switched workspaces itself: focus reports right after it are echoes.
    private var lastSwitch: ContinuousClock.Instant?
    private var rescanTimer: Timer?

    /// Moves reported this soon after exowm's own write are echoes of it (DESIGN.md §6.5).
    private static let echoWindow: Duration = .milliseconds(800)
    private static let switchSettle: Duration = .seconds(1)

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

    /// Takes a new config into use: keys are re-registered, rules re-applied to every window.
    func apply(_ config: Config) {
        let keysChanged = config.keyBindings != keyBindings
        let rulesChanged = config.rules != rules
        settings = config.layout
        motion.settings = config.animation
        border.settings = config.border
        rules = config.rules
        keyBindings = config.keyBindings
        workspaceCount = config.workspaceCount
        workspaceLabels = config.workspaceLabels
        updateSummary()
        guard isManaging else { return }
        if keysChanged {
            hotkeys.unregisterAll()
            registerHotkeys()
        }
        relayout()
        if rulesChanged { accessibility.scanEveryApp() }
    }

    func setPaused(_ paused: Bool) {
        isPausedByUser = paused
        updateManagement()
    }

    /// From the menu.
    func showWorkspace(_ index: Int) {
        switchWorkspace(to: index)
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

    /// Takes over every eligible window on screen. Windows still around from the saved layout go back
    /// to their workspace and place; the others join their rule's workspace, or the shown one, in
    /// their current left-to-right order.
    private func adoptWindows() {
        isAdopting = true
        status = .starting
        accessibility.scanAll { [weak self] windows in
            guard let self else { return }
            self.isAdopting = false
            guard !self.isPausedByUser, self.blocker == nil else { return }
            self.screens = ScreenGeometry.screens()
            self.resetFrames()

            var tiled: [DiscoveredWindow] = []
            var floating: [DiscoveredWindow] = []
            let ordered = windows.sorted {
                ($0.snapshot.frame.minX, $0.snapshot.windowID) < ($1.snapshot.frame.minX, $1.snapshot.windowID)
            }
            for window in ordered {
                switch Eligibility.classify(window.snapshot, rules: self.rules) {
                case .tile: tiled.append(window)
                case .float: floating.append(window)
                case .ignore: continue
                }
                self.appNames[window.id] = window.snapshot.appName
            }
            let found = Dictionary((tiled + floating).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let saved = self.stateStore.load()
            self.workspaces = (saved?.workspaces ?? Workspaces()).restored(
                tiled: tiled.map(\.id),
                floating: floating.map(\.id),
                home: { found[$0].flatMap { self.rules.effects(for: $0.snapshot).workspace } },
                width: { found[$0].map(self.initialWidth(of:)) ?? self.settings.defaultWidth }
            )
            self.assignDisplays()
            self.minimumWidths = saved?.minimumWidths.filter { found[$0.key] != nil } ?? [:]
            if let saved {
                let kept = saved.workspaces.tiledWindows.filter { found[$0] != nil }.count
                Log.layout.notice("restored the saved layout: \(kept) of \(tiled.count) tiled windows kept their place")
            }
            for window in floating {
                self.floatingFrames[window.id] = self.onScreen(window.snapshot.frame)
            }
            self.isManaging = true
            self.registerHotkeys()
            Log.layout.notice("managing \(tiled.count) tiled and \(floating.count) floating windows")
            self.showFrontmostWindow(floating: floating)
        }
    }

    /// Shows the workspace holding the window that has focus, then parks the other workspaces.
    private func showFrontmostWindow(floating: [DiscoveredWindow]) {
        let finish: @MainActor (WindowID?) -> Void = { [weak self] focused in
            guard let self else { return }
            if let focused, let home = self.workspaces.index(of: focused) {
                self.workspaces.activate(home)
                if self.workspace.contains(focused) { self.workspace.select(focused) }
                self.lastFocused = focused
            }
            if self.workspace.selection == nil, let first = self.workspace.columns.first?.activeWindow {
                self.workspace.select(first)
            }
            for window in floating where self.isHidden(floating: window.id, home: self.workspaces.floating[window.id] ?? 0) {
                self.parkFloating(window.id, from: window.snapshot.frame)
            }
            self.relayout(animated: false)
        }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            finish(nil)
            return
        }
        accessibility.focusedWindow(of: pid) { focused in finish(focused) }
    }

    private func stopManaging(completion: @escaping @Sendable @MainActor () -> Void) {
        stateStore.saveNow(savedState)
        isManaging = false
        hotkeys.unregisterAll()
        border.hide()
        finishAnimations()
        unparkAll()
        resetFrames()
        Log.layout.notice("stopped managing; parked windows moved back on screen")
        writer.whenIdle {
            MainActor.assumeIsolated { completion() }
        }
    }

    /// Moves every parked window fully back on screen: floating ones where they were, tiled ones as
    /// little as possible.
    private func unparkAll() {
        for (window, placement) in targets where placement.isParked {
            guard let element = accessibility.element(for: window) else { continue }
            writer.write(floatingFrames[window] ?? onScreen(placement.frame), to: window, element: element)
        }
    }

    /// Sends windows still gliding straight to where they were going.
    private func finishAnimations() {
        for window in motion.stopAll() {
            guard let target = targets[window], let element = accessibility.element(for: window) else { continue }
            writer.write(target.frame, to: window, element: element)
        }
        clock.stop()
    }

    private func resetFrames() {
        hiddenForPresentation = [:]
        motion.stopAll()
        clock.stop()
        targets = [:]
        settled = [:]
        strip = [:]
        rendered = [:]
        cornerRadii = [:]
        minimumWidths = [:]
        lastWrite = [:]
        driftChecks = []
        widthChecks = []
        snapBacks = [:]
        floatingFrames = [:]
    }

    /// `frame` moved horizontally as little as possible to be fully on the display it's mostly on.
    private func onScreen(_ frame: CGRect) -> CGRect {
        guard let area = (screen(containing: frame) ?? mainScreen)?.visibleFrame else { return frame }
        var frame = frame
        frame.origin.x = min(max(frame.minX, area.minX), max(area.maxX - frame.width, area.minX))
        return frame
    }

    // MARK: Displays

    /// The display with the menu bar, where hidden workspaces park.
    private var mainScreen: Screen? {
        screens.first(where: \.isMain) ?? screens.first
    }

    /// The display showing workspace `index`, or `nil` if it's hidden.
    private func screen(showing index: Int) -> Screen? {
        guard let display = workspaces.display(showing: index) else {
            return workspaces.isVisible(index) ? mainScreen : nil
        }
        return screens.first { $0.id == display }
    }

    /// The display `frame` is mostly on, if any.
    private func screen(containing frame: CGRect) -> Screen? {
        func overlap(_ screen: Screen) -> Double {
            let shared = screen.visibleFrame.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return screens.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) }
    }

    /// The other displays' frames, which parked windows must stay off.
    private func others(than screen: Screen?) -> [CGRect] {
        screens.filter { $0.id != screen?.id }.map(\.frame)
    }

    /// The display after the focused one, left to right then top to bottom, wrapping.
    private func nextScreen() -> Screen? {
        guard screens.count > 1, let current = screens.firstIndex(where: { $0.id == workspaces.focusedDisplay }) else { return nil }
        return screens[(current + 1) % screens.count]
    }

    private func assignDisplays() {
        guard let main = mainScreen else { return }
        workspaces.setDisplays(screens.map(\.id), main: main.id, limit: workspaceCount)
    }

    /// After a burst of display changes settles: each visible workspace is laid out anew on its display,
    /// and the one you're on stays in front of you (DESIGN.md §3.11).
    private func displaysChanged() {
        displayChange = nil
        screens = ScreenGeometry.screens()
        guard isManaging, !screens.isEmpty else { return }
        assignDisplays()
        targets = targets.filter { workspaces.isFloating($0.key) }
        motion.stopAll()
        strip = [:]
        rendered = [:]
        clock.reset()
        let names = screens.map { "\($0.name): \(workspaces.shown[$0.id].map { "\($0 + 1)" } ?? "none")" }
        Log.layout.notice("displays changed; \(names.joined(separator: ", "), privacy: .public)")
        relayout(animated: false)
        // Floating windows of hidden workspaces park again, on what may be a new main display; where
        // they go back to is kept.
        for (window, home) in workspaces.floating where isHidden(floating: window, home: home) {
            parkFloating(window)
        }
    }

    /// ⌥`: focus the next display, on its workspace's selected window (DESIGN.md §3.11).
    private func focusNextDisplay() {
        guard let next = nextScreen() else { return }
        workspaces.focus(display: next.id)
        relayout()
        focusSelection()
    }

    /// ⌥⇧`: the focused window joins the workspace on the next display, and focus follows it.
    private func sendFocusedWindowToNextDisplay() {
        guard let next = nextScreen(), let target = workspaces.shown[next.id] else { return }
        let focusedFloating = lastFocused.flatMap { workspaces.floating[$0] == workspaces.active ? $0 : nil }
        guard let window = focusedFloating ?? workspace.selection else { return }
        workspaces.send(window, to: target)
        workspaces.focus(display: next.id)
        // It jumps rather than glides: a window crossing displays would show on both on the way.
        strip[window] = nil
        if focusedFloating != nil {
            moveFloating(window, onto: next)
            relayout()
            focus(window)
        } else {
            workspace.select(window)
            relayout()
            focusSelection()
        }
    }

    /// ⌥⇧D: the workspace you're on moves to the next display, which gets this display's workspace in
    /// return; focus goes along (DESIGN.md §3.11). Windows jump: gliding would cross both displays.
    private func moveWorkspaceToNextDisplay() {
        guard let next = nextScreen(), let here = screen(showing: workspaces.active),
              let other = workspaces.shown[next.id] else { return }
        let moving = workspaces.active
        workspaces.swapFocused(with: next.id, limit: workspaceCount)
        // This display gets the other's workspace, or the next one with windows if that was empty.
        let arriving = workspaces.shown[here.id]
        for (window, home) in workspaces.floating where !isHidden(floating: window, home: home) {
            if home == moving {
                moveFloating(window, onto: next)
            } else if home == arriving {
                if home == other { moveFloating(window, onto: here) } else { unparkFloating(window) }
            }
        }
        relayout(animated: false)
        Log.layout.info("workspace \(moving + 1) moved to \(next.name, privacy: .public)")
    }

    /// Puts `frame` at the same place on `target` relative to the working area it's on now, inside it.
    private func moved(_ frame: CGRect, onto target: Screen) -> CGRect {
        let from = screen(containing: frame)?.visibleFrame ?? target.visibleFrame
        let area = target.visibleFrame
        var moved = frame.offsetBy(dx: area.minX - from.minX, dy: area.minY - from.minY)
        moved.origin.x = min(max(moved.minX, area.minX), max(area.maxX - moved.width, area.minX))
        moved.origin.y = min(max(moved.minY, area.minY), max(area.maxY - moved.height, area.minY))
        return moved
    }

    private func moveFloating(_ window: WindowID, onto target: Screen) {
        accessibility.frame(of: window) { [weak self] frame in
            guard let self, let frame, let element = self.accessibility.element(for: window) else { return }
            self.lastWrite[window] = .now
            self.writer.write(self.moved(frame, onto: target), to: window, element: element)
        }
    }

    // MARK: Commands

    private func registerHotkeys() {
        for (binding, command) in keyBindings {
            let registered = hotkeys.register(KeyCombo(binding)) { [weak self] in self?.perform(command) }
            if !registered {
                Log.app.error("couldn't register \(binding.description, privacy: .public); another app may hold it")
            }
        }
    }

    private func perform(_ command: Command) {
        guard isManaging else { return }
        // Any other key ends a presentation first, then does its job (DESIGN.md §3.12).
        let endsPresentation = workspace.presented != nil && !command.keepsPresentation
        if endsPresentation { workspace.endPresentation() }
        defer { if endsPresentation { relayout() } }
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
            forgetMinimumWidthsOfSelectedColumn()
            workspace.cycleSelectedWidth(forward: forward, presets: settings.widthPresets)
            relayout()
        case let .adjustWidth(delta):
            forgetMinimumWidthsOfSelectedColumn()
            workspace.adjustSelectedWidth(by: delta)
            relayout()
        case .toggleFullWidth:
            forgetMinimumWidthsOfSelectedColumn()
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
        case .centerColumn:
            workspace.toggleCentered()
            relayout()
        case .togglePresentation:
            togglePresentation()
        case let .switchWorkspace(index):
            switchWorkspace(to: index)
        case let .sendToWorkspace(index):
            sendFocusedWindow(to: index)
        case .workspaceBackAndForth:
            if let previous = workspaces.previous { switchWorkspace(to: previous) }
        case .nextWorkspace:
            switchWorkspace(to: (workspaces.active + 1) % workspaceCount)
        case .previousWorkspace:
            switchWorkspace(to: (workspaces.active + workspaceCount - 1) % workspaceCount)
        case .focusNextDisplay:
            focusNextDisplay()
        case .sendToNextDisplay:
            sendFocusedWindowToNextDisplay()
        case .moveWorkspaceToNextDisplay:
            moveWorkspaceToNextDisplay()
        }
    }

    /// The moved window keeps focus, so only the layout changes. A full column says no: the border
    /// blinks, or macOS beeps if there's no border.
    private func finishMove(_ result: MoveResult) {
        switch result {
        case .moved: relayout()
        case .refused: if !border.flash() { NSSound.beep() }
        case .unchanged: break
        }
    }

    // MARK: Workspaces

    /// Shows another workspace on the focused display: its windows come back and the others park
    /// (DESIGN.md §3.10). One already on another display is where focus goes instead (§3.11).
    /// `following`: a window focused there, which gets selected; otherwise exowm focuses the
    /// workspace's selection.
    private func switchWorkspace(to index: Int, following window: WindowID? = nil) {
        guard isManaging, index != workspaces.active, index < workspaceCount || window != nil else { return }
        let previous = workspaces.active
        workspaces.activate(index)
        lastSwitch = .now
        for (floatingWindow, home) in workspaces.floating {
            if home == previous, !workspaces.isVisible(previous) {
                parkFloating(floatingWindow)
            } else if home == index, !isHidden(floating: floatingWindow, home: home) {
                unparkFloating(floatingWindow)
            }
        }
        if let window, workspace.contains(window) { workspace.select(window) }
        relayout(animated: false)
        if window == nil { focusSelection() }
        Log.layout.info("showing workspace \(index + 1)")
    }

    /// Sends the focused window (a floating one if that's what has focus) to another workspace.
    /// Focus stays on this workspace.
    private func sendFocusedWindow(to index: Int) {
        guard index < workspaceCount, index != workspaces.active else { return }
        let focusedFloating = lastFocused.flatMap { workspaces.floating[$0] == workspaces.active ? $0 : nil }
        guard let window = focusedFloating ?? workspace.selection else { return }
        workspaces.send(window, to: index)
        if focusedFloating != nil {
            if let screen = screen(showing: index) { moveFloating(window, onto: screen) } else { parkFloating(window) }
        }
        relayout()
        focusSelection()
    }

    /// Shows the selected window alone in the middle of the screen, or puts everything back. The
    /// workspace's floating windows hide too, until it ends; ones that open meanwhile, like a
    /// dialog of the presented window, show (DESIGN.md §3.12).
    private func togglePresentation() {
        if workspace.presented == nil, let focused = lastFocused, workspaces.isFloating(focused) {
            // The window with focus isn't one that can be presented.
            NSSound.beep()
            return
        }
        workspace.togglePresentation()
        if workspace.presented != nil {
            let floating = workspaces.floating.filter { $0.value == workspaces.active }.map(\.key)
            hiddenForPresentation[workspaces.active] = Set(floating)
            floating.forEach(parkFloating)
        }
        relayout()
    }

    /// Floating windows show with their workspace, except the ones its presentation hid.
    private func isHidden(floating window: WindowID, home: Int) -> Bool {
        !workspaces.isVisible(home) || hiddenForPresentation[home]?.contains(window) == true
    }

    /// A presentation that ended, however it ended, gives back the floating windows it hid.
    private func restoreFloatingAfterPresentations() {
        for (index, hidden) in hiddenForPresentation where workspaces.spaces[index].presented == nil {
            hiddenForPresentation[index] = nil
            if workspaces.isVisible(index) { hidden.forEach(unparkFloating) }
        }
    }

    /// Hides a floating window at an edge of the main display, remembering where it was.
    private func parkFloating(_ window: WindowID) {
        accessibility.frame(of: window) { [weak self] frame in
            guard let self, let frame else { return }
            self.parkFloating(window, from: frame)
        }
    }

    private func parkFloating(_ window: WindowID, from frame: CGRect) {
        guard isManaging, let main = mainScreen, let element = accessibility.element(for: window),
              let home = workspaces.floating[window], isHidden(floating: window, home: home) else { return }
        if targets[window]?.isParked != true {
            floatingFrames[window] = onScreen(frame)
        }
        let parked = Layout.hidden(Placement(frame: frame, isParked: false), area: main.visibleFrame, avoiding: others(than: main))
        targets[window] = parked
        lastWrite[window] = .now
        writer.write(parked.frame, to: window, element: element)
    }

    /// Puts a floating window back where it was, on the display its workspace is on now.
    private func unparkFloating(_ window: WindowID) {
        guard targets[window]?.isParked == true, let element = accessibility.element(for: window) else { return }
        targets[window] = nil
        lastWrite[window] = .now
        guard var frame = floatingFrames.removeValue(forKey: window) else { return }
        if let target = workspaces.floating[window].flatMap(screen(showing:)), screen(containing: frame)?.id != target.id {
            frame = moved(frame, onto: target)
        }
        writer.write(frame, to: window, element: element)
    }

    private func updateSummary() {
        var counts = workspaces.spaces.map(\.windows.count)
        for home in workspaces.floating.values {
            counts[home] += 1
        }
        summary = WorkspaceSummary(
            active: workspaces.active, count: workspaceCount, labels: workspaceLabels, windowCounts: counts,
            shown: workspaces.shown.isEmpty ? [workspaces.active] : Set(workspaces.shown.values)
        )
    }

    // MARK: Layout

    /// Scrolls each visible workspace to reveal its selection, then sends every tiled window whose
    /// placement changed on its way: windows of visible workspaces glide there on their display
    /// (DESIGN.md §6.6), unless `animated` is false or animations are off. Windows of hidden
    /// workspaces keep their usual size, parked at an edge of the main display.
    private func relayout(animated: Bool = true) {
        guard isManaging, let main = mainScreen else { return }
        restoreFloatingAfterPresentations()
        let animate = animated && motion.settings.enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = clock.now
        for index in workspaces.spaces.indices {
            let display = screen(showing: index)
            let shown = display != nil
            let area = (display ?? main).visibleFrame
            let avoiding = others(than: display ?? main)
            if shown {
                workspaces.modify(index) {
                    $0.scrollOffset = Layout.revealOffset(for: $0, area: area, settings: settings, minimumWidths: minimumWidths)
                }
            }
            for (window, frame) in Layout.frames(
                for: workspaces.spaces[index], area: area, settings: settings, minimumWidths: minimumWidths
            ) {
                let placement = Layout.placement(frame, area: area, avoiding: avoiding)
                let target = shown ? placement : Layout.hidden(placement, area: area, avoiding: avoiding)
                let previous = strip[window]
                strip[window] = shown ? frame : nil
                // A moving window keeps up with the strip, even when it's heading for the same parking spot.
                let retarget = motion.isMoving(window) && strip[window] != previous
                guard targets[window] != target || retarget,
                      let element = accessibility.element(for: window) else { continue }
                targets[window] = target
                settled[window] = nil
                lastWrite[window] = .now
                if animate, shown, let previous {
                    glide(window, element: element, from: previous, to: frame, at: now, in: area, avoiding: avoiding)
                } else {
                    motion.stop(window)
                    rendered[window] = nil
                    writer.write(target.frame, to: window, element: element)
                }
            }
        }
        if motion.isMoving { clock.start() }
        setNeedsBorderUpdate()
        status = .managing(windows: workspaces.tiledWindows.count + workspaces.floating.count)
        updateSummary()
        stateStore.save(savedState)
    }

    /// Starts `window` along the strip from where it is to `frame`. Its size changes once, at the
    /// start: many apps are slow to resize but quick to move (DESIGN.md §6.6).
    private func glide(
        _ window: WindowID, element: AXRef, from previous: CGRect, to frame: CGRect, at time: TimeInterval,
        in area: CGRect, avoiding others: [CGRect]
    ) {
        var origin = motion.origin(of: window, at: time) ?? previous.origin
        if previous.size != frame.size {
            // Kept above the bottom of the screen: apps like Firefox shrink a window that would run off it.
            origin.y = max(min(origin.y, area.maxY - frame.height), area.minY)
        }
        let start = Layout.placement(CGRect(origin: origin, size: frame.size), area: area, avoiding: others).frame
        let startOrigin = CGPoint(x: start.minX.rounded(), y: start.minY.rounded())
        if previous.size != frame.size {
            writer.write(CGRect(origin: startOrigin, size: frame.size), to: window, element: element)
        }
        rendered[window] = startOrigin
        motion.move(window, from: origin, to: frame.origin, at: time)
    }

    /// One display frame: each moving window steps to where its spring is, parked if that's off the
    /// screen. On arrival it gets its whole frame, read back like any other write.
    private func tick(_ time: TimeInterval) {
        guard isManaging else {
            clock.stop()
            return
        }
        var focusedMoved = false
        for step in motion.step(to: time) {
            guard let target = targets[step.window], let element = accessibility.element(for: step.window) else { continue }
            lastWrite[step.window] = .now
            if step.window == lastFocused { focusedMoved = true }
            if step.arrived {
                rendered[step.window] = nil
                writer.write(target.frame, to: step.window, element: element)
            } else {
                guard let screen = workspaces.index(of: step.window).flatMap(screen(showing:)) ?? mainScreen else { continue }
                let frame = Layout.placement(
                    CGRect(origin: step.origin, size: target.frame.size), area: screen.visibleFrame, avoiding: others(than: screen)
                ).frame
                let origin = CGPoint(x: frame.minX.rounded(), y: frame.minY.rounded())
                if rendered.updateValue(origin, forKey: step.window) != origin {
                    writer.move(step.window, to: origin, element: element)
                }
            }
        }
        // The border keeps up with the window, frame by frame (DESIGN.md §6.7).
        if focusedMoved { updateBorder(reorder: false) }
        if !motion.isMoving { clock.stop() }
    }

    // MARK: Border

    /// Updates the border once the current burst of changes is over.
    private func setNeedsBorderUpdate() {
        guard !isBorderUpdateScheduled else { return }
        isBorderUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isBorderUpdateScheduled = false
                self.updateBorder()
            }
        }
    }

    /// Rings the focused window if it's tiled on the shown workspace and on screen, and hides the
    /// ring otherwise, and while presenting: a window shown alone needs no marking (DESIGN.md §3.12).
    /// `reorder` also tucks the ring back right below the window.
    private func updateBorder(reorder: Bool = true) {
        guard isManaging, workspace.presented == nil, let window = lastFocused, workspace.contains(window),
              let target = targets[window], !target.isParked || motion.isMoving(window) else {
            border.hide()
            return
        }
        border.show(around: displayedFrame(of: window, target: target), of: window.number, cornerRadius: cornerRadius(of: window), reorder: reorder)
    }

    /// Where `window` is on screen, as far as exowm knows: where its glide has got to, where it
    /// settled, or where it was sent.
    private func displayedFrame(of window: WindowID, target: Placement) -> CGRect {
        if let origin = rendered[window] {
            return CGRect(origin: origin, size: target.frame.size)
        }
        return settled[window] ?? target.frame
    }

    private func cornerRadius(of window: WindowID) -> Double {
        if let radius = cornerRadii[window] { return radius }
        let radius = WindowServer.cornerRadius(of: window.number) ?? 16
        cornerRadii[window] = radius
        return radius
    }

    private var savedState: SavedState {
        SavedState(workspaces: workspaces, minimumWidths: minimumWidths)
    }

    /// The width a rule gives the window's new column, or the default.
    private func initialWidth(of window: DiscoveredWindow) -> Double {
        rules.effects(for: window.snapshot).width ?? settings.defaultWidth
    }

    private func record(_ outcomes: [FrameWriter.Outcome]) {
        for outcome in outcomes where targets[outcome.window]?.frame == outcome.target {
            settled[outcome.window] = outcome.observed
            lastWrite[outcome.window] = .now
            if let observed = outcome.observed, isWider(observed, than: outcome.target) {
                checkWidth(of: outcome.window, target: outcome.target, attempt: 1)
            }
        }
        if outcomes.contains(where: { $0.window == lastFocused }) { setNeedsBorderUpdate() }
    }

    /// Wider than asked by more than an app's own rounding, like a terminal's character cells.
    private func isWider(_ observed: CGRect, than target: CGRect) -> Bool {
        observed.width > target.width + 16
    }

    /// A window that stays wider than asked has a minimum width (DESIGN.md D11). But an app may just be
    /// slow to resize, like one that just moved to another display: the window is read again half a
    /// second later, asked once more if it's still wider, and only learned from if it still is then.
    private func checkWidth(of window: WindowID, target: CGRect, attempt: Int) {
        guard attempt > 1 || widthChecks.insert(window).inserted else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.accessibility.frame(of: window) { [weak self] frame in
                guard let self else { return }
                guard self.isManaging, let frame, self.targets[window]?.frame == target else {
                    self.widthChecks.remove(window)
                    return
                }
                self.settled[window] = frame
                guard self.isWider(frame, than: target) else {
                    self.widthChecks.remove(window)
                    return
                }
                if attempt == 1, let element = self.accessibility.element(for: window) {
                    self.lastWrite[window] = .now
                    self.writer.write(target, to: window, element: element)
                    self.checkWidth(of: window, target: target, attempt: 2)
                    return
                }
                self.widthChecks.remove(window)
                if self.learnMinimumWidth(of: window, target: target, observed: frame) { self.relayout() }
            }
        }
    }

    /// A width key asks for a width: the column's learned minimums are forgotten, and learned again if
    /// its windows really refuse it. That way a wrong one never sticks.
    private func forgetMinimumWidthsOfSelectedColumn() {
        guard let column = workspace.selectedColumnIndex else { return }
        for window in workspace.columns[column].windows {
            minimumWidths[window] = nil
        }
    }

    /// Remembers a window's minimum width, so its column makes room.
    private func learnMinimumWidth(of window: WindowID, target: CGRect, observed: CGRect) -> Bool {
        guard !workspaces.isFloating(window), isWider(observed, than: target),
              observed.width > minimumWidths[window] ?? 0 else { return false }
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
        case let .minimized(window):
            remove(window, rememberingHome: true)
        case let .moved(window):
            windowMoved(window)
        case let .focused(window):
            focusChanged(to: window)
        case let .scanned(pid, windows):
            reconcile(pid, windows)
        case let .appActivated(pid):
            accessibility.focusedWindow(of: pid) { [weak self] window in
                guard let self else { return }
                if let window {
                    self.focusChanged(to: window)
                } else if !self.isFocusing(pid) {
                    // An app with no window in focus, like Finder showing just the desktop.
                    self.lastFocused = nil
                    self.setNeedsBorderUpdate()
                }
            }
        case let .appTerminated(pid):
            removeWindows(of: pid)
        case let .appHidden(pid):
            removeWindows(of: pid, rememberingHome: true)
        case let .appUnhidden(pid):
            accessibility.scan(pid)
        case .appLaunched:
            break
        case .spaceChanged, .woke:
            border.hide()
            accessibility.scanEveryApp()
            showBorderForFrontmostWindow()
        case .screensChanged:
            // Docking, the lid, and sleep and wake come in bursts: wait for about a second of quiet.
            displayChange?.cancel()
            displayChange = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.displaysChanged()
            }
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

    /// A new window joins the workspace it left from (if minimized or hidden), its rule's workspace,
    /// or the shown one. Tiled windows get a new column; floating ones are parked if that workspace is hidden.
    private func admit(_ window: DiscoveredWindow) {
        guard workspaces.index(of: window.id) == nil else { return }
        let disposition = Eligibility.classify(window.snapshot, rules: rules)
        if case .ignore = disposition { return }
        let home = homes.removeValue(forKey: window.id)
            ?? rules.effects(for: window.snapshot).workspace
            ?? workspaces.active
        appNames[window.id] = window.snapshot.appName
        if disposition == .tile {
            workspaces.addTiled(window.id, to: home, width: initialWidth(of: window))
            Log.windows.info("admitted \(window.id, privacy: .public) (\(window.snapshot.appName, privacy: .public))")
        } else {
            workspaces.addFloating(window.id, to: home)
        }
        // A window restored from the Dock may report its focus before exowm knows it: follow it now.
        if home != workspaces.active, lastFocused == window.id {
            switchWorkspace(to: home, following: window.id)
        } else if disposition == .tile {
            relayout()
        } else {
            if !workspaces.isVisible(home) {
                parkFloating(window.id, from: window.snapshot.frame)
            }
            updateSummary()
        }
    }

    /// `rememberingHome`: the window may come back (from the Dock, or when its app is unhidden) and
    /// should return to this workspace.
    private func remove(_ window: WindowID, rememberingHome: Bool = false) {
        guard let home = workspaces.index(of: window) else { return }
        if rememberingHome { homes[window] = home }
        let wasSelected = home == workspaces.active && workspace.selection == window
        workspaces.remove(window)
        motion.stop(window)
        targets[window] = nil
        settled[window] = nil
        strip[window] = nil
        rendered[window] = nil
        cornerRadii[window] = nil
        minimumWidths[window] = nil
        appNames[window] = nil
        lastWrite[window] = nil
        snapBacks[window] = nil
        widthChecks.remove(window)
        floatingFrames[window] = nil
        for index in hiddenForPresentation.keys {
            hiddenForPresentation[index]?.remove(window)
        }
        relayout()
        if wasSelected { recoverFocus() }
    }

    private func removeWindows(of pid: pid_t, rememberingHome: Bool = false) {
        for window in workspaces.tiledWindows + workspaces.floating.keys where window.pid == pid {
            remove(window, rememberingHome: rememberingHome)
        }
    }

    /// Brings exowm in line with a fresh list of an app's windows, including windows that a rule
    /// change turned from tiled to floating or back (they stay on their workspace).
    private func reconcile(_ pid: pid_t, _ windows: [DiscoveredWindow]) {
        let listed = Set(windows.map(\.id))
        for window in workspaces.tiledWindows + workspaces.floating.keys where window.pid == pid && !listed.contains(window) {
            remove(window)
        }
        for window in windows {
            let disposition = Eligibility.classify(window.snapshot, rules: rules)
            let floating = workspaces.isFloating(window.id)
            switch disposition {
            case .ignore(.notOnScreen):
                // A managed window caught mid-change stays; new ones join once they're shown.
                break
            case .ignore:
                remove(window.id)
            case .tile where floating, .float where workspaces.index(of: window.id) != nil && !floating:
                remove(window.id, rememberingHome: true)
            default:
                break
            }
            admit(window)
        }
    }

    // MARK: Focus

    /// Focuses the selected window, and remembers that macOS will report it back (DESIGN.md §6.5).
    private func focusSelection() {
        if let window = workspace.selection { focus(window) }
    }

    private func focus(_ window: WindowID) {
        guard let element = accessibility.element(for: window) else { return }
        focusIntent = (window, .now + .milliseconds(600))
        WindowFocus.focus(window, element: element, current: lastFocused, queues: queues)
        lastFocused = window
        setNeedsBorderUpdate()
    }

    /// Whether exowm itself is focusing a window of this app right now.
    private func isFocusing(_ pid: pid_t) -> Bool {
        guard let intent = focusIntent else { return false }
        return intent.window.pid == pid && ContinuousClock.now < intent.deadline
    }

    /// After a Space change or wake, the ring comes back if a tiled window of the shown workspace
    /// has focus.
    private func showBorderForFrontmostWindow() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        accessibility.focusedWindow(of: pid) { [weak self] window in
            guard let self, let window, self.workspace.contains(window) else { return }
            self.lastFocused = window
            self.setNeedsBorderUpdate()
        }
    }

    /// Follows focus that exowm didn't cause: a click, ⌘-Tab, an app raising a window. Focus landing on
    /// a hidden workspace's window shows that workspace (DESIGN.md §3.5).
    private func focusChanged(to window: WindowID) {
        lastFocused = window
        defer { setNeedsBorderUpdate() }
        if let intent = focusIntent {
            if intent.window == window {
                focusIntent = nil
                return
            }
            // Other focus changes while exowm's own request settles are noise from the hand-off.
            if ContinuousClock.now < intent.deadline { return }
            focusIntent = nil
        }
        guard let home = workspaces.index(of: window) else { return }
        if hiddenForPresentation[home]?.contains(window) == true, workspaces.isVisible(home) {
            // ⌘-Tab to a floating window the presentation hid ends it.
            if let display = workspaces.display(showing: home) { workspaces.focus(display: display) }
            workspaces.modify(home) { $0.endPresentation() }
            relayout()
            return
        }
        if home != workspaces.active, let display = workspaces.display(showing: home) {
            // A window on another display: that display is the focused one now (DESIGN.md §3.11).
            workspaces.focus(display: display)
            if workspace.contains(window), workspace.selection != window { workspace.select(window) }
            relayout()
            return
        }
        if home != workspaces.active {
            // Right after a switch, windows that just parked may still report focus.
            if let lastSwitch, lastSwitch.duration(to: .now) < Self.switchSettle { return }
            switchWorkspace(to: home, following: window)
            return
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
                if let focused, self.workspaces.index(of: focused) != nil {
                    self.focusChanged(to: focused)
                } else {
                    self.focusSelection()
                }
            }
        }
    }

    // MARK: Windows moved by someone else

    private func windowMoved(_ window: WindowID) {
        // While displays come and go, macOS moves windows itself; the layout is redone once they settle.
        guard targets[window] != nil, displayChange == nil else { return }
        if let last = lastWrite[window], last.duration(to: .now) < Self.echoWindow { return }
        // The ring would stay behind while the window is dragged; it's back once the window is.
        if window == lastFocused { border.hide() }
        guard driftChecks.insert(window).inserted else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.checkDrift(window)
        }
    }

    /// Puts a window back where the layout wants it (or parked, for a hidden workspace), once the
    /// user lets go of the mouse.
    private func checkDrift(_ window: WindowID) {
        accessibility.frame(of: window) { [weak self] frame in
            guard let self else { return }
            guard self.isManaging, let frame, let target = self.targets[window], !self.motion.isMoving(window) else {
                self.driftChecks.remove(window)
                self.setNeedsBorderUpdate()
                return
            }
            if frame.isClose(to: self.settled[window] ?? target.frame) {
                self.driftChecks.remove(window)
                self.setNeedsBorderUpdate()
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
            self.snapBack(window, from: frame)
        }
    }

    private func snapBack(_ window: WindowID, from frame: CGRect) {
        let now = ContinuousClock.now
        let recent = (snapBacks[window] ?? []).filter { $0.duration(to: now) < .seconds(10) }
        guard recent.count < 5 else {
            Log.layout.notice("\(window, privacy: .public) keeps moving by itself; leaving it alone for now")
            return
        }
        snapBacks[window] = recent + [now]
        Log.layout.info("\(window, privacy: .public) was moved; putting it back")
        if workspaces.isFloating(window) {
            parkFloating(window, from: frame)
        } else {
            // Glides back from where it was left.
            if workspaces.index(of: window) == workspaces.active { strip[window] = frame }
            targets[window] = nil
            relayout()
        }
    }

    /// A safety net for notifications that never arrive (DESIGN.md §7).
    private func startRescanTimer() {
        rescanTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isManaging else { return }
                self.removeVanishedWindows()
                self.accessibility.scanEveryApp()
            }
        }
    }

    /// Windows the window server no longer has are gone, whether anyone said so or not: otherwise
    /// they stay behind as empty columns.
    private func removeVanishedWindows() {
        let existing = WindowServer.windows()
        guard !existing.isEmpty else { return }
        for window in workspaces.tiledWindows + workspaces.floating.keys where existing[window.number] == nil {
            Log.windows.notice("\(window, privacy: .public) no longer exists; removing it")
            remove(window)
        }
    }
}
