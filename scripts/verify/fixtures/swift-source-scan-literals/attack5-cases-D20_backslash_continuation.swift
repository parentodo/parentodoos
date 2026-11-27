let db = Firestore
#if DEBUG || \
  FOO
  .firestore()
#else
  .firestore()
#endif
print(db)
