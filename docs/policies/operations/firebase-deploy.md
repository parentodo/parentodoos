# Firebase 배포

## 프로젝트와 데이터베이스

- **프로젝트**: `parentodo-4e4c6` / DB: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database
- **Rules 배포**: DB마다 `firebase deploy --only firestore:parentodo-dev`, `firebase deploy --only firestore:parentodo-prod`처럼 DB를 지정한다. 이것만 지원하는 Rules 배포 방법이다. 지정한 DB 하나에 Rules와 Indexes를 함께 배포한다.
- ❌ **`firestore:rules` 금지**: `firebase.json`의 `firestore` 배열 설정에서 `--only firestore:rules`가 고르는 DB는 CLI 버전에 따라 다르다. 메인 Mac의 Homebrew firebase-tools 14.27.0(`tf-deploy.sh`가 쓰는 `firebase`)은 DB를 하나도 고르지 않아 **아무 Rules도 배포하지 않고 성공으로 끝난다**. 15.36.0은 DB 3개 모두에 Rules만 배포한다(`lib/firestore/fsConfig.js` `getFirestoreConfig`). 저장소는 CLI 버전을 고정하지 않으므로 이 명령을 쓰지 않는다. 배포 전에 `firebase --version`을 확인한다.
- **Indexes 배포**: named database마다 따로 배포해야 한다. `firebase deploy --only firestore:parentodo-prod`처럼 DB를 지정하지 않으면 prod는 index 0개로 남고, collection group 쿼리가 런타임에 `FAILED_PRECONDITION: The query requires an index`로 실패한다 (2026-11-08: prod 0/11, anchor resumer가 5분마다 실패). 확인: `gcloud firestore indexes composite list --project=parentodo-4e4c6 --database=parentodo-prod --format='value(state)'`. preflight `firestore_index_parity`가 선언 개수와 비교해 drift를 경고한다.
- **배포 전 확인**: `firebase use` 또는 `--project parentodo-4e4c6` 명시 (CLI 캐시 함정 주의 → [[policies/operations/known-traps]])

## Family ID tombstone 배포 순서 (2026-11-27)

퍼지된 Family ID를 클라이언트가 다시 만들지 못하게 하는 변경이다. Rules의 `validFamilyCreate`는 `purgedFamilies/{familyId}`가 있으면 Family create를 거부하고, 서버의 `purgeFamily`는 첫 삭제 전에 그 tombstone을 쓴다. 순서를 지켜야 tombstone 없는 퍼지가 남지 않는다.

1. **Functions 먼저** 배포한다. 이후의 모든 퍼지(계정 삭제 5단계, 매일 퍼지)가 tombstone을 쓴다.
2. **사전 점검(읽기 전용)**: `node scripts/tools/check-family-id-reuse.js --project <project-id>`. DB마다 `pendingSweepFamilies`(끝나지 않은 계정 삭제의 lastParent Family 수)와 `reborn`을 보여 준다. `reborn`은 tombstone이 있는 ID에 지금 Family가 있고 `deleted_at`이 없거나(30일 대기 중이거나 퍼지 중인 Family에는 있다) `created_at`이 tombstone의 `purged_at`보다 나중인 Family다. `created_at`은 클라이언트가 정하므로 그것만으로 항목을 빼지 않는다. `pendingLiveNow`(그 목록 중 지금 `family/{id}`가 있는 항목)가 하나라도 있으면 배포를 멈추고 소유자에게 묻는다. 쓰기 호출이 없고 `--project`가 없으면 실행하지 않는다.
3. **backfill**: `pendingSweepFamilies`가 모든 DB에서 0이면 건너뛴다. 아니면 `node scripts/tools/backfill-family-tombstones.js --project <project-id>`(dry run)로 쓸 목록을 확인한 뒤 같은 명령에 `--apply`를 붙여 쓴다. 이미 있는 tombstone은 건드리지 않으므로 다시 실행해도 새로 쓸 것만 쓴다. 지금 Family가 있는 ID에는 tombstone을 쓰지 않고 `needsOwnerDecision`에 적으며, dry run에서도 exit 2로 끝난다. exit 2면 배포를 멈추고 소유자에게 묻는다. tombstone을 건너뛰어도 그 Family가 남는 것은 아니다. `purged true`인 항목은 그 계정 삭제의 final pass가 지운다. `purged false`인 항목은 final pass가 돌지 않고 5단계가 돈다. 5단계는 원래 Family면 퍼지하고, 다시 만들어진 Family면 매 재시도마다 `family_purge_not_eligible`로 실패한다. Rules 배포 전에 `--apply` 실행이 exit 0으로 끝날 때까지 다시 실행한다. 이전 인스턴스에서 아직 돌던 퍼지가 backfill이 읽은 뒤에 Family를 지우면 그 ID에 tombstone이 빠질 수 있기 때문이다(다시 실행하면 그 tombstone을 쓴다). 다시 실행해서 exit 2가 나와도 멈추고 묻는다.
4. **Rules**를 DB마다 배포한다(위 "Rules 배포").
5. Rules 배포 뒤 2단계의 사전 점검을 다시 실행한다. `pendingLiveNow`나 `reborn`에 항목이 있으면 소유자에게 묻는다.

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
