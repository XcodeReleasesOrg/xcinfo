import Foundation
import Testing
import XCIFoundation
@testable import xcinfo
@testable import xcinfoCore
@testable import XCInfoTUI
import XcodeReleases

struct PresentationTests {
    private let xcode = Xcode.fixture(
        "15.0",
        build: "15A240d",
        date: .day(2_023, 9, 18),
        requires: "13.5",
        download: "https://download.example.invalid/Xcode_15.xip",
        notes: "https://notes.example.invalid/15",
        sdks: [.macOS(Version(build: "23A334")), .iOS(Version(build: "21A325"))],
        compilers: [.swift(Version(number: "5.9", build: "5.9.0.128.108"))]
    )

    @Test
    func `info shows the version details`() {
        let lines = xcode.infoLines.map(\.strippingANSI)

        #expect(Array(lines.prefix(3)) == ["", "Version info", "15.0 (15A240d)"])
        #expect(lines[3].hasPrefix("Release date: September 18, 2023 ("))
        #expect(Array(lines.dropFirst(4)) == [
            "Requires macOS 13.5",
            "",
            "SDKs",
            "iOS SDK:   21A325",
            "macOS SDK: 23A334",
            "",
            "Compilers",
            "swift 5.9: 5.9.0.128.108",
            "",
            "Links",
            "Download .xip: https://download.example.invalid/Xcode_15.xip",
            "",
            "Release Notes: https://notes.example.invalid/15"
        ])
    }

    @Test
    func `info lists the xip and the aea with their sizes`() {
        let xcode = Xcode.fixture(
            "27.3",
            build: "27C47",
            download: "https://download.example.invalid/Xcode_27.3.xip",
            sha1: "fcff971a9c3737d807eca5d1ee96dca1606b2544",
            size: 2_072_504_600,
            aea: "https://download.example.invalid/Xcode_27.3.aea",
            aeaSHA1: "2fff63793d86d398152afac551f1e73a0af7935c",
            aeaSize: 2_171_974_954
        )
        let lines = xcode.infoLines.map(\.strippingANSI)

        #expect(Array(lines.suffix(6)) == [
            "Links",
            "Download .xip: https://download.example.invalid/Xcode_27.3.xip (2.07 GB)",
            "SHA-1 .xip:    fcff971a9c3737d807eca5d1ee96dca1606b2544",
            "",
            "Download .aea: https://download.example.invalid/Xcode_27.3.aea (2.17 GB)",
            "SHA-1 .aea:    2fff63793d86d398152afac551f1e73a0af7935c"
        ])
    }

    @Test
    func `the terminal ui details list the xip and the aea with their sizes`() {
        let xcode = Xcode.fixture(
            "27.3",
            build: "27C47",
            download: "https://download.example.invalid/Xcode_27.3.xip",
            sha1: "fcff971a9c3737d807eca5d1ee96dca1606b2544",
            size: 2_072_504_600,
            aea: "https://download.example.invalid/Xcode_27.3.aea"
        )
        let lines = TUIRenderer(usesColors: false).detailLines(TUIEntry(kind: .available, xcode: xcode))

        #expect(Array(lines.suffix(4)) == [
            "  Download .xip: https://download.example.invalid/Xcode_27.3.xip (2.07 GB)",
            "  SHA-1 .xip: fcff971a9c3737d807eca5d1ee96dca1606b2544",
            "",
            "  Download .aea: https://download.example.invalid/Xcode_27.3.aea"
        ])
    }

    @Test
    func `info without sdks, compilers and links ends with the requirement`() {
        let bare = Xcode.fixture("15.0", build: "15A240d", date: .day(2_023, 9, 18), requires: "13.5", download: nil)

        #expect(bare.infoLines.last?.strippingANSI == "Requires macOS 13.5")
    }

    @Test
    func `list shows the listed, installed and not installable versions`() {
        let list = XcodeList(
            listed: [.fixture("16.0", build: "16A1"), .fixture("15.0", build: "15A1")],
            installed: [.fixture("15.0", build: "15A1")],
            notInstallable: [.fixture("17.0", build: "17A1", release: .beta(1)), .fixture("13.0", build: "13A1")]
        )

        #expect(list.lines(terminalColumns: nil).map(\.strippingANSI) == [
            "16.0 (16A1)",
            "15.0 (15A1)",
            "",
            "Already installed:",
            "15.0 (15A1)",
            "",
            "Not installable:",
            "17.0 Beta 1 (17A1)",
            "13.0 (13A1)"
        ])
    }

    @Test
    func `long lists use columns on a wide terminal`() {
        let xcodes = (1 ... 12).map { Xcode.fixture("\($0).0", build: "\($0)A1") }
        let list = XcodeList(listed: xcodes, installed: [], notInstallable: [])

        let lines = list.lines(terminalColumns: 46).map(\.strippingANSI)

        #expect(lines.count == 6)
        #expect(lines[0].hasPrefix("1.0 (1A1)"))
        #expect(lines[0].contains("7.0 (7A1)"))
        #expect(list.lines(terminalColumns: nil).count == 12)
    }

    @Test
    func `an empty list says so`() {
        let list = XcodeList(listed: [], installed: [], notInstallable: [])

        #expect(list.lines(terminalColumns: 80).map(\.strippingANSI) == ["No matching Xcode versions found."])
    }

    @Test
    func `installed applications are padded to the longest name`() {
        let applications = [
            XcodeApplication(
                url: URL(fileURLWithPath: "/Applications/Xcode-beta.app"),
                xcode: .fixture("17.0", build: "17A1", release: .beta(1))
            ),
            XcodeApplication(url: URL(fileURLWithPath: "/Applications/Xcode.app"), xcode: .fixture("16.0", build: "16A1"))
        ]

        #expect(applications.lines.map(\.strippingANSI) == [
            "17.0 Beta 1 (17A1) – /Applications/Xcode-beta.app",
            "16.0 (16A1)        – /Applications/Xcode.app"
        ])
        #expect([XcodeApplication]().lines.isEmpty)
    }

    @Test
    func `errors map to exit codes`() {
        let expectations: [(any Error, Int32)] = [
            (CoreError.versionNotFound(.latest), 3),
            (CoreError.invalidDownloadURL, 3),
            (CoreError.authenticationFailed, 4),
            (CoreError.downloadFailed("x"), 5),
            (CoreError.unsupportedFile("dmg"), 6),
            (CoreError.extractionFailed(CocoaError(.fileNoSuchFile)), 6),
            (CoreError.incorrectSuperUserPassword, 7),
            (Interrupted(signal: SIGINT), 130),
            (Interrupted(signal: SIGTERM), 143),
            (CoreError.installationFailed, 7),
            (CoreError.uninstallationFailed("x"), 8),
            (XCAPIError.invalidResponse, 9),
            (URLError(.notConnectedToInternet), 9),
            (CocoaError(.fileReadNoSuchFile), 9),
            (CancellationError(), 1)
        ]

        for (error, code) in expectations {
            #expect(error.exitCode == code, "\(error)")
        }
    }

    @Test
    func `errors have specific messages`() {
        #expect(CoreError.incorrectSuperUserPassword.message == "The administrator password was rejected three times.")
        #expect(XCAPIError.invalidResponse.message == "Invalid response")
        #expect(Interrupted(signal: SIGINT).message == "Stopped with Ctrl-C.")
        #expect(Interrupted(signal: SIGTERM).message == "Stopped by signal 15.")
        #expect(CocoaError(.fileReadNoSuchFile)
            .message == "No cached list of Xcode versions. Run the command again without --no-update-list.")
    }

    @Test
    func `errors are reported as json in json mode`() throws {
        let captured = CapturedOutput()

        captured.renderer(.init(isJSON: true)).report(CoreError.authenticationFailed)

        let payload = try JSONSerialization.jsonObject(with: Data(captured.error.utf8)) as? [String: Any]
        #expect(payload?["error"] as? String == "Authentication with Apple failed.")
        #expect(payload?["code"] as? Int == 4)
        #expect(captured.output.isEmpty)
    }

    @Test
    func `results are printed as json`() throws {
        let captured = CapturedOutput()
        let application = XcodeApplication(url: URL(fileURLWithPath: "/Applications/Xcode.app"), xcode: .fixture("16.0", build: "16A1"))

        try captured.renderer(.init(isJSON: true)).printJSON(ApplicationPayload(application))

        let payload = try JSONSerialization.jsonObject(with: Data(captured.output.utf8)) as? [String: Any]
        #expect(payload?["path"] as? String == "/Applications/Xcode.app")
        #expect(payload?["version"] as? String == "16.0")
        #expect(payload?["build"] as? String == "16A1")
    }
}
