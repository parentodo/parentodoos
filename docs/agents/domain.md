# Domain Docs

엔지니어링 스킬이 코드베이스를 탐색할 때 이 레포의 도메인 문서를 어떻게 읽는지 정한다. 레이아웃은 **single-context**다.

## 탐색 전에 읽을 것

- **`GLOSSARY.md`** (레포 루트). 아직 없다. 없는 동안에는 루트 `AGENTS.md`의 **Ubiquitous Language** 표가 용어집이다(`Guide`, `Todo`, `Member`).
- **`docs/adr/`**: 작업할 영역에 닿는 ADR을 읽는다. 아직 없다.
- `docs/adr/`가 생기기 전의 기존 결정 문서:
  - `docs/policies/domain/`: 현재 데이터 모델·도메인 계약
  - `docs/policies/localization/i18n-implementation-adr.md`
  - `docs/figma-sync/decisions/`, `docs/figma-sync/design-decisions.md`
  - `docs/data-model-decisions.md`: 원본 결정 로그(역사 기록). 현재 기준은 `docs/policies/`와 코드·테스트다.

이 파일들이 없으면 **조용히 넘어간다**. 없다고 지적하지 말고 미리 만들자고 제안하지 않는다. `/domain-modeling` 스킬(`/grill-with-docs`, `/improve-codebase-architecture`에서 호출)이 용어나 결정이 실제로 정해질 때 만든다.

## 파일 구조

```
/
├── AGENTS.md          ← GLOSSARY.md가 생기기 전까지 Ubiquitous Language 표가 용어집
├── GLOSSARY.md
└── docs/adr/
    ├── 0001-<decision>.md
    └── 0002-<decision>.md
```

## 용어집 어휘를 쓴다

출력에서 도메인 개념을 부를 때(이슈 제목, 리팩터 제안, 가설, 테스트 이름) 용어집 정의를 그대로 쓴다. 용어집이 피하는 동의어로 바꾸지 않는다. 특히 금지 용어 `template`, `todoSet`, `set`, `assignee`는 도메인 맥락의 이슈·제안에서도 쓰지 않는다.

필요한 개념이 용어집에 없으면 신호다. 프로젝트가 쓰지 않는 말을 만들고 있거나(다시 생각한다) 실제 공백이 있다(`/domain-modeling`용으로 기록한다).

## ADR 충돌은 드러낸다

출력이 기존 ADR이나 결정 문서와 모순되면 조용히 덮어쓰지 말고 명시한다:

> _ADR-0007(…)과 모순되지만, …이므로 다시 열어볼 가치가 있다_
