import Testing
@testable import Parentodo

@Suite("ParentodoUser")
struct ParentodoUserTests {

    @Test("initializes with all fields")
    func fullInit() {
        let user = ParentodoUser(
            uid: "uid-1",
            email: "test@example.com",
            displayName: "Test User",
            photoURL: "https://example.com/photo.jpg",
            authProvider: "google.com",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "authorized",
            locale: "ja_JP"
        )
        #expect(user.uid == "uid-1")
        #expect(user.email == "test@example.com")
        #expect(user.displayName == "Test User")
        #expect(user.photoURL == "https://example.com/photo.jpg")
        #expect(user.authProvider == "google.com")
        #expect(user.attConsentStatus == "authorized")
        #expect(user.locale == "ja_JP")
    }

    @Test("optional photoURL can be nil")
    func nilPhotoURL() {
        let user = ParentodoUser(
            uid: "uid-2",
            email: "a@b.com",
            displayName: "Test",
            photoURL: nil,
            authProvider: "apple.com",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "notDetermined",
            locale: "en_US"
        )
        #expect(user.photoURL == nil)
    }
}

// MARK: - Child Tests
