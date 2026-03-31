# Parentodo 데이터 모델

> Seed: [`docs/seed-firestore-data-model.yaml`](seed-firestore-data-model.yaml) 기반
> 최종 업데이트: 2026-03-28 (인터뷰 13개 결정사항 반영)

## ER 다이어그램

```mermaid
erDiagram
    users ||..|| family : "소속 (MVP 1:1)"
    users ||..|| members : "linked_member_id"
    family ||--o{ members : "has"

    invites }o--|| family : "family_id (MVP 이후)"

    users {
      doc_id string
      attConsentStatus string
      created_at datetime
      email string
      family_id string
      lastLoginCity string
      lastLoginCountry string
      lastLoginDate datetime
      locale string
      member_id string
      onboarded bool
      signUpDate datetime
      uid string        
      updated_at datetime
    }

    family {
      doc_id string
      created_at datetime
      created_by string "user_doc_id"
      updated_At datetime
      user_ids string[]
    }

    members {
      doc_id string
      birth_date datetime
      created_at datetime
      gender string
      name string
      role string "parent/child/mom/dad"
      birth_date date
      marriage_date date
      updated_at datetime
      user_id string "parent만 user_id 있음"
    }

    invites {
      doc_id string "자동 생성"
      created_at datetime
      created_by string "user_doc_id"
      expires_at datetime
      family_id string
      short_code string "6digit num"
      token string
      updated_at datetime
      userd bool
      used_by string "user_doc_id"
    }    

    todo_templates {
      doc_id string "자동 생성"
      template_theme string "산전검진 스케줄|출산준비|육아용품 .."
      country string "en,ko,jp,..."
      template_theme_desc string "산전검진은..|출산은..|육아용품은..."
      template_name string "일본산전검진|한국산전검진|미국산전검진"
      anchor_date_type string "출생일 | 생일 | 기타"
      anchor_year int
      anchor_month int
      anchor_week int
      anchor_day int
    }

    todo_items {
      doc_id string
      ord int
      name string "임신신고 제출과 모자건강수첩 수령|en|jp"
      image_link string
      desc string "임신이 확인되면 시구정촌 보건과에서..|en|jp"
      interval_from_anchor_date string "-34w|+2w|..."
    }

    todo_items }| -- || todo_templates : "subcollection" 

    todo_templates ||..|{ assigned_todo_templates : "template_id"
    members ||..|{ assigned_todo_templates : "member_id"

    assigned_todo_templates {
      template_id string
      member_id string
      anchor_date date "템플릿 할당되면서 계산된 기준일"
    }

    assigned_todo_templates ||..|{ assigned_todo_items : ""
    assigned_todo_items {
      ord int
      name string
      desc string
      todo_start_date date "이항목 처리기한 시작일"
      todo_end_date date "이항목 처리기한 종료일"
      _위_두날짜와_오늘날짜_비교해서_fuzzydate표시_ string "이번주,다음주,다음달,etc"
      push_schedule date "푸시스케줄"
      done bool "완료여부"
      chunk_id int
    }
```

## Firestore 컬렉션 구조

```text
firestore-root/
├── users/{userId}                              ← 최상위 (인증/계정)
├── families/{familyId}                         ← 최상위 (가족 루트)
│   ├── familyMembers/{memberId}                ← 서브컬렉션
│   ├── todoSets/{setId}                        ← 서브컬렉션
│   └── todos/{todoId}                          ← 서브컬렉션 (플랫)
└── invites/{inviteId}                          ← 최상위 (MVP 이후)
```

### 설계 원칙

- **플랫 컬렉션**: todos는 `families/{fid}/todos`에 플랫하게 저장. Collection Group Query 불필요
- **커스텀 + 템플릿 통합**: 모든 TODO가 같은 컬렉션. `set_id == null`이면 커스텀
- **템플릿 컨텐츠 분리**: Firestore에 저장하지 않음. 앱 번들(JSON)에서 로드

---

## 컬렉션별 상세

### `users/{userId}`

Firebase Auth UID를 문서 ID로 사용.

| 필드 | 타입 | 설명 |
|------|------|------|
| `user_id` | string | Firebase Auth UID (= 문서 ID) |
| `email` | string | 로그인 이메일 (raw 또는 privaterelay) |
| `original_email_hash` | string | 원본 이메일의 SHA256 해시 |
| `family_id` | string | 소속 가족 ID (MVP: 1개, 향후 배열 확장 가능) |
| `linked_member_id` | string | 연결된 FAMILY_MEMBER의 ID |
| `att_consent_status` | boolean | ATT 동의 상태 |
| `locale` | string | 사용자 언어 설정 (`ja` / `ko` / `en`) |
| `last_login_at` | timestamp | 마지막 로그인 시각 |
| `lastLoginCity` | string | 마지막 로그인 도시 (예: Laguna Beach) |
| `lastLoginCountry` | string | 마지막 로그인 국가 (예: United States) |
| `created_at` | timestamp | 계정 생성일 |

### `families/{familyId}`

모든 TODO와 구성원의 루트 문서.

| 필드 | 타입 | 설명 |
|------|------|------|
| `family_id` | string | Firestore 자동 생성 ID (= 문서 ID) |
| `created_by` | string | 가족을 생성한 user_id |
| `created_at` | timestamp | 가족 생성일 |

### `families/{familyId}/familyMembers/{memberId}`

가족 구성원. 아이(child)는 USER 없이 존재 가능.

| 필드 | 타입 | Nullable | 설명 |
|------|------|----------|------|
| `member_id` | string | | Firestore 자동 생성 ID |
| `name` | string | | 구성원 이름 (예: ゆう, ママ) |
| `gender` | string | | 성별 |
| `role` | string | | `child` \| `parent` |
| `birth_date` | timestamp | ✓ | 출생일 (출생한 아이) |
| `due_date` | timestamp | ✓ | 출산예정일 (태아) |
| `avatar_url` | string | ✓ | 프로필 이미지 URL |
| `sort_order` | number | | 표시 순서 |
| `created_at` | timestamp | | 생성일 |

> **birth_date vs due_date**: 태아는 `due_date`만, 출생 후에는 `birth_date`로 전환.
> 템플릿의 `anchor_type`이 어떤 필드를 참조할지 결정.

### `families/{familyId}/todoSets/{setId}`

템플릿 세트 인스턴스. 온보딩 또는 컨텐츠 화면에서 세트 선택 시 생성.

| 필드 | 타입 | 설명 |
|------|------|------|
| `set_id` | string | Firestore 자동 생성 ID |
| `template_set_id` | string | 앱 번들 내 템플릿 세트 식별자 (예: `11_vaccinations`) |
| `anchor_type` | string | 기준일 타입: `birth_date` \| `due_date` |
| `assigned_member_ids` | array\<string\> | 할당된 가족 구성원 ID 배열 |
| `created_at` | timestamp | 세트 추가일 |

> **세트 삭제**: `families/{fid}/todos where set_id == setId` → WriteBatch 일괄 삭제.

### `families/{familyId}/todos/{todoId}`

개별 할일 아이템. **템플릿 TODO와 커스텀 TODO 모두** 이 컬렉션에 저장.

| 필드 | 타입 | Nullable | 설명 |
|------|------|----------|------|
| `todo_id` | string | | Firestore 자동 생성 ID |
| `set_id` | string | ✓ | 소속 TodoSet ID (커스텀 = `null`) |
| `template_item_id` | string | ✓ | 앱 번들 내 템플릿 아이템 식별자 (커스텀 = `null`) |
| `title` | string | ✓ | 할일 제목 (커스텀만. 템플릿은 앱 번들에서 로드) |
| `assigned_member_id` | string | | 담당 가족 구성원 ID |
| `schedule` | object | | 일정 정보 (아래 상세) |
| `status` | string | | `open` \| `done` \| `deleted` |
| `completed_at` | timestamp | ✓ | 완료 시각 |
| `deleted_at` | timestamp | ✓ | 삭제 시각 (soft delete) |
| `created_at` | timestamp | | 생성일 |
| `updated_at` | timestamp | | 최종 수정일 |

#### `schedule` 객체 구조

모호한 일정(fuzzy)과 정확한 날짜(precise)를 **동일한 구조**로 처리:

```json
{
  "kind": "fuzzy",
  "precision": "week",
  "window_start_at": "2026-03-23T00:00:00+09:00",
  "window_end_at": "2026-03-29T23:59:59+09:00",
  "due_at": "2026-03-29T23:59:59+09:00",
  "notify_at": "2026-03-23T09:00:00+09:00",
  "timezone": "Asia/Tokyo"
}
```

| 필드 | 타입 | Nullable | 설명 |
|------|------|----------|------|
| `kind` | string | | `fuzzy` (모호한 일정) \| `precise` (정확한 날짜) |
| `precision` | string | | `day` \| `week` \| `month` \| `year` \| `future` |
| `window_start_at` | timestamp | | 기간 시작 |
| `window_end_at` | timestamp | | 기간 끝 |
| `due_at` | timestamp | | 마감일 (= `window_end_at`). 쿼리 인덱스 키 |
| `notify_at` | timestamp | ✓ | 로컬 푸시 알림 시각 |
| `timezone` | string | | 타임존 (예: `Asia/Tokyo`) |

> **핵심 설계**: "이번 주" 같은 모호한 일정은 생성 시점에 **절대 날짜 범위로 변환**하여 저장.
> 기한 초과 감지: `due_at < now && status == 'open'` → 자동으로 "리스케" 카테고리.

#### 미래 확장 필드 (MVP에서 미구현)

| 필드 | 타입 | Issue |
|------|------|-------|
| `recurrence` | object | [#37](https://github.com/parentodo/parentodoos/issues/37) 반복 TODO |
| `memo` | string | [#38](https://github.com/parentodo/parentodoos/issues/38) 메모 첨부 |
| `photo_urls` | array\<string\> | [#39](https://github.com/parentodo/parentodoos/issues/39) 사진 첨부 |
| `reminder` | object | [#40](https://github.com/parentodo/parentodoos/issues/40) 커스텀 리마인더 |

### `invites/{inviteId}` (MVP 이후)

가족 초대 링크. → [#41](https://github.com/parentodo/parentodoos/issues/41)

| 필드 | 타입 | Nullable | 설명 |
|------|------|----------|------|
| `invite_id` | string | | Firestore 자동 생성 ID |
| `family_id` | string | | 초대 대상 가족 ID |
| `created_by` | string | | 초대를 생성한 user_id |
| `invite_code` | string | | 고유 초대 코드 (딥링크용) |
| `status` | string | | `pending` \| `accepted` \| `expired` |
| `accepted_by` | string | ✓ | 수락한 user_id |
| `expires_at` | timestamp | | 만료 시각 |
| `created_at` | timestamp | | 생성일 |

---

## 앱 번들 템플릿 구조 (Firestore 아님)

템플릿 컨텐츠는 앱 번들에 JSON으로 포함. Locale별 디렉토리:

```text
Resources/templates/{locale}/{set_id}.json
  예: Resources/templates/ko/11_vaccinations.json
```

### TemplateSet

```json
{
  "set_id": "11_vaccinations",
  "name": "예방접종",
  "description": "아기를 질병에서 보호하기 위한 예방접종 스케줄...",
  "image_name": "vaccinations_thumbnail",
  "anchor_type": "birth_date",
  "items": [ ... ]
}
```

### TemplateItem

```json
{
  "item_id": "11_vaccinations_01",
  "theme": "Vaccinations",
  "name": "B형간염 1차",
  "description": "출생 직후 접종. 간경변과 간암을 예방...",
  "image_url": null,
  "offset": { "value": 0, "unit": "weeks" }
}
```

| `offset.unit` | 예시 | 설명 |
|----------------|------|------|
| `days` | `+14 days` | 기준일로부터 N일 |
| `weeks` | `-40 weeks` | 기준일로부터 N주 (음수 = 이전) |
| `months` | `+2 months` | 기준일로부터 N개월 |
| `years` | `+6 years` | 기준일로부터 N년 |

### 세트별 anchor_type 매핑

| 템플릿 세트 | anchor_type | 기준일 의미 |
|-------------|-------------|-------------|
| 00_baby-supplies | `due_date` | 출산예정일 |
| 01_prenatal-checkup | `due_date` | 출산예정일 |
| 02_birth-preparation | `due_date` | 출산예정일 |
| 03_depression-management | `due_date` | 출산예정일 |
| 04_breastfeeding | `birth_date` | 출생일 |
| 05_government-procedures | `birth_date` | 출생일 |
| 06~09_postpartum-recovery | `birth_date` | 출생일 |
| 10_child-milestones | `birth_date` | 출생일 |
| 11_vaccinations | `birth_date` | 출생일 |
| 12_growth-development | `birth_date` | 출생일 |
| 13~16_baby-food | `birth_date` | 출생일 |
| 17_daycare | `birth_date` | 출생일 |
| 18_elementary-enrollment | `birth_date` | 출생일 |
| 19_elementary-events | `birth_date` | 출생일 |

---

## 핵심 쿼리 패턴

### 메인 화면 — 열린 TODO 전체

```swift
db.collection("families/\(familyId)/todos")
  .whereField("status", isEqualTo: "open")
  .order(by: "schedule.due_at")
  .limit(to: 100)
```

> 클라이언트에서 `due_at` 기준으로 시간 버킷 분류:
> reschedule / today / tomorrow / this_week / next_week / this_month / next_month / this_year / future

### 구성원별 필터

```swift
db.collection("families/\(familyId)/todos")
  .whereField("status", isEqualTo: "open")
  .whereField("assigned_member_id", isEqualTo: memberId)
  .order(by: "schedule.due_at")
```

### 완료된 TODO (복원/삭제용)

```swift
db.collection("families/\(familyId)/todos")
  .whereField("status", isEqualTo: "done")
  .order(by: "completed_at", descending: true)
  .limit(to: 50)
```

### 세트 삭제 시 일괄 조회

```swift
db.collection("families/\(familyId)/todos")
  .whereField("set_id", isEqualTo: setId)
// → WriteBatch로 일괄 삭제
```

---

## Firestore 복합 인덱스

| 컬렉션 | 필드 | 용도 |
|--------|------|------|
| `families/{fid}/todos` | `status` ASC, `schedule.due_at` ASC | 메인 화면 |
| `families/{fid}/todos` | `status` ASC, `assigned_member_id` ASC, `schedule.due_at` ASC | 구성원 필터 |
| `families/{fid}/todos` | `set_id` ASC, `status` ASC | 세트 삭제 |

---

## 템플릿 → TODO 생성 흐름

```text
1. 유저가 온보딩에서 "예방접종" 세트 선택
2. "첫째", "둘째"를 세트에 할당
3. 시스템 처리:
   a. TodoSet 문서 생성 (template_set_id: "11_vaccinations", assigned_member_ids: [첫째, 둘째])
   b. 앱 번들에서 11_vaccinations.json 로드 (35개 아이템)
   c. 첫째의 birth_date 기준으로 35개 TODO 생성 (각 아이템 × offset → schedule 계산)
   d. 둘째의 birth_date 기준으로 35개 TODO 생성 (항목 복제)
   e. 총 70개 TODO 문서를 WriteBatch로 일괄 생성
```

---

## 주요 설계 결정 (인터뷰 기록)

| # | 결정사항 | 선택 |
|---|---------|------|
| Q1 | 템플릿→TODO 구조 | CSV 행마다 **개별 TODO 생성** |
| Q2 | 멀티 자녀 | 하나의 세트, 멀티 할당 → **아이별 항목 복제** |
| Q3 | 기준일 | 세트별 **고정 anchor_type** (birth_date \| due_date) |
| Q4 | 컨텐츠 저장 | **앱 번들** (Firestore에 저장 안 함) |
| Q5 | 모호한 일정 | 생성 시점에 **절대 기간 범위로 변환** |
| Q6 | 태아 프로필 | birth_date + due_date **별도 필드** |
| Q7 | 컬렉션 구조 | **플랫 컬렉션** (todos + todoSets 별도) |
| Q8 | 상태 관리 | **3상태** soft delete (open / done / deleted) |
| Q9 | MVP 범위 | 반복/메모/사진/리마인더 → 나중에 |
| Q10 | 가족 초대 | **링크 공유** 방식, 나중에 |
| Q11 | User↔Member | USER → FAMILY_MEMBER **연결** |
| Q12 | 로컬라이징 | **template_item_id 참조**, 앱 번들 로드 |
| Q13 | 멀티 가족 | MVP **1:1**, 확장 가능 설계 |
| Q14 | 부모 birth_date | 명시적 **null** 저장 |
| Q15 | 로그인 도시 수집 | **IP geolocation** (freeipapi.com), 별도 GeoRepository |
