final class S2 { @available(*, deprecated, message: "CALLSITE") func signOut(reason: SignOutReason) async throws {} }
let s2 = S2()
try await s2.signOut(`reason`: .x)
