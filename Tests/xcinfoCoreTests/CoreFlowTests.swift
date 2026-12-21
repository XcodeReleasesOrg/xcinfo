import Foundation
import OlympUs
import Testing
import XCIFoundation
@testable import xcinfoCore
import XcodeReleases

private func isCoreError(_ error: any Error, _ predicate: (CoreError) -> Bool) -> Bool {
    guard let coreError = error as? CoreError else { return false }
    return predicate(coreError)
}

struct CoreInfoTests {
    private let xcode = Xcode.fixture(
        "15.0",
        build: "15A240d",
        date: .day(2_023, 9, 18),
        requires: "13.5",
        download: "https://download.example.invalid/Xcode_15.xip",
        notes: "https://notes.example.invalid/15",
        sdks: [.macOS(Version(build: "23A334"))],
        compilers: [.swift(Version(number: "5.9", build: "5.9.0.128.108"))]
    )

    @Test
    func `info identifies the version`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let logs = LogRecorder()
        let xcodes = [xcode]
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            applicationsDirectory: applications.url
        )

        let found = try await core.info(version: .version("15.0"), shouldUpdate: true)

        #expect(found.version.build == "15A240d")
        #expect(found.sdks?.keyed()["macOS"]?.first?.build == "23A334")
        #expect(logs.messages == [
            "\nIdentifying",
            "Found matching Xcode 15.0 (15A240d)."
        ])
    }

    @Test
    func `info without updating the list uses the cache`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        try JSONEncoder().encode([xcode]).write(to: caches.url.appendingPathComponent("xcinfo-v1.json"))
        let logs = LogRecorder()
        let core = Core.test(logs: logs, cachesDirectory: caches.url, applicationsDirectory: applications.url)

        let found = try await core.info(version: .version("15.0"), shouldUpdate: false)

        #expect(found.version.build == "15A240d")
    }

    @Test
    func `latest is the first version of the list`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let logs = LogRecorder()
        let xcodes = [Xcode.fixture("14.0", build: "14A1"), .fixture("16.0", build: "16A1")]
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            applicationsDirectory: applications.url
        )

        _ = try await core.info(version: .latest, shouldUpdate: true)

        #expect(logs.messages.contains("Found matching Xcode 14.0 (14A1)."))
    }

    @Test
    func `several matching versions let the user choose`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let logs = LogRecorder()
        let prompt = FakePrompt(choices: [1])
        let xcodes = [
            Xcode.fixture("15.0", build: "15A240d", release: .beta(1)),
            .fixture("15.0", build: "15A507", release: .beta(2)),
            .fixture("14.0", build: "14A1")
        ]
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            prompt: prompt,
            applicationsDirectory: applications.url
        )

        let found = try await core.info(version: .version("15 beta"), shouldUpdate: true)
        #expect(found.version.build == "15A507")

        #expect(prompt.chosen.values == [["15.0 Beta 1 (15A240d)", "15.0 Beta 2 (15A507)"]])
        #expect(logs.messages.contains("Found multiple possibilities for the requested version '15 beta'."))
    }

    @Test
    func `build numbers select a version`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let logs = LogRecorder()
        let xcodes = [Xcode.fixture("15.0", build: "15A240d"), .fixture("14.0", build: "14A309")]
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            applicationsDirectory: applications.url
        )

        _ = try await core.info(version: .version("14A3"), shouldUpdate: true)

        #expect(logs.messages.contains("Found matching Xcode 14.0 (14A309)."))
    }

    @Test(arguments: [
        XcodeVersion.version("99"),
        .version("nothing")
    ])
    func `unknown versions are not found`(version: XcodeVersion) async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xcodes = [Xcode.fixture("15.0", build: "15A240d")]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            applicationsDirectory: applications.url
        )

        await #expect {
            _ = try await core.info(version: version, shouldUpdate: true)
        } throws: { error in
            isCoreError(error) {
                if case .versionNotFound = $0 {
                    true
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `an empty list finds no version`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let core = Core.test(logs: LogRecorder(), cachesDirectory: caches.url, listXcodes: { [] }, applicationsDirectory: applications.url)

        await #expect {
            _ = try await core.info(version: .latest, shouldUpdate: true)
        } throws: { error in
            isCoreError(error) {
                if case .versionNotFound = $0 {
                    true
                } else {
                    false
                }
            }
        }
    }
}

struct CoreDownloadTests {
    private let xcode = Xcode.fixture("15.0", build: "15A240d", download: "https://download.example.invalid/Xcode_15.xip")

    @Test
    func `download signs in and downloads to the destination`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let downloads = try TemporaryDirectory()
        let logs = LogRecorder()
        let credentials = Recorder<String>()
        let downloadCalls = Recorder<String>()
        let xcodes = [xcode]
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "appleid@example.invalid" },
            password: { _ in "secret" },
            authenticate: { accountName, password in try await credentials.append("\(accountName):\(password())") },
            download: { url, destination, disableSleep, connections in
                downloadCalls.append("\(url.absoluteString) \(destination.path) \(disableSleep) \(connections)")
                return destination.appendingPathComponent("Xcode_15.xip")
            },
            applicationsDirectory: applications.url
        )

        let (downloaded, url) = try await core.download(
            version: .version("15.0"),
            options: .init(destination: downloads.url, disableSleep: true),
            updateVersionList: true
        )

        #expect(downloaded.version.build == "15A240d")
        #expect(url == downloads.url.appendingPathComponent("Xcode_15.xip"))
        #expect(credentials.values == ["appleid@example.invalid:secret"])
        #expect(downloadCalls.values == ["https://download.example.invalid/Xcode_15.xip \(downloads.url.path) true 8"])
        #expect(logs.messages.contains("\nSign in to Apple Developer"))
        #expect(logs.messages.contains("\nDownloading"))
        #expect(logs.messages.contains("Downloaded to \(downloads.url.appendingPathComponent("Xcode_15.xip").path)"))
    }

    @Test
    func `versions without a download link cannot be downloaded`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xcodes = [Xcode.fixture("15.0", build: "15A240d", download: nil)]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            authenticate: { _, _ in Issue.record("Must not sign in") },
            applicationsDirectory: applications.url
        )

        await #expect {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        } throws: { error in
            isCoreError(error) {
                if case .invalidDownloadURL = $0 {
                    true
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `failed sign in is reported as an authentication failure`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xcodes = [xcode]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in throw AuthenticationError() },
            download: { _, _, _, _ in
                Issue.record("Must not download")
                return URL(fileURLWithPath: "/")
            },
            applicationsDirectory: applications.url
        )

        await #expect {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        } throws: { error in
            isCoreError(error) {
                if case .authenticationFailed = $0 {
                    true
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `sign in errors from apple keep their reason`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xcodes = [xcode]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in throw OlympUsError.incorrectVerificationCode },
            applicationsDirectory: applications.url
        )

        await #expect {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        } throws: { error in
            isCoreError(error) {
                if case let .signInFailed(reason) = $0 {
                    reason == "The verification code is incorrect."
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `missing credentials are passed on`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xcodes = [xcode]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { throw CredentialsError.accountNameUnavailable },
            applicationsDirectory: applications.url
        )

        await #expect(throws: CredentialsError.self) {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        }
    }

    @Test(arguments: [
        XCAPIError.downloadInterrupted,
        .couldNotMoveToTemporaryFile,
        .timeout
    ])
    func `download errors are reported with their description`(apiError: XCAPIError) async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xcodes = [xcode]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in },
            download: { _, _, _, _ in throw apiError },
            applicationsDirectory: applications.url
        )

        await #expect {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        } throws: { error in
            isCoreError(error) {
                if case let .downloadFailed(description) = $0 {
                    description == apiError.description
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `an interrupted download is passed on so the command exits with the signal`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xcodes = [xcode]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in },
            download: { _, _, _, _ in throw Interrupted(signal: SIGINT) },
            applicationsDirectory: applications.url
        )

        await #expect(throws: Interrupted(signal: SIGINT)) {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        }
    }
}

struct CoreInstallTests {
    private let xcode = Xcode.fixture("15.0", build: "15A240d")

    private func core(
        logs: LogRecorder,
        caches: TemporaryDirectory,
        applications: TemporaryDirectory,
        shell: FakeShell = FakeShell(),
        prompt: FakePrompt = FakePrompt(passwords: ["sudo-password"]),
        extractions: Recorder<String> = Recorder(),
        revealed: Recorder<URL> = Recorder(),
        download: (@Sendable (URL, URL, Bool, Int) async throws -> URL)? = nil
    ) -> Core {
        let xcodes = [xcode]
        return .test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in },
            download: download,
            extract: { source, destination, filename in
                extractions.append("\(source.lastPathComponent) \(destination.path) \(filename ?? "-")")
                return destination.appendingPathComponent(filename ?? "Xcode.app")
            },
            shell: shell,
            prompt: prompt,
            applicationsDirectory: applications.url,
            revealInFinder: { revealed.append($0) }
        )
    }

    private func options(
        xip: URL?,
        destination: URL,
        skipSymlinkCreation: Bool = false,
        skipXcodeSelection: Bool = false,
        shouldPreserveArchive: Bool = false
    ) -> Core.InstallationOptions {
        Core.InstallationOptions(
            version: .version("15.0"),
            archiveFile: xip,
            downloadOptions: .init(destination: destination, disableSleep: false),
            extractionOptions: .init(destination: destination),
            skipSymlinkCreation: skipSymlinkCreation,
            skipXcodeSelection: skipXcodeSelection,
            shouldPreserveArchive: shouldPreserveArchive
        )
    }

    @Test
    func `install extracts, verifies, configures and selects the xcode`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let downloads = try TemporaryDirectory()
        let xip = try downloads.file("Xcode_15.xip", contents: .xipMagic)
        let logs = LogRecorder()
        let shell = FakeShell()
        let extractions = Recorder<String>()
        let revealed = Recorder<URL>()
        let core = core(
            logs: logs,
            caches: caches,
            applications: applications,
            shell: shell,
            extractions: extractions,
            revealed: revealed
        )

        try await core.install(
            options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
            updateVersionList: true
        )

        let app = applications.url.appendingPathComponent("Xcode_15.0.app")
        #expect(extractions.values == ["Xcode_15.xip \(applications.url.path) Xcode_15.0.app"])
        #expect(shell.calls.values == [
            ShellCall(command: "/usr/sbin/spctl", args: ["--assess", "--verbose", "--type", "execute", app.path], password: nil),
            ShellCall(command: "/usr/bin/codesign", args: ["--verify", "--verbose", app.path], password: nil),
            ShellCall(command: "ls", args: [], password: "sudo-password"),
            ShellCall(command: "/usr/sbin/DevToolsSecurity", args: ["-enable"], password: "sudo-password"),
            ShellCall(
                command: "/usr/sbin/dseditgroup",
                args: ["-o", "edit", "-t", "group", "-a", "staff", "_developer"],
                password: "sudo-password"
            ),
            ShellCall(
                command: "\(app.path)/Contents/Developer/usr/bin/xcodebuild",
                args: ["-license", "accept"],
                password: "sudo-password"
            ),
            ShellCall(command: "\(app.path)/Contents/Developer/usr/bin/xcodebuild", args: ["-runFirstLaunch"], password: "sudo-password"),
            ShellCall(command: "xcode-select", args: ["-s", app.path], password: "sudo-password")
        ])
        let symlink = applications.url.appendingPathComponent("Xcode.app")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: symlink.path) == app.path)
        #expect(revealed.values == [app])
        #expect(FileManager.default.fileExists(atPath: xip.path))
        #expect(logs.messages.last == "Installed Xcode to \(app.path)")
    }

    @Test
    func `install can skip the symlink and the selection`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let shell = FakeShell()
        let core = core(logs: LogRecorder(), caches: caches, applications: applications, shell: shell)

        try await core.install(
            options: options(
                xip: xip,
                destination: applications.url,
                skipSymlinkCreation: true,
                skipXcodeSelection: true,
                shouldPreserveArchive: true
            ),
            updateVersionList: true
        )

        #expect(!FileManager.default.fileExists(atPath: applications.url.appendingPathComponent("Xcode.app").path))
        #expect(!shell.calls.values.contains { $0.command == "xcode-select" })
    }

    @Test
    func `install replaces an existing symlink`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let previous = try applications.directory("Xcode_14.app")
        let symlink = applications.url.appendingPathComponent("Xcode.app")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: previous)
        let core = core(logs: LogRecorder(), caches: caches, applications: applications)

        try await core.install(
            options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
            updateVersionList: true
        )

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: symlink.path) == applications.url
            .appendingPathComponent("Xcode_15.0.app").path)
        #expect(FileManager.default.fileExists(atPath: previous.path))
    }

    @Test
    func `install moves an existing xcode out of the way of the symlink`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let existing = try applications.fakeXcode(named: "Xcode.app", build: "15A240d")
        let core = core(
            logs: LogRecorder(),
            caches: caches,
            applications: applications,
            shell: .installedXcodes([existing])
        )

        try await core.install(options: options(xip: xip, destination: caches.url, shouldPreserveArchive: true), updateVersionList: true)

        let moved = applications.url.appendingPathComponent("Xcode_15.0.app")
        #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent("Contents/version.plist").path))
        #expect(FileManager.default.isSymbolicLink(atPath: existing.path))
    }

    @Test
    func `install keeps a downloaded archive only when asked`() async throws {
        for shouldPreserveArchive in [true, false] {
            let caches = try TemporaryDirectory()
            let applications = try TemporaryDirectory()
            let downloads = try TemporaryDirectory()
            let archive = downloads.url.appendingPathComponent("Xcode_15.xip")
            let core = core(
                logs: LogRecorder(),
                caches: caches,
                applications: applications,
                download: { _, destination, _, _ in
                    let url = destination.appendingPathComponent("Xcode_15.xip")
                    try Data.xipMagic.write(to: url)
                    return url
                }
            )

            try await core.install(
                options: options(xip: nil, destination: downloads.url, shouldPreserveArchive: shouldPreserveArchive),
                updateVersionList: true
            )

            #expect(FileManager.default.fileExists(atPath: archive.path) == shouldPreserveArchive)
        }
    }

    @Test
    func `install never deletes an archive the user passed in`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Users-own.xip", contents: .xipMagic)
        let core = core(logs: LogRecorder(), caches: caches, applications: applications)

        try await core.install(
            options: options(xip: xip, destination: applications.url, shouldPreserveArchive: false),
            updateVersionList: true
        )

        #expect(FileManager.default.fileExists(atPath: xip.path))
    }

    @Test
    func `install asks for the password three times`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let prompt = FakePrompt(passwords: ["one", "two", "three"])
        let shell = FakeShell { call in call.command == "ls" ? (1, "", "") : (0, "", "") }
        let core = core(logs: LogRecorder(), caches: caches, applications: applications, shell: shell, prompt: prompt)

        await #expect {
            try await core.install(
                options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
                updateVersionList: true
            )
        } throws: { error in
            isCoreError(error) {
                if case .incorrectSuperUserPassword = $0 {
                    true
                } else {
                    false
                }
            }
        }
        let passwordPrompt = "Mac administrator password for \(NSUserName()) (sudo):"
        #expect(prompt.secrets.values == [passwordPrompt, "Sorry, try again. \(passwordPrompt)", "Sorry, try again. \(passwordPrompt)"])
        #expect(shell.privilegedCalls.map(\.password) == ["one", "two", "three"])
    }

    @Test
    func `a cancelled password question never reaches sudo`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let prompt = FakePrompt(cancelsOnSecret: true)
        let shell = FakeShell()
        let logs = LogRecorder()
        let core = core(logs: logs, caches: caches, applications: applications, shell: shell, prompt: prompt)

        await #expect(throws: CancellationError.self) {
            try await core.install(
                options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
                updateVersionList: true
            )
        }
        #expect(prompt.secrets.values.count == 1)
        #expect(shell.privilegedCalls.isEmpty)
        #expect(logs.messages.contains { $0.contains("is at \(applications.url.path)") && $0.contains("did not finish") })
    }

    @Test
    func `install accepts the password on a later attempt`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let prompt = FakePrompt(passwords: ["wrong", "right"])
        let shell = FakeShell { call in call.password == "wrong" ? (1, "", "") : (0, "", "") }
        let core = core(logs: LogRecorder(), caches: caches, applications: applications, shell: shell, prompt: prompt)

        try await core.install(
            options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
            updateVersionList: true
        )

        #expect(shell.privilegedCalls.dropFirst(2).allSatisfy { $0.password == "right" })
    }

    @Test(arguments: [
        ("/usr/sbin/spctl", "gatekeeper"),
        ("/usr/bin/codesign", "codesign")
    ])
    func `install stops when the verification fails`(command: String, kind: String) async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let prompt = FakePrompt()
        let shell = FakeShell { call in call.command == command ? (3, "", "") : (0, "", "") }
        let core = core(logs: LogRecorder(), caches: caches, applications: applications, shell: shell, prompt: prompt)

        await #expect {
            try await core.install(
                options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
                updateVersionList: true
            )
        } throws: { error in
            isCoreError(error) {
                switch $0 {
                case .gatekeeperVerificationFailed: kind == "gatekeeper"
                case .codesignVerificationFailed: kind == "codesign"
                default: false
                }
            }
        }
        #expect(prompt.secrets.values.isEmpty)
    }

    @Test(arguments: [
        "/usr/sbin/DevToolsSecurity",
        "/usr/sbin/dseditgroup",
        "xcode-select"
    ])
    func `install fails when a privileged step fails`(command: String) async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let shell = FakeShell { call in call.command == command ? (1, "", "") : (0, "", "") }
        let core = core(logs: LogRecorder(), caches: caches, applications: applications, shell: shell)

        await #expect {
            try await core.install(
                options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
                updateVersionList: true
            )
        } throws: { error in
            isCoreError(error) {
                if case .installationFailed = $0 {
                    true
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `install fails when xcodebuild fails`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let xip = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let shell = FakeShell { call in call.args == ["-license", "accept"] ? (1, "", "") : (0, "", "") }
        let core = core(logs: LogRecorder(), caches: caches, applications: applications, shell: shell)

        await #expect {
            try await core.install(
                options: options(xip: xip, destination: applications.url, shouldPreserveArchive: true),
                updateVersionList: true
            )
        } throws: { error in
            isCoreError(error) {
                if case .installationFailed = $0 {
                    true
                } else {
                    false
                }
            }
        }
    }
}

struct CoreExtractTests {
    @Test(arguments: ["Xcode.xip", "Xcode.XIP"])
    func `extract passes the archive to the extractor`(name: String) async throws {
        let directory = try TemporaryDirectory()
        let source = try directory.file(name, contents: .xipMagic)
        let logs = LogRecorder()
        let extractions = Recorder<String>()
        let core = Core.test(
            logs: logs,
            isVerbose: true,
            cachesDirectory: directory.url,
            extract: { source, destination, filename in
                extractions.append("\(source.lastPathComponent) \(filename ?? "-")")
                return destination.appendingPathComponent("Xcode.app")
            },
            applicationsDirectory: directory.url
        )

        let extracted = try await core.extractArchive(source: source, options: .init(destination: directory.url))

        #expect(extracted == directory.url.appendingPathComponent("Xcode.app"))
        #expect(extractions.values == ["\(name) -"])
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(logs.messages.first == "\nExtracting")
        #expect(logs.messages.contains("Extracted to \(directory.url.appendingPathComponent("Xcode.app").path)"))
        #expect(logs.messages.last?.hasPrefix("Extraction time: ") == true)
    }

    @Test
    func `extracting for an xcode uses its file name`() async throws {
        let directory = try TemporaryDirectory()
        let source = try directory.file("Xcode.xip", contents: .xipMagic)
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: directory.url,
            extract: { _, destination, filename in destination.appendingPathComponent(filename ?? "Xcode.app") },
            applicationsDirectory: directory.url
        )

        let extracted = try await core.extractArchive(
            source: source,
            options: .init(destination: directory.url),
            xcode: .fixture("15.0", build: "15A240d")
        )

        #expect(extracted == directory.url.appendingPathComponent("Xcode_15.0.app"))
    }

    @Test(arguments: ["Xcode.dmg", "Xcode", "Xcode.xip.zip", "Xcode.xip"])
    func `only files with xip or aea contents can be extracted`(name: String) async throws {
        let directory = try TemporaryDirectory()
        let source = try directory.file(name, contents: Data("PK\u{3}\u{4}".utf8))
        let core = Core.test(logs: LogRecorder(), cachesDirectory: directory.url, applicationsDirectory: directory.url)

        await #expect {
            try await core.extractArchive(source: source, options: .init(destination: directory.url))
        } throws: { error in
            isCoreError(error) {
                if case let .unsupportedFile(name) = $0 {
                    name == source.lastPathComponent
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `extraction errors are wrapped`() async throws {
        let directory = try TemporaryDirectory()
        let source = try directory.file("Xcode.xip", contents: .xipMagic)
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: directory.url,
            extract: { _, _, _ in throw Extractor.ExtractionError("broken") },
            applicationsDirectory: directory.url
        )

        await #expect {
            try await core.extractArchive(source: source, options: .init(destination: directory.url))
        } throws: { error in
            isCoreError(error) {
                if case let .extractionFailed(underlying) = $0 {
                    underlying.localizedDescription == "broken"
                } else {
                    false
                }
            }
        }
    }
}

struct CoreExtractionNameTests {
    @Test
    func `the app name avoids a clash in the chosen installation folder, not in Applications`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let destination = try TemporaryDirectory()
        _ = try destination.file("Xcode_15.0.app/Contents/Info.plist")
        let source = try caches.file("Xcode_15.xip", contents: .xipMagic)
        let filenames = Recorder<String>()
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            extract: { _, destination, filename in
                filenames.append(filename ?? "-")
                return destination.appendingPathComponent(filename ?? "Xcode.app")
            },
            applicationsDirectory: applications.url
        )

        _ = try await core.extractArchive(
            source: source,
            options: .init(destination: destination.url),
            xcode: .fixture("15.0", build: "15A240d")
        )

        #expect(filenames.values == ["Xcode_15.0-2.app"])
    }
}

struct CoreUninstallTests {
    private let xcodes = [
        Xcode.fixture("16.0", build: "16A1"),
        .fixture("15.0", build: "15A1", release: .beta(2)),
        .fixture("15.0", build: "15A2")
    ]

    @Test
    func `uninstall removes the confirmed xcode`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app16 = try applications.fakeXcode(named: "Xcode-16.app", build: "16A1")
        let app15 = try applications.fakeXcode(named: "Xcode-15.app", build: "15A2")
        let logs = LogRecorder()
        let prompt = FakePrompt(agree: true)
        let xcodes = xcodes
        let core = Core.test(
            logs: logs,
            isVerbose: true,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: .installedXcodes([app16, app15]),
            prompt: prompt,
            applicationsDirectory: applications.url
        )

        try await core.uninstall("16", updateVersionList: true)

        let trashed = caches.url.appendingPathComponent("Trash/Xcode-16.app")
        #expect(!FileManager.default.fileExists(atPath: app16.path))
        #expect(FileManager.default.fileExists(atPath: trashed.path))
        #expect(FileManager.default.fileExists(atPath: app15.path))
        #expect(prompt.agreed.values == ["Move Xcode 16.0 (16A1) at \(app16.path) to the Trash?"])
        #expect(logs.messages.last == "Moved Xcode 16.0 (16A1) to the Trash: \(trashed.path)")
    }

    @Test
    func `delete permanently removes the xcode without the trash`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app = try applications.fakeXcode(named: "Xcode-16.app", build: "16A1")
        let logs = LogRecorder()
        let prompt = FakePrompt(agree: true)
        let xcodes = xcodes
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: .installedXcodes([app]),
            prompt: prompt,
            applicationsDirectory: applications.url,
            trashItem: { _ in
                Issue.record("Must not use the Trash")
                return nil
            }
        )

        try await core.uninstall("16", updateVersionList: true, deletePermanently: true)

        #expect(!FileManager.default.fileExists(atPath: app.path))
        #expect(prompt.agreed.values == ["Permanently delete Xcode 16.0 (16A1) at \(app.path)? This cannot be undone."])
        #expect(logs.messages.last == "Deleted Xcode 16.0 (16A1) at \(app.path).")
    }

    @Test
    func `an xcode that cannot be trashed is kept and the error suggests delete permanently`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app = try applications.fakeXcode(named: "Xcode-16.app", build: "16A1")
        let xcodes = xcodes
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: .installedXcodes([app]),
            prompt: FakePrompt(agree: true),
            applicationsDirectory: applications.url,
            trashItem: { _ in throw CocoaError(.featureUnsupported) }
        )

        await #expect {
            try await core.uninstall("16", updateVersionList: true)
        } throws: { error in
            isCoreError(error) {
                if case let .uninstallationFailed(message) = $0 {
                    message.contains("Could not move \(app.path) to the Trash") && message.contains("--delete-permanently")
                } else {
                    false
                }
            }
        }
        #expect(FileManager.default.fileExists(atPath: app.path))
    }

    @Test
    func `uninstall keeps the xcode when not confirmed`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app = try applications.fakeXcode(named: "Xcode-16.app", build: "16A1")
        let logs = LogRecorder()
        let xcodes = xcodes
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: .installedXcodes([app]),
            prompt: FakePrompt(agree: false),
            applicationsDirectory: applications.url
        )

        try await core.uninstall("16a1", updateVersionList: true)

        #expect(FileManager.default.fileExists(atPath: app.path))
        #expect(logs.messages.last == "Nothing was uninstalled.")
    }

    @Test
    func `uninstall lets the user choose between several matches`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let beta = try applications.fakeXcode(named: "Xcode-beta.app", build: "15A1")
        let release = try applications.fakeXcode(named: "Xcode-15.app", build: "15A2")
        let prompt = FakePrompt(choices: [1], agree: true)
        let xcodes = xcodes
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: .installedXcodes([beta, release]),
            prompt: prompt,
            applicationsDirectory: applications.url
        )

        try await core.uninstall(nil, updateVersionList: true)

        let choices = try #require(prompt.chosen.values.first)
        #expect(choices.count == 2)
        #expect(choices.allSatisfy { $0.contains(applications.url.path) })
        let removed = [beta, release].filter { !FileManager.default.fileExists(atPath: $0.path) }
        #expect(removed.count == 1)
    }

    @Test
    func `uninstall matches beta versions`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let beta = try applications.fakeXcode(named: "Xcode-beta.app", build: "15A1")
        let release = try applications.fakeXcode(named: "Xcode-15.app", build: "15A2")
        let xcodes = xcodes
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: .installedXcodes([beta, release]),
            prompt: FakePrompt(agree: true),
            applicationsDirectory: applications.url
        )

        try await core.uninstall("15.0 beta 2", updateVersionList: true)

        #expect(!FileManager.default.fileExists(atPath: beta.path))
        #expect(FileManager.default.fileExists(atPath: release.path))
    }

    @Test
    func `uninstall fails when nothing matches`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let app = try applications.fakeXcode(named: "Xcode-16.app", build: "16A1")
        let xcodes = xcodes
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            shell: .installedXcodes([app]),
            applicationsDirectory: applications.url
        )

        await #expect {
            try await core.uninstall("13", updateVersionList: true)
        } throws: { error in
            isCoreError(error) {
                if case let .uninstallationFailed(message) = $0 {
                    message == "No matching Xcode version found."
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `uninstall fails without known releases`() async throws {
        let caches = try TemporaryDirectory()
        let applications = try TemporaryDirectory()
        let core = Core.test(logs: LogRecorder(), cachesDirectory: caches.url, listXcodes: { [] }, applicationsDirectory: applications.url)

        await #expect {
            try await core.uninstall(nil, updateVersionList: true)
        } throws: { error in
            isCoreError(error) {
                if case let .uninstallationFailed(message) = $0 {
                    message == "No Xcode releases found."
                } else {
                    false
                }
            }
        }
    }
}

struct CoreSignInTests {
    @Test
    func `signin signs in with the stored apple id and stores it`() async throws {
        let directory = try TemporaryDirectory()
        let logs = LogRecorder()
        let calls = Recorder<String>()
        let core = Core.test(
            logs: logs,
            cachesDirectory: directory.url,
            accountName: { "stored@example.invalid" },
            password: { _ in "secret" },
            store: { calls.append("store \($0)") },
            authenticate: { accountName, password in try await calls.append("authenticate \(accountName):\(password())") },
            applicationsDirectory: directory.url
        )

        let accountName = try await core.signIn()

        #expect(accountName == "stored@example.invalid")
        #expect(calls.values == ["authenticate stored@example.invalid:secret", "store stored@example.invalid"])
        #expect(logs.messages.first == "\nSign in to Apple Developer")
        #expect(logs.messages.contains("Signed in as stored@example.invalid."))
    }

    @Test
    func `signin with an apple id does not ask for the stored one`() async throws {
        let directory = try TemporaryDirectory()
        let calls = Recorder<String>()
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: directory.url,
            accountName: {
                Issue.record("Must not read the stored Apple ID")
                return "stored@example.invalid"
            },
            store: { calls.append("store \($0)") },
            authenticate: { accountName, _ in calls.append("authenticate \(accountName)") },
            applicationsDirectory: directory.url
        )

        try await core.signIn(appleID: "other@example.invalid")

        #expect(calls.values == ["authenticate other@example.invalid", "store other@example.invalid"])
    }

    @Test
    func `failed signin stores nothing and keeps apple's reason`() async throws {
        let directory = try TemporaryDirectory()
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: directory.url,
            store: { _ in Issue.record("Must not store the Apple ID") },
            authenticate: { _, _ in throw OlympUsError.incorrectVerificationCode },
            applicationsDirectory: directory.url
        )

        await #expect {
            try await core.signIn(appleID: "user@example.invalid")
        } throws: { error in
            isCoreError(error) {
                if case let .signInFailed(reason) = $0 {
                    reason == OlympUsError.incorrectVerificationCode.description
                } else {
                    false
                }
            }
        }
    }

    @Test
    func `signin still succeeds when the apple id cannot be stored`() async throws {
        let directory = try TemporaryDirectory()
        let logs = LogRecorder()
        let core = Core.test(
            logs: logs,
            cachesDirectory: directory.url,
            store: { _ in throw KeychainAccessError(underlying: "denied") },
            authenticate: { _, _ in },
            applicationsDirectory: directory.url
        )

        try await core.signIn(appleID: "user@example.invalid")

        #expect(logs.messages.contains { $0.contains("could not be saved") })
        #expect(logs.messages.contains("Signed in as user@example.invalid."))
    }
}

struct CoreCleanupTests {
    @Test(arguments: [
        (true, true, "Deleted the Keychain item 'xcinfo' with the Apple ID and the Apple session."),
        (true, false, "Deleted the Apple ID from the Keychain item 'xcinfo'."),
        (false, true, "Deleted the Apple session from the Keychain item 'xcinfo'."),
        (false, false, "No Apple ID or Apple session was stored.")
    ])
    func `cleanup removes credentials, sessions and cookies in one report`(account: Bool, session: Bool, message: String) async throws {
        let directory = try TemporaryDirectory()
        let logs = LogRecorder()
        let calls = Recorder<String>()
        let core = Core.test(
            logs: logs,
            cachesDirectory: directory.url,
            removeCookies: { calls.append("cookies") },
            cleanupCredentials: { calls.append("credentials")
                return account
            },
            cleanupAuthentication: { calls.append("authentication")
                return session
            },
            applicationsDirectory: directory.url
        )

        await core.cleanup()

        #expect(calls.values == ["credentials", "authentication", "cookies"])
        #expect(logs.messages == [
            "\nCleanup",
            message,
            "Removed Apple cookies left by older versions, if there were any.",
            "Downloaded archives, saved download progress and the cached list of Xcode versions were kept."
        ])
    }
}

struct CoreErrorTests {
    @Test
    func `errors describe what went wrong`() {
        let url = URL(fileURLWithPath: "/tmp/Xcode.app")

        #expect(CoreError.authenticationFailed.errorDescription == "Authentication with Apple failed.")
        #expect(CoreError.downloadFailed("broken").errorDescription == "broken")
        #expect(CoreError.uninstallationFailed("nope").errorDescription == "nope")
        #expect(CoreError.versionNotFound(.version("1.0")).errorDescription == "No Xcode found for given version '1.0'.")
        #expect(CoreError.invalidDownloadURL.errorDescription == "Invalid download url")
        #expect(CoreError.unsupportedFile("Xcode.dmg").errorDescription == "Xcode.dmg is not a .xip or .aea archive.")
        #expect(CoreError.installationFailed.errorDescription == "Xcode could not be installed.")
        #expect(CoreError.gatekeeperVerificationFailed(url).errorDescription == "Gatekeeper could not verify Xcode at /tmp/Xcode.app")
        #expect(CoreError.codesignVerificationFailed(url).errorDescription == "Code sign could not verify Xcode at /tmp/Xcode.app")
        #expect(CoreError.incorrectSuperUserPassword.errorDescription == "The administrator password was rejected three times.")
        #expect(CoreError.invalidExtractionOutputURL(url).errorDescription == "Failed to access output directory at /tmp/Xcode.app.")
        #expect(CoreError.extractionFailed(Extractor.ExtractionError("inner")).errorDescription == "inner")
    }

    @Test
    func `api errors describe what went wrong`() {
        let source = URL(fileURLWithPath: "/tmp/a.xip")
        let destination = URL(fileURLWithPath: "/tmp/b.xip")
        let error = NSError(domain: "test", code: 1, userInfo: [NSLocalizedFailureReasonErrorKey: "Disk full"])

        #expect(XCAPIError.invalidResponse.description == "Invalid response")
        #expect(XCAPIError.invalidCache.description == "Invalid cache file")
        #expect(XCAPIError.versionNotFound.description == "Version not found")
        #expect(XCAPIError.downloadInterrupted.description == "Download was interrupted")
        #expect(XCAPIError.recoverableDownloadError(url: source, resumeData: Data()).description == "Download failed")
        #expect(XCAPIError.couldNotMoveToTemporaryFile.description == "Could not move downloaded file into temporary directory")
        #expect(XCAPIError.couldNotMoveToDestinationFolder(source, destination, error)
            .description == "Could not move downloaded file from /tmp/a.xip to /tmp/b.xip. Disk full)")
        #expect(XCAPIError.timeout.description == "The request timed out")
        #expect(XCAPIError.unexpectedStatusCode(403).description == "The server responded with HTTP status 403")
        #expect(XCAPIError.unauthorized.description == "The Apple Developer Portal did not authorize the download")
    }
}

struct UninstallRuntimeTests {
    private static let runtimeList = """
    {
      "A" : { "identifier" : "A", "version" : "27.2", "build" : "24B8117", "platformIdentifier" : "com.apple.platform.iphonesimulator", "sizeBytes" : 8315434484, "deletable" : true },
      "B" : { "identifier" : "B", "version" : "27.2", "build" : "24R100", "platformIdentifier" : "com.apple.platform.watchsimulator", "sizeBytes" : 4000000000, "deletable" : true },
      "C" : { "identifier" : "C", "version" : "27.3", "build" : "24C64", "platformIdentifier" : "com.apple.platform.iphonesimulator", "sizeBytes" : 8931977716, "deletable" : true },
      "D" : { "identifier" : "D", "version" : "27.2", "build" : "24K1", "platformIdentifier" : "com.apple.platform.appletvsimulator", "deletable" : false }
    }
    """

    private let xcodes = [
        Xcode.fixture(
            "27.3",
            build: "27C47",
            sdks: [.iOS(Version(number: "27.3")), SDK(platform: .watchOS, version: Version(number: "27.3"))]
        ),
        .fixture(
            "27.2",
            build: "27B60",
            sdks: [
                .iOS(Version(number: "27.2")),
                SDK(platform: .watchOS, version: Version(number: "27.2")),
                SDK(platform: .tvOS, version: Version(number: "27.2"))
            ]
        )
    ]

    private struct Fixture {
        let caches: TemporaryDirectory
        let applications: TemporaryDirectory
        let app: URL
        let logs = LogRecorder()
        let shell: FakeShell
        let prompt: FakePrompt
        let core: Core

        init(xcodes: [Xcode], agreements: [Bool], keepsOther: Bool = false, deleteFails: Bool = false) throws {
            caches = try TemporaryDirectory()
            applications = try TemporaryDirectory()
            app = try applications.fakeXcode(named: "Xcode-27.2.app", build: "27B60")
            var apps = [app]
            if keepsOther {
                try apps.append(applications.fakeXcode(named: "Xcode-27.2-copy.app", build: "27B60"))
            }
            try apps.append(applications.fakeXcode(named: "Xcode-27.3.app", build: "27C47"))
            shell = .installedXcodes(apps) { call in
                guard call.command.hasSuffix("/Contents/Developer/usr/bin/simctl") else { return (0, "", "") }
                if call.args == ["runtime", "list", "-j"] {
                    return (0, UninstallRuntimeTests.runtimeList, "")
                }
                return deleteFails ? (1, "", "simctl: runtime is in use\n") : (0, "", "")
            }
            prompt = FakePrompt(agreements: agreements)
            core = Core.test(
                logs: logs,
                cachesDirectory: caches.url,
                listXcodes: { xcodes },
                shell: shell,
                prompt: prompt,
                applicationsDirectory: applications.url
            )
        }

        var deletions: [[String]] {
            shell.calls.values.filter { $0.args.prefix(2) == ["runtime", "delete"] }.map(\.args)
        }
    }

    @Test
    func `uninstall offers the runtimes only this xcode uses and deletes them when agreed`() async throws {
        let fixture = try Fixture(xcodes: xcodes, agreements: [true, true])

        try await fixture.core.uninstall("27.2", updateVersionList: true)

        #expect(fixture.prompt.agreed.values.last == """
        These simulator runtimes belong to Xcode 27.2 (27B60) and no other installed Xcode:
          iOS 27.2 (24B8117), 8.32 GB
          watchOS 27.2 (24R100), 4 GB
        Delete them too?
        """)
        #expect(fixture.deletions == [["runtime", "delete", "A"], ["runtime", "delete", "B"]])
        #expect(fixture.shell.calls.values.first { $0.args.first == "runtime" }?.command
            == fixture.app.appendingPathComponent("Contents/Developer/usr/bin/simctl").path)
        #expect(fixture.logs.messages.contains("Deleted the simulator runtime iOS 27.2 (24B8117), 8.32 GB."))
        #expect(!FileManager.default.fileExists(atPath: fixture.app.path))
    }

    @Test
    func `declining keeps the runtimes and still uninstalls xcode`() async throws {
        let fixture = try Fixture(xcodes: xcodes, agreements: [true, false])

        try await fixture.core.uninstall("27.2", updateVersionList: true)

        #expect(fixture.prompt.agreed.values.count == 2)
        #expect(fixture.deletions.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.app.path))
    }

    @Test
    func `nothing is offered while another installed xcode uses the same runtimes`() async throws {
        let fixture = try Fixture(xcodes: xcodes, agreements: [true], keepsOther: true)

        try await fixture.core.uninstall("27.2", updateVersionList: true)

        #expect(fixture.prompt.agreed.values.count == 1)
        #expect(fixture.deletions.isEmpty)
    }

    @Test
    func `keep runtimes asks nothing about runtimes`() async throws {
        let fixture = try Fixture(xcodes: xcodes, agreements: [true])

        try await fixture.core.uninstall("27.2", updateVersionList: true, keepsRuntimes: true)

        #expect(fixture.prompt.agreed.values.count == 1)
        #expect(!fixture.shell.calls.values.contains { $0.args.first == "runtime" })
        #expect(!FileManager.default.fileExists(atPath: fixture.app.path))
    }

    @Test
    func `declining the xcode asks nothing about runtimes`() async throws {
        let fixture = try Fixture(xcodes: xcodes, agreements: [false])

        try await fixture.core.uninstall("27.2", updateVersionList: true)

        #expect(fixture.prompt.agreed.values.count == 1)
        #expect(!fixture.shell.calls.values.contains { $0.args.first == "runtime" })
        #expect(FileManager.default.fileExists(atPath: fixture.app.path))
    }

    @Test
    func `a runtime that cannot be deleted is a warning`() async throws {
        let fixture = try Fixture(xcodes: xcodes, agreements: [true, true], deleteFails: true)

        try await fixture.core.uninstall("27.2", updateVersionList: true)

        #expect(fixture.logs.messages
            .contains("Could not delete the simulator runtime iOS 27.2 (24B8117), 8.32 GB: simctl: runtime is in use"))
        #expect(!FileManager.default.fileExists(atPath: fixture.app.path))
    }
}

struct UninstallSelectionTests {
    private let xcodes = [
        Xcode.fixture("27.3", build: "27C47"),
        .fixture("27.4", build: "27D5", release: .beta(1)),
        .fixture("27.2", build: "27B60")
    ]

    private struct Fixture {
        let applications: TemporaryDirectory
        let caches: TemporaryDirectory
        let removed: URL
        let others: [URL]
        let logs = LogRecorder()
        let shell: FakeShell
        let prompt: FakePrompt
        let core: Core

        init(xcodes: [Xcode], others: [(String, String)], linked: Bool, selected: Bool, agreements: [Bool]) throws {
            applications = try TemporaryDirectory()
            caches = try TemporaryDirectory()
            let removed = try applications.fakeXcode(named: "Xcode_27.2.app", build: "27B60")
            self.removed = removed
            let applications = applications
            self.others = try others.map { try applications.fakeXcode(named: $0.0, build: $0.1) }
            if linked {
                try FileManager.default.createSymbolicLink(
                    at: applications.url.appendingPathComponent("Xcode.app"),
                    withDestinationURL: removed
                )
            }
            shell = .installedXcodes([removed] + self.others) { call in
                guard call.command == "xcode-select", call.args == ["-p"] else { return (0, "", "") }
                return selected ? (0, removed.appendingPathComponent("Contents/Developer").path + "\n", "") : (
                    0,
                    "/Library/Developer/CommandLineTools\n",
                    ""
                )
            }
            prompt = FakePrompt(agreements: agreements, passwords: ["sudo-password"])
            core = Core.test(
                logs: logs,
                cachesDirectory: caches.url,
                listXcodes: { xcodes },
                shell: shell,
                prompt: prompt,
                applicationsDirectory: applications.url
            )
        }

        var link: URL {
            applications.url.appendingPathComponent("Xcode.app")
        }
    }

    @Test
    func `removing the selected xcode offers the newest remaining release and switches to it`() async throws {
        let fixture = try Fixture(
            xcodes: xcodes,
            others: [("Xcode_27.3.app", "27C47"), ("Xcode_27.4_beta.app", "27D5")],
            linked: true,
            selected: true,
            agreements: [true, true]
        )
        let replacement = fixture.applications.url.appendingPathComponent("Xcode_27.3.app")

        try await fixture.core.uninstall("27.2", updateVersionList: true, keepsRuntimes: true)

        #expect(fixture.prompt.agreed.values.last == """
        Xcode 27.2 (27B60) was the selected Xcode (\(fixture.link.path) pointed to it and xcode-select used it). \
        Switch to Xcode 27.3 (27C47) at \(replacement.path)?
        """)
        #expect(fixture.shell.privilegedCalls.last?.command == "xcode-select")
        #expect(fixture.shell.privilegedCalls.last?.args == ["-s", replacement.path])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: fixture.link.path) == replacement.path)
        #expect(!FileManager.default.fileExists(atPath: fixture.removed.path))
    }

    @Test
    func `only the link is changed when xcode-select used another xcode`() async throws {
        let fixture = try Fixture(
            xcodes: xcodes,
            others: [("Xcode_27.3.app", "27C47")],
            linked: true,
            selected: false,
            agreements: [true, true]
        )
        let replacement = fixture.applications.url.appendingPathComponent("Xcode_27.3.app")

        try await fixture.core.uninstall("27.2", updateVersionList: true, keepsRuntimes: true)

        #expect(fixture.shell.privilegedCalls.isEmpty)
        #expect(fixture.prompt.secrets.values.isEmpty)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: fixture.link.path) == replacement.path)
    }

    @Test
    func `declining the switch warns with the switch command`() async throws {
        let fixture = try Fixture(
            xcodes: xcodes,
            others: [("Xcode_27.3.app", "27C47")],
            linked: false,
            selected: true,
            agreements: [true, false]
        )

        try await fixture.core.uninstall("27.2", updateVersionList: true, keepsRuntimes: true)

        #expect(fixture.shell.privilegedCalls.isEmpty)
        #expect(fixture.logs.messages.contains("No Xcode is selected now. Switch later with: xcinfo switch 27c47"))
    }

    @Test
    func `without another xcode the dead link is removed`() async throws {
        let fixture = try Fixture(xcodes: xcodes, others: [], linked: true, selected: true, agreements: [true])

        try await fixture.core.uninstall("27.2", updateVersionList: true, keepsRuntimes: true)

        #expect(fixture.prompt.agreed.values.count == 1)
        #expect(!FileManager.default.isSymbolicLink(atPath: fixture.link.path))
        #expect(fixture.logs.messages.contains { $0.contains("no other Xcode is installed. The link was removed.") })
    }

    @Test
    func `an xcode that was not selected asks nothing more`() async throws {
        let fixture = try Fixture(xcodes: xcodes, others: [("Xcode_27.3.app", "27C47")], linked: false, selected: false, agreements: [true])

        try await fixture.core.uninstall("27.2", updateVersionList: true, keepsRuntimes: true)

        #expect(fixture.prompt.agreed.values.count == 1)
        #expect(fixture.shell.privilegedCalls.isEmpty)
    }
}
