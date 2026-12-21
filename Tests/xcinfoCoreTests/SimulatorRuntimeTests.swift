import Foundation
import Testing
import XCIFoundation
@testable import xcinfo
@testable import xcinfoCore
import XcodeReleases

struct SimulatorPlatformTests {
    @Test(arguments: [
        ("ios", [SimulatorPlatform.iOS]),
        ("watchOS,ios", [.iOS, .watchOS]),
        ("tvos, visionos", [.tvOS, .visionOS]),
        ("all", SimulatorPlatform.allCases),
        ("ALL", SimulatorPlatform.allCases)
    ])
    func `platform lists are parsed from arguments`(argument: String, expected: [SimulatorPlatform]) {
        #expect([SimulatorPlatform](argument: argument) == expected)
    }

    @Test(arguments: ["", "macos", "ios,android", "all,ios"])
    func `unknown platforms are rejected`(argument: String) {
        #expect([SimulatorPlatform](argument: argument) == nil)
    }

    @Test
    func `platform lists turn back into arguments`() {
        #expect([SimulatorPlatform.iOS, .tvOS].argument == "ios,tvos")
        #expect(SimulatorPlatform.allCases.argument == "all")
    }

    @Test(arguments: [
        ("26.0", true),
        ("27.3", true),
        ("16.4", false),
        ("9.0", false),
    ])
    func `runtime downloads need xcode 26 or later`(number: String, supported: Bool) {
        #expect(Xcode.fixture(number, build: "1").supportsRuntimeDownloads == supported)
    }

    @Test(arguments: [
        ("Downloading iOS 26.2 Simulator (23C54): 12.5% (1.1 GB of 8.8 GB)", Double?.some(0.125)),
        ("Downloading: 100 %", 1),
        ("Downloading watchOS 27.3 Simulator (24S308) (arm64): 41,5 % (1,52 GB of 3,66 GB)", 0.415),
        ("Downloading watchOS 27.3 Simulator (24S308) (arm64): 41,5\u{00A0}% (1,52 GB of 3,66 GB)", 0.415),
        ("Downloading watchOS 27.3 Simulator (24S308) (arm64): 62,5\u{202F}%", 0.625),
        ("0.0%\u{08}\u{08}\u{08}\u{08}12.0%", 0.12),
        ("Finding content...", nil),
    ])
    func `progress is read from the percentage in a line`(line: String, expected: Double?) {
        #expect(line.progressPercentage == expected)
    }
}

struct SimulatorRuntimeInstallTests {
    private func core(
        logs: LogRecorder,
        shell: FakeShell,
        caches: TemporaryDirectory,
        applications: TemporaryDirectory,
        xcodes: [Xcode]
    ) -> Core {
        Core.test(
            logs: logs,
            isVerbose: true,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            extract: { _, destination, filename in
                let app = destination.appendingPathComponent(filename ?? "Xcode.app")
                try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
                return app
            },
            shell: shell,
            prompt: FakePrompt(passwords: ["sudo-password"]),
            applicationsDirectory: applications.url,
            revealInFinder: { _ in }
        )
    }

    private func options(
        archive: URL,
        version: String,
        destination: URL,
        runtimes: [SimulatorPlatform],
        architecture: XcodeArchitecture? = nil
    ) -> Core.InstallationOptions {
        Core.InstallationOptions(
            version: .version(version),
            archiveFile: archive,
            downloadOptions: .init(destination: destination, disableSleep: false, verifiesChecksum: false, architecture: architecture),
            extractionOptions: .init(destination: destination),
            skipSymlinkCreation: true,
            skipXcodeSelection: true,
            runtimes: runtimes
        )
    }

    private func isRuntimeDownload(_ call: ShellCall) -> Bool {
        call.command.hasSuffix("/Contents/Developer/usr/bin/xcodebuild") && call.args.first == "-downloadPlatform"
    }

    @Test
    func `install downloads the chosen runtimes with the new xcode's xcodebuild`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let archive = try caches.file("Xcode.xip", contents: .xipMagic)
        let logs = LogRecorder()
        let shell = FakeShell { call in
            guard call.args.first == "-downloadPlatform" else { return (0, "", "") }
            return (0, "Finding content...\nDownloading: 40.0%\rDownloading: 100.0%\nDone.\n", "")
        }
        let core = core(logs: logs, shell: shell, caches: caches, applications: applications, xcodes: [.fixture("27.3", build: "27C47")])

        let app = try await core.install(
            options: options(archive: archive, version: "27.3", destination: applications.url, runtimes: [.iOS, .watchOS]),
            updateVersionList: true
        )

        let downloads = shell.calls.values.filter(isRuntimeDownload)
        #expect(downloads.map(\.command) == Array(
            repeating: app.url.appendingPathComponent("Contents/Developer/usr/bin/xcodebuild").path,
            count: 2
        ))
        #expect(downloads.map(\.args) == [["-downloadPlatform", "iOS"], ["-downloadPlatform", "watchOS"]])
        #expect(downloads.allSatisfy { $0.password == nil })
        #expect(logs.progress.filter { $0.title == "iOS Simulator" }.map(\.fraction) == [0.4, 0.999, 1])
        #expect(logs.progress.last == OutputProgress(title: "watchOS Simulator", fraction: 1, detail: "installed", isFinished: true))
        #expect(logs.messages.contains("Done."))
    }

    @Test
    func `an explicit architecture is passed as the runtime variant`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let archive = try caches.file("Xcode.xip", contents: .xipMagic)
        let shell = FakeShell()
        let core = core(
            logs: LogRecorder(),
            shell: shell,
            caches: caches,
            applications: applications,
            xcodes: [.fixture("27.3", build: "27C47")]
        )

        _ = try await core.install(
            options: options(archive: archive, version: "27.3", destination: applications.url, runtimes: [.iOS], architecture: .universal),
            updateVersionList: true
        )

        #expect(shell.calls.values.filter(isRuntimeDownload).map(\.args) == [[
            "-downloadPlatform",
            "iOS",
            "-architectureVariant",
            "universal"
        ]])
    }

    @Test
    func `a failing runtime leaves xcode installed and says how to try again`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let archive = try caches.file("Xcode.xip", contents: .xipMagic)
        let logs = LogRecorder()
        let shell = FakeShell { call in
            guard call.args == ["-downloadPlatform", "watchOS"] else { return (0, "", "") }
            return (70, "error: Unable to connect to the download server.\n", "")
        }
        let core = core(logs: logs, shell: shell, caches: caches, applications: applications, xcodes: [.fixture("27.3", build: "27C47")])

        let app = try await core.install(
            options: options(archive: archive, version: "27.3", destination: applications.url, runtimes: [.iOS, .watchOS, .tvOS]),
            updateVersionList: true
        )

        #expect(FileManager.default.fileExists(atPath: app.url.path))
        #expect(shell.calls.values.filter(isRuntimeDownload).map { $0.args[1] } == ["iOS", "watchOS", "tvOS"])
        #expect(logs.messages.contains(
            "xcodebuild failed to install the watchOS simulator runtime (exit status 70): error: Unable to connect to the download server."
        ))
        #expect(logs.messages.contains(
            "Xcode 27.3 (27C47) is installed, but the watchOS simulator runtime could not be installed. Try again with: xcinfo runtimes 27.3 watchos"
        ))
    }

    @Test
    func `runtimes are refused for xcode before 26 before anything is extracted`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let archive = try caches.file("Xcode.xip", contents: .xipMagic)
        let shell = FakeShell()
        let core = core(
            logs: LogRecorder(),
            shell: shell,
            caches: caches,
            applications: applications,
            xcodes: [.fixture("16.4", build: "16F6")]
        )

        await #expect {
            try await core.install(
                options: options(archive: archive, version: "16.4", destination: applications.url, runtimes: [.iOS]),
                updateVersionList: true
            )
        } throws: { error in
            guard case CoreError.runtimesNeedNewerXcode("16.4 (16F6)") = error else { return false }
            return error.exitCode == 64 && error.localizedDescription.contains("Xcode 26 or later")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: applications.url.path).isEmpty)
        #expect(shell.calls.values.isEmpty)
    }

    @Test
    func `without runtimes xcodebuild is not asked for any`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let archive = try caches.file("Xcode.xip", contents: .xipMagic)
        let shell = FakeShell()
        let core = core(
            logs: LogRecorder(),
            shell: shell,
            caches: caches,
            applications: applications,
            xcodes: [.fixture("16.4", build: "16F6")]
        )

        _ = try await core.install(
            options: options(archive: archive, version: "16.4", destination: applications.url, runtimes: []),
            updateVersionList: true
        )

        #expect(!shell.calls.values.contains(where: isRuntimeDownload))
    }
}

struct InstalledRuntimeTests {
    @Test
    func `runtimes are installed for an installed xcode`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app = try applications.fakeXcode(named: "Xcode-27.app", build: "27C47")
        let logs = LogRecorder()
        let shell = FakeShell.installedXcodes([app])
        let xcodes = [Xcode.fixture("27.3", build: "27C47")]
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: shell,
            applicationsDirectory: applications.url
        )

        let chosen = try await core.installRuntimes([.iOS, .tvOS], forInstalled: "27.3", architecture: nil, updateVersionList: true)

        #expect(chosen.url == app)
        #expect(shell.calls.values.filter { $0.args.first == "-downloadPlatform" }.map(\.args) == [
            ["-downloadPlatform", "iOS"],
            ["-downloadPlatform", "tvOS"]
        ])
        #expect(logs.messages.contains("Installed the iOS, tvOS simulator runtime for Xcode 27.3 (27C47)."))
    }

    @Test
    func `a failing runtime for an installed xcode fails the command`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app = try applications.fakeXcode(named: "Xcode-27.app", build: "27C47")
        let shell = FakeShell.installedXcodes([app]) { _ in (1, "", "") }
        let xcodes = [Xcode.fixture("27.3", build: "27C47")]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: shell,
            applicationsDirectory: applications.url
        )

        await #expect {
            try await core.installRuntimes([.iOS], forInstalled: "27.3", architecture: nil, updateVersionList: true)
        } throws: { error in
            guard case CoreError.runtimesFailed(["iOS"]) = error else { return false }
            return error.exitCode == 5
        }
    }

    @Test
    func `an installed xcode before 26 is refused`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app = try applications.fakeXcode(named: "Xcode-16.app", build: "16F6")
        let shell = FakeShell.installedXcodes([app])
        let xcodes = [Xcode.fixture("16.4", build: "16F6")]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: shell,
            applicationsDirectory: applications.url
        )

        await #expect(throws: CoreError.self) {
            try await core.installRuntimes([.iOS], forInstalled: "16.4", architecture: nil, updateVersionList: true)
        }
        #expect(!shell.calls.values.contains { $0.args.first == "-downloadPlatform" })
    }
}
