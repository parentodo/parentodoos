import Testing
import Foundation
@testable import Parentodo

@Suite("ParentodoApp")
struct ParentodoAppTests {

    // MARK: - extractInviteToken

    @Test("extractInviteToken extracts token from /invite/ path")
    func extractFromInvitePath() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/abc123")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == "abc123")
    }

    @Test("extractInviteToken extracts token from /dev/invite/ path")
    func extractFromDevInvitePath() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/dev/invite/def456")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == "def456")
    }

    @Test("extractInviteToken returns nil for non-invite URL")
    func nonInviteURL() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/auth/action")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == nil)
    }

    @Test("extractInviteToken returns nil for empty token")
    func emptyToken() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == nil)
    }

    @Test("extractInviteToken returns nil for root path")
    func rootPath() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == nil)
    }

    @Test("extractInviteToken handles long token")
    func longToken() {
        let longToken = String(repeating: "x", count: 64)
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/\(longToken)")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == longToken)
    }

    @Test("extractInviteToken handles token with query params")
    func tokenWithQuery() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/abc123?c=456789")!
        let token = ParentodoApp.extractInviteToken(from: url)
        // URL.path strips query params, so token should be just "abc123"
        #expect(token == "abc123")
    }

    // MARK: - inviteBaseURL

    @Test("inviteBaseURL is correct")
    func baseURL() {
        #expect(ParentodoApp.inviteBaseURL == "https://parentodo-4e4c6.firebaseapp.com")
    }

    // MARK: - invitePath

    @Test("invitePath returns a valid path")
    func invitePathNotEmpty() {
        let path = ParentodoApp.invitePath
        #expect(!path.isEmpty)
        #expect(path.hasPrefix("/"))
        #expect(path.hasSuffix("/"))
    }
}
