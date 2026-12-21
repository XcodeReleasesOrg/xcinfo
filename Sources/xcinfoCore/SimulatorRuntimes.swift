//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation
import XCIFoundation
import XcodeReleases

public enum SimulatorPlatform: String, CaseIterable, Sendable, Hashable {
    case iOS
    case watchOS
    case tvOS
    case visionOS

    public init?(argument: String) {
        guard let platform = Self.allCases.first(where: { $0.rawValue.lowercased() == argument.lowercased() }) else { return nil }
        self = platform
    }
}

public extension [SimulatorPlatform] {
    init?(argument: String) {
        let names = argument.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if names.map({ $0.lowercased() }) == ["all"] {
            self = SimulatorPlatform.allCases
            return
        }
        let platforms = names.compactMap(SimulatorPlatform.init(argument:))
        guard !platforms.isEmpty, platforms.count == names.count else { return nil }
        self = SimulatorPlatform.allCases.filter(platforms.contains)
    }

    var argument: String {
        Set(self) == Set(SimulatorPlatform.allCases) ? "all" : map { $0.rawValue.lowercased() }.joined(separator: ",")
    }
}

public extension Xcode {
    static let firstVersionWithRuntimeDownloads = 26

    var supportsRuntimeDownloads: Bool {
        (version.number?.split(separator: ".").first.flatMap { Int($0) } ?? 0) >= Self.firstVersionWithRuntimeDownloads
    }
}

extension XcodeArchitecture {
    var runtimeVariant: String {
        switch self {
        case .appleSilicon: "arm64"
        case .universal: "universal"
        }
    }
}

extension String {
    var progressPercentage: Double? {
        guard
            let match = matches(of: /(\d+(?:[.,]\d+)?)[\s\u{00A0}\u{202F}]?%/).last,
            let value = Double(match.1.replacing(",", with: "."))
        else { return nil }
        return min(max(value / 100, 0), 1)
    }
}

extension Core {
    func downloadRuntimes(
        _ platforms: [SimulatorPlatform],
        for application: XcodeApplication,
        architecture: XcodeArchitecture?
    ) async throws
        -> [SimulatorPlatform]
    {
        guard !platforms.isEmpty else { return [] }
        logger.beginSection("Simulator runtimes")
        var failed: [SimulatorPlatform] = []
        for platform in platforms {
            try Task.checkCancellation()
            if try await !installRuntime(platform, xcodeURL: application.url, architecture: architecture) {
                failed.append(platform)
            }
        }
        if !failed.isEmpty {
            logger.warn(
                "Xcode \(application.xcode.displayName) is installed, but the \(failed.map(\.rawValue).joined(separator: ", ")) simulator runtime could not be installed. Try again with: xcinfo runtimes \(application.xcode.version.number ?? application.xcode.displayVersion) \(failed.argument)"
            )
        }
        return failed
    }

    /// Downloads and installs simulator runtimes for an installed Xcode 26 or later and fails when one of them could not be installed.
    public func installRuntimes(
        _ platforms: [SimulatorPlatform],
        for application: XcodeApplication,
        architecture: XcodeArchitecture?
    ) async throws {
        guard application.xcode.supportsRuntimeDownloads else {
            throw CoreError.runtimesNeedNewerXcode(application.xcode.displayName)
        }
        let failed = try await downloadRuntimes(platforms, for: application, architecture: architecture)
        guard failed.isEmpty else {
            throw CoreError.runtimesFailed(failed.map(\.rawValue))
        }
        logger
            .success(
                "Installed the \(platforms.map(\.rawValue).joined(separator: ", ")) simulator runtime for Xcode \(application.xcode.displayName)."
            )
    }

    private func installRuntime(_ platform: SimulatorPlatform, xcodeURL: URL, architecture: XcodeArchitecture?) async throws -> Bool {
        let xcodebuild = xcodeURL.appendingPathComponent("Contents/Developer/usr/bin/xcodebuild").path
        let arguments = ["-downloadPlatform", platform.rawValue] + (architecture.map { ["-architectureVariant", $0.runtimeVariant] } ?? [])
        let title = "\(platform.rawValue) Simulator"
        logger.log("Downloading and installing the \(platform.rawValue) simulator runtime with xcodebuild.")
        var pending = Data()
        var lastLines: [String] = []
        var exitStatus: Int32 = -1
        var milestones = ProgressMilestones()
        do {
            for try await event in processes.stream(xcodebuild, arguments) {
                switch event {
                case let .output(data):
                    pending.append(data)
                    guard let end = pending.lastIndex(where: { $0 == 0x0a || $0 == 0x0d }) else { continue }
                    let text = String(decoding: pending[..<end], as: UTF8.self)
                    pending = Data(pending[pending.index(after: end)...])
                    for line in text.split(whereSeparator: \.isNewline).map(String.init) where !line.isEmpty {
                        if let fraction = line.progressPercentage {
                            logger.progress(OutputProgress(
                                title: title,
                                fraction: min(fraction, 0.999),
                                isMilestone: milestones.reached(fraction)
                            ))
                        } else {
                            logger.verbose(line)
                            lastLines = Array((lastLines + [line]).suffix(3))
                        }
                    }
                case let .exit(status):
                    exitStatus = status
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.warn("xcodebuild could not be started for the \(platform.rawValue) simulator runtime: \(error.localizedDescription)")
            return false
        }
        try Task.checkCancellation()
        guard exitStatus == EXIT_SUCCESS else {
            let reason = lastLines.last.map { ": \($0)" } ?? "."
            logger.warn("xcodebuild failed to install the \(platform.rawValue) simulator runtime (exit status \(exitStatus))\(reason)")
            return false
        }
        logger.progress(OutputProgress(title: title, fraction: 1, detail: "installed", isFinished: true))
        return true
    }
}
