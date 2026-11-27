import Foundation
enum SignOutReason: Sendable { case x, userRequested }
final class Session: Sendable { @available(*, deprecated, message: "CALLSITE") func signOut(reason: SignOutReason) async throws {} }
let session = Session()
final class Firestore { @available(*, deprecated, message: "FSCALL") static func firestore() -> Firestore { Firestore() } }
func f(_ s: String) -> String { s }
