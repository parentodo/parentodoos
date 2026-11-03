# Guide

**Kind:** Model
**Source:** parentodo-ios/Parentodo/Sources/Models/KoreanTemplates.swift

2026-11-02 `53bec87`에서 알림 분류와 canonical Guide operation 디코더를 정적으로 확인했다. 로더와 생성 경로 전체는 확인하지 않았다. [이전 원문](../archive/superseded/2026-11-02/architecture/Guide.md)은 역사 기록이다.

## Responsibility

앱 번들에 JSON 파일로 묶인 육아 일정 가이드 정의다. `GuideItem` 목록과 `anchorType`을 포함하며, 사용자가 선택하면 `TodoRepository.createFromGuide`가 `ScheduleResolver`를 통해 각 아이템을 `Todo`로 변환한다. `GuideLoader`가 기기 로케일 기반으로 로드한다.

## Key relationships

- [[archive/data-model/legacy/parentodo-master-document]]
- [[architecture/TodoRepository]]
- [[architecture/FamilyDataStore]]

## Notes

- `TrackClassifier`는 `taskType`이 `nil`인 Todo와 커스텀 Todo를 Track 2로 분류한다. canonical Guide operation 디코더는 알 수 없는 wire 문자열을 거부한다. 근거: `parentodo-ios/Parentodo/Sources/Models/TrackClassifier.swift`, `parentodo-ios/Parentodo/Sources/Repositories/TodoMutationOperationGuideCodecRepository.swift`.
- `GuideLoader.loadAll()`은 기기 로케일로 필터링하지만, 가족이 이미 활성화한 크로스 리전 Guide는 `FamilyDataStore.loadIfNeeded`에서 `GuideLoader.load(id:)`로 보충 로드된다.
- `Guide`(번들 정의)와 `GuideRecord`(Firestore 인스턴스)는 별개 타입이다. `GuideRecord.sourceGuideId`로 연결된다.
