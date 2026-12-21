//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation
import XcodeReleases

struct DownloadSource: Equatable {
    let candidates: [Link]
    let note: String?

    var link: Link {
        candidates[0]
    }

    var fallbacks: [Link] {
        Array(candidates.dropFirst())
    }

    init(listed: [Link], offered: [URL]?, format: ArchiveFormat? = nil) throws {
        let offered = (offered ?? []).filter { ArchiveFormat(rawValue: $0.pathExtension.lowercased()) != nil }
        let available = offered.isEmpty ? listed : Self.available(listed: listed, offered: offered)
        let names = available.map(\.url.lastPathComponent)
        if let format {
            let matching = available.filter { $0.archiveFormat == format }
            guard !matching.isEmpty else {
                throw CoreError.archiveFormatNotOffered(format, offered: names)
            }
            candidates = matching
            note = "Downloading the .\(format.rawValue) as requested."
            return
        }
        guard let first = available.first else { throw CoreError.invalidDownloadURL }
        candidates = available
        note = switch (first.archiveFormat, available.count) {
        case (.xip, 2...):
            "Apple offers this version as \(names.joined(separator: " and ")). Downloading the .xip first; the others are the fallback."
        case (.aea, _) where listed.contains(where: { $0.archiveFormat == .xip }):
            "Apple offers this version only as .aea. Downloading \(names[0])."
        default:
            nil
        }
    }

    private static func available(listed: [Link], offered: [URL]) -> [Link] {
        let listedURLs = Set(listed.map(\.url))
        let unlisted = offered.filter { !listedURLs.contains($0) }
            .map { Link(url: $0, architectures: nil, sizeInBytes: nil, checksums: nil, kind: .xcode) }
        let candidates = listed.filter { offered.contains($0.url) } + unlisted
        return candidates.filter { $0.archiveFormat == .xip } + candidates.filter { $0.archiveFormat == .aea }
    }
}
