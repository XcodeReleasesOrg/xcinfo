import Dependencies
import Foundation
import OlympUs
import os
import XCIFoundation
@testable import xcinfoCore
import XcodeReleases

final class TemporaryDirectory: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("xcinfo-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String, contents: Data = Data()) throws -> URL {
        let fileURL = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try contents.write(to: fileURL)
        return fileURL
    }

    func directory(_ name: String) throws -> URL {
        let directoryURL = url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL
    }

    func fakeXcode(named name: String, build: String, shortVersion: String = "1.0") throws -> URL {
        let appURL = try directory(name)
        let contents = appURL.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let versionPlist = try PropertyListSerialization.data(
            fromPropertyList: ["ProductBuildVersion": build],
            format: .xml,
            options: 0
        )
        try versionPlist.write(to: contents.appendingPathComponent("version.plist"))
        let infoPlist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": shortVersion],
            format: .xml,
            options: 0
        )
        try infoPlist.write(to: contents.appendingPathComponent("Info.plist"))
        return appURL
    }
}

final class Recorder<Value: Sendable>: Sendable {
    private let storage: OSAllocatedUnfairLock<[Value]>

    init() {
        storage = OSAllocatedUnfairLock(initialState: [])
    }

    func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }

    var values: [Value] {
        storage.withLock { $0 }
    }
}

final class LogRecorder: Sendable {
    private let recorder = Recorder<OutputEvent>()

    func logger(isVerbose _: Bool = false) -> XCIFoundation.Logger {
        XCIFoundation.Logger { [recorder] in recorder.append($0) }
    }

    var events: [OutputEvent] {
        recorder.values
    }

    var messages: [String] {
        events.compactMap { event in
            switch event {
            case let .section(title), let .paragraph(title):
                "\n" + title
            case let .message(text, _), let .verbose(text):
                text
            case let .check(title, .running):
                "\(title)..."
            case let .check(title, .passed):
                "\(title) ✓"
            case let .check(title, .failed):
                "\(title) ✗"
            case .progress:
                nil
            }
        }
    }

    var progress: [OutputProgress] {
        events.compactMap { event in
            guard case let .progress(progress) = event else { return nil }
            return progress
        }
    }

    var text: String {
        messages.joined(separator: "\n")
    }
}

extension String {
    var strippingANSI: String {
        replacingOccurrences(
            of: "\u{1B}\\[[0-9;]*[A-Za-z]|\u{1B}\\]8;[^\u{1B}\u{07}]*(\u{1B}\\\\|\u{07})",
            with: "",
            options: .regularExpression
        )
    }
}

struct ShellCall: Sendable, Equatable {
    var command: String
    var args: [String]
    var password: String?
}

final class FakeShell: Sendable {
    typealias Handler = @Sendable (ShellCall) -> (exitStatus: Int32, stdout: String, stderr: String)

    let calls = Recorder<ShellCall>()
    private let handler: Handler
    private let isRoot: Bool

    init(isRoot: Bool = false, handler: @escaping Handler = { _ in (0, "", "") }) {
        self.isRoot = isRoot
        self.handler = handler
    }

    static func installedXcodes(_ urls: [URL], otherwise: @escaping Handler = { _ in (0, "", "") }) -> FakeShell {
        FakeShell { call in
            if call.command == "mdfind" {
                return (0, urls.map(\.path).joined(separator: "\n") + "\n", "")
            }
            return otherwise(call)
        }
    }

    var client: ProcessClient {
        ProcessClient(
            run: { [calls, handler] command, args in
                let call = ShellCall(command: command, args: args, password: nil)
                calls.append(call)
                let result = handler(call)
                return ProcessResult(exitStatus: result.exitStatus, stdout: result.stdout, stderr: result.stderr)
            },
            runPrivileged: { [calls, handler] command, password, args in
                let call = ShellCall(command: command, args: args, password: password)
                calls.append(call)
                let result = handler(call)
                return ProcessResult(exitStatus: result.exitStatus, stdout: result.stdout, stderr: result.stderr)
            },
            isRunningAsRoot: { [isRoot] in isRoot },
            isAppleSilicon: { true },
            stream: { [calls, handler] command, args in
                let call = ShellCall(command: command, args: args, password: nil)
                calls.append(call)
                let result = handler(call)
                return AsyncThrowingStream { continuation in
                    if !result.stdout.isEmpty {
                        continuation.yield(.output(Data(result.stdout.utf8)))
                    }
                    continuation.yield(.exit(result.exitStatus))
                    continuation.finish()
                }
            }
        )
    }

    var privilegedCalls: [ShellCall] {
        calls.values.filter { $0.password != nil }
    }
}

final class FakePrompt: Sendable {
    let asked = Recorder<String>()
    let chosen = Recorder<[String]>()
    let agreed = Recorder<String>()
    let lines = Recorder<String>()
    let secrets = Recorder<String>()

    private let answers: OSAllocatedUnfairLock<[String]>
    private let choiceIndices: OSAllocatedUnfairLock<[Int]>
    private let agreements: OSAllocatedUnfairLock<[Bool]>
    private let passwords: OSAllocatedUnfairLock<[String]>

    private let cancelsOnSecret: Bool

    convenience init(
        answers: [String] = [],
        choices: [Int] = [],
        agree: Bool = true,
        passwords: [String] = [],
        cancelsOnSecret: Bool = false
    ) {
        self.init(answers: answers, choices: choices, agreements: [agree], passwords: passwords, cancelsOnSecret: cancelsOnSecret)
    }

    init(answers: [String] = [], choices: [Int] = [], agreements: [Bool], passwords: [String] = [], cancelsOnSecret: Bool = false) {
        self.cancelsOnSecret = cancelsOnSecret
        self.answers = OSAllocatedUnfairLock(initialState: answers)
        choiceIndices = OSAllocatedUnfairLock(initialState: choices)
        self.agreements = OSAllocatedUnfairLock(initialState: agreements)
        self.passwords = OSAllocatedUnfairLock(initialState: passwords)
    }

    var client: PromptClient {
        PromptClient(
            ask: { [asked, answers] message, _, _ in
                asked.append(message)
                return answers.withLock { $0.isEmpty ? "" : $0.removeFirst() }
            },
            choose: { [chosen, choiceIndices] _, choices in
                chosen.append(choices.map(\.strippingANSI))
                return choiceIndices.withLock { $0.isEmpty ? 0 : $0.removeFirst() }
            },
            agree: { [agreed, agreements] message in
                agreed.append(message.strippingANSI)
                return agreements.withLock { $0.count > 1 ? $0.removeFirst() : $0.first ?? true }
            },
            readLine: { [lines, answers] prompt in
                lines.append(prompt)
                return answers.withLock { $0.isEmpty ? "" : $0.removeFirst() }
            },
            readSecret: { [secrets, passwords, cancelsOnSecret] prompt in
                secrets.append(prompt)
                if cancelsOnSecret {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return passwords.withLock { $0.isEmpty ? "" : $0.removeFirst() }
            }
        )
    }
}

extension Core {
    static func test(
        logs: LogRecorder,
        isVerbose: Bool = false,
        cachesDirectory: URL,
        listXcodes: (@Sendable () async throws -> [Xcode])? = nil,
        removeCookies: (@Sendable () -> Void)? = nil,
        accountName: (@Sendable () async throws -> String)? = nil,
        password: (@Sendable (String) async throws -> String)? = nil,
        cleanupCredentials: (@Sendable () async -> Bool)? = nil,
        store: (@Sendable (String) async throws -> Void)? = nil,
        authenticate: (@Sendable (String, @escaping @Sendable () async throws -> String) async throws -> Void)? = nil,
        downloadListing: DownloadListing? = nil,
        cleanupAuthentication: (@Sendable () async -> Bool)? = nil,
        download: (@Sendable (URL, URL, Bool, Int) async throws -> URL)? = nil,
        extract: (@Sendable (URL, URL, String?) async throws -> URL)? = nil,
        shell: FakeShell? = nil,
        isAppleSilicon: Bool? = nil,
        prompt: FakePrompt? = nil,
        promptClient: PromptClient? = nil,
        applicationsDirectory: URL,
        revealInFinder: (@Sendable (URL) -> Void)? = nil,
        launchServicesXcodes: [URL] = [],
        trashItem: (@Sendable (URL) throws -> URL?)? = nil
    ) -> Core {
        withDependencies {
            $0.logger = logs.logger(isVerbose: isVerbose)
            $0.fileSystem = FileSystemClient(
                cachesDirectory: { cachesDirectory },
                applicationsDirectory: { applicationsDirectory },
                temporaryDirectory: { _ in cachesDirectory },
                trashItem: trashItem ?? { url in
                    let trash = cachesDirectory.appendingPathComponent("Trash")
                    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                    let trashed = trash.appendingPathComponent(url.lastPathComponent)
                    try FileManager.default.moveItem(at: url, to: trashed)
                    return trashed
                },
                removeItem: { try FileManager.default.removeItem(at: $0) }
            )
            $0.workspace.applicationURLs = { _ in launchServicesXcodes }
            if let listXcodes {
                $0.xcodeReleases.listXcodes = listXcodes
            }
            if let removeCookies {
                $0.xcodeReleases.removeCookies = removeCookies
            }
            if let accountName {
                $0.credentials.accountName = accountName
            }
            if let password {
                $0.credentials.password = password
            }
            if let cleanupCredentials {
                $0.credentials.removeAll = cleanupCredentials
            }
            if let store {
                $0.credentials.store = store
            }
            if let authenticate {
                $0.authentication.authenticate = { accountName, password in
                    try await authenticate(accountName, password)
                    return downloadListing
                }
            }
            if let cleanupAuthentication {
                $0.authentication.cleanup = cleanupAuthentication
            }
            if let download {
                $0.downloads.download = download
            }
            if let extract {
                $0.extraction.extract = extract
            }
            if let shell {
                $0.processes = shell.client
            }
            if let isAppleSilicon {
                $0.processes.isAppleSilicon = { isAppleSilicon }
            }
            if let prompt {
                $0.prompt = prompt.client
            }
            if let promptClient {
                $0.prompt = promptClient
            }
            if let revealInFinder {
                $0.workspace.revealInFinder = { revealInFinder($0) }
            }
        } operation: {
            Core()
        }
    }
}

extension Xcode {
    static func fixture(
        _ number: String,
        name: String = "Xcode",
        build: String,
        release: Release = .release,
        date: Date = Date(),
        requires: String = "13.0",
        download: String? = "https://download.example.invalid/Xcode.xip",
        notes: String? = nil,
        sdks: [SDK]? = nil,
        compilers: [Compiler]? = nil,
        sha1: String? = nil,
        size: Int? = nil,
        architectures: [Architecture]? = nil,
        aea: String? = nil,
        aeaSHA1: String? = nil,
        aeaSize: Int? = nil
    ) -> Xcode {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let archives = [
            download.map { Link.archive($0, sha1: sha1, size: size, architectures: architectures) },
            aea.map { Link.archive($0, sha1: aeaSHA1, size: aeaSize, architectures: architectures) }
        ].compactMap(\.self)
        let releaseNotes = notes
            .map { Link(url: URL(string: $0)!, architectures: nil, sizeInBytes: nil, checksums: nil, kind: .releaseNotes) }
        let links = archives + [releaseNotes].compactMap(\.self)
        return Xcode(
            name: name,
            version: Version(number: number, build: build),
            releaseKind: release.releaseKind!,
            releaseDate: ReleaseDate(year: components.year!, month: components.month!, day: components.day!),
            supportedOSRange: VersionRange(minimum: Version(number: requires), maximum: nil),
            sdks: sdks,
            compilers: compilers,
            links: links.isEmpty ? nil : links,
            isCurrent: false
        )
    }
}

extension Link {
    static func archive(_ url: String, sha1: String? = nil, size: Int? = nil, architectures: [Architecture]? = nil) -> Link {
        Link(
            url: URL(string: url)!,
            architectures: architectures,
            sizeInBytes: size,
            checksums: sha1.map { [.sha1: $0] },
            kind: .xcode
        )
    }
}

extension Date {
    static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
    }

    static func monthsAgo(_ months: Int) -> Date {
        Calendar.current.date(byAdding: .month, value: -months, to: Date())!
    }
}

extension Data {
    static let xipMagic = Data("xar!".utf8)
}
