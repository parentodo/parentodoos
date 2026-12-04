import Foundation
import FirebaseCore

// MARK: - Outbound URL boundary

/// The single door for URLs this app dials. Every host the app calls today is
/// expressed here so a host or path change is a one-file, compiler-checked edit.
/// Pinned byte-for-byte by `EndpointContractTests`.
enum Endpoint {
    /// Cloud Functions callable-style REST host (or the local emulator factory).
    case cloudFunctions(name: String)
    /// Firebase Hosting origin plus a fixed path.
    case hosting(path: String)

    /// Origin of the Firebase Hosting site that serves invite links.
    static let hostingOrigin = "https://parentodo-4e4c6.firebaseapp.com"

    static var invitePath: String {
        Bundle.main.bundleIdentifier == "com.2pac.parentodo.dev"
            ? "/dev/invite/" : "/invite/"
    }

    static var inviteLinkBase: String { hostingOrigin + invitePath }

    /// The token in an inbound invite link, from either the dev or the prod prefix.
    static func inviteToken(from url: URL) -> String? {
        let path = url.path
        for prefix in ["/dev/invite/", "/invite/"] where path.hasPrefix(prefix) {
            let token = String(path.dropFirst(prefix.count))
            return token.isEmpty ? nil : token
        }
        return nil
    }

    var url: URL {
        switch self {
        case .cloudFunctions(let name):
            let projectID = Self.cloudFunctionsProjectID
            let string = UserRepository.useEmulators
                ? "\(EmulatorEndpoints.functionsBaseURL(projectID: projectID))/\(name)"
                : "\(Self.cloudFunctionsOrigin(projectID: projectID))/\(name)"
            // Every case is built by interpolation from known-good parts, so a
            // failure here means a malformed function name — a programming error.
            guard let url = URL(string: string) else {
                preconditionFailure("Endpoint produced an invalid URL: \(string)")
            }
            return url
        case .hosting(let path):
            guard let url = URL(string: Self.hostingOrigin + path) else {
                preconditionFailure("Endpoint produced an invalid URL: \(Self.hostingOrigin)\(path)")
            }
            return url
        }
    }

    /// How long a request to the local Firebase emulator may wait for its answer. A cold emulator function can take
    /// minutes to load on a shared build Mac, so 300 s instead of URLRequest's 60 s default. Real servers keep the default.
    static let emulatorRequestTimeout: TimeInterval = 300

    /// The request for a Cloud Functions URL (the family callables and the Todo lifecycle endpoints). With the emulator switch on (`UserRepository.useEmulators`, the switch
    /// that points Functions and Firestore at localhost) it waits `emulatorRequestTimeout`; otherwise URLRequest's default.
    static func request(for url: URL, useEmulators: Bool = UserRepository.useEmulators) -> URLRequest {
        var request = URLRequest(url: url)
        if useEmulators { request.timeoutInterval = emulatorRequestTimeout }
        return request
    }

    static func cloudFunctionsOrigin(projectID: String) -> String {
        "https://us-central1-\(projectID).cloudfunctions.net"
    }

    private static var cloudFunctionsProjectID: String {
        FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
    }
}
