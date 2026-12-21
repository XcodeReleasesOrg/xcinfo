import Foundation
import Testing
@testable import xcinfoCore
import XcodeReleases

struct VersionOrderingTests {
    private func xcode(_ build: String, _ number: String, _ release: Release = .gm) -> Xcode {
        .fixture(number, build: build, release: release)
    }

    @Test
    func `newer betas sort above older betas and older releases`() {
        let first = xcode("8A218a", "8.0")
        let second = xcode("11M392q", "11.0", .beta(6))
        let third = xcode("11M374r", "11.0", .beta(4))

        let sorted = [second, third, first].sortedNewestFirst()
        #expect(sorted.map(\.version.build) == [second, third, first].map(\.version.build))
    }

    @Test
    func `two releases sort by version number`() {
        let first = xcode("10A255", "10.0")
        let second = xcode("10B61", "10.1")

        let sorted = [first, second].sortedNewestFirst()
        #expect(sorted.map(\.version.build) == [second, first].map(\.version.build))
    }

    @Test(arguments: [
        ("9.0", "10.0"),
        ("10.0", "10.1"),
        ("10.1", "10.1.1"),
        ("14.3.1", "15.0"),
    ])
    func `version numbers compare numerically`(lower: String, higher: String) {
        #expect(xcode("1", lower, .release).isOlder(than: xcode("2", higher, .release)))
        #expect(!xcode("2", higher, .release).isOlder(than: xcode("1", lower, .release)))
    }

    @Test
    func `gm versions with the same number compare by build`() {
        let older = xcode("10A254a", "10.0", .gm)
        let newer = xcode("10A255", "10.0", .gm)

        #expect(older.isOlder(than: newer))
        #expect(!newer.isOlder(than: older))
    }

    @Test(arguments: [
        (Release.beta(1), Release.beta(2)),
        (.rc(1), .rc(2)),
        (.dp(3), .dp(4)),
        (.gmSeed(1), .gmSeed(2)),
    ])
    func `prereleases with the same number compare by their counter`(lower: Release, higher: Release) {
        #expect(xcode("1", "15.0", lower).isOlder(than: xcode("2", "15.0", higher)))
        #expect(!xcode("2", "15.0", higher).isOlder(than: xcode("1", "15.0", lower)))
    }

    @Test(arguments: [
        (Release.dp(9), Release.beta(1)),
        (.beta(9), .rc(1)),
        (.rc(9), .gmSeed(1)),
        (.gmSeed(9), .gm),
        (.beta(1), .release),
    ])
    func `prereleases sort below later release kinds with the same number`(lower: Release, higher: Release) {
        #expect(xcode("15A5160n", "15.0", lower).isOlder(than: xcode("15A240d", "15.0", higher)))
        #expect(!xcode("15A240d", "15.0", higher).isOlder(than: xcode("15A5160n", "15.0", lower)))
    }

    @Test
    func `unknown release kinds sort below developer previews with the same number`() throws {
        let json = #"{"name":"Xcode","version":{"number":"15.0","build":"15A1"},"releaseKind":{"name":"alpha","number":2},"#
            + #""releaseDate":{"year":2023,"month":6,"day":5},"supportedOSRange":{"minimum":{"number":"13.0"}}}"#
        let alpha = try JSONDecoder().decode(Xcode.self, from: Data(json.utf8))

        #expect(alpha.release == .unknown("alpha", 2))
        #expect(alpha.displayVersion == "15.0 alpha 2")
        #expect(alpha.isOlder(than: xcode("15A2", "15.0", .dp(1))))
        #expect(!alpha.isFinalRelease)
    }

    @Test
    func `releases with the same number compare by build`() {
        #expect(xcode("15A240d", "15.0", .release).isOlder(than: xcode("15A240e", "15.0", .release)))
        #expect(xcode("15A240d", "15.0", .gm).isOlder(than: xcode("15A240e", "15.0", .release)))
    }

    @Test
    func `xcodes compare by version`() {
        let older = Xcode.fixture("14.3", build: "14E222b")
        let newer = Xcode.fixture("15.0", build: "15A240d")

        #expect(older.isOlder(than: newer))
        #expect([older, newer].sortedNewestFirst().map(\.version.build) == ["15A240d", "14E222b"])
        #expect([older, newer].newest() == newer)
    }

    @Test
    func `xcode applications compare by their xcode`() {
        let older = XcodeApplication(url: URL(fileURLWithPath: "/tmp/a.app"), xcode: .fixture("14.3", build: "14E222b"))
        let newer = XcodeApplication(url: URL(fileURLWithPath: "/tmp/b.app"), xcode: .fixture("15.0", build: "15A240d"))

        #expect([older, newer].sortedNewestFirst() == [newer, older])
    }

    @Test
    func `versions with the same number and release are the same release`() {
        let first = xcode("15A240d", "15.0", .release)
        let second = xcode("15A240d", "15.0", .release)

        #expect(first.isSameRelease(as: second))
        #expect(first == second)
        #expect(first.hashValue == second.hashValue)
    }

    @Test
    func `different releases with the same number are not equal`() {
        let beta4 = xcode("11M374r", "11.0", .beta(4))
        let beta6 = xcode("11M392q", "11.0", .beta(6))

        #expect(!beta4.isSameRelease(as: beta6))
        #expect(beta4 != beta6)
        #expect(Set([beta4, beta6]).count == 2)
    }
}

struct XcodeMatchingTests {
    @Test(arguments: [
        ("14.3", "14", true),
        ("14.3", "15", false),
        ("14.3", "14.3", true),
        ("14.3", "14.2", false),
        ("14.3.1", "14.3", true),
        ("14.3.1", "14.3.1", true),
        ("14.3.1", "14.3.2", false)
    ])
    func `xcodes match version parts by number`(number: String, query: String, matches: Bool) throws {
        let parts = try #require(VersionParts(rawValue: query))

        #expect(Xcode.fixture(number, build: "1").matching(parts) == matches)
    }

    @Test
    func `release types are compared when both have a patch number`() throws {
        let rc = Xcode.fixture("14.3.1", build: "1", release: .rc(1))

        #expect(try rc.matching(#require(VersionParts(rawValue: "14.3.1 RC 1"))))
        #expect(try !rc.matching(#require(VersionParts(rawValue: "14.3.1 beta 1"))))
    }

    @Test
    func `release types are compared without a patch number`() throws {
        let rc = Xcode.fixture("14.3", build: "1", release: .rc(2))
        let betaQuery = try #require(VersionParts(rawValue: "14.3 beta 1"))

        #expect(!rc.matching(betaQuery))
        #expect(try rc.matching(#require(VersionParts(rawValue: "14.3 RC 2"))))
        #expect(try rc.matching(#require(VersionParts(rawValue: "14.3 rc"))))
        #expect(try !Xcode.fixture("14.3", build: "1").matching(#require(VersionParts(rawValue: "14.3 rc"))))
    }

    @Test
    func `xcodes without a number never match`() throws {
        var xcode = Xcode.fixture("15.0", build: "15A240d")
        xcode.version = Version(build: "15A240d")

        #expect(try !xcode.matching(#require(VersionParts(rawValue: "15"))))
    }

    @Test(arguments: [
        ("15.0", 2, "15.0 beta 2", true),
        ("15.0", 3, "15.0 beta 3", false),
        ("15", 2, "15 beta 2", true),
        ("14.0", 2, "14.0 beta 2", false)
    ])
    func `beta queries match the number prefix and the beta counter`(fullVersion: String, betaVersion: Int, query: String, matches: Bool) {
        let xcode = Xcode.fixture("15.0", build: "15A5195k", release: .beta(2))

        #expect(xcode.matching(fullVersion: fullVersion, betaVersion: betaVersion, version: query) == matches)
    }

    @Test
    func `queries match the build number case insensitively`() {
        let xcode = Xcode.fixture("15.0", build: "15A240d")

        #expect(xcode.matching(fullVersion: nil, betaVersion: nil, version: "15a240d"))
        #expect(xcode.matching(fullVersion: nil, betaVersion: 1, version: "15a240d"))
        #expect(!xcode.matching(fullVersion: nil, betaVersion: nil, version: "15a241"))
    }

    @Test(arguments: [
        ("15", true),
        ("15.0", true),
        ("14", false),
        ("1", true),
    ])
    func `release queries match the number prefix`(query: String, matches: Bool) {
        let xcode = Xcode.fixture("15.0", build: "15A240d")

        #expect(xcode.matching(fullVersion: nil, betaVersion: nil, version: query) == matches)
    }
}
