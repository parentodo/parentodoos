
struct App { var name = "a" }
struct Firestore { static func firestore() -> Firestore { Firestore() }; var app = App() }
struct S { func signOut(reason: Int) async throws {} }
func f(_ s: String) -> String { s }
func t(session: S, ok: Bool) async throws {
  let r = /"/
  let a = "\(Firestore.firestore().app.name)"
  let b = "\(f("a\"b"))"; let db = Firestore.firestore()
  let c = "\(ok ? "https://a" : "b")"; let db2 = Firestore.firestore()
  let rx = #/https?://\S+/#; let db3 = Firestore.firestore()
  try await session.`signOut`(reason: 1)
  let s = "\u{301}x"; let s2 = "́x"
  _ = (r, a, b, db, c, db2, rx, db3, s, s2)
}
