import Foundation
import Testing

/// The scanner the source-scan pins share (SignOutCallSiteTests, FirestoreFactoryTests, ForbiddenAPIsTests).
@Suite("Swift source scan")
struct SwiftSourceScanTests {
    @Test("a match is found across lines and reports the line it starts on")
    func splitAcrossLines() {
        let scan = SwiftSourceScan("let a = 1\nsession\n    .signOut(\n        reason: .x)\n")
        #expect(scan.matches(of: ".signOut(reason:").map(\.line) == [3])
    }

    @Test("two matches on one line count twice")
    func twoOnOneLine() {
        #expect(SwiftSourceScan("a.f(); b.f()").count(of: ".f(") == 2)
    }

    @Test("line, nested block and doc comments hide a match")
    func comments() {
        let text = "// a.f()\n/// a.f()\n/* outer /* inner a.f() */ still a.f() */\nb.g()"
        let scan = SwiftSourceScan(text)
        #expect(scan.count(of: ".f(") == 0)
        #expect(scan.matches(of: ".g(").map(\.line) == [4])
    }

    @Test("a string literal hides a match: plain, escaped quote, multi-line and raw, and // inside it is no comment")
    func literals() {
        let text = #"""
        let a = "x.f() \" x.f()"
        let b = """
            x.f()
            """
        let c = #"x.f() "quoted" x.f()"#
        let d = "https://example.com"; y.f()
        """#
        let scan = SwiftSourceScan(text)
        #expect(scan.matches(of: ".f(").map(\.line) == [6])
    }

    @Test("keeping literals keeps their text for a pin that reads it, and #if stays code")
    func keptLiterals() {
        let scan = SwiftSourceScan("#if DEBUG\napp.buttons[\n  \"Save now\"]\n#endif", keepingStringLiterals: true)
        let match = try? #require(scan.matches(of: "app.buttons[\"").first)
        #expect(match?.line == 2)
        #expect(match?.following.prefix(9) == "Save now\"")
        #expect(SwiftSourceScan("#if DEBUG\nx.f()\n#endif").count(of: "#ifDEBUG") == 1)
    }
}
