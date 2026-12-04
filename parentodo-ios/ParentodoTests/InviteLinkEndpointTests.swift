import Testing
import Foundation
@testable import Parentodo

@Suite("Endpoint invite links")
struct InviteLinkEndpointTests {

    // MARK: - inviteToken

    @Test("inviteToken extracts token from /invite/ path")
    func extractFromInvitePath() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/abc123")!
        let token = Endpoint.inviteToken(from: url)
        #expect(token == "abc123")
    }

    @Test("inviteToken extracts token from /dev/invite/ path")
    func extractFromDevInvitePath() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/dev/invite/def456")!
        let token = Endpoint.inviteToken(from: url)
        #expect(token == "def456")
    }

    @Test("inviteToken returns nil for non-invite URL")
    func nonInviteURL() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/auth/action")!
        let token = Endpoint.inviteToken(from: url)
        #expect(token == nil)
    }

    @Test("inviteToken returns nil for empty token")
    func emptyToken() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/")!
        let token = Endpoint.inviteToken(from: url)
        #expect(token == nil)
    }

    @Test("inviteToken returns nil for root path")
    func rootPath() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/")!
        let token = Endpoint.inviteToken(from: url)
        #expect(token == nil)
    }

    @Test("inviteToken handles long token")
    func longToken() {
        let longToken = String(repeating: "x", count: 64)
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/\(longToken)")!
        let token = Endpoint.inviteToken(from: url)
        #expect(token == longToken)
    }

    @Test("inviteToken handles token with query params")
    func tokenWithQuery() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/abc123?c=456789")!
        let token = Endpoint.inviteToken(from: url)
        // URL.path strips query params, so token should be just "abc123"
        #expect(token == "abc123")
    }

    // MARK: - hostingOrigin

    @Test("hostingOrigin is the invite base")
    func baseURL() {
        #expect(Endpoint.hostingOrigin == "https://parentodo-4e4c6.firebaseapp.com")
    }

    // MARK: - invitePath

    @Test("invitePath returns a valid path")
    func invitePathNotEmpty() {
        let path = Endpoint.invitePath
        #expect(!path.isEmpty)
        #expect(path.hasPrefix("/"))
        #expect(path.hasSuffix("/"))
    }
}
