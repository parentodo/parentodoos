let a = 1; let u = "q"
let s = "\(a) \(/"/.firstMatch(in: u) != nil)"
try await session.signOut(reason: .x)
print(s)
