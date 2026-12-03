# Guide

**Kind:** Model
**Source:** parentodo-ios/Parentodo/Sources/Models/KoreanTemplates.swift

> **v1 보류 (2026-12-03):** Guide는 v1에서 보류(parked) 상태다. 엔진, 데이터, 형식 모델은 유지되고 Guide 화면과 진입점만 v1에 없다. 재부착은 `Session`이 `FamilyDataStore`에 넘기는 `guideAvailability` 값을 `.offered`로 바꾸고, anchor pass(`GATE_ANCHOR_REPLAY_PASS=on`)를 다시 켜고, `GuideService` 위에 화면을 다시 붙이는 것이다. 결정 기록은 [[figma-sync/decisions/D-37-guide-parked-v1]]에 있다.

2026-11-02 `53bec87`에서 알림 분류와 canonical Guide operation 디코더를 정적으로 확인했다. 로더와 생성 경로 전체는 확인하지 않았다. [이전 원문](../archive/superseded/2026-11-02/architecture/Guide.md)은 역사 기록이다.

## Responsibility

앱 번들에 JSON 파일로 묶인 육아 일정 가이드 정의다. `GuideItem` 목록과 `anchorType`을 포함하며, 사용자가 선택하면 `TodoRepository.createFromGuide`가 `ScheduleResolver`를 통해 각 아이템을 `Todo`로 변환한다. `GuideLoader`가 기기 로케일 기반으로 로드한다.

## Key relationships

- [[archive/data-model/legacy/parentodo-master-document]]
- [[architecture/TodoRepository]]
- [[architecture/FamilyDataStore]]

## Notes

- `GuideItem.taskType`이 `nil`이면 현재 `TrackClassifier`가 Track 2(Briefing)로 분류한다. Guide JSON의 enum 미지원 raw 값은 `GuideLoader` 디코딩에 실패해 해당 Guide가 로드되지 않는다. Guide가 없는 커스텀 Todo도 Track 2로 라우팅된다.
- `GuideLoader.loadAll()`은 기기 로케일로 필터링하지만, 가족이 이미 활성화한 크로스 리전 Guide는 `FamilyDataStore.loadIfNeeded`에서 `GuideLoader.load(id:)`로 보충 로드된다.
- `Guide`(번들 정의)와 `GuideRecord`(Firestore 인스턴스)는 별개 타입이다. `GuideRecord.sourceGuideId`로 연결된다.
