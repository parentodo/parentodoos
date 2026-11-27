import Foundation
import Testing
@testable import Parentodo

/// The deleteAccount callable's wire contract (functions/src/account-deletion.js, index-account.js).
@Suite("Account deletion callable contract")
struct AccountDeletionContractTests {
    private func body(_ json: String) -> Data { Data(json.utf8) }

    @Test("a completed reply carries the family cases")
    func completed() throws {
        let reply = body(#"{"result":{"state":"completed","family_cases":["lastParent","shared"]}}"#)
        #expect(try AccountDeletionResponse.parse(status: 200, body: reply) == .completed([.lastParent, .shared]))
    }

    @Test("an inProgress reply means the server finishes later")
    func inProgress() throws {
        let reply = body(#"{"result":{"state":"inProgress","family_cases":["formerMember"]}}"#)
        #expect(try AccountDeletionResponse.parse(status: 200, body: reply) == .inProgress([.formerMember]))
    }

    @Test("failed-precondition reauth_required asks for a new sign-in")
    func reauthRequired() throws {
        let reply = body(
            #"{"error":{"message":"reauth_required","status":"FAILED_PRECONDITION","details":{"maxAgeSeconds":300}}}"#
        )
        #expect(try AccountDeletionResponse.parse(status: 400, body: reply) == .reauthenticationRequired)
    }

    @Test("any other error reply is a failure, not a re-authentication")
    func otherErrorThrows() {
        let reply = body(#"{"error":{"message":"The operation could not be completed.","status":"INTERNAL"}}"#)
        #expect(throws: URLError.self) {
            try AccountDeletionResponse.parse(status: 500, body: reply)
        }
    }

    @Test("a 200 reply with an unknown state is a failure")
    func unknownStateThrows() {
        #expect(throws: URLError.self) {
            try AccountDeletionResponse.parse(status: 200, body: body(#"{"result":{"state":"queued"}}"#))
        }
    }

    @Test("the request names the database and the Apple revocation, and waits 120 seconds")
    func request() throws {
        let url = try #require(URL(string: "https://example.test/deleteAccount"))
        let request = try AccountDeletionResponse.request(
            url: url, idToken: "token", databaseId: "parentodo-dev", appleRevocation: .failed
        )
        #expect(request.url == url)
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == 120)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        let sent = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: [String: String]]
        #expect(sent == ["data": ["databaseId": "parentodo-dev", "appleRevocation": "failed"]])
    }

    @Test("the Apple revocation values are the three the server accepts")
    func appleRevocationValues() {
        #expect([AppleRevocation.revoked, .failed, .notApple].map(\.rawValue) == ["revoked", "failed", "notApple"])
    }

    @Test("Google re-authentication is interactive: the silent restore is never used")
    func googleRestoreIsNeverCalled() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Parentodo/Sources")
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            if try String(contentsOf: url, encoding: .utf8).contains("restorePreviousSignIn") {
                offenders.append(url.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty, "restorePreviousSignIn would satisfy the re-auth gate with no user present: \(offenders)")
    }
}
