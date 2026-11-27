let db = Firestore
#if DEBUG
  .firestore()
#else
  .firestore()
#endif
print(db)
