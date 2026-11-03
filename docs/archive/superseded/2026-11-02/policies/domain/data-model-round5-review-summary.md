# 데이터 모델 Round 5 리뷰 요약

> 작성일: 2026-07-18
> 대상: [[data-model-decisions]] Round 5 개정 (커밋 `55953b2`)
> 용도: 팀 공유용 요약. 상세 근거·Acceptance·기각 논거는 본문 각 절과 Appendix A.12~A.14 참조

## TL;DR

1. **min-interval hard block 제거** → read-time 파생 배지 (3-state)로 전환
2. **`Todo.occurred_on` 신설** — 실제 수행일 기록 전용 필드
3. **`source_guide_id` + `source_guide_item_id` join key**를 canonical 문서로 승격 (구현은 이미 강제 중)

---

## 1. Min-interval 검증 모델 전환 (§2.3)

| | Round 4까지 | Round 5 |
|---|---|---|
| 위반 시 | write 거부 (hard block) | 저장 허용 + 파생 배지 |
| 검증 시점 | write-time 트리거 (편집된 Todo 본인만) | read-time 파생 술어 (인접 Rule Todo pair 기반) |
| 기준값 | `window` | `effective_date(t) = t.occurred_on ?? t.window_start` |
| 결과 | 통과 / 차단 | `satisfied` / `violated` / `unknown` |
| predecessor 부재 | 자동 통과 | `unknown` (배지 표시 — 온보딩 유도 훅) |
| 판정 결과 저장 | — | **Firestore 저장 금지** (항상 read-time 재계산) |

**핵심 근거**: §2.4가 LWW + 오프라인을 채택한 이상, write-time 게이트는 "두 부모가 각자 오프라인에서 각자 유효한 편집 → 병합 결과가 위반"인 경로를 원리적으로 막지 못한다. 게이트가 실제로 막는 유일한 대상은 의사 판단(catch-up 접종)을 정직하게 기록하려는 부모였다 — 부정확한 기록(날짜 방치 + 완료 탭)은 통과하고 정확한 기록(실제 날짜로 이동)은 차단되는 역전. 종전 hard block 결정과 기각 논거는 Appendix A.12에 보존.

확인 dialog·날짜 피커 최소 날짜 제안 등 affordance는 §4.1 UI 트랙 소관 (안내이지 차단 아님).

## 2. `occurred_on` — 실제 수행일 기록 (§2.3)

- `"YYYY-MM-DD"` civil date. `completed_at`(완료 버튼을 누른 **시각**)과 구분되는 **실제 접종/수행일**.
- **기록 전용 invariant**: baseline `resolve(anchor, rule)`에 절대 입력되지 않는다. 기록 행위가 스케줄을 움직이면 안 됨 (Appendix A.5 chain 의존성 기각과 정합).
- done → pending revert 시 `completed_*`와 함께 nil로 클리어.
- 미도입 시 실제 수행일은 어떤 필드에서도 복원 불가(완료 탭 시각만 남음) — 출시 전인 지금 도입해야 마이그레이션 비용 0.

## 3. Guide rule join key 승격 (§2.6)

- Rules·Cloud Functions가 **이미 강제 중**인 스키마를 canonical 문서로 승격: `source_guide_id`(= `guide_id` 강제) + `source_guide_item_id`(번들 규칙 항목의 불변 id) + deterministic Todo ID `${subscription_id}__${source_guide_item_id}`.
- 종전 문서는 publication array index 기반 매칭으로 서술 — v2가 규칙을 중간 삽입하면 index 밀림으로 기존 Todo의 `schedule_rule`이 엉뚱한 규칙으로 덮이는 경로가 문서상 열려 있었다 (구현은 이미 join key 기반이라 안전).
- 레거시 단일 필드 `guide_item_id`는 복원하지 않음 (Rules denylist 유지).

## 그 외 반영 (요지)

- **이름 스냅샷** — Activity/TodoSnapshot에 `actor_name` 등 추가. Member hard delete 후 "알 수 없음님이 완료" 방지 (§2.7-bis)
- **anchor 재계산 가시화** — 재계산 영향 Todo를 Rescheduling 패널로 라우팅 (§2.2)
- **calendar 지명 규칙** — `calendar(t) = t.schedule_rule?.calendar ?? .gregorian`. "항상 `.gregorian`" 고정 폐기 (음력 rule과 충돌, Appendix A.14)
- **`resolveWindow` total function** — baseline nil 시 캐시(`window_start`/`end`) 폴백, 크래시 경로 제거 (§2.1)
- **패턴 ③(withChain) 본인 intent 확정**, **`(sort_order, todo_id)` 복합 정렬**(파생 판정 tie 제거), **previous 후보에서 `.skipped`/`.archived` 제외**
- §5 스냅샷의 미폐쇄 코드펜스 수정 (기존 렌더링 버그)

## 구현 반영 상태 (2026-08-06 Round 5 통합)

위 결정의 코드 후속 작업은 2026-08-06 Round 5 통합 커밋에서 반영됐다.

1. `[x]` `ScheduleIntervalValidator`의 write 차단 경로 제거 — 타입은 호환용 오류 모양을 유지하고, 실제 판정은 `IntervalStatus`/`ScheduleIntervalEvaluator`의 read-time 파생으로 수행한다.
2. `[x]` `commitChainShift`에서 `min_interval` 사유 거부 제거 — `stale_updated_at` 동시성 precondition과 strict payload 검증은 유지한다.
3. `[x]` `occurred_on` 추가 — Swift Todo/스냅샷 매핑, Rules의 civil-date 형식 검증, Cloud Function 상태 전환, 완료 날짜 입력 UI에 반영했다.
4. `[x]` read-time 배지 파생 구현 — 동일 구독의 Rule Todo pair를 기준으로 `satisfied`/`violated`/`unknown`을 계산하고 Firestore에는 저장하지 않는다.

## 리뷰 방법 (참고)

- 독립 비평 에이전트 3개(도메인/타입 정합성 · 실패 모드/동시성 · 제품/안전)가 4라운드 상호 반박을 거쳐 21개 항목 합의.
- 이후 최신 문서(3706줄)·`firestore.rules`·Cloud Functions 코드와 대조 재검증: **18건 반영**, 3건(`.pinned` 직렬화, 와이어 포맷, chain 판정축)은 Round 2~4에서 기해결로 제외.

## 참조

- [[data-model-decisions]] — §2.3 "Min-interval 검증 모델 (Round 5)", §2.6 "Guide rule join key", Appendix A.12~A.14
- [[policies/domain/data-model-round5-user-scenarios]] — 사용자 시나리오 가이드 (변경별 Before/After)
- [[policies/domain/firestore-data-model-contract]] — Rules 계약 및 Round 5 서버 경계
