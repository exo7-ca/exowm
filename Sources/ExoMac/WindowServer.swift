// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import CoreGraphics
import ExoCore

/// What the window server knows about a window.
public struct ServerWindow: Sendable {
    /// The stacking level: 0 for normal windows.
    public let level: Int
    /// Shown on the current Space; parked windows count (see `WindowSnapshot.isOnScreen`).
    public let isOnScreen: Bool
}

/// What the window server itself says, as opposed to what apps report through Accessibility.
public enum WindowServer {
    /// Every window there is, in one call; a window missing here no longer exists. No permission
    /// needed (DESIGN.md §6.4).
    public static func windows() -> [UInt32: ServerWindow] {
        let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        var windows: [UInt32: ServerWindow] = [:]
        for window in info {
            if let number = window[kCGWindowNumber as String] as? Int, let server = ServerWindow(window) {
                windows[UInt32(number)] = server
            }
        }
        return windows
    }

    /// The windows on screen now, in one quick call: on the current Space of each display (parked ones count).
    public static func onScreenWindowNumbers() -> Set<UInt32> {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(info.compactMap { ($0[kCGWindowNumber as String] as? Int).map(UInt32.init) })
    }

    /// One window, or `nil` if it doesn't exist.
    public static func window(_ number: UInt32) -> ServerWindow? {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]]
        return info?.first.flatMap(ServerWindow.init)
    }

    /// How rounded the window server draws the window's corners: 16 pt for most windows on macOS 26.
    /// The largest of the four radii, or `nil` if the private SkyLight query isn't there.
    public static func cornerRadius(of window: UInt32) -> Double? {
        guard let query = WindowQuery.shared, case let connection = query.mainConnection(), connection != 0,
              let result = query.queryWindows(connection, [NSNumber(value: window)] as CFArray, 1)?.takeRetainedValue(),
              let iterator = query.copyWindows(result)?.takeRetainedValue(), query.advance(iterator),
              let radii = query.cornerRadii(iterator, 0)?.takeRetainedValue() as? [NSNumber]
        else { return nil }
        return radii.map(\.doubleValue).filter(\.isFinite).max()
    }
}

extension ServerWindow {
    fileprivate init?(_ info: [String: Any]) {
        guard let level = info[kCGWindowLayer as String] as? Int else { return nil }
        self.init(level: level, isOnScreen: info[kCGWindowIsOnscreen as String] as? Bool ?? false)
    }
}

/// SkyLight's window query, looked up when first needed so that a macOS without it only loses the
/// border's exact corners. The signatures are the ones OmniWM uses (SkyLightQueryFunctions.swift).
private struct WindowQuery: Sendable {
    typealias MainConnection = @convention(c) () -> Int32
    typealias QueryWindows = @convention(c) (Int32, CFArray, UInt32) -> Unmanaged<CFTypeRef>?
    typealias CopyWindows = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias Advance = @convention(c) (CFTypeRef) -> Bool
    typealias CornerRadii = @convention(c) (CFTypeRef, CFIndex) -> Unmanaged<CFArray>?

    let mainConnection: MainConnection
    let queryWindows: QueryWindows
    let copyWindows: CopyWindows
    let advance: Advance
    let cornerRadii: CornerRadii

    static let shared: WindowQuery? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else {
            return nil
        }
        func function<T>(_ name: String, as _: T.Type) -> T? {
            dlsym(skyLight, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let mainConnection = function("SLSMainConnectionID", as: MainConnection.self),
              let queryWindows = function("SLSWindowQueryWindows", as: QueryWindows.self),
              let copyWindows = function("SLSWindowQueryResultCopyWindows", as: CopyWindows.self),
              let advance = function("SLSWindowIteratorAdvance", as: Advance.self),
              let cornerRadii = function("SLSWindowIteratorGetResolvedCornerRadii", as: CornerRadii.self)
              ?? function("SLSWindowIteratorGetCornerRadii", as: CornerRadii.self)
        else { return nil }
        return WindowQuery(
            mainConnection: mainConnection, queryWindows: queryWindows, copyWindows: copyWindows, advance: advance,
            cornerRadii: cornerRadii
        )
    }()
}

/// A connected display, in global top-left-origin coordinates like Accessibility uses (DESIGN.md §6.10).
public struct Screen: Equatable, Sendable {
    public let id: DisplayID
    public let name: String
    /// The whole display.
    public let frame: CGRect
    /// Below the menu bar and beside the Dock: where windows go.
    public let visibleFrame: CGRect
    /// The display with the menu bar.
    public let isMain: Bool
}

@MainActor
public enum ScreenGeometry {
    /// Every display, left to right then top to bottom (DESIGN.md §3.11).
    public static func screens() -> [Screen] {
        guard let primary = NSScreen.screens.first else { return [] }
        let height = primary.frame.maxY
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
        }
        return NSScreen.screens.map { screen in
            Screen(
                id: id(of: screen), name: screen.localizedName, frame: flipped(screen.frame),
                visibleFrame: flipped(screen.visibleFrame), isMain: screen == primary
            )
        }
        .sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    }

    /// The display's UUID, which it keeps from one connection to the next.
    private static func id(of screen: NSScreen) -> DisplayID {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let display = CGDirectDisplayID(number?.uint32Value ?? 0)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, uuid) as String? else { return DisplayID("display-\(display)") }
        return DisplayID(string)
    }

    /// `rect` in those top-left-origin coordinates, turned into AppKit's bottom-left-origin ones.
    public static func appKitFrame(_ rect: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}
