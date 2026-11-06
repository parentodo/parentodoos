import Testing
@testable import Parentodo

@Suite("AuthResult")
struct AuthResultTests {

    @Test("initializes with all fields")
    func fullInit() {
        let result = AuthResult(
            uid: "uid-123",
            email: "test@example.com",
            displayName: "Test User",
            photoURL: URL(string: "https://example.com/photo.jpg"),
            providerID: "google.com"
        )
        #expect(result.uid == "uid-123")
        #expect(result.email == "test@example.com")
        #expect(result.displayName == "Test User")
        #expect(result.photoURL?.absoluteString == "https://example.com/photo.jpg")
        #expect(result.providerID == "google.com")
    }

    @Test("optional fields can be nil")
    func nilOptionals() {
        let result = AuthResult(
            uid: "uid-456",
            email: nil,
            displayName: nil,
            photoURL: nil,
            providerID: "apple.com"
        )
        #expect(result.email == nil)
        #expect(result.displayName == nil)
        #expect(result.photoURL == nil)
    }
}

// MARK: - MainTab Tests
