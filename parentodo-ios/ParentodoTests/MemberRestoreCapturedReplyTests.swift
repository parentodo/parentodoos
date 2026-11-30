import Foundation
import Testing
@testable import Parentodo

private struct CapturedReplies: Decodable {
    struct Reply: Decodable {
        let label: String
        let status: Int
        let body: String
    }

    let replies: [Reply]
}

private enum ParseOutcome: Equatable {
    case reply(MemberRestoreReply)
    case error
}

@Suite("Member restore reads the reply bodies the real callable sends")
struct MemberRestoreCapturedReplyTests {
    private static let expected: [String: ParseOutcome] = [
        "only:restore1": .reply(.restored),
        "only:replay1": .reply(.unconfirmed),
        "only:restore2": .reply(.restored),
        "only:stale": .error,
        "cascade:restore1": .reply(.restored),
        "cascade:replay1": .reply(.unconfirmed),
        "cascade:restore2": .reply(.restored),
    ]

    private static func captured(testFile: String = #filePath) throws -> [CapturedReplies.Reply] {
        let url = URL(fileURLWithPath: testFile).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/MemberRestoreReplies/captured-replies.json")
        return try JSONDecoder().decode(CapturedReplies.self, from: Data(contentsOf: url)).replies
    }

    private func outcome(_ reply: CapturedReplies.Reply) throws -> ParseOutcome {
        let url = try #require(URL(string: "http://127.0.0.1:5001/demo-parentodo/us-central1/restoreMember"))
        let headers = ["Content-Type": "application/json"]
        let response = try #require(
            HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)
        )
        do {
            return .reply(try MemberRestoreReply.parse(data: Data(reply.body.utf8), response: response))
        } catch {
            return .error
        }
    }

    @Test("every captured reply has an expected outcome")
    func everyCaptureIsCovered() throws {
        #expect(Set(try Self.captured().map(\.label)) == Set(Self.expected.keys))
    }

    @Test("a captured restoreMember reply parses to what the server did")
    func capturedReplyParses() throws {
        for reply in try Self.captured() {
            let want = try #require(Self.expected[reply.label], "no expected outcome for \(reply.label)")
            #expect(try outcome(reply) == want, "\(reply.label): \(reply.body)")
        }
    }
}
