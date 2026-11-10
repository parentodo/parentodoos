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

    static func cloudFunctionsOrigin(projectID: String) -> String {
        "https://us-central1-\(projectID).cloudfunctions.net"
    }

    private static var cloudFunctionsProjectID: String {
        FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
    }
}
