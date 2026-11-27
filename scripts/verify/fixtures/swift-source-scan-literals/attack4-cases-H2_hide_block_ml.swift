let a = 1
let s = """
\(a)\(/\/*/)
"""
try await session.signOut(reason: .x)
let t = """
\(a)\(/*\//)
"""
print(s, t)
