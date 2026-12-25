import Foundation

/// Turns HTML into plain text: drops scripts and markup and keeps line breaks.
enum HTMLText {
    private static let breaks = "p|br|div|li|tr|h[1-6]|section|article|ul|ol|table|pre|blockquote"

    static func plain(_ html: String) -> String {
        var text = html
        func replace(_ pattern: String, _ replacement: String) {
            text = text.replacingOccurrences(
                of: pattern,
                with: replacement,
                options: [.regularExpression, .caseInsensitive]
            )
        }
        replace("(?s)<!--.*?(-->|$)", " ")
        // `.` does not match a line break by default, and scripts have many.
        replace("(?s)<(script|style|noscript|svg|template|head)\\b.*?(</\\1\\s*>|$)", " ")
        replace("</?(\(breaks))\\b[^>]*>", "\n")
        replace("</?t[dh]\\b[^>]*>", " ")
        replace("</?[a-z!][^>]*>", "")
        return decodeEntities(text)
            .components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private static let entities: [Substring: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
    ]

    /// Decodes each entity once, so `&amp;lt;` becomes `&lt;` and not `<`.
    static func decodeEntities(_ text: String) -> String {
        var result = ""
        var rest = text[...]
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            if let end = rest.prefix(12).firstIndex(of: ";"),
               let decoded = decode(rest[rest.index(after: start)..<end]) {
                result += decoded
                rest = rest[rest.index(after: end)...]
            } else {
                result += "&"
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }

    private static func decode(_ name: Substring) -> String? {
        if let known = entities[name] { return known }
        guard name.hasPrefix("#") else { return nil }
        let number = name.dropFirst()
        let code = number.lowercased().hasPrefix("x")
            ? UInt32(number.dropFirst(), radix: 16)
            : UInt32(number)
        return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
    }

    struct SearchResult: Equatable {
        let title: String
        let url: String
        let snippet: String
    }

    /// Reads the result list of DuckDuckGo's HTML page.
    static func searchResults(in page: String) -> [SearchResult] {
        page.components(separatedBy: "class=\"result__a\"").dropFirst().compactMap { block in
            guard let tagEnd = block.firstIndex(of: ">"),
                  let title = element(block[tagEnd...]),
                  let href = block[..<tagEnd].range(of: "href=\"") else { return nil }
            let link = decodeEntities(String(
                block[href.upperBound..<tagEnd].prefix { $0 != "\"" }
            ))
            guard let url = target(of: link) else { return nil }
            let snippet = block.range(of: "class=\"result__snippet\"")
                .flatMap { element(block[$0.upperBound...]) } ?? ""
            return SearchResult(title: title, url: url, snippet: snippet)
        }
    }

    /// The text from the end of an opening tag to the next `</a>`.
    private static func element(_ text: Substring) -> String? {
        guard let start = text.firstIndex(of: ">"),
              let end = text.range(of: "</a>"), start < end.lowerBound else { return nil }
        let inner = text[text.index(after: start)..<end.lowerBound]
        return plain(String(inner)).replacingOccurrences(of: "\n", with: " ")
    }

    /// Result links go through a redirect that carries the real address in `uddg`.
    private static func target(of link: String) -> String? {
        let absolute = link.hasPrefix("//") ? "https:" + link : link
        guard let parts = URLComponents(string: absolute) else { return nil }
        if parts.path == "/y.js" { return nil } // An advertisement
        return parts.queryItems?.first { $0.name == "uddg" }?.value ?? absolute
    }
}
