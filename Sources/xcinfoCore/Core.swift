//
//  Copyright © 2022 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Dependencies
import Foundation
import OlympUs
import XCIFoundation
import XcodeReleases

public enum CoreError: LocalizedError, Sendable {
    case authenticationFailed
    case signInFailed(String)
    case downloadFailed(String)
    case versionNotFound(XcodeVersion)
    case invalidDownloadURL
    case extractionFailed(Error)
    case unsupportedFile(String)
    case installationFailed
    case gatekeeperVerificationFailed(URL)
    case codesignVerificationFailed(URL)
    case incorrectSuperUserPassword
    case uninstallationFailed(String)
    case invalidExtractionOutputURL(URL)
    case noInstalledXcode(String?)
    case checksumMismatch(file: URL, expected: String, actual: String)
    case sizeMismatch(file: URL, expected: Int, actual: Int)
    case versionRequired
    case destinationExists(URL, reason: String)
    case archiveFormatNotOffered(ArchiveFormat, offered: [String])
    case unknownArchiveVersion(String?)
    case runtimesNeedNewerXcode(String)
    case runtimesFailed([String])

    public var errorDescription: String? {
        switch self {
        case .authenticationFailed:
            "Authentication with Apple failed."
        case let .signInFailed(reason):
            reason
        case let .downloadFailed(description), let .uninstallationFailed(description):
            description
        case .invalidDownloadURL:
            "Invalid download url"
        case let .versionNotFound(version):
            "No Xcode found for given version '\(version)'."
        case let .extractionFailed(error):
            error.localizedDescription
        case let .unsupportedFile(name):
            "\(name) is not a .xip or .aea archive."
        case .installationFailed:
            "Xcode could not be installed."
        case let .gatekeeperVerificationFailed(url):
            "Gatekeeper could not verify Xcode at \(url.path)"
        case let .codesignVerificationFailed(url):
            "Code sign could not verify Xcode at \(url.path)"
        case .incorrectSuperUserPassword:
            "The administrator password was rejected three times."
        case let .invalidExtractionOutputURL(output):
            "Failed to access output directory at \(output.path)."
        case let .archiveFormatNotOffered(format, offered):
            "Apple does not offer this version as .\(format.rawValue)\(offered.isEmpty ? "." : ", only as \(offered.joined(separator: ", ")).") Run the command without --archive-format to take what is offered."
        case let .destinationExists(url, reason):
            "\(url.path) already exists, and \(reason). Move or delete it, or run the command again with --overwrite to move it to the Trash and download anew."
        case let .noInstalledXcode(version):
            version.map { "No installed Xcode matches '\($0)'. Run xcinfo installed to see the installed versions." } ?? "No installed Xcode was found."
        case .versionRequired:
            "Give an Xcode version, or an archive with --archive-path."
        case let .runtimesNeedNewerXcode(name):
            "xcinfo installs simulator runtimes only for Xcode 26 or later, and Xcode \(name) is older. Install them in Xcode's Settings > Components instead."
        case let .runtimesFailed(platforms):
            "The \(platforms.joined(separator: ", ")) simulator runtime could not be installed."
        case let .unknownArchiveVersion(build):
            "The archive contains \(build.map { "Xcode build \($0)" } ?? "no readable Xcode version"), which xcodereleases.com does not list. Run install again with the version."
        case let .checksumMismatch(file, expected, actual):
            """
            The archive at \(file.path) is corrupt: its SHA-1 is \(actual), but xcodereleases.com lists \(expected).
            The file was kept. Delete it and run the command again to download it anew, or pass --no-verify to skip the check.
            """
        case let .sizeMismatch(file, expected, actual):
            """
            The archive at \(file.path) is incomplete or corrupt: it has \(actual) bytes, but xcodereleases.com lists \(expected).
            The file was kept. Delete it and run the command again to download it anew, or pass --no-verify to skip the check.
            """
        }
    }
}

public struct Core: Sendable {
    public enum ListFilter: CaseIterable, Sendable {
        case onlyGM
        case onlyReleases
    }

    public struct VersionOptions: Sendable {
        public init(version: XcodeVersion) {
            self.version = version
        }

        public var version: XcodeVersion
    }

    public struct DownloadOptions: Sendable {
        public static let defaultConnections = 8
        public static let connectionRange = 1 ... 16

        public init(
            destination: URL,
            disableSleep: Bool,
            verifiesChecksum: Bool = true,
            archiveFormat: ArchiveFormat? = nil,
            overwritesExistingFile: Bool = false,
            architecture: XcodeArchitecture? = nil,
            connections: Int = DownloadOptions.defaultConnections
        ) {
            self.connections = connections
            self.architecture = architecture
            self.overwritesExistingFile = overwritesExistingFile
            self.destination = destination
            self.disableSleep = disableSleep
            self.verifiesChecksum = verifiesChecksum
            self.archiveFormat = archiveFormat
        }

        public var archiveFormat: ArchiveFormat?
        public var overwritesExistingFile: Bool
        public var architecture: XcodeArchitecture?
        public var connections: Int

        public var destination: URL
        public var disableSleep: Bool
        public var verifiesChecksum: Bool
    }

    public struct ExtractionOptions: Sendable {
        public init(destination: URL) {
            self.destination = destination
        }

        public var destination: URL
    }

    public struct InstallationOptions: Sendable {
        public init(
            version: XcodeVersion?,
            archiveFile: URL?,
            downloadOptions: Core.DownloadOptions,
            extractionOptions: Core.ExtractionOptions,
            skipSymlinkCreation: Bool = false,
            skipXcodeSelection: Bool = false,
            shouldPreserveArchive: Bool = false,
            runtimes: [SimulatorPlatform] = []
        ) {
            self.version = version
            self.archiveFile = archiveFile
            self.downloadOptions = downloadOptions
            self.extractionOptions = extractionOptions
            self.skipSymlinkCreation = skipSymlinkCreation
            self.skipXcodeSelection = skipXcodeSelection
            self.shouldPreserveArchive = shouldPreserveArchive
            self.runtimes = runtimes
        }

        public var version: XcodeVersion?
        public var archiveFile: URL?
        public var downloadOptions: DownloadOptions
        public var extractionOptions: ExtractionOptions
        public var skipSymlinkCreation = false
        public var skipXcodeSelection = false
        public var shouldPreserveArchive = true
        public var runtimes: [SimulatorPlatform] = []
    }

    @Dependency(\.logger) var logger
    @Dependency(\.xcodeReleases) private var xcodeReleases
    @Dependency(\.credentials) private var credentials
    @Dependency(\.authentication) private var authentication
    @Dependency(\.downloads) private var downloads
    @Dependency(\.extraction) private var extraction
    @Dependency(\.processes) var processes
    @Dependency(\.prompt) var prompt
    @Dependency(\.fileSystem) var fileSystem
    @Dependency(\.workspace) private var workspace

    var signingTrust: AEASigningTrust = .apple

    public init() {}

    public func info(version: XcodeVersion, shouldUpdate: Bool) async throws -> Xcode {
        try await identifyVersion(version, updateVersionList: shouldUpdate, question: "Please choose a version:")
    }

    public func installedXcodes(shouldUpdate: Bool) async throws -> [XcodeApplication] {
        let knownXcodes: [Xcode] = try await list(shouldUpdate: shouldUpdate)
        return try await installedXcodes(knownVersions: knownXcodes)
    }

    public func list(shouldUpdate: Bool, showAllVersions: Bool, filter: ListFilter?) async throws -> XcodeList {
        let xcodes: [Xcode] = try await list(shouldUpdate: shouldUpdate)
        return try await xcodeList(xcodes, showAllVersions: showAllVersions, filter: filter)
    }

    @discardableResult
    public func download(
        version: XcodeVersion,
        options: DownloadOptions,
        updateVersionList: Bool
    ) async throws -> (Xcode, URL) {
        try await download(
            version: version,
            options: options,
            updateVersionList: updateVersionList,
            question: "Please choose the version to download:"
        )
    }

    private func download(
        version: XcodeVersion,
        options: DownloadOptions,
        updateVersionList: Bool,
        question: String,
        runtimes: [SimulatorPlatform] = []
    ) async throws -> (Xcode, URL) {
        let xcode = try await identifyVersion(
            version,
            updateVersionList: updateVersionList,
            question: question,
            variant: .automatic(options.architecture)
        )
        try checkRuntimeSupport(of: xcode, runtimes: runtimes)

        guard let listed = xcode.download?.url else {
            throw CoreError.invalidDownloadURL
        }

        logger.beginSection("Sign in to Apple Developer")
        let listing = try await authenticate(accountName: credentials.accountName())

        logger.beginSection("Downloading")
        let source = try DownloadSource(
            listed: xcode.downloadLinks,
            offered: listing?.archiveURLs(inFolderOf: listed, named: "Xcode \(xcode.displayVersion)"),
            format: options.archiveFormat
        )
        if let note = source.note {
            logger.log(note)
        }
        for link in source.candidates {
            if let existing = try await reusableDownload(
                at: options.destination.appendingPathComponent(link.url.lastPathComponent),
                link: link,
                options: options
            ) {
                return (xcode, existing)
            }
        }
        do {
            let (link, downloadURL) = try await download(source, options: options)
            logger.success("Downloaded to \(downloadURL.path)")
            let verifiedLink = link.archiveFormat == ArchiveFormat(contentsOf: downloadURL) ? link : xcode.downloadLink(for: downloadURL)
            if options.verifiesChecksum, let mismatch = try await checksumMismatch(of: downloadURL, link: verifiedLink) {
                throw mismatch
            }
            return (xcode, downloadURL)
        } catch let error as XCAPIError {
            throw CoreError.downloadFailed(error.description)
        }
    }

    private func download(_ source: DownloadSource, options: DownloadOptions) async throws -> (Link, URL) {
        var remaining = source.candidates[...]
        while let link = remaining.popFirst() {
            do {
                let url = try await downloads.download(link.url, options.destination, options.disableSleep, options.connections)
                return (link, url)
            } catch let error as XCAPIError where error.allowsFallback {
                guard let next = remaining.first else { throw error }
                logger
                    .warn(
                        "The download of \(link.url.lastPathComponent) failed (\(error.description)). Trying \(next.url.lastPathComponent) instead."
                    )
            }
        }
        throw CoreError.invalidDownloadURL
    }

    /// Signs in to Apple ahead of a download and stores the Apple ID and the session in the Keychain item,
    /// so that later `download` and `install` runs reuse the session without asking for the password.
    @discardableResult
    public func signIn(appleID: String? = nil) async throws -> String {
        logger.beginSection("Sign in to Apple Developer")
        let accountName = if let appleID {
            appleID
        } else {
            try await credentials.accountName()
        }
        try await authenticate(accountName: accountName)
        do {
            try await credentials.store(accountName)
        } catch {
            logger.warn("Signed in, but the Apple ID could not be saved in the Keychain item 'xcinfo' (\(error)).")
        }
        logger.success("Signed in as \(accountName).")
        logger
            .log(
                "The Apple session is stored in the Keychain item 'xcinfo'. download and install reuse it without asking for the password until Apple ends it."
            )
        return accountName
    }

    @discardableResult
    private func authenticate(accountName: String) async throws -> DownloadListing? {
        do {
            return try await authentication.authenticate(accountName) { [credentials] in
                try await credentials.password(accountName)
            }
        } catch let error as CredentialsError {
            throw error
        } catch let error as PromptUnavailable {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as OlympUsError {
            throw CoreError.signInFailed(error.description)
        } catch {
            throw CoreError.authenticationFailed
        }
    }

    private enum ExistingDownload {
        case valid(String)
        case unusable(String)
    }

    private func reusableDownload(at file: URL, link: Link, options: DownloadOptions) async throws -> URL? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        logger
            .log("\(file.lastPathComponent) is already in \(file.deletingLastPathComponent().path). Checking it before downloading again.")
        switch try await check(existing: file, link: link) {
        case let .valid(reason):
            logger.success("Using the existing \(file.path) (\(reason)).")
            return file
        case let .unusable(reason):
            var replaces = options.overwritesExistingFile
            if !replaces {
                do {
                    replaces = try await prompt.agree("\(file.path) exists, but \(reason). Move it to the Trash and download it anew?")
                } catch is PromptUnavailable {
                    replaces = false
                }
            }
            guard replaces else { throw CoreError.destinationExists(file, reason: reason) }
            let trashed = try fileSystem.trashItem(file)
            logger.log("Moved the existing file to the Trash\(trashed.map { ": \($0.path)" } ?? ".")")
            return nil
        }
    }

    private func check(existing file: URL, link: Link) async throws -> ExistingDownload {
        let format = ArchiveFormat(contentsOf: file)
        guard let format else {
            return .unusable("it is not a .xip or .aea archive")
        }
        if let expected = link.sizeInBytes, let actual = file.fileSize, actual != expected {
            return .unusable("its size (\(actual) bytes) does not match xcodereleases.com (\(expected) bytes)")
        }
        if let expected = link.sha1, !expected.isEmpty {
            let actual = try await ArchiveChecksum(url: file).sha1(logger: logger)
            return actual == expected ? .valid("SHA-1 matches xcodereleases.com") : .unusable("its SHA-1 does not match xcodereleases.com")
        }
        switch format {
        case .xip:
            return .unusable("xcodereleases.com has no checksum to check it against")
        case .aea:
            do {
                try await verifySignature(of: file)
                return .valid("Apple signature checked")
            } catch let error as AEAError {
                return .unusable("its signature could not be checked: \(error.localizedDescription)")
            }
        }
    }

    private func verifySignature(of file: URL) async throws {
        let (progressUpdates, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let trust = signingTrust
        async let check: Void = {
            defer { continuation.finish() }
            try AEASignatureCheck(source: file, trust: trust).run { continuation.yield($0) }
        }()
        var milestones = ProgressMilestones()
        for await progress in progressUpdates {
            logger.progress(OutputProgress(title: "Verifying", fraction: min(progress, 0.999), isMilestone: milestones.reached(progress)))
        }
        try await check
        logger.progress(OutputProgress(title: "Verifying", fraction: 1, detail: "signature checked", isFinished: true))
    }

    private func checksumMismatch(of archive: URL, xcode: Xcode) async throws -> CoreError? {
        try await checksumMismatch(of: archive, link: xcode.downloadLink(for: archive))
    }

    private func checksumMismatch(of archive: URL, link: Link?) async throws -> CoreError? {
        if let expected = link?.sizeInBytes, let actual = archive.fileSize, actual != expected {
            return CoreError.sizeMismatch(file: archive, expected: expected, actual: actual)
        }
        guard let expected = link?.sha1, !expected.isEmpty else {
            if ArchiveFormat(contentsOf: archive) == .aea {
                logger
                    .log(
                        "xcodereleases.com lists no SHA-1 for this .aea archive. Its Apple signature is checked during extraction instead."
                    )
            } else {
                logger.verbose("xcodereleases.com has no checksum for \(archive.lastPathComponent); skipping the SHA-1 check.")
            }
            return nil
        }
        let actual = try await ArchiveChecksum(url: archive).sha1(logger: logger)
        guard actual != expected else {
            logger.verbose("SHA-1 \(actual) matches xcodereleases.com.")
            return nil
        }
        return CoreError.checksumMismatch(file: archive, expected: expected, actual: actual)
    }

    @discardableResult
    public func install(options: InstallationOptions, updateVersionList: Bool) async throws -> XcodeApplication {
        typealias DownloadResult = (xcode: Xcode, url: URL)

        let downloadResult: DownloadResult

        guard let version = options.version else {
            guard let archive = options.archiveFile else { throw CoreError.versionRequired }
            return try await installIdentifyingArchive(archive, options: options, updateVersionList: updateVersionList)
        }

        if let url = options.archiveFile {
            let xcode = try await identifyVersion(
                version,
                updateVersionList: updateVersionList,
                question: "Please choose the version to install:",
                variant: .automatic(options.downloadOptions.architecture)
            )
            try checkRuntimeSupport(of: xcode, runtimes: options.runtimes)
            if options.downloadOptions.verifiesChecksum, let mismatch = try await checksumMismatch(of: url, xcode: xcode) {
                logger.warn(mismatch.localizedDescription)
                guard try await prompt.agree("Install from this archive anyway?") else {
                    throw mismatch
                }
            }
            downloadResult = (xcode, url)
        } else {
            downloadResult = try await download(
                version: version,
                options: options.downloadOptions,
                updateVersionList: updateVersionList,
                question: "Please choose the version to install:",
                runtimes: options.runtimes
            )
        }

        let applicationURL = try await extractArchive(
            source: downloadResult.url,
            options: options.extractionOptions,
            xcode: downloadResult.xcode
        )

        if !options.shouldPreserveArchive, options.archiveFile == nil {
            try deleteDownload(at: downloadResult.url)
        }

        if let build = applicationURL.xcodeBuild, let expected = downloadResult.xcode.version.build, build != expected {
            logger
                .warn(
                    "The archive contains Xcode build \(build), not \(expected) as requested. xcinfo continues with Xcode \(downloadResult.xcode.displayName)."
                )
        }

        let app = XcodeApplication(url: applicationURL, xcode: downloadResult.xcode)
        try await installXcode(app, options: options)
        return app
    }

    private func installIdentifyingArchive(
        _ archive: URL,
        options: InstallationOptions,
        updateVersionList: Bool
    ) async throws -> XcodeApplication {
        let knownVersions = try await list(shouldUpdate: updateVersionList)
        let destination = options.extractionOptions.destination
        let extracted = try await extractArchive(
            source: archive,
            options: options.extractionOptions,
            appFilename: ".xcinfo-\(UUID().uuidString).app"
        )
        let build = extracted.xcodeBuild
        guard let xcode = knownVersions.first(where: { $0.version.build == build }) else {
            try? FileManager.default.removeItem(at: extracted)
            throw CoreError.unknownArchiveVersion(build)
        }
        logger.log("The archive contains Xcode \(xcode.displayName).")
        do {
            try checkRuntimeSupport(of: xcode, runtimes: options.runtimes)
        } catch {
            try? FileManager.default.removeItem(at: extracted)
            throw error
        }
        if options.downloadOptions.verifiesChecksum, let mismatch = try await checksumMismatch(of: archive, xcode: xcode) {
            logger.warn(mismatch.localizedDescription)
            guard try await prompt.agree("Install from this archive anyway?") else {
                try? FileManager.default.removeItem(at: extracted)
                throw mismatch
            }
        }
        let applicationURL = destination.appendingPathComponent(xcode.filename(in: destination))
        do {
            try FileManager.default.moveItem(at: extracted, to: applicationURL)
        } catch {
            throw CoreError.extractionFailed(error)
        }
        logger.log("Renamed the extracted app to \(applicationURL.lastPathComponent).")

        let app = XcodeApplication(url: applicationURL, xcode: xcode)
        try await installXcode(app, options: options)
        return app
    }

    public struct SwitchOptions: Sendable {
        public init(skipSymlinkCreation: Bool = false, skipXcodeSelection: Bool = false) {
            self.skipSymlinkCreation = skipSymlinkCreation
            self.skipXcodeSelection = skipXcodeSelection
        }

        public var skipSymlinkCreation: Bool
        public var skipXcodeSelection: Bool
    }

    @discardableResult
    public func switchXcode(to version: String?, options: SwitchOptions, updateVersionList: Bool) async throws -> XcodeApplication {
        let knownVersions = try await list(shouldUpdate: updateVersionList)
        let xcodes = try await findInstalledXcodes(for: version, knownVersions: knownVersions).sortedNewestFirst()
        guard !xcodes.isEmpty else {
            throw CoreError.noInstalledXcode(version)
        }
        let selected: XcodeApplication
        if xcodes.count > 1 {
            let width = xcodes.map(\.xcode.displayName.count).max() ?? 0
            let choices = xcodes.map { "\($0.xcode.displayName.paddedWithSpaces(to: width)) – \($0.url.path)" }
            selected = try await xcodes[prompt.choose("Please choose the Xcode to switch to: ", choices)]
        } else {
            selected = xcodes[0]
        }
        try await switchXcode(to: selected, options: options)
        return selected
    }

    public func switchXcode(to application: XcodeApplication, options: SwitchOptions) async throws {
        logger.beginSection("Switching to Xcode \(application.xcode.displayName)")
        let symlinkURL = fileSystem.applicationsDirectory().appendingPathComponent("Xcode.app")
        if options.skipXcodeSelection {
            logger.verbose("Leaving the xcode-select selection unchanged.")
        } else {
            do {
                let password = try await getPassword(reason: "Selecting Xcode needs administrator rights (sudo) to run xcode-select.")
                try await selectXcode(at: application.url, password: password)
            } catch {
                logger.log("Nothing was changed.")
                throw error
            }
        }
        if options.skipSymlinkCreation {
            logger.verbose("Leaving \(symlinkURL.path) unchanged.")
        } else if application.url.standardizedFileURL == symlinkURL.standardizedFileURL {
            logger.log("\(symlinkURL.path) is this Xcode itself, so there is no link to change.")
        } else {
            do {
                try await createSymbolicLink(to: application.url)
            } catch {
                logger.verbose("The link could not be created: \(error.localizedDescription)")
                if !options.skipXcodeSelection {
                    logger.warn("xcode-select now uses \(application.url.path), but \(symlinkURL.path) was not changed.")
                }
                throw error as? CoreError ?? CoreError.installationFailed
            }
        }
        logger.success("Switched to Xcode \(application.xcode.displayName) at \(application.url.path).")
    }

    @discardableResult
    public func uninstall(
        _ version: String?,
        updateVersionList: Bool,
        deletePermanently: Bool = false,
        keepsRuntimes: Bool = false
    ) async throws -> XcodeApplication? {
        let knownVersions: [Xcode] = try await list(shouldUpdate: updateVersionList)
        guard !knownVersions.isEmpty else {
            throw CoreError.uninstallationFailed("No Xcode releases found.")
        }

        let xcodes: [XcodeApplication] = try await findInstalledXcodes(for: version, knownVersions: knownVersions).sortedNewestFirst()

        guard !xcodes.isEmpty else {
            throw CoreError.uninstallationFailed("No matching Xcode version found.")
        }

        let selected: XcodeApplication
        if xcodes.count > 1 {
            let listFormatter = ListFormatter()
            listFormatter.locale = Locale(identifier: "en_US")
            logger.verbose("Found: \(listFormatter.string(from: xcodes.map { $0.xcode.description })!)")

            let longestXcodeNameLength = xcodes.map(\.xcode.displayName.count).max() ?? 0
            let choices = xcodes.map { xcodeApp in
                "\(xcodeApp.xcode.displayName.paddedWithSpaces(to: longestXcodeNameLength)) – \(xcodeApp.url.path)"
            }
            selected = try await xcodes[prompt.choose("Please choose the version you want to uninstall: ", choices)]
        } else {
            selected = xcodes[0]
        }

        let question = deletePermanently
            ? "Permanently delete Xcode \(selected.xcode.displayName) at \(selected.url.path)? This cannot be undone."
            : "Move Xcode \(selected.xcode.displayName) at \(selected.url.path) to the Trash?"
        guard try await prompt.agree(question) else {
            logger.log("Nothing was uninstalled.")
            return nil
        }
        let others = try await installedXcodes(knownVersions: knownVersions)
            .filter { $0.url.resolvingSymlinksInPath() != selected.url.resolvingSymlinksInPath() }
        let selection = await selectionState(of: selected)
        let runtimes = keepsRuntimes ? [] : await runtimesToOffer(for: selected, keepingFor: others)
        if !runtimes.isEmpty {
            let list = runtimes.map { "  \($0.description)" }.joined(separator: "\n")
            let deletesRuntimes = try await prompt.agree("""
            These simulator runtimes belong to Xcode \(selected.xcode.displayName) and no other installed Xcode:
            \(list)
            Delete them too?
            """)
            if deletesRuntimes {
                await deleteRuntimes(runtimes, with: selected)
            }
        }
        if deletePermanently {
            do {
                try fileSystem.removeItem(selected.url)
            } catch {
                throw CoreError.uninstallationFailed("Could not delete \(selected.url.path): \(error.localizedDescription)")
            }
            logger.success("Deleted Xcode \(selected.xcode.description) at \(selected.url.path).")
            await replaceSelection(selection, of: selected, with: others)
            return selected
        }
        let trashedURL: URL?
        do {
            trashedURL = try fileSystem.trashItem(selected.url)
        } catch {
            throw CoreError.uninstallationFailed("""
            Could not move \(selected.url.path) to the Trash: \(error.localizedDescription)
            Nothing was deleted. Run the command again with --delete-permanently to delete it without the Trash.
            """)
        }
        logger.success("Moved Xcode \(selected.xcode.description) to the Trash\(trashedURL.map { ": \($0.path)" } ?? ".")")
        await replaceSelection(selection, of: selected, with: others)
        return selected
    }

    @discardableResult
    public func extractArchive(
        source: URL,
        options: ExtractionOptions,
        xcode: Xcode? = nil
    ) async throws -> URL {
        try await extractArchive(source: source, options: options, appFilename: xcode?.filename(in: options.destination))
    }

    private func extractArchive(source: URL, options: ExtractionOptions, appFilename: String?) async throws -> URL {
        logger.beginSection("Extracting")

        guard let format = ArchiveFormat(contentsOf: source) else {
            throw CoreError.unsupportedFile(source.lastPathComponent)
        }
        logger.verbose("\(source.lastPathComponent) is a .\(format.rawValue) archive.")

        let start = ContinuousClock.now
        defer {
            logger.verbose("Extraction time: \(start.duration(to: .now).englishDescription)")
        }

        do {
            let destinationURL = try await extraction.extract(
                source,
                options.destination,
                appFilename
            )
            logger.success("Extracted to \(destinationURL.path)")
            return destinationURL
        } catch {
            throw CoreError.extractionFailed(error)
        }
    }

    public func cleanup() async {
        logger.beginSection("Cleanup")
        let removedAccount = await credentials.removeAll()
        let removedSession = await authentication.cleanup()
        xcodeReleases.removeCookies()

        switch (removedAccount, removedSession) {
        case (true, true):
            logger.success("Deleted the Keychain item 'xcinfo' with the Apple ID and the Apple session.")
        case (true, false):
            logger.success("Deleted the Apple ID from the Keychain item 'xcinfo'.")
        case (false, true):
            logger.success("Deleted the Apple session from the Keychain item 'xcinfo'.")
        case (false, false):
            logger.log("No Apple ID or Apple session was stored.")
        }
        logger.log("Removed Apple cookies left by older versions, if there were any.")
        logger.log("Downloaded archives, saved download progress and the cached list of Xcode versions were kept.")
    }
}

public struct XcodeList: Sendable {
    public var listed: [Xcode]
    public var installed: [Xcode]
    public var notInstallable: [Xcode]

    public var isEmpty: Bool {
        listed.isEmpty && installed.isEmpty && notInstallable.isEmpty
    }
}

extension Core {
    private enum VariantChoice {
        case ask
        case automatic(XcodeArchitecture?)
    }

    private func identifyVersion(
        _ version: XcodeVersion,
        updateVersionList: Bool,
        question: String,
        variant: VariantChoice = .ask
    ) async throws -> Xcode {
        logger.beginSection("Identifying")
        var availableXcodes = try await findXcodes(for: version, shouldUpdate: updateVersionList)
        if case let .automatic(requested) = variant {
            availableXcodes = choosingVariant(of: availableXcodes, requested: requested)
        }

        guard
            let xcode = try await chooseXcode(
                version: version,
                from: availableXcodes,
                prompt: question + " "
            )
        else {
            throw CoreError.versionNotFound(version)
        }
        return xcode
    }

    private func installXcode(_ xcode: XcodeApplication, options: InstallationOptions) async throws {
        do {
            try await setUp(xcode, options: options)
        } catch {
            logger
                .warn(
                    "Xcode \(xcode.xcode.displayName) is at \(xcode.url.path), but its setup (license, components, selection) did not finish. Move it to the Trash, or open it once to finish the setup."
                )
            throw error
        }

        _ = try await downloadRuntimes(options.runtimes, for: xcode, architecture: options.downloadOptions.architecture)
    }

    private func checkRuntimeSupport(of xcode: Xcode, runtimes: [SimulatorPlatform]) throws {
        guard !runtimes.isEmpty, !xcode.supportsRuntimeDownloads else { return }
        throw CoreError.runtimesNeedNewerXcode(xcode.displayName)
    }

    /// Downloads and installs simulator runtimes for an installed Xcode 26 or later with `xcodebuild -downloadPlatform`.
    @discardableResult
    public func installRuntimes(
        _ platforms: [SimulatorPlatform],
        forInstalled version: String?,
        architecture: XcodeArchitecture?,
        updateVersionList: Bool
    ) async throws -> XcodeApplication {
        let knownVersions = try await list(shouldUpdate: updateVersionList)
        let xcodes = try await findInstalledXcodes(for: version, knownVersions: knownVersions).sortedNewestFirst()
        guard !xcodes.isEmpty else {
            throw CoreError.noInstalledXcode(version)
        }
        let selected: XcodeApplication
        if xcodes.count > 1 {
            let width = xcodes.map(\.xcode.displayName.count).max() ?? 0
            let choices = xcodes.map { "\($0.xcode.displayName.paddedWithSpaces(to: width)) – \($0.url.path)" }
            selected = try await xcodes[prompt.choose("Please choose the Xcode to install simulator runtimes for: ", choices)]
        } else {
            selected = xcodes[0]
        }
        try await installRuntimes(platforms, for: selected, architecture: architecture)
        return selected
    }

    private func setUp(_ xcode: XcodeApplication, options: InstallationOptions) async throws {
        logger.beginSection("Installing")

        try await verify(xcode)

        let password = try await getPassword()

        try await enableDeveloperMode(password: password)
        try await approveLicense(password: password, url: xcode.url)
        try await installComponents(password: password, url: xcode.url)

        if !options.skipSymlinkCreation {
            try await createSymbolicLink(to: xcode.url)
        }

        if !options.skipXcodeSelection {
            try await selectXcode(at: xcode.url, password: password)
        }

        logger.success("Installed Xcode to \(xcode.url.path)")
        await workspace.revealInFinder(xcode.url)
    }

    private func check(_ title: String, failure: CoreError = .installationFailed, _ step: () async throws -> Bool) async throws {
        logger.check(title, .running)
        guard try await step() else {
            logger.check(title, .failed)
            throw failure
        }
        logger.check(title, .passed)
    }

    private func enableDeveloperMode(password: String) async throws {
        try await check("Enabling Developer Mode") {
            let devToolsSecurity = try await processes.runPrivileged("/usr/sbin/DevToolsSecurity", password, ["-enable"])
            guard devToolsSecurity.exitStatus == EXIT_SUCCESS else { return false }
            let groups = try await processes.runPrivileged(
                "/usr/sbin/dseditgroup",
                password,
                ["-o", "edit", "-t", "group", "-a", "staff", "_developer"]
            )
            return groups.exitStatus == EXIT_SUCCESS
        }
    }

    private func approveLicense(password: String, url: URL) async throws {
        try await check("Approving License") {
            try await processes.runPrivileged("\(url.path)/Contents/Developer/usr/bin/xcodebuild", password, ["-license", "accept"])
                .exitStatus == EXIT_SUCCESS
        }
    }

    private func installComponents(password: String, url: URL) async throws {
        try await check("Installing additional components") {
            try await processes.runPrivileged("\(url.path)/Contents/Developer/usr/bin/xcodebuild", password, ["-runFirstLaunch"])
                .exitStatus == EXIT_SUCCESS
        }
    }

    private func createSymbolicLink(to destination: URL) async throws {
        let applicationsDirectory = fileSystem.applicationsDirectory()
        let symlinkURL = applicationsDirectory.appendingPathComponent("Xcode.app")
        let fileManager = FileManager.default

        if fileManager.isSymbolicLink(atPath: symlinkURL.path) {
            logger.verbose("Symbolic link at \(symlinkURL.path) found. Removing it...")
            try? fileManager.removeItem(at: symlinkURL)
        } else if fileManager.fileExists(atPath: symlinkURL.path) {
            let knownXcodes = try await list(shouldUpdate: false)
            let installed = try await installedXcodes(knownVersions: knownXcodes)

            if let xcodeApp = installed.first(where: { $0.url == symlinkURL }) {
                let filename = xcodeApp.xcode.filename(in: applicationsDirectory)
                logger.verbose("\(symlinkURL.path) already exists. Moving it to \(applicationsDirectory.path)/\(filename).")
                let destination = applicationsDirectory.appendingPathComponent(filename)
                try? fileManager.moveItem(at: symlinkURL, to: destination)
            }
        }

        try await check("Creating symbolic link at \(symlinkURL.path)") {
            try fileManager.createSymbolicLink(at: symlinkURL, withDestinationURL: destination)
            return true
        }
    }

    func selectXcode(at url: URL, password: String) async throws {
        try await check("Selecting Xcode") {
            try await processes.runPrivileged("xcode-select", password, ["-s", url.path]).exitStatus == EXIT_SUCCESS
        }
    }

    private func getPassword(
        reason: String = "Installing Xcode needs administrator rights (sudo) to accept the license, enable developer mode and select the new Xcode."
    ) async throws -> String {
        if processes.isRunningAsRoot() {
            logger.verbose("Running as root, so the privileged steps run without sudo.")
            return ""
        }
        logger.log(reason)
        let passwordPrompt = "Mac administrator password for \(NSUserName()) (sudo):"

        for attempt in 1 ... 3 {
            let password = try await prompt.readSecret(attempt == 1 ? passwordPrompt : "Sorry, try again. \(passwordPrompt)")
            try Task.checkCancellation()
            if try await processes.runPrivileged("ls", password, []).exitStatus == EXIT_SUCCESS {
                return password
            }
        }
        throw CoreError.incorrectSuperUserPassword
    }

    private func verify(_ app: XcodeApplication) async throws {
        try await check("Verifying Xcode with Gatekeeper", failure: .gatekeeperVerificationFailed(app.url)) {
            try await processes.run("/usr/sbin/spctl", ["--assess", "--verbose", "--type", "execute", app.url.path])
                .exitStatus == EXIT_SUCCESS
        }
        try await check("Verifying the code signature", failure: .codesignVerificationFailed(app.url)) {
            try await processes.run("/usr/bin/codesign", ["--verify", "--verbose", app.url.path]).exitStatus == EXIT_SUCCESS
        }
    }

    private func deleteDownload(at url: URL) throws {
        logger.log("Deleting downloaded Xcode archive...")
        try FileManager.default.removeItem(at: url)
    }

    private func findXcodes(for version: XcodeVersion, shouldUpdate: Bool) async throws -> [Xcode] {
        let knownXcodes: [Xcode] = try await list(shouldUpdate: shouldUpdate)

        guard !knownXcodes.isEmpty else { return [] }

        switch version {
        case let .version(version):
            if let versionParts = VersionParts(rawValue: version) {
                let matches = knownXcodes.filter {
                    $0.matching(versionParts)
                }
                return preferringFinalRelease(matches, for: versionParts, query: version) { $0 }
            } else {
                return knownXcodes.filter { xcode in
                    xcode.version.build?.hasPrefix(version) ?? false
                }
            }
        case .latest:
            return [knownXcodes[0]]
        case let .exactly(xcode):
            return [xcode]
        }
    }

    private func findInstalledXcodes(for version: String?, knownVersions: [Xcode]) async throws -> [XcodeApplication] {
        var xcodesApplications = try await installedXcodes(knownVersions: knownVersions)
        if let version {
            let (fullVersion, betaVersion) = extractVersionParts(from: version)
            xcodesApplications = xcodesApplications.filter {
                $0.xcode.matching(fullVersion: fullVersion, betaVersion: betaVersion, version: version)
            }
            if let versionParts = VersionParts(rawValue: version) {
                xcodesApplications = preferringFinalRelease(xcodesApplications, for: versionParts, query: version, \.xcode)
            }
        }
        return xcodesApplications
    }

    private func preferringFinalRelease<Candidate>(
        _ candidates: [Candidate],
        for versionParts: VersionParts,
        query: String,
        _ xcode: (Candidate) -> Xcode
    ) -> [Candidate] {
        guard versionParts.type == nil, Set(candidates.map { xcode($0).displayName }).count > 1 else { return candidates }
        let finals = candidates.filter { xcode($0).isFinalRelease }
        let exact = finals.filter { xcode($0).hasVersionNumber(of: versionParts) }
        let pool = versionParts.minor != nil && !exact.isEmpty ? exact : finals.isEmpty ? candidates : finals
        guard let newest = pool.map(xcode).newest() else { return candidates }
        let chosen = candidates.filter { xcode($0).displayName == newest.displayName }

        let excludedPrerelease = candidates.map(xcode).filter { !$0.isFinalRelease && $0.version.number == newest.version.number }.newest()
        var message = switch (finals.isEmpty, versionParts.minor) {
        case (true, _):
            "Using Xcode \(newest.displayName), the newest pre-release of \(query); there is no final release yet."
        case (false, nil):
            "Using Xcode \(newest.displayName), the newest final release of Xcode \(query)."
        case (false, .some):
            "Using Xcode \(newest.displayName), the final release."
        }
        if !finals.isEmpty, let excludedPrerelease, let kind = excludedPrerelease.release.kindDescription {
            message += " Use '\(excludedPrerelease.displayVersion)' for \(kind)."
        }
        logger.log(message)
        return chosen
    }

    private func extractVersionParts(from version: String) -> (String?, Int?) {
        let pattern = #"(\d*.?\d*.?\d*) [b|B]eta ?(\d*)"#
        let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        var betaVersion: Int?
        var fullVersion: String?
        if let match = regex?.firstMatch(in: version, options: [], range: NSRange(version.startIndex..., in: version)) {
            if let versionRange = Range(match.range(at: 1), in: version) {
                fullVersion = String(version[versionRange])
            }
            if let betaRange = Range(match.range(at: 2), in: version), let beta = Int(version[betaRange]) {
                betaVersion = beta
            }
        }
        return (fullVersion, betaVersion)
    }

    private func choosingVariant(of xcodes: [Xcode], requested: XcodeArchitecture?) -> [Xcode] {
        guard xcodes.contains(where: { xcode in xcodes.contains { $0.isVariant(of: xcode) } }) else { return xcodes }
        let preferred = requested ?? (processes.isAppleSilicon() ? .appleSilicon : .universal)
        let chosen = xcodes.filter { xcode in
            guard let architecture = xcode.architecture, architecture != preferred else { return true }
            return !xcodes.contains { $0.isVariant(of: xcode) && $0.architecture == preferred }
        }
        if chosen.count < xcodes.count {
            let reason = switch (requested, preferred) {
            case (.some, .appleSilicon): "as requested with --apple-silicon"
            case (.some, .universal): "as requested with --universal"
            case (nil, .appleSilicon): "because this Mac has Apple silicon; use --universal for the other one"
            case (nil, .universal): "because this Mac has an Intel processor; use --apple-silicon for the other one"
            }
            logger.log("Using the \(preferred.label) download \(reason).")
        }
        return chosen
    }

    private func chooseXcode(version: XcodeVersion, from xcodes: [Xcode], prompt: String) async throws -> Xcode? {
        switch xcodes.count {
        case 0:
            return nil
        case 1:
            logger.log("Found matching Xcode \(xcodes[0].labeledName).")
            return xcodes.first
        default:
            logger
                .log("Found multiple possibilities for the requested version '\(version.description)'.")

            let index = try await self.prompt.choose(prompt, xcodes.map(\.labeledName))
            return xcodes[index]
        }
    }

    private func list(shouldUpdate: Bool) async throws -> [Xcode] {
        let xcodes: [Xcode]

        if shouldUpdate {
            xcodes = try await xcodeReleases.listXcodes()
            try await cache(xcodes)
        } else {
            xcodes = try await cachedXcodes()
        }
        return xcodes
    }

    private func installedXcodes(knownVersions: [Xcode]) async throws -> [XcodeApplication] {
        guard !knownVersions.isEmpty else {
            return []
        }
        let spotlight = try await processes.run("mdfind", ["kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'"])
            .stdout
            .split(separator: "\n")
            .map { URL(fileURLWithPath: String($0)) }
        let launchServices = await workspace.applicationURLs("com.apple.dt.Xcode")

        var seenPaths = Set<String>()
        let urls = (spotlight + launchServices).filter { url in
            !url.pathComponents.contains(".Trash") && seenPaths.insert(url.resolvingSymlinksInPath().path).inserted
        }

        return urls.compactMap { url -> XcodeApplication? in
            let versionURL = url.appendingPathComponent("Contents/version.plist")
            if
                let plistBuild = NSDictionary(contentsOfFile: versionURL.path)?["ProductBuildVersion"] as? String,
                let release = knownVersions.first(where: { $0.version.build == plistBuild })
            {
                return XcodeApplication(url: url, xcode: release)
            } else {
                return nil
            }
        }.sortedNewestFirst()
    }

    private func xcodeList(_ xcodes: [Xcode], showAllVersions: Bool, filter: ListFilter?) async throws -> XcodeList {
        let versions: [Xcode] = switch filter {
        case .none:
            xcodes
        case .onlyGM:
            xcodes.filter { $0.release.isGM }
        case .onlyReleases:
            xcodes.filter { $0.release.isRelease }
        }

        guard !versions.isEmpty else {
            return XcodeList(listed: [], installed: [], notInstallable: [])
        }

        let installableVersions = versions.filter {
            guard let installableOsVersion = OperatingSystemVersion(string: $0.requires) else { return false }
            return $0.download != nil &&
                ProcessInfo.processInfo.isOperatingSystemAtLeast(installableOsVersion)
        }

        let referenceDate = Calendar.current.date(byAdding: DateComponents(year: -1), to: Date())!
        let listedVersions = showAllVersions
            ? versions
            : installableVersions.filter { $0.releasedAt > referenceDate }

        let installedVersions = try await installedXcodes(knownVersions: versions).map(\.xcode)
        let notInstallableVersions = Set(versions).subtracting(installableVersions)

        return XcodeList(
            listed: listedVersions.sortedNewestFirst(),
            installed: installedVersions.sortedNewestFirst(),
            notInstallable: notInstallableVersions.sortedNewestFirst()
        )
    }
}

extension Core {
    private var cacheFile: URL {
        fileSystem.cachesDirectory().appendingPathComponent(.xcodesCacheFile)
    }

    private func cache(_ xcodes: [Xcode]) async throws {
        let data = try JSONEncoder().encode(xcodes)
        try data.write(to: cacheFile, options: .atomic)
        let legacyCacheFile = fileSystem.cachesDirectory().appendingPathComponent(.legacyXcodesCacheFile)
        if FileManager.default.fileExists(atPath: legacyCacheFile.path) {
            try? FileManager.default.removeItem(at: legacyCacheFile)
        }
    }

    private func cachedXcodes() async throws -> [Xcode] {
        let data = try Data(contentsOf: cacheFile)
        return try JSONDecoder().decode([Xcode].self, from: data)
    }
}

private extension String {
    static let xcodesCacheFile = "xcinfo-v1.json"
    static let legacyXcodesCacheFile = "xcinfo.json"
}

extension Xcode {
    func matching(_ versionParts: VersionParts) -> Bool {
        guard let parts = version.number?.split(separator: ".") else {
            return false
        }

        let majorStr = parts[safe: 0].map(String.init)
        guard let major = majorStr.flatMap(Int.init) else {
            return false
        }
        let minor = parts[safe: 1].flatMap { Int(String($0)) }
        let patch = parts[safe: 2].flatMap { Int(String($0)) }

        let p = VersionParts(major: major, minor: minor, patch: patch, type: release.versionType)
        if p.major != versionParts.major {
            return false
        }
        if let pMinor = p.minor, let vMinor = versionParts.minor {
            if pMinor != vMinor {
                return false
            }

            if let pPatch = p.patch, let vPatch = versionParts.patch {
                if pPatch != vPatch {
                    return false
                }
            }
        }
        if let vType = versionParts.type {
            guard let pType = p.type, pType.matches(vType) else { return false }
        }
        return true
    }

    func matching(fullVersion: String?, betaVersion: Int?, version: String) -> Bool {
        if let betaVersion {
            let versionNumberHaveSamePrefix = self.version.number?.lowercased()
                .hasPrefix(fullVersion ?? version) == true
            let betaVersionsAreSame: Bool = {
                guard case let .beta(version) = self.release else { return false }
                return version == betaVersion
            }()
            let areSameVersions = self.version.build?.lowercased() == version

            return versionNumberHaveSamePrefix && betaVersionsAreSame || areSameVersions
        } else {
            return self.version.number?.lowercased().hasPrefix(fullVersion ?? version) == true ||
                self.version.build?.lowercased() == version
        }
    }
}

extension URL {
    var xcodeBuild: String? {
        NSDictionary(contentsOf: appendingPathComponent("Contents/version.plist"))?["ProductBuildVersion"] as? String
    }
}
