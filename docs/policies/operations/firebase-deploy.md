# Firebase 배포

## 프로젝트와 데이터베이스

- **프로젝트**: `parentodo-4e4c6` / DB: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database
- **Rules 배포**: DB마다 `firebase deploy --only firestore:parentodo-dev`, `firebase deploy --only firestore:parentodo-prod`처럼 DB를 지정한다. 이것만 지원하는 Rules 배포 방법이다. 지정한 DB 하나에 Rules와 Indexes를 함께 배포한다.
- ❌ **`firestore:rules` 금지**: `firebase.json`의 `firestore` 배열 설정에서 `--only firestore:rules`가 고르는 DB는 CLI 버전에 따라 다르다. 메인 Mac의 Homebrew firebase-tools 14.27.0(`tf-deploy.sh`가 쓰는 `firebase`)은 DB를 하나도 고르지 않아 **아무 Rules도 배포하지 않고 성공으로 끝난다**. 15.36.0은 DB 3개 모두에 Rules만 배포한다(`lib/firestore/fsConfig.js` `getFirestoreConfig`). 저장소는 CLI 버전을 고정하지 않으므로 이 명령을 쓰지 않는다. 배포 전에 `firebase --version`을 확인한다.
- **Indexes 배포**: named database마다 따로 배포해야 한다. `firebase deploy --only firestore:parentodo-prod`처럼 DB를 지정하지 않으면 prod는 index 0개로 남고, collection group 쿼리가 런타임에 `FAILED_PRECONDITION: The query requires an index`로 실패한다 (2026-11-08: prod 0/11, anchor resumer가 5분마다 실패). 확인: `gcloud firestore indexes composite list --project=parentodo-4e4c6 --database=parentodo-prod --format='value(state)'`. preflight `firestore_index_parity`가 선언 개수와 비교해 drift를 경고한다.
- **배포 전 확인**: `firebase use` 또는 `--project parentodo-4e4c6` 명시 (CLI 캐시 함정 주의 → [[policies/operations/known-traps]])
- **Functions 배포 보류 (2026-11-27)**: `fix/op-identity-mismatch`가 `fix/acctdel-n2-hang`과 함께 들어가기 전에는 Functions를 배포하지 않는다. 두 브랜치는 한 번에 배포한다. N2만 있는 옛 인스턴스가 새 row 배치(`target_rows_id`)의 operation을 claim하면 operation id 아래에서 target을 찾지 못해 `failedPermanent`(`targets_missing`)로 끝내고, successor는 archive operation만 받는다(`ensureMemberArchiveCascade`).

## Family ID tombstone 배포 순서 (2026-11-27)

새 리비전이 퍼지한 Family ID와 backfill이 tombstone을 쓴 Family ID를 클라이언트가 다시 만들지 못하게 하는 변경이다. Rules의 `validFamilyCreate`는 `purgedFamilies/{familyId}`가 있으면 Family create를 거부하고, 서버의 `purgeFamily`는 첫 삭제 전에 그 tombstone을 쓴다. 아래 순서를 지키면 이전 리비전이 tombstone 없이 퍼지한 ID 중 점검에 보이는 ID에 backfill이 tombstone을 쓴다. 모든 퍼지가 tombstone을 받지는 않는다. 다음 두 종류의 ID는 tombstone을 받지 못하고 배포 뒤에도 다시 만들 수 있다. 첫째는 이전 리비전의 계정 삭제 5단계가 퍼지했고, 그 계정 삭제의 final pass가 마지막 `--apply`가 그 fence를 읽기 전에 끝난 ID다. 퍼지한 시각은 상관없으므로 Functions 배포 전의 퍼지도 첫째 종류에 든다. final pass는 어느 리비전에서든 돌 수 있고, 끝나면 기록의 Family 목록을 비운다. 둘째는 이전 리비전의 매일 퍼지가 재확인을 마치고 마커를 지운 ID다. 점검 스크립트와 backfill 스크립트는 두 종류의 ID를 보지 못한다. 이 ID에 Family를 다시 만들어도 그 Family를 지울 계정 삭제나 매일 퍼지가 남아 있지 않고, 그 ID 아래에 남은 데이터도 없다. 그래서 이 상태를 받아들인다. 첫째 종류의 ID 중 일부는 이 문서에 적은 사실 어느 것에도 남지 않는다. final pass가 끝난 fence의 `families`는 비어 있고, `accountDeletionRequests/{uid}`의 `family_cases`는 Family ID를 담지 않으며, 이전 리비전의 계정 삭제 코드(5단계의 `purgeFamily` 포함)는 그 Family ID를 로그에 남기지 않는다. 그래서 소유자는 그런 ID를 끝내 알지 못할 수 있다. 그런 ID에도 남은 데이터와 남은 정리 실행이 없으므로 이 한계도 받아들인다. 소유자는 다음 사실을 읽기 전용으로 모아 첫째 종류의 일부를 찾을 수 있다. 배포 순서 중에 실행한 점검의 `purgedNoTombstone` 항목, `parentodo-prod`의 `accountDeletionRequests/{uid}`와 그 사용자의 DB별 `accountDeletions/{uid}` 중 `families`에 Family가 있는 항목, Functions 배포를 시작한 시각 이후의 `final_pass_family_present`와 `deleted_user_dangling_family` 로그다. 이 사실로는 final pass 전에 점검이 목록에 올린 ID만 찾는다. 앞의 점검에 보였다가 뒤의 점검에서 tombstone 없이 사라진 `purgedNoTombstone` 항목이 첫째 종류다.

1. **Functions 먼저** 배포한다. 새 리비전의 퍼지(계정 삭제 5단계, 매일 퍼지)는 모두 tombstone을 쓴다. Functions 배포를 시작한 시각과 끝난 시각을 적어 둔다. **이전 리비전 종료 시점**은 `deleteAccount`, 계정 삭제 sweep(`sweepAccountDeletions`), 매일 퍼지(`purgeExpiredDeletedFamilies`)의 이전 리비전이 띄운 인스턴스가 하나도 없고, Functions 배포가 끝나고 540초 이상 지난 때다. 540초는 `deleteAccount`와 sweep의 `timeoutSeconds`지만 그것만으로는 부족하다. Cloud Run은 요청 시간이 초과돼도 인스턴스를 멈추지 않는다. 그래서 이전 인스턴스의 `purgeFamily`는 마지막 `recursiveDelete`와 사용자 링크 정리에서 기한을 보지 않고, 그 뒤에도 tombstone 없이 Family를 지울 수 있다. 소유자가 Google Cloud 콘솔에서 확인한다. Cloud Monitoring의 Metrics explorer에서 리소스를 Cloud Run Revision(`cloud_run_revision`), 측정항목을 Container instance count로 고르고, `service_name`을 세 함수의 Cloud Run 서비스로 거른 뒤 `revision_name`으로 묶는다. 이번 배포로 생긴 리비전이 아닌 모든 리비전에서 `state`(active, idle)를 합친 값이 0이고, 0이 된 뒤 3분 이상 0으로 남아야 한다. 이 측정항목은 1분마다 샘플링되고 최대 2분 늦게 보이기 때문이다. 세 함수의 서비스는 Cloud Run 콘솔의 서비스 목록에서 고른다.
2. **사전 점검(읽기 전용)**: `node scripts/tools/check-family-id-reuse.js --project <project-id>`. DB마다 `pendingSweepFamilies`(끝나지 않은 계정 삭제의 lastParent Family 수), `pendingLiveNow`(그 목록 중 지금 `family/{id}`가 있는 항목), `purgedNoTombstone`(끝났든 아니든 계정 삭제 fence의 lastParent 항목 중 `family/{id}`가 없고 tombstone도 없는 ID. 이 ID는 다시 만들 수 있다. 끝난 계정 삭제의 fence는 보통 Family를 하나도 적고 있지 않으므로, 이 목록의 항목은 대부분 끝나지 않은 계정 삭제에서 나온다), `reborn`을 보여 준다. `reborn`은 tombstone이 있는 ID에 지금 Family가 있고 `deleted_at`이 없거나(30일 대기 중이거나 퍼지 중인 Family에는 있다) `created_at`이 tombstone의 `purged_at`보다 나중인 Family다. `created_at`은 클라이언트가 정하므로 그것만으로 항목을 빼지 않는다. `danglingUserLinks`는 `family_id`가 없는 `family/{id}`를 가리키는 사용자다. tombstone이 있든 없든 적는다. 네 목록 중 하나라도 항목이 있으면 exit 2, 모두 비어 있을 때만 exit 0으로 끝난다. Rules 배포 전에는 `purgedNoTombstone` 항목은 3단계 backfill로 해결하고, `pendingLiveNow`, `reborn`, `danglingUserLinks` 항목이 있으면 배포를 멈추고 소유자에게 묻는다. `danglingUserLinks` 항목이 있으면 묻기 전에 점검을 한 번 더 실행한다. 점검이 사용자를 읽은 뒤 그 Family를 읽기 전에 매일 퍼지가 Family를 지우면 그 실행에만 항목이 보인다. 매일 퍼지는 Family를 지우기 전에 그 Family의 uid 배열에 있는 사용자의 링크부터 지우므로, 다시 실행하면 사라진다. 다시 실행해도 남아 있으면 아래 **남은 `danglingUserLinks` 항목**대로 멈추고 묻는다. 쓰기 호출이 없고 `--project`가 없으면 실행하지 않는다.
3. **backfill**: **이전 리비전 종료 시점** 뒤에 시작한 점검에서 모든 DB의 `purgedNoTombstone`이 비어 있으면 건너뛴다. 그 전에는 이전 인스턴스가 tombstone 없이 퍼지할 수 있기 때문이다. 아니면 `node scripts/tools/backfill-family-tombstones.js --project <project-id>`(dry run)로 쓸 목록을 확인한 뒤 같은 명령에 `--apply`를 붙여 쓴다. 쓰는 대상은 점검의 `purgedNoTombstone`과 같다. 이미 있는 tombstone은 건드리지 않으므로 다시 실행해도 새로 쓸 것만 쓴다. 끝나지 않은 계정 삭제의 ID 중 지금 Family가 있는 ID에는 tombstone을 쓰지 않고 `needsOwnerDecision`에 적으며, dry run에서도 exit 2로 끝난다. exit 2면 배포를 멈추고 소유자에게 묻는다. tombstone을 건너뛰어도 그 Family가 남는 것은 아니다. `purged true`인 항목은 Family가 삭제 중인 uid를 담고 있지 않으면 그 계정 삭제의 final pass가 Family와 그 아래 전부를 지운다. 담고 있으면 삭제가 그 Family에 대해 1단계부터 다시 돌고, 결과는 멤버 구성에 달려 있으므로 소유자에게 묻는다. `purged false`인 항목은 final pass가 아니라 5단계가 돈다. 그 시점에 Family의 활성 부모가 없고 `deleted_at`이 있으며 `scheduled_hard_delete_at`이 지났으면, 누가 만들었든 5단계가 퍼지한다. 다시 만들어진 Family라도 마지막 부모가 떠나 이 상태가 되면 퍼지된다. 아니면 5단계가 `family_purge_not_eligible`로 실패하고 재시도하며, 실패하는 동안 final pass는 돌지 않는다. `--apply` 실행이 exit 0으로 끝날 때까지 다시 실행한다. exit 0으로 끝난 마지막 `--apply` 실행은 **이전 리비전 종료 시점** 뒤에 시작해야 한다. 그 전에 시작한 실행은 그 뒤에 이전 인스턴스가 퍼지한 ID를 보지 못한다. 그 뒤에 시작한 실행도 맨 위에 적은 첫째 종류의 ID는 보지 못한다. 다시 실행해서 exit 2가 나와도 멈추고 묻는다. 그 뒤 2단계의 사전 점검을 다시 실행한다. exit 0이어야 Rules를 배포한다.
4. **Rules**를 DB마다 배포한다(위 "Rules 배포").
5. Rules 배포 뒤 2단계의 사전 점검을 다시 실행한다. exit 0이어야 한다. `pendingLiveNow`, `purgedNoTombstone`, `reborn`, `danglingUserLinks` 중 어디든 항목이 있으면(exit 2) 소유자에게 묻는다. 이어서 소유자가 Functions 배포를 시작한 시각 이후의 로그에서 `final_pass_family_present`와 `deleted_user_dangling_family`를 찾는다. 콘솔의 Logs Explorer에서 두 문자열로 검색하거나, 소유자 터미널에서 `gcloud logging read '("final_pass_family_present" OR "deleted_user_dangling_family") AND timestamp>="<Functions 배포를 시작한 시각, RFC 3339>"' --project=parentodo-4e4c6`를 실행한다. `final_pass_family_present`는 새 리비전의 final pass가 퍼지한 ID에서 Family를 다시 찾았을 때 남고, final pass는 그 Family를 지운다. 새 리비전은 배포 도중부터 요청을 받으므로 배포를 시작한 시각부터 찾는다. 한 건이라도 있으면 배포를 멈추고 소유자에게 묻는다. **이전 리비전 종료 시점** 전에 이전 리비전의 final pass가 퍼지한 ID에 다시 만들어진 Family를 지우면 로그가 남지 않는다. 그때는 점검의 `danglingUserLinks`가 신호다. `deleted_user_dangling_family`는 계정 삭제가 없는 Family를 `family_id`로 가리키는 사용자 문서를 지울 때 남는다. 그 삭제가 `danglingUserLinks` 항목을 없애므로 그때는 이 로그가 신호다. 이 로그는 새 리비전만 남긴다. **이전 리비전 종료 시점** 전에 이전 리비전의 final pass가 다시 만들어진 Family를 지우고, 이전 리비전의 계정 삭제 6단계가 그 Family를 가리키는 사용자 문서까지 지우면 `danglingUserLinks` 항목도 로그도 남지 않는다. 이 구간에는 신호가 없다. 이전 리비전의 동작 두 개가 Functions 배포를 시작한 때부터 **이전 리비전 종료 시점**까지 겹쳐야 생기는 경우이므로 받아들인다. 이 구간은 Functions 배포 시간에 약 12분(540초와 3분 확인)을 더한 것 이상이고, 이전 인스턴스가 남아 있는 동안에는 끝나지 않는다.

**남은 `danglingUserLinks` 항목.** 다시 실행해도 남는 항목이 있으면 배포를 멈추고 소유자에게 묻는다. 그 링크를 지울지, 어떻게 지울지는 소유자가 정한다. 에이전트와 점검 스크립트는 사용자 문서를 고치지 않는다. 물을 때 다음 사실을 읽기 전용으로 모아 함께 낸다.

- `users/{uid}`의 `family_id`, `member_id`와 그 문서의 마지막 갱신 시각.
- 항목의 `tombstoned`. tombstone이 있으면 `purgedFamilies/{familyId}`의 `purged_at`.
- `family/{familyId}` 아래에 남은 하위 문서(`members`, `todos`, `invites`)가 있는지.
- `parentodo-prod`의 `accountDeletionRequests/{uid}`가 있는지. 계정 삭제 기록은 어느 DB의 항목이든 prod에만 있다. 있으면 그 사용자의 계정 삭제가 진행 중이고, 삭제가 사용자 문서를 지울 때 항목이 사라지며 `deleted_user_dangling_family`가 남는다. 이 로그는 새 리비전만 남기므로, **이전 리비전 종료 시점** 전에 이전 리비전이 사용자 문서를 지우면 로그 없이 항목만 사라진다. 배포 순서 5단계에 적은 대로 그 구간에는 신호가 없다.
- Functions 배포를 시작한 시각 이후의 `final_pass_family_present` 로그(DB 이름만 담는다)와 그 `familyId`를 담은 `deleted_user_dangling_family` 로그.

**선택: 기준선 점검.** 배포 일정과 상관없이 지금 2단계의 점검을 한 번 실행해 결과를 적어 둘 수 있다. 읽기 전용이다. 배포 전부터 있던 항목을 미리 알면 배포 뒤 점검에서 새로 생긴 항목과 구분할 수 있다. 예를 들어 Family의 uid 배열에 없어 매일 퍼지가 링크를 지우지 않은 사용자는 배포와 상관없이 `danglingUserLinks`에 나온다. 기준선에 있던 항목도 배포 때는 위와 같이 소유자가 정한다.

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
