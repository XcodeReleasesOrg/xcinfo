//
//  Copyright © 2026 xcodereleases.com
//  LGPL-3.0 license - see COPYING.LESSER
//

import Foundation
import XCIFoundation
import xcinfoCore
import XcodeReleases

// annotations.

public struct TUIRenderer: Sendable {
    public var usesColors: Bool

    public init(usesColors: Bool) {
        self.usesColors = usesColors
    }

    public static let minimumWidth = 40
    public static let minimumHeight = 8

    static let spinnerFrames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

    public func render(_ model: TUIModel, width: Int, height: Int) -> [String] {
        guard width >= Self.minimumWidth, height >= Self.minimumHeight else {
            let message = String("Terminal too small. Enlarge the window or press q to quit.".prefix(max(0, width)))
            return [message.padded(to: width)] + Array(
                repeating: String(repeating: " ", count: max(0, width)),
                count: max(0, height - 1)
            )
        }

        let bodyHeight = height - 3
        var lines = [header(model, width: width)]
        if let activity = model.activity {
            let listWidth = width >= 90 ? max(28, width / 3) : 0
            let panelWidth = listWidth > 0 ? width - listWidth - 1 : width
            let panel = activityPanel(activity, width: panelWidth, height: bodyHeight)
            if listWidth > 0 {
                let list = listLines(model, width: listWidth, height: bodyHeight, isDimmed: true)
                lines += zip(list, panel).map { $0 + " " + $1 }
            } else {
                lines += panel
            }
            lines.append((model.status ?? "").truncated(to: width).padded(to: width))
            lines.append(line(activityHelp(activity), width: width))
            if let dialog = model.dialog {
                overlay(box(dialog, width: width), on: &lines, height: height)
            }
            return lines
        }
        let listWidth = width >= 90 ? max(32, width * 2 / 5) : width
        let detailWidth = width - listWidth - 3

        let list = listLines(model, width: listWidth, height: bodyHeight, isDimmed: false)
        let details = detailWidth > 0 ? detailSpans(model.selectedEntry, activeXcode: model.activeXcode, width: detailWidth) : []
        for index in 0 ..< bodyHeight {
            var text = list[index]
            if detailWidth > 0 {
                let detail = details.indices.contains(index) ? details[index] : []
                text += paint(" │ ", .rule) + line(detail, width: detailWidth)
            }
            lines.append(text)
        }
        lines.append((model.status ?? "").truncated(to: width).padded(to: width))
        lines.append(line(helpSpans(for: model.selectedEntry), width: width))
        if let dialog = model.dialog {
            overlay(box(dialog, width: width), on: &lines, height: height)
        } else if let setup = model.runtimeSetup {
            overlay(box(setup.lines(), width: width), on: &lines, height: height)
        } else if let setup = model.installSetup {
            overlay(
                box(setup.lines(fieldWidth: max(10, min(56, width - 18))), width: width),
                on: &lines,
                height: height
            )
        }
        return lines
    }

    func header(_ model: TUIModel, width: Int) -> String {
        let title = [Span(" xcinfo", .headerTitle), Span(" — Xcode versions", .headerText)]
        let count = { (name: String) in model.sections.first { $0.title == name }?.entries.count ?? 0 }
        let counts = "\(count("Installed")) installed · \(count("Available")) available"
        let active = model.activeXcode.flatMap { url in model.entries.first { $0.kind == .installed(url) } }
        let candidates: [[Span]] = [
            active
                .map { [Span("\(counts) · ", .headerText), Span("★", .headerTitle), Span(" Xcode \($0.xcode.displayName) ", .headerText)] },
            [Span("\(counts) ", .headerText)],
            []
        ].compactMap(\.self)
        let titleWidth = title.plainText.count
        let right = candidates.first { titleWidth + 2 + $0.plainText.count <= width } ?? []
        let gap = max(0, width - titleWidth - right.plainText.count)
        return line(title + [Span(String(repeating: " ", count: gap), .headerText)] + right, width: width, background: .header)
    }

    func activityPanel(_ activity: TUIActivity, width: Int, height: Int) -> [String] {
        let inner = max(10, width - 4)
        var progressContent: [[Span]] = []
        if let progress = activity.progress {
            let barWidth = max(6, min(40, inner - 22))
            let display = ProgressDisplay(ratio: progress.fraction, width: barWidth)
            progressContent = [
                [],
                [
                    Span("\(progress.title) ", .strong),
                    Span("["),
                    Span(display.bar, .accent),
                    Span("] "),
                    Span(display.percentage, .strong)
                ]
            ]
            if let detail = progress.detail {
                progressContent.append([Span(detail.replacingOccurrences(of: ", ", with: " · "), .dim)])
            }
        }
        let spinner = Self.spinnerFrames[activity.spinnerPhase % Self.spinnerFrames.count]
        var content: [[Span]] = if activity.steps.count + progressContent.count <= max(0, height - 2) {
            activity.steps.map { step in
                switch step.state {
                case .pending: [Span("· \(step.name)", .dim)]
                case .running: [Span(spinner + " ", .accent), Span(step.name, .strong)]
                case .done: [Span("✓ ", .success), Span(step.name)]
                case .failed: [Span("✗ \(step.name)", .error)]
                }
            }
        } else if let current = activity.steps.firstIndex(where: { $0.state == .running || $0.state == .failed }) {
            [[
                activity.steps[current].state == .running ? Span(spinner + " ", .accent) : Span("✗ ", .error),
                Span(activity.steps[current].name, .strong),
                Span(" (\(current + 1) of \(activity.steps.count))", .dim)
            ]]
        } else {
            []
        }
        content += progressContent
        let fixed = content.count + 1
        let logHeight = max(0, height - 2 - fixed)
        let log = Array(activity.lines.flatMap { line -> [[Span]] in
            let text = prefix(for: line.kind) + line.text
            guard line.kind != .detail else { return [[Span(text, style(for: line.kind))]] }
            return text.wrapped(to: inner, indent: prefix(for: line.kind).count).map { [Span($0, style(for: line.kind))] }
        }.suffix(logHeight))
        if !log.isEmpty {
            content.append([])
            content += log
        }
        let title = " \(activity.title) ".truncated(to: inner + 2)
        let top = paint("╭", .border) + paint(title, .heading)
            + paint(String(repeating: "─", count: max(0, inner + 2 - title.count)) + "╮", .border)
        var lines = [top]
        for index in 0 ..< max(0, height - 2) {
            let spans = content.indices.contains(index) ? content[index] : []
            lines.append(paint("│", .border) + " " + line(spans, width: inner) + " " + paint("│", .border))
        }
        lines.append(paint("╰" + String(repeating: "─", count: inner + 2) + "╯", .border))
        return lines.map { line in
            line.unstyledWidth < width ? line + String(repeating: " ", count: width - line.unstyledWidth) : line
        }
    }

    func activityHelp(_ activity: TUIActivity) -> [Span] {
        switch activity.state {
        case .running:
            [Span(" "), Span("Esc", .key), Span(" or ", .dim), Span("Ctrl-C", .key), Span(" to stop", .dim)]
        case .stopping:
            [Span(" Stopping…", .dim)]
        case .finished:
            [Span(" "), Span("Return", .key), Span(" to go back to the list", .dim)]
        }
    }

    private func prefix(for kind: TUIActivity.Line.Kind) -> String {
        switch kind {
        case .section: ""
        case .plain, .detail: "  "
        case .success: "  "
        case .warning: "  ⚠ "
        case .error: "  ✗ "
        case .check(.running): "  … "
        case .check(.passed): "  ✓ "
        case .check(.failed): "  ✗ "
        }
    }

    private func style(for kind: TUIActivity.Line.Kind) -> Style {
        switch kind {
        case .section: .heading
        case .plain, .check(.running), .check(.passed): .plain
        case .detail: .dim
        case .success: .success
        case .warning: .warning
        case .error, .check(.failed): .error
        }
    }

    func box(_ dialog: TUIDialog, width: Int) -> [String] {
        let prompt = dialog.prompt.components(separatedBy: "\n").map { [Span($0, .strong)] }
        let lines = dialog.lines(fieldWidth: max(10, min(56, width - 10)))
        let body: [[Span]] = switch dialog.question {
        case .confirm:
            [confirmSpans(selection: dialog.selection)] + lines.dropFirst().map { [Span($0, .dim)] }
        case .choice:
            lines.dropLast().map { [Span($0, $0.hasPrefix("›") ? .heading : .plain)] } + [[Span(lines.last ?? "", .dim)]]
        case .text:
            [[Span(lines[0])], [Span(lines[1], .error)], [Span(lines[2], .dim)]]
        }
        return box(prompt + [[]] + body, width: width)
    }

    func confirmSpans(selection: Int) -> [Span] {
        let button = { (title: String, isSelected: Bool) in
            isSelected ? Span("[ \(title) ]", .choice) : Span("  \(title)  ", .dim)
        }
        return [button("Yes", selection == 0), Span(" "), button("No", selection != 0)]
    }

    func box(_ content: [String], width: Int) -> [String] {
        box(content.map { [Span($0)] }, width: width)
    }

    func box(_ content: [[Span]], width: Int) -> [String] {
        let innerWidth = max(20, min(width - 6, (content.map(\.plainText.count).max() ?? 0) + 2))
        let border = String(repeating: "─", count: innerWidth)
        return [paint("╭" + border + "╮", .border)]
            + content.map { paint("│", .border) + " " + line($0, width: innerWidth - 2) + " " + paint("│", .border) }
            + [paint("╰" + border + "╯", .border)]
    }

    private func overlay(_ box: [String], on lines: inout [String], height: Int) {
        guard let boxWidth = box.first?.unstyledWidth, let width = lines.first.map({ $0.unstyledWidth }) else { return }
        if usesColors {
            lines = lines.map { paint($0.unstyled, .dim) }
        }
        let top = max(1, (height - box.count) / 2)
        let left = max(0, (width - boxWidth) / 2)
        for (offset, row) in box.enumerated() where lines.indices.contains(top + offset) {
            let base = lines[top + offset]
            lines[top + offset] = base.columns(before: left) + row + base.columns(from: left + boxWidth)
        }
    }

    enum Row: Equatable {
        case section(String, count: Int)
        case entry(TUIEntry, index: Int)
        case message(String)
    }

    func listRows(_ model: TUIModel) -> [Row] {
        var rows: [Row] = []
        var entryIndex = 0
        for section in model.sections {
            rows.append(.section(section.title, count: section.entries.count))
            for entry in section.entries {
                rows.append(.entry(entry, index: entryIndex))
                entryIndex += 1
            }
        }
        if rows.isEmpty {
            rows.append(.message("No Xcode versions found."))
        }
        return rows
    }

    func listLines(_ model: TUIModel, width: Int, height: Int, isDimmed: Bool) -> [String] {
        let rows = listRows(model)
        let selectedRow = rows.firstIndex { row in
            guard case let .entry(_, index) = row else { return false }
            return index == model.selection
        } ?? 0
        let offset = min(max(0, selectedRow - height / 2), max(0, rows.count - height))
        let visibleRows = Array(rows.dropFirst(offset).prefix(height))
        let overflows = rows.count > height
        let rowWidth = overflows ? width - 1 : width
        let thumbHeight = max(1, height * height / max(1, rows.count))
        let thumbTop = overflows ? (height - thumbHeight) * offset / max(1, rows.count - height) : 0
        return (0 ..< height).map { index in
            var text = visibleRows.indices.contains(index)
                ? render(visibleRows[index], selection: model.selection, activeXcode: model.activeXcode, width: rowWidth)
                : String(repeating: " ", count: rowWidth)
            if overflows {
                text += (thumbTop ..< thumbTop + thumbHeight).contains(index) ? paint("┃", .accent) : paint("╎", .rule)
            }
            return isDimmed ? paint(text.unstyled, .dim) : text
        }
    }

    private func render(_ row: Row, selection: Int, activeXcode: URL?, width: Int) -> String {
        switch row {
        case let .section(title, count):
            let label = [Span("── ", .rule), Span(title, .heading), Span(" (\(count)) ", .dim)]
            let rule = String(repeating: "─", count: max(0, width - label.plainText.count))
            return line(label + [Span(rule, .rule)], width: width)
        case let .message(text):
            return line([Span(text, .dim)], width: width)
        case let .entry(entry, index):
            let isSelected = index == selection
            let background: Background? = isSelected ? .selection : nil
            let marker = isSelected ? Span(usesColors ? "▌" : "›", .accent) : Span(" ")
            let columns = entry.xcode.columns(width: width - 4)
            let right = columns.isEmpty ? "" : columns.map { "  " + $0 }.joined() + " "
            let name = entry.nameSpans(isActive: activeXcode.map { entry.kind == .installed($0) } ?? false)
            return line([marker, Span(" "), entry.glyph, Span(" ")], width: 4, background: background)
                + line(name, width: max(0, width - 4 - right.count), background: background)
                + line([Span(right, .dim)], width: right.count, background: background)
        }
    }

    func detailLines(_ entry: TUIEntry?, width: Int = .max) -> [String] {
        detailSpans(entry, activeXcode: nil, width: width).map(\.plainText)
    }

    func detailSpans(_ entry: TUIEntry?, activeXcode: URL?, width: Int = .max) -> [[Span]] {
        guard let entry else { return [] }
        let xcode = entry.xcode
        let isActive = activeXcode.map { entry.kind == .installed($0) } ?? false
        var lines: [[Span]] = [[Span(entry.title, .heading)] + (isActive ? [Span("  ★ active", .star)] : []), []]
        let releaseDate = xcode.releasedAt
            .formatted(Date.FormatStyle().year().month(.wide).day().locale(Locale(identifier: "en_US_POSIX")))
        lines.append([Span("Released:  ", .label), Span(releaseDate, .value)])
        lines.append([Span("Requires:  ", .label), Span("macOS \(xcode.requires)", .value)])
        switch entry.kind {
        case let .installed(url):
            let wrapped = "Installed: \(url.path)".pathWrapped(to: width, indent: 11)
            lines += wrapped.map { [Span(String($0.prefix(11)), .label), Span(String($0.dropFirst(11)), .value)] }
        case .available:
            lines.append([Span("Status:    ", .label), Span("available", .value)])
        case .notInstallable:
            lines.append([Span("Status:    ", .label), Span("not installable on this Mac", .error)])
        }
        if let sdks = xcode.sdks?.keyed(), !sdks.isEmpty {
            lines += [[], [Span("SDKs", .heading)]]
            lines += sdks.keys.sorted().map { [Span("  \($0): ", .label), Span(sdks[$0]?.first?.build ?? "", .value)] }
        }
        if let compilers = xcode.compilers?.keyed(), !compilers.isEmpty {
            lines += [[], [Span("Compilers", .heading)]]
            lines += compilers.keys.sorted().map {
                [Span("  \($0) \(compilers[$0]?.first?.number ?? ""): ", .label), Span(compilers[$0]?.first?.build ?? "", .value)]
            }
        }
        let groups = xcode.downloadLinks.map { link in
            link.detailRows.map { row in (row.label, row.value, row.label == link.downloadLabel ? link.url : nil) }
        } + [xcode.releaseNotes.map { [("Release notes", $0.url.absoluteString, Optional($0.url))] }].compactMap(\.self)
        let links = Array(groups.map { group in
            group.flatMap { label, value, url -> [[Span]] in
                let linkLength = url.map(\.absoluteString).flatMap { value.hasPrefix($0) ? $0.count : nil } ?? 0
                let inline = "  \(label): \(value)"
                guard inline.count > width else {
                    return [[Span("  \(label): ", .label)] + linkSpans(value, linkLength: linkLength, url: url)]
                }
                var consumed = 0
                return [[Span("  \(label):", .label)]] + "    \(value)".pathWrapped(to: width, indent: 4).map { line in
                    let piece = String(line.dropFirst(4))
                    defer { consumed += piece.count }
                    return [Span(String(line.prefix(4)))] + linkSpans(piece, linkLength: max(0, linkLength - consumed), url: url)
                }
            }
        }.joined(separator: [[]]))
        if !links.isEmpty {
            lines += [[], [Span("Links", .heading)]] + links
        }
        return lines
    }

    private func linkSpans(_ text: String, linkLength: Int, url: URL?) -> [Span] {
        let linked = String(text.prefix(linkLength))
        return [Span(linked, .link, link: url), Span(String(text.dropFirst(linked.count)), .value)]
    }

    func helpItems(for entry: TUIEntry?) -> [(key: String, label: String)] {
        var actions = [("↑↓", "move")]
        switch entry?.kind {
        case .available:
            actions += [("i", "install"), ("d", "download")]
        case .installed:
            actions += [("s", "switch"), ("t", "runtimes"), ("d", "download"), ("u", "uninstall")]
        case .notInstallable, .none:
            break
        }
        return actions + [("r", "refresh"), ("q", "quit")]
    }

    func help(for entry: TUIEntry?) -> String {
        helpSpans(for: entry).plainText
    }

    func helpSpans(for entry: TUIEntry?) -> [Span] {
        [Span(" ")] + helpItems(for: entry).enumerated().flatMap { index, item in
            (index > 0 ? [Span("   ")] : []) + [Span(item.key, .key), Span(" " + item.label, .dim)]
        }
    }
}

extension TUIEntry {
    var glyph: TUIRenderer.Span {
        switch kind {
        case .installed: TUIRenderer.Span("●", .installed)
        case .available: TUIRenderer.Span("○", .accent)
        case .notInstallable: TUIRenderer.Span("✕", .notInstallable)
        }
    }

    func nameSpans(isActive: Bool) -> [TUIRenderer.Span] {
        let release = xcode.release
        let (versionStyle, tagStyle): (TUIRenderer.Style, TUIRenderer.Style) = switch release {
        case .beta, .dp: (.dim, .betaTag)
        case .rc, .gmSeed: (.plain, .candidateTag)
        case .gm, .release: (.strong, .finalTag)
        case .unknown: (.dim, .dim)
        }
        return [TUIRenderer.Span(xcode.version.number ?? "", versionStyle)]
            + [release.displaySuffix.map { TUIRenderer.Span(" " + $0, tagStyle) }].compactMap(\.self)
            + [TUIRenderer.Span(" (\(xcode.version.build ?? ""))", .dim)]
            + [xcode.architecture.map { TUIRenderer.Span(" · \($0.label)", .dim) }].compactMap(\.self)
            + (isActive ? [TUIRenderer.Span(" ★", .star)] : [])
    }
}

extension Xcode {
    var shortReleaseDate: String {
        String(format: "%04d-%02d-%02d", releaseDate.year, releaseDate.month, releaseDate.day)
    }

    func columns(width: Int) -> [String] {
        let size = download?.formattedSize ?? ""
        return switch width {
        case 57...: [shortReleaseDate, String(repeating: " ", count: max(0, 8 - size.count)) + size]
        case 41...: [shortReleaseDate]
        default: []
        }
    }
}

extension String {
    func pathWrapped(to width: Int, indent: Int) -> [String] {
        guard count > width, width > indent + 8 else { return [self] }
        var lines: [String] = []
        var rest = Substring(self)
        while rest.count > width {
            let limit = rest.index(rest.startIndex, offsetBy: width)
            let minimum = rest.index(rest.startIndex, offsetBy: indent + 1)
            let end = rest[minimum ..< limit].lastIndex(of: "/").map { rest.index(after: $0) } ?? limit
            lines.append(String(rest[..<end]))
            rest = Substring(String(repeating: " ", count: indent)) + rest[end...]
        }
        return lines + [String(rest)]
    }

    func wrapped(to width: Int, indent: Int) -> [String] {
        guard count > width, width > indent + 4 else { return [self] }
        var lines: [String] = []
        var current = ""
        for word in split(separator: " ", omittingEmptySubsequences: false) {
            let candidate = current.isEmpty ? String(word) : current + " " + word
            if candidate.count <= width {
                current = candidate
                continue
            }
            if !current.isEmpty {
                lines.append(current)
            }
            var rest = String(repeating: " ", count: indent) + word
            while rest.count > width {
                lines.append(String(rest.prefix(width)))
                rest = String(repeating: " ", count: indent) + rest.dropFirst(width)
            }
            current = rest
        }
        if !current.isEmpty {
            lines.append(current)
        }
        return lines
    }

    var unstyledWidth: Int {
        unstyled.reduce(0) { $0 + $1.cellWidth }
    }

    func truncated(to width: Int) -> String {
        guard count > width else { return self }
        guard width > 1 else { return String(prefix(max(0, width))) }
        return String(prefix(width - 1)) + "…"
    }

    func padded(to width: Int) -> String {
        count >= width ? self : self + String(repeating: " ", count: width - count)
    }
}
