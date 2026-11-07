# Parentodo Cloud Functions

Firebase Functions v2 백엔드. Node 22, CommonJS, plain JavaScript.

## 구조

- `index.js`: 배포 export와 HTTP/callable/scheduled/event handler wiring.
- `src/lifecycle.js`: 순수 정책/계획 함수. Firestore SDK를 직접 import하지 않는다.
- `src/firestore-adapter.js`: Firestore Admin SDK adapter. named database별 작업을 실행한다.
- `src/telemetry.js`: Cloud Functions에서만 활성화되는 OpenTelemetry 초기화. `K_SERVICE`가 없거나 `FUNCTIONS_EMULATOR=true`이면 아무 것도 등록하지 않는다.
- `test/lifecycle.test.js`: lifecycle 순수 함수 테스트.

## 데이터베이스

- 지원 DB는 `parentodo-dev`, `parentodo-prod` 두 개다. 새 함수도 named database를 명시한다.
- Firestore emulator는 루트 `firebase.json`의 `functions`, `firestore`, `auth` emulator 설정을 따른다.
- iOS 앱/Rules와 필드 계약을 맞춘다. 필드명 변경은 `docs/policies/domain/firestore-data-model-contract.md`, Rules, iOS 모델/Repository와 함께 확인한다.

## 구현 규칙

- `src/lifecycle.js`에는 결정론적 순수 로직을 둔다. 날짜는 인자로 주입할 수 있게 유지한다.
- Firestore write는 batch/transaction 한계를 고려한다. 대량 삭제는 chunk/partial 결과를 반환한다.
- Callable 함수는 `HttpsError`로 실패를 매핑하고, 인증 uid와 요청 user id를 분리해서 검증한다.
- `firebase-admin`은 이 패키지 안에서는 dependency지만 루트 디버깅 스크립트에는 없다는 점을 혼동하지 않는다.

## 명령

```bash
cd functions
npm run lint
npm test
```

배포 전에는 루트 Firebase project 선택을 확인하고 named database 영향을 점검한다.
