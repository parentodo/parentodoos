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

    private static func sdkLines(_ text: String, of needle: String = "Firestore.firestore(") -> [Int] {
        SwiftSourceScan(text).matches(of: needle).map(\.line)
    }

    @Test("the code in a string interpolation is code, and a quote or // in it does not end the literal")
    func interpolation() {
        #expect(Self.sdkLines(#"let s = "\(Firestore.firestore().app.name)""#) == [1])
        #expect(Self.sdkLines(##"let s = #"\#(Firestore.firestore().app.name)"#"##) == [1])
        #expect(Self.sdkLines("let s = \"\"\"\n  \\(Firestore.firestore().app.name)\n  \"\"\"\n") == [2])
        #expect(Self.sdkLines(#"let s = "\(f("a\"b"))"; let db = Firestore.firestore()"# + "\nlet t = \"x\"\n") == [1])
        #expect(Self.sdkLines(#"let s = "\(ok ? "https://a" : "b")"; let db = Firestore.firestore()"#) == [1])
        #expect(Self.sdkLines(##"let s = #"\(Firestore.firestore())"#"##).isEmpty)
    }

    @Test("keeping literals keeps an interpolation as \\( ... ) and reads a query inside one")
    func keptInterpolation() {
        let query = #"app.buttons[""#
        let row = SwiftSourceScan(#"app.buttons["row-\(id)"]"#, keepingStringLiterals: true)
        #expect(row.matches(of: query).first?.following.prefix(10) == #"row-\(id)""#)
        let nested = SwiftSourceScan(#"print("\(app.buttons["Save"].exists)")"#, keepingStringLiterals: true)
        #expect(nested.matches(of: query).first?.following.prefix(5) == #"Save""#)
    }

    @Test("a regex literal is not code: a // in it is no comment and a quote in it opens no string")
    func regexLiterals() {
        #expect(Self.sdkLines(#"let r = #/https?://\S+/#; let db = Firestore.firestore()"#) == [1])
        #expect(Self.sdkLines("let r = /\"/\nlet db = Firestore.firestore()\nlet q = \"x\"\n") == [2])
        #expect(Self.sdkLines("let r = ##/a/#\"b\n//c/##; let db = Firestore.firestore()\n") == [2])
        #expect(Self.sdkLines("let m = s.contains(/\"/); let db = Firestore.firestore()\n") == [1])
        #expect(Self.sdkLines("let x = a / b / c; let y = d/e/f; let db = Firestore.firestore()\n") == [1])
        let kept = SwiftSourceScan(#"let r = #/a//b/#; let b = app.buttons["Save"]"#, keepingStringLiterals: true)
        #expect(kept.matches(of: #"app.buttons[""#).first?.following.prefix(5) == #"Save""#)
    }

    @Test("a / that cannot open a regex (unbalanced ), or a space before the closing /) stays code")
    func slashesThatAreNotRegex() {
        let needle = ".signOut(reason:"
        #expect(Self.sdkLines("let p = xs.reduce(1, /); try await session.signOut(reason: .x) // note\n", of: needle) == [1])
        #expect(Self.sdkLines("let p = xs.reduce(1, /); try await session.signOut(reason: .x); let h = w/2\n", of: needle) == [1])
        #expect(Self.sdkLines("let q = zip(a, b).map(/); session.signOut(reason: .x); let h = w/2\n", of: needle) == [1])
        #expect(Self.sdkLines("let v = f(1, /b, session.signOut(reason: .x) /)\n", of: needle) == [1])
    }

    @Test("a CRLF file scans like an LF one, and a combining mark after a quote leaves it a quote")
    func lineEndsAndScalars() {
        #expect(Self.sdkLines("// note\r\nlet db = Firestore.firestore()\r\n") == [2])
        #expect(Self.sdkLines("let a = 1\r\nlet db = Firestore.firestore()\r\n") == [2])
        #expect(Self.sdkLines("let s = \"\"\"\r\n  x\r\n  \"\"\"\r\nlet db = Firestore.firestore()\r\n") == [4])
        #expect(Self.sdkLines("let s = \"\u{301}x\"; let db = Firestore.firestore()\n") == [1])
    }

    @Test("backticks around a name do not hide the call")
    func backticks() {
        #expect(Self.sdkLines("try await session.\u{60}signOut\u{60}(reason: .x)\n", of: ".signOut(reason:") == [1])
    }

    @Test("every .swift file is read, hidden ones included")
    func hiddenFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swift-source-scan-\(UUID().uuidString)")
        let hidden = root.appendingPathComponent(".hidden")
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for url in [
            root.appendingPathComponent("A.swift"), root.appendingPathComponent(".B.swift"),
            hidden.appendingPathComponent("C.swift")
        ] {
            try Data("let a = 1\n".utf8).write(to: url)
        }
        let names = try SwiftSourceScan.swiftFiles(under: root).map(\.url.lastPathComponent).sorted()
        #expect(names == [".B.swift", "A.swift", "C.swift"])
    }
}
