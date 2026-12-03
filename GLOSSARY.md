# Parentodo 용어집

부모를 위한 육아 Todo 앱 Parentodo와, 그 콘텐츠를 운영하는 Parentodo Admin에서 쓰는 도메인 용어. 코드, UI, 문서, 이슈에서 같은 말을 쓴다.

v1은 Guide 화면과 진입점 없이 첫 출시하는 버전을 뜻한다. Guide 기능은 v1에서 보류(parked) 상태다. 엔진, 번들, 서버, Rules는 바이너리에 남고 화면과 진입점만 없다.

## 앱 도메인

**Guide**:
육아 일정 가이드. 특정 상황(출산 준비, 입학 등)에서 해야 할 항목과 각 항목의 일정 규칙을 묶은 것이다. 번들 JSON 20개로 제공되고, 가족이 구독하면 아이별 Guide Todo가 만들어진다. v1에서는 보류(parked) 상태라 Guide 화면과 진입점이 없고, 새 가족은 Guide를 선택하거나 구독할 수 없다.
_Avoid_: template, todoSet, set

**GuideSubscription**:
가족 구성원이 Guide 하나를 구독한 기록. `family/{familyId}/guideSubscriptions/{guideId}__{memberId}` 문서에 `active`, `unsubscribed_at`, `pending_*` 필드를 둔다. v1에서는 신규 구독을 만드는 UI, 온보딩, App Intent 경로가 없다. 기존 구독 문서는 리스너, Todo 투영, 연쇄 이동을 위해 계속 읽힌다.

**GuideTodo**:
Guide 항목에서 만들어진 Todo. `guideId`, `sourceGuideItemId`, `subscriptionId`, `anchorRef`, `scheduleRule`, `taskType` 등 Guide 필드를 가진다. v1에서는 새 Guide Todo를 만들 수 없다. 이미 있는 Guide Todo는 해지 전까지 번들 제목, 연쇄 이동, anchor 복원, Track 1 알림이 그대로 동작한다.

**Todo**:
한 가족에게 할당된 개별 할 일. Guide 항목에서 만들어지거나 사용자가 직접 만든다.

**Member**:
가족 구성원(부모 또는 아이).
_Avoid_: assignee

## 콘텐츠 운영

**Parentodo Admin**:
Parentodo 운영자와 외부 협력자가 쓰는 내부 운영 툴. 사람이 웹 UI로 작업하고, AI는 그 안의 기능(Guide 초안 작성, 점검, 초벌 번역)으로 돕는다.
_Avoid_: 백오피스, CMS

**콘텐츠 운영**:
Parentodo Admin의 한 섹션. Guide의 추가, 검수, 업그레이드, 배포와 번역 검수를 다룬다.

**Guide 버전**:
특정 시점에 확정된 Guide 구조(항목, 일정 규칙)의 스냅샷. 게시되는 단위다. 문구는 Guide 버전을 새로 만들지 않고 고쳐서 문구 반영으로 내보낸다.

**Guide 업그레이드**:
Guide의 구조(항목, 일정 규칙)를 바꿔 새 Guide 버전을 만드는 것. 문구만 고치는 것은 Guide 업그레이드가 아니라 문구 반영으로 나간다.
_Avoid_: Guide 수정, Guide 갱신

**Todo 마이그레이션**:
이미 Guide를 선택해 Todo를 받은 가족의 Todo를, 그 Guide의 새 Guide 버전에 맞추는 것.
_Avoid_: Guide 마이그레이션

**문구**:
번역할 수 있는 텍스트 필드 하나. Guide의 제목, 부제, 항목 제목과 앱 문자열(화면, 권한 안내, Siri, 알림) 하나가 각각 문구다. 원문은 영어로 쓴다.
_Avoid_: 텍스트, 키

**번역**:
한 언어로 된 문구의 텍스트. 미번역, AI 초벌, 검수됨, 재검수 필요 중 한 상태를 가진다. AI 초벌에는 사유와 함께 어색함 표시가 붙을 수 있다.

**재검수 필요**:
원문이 바뀌어 다시 검수해야 하는 번역의 상태. 원문이 바뀌면 그 문구의 모든 언어 번역(영어 포함)이 이 상태가 된다. 다시 반영되기 전까지 사용자는 이전에 반영된 번역을 본다.

**문구 반영**:
검수된 Guide 번역을 한 Guide와 한 언어 단위로 사용자에게 내보내는 것. 앱 문자열은 문구 반영이 아니라 앱 릴리스로 나간다.

## 역할

**관리자**:
콘텐츠 담당자가 하는 모든 일에 더해, 사람을 초대하고 역할을 부여하거나 회수하는 우리 팀 구성원.

**콘텐츠 담당자**:
Parentodo Admin의 콘텐츠 운영 섹션에서 Guide를 만들고 업그레이드하고, Guide 내용과 문구를 검수하고, Guide를 게시하고 문구 반영을 하는 사람. 내부 인력일 수도, 외부 인력(언어 전문가 등)일 수도 있다. 언어나 Guide별로 권한 범위를 나누지 않는다.
_Avoid_: 가이드 작성자, 가이드 내용 검수자, 번역가
