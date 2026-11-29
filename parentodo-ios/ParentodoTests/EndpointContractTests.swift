import Foundation
import Testing
@testable import Parentodo

/// Characterisation pins for `Endpoint`: every string the app dials today, verbatim.
/// A changed host, port, path or function name must fail here.
@Suite("Endpoint contract")
struct EndpointContractTests {
    @Test("hosting origin is the shipped Firebase Hosting site")
    func hostingOriginIsPinned() {
        #expect(Endpoint.hostingOrigin == "https://parentodo-4e4c6.firebaseapp.com")
    }

    @Test("hosting case appends the path unchanged")
    func hostingURLIsPinned() {
        #expect(Endpoint.hosting(path: "/dev/invite/").url.absoluteString
            == "https://parentodo-4e4c6.firebaseapp.com/dev/invite/")
    }

    // MainActor: FamilyJoinProtocolTests flips the global UserRepository.useEmulators on the main actor; running this
    // test there too keeps it from seeing that moment (review r1 F6).
    @Test("a Cloud Functions request waits 300 s on the emulator and keeps the URLRequest default on real servers")
    @MainActor
    func functionsRequestTimeoutFollowsTheEmulatorSwitch() throws {
        let url = try #require(URL(string: "http://127.0.0.1:5001/parentodo-4e4c6/us-central1/createFamilyInvite"))
        #expect(Endpoint.request(for: url, useEmulators: true).timeoutInterval == 300)
        #expect(Endpoint.request(for: url, useEmulators: false).timeoutInterval == URLRequest(url: url).timeoutInterval)
        #expect(URLRequest(url: url).timeoutInterval == 60)
        // The unit-test host leaves the switch off, so the default argument is the real-server path.
        #expect(!UserRepository.useEmulators)
        #expect(Endpoint.request(for: url).timeoutInterval == 60)
    }

    @Test("cloud functions production origin is pinned")
    func cloudFunctionsOriginIsPinned() {
        #expect(Endpoint.cloudFunctionsOrigin(projectID: "parentodo-4e4c6")
            == "https://us-central1-parentodo-4e4c6.cloudfunctions.net")
    }

    @Test("production cloud functions URL keeps host, region and name")
    @MainActor
    func cloudFunctionsProductionURLIsPinned() {
        // `cloudFunctions` picks the emulator only when `UserRepository.useEmulators` is set.
        // The unit-test host leaves it unset, so this pins the production branch.
        #expect(!UserRepository.useEmulators)
        #expect(Endpoint.cloudFunctions(name: "lookupFamilyInvite").url.absoluteString
            == "https://us-central1-parentodo-4e4c6.cloudfunctions.net/lookupFamilyInvite")
        #expect(Endpoint.cloudFunctions(name: "restoreMember").url.absoluteString
            == "https://us-central1-parentodo-4e4c6.cloudfunctions.net/restoreMember")
        #expect(Endpoint.cloudFunctions(name: "archiveMember").url.absoluteString
            == "https://us-central1-parentodo-4e4c6.cloudfunctions.net/archiveMember")
        #expect(Endpoint.cloudFunctions(name: "acceptJoinFamily").url.absoluteString
            == "https://us-central1-parentodo-4e4c6.cloudfunctions.net/acceptJoinFamily")
        #expect(Endpoint.cloudFunctions(name: "createFamilyInvite").url.absoluteString
            == "https://us-central1-parentodo-4e4c6.cloudfunctions.net/createFamilyInvite")
    }

    @Test("emulator cloud functions URL matches the pre-refactor interpolation")
    func cloudFunctionsEmulatorURLIsPinned() {
        // Same string the old repositories built:
        // "\(EmulatorEndpoints.functionsBaseURL(projectID: projectID))/restoreMember"
        let emulatorBase = EmulatorEndpoints.functionsBaseURL(projectID: "parentodo-4e4c6")
        let expectedPort = EmulatorEndpoints.host + ":" + String(EmulatorEndpoints.functionsPort)
        #expect(emulatorBase == "http://\(expectedPort)/parentodo-4e4c6/us-central1")
    }
}
