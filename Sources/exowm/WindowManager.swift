// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import Carbon.HIToolbox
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
        /// Each display, left to right, and which of them has focus.
        var displays: [DisplaySummary] = []
        var focusedDisplay = 0
    }

    /// The workspace a display shows, and its range.
    struct DisplaySummary: Equatable {
        var workspace: Int
        var range: Range<Int>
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
    private var followsSentWindows = true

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
    /// The ⌥W workspace switcher (DESIGN.md §3.13) or ⌥Tab column switcher (§3.15), and the card
    /// picked while it's open.
    private let switcher = SwitcherPanel()
    private var switcherSelection: Int?
    private var switcherKind = SwitcherKind.workspaces
    private var switcherCount = 0
    /// The modifiers held to open the switcher: letting go of them switches.
    private var switcherHold: CGEventFlags = []
    private var switcherWatch: Timer?
    /// Esc and Return, which only work while the switcher is open.
    private var switcherKeys: [UInt32] = []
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

    /// Where windows that left may come back to (DESIGN.md §3.6), by window: minimized, hidden with
    /// their app or by it, or gone full screen.
    private var slots: [WindowID: Slot] = [:]
    /// The place of each app's last closed window, for a moment: Ghostty and browsers sometimes close a
    /// window and open a new one in its stead.
    private var closed: [pid_t: (workspace: Int, slot: Slot, at: ContinuousClock.Instant)] = [:]
    /// The places of an app's windows, noted as the first of them closes: if the app is quitting, the
    /// others follow one by one.
    private var arrangements: [pid_t: (windows: [Departed], at: ContinuousClock.Instant)] = [:]
    /// Places waiting for apps to start again, by bundle ID, left to right: where their windows were
    /// when they quit, or when exowm last saved the layout.
    private var departed: [String: [Departed]] = [:]
    /// New IDs of windows that came back after their app restarted, by old ID, so the next ones find
    /// their neighbours.
    private var renamed: [WindowID: WindowID] = [:]
    /// Each window's app and title, saved with the layout to recognise it after its app restarts.
    private var identities: [WindowID: SavedWindow] = [:]
    /// Floating windows ⌥F tucked away, by workspace: parked until ⌥F again, or their app is
    /// brought forward (DESIGN.md §3.17).
    private var tucked: [Int: Set<WindowID>] = [:]
    /// Floating windows, the one focused most recently last.
    private var floatOrder: [WindowID] = []
    /// Windows ⌥T moved between floating and tiled, against how exowm classes them: true floats.
    private var chosenFloating: [WindowID: Bool] = [:]
    /// What each window was when it arrived, for matching rules again later, like rebalancing.
    private var snapshots: [WindowID: WindowSnapshot] = [:]
    /// The width in points last chosen for each app with the width keys, by bundle ID (DESIGN.md §3.16).
    private var appWidths: [String: Double] = [:]
    /// What ⌃⌥B changed, for pressing it again to undo: each workspace's columns, and their widths
    /// before and after. Gone once a width changes some other way.
    private var rebalanced: [Int: (windows: [[WindowID]], before: [Double], after: [Double])]?

    private struct Departed {
        let window: WindowID
        let identity: SavedWindow
        let workspace: Int
        let slot: Slot
    }

    /// How long a closed window's place waits for a window its app opens in its stead.
    private static let recreateGrace: Duration = .milliseconds(1500)
    /// How soon after an app starts its windows count as coming back rather than new.
    private static let restartGrace: TimeInterval = 60

    private var focusIntent: (window: WindowID, deadline: ContinuousClock.Instant)?
    private var lastFocused: WindowID?
    /// When exowm last switched workspaces itself: focus reports right after it are echoes.
    private var lastSwitch: ContinuousClock.Instant?
    private var rescanTimer: Timer?
    private var screenWatch: Timer?

    /// Moves reported this soon after exowm's own write are echoes of it (DESIGN.md §6.5).
    private static let echoWindow: Duration = .milliseconds(800)
    private static let switchSettle: Duration = .seconds(1)

    init() {
        accessibility = AccessibilityService(queues: queues)
    }

    /// Call once the Accessibility permission is granted.
    func start() {
        accessibility.onEvent = { [weak self] event in self?.handle(event) }
        switcher.onChoose = { [weak self] index in self?.chooseInSwitcher(index) }
        accessibility.start()
        startRescanTimer()
        startWatchingTheScreen()
        updateBlocker()
        updateManagement()
    }

    /// The windows exowm manages, with their app, for making a rule from one in the settings window.
    var managedWindows: [(bundleID: String, app: String, title: String)] {
        identities.compactMap { window, identity in
            identity.bundleID.map { ($0, appNames[window] ?? $0, identity.title) }
        }
    }

    /// While the settings window records a shortcut, exowm's own keys stand aside so it gets them.
    var isRecordingKeys = false {
        didSet {
            guard isManaging, isRecordingKeys != oldValue else { return }
            hotkeys.unregisterAll()
            registerHotkeys()
        }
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
        followsSentWindows = config.followSentWindows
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
        guard canReadWindowNumbers else {
            // Without the private function that names windows, exowm can't tell them apart (DESIGN.md §6.4).
            status = .paused(reason: "this version of macOS isn't supported yet")
            return
        }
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
                switch self.classify(window) {
                case .tile: tiled.append(window)
                case .float: floating.append(window)
                case .ignore: continue
                }
                self.appNames[window.id] = window.snapshot.appName
            }
            let found = Dictionary((tiled + floating).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let saved = self.stateStore.load()
            let (names, waiting) = self.recognise(saved, among: tiled + floating)
            self.departed = waiting
            for window in tiled + floating {
                self.identities[window.id] = SavedWindow(bundleID: window.snapshot.bundleID, title: window.snapshot.title)
                self.snapshots[window.id] = window.snapshot
            }
            self.workspaces = (saved?.workspaces.renaming(names) ?? Workspaces()).restored(
                tiled: tiled.map(\.id),
                floating: floating.map(\.id),
                home: { found[$0].flatMap { self.rules.effects(for: $0.snapshot).workspace } },
                width: { found[$0].map(self.initialWidth(of:)) ?? self.settings.defaultWidth }
            )
            self.assignDisplays()
            self.appWidths = saved?.appWidths ?? self.appWidths
            self.minimumWidths = Dictionary(
                (saved?.minimumWidths ?? [:]).map { (names[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: max
            ).filter { found[$0.key] != nil }
            if let saved {
                let kept = saved.workspaces.renaming(names).tiledWindows.filter { found[$0] != nil }.count
                Log.layout.notice(
                    "restored the saved layout: \(kept) of \(tiled.count) tiled windows kept their place, \(names.count) recognised after their app restarted"
                )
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
        closeSwitcher()
        hotkeys.unregisterAll()
        border.hide()
        finishAnimations()
        putEveryWindowOnScreen()
        resetFrames()
        Log.layout.notice("stopped managing; every window moved fully on screen")
        writer.whenIdle {
            MainActor.assumeIsolated { completion() }
        }
    }

    /// Moves every window exowm placed fully onto a display: parked floating ones back where they
    /// were, the rest as little as possible, like strip columns partly past the edge of the screen.
    private func putEveryWindowOnScreen() {
        for (window, placement) in targets {
            let frame = (placement.isParked ? floatingFrames[window] : nil) ?? onScreen(placement.frame)
            guard frame != placement.frame || placement.isParked, let element = accessibility.element(for: window) else { continue }
            writer.write(frame, to: window, element: element)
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
        // What had focus may be gone by the time exowm manages windows again.
        lastFocused = nil
        focusIntent = nil
        homes = [:]
        hiddenForPresentation = [:]
        slots = [:]
        closed = [:]
        arrangements = [:]
        departed = [:]
        renamed = [:]
        identities = [:]
        snapshots = [:]
        rebalanced = nil
        tucked = [:]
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

    /// `frame` moved as little as possible to be fully on the display it's mostly on (the main one if
    /// none): its top left corner, at least, if it's bigger than the display.
    private func onScreen(_ frame: CGRect) -> CGRect {
        guard let area = (screen(containing: frame) ?? mainScreen)?.visibleFrame else { return frame }
        var frame = frame
        frame.origin.x = min(max(frame.minX, area.minX), max(area.maxX - frame.width, area.minX))
        frame.origin.y = min(max(frame.minY, area.minY), max(area.maxY - frame.height, area.minY))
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
        guard !screens.isEmpty else { return }
        workspaces.setDisplays(screens.map(\.id), limit: workspaceCount)
    }

    /// After a burst of display changes settles: each visible workspace is laid out anew on its display,
    /// and the one you're on stays in front of you (DESIGN.md §3.11).
    private func displaysChanged() {
        displayChange = nil
        closeSwitcher()
        screens = ScreenGeometry.screens()
        guard isManaging, !screens.isEmpty else { return }
        let before = workspaces.shown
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
        followWorkspaces(from: before, reparking: true)
    }

    /// Floating windows go along with their workspaces after the displays' workspaces change: ones
    /// whose workspace hid park, ones whose workspace came back show, and ones whose workspace is on
    /// another display now move there. `reparking`: ones already parked park again.
    private func followWorkspaces(from before: [DisplayID: Int], reparking: Bool = false) {
        let was = Dictionary(before.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        for (window, home) in workspaces.floating {
            guard let display = workspaces.display(showing: home) else {
                if was[home] != nil || reparking { parkFloating(window) }
                continue
            }
            if was[home] == nil {
                unparkFloating(window)
            } else if was[home] != display, !isHidden(floating: window, home: home),
                      let screen = screens.first(where: { $0.id == display }) {
                moveFloating(window, onto: screen)
            }
        }
    }

    /// ⌥D: focus the next display, on its workspace's selected window (DESIGN.md §3.11).
    private func focusNextDisplay() {
        guard let next = nextScreen() else { return }
        workspaces.focus(display: next.id)
        relayout()
        focusSelection()
    }

    /// ⌥⇧D: the focused window joins the workspace on the next display, and focus follows it.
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
        guard !isRecordingKeys else { return }
        for (binding, command) in keyBindings {
            let registered = hotkeys.register(KeyCombo(binding)) { [weak self] in self?.perform(command, key: binding) }
            if !registered {
                Log.app.error("couldn't register \(binding.description, privacy: .public); another app may hold it")
            }
        }
    }

    /// `key`: the key that asked for it, if one did.
    private func perform(_ command: Command, key: KeyBinding? = nil) {
        guard isManaging else { return }
        // While the switcher is open, its keys and the arrows move along the cards, a digit goes
        // straight to that workspace, and anything else closes it first (DESIGN.md §3.13).
        if switcherSelection != nil {
            switch command {
            case let .switcher(forward) where switcherKind == .workspaces, let .columnSwitcher(forward) where switcherKind == .columns:
                moveInSwitcher(by: forward ? 1 : -1)
                return
            case .focus(.left):
                moveInSwitcher(by: -1)
                return
            case .focus(.right):
                moveInSwitcher(by: 1)
                return
            default:
                closeSwitcher()
            }
        }
        // Any other key ends a presentation first, then does its job (DESIGN.md §3.12).
        let endsPresentation = workspace.presented != nil && !command.keepsPresentation
        if endsPresentation { workspace.endPresentation() }
        defer { if endsPresentation { relayout() } }
        // Widths can't be changed while a display shows every column full width: that ends first.
        switch command {
        case .cycleWidth, .adjustWidth, .toggleFullWidth:
            if workspaces.isFullWidth(workspaces.active) { workspaces.toggleFullWidth() }
        default:
            break
        }
        switch command {
        case let .focus(direction):
            workspace.focus(direction, wrap: settings.wrapFocus || settings.circular)
            relayout()
            focusSelection()
        case let .moveColumn(direction):
            workspace.moveSelectedColumn(direction, wrap: isRing)
            relayout()
        case let .moveWindow(direction):
            finishMove(workspace.moveSelectedWindow(direction, limit: settings.maxWindowsPerColumn, wrap: isRing))
        case let .stack(direction):
            finishMove(workspace.stackSelected(direction, limit: settings.maxWindowsPerColumn, wrap: isRing))
        case let .pop(direction):
            finishMove(workspace.popSelected(direction))
        case let .cycleWidth(forward):
            forgetMinimumWidthsOfSelectedColumn()
            workspace.cycleSelectedWidth(forward: forward, presets: settings.widthPresets)
            rememberSelectedWidth()
            relayout()
        case let .adjustWidth(delta):
            forgetMinimumWidthsOfSelectedColumn()
            workspace.adjustSelectedWidth(by: delta)
            rememberSelectedWidth()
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
            switchWorkspace(to: workspaces.neighbour(1))
        case .previousWorkspace:
            switchWorkspace(to: workspaces.neighbour(-1))
        case .focusNextDisplay:
            focusNextDisplay()
        case .sendToNextDisplay:
            sendFocusedWindowToNextDisplay()
        case let .switcher(forward):
            openSwitcher(.workspaces, forward: forward, key: key)
        case let .columnSwitcher(forward):
            openSwitcher(.columns, forward: forward, key: key)
        case .rebalance:
            rebalance()
        case .toggleFloating:
            toggleFloating()
        case .floatingWindows:
            showOrTuckFloatingWindows()
        case .toggleFullWidthDisplay:
            workspaces.toggleFullWidth()
            relayout()
            Log.layout.info("full-width mode \(self.workspaces.isFullWidth(self.workspaces.active) ? "on" : "off", privacy: .public)")
        }
    }

    /// Whether the workspace you're on is laid out as a ring (DESIGN.md §3.4): moves and stacking
    /// then cross the seam too.
    private var isRing: Bool {
        guard let screen = screen(showing: workspaces.active) ?? mainScreen else { return false }
        let space = workspaces.isFullWidth(workspaces.active) ? workspace.widened() : workspace
        return Layout.ringLength(for: space, area: screen.visibleFrame, settings: settings, minimumWidths: minimumWidths) != nil
    }

    // MARK: Floating windows

    /// How exowm classes a window, unless ⌥T chose otherwise for it.
    private func classify(_ window: DiscoveredWindow) -> WindowDisposition {
        let disposition = Eligibility.classify(window.snapshot, rules: rules)
        guard let float = chosenFloating[window.id] else { return disposition }
        switch disposition {
        case .tile, .float: return float ? .float(.chosen) : .tile
        case .ignore: return disposition
        }
    }

    /// ⌥T (DESIGN.md §3.17): the focused window leaves the strip and floats in the middle of the
    /// screen, or a floating one joins the strip as a new column. exowm keeps to that choice while
    /// the window is around.
    private func toggleFloating() {
        guard let window = lastFocused ?? workspace.selection, workspaces.index(of: window) == workspaces.active else { return }
        let active = workspaces.active
        forgetPlacement(of: window)
        if workspaces.isFloating(window) {
            tucked[active]?.remove(window)
            floatingFrames[window] = nil
            workspaces.remove(window)
            workspaces.addTiled(window, to: active, width: snapshots[window].flatMap { rules.effects(for: $0).width } ?? settings.defaultWidth)
            chosenFloating[window] = false
            workspace.select(window)
            relayout()
            focus(window)
            Log.layout.info("\(window, privacy: .public) tiled with ⌥T")
        } else if workspace.contains(window) {
            workspaces.remove(window)
            workspaces.addFloating(window, to: active)
            chosenFloating[window] = true
            floatOrder.removeAll { $0 == window }
            floatOrder.append(window)
            relayout()
            if let screen = screen(showing: active) ?? mainScreen, let element = accessibility.element(for: window) {
                // Smaller than a column, in the middle, a step on from the other floating windows: plainly
                // floating, and not hiding one of them.
                let area = screen.visibleFrame
                let others = switcherFloats.count - 1
                let size = CGSize(width: (area.width * 0.6).rounded(), height: (area.height * 0.7).rounded())
                let shift = Double(others % 6) * 36
                let frame = CGRect(
                    x: min(area.midX - size.width / 2 + shift, area.maxX - size.width).rounded(),
                    y: min(area.midY - size.height / 2 + shift, area.maxY - size.height).rounded(),
                    width: size.width, height: size.height
                )
                lastWrite[window] = .now
                writer.write(frame, to: window, element: element)
            }
            focus(window)
            Log.layout.info("\(window, privacy: .public) floated with ⌥T")
        }
    }

    /// What exowm knew about where a window was put, for one that leaves the strip or joins it.
    private func forgetPlacement(of window: WindowID) {
        motion.stop(window)
        targets[window] = nil
        settled[window] = nil
        strip[window] = nil
        rendered[window] = nil
    }

    /// ⌥F (DESIGN.md §3.17): the workspace's floating windows come to the front, the one focused
    /// last with focus; from one of them, they're tucked away instead, parked at the edge until ⌥F
    /// again or until their app comes forward. Tucked away, ⌥F brings them back.
    private func showOrTuckFloatingWindows() {
        let active = workspaces.active
        let floats = switcherFloats
        guard !floats.isEmpty else {
            NSSound.beep()
            return
        }
        if let focused = lastFocused, floats.contains(focused), tucked[active]?.isEmpty ?? true {
            tucked[active] = Set(floats)
            floats.forEach(parkFloating)
            focusSelection()
            Log.layout.info("\(floats.count) floating windows tucked away")
            return
        }
        Task { await bringForward(floats) }
    }

    /// Floating windows to the front in a staircase (DESIGN.md §3.17): each keeps its size, the
    /// group in the middle of the screen, each one a step right and down from the one before, so none
    /// hides another. They come forward one after another, so the last ends up on top with focus.
    private func bringForward(_ floats: [WindowID]) async {
        let active = workspaces.active
        let away = tucked.removeValue(forKey: active) ?? []
        var frames: [WindowID: CGRect] = [:]
        for window in floats {
            if away.contains(window) || targets[window]?.isParked == true, let frame = floatingFrames[window] {
                frames[window] = frame
            } else {
                frames[window] = await withCheckedContinuation { continuation in
                    accessibility.frame(of: window) { continuation.resume(returning: $0) }
                }
            }
        }
        guard isManaging, workspaces.active == active, let area = (screen(showing: active) ?? mainScreen)?.visibleFrame else { return }
        away.forEach(unparkFloating)
        let steps = staircase(floats.map { frames[$0]?.size ?? CGSize(width: area.width * 0.6, height: area.height * 0.7) }, in: area)
        for (window, frame) in zip(floats, steps) {
            guard let element = accessibility.element(for: window) else { continue }
            lastWrite[window] = .now
            writer.write(frame, to: window, element: element)
        }
        for (index, window) in floats.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(80)) }
            guard isManaging, workspaces.active == active else { return }
            focus(window)
        }
        Log.layout.info("\(floats.count) floating windows brought to the front")
    }

    /// Frames for windows of `sizes`, a step right and down from one to the next, the whole staircase
    /// in the middle of `area` and inside it.
    private func staircase(_ sizes: [CGSize], in area: CGRect) -> [CGRect] {
        let step = 36.0
        let middle = Double(sizes.count - 1) / 2
        return sizes.enumerated().map { index, size in
            let width = min(size.width, area.width)
            let height = min(size.height, area.height)
            let shift = (Double(index) - middle) * step
            let x = min(max(area.midX - width / 2 + shift, area.minX), area.maxX - width)
            let y = min(max(area.midY - height / 2 + shift, area.minY), area.maxY - height)
            return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
        }
    }

    // MARK: Rebalancing

    /// The width just chosen for the selected column, in points on its display, becomes its app's.
    private func rememberSelectedWidth() {
        guard let index = workspace.selectedColumnIndex, let window = workspace.columns[index].activeWindow,
              let bundleID = identities[window]?.bundleID, let screen = screen(showing: workspaces.active) ?? mainScreen else { return }
        let area = screen.visibleFrame.width - 2 * settings.outerGap
        appWidths[bundleID] = Layout.columnWidth(workspace.columns[index].width, areaWidth: area, gap: settings.gap).rounded()
    }

    /// ⌃⌥B (DESIGN.md §3.16): every workspace's columns get new widths for the display they're on,
    /// from rules, the widths chosen for their apps, and a comfortable width. Again, before any
    /// width changes otherwise, puts the old widths back. Full-width mode ends, to show them.
    private func rebalance() {
        workspaces.endFullWidth()
        if let rebalanced, rebalanced.allSatisfy({ index, change in
            workspaces.spaces[index].columns.map(\.windows) == change.windows && workspaces.spaces[index].columns.map(\.width) == change.after
        }) {
            for (index, change) in rebalanced {
                workspaces.modify(index) { $0.setWidths(change.before) }
            }
            self.rebalanced = nil
            relayout()
            Log.layout.info("rebalancing undone")
            return
        }
        var changes: [Int: (windows: [[WindowID]], before: [Double], after: [Double])] = [:]
        for index in workspaces.spaces.indices where !workspaces.spaces[index].columns.isEmpty {
            let space = workspaces.spaces[index]
            let display = workspaces.display(showing: index) ?? workspaces.home(of: index)
            guard let screen = screens.first(where: { $0.id == display }) ?? mainScreen else { continue }
            let preferences = space.columns.map { column in
                Rebalance.Preference(
                    rule: column.windows.lazy.compactMap { self.snapshots[$0].flatMap { self.rules.effects(for: $0).width } }.first,
                    remembered: column.activeWindow.flatMap { self.identities[$0]?.bundleID }.flatMap { self.appWidths[$0] }
                )
            }
            let widths = Rebalance.widths(for: space, areaWidth: screen.visibleFrame.width, settings: settings, preferences: preferences)
            changes[index] = (space.columns.map(\.windows), space.columns.map(\.width), widths)
            workspaces.modify(index) { $0.setWidths(widths) }
        }
        rebalanced = changes
        relayout()
        Log.layout.info("rebalanced \(changes.count) workspaces")
    }

    // MARK: Switcher

    enum SwitcherKind {
        case workspaces
        case columns
    }

    /// Opens a switcher on the focused display. It stays open while `key`'s modifiers are held (shift
    /// aside, which only moves back); letting go switches. The workspace switcher starts on the
    /// workspace shown before this one, so a quick tap and release goes back and forth (DESIGN.md
    /// §3.13); the column switcher on the next column along the strip (§3.15).
    private func openSwitcher(_ kind: SwitcherKind, forward: Bool, key: KeyBinding?) {
        guard let screen = screen(showing: workspaces.active) ?? mainScreen else { return }
        let cards: [SwitcherCard]
        let selection: Int
        switch kind {
        case .workspaces:
            let count = workspaceCount
            guard count > 1 else { return }
            let previous = workspaces.previous.flatMap { $0 < count && $0 != workspaces.active ? $0 : nil }
            selection = previous ?? (workspaces.active + (forward ? 1 : count - 1)) % count
            cards = switcherCards()
        case .columns:
            cards = columnCards()
            let count = cards.count
            guard count > 1 else { return }
            let current = lastFocused.flatMap { switcherFloats.firstIndex(of: $0) }.map { workspace.columns.count + $0 }
                ?? workspace.selectedColumnIndex ?? 0
            selection = (current + (forward ? 1 : count - 1)) % count
        }
        switcherKind = kind
        switcherCount = cards.count
        switcherSelection = selection
        let colour = border.settings.color
        switcher.show(
            cards, selected: selection, icons: appIcons(),
            accent: NSColor(srgbRed: colour.red, green: colour.green, blue: colour.blue, alpha: 1),
            in: ScreenGeometry.appKitFrame(screen.visibleFrame), cardAspect: kind == .columns ? 1 : nil
        )
        let held = key?.modifiers.subtracting(.shift) ?? []
        switcherHold = Self.eventFlags(held)
        if !held.isEmpty {
            switcherWatch = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.watchSwitcherModifiers() }
            }
        }
        // Esc cancels and Return switches, with or without the held modifiers.
        let carbon = key.map { Int(KeyCombo($0).modifiers) & ~shiftKey } ?? 0
        for modifiers in Set([0, carbon]) {
            switcherKeys += [
                hotkeys.add(KeyCombo(kVK_Escape, modifiers)) { [weak self] in self?.closeSwitcher() },
                hotkeys.add(KeyCombo(kVK_Return, modifiers)) { [weak self] in self?.chooseInSwitcher() },
            ].compactMap { $0 }
        }
    }

    private func moveInSwitcher(by step: Int) {
        guard let selection = switcherSelection, switcherCount > 0 else { return }
        let count = switcherCount
        let next = ((selection + step) % count + count) % count
        switcherSelection = next
        switcher.select(next)
    }

    /// Goes to the card picked, or to `index` (a click): its workspace, or its column's window that
    /// last had focus.
    private func chooseInSwitcher(_ index: Int? = nil) {
        guard let selection = index ?? switcherSelection else { return }
        let kind = switcherKind
        closeSwitcher()
        switch kind {
        case .workspaces:
            if selection != workspaces.active { switchWorkspace(to: selection) }
        case .columns:
            if workspace.columns.indices.contains(selection), let window = workspace.columns[selection].activeWindow {
                workspace.select(window)
                relayout()
                focusSelection()
            } else if switcherFloats.indices.contains(selection - workspace.columns.count) {
                let window = switcherFloats[selection - workspace.columns.count]
                if tucked[workspaces.active]?.remove(window) != nil { unparkFloating(window) }
                focus(window)
            }
        }
    }

    private func closeSwitcher() {
        switcherSelection = nil
        switcherCount = 0
        switcherHold = []
        switcherWatch?.invalidate()
        switcherWatch = nil
        switcherKeys.forEach(hotkeys.remove)
        switcherKeys = []
        switcher.hide()
    }

    /// Letting go of the modifiers that opened the switcher switches, like ⌘-Tab.
    private func watchSwitcherModifiers() {
        guard switcherSelection != nil else { return }
        if !CGEventSource.flagsState(.combinedSessionState).contains(switcherHold) { chooseInSwitcher() }
    }

    private static func eventFlags(_ modifiers: KeyBinding.Modifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        return flags
    }

    /// One card per workspace the keys offer: its miniature on the display it's on (or the main one),
    /// its number and label, and where it is or what's in it.
    private func switcherCards() -> [SwitcherCard] {
        (0 ..< min(workspaceCount, workspaces.spaces.count)).map { index in
            let space = workspaces.spaces[index]
            let area = (screen(showing: index) ?? mainScreen)?.visibleFrame ?? .zero
            let count = space.windows.count + workspaces.floating.values.filter { $0 == index }.count
            let status: String
            if index == workspaces.active {
                status = "here"
            } else if let display = workspaces.display(showing: index), let screen = screens.first(where: { $0.id == display }) {
                status = screen.name
            } else {
                status = count == 0 ? "empty" : "\(count) window\(count == 1 ? "" : "s")"
            }
            return SwitcherCard(
                index: index, title: workspaceLabels[index].map { "\(index + 1)  \($0)" } ?? "\(index + 1)", status: status,
                miniature: Miniature.of(space, area: area, settings: settings, minimumWidths: minimumWidths), isEmpty: count == 0
            )
        }
    }

    /// The workspace's floating windows, in the order the column switcher shows them: the one
    /// focused least recently first.
    private var switcherFloats: [WindowID] {
        let floats = workspaces.floating.filter { $0.value == workspaces.active }.map(\.key)
        return floats.sorted { (floatOrder.firstIndex(of: $0) ?? -1, $0.number) < (floatOrder.firstIndex(of: $1) ?? -1, $1.number) }
    }

    /// One card per column of the workspace, in strip order: its windows as their apps' icons, the
    /// title of the one that last had focus, and its app. Then one per floating window (DESIGN.md §3.17).
    private func columnCards() -> [SwitcherCard] {
        let columns = workspace.columns.count
        let floats = switcherFloats.enumerated().map { offset, window in
            let app = appNames[window] ?? ""
            let title = identities[window].map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? app
            return SwitcherCard(
                index: columns + offset, title: title, status: "floating · \(app)",
                miniature: Miniature.of(Column(windows: [window], width: 1)), isEmpty: false
            )
        }
        return columnsOnlyCards() + floats
    }

    private func columnsOnlyCards() -> [SwitcherCard] {
        workspace.columns.enumerated().map { index, column in
            let window = column.activeWindow
            let app = window.flatMap { appNames[$0] } ?? ""
            let title = window.flatMap { identities[$0]?.title }.flatMap { $0.isEmpty ? nil : $0 } ?? app
            let apps = column.windows.compactMap { appNames[$0] }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return SwitcherCard(
                index: index, title: title, status: apps.joined(separator: ", "), miniature: Miniature.of(column), isEmpty: false
            )
        }
    }

    private func appIcons() -> [pid_t: NSImage] {
        var icons: [pid_t: NSImage] = [:]
        for window in workspaces.tiledWindows + workspaces.floating.keys where icons[window.pid] == nil {
            icons[window.pid] = NSRunningApplication(processIdentifier: window.pid)?.icon
        }
        return icons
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
        let before = workspaces.shown
        workspaces.activate(index)
        lastSwitch = .now
        followWorkspaces(from: before)
        if let window, workspace.contains(window) { workspace.select(window) }
        relayout(animated: false)
        if window == nil { focusSelection() }
        Log.layout.info("showing workspace \(index + 1)")
    }

    /// Sends the focused window (a floating one if that's what has focus) to another workspace, and
    /// goes there with it, focused, unless `[workspaces] follow` is off: then focus stays here.
    private func sendFocusedWindow(to index: Int) {
        guard index < workspaceCount, index != workspaces.active else { return }
        let focusedFloating = lastFocused.flatMap { workspaces.floating[$0] == workspaces.active ? $0 : nil }
        guard let window = focusedFloating ?? workspace.selection else { return }
        let from = workspaces.focusedDisplay
        workspaces.send(window, to: index)
        // A window going to another display jumps: gliding there would show it on both on the way.
        if workspaces.display(showing: index) != workspaces.focusedDisplay { strip[window] = nil }
        if followsSentWindows {
            // You go along, and the window keeps focus there (DESIGN.md §3.10).
            switchWorkspace(to: index, following: window)
            if focusedFloating != nil, workspaces.focusedDisplay != from, let screen = screen(showing: index) {
                moveFloating(window, onto: screen)
            }
            focus(window)
            return
        }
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
        !workspaces.isVisible(home) || hiddenForPresentation[home]?.contains(window) == true || tucked[home]?.contains(window) == true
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
        // Still hidden another way, like tucked away by ⌥F while its workspace comes back.
        if let home = workspaces.floating[window], isHidden(floating: window, home: home) { return }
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
            shown: workspaces.shown.isEmpty ? [workspaces.active] : Set(workspaces.shown.values),
            displays: workspaces.displays.compactMap { display in
                workspaces.shown[display].map { DisplaySummary(workspace: $0, range: workspaces.range(of: display)) }
            },
            focusedDisplay: workspaces.displays.firstIndex { $0 == workspaces.focusedDisplay } ?? 0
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
            // A display in full-width mode shows every column full width; their own widths stay.
            let wide = workspaces.isFullWidth(index)
            if shown {
                workspaces.modify(index) {
                    let laidOut = wide ? $0.widened() : $0
                    $0.scrollOffset = Layout.revealOffset(for: laidOut, area: area, settings: settings, minimumWidths: minimumWidths)
                }
            }
            let space = wide ? workspaces.spaces[index].widened() : workspaces.spaces[index]
            let ring = Layout.ringLength(for: space, area: area, settings: settings, minimumWidths: minimumWidths)
            for (window, frame) in Layout.frames(for: space, area: area, settings: settings, minimumWidths: minimumWidths) {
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
                if animate, shown, var previous {
                    // On a ring, a column that crossed the seam comes in from the side it's on now.
                    if let ring, abs(frame.minX - previous.minX) > ring / 2 {
                        previous.origin.x += frame.minX > previous.minX ? ring : -ring
                        motion.stop(window)
                    }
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
        SavedState(workspaces: workspaces, minimumWidths: minimumWidths, windows: identities, appWidths: appWidths)
    }

    // MARK: Windows coming back

    /// Windows whose app restarted since the layout was saved are back under new IDs: recognised by
    /// app and title, then by order, they get their old places (DESIGN.md §3.6). Saved windows of apps
    /// that aren't running yet wait for those apps to start.
    private func recognise(_ saved: SavedState?, among windows: [DiscoveredWindow]) -> ([WindowID: WindowID], [String: [Departed]]) {
        guard let saved, let identities = saved.windows else { return ([:], [:]) }
        let savedIDs = saved.workspaces.tiledWindows + saved.workspaces.floating.keys
        let known = Set(savedIDs)
        let present = Set(windows.map(\.id))
        // Only a window whose app has gone since can be back under another ID.
        let gone = savedIDs.filter { !present.contains($0) && NSRunningApplication(processIdentifier: $0.pid) == nil }
        let names = WindowMatching.match(
            saved: gone.compactMap { window in identities[window].map { (window: window, info: $0) } },
            current: windows.filter { !known.contains($0.id) }.map {
                (window: $0.id, info: SavedWindow(bundleID: $0.snapshot.bundleID, title: $0.snapshot.title))
            }
        )
        var waiting: [String: [Departed]] = [:]
        for place in saved.workspaces.renaming(names).slots(of: gone.filter { names[$0] == nil }) {
            guard let identity = identities[place.window], let bundle = identity.bundleID else { continue }
            waiting[bundle, default: []].append(Departed(window: place.window, identity: identity, workspace: place.workspace, slot: place.slot))
        }
        return (names, waiting)
    }

    /// Where a returning window goes back to, if exowm remembers (DESIGN.md §3.6): the same window
    /// back from the Dock, a hidden app or full screen; a window its app opened in place of one it just
    /// closed; or one of a restarted app's windows.
    private func returningPlace(for window: DiscoveredWindow, home: Int) -> (workspace: Int, slot: Slot)? {
        if let slot = slots.removeValue(forKey: window.id) { return (home, slot) }
        if let last = closed[window.id.pid], last.at.duration(to: .now) < Self.recreateGrace {
            closed[window.id.pid] = nil
            return (last.workspace, last.slot)
        }
        guard let bundle = window.snapshot.bundleID, var waiting = departed[bundle], !waiting.isEmpty,
              let launched = NSRunningApplication(processIdentifier: window.id.pid)?.launchDate,
              Date().timeIntervalSince(launched) < Self.restartGrace else { return nil }
        let entry = waiting.remove(at: waiting.firstIndex { $0.identity.title == window.snapshot.title } ?? 0)
        departed[bundle] = waiting.isEmpty ? nil : waiting
        renamed[entry.window] = window.id
        return (entry.workspace, entry.slot.renaming(renamed))
    }

    /// Notes where all of an app's tiled windows are, unless that was done a moment ago.
    private func noteArrangement(of pid: pid_t) {
        if let noted = arrangements[pid], noted.at.duration(to: .now) < .seconds(5) { return }
        let windows = workspaces.tiledWindows.filter { $0.pid == pid }
        arrangements[pid] = (workspaces.slots(of: windows).compactMap { place in
            identities[place.window].map { Departed(window: place.window, identity: $0, workspace: place.workspace, slot: place.slot) }
        }, .now)
    }

    /// A window closed, or its app hid it: if the window server still has it, it was hidden, and it
    /// comes back to its place when shown again. A closed window's place waits a moment for a window
    /// its app opens in its stead, and the app's windows are noted in case it's quitting.
    private func windowDisappeared(_ window: WindowID) {
        guard let home = workspaces.index(of: window) else { return }
        noteArrangement(of: window.pid)
        if !workspaces.isFloating(window), let slot = workspaces.spaces[home].slot(of: window) {
            closed[window.pid] = (home, slot, .now)
        }
        remove(window, rememberingHome: WindowServer.window(window.number) != nil)
    }

    /// An app quit: its windows leave, and their places wait for it to start again.
    private func appQuit(_ pid: pid_t) {
        var noted = arrangements.removeValue(forKey: pid).flatMap { $0.at.duration(to: .now) < .seconds(30) ? $0.windows : nil } ?? []
        let stillHere = workspaces.tiledWindows.filter { window in window.pid == pid && !noted.contains { $0.window == window } }
        noted += workspaces.slots(of: stillHere).compactMap { place in
            identities[place.window].map { Departed(window: place.window, identity: $0, workspace: place.workspace, slot: place.slot) }
        }
        if let bundle = noted.first?.identity.bundleID { departed[bundle] = noted }
        closed[pid] = nil
        removeWindows(of: pid)
    }

    /// Whether the display `window` is on shows the Space exowm manages: another of exowm's windows
    /// there is on screen (parked ones count). With a full-screen Space or another desktop showing,
    /// none is. Displays each have their own Space, so only that display's windows count.
    private func managedSpaceIsShowing(except window: WindowID, existing: [UInt32: ServerWindow]) -> Bool {
        let display = targets[window].flatMap { screen(containing: $0.frame) }?.id
        return (workspaces.tiledWindows + workspaces.floating.keys).contains { other in
            guard other != window, existing[other.number]?.isOnScreen == true else { return false }
            guard let display else { return true }
            return targets[other].flatMap { screen(containing: $0.frame) }?.id == display
        }
    }

    /// A window as big as a whole display is in full screen, native or an app's own: left alone.
    private func coversADisplay(_ frame: CGRect) -> Bool {
        screens.contains { $0.frame.isClose(to: frame) }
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
            if workspaces.index(of: window) != nil {
                Log.windows.info("\(window, privacy: .public) closed (Accessibility said so)")
            }
            windowDisappeared(window)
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
            appQuit(pid)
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
            if case .woke = event { reapplyAfterWake() }
            // A window leaving full screen may still cover the display at first: look again shortly.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard let self, self.isManaging else { return }
                self.accessibility.scanEveryApp()
            }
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

    /// After sleep, windows may have been moved about while displays went off and on: once things
    /// settle, every window gets its frame again. Display changes redo the layout by themselves.
    private func reapplyAfterWake() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.isManaging, self.displayChange == nil else { return }
            self.targets = self.targets.filter { self.workspaces.isFloating($0.key) }
            self.strip = [:]
            self.relayout(animated: false)
            Log.layout.notice("woke up; every window put back in place")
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

    /// A window joins the workspace it left from (if minimized or hidden), its rule's workspace, or
    /// the shown one. A returning tiled window goes back to its place; a new one gets a new column.
    /// Floating ones are parked if that workspace is hidden.
    private func admit(_ window: DiscoveredWindow) {
        guard workspaces.index(of: window.id) == nil else { return }
        let disposition = classify(window)
        if case .ignore = disposition { return }
        // As big as a whole display: an app's own full screen, left alone like the native one.
        if coversADisplay(window.snapshot.frame) { return }
        var home = homes.removeValue(forKey: window.id)
            ?? rules.effects(for: window.snapshot).workspace
            ?? workspaces.active
        appNames[window.id] = window.snapshot.appName
        identities[window.id] = SavedWindow(bundleID: window.snapshot.bundleID, title: window.snapshot.title)
        snapshots[window.id] = window.snapshot
        if disposition == .tile {
            if let place = returningPlace(for: window, home: home),
               workspaces.restoreTiled(window.id, to: place.slot, in: place.workspace, limit: settings.maxWindowsPerColumn) {
                home = place.workspace
                if lastFocused == window.id { workspaces.modify(home) { $0.select(window.id) } }
                Log.windows.info("\(window.id, privacy: .public) (\(window.snapshot.appName, privacy: .public)) is back in its place")
            } else {
                workspaces.addTiled(window.id, to: home, width: initialWidth(of: window))
                Log.windows.info("admitted \(window.id, privacy: .public) (\(window.snapshot.appName, privacy: .public))")
            }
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
        if rememberingHome {
            homes[window] = home
            if slots[window] == nil, let slot = workspaces.spaces[home].slot(of: window) { slots[window] = slot }
        }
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
        identities[window] = nil
        snapshots[window] = nil
        for index in tucked.keys { tucked[index]?.remove(window) }
        floatOrder.removeAll { $0 == window }
        chosenFloating[window] = nil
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
        let windows = (workspaces.tiledWindows + workspaces.floating.keys).filter { $0.pid == pid }
        if rememberingHome {
            // Noted together, their places point at each other, so they come back in order.
            for place in workspaces.slots(of: windows) {
                slots[place.window] = place.slot
            }
        }
        for window in windows {
            remove(window, rememberingHome: rememberingHome)
        }
    }

    /// Brings exowm in line with a fresh list of an app's windows, including windows that a rule
    /// change turned from tiled to floating or back (they stay on their workspace).
    private func reconcile(_ pid: pid_t, _ windows: [DiscoveredWindow]) {
        let listed = Set(windows.map(\.id))
        let existing = WindowServer.windows()
        for window in workspaces.tiledWindows + workspaces.floating.keys where window.pid == pid && !listed.contains(window) {
            guard !existing.isEmpty else { continue }
            guard let server = existing[window.number] else {
                Log.windows.info("\(window, privacy: .public) gone (a rescan didn't find it)")
                remove(window)
                continue
            }
            // Still there, so not closed. On another Space (a full-screen one, say) it stays; hidden by
            // its app while the rest shows, it leaves, and comes back to its place (DESIGN.md §3.6).
            if !server.isOnScreen, managedSpaceIsShowing(except: window, existing: existing) {
                Log.windows.info("\(window, privacy: .public) hidden by its app (a rescan found it off screen)")
                remove(window, rememberingHome: true)
            }
        }
        for window in windows {
            if workspaces.index(of: window.id) != nil {
                identities[window.id] = SavedWindow(bundleID: window.snapshot.bundleID, title: window.snapshot.title)
                snapshots[window.id] = window.snapshot
            }
            let disposition = classify(window)
            let floating = workspaces.isFloating(window.id)
            switch disposition {
            case .ignore(.notOnScreen):
                // New windows join once they're shown. A managed one hidden by its app while the rest
                // shows leaves, and comes back to its place.
                if workspaces.index(of: window.id) != nil, managedSpaceIsShowing(except: window.id, existing: existing) {
                    remove(window.id, rememberingHome: true)
                }
            case .ignore(.fullscreen), .ignore(.minimized):
                remove(window.id, rememberingHome: true)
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
        if workspaces.isFloating(window) {
            floatOrder.removeAll { $0 == window }
            floatOrder.append(window)
            // ⌘-Tab or the Dock to a window ⌥F tucked away brings it back.
            if tucked[home]?.remove(window) != nil { unparkFloating(window) }
        }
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
        accessibility.state(of: window) { [weak self] state in
            guard let self else { return }
            guard self.isManaging, let state, let target = self.targets[window], !self.motion.isMoving(window) else {
                self.driftChecks.remove(window)
                self.setNeedsBorderUpdate()
                return
            }
            let frame = state.frame
            if state.isFullscreen || self.coversADisplay(frame) {
                // Full screen, native or an app's own, is left alone; the window's place waits for it.
                self.driftChecks.remove(window)
                self.remove(window, rememberingHome: true)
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

    /// Accessibility only reports a window destroyed once its app frees it, which can be seconds later,
    /// or never. The window server knows at once that the window left the screen, so it's asked
    /// several times a second, in a few milliseconds each (DESIGN.md §3.6).
    private func startWatchingTheScreen() {
        screenWatch = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkWindowsOnScreen() }
        }
        // Lets macOS group the wake-ups with others, for the battery's sake.
        screenWatch?.tolerance = 0.1
    }

    /// A managed window that left the screen was closed or hidden by its app: its column goes, and
    /// its place is remembered in case it comes back. Not while displays are changing, nor on a display
    /// showing another Space (a full-screen one, say).
    private func checkWindowsOnScreen() {
        guard isManaging, displayChange == nil else { return }
        let onScreen = WindowServer.onScreenWindowNumbers()
        guard !onScreen.isEmpty else { return }
        let missing = (workspaces.tiledWindows + workspaces.floating.keys).filter { !onScreen.contains($0.number) }
        guard !missing.isEmpty else { return }
        let existing = WindowServer.windows()
        for window in missing where existing[window.number] == nil || managedSpaceIsShowing(except: window, existing: existing) {
            Log.windows.info("\(window, privacy: .public) left the screen")
            windowDisappeared(window)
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
