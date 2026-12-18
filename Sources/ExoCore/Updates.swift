// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation

/// A release's version, `1.8.2` or the tag `v1.8.2`: numbers compared one by one, missing ones zero.
public struct Version: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let numbers: [Int]

    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.hasPrefix("v") ? text.dropFirst() : Substring(text)
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (1 ... 4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let number = Int(part), number >= 0 else { return nil }
            numbers.append(number)
        }
        self.numbers = numbers
    }

    public var description: String {
        numbers.map(String.init).joined(separator: ".")
    }

    public static func < (lhs: Version, rhs: Version) -> Bool {
        for index in 0 ..< max(lhs.numbers.count, rhs.numbers.count) {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    public static func == (lhs: Version, rhs: Version) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(Array(numbers.reversed().drop { $0 == 0 }))
    }
}

/// A published release of exowm (DESIGN.md §6.12): its version, notes, page, and the zip to install.
public struct Release: Equatable, Sendable {
    public var version: Version
    public var notes: String
    public var page: URL
    /// `exowm-<version>.zip`, the notarized app.
    public var download: URL

    public init(version: Version, notes: String, page: URL, download: URL) {
        self.version = version
        self.notes = notes
        self.page = page
        self.download = download
    }

    /// The release in a GitHub "latest release" answer, if it's a published one with the app's zip.
    public static func fromGitHub(_ data: Data) throws -> Release? {
        struct Answer: Decodable {
            struct Asset: Decodable {
                var name: String
                var browser_download_url: URL
            }

            var tag_name: String
            var body: String?
            var html_url: URL
            var draft: Bool?
            var prerelease: Bool?
            var assets: [Asset]
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        guard answer.draft != true, answer.prerelease != true, let version = Version(answer.tag_name),
              let zip = answer.assets.first(where: { $0.name == "exowm-\(version).zip" }) else { return nil }
        return Release(version: version, notes: answer.body ?? "", page: answer.html_url, download: zip.browser_download_url)
    }
}

/// When to look for a new release, and which to offer (DESIGN.md §6.12).
public enum UpdatePolicy {
    /// Once a day.
    public static let interval: TimeInterval = 24 * 60 * 60

    /// Whether a daily check is due: never checked, a day since the last, or a clock that went back.
    public static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed >= interval || elapsed < 0
    }

    /// Whether to offer `release` to someone running `current`: only a newer one, and on a daily
    /// check not the version they skipped. Asking (Check for Updates) offers it anyway.
    public static func offers(_ release: Release, current: Version?, skipped: Version?, asked: Bool) -> Bool {
        guard let current, current < release.version else { return false }
        return asked || release.version != skipped
    }
}
