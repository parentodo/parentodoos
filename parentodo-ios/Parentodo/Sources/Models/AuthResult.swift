import Foundation

/// Domain-layer auth result. Maps from FirebaseAuth.AuthDataResult inside repositories.
/// This type is Foundation-only — safe to use in ViewModels and protocols.
struct AuthResult: Sendable {
    let uid: String
    let email: String?
    let displayName: String?
    let photoURL: URL?
    let providerID: String
}
