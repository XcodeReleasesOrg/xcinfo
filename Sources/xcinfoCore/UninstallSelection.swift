//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation
import XCIFoundation

struct XcodeSelectionState: Equatable {
    var isLinked: Bool
    var isSelected: Bool

    var isEmpty: Bool {
        !isLinked && !isSelected
    }
}

extension Core {
    var xcodeSymlinkURL: URL {
        fileSystem.applicationsDirectory().appendingPathComponent("Xcode.app")
    }

    func selectionState(of application: XcodeApplication) async -> XcodeSelectionState {
        let target = application.url.resolvingSymlinksInPath().path
        let link = xcodeSymlinkURL
        let isLinked = (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
            .map { URL(fileURLWithPath: $0, relativeTo: link.deletingLastPathComponent()).resolvingSymlinksInPath().path == target } ??
            false
        let developerDirectory = await (try? processes.run("xcode-select", ["-p"]))
            .flatMap { $0.exitStatus == EXIT_SUCCESS ? $0.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        let isSelected = developerDirectory.map { $0 == target || $0.hasPrefix(target + "/") } ?? false
        return XcodeSelectionState(isLinked: isLinked, isSelected: isSelected)
    }

    func replaceSelection(_ state: XcodeSelectionState, of removed: XcodeApplication, with remaining: [XcodeApplication]) async {
        guard !state.isEmpty else { return }
        let link = xcodeSymlinkURL
        let what = [state.isLinked ? "\(link.path) pointed to it" : nil, state.isSelected ? "xcode-select used it" : nil]
            .compactMap { $0 }.joined(separator: " and ")
        let candidates = remaining.filter { $0.url.standardizedFileURL != link.standardizedFileURL }.sortedNewestFirst()
        guard let replacement = candidates.first(where: \.xcode.isFinalRelease) ?? candidates.first else {
            if state.isLinked {
                try? FileManager.default.removeItem(at: link)
            }
            logger.warn("""
            Xcode \(removed.xcode.displayName) was the selected Xcode (\(what)) and no other Xcode is installed.\
            \(state.isLinked ? " The link was removed." : "")\(state.isSelected ? " xcode-select now falls back to the Command Line Tools." : "")
            """)
            return
        }
        let command = "xcinfo switch \(replacement.xcode.version.build?.lowercased() ?? replacement.xcode.displayName)"
        let switches: Bool
        do {
            switches = try await prompt.agree("""
            Xcode \(removed.xcode.displayName) was the selected Xcode (\(what)). \
            Switch to Xcode \(replacement.xcode.displayName) at \(replacement.url.path)?
            """)
        } catch {
            switches = false
        }
        guard switches else {
            logger.warn("No Xcode is selected now. Switch later with: \(command)")
            return
        }
        do {
            try await switchXcode(
                to: replacement,
                options: SwitchOptions(skipSymlinkCreation: !state.isLinked, skipXcodeSelection: !state.isSelected)
            )
        } catch {
            logger.warn("Switching to Xcode \(replacement.xcode.displayName) did not finish. Try again with: \(command)")
        }
    }
}
