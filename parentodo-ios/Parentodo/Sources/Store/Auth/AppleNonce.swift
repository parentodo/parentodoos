import Foundation

/// The two halves of an Apple sign-in nonce: Apple receives the hash, Firebase checks the raw value.
struct AppleNonce: Equatable, Sendable {
    let hashed: String
    let raw: String
}

extension AuthRepositoryProtocol {
    /// A fresh nonce taken out of the repository, so no screen reads or clears its stored nonce.
    func takeAppleNonce() -> AppleNonce? {
        let hashed = generateNonce()
        guard let raw = currentRawNonce() else { return nil }
        clearNonce()
        return AppleNonce(hashed: hashed, raw: raw)
    }
}
