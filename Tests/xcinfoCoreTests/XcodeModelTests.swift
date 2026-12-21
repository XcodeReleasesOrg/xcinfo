import Foundation
import Testing
@testable import xcinfoCore
import XcodeReleases

struct XcodeModelTests {
    @Test(arguments: [
        (Release.beta(5), "12.5", "Xcode_12.5_beta_5.app"),
        (.gm, "12.4.1", "Xcode_12.4.1_gm.app"),
        (.release, "12.4", "Xcode_12.4.app"),
        (.rc(1), "12.4", "Xcode_12.4_rc_1.app"),
        (.dp(6), "12.3", "Xcode_12.3_dp_6.app"),
        (.gmSeed(3), "12", "Xcode_12_gmseed_3.app")
    ])
    func `filename is derived from the version`(release: Release, number: String, expected: String) throws {
        let applications = try TemporaryDirectory()
        let xcode = Xcode.fixture(number, build: "12345", release: release)

        #expect(xcode.filename(in: applications.url) == expected)
    }

    @Test
    func `filename gets a counter when the name is taken`() throws {
        let applications = try TemporaryDirectory()
        let xcode = Xcode.fixture("12.4", build: "12D4e")

        _ = try applications.directory("Xcode_12.4.app")
        #expect(xcode.filename(in: applications.url) == "Xcode_12.4-2.app")

        _ = try applications.directory("Xcode_12.4-2.app")
        #expect(xcode.filename(in: applications.url) == "Xcode_12.4-3.app")
    }

    @Test(arguments: [
        (Release.release, "15.0", "15.0"),
        (.gm, "15.0", "15.0 GM"),
        (.gmSeed(2), "15.0", "15.0 GM Seed 2"),
        (.beta(3), "15.0", "15.0 Beta 3"),
        (.dp(4), "15.0", "15.0 DP 4"),
        (.rc(1), "15.0", "15.0 RC 1")
    ])
    func `display names describe the release`(release: Release, number: String, displayVersion: String) {
        let xcode = Xcode.fixture(number, build: "15A1", release: release)

        #expect(xcode.displayVersion == displayVersion)
        #expect(xcode.displayName == "\(displayVersion) (15A1)")
        #expect(xcode.description == xcode.displayName)
        #expect(xcode.debugDescription == xcode.displayName)
    }

    @Test
    func `display name without a build number has empty parentheses`() {
        var xcode = Xcode.fixture("15.0", build: "15A240d")
        xcode.version = Version(number: "15.0")

        #expect(xcode.displayName == "15.0 ()")
    }

    @Test
    func `release date is built from the year, month and day`() {
        var xcode = Xcode.fixture("15.0", build: "15A240d")
        xcode.releaseDate = ReleaseDate(year: 2_023, month: 9, day: 18)
        let components = Calendar.current.dateComponents([.year, .month, .day], from: xcode.releasedAt)

        #expect(components.year == 2_023)
        #expect(components.month == 9)
        #expect(components.day == 18)
    }

    @Test
    func `release kind flags reflect the release`() {
        #expect(Release.gm.isGM)
        #expect(!Release.gmSeed(1).isGM)
        #expect(Release.beta(1).isBeta)
        #expect(Release.release.isRelease)
        #expect(!Release.gm.isRelease)
        #expect(!Release.release.isBeta)
        #expect(Release.release.isFinal && Release.gm.isFinal)
        #expect(![Release.gmSeed(1), .rc(1), .beta(1), .dp(1), .unknown("alpha", 1)].contains { $0.isFinal })
        #expect(Xcode.fixture("1.0", build: "1", release: .beta(2)).isBeta)
        #expect(!Xcode.fixture("1.0", build: "1", release: .gm).isBeta)
    }

    @Test(arguments: [
        (Release.gm, VersionParts.VersionType?.some(.gm(""))),
        (.gmSeed(2), .gm("Seed 2")),
        (.rc(3), .rc("3")),
        (.beta(4), .beta("4")),
        (.dp(5), .dp("5")),
        (.release, nil),
    ])
    func `releases map to version types`(release: Release, expected: VersionParts.VersionType?) {
        #expect(release.versionType == expected)
    }

    @Test
    func `sdk and compiler versions are keyed by name`() {
        let sdks: [SDK] = [.macOS(Version(build: "23A334")), .iOS(Version(build: "21A325"))]
        let compilers: [Compiler] = [
            .clang(Version(number: "15.0.0", build: "1500.0.40.1")),
            .swift(Version(number: "5.9", build: "5.9.0.128.108"))
        ]

        #expect(Set(sdks.keyed().keys) == ["macOS", "iOS"])
        #expect(sdks.keyed()["macOS"]?.first?.build == "23A334")
        #expect(Set(compilers.keyed().keys) == ["clang", "swift"])
        #expect(compilers.keyed()["swift"]?.first?.number == "5.9")
    }

    @Test(arguments: [
        ("13.0", OperatingSystemVersion?.some(OperatingSystemVersion(majorVersion: 13, minorVersion: 0, patchVersion: 0))),
        ("13.5", OperatingSystemVersion(majorVersion: 13, minorVersion: 5, patchVersion: 0)),
        ("14.2.1", OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 1)),
        ("13", nil),
        ("macOS", nil),
        ("", nil),
    ])
    func `operating system versions are parsed from requirement strings`(string: String, expected: OperatingSystemVersion?) {
        let version = OperatingSystemVersion(string: string)

        #expect(version?.versionString == expected?.versionString)
    }

    @Test
    func `xcode versions are parsed from arguments`() throws {
        #expect(try XcodeVersion("latest").description == "latest")
        #expect(try XcodeVersion("15.0.1").description == "15.0.1")
        guard case .latest = try XcodeVersion("latest") else {
            Issue.record("Expected latest")
            return
        }
        guard case let .version(string) = try XcodeVersion("15 beta 2") else {
            Issue.record("Expected a version")
            return
        }
        #expect(string == "15 beta 2")
    }

    @Test
    func `xcodes round trip through json`() throws {
        let xcode = Xcode.fixture(
            "15.0",
            build: "15A240d",
            release: .rc(2),
            notes: "https://notes.example.invalid",
            sdks: [.macOS(Version(build: "23A334"))],
            compilers: [.swift(Version(number: "5.9", build: "5.9.0.128.108"))]
        )

        let decoded = try JSONDecoder().decode(Xcode.self, from: JSONEncoder().encode(xcode))

        #expect(decoded.version.build == "15A240d")
        #expect(decoded.release.versionType == .rc("2"))
        #expect(decoded.download?.url == xcode.download?.url)
        #expect(decoded.releaseNotes?.url == xcode.releaseNotes?.url)
        #expect(decoded.sdks?.keyed()["macOS"]?.first?.build == "23A334")
    }
}
