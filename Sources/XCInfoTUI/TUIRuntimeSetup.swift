//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation
import xcinfoCore
import XcodeReleases

public struct TUIRuntimeSetup: Sendable, Equatable {
    public enum Result: Sendable, Equatable {
        case start([SimulatorPlatform])
        case cancel
    }

    public let application: XcodeApplication
    public private(set) var runtimes: [SimulatorPlatform] = [.iOS]
    public private(set) var focus = SimulatorPlatform.iOS

    public init(application: XcodeApplication) {
        self.application = application
    }

    public mutating func handle(_ key: Key) -> Result? {
        let platforms = SimulatorPlatform.allCases
        switch key {
        case .escape, .interrupt:
            return .cancel
        case .enter:
            return runtimes.isEmpty ? nil : .start(runtimes)
        case .tab, .down:
            focus = platforms[(platforms.firstIndex(of: focus)! + 1) % platforms.count]
        case .up:
            focus = platforms[(platforms.firstIndex(of: focus)! + platforms.count - 1) % platforms.count]
        case .character(" "):
            runtimes = runtimes.contains(focus)
                ? runtimes.filter { $0 != focus }
                : platforms.filter { runtimes.contains($0) || $0 == focus }
        default:
            break
        }
        return nil
    }

    func lines() -> [String] {
        ["Simulator runtimes for Xcode \(application.xcode.displayName)", ""]
            + SimulatorPlatform.allCases.map { platform in
                "\(focus == platform ? "›" : " ") [\(runtimes.contains(platform) ? "x" : " ")] \(platform.rawValue)"
            }
            + ["", "Downloaded and installed with this Xcode's xcodebuild.", "↑↓ move · Space toggle · Return start · Esc cancel"]
    }
}
