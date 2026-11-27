let a = #"""#
try await session.signOut(reason: .x)
let b = #"""
  x
  """#
print(a, b)
