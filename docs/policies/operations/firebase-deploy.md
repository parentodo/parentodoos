# Firebase 배포

## 프로젝트와 데이터베이스

- **프로젝트**: `parentodo-4e4c6` / DB: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database
- **Rules 배포**: DB마다 `firebase deploy --only firestore:parentodo-dev`, `firebase deploy --only firestore:parentodo-prod`처럼 DB를 지정한다. 이것만 지원하는 Rules 배포 방법이다. 지정한 DB 하나에 Rules와 Indexes를 함께 배포한다.
- ❌ **`firestore:rules` 금지**: `firebase.json`의 `firestore` 배열 설정에서 `--only firestore:rules`가 고르는 DB는 CLI 버전에 따라 다르다. 메인 Mac의 Homebrew firebase-tools 14.27.0(`tf-deploy.sh`가 쓰는 `firebase`)은 DB를 하나도 고르지 않아 **아무 Rules도 배포하지 않고 성공으로 끝난다**. 15.36.0은 DB 3개 모두에 Rules만 배포한다(`lib/firestore/fsConfig.js` `getFirestoreConfig`). 저장소는 CLI 버전을 고정하지 않으므로 이 명령을 쓰지 않는다. 배포 전에 `firebase --version`을 확인한다.
- **Indexes 배포**: named database마다 따로 배포해야 한다. `firebase deploy --only firestore:parentodo-prod`처럼 DB를 지정하지 않으면 prod는 index 0개로 남고, collection group 쿼리가 런타임에 `FAILED_PRECONDITION: The query requires an index`로 실패한다 (2026-11-08: prod 0/11, anchor resumer가 5분마다 실패). 확인: `gcloud firestore indexes composite list --project=parentodo-4e4c6 --database=parentodo-prod --format='value(state)'`. preflight `firestore_index_parity`가 선언 개수와 비교해 drift를 경고한다.
- **배포 전 확인**: `firebase use` 또는 `--project parentodo-4e4c6` 명시 (CLI 캐시 함정 주의 → [[policies/operations/known-traps]])
- **Functions 배포 보류 (2026-11-27)**: `fix/op-identity-mismatch`가 `fix/acctdel-n2-hang`과 함께 들어가기 전에는 Functions를 배포하지 않는다. 두 브랜치는 한 번에 배포한다. N2만 있는 옛 인스턴스가 새 row 배치(`target_rows_id`)의 operation을 claim하면 operation id 아래에서 target을 찾지 못해 `failedPermanent`(`targets_missing`)로 끝내고, successor는 archive operation만 받는다(`ensureMemberArchiveCascade`).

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
