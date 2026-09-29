// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ApplicationServices
import ExoCore

/// A window found through Accessibility, with the element exowm moves and focuses it through.
public struct DiscoveredWindow: Sendable {
    public let snapshot: WindowSnapshot
    public let element: AXRef

    public var id: WindowID { snapshot.id }
}

/// What happens to windows and apps, delivered on the main actor.
public enum WindowEvent: Sendable {
    /// A window was created, or came back from the Dock.
    case appeared(DiscoveredWindow)
    /// A window was closed.
    case disappeared(WindowID)
    /// A window went into the Dock.
    case minimized(WindowID)
    /// A window moved or changed size, whoever did it (exowm included).
    case moved(WindowID)
    /// An app's focused window changed.
    case focused(WindowID)
    /// The complete list of an app's windows, after a rescan.
    case scanned(pid_t, [DiscoveredWindow])
    case appLaunched(pid_t)
    case appTerminated(pid_t)
    case appActivated(pid_t)
    case appHidden(pid_t)
    case appUnhidden(pid_t)
    case spaceChanged
    case screensChanged
    case woke
}

/// Watches regular apps and their windows through Accessibility and NSWorkspace. Accessibility
/// observers deliver on the main run loop; anything that asks an app something runs on that app's queue.
@MainActor
public final class AccessibilityService {
    public var onEvent: ((WindowEvent) -> Void)?

    private struct TrackedApp: Sendable {
        let info: AppInfo
        let element: AXRef
        let observer: ObserverRef
    }

    private let queues: AppQueues
    private var apps: [pid_t: TrackedApp] = [:]
    private var elementsByWindow: [WindowID: AXRef] = [:]
    private var windowsByElement: [AXRef: WindowID] = [:]
    private var notificationTokens: [NSObjectProtocol] = []

    nonisolated private static let appNotifications = [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification]
    nonisolated private static let windowNotifications = [
        kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
        kAXWindowMovedNotification, kAXWindowResizedNotification,
    ]

    public init(queues: AppQueues) {
        self.queues = queues
    }

    public func start() {
        observeWorkspace()
        for app in NSWorkspace.shared.runningApplications where Self.isManageable(app) {
            track(app)
        }
    }

    public func element(for window: WindowID) -> AXRef? {
        elementsByWindow[window]
    }

    /// Lists the windows of every tracked app; `completion` runs once the slowest app has answered.
    public func scanAll(completion: @escaping @Sendable @MainActor ([DiscoveredWindow]) -> Void) {
        let group = DispatchGroup()
        let collector = ScanCollector()
        for pid in apps.keys {
            read(pid, group: group) { windows in collector.windows += windows ?? [] }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated { completion(collector.windows) }
        }
    }

    /// Relists one app's windows and emits `.scanned`, unless the app doesn't answer.
    public func scan(_ pid: pid_t) {
        read(pid) { [weak self] windows in
            guard let windows else {
                Log.ax.notice("pid \(pid) didn't list its windows")
                return
            }
            self?.onEvent?(.scanned(pid, windows))
        }
    }

    public func scanEveryApp() {
        for pid in apps.keys {
            scan(pid)
        }
    }

    /// The window `pid` has focused, if any.
    public func focusedWindow(of pid: pid_t, completion: @escaping @Sendable @MainActor (WindowID?) -> Void) {
        guard let app = apps[pid] else {
            completion(nil)
            return
        }
        let element = app.element
        queues.queue(for: pid).async {
            let number = element.element.element(kAXFocusedWindowAttribute)?.windowNumber
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(number.map { WindowID(pid: pid, number: $0) }) }
            }
        }
    }

    public func frame(of window: WindowID, completion: @escaping @Sendable @MainActor (CGRect?) -> Void) {
        guard let element = elementsByWindow[window] else {
            completion(nil)
            return
        }
        queues.queue(for: window.pid).async {
            let frame = element.element.frame
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(frame) }
            }
        }
    }

    // MARK: Apps

    private static func isManageable(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }

    private func track(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard apps[pid] == nil else { return }
        var observer: AXObserver?
        guard AXObserverCreate(pid, accessibilityCallback, &observer) == .success, let observer else {
            Log.ax.error("couldn't observe \(app.localizedName ?? "pid \(pid)", privacy: .public)")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        let element = AXRef(AXUIElementCreateApplication(pid))
        AXUIElementSetMessagingTimeout(element.element, 1.0)
        let tracked = TrackedApp(info: AppInfo(app), element: element, observer: ObserverRef(observer: observer))
        apps[pid] = tracked
        Self.registerAppNotifications(tracked, refcon: Refcon(self), queue: queues.queue(for: pid))
    }

    /// Apps that just launched may not answer yet, so registration is retried a few times.
    nonisolated private static func registerAppNotifications(
        _ app: TrackedApp, refcon: Refcon, queue: DispatchQueue, attempt: Int = 1
    ) {
        queue.asyncAfter(deadline: .now() + (attempt == 1 ? 0 : 1)) {
            let results = appNotifications.map {
                AXObserverAddNotification(app.observer.observer, app.element.element, $0 as CFString, refcon.pointer)
            }
            if results.contains(.cannotComplete), attempt < 5 {
                registerAppNotifications(app, refcon: refcon, queue: queue, attempt: attempt + 1)
            }
        }
    }

    private func untrack(_ pid: pid_t) {
        guard let app = apps.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(app.observer.observer), .defaultMode)
        for (window, element) in elementsByWindow where window.pid == pid {
            elementsByWindow[window] = nil
            windowsByElement[element] = nil
        }
        queues.remove(pid)
    }

    private func appLaunched(_ pid: pid_t) {
        onEvent?(.appLaunched(pid))
        // Give the app a moment to set up Accessibility before observing it and listing its windows.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, let app = NSRunningApplication(processIdentifier: pid), Self.isManageable(app) else { return }
            self.track(app)
            self.scan(pid)
        }
    }

    // MARK: Windows

    /// Reads `pid`'s windows on its queue, then calls `then` on the main actor (`nil` if the app didn't answer).
    private func read(
        _ pid: pid_t,
        group: DispatchGroup? = nil,
        then: @escaping @Sendable @MainActor ([DiscoveredWindow]?) -> Void
    ) {
        guard let app = apps[pid] else { return }
        let refcon = Refcon(self)
        group?.enter()
        queues.queue(for: pid).async {
            let windows = Self.readWindows(of: app, refcon: refcon)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    windows?.forEach(self.remember)
                    then(windows)
                }
                group?.leave()
            }
        }
    }

    nonisolated private static func readWindows(of app: TrackedApp, refcon: Refcon) -> [DiscoveredWindow]? {
        guard let elements = app.element.element.elementsIfAvailable(kAXWindowsAttribute) else { return nil }
        return elements.compactMap { readWindow($0, of: app, refcon: refcon) }
    }

    /// Also subscribes to the window's own notifications (closed, minimized, moved…).
    nonisolated private static func readWindow(_ element: AXUIElement, of app: TrackedApp, refcon: Refcon) -> DiscoveredWindow? {
        guard let number = element.windowNumber else { return nil }
        for notification in windowNotifications {
            AXObserverAddNotification(app.observer.observer, element, notification as CFString, refcon.pointer)
        }
        let snapshot = WindowReader.snapshot(of: element, number: number, app: app.info, level: WindowServer.level(of: number))
        return DiscoveredWindow(snapshot: snapshot, element: AXRef(element))
    }

    private func remember(_ window: DiscoveredWindow) {
        elementsByWindow[window.id] = window.element
        windowsByElement[window.element] = window.id
    }

    private func forget(_ window: WindowID) {
        if let element = elementsByWindow.removeValue(forKey: window) {
            windowsByElement[element] = nil
        }
    }

    fileprivate func handle(_ notification: String, _ element: AXRef) {
        switch notification {
        case kAXWindowCreatedNotification, kAXWindowDeminiaturizedNotification:
            readNewWindow(element)
        case kAXUIElementDestroyedNotification:
            guard let window = windowsByElement[element] else { return }
            forget(window)
            onEvent?(.disappeared(window))
        case kAXWindowMiniaturizedNotification:
            if let window = windowsByElement[element] { onEvent?(.minimized(window)) }
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            if let window = windowsByElement[element] { onEvent?(.moved(window)) }
        case kAXFocusedWindowChangedNotification:
            focusChanged(to: element)
        default:
            break
        }
    }

    /// Apps often finish setting a window up just after announcing it, so read it a moment later.
    private func readNewWindow(_ element: AXRef) {
        guard let pid = element.element.pid, let app = apps[pid] else { return }
        let refcon = Refcon(self)
        queues.queue(for: pid).asyncAfter(deadline: .now() + 0.1) {
            guard let window = Self.readWindow(element.element, of: app, refcon: refcon) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.remember(window)
                    self.onEvent?(.appeared(window))
                }
            }
        }
    }

    private func focusChanged(to element: AXRef) {
        if let window = windowsByElement[element] {
            onEvent?(.focused(window))
            return
        }
        guard let pid = element.element.pid else { return }
        queues.queue(for: pid).async {
            guard let number = element.element.windowNumber else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.onEvent?(.focused(WindowID(pid: pid, number: number))) }
            }
        }
    }

    // MARK: NSWorkspace

    private func observeWorkspace() {
        let workspace = NSWorkspace.shared.notificationCenter
        observeApp(workspace, NSWorkspace.didLaunchApplicationNotification) { [weak self] pid in
            self?.appLaunched(pid)
        }
        observeApp(workspace, NSWorkspace.didTerminateApplicationNotification) { [weak self] pid in
            self?.untrack(pid)
            self?.onEvent?(.appTerminated(pid))
        }
        observeApp(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] pid in
            self?.onEvent?(.appActivated(pid))
        }
        observeApp(workspace, NSWorkspace.didHideApplicationNotification) { [weak self] pid in
            self?.onEvent?(.appHidden(pid))
        }
        observeApp(workspace, NSWorkspace.didUnhideApplicationNotification) { [weak self] pid in
            self?.onEvent?(.appUnhidden(pid))
        }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification, .spaceChanged)
        observe(workspace, NSWorkspace.didWakeNotification, .woke)
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification, .screensChanged)
    }

    private func observeApp(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        _ handler: @escaping @Sendable @MainActor (pid_t) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { handler(pid) }
        }
        notificationTokens.append(token)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ event: WindowEvent) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(event) }
        }
        notificationTokens.append(token)
    }
}

/// An `AXObserver` handed to an app's queue to register notifications.
private struct ObserverRef: @unchecked Sendable {
    let observer: AXObserver
}

/// The service pointer Accessibility passes back to `accessibilityCallback`.
private struct Refcon: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer

    @MainActor
    init(_ service: AccessibilityService) {
        pointer = Unmanaged.passUnretained(service).toOpaque()
    }
}

@MainActor
private final class ScanCollector {
    var windows: [DiscoveredWindow] = []
}

/// Observers are scheduled on the main run loop, so this runs on the main thread.
private func accessibilityCallback(
    _: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let service = Unmanaged<AccessibilityService>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    let element = AXRef(element)
    MainActor.assumeIsolated { service.handle(name, element) }
}
