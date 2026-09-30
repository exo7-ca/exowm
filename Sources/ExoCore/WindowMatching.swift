// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// What exowm remembers of a window beyond its ID, which changes when its app restarts: enough to
/// recognise it afterwards (DESIGN.md §3.6).
public struct SavedWindow: Equatable, Codable, Sendable {
    public var bundleID: String?
    public var title: String

    public init(bundleID: String?, title: String) {
        self.bundleID = bundleID
        self.title = title
    }
}

public enum WindowMatching {
    /// Pairs windows of apps that restarted (`saved`, under their old IDs) with the windows those apps
    /// show now (`current`), both left to right: first those with the same app and title, then the
    /// rest of each app's windows in order. Returns new IDs by old ones.
    public static func match(
        saved: [(window: WindowID, info: SavedWindow)],
        current: [(window: WindowID, info: SavedWindow)]
    ) -> [WindowID: WindowID] {
        var names: [WindowID: WindowID] = [:]
        var taken = Set<WindowID>()
        func pair(where matches: (SavedWindow, SavedWindow) -> Bool) {
            for old in saved where names[old.window] == nil && old.info.bundleID != nil {
                if let new = current.first(where: { !taken.contains($0.window) && matches(old.info, $0.info) }) {
                    names[old.window] = new.window
                    taken.insert(new.window)
                }
            }
        }
        pair { $0.bundleID == $1.bundleID && $0.title == $1.title }
        pair { $0.bundleID == $1.bundleID }
        return names
    }
}
