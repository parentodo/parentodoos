func `sign out // later`() {}
func g() async throws { `sign out // later`(); try await session.signOut(reason: .x) }
