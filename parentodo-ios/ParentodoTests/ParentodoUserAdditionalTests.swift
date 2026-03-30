import Testing
import Foundation
@testable import Parentodo

@Suite("ParentodoUser Additional")
struct ParentodoUserAdditionalTests {

    @Test("all fields are settable")
    func fieldsSettable() {
        var user = ParentodoUser(
            uid: "uid-1",
            email: "test@example.com",
            displayName: "Test",
            photoURL: nil,
            authProvider: "google.com",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "notDetermined",
            locale: "en_US"
        )
        let newDate = Date(timeIntervalSinceNow: 3600)
        user.lastLoginDate = newDate
        #expect(user.lastLoginDate == newDate)
    }

    @Test("lastLoginCity and lastLoginCountry are optional")
    func optionalGeoFields() {
        var user = ParentodoUser(
            uid: "uid-2",
            email: "a@b.com",
            displayName: "Test",
            photoURL: nil,
            authProvider: "apple.com",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "authorized",
            locale: "ja_JP"
        )
        #expect(user.lastLoginCity == nil)
        #expect(user.lastLoginCountry == nil)
        user.lastLoginCity = "Tokyo"
        user.lastLoginCountry = "Japan"
        #expect(user.lastLoginCity == "Tokyo")
        #expect(user.lastLoginCountry == "Japan")
    }

    @Test("attConsentStatus can be updated")
    func attStatusUpdate() {
        var user = ParentodoUser(
            uid: "uid-3",
            email: "a@b.com",
            displayName: "Test",
            photoURL: nil,
            authProvider: "password",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "notDetermined",
            locale: "en_US"
        )
        user.attConsentStatus = "authorized"
        #expect(user.attConsentStatus == "authorized")
        user.attConsentStatus = "denied"
        #expect(user.attConsentStatus == "denied")
    }

    @Test("ParentodoUser conforms to Sendable")
    func sendable() {
        let user = ParentodoUser(
            uid: "uid-4",
            email: "a@b.com",
            displayName: "Test",
            photoURL: nil,
            authProvider: "test",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "authorized",
            locale: "en_US"
        )
        let _: any Sendable = user
        #expect(user.uid == "uid-4")
    }

    @Test("photoURL with value")
    func photoURLWithValue() {
        let user = ParentodoUser(
            uid: "uid-5",
            email: "a@b.com",
            displayName: "Test",
            photoURL: "https://example.com/photo.jpg",
            authProvider: "google.com",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "authorized",
            locale: "en_US"
        )
        #expect(user.photoURL == "https://example.com/photo.jpg")
    }

    @Test("AuthResult conforms to Sendable")
    func authResultSendable() {
        let result = AuthResult(
            uid: "uid", email: "a@b.com", displayName: "T",
            photoURL: URL(string: "https://example.com"), providerID: "test"
        )
        let _: any Sendable = result
        #expect(result.uid == "uid")
    }

    @Test("AuthResult with all providers")
    func authResultProviders() {
        let providers = ["google.com", "apple.com", "password", "emailLink"]
        for provider in providers {
            let result = AuthResult(uid: "uid", email: nil, displayName: nil, photoURL: nil, providerID: provider)
            #expect(result.providerID == provider)
        }
    }
}
