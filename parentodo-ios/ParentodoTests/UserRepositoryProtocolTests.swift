import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - MockAuthRepository Protocol Conformance Tests


@Suite("UserRepository Protocol")
struct UserRepositoryProtocolTests {

    @Test("MockUserRepository conforms to UserRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockUserRepository()
        let _: any UserRepositoryProtocol = mock
        #expect(mock.stubbedOnboarded == false)
    }

    @Test("createOrUpdateUser tracks call")
    @MainActor func createOrUpdate() async throws {
        let mock = MockUserRepository()
        let result = AuthResult(uid: "uid", email: "a@b.com", displayName: nil, photoURL: nil, providerID: "test")
        try await mock.createOrUpdateUser(from: result, loginCity: "Tokyo", loginCountry: "Japan")
        #expect(mock.createOrUpdateUserCalled == true)
    }

    @Test("createOrUpdateUser throws stubbed error")
    @MainActor func createOrUpdateThrows() async {
        let mock = MockUserRepository()
        mock.stubbedError = NSError(domain: "test", code: 1)
        let result = AuthResult(uid: "uid", email: nil, displayName: nil, photoURL: nil, providerID: "test")
        do {
            try await mock.createOrUpdateUser(from: result, loginCity: nil, loginCountry: nil)
            Issue.record("Expected error")
        } catch {
            #expect(mock.createOrUpdateUserCalled == true)
        }
    }

    @Test("updateATTStatus tracks status")
    @MainActor func updateATT() async throws {
        let mock = MockUserRepository()
        try await mock.updateATTStatus(uid: "uid", status: "authorized")
        #expect(mock.lastATTStatus == "authorized")
    }

    @Test("checkOnboarded returns stubbed value")
    @MainActor func checkOnboarded() async {
        let mock = MockUserRepository()
        mock.stubbedOnboarded = true
        let result = await mock.checkOnboarded(uid: "uid")
        #expect(result == true)
    }

    @Test("setOnboarded tracks call")
    @MainActor func setOnboarded() async throws {
        let mock = MockUserRepository()
        try await mock.setOnboarded(uid: "uid")
        #expect(mock.setOnboardedCalled == true)
    }

    @Test("fetchFamilyId returns stubbed value")
    @MainActor func fetchFamilyId() async throws {
        let mock = MockUserRepository()
        mock.stubbedFamilyId = "fam-123"
        let familyId = try await mock.fetchFamilyId(uid: "uid")
        #expect(familyId == "fam-123")
    }

    @Test("fetchFamilyId returns nil when stubbed nil")
    @MainActor func fetchFamilyIdNil() async throws {
        let mock = MockUserRepository()
        mock.stubbedFamilyId = nil
        let familyId = try await mock.fetchFamilyId(uid: "uid")
        #expect(familyId == nil)
    }
}

// MARK: - MockFamilyRepository Protocol Conformance Tests

@Suite("GeoRepository Protocol")
struct GeoRepositoryProtocolTests {

    @Test("MockGeoRepository conforms to GeoRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockGeoRepository()
        let _: any GeoRepositoryProtocol = mock
        #expect(mock.stubbedResult == nil)
    }

    @Test("fetchLoginCity returns nil by default")
    @MainActor func defaultNil() async {
        let mock = MockGeoRepository()
        let result = await mock.fetchLoginCity()
        #expect(result == nil)
    }

    @Test("fetchLoginCity returns stubbed result")
    @MainActor func stubbedResult() async {
        let mock = MockGeoRepository()
        mock.stubbedResult = (city: "Tokyo", country: "Japan")
        let result = await mock.fetchLoginCity()
        #expect(result?.city == "Tokyo")
        #expect(result?.country == "Japan")
    }
}
