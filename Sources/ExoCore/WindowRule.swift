// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// A `[[rules]]` entry from config.toml (DESIGN.md §3.8): what it matches, and what it sets.
public struct WindowRule: Equatable, Sendable {
    public var bundleID: String?
    public var appName: String?
    /// A regular expression searched for in the window title.
    public var titlePattern: String?
    public var role: String?
    public var subrole: String?

    /// `true`: leave the window alone. `false`: tile it even if exowm would float it.
    public var float: Bool?
    /// Width of the window's new column, as a proportion of the working width.
    public var width: Double?
    /// The workspace the window starts on (zero-based).
    public var workspace: Int?

    public init(
        bundleID: String? = nil,
        appName: String? = nil,
        titlePattern: String? = nil,
        role: String? = nil,
        subrole: String? = nil,
        float: Bool? = nil,
        width: Double? = nil,
        workspace: Int? = nil
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.titlePattern = titlePattern
        self.role = role
        self.subrole = subrole
        self.float = float
        self.width = width
        self.workspace = workspace
    }

    public var hasCriteria: Bool {
        bundleID != nil || appName != nil || titlePattern != nil || role != nil || subrole != nil
    }

    public func matches(_ window: WindowSnapshot) -> Bool {
        guard hasCriteria else { return false }
        if let bundleID, window.bundleID != bundleID { return false }
        if let appName, window.appName != appName { return false }
        if let role, window.role != role { return false }
        if let subrole, window.subrole != subrole { return false }
        if let titlePattern {
            guard let regex = try? Regex(titlePattern), window.title.contains(regex) else { return false }
        }
        return true
    }
}

/// What the matching rules set for one window; later rules override earlier ones.
public struct RuleEffects: Equatable, Sendable {
    public var float: Bool?
    public var width: Double?
    public var workspace: Int?

    public init(float: Bool? = nil, width: Double? = nil, workspace: Int? = nil) {
        self.float = float
        self.width = width
        self.workspace = workspace
    }
}

extension [WindowRule] {
    public func effects(for window: WindowSnapshot) -> RuleEffects {
        var effects = RuleEffects()
        for rule in self where rule.matches(window) {
            effects.float = rule.float ?? effects.float
            effects.width = rule.width ?? effects.width
            effects.workspace = rule.workspace ?? effects.workspace
        }
        return effects
    }
}
