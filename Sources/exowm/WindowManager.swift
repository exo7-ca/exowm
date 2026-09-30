// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import ExoMac

/// The controller: nine workspaces on the main display (DESIGN.md §6.2). Everything here runs on the
/// main actor; ExoCore does the maths and ExoMac talks to macOS.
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
    private var area: CGRect?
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
            self.area = ScreenGeometry.workingArea()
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
            for window in floating where self.workspaces.floating[window.id] != self.workspaces.active {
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
        snapBacks = [:]
        floatingFrames = [:]
    }

    /// `frame` moved horizontally as little as possible to be fully on screen.
    private func onScreen(_ frame: CGRect) -> CGRect {
        guard let area else { return frame }
        var frame = frame
        frame.origin.x = min(max(frame.minX, area.minX), max(area.maxX - frame.width, area.minX))
        return frame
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

    /// Shows another workspace: its windows come back and the others park (DESIGN.md §3.10).
    /// `following`: a window focused there, which gets selected; otherwise exowm focuses the
    /// workspace's selection.
    private func switchWorkspace(to index: Int, following window: WindowID? = nil) {
        guard isManaging, index != workspaces.active, index < workspaceCount || window != nil else { return }
        let previous = workspaces.active
        workspaces.activate(index)
        lastSwitch = .now
        for (floatingWindow, home) in workspaces.floating {
            if home == previous {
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
        if focusedFloating != nil { parkFloating(window) }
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
        home != workspaces.active || hiddenForPresentation[home]?.contains(window) == true
    }

    /// A presentation that ended, however it ended, gives back the floating windows it hid.
    private func restoreFloatingAfterPresentations() {
        for (index, hidden) in hiddenForPresentation where workspaces.spaces[index].presented == nil {
            hiddenForPresentation[index] = nil
            if index == workspaces.active { hidden.forEach(unparkFloating) }
        }
    }

    /// Hides a floating window at the right edge, remembering where it was.
    private func parkFloating(_ window: WindowID) {
        accessibility.frame(of: window) { [weak self] frame in
            guard let self, let frame else { return }
            self.parkFloating(window, from: frame)
        }
    }

    private func parkFloating(_ window: WindowID, from frame: CGRect) {
        guard isManaging, let area, let element = accessibility.element(for: window),
              let home = workspaces.floating[window], isHidden(floating: window, home: home) else { return }
        if targets[window]?.isParked != true {
            floatingFrames[window] = onScreen(frame)
        }
        let parked = Layout.hidden(Placement(frame: frame, isParked: false), area: area)
        targets[window] = parked
        lastWrite[window] = .now
        writer.write(parked.frame, to: window, element: element)
    }

    private func unparkFloating(_ window: WindowID) {
        guard targets[window]?.isParked == true, let element = accessibility.element(for: window) else { return }
        targets[window] = nil
        lastWrite[window] = .now
        if let frame = floatingFrames.removeValue(forKey: window) {
            writer.write(frame, to: window, element: element)
        }
    }

    private func updateSummary() {
        var counts = workspaces.spaces.map(\.windows.count)
        for home in workspaces.floating.values {
            counts[home] += 1
        }
        summary = WorkspaceSummary(
            active: workspaces.active, count: workspaceCount, labels: workspaceLabels, windowCounts: counts
        )
    }

    // MARK: Layout

    /// Scrolls to reveal the selection, then sends every tiled window whose placement changed on its
    /// way: windows of the shown workspace glide there (DESIGN.md §6.6), unless `animated` is false or
    /// animations are off. Windows of hidden workspaces keep their usual size, parked at the right edge.
    private func relayout(animated: Bool = true) {
        guard isManaging, let area else { return }
        restoreFloatingAfterPresentations()
        workspace.scrollOffset = Layout.revealOffset(
            for: workspace, area: area, settings: settings, minimumWidths: minimumWidths
        )
        let animate = animated && motion.settings.enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = clock.now
        for (index, space) in workspaces.spaces.enumerated() {
            let shown = index == workspaces.active
            for (window, frame) in Layout.frames(
                for: space, area: area, settings: settings, minimumWidths: minimumWidths
            ) {
                let placement = Layout.placement(frame, area: area)
                let target = shown ? placement : Layout.hidden(placement, area: area)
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
                    glide(window, element: element, from: previous, to: frame, at: now, in: area)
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
        _ window: WindowID, element: AXRef, from previous: CGRect, to frame: CGRect, at time: TimeInterval, in area: CGRect
    ) {
        var origin = motion.origin(of: window, at: time) ?? previous.origin
        if previous.size != frame.size {
            // Kept above the bottom of the screen: apps like Firefox shrink a window that would run off it.
            origin.y = max(min(origin.y, area.maxY - frame.height), area.minY)
        }
        let start = Layout.placement(CGRect(origin: origin, size: frame.size), area: area).frame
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
        guard isManaging, let area else {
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
                let frame = Layout.placement(CGRect(origin: step.origin, size: target.frame.size), area: area).frame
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
        var learnedWidth = false
        for outcome in outcomes where targets[outcome.window]?.frame == outcome.target {
            settled[outcome.window] = outcome.observed
            lastWrite[outcome.window] = .now
            if let observed = outcome.observed, learnMinimumWidth(of: outcome.window, target: outcome.target, observed: observed) {
                learnedWidth = true
            }
        }
        if learnedWidth { relayout() }
        if outcomes.contains(where: { $0.window == lastFocused }) { setNeedsBorderUpdate() }
    }

    /// A window that stays wider than asked has a minimum width: remember it, so its column makes room.
    /// Differences under 16 pt are apps rounding to their own grid, like a terminal's character cells.
    private func learnMinimumWidth(of window: WindowID, target: CGRect, observed: CGRect) -> Bool {
        guard !workspaces.isFloating(window), observed.width > target.width + 16,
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
            area = ScreenGeometry.workingArea()
            targets = targets.filter { workspaces.isFloating($0.key) }
            motion.stopAll()
            strip = [:]
            rendered = [:]
            clock.reset()
            relayout(animated: false)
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
            if home != workspaces.active {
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
        guard let window = workspace.selection, let element = accessibility.element(for: window) else { return }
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
        if hiddenForPresentation[workspaces.active]?.contains(window) == true {
            // ⌘-Tab to a floating window the presentation hid ends it.
            workspace.endPresentation()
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
        guard targets[window] != nil else { return }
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
