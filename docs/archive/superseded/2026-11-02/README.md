# 2026-11-02 코드 대조로 대체된 문서

이 폴더는 `53bec87` 기준 코드와 실제로 충돌한 문서 24개의 수정 전 원문을 보존한다. 원본의 `docs/` 상대 경로를 그대로 사용했다. 원문은 바이트 단위로 보존하므로 별도 역사 배너를 삽입하지 않는다. 내용의 제품 의도·계획·성공 주장을 현행 구현이나 실행 결과로 사용하지 않는다.

보관 원문의 상대 링크는 파일 이동으로 원래 위치와 다르게 해석될 수 있다. 원문을 수정하지 않는 대신 [원래 경로 기준 링크 지도](link-map.md)를 제공한다. 기존에도 존재하지 않았던 대상은 지도에 따로 표시한다.

현재 문서는 기존 경로에 남겨 링크 호환을 유지했다. 2026-11-22에 그중 세 문서(`data-model-decisions.integration-test-v2.md`, Round 5 문서 두 개)는 `docs/archive/superseded/2026-11-22/`로 옮겼다. 이 폴더의 원문에서 그 세 문서로 가는 링크는 [링크 지도](link-map.md)가 보관본으로 안내한다. 현재 문서의 날짜와 소스 근거, 확인 범위를 함께 읽는다. 코드 결함을 원하는 제품 정책으로 승인하지 않으며, 미구현 보장은 현재 동작과 분리한다.

## 현행 대체 문서

- [[policies/domain/fuzzy-date-algorithm]]은 기간 표현과 날짜 계산을 설명한다.
- [[policies/domain/two-track-reminder-strategy]]는 네 브리핑 범위, 실제 노출 필터와 승격 연결 공백을 설명한다.
- [[policies/domain/firestore-data-model-contract]]는 원 설계 대신 확인한 구현 범위와 미확인 동작을 구분한다. Round 5 문서 두 개와 `data-model-decisions.integration-test-v2.md`는 2026-11-22에 보관됐다. 일정·이동 규칙은 [[policies/domain/schedule-shift-rules]]가 대체한다.
- 운영·제품·디자인·개인정보 문서는 코드에서 입증되지 않은 자동화·시간·준수 보장을 정정했다.
- 계획 문서는 일부 구현과 남은 QA를 분리했다. 모든 계획을 완료로 판정한 것은 아니다.

## 감사 범위

문서 인벤토리는 원본 Markdown 99개다. 현행 정책·아키텍처·계획을 정적으로 대조했으며 모든 주장을 실행 검증한 전수 감사가 아니다. 연구·뉴스레터·세션 기록은 현재 계약이 아니므로 코드와 다르다는 이유만으로 이동하지 않았다. 루트의 `data-model-decisions.md`와 `data-model-implementation-gap-report.md`는 기존 스크립트가 읽는 역사 호환 경로라 유지했다.

미확인 범위에는 전체 인증·초대·Rules 경로, 모든 다국어 화면, Figma 자산, 실제 백엔드 배포, 제3자의 개인정보 처리, 실제 OS 전달이 포함된다. 보안·개인정보는 수동 검토가 필요하다. 이번 문서 대조를 그 검토의 대체물로 사용하지 않는다.

정적 감사 원본과 파일별 처분은 작업 기록 `.audit/domain-audit.md`, `.audit/operations-audit.md`, `.audit/docs-inventory.tsv`에 남긴다. 테스트 실행 상태는 [[plans/testing/fuzzy-date-verification]]를 참조한다.
