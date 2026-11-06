---

📊 **ParentTodo 월간 업계 트렌드 리뷰**  
🗓️ **실행일(한국 시간 기준): 2026년 10월 2일 (금)**  
📋 **분석 대상 기간**: **2026년 9월 2일 ~ 2026년 10월 2일 (KST)**

> 근거 기준: `docs/newsletter/`의 기존 보고서 20개, `AGENTS.md`, `docs/INDEX.md` 및 현재 정책 문서, 현재 iOS 소스·Guide 번들 구조를 대조했다. 시장 현황은 이번 실행에서 공식 App Store·개발사 페이지를 다시 확인한 내용과 내부 보고서의 관찰을 구분했다. 내부 보고서에만 있고 이번 실행에서 재확인하지 못한 내용은 **확인 필요**로 표시한다.

---

### 🏛️ 에이전트 라운드테이블

#### 📈 시장조사 전문가의 분석

##### 1. 전 시장 공통 패턴

**첫째, 사진·문서·음성에서 일정 후보를 만들고 사용자가 승인하는 입력 방식이 기준선에 가까워지고 있다.** 미국의 FamSync는 학교 전단 사진을 일정으로 바꾸고, 입력한 자연어 계획을 저장 전에 승인하도록 안내한다. 유럽의 Famora도 학교 전단 사진이나 클럽 이메일에서 날짜·시간·장소를 추출한 뒤 사용자가 확인해야 캘린더에 넣는다. Daili는 학교 편지·초대장 사진에서 날짜를 추출하고, AI가 사진을 처음 읽기 전에 동의를 묻는다고 공개한다.

- FamSync: <https://apps.apple.com/us/app/famsync-family-calendar/id6760918495>
- Famora: <https://famora.one/en>
- Daili 변경 기록: <https://daili.app/whats-new.html>

**둘째, AI의 차별점은 ‘자동 저장’보다 설명·승인·기기 내 처리로 이동하고 있다.** 일본의 Memori는 수유·수면 예측, 사진 분석 등을 iPhone 안에서 처리한다고 안내하며, 한국의 Milk Drunk는 리듬 예측의 신뢰 범위와 판단 근거를 보여주고 기기 내 계산을 강조한다. 두 제품의 설명은 육아 데이터에서 결과의 정확성보다도 개인정보와 불확실성 표시가 제품 신뢰에 직접 연결됨을 보여준다.

- Memori: <https://apps.apple.com/jp/app/memori-baby-tracker-album/id6765895018>
- Milk Drunk: <https://apps.apple.com/kr/app/milk-drunk-%EC%9C%A1%EC%95%84-%EA%B8%B0%EB%A1%9D/id6777331313>

**셋째, 가족·개인·아이별 공간과 권한을 분리하는 흐름이 강하다.** FamSync는 가족 구성원별 캘린더·집안일·가족 구독을 묶고, Memori는 초대한 가족만 기록과 앨범을 보도록 한다. Daili는 최대 5개 가족·그룹 전환, 개인 목록과 비공개 Todo를 추가했다. 공유 자체보다 “누가 볼 수 있고, 누가 알림을 받고, 누가 책임지는가”가 제품 설계의 중심으로 이동했다.

**넷째, 앱을 직접 열지 않는 접점이 확장되고 있다.** Daili는 Apple Watch와 위젯에서 다음 일정·Todo·장보기·습관을 확인·완료하도록 하고, Memori는 Apple Watch 기록을, PiyoLog는 Siri·Alexa 음성 기록과 PDF 출력을 제공한다고 안내한다. 다만 위젯·웨어러블의 존재만으로 사용성이나 유지율이 입증되는 것은 아니며, 제품별 공개 설명 수준의 근거다.

- Daili 릴리스 노트에는 2026-09-04, 09-09, 09-17, 09-22, 09-28, 09-30 업데이트가 확인된다.
- PiyoLog: <https://www.piyolog.com/>

**다섯째, 공동양육 시장은 일반 가족 캘린더와 다른 기록·합의 제품으로 전문화되고 있다.** OurFamilyWizard는 양쪽 부모의 동의를 전제로 음성·영상 통화의 날짜·시간·통화 중 활동을 문서화하고, 상위 요금제에서 녹음·전사를 제공한다고 설명한다. 프랑스의 Kiido는 교대 양육 패턴과 인계 시간을 연간 캘린더로 만들고, 독일의 Coping은 변경 불가 메시지·인계 확인·지출·PDF 내보내기를 전면에 둔다. 이는 일반 가족용 앱이 곧바로 법적 증빙 시장으로 확장해야 한다는 뜻이 아니라, 변경 이력과 인수인계가 별도 제품 가치가 되었음을 의미한다.

- OurFamilyWizard 통화 기능: <https://www.ourfamilywizard.com/product-features/calls>
- Kiido: <https://kiido.fr/custody-calendar>
- Coping: <https://www.coping-app.de/>

##### 2. 지역별 특화 트렌드

**미국**은 가족 운영 허브와 공동양육 기록이 동시에 고도화되고 있다. FamSync는 캘린더·반복 일정·Apple/Google Calendar 양방향 동기화·사진 입력·집안일·식단·가족 지도·승인형 Foxy AI를 하나의 흐름으로 묶는다. OurFamilyWizard는 일반 가족용 앱과 달리 통화와 커뮤니케이션의 증빙성을 강화한다. 다만 FamSync App Store 페이지는 공개 평점 표본이 3개로 작으므로 시장 규모나 성공으로 해석할 수 없다.

**일본**은 육아 기록의 깊이와 입력 즉시성이 강하다. 2026-09-23 출시로 확인된 Memori는 기기 내 예측·사진 분석·가족 초대·Apple Watch·디지털 모자수첩을 한 제품에 묶었다. PiyoLog는 실시간 파트너 공유, 수유 타이머, 그래프, PDF, Siri·Alexa를 제공한다. どんぐりのーとは 2026-07-21 배포 시작과 AI 분석·조언을 공식 사이트에 공개한다. 이번 달 신규 진입 신호로는 Memori가 가장 명확하지만, 평점 표본은 아직 작다.

- Memori의 출시·제품 설명은 App Store 공개 페이지 및 Apple lookup으로 확인했다.
- どんぐりのーと: <https://dongri-note.com/>

**한국**은 육아 기록·콘텐츠·기관 소통이 강한 가운데, 기록을 다음 행동으로 연결하는 여지가 남아 있다. Milk Drunk는 리듬 예측, 보호자 인수인계, PDF/CSV, 기기 내 처리와 가족 타임라인을 공개한다. 베이비빌리는 기록·콘텐츠·커뮤니티·커머스를, 키즈노트는 기관과 가정 사이의 공지·앨범·통신을 대표한다. BabyTime의 최근 안정화 내용과 쑥쑥찰칵의 수면 기능은 내부 보고서의 관찰이지만, 이번 실행에서 동일한 릴리스 사실을 모두 재검증하지 못했으므로 **확인 필요**로 남긴다.

- 베이비빌리: <https://babybilly.co/ko>
- 키즈노트: <https://www.kidsnote.com/>

**유럽**은 국가별 현지화·개인정보·가족 운영이 함께 움직인다. Daili는 25개 언어, 오프라인 조회, 여러 가족·그룹, 사람별 알림, 비공개 Todo, 사진→일정, Apple Watch·위젯을 릴리스 기록으로 공개했다. Famora는 독일 호스팅·GDPR·다중 플랫폼과 함께 “AI는 제안하고 사용자가 결정한다”는 원칙을 명시한다. Kiido와 Coping은 지역별 학교 방학과 공동양육 합의·인계·비용·내보내기를 제품 중심에 둔다. 유럽을 하나의 단일 출시 시장으로 보기 어려운 이유가 확인된다.

##### 3. 신규 진입자·확인 필요 사항

- **확인된 신규 신호:** Memori의 2026-09-23 출시 및 기기 내 육아 예측·가족 공유 제품 설명.
- **확인된 경쟁사 변화:** Daili의 9월 다수 릴리스, FamSync의 승인형 AI·가족 운영 기능, OurFamilyWizard의 문서화된 통화 기능.
- **확인 필요:** 내부 보고서에 등장한 FamDay·TaskTroll의 실제 배포 범위, Nursery Genie의 2026년 로드맵 이행 여부, 일부 국내 앱의 최근 버전·평점·사용자 수, 과거 보고서의 시장 규모·전환율·MAU 수치. 이번 리뷰에서는 이를 사실이나 성공 지표로 사용하지 않는다.

---

#### 🧠 사업전략 전문가의 코멘트

> “시장조사 전문가님이 확인한 **승인형 입력 자동화와 가족별 권한 분리**는 ParentTodo의 방향을 좁혀 준다. 그러나 현재 ParentTodo가 증명한 것은 AI 비서가 아니라, **Guide 또는 수동 입력을 가족·아이별 Todo로 바꾸고, 유연한 시간창·리스케줄·완료·변경 이력으로 이어가는 실행 흐름**이다.”

##### 1. 경쟁사 대비 ParentTodo의 실제 위치

**현재 확인된 강점**

- Guide 선택에서 Todo 미리보기·생성으로 이어지는 구조.
- `ScheduleRule`, anchor, fuzzy window, shift/reschedule 로직을 사용하는 유연한 일정 모델.
- 가족 초대, 다자녀 Member, 가족·아이별 Todo 대상.
- Todo lifecycle, server-authoritative operation queue, actor/time audit, append-only Activity 기반.
- `en`·`ko`·`ja` String Catalog와 지역별 Guide JSON 구조.

**현재 확인된 약점**

- 현재 실제 번들 Guide는 20개이며 한국 2개, 일본 2개, 미국 16개다. 한국·일본의 임신·영아·예방접종 핵심 Guide는 현재 번들에서 확인되지 않는다.
- 사진·PDF·이메일·음성 입력, OCR, AI 추천·예측, WidgetKit·Live Activity, Apple Watch 연동, Analytics/Remote Config는 현재 소스에서 구현 완료로 확인되지 않는다.
- Android 클라이언트가 없고, 유럽 지역 Guide·언어 범위도 없다.
- Settings의 Premium·Backup은 UI 표면일 뿐, 결제·백업 기능의 출시 증거가 아니다.

따라서 ParentTodo는 기록·콘텐츠·커뮤니티·법률 증빙 앱과 정면 경쟁하기보다 **육아 실행 레이어**로 포지셔닝하는 편이 안전하다.

> “육아 정보를 가족이 실제로 나눠 할 일로 바꾸고, 일정이 바뀌어도 다시 맞춰주는 앱”

이 메시지는 현재 구현과 맞지만, “AI가 자동으로 육아를 관리한다”, “법적 증빙을 제공한다”는 약속은 현재 근거가 없다.

##### 2. 시장 우선순위에 대한 제안

이전 내부 보고서들은 한국→일본→미국 순서를 제안했다. 그러나 현재 코드와 Guide 분포를 다시 대조하면 **대중 출시 순서**와 **검증 순서**를 분리해야 한다.

1. **미국: 제한적 제품 검증의 첫 비치헤드**
   - 영어 원천 언어와 미국 Guide 16개가 있어 현재 콘텐츠 기반이 상대적으로 넓다.
   - 단, CA·NY·TX 중심이므로 미국 전체 출시로 표현할 수 없다.
   - 보육·학교·가족 일정 실행 문제에 한정한 베타로 시작하고, 공동양육 법률 도구로 포지셔닝하지 않는다.

2. **일본: 현지화 파일럿**
   - 일본어 기반과 일본 Guide 2개가 있지만, 현재 Guide가 중·고등학교 중심이며 영아·임신·예방접종 영역이 비어 있다.
   - Memori·PiyoLog·どんぐりのーと처럼 기록·음성·예측의 기대치가 높으므로, “육아 기록”이 아니라 “가족이 다음에 할 일을 놓치지 않게 하는 앱”으로 검증한다.

3. **한국: 콘텐츠·플랫폼 보강 후 확장**
   - 한국어와 출산 준비·학년 일정 Guide가 있지만, 국내 사용자의 Android 접근성을 무시한 대중 확장은 위험하다.
   - 먼저 임신·영아·행정 Guide와 가족 실행 니치를 검증하고, Android 또는 웹 접근 전략을 결정한 뒤 확장한다.

4. **유럽: 한 국가 파일럿**
   - 독일·프랑스·북유럽을 한 시장으로 묶지 않는다.
   - 언어·학교 제도·개인정보·고객지원·플랫폼 조건을 갖춘 한 국가만 선택하고, 현지 Guide가 준비되기 전에는 출시하지 않는다.

이는 시장 규모의 순위가 아니라 **현재 제품 준비도와 실패 비용을 고려한 검증 순서**다. 한국을 초기 핵심 시장으로 유지하고 싶다면 Android/웹 접근성 및 한국 Guide가 먼저 보강되어야 한다.

##### 3. 전략적 우선순위

- AI 도입보다 동기화·날짜 경계·반복 예외·리스케줄의 신뢰성을 먼저 사용자에게 보이게 한다.
- `subjectMember`와 실제 책임 Member를 분리해 담당·수락·인수인계 상태를 설계한다.
- 한국·일본 Guide를 공식 출처·검토일·지역 규칙과 함께 vertical slice로 보강한다.
- 입력 자동화는 OCR/음성 결과를 즉시 저장하지 않고 `후보 추출 → 사용자 검토·수정 → 확인 저장`으로 제한한다.
- 자체 커뮤니티나 올인원 가계 기능은 보류하고, 가족 실행과 외부 공유·인수인계에 집중한다.

---

#### 📱 모바일 앱 제품 전문가의 실행 제안

> “사업전략 전문가님의 ‘육아 실행 레이어’ 제안을 실행하려면 새 기능을 많이 추가하기보다, **기존 Todo가 가족에게 신뢰성 있게 도착하고, 누가 맡았는지 보이며, 지역 Guide에서 바로 실행되는지**를 먼저 완성해야 한다.”

##### P0 — 신뢰성·책임·지역 콘텐츠

**P0-1. 기존 동기화와 reschedule을 사용자에게 보이는 신뢰성 UX로 제품화**

현재 operation queue·expected revision·server callable·civil date·Activity 기반은 기술적 기반이다. 다음 상태를 Todo와 변경 화면에 명시한다.

- 로컬 대기 중
- 서버 확인 완료
- 재시도 필요
- 충돌 검토 필요
- 가족의 최신 변경 반영 완료

KST/JST/미국 시간대, 자정·월말·윤년·DST, fuzzy window, 반복 예외, 오프라인 재실행, 다중 기기 동시 수정을 테스트 매트릭스로 고정한다. reschedule 전에 영향을 받는 Todo 수와 범위를 보여주고, 완료·archive·restore·hard delete의 Activity actor와 before/after를 사용자에게 이해 가능한 문장으로 보여준다.

**P0-2. Member 권한과 Todo 책임을 분리**

현재 `MemberRole`은 `parent | child | extended`이고 Todo에는 subject·actor·completion 정보가 있지만, 책임 수락·인수인계 상태는 제품 표면으로 충분히 드러나지 않는다. 다음을 별도 모델로 검토한다.

- Member capability: 보기, 생성, 편집, 완료, Member 관리, Guide 관리, 내보내기.
- Todo responsibility: 미지정, 담당 지정, 수락, 완료, 인수인계 필요.
- 담당자·지정자·수락 시각·인수인계 메모.

조부모·보모·extended Member에게 active parent와 같은 쓰기 권한을 자동 부여하지 않으며, 권한 제한 이유를 UI에서 설명한다.

**P0-3. 한국·일본 Guide vertical slice**

현재 GuideLoader의 지역 필터와 localized metadata를 활용해 다음 콘텐츠를 우선 보강한다.

- 한국: 임신·출산 준비, 신생아 초기, 예방접종·영유아 행정.
- 일본: 임신·출산, 영아 검진·예방접종, 지역 행정 절차.

각 Guide 카드에 대상 지역, 아이 상태, anchor 기준, 공식 출처, 검토일을 표시한다. 의료·예방접종 항목은 자동 의료 판단이 아니라 공식 일정·행정 체크리스트로 제한하고, Guide JSON schema·localized field·ScheduleResolver 결과·onboarding 노출을 함께 검증한다.

##### P1 — 앱 밖 접점과 검토형 입력

**P1-1. WidgetKit을 먼저 도입**

Live Activity보다 WidgetKit을 먼저 도입한다.

- Small: 다음 Todo 1개 또는 overdue/reschedule 개수.
- Medium: 오늘 Todo와 담당 Member.
- Large: 오늘·이번 주 요약과 아이/Guide 필터.
- 탭하면 기존 Todo 또는 인수인계 화면으로 deep link.

Widget extension은 Firebase/Repository를 직접 호출하지 않고 App Group의 안전한 `WidgetSnapshot`만 읽는다. 로그아웃·가족 전환 시 snapshot을 삭제하고, 잠금화면에는 아이 이름·민감한 메모를 기본 노출하지 않는다.

**P1-2. 기존 Activity를 인수인계·내보내기 화면으로 확장**

새로운 임의 로그를 만들기보다 현재 `TodoActivity`의 actor, target, beforeSnapshot, afterSnapshot을 활용한다.

- 기간·아이·Guide 기준 미완료, 담당자, 최근 변경, 다음 행동 요약.
- 사용자가 선택한 범위의 Todo와 Activity를 CSV/PDF/공유 시트로 내보내기.
- 기존 50건 제한 조회와 분리된 pagination/query 경로.
- 권한 없는 Family 데이터 혼입 방지와 export Activity 기록.

**P1-3. 사진·PDF·음성은 후보 추출로만 시작**

첫 입력 자동화는 다음 경계로 제한한다.

`사진/PDF/음성 → 제목·날짜·날짜 범위·대상 Member·담당 Member 후보 → 원문 근거와 불확실성 표시 → 사용자 수정·확인 → 기존 custom Todo 저장`

날짜가 모호하면 임의의 날짜를 만들지 않고 “확인 필요”로 남긴다. 확인 전에는 Todo·Guide·Activity를 생성하지 않는다. 아동 식별 정보와 원본 미디어를 외부 AI나 Analytics payload로 보내지 않으며, 저장·보관·삭제 동의를 별도로 둔다.

**P1-4. 개인정보 최소화 Analytics 계약**

현재 Analytics는 구현 근거가 없으므로 먼저 비식별 이벤트 계약만 정의한다.

- `guide_viewed`, `guide_confirmed`
- `todo_mutation_queued`, `mutation_acknowledged`, `mutation_conflict`
- `handoff_opened`, `export_completed`
- `widget_opened`
- `suggestion_reviewed`, `suggestion_confirmed`, `suggestion_rejected`

Todo 제목, 메모, 아이 이름, Member ID, 원문 미디어는 보내지 않는다. 실제 SDK·Remote Config 도입은 개인정보·동의·kill switch를 검토한 뒤 결정한다.

##### P2 — 설명 가능한 추천과 Live Activity

결정론적 `PromotionEngine`·`TrackClassifier` 결과를 기준선으로 삼고, 완료·미룸·인수인계 패턴에서 다음 행동 후보를 제안한다. 추천 이유와 근거를 보여주며, 사용자 확인 전에는 Todo 상태를 바꾸지 않는다.

Live Activity는 WidgetKit과 동기화 품질이 확인된 뒤 exact-day 단일 Todo처럼 지속 이벤트가 분명한 대상에만 적용한다. 장기 fuzzy window, Guide chain 전체, 의료·아동 민감 상태는 초기 대상에서 제외한다.

##### UX/UI 및 아키텍처 원칙

- Home의 `Rescheduled / Today / Tomorrow / This Week` 구조는 유지하되, precision과 sync 상태를 혼동 없이 표시한다.
- 색상만으로 상태를 표현하지 않고 텍스트·아이콘·VoiceOver label을 함께 제공한다.
- 완료율 경쟁이나 부모별 점수보다 담당·수락·인수인계·다음 행동을 보여준다.
- Models는 Firebase-free, View/ViewModel은 Repository 직접 생성 금지, 변경은 기존 callable/operation ABI와 Activity를 따른다.
- 신규 domain 모델은 `TodoResponsibility`, `HandoffProjection`, `CaptureDraft`, `SuggestionCandidate`, `WidgetSnapshot`, `ExportQuery`처럼 역할을 분리한다.
- 모든 신규 기능은 오프라인·재실행·복구, 동시 수정, 날짜 경계, 현지화·접근성, 권한 거부, idempotency, 개인정보 마스킹을 공통 테스트한다.

##### 추천 액션 아이템 Top 3

1. **P0 신뢰성·책임 계약과 측정 기준 확정**
   - sync 상태, 충돌, Member capability, Todo responsibility, Activity 표현을 먼저 확정.
   - 완료 기준: 확인 전 저장·중복 생성·데이터 유실이 재현되지 않고 서버 권한과 UI 권한이 일치.

2. **한국·일본 Guide vertical slice 출시**
   - 임신·영아·예방접종·행정 Guide를 공식 출처와 검토일을 포함해 JSON→선택→Todo 생성→일정 계산까지 연결.
   - 완료 기준: 지역·아이 상태에 맞는 Guide가 노출되고 생성 Todo의 날짜·언어·출처가 QA 통과.

3. **WidgetKit + 검토형 입력 자동화 파일럿**
   - WidgetKit snapshot/deep link를 먼저 만들고, 사진·PDF·음성 후보 추출은 사용자 확인 후 저장하는 한 경로로 제한.
   - 완료 기준: stale·로그아웃·가족 전환을 안전하게 처리하고, 확인 전 Todo/Activity가 생성되지 않음.

---

#### 🔄 종합 토론 및 결론

##### 세 전문가의 의견이 일치한 부분

1. **ParentTodo의 차별화 방향은 육아 기록량이 아니라 실행 신뢰성이다.** 현재 앱은 Guide→Todo→유연한 시간창→완료·변경 이력의 구조를 갖고 있으므로, 기록·콘텐츠·커머스와 기능 수로 경쟁하지 않는다.
2. **승인형 자동화가 기본값이어야 한다.** 사진·PDF·음성·AI가 날짜나 Member를 추정하더라도 `추출→검토→확인 저장`을 거치며, 의료·예방접종 정보는 자동 판단으로 확장하지 않는다.
3. **기존 구현을 먼저 제품화해야 한다.** 가족 초대, Guide/Todo 생성, fuzzy window/reschedule, lifecycle, Activity, briefing 알림은 새 기능 목록이 아니라 출시 품질 게이트다.
4. **현재 콘텐츠 공백이 기능 공백보다 크다.** 실제 Guide 20개 중 한국 2개·일본 2개·미국 16개이며, 한국·일본의 임신·영아·예방접종 Guide가 현재 번들에서 확인되지 않는다.
5. **개인정보와 권한은 경쟁력이 될 수 있지만, 구현 전에는 약속이 아니다.** 현재 audit·operation·Member 구조는 기반이지, 완성된 공동양육 증빙·AI 개인정보 보호 제품의 증거가 아니다.

##### 이견이 있었던 부분과 조율

- **시장 진입 순서**
  - 과거 내부 보고서는 한국→일본→미국을 추천했다. 한국어·일본어 준비도와 초기 피드백 속도를 근거로 한 판단이었다.
  - 사업전략 전문가는 현재 미국 Guide 16개와 영어 원천 언어를 근거로 미국 제한 베타를 먼저 제안했다. 반면 한국은 Android 미지원과 콘텐츠 공백이 크다.
  - **조율 결론:** 대중 론칭 순위를 단정하지 않고, 미국의 제한적 콘텐츠·가족 실행 베타를 첫 검증으로 삼는다. 이후 일본 현지화 파일럿, 한국 콘텐츠·플랫폼 보강 후 확장, 유럽 단일 국가 파일럿 순으로 단계 게이트를 둔다. 한국을 먼저 선택할 경우 Android/웹 접근 전략과 핵심 Guide 보강을 선행 조건으로 둔다.

- **AI 도입 시점**
  - 시장조사 전문가는 승인형 AI·예측이 경쟁 기준선이 되고 있다고 보았다.
  - 제품 전문가는 AI 챗봇보다 동기화·날짜·권한 신뢰성을 먼저 완성해야 한다고 보았다.
  - **조율 결론:** P0에는 생성형 AI가 아니라 비식별 Analytics와 결정론적 검증·추천 기준선을 둔다. P1에서 검토형 OCR/음성 후보 추출을 실험하고, 품질·개인정보가 확인된 뒤 예측·추천을 P2로 확장한다.

- **위젯과 입력 자동화의 우선순위**
  - 시장 측면에서는 사진 입력과 위젯이 모두 반복되지만, 둘을 동시에 큰 범위로 만들면 동기화·권한·개인정보 위험이 커진다.
  - **조율 결론:** WidgetKit으로 앱 밖 확인을 먼저 제한적으로 제공하고, 입력 자동화는 하나의 사진/PDF/음성 경로를 검토형 draft로만 실험한다. Live Activity·웨어러블·외부 AI는 후순위다.

##### 최종 통합 추천 사항 — Top 3 액션 아이템

1. **가족 실행의 신뢰성·책임 모델을 출시 기준으로 확정**
   - sync/충돌/재시도 상태, 날짜 경계, Member capability, Todo responsibility, 인수인계, Activity 표시를 하나의 제품 계약으로 정리한다.
   - 초대→Guide 선택→첫 Todo 생성→가족 공동 완료→변경·재조정의 전체 흐름을 계측하고 에뮬레이터·다중 기기·오프라인으로 검증한다.

2. **지역 Guide로 미국 제한 베타와 일본·한국 확장의 기반을 만든다**
   - 미국은 현재 16개 Guide의 범위 안에서 제한적으로 검증한다.
   - 일본·한국은 임신·영아·예방접종·행정 Guide를 공식 출처·검토일과 함께 보강한다.
   - 국가별 플랫폼(Android/웹), 날짜·학교 제도, 권한·알림 문구를 별도 출시 게이트로 관리한다.

3. **WidgetKit과 검토형 입력 자동화를 작은 수직 흐름으로 검증**
   - WidgetKit snapshot→deep link→기존 Todo 화면을 먼저 연결한다.
   - 사진/PDF/음성 후보는 원문 근거·confidence·수정 화면을 거쳐 사용자가 확인한 경우에만 custom Todo operation으로 저장한다.
   - 확인률·수정률·거절률·잘못된 날짜 사례와 stale snapshot·sync conflict를 함께 측정한다.

##### 최종 결론

지난 한 달의 시장은 “육아 데이터를 더 많이 기록하는 앱”보다 **가족이 받은 정보를 실행 가능한 다음 행동으로 바꾸고, 그 과정의 책임과 변경을 신뢰성 있게 남기는 앱**으로 이동하고 있다. ParentTodo는 현재 이 시장의 모든 기능을 갖춘 상태가 아니다. 그러나 Guide·Member·Todo·fuzzy window·reschedule·Activity·server-authoritative operation이라는 실행 중심 골격은 확인된다.

따라서 다음 단계의 핵심은 AI나 올인원 확장이 아니다. **이미 구현된 가족 실행 흐름의 신뢰성을 사용자가 볼 수 있게 만들고, 지역 Guide를 보강하며, 승인형 자동화와 WidgetKit을 작은 범위에서 검증하는 것**이다. 이 순서를 지키면 ParentTodo는 기록 앱이나 범용 가족 캘린더를 복제하지 않고 “육아의 복잡한 요구를 가족의 다음 행동으로 바꾸는 실행 레이어”로 차별화할 수 있다.

---

### 참고한 현재 저장소 근거

- `AGENTS.md`, `docs/AGENTS.md`, `docs/INDEX.md`
- `docs/policies/product/service-overview.md`
- `docs/policies/architecture/software-architecture.md`
- `docs/policies/domain/firestore-data-model-contract.md`
- `docs/policies/localization/i18n-implementation-adr.md`
- `docs/research/product/growth-stack-research.md`
- `parentodo-ios/project.yml`
- `parentodo-ios/Parentodo/Sources/App/ParentodoApp.swift`
- `parentodo-ios/Parentodo/Sources/Models/KoreanTemplates.swift`, `ScheduleRule.swift`, `ScheduleResolver.swift`, `FamilyDataStore*`, `TodoMutationOperation*`
- `parentodo-ios/Parentodo/Sources/Repositories/*`
- `parentodo-ios/Parentodo/Sources/Views/Main/*`, `Contents/*`, `Onboarding/*`, `Setting/*`

*이 문서의 시장 사실은 각 링크의 공개 설명과 개발사 공개 주장에 근거한다. 공개 설명은 실제 사용 가능 범위·성능·시장 점유율을 보증하지 않으며, 확인하지 못한 내부 보고서 주장은 별도로 확인 필요로 남겼다.*
