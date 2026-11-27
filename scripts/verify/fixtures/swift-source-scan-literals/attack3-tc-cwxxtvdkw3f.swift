let s = "a"
guard /"/.firstMatch(in: s) == nil else { fatalError() }
try await session.signOut(reason: .x)
let t = "q"
print(t)
