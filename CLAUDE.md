# Parentodo

부모를 위한 육아 할 일(Todo) 관리 모바일 앱. 글로벌 타깃.

## 문서 언어 규칙

- 프로젝트 공식 언어: **한국어**
- `docs/` 폴더의 모든 문서는 **반드시 한국어**로 작성
- 코드 주석, 커밋 메시지, PR 설명은 영어/한국어 모두 허용
- CLAUDE.md 파일은 한국어로 작성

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

## Firebase 배포

- **프로젝트 ID**: `parentodo-4e4c6`
- **데이터베이스**: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database, `(default)` 아님
- **⚠️ Firestore Rules 배포 시 반드시 database ID 지정**:
  ```bash
  # ❌ 잘못된 방법 — default database에만 배포됨
  firebase deploy --only firestore:rules

  # ✅ 올바른 방법 — named database에 배포
  firebase deploy --only firestore:parentodo-dev
  firebase deploy --only firestore:parentodo-prod
  ```
- **Hosting 배포**: `firebase deploy --only hosting` (invite 웹페이지 포함)
- **배포 전 프로젝트 확인**: `firebase use` → `parentodo-4e4c6`이어야 함

## CI/CD (로컬 빌드 머신)

클라우드 CI 없음. 개발자 맥북이 빌드 머신. 두 가지 트리거 방식:

| 브랜치 | 트리거 | 배포 대상 |
|--------|--------|-----------|
| `dev/build` | launchd 데몬이 10분마다 자동 폴링 | TestFlight dev (`com.2pac.parentodo.dev`) |
| `prod/build` | `git pull origin prod/build` 수동 실행 | TestFlight prod (`com.2pac.parentodo.prod`) → App Store |

**핵심 동작**: 폴링 데몬은 `parentodo-ios/` 디렉토리에 변경이 있을 때만 빌드를 트리거함. 커밋 해시(OLD vs NEW) 직접 비교 방식.

**주의**: 로컬에서 직접 push한 경우 폴러가 빌드를 트리거하지 않음 (로컬/리모트 해시 동일). 수동 실행 필요:
```bash
cd parentodo-ios && bundle exec fastlane dev
```

**폴러 로그 모니터링**:
```bash
./scripts/watch-poller.sh           # 실시간 폴링 로그 (빌드/에러 하이라이트)
./scripts/watch-poller.sh --errors  # 에러 로그만
```

**로컬 빌드 스크립트**:
```bash
./scripts/local-build.sh              # 테스트 + 빌드 + 시뮬레이터 실행
./scripts/local-build.sh --device     # USB 연결된 실제 디바이스에 빌드 + 설치
./scripts/local-build.sh --deploy dev # 테스트 + 빌드 + TestFlight 업로드 (dev)
./scripts/local-build.sh --skip-tests # 테스트 없이 빌드만
```

**최초 설정 (머신당 1회)**:
```bash
make setup
```

상세 내용 → [`docs/ios-distribution-pipeline.md`](docs/ios-distribution-pipeline.md)

## VSCode 개발 환경

`.vscode/tasks.json`에 iOS 시뮬레이터 빌드/실행 태스크가 정의되어 있음.

| 단축키 / 태스크 | 동작 |
|------------------|------|
| `Cmd+Shift+B` | xcodebuild 빌드 (기본 빌드 태스크) |
| Run Task → `run` | 빌드 후 iPhone 17 Pro 시뮬레이터에서 실행 |
| Run Task → `build & run` | 빌드 + 실행 한번에 |
| Run Task → `xcodegen` | project.yml → .xcodeproj 재생성 |
| Run Task → `clean` | 빌드 캐시 정리 |

빌드 에러는 VSCode Problems 탭(`Cmd+Shift+M`)에 자동 표시.

## Figma 디자인 검증 프로토콜

Figma 디자인과 앱 구현을 비교할 때 **반드시** 아래 프로토콜을 따를 것.

### 참조 자료
- Figma 스크린샷: `docs/figma-screenshot/` (01_start.png ~ 43_component1.png)
- 화면-파일 매핑: `docs/figma-app-validation-plan.md`

### 비교 절차 (절대 생략 금지)

1. **코드만 보고 판단하지 말 것** — "요소가 존재하는가?" ≠ "디자인과 일치하는가"
2. **반드시 스크린샷을 캡처** — 모든 UI 변경 후 `build → install → AXe 캡처 → Figma와 비교`
3. **구성(composition)을 비교** — 요소 체크리스트가 아닌 아래 항목을 확인:
   - 수직 중심점(visual center of gravity)이 동일한가?
   - 요소 간 간격 비율(spacing ratio)이 동일한가?
   - 여백 분포(whitespace above vs below)가 동일한가?
   - 전체 화면 대비 각 요소의 비율이 동일한가?
   - 배경색 블렌딩이 자연스러운가?
4. **점수를 매기기 전에 차이점을 먼저 서술** — 차이점 나열 → 그 다음 점수. 순서 바꾸지 말 것.
5. **자기 수정에 관대하지 말 것** — "이전보다 나아졌다" ≠ "Figma와 일치한다"

### 자동 비교 스크립트
```bash
./scripts/figma-compare.sh          # 전체 화면 자동 캡처 + 비교 리포트
./scripts/figma-compare.sh start    # 특정 화면만 캡처
```

### 도구
- **AXe** (`brew install cameroncooke/axe/axe`): 시뮬레이터 UI 자동화 (탭, 스와이프, 텍스트 입력)
- **simctl**: 시뮬레이터 제어 (부팅, 설치, 스크린샷)
- 두 도구를 함께 사용: simctl로 디바이스 제어, AXe로 UI 네비게이션

## 병렬 개발 규칙 (Git Worktree 필수)

여러 Claude Code 세션을 동시에 실행할 때, **반드시 git worktree로 세션을 분리**할 것.
같은 디렉토리에서 여러 세션이 동시에 파일을 수정하면 서로 덮어쓰기가 발생한다.

```bash
# 세션별 worktree 생성
git worktree add ../parentodoos-<feature> feature/<feature-name>

# 작업 완료 후 정리
git worktree remove ../parentodoos-<feature>
```

**규칙:**
- 코드를 수정하는 세션은 반드시 별도 worktree에서 실행
- 메인 디렉토리는 문서 작업이나 빌드 전용으로만 사용
- worktree 간 DerivedData 충돌 방지: 각 worktree에서 별도 빌드 캐시 사용됨
- 작업 완료 후 feature 브랜치를 `dev/build`로 머지

## Deep Dives

| Directory / File | Description |
| --- | --- |
| `docs/` | Parentodo Document 폴더. 프로젝트의 목표, 정책, 계획 등 |
| `docs/user-state-diagram.md` | 사용자 인증/네비게이션 상태 다이어그램 (Mermaid) |
| `docs/service-overview.md` | Parentodo 서비스 개요 (Figma 디자인 기반 분석) |
| `docs/ios-distribution-pipeline.md` | iOS 배포 파이프라인 전체 설명 (빌드→고객 설치) |
| `scripts/poll-dev-build.sh` | dev/build 폴링 스크립트 (launchd가 10분마다 실행) |
| `scripts/watch-poller.sh` | 폴러 로그 실시간 모니터링 (`--errors`로 에러만) |
| `scripts/com.parentodo.dev-build-poller.plist` | launchd 에이전트 템플릿 (`make setup`으로 설치) |
| `.githooks/post-merge` | git pull 후 브랜치별 Fastlane 레인 자동 실행 |
| `Makefile` | `make setup` / `make uninstall-poller` |
| `docs/software-architecture.md` | Firestore 접근 패턴, 컴포짓 인덱스, Firebase 초기화, 인증 아키텍처 |
| `firestore.indexes.json` | Firestore 컴포짓 인덱스 정의 (gcloud CLI로 named DB에 배포) |
| `parentodo-ios/` | Parentodo iOS 앱 (Swift/Xcode). `parentodo-ios/CLAUDE.md` 참조 |
| `parentodo-android/` | Parentodo Android 앱 |

<!-- ooo:START -->
<!-- ooo:VERSION:0.14.0 -->
# Ouroboros — Specification-First AI Development

> Before telling AI what to build, define what should be built.
> As Socrates asked 2,500 years ago — "What do you truly know?"
> Ouroboros turns that question into an evolutionary AI workflow engine.

Most AI coding fails at the input, not the output. Ouroboros fixes this by
**exposing hidden assumptions before any code is written**.

1. **Socratic Clarity** — Question until ambiguity ≤ 0.2
2. **Ontological Precision** — Solve the root problem, not symptoms
3. **Evolutionary Loops** — Each evaluation cycle feeds back into better specs

```
Interview → Seed → Execute → Evaluate
    ↑                           ↓
    └─── Evolutionary Loop ─────┘
```

## ooo Commands

Each command loads its agent/MCP on-demand. Details in each skill file.

| Command | Loads |
|---------|-------|
| `ooo` | — |
| `ooo interview` | `ouroboros:socratic-interviewer` |
| `ooo seed` | `ouroboros:seed-architect` |
| `ooo run` | MCP required |
| `ooo evolve` | MCP: `evolve_step` |
| `ooo evaluate` | `ouroboros:evaluator` |
| `ooo unstuck` | `ouroboros:{persona}` |
| `ooo status` | MCP: `session_status` |
| `ooo setup` | — |
| `ooo help` | — |

## Agents

Loaded on-demand — not preloaded.

**Core**: socratic-interviewer, ontologist, seed-architect, evaluator,
wonder, reflect, advocate, contrarian, judge
**Support**: hacker, simplifier, researcher, architect
<!-- ooo:END -->
