# Parentodo

부모를 위한 육아 할 일(Todo) 관리 모바일 앱. 글로벌 타깃.

> **파일 규약**: `AGENTS.md`가 원본, `CLAUDE.md`는 심링크. 루트와 `parentodo-ios/` 동일 구조.

## Ubiquitous Language (DDD)

코드, UI, 문서 전체에서 동일한 용어를 사용한다. "template", "set" 등 내부 구현 용어를 사용하지 않는다.

| 도메인 용어 | 의미 | 코드 타입 |
|------------|------|----------|
| **Guide** | 육아 일정 가이드 (번들 JSON 정의) | `Guide` |
| **GuideItem** | Guide 내 개별 일정 항목 | `GuideItem` |
| **GuideRecord** | Firestore에 저장된 Guide 인스턴스 | `GuideRecord` |
| **Todo** | 사용자에게 할당된 개별 할 일 | `Todo` |
| **Member** | 가족 구성원 (부모/아이) | `FamilyMemberInfo` |

**금지 용어**: `template`, `todoSet`, `set` (도메인 맥락에서)

## 문서 언어 규칙

- 프로젝트 공식 언어: **한국어** (`docs/` 필수, 코드/커밋은 영어 허용)

## Project Structure

모노레포: `docs/` (기획), `scripts/` (CI), `parentodo-ios/` (iOS), `parentodo-android/` (Android)

## Firebase 배포

- **프로젝트**: `parentodo-4e4c6` / DB: `parentodo-dev` (Debug), `parentodo-prod` (Release) — named database
- **Rules 배포**: `firebase deploy --only firestore:parentodo-dev` (❌ `firestore:rules`는 default DB만 배포)
- **배포 전 확인**: `firebase use` 또는 `--project parentodo-4e4c6` 명시 (CLI 캐시 함정 주의 → [`docs/known-traps.md`](docs/known-traps.md))

## CI/CD (로컬 빌드 머신)

| 브랜치 | 트리거 | 배포 대상 |
|--------|--------|-----------|
| `dev/build` | launchd 1분 폴링 | TestFlight dev (`com.2pac.parentodo.dev`) |
| `prod/build` | 수동 `git pull` | TestFlight prod → App Store |

최초 설정: `make setup` / 상세: [`docs/ios-distribution-pipeline.md`](docs/ios-distribution-pipeline.md)

## VSCode 개발 환경

`Cmd+Shift+B` → xcodebuild 빌드. Run Task → `build & run` → 시뮬레이터 실행. 상세: `.vscode/tasks.json`

## 로컬 개발 (Firebase Emulator)

```bash
./scripts/local-dev.sh              # 에뮬레이터 + 빌드 + 시뮬레이터 실행
./scripts/local-dev.sh --skip-build # 에뮬레이터만 시작 (기존 빌드 사용)
./scripts/local-dev.sh --emulators-only  # 에뮬레이터만 (앱 실행 안 함)
./scripts/local-dev.sh --stop       # 에뮬레이터 종료
```

- **에뮬레이터 UI**: http://127.0.0.1:4000
- **DB 제약**: 에뮬레이터는 named database 미지원 → `--useEmulators` 시 `(default)` DB 사용
- **코드 서명**: 에뮬레이터 빌드는 `CODE_SIGN_IDENTITY=-` (ad-hoc) 필수. `CODE_SIGNING_ALLOWED=NO`이면 키체인 접근 불가 → Firebase Auth 실패
- **OAuth 불가**: Google/Apple 로그인은 에뮬레이터에서 작동 안 함. **이메일/비밀번호** 사용

### 에뮬레이터 로그인 방법

1. 이메일 입력 → "Send sign-in link" 탭
2. "Sign in with password" (회색 텍스트) 탭
3. 비밀번호 입력 → Continue
4. 계정이 없으면 자동 생성됨 (error 17011 → `createAccountWithEmail` fallback)

### 알려진 함정

- `Firestore.firestore()`와 `Firestore.firestore(database: "(default)")`는 **별도 싱글턴**일 수 있음 → 양쪽 모두 에뮬레이터 설정 필요
- DerivedData에 여러 `Parentodo-*` 폴더 존재 시 `find | head -1`은 **최신이 아닌** 폴더 선택 → `ls -td | head -1` 사용

## 보안 경계

- `.env`, 인증서, API 키 **절대 커밋 금지**
- Firebase Rules / 인증 플로우 / 데이터 마이그레이션 → **수동 리뷰 필수**
- `prod/build` 직접 조작 금지, prod 접근 전 반드시 dev 검증

## Deep Dives

| Document | Description |
| --- | --- |
| [`docs/ai-agent-rules.md`](docs/ai-agent-rules.md) | Git 규약, 멀티 에이전트 규칙, 위임 경계, worktree 규칙 |
| [`docs/known-traps.md`](docs/known-traps.md) | XcodeGen, Firebase, SwiftUI, Firestore 함정 모음 |
| [`docs/figma-validation-protocol.md`](docs/figma-validation-protocol.md) | Figma ↔ 구현 비교 절차, AXe/simctl 도구 |
| [`docs/service-overview.md`](docs/service-overview.md) | 서비스 개요 (Figma 디자인 기반) |
| [`docs/software-architecture.md`](docs/software-architecture.md) | Firestore 접근 패턴, 인증 아키텍처 |
| [`docs/user-state-diagram.md`](docs/user-state-diagram.md) | 인증/네비게이션 상태 다이어그램 |
| [`docs/ios-distribution-pipeline.md`](docs/ios-distribution-pipeline.md) | iOS 배포 파이프라인 (빌드→설치) |
| [`docs/simulator-debugging.md`](docs/simulator-debugging.md) | 시뮬레이터 디버깅 (xclog, CrashLogger, 딥링크) |
| [`parentodo-ios/`](parentodo-ios/) | iOS 앱. `parentodo-ios/CLAUDE.md` 참조 |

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
