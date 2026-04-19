import Testing
import Foundation
@testable import Parentodo

@Suite("CryptoExtensions")
struct CryptoExtensionsTests {

    @Test("sha256HexDigest returns 64 character hex string")
    func digestLength() {
        let digest = "hello".sha256HexDigest()
        #expect(digest.count == 64)
    }

    @Test("sha256HexDigest is deterministic")
    func deterministic() {
        let first = "test-nonce-123".sha256HexDigest()
        let second = "test-nonce-123".sha256HexDigest()
        #expect(first == second)
    }

    @Test("sha256HexDigest differs for different inputs")
    func differentInputs() {
        let a = "hello".sha256HexDigest()
        let b = "world".sha256HexDigest()
        #expect(a != b)
    }

    @Test("sha256HexDigest contains only hex characters")
    func hexOnly() {
        let digest = "parentodo".sha256HexDigest()
        let hexCharset = CharacterSet(charactersIn: "0123456789abcdef")
        for char in digest.unicodeScalars {
            #expect(hexCharset.contains(char), "Non-hex character found: \(char)")
        }
    }

    @Test("sha256HexDigest of empty string produces valid hash")
    func emptyString() {
        let digest = "".sha256HexDigest()
        #expect(digest.count == 64)
        // Known SHA-256 of empty string
        #expect(digest == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test("sha256HexDigest of known input matches expected hash")
    func knownHash() {
        // SHA-256("hello") is well-known
        let digest = "hello".sha256HexDigest()
        #expect(digest == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    }

    @Test("sha256HexDigest handles unicode")
    func unicode() {
        let digest = "こんにちは".sha256HexDigest()
        #expect(digest.count == 64)
    }

    @Test("sha256HexDigest handles long strings")
    func longString() {
        let long = String(repeating: "a", count: 10000)
        let digest = long.sha256HexDigest()
        #expect(digest.count == 64)
    }
}
