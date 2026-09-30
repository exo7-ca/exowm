// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// A display, by its UUID: the same monitor keeps it when it comes back, so it can show again what
/// it showed before (DESIGN.md §3.11).
public struct DisplayID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

extension DisplayID: Codable {
    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Keys JSON objects by the UUID, so state.json reads `{"UUID": 2}`.
extension DisplayID: CodingKeyRepresentable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue _: Int) { nil }
    }

    public var codingKey: any CodingKey {
        Key(stringValue: rawValue)
    }

    public init?(codingKey: some CodingKey) {
        self.init(codingKey.stringValue)
    }
}
