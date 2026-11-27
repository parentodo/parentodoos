# Build Traps Reminder

빌드/설치 실패 시 코드 추적 전에 이 항목들을 먼저 확인한다.

## DerivedData

- `find | head -1`은 stale 폴더를 선택할 수 있음 → `ls -td | head -1` 사용
- Worktree 빌드 시 `-derivedDataPath /Volumes/Build/DerivedData/wt-<name>` (Build 볼륨이 없으면 `/tmp/wt-<name>`)으로 격리 필수
- DerivedData 5G 초과 시 `./scripts/build/clean-derived-data.sh --force`

## Firebase

- Worktree 빌드는 xcodegen 전에 `Parentodo/Resources/GoogleService-Info.plist`(git 제외)가 있어야 한다. 같은 체크아웃의 추적 파일 `GoogleService-Info-dev.plist`에서 복사하며, `scripts/build/local-build.sh`는 이 복사를 스스로 한다
- `firestore:rules`는 default DB만 배포 → `firestore:<databaseId>` 사용
- Firebase CLI `activeProjects` 캐시가 잘못된 프로젝트로 배포할 수 있음 → `firebase use` 확인
- struct 프로퍼티 기본값에서 Firebase 객체 생성 금지 (init()보다 먼저 실행됨)

## 테스트

- 에뮬레이터 없이 테스트 실행 금지 (integration test 에뮬레이터 필수)
- `-parallel-testing-enabled NO` 제거 금지 (integration pass 데드락)
- 테스트 연결 실패 (`error -1004`) → 에뮬레이터가 안 도는 것, 코드 문제 아님

## 디버깅 순서

1. `docs/policies/operations/known-traps.md` 확인
2. 스크립트 경로/DerivedData 상태 확인
3. 그 다음 코드 레벨 디버깅

## Related
- [[policies/operations/known-traps]]
- [[policies/operations/ios-distribution-pipeline]]
