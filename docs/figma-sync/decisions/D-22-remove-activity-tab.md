## D-22 Activity 탭과 activity 데이터 제거

- 대상: 하단 탭 바의 Activity 탭, `family/{familyId}/activities/{activityId}` 컬렉션, 그 컬렉션을 쓰던 Cloud Functions 경로.
- 모호한 점: Figma 계획은 커스텀 4탭(Home, Guides, Status, Settings)이고 `docs/figma-sync/README.md` 도 그렇게 적고 있다. 그런데 구현은 5탭이었고, activity 문서는 피드 데이터이면서 동시에 변경 요청의 멱등 영수증 역할도 겸했다.
- 결정: Activity 탭을 제거하고 그 데이터도 함께 제거한다. 제품 오너가 화면과 데이터를 같이 지우라고 결정했다. 서버·Rules·문서는 이 결정을 따르고, 앱 화면은 iOS 레인이 처리한다.
- 근거: 디자인 원본에 없는 화면이다. 피드가 사라지면 activity 문서를 읽는 곳이 없고, 쓰기만 남기면 저장 비용과 개인정보 표면만 커진다.
- 영향:
  - `functions/src` 의 activity writer 9곳(status, archive, restore, hard delete 참조 정리, guide 구독 해지, 커스텀 Todo, chain shift, anchor 재계산 요약, guide upgrade finalize, member cascade)을 제거했다.
  - `parentodo-ios/firestore.rules` 의 `match /activities/{activityId}` 와 구독 생성 시 activity 존재 조건을 제거했다. `firestore.indexes.json` 에는 activity 색인이 없어 색인 변경은 없다.
  - 기존 문서는 `scripts/delete-activity-collection.js` 로 지운다. 기본값은 삭제 없이 family별 개수만 세는 dry-run 이고 `--apply` 를 줘야 실제로 지운다.
  - 대가: activity 문서가 재시도 영수증을 겸했으므로 같은 변경 요청을 다시 보내면 이전 응답 replay 대신 `stale_updated_at` (`failed-precondition`) 으로 거부된다. 서버는 이 오류를 클라이언트의 terminal `stale` 분류로 넘기고, durable `operations/{operationId}` 등록 검증은 그대로 둔다.
  - 문서: `docs/policies/domain/firestore-data-model-contract.md` 와 탭을 5개로 적던 화면 문서를 4탭 기준으로 고쳤다.
- v1 보류 (2026-12-03): v1 Figma는 기본 모드 화면만 다룬다. 이 결정은 삭제하지 않고, Guide 화면을 재부착할 때 Activity 노출 여부도 함께 다시 연다.
