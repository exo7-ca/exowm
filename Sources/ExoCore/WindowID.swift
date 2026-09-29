// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// A window: the window server's number for it, plus the app that owns it.
public struct WindowID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let pid: Int32
    /// The window server's number (a `CGWindowID`), unique across the system while the window exists.
    public let number: UInt32

    public init(pid: Int32, number: UInt32) {
        self.pid = pid
        self.number = number
    }

    public var description: String { "#\(number)" }
}
