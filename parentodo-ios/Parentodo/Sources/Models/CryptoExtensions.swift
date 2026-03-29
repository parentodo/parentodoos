import CryptoKit
import Foundation

extension String {
    /// Returns the lowercase SHA-256 hex digest of this string's UTF-8 bytes.
    func sha256HexDigest() -> String {
        let hash = SHA256.hash(data: Data(self.utf8))
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }
}
