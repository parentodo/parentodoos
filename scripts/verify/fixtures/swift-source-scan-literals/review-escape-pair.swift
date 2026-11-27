func escape(_ s: String) -> String { s.replacingOccurrences(of: #"""#, with: #"\""#) }
func makeStore() -> Firestore { Firestore.firestore() }
func unescape(_ s: String) -> String { s.replacingOccurrences(of: #"\""#, with: #"""#) }
