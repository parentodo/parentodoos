func g() async throws {
  try await session
  #if (DEBUG ||
    FOO)
    .signOut(reason: .x)
  #else
    .signOut(reason: .userRequested)
  #endif
}
