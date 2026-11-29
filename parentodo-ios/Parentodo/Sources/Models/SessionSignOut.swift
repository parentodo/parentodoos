import Foundation

/// Why the signed-in session ends.
enum SignOutReason: Equatable, Sendable {
    /// The user chose Sign Out.
    case userRequested
    /// The persisted session cannot refresh its token at launch (revoked, expired, disabled), but the
    /// account may be live, for example after a password reset on another device.
    case sessionInvalid
    /// Firebase Auth dropped the user by itself; the app cannot tell whether the account is gone.
    case signedOutBySDK
    /// The server answered that the account no longer exists (Auth userNotFound).
    case accountGone
    case accountDeleted(AccountDeletionNotice)

    /// Review r2 B3: only the user's own choice or the server's answer that the account is gone erases the
    /// device's copy of the user's data (the Firestore cache with its unsynced writes, preferences, Siri).
    var erasesDeviceData: Bool {
        switch self {
        case .userRequested, .accountGone, .accountDeleted: true
        case .sessionInvalid, .signedOutBySDK: false
        }
    }
}

/// The single sign-out path. It erases the device, then replaces the session's repositories and store.
@MainActor
protocol SessionSigningOut: AnyObject {
    func signOut(reason: SignOutReason) async throws
    /// Called with the uid that signed in, or that a launch finds signed in, before its first Firestore use.
    /// It records that uid as the owner of the device's data; data of a different recorded owner is erased first.
    func prepareForSignIn(uid: String) async throws
}

/// r4 N7: data of a different owner could not be erased, so the new uid must not sign in on top of it.
struct RetainedDataEraseFailed: LocalizedError {
    static var message: String {
        AppStrings.auth(
            "auth.sign_in.previous_data_not_erased",
            defaultValue: "This device still holds another account's data and couldn't remove it. "
                + "Try signing in again, or sign in with the account that used this device before."
        )
    }

    var errorDescription: String? { Self.message }
}
