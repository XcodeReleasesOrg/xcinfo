//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation

extension TUIRenderer {
    enum Style {
        case plain
        case strong
        case dim
        case accent
        case heading
        case rule
        case label
        case value
        case link
        case success
        case warning
        case error
        case betaTag
        case candidateTag
        case finalTag
        case installed
        case notInstallable
        case star
        case key
        case headerTitle
        case headerText
        case border
        case choice

        var code: String {
            switch self {
            case .plain: ""
            case .strong, .value: "1"
            case .dim, .label, .rule: "2"
            case .accent, .border: "36"
            case .heading, .key: "1;36"
            case .link: "4;36"
            case .success, .installed, .finalTag: "32"
            case .warning, .betaTag: "33"
            case .error: "31"
            case .notInstallable: "2;31"
            case .candidateTag: "35"
            case .star: "1;33"
            case .headerTitle: "1;97"
            case .headerText: "97"
            case .choice: "1;30;46"
            }
        }
    }

    enum Background {
        case header
        case selection

        var code: String {
            switch self {
            case .header: "48;5;30"
            case .selection: "48;5;237"
            }
        }
    }

    struct Span: Equatable {
        var text: String
        var style: Style
        var link: URL?

        init(_ text: String, _ style: Style = .plain, link: URL? = nil) {
            self.text = text
            self.style = style
            self.link = link
        }
    }

    func paint(_ span: Span, background: Background? = nil) -> String {
        guard usesColors, !span.text.isEmpty else { return span.text }
        let codes = [span.style.code, background?.code ?? ""].filter { !$0.isEmpty }
        let text = codes.isEmpty ? span.text : "\u{1B}[\(codes.joined(separator: ";"))m\(span.text)\u{1B}[0m"
        guard let link = span.link else { return text }
        return "\u{1B}]8;;\(link.absoluteString)\u{1B}\\\(text)\u{1B}]8;;\u{1B}\\"
    }

    func paint(_ text: String, _ style: Style, background: Background? = nil) -> String {
        paint(Span(text, style), background: background)
    }

    func line(_ spans: [Span], width: Int, background: Background? = nil) -> String {
        let total = spans.reduce(0) { $0 + $1.text.count }
        let isTruncated = total > width
        var budget = isTruncated ? max(0, width - 1) : width
        var result = ""
        var lastStyle = Style.plain
        for span in spans where budget > 0 {
            var piece = span
            piece.text = String(span.text.prefix(budget))
            budget -= piece.text.count
            result += paint(piece, background: background)
            lastStyle = span.style
        }
        if isTruncated, width > 0 {
            result += paint("…", lastStyle, background: background)
        }
        let used = min(total, width)
        if used < width {
            result += paint(String(repeating: " ", count: width - used), .plain, background: background)
        }
        return result
    }
}

extension [TUIRenderer.Span] {
    var plainText: String {
        map(\.text).joined()
    }
}
