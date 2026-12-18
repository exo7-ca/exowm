// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation
import Testing

private func version(_ text: String) -> Version {
    Version(text)!
}

private func release(_ tag: String) -> Release {
    Release(
        version: version(tag), notes: "", page: URL(string: "https://example.com/r")!, download: URL(string: "https://example.com/z")!
    )
}

private func answer(tag: String, assets: [String], draft: Bool = false, prerelease: Bool = false) -> Data {
    let list = assets.map { #"{"name": "\#($0)", "browser_download_url": "https://github.com/exo7-ca/exowm/releases/download/\#(tag)/\#($0)"}"# }
    return Data(#"""
    {"tag_name": "\#(tag)", "name": "exowm", "body": "Notes **here**", "draft": \#(draft), "prerelease": \#(prerelease),
     "html_url": "https://github.com/exo7-ca/exowm/releases/tag/\#(tag)", "assets": [\#(list.joined(separator: ","))]}
    """#.utf8)
}

@Suite("Updates")
struct UpdateTests {
    @Test func versionsCompareNumberByNumber() {
        #expect(version("1.8.2") < version("1.8.10"))
        #expect(version("v1.9") > version("1.8.2"))
        #expect(version("1.8") == version("1.8.0"))
        #expect(Set([version("1.8"), version("1.8.0")]).count == 1)
        #expect(version("v2.0.0").description == "2.0.0")
        for bad in ["", "dev", "1..2", "1.2.x", "v", "1.2.3.4.5", "-1.0"] {
            #expect(Version(bad) == nil, "\(bad)")
        }
    }

    @Test func theLatestReleaseIsReadFromGitHub() throws {
        let found = try Release.fromGitHub(answer(tag: "v1.9.0", assets: ["notes.txt", "exowm-1.9.0.zip"]))
        #expect(found?.version == version("1.9.0"))
        #expect(found?.notes == "Notes **here**")
        #expect(found?.download.lastPathComponent == "exowm-1.9.0.zip")
        #expect(found?.page.absoluteString == "https://github.com/exo7-ca/exowm/releases/tag/v1.9.0")
    }

    @Test func aReleaseWithoutTheAppOrNotPublishedIsntOne() throws {
        #expect(try Release.fromGitHub(answer(tag: "v1.9.0", assets: ["exowm-1.8.0.zip"])) == nil)
        #expect(try Release.fromGitHub(answer(tag: "v1.9.0", assets: ["exowm-1.9.0.zip"], draft: true)) == nil)
        #expect(try Release.fromGitHub(answer(tag: "v1.9.0", assets: ["exowm-1.9.0.zip"], prerelease: true)) == nil)
        #expect(try Release.fromGitHub(answer(tag: "nightly", assets: ["exowm-nightly.zip"])) == nil)
        #expect(throws: (any Error).self) { try Release.fromGitHub(Data("{}".utf8)) }
    }

    @Test func onlyANewerVersionIsOffered() {
        let current = version("1.8.2")
        #expect(UpdatePolicy.offers(release("1.8.3"), current: current, skipped: nil, asked: false))
        #expect(!UpdatePolicy.offers(release("1.8.2"), current: current, skipped: nil, asked: true))
        #expect(!UpdatePolicy.offers(release("1.8.1"), current: current, skipped: nil, asked: true))
        #expect(!UpdatePolicy.offers(release("1.8.3"), current: nil, skipped: nil, asked: true))
    }

    @Test func aSkippedVersionIsOfferedOnlyWhenAsked() {
        let current = version("1.8.2")
        #expect(!UpdatePolicy.offers(release("1.8.3"), current: current, skipped: version("1.8.3"), asked: false))
        #expect(UpdatePolicy.offers(release("1.8.3"), current: current, skipped: version("1.8.3"), asked: true))
        // Skipping one version doesn't skip the next.
        #expect(UpdatePolicy.offers(release("1.8.4"), current: current, skipped: version("1.8.3"), asked: false))
    }

    @Test func aCheckIsDueOnceADay() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        #expect(UpdatePolicy.isDue(lastCheck: nil, now: now))
        #expect(!UpdatePolicy.isDue(lastCheck: now.addingTimeInterval(-23 * 3600), now: now))
        #expect(UpdatePolicy.isDue(lastCheck: now.addingTimeInterval(-24 * 3600), now: now))
        // A clock set back doesn't put the next check off.
        #expect(UpdatePolicy.isDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }
}
