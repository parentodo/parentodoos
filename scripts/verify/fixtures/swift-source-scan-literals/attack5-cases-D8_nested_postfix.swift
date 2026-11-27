let db = Firestore
#if DEBUG
  #if os(macOS)
  .firestore()
  #endif
#else
  .firestore()
#endif
print(db)
