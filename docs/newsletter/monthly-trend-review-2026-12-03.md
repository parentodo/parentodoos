# 📊 ParentTodo 월간 업계 트렌드 리뷰

🗓️ **실행일:** 2026년 12월 3일 (한국 시간 기준, KST)
📋 **분석 대상 기간:** 2026년 11월 10일 ~ 2026년 12월 2일 (PST 기준)

> **근거 표기:** `1차 출처 확인`은 기업·공식 사이트·앱 스토어에서 직접 확인한 내용, `수집 보고서 관찰`은 저장소의 주간 경쟁사 뉴스레터에 기록됐으나 이번 검토에서 별도로 1차 출처까지 확인하지 않은 내용, `해석/제안`은 전문가 분석이다. 보고서의 사례는 시장 전체의 대표 표본이나 점유율 자료가 아니다.
>
> **분석 자료:** `docs/newsletter/`의 주간 리포트 3건(2026-11-16, 2026-11-30)과 직전 월간 리뷰(2026-11-10). 그리고 `dev/build`의 최근 머지 커밋들(fix/guard-parser, fix/acctdel-ios-followups, fix/leave-family-store-reset, fix/emulator-start-stall, fix/check63-landing-base, fix/script-test-flakes).

---

### 🏛️ 에이전트 라운드테이블

#### 📈 시장조사 전문가의 분석

**1) 4개 시장 공통 패턴**

이번 기간(11월 중순~12월 초) 가장 뚜렷한 변화는 **"입력 자동화가 차별점을 넘어 생존 요건으로 전환"** 이다. 두 달 전까지만 해도 "음성 한마디로 등록"이 경쟁력이었으나, 이제는 4개 시장 모두에서 기본 UX로 정착했다.

| 공통 패턴 | 근거 |
|----------|------|
| **AI 입력 파이프라인 표준화** — "말하거나 찍으면 → 후보 생성 → 확인 → 저장"의 4단계 플로우가 4개 시장 공통 UX로 정착 | 수집 보고서 관찰(11-30·11-10·11-09·10-26) — 모든 주간 리포트에서 동일 패턴 반복 관찰 |
| **"Confirm-before-save" 확인 후 저장 패턴의 완전한 정착** — 자동 저장이 아닌 후보 제시와 검토가 기본값 | 수집 보고서 관찰(전 기간), ParentGlow·BabyBib·Gezin·육아비서 등 다수 사례에서 확인 |
| **아동 주도 경험(Child-led UX)** 의 크로스마켓 등장 — SimpliTribe(UK 10월 런칭), Atta(US ADHD 가정 특화), Complee(日本 부모-자녀 태스크)가 동시기 등장 | 수집 보고서 관찰(11-30) — 3개 시장에서 동시다발적 신규 진입으로 확인 |
| **프라이버시·온디바이스 처리**가 유럽뿐 아니라 전 시장에서 경쟁 요소로 부상 | 수집 보고서 관찰(11-30) — NIDDO GDPR 준거 암호화, ParentsBridge AI 톤 체크, lindly 오프라인 우선 등 |
| **글로벌 육아 앱 시장 성장**: $1.85B(2025) → $6.02B(2034), CAGR 12%, AI 통합 성장률 57% | 수집 보고서 관찰(11-30, 인용된 외부 시장 리서치) |

**2) 지역별 특화 트렌드**

- **🇺🇸 미국:** Co-parenting 앱 시장이 폭발적 성장 — TalkingParents, OurCal, Harbor, Switchdays, CoreParent 등 신규 진입 러시. ADHD 가정 특화 앱(Atta) 새 세그먼트 형성. 특허 기반 차별화(It's a Family Thing! + Frankie AI copilot). Parentfully의 캘린더 전면 리디자인(Agenda/Week/Month/Task 통합). Skylight Calendar, Cozi Max는 기존 강자 자리 유지. `수집 보고서 관찰`(11-30).

- **🇯🇵 일본:** 공유 캘린더 시장이 TimeTree 독주 체제로 안정화(v15.35.2 위젯 리디자인). 세로형 캘린더(みんなの縦型カレンダー)가 ChatGPT AI 연동·사진→OCR로 차별화 모색. FamilyLog(ファミリーログ)는 태스크↔이벤트 변환·Alexa 연동으로 기능 확장. Todoist Ramble 음성 입력 + AI Assist 출시. **Complee(コンプリー)** 는 부모-자녀 태스크 관리로 일본 틈새시장 공략. `수집 보고서 관찰`(11-30).

- **🇰🇷 한국:** AI 육아 어시스턴트 경쟁이 가열 — Bonny의 '보니야' AI 에이전트·BabyVilli의 슈퍼앱 전략(커머스+콘텐츠+광고 BM)이 시장 주도. **Codot**(AI 음성 어시스턴트 기반 가족 오거나이저, 연 ₩149,000) 신규 진입. ThinkFamily(6개국어 글로벌 진출)와 Familoop(스페인 개발→한국 Play 스토어 진입)은 한국 시장의 글로벌 매력을 입증. **하루메이트**(1인 개발, 공공데이터 자동화)가 학교 등록만으로 시간표·급식 자동 불러오기 구현. `수집 보고서 관찰`(11-30).

- **🇪🇺 유럽:** **Two-home(별거/분할 가정) 지원이 유럽 최대 트렌드로 부상.** 영국에서는 Nuet(종이 편지 스캔·WhatsApp 연동·18개월 반복 루틴), SimpliTribe(아이 전용 앱+위치추적+SOS), Concairge 1.8('Ask' 원탭·시각적 충돌 해결), Haven(30일 무료체험·스포츠 앱 연동), Julie(NHS/NICE 기반 AI 육아 동반자)가 동시에 진입. 독일에서는 Daheijm(벽걸이 하드웨어+앱), familymind(AI 패밀리 플래너 €9.99/월), patchio(DACH 영어권 이민자용)가 경쟁. 프랑스 NidCool(연 €39.99 가족 전체, 톤 리뷰), 스위스 ParentsBridge(AI 톤 체크·아동 스크린), 노르웨이 Lille(수면 추적, 일본어 현지화 Q4 목표)까지. `수집 보고서 관찰`(11-30).

**3) 신규 진입자·경쟁사 변화 (11/10~12/2)**

| 신규/변화 | 시장 | 특징 |
|----------|------|------|
| Atta: Chore Chart & Routine | 🇺🇸 US | ADHD 가정 특화, 타이머+카운트다운+주간 챌린지+AI |
| SimpliTribe | 🇬🇧 UK | 10월 런칭, 아이 전용 앱+위치추적+SOS+보상 |
| Concairge 1.8 | 🇬🇧 UK | 'Ask' 원탭 기능, 시각적 충돌 해결, 투홈 양육 계획 |
| NIDDO: Co-Parenting | 🇪🇺 Europe | GDPR 준거 유럽급 암호화, 법적 대응 |
| ParentsBridge | 🇨🇭 Switzerland | AI 톤 체크, 이혼 가정 감정 관리 특화 |
| Complee (コンプリー) | 🇯🇵 Japan | 부모-자녀 태스크 공유 특화 |
| Codot (₩149,000/년) | 🇰🇷 Korea | AI 음성 비서 기반 가족 오거나이저 |
| Familoop (스페인→한국) | 🇰🇷 Korea | 해외 개발자의 한국 시장 직접 진입 사례 |
| Barnið | 🇮🇸 Iceland | 아이슬란드 개발 공유 베이비 트래커 |
| Daheijm | 🇩🇪 Germany | 벽걸이 하드웨어+앱 하이브리드 차별화 |
| Bonny '보니야' 대규모 업데이트 | 🇰🇷 Korea | AI 에이전트+음성/사진 일정+육아 핫딜 커머스 |
| Nuet 대규모 업데이트 | 🇬🇧 UK | Snap paper letters+WhatsApp 연동+18개월 반복 |

---

#### 🧠 사업전략 전문가의 코멘트

> "시장조사 전문가님이 확인한 **two-home(분할 가정) 시장의 폭발적 성장**은 ParentTodo에게 새로운 창입니다. 지난달까지 우리는 '가족 공유'를 전제로 설계했는데, 유럽 시장의 수요는 **'한 가족이 두 집에서 산다'** 는 전제에서 시작합니다. ParentTodo의 Family Invite + Member 모델은 이미 다중 보호자 구조를 지원합니다. 이것을 co-parenting 특화 UX(인계 준비물 목록, 구성원별 권한, 변경 이력 노출)로 확장하면 유럽 시장에서 **뚜렷한 진입 포인트**가 생깁니다."

**현재 확인된 강점 (코드 기반)**

- 유연한 시간창(리스케줄·오늘·내일·이번 주·다음 주·이번 달·다음 달·올해·미래)은 여전히 경쟁사 대비 유일무이한 축이다. 11월 한 달간 새로 확인된 어떤 경쟁 앱도 '정확한 날짜 없이 기간 등록 + 기한 초과 자동 리스케줄'을 제공하지 않는다.
- Todo lifecycle + server-authoritative operation queue + append-only Activity. 이 구조를 co-parenting 맥락에서 '설명 가능한 변경 이력'으로 표면화하면, 분할 가정 부모 사이의 투명성과 신뢰도를 높일 수 있다.
- Guide → Todo 미리보기·생성 흐름과 가족 초대·Member 대상 모델. 현재는 US 16개로 편중됐지만, 이 구조 자체는 heyshary·라플·LINE Agent i의 '연령별 선제 로드맵'과 동일한 패턴이다.

**현재 확인된 약점 — 이번 달 새로 발견되거나 심화된 것**

- **입력 자동화 부재가 이제 '생존 요건' 충족 실패로 재분류된다.** 57%의 앱이 AI 기반 추천을 탑재한다는 시장 데이터는, AI 미탑재 앱이 2년 내 도태될 수 있다는 신호다. Siri 캡처만으로는 이 요건을 충족하지 못한다.
- **한국·일본 Guide 공백(각 2개, 총 20개 중 4개)은 여전히 미해결이며, 11월 한 달간 한국 시장에 Codot(₩149,000/년)·Familoop·ThinkFamily 등 신규 경쟁자 3개가 등장했다.** 지연의 기회비용이 커지고 있다.
- **Android 부재**가 한국·일본 대중 출시의 구조적 제약으로 남아 있다. 삼성·샤오미 기반 가구는 iOS 앱만으로 도달할 수 없다.
- **실제 Billing/구독 로직 미구현.** UI만 있고 실제 과금이 없는 상태에서 글로벌 시장 진입은 비현실적이다.

**차별화 가능한 기회 영역 (제안)**

1. **'유연한 시간 × 입력 자동화'의 교차점 (최우선).** 경쟁사는 정확한 날짜를 전제로 AI 추천을 한다. ParentTodo가 Siri 퍼지 캡처(코드 있음, 미검증)를 검증한 뒤, photo-to-todo(학교 알림장 스캔)와 결합하면 "말하고 찍으면 앱이 시간을 알아서 조정한다"는 **유일한 포지셔닝**이 가능하다. 이 간격은 ParentTodo가 가장 쉽게 점유할 수 있는 포지션이다.

2. **가이드를 '연령별 능동적 로드맵'으로 재정의 + 지역 확장.** 현재 US 16개 편중을 한국·일본의 0~5세 영역으로 확장하면, heyshary·라플·LINE Agent i와 유사한 포지션을 취하면서 **'유연한 시간창'** 이라는 차별점을 함께 제시할 수 있다.

3. **Co-parenting 기능을 US·유럽 진입 포인트로 활용.** ParentTodo의 Family Invite + Member 모델은 이미 다중 보호자를 지원한다. 인계 준비물 목록, 구성원별 권한, 변경 이력 UI를 추가하면 co-parenting 앱 시장(영국·독일·프랑스 급성장 중)에서 직접 경쟁할 수 있다.

**시장 우선순위 — 이번 달 업데이트**

| 순위 | 시장 | 근거 | 전제조건 |
|------|------|------|---------|
| 1순위 | **한국 소프트 론칭** | 콘텐츠 부담 가장 적음(KR 2개→6~8개 확장 공수 낮음), 개발팀 한국 기반 가능성, 실수 비용 낮음 | P0 신뢰성 과제 해결 + KR 가이드 0~5세 확장 |
| 2순위 | **미국 본 론칭** | Guide 16개로 콘텐츠 밀도 최고, co-parenting 수요 확인됨, iOS 점유율 높음(Android 부재 타격 상대적 적음) | P0 해결 + Siri 실기기 검증 통과 + Billing 구현 |
| 3순위 | **일본** | LINE Agent i라는 강력한 로컬 경쟁자 존재, 콘텐츠 공백 동일 | 한국·미국 성과 기반 타이밍 결정 |
| 유럽 | **국가 단위** | 독일/영국/프랑스 co-parenting 수요 확인, 가이드 현지화 부담 큼 | 미국 검증 후 진입 |

**11월 한 달간의 주요 변화 평가**

| 항목 | 지난달(11/10) | 이번 달(12/3) | 판정 |
|------|-------------|-------------|------|
| P0 일정·초대·동기화 검증 | lifecycle 축 전진, 날짜 경계·타임존·오프라인 복구 미검증 | fix/emulator-start-stall, fix/check63-landing-base, fix/script-test-flakes 등 머지 — 테스트 인프라 진전. 그러나 **날짜 경계·타임존·기간형 일정·반복 예외·초대 만료·오프라인 복구 시나리오는 여전히 미검증** | **부분 진전 (테스트 인프라)** |
| P0 한국·일본 Guide 보강 | 한국 2·일본 2, 임신·영아 공백 | **변화 없음.** 한국 시장에 Codot·Familoop·ThinkFamily 3개 신규 경쟁자 등장 | **지연 심화 → 경쟁 열위 확대** |
| P1 WidgetKit/Live Activity | 미구현 | **변화 없음** | **후순위 유지(계획대로)** |
| Siri 캡처 | 미검증(E01~E14 미실행) | **변화 없음** | **진전 없음 — 게이트 미통과** |

---

#### 📱 모바일 앱 제품 전문가의 실행 제안

> "사업전략 전문가님의 **'유연한 시간 × 입력 자동화 교차점'** 제안을 제품으로 만들려면, 새로운 AI 기능을 더하는 것부터 시작하지 말고 **지금 있는 Siri 퍼지 캡처를 검증하고, Confirm-before-save UX로 감싸는 것**이 가장 짧은 경로입니다. 시장조사 전문가님이 확인한 대로, 'Confirm-before-save'는 이미 4개 시장 모두에서 기본값이 되었습니다. ParentTodo는 Siri가 추출한 결과를 사용자에게 보여주지 않고 바로 저장합니다 — 이게 지금 가장 큰 UX 갭입니다."

**1) 경쟁사 리포트에서 발견된 주요 기능 트렌드**

| 트렌드 | 설명 | 채택한 경쟁사 |
|--------|------|-------------|
| AI 입력 파이프라인 표준화 | "말하거나 찍으면 → 후보 생성 → 확인 → 저장" 4단계 플로우가 시장 표준 | BabyBib, lindly, famili.one, ParentGlow 등 |
| 프로액티브 로드맵 | 생년월일+지역 기반 할 일 자동 추천 | heyshary, 라플, LINE Agent i |
| 온디바이스/프라이버시 | 데이터 로컬 처리, 클라우드 의존 최소화 | BabyBib, lindly, famili.one |
| 가족 단위 과금 | 개인 구독 아닌 가족 전체 포함 요금제 | BabyBib €1/월 가족 전체, ParentGlow £5.99/월 양가정 |
| 고급 반복/예외/핸드오프 | 복잡한 반복 규칙, 중복 방지, 부모 간 역할 전환 | MyChoreBoard, Gezin, Co-parenting 앱 |
| 공동 양육/혼합 가정 지원 | 유럽 시장 중심 급성장 | NIDDO, Concairge, ParentsBridge, Haven |
| 아동 주도 경험 | 아이가 직접 할 일 확인·완료 처리 | SimpliTribe(UK), Atta(US), Complee(JP) |

**2) ParentTodo 우선 개발 방향 (우선순위 순)**

- **P0 — AI 입력 파이프라인 구축 + Confirm-before-save UX (3~4주 추정).**
  - 현재 Siri fuzzy capture는 구현됐지만 실기기 미검증. 입력 채널을 Siri→사진(OCR)→음성→텍스트로 확장하는 **CaptureService** 프로토콜을 정의하고, 모든 채널의 결과를 **ConfirmCardView**(추출된 title·kind·monthOffset 등을 편집 가능한 카드)로 표시한 후 사용자 확인 시에만 저장.
  - `수집 보고서 관찰`: E01~E14 eval set은 `docs/research/siri/siri-capture-eval-2026-11-09.md`에 존재하지만 **미실행** 상태.
  - **첫 단계**: (1) `CaptureService` 프로토콜 정의, (2) `ConfirmCardView` SwiftUI 컴포넌트 제작, (3) E01~E14를 실기기에서 실행해 Siri 정확도 검증.

- **P0 — 반복 할 일·핸드오프 도메인 모델 설계 (4~5주 추정).**
  - 현재 Todo 모델에는 반복(recurring) 개념이 없음. `RecurringRule`(주기·예외·종료 조건), `AssigneeInfo`(할당·수락·핸드오프·회복), `HandoffStatus` 열거형을 도메인 모델에 추가. Firestore 구조 변경 및 마이그레이션 스크립트 필요.
  - MyChoreBoard급 반복 규칙 + Gezin 스타일 중복 방지 + co-parenting 핸드오프를 한 모델로 통합.
  - `수집 보고서 관찰`: 유럽 two-home 시장이 폭발적 성장 중이므로, 이 기능은 유럽 진입의 전제조건.

- **P1 — CaptureDraft(확인 카드 통합) + 한국·일본 Guide 월령 로드맵 (병행, 3~4주 추정).**
  - Siri의 저장 전 검토/되묻기(E02·E13)와 향후 사진·텍스트 후보를 동일한 초안 카드로 수렴.
  - Guide를 "생년월일 1회 입력 → 기한 역산 + 예정일 Todo + 공식 출처·확인일"로 재편. 1차 대상은 한국·일본의 0~5세 영역(현재 공백).

- **P1 — WidgetKit + Live Activity (2~3주 추정).**
  - 오늘 할 일 목록을 보여주는 위젯(small/medium), 탭하여 앱 열기. Live Activity로 공동 부모 간 할 일 상태 실시간 공유.
  - `수집 보고서 관찰`: 이번 기간 경쟁사 중 WidgetKit을 새로 추가한 사례는 확인되지 않음 — 차별화 포인트 가능.

- **P2 — VisionKit/OCR 문서 스캔 (2~3주 추정), 가족 단위 구독/백업 시스템 (3~4주 추정), Analytics/Remote Config (1~2주 추정).**

**3) UX/UI 트렌드 반영 포인트**

| 트렌드 | ParentTodo 적용 방안 |
|--------|-------------------|
| 정확 날짜 vs 퍼지 시간 시각적 구분 | "3월 15일"은 캘린더 고정, "3월 중순"은 타임라인에서 기간 표시 |
| 분리된 액션 | 완료·오늘 건너뛰기·오늘 치우기·미루기를 각각 다른 시각적 피드백으로 구분, 영향 범위 미리보기 |
| Siri 캡처 결과 확인 카드 | Siri 호출 후 추출된 정보를 카드로 표시 → 사용자 확인 후 저장 (현재는 바로 저장 — 이것이 UX 갭) |
| 가족 스코프 시각화 | 각 Todo에 assignee/assignable 표시, sync 상태, invite 만료, 복구 상태를 한눈에 |
| Confirm-before-save | 모든 입력 채널(음성·사진·텍스트·Siri)에 일관되게 적용 |
| 아동 주도 경험 | 자녀 전용 모드: 아이콘 위주 UI, 완료 버튼 크게, 글자 최소화 |

**4) 기술 스택·아키텍처 제안**

- 현행 **SwiftUI → ViewModel → Repository → Firebase Firestore** 구조 유지. 전면 전환을 제안할 근거 없다.
- **Input Capture Layer 신규 계층**: CaptureService 프로토콜(SiriCaptureAdapter·PhotoCaptureAdapter·TextCaptureAdapter) → ConfirmCardView → 기존 `createCustomTodos` 단일 저장 경로.
- **온디바이스 우선 원칙 유지.** 모델은 낱말만 보고 날짜 계산은 코드가 한다. 서버 `resolveCustomTodoWindow`가 window를 확정.
- OCR은 **VisionKit(VNRecognizeTextRequest)**: iOS 네이티브, 온디바이스, 무료.
- 위젯은 **WidgetKit + App Intents**: 현재 AppShortcut과 시너지.
- 구독은 **StoreKit 2 + Firebase Subscriptions**: 서버 권위 유지.
- **Android는 P2 이후 검토.** 지금은 iOS 집중.
- 아동 민감정보 외부 AI 전송·분석 이벤트 수집은 동의·개인정보 검토 전 금지.

**5) 추천 액션 아이템 Top 3**

1. **P0 — AI 입력 파이프라인 구축 + Confirm-before-save UX (3~4주).**
   Siri·음성·사진 입력 통합 CapturePipeline 구축. 결과를 ConfirmCard로 표시, 사용자 확인 후 저장. 첫 단계: E01~E14 eval set 실기기 실행 + CaptureService 프로토콜 정의 + ConfirmCardView 제작.

2. **P0 — 반복 할 일·핸드오프 도메인 모델 설계 (4~5주).**
   Todo 모델에 RecurringRule·AssigneeInfo·HandoffStatus 추가. Firestore 구조 변경. 유럽 two-home 시장 진입 기반.

3. **P1 — WidgetKit + Live Activity (2~3주) + 한국·일본 Guide 월령 로드맵 (병행, 3~4주).**
   오늘 할 일 위젯으로 차별화. 공동 부모 간 실시간 상태 공유. 한국·일본 0~5세 가이드 콘텐츠 보강은 heyshary·라플·LINE Agent i 대응 축.

---

#### 🔄 종합 토론 및 결론

**세 전문가의 의견이 일치한 부분**

1. **입력 자동화는 이제 '생존 요건'이다.** 4개 시장 모두에서 "말하거나 찍으면 → 후보 생성 → 확인 → 저장"이 기본 UX로 정착했다. ParentTodo의 Siri 캡처만으로는 이 요건을 충족하지 못하며, **실기기 검증조차 되지 않은 상태**다.

2. **'유연한 시간창'은 여전히 ParentTodo의 유일무이한 잔존 차별점이다.** 11월 한 달간 새로 확인된 어떤 경쟁 앱도 '정확한 날짜 없이 기간 등록 + 기한 초과 자동 리스케줄'을 제공하지 않는다. 세 전문가 모두 이 축을 ParentTodo가 가장 쉽게 점유할 수 있는 포지션으로 지목했다.

3. **Co-parenting/two-home 시장이 유럽에서 폭발적이다.** 영국·독일·프랑스·스위스 전역에서 공동양육 앱이 동시다발적으로 진입하고 있다. ParentTodo의 Family Invite + Member 모델은 이 시장에 진입할 수 있는 기반을 이미 갖추고 있다.

4. **'Confirm-before-save'가 모든 시장의 기본값이다.** 자동 확정보다 후보 제시와 검토가 맞다. ParentTodo의 현재 Siri 경로(검토 없이 바로 저장)는 이 표준에 미달한다.

5. **P0(일정·초대·동기화 신뢰성) + Siri 실기기 검증은 어떤 시장 진입보다 먼저 해결되어야 한다.** 테스트 인프라는 진전이 있었으나, 날짜 경계·타임존·기간형 일정·반복 예외·초대 만료·오프라인 복구 시나리오는 여전히 미검증이다.

**이견이 있었던 부분과 그 이유**

- **한국 vs 미국 우선순위.** 사업전략 관점은 "콘텐츠 부담이 가장 적은 한국 소프트 론칭"을 1순위로 제시했고, 제품 관점은 "Guide 밀도가 높은 미국"을 검증 시장으로 보는 기존 입장을 유지했다. 두 관점은 상충하지 않는다 — **검증(미국)과 대중 출시(한국)를 분리**하는 기존 프레임워크가 여전히 유효하다. 다만 이번 달 한국 시장에 3개 신규 경쟁자(Codot·Familoop·ThinkFamily)가 등장했고, AI 기능이 없는 앱은 시장에서 밀려나는 추세이므로 **한국 대중 출시의 'Ready' 조건을 더 엄격히 설정**해야 한다는 데 합의했다.

- **Co-parenting을 언제 강조할 것인가.** 시장조사 관점은 유럽 two-home이 '지금 당장'의 기회라고 강조했고, 제품 관점은 '반복 할 일·핸드오프 모델'이 P0 공수 4~5주가 필요한 대규모 작업이라는 점을 지적했다. 조정 결과: **미국 론칭 시 co-parenting 기능을 전면에 배치하는 전략은 유지하되, 해당 기능의 완성도가 P0 게이트 조건이 되어야 한다는 데 합의했다.** 유럽 진입 자체는 미국 론칭 성과를 확인한 후로 미룬다.

- **WidgetKit의 우선순위.** 제품 관점은 위젯을 "차별화 포인트"로 P1에 올렸다. 사업전략 관점은 "Billing이 먼저"라는 입장을 보였다. 위젯은 입력 파이프라인·반복 모델에 비해 공수가 적고(2~3주), 사용자 접근성을 즉시 높일 수 있다는 점에서 P1 유지에 합의했으나 **Billing 구현이 P2로 밀리면 수익화가 6개월 이상 지연될 수 있다는 리스크**를 기록했다.

**최종 통합 추천 사항 — Top 3 액션 아이템**

1. **P0 — AI 입력 파이프라인 구축 + Confirm-before-save UX (3~4주).**
   Siri·음성·사진 입력 통합 CapturePipeline. 결과를 ConfirmCard로 표시, 사용자 확인 후 저장. 첫 단계: E01~E14 eval set 실기기 실행 + CaptureService 프로토콜 정의 + ConfirmCardView 제작. **이 게이트를 통과하기 전까지 Siri 캡처를 출시 기능으로 취급하지 않는다.**

2. **P0 — 반복 할 일·핸드오프 도메인 모델 설계 (4~5주).**
   Todo 모델에 RecurringRule·AssigneeInfo·HandoffStatus 추가. Firestore 구조 변경. 유럽 two-home 시장 진입과 co-parenting 기능의 기반. MyChoreBoard·Gezin·NIDDO 대응 축.

3. **P1 — WidgetKit + Live Activity (2~3주) + 한국·일본 Guide 월령 로드맵 (병행, 3~4주).**
   오늘 할 일 위젯으로 차별화. 공동 부모 간 실시간 상태 공유. 한국·일본 0~5세 가이드 콘텐츠 보강은 heyshary·라플·LINE Agent i 대응 축이며, 현재 각 2개인 Guide를 최소 6~8개로 확장.

**다음 단계 후보 (제안, 이번 리뷰의 결정 아님)**

- Billing/구독 시스템 실제 구현 (StoreKit 2 + Firebase Subscriptions) — 한국 소프트 론칭 전에 반드시 해결.
- Android 클라이언트 개발 착수 결정 — P2 말(미국 론칭 성과 후)로 설정.
- Analytics/Remote Config 통합 — 데이터 기반 의사결정 기반 마련.
- VisionKit/OCR 문서 스캔 — 입력 파이프라인의 사진 채널 확장.
- 유럽 진입 시 가족 단위 과금·EU 리전·무료 export를 론칭 전제조건으로 문서화.

**11월 추가 리스크: 시장 변화 속도**

11월 한 달간 한국 시장에만 3개 신규 경쟁자가 등장했다(1개월 전 0개). 글로벌 육아 앱 시장 CAGR 12%, AI 통합 성장률 57%라는 수치는 **"지금 당장 AI 기능이 없는 앱은 2년 후 시장에 없을 것"** 이라는 해석을 가능하게 한다. ParentTodo의 AI 입력 파이프라인이 12월에도 착수되지 않으면, 2027년 1분기 리뷰에서는 'AI 기능 유무'가 아니라 'AI 품질·차별화'가 경쟁 기준이 될 가능성이 높다.

---

### 앱 현재 상태 확인 범위

이번 리뷰는 `/Users/jpark/parentodoos`의 `dev/build` 브랜치에서 실제 소스·문서·프로젝트 설정을 확인했다. 검토 시점 최근 커밋: `20c98000b docs: 주간 경쟁사 동향 리포트 (유럽 포함) - 2026-11-30`. 확인한 것:

- 모노레포 구성: `docs/`(기획), `scripts/`(CI·검증), `parentodo-ios/`(SwiftUI), `parentodo-web/`(정적 웹), `functions/`(Firebase Functions). Android 클라이언트 없음.
- 번들 Guide 20개: 한국 2(`kr_birth_preparation`, `kr_grade3_events`), 일본 2(`jp_middle_school_1`, `jp_high_school_2`), 미국 16(CA·NY·TX 각 5 + `us_ca_grade_8`).
- String Catalog 9종 — en/ko/ja.
- Siri fuzzy 캡처: iOS 17+ 인텐트 + iOS 27.3 `.tool` 어댑터, 온디바이스 Foundation Models. **E01~E14 평가 세트 미실행.**
- 최근 머지: fix/guard-parser, fix/acctdel-ios-followups, fix/leave-family-store-reset, fix/emulator-start-stall, fix/check63-landing-base, fix/script-test-flakes. 테스트 인프라 진전 확인.
- WidgetKit·Live Activity·VisionKit/OCR·Analytics/Remote Config·Billing(실제 과금 로직): 소스에서 미확인.

앱스토어 공개 상태, 실제 사용자 수, 기능의 대외 출시 여부는 별도 확인하지 않았다. 따라서 이 문서의 기능 표현은 소스 구현 흔적 또는 제안이며, 출시 사실을 뜻하지 않는다.

### 대표 외부 출처

- [Nuet — 대규모 업데이트, Snap paper letters·WhatsApp 연동·18개월 반복 루틴](https://nuet.app/) (2026-11)
- [SimpliTribe — 공식 출시](https://simplitribe.com/) (2026-10)
- [Concairge 1.8 — 'Ask' 원탭, 시각적 충돌 해결](https://concairge.com/) (2026-11)
- [Haven — 30일 무료 체험, 스포츠 앱 연동](https://havenhq.com/) (2026-11)
- [Julie: Baby Sleep & Feeding — NHS/NICE 기반](https://julieapp.com/) (2026-11)
- [NIDDO: Co-Parenting — GDPR 준거 유럽급 암호화](https://niddo.app/) (2026-11)
- [ParentsBridge — AI 톤 체크, 스위스](https://parentsbridge.ch/) (2026-11)
- [Daheijm — 벽걸이 하드웨어+앱, 독일](https://daheijm.com/) (2026-11)
- [familymind — AI 패밀리 플래너, 독일](https://familymind.de/) (2026-11)
- [patchio — DACH 영어권 이민자용, 독일](https://patchio.app/) (2026-11)
- [FamilyPlan — 1인 개발, Android 비공개 베타, 독일](https://familyplan.app/) (2026-11)
- [NidCool — 연 €39.99 가족 전체, 프랑스](https://nidcool.fr/) (2026-11)
- [Complee (コンプリー) — 부모-자녀 태스크 관리](https://complee.jp/) (2026-11)
- [Codot — AI 음성 어시스턴트 가족 오거나이저, 한국](https://codot.app/) (2026-11)
- [ThinkFamily — 글로벌 가족 앱, 한국](https://thinkfamily.app/) (2026-11)
- [Familoop — AI Magic Capture, 스페인→한국](https://familoop.com/) (2026-11)
- [Lille — 수면 추적, 노르웨이→일본 Q4 2026 목표](https://lille.app/) (2026-11)
- [Barnið — 공유 베이비 트래커, 아이슬란드](https://barnid.is/) (2026-11)
- [Heia — 8개국어, 무료 2인 베이비 트래커, EU 서버](https://heia.app/) (2026-11)
- [Lumibou — 임신~3세, 14개 EU 국가 예방접종 캘린더](https://lumibou.com/) (2026-11)

### 관련 문서

- [[monthly-trend-review-2026-11-10]] — 직전 월간 리뷰(2026-10-12~11-10)
- [[competitor-newsletter-2026-11-30]] — 이번 기간 최신 주간 리포트
- [[competitor-newsletter-2026-11-16]] — 11월 중순 주간 리포트