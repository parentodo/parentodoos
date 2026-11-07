# Parentodo Docs

프로젝트 지식 베이스. 공식 문서 언어는 한국어다.

## 진입점

- 먼저 `INDEX.md`에서 작업 유형에 맞는 카테고리를 찾고, 필요한 문서를 `[[wikilink]]`로 따라간다.
- 현재 정책 문서는 `policies/`에, 구현 계획은 `plans/`에 주제별로 보관한다.
- 아키텍처/도메인 심층 문서는 `architecture/`와 `policies/domain/`의 현재 문서가 기준이다.
- `archive/`는 역사 기록이며 현재 동작 계약으로 사용하지 않는다.
- `sessions/`는 작업 로그다. 정책 출처로 삼기 전에 상위 문서와 현재 코드로 재확인한다.
- 검증 스크립트 호환 때문에 루트에 남은 `data-model-decisions.md`와 `data-model-implementation-gap-report.md`는 호환용 역사 기록이다. 현재 기준은 `policies/`와 코드·테스트다.

## 문서 규칙

- 도메인 용어는 루트 규칙을 따른다: `Guide`, `Todo`, `Member`.
- 도메인 맥락에서 `template`, `todoSet`, `set`, `assignee`를 새로 쓰지 않는다.
- 코드가 이미 구현한 사실과 문서가 충돌하면 코드를 확인한 뒤 문서를 갱신한다.
- 연구/전략 문서는 날짜와 전제 조건을 남긴다. 앱 동작 계약처럼 단정하지 않는다.

## 데이터 모델 문서

- 데이터 모델 변경은 `policies/domain/`의 현재 계약과 코드·Rules·Seed를 함께 확인한다. 루트 `data-model-decisions.md`는 원본 결정 로그이며, `archive/data-model/`은 역사 참고용이다.
- Firestore 필드명은 코드/Rules/Seed와 맞춰 쓴다. 문서에서만 새 필드명을 만들지 않는다.
- 정책 검증 문서의 갭/시나리오는 구현 상태가 바뀔 수 있으므로 현재 테스트와 함께 확인한다.

## 이미지와 Figma

- `app-screenshots/`는 실제 앱 캡처, `figma-screenshot/`는 디자인 기준 캡처다. 서로 섞어 근거로 쓰지 않는다.
- Figma 데이터가 필요하면 URL 스크래핑 대신 설정된 토큰으로 Figma REST API를 사용한다.

## 검증

- 문서만 바꾸면 링크/파일명과 관련 코드 경로를 확인한다.
- 코드 동작을 설명하는 문서를 바꿨다면 관련 테스트나 소스 위치를 최종 보고에 함께 적는다.

## Deep Dives

프로젝트 지식 베이스: [[INDEX]]

**탐색 규칙**: 아래 작업을 시작하기 전에 INDEX.md의 해당 카테고리 섹션을 먼저 읽고, 필요한 문서를 `[[wikilink]]` 로 따라가라.

| 작업 유형 | INDEX 카테고리 |
|-----------|----------------|
| 데이터 모델·도메인 변경 | 🏠 도메인 규칙 |
| 아키텍처·코드 구조 파악 | 🏗 소프트웨어 아키텍처 |
| 빌드·배포·CI | 🚀 인프라·배포 |
| Firebase·Firestore 작업 | 🔥 Firebase·Firestore |
| 빌드 오류·이상 동작 디버깅 | ⚠️ 함정·디버깅 |
