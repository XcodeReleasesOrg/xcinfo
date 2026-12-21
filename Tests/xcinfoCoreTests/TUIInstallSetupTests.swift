import Foundation
import Testing
@testable import xcinfoCore
@testable import XCInfoTUI
import XcodeReleases

struct TUIInstallSetupTests {
    private let xcode = Xcode.fixture("27.3", build: "27C5035i", release: .beta(2))

    @Test
    func `the folder can be edited and both changes can be switched off`() {
        var setup = TUIInstallSetup(xcode: xcode)
        for _ in 0 ..< "/Applications".count {
            _ = setup.handle(.backspace)
        }
        for character in "~/xcinfo-test" {
            _ = setup.handle(.character(character))
        }
        _ = setup.handle(.tab)
        _ = setup.handle(.character(" "))
        _ = setup.handle(.tab)
        _ = setup.handle(.character(" "))

        let expected = TUIInstallOptions(folder: "~/xcinfo-test", createsSymlink: false, selectsXcode: false)
        #expect(setup.handle(.enter) == .start(expected))
    }

    @Test
    func `option-backspace and ctrl-u clear the folder without leaving the setup`() {
        var setup = TUIInstallSetup(xcode: xcode, options: TUIInstallOptions(folder: "/Volumes/External/Xcodes"))
        for key in Key.parse([0x1b, 0x7f]) {
            #expect(setup.handle(key) == nil)
        }
        #expect(setup.options.folder == "/Volumes/External/")
        #expect(setup.handle(.deleteToStart) == nil)
        #expect(setup.options.folder.isEmpty)
        #expect(setup.handle(.paste("/Applications")) == nil)
        #expect(setup.options.folder == "/Applications")
    }

    @Test
    func `a tilde folder is expanded`() {
        #expect(TUIInstallOptions(folder: "~/xcinfo-test").folderURL.path == "\(NSHomeDirectory())/xcinfo-test")
    }

    @Test(arguments: [Key.escape, .interrupt])
    func `the setup can be cancelled`(key: Key) {
        var setup = TUIInstallSetup(xcode: xcode)
        #expect(setup.handle(key) == .cancel)
    }

    @Test
    func `an empty folder cannot be started`() {
        var setup = TUIInstallSetup(xcode: xcode, options: TUIInstallOptions(folder: ""))
        #expect(setup.handle(.enter) == nil)
    }

    @Test
    func `the setup shows the folder and what will change before anything starts`() {
        var model = TUIModel(sections: [TUISection(title: "Available", entries: [TUIEntry(kind: .available, xcode: xcode)])])
        _ = model.handle(.character("i"))

        let lines = TUIRenderer(usesColors: false).render(model, width: 90, height: 24)

        #expect(lines.count == 24)
        #expect(lines.allSatisfy { $0.count == 90 })
        #expect(lines.contains { $0.contains("Folder: /Applications") })
        #expect(lines.contains { $0.contains("[x] Point /Applications/Xcode.app to it") })
        #expect(lines.contains { $0.contains("[x] Select it with xcode-select") })
        #expect(lines.contains { $0.contains("Return start · Esc cancel") })
    }

    @Test
    func `ios is preselected and the runtimes can be chosen for xcode 26 and later`() {
        var setup = TUIInstallSetup(xcode: xcode)
        #expect(setup.options.runtimes == [.iOS])
        for _ in 0 ..< 3 {
            _ = setup.handle(.tab)
        }
        _ = setup.handle(.character(" "))
        _ = setup.handle(.down)
        _ = setup.handle(.character(" "))
        _ = setup.handle(.down)
        _ = setup.handle(.down)
        _ = setup.handle(.character(" "))

        #expect(setup.handle(.enter) == .start(TUIInstallOptions(runtimes: [.watchOS, .visionOS])))
        #expect(setup.lines().contains("  Simulator runtimes, installed with xcodebuild:"))
        #expect(setup.lines().contains("  [x] watchOS"))
        #expect(setup.lines().contains("› [x] visionOS"))
        #expect(setup.lines().contains("  [ ] iOS"))
    }

    @Test
    func `xcode before 26 offers no runtimes`() {
        var setup = TUIInstallSetup(xcode: .fixture("16.4", build: "16F6"))
        for _ in 0 ..< 3 {
            _ = setup.handle(.tab)
        }

        #expect(setup.focus == .folder)
        #expect(!setup.lines().contains { $0.contains("Simulator runtimes") })
        #expect(setup.handle(.enter) == .start(TUIInstallOptions(runtimes: [])))
    }

    @Test
    func `the install activity has a runtimes step only with runtimes`() {
        #expect(TUICommand.install(xcode, TUIInstallOptions()).steps.last == "Runtimes")
        #expect(TUICommand.install(xcode, TUIInstallOptions(runtimes: [])).steps.last == "Set up")
    }
}

struct TUIRuntimeSetupTests {
    private let installed = XcodeApplication(
        url: URL(fileURLWithPath: "/Applications/Xcode-27.app"),
        xcode: .fixture("27.3", build: "27C47")
    )
    private let old = XcodeApplication(url: URL(fileURLWithPath: "/Applications/Xcode-16.app"), xcode: .fixture("16.4", build: "16F6"))

    @Test
    func `t opens the runtime choice for an installed xcode 26 and return starts it`() {
        var model = TUIModel(sections: [TUISection(
            title: "Installed",
            entries: [TUIEntry(kind: .installed(installed.url), xcode: installed.xcode)]
        )])

        #expect(model.handle(.character("t")) == nil)
        #expect(model.runtimeSetup?.runtimes == [.iOS])
        let lines = TUIRenderer(usesColors: false).render(model, width: 90, height: 24)
        #expect(lines.contains { $0.contains("Simulator runtimes for Xcode 27.3 (27C47)") })
        #expect(lines.contains { $0.contains("› [x] iOS") })
        _ = model.handle(.down)
        _ = model.handle(.character(" "))

        #expect(model.handle(.enter) == .runtimes(installed, [.iOS, .watchOS]))
        #expect(model.runtimeSetup == nil)
        #expect(TUICommand.runtimes(installed, [.iOS]).steps == ["Runtimes"])
    }

    @Test
    func `the runtime choice cannot start empty and can be cancelled`() {
        var setup = TUIRuntimeSetup(application: installed)
        _ = setup.handle(.character(" "))

        #expect(setup.runtimes.isEmpty)
        #expect(setup.handle(.enter) == nil)
        #expect(setup.handle(.escape) == .cancel)
    }

    @Test
    func `runtimes are refused for xcode before 26 and for versions that are not installed`() {
        var model = TUIModel(sections: [
            TUISection(title: "Installed", entries: [TUIEntry(kind: .installed(old.url), xcode: old.xcode)]),
            TUISection(title: "Available", entries: [TUIEntry(kind: .available, xcode: installed.xcode)])
        ])

        #expect(model.handle(.character("t")) == nil)
        #expect(model.status == "xcinfo installs simulator runtimes only for Xcode 26 or later.")
        _ = model.handle(.down)
        #expect(model.handle(.character("t")) == nil)
        #expect(model.status == "Simulator runtimes can be added to installed versions.")
        #expect(model.runtimeSetup == nil)
    }

    @Test
    func `the runtimes section becomes the runtimes step`() {
        var activity = TUIActivity(title: "Installing", steps: ["Set up", "Runtimes"])
        activity.apply(.section("Simulator runtimes"))

        #expect(activity.steps.map(\.state) == [.done, .running])
    }
}
