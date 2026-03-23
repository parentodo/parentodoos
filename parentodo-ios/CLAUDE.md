# Parentodo iOS

육아 할 일 관리 앱 — iOS 클라이언트

## Firebase

- **프로젝트 콘솔**: https://console.firebase.google.com/u/0/project/parentodo-4e4c6/overview
- **프로젝트 ID**: parentodo-4e4c6
- 현재 Firestore 연동 없음 (모든 데이터 하드코딩)

## 빌드 & 실행

```bash
# 프로젝트 생성 (project.yml → .xcodeproj)
cd parentodo-ios
xcodegen generate

# 시뮬레이터용 빌드
xcodebuild -project Parentodo.xcodeproj \
  -scheme Parentodo \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  build

# 시뮬레이터에서 실행
xcrun simctl boot "iPhone 17 Pro" 2>/dev/null; \
xcodebuild -project Parentodo.xcodeproj \
  -scheme Parentodo \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  build && \
xcrun simctl install booted \
  ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app && \
xcrun simctl launch booted com.parentodo.app
```

## 기술 스택

| 항목 | 선택 |
|------|------|
| UI 프레임워크 | SwiftUI |
| 최소 지원 | iOS 17.0 |
| Swift 버전 | 6.0 |
| 프로젝트 생성 | XcodeGen (`project.yml`) |
| 상태 관리 | `@Observable` (Observation framework) |
| 데이터 | 모두 하드코딩 (`HardcodedData.swift`) |

## 프로젝트 구조

```
Parentodo/Sources/
├── App/
│   ├── ParentodoApp.swift          # @main 엔트리 포인트
│   └── RootView.swift              # 플로우 라우터 (splash→start→onboarding→tutorial→main)
├── Models/
│   └── HardcodedData.swift         # 모든 하드코딩 데이터 (Child, TodoItem, TodoSet 등)
├── Navigation/
│   ├── AppState.swift              # 앱 네비게이션 상태 (@Observable)
│   └── SharedComponents.swift      # 공통 UI 컴포넌트 (BottomActionButton 등)
└── Views/
    ├── Splash/                     # SplashView, StartView
    ├── Onboarding/                 # ChildCountView, ChildProfileView, TodoSetSelectionView
    ├── Tutorial/                   # TutorialView (4페이지 스와이프)
    ├── Main/                       # MainTabView, HomeView (시간 기반 할일 목록)
    ├── NewEdit/                    # NewEditView (할일 생성/수정)
    ├── Setting/                    # SettingView (가족, 뷰설정, 플랜)
    ├── Status/                     # StatusView (진행률, 멤버별 통계)
    ├── Contents/                   # ContentsView (할일 세트 브라우징)
    └── Filter/                     # FilterView (멤버, 시간 카테고리 필터)
```

## 화면 플로우

```
Splash (2초) → Start → Onboarding
  ├── 1. 자녀 수 선택 (1~3명/쌍둥이)
  ├── 2. 자녀 프로필 입력 (반복)
  └── 3. 할일 세트 선택
→ Tutorial (4페이지) → Main (탭 바)
  ├── ホーム — 시간 카테고리별 할일 목록 (+새 할일, 필터)
  ├── コンテンツ — 할일 세트 브라우징
  ├── ステータス — 진행률 & 통계
  └── 設定 — 가족, 표시, 플랜 관리
```

## Figma 디자인

- **파일**: https://www.figma.com/design/kl944gKRmxe30KATkLOQKy/2pac?node-id=1-3873
