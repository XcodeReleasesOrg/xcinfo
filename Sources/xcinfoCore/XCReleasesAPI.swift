//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation
import XCIFoundation
import XcodeReleases

public struct XcodeApplication: Hashable, Sendable {
    public init(url: URL, xcode: Xcode) {
        self.url = url
        self.xcode = xcode
    }

    public var url: URL
    public var xcode: Xcode
}

public enum Release: Hashable, Sendable {
    case gm
    case gmSeed(Int)
    case rc(Int)
    case beta(Int)
    case dp(Int)
    case release
    case unknown(String, Int?)

    public init(_ kind: ReleaseKind) {
        let number = kind.number ?? 1
        self = switch kind.name {
        case .release: .release
        case .gm: .gm
        case .gmSeed: .gmSeed(number)
        case .releaseCandidate: .rc(number)
        case .beta: .beta(number)
        case .developerPreview: .dp(number)
        default: .unknown(kind.name.rawValue, kind.number)
        }
    }

    public var releaseKind: ReleaseKind? {
        switch self {
        case .release: .release
        case .gm: .gm
        case let .gmSeed(number): .gmSeed(number)
        case let .rc(number): .releaseCandidate(number)
        case let .beta(number): .beta(number)
        case let .dp(number): .developerPreview(number)
        case .unknown: nil
        }
    }

    var isGM: Bool {
        self == .gm
    }

    var isRelease: Bool {
        self == .release
    }

    var isBeta: Bool {
        guard case .beta = self else { return false }
        return true
    }

    var isFinal: Bool {
        switch self {
        case .release, .gm: true
        case .beta, .dp, .rc, .gmSeed, .unknown: false
        }
    }

    public var displaySuffix: String? {
        switch self {
        case .gm: "GM"
        case let .gmSeed(number): "GM Seed \(number)"
        case let .beta(number): "Beta \(number)"
        case let .dp(number): "DP \(number)"
        case let .rc(number): "RC \(number)"
        case let .unknown(name, number): ([name] + [number.map(String.init)].compactMap(\.self)).joined(separator: " ")
        case .release: nil
        }
    }

    var fileSuffix: String? {
        switch self {
        case .gm: "gm"
        case let .gmSeed(number): "gmseed_\(number)"
        case let .beta(number): "beta_\(number)"
        case let .dp(number): "dp_\(number)"
        case let .rc(number): "rc_\(number)"
        case let .unknown(name, number): ([name.lowercased()] + [number.map(String.init)].compactMap(\.self)).joined(separator: "_")
        case .release: nil
        }
    }

    var kindDescription: String? {
        switch self {
        case .rc: "a release candidate"
        case .beta: "a beta"
        case .dp: "a developer preview"
        case .gmSeed: "the GM seed"
        case .unknown: "a pre-release"
        case .release, .gm: nil
        }
    }

    var rank: Int {
        switch self {
        case .unknown: -1
        case .dp: 0
        case .beta: 1
        case .rc: 2
        case .gmSeed: 3
        case .gm, .release: 4
        }
    }

    var versionType: VersionParts.VersionType? {
        switch self {
        case .gm: .gm("")
        case let .gmSeed(seed): .gm("Seed \(seed)")
        case let .rc(rc): .rc(String(rc))
        case let .beta(beta): .beta(String(beta))
        case let .dp(dp): .dp(String(dp))
        case .release, .unknown: nil
        }
    }
}

public extension Xcode {
    var release: Release {
        Release(releaseKind)
    }

    var releasedAt: Date {
        Calendar.current.date(from: DateComponents(
            year: releaseDate.year,
            month: releaseDate.month,
            day: releaseDate.day
        )) ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    var requires: String {
        supportedOSRange.minimum.number ?? ""
    }

    var downloadLinks: [Link] {
        let archives = (links ?? []).filter { $0.kind.name == .xcode }
        return archives.filter { $0.archiveFormat == .xip } + archives.filter { $0.archiveFormat == .aea }
            + archives.filter { $0.archiveFormat == nil }
    }

    var download: Link? {
        downloadLinks.first
    }

    var releaseNotes: Link? {
        links?.first { $0.kind.name == .releaseNotes }
    }

    internal func downloadLink(for archive: URL) -> Link? {
        downloadLinks.first { $0.url.lastPathComponent == archive.lastPathComponent }
            ?? ArchiveFormat(contentsOf: archive).flatMap { format in downloadLinks.first { $0.archiveFormat == format } }
    }
}

public extension Link {
    var archiveFormat: ArchiveFormat? {
        ArchiveFormat(rawValue: url.pathExtension.lowercased())
    }

    var sha1: String? {
        checksums?[.sha1]?.lowercased()
    }

    var downloadLabel: String {
        archiveFormat.map { "Download .\($0.rawValue)" } ?? "Download"
    }

    var formattedSize: String? {
        sizeInBytes.map { Int64($0).formatted(ByteCountFormatStyle(style: .file, locale: Locale(identifier: "en_US_POSIX"))) }
    }

    var downloadDescription: String {
        url.absoluteString + (formattedSize.map { " (\($0))" } ?? "")
    }

    var detailRows: [(label: String, value: String)] {
        [(downloadLabel, downloadDescription)] + [sha1.map { (archiveFormat.map { "SHA-1 .\($0.rawValue)" } ?? "SHA-1", $0) }]
            .compactMap(\.self)
    }
}

extension Xcode: @retroactive CustomStringConvertible, @retroactive CustomDebugStringConvertible {
    public var displayVersion: String {
        ([version.number] + [release.displaySuffix]).compactMap(\.self).joined(separator: " ")
    }

    private var namedVersion: String {
        ([version.number] + [release.fileSuffix]).compactMap(\.self).joined(separator: "_")
    }

    public var displayName: String {
        "\(displayVersion) (\(version.build ?? ""))"
    }

    public var architecture: XcodeArchitecture? {
        let downloads = downloadLinks.map(\.url.lastPathComponent)
        if name.localizedCaseInsensitiveContains("Apple Silicon") || downloads.contains(where: { $0.hasSuffix("_Apple_silicon.xip") }) {
            return .appleSilicon
        }
        if name.localizedCaseInsensitiveContains("Universal") || downloads.contains(where: { $0.hasSuffix("_Universal.xip") }) {
            return .universal
        }
        return nil
    }

    var isFinalRelease: Bool {
        release.isFinal
    }

    var isBeta: Bool {
        release.isBeta
    }

    func hasVersionNumber(of versionParts: VersionParts) -> Bool {
        let parts = (version.number ?? "").split(separator: ".").map { Int($0) ?? 0 }
        let requested = [versionParts.major, versionParts.minor ?? 0, versionParts.patch ?? 0]
        return (0 ..< 3).allSatisfy { (parts.indices.contains($0) ? parts[$0] : 0) == requested[$0] }
    }

    func isVariant(of other: Xcode) -> Bool {
        displayName == other.displayName && download?.url != other.download?.url
    }

    public var labeledName: String {
        architecture.map { "\(displayName) · \($0.label)" } ?? displayName
    }

    func filename(in applicationsDirectory: URL) -> String {
        let fileManager = FileManager.default
        var filename = "Xcode_\(namedVersion).app"
        var counter = 1
        while fileManager.fileExists(atPath: applicationsDirectory.appendingPathComponent(filename).path) {
            counter += 1
            filename = "Xcode_\(namedVersion)-\(counter).app"
        }
        return filename
    }

    public var description: String {
        displayName
    }

    public var debugDescription: String {
        displayName
    }
}

public extension Xcode {
    func isOlder(than other: Xcode) -> Bool {
        let numberComparison: ComparisonResult = {
            guard let lhsNumber = version.number, let rhsNumber = other.version.number else { return .orderedSame }
            return lhsNumber.compare(rhsNumber, options: .numeric)
        }()

        if release.isGM, other.release.isGM {
            if numberComparison == .orderedSame, let lhsBuild = version.build, let rhsBuild = other.version.build {
                return lhsBuild.compare(rhsBuild, options: .numeric) == .orderedAscending
            }
            return numberComparison == .orderedAscending
        }
        guard numberComparison == .orderedSame else { return numberComparison == .orderedAscending }
        switch (release, other.release) {
        case let (.gmSeed(lhs), .gmSeed(rhs)), let (.beta(lhs), .beta(rhs)), let (.dp(lhs), .dp(rhs)), let (.rc(lhs), .rc(rhs)):
            return lhs < rhs
        case (.gm, .release), (.release, .gm), (.release, .release):
            guard let lhsBuild = version.build, let rhsBuild = other.version.build else { return false }
            return lhsBuild.compare(rhsBuild, options: .numeric) == .orderedAscending
        default:
            return release.rank < other.release.rank
        }
    }

    func isSameRelease(as other: Xcode) -> Bool {
        version.number == other.version.number && version.build == other.version.build && release.versionType == other.release.versionType
    }
}

public extension Sequence<Xcode> {
    func sortedNewestFirst() -> [Xcode] {
        sorted { $1.isOlder(than: $0) }
    }

    func newest() -> Xcode? {
        self.max { $0.isOlder(than: $1) }
    }
}

public extension Sequence<XcodeApplication> {
    func sortedNewestFirst() -> [XcodeApplication] {
        sorted { $1.xcode.isOlder(than: $0.xcode) }
    }
}

public extension [SDK] {
    func keyed() -> [String: [Version]] {
        Dictionary(grouping: self, by: \.platform.rawValue).mapValues { $0.map(\.version) }
    }
}

public extension [Compiler] {
    func keyed() -> [String: [Version]] {
        Dictionary(grouping: self, by: \.name.rawValue).mapValues { $0.map(\.version) }
    }
}

public enum XCAPIError: Error, CustomStringConvertible, Sendable {
    case invalidResponse
    case invalidCache
    case versionNotFound
    case downloadInterrupted
    case recoverableDownloadError(url: URL, resumeData: Data)
    case downloadFailed(String)
    case couldNotMoveToTemporaryFile
    case couldNotMoveToDestinationFolder(URL, URL, NSError)
    case timeout
    case unexpectedStatusCode(Int)
    case unauthorized

    public var description: String {
        switch self {
        case .invalidResponse:
            "Invalid response"
        case .invalidCache:
            "Invalid cache file"
        case .versionNotFound:
            "Version not found"
        case .recoverableDownloadError:
            "Download failed"
        case let .downloadFailed(reason):
            "Download failed: \(reason)"
        case .downloadInterrupted:
            "Download was interrupted"
        case .couldNotMoveToTemporaryFile:
            "Could not move downloaded file into temporary directory"
        case let .couldNotMoveToDestinationFolder(source, destination, error):
            "Could not move downloaded file from \(source.standardizedFileURL.path) to \(destination.standardizedFileURL.path). \(error.localizedFailureReason ?? error.localizedDescription))"
        case .timeout:
            "The request timed out"
        case let .unexpectedStatusCode(statusCode):
            "The server responded with HTTP status \(statusCode)"
        case .unauthorized:
            "The Apple Developer Portal did not authorize the download"
        }
    }
}

extension XCAPIError {
    var allowsFallback: Bool {
        switch self {
        case .unexpectedStatusCode, .downloadFailed, .unauthorized, .timeout, .invalidResponse: true
        case .downloadInterrupted, .recoverableDownloadError, .invalidCache, .versionNotFound, .couldNotMoveToTemporaryFile,
             .couldNotMoveToDestinationFolder: false
        }
    }
}

extension URL {
    var fileSize: Int? {
        (try? resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }
}

public final class XCReleasesAPI: Sendable {
    public let baseURL: URL
    private let session: URLSession

    init(baseURL: URL, session: URLSession) {
        self.baseURL = baseURL
        self.session = session
    }

    public func listXcodes() async throws -> [Xcode] {
        let (data, urlResponse) = try await session.data(from: baseURL)
        guard
            let response = urlResponse as? HTTPURLResponse,
            (200 ... 299).contains(response.statusCode) else { throw XCAPIError.invalidResponse }

        return try XcodeReleases(from: data).xcodes
    }

    func removeCookies() {
        session.configuration.httpCookieStorage?.removeCookies(since: Date.distantPast)
    }
}

extension OperatingSystemVersion {
    init?(string: String) {
        var components = string.split(separator: ".").compactMap { Int($0) }
        guard components.count >= 2 else { return nil }
        if components.count == 2 {
            components.append(0)
        }
        self.init(majorVersion: components[0], minorVersion: components[1], patchVersion: components[2])
    }

    var versionString: String {
        "\(majorVersion).\(minorVersion).\(patchVersion)"
    }
}

public enum XcodeArchitecture: String, Sendable, Codable, CaseIterable {
    case appleSilicon
    case universal

    public var label: String {
        switch self {
        case .appleSilicon: "Apple silicon"
        case .universal: "Universal"
        }
    }
}
