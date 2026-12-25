import Foundation

struct MarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case listItem(indent: Int, marker: String, text: String)
        case quote(String)
        case code(language: String, code: String)
        case table(header: [String], rows: [[String]])
        case rule
    }

    let id: Int
    let kind: Kind
}

/// Splits Markdown into blocks. Works on answers that are still being written, so a
/// code block without an end reaches to the end of the text.
enum MarkdownParser {
    static func parse(_ text: String) -> [MarkdownBlock] {
        var kinds: [MarkdownBlock.Kind] = []
        var paragraph: [String] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0

        func endParagraph() {
            if !paragraph.isEmpty { kinds.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            index += 1

            if trimmed.isEmpty {
                endParagraph()
            } else if let fence = Fence(trimmed) {
                endParagraph()
                let indent = line.prefix { $0 == " " }.count
                var code: [String] = []
                while index < lines.count, !fence.isClosed(by: lines[index]) {
                    // A block inside a list is indented as a whole.
                    let spaces = min(indent, lines[index].prefix { $0 == " " }.count)
                    code.append(String(lines[index].dropFirst(spaces)))
                    index += 1
                }
                index += 1
                kinds.append(.code(language: fence.language, code: code.joined(separator: "\n")))
            } else if let heading = heading(trimmed) {
                endParagraph()
                kinds.append(heading)
            } else if isRule(trimmed) {
                endParagraph()
                kinds.append(.rule)
            } else if trimmed.hasPrefix(">") {
                endParagraph()
                var quote = [trimmed]
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    guard next.hasPrefix(">") else { break }
                    quote.append(next)
                    index += 1
                }
                kinds.append(.quote(
                    quote.map { $0.dropFirst().trimmingCharacters(in: .whitespaces) }
                        .joined(separator: "\n")
                ))
            } else if trimmed.contains("|"), index < lines.count, isDivider(lines[index]) {
                endParagraph()
                let header = cells(trimmed)
                index += 1
                var rows: [[String]] = []
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    guard next.contains("|") else { break }
                    let row = cells(next) + Array(repeating: "", count: header.count)
                    rows.append(Array(row.prefix(header.count)))
                    index += 1
                }
                kinds.append(.table(header: header, rows: rows))
            } else if let item = listItem(line) {
                endParagraph()
                kinds.append(item)
            } else if paragraph.isEmpty, line.hasPrefix(" "),
                      case .listItem(let indent, let marker, let text)? = kinds.last {
                // An indented line after a list item belongs to it.
                kinds[kinds.count - 1] = .listItem(
                    indent: indent, marker: marker, text: text + "\n" + trimmed
                )
            } else {
                paragraph.append(line)
            }
        }
        endParagraph()
        return kinds.enumerated().map { MarkdownBlock(id: $0.offset, kind: $0.element) }
    }

    private struct Fence {
        let marker: Character
        let length: Int
        let language: String

        init?(_ line: String) {
            guard let first = line.first, first == "`" || first == "~" else { return nil }
            let length = line.prefix { $0 == first }.count
            let info = line.dropFirst(length)
            guard length >= 3, first == "~" || !info.contains("`") else { return nil }
            marker = first
            self.length = length
            language = info.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        }

        func isClosed(by line: String) -> Bool {
            let line = line.trimmingCharacters(in: .whitespaces)
            return line.count >= length && line.allSatisfy { $0 == marker }
        }
    }

    private static func heading(_ line: String) -> MarkdownBlock.Kind? {
        let level = line.prefix { $0 == "#" }.count
        let rest = line.dropFirst(level)
        guard (1...6).contains(level), rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // `## Title ##` is the same as `## Title`, but `# C#` keeps its sign.
        let unclosed = text.reversed().drop { $0 == "#" }
        if unclosed.count < text.count, unclosed.first == " " {
            text = String(unclosed.reversed()).trimmingCharacters(in: .whitespaces)
        }
        return .heading(level: level, text: text)
    }

    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    private static func isDivider(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.contains("|") && line.contains("-") && line.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var cells = [""]
        var isEscaped = false
        for character in line {
            if character == "|", !isEscaped {
                cells.append("")
            } else {
                if character == "|" { cells[cells.count - 1].removeLast() }
                cells[cells.count - 1].append(character)
            }
            isEscaped = character == "\\" && !isEscaped
        }
        if line.hasPrefix("|") { cells.removeFirst() }
        if cells.count > 1, cells.last?.allSatisfy({ $0 == " " }) == true { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func listItem(_ line: String) -> MarkdownBlock.Kind? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }
            .reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let content = line.drop { $0 == " " || $0 == "\t" }
        guard let space = content.firstIndex(of: " ") else { return nil }
        let mark = content[..<space]
        var text = content[space...].trimmingCharacters(in: .whitespaces)
        var marker: String
        if ["-", "*", "+"].contains(mark) {
            marker = "•"
        } else if let last = mark.last, last == "." || last == ")", (2...10).contains(mark.count),
                  mark.dropLast().allSatisfy({ ("0"..."9").contains($0) }) {
            marker = String(mark)
        } else {
            return nil
        }
        for (box, symbol) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where text.hasPrefix(box) {
            text = String(text.dropFirst(4))
            marker = symbol
        }
        return .listItem(indent: indent / 2, marker: marker, text: text)
    }
}
