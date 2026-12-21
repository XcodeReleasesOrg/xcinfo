import Foundation
import Testing
@testable import xcinfoCore
import XcodeReleases

struct XCReleasesAPITests {
    private let baseURL = URL(string: "https://xcodereleases.example.invalid/api/1/all.json")!

    @Test
    func `list decodes the xcodes from the response`() async throws {
        let xcodes = [
            Xcode.fixture("15.0", build: "15A240d"),
            Xcode.fixture("15.1", build: "15C5028h", release: .beta(1))
        ]
        let body = try JSONEncoder().encode(xcodes)
        let server = StubServer { _ in StubResponse(body: body) }
        let api = XCReleasesAPI(baseURL: baseURL, session: server.session())

        let result = try await api.listXcodes()

        #expect(result.map(\.version.build) == ["15A240d", "15C5028h"])
        #expect(server.requests.values.map(\.url) == [baseURL])
    }

    @Test(arguments: [199, 300, 404, 500])
    func `list rejects a non-success status code`(statusCode: Int) async {
        let server = StubServer { _ in .json("[]", statusCode: statusCode) }
        let api = XCReleasesAPI(baseURL: baseURL, session: server.session())

        await #expect {
            try await api.listXcodes()
        } throws: { error in
            guard case XCAPIError.invalidResponse = error else { return false }
            return true
        }
    }

    @Test
    func `list fails on malformed json`() async {
        let server = StubServer { _ in .json("{ not json") }
        let api = XCReleasesAPI(baseURL: baseURL, session: server.session())

        await #expect(throws: DecodingError.self) {
            try await api.listXcodes()
        }
    }

    @Test
    func `list fails when the request fails`() async {
        let server = StubServer { _ in .failure(.notConnectedToInternet) }
        let api = XCReleasesAPI(baseURL: baseURL, session: server.session())

        await #expect(throws: URLError.self) {
            try await api.listXcodes()
        }
    }

    @Test
    func `remove cookies empties the session cookie storage`() throws {
        let server = StubServer { _ in StubResponse() }
        let session = server.session()
        let storage = try #require(session.configuration.httpCookieStorage)
        let cookie = try #require(HTTPCookie(properties: [
            .domain: "example.invalid",
            .path: "/",
            .name: "token",
            .value: "1"
        ]))
        storage.setCookie(cookie)
        #expect(storage.cookies?.isEmpty == false)

        XCReleasesAPI(baseURL: baseURL, session: session).removeCookies()

        #expect(storage.cookies?.isEmpty ?? true)
    }

    @Test
    func `list decodes the api fixture`() async throws {
        let body = try Data(contentsOf: #require(Bundle.module.url(
            forResource: "all",
            withExtension: "json",
            subdirectory: "Fixtures/API"
        )))
        let server = StubServer { _ in StubResponse(body: body) }

        let xcodes = try await XCReleasesAPI(baseURL: baseURL, session: server.session()).listXcodes()

        #expect(xcodes.count == 11)
        let current = try #require(xcodes.first)
        #expect(current.labeledName == "27.3 (27C47)")
        #expect(current.isCurrent)
        #expect(current.requires == "26.6")
        #expect(current.downloadLinks.map(\.url.lastPathComponent) == ["Xcode_27.3.xip", "Xcode_27.3.aea"])
        #expect(current.downloadLinks.map(\.sha1) == [
            "fcff971a9c3737d807eca5d1ee96dca1606b2544",
            "2fff63793d86d398152afac551f1e73a0af7935c"
        ])
        #expect(current.downloadLinks.map(\.sizeInBytes) == [2_072_504_600, 2_171_974_954])
        #expect(current.releaseNotes?.url.lastPathComponent == "xcode-27_3-release-notes")
        #expect(current.sdks?.keyed()["macOS"]?.first?.build == "26C57")
        #expect(current.compilers?.keyed()["swift"]?.first?.number == "6.4.4")

        #expect(xcodes.map(\.displayVersion).contains("27.3 Beta 2"))
        #expect(xcodes.map(\.labeledName).contains("26.6 RC 2 (17F113) · Apple silicon"))
        #expect(xcodes.map(\.labeledName).contains("26.6 RC 2 (17F113) · Universal"))
        #expect(xcodes.map(\.labeledName).contains("12.0 Beta 1 (12A8158a) · Universal"))
        #expect(xcodes.map(\.displayVersion).contains("12.0 GM Seed 1"))

        let runtimes = try #require(xcodes.first { $0.version.build == "16C5032a" })
        #expect(runtimes.links?.contains { $0.kind.name == .simulatorRuntime } == true)
        #expect(runtimes.downloadLinks.allSatisfy { $0.kind == .xcode })

        let withoutLinks = try #require(xcodes.last)
        #expect(withoutLinks.links == nil)
        #expect(withoutLinks.download == nil)
    }
}
