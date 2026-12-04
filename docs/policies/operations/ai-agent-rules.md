# AI 에이전트 규칙

[이전 문서](../../archive/superseded/2026-11-02/policies/operations/ai-agent-rules.md)는 역사 자료다. 상위 `AGENTS.md`의 규칙이 우선한다.

## Git 규약 (Conventional Commits)

모든 커밋 메시지는 아래 규약을 따른다. `scripts/build/git-hooks/commit-msg`는 메시지를 `scripts/verify/run-checks.sh --commit-msg`로 넘기고, `scripts/verify/checks.d/80-commit-subject.sh`가 첫 줄의 type(`feat`, `fix`, `chore`, `docs`, `refactor`, `test`, `style`, `perf`, `ci`, `build`, `revert`), 선택 scope 형식과 비어 있지 않은 설명을 검사한다. 머지를 끝내는 커밋은 검사하지 않는다. scope 목록과 설명의 소문자 시작 및 마침표 금지는 hook이 강제하지 않는다. Merge와 Revert 메시지는 검사에서 제외한다. `git commit --fixup`/`--squash`가 붙이는 `fixup! `, `squash! `, `amend! ` 접두어는 떼고 검사한다.

- **형식**: `type(scope): description`
- **type** (필수): `feat`, `fix`, `chore`, `docs`, `refactor`, `test`, `style`, `perf`, `ci`
- **scope** (선택): `ios`, `android`, `firebase`, `docs`, `scripts`, `ci`
- **description** (필수): 소문자 시작, 마침표 없음

```text
feat(ios): add family invite deep link handling
fix(firebase): resolve named database deploy to parentodo-dev
chore(scripts): update poller log rotation
docs: update service overview with new onboarding flow
```

## 브랜치 규칙

- `main`에서 피처 브랜치를 따는 것 **금지** — 반드시 `dev/build`에서 따야 함
- worktree 생성 시에도 `dev/build` 기준으로 생성할 것

## 멀티 에이전트 안전 규칙

- `git stash` 생성/적용/삭제 **금지**
- 요청받지 않으면 브랜치 변경 **금지**
- 수정 전 반드시 `git status`, `git diff` 확인
- 커밋되지 않은 변경이 있으면 작업 내용을 사용자에게 확인한다. 임의로 stash하거나 폐기하지 않는다.
- 원자적(atomic) 커밋 생성 — 하나의 커밋에 하나의 논리적 변경만

## AI 위임 경계

**AI에 맡겨도 되는 것:**
- UI 컴포넌트, 보일러플레이트, 리팩터링
- 문서 업데이트, 탐색 작업
- 테스트 작성, 린트 수정

**반드시 수동 확인이 필요한 것:**
- Firebase Security Rules 변경
- 인증 플로우 (AuthManager, LoginViewModel)
- 데이터 마이그레이션 / Firestore 스키마 변경
- Fastlane 배포 설정 변경
- `.env` / 시크릿 / 인증서 관련
- `prod/build` 브랜치 직접 조작

## 보안 경계

- `.env`, 인증서, API 키 **절대 커밋 금지**
- prod 환경 직접 접근 금지 — 반드시 dev에서 먼저 검증
- Firebase Rules 변경 시 반드시 수동 리뷰
- 실제 사용자 데이터(전화번호, 이메일 등) 커밋 금지

## 파일 크기 제한

- Swift 파일: **300줄 이하** 권장, 500줄 초과 시 분리 검토
- 하나의 PR은 **하나의 이슈/주제**만 다룰 것
- 관련 없는 수정을 하나의 PR에 묶지 말 것

## 병렬 개발 (Git Worktree 필수)

여러 Claude Code 세션을 동시에 실행할 때, **반드시 git worktree로 세션을 분리**할 것.

```bash
# 세션별 worktree 생성 (경로는 build-paths.sh 가 결정한다: /Volumes/Build/Worktrees, 폴백 ~/parentodo-wt)
git worktree add "$(./scripts/build/build-paths.sh worktree-root)/<feature-name>" feature/<feature-name>
# 작업 완료 후 정리
git worktree remove "$(./scripts/build/build-paths.sh worktree-root)/<feature-name>"
```

**규칙:**
- 코드를 수정하는 세션은 반드시 별도 worktree에서 실행
- 메인 디렉토리는 문서 작업이나 빌드 전용으로만 사용
- worktree 빌드와 테스트에는 `-derivedDataPath /Volumes/Build/DerivedData/wt-<name>` (Build 볼륨이 없으면 `/tmp/wt-<name>`) 로 별도 캐시를 지정한다.
- 작업 완료 후 feature 브랜치를 `dev/build`로 머지
- ⚠️ Worktree iOS 빌드 전 Resources Firebase plist 필요(`scripts/build/local-build.sh`는 스스로 복사한다; 직접 빌드할 때는 같은 체크아웃의 dev plist에서 복사) → [`docs/policies/operations/known-traps.md`](known-traps.md) 참조

## Related
- [[policies/operations/env-setup-guide]]
- [[policies/operations/known-traps]]
