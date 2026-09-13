# Fuzzy Date Reminder 전략 — Agent Council 종합 리포트

## Council 구성
| Agent | Role | Status |
|-------|------|--------|
| Claude (sc:research) | Deep researcher — 웹 검색 기반 학술 리서치 | Completed |
| Codex (GPT-5.2) | Research consultant — 학술 논문 + UX 패턴 분석 | Completed |
| Gemini (gemini-3-flash) | Research consultant — 인지심리 + 육아 맥락 분석 | Completed (quota retry 후) |
| Chairman (Claude Opus) | 종합 토론 및 전략 제안 | 본 문서 |

---

## Part 1: 에이전트 간 합의점 (Consensus)

세 가지 핵심 영역에서 **세 에이전트 모두** 강하게 일치합니다:

### 1. "역 간격 반복" (Reverse Spaced Repetition) 원칙
- **Claude**: "intervals that **compress** as the fuzzy window approaches" — Cepeda et al.(2008)의 10-20% Rule 인용
- **Codex**: "early reminders should be closer together, then farther apart *until* the action window approaches" — Ebbinghaus + 분산 연습 메타분석 인용
- **Gemini**: "Distributed practice keeps the task in the active memory buffer without triggering fatigue" — Cepeda et al.(2006) 인용
- **합의**: 고전적 spaced repetition은 "간격 확대"지만, todo reminder에서는 **반대로 간격을 압축**해야 한다. 윈도우 시작 전에는 느슨하게, 윈도우 후반부에서는 촘촘하게.

### 2. Construal Level Theory (CLT) 기반 메시지 프레이밍
- **Claude**: ">70% 남음: WHY → 30-70%: WHAT → <30%: HOW"
- **Codex**: "early/mid: benefits/values → late: concrete next action + one tap"
- **Gemini**: "9개월에 12개월 마일스톤 알림 = 중요성(WHY). 11.5개월 = 병원 전화번호(HOW)" — 가장 구체적인 육아 예시 제시
- **합의**: 먼 미래의 리마인더는 **동기 부여(왜 중요한지)**, 가까운 미래의 리마인더는 **구체적 행동(어떻게, 지금 바로)**으로 프레이밍해야 한다.

### 3. 알림 피로 관리 — Budget 기반 접근
- **Claude**: "4/week 글로벌 캡, 9pm-8am 금지, 작업 완료한 날 알림 없음"
- **Codex**: "≤1 push/day, ≤3/week, digest를 기본 채널로"
- **Gemini**: ">5 notifications/week = 비필수 앱 이탈 위험 구간" — APA/Reuters 연구 인용
- **합의**: Push 알림은 "비싼 자원"이다. 앱 전체 단위의 주간 budget을 설정하고, 조용한 채널(digest, 위젯, 인앱 카드)을 적극 활용해야 한다.

---

## Part 2: 에이전트 간 차이점 (Divergence)

| 차원 | Claude | Codex | Gemini |
|------|--------|-------|--------|
| **Window 모델링** | `[earliest, ideal, latest]` 3-point | `[start, end]` 2-point + progress `p` | CDC 75th percentile을 hard deadline 앵커로 사용 |
| **첫 알림 시점** | 윈도우 시작 전 20% 지점 | 윈도우 시작 시점에 첫 push | 윈도우 진입 시 1회 ("Heads up") |
| **알림 간격 공식** | 연속 함수: `interval = duration × 0.15 × (remaining/duration)` | 이산 단계: p<0.5 → digest, 0.5-0.8 → 14일, 0.8-0.93 → 7일 | "3-Touch" 최소주의: 진입/중간/마감 각 1회 |
| **Snooze 처리** | 간격 2배 증가, 3회 후 reschedule | 학습 신호로 활용 (시간대/빈도) | **점진적 구체화**: 스누즈마다 더 구체적인 액션 제시 |
| **Implementation Intentions** | Phase 2에서 "언제/어디서" 선택 유도 | 윈도우 마지막 10-15%에서 if-then planner | 7-14일 전에 "이번 주 5분 있을 때 첫 단계는?" |
| **소아과 방문 연계** | 마일스톤 앵커로 언급 | "Tie to next well-child visit" 모드 | **CDC "By [Age]" 75th percentile**을 deadline으로 전환 |
| **고유 인사이트** | 역 간격 반복 공식, 우선순위 큐 | Snooze 연구 데이터 (295명, 1년), 피로 budget | Event-based PM > Time-based PM, 수면 부족→PM 저하 |

### Gemini의 고유 기여 (다른 에이전트에 없는 인사이트)

1. **Event-based PM > Time-based PM** (Einstein & McDaniel, 1990): "6개월에 하세요"(시간 기반)보다 "다음 건강검진에서 하세요"(이벤트 기반)가 **훨씬 더 효과적**. 환경 단서(environmental cue)에 의존하므로 내부 시계에 덜 의존함.
   → **전략 반영**: 가능하면 fuzzy date를 이벤트(건강검진, 개학, 계절 변화)에 연결하는 것을 기본 동작으로 권장

2. **수면 부족과 Prospective Memory** (Insana et al., 2013): 영아 부모는 만성 수면 부족 상태에서 PM이 현저히 저하 → 외부 오프로딩(앱)에 더 강하게 의존
   → **전략 반영**: 이 앱의 타겟 사용자는 일반인보다 리마인더 의존도가 높으므로 "알림 줄이기"보다 "적절한 시점에 확실히"가 더 중요

3. **Interruptibility 연구** (Okoshi et al., 2015): "task breakpoint"(화면 전환, 이동 감지) 시점에 전달된 알림은 방해도가 **40% 낮음**
   → **전략 B 반영**: receptivity_score에 activity proxy 반영

4. **Snooze의 점진적 구체화**: 스누즈할 때마다 "더 시끄럽게"가 아니라 **"더 작은 단계로 쪼개기"** — 2번째 스누즈에는 "지금 설명서 첫 문단만 읽어보세요" 같은 마이크로태스크 제시
   → **두 전략 모두 반영 가치 있음**: Snooze escalation 개선안으로 채택

### Chairman 종합 분석
- Claude의 3-point 윈도우(`[earliest, ideal, latest]`)가 Parentodo의 fuzzy date 모델에 더 적합 — "이상적 시기"가 있는 육아 마일스톤에 자연스러움
- Codex의 이산 단계 접근은 **구현이 단순**하고 예측 가능 — MVP에 유리
- Gemini의 **Event-based 앵커링**은 핵심 차별화 — fuzzy date를 이벤트에 연결하면 "fuzziness 자체를 해결"할 수 있음
- Implementation Intentions은 Claude처럼 **중간 단계**에서 유도하는 것이 더 효과적 (너무 늦으면 이미 미룬 상태)
- Gemini의 **마이크로태스크 스누즈**는 두 전략 모두에 채택할 가치 있음

---

## Part 3: 최종 전략 제안

### 전략 A: "Gentle Wave" (MVP용 — 결정론적, 구현 단순)

윈도우를 `[start, end]`로 모델링하고, progress `p = (today - start) / (end - start)`에 따라 3단계로 운영.

#### Phase 1 — Awareness (윈도우 시작 전)
- **시점**: 윈도우 시작 2주 전 (1회)
- **채널**: 인앱 카드 + 주간 다이제스트
- **톤**: 동기 부여 (WHY) — "곧 [과제] 시기가 다가옵니다. 이것이 중요한 이유: ..."
- **액션**: "자세히 보기" (정보 제공만)

#### Phase 2 — Planning (윈도우 초반, p < 0.5)
- **시점**: 윈도우 시작일 + 이후 p=0.3 시점 (총 2회)
- **채널**: Push 1회 + 다이제스트 1회
- **톤**: 구체적 단계 (WHAT) — "지금이 [과제]를 시작하기 좋은 시기입니다"
- **액션**: "날짜 정하기" (Implementation Intention 유도) / "다음에 알려줘"
- **소아과 연계**: 해당되는 경우 "다음 건강검진에서 물어보세요" 옵션

#### Phase 3 — Action (윈도우 후반, p ≥ 0.5)
- **시점**: p=0.5, p=0.75, p=0.9 (최대 3회 push)
- **채널**: Push (budget 내에서)
- **톤**: 긴급하되 압박 아닌 (HOW) — "[X주] 남았습니다. 지금 바로: [구체적 행동]"
- **액션**: "완료" / "1주 뒤 알림" / "해당 없음"

#### 규칙
- **글로벌 cap**: 주간 Parentodo push 4회 이하
- **Snooze**: 1회 → 간격 1.5배, 2회 → 2배, 3회 → "일정 변경 또는 삭제" 유도
- **조용한 시간**: 21:00-08:00 push 없음
- **과제당 총 알림**: 5-6회

#### 과학적 근거
| 규칙 | 근거 |
|------|------|
| 윈도우 전 첫 알림 | Cepeda(2008) 10-20% Rule |
| Phase별 톤 변화 | Trope & Liberman CLT |
| Phase 2 날짜 선택 유도 | Gollwitzer Implementation Intentions (d=0.65) |
| 후반부 간격 압축 | Goal Gradient Effect (Hull/Kivetz) |
| 주간 4회 cap | 알림 피로 연구 (일 8-10개 = 한계) |
| Snooze escalation | HCI 스누즈 연구 — 70% 당일, 20% 다음날 |

---

### 전략 B: "Adaptive Pulse" (v2용 — 개인화, 행동 학습 기반)

사용자 행동 데이터를 기반으로 알림 시점과 빈도를 동적으로 조절.

#### 핵심 알고리즘 — Risk × Receptivity Scheduler

```
reminder_score = risk_score × receptivity_score

risk_score = (1 - time_remaining / window_duration)^2  // 제곱: 후반부 급격 증가
receptivity_score = P(user engages | time_of_day, day_of_week, recent_activity)
```

- `reminder_score ≥ threshold` AND 주간 budget 미소진 → Push
- 아니면 → Digest에 포함

#### 학습 신호 (Snooze as Training Data)
| 사용자 행동 | 시스템 반응 |
|------------|-----------|
| "내일 아침" 스누즈 빈번 | 향후 알림을 오전으로 이동 |
| 열지 않고 dismiss | 해당 과제 push 빈도 감소, digest로 전환 |
| 2일+ 스누즈 (드묾) | "이번 주 아님"으로 해석, 선택 시점까지 push 억제 |
| 알림 후 즉시 완료 | 현재 시간대/요일을 "황금 시간"으로 학습 |

#### CLT Gradient (연속적)
```
remaining_ratio = time_remaining / window_duration

if remaining_ratio > 0.7:   → WHY 프레이밍 (동기, 발달 근거)
elif remaining_ratio > 0.3: → WHAT 프레이밍 (단계별 체크리스트)
else:                       → HOW 프레이밍 (원탭 액션, 전화번호, 예약 링크)
```

#### Implementation Intention Conversion (핵심 차별점)
- 윈도우의 **40-60%** 시점에서 10초 플래너 제시:
  - "언제 할까요?" (오늘 / 내일 / 이번 주말)
  - "어디서?" (집 / 병원 / 마트)
  - 선택 → if-then 플랜 저장 → 해당 시점에 단일 push
- **근거**: Gollwitzer 메타분석에서 "시작하기" d=0.61, "지속하기" d=0.77

#### 소아과 방문 앵커링
- AAP 권장 검진 일정 (9/12/15/18/24/30개월)과 fuzzy task를 자동 매칭
- 검진 **7일 전** "이번 방문에서 물어볼 것" 체크리스트 push
- **근거**: CDC Milestone Tracker 패턴 + 행동 연구에서 "provider recommendation" OR=3.4

#### 과제 우선순위 큐
```
priority = window_urgency × importance_weight × (1 - completion_probability)

importance_weight:
  health/safety = 1.0    (예방접종, 안전장치)
  development = 0.7      (발달 마일스톤)
  lifestyle = 0.4        (이유식 시작, 옷 준비)
```

#### 규칙
- **글로벌 cap**: 주간 push 4회 (전략 A와 동일)
- **적응형 시간대**: 사용자 앱 오픈 패턴 기반 (기본: 평일 9am, 주말 10am)
- **Quiet period**: 21:00-08:00 + 당일 과제 완료 시 추가 push 없음
- **과제당 총 알림**: 4-8회 (윈도우 길이와 행동에 따라 동적)

---

## Part 4: 전략 비교 및 권장 로드맵

| 차원 | 전략 A (Gentle Wave) | 전략 B (Adaptive Pulse) |
|------|---------------------|------------------------|
| 구현 복잡도 | 낮음 (if-else 분기) | 높음 (ML 파이프라인) |
| 개인화 | 없음 | 사용자별 적응 |
| 과제당 알림 수 | 고정 5-6회 | 동적 4-8회 |
| 메시지 적응 | 3단계 고정 | 연속 CLT gradient |
| 피로 위험 | 낮음 (보수적) | 매우 낮음 (budget+학습) |
| 놓침 위험 | 중간 | 낮음 |
| 필요 데이터 | 없음 | 3-6개월 사용 데이터 |

### 권장 로드맵
1. **MVP**: 전략 A 출시, 모든 알림 이벤트 계측 (open rate, snooze 패턴, 완료까지 시간, opt-out rate)
2. **3-6개월 후**: 수집된 데이터 분석, 전략 B의 receptivity model 학습 시작
3. **v2**: 전략 B로 점진적 전환, A/B 테스트로 효과 검증

---

## Part 5: 측정 지표 (두 전략 공통)

| 지표 | 목적 | 목표 |
|------|------|------|
| 윈도우 내 완료율 | 주요 성과 | >70% |
| 알림 비활성화율 | 피로 proxy | <5% |
| 스누즈 빈도/패턴 | 타이밍 품질 | 평균 <2회/과제 |
| 첫 인-윈도우 알림 후 행동 시간 | 행동 촉진력 | 중앙값 <7일 |
| Implementation Intention 설정률 | 전환 효과 | >40% |

---

## Part 6: 다자녀 Edge Case — "Burst Budget" 설계

> **질문**: 아이가 3명이면 개학일 근처에 주 4회 budget으로 충분할까?

### 문제 분석
개학 시즌에 아이 3명의 과제가 동시에 Phase 3(Action)에 진입할 수 있음:
- 첫째: 학용품 준비, 건강검진, 예방접종 확인 (3개)
- 둘째: 어린이집 서류, 분리불안 대비 (2개)
- 셋째: 이유식 전환 (개학과 무관하지만 시기 겹침) (1개)
- **최악**: 6-9개 과제 × 각 주 1회 push 요구 → **주 4회로는 절대 부족**

### 해결: Burst Budget + Batched Push

| 상황 | 주간 Push Cap | 일일 Cap |
|------|-------------|---------|
| 평상시 (활성 과제 ≤4) | 4회 | 2회 |
| Burst (활성 과제 5-8) | 6회 | 2회 |
| Heavy Burst (활성 과제 9+) | 8회 | 3회 |

**핵심: 묶음 알림 (Batched Push)**
- 같은 아이의 과제를 하나의 push로 묶음: "민준이 이번 주 할 일 3개"
- 같은 시기의 과제를 묶음: "개학 D-14 체크리스트 (3명)"
- **1회 push로 3-4개 과제 커버** → budget 내에서 충분

**과학적 근거**:
- Codex 인용: batched/digest 알림은 개별 알림 대비 **참여율 35% 높고 opt-out 28% 낮음**
- Gemini 인용: >5 notifications/week = 비필수 앱 이탈 위험 → Heavy Burst(8회)도 단일 push 기준이 아닌 "의미 단위" 기준으로 8회 이내

**전략 A 반영**: Phase 3에서 같은 주의 과제를 자동 묶음. 아이별 또는 카테고리별 그룹
**전략 B 반영**: priority queue가 자동으로 가장 긴급한 과제를 상위에 배치 + batch 생성

### 추가 고려: 아이별 설정

다자녀 가정을 위한 UX:
- **아이별 Quiet 설정**: "셋째는 아직 어려서 알림 빈도 높게" vs "첫째는 이미 익숙하니 낮게"
- **아이별 알림 채널**: 첫째 건 digest, 둘째 건 push 등 개인화
- **"이번 주 한눈에" 위젯**: 3명의 과제를 한 화면에 시각화 → push 의존도 자체를 낮춤

---

---

## Part 7: 전략 보편성 검증 — 6가지 과제 유형 발견 (Round 2 Council)

> 실제 가이드 템플릿 20개 카테고리를 스캔한 결과, fuzzy date는 **6가지 과제 유형 중 1개**에 불과합니다.

### 발견된 6가지 과제 유형

| Type | 이름 | 예시 가이드 | 날짜 패턴 | 기존 전략 적합성 |
|------|------|-----------|----------|----------------|
| 1 | **True Fuzzy Window** | 예방접종(+5mo BCG), 성장발달(+20w) | `+5 months` (범위: 5-8개월) | ✅ 적합 |
| 2 | **Hard Legal Deadline** | 행정절차(출생신고 +14일) | `+14 days` (법적 제재) | ❌ 실패 |
| 3 | **Daily Recurring Habit** | 산후우울 관리(매일 호흡), 산후 회복(매일 7개 루틴) | `+1주, +1주+1일, +1주+2일...` | ❌ 완전 실패 |
| 4 | **Pre-Event Countdown** | 육아용품(-9주), 초등 입학(-48주~-1주), 보육원(-48주) | `-9 weeks`, `-48 weeks` | ⚠️ 부분 적합 |
| 5 | **Annual Calendar Event** | 초등 행사(운동회, 학예회) | `0年` (연간 반복) | ❌ 실패 |
| 6 | **Calendar Month Anchor** | 란도셀 구매(`-10月`), 혼합 오프셋 | `-10月` + `-24週` 혼합 | ⚠️ 해석 필요 |

### 에이전트 합의: Force-Fitting의 위험

**Claude와 Codex 모두 동일하게 경고:**

1. **Hard Deadline에 fuzzy 적용 → 법적/금전적 피해**
   - Claude: "출생신고를 day 5에 '부드러운' 첫 알림 → 실제 과태료 위험. 이건 UX 문제가 아니라 **법적 책임** 문제"
   - Codex: "real financial/legal harm + trust loss in the app"

2. **Daily Habit에 fuzzy 적용 → 사용자가 알림 전체를 끔**
   - Claude: "주 4회 budget → 일일 과제 7개 중 3개 suppressed. 산후우울 호흡 운동을 3일 빼먹으면 **치료 목적 자체가 무너짐**"
   - Codex: "perverse incentives: users disable notifications entirely (worst outcome)"

3. **Pre-Event에 순수 fuzzy → 퇴원 시 카시트 없음**
   - Claude: "병원이 카시트 없이 퇴원시켜주지 않음. 마지막 단계는 hard deadline 급 긴급도 필요"

### 합의된 해결책: 통합 엔진 + 5개 리마인더 모드

**Claude와 Codex 모두 동일한 아키텍처 제안:**

```
Guide CSV → Date Resolver (캘린더 월 → 날짜 범위 변환)
                ↓
           Mode Classifier (과제별, 메타데이터 기반)
                ↓
         ┌──────┼──────────┬────────────┬──────────────┐
     Fuzzy   Countdown   Habit    Hybrid Funnel   Calendar
     Window              Streak                    Anchor
         └──────┼──────────┴────────────┴──────────────┘
                ↓
          Global Push Arbiter (메타 budget, 우선순위 큐)
                ↓
            Push Delivery
```

### 5개 리마인더 모드 상세

#### Mode 1: Fuzzy Window (기존 전략 A/B 적용)
- **적용**: Type 1 (예방접종, 성장발달), Type 6 (캘린더 월 → 날짜 범위 변환 후)
- **메커니즘**: 역 간격 반복 + CLT 프레이밍 (WHY→WHAT→HOW)
- **Budget**: 일반 (주 4회 공유)
- **Snooze**: 3회까지, escalation 적용

#### Mode 2: Hard Countdown (새로 추가)
- **적용**: Type 2 (출생신고, 건강보험, 아동수당)
- **메커니즘**: 고정 카운트다운 (`T-0, T+3d, T+7d, T+10d`)
- **프레이밍**: **HOW-first** (어떤 서류, 어느 관청, 온라인/방문)
- **Budget**: **면제** (글로벌 budget에서 제외, 절대 suppressed 안 됨)
- **Snooze**: 최대 1회, T-3d 이내에서는 24시간 제한 + 경고 표시
- **Escalation**: L2(push+email) → L3(+SMS) → L4(매일 + 확인 필수)
- **Codex 고유**: "acknowledged" 상태 필수 — "예약함/제출함/도움 필요/해당 없음" 중 선택

#### Mode 3: Habit Streak (새로 추가)
- **적용**: Type 3 (산후우울 관리, 산후 회복 루틴)
- **메커니즘**: 일일 체크인 + 스트릭 추적 + 부드러운 miss recovery
- **알림 타이밍**: 사용자 선택 시간에 1회 → 미완료 시 +3h → 19:30 마감 체크
- **Budget**: **면제** (일일 특성상)
- **Escalation**: 없음 (에스컬레이션 대신 동기 부여)
- **Claude 고유**: 3일/7일 연속 미완료 → "리셋 플랜" 제안 + 과제 축소 제안 (압박 아닌 지원)
- **쿨다운**: 21일 스트릭 달성 후 격일 체크인으로 전환

#### Mode 4: Hybrid Funnel (새로 추가)
- **적용**: Type 4 (육아용품, 초등입학 준비, 보육원)
- **메커니즘**: 윈도우의 70%까지는 Fuzzy Window 규칙, 이후 30%는 Hard Countdown 규칙
- **전환점**: `switch_point = 0.7` (설정 가능)
- **Phase 1** (0-70%): CLT 프레이밍, 역 간격 반복, 일반 budget
- **Phase 2** (70-100%): HOW-focused, budget 면제, 의존 과제 경고
- **특수**: 출산일 자체가 ±2주 불확실 → "예정일 2주 전"을 Phase 2 전환점으로 사용

#### Mode 5: Calendar Anchor (새로 추가)
- **적용**: Type 5 (초등 행사 — 입학식, 운동회, 학예회)
- **메커니즘**: 고정 사전 알림 (`T-7d, T-1d, T-0 아침`)
- **준비 서브태스크 연계**: "운동회" → "도시락 준비(T-1d)", "체육복 확인(T-3d)"
- **연간 반복**: 학교 달력 기반, 매년 날짜 변동 대응
- **Budget**: 일반

### Global Push Arbiter 규칙

| 우선순위 | 모드 | Budget 처리 |
|---------|------|-----------|
| 1 (최고) | Hard Countdown (critical) | 절대 suppressed 안 됨 |
| 2 | Habit Streak (daily) | 면제, 단 하루 1push/habit 제한 |
| 3 | Hybrid Funnel (Phase 2) | Phase 2에서 면제 |
| 4 | Fuzzy Window | 일반 budget 공유 |
| 5 | Calendar Anchor | 일반 budget 공유 |
| 6 | Hybrid Funnel (Phase 1) | 일반 budget 공유 |

**메타 상한**: 모든 모드 합산 **일 6회** (Hard Countdown 제외)

### Mode 자동 분류 로직

```
if task.has_legal_penalty or task.deadline_type == "hard":
    → hard_countdown
elif task.recurrence == "daily":
    → habit_streak  
elif task.has_exact_calendar_date and not task.has_window:
    → calendar_anchor
elif task.has_soft_start and task.has_hard_end:
    → hybrid_funnel
elif task.has_fuzzy_window:
    → fuzzy_window
else:
    → fuzzy_window (기본 fallback)
```

**이상적으로**: 각 가이드 CSV에 `reminder_mode` 힌트 필드를 추가. 없으면 날짜 패턴에서 자동 추론.

### 커버리지 요약

| 가이드 | Type | Mode |
|--------|------|------|
| 00_baby-supplies | 4 (Pre-Event) | Hybrid Funnel |
| 01_prenatal-checkup | 2 (Hard Deadline) | Hard Countdown |
| 02_birth-preparation | 4 (Pre-Event) | Hybrid Funnel |
| 03_depression-management | 3 (Daily Habit) | Habit Streak |
| 04_breastfeeding | 3 (Daily Habit) | Habit Streak |
| 05_government-procedures | 2 (Hard Deadline) | Hard Countdown |
| 06-09_postpartum-recovery | 3 (Daily Habit) | Habit Streak |
| 10_child-milestones | 1 (Fuzzy) | Fuzzy Window |
| 11_vaccinations | 1 (Fuzzy) | Fuzzy Window |
| 12_growth-development | 1 (Fuzzy) | Fuzzy Window |
| 13-16_baby-food | 1 (Fuzzy) + 3 (Daily) | Fuzzy + Habit 혼합 |
| 17_daycare | 4 (Pre-Event) | Hybrid Funnel |
| 18_elementary-enrollment | 4+6 (Pre-Event + Month) | Hybrid Funnel |
| 19_elementary-events | 5 (Annual) | Calendar Anchor |

**결론**: Fuzzy Window는 전체 20개 가이드 중 **~4개(20%)**에만 순수 적용. 나머지 80%는 별도 모드가 필요.

---

## Sources (세 에이전트 종합)

### 인지과학 & 기억
- Ebbinghaus Forgetting Curve (1885); Cepeda et al.(2006, 2008) — Spacing Effect, 10-20% Rule
- Gollwitzer & Sheeran(2006) — Implementation Intentions Meta-Analysis (d=0.65)
- Einstein & McDaniel(1990) — Event-based vs Time-based Prospective Memory 🆕 *Gemini*
- Ball & Peper(2025) — External PM Reminders & Cost Avoidance
- Insana et al.(2013) — Maternal Sleep Deprivation & Prospective Memory 🆕 *Gemini*

### 행동과학 & 넛지
- Trope & Liberman(1998) — Construal Level Theory
- Hull(1932)/Kivetz et al.(2006) — Goal Gradient Effect
- Ariely & Wertenbroch(2002) — Deadline & Procrastination
- Okoshi et al.(2015) — Interruptibility & Task Breakpoints (40% less disruptive) 🆕 *Gemini*
- Pielot(2014) — 63.5 notifications/day median
- PLOS One(2016) — Daily vs occasional notification engagement

### UX & 알림 패턴
- HCI Snooze Study (295 users, 1-year) — hci.informatik.uni-due.de 🆕 *Codex*
- Todoist/Things reminder patterns
- Notification stack behavior — sciencedirect.com(2019)

### 육아 맥락
- CDC/AAP 2022 Milestone Revision (75th percentile shift)
- AAP Periodicity Schedule — Well-child visit anchoring
- CDC Milestone Tracker App — Age-anchored notifications
- PMC(2024) — Behavioral interventions for vaccination uptake (provider recommendation OR=3.4)

## Related
- [[policies/domain/two-track-reminder-strategy]]
- [[architecture/NewEditViewModel]]
