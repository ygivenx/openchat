import Foundation
import XCTest
@testable import OpenChatCore

final class ToolTests: XCTestCase {
    func testLocalHostsAreRefused() async {
        for host in ["localhost", "127.0.0.1", "192.168.1.1", "2130706433", "0x7f.1", "[::1]"] {
            let result = await SafetyGuard.checkHost(host)
            XCTAssertNotNil(result, host)
        }
        let result = await SafetyGuard.checkHost("1.1.1.1")
        XCTAssertNil(result)
    }

    func testOnlyPublicAddressesAreAllowed() {
        func isPublic(_ text: String) -> Bool {
            let family = text.contains(":") ? AF_INET6 : AF_INET
            var bytes = [UInt8](repeating: 0, count: family == AF_INET6 ? 16 : 4)
            XCTAssertEqual(inet_pton(family, text, &bytes), 1, text)
            return SafetyGuard.isPublicAddress(bytes)
        }
        for address in [
            "0.0.0.0", "10.0.0.1", "100.64.0.1", "127.0.0.1", "169.254.169.254", "172.16.0.1",
            "192.168.1.1", "255.255.255.255", "::", "::1", "fe80::1", "fd00::1",
            "::ffff:127.0.0.1", "64:ff9b::7f00:1", "2002:c0a8:101::1",
        ] {
            XCTAssertFalse(isPublic(address), address)
        }
        for address in ["1.1.1.1", "172.32.0.1", "2606:4700::1111", "::ffff:8.8.8.8"] {
            XCTAssertTrue(isPublic(address), address)
        }
    }

    func testURLChecks() throws {
        func check(_ url: String) throws -> String? {
            SafetyGuard.checkURL(try XCTUnwrap(URL(string: url)))
        }
        XCTAssertNil(try check("https://example.com/?q=4chan.org"))
        for bad in [
            "https://www.4chan.org/b", "file:///etc/passwd", "ftp://example.com",
            "https://user:pass@example.com",
        ] {
            XCTAssertNotNil(try check(bad), bad)
        }
        XCTAssertNil(SafetyGuard.checkQuery("how does cp work"))
    }

    func testHTMLBecomesText() {
        let html = """
        <HEAD><title>x</title></HEAD><header>Top</header><p>a &amp; b&nbsp;c</p>
        <script>
        if (a<b) {}
        </SCRIPT><!-- <p>no</p> --><div>w<b>or</b>d &#x1F980; 1 < 2 &amp;lt; &bogus;</div><style>x
        """
        XCTAssertEqual(HTMLText.plain(html), "Top\na & b c\nword 🦀 1 < 2 &lt; &bogus;")
        XCTAssertEqual(HTMLText.plain("&;&"), "&;&")
    }

    func testSearchResultsKeepLinksAndWholeSnippets() {
        let page = """
        <a class="result__a" href="//duckduckgo.com/y.js?ad=1">Ad</a>
        <a rel="nofollow" class="result__a" \
        href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.swift.org%2F&amp;rut=1">Swift <b>org</b></a>
        <a class="result__snippet" href="x">A <b>fast</b> language.</a>
        """
        XCTAssertEqual(HTMLText.searchResults(in: page), [
            .init(title: "Swift org", url: "https://www.swift.org/", snippet: "A fast language."),
        ])
    }

    func testArgumentsAndFilenames() {
        XCTAssertEqual(
            LocalTools.arguments(#"{"a":"x","b":2,"c":null}"#),
            ["a": "x", "b": "2"]
        )
        XCTAssertEqual(LocalTools.arguments("nonsense"), [:])
        XCTAssertEqual(SafetyGuard.filename("../../.zshrc"), "zshrc")
        XCTAssertEqual(SafetyGuard.filename("a/report.md"), "report.md")
        XCTAssertEqual(SafetyGuard.filename("../"), "output.md")
    }

    func testMemory() throws {
        let directory = try temporaryDirectory()
        let memory = MemoryStore(directory: directory)
        XCTAssertEqual(memory.recall(), "No saved memory.")
        for number in 0..<105 { XCTAssertTrue(memory.remember("fact \(number)")) }
        XCTAssertTrue(memory.remember("fact 50"))
        XCTAssertEqual(memory.items.count, 100)
        memory.forget("fact 50")
        XCTAssertEqual(MemoryStore(directory: directory).items.count, 99)
    }
}

extension XCTestCase {
    /// A folder that is deleted after the test.
    func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenChatTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func temporaryDefaults() -> UserDefaults {
        let name = "OpenChatTests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }
}
