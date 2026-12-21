//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import ArgumentParser
import Foundation
import XCIFoundation
import xcinfoCore

extension XCInfo {
    struct Runtimes: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Install simulator runtimes for an installed Xcode",
            discussion: """
            Downloads and installs simulator runtimes for an installed Xcode 26 or later with that Xcode's \
            `xcodebuild -downloadPlatform`. No Apple sign-in through xcinfo is needed. With several matching Xcodes, xcinfo asks which one to use.
            """
        )

        @Argument(help: "The version or build number of an installed Xcode, or `latest`.")
        var xcodeVersion: String

        @Argument(
            help: ArgumentHelp(
                "The runtimes to install: ios, watchos, tvos, visionos, separated by commas or spaces, or all.",
                valueName: "platforms"
            ),
            transform: SimulatorPlatform.list
        )
        var platformLists: [[SimulatorPlatform]]

        var platforms: [SimulatorPlatform] {
            platformLists.combined
        }

        @Flag(name: .customLong("apple-silicon"), help: "Install the arm64 variant of the runtimes.")
        var prefersAppleSilicon: Bool = false

        @Flag(name: .customLong("universal"), help: "Install the universal variant of the runtimes (Apple silicon and Intel).")
        var prefersUniversal: Bool = false

        @OptionGroup
        var listOptions: ListOptions

        @OptionGroup
        var globals: DefaultOptions

        mutating func validate() throws {
            guard !platforms.isEmpty else {
                throw ValidationError("Name at least one simulator runtime: ios, watchos, tvos, visionos, or all.")
            }
            guard !(prefersAppleSilicon && prefersUniversal) else {
                throw ValidationError("Use either --apple-silicon or --universal, not both.")
            }
        }

        func run() async throws {
            try await globals.run { core, output in
                let application = try await core.installRuntimes(
                    platforms,
                    forInstalled: xcodeVersion.lowercased(),
                    architecture: prefersUniversal ? .universal : prefersAppleSilicon ? .appleSilicon : nil,
                    updateVersionList: listOptions.updateList
                )
                if output.options.isJSON {
                    try output.printJSON(ApplicationPayload(application))
                }
            }
        }
    }
}
