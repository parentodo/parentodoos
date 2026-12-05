# Parentodo

부모를 위한 육아 할 일(Todo) 관리 모바일 앱. 글로벌 타깃.

## 문서 언어 규칙

- 프로젝트 공식 언어: **한국어** (`docs/` 필수, 코드/커밋은 영어 허용)

## Ubiquitous Language (DDD)

코드, UI, 문서 전체에서 동일한 용어를 사용한다. "template", "set" 등 내부 구현 용어를 사용하지 않는다.

| 도메인 용어 | 의미 | 코드 타입 |
|------------|------|----------|
| **Guide** | 육아 일정 가이드 (번들 JSON 정의) | `Guide` |
| **Todo** | 사용자에게 할당된 개별 할 일 | `Todo` |
| **Member** | 가족 구성원 (부모/아이) | `FamilyMemberInfo` |

**금지 용어**: `template`, `todoSet`, `set`, `assignee` (도메인 맥락에서)

## Project Structure

모노레포: `docs/` (기획), `scripts/` (CI/검증), `parentodo-ios/` (iOS), `parentodo-web/` (Web), `functions/` (Firebase Functions). 하위 `AGENTS.md`(`docs/`, `scripts/`, `functions/`, `parentodo-ios/`, `parentodo-ios/Parentodo/Sources/`, `parentodo-ios/ParentodoTests/`, `parentodo-web/`)가 더 좁은 범위의 규칙이며, 그 파일을 우선한다.

## 절대 규칙 (링크를 열지 않아도 지킨다)

- `.env`, 인증서, API 키 **절대 커밋 금지** → [[policies/operations/security-boundary]]
- worktree에서 작업한다. 피처 브랜치는 `dev/build`에서 분기, `main` 분기 금지, 메인 레포 디렉토리 직접 수정 금지 → [[policies/operations/worktree-rules]]
- **릴리즈 예외.** `dev/build`의 원격 이력은 검증된 PR 머지로 움직인다. 머지는 오너 또는 그 PR을 쓴 디자이너(자기 제품·UI PR)가 GitHub에서 한다. 직접 push는 릴리즈 때만, 오너 지시로 한다. 이 예외는 [[policies/operations/local-build-deploy]]의 lead push 규칙을 릴리즈 시점으로 좁힌다. `main`은 커밋을 받지 않는 릴리즈 포인터다. `main`은 릴리즈 커밋으로 fast-forward할 때만 움직이고, 같은 push에 릴리즈하는 아티팩트의 태그(`app/`, `admin/`, `functions/`)를 보낸다. 각 아티팩트는 그 태그에서 빌드한다 → [[adr/0004-branching-release]]. 오토파일럿 통합과 판정은 [[policies/operations/autopilot-train]]을 따른다.
- 빌드·테스트 전 `df -h /` 확인, 여유 10GB 이하면 빌드 산출물(DerivedData, `/tmp/wt-*`, `*.xcresult`) 정리. 실행 중인 빌드가 쓰는 경로는 건드리지 않는다 → [[policies/operations/local-build-deploy]]
- **APPROVE 영수증 없는 머지 금지.** 모든 머지(진행 중인 머지를 끝내는 `git commit` 포함)에는 보고서 경로가 있는 APPROVE 영수증이 필요하다. 기본은 **독립 리뷰** 영수증이다: 리뷰어는 저자와 다른 세션이어야 한다(별도 에이전트 세션 또는 사람. 같은 모델 계열이어도 된다). 예외로, 머지가 실제로 들이는 범위(landing range)의 변경 파일이 모두 허용 목록 안이면 레인 보고서로 `record --self` 한 self 영수증이면 충분하다. 허용 목록은 `docs/**`(단 `docs/agents/**`, `docs/.obsidian/**`, 경로에 `skills/`·`hooks/`·`.claude/`·`.agents/` 가 든 파일, 서브모듈 gitlink 제외)와 테스트(`parentodo-ios/ParentodoTests/**`, `parentodo-ios/ParentodoUITests/**`, `scripts/**/*.test.js`, `functions/test/**`)뿐이며, 테스트를 삭제·이름 변경·비활성화하면 안 된다. 어느 깊이의 `AGENTS.md`·`CLAUDE.md`, `.agents/**`, `.claude/**`, 훅, 스킬, 루트 `README.md`·`GLOSSARY.md` 는 정책·설정이므로 독립 영수증이 필요하다. dev/build 쪽 머지 커밋은 자체 내용(충돌 해결에서 양쪽 줄을 그대로 남기는 것 외의 추가·수정)을 담을 수 없다. 필요하면 레인에 dev/build 를 머지해 해결하고 그 결과를 영수증으로 받는다. origin 에서 pull 한 Docs Bot 커밋도 같은 규칙이며, pull 하는 쪽이 self 영수증을 남긴다. 명령은 `scripts/AGENTS.md` 의 "리뷰 영수증" 항목, 판정 세부는 [[policies/operations/review-receipts]]. 훅을 `--no-verify` 로 건너뛴 경우는 `scripts/review/check-review-receipts.sh <base>..<head>` 로 같은 검증을 돌린다. 어떤 코딩 에이전트를 쓰더라도 이 절차는 같다.

## 작업별 문서 안내

| 하려는 작업 | 읽을 문서 |
|------------|----------|
| Firebase 배포·Firestore 데이터 조회 | [[policies/operations/firebase-deploy]] |
| 로컬 빌드·배포·디스크 정리 | [[policies/operations/local-build-deploy]] |
| Firebase 에뮬레이터 실행·로그인 | [[policies/operations/firebase-emulator]] |
| 에뮬레이터 기반 테스트 작성·실행 | [[policies/operations/firebase-emulator-testing]] |
| 스킬 로드·위임·코드 리뷰 | [[policies/operations/skill-routing]] |
| 화면 증거 영상 수집 | [[policies/operations/screen-proof-recording]] |
| 시뮬레이터 부팅·캡처·녹화 | [[policies/operations/simulator-operating-rules]] |
| 에이전트 병렬 작업·격리 | [[policies/operations/worktree-rules]] |
| 깊이 있는 문서 탐색 (도메인·아키텍처·함정) | `docs/INDEX.md` 카테고리 섹션을 먼저 읽고 `[[wikilink]]`로 따라간다 |

## Agent skills

### Issue tracker

이슈는 GitHub Issues(`parentodo/parentodoos`)에서 `gh` CLI로 관리한다. See `docs/agents/issue-tracker.md`.

### Triage labels

기본 5개 라벨(`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`)을 그대로 쓴다. 오토파일럿 라벨 5개(`agent:running`, `agent:blocked`, `owner-gate`, `merge-ready`, `HOLD`)는 `docs/agents/triage-labels.md`의 Autopilot labels 절을 따른다.

### Domain docs

single-context: 루트 `GLOSSARY.md` + `docs/adr/`. See `docs/agents/domain.md`.
