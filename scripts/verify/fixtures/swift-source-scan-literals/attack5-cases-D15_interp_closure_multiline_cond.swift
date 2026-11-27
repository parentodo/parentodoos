func g() async throws -> Int {
  let s = """
  \({ () -> Int in
  #if (DEBUG ||
    FOO)
  let db = Firestore.firestore(); print(db)
  #endif
  return 1
  }())
  """
  print(s)
  try await session.signOut(reason: .x)
  return 1
}
