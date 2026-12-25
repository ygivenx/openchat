import XCTest
@testable import OpenChatCore

final class MarkdownTests: XCTestCase {
    private func parse(_ text: String) -> [MarkdownBlock.Kind] {
        MarkdownParser.parse(text).map(\.kind)
    }

    func testBlocks() {
        let text = """
        # Title #
        One
        two

        - a
          more
          - b
        1. c
        - [x] done
        > q
        > r

        ---
        ## C#
        """
        XCTAssertEqual(parse(text), [
            .heading(level: 1, text: "Title"),
            .paragraph("One\ntwo"),
            .listItem(indent: 0, marker: "•", text: "a\nmore"),
            .listItem(indent: 1, marker: "•", text: "b"),
            .listItem(indent: 0, marker: "1.", text: "c"),
            .listItem(indent: 0, marker: "☑", text: "done"),
            .quote("q\nr"),
            .rule,
            .heading(level: 2, text: "C#"),
        ])
    }

    func testCode() {
        XCTAssertEqual(parse("```swift\n# no\n  x\n```\nend"), [
            .code(language: "swift", code: "# no\n  x"), .paragraph("end"),
        ])
        XCTAssertEqual(parse("````\n```\n````"), [.code(language: "", code: "```")])
        XCTAssertEqual(parse("- a\n  ```\n  x\n    y\n  ```"), [
            .listItem(indent: 0, marker: "•", text: "a"), .code(language: "", code: "x\n  y"),
        ])
        XCTAssertEqual(parse("```js\nstill writing"), [.code(language: "js", code: "still writing")])
    }

    func testTables() {
        XCTAssertEqual(parse("| a | b |\n|---|:-:|\n| 1 |\n| x \\| y | 2 | 3 |\nafter"), [
            .table(header: ["a", "b"], rows: [["1", ""], ["x | y", "2"]]), .paragraph("after"),
        ])
        XCTAssertEqual(parse("a | b"), [.paragraph("a | b")])
    }

    func testTextThatOnlyLooksLikeMarkup() {
        for text in ["#hashtag", "2024. was", "-5 degrees", "**bold**", "*", "``` a ```"] {
            let kinds = parse(text)
            if text == "2024. was" {
                XCTAssertEqual(kinds, [.listItem(indent: 0, marker: "2024.", text: "was")])
            } else {
                XCTAssertEqual(kinds, [.paragraph(text)])
            }
        }
        XCTAssertEqual(parse(""), [])
    }
}
