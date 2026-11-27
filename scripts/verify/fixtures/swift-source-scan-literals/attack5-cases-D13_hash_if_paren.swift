let db = Firestore
#if(DEBUG)
  .firestore()
#endif
print(db)
