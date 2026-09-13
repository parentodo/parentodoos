> **문서 분류: 구현 계획**
> **상태**: 구현 동반 QA 문서
> 구현·QA 계약이 바뀌면 `docs/policies/localization/`의 결정 문서와 함께 갱신한다.

# Parentodo i18n Figma 핸드오프와 QA 매트릭스

날짜: 2026-06-04
상태: 구현 동반 문서
관련 문서: `docs/policies/localization/i18n-implementation-adr.md`, `docs/research/localization/i18n-figma-workflow-research-ko.md`

## 원천 소스

- 출시 앱 문자열은 `parentodo-ios/Parentodo/Resources/Localizable.xcstrings`에 둔다.
- Figma는 같은 의미 기반 키를 디자인 미리보기와 리뷰에 사용하지만, 런타임 문구의 소유자는 아니다.
- Guide 콘텐츠는 별도 생명주기를 가진다. 번들 Guide JSON은 표시 전용 `localized_title`, `localized_subtitle`, `items[].localized_title` 맵을 가질 수 있다.

## 키 네이밍 계약

영문 문구 자체가 아니라 안정적인 점(`.`) 네임스페이스 키를 사용한다.

| 네임스페이스 | 소유 영역 | 예시 |
| --- | --- | --- |
| `app.*` | 공통 앱 쉘 | `app.action.cancel`, `app.name` |
| `tab.*` | 내비게이션 | `tab.home`, `tab.guides` |
| `home.*` | Todo 홈 화면 | `home.title`, `home.toast.undo` |
| `auth.*` | 로그인 | `auth.google.sign_in` |
| `activity.*` | 활동 피드 | `activity.title`, `activity.filter.done` |
| `content.*` | Guide 탐색 크롬 | `content.guides.title` |
| `schedule.*` | 일정 편집 | `schedule.mode.with_chain` |
| `notification.*` | 푸시 액션 라벨 | `notification.action.done` |
| `time.category.*` | 시간 버킷 | `time.category.today` |

## Figma 구성 권장안

권장 페이지/모드:

1. `Copy / Keys`: 의미 키, 영어, 한국어, 일본어, 상태, 화면 캡처를 함께 둔 표.
2. `Screens / EN`: 영어 원천 레이아웃.
3. `Screens / KO`: 같은 컴포넌트 구조로 한국어 미리보기.
4. `Screens / JA`: 같은 컴포넌트 구조로 일본어 미리보기.
5. `Screens / Pseudo-long`: 오버플로 검토용 수동 장문/가상 장문 변형.

권장 레이어 주석:

```text
Text layer name: home.title
Visible text: All Todos / 전체 할 일 / すべてのTodo
Notes: String Catalog key home.title
```

운영 규칙:

- 문구가 바뀌어도 컴포넌트 이름은 안정적으로 유지한다.
- `%@`, `%d`, 날짜, Todo 제목 같은 placeholder는 토큰으로 검토한다.
- 복수형, 성별, 격, 어순 처리가 필요한 문구는 Figma 정적 문자열로 고정하기 전에 표시한다.

## Guide 콘텐츠 핸드오프

Guide JSON 표시 맵은 로케일 식별자를 사용한다.

```json
{
  "title": "Birth preparation",
  "localized_title": {
    "en": "Birth preparation",
    "ko": "출산 준비",
    "ja": "出産準備"
  },
  "items": [
    {
      "id": "hospital-bag",
      "title": "Pack hospital bag",
      "localized_title": {
        "en": "Pack hospital bag",
        "ko": "출산 가방 챙기기",
        "ja": "入院バッグを準備する"
      }
    }
  ]
}
```

표시 전용 번역 작업에서 변경하면 안 되는 필드:

- `id`
- `items[].id`
- `schedule_rule`
- `sort_order`
- `task_type`
- `guide_version`

## QA 매트릭스

| 영역 | EN | KO | JA | Pseudo-long |
| --- | --- | --- | --- | --- |
| Start/Login | 태그라인과 버튼이 정상 줄바꿈된다 | 한국어 태그라인과 버튼이 맞는다 | 일본어 태그라인과 버튼이 맞는다 | 긴 이메일/상태 문구가 잘리지 않는다 |
| Main tabs | 모든 라벨이 보인다 | 한국어 탭 라벨이 보인다 | 일본어 탭 라벨이 보인다 | 탭 라벨이 아이콘과 겹치지 않는다 |
| Home header/filter | 헤더, Clear/Filter 라벨이 보인다 | 한국어 헤더/액션이 보인다 | 일본어 헤더/액션이 보인다 | 헤더 버튼 터치 영역이 유지된다 |
| Todo rows/toast | 제목, 완료 토스트, Undo 액션이 읽힌다 | 한국어 액션/표시가 읽힌다 | 일본어 액션/표시가 읽힌다 | 두 줄 Todo 제목과 토스트 제목이 넘치지 않는다 |
| Schedule editor | Stepper, 모드, 확인 문구가 맞는다 | 한국어 모드/확인 문구가 맞는다 | 일본어 모드/확인 문구가 맞는다 | 긴 이동 확인 문구가 줄바꿈 또는 스크롤된다 |
| Activity Feed | 필터와 빈 상태가 영어로 표시된다 | 필터와 빈 상태가 한국어로 표시된다 | 필터와 빈 상태가 일본어로 표시된다 | 긴 활동 제목이 리스트에서 잘리지 않는다 |
| Guide browser | Guide 제목/설명/항목 fallback이 동작한다 | localized Guide 메타데이터가 한국어로 표시된다 | localized Guide 메타데이터가 일본어로 표시된다 | 긴 Guide 제목이 카드/상세에서 줄바꿈된다 |
| Settings | 가족/Guide/백업/로그아웃 액션이 보인다 | 주요 설정 액션이 한국어로 표시된다 | 주요 설정 액션이 일본어로 표시된다 | 삭제 경고와 초대 문구가 줄바꿈된다 |
| Notifications | 액션이 로컬라이즈된다 | 한국어 액션이 표시된다 | 일본어 액션이 표시된다 | 짧은 액션 라벨을 유지한다 |
| Accessibility | 이전된 VoiceOver 라벨이 로컬라이즈된다 | 한국어 VoiceOver 라벨이 로컬라이즈된다 | 일본어 VoiceOver 라벨이 로컬라이즈된다 | 동적 제목 placeholder가 의미 있게 읽힌다 |

## 향후 TMS 경로

저장소 기반 EN/KO/JA 워크플로가 안정화된 뒤에만 Lokalise/Phrase/Crowdin 도입을 검토한다. 미래 TMS는 `Localizable.xcstrings`를 수정하는 pull request 흐름으로 동기화되어야 하며, CI/빌드 검증이 최종 릴리스 게이트로 남아야 한다.
