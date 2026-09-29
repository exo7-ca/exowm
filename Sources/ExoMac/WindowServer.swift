// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import CoreGraphics

/// What the window server itself says, as opposed to what apps report through Accessibility.
public enum WindowServer {
    /// The stacking level of every window, in one call. No permission needed (DESIGN.md §6.4).
    public static func levels() -> [UInt32: Int] {
        let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        var levels: [UInt32: Int] = [:]
        for window in info {
            if let number = window[kCGWindowNumber as String] as? Int, let level = window[kCGWindowLayer as String] as? Int {
                levels[UInt32(number)] = level
            }
        }
        return levels
    }

    public static func level(of window: UInt32) -> Int? {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]]
        return info?.first?[kCGWindowLayer as String] as? Int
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

@MainActor
public enum ScreenGeometry {
    /// The main display's visible frame (below the menu bar, beside the Dock), in global
    /// top-left-origin coordinates like Accessibility uses (DESIGN.md §6.9).
    public static func workingArea() -> CGRect? {
        guard let screen = NSScreen.screens.first else { return nil }
        let visible = screen.visibleFrame
        return CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
    }

    /// `rect` in those top-left-origin coordinates, turned into AppKit's bottom-left-origin ones.
    public static func appKitFrame(_ rect: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}
