let db = Firestore
#if canImport(
  Foundation)
  .firestore()
#else
  .firestore()
#endif
print(db)
