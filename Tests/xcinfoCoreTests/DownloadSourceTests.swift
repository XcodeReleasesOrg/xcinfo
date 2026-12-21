import Foundation
import OlympUs
import Testing
@testable import xcinfoCore
import XcodeReleases

private let folder = "https://download.developer.apple.com/Developer_Tools/Xcode_27.4"
private let xip = URL(string: "\(folder)/Xcode_27.4.xip")!
private let aea = URL(string: "\(folder)/Xcode_27.4.aea")!

private let xipLink = Link.archive(xip.absoluteString, sha1: "aa", size: 10)
private let aeaLink = Link.archive(aea.absoluteString, sha1: "bb", size: 11)

private let sourceCases: [([Link], [URL]?, [URL], Bool)] = [
    ([xipLink, aeaLink], nil, [xip, aea], true),
    ([xipLink, aeaLink], [xip, aea], [xip, aea], true),
    ([xipLink, aeaLink], [aea], [aea], true),
    ([xipLink], nil, [xip], false),
    ([xipLink], [], [xip], false),
    ([xipLink], [aea], [aea], true),
    ([aeaLink], nil, [aea], false),
    ([xipLink, aeaLink], [URL(string: "\(folder)/Release_Notes.pdf")!], [xip, aea], true)
]

struct DownloadSourceTests {
    @Test(arguments: sourceCases)
    func `the xip is tried first and the listed aea is the fallback`(
        listed: [Link], offered: [URL]?, expected: [URL], hasNote: Bool
    ) throws {
        let source = try DownloadSource(listed: listed, offered: offered)

        #expect(source.candidates.map(\.url) == expected)
        #expect(source.link.url == expected[0])
        #expect(source.fallbacks.map(\.url) == Array(expected.dropFirst()))
        #expect((source.note != nil) == hasNote)
    }

    @Test
    func `listed links keep their checksum and size, unlisted archives apple offers have none`() throws {
        let source = try DownloadSource(listed: [xipLink], offered: [xip, aea])

        #expect(source.candidates.map(\.sha1) == ["aa", nil])
        #expect(source.candidates.map(\.sizeInBytes) == [10, nil])
    }

    @Test
    func `no derived address is tried when the list has no aea`() throws {
        let source = try DownloadSource(listed: [xipLink], offered: nil)

        #expect(source.fallbacks.isEmpty)
    }
}

struct ArchiveFormatChoiceTests {
    @Test(arguments: [
        (ArchiveFormat.xip, [xip, aea] as [URL]?, xip),
        (.xip, nil, xip),
        (.aea, [xip, aea], aea),
        (.aea, nil, aea),
        (.aea, [], aea)
    ])
    func `a requested format is downloaded when it is listed and offered`(
        format: ArchiveFormat,
        offered: [URL]?,
        expected: URL
    ) throws {
        let source = try DownloadSource(listed: [xipLink, aeaLink], offered: offered, format: format)

        #expect(source.candidates.map(\.url) == [expected])
        #expect(source.note != nil)
    }

    @Test(arguments: [(ArchiveFormat.xip, [aea]), (.aea, [xip])])
    func `a requested format that apple does not offer is an error`(format: ArchiveFormat, offered: [URL]) {
        #expect {
            try DownloadSource(listed: [xipLink, aeaLink], offered: offered, format: format)
        } throws: { error in
            guard case let CoreError.archiveFormatNotOffered(requested, names) = error else { return false }
            return requested == format && names == offered.map(\.lastPathComponent) && error.localizedDescription
                .contains("--archive-format")
        }
    }

    @Test
    func `an aea that is not listed is not derived from the xip`() {
        #expect(throws: CoreError.self) {
            try DownloadSource(listed: [xipLink], offered: nil, format: .aea)
        }
    }

    @Test
    func `resume data is kept per format`() throws {
        let caches = try TemporaryDirectory()
        let downloader = Downloader(
            logger: LogRecorder().logger(),
            session: .shared,
            cachesDirectory: caches.url,
            connections: 1
        )

        #expect(downloader.cacheURL(for: xip) != downloader.cacheURL(for: aea))
    }
}

struct DownloadListingTests {
    private let json = """
    {"downloads": [
      {"name": "Xcode 27.4", "files": [{"remotePath": "/Developer_Tools/Xcode_27.4/Xcode_27.4.aea"}, {"remotePath": "/Developer_Tools/Xcode_27.4/Release_Notes.pdf"}]},
      {"name": "Xcode 27.5 beta", "files": [{"remotePath": "Developer_Tools/Xcode_27.5_beta/Xcode_27.5_beta.xip"}]},
      {"name": "Something else", "files": [{"size": 1}]},
      {"files": []}
    ], "other": true}
    """

    @Test
    func `archives are found by the folder of the listed url`() throws {
        let listing = try #require(DownloadListing(data: Data(json.utf8)))

        #expect(listing.archiveURLs(inFolderOf: xip, named: "Xcode 99") == [aea])
    }

    @Test
    func `archives are found by name when the url does not match`() throws {
        let listing = try #require(DownloadListing(data: Data(json.utf8)))

        #expect(try listing.archiveURLs(inFolderOf: nil, named: "xcode 27.5 BETA") == [
            #require(URL(string: "https://download.developer.apple.com/Developer_Tools/Xcode_27.5_beta/Xcode_27.5_beta.xip"))
        ])
        #expect(listing.archiveURLs(inFolderOf: nil, named: "Xcode 1.0").isEmpty)
    }

    @Test(arguments: ["", "[]", #"{"downloads": "none"}"#, "<html>"])
    func `an unknown listing shape is ignored`(body: String) {
        #expect(DownloadListing(data: Data(body.utf8)) == nil)
    }
}

struct DownloadFormatFlowTests {
    private func core(
        logs: LogRecorder,
        caches: TemporaryDirectory,
        listing: DownloadListing?,
        download: @escaping @Sendable (URL, URL, Bool, Int) async throws -> URL
    ) -> Core {
        let xcodes = [Xcode.fixture("27.4", build: "27D1", download: xip.absoluteString)]
        return .test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in },
            downloadListing: listing,
            download: download,
            applicationsDirectory: caches.url
        )
    }

    @Test
    func `the aea is downloaded when apple offers only that`() async throws {
        let caches = try TemporaryDirectory()
        let requested = Recorder<URL>()
        let logs = LogRecorder()
        let listing = DownloadListing(downloads: [.init(
            name: "Xcode 27.4",
            files: [.init(remotePath: "/Developer_Tools/Xcode_27.4/Xcode_27.4.aea")]
        )])
        let core = core(logs: logs, caches: caches, listing: listing) { url, destination, _, _ in
            requested.append(url)
            return try caches.file(url.lastPathComponent, contents: Data("AEA1".utf8))
        }

        _ = try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)

        #expect(requested.values == [aea])
        #expect(logs.messages.contains("Apple offers this version only as .aea. Downloading Xcode_27.4.aea."))
    }

    @Test(arguments: [XCAPIError.unexpectedStatusCode(404), .unauthorized, .downloadFailed("reset")])
    func `a failing xip download falls back to the listed aea and says so`(failure: XCAPIError) async throws {
        let caches = try TemporaryDirectory()
        let requested = Recorder<URL>()
        let logs = LogRecorder()
        let xcodes = [Xcode.fixture("27.4", build: "27D1", download: xip.absoluteString, aea: aea.absoluteString)]
        let core = Core.test(
            logs: logs,
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in },
            downloadListing: nil,
            download: { url, _, _, _ in
                requested.append(url)
                guard url.pathExtension == "aea" else { throw failure }
                return try caches.file(url.lastPathComponent, contents: Data("AEA1".utf8))
            },
            applicationsDirectory: caches.url
        )

        let (_, file) = try await core.download(
            version: .latest,
            options: .init(destination: caches.url, disableSleep: false),
            updateVersionList: true
        )

        #expect(requested.values == [xip, aea])
        #expect(file.lastPathComponent == "Xcode_27.4.aea")
        #expect(logs.messages.contains("The download of Xcode_27.4.xip failed (\(failure.description)). Trying Xcode_27.4.aea instead."))
    }

    @Test
    func `an interrupted xip download does not fall back to the aea`() async throws {
        let caches = try TemporaryDirectory()
        let requested = Recorder<URL>()
        let xcodes = [Xcode.fixture("27.4", build: "27D1", download: xip.absoluteString, aea: aea.absoluteString)]
        let core = Core.test(
            logs: LogRecorder(),
            cachesDirectory: caches.url,
            listXcodes: { xcodes },
            accountName: { "user" },
            authenticate: { _, _ in },
            downloadListing: nil,
            download: { url, _, _, _ in
                requested.append(url)
                throw XCAPIError.downloadInterrupted
            },
            applicationsDirectory: caches.url
        )

        await #expect(throws: CoreError.self) {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        }
        #expect(requested.values == [xip])
    }

    @Test
    func `without a listed aea a failing xip download is not retried elsewhere`() async throws {
        let caches = try TemporaryDirectory()
        let requested = Recorder<URL>()
        let core = core(logs: LogRecorder(), caches: caches, listing: nil) { url, _, _, _ in
            requested.append(url)
            throw XCAPIError.unexpectedStatusCode(403)
        }

        await #expect(throws: CoreError.self) {
            try await core.download(version: .latest, options: .init(destination: caches.url, disableSleep: false), updateVersionList: true)
        }
        #expect(requested.values == [xip])
    }
}
