let s = #"""
  \#(f("\(1)"))
  """#
try await session.signOut(reason: .x)
print(s)
