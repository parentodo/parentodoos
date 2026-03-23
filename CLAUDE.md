# Parentodo

부모를 위한 육아 할 일(Todo) 관리 모바일 앱. 글로벌 타깃.

## Project Structure

모노레포 구조. iOS/Android 앱 코드와 기획 문서를 한 레포에서 관리.

```text
parentodoos/
├── docs/                  # 기획 문서, 서비스 정의
├── scripts/               # 로컬 CI 자동화 스크립트
├── .githooks/             # 프로젝트 공유 git 훅
├── Makefile               # 개발 환경 셋업 (make setup)
├── parentodo-ios/         # iOS 앱 (Swift/Xcode)
└── parentodo-android/     # Android 앱
```

## CI/CD (로컬 빌드 머신)

클라우드 CI 없음. 개발자 맥북이 빌드 머신. 두 가지 트리거 방식:

| 브랜치 | 트리거 | 배포 대상 |
|--------|--------|-----------|
| `dev/build` | launchd 데몬이 10분마다 자동 폴링 | Firebase App Distribution |
| `prod/build` | 개발자가 `git pull origin prod/build` 수동 실행 | TestFlight → App Store |

**핵심 동작**: 폴링 데몬은 `parentodo-ios/` 디렉토리에 변경이 있을 때만 빌드를 트리거함. 커밋 해시(OLD vs NEW) 직접 비교 방식.

**최초 설정 (머신당 1회)**:
```bash
make setup
```

상세 내용 → [`docs/ios-distribution-pipeline.md`](docs/ios-distribution-pipeline.md)

## Deep Dives

| Directory / File | Description |
| --- | --- |
| `docs/` | Parentodo Document 폴더. 프로젝트의 목표, 정책, 계획 등 |
| `docs/service-overview.md` | Parentodo 서비스 개요 (Figma 디자인 기반 분석) |
| `docs/ios-distribution-pipeline.md` | iOS 배포 파이프라인 전체 설명 (빌드→고객 설치) |
| `scripts/poll-dev-build.sh` | dev/build 폴링 스크립트 (launchd가 10분마다 실행) |
| `scripts/com.parentodo.dev-build-poller.plist` | launchd 에이전트 템플릿 (`make setup`으로 설치) |
| `.githooks/post-merge` | git pull 후 브랜치별 Fastlane 레인 자동 실행 |
| `Makefile` | `make setup` / `make uninstall-poller` |
| `parentodo-ios/` | Parentodo iOS 앱 (Swift/Xcode). `parentodo-ios/CLAUDE.md` 참조 |
| `parentodo-android/` | Parentodo Android 앱 |
