let a = #"""x"""#
try await session.signOut(reason: .x)
let b = #"""x"""#
print(a, b)
