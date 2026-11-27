let db = Firestore
#if (DEBUG ||
  FOO)
  .firestore()
#endif
print(db)
