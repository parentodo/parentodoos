let db = Firestore
#if FOO2
  .firestore()
#elseif (DEBUG &&
  !FOO2)
  .firestore()
#endif
print(db)
