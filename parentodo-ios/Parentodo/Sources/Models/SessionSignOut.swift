import Foundation

/// Why the signed-in session ends. Every reason erases the device's copy of the user's data.
enum SignOutReason: Equatable, Sendable {
    case userRequested
    /// The persisted session could not refresh its token at launch.
    case sessionInvalid
    /// Firebase Auth dropped the user by itself, for example after the account was deleted on another device.
    case signedOutBySDK
    case accountDeleted(AccountDeletionNotice)
}

/// The single sign-out path. It erases the device, then replaces the session's repositories and store.
@MainActor
protocol SessionSigningOut: AnyObject {
    func signOut(reason: SignOutReason) async throws
}
