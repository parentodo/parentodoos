> **문서 분류: 구현 계획**
> **상태**: 미구현 이슈 — 현재 범위에서 제외
> 구현 전 제품 결정과 데이터 보호 검토가 필요하다.

# Issue: Family/Todo Export 기능

## 배경

가족 삭제 또는 계정 삭제 전 사용자가 데이터를 내보낼 수 있어야 한다. 이번 데이터 모델 리팩토링에서는 Export를 구현하지 않고 이슈로 분리한다.

## 범위

- 가족 삭제 pending 진입 전 Export 안내/프롬프트.
- JSON export 최소 스키마: family, members, guideSubscriptions, todos, activities.
- PDF export 여부 결정.
- 개인정보/아동 데이터 보관 기간과 삭제 후 접근 정책 검토.

## Acceptance Criteria

- 사용자가 삭제 전 export 가능 여부를 명확히 이해한다.
- Export에는 Activity snapshot이 포함되어 참조 문서가 삭제되어도 이력을 읽을 수 있다.
- 파일 형식과 보관 위치가 privacy review를 통과한다.
- 구현 전 한국어/영어 UI 문구가 확정된다.
