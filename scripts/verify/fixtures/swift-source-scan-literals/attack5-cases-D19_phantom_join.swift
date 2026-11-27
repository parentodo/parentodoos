struct S { func signOut(reason: SignOutReason) {} }
let t = S()
let f = t
#if DEBUG
  .signOut
#else
  .signOut
#endif
f(.x)
