import Foundation
import Testing
@testable import xcinfoCore
@testable import XCInfoTUI
import XcodeReleases

private let keyExamples: [([UInt8], [Key])] = [
    ([0x1b, 0x5b, 0x41], [.up]),
    ([0x1b, 0x5b, 0x42], [.down]),
    ([0x1b, 0x4f, 0x43], [.right]),
    ([0x1b, 0x5b, 0x44], [.left]),
    ([0x1b, 0x5b, 0x35, 0x7e], [.pageUp]),
    ([0x1b, 0x5b, 0x36, 0x7e], [.pageDown]),
    ([0x1b, 0x5b, 0x48], [.home]),
    ([0x1b, 0x5b, 0x34, 0x7e], [.end]),
    ([0x1b], [.escape]),
    ([0x03], [.interrupt]),
    ([0x0d], [.enter]),
    ([0x09], [.tab]),
    (Array("jq".utf8), [.character("j"), .character("q")]),
    ([0x1b, 0x5b, 0x41, 0x6a, 0x1b, 0x5b, 0x42], [.up, .character("j"), .down]),
    ([0x7f, 0x00], [.backspace]),
    ([0x08], [.backspace]),
    (Array("Grüße🎉".utf8), Array("Grüße🎉").map { .character($0) }),
    ([0x80, 0x61], [.character("a")]),
    ([0x1b, 0x7f], [.deleteWord]),
    ([0x1b, 0x08], [.deleteWord]),
    (Array("\u{1B}b\u{1B}f".utf8), [.wordLeft, .wordRight]),
    (Array("\u{1B}[1;3D\u{1B}[1;3C".utf8), [.wordLeft, .wordRight]),
    (Array("\u{1B}[3~".utf8), [.delete]),
    ([0x01, 0x05, 0x04, 0x0b, 0x15, 0x17], [.home, .end, .delete, .deleteToEnd, .deleteToStart, .deleteWord]),
    (Array("\u{1B}[99;5Xa".utf8), [.character("a")]),
    (Array("\u{1B}[1;5Pa".utf8), [.character("a")]),
    (Array("\u{1B}xa".utf8), [.character("a")]),
    ([0x1b, 0x1b], [.escape, .escape]),
    (Array("\u{1B}[200~/Volumes/\u{1B}Ext\nra\u{1B}[201~a".utf8), [.paste("/Volumes/Extra"), .character("a")])
]

private let incompleteExamples: [([UInt8], Bool)] = [
    ([0x1b], true),
    ([0x1b, 0x5b], true),
    (Array("\u{1B}[1;3".utf8), true),
    (Array("\u{1B}[1;3D".utf8), false),
    ([0x1b, 0x7f], false),
    (Array("\u{1B}[200~/Vol".utf8), true),
    (Array("\u{1B}[200~/Vol\u{1B}[201~".utf8), false),
    (Array("abc".utf8), false)
]

struct KeyTests {
    @Test
    func `bytes are parsed into keys`() {
        for (bytes, keys) in keyExamples {
            #expect(Key.parse(bytes) == keys, "\(bytes)")
        }
    }

    @Test
    func `a sequence that may continue waits for more bytes`() {
        for (bytes, isIncomplete) in incompleteExamples {
            #expect(Key.isIncomplete(bytes) == isIncomplete, "\(bytes)")
        }
    }

    @Test
    func `a control sequence split across reads decodes as one key once complete`() {
        var bytes: [UInt8] = []
        for chunk in [[0x1b], Array("[1;".utf8), Array("3D".utf8)] as [[UInt8]] {
            bytes += chunk
            if !Key.isIncomplete(bytes) {
                break
            }
        }
        #expect(Key.parse(bytes) == [.wordLeft])
    }
}

struct TUIModelTests {
    private let installed = XcodeApplication(url: URL(fileURLWithPath: "/Applications/Xcode.app"), xcode: .fixture("16.0", build: "16A1"))
    private let available = Xcode.fixture("17.0", build: "17A1", release: .beta(1))
    private let older = Xcode.fixture("15.0", build: "15A1")
    private let notInstallable = Xcode.fixture("18.0", build: "18A1", requires: "99.0")

    private var model: TUIModel {
        TUIModel(
            list: XcodeList(
                listed: [notInstallable, available, installed.xcode, older],
                installed: [installed.xcode],
                notInstallable: [notInstallable]
            ),
            installed: [installed]
        )
    }

    @Test
    func `versions are grouped into installed, available and not installable`() {
        #expect(model.sections.map(\.title) == ["Installed", "Available", "Not installable"])
        #expect(model.sections.map { $0.entries.map(\.xcode.version.build) } == [["16A1"], ["17A1", "15A1"], ["18A1"]])
        #expect(model.entries.first?.kind == .installed(installed.url))
    }

    @Test
    func `empty groups are left out`() {
        let model = TUIModel(list: XcodeList(listed: [older], installed: [], notInstallable: []), installed: [])

        #expect(model.sections.map(\.title) == ["Available"])
    }

    @Test
    func `navigation stays within the list`() {
        var model = model

        _ = model.handle(.up)
        #expect(model.selection == 0)
        _ = model.handle(.down)
        _ = model.handle(.character("j"))
        #expect(model.selection == 2)
        _ = model.handle(.end)
        #expect(model.selection == 3)
        _ = model.handle(.down)
        #expect(model.selection == 3)
        _ = model.handle(.pageUp, pageSize: 2)
        #expect(model.selection == 1)
        _ = model.handle(.home)
        #expect(model.selection == 0)
        _ = model.handle(.pageDown, pageSize: 10)
        #expect(model.selection == 3)
    }

    @Test(arguments: [Key.character("q"), .escape, .interrupt])
    func `quitting keys quit`(key: Key) {
        var model = model

        #expect(model.handle(key) == .quit)
    }

    @Test
    func `actions depend on the selected version`() {
        var model = model

        #expect(model.handle(.character("u")) == .uninstall(installed))
        #expect(model.handle(.character("d")) == .download(installed.xcode))
        #expect(model.handle(.character("i")) == nil)
        #expect(model.status == "16.0 (16A1) is already installed.")

        _ = model.handle(.down)
        #expect(model.status == nil)
        #expect(model.handle(.character("i")) == nil)
        #expect(model.installSetup?.xcode == available)
        #expect(model.handle(.enter) == .install(available, TUIInstallOptions(runtimes: [])))
        #expect(model.installSetup == nil)
        #expect(model.handle(.character("u")) == nil)
        #expect(model.status == "Only installed versions can be uninstalled.")

        _ = model.handle(.end)
        #expect(model.handle(.character("i")) == nil)
        #expect(model.status == "18.0 (18A1) cannot be installed on this Mac.")
        #expect(model.handle(.character("r")) == .refresh)
    }

    @Test
    func `an empty model has no selection and no actions`() {
        var model = TUIModel(sections: [])

        #expect(model.selectedEntry == nil)
        #expect(model.handle(.character("i")) == nil)
        #expect(model.handle(.down) == nil)
        #expect(model.selection == 0)
    }
}

struct TUIRendererTests {
    private let renderer = TUIRenderer(usesColors: false)

    private var model: TUIModel {
        let xcodes = (1 ... 30).map { Xcode.fixture("\($0).0", build: "\($0)A1") }
        return TUIModel(sections: [
            TUISection(
                title: "Installed",
                entries: [TUIEntry(kind: .installed(URL(fileURLWithPath: "/Applications/Xcode.app")), xcode: .fixture(
                    "16.0",
                    build: "16A1",
                    sdks: [.macOS(Version(build: "25A1"))],
                    compilers: [.swift(Version(number: "6.0", build: "6.0.0.1"))]
                ))]
            ),
            TUISection(title: "Available", entries: xcodes.map { TUIEntry(kind: .available, xcode: $0) })
        ])
    }

    @Test
    func `every line fills the terminal exactly`() {
        for (width, height) in [(80, 24), (120, 40), (40, 8)] {
            let lines = renderer.render(model, width: width, height: height)

            #expect(lines.count == height)
            #expect(lines.allSatisfy { $0.count == width }, "\(width)x\(height)")
        }
    }

    @Test
    func `the list shows groups, the selection and the help`() {
        let lines = renderer.render(model, width: 80, height: 12)

        #expect(lines[0].hasPrefix(" xcinfo — Xcode versions"))
        #expect(lines[1].hasPrefix("── Installed (1) ──"))
        #expect(lines[2].hasPrefix("› ● 16.0 (16A1)"))
        #expect(lines[3].hasPrefix("── Available (30) ──"))
        #expect(lines[4].hasPrefix("  ○ 1.0 (1A1)"))
        #expect(lines.last?.hasPrefix(" ↑↓ move   s switch   t runtimes   d download   u uninstall   r refresh   q quit") == true)
    }

    @Test
    func `the list scrolls to keep the selection visible`() {
        var model = model
        model.selection = 25

        let lines = renderer.render(model, width: 80, height: 12)

        #expect(lines.contains { $0.hasPrefix("› ○ 25.0 (25A1)") })
        #expect(!lines.contains { $0.hasPrefix("── Installed") })
    }

    @Test
    func `wide terminals show the details next to the list`() {
        let lines = renderer.render(model, width: 120, height: 20)

        #expect(lines[1].contains("│ 16.0 (16A1)"))
        #expect(lines.contains { $0.contains("│ Installed: /Applications/Xcode.app") })
        #expect(lines.contains { $0.contains("│   macOS: 25A1") })
        #expect(lines.contains { $0.contains("│   swift 6.0: 6.0.0.1") })
        #expect(lines.contains { $0.contains("│   Download .xip: https://download.example.invalid/Xcode.xip") })
    }

    @Test
    func `narrow terminals show only the list`() {
        let lines = renderer.render(model, width: 80, height: 20)

        #expect(!lines.contains { $0.contains("│") })
    }

    @Test
    func `long names are shortened with an ellipsis`() {
        let model = TUIModel(sections: [TUISection(title: "Available", entries: [
            TUIEntry(kind: .available, xcode: .fixture("15.0", build: String(repeating: "B", count: 60)))
        ])])

        let lines = renderer.render(model, width: 40, height: 8)

        #expect(lines[2].hasSuffix("…"))
        #expect(lines[2].count == 40)
    }

    @Test
    func `a tiny terminal asks for more space`() {
        let lines = renderer.render(model, width: 30, height: 5)

        #expect(lines.count == 5)
        #expect(lines[0].hasPrefix("Terminal too small"))
        #expect(lines.allSatisfy { $0.count == 30 })
    }

    @Test
    func `the status line shows messages`() {
        var model = model
        model.status = "Done."

        #expect(renderer.render(model, width: 80, height: 10)[8].hasPrefix("Done."))
    }

    @Test
    func `colors mark the selection`() {
        let lines = TUIRenderer(usesColors: true).render(model, width: 80, height: 10)

        #expect(lines[2].hasPrefix("\u{1B}[36;48;5;237m▌\u{1B}[0m"))
        #expect(lines[2].strippingANSI.hasPrefix("▌ ● 16.0 (16A1)"))
        #expect(lines[0].hasPrefix("\u{1B}[1;97;48;5;30m xcinfo"))
    }

    @Test
    func `the header shows the counts and the active xcode while there is room`() {
        var model = model
        model.activeXcode = URL(fileURLWithPath: "/Applications/Xcode.app")

        #expect(renderer.render(model, width: 100, height: 10)[0]
            .hasSuffix("1 installed · 30 available · ★ Xcode 16.0 (16A1) "))
        #expect(renderer.render(model, width: 60, height: 10)[0].hasSuffix("versions         1 installed · 30 available "))
        #expect(renderer.render(model, width: 40, height: 10)[0] == " xcinfo — Xcode versions".padded(to: 40))
    }

    @Test
    func `the active xcode is starred in the list and the details`() {
        var model = model
        model.activeXcode = URL(fileURLWithPath: "/Applications/Xcode.app")

        let lines = renderer.render(model, width: 120, height: 20)

        #expect(lines[2].hasPrefix("› ● 16.0 (16A1) ★ "))
        #expect(lines[1].contains("│ 16.0 (16A1)  ★ active"))
    }

    @Test(arguments: [(80, "  2026-03-24   2.07 GB "), (60, "  2026-03-24 "), (40, nil)])
    func `rows show the release date and size while there is room`(width: Int, suffix: String?) throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2_026, month: 3, day: 24)))
        let model = TUIModel(sections: [TUISection(title: "Available", entries: [
            TUIEntry(kind: .available, xcode: .fixture("26.4", build: "26C1", date: date, size: 2_072_504_600))
        ])])

        let row = renderer.render(model, width: width, height: 8)[2]

        #expect(row.hasPrefix("› ○ 26.4 (26C1)"))
        #expect(suffix.map { row.hasSuffix($0) } ?? !row.contains("2026"))
        #expect(row.count == width)
    }

    @Test(arguments: [(Release.beta(2), "33"), (.rc(1), "35"), (.gm, "32")])
    func `release tags are colored by kind`(release: Release, code: String) throws {
        let xcode = Xcode.fixture("27.3", build: "27D1", release: release)
        let model = TUIModel(sections: [TUISection(title: "Available", entries: [TUIEntry(kind: .available, xcode: xcode)])])
        let suffix = try #require(release.displaySuffix)

        let row = TUIRenderer(usesColors: true).render(model, width: 80, height: 8)[2]

        #expect(row.contains("\u{1B}[\(code);48;5;237m \(suffix)\u{1B}[0m"))
    }

    @Test
    func `a scroll bar appears only when the list overflows`() {
        let short = TUIModel(sections: [TUISection(title: "Available", entries: [
            TUIEntry(kind: .available, xcode: .fixture("16.0", build: "16A1"))
        ])])

        #expect(!renderer.render(short, width: 80, height: 12).contains { $0.hasSuffix("┃") || $0.hasSuffix("╎") })

        let lines = renderer.render(model, width: 80, height: 12).dropFirst().prefix(9)
        #expect(lines.first?.hasSuffix("┃") == true)
        #expect(lines.last?.hasSuffix("╎") == true)
        #expect(lines.allSatisfy { $0.hasSuffix("┃") || $0.hasSuffix("╎") })
    }

    @Test
    func `links are hyperlinks only with colors`() {
        let url = "https://download.example.invalid/Xcode.xip"

        let colored = TUIRenderer(usesColors: true).render(model, width: 140, height: 24)
        let plain = renderer.render(model, width: 140, height: 24)

        #expect(colored.contains { $0.contains("\u{1B}]8;;\(url)\u{1B}\\") })
        #expect(colored.allSatisfy { $0.strippingANSI.count == 140 })
        #expect(!plain.contains { $0.contains("\u{1B}") })
        #expect(plain.contains { $0.contains("Download .xip: \(url)") })
    }

    @Test
    func `a dialog dims everything behind its box`() {
        var model = model
        model.dialog = TUIDialog(.confirm(prompt: "Move Xcode 16.0 to the Trash?"))

        let lines = TUIRenderer(usesColors: true).render(model, width: 80, height: 24)

        #expect(lines[0].hasPrefix("\u{1B}[2m xcinfo"))
        #expect(lines.contains { $0.contains("\u{1B}[36m╭") })
        #expect(renderer.render(model, width: 80, height: 24).contains { $0.contains("╭") && !$0.contains("\u{1B}") })
    }

    @Test
    func `the help shows keys as chips`() {
        let entry = TUIEntry(kind: .notInstallable, xcode: .fixture("18.0", build: "18A1"))
        let renderer = TUIRenderer(usesColors: true)

        #expect(renderer.line(renderer.helpSpans(for: entry), width: 40)
            .hasPrefix(" \u{1B}[1;36m↑↓\u{1B}[0m\u{1B}[2m move\u{1B}[0m   \u{1B}[1;36mr\u{1B}[0m"))
    }

    @Test
    func `the help offers only the possible actions`() {
        let entry = TUIEntry(kind: .notInstallable, xcode: .fixture("18.0", build: "18A1"))

        #expect(renderer.help(for: entry) == " ↑↓ move   r refresh   q quit")
        #expect(renderer
            .help(for: TUIEntry(kind: .available, xcode: entry.xcode)) == " ↑↓ move   i install   d download   r refresh   q quit")
    }
}
