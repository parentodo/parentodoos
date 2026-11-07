# Firebase & 에뮬레이터 테스트 주의사항

에뮬레이터 실행/로그인 방법은 [[policies/operations/firebase-emulator]] 참조.
이 문서는 **테스트 작성/실행 시 주의사항**이다.

## 테스트 작성 함정

- 테스트에서 Firestore 싱글턴 설정을 사용할 것
- 기존 데이터 구조를 파악하지 않고 `setData(merge:true)` 사용 금지
- 통합 테스트는 `clearFirestore` 대신 테스트별 고유 데이터를 사용할 것
- 통합 테스트 + 유닛 테스트 동시 실행 시 MainActor/Firebase 데드락 주의

## 테스트 실행 규칙

- **에뮬레이터 없이 테스트를 돌리지 않는다.** Integration 테스트가 에뮬레이터에 의존하며, 에뮬레이터 없이 실행하면 연결 실패로 오류가 발생한다.
- `./scripts/local-build.sh`는 에뮬레이터를 자동으로 시작/종료하므로, **테스트는 반드시 `local-build.sh`를 통해 실행한다.**
- `xcodebuild test`를 직접 실행해야 할 경우, 먼저 `firebase emulators:start --only auth,firestore --project parentodo-4e4c6`로 에뮬레이터를 시작할 것.
- 에뮬레이터 연결 실패 (`error code: -1004`, `127.0.0.1:8080`) → "에뮬레이터가 안 돌아가는 것"이지 코드 문제가 아님. **이 오류를 무시하고 넘어가지 않는다.**
