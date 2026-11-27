let db = Firestore
/* c */ #if DEBUG
  .firestore()
#endif
print(db)
