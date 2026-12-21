//
//  Copyright © 2022 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation
import Rainbow

public struct ProgressDisplay: Sendable {
    public var ratio: Double
    public let width: Int
    var partChars = [" ", "▏", "▎", "▍", "▌", "▋", "▊", "▉"]

    public init(ratio: Double, width: Int) {
        self.ratio = ratio
        self.width = width
    }

    public var representation: String {
        "[\(bar.cyan)] \(percentage)"
    }

    public var bar: String {
        let progress = min(1, max(0, ratio))
        let widthPercentage = progress * Double(width)
        let fullCharWidth = widthPercentage.rounded(.down)
        let partCharWidth = widthPercentage - fullCharWidth

        let partWidth = Int(partCharWidth * Double(partChars.count))
        let fullChars = String(repeating: "█", count: Int(fullCharWidth))
        guard fullCharWidth < Double(width) else { return fullChars }
        return fullChars + partChars[partWidth] + String(repeating: " ", count: Int(Double(width) - fullCharWidth - 1))
    }

    public var percentage: String {
        let filled = (min(1, max(0, ratio)) * Double(width)).rounded(.down)
        guard filled < Double(width) else { return "100.0%" }
        return ratio.formatted(.percent.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
    }
}
