let `a/*b` = 1
try await session.signOut(reason: .x)
let `c*/d` = 2
print(`a/*b`, `c*/d`)
