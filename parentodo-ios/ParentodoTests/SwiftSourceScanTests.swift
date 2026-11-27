import Foundation
import Testing

/// The scanner the source-scan pins share (SignOutCallSiteTests, FirestoreFactoryTests, ForbiddenAPIsTests,
/// AnalyticsCoverageTests).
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

    @Test("keeping literals keeps their text for a pin that reads it")
    func keptLiterals() {
        let scan = SwiftSourceScan("#if DEBUG\napp.buttons[\n  \"Save now\"]\n#endif", keepingStringLiterals: true)
        let match = try? #require(scan.matches(of: "app.buttons[\"").first)
        #expect(match?.line == 2)
        #expect(match?.following.prefix(9) == "Save now\"")
    }

    @Test("a compiler directive and the rest of its line is not code, and one in a string or a comment is untouched")
    func directives() {
        #expect(Self.sdkLines("let db = Firestore\n#if DEBUG\n  .firestore()\n#else\n  .firestore()\n#endif\n") == [1])
        #expect(Self.sdkLines("let db = Firestore\n  #if canImport(UIKit) // note\n  .firestore()\n  #endif\n") == [1])
        #expect(SwiftSourceScan("#if DEBUG\nx.f()\n#elseif os(iOS)\n#endif").count(of: "#if") == 0)
        let commented = SwiftSourceScan("#endif /* .analyticsScreen(\n.analyticsScreen( */\nx.f()\n")
        #expect(commented.count(of: ".analyticsScreen(") == 0)
        #expect(commented.matches(of: ".f(").map(\.line) == [3])
        #expect(SwiftSourceScan("#ifDebug { x.f() }\n").count(of: ".f(") == 1)
        let kept = SwiftSourceScan("let s = \"\"\"\n#if DEBUG x.f()\n\"\"\"\n", keepingStringLiterals: true)
        #expect(kept.count(of: ".f(") == 1)
        #expect(SwiftSourceScan("/*\n#if DEBUG\n*/ x.f()\n// #endif\ny.f()\n").matches(of: ".f(").map(\.line) == [3, 5])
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
        let divided = SwiftSourceScan(#"app.buttons["half-\(w!/2 + h!/2)"]"#, keepingStringLiterals: true)
        #expect(divided.matches(of: query).first?.following.prefix(18) == #"half-\(w!/2+h!/2)""#)
    }

    @Test("a #/.../# regex literal is not code: a // in it is no comment and a quote in it opens no string")
    func regexLiterals() {
        #expect(Self.sdkLines(#"let r = #/https?://\S+/#; let db = Firestore.firestore()"#) == [1])
        #expect(Self.sdkLines("let r = ##/a/#\"b\n//c/##; let db = Firestore.firestore()\n") == [2])
        #expect(Self.sdkLines("let x = a / b / c; let y = d/e/f; let db = Firestore.firestore()\n") == [1])
        let kept = SwiftSourceScan(#"let r = #/a//b/#; let b = app.buttons["Save"]"#, keepingStringLiterals: true)
        #expect(kept.matches(of: #"app.buttons[""#).first?.following.prefix(5) == #"Save""#)
    }

    @Test("a / before a ) or after an operand stays code, and a / that could open a regex on its line is flagged")
    func slashesReadAsCodeOrFlagged() {
        let needle = ".signOut(reason:"
        for code in [
            "let p = xs.reduce(1, /); try await session.signOut(reason: .x) // note\n",
            "let p = xs.reduce(1, /); try await session.signOut(reason: .x); let h = w/2\n",
            "let q = zip(a, b).map(/); session.signOut(reason: .x); let h = w/2\n"
        ] {
            let scan = SwiftSourceScan(code)
            #expect(scan.diagnostics.isEmpty, "\(code)")
            #expect(scan.matches(of: needle).map(\.line) == [1], "\(code)")
        }
        let flagged = SwiftSourceScan("let v = f(1, /b, session.signOut(reason: .x) /)\n")
        #expect(flagged.diagnostics == [SwiftSourceScan.Diagnostic(line: 1, problem: .ambiguousSlash)])
    }

    @Test("a bare regex in a later interpolation on a line is flagged, as in the first")
    func regexInLaterInterpolation() {
        for (code, line) in [
            ("let s = \"\\(/.signOut(reason:)/)\"\n", 1),
            ("let a = 1\nlet s = \"\\(a)\\(/.signOut(reason:)/)\"\n", 2),
            ("let a = 1\nlet s = \"\\(a) txt \\(/.signOut(reason:)/)\"\n", 2),
            ("let s = \"\"\"\n\\(g())\\(/.signOut(reason:)/)\n\"\"\"\n", 2)
        ] {
            let flagged = [SwiftSourceScan.Diagnostic(line: line, problem: .ambiguousSlash)]
            #expect(SwiftSourceScan(code).diagnostics == flagged, "\(code)")
        }
    }

    @Test("a CRLF file scans like an LF one, and a combining mark after a quote leaves it a quote")
    func lineEndsAndScalars() {
        #expect(Self.sdkLines("// note\r\nlet db = Firestore.firestore()\r\n") == [2])
        #expect(Self.sdkLines("let a = 1\r\nlet db = Firestore.firestore()\r\n") == [2])
        #expect(Self.sdkLines("let s = \"\"\"\r\n  x\r\n  \"\"\"\r\nlet db = Firestore.firestore()\r\n") == [4])
        #expect(Self.sdkLines("let s = \"\u{301}x\"; let db = Firestore.firestore()\n") == [1])
    }

    /// A call shape a reviewer wrote, lexed by swiftc 6.3 in Swift 6 mode. The pin must read the call lines the
    /// compiler reports, or refuse the file. P1 and P3 put the quote or the // after an escaped /, Q1 hides a #/ in a
    /// bare regex, Q3 spaces the regex after unsafe. The D1 rows put a comment opener, a quote or a #/ inside a
    /// backticked name, D2 glues a keyword to the name before it with a /**/ comment, and D3 spells a needle inside a
    /// bare regex. E1 and E2 put a keyword after a range operator, E3 and E4 put an escaped space or a no-break space
    /// before the closing /, and E5 a no-break space after the opening /. F1 splits a call around #if DEBUG ... #else
    /// ... #endif. A1, I4, I5 and the M rows spell a needle in a bare regex inside an interpolation, the first on its
    /// line or one after another interpolation or text. The R rows put a one-line raw string that starts with quotes
    /// (#"""#, ##"""##, #""""#) next to a call: swiftc reads it as one line, and a multi-line reading skips the code to the
    /// next """#. C5 and C17 do not lex and are refused all the same; C10, G2, G3 and G9 fail only type
    /// checking.
    struct AttackCase: Sendable, CustomTestStringConvertible {
        enum Reading: Sendable {
            case calls([Int])
            case refused(line: Int)
        }

        let name: String
        let source: String
        let needle: String
        let expected: Reading
        var testDescription: String { name }

        init(_ name: String, _ source: String, _ needle: String, _ expected: Reading) {
            self.name = name
            self.source = source
            self.needle = needle
            self.expected = expected
        }
    }

    static let attackCases: [AttackCase] = [
        AttackCase("A1_analytics_interp_phantom", ##"import SwiftUI\##nstruct EditView: View { var body: some View { Text("e") } }\##nstruct V: View {\##n    @State var show = false\##n    let n = 1\##n    var body: some View {\##n        Text(verbatim: "\(n)\(/.analyticsScreen(edit)/)").sheet(isPresented: $show) { EditView() }\##n    }\##n}\##n"##, ".analyticsScreen(", .refused(line: 7)),
        AttackCase("C1_extregex_escaped_close", ##"let r = #/a\/#"b/#; try await session.signOut(reason: .x); let t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .calls([1])),
        AttackCase("C10_case_regex", ##"let s = "a"\##nswitch s {\##ncase /"/: try await session.signOut(reason: .x)\##ndefault: break\##n}\##nlet t = "q"\##nprint(t)\##n"##, ".signOut(reason:", .refused(line: 3)),
        AttackCase("C11_division_after_close_generic", ##"let w = 4\##nlet a = Array<Int>(repeating: w/2, count: 1)\##ntry await session.signOut(reason: .x)\##nprint(a)\##n"##, ".signOut(reason:", .calls([3])),
        AttackCase("C12_regex_in_interp_with_paren", ##"let s = "\(("a)").contains(/\)/))"; try await session.signOut(reason: .x)\##nprint(s)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("C13_regex_statement_after_ident", ##"let q = 1\##n_ = q\##n/"/.ignoresCase()\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(t)\##n"##, ".signOut(reason:", .refused(line: 3)),
        AttackCase("C14_bare_regex_after_ternary_colon", ##"let c = true\##nlet r = c ? /a/ :/"/\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("C15_regex_after_await_keyword_like_ident", ##"let s = "a"\##nlet ok = s.contains(/a/) && s.contains(/b"/)\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(ok, t)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("C16_backticked_return_division", ##"let `return` = 4\##nlet w = 2\##nlet y = `return`/2; try await session.signOut(reason: .x); let z = w/1\##nprint(y, z)\##n"##, ".signOut(reason:", .calls([3])),
        AttackCase("C17_interp_charclass_paren", ##"let s = "a"\##nlet t = "\(s.contains(/[)"]/))"; try await session.signOut(reason: .x); let u = "q"\##nprint(t, u)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("C2_bare_charclass_paren", ##"let r = /[)"]/; try await session.signOut(reason: .x); let t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("C2b_bare_charclass_paren_nextline", ##"let r = /[)"]/\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("C3_lone_CR", ##"// note\##rtry await session.signOut(reason: .x)"##, ".signOut(reason:", .calls([2])),
        AttackCase("C4_builder_after_string", ##"import RegexBuilder\##nlet r = Regex {\##n    "a"\##n    /"/\##n}\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .refused(line: 4)),
        AttackCase("C4b_builder_two_regex", ##"import RegexBuilder\##nlet r = Regex {\##n    /a/\##n    /"/\##n}\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .refused(line: 4)),
        AttackCase("C4c_builder_after_paren", ##"import RegexBuilder\##nlet r = Regex {\##n    OneOrMore(.digit)\##n    /"/\##n}\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .refused(line: 4)),
        AttackCase("C5_bare_charclass_slash", ##"let r = /[/]"/; try await session.signOut(reason: .x); let t = "q"\##nprint(r, t)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("C6_multiline_interp_comment", ##"let s = """\##n  \([1].map { // )\##n    $0 }.count)\##n  """\##ntry await session.signOut(reason: .x)\##nprint(s)\##n"##, ".signOut(reason:", .calls([5])),
        AttackCase("C7_raw_multiline_interp", ##"let s = #"""\##n  \#(f("\(1)"))\##n  """#\##ntry await session.signOut(reason: .x)\##nprint(s)\##n"##, ".signOut(reason:", .calls([4])),
        AttackCase("C8_extregex_multiline_quote", ##"let r = #/\##n  a " b // c\##n/#\##ntry await session.signOut(reason: .x)\##nprint(r)\##n"##, ".signOut(reason:", .calls([4])),
        AttackCase("C9_regex_after_bang_eq", ##"let s = "a"\##nif s.wholeMatch(of: /a/) != nil, s.firstMatch(of:/"/) == nil { try await session.signOut(reason: .x) }\##nlet t = "q"\##nprint(t)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("D1a_rawid_linecomment", ##"let `x//y` = 1; try await session.signOut(reason: .x)\##nprint(`x//y`)\##n"##, ".signOut(reason:", .calls([1])),
        AttackCase("D1b_rawid_quote_pair", ##"let `a"b` = 1; try await session.signOut(reason: .x); let `c"d` = 2\##nprint(`a"b`, `c"d`)\##n"##, ".signOut(reason:", .calls([1])),
        AttackCase("D1c_rawid_block_multiline", ##"let `a/*b` = 1\##ntry await session.signOut(reason: .x)\##nlet `c*/d` = 2\##nprint(`a/*b`, `c*/d`)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("D1d_rawid_hashslash", ##"let `a#/b` = 1\##ntry await session.signOut(reason: .x)\##nlet `c/#d` = 2\##nprint(`a#/b`, `c/#d`)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("D1e_testing_style_name", ##"import Foundation\##nfunc `signs out when https://x fails`() async throws { try await session.signOut(reason: .x) }\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("D1f_testing_style_block", ##"func `matches /* a comment`() async throws {\##n    try await session.signOut(reason: .x)\##n}\##nfunc `ends */ it`() {}\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("D1g_firestore_rawid", ##"let `db//x` = 0; let db = Firestore.firestore()\##nprint(`db//x`, db)\##n"##, "Firestore.firestore(", .calls([1])),
        AttackCase("D1h_uitest_queries_rawid", ##"func `taps Sign In // smoke`() { _ = app.buttons["Sign In"] }\##nfunc `opens /* the sheet`() {\##n    _ = app.buttons["Done"]\##n}\##nfunc `closes */ it`() {}\##n"##, #"app.buttons[""#, .calls([1, 3])),
        AttackCase("D1i_analytics_sheet_rawid", ##"import SwiftUI\##nstruct EditView: View { var body: some View { Text("e") } }\##nstruct V: View {\##n    @State var show = false\##n    var body: some View { `present // edit`(Text("a")) }\##n    func `present // edit`(_ v: some View) -> some View { v.sheet(isPresented: $show) { EditView() } }\##n}\##n"##, ".sheet(", .calls([6])),
        AttackCase("D2_comment_glued_in", ##"let s = "a"\##nlet r = [s].map { x/**/in/"/ }; try await session.signOut(reason: .x); let q = [s].map { y/**/in/"/ }\##nprint(r, q)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("D2b_comment_glued_in_firestore", ##"let s = "a"\##nlet r = [s].map { x/**/in/"/ }; let db = Firestore.firestore(); let q = [s].map { y/**/in/"/ }\##nprint(r, q, db)\##n"##, "Firestore.firestore(", .refused(line: 2)),
        AttackCase("D3a_phantom_regex_signout", ##"let r = /.signOut(reason:)/\##nprint(r)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("D3b_phantom_analytics_screen", ##"import SwiftUI\##nstruct EditView: View { var body: some View { Text("e") } }\##nstruct V: View {\##n    @State var show = false\##n    static let r = /.analyticsScreen(edit)/\##n    var body: some View { Text("a").sheet(isPresented: $show) { EditView() } }\##n}\##n"##, ".analyticsScreen(", .refused(line: 5)),
        AttackCase("E1_keyword_after_range_where", ##"let n = 1; let s = "a"\##nswitch n { case 0... where/"/.firstMatch(in: s) == nil: try await session.signOut(reason: .x); default: _ = /"/ }\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("E2_keyword_after_range_in", ##"let s = "a"\##nfor case 0... in/"/.firstMatch(in: s) { try await session.signOut(reason: .x) }; _ = /"/\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("E3_escaped_space_before_close", ##"let a = /"\ /; try await session.signOut(reason: .x); let b = /"\ /\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("E4_nbsp_before_close", ##"let a = /"\##u{A0}/; try await session.signOut(reason: .x); let b = /"\##u{A0}/\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("E5_nbsp_after_open", ##"let a = /\##u{A0}"/; try await session.signOut(reason: .x); let b = /\##u{A0}"/\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("F1_postfix_if", ##"let db = Firestore\##n#if DEBUG\##n  .firestore()\##n#else\##n  .firestore()\##n#endif\##nprint(db)\##n"##, "Firestore.firestore(", .calls([1])),
        AttackCase("F2", ##"let r = /[)"]/; let db = Firestore.firestore(); let t = "q"\##nprint(r, db, t)\##n"##, "Firestore.firestore(", .refused(line: 1)),
        AttackCase("F4", ##"import RegexBuilder\##nlet r = Regex {\##n    "a"\##n    /"/\##n}\##nlet db = Firestore.firestore()\##nlet t = "q"\##nprint(r, db, t)\##n"##, "Firestore.firestore(", .refused(line: 4)),
        AttackCase("G2_if_regex", ##"let s = "a"\##nif /"/.firstMatch(in: s) == nil { try await session.signOut(reason: .x) }\##nlet t = "q"\##nprint(t)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("G3_while_regex", ##"let s = "a"\##nwhile /"/.firstMatch(in: s) != nil { break }\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(t)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("G4_member_in_division", ##"struct R { var `in` = 4 }\##nlet r = R()\##nlet w = 2\##nlet y = r.in/2; try await session.signOut(reason: .x); let z = w/1\##nprint(y, z)\##n"##, ".signOut(reason:", .calls([4])),
        AttackCase("G5_bang_division", ##"let x: Int? = 4\##nlet y: Int? = 2\##nlet a = x!/2; try await session.signOut(reason: .x); let b = y!/2\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([3])),
        AttackCase("G7_custom_postfix_slash", ##"postfix operator /\##npostfix func / (x: Int) -> Int { x / 2 }\##nlet w = 2\##nlet a = (w/); try await session.signOut(reason: .x); let b = w/1\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([4])),
        AttackCase("G8_else_regex", ##"let s = "a"\##nlet c = true\##nif c { } else { _ = s.contains(/"/) }\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(t)\##n"##, ".signOut(reason:", .refused(line: 3)),
        AttackCase("G9_guard_regex", ##"let s = "a"\##nguard /"/.firstMatch(in: s) == nil else { fatalError() }\##ntry await session.signOut(reason: .x)\##nlet t = "q"\##nprint(t)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("I4_interp_phantom", ##"let a = 1\##nlet s = "\(a)\(/.signOut(reason:)/)"\##nprint(s)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("I5_interp_first_phantom", ##"let s = "\(/.signOut(reason:)/)"\##nprint(s)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("M2_text_between", ##"let a = 1\##nlet s = "\(a) txt \(/.signOut(reason:)/)"\##nprint(s)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("M3_call_first", ##"func g() -> Int { 1 }\##nlet s = "\(g())\(/.signOut(reason:)/)"\##nprint(s)\##n"##, ".signOut(reason:", .refused(line: 2)),
        AttackCase("M4_multiline_newline_between", ##"let a = 1\##nlet s = """\##n\(a)\##n\(/.signOut(reason:)/)\##n"""\##nprint(s)\##n"##, ".signOut(reason:", .refused(line: 4)),
        AttackCase("M5_multiline_same_line", ##"let a = 1\##nlet s = """\##n\(a)\(/.signOut(reason:)/)\##n"""\##nprint(s)\##n"##, ".signOut(reason:", .refused(line: 3)),
        AttackCase("P1_escaped_slash_before_quote", ##"let a = /\/"/; try await session.signOut(reason: .x); let b = /\/"/\##nprint(a, b)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("P3_escaped_slash_before_close", ##"let r = /a\//; try await session.signOut(reason: .x)\##nprint(r)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("Q1_hash_slash_in_bare_regex", ##"let a = /x#/; try await session.signOut(reason: .x)\##n// done /#\##nprint(a)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("Q1b_hash_slash_one_line", ##"let a = /x#/; try await session.signOut(reason: .x); let b = /#y/\##nprint(a, b)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("Q3_unsafe_spaced_regex", ##"let a = unsafe /"/; try await session.signOut(reason: .x); let b = unsafe /"/\##nprint(a, b)\##n"##, ".signOut(reason:", .refused(line: 1)),
        AttackCase("R0_raw_quote_alone", ##"let a = #"""#\##ntry await session.signOut(reason: .x)\##nprint(a)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("R1_raw_quote_pair_lines", ##"let a = #"""#\##ntry await session.signOut(reason: .x)\##nlet b = #"""#\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("R1b_raw2_quote_pair_lines", ###"let a = ##"""##\###ntry await session.signOut(reason: .x)\###nlet b = ##"""##\###nprint(a, b)\###n"###, ".signOut(reason:", .calls([2])),
        AttackCase("R2_raw_quote_pair_same_line", ##"let a = #"""#; try await session.signOut(reason: .x); let b = #"""#\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([1])),
        AttackCase("R3_raw_quotes_pair", ##"let a = #""""#\##ntry await session.signOut(reason: .x)\##nlet b = #""""#\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("R4_raw_quoted_text_pair", ##"let a = #"""x"""#\##ntry await session.signOut(reason: .x)\##nlet b = #"""x"""#\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("R4b_raw_quotes_text_pair", ##"let a = #"""x"#\##ntry await session.signOut(reason: .x)\##nlet b = #"""x"#\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("R5_raw_quote_then_block", ##"let a = #"""#\##ntry await session.signOut(reason: .x)\##nlet b = #"""\##n  x\##n  """#\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("R6_raw_quote_space_pair", ##"let a = #""" "#\##ntry await session.signOut(reason: .x)\##nlet b = #""" "#\##nprint(a, b)\##n"##, ".signOut(reason:", .calls([2])),
        AttackCase("R7_escape_pair_firestore", ##"func escape(_ s: String) -> String { s.replacingOccurrences(of: #"""#, with: #"\""#) }\##nfunc makeStore() -> Firestore { Firestore.firestore() }\##nfunc unescape(_ s: String) -> String { s.replacingOccurrences(of: #"\""#, with: #"""#) }\##n"##, "Firestore.firestore(", .calls([2]))
    ]

    /// What a pin reads from the file on disk: the lines of its calls, or the refusal it fails with.
    private static func pinReading(_ source: String, of needle: String) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swift-source-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(source.utf8).write(to: root.appendingPathComponent("main.swift"))
        do {
            let files = try SwiftSourceScan.swiftFiles(under: root)
            return "calls \(files.flatMap { $0.scan.matches(of: needle).map(\.line) })"
        } catch {
            return "refused: \(error)"
        }
    }

    @Test("a pin reads the call the compiler counts, or refuses a file it cannot read", arguments: attackCases)
    func attackCase(_ attack: AttackCase) throws {
        let reading = try Self.pinReading(attack.source, of: attack.needle)
        switch attack.expected {
        case .calls(let lines):
            #expect(reading == "calls \(lines)")
        case .refused(let line):
            #expect(
                reading.hasPrefix("refused") && reading.contains("/main.swift:\(line) (")
                    && reading.contains("write it as #/.../# or Regex(...)"),
                "\(reading)"
            )
        }
    }

    @Test("a literal or comment that does not close refuses the file at the line where it opened")
    func openLiteralsRefuseTheFile() throws {
        for (source, line) in [
            ("let a = 1\nlet s = \"abc\nlet db = Firestore.firestore()\n", 2),
            ("let a = 1\n/* note\nlet db = Firestore.firestore()\n", 2),
            ("let s = \"\"\"\n  x\nlet db = Firestore.firestore()\n", 1),
            ("let s = \"\\(f(1\"\nlet db = Firestore.firestore()\n", 1),
            ("let a = 1\nlet r = #/abc\nlet db = Firestore.firestore()\n", 2),
            ("let a = 1\nlet \u{60}x = 1; let db = Firestore.firestore()\n", 2)
        ] {
            let reading = try Self.pinReading(source, of: "Firestore.firestore(")
            #expect(reading.hasPrefix("refused") && reading.contains("/main.swift:\(line) ("), "\(reading)")
        }
    }

    @Test("a \"\"\" with anything after it on its line opens no multi-line string: plain is refused, raw reads as one line")
    func textAfterMultilineOpener() throws {
        for (source, line) in [
            ("let s = \"\"\"x\n\"\"\"\nlet db = Firestore.firestore()\n", 1),
            ("let s = \"\"\" \nx\n\"\"\"\nlet db = Firestore.firestore()\n", 1),
            ("let s = #\"\"\"x\nlet db = Firestore.firestore()\n\"\"\"#\n", 1)
        ] {
            let reading = try Self.pinReading(source, of: "Firestore.firestore(")
            #expect(reading.hasPrefix("refused") && reading.contains("/main.swift:\(line) ("), "\(reading)")
        }
    }

    @Test("readSwift refuses a file the scan cannot read, as swiftFiles does")
    func readSwiftRefuses() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swift-source-scan-\(UUID().uuidString).swift")
        try Data("let r = /\"/; let db = Firestore.firestore()\n".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: SwiftSourceScan.UnreadableSource.self) { try SwiftSourceScan.readSwift(at: url) }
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
