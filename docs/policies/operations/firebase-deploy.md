# Firebase 배포

## 프로젝트와 데이터베이스

- **프로젝트**: `parentodo-4e4c6` / DB: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database
- **Rules 배포**: `firebase deploy --only firestore:parentodo-dev`는 그 DB 하나에 Rules와 Indexes를 함께 배포한다. `firebase deploy --only firestore:rules`는 Indexes 없이 Rules만, `firebase.json`의 `firestore` 배열에 있는 DB 3개(`(default)`, `parentodo-dev`, `parentodo-prod`) 모두에 배포한다. firebase-tools 15.36 기준 근거: `lib/firestore/fsConfig.js` `getFirestoreConfig`가 `firestore:rules` 대상이면 `allDatabases = true`로 배열 전체를 돌려주고, `lib/deploy/firestore/prepare.js`가 `firestore:rules`일 때 `firestoreIndexes`를 끈 채 항목마다 `prepareRules`를 호출한다. 예전 문서의 "default DB만 배포"는 이 버전에서 사실이 아니다.
- **Indexes 배포**: named database마다 따로 배포해야 한다. `firebase deploy --only firestore:parentodo-prod`처럼 DB를 지정하지 않으면 prod는 index 0개로 남고, collection group 쿼리가 런타임에 `FAILED_PRECONDITION: The query requires an index`로 실패한다 (2026-11-08: prod 0/11, anchor resumer가 5분마다 실패). 확인: `gcloud firestore indexes composite list --project=parentodo-4e4c6 --database=parentodo-prod --format='value(state)'`. preflight `firestore_index_parity`가 선언 개수와 비교해 drift를 경고한다.
- **배포 전 확인**: `firebase use` 또는 `--project parentodo-4e4c6` 명시 (CLI 캐시 함정 주의 → [[policies/operations/known-traps]])

## Firestore 데이터 직접 조회 (디버깅용)

시뮬레이터 로그 캡처(`Logger.debug` → 저장 안 됨, `print` → xclog stderr 미포함)보다 **REST API 직접 조회가 가장 빠르다.**

```bash
# 1. gcloud 인증 토큰 발급
TOKEN=$(gcloud auth print-access-token)

# 2. 컬렉션 전체 조회 (필드 타입까지 확인 가능)
curl -s "https://firestore.googleapis.com/v1/projects/parentodo-4e4c6/databases/parentodo-dev/documents/family/{familyId}/todos?pageSize=100" \
  -H "Authorization: Bearer $TOKEN" | python3 -c "
import json, sys
data = json.load(sys.stdin)
for doc in data.get('documents', []):
    fields = doc.get('fields', {})
    print(doc['name'].split('/')[-1], {k: list(v.keys())[0] for k, v in fields.items()})
"

# 3. 특정 문서 조회
curl -s "https://firestore.googleapis.com/v1/projects/parentodo-4e4c6/databases/parentodo-dev/documents/family/{familyId}/todos/{docId}" \
  -H "Authorization: Bearer $TOKEN" | python3 -m json.tool
```

**주의**: `firebase-admin` npm은 설치 안 되어 있음. `gcloud auth` + REST API 사용할 것.
