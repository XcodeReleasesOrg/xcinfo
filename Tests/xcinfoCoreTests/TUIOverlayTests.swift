import Foundation
import Testing
@testable import xcinfoCore
@testable import XCInfoTUI
import XcodeReleases

struct TUIOverlayTests {
    private var model: TUIModel {
        let entries = (0 ..< 60).map { TUIEntry(kind: .available, xcode: .fixture("26.\($0)", build: "17F\($0)")) }
        return TUIModel(sections: [TUISection(title: "Available", entries: entries)])
    }

    private func assertOverlayKeepsSurroundings(_ overlaid: TUIModel, width: Int, height: Int, usesColors: Bool) throws {
        let renderer = TUIRenderer(usesColors: usesColors)
        let base = renderer.render(model, width: width, height: height).map(\.strippingANSI)
        let lines = renderer.render(overlaid, width: width, height: height).map(\.strippingANSI)
        let top = try #require(lines.firstIndex { $0.contains("╭") })
        let bottom = try #require(lines.firstIndex { $0.contains("╰") })
        let left = try #require(lines[top].firstIndex(of: "╭")).utf16Offset(in: lines[top])
        let right = try #require(lines[top].firstIndex(of: "╮")).utf16Offset(in: lines[top]) + 1

        #expect(lines.count == height)
        for (index, line) in lines.enumerated() {
            #expect(line.count == width, "row \(index)")
            if (top ... bottom).contains(index) {
                #expect(String(line.prefix(left)) == String(base[index].prefix(left)), "row \(index)")
                #expect(String(line.dropFirst(right)) == String(base[index].dropFirst(right)), "row \(index)")
            } else {
                #expect(line == base[index], "row \(index)")
            }
        }
        if width >= 120 {
            #expect(lines[top].prefix(left).contains("26."))
        }
    }

    @Test(arguments: [(80, 24), (120, 40), (180, 50)], [false, true])
    func `the install setup covers only its box`(size: (Int, Int), usesColors: Bool) throws {
        var overlaid = model
        _ = overlaid.handle(.character("i"))
        try assertOverlayKeepsSurroundings(overlaid, width: size.0, height: size.1, usesColors: usesColors)
    }

    @Test(arguments: [(80, 24), (120, 40), (180, 50)])
    func `a dialog covers only its box`(size: (Int, Int)) throws {
        var overlaid = model
        overlaid.dialog = TUIDialog(.confirm(prompt: "Move Xcode 16.0 to the Trash?"))
        try assertOverlayKeepsSurroundings(overlaid, width: size.0, height: size.1, usesColors: true)
    }

    @Test(arguments: [
        ("abcdef", 2, "ab", "cdef"),
        ("a界b", 2, "a ", " b"),
        ("\u{1B}[7mabcd\u{1B}[0m", 2, "\u{1B}[7mab\u{1B}[0m\u{1B}[0m", "\u{1B}[7mcd\u{1B}[0m"),
        (
            "\u{1B}]8;;https://x.invalid\u{1B}\\ab\u{1B}]8;;\u{1B}\\",
            1,
            "\u{1B}]8;;https://x.invalid\u{1B}\\a\u{1B}]8;;\u{1B}\\\u{1B}[0m",
            "\u{1B}]8;;https://x.invalid\u{1B}\\b\u{1B}]8;;\u{1B}\\"
        )
    ])
    func `styled text is split by terminal columns`(text: String, column: Int, before: String, from: String) {
        #expect(text.columns(before: column) == before)
        #expect(text.columns(from: column) == from)
    }

    @Test(arguments: [("a界b", 4), ("\u{1B}[1;36m● 27.3\u{1B}[0m ★", 8), ("\u{1B}]8;;https://x.invalid\u{1B}\\link\u{1B}]8;;\u{1B}\\", 4)])
    func `the width of styled text counts terminal columns`(text: String, width: Int) {
        #expect(text.unstyledWidth == width)
    }
}

struct TUIDetailTests {
    @Test(arguments: [40, 60, 100])
    func `long links wrap after a slash and keep the file name visible`(width: Int) throws {
        let url = "https://download.developer.apple.com/Developer_Tools/Xcode_27.3_beta/Xcode_27.3_beta_Apple_silicon.xip"
        let xcode = Xcode.fixture("27.3", build: "27C5020n", download: url)
        let lines = TUIRenderer(usesColors: false).detailLines(TUIEntry(kind: .available, xcode: xcode), width: width)
        let start = try #require(lines.firstIndex(of: "  Download .xip:"))
        let wrapped = lines[(start + 1)...].prefix { $0.hasPrefix("    ") }

        #expect(wrapped.allSatisfy { $0.count <= width })
        #expect(wrapped.map { $0.trimmingCharacters(in: .whitespaces) }.joined() == url)
        #expect(wrapped.last?.hasSuffix("Xcode_27.3_beta_Apple_silicon.xip") == true)
    }

    @Test(arguments: [40, 60, 200])
    func `every line of a link points to the full address and leaves out the size`(width: Int) throws {
        let url = "https://download.developer.apple.com/Developer_Tools/Xcode_27.3/Xcode_27.3.xip"
        let xcode = Xcode.fixture("27.3", build: "27C47", download: url, size: 2_072_504_600)
        let lines = TUIRenderer(usesColors: true).detailSpans(TUIEntry(kind: .available, xcode: xcode), activeXcode: nil, width: width)
        let start = try #require(lines.firstIndex { $0.plainText.hasPrefix("  Download .xip:") })
        let rows = Array(lines[start...].prefix { !$0.isEmpty }.filter { !$0.plainText.hasPrefix("  SHA-1") })
        let spans = rows.flatMap(\.self)

        #expect(spans.filter { $0.link != nil }.map(\.text).joined() == url)
        #expect(spans.allSatisfy { $0.link == nil || $0.link?.absoluteString == url })
        #expect(spans.filter { $0.link != nil }.allSatisfy { !$0.text.contains("GB") })
        #expect(spans.map(\.text).joined().contains(" (2.07 GB)"))
    }

    @Test
    func `wrapped links are hyperlinks on every line only with colors`() {
        let url = "https://download.developer.apple.com/Developer_Tools/Xcode_27.3/Xcode_27.3.xip"
        let entry = TUIEntry(kind: .available, xcode: .fixture("27.3", build: "27C47", download: url, size: 2_072_504_600))
        let model = TUIModel(sections: [TUISection(title: "Available", entries: [entry])])

        let colored = TUIRenderer(usesColors: true).render(model, width: 100, height: 30)
        let plain = TUIRenderer(usesColors: false).render(model, width: 100, height: 30)

        #expect(colored.count { $0.contains("\u{1B}]8;;\(url)\u{1B}\\") } >= 2)
        #expect(!colored.contains { $0.contains("GB)\u{1B}[0m\u{1B}]8;;\u{1B}\\") })
        #expect(!plain.joined().contains("\u{1B}"))
    }
}
