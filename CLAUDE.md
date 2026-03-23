# Parentodo

부모를 위한 육아 할 일(Todo) 관리 모바일 앱. 글로벌 타깃.

## Project Structure

모노레포 구조. iOS/Android 앱 코드와 기획 문서를 한 레포에서 관리.

```text
parentodoos/
├── docs/                  # 기획 문서, 서비스 정의
├── parentodo-ios/         # iOS 앱 (Swift/Xcode)
└── parentodo-android/     # Android 앱
```

## Deep Dives

| Directory | Description |
| --- | --- |
| `docs/` | Parentodo Document 폴더. 프로젝트의 목표, 정책, 계획 등 |
| `docs/service-overview.md` | Parentodo 서비스 개요 (Figma 디자인 기반 분석) |
| `parentodo-ios/` | Parentodo iOS 앱 (Swift/Xcode). `parentodo-ios/CLAUDE.md` 참조 |
| `parentodo-android/` | Parentodo Android 앱 |
