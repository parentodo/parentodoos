# cov-ui 금지 API 구조 검사 델타 — 보간 접근성 식별자

> 작성일: 2026-11-14
> 레인: `cov-ui` 후속(구조 검사 수정)
> 브랜치: `fix/cov-ui-verified`
> base: `aae10f55fb527d21dff5237186a0c32ea63a34f7` (UI 흐름 green head)
> 코드 head: `16e0917493a83fe3b896933210c2c6730eb271e9` (리뷰 LOW 반영 후. 최종 head는 이 보고서 커밋이며 영수증이 기록한다)
> 상태: `ForbiddenAPIsTests` red→green. 앱 UI 실행은 코드가 바뀌지 않아 재실행하지 않았다.

## 1. 증상

병합 트리의 최종 `local-build.sh` unit pass가 `ForbiddenAPIsTests.uiTestsUseAccessibilityIdentifiersForAppElements`에서 실패했다(`parentodo-ios/ParentodoTests/ForbiddenAPIsTests.swift` at 5cd1a914, line 45).
`/tmp/gate-xcloud-final-build.log:6429-6433`이 거절한 항목은 하나다.

```
UserFlowUITests+GuideStatusSettings.swift at caf94af9, line 340: app.buttons["contents-guide-child-\(guide.memberId)"]
```

이 selector는 앱이 선언한 안정 식별자(`contents-guide-child-<memberId>`)이고, 완료된 UI 흐름에서 통과했다.

## 2. 원인

`looksLikeAccessibilityIdentifier`가 소스에서 뽑은 리터럴 전체에 `[a-z0-9-_.]` 허용 목록을 적용했다.
Swift 보간 문법 `\(` `)`와 보간 안의 `memberId` 대문자가 허용 목록 밖이라 안정 식별자를 표시 문구로 오분류했다.
구조 검사 자체는 정상 동작했고, 분류 계약이 보간을 표현하지 못한 것이 원인이다.

## 3. 수정

`parentodo-ios/ParentodoTests/ForbiddenAPIsTests.swift`에서 분류기만 확장했다(+72/−4).

- 리터럴을 정적 구간과 `\( ... )` 보간으로 나눈다.
- 모든 정적 구간은 기존 허용 목록(`a-z0-9-_.`)을 그대로 유지한다. 공백·대문자·문장부호는 계속 거절한다.
- 첫 정적 구간이 비어 있으면(보간으로 시작) 거절한다. 동적 전용 문자열은 안정 식별자가 아니다.
- 보간은 괄호 균형이 맞고 식 내용이 비어 있지 않아야 한다. 닫히지 않은 보간은 거절한다.
- 문자열 이동, 변수/헬퍼 도피, 규칙 약화, 파일 제외는 하지 않았다. UI 소스는 수정하지 않았다.

## 4. 회귀 범위 측정

`ParentodoUITests`의 selector 리터럴 69개에 현재 분류기와 새 분류기를 적용했다(`/tmp/cov-ui-forbidden/predict.js`).

- 분류가 바뀌는 리터럴: 1개 — `contents-guide-child-\(guide.memberId)` (거절 → 허용)
- 새로 허용되는 다른 리터럴: 0개
- 즉 표시 문구("6 todos\nwere added.", "Hello \(name)", "todo \(count) items" 등)는 계속 거절된다.

## 5. red / green

동일한 명령·동일 입력으로 실행했다.

```
bash scripts/build/xcodebuild-test.sh \
  -destination 'platform=iOS Simulator,id=01B3A6E4-A435-420A-83AA-778590AE7254' \
  -derivedDataPath /Volumes/Build/DerivedData/wt-cov-ui-forbidden \
  -only-testing:ParentodoTests/ForbiddenAPIsTests -- -resultBundlePath <bundle>
```

| 구분 | 래퍼 marker | xcresult | 실패 지점 |
|---|---|---|---|
| red (수정 전) | `EXECUTED=2 RESULT=fail` | `/tmp/cov-ui-forbidden/red.xcresult` — passed 1 / failed 1 | `parentodo-ios/ParentodoTests/ForbiddenAPIsTests.swift` at 5cd1a914, line 45, 위 리터럴 |
| green (수정 후) | `EXECUTED=3 RESULT=pass` | `/tmp/cov-ui-forbidden/green.xcresult` — 3 passed / 0 failed / 0 skipped (device 집계 13 passed) | 없음 |
| green2 (리뷰 LOW 반영 후) | `EXECUTED=3 RESULT=pass` | `/tmp/cov-ui-forbidden/green2.xcresult` — 3 passed / 0 failed / 0 skipped | 없음 |

- green 로그: `/tmp/cov-ui-forbidden/green.log` — `Test run with 3 tests in 1 suite passed`, 매개변수 테스트 `11 test cases` 통과
- red 로그: `/tmp/cov-ui-forbidden/red.log`
- 장치: iPhone 18 Pro `01B3A6E4-A435-420A-83AA-778590AE7254`, iOS 27.3 (`24C5037i`)
- 에뮬레이터는 필요하지 않았고 실행하지 않았다.

## 6. 분류기 예시 (모두 green에서 실행)

| 리터럴 | 기대 | 근거 |
|---|---|---|
| `todo-row-custom-id` | 허용 | 안정 정적 식별자 |
| `tab-home` | 허용 | 안정 정적 식별자 |
| `contents-guide-child-\(guide.memberId)` | 허용 | 안정 접두부 + 보간 |
| `6 todos\nwere added.` | 거절 | 표시 문구(공백·줄바꿈) |
| `Hello \(name)` | 거절 | 표시 문구(대문자·공백) |
| `todo \(count) items` | 거절 | 표시 문구 + 값 보간 |
| `\(name)` | 거절 | 동적 전용 |
| `` (빈 문자열) | 거절 | 빈 리터럴 |
| `parentodo-child-\(name` | 거절 | 닫히지 않은 보간 |
| `Todo-Row-\(id)` | 거절 | 대문자 정적 구간 |
| `todo-row-\( )` | 거절 | 빈 보간 식 |

## 7. 검증 스크립트

- `node scripts/verify/check-modularity.js` exit 0
- `node scripts/verify/check-split-equivalence.js aae10f55 HEAD` exit 0
- `git diff --check` exit 0

## 8. 재실행하지 않은 것

- 앱 UI `UserFlowUITests`는 재실행하지 않았다. 이번 델타는 `ParentodoTests`의 구조 검사만 바꾸고 UI 테스트/앱 소스를 바꾸지 않았으며, `aae10f55`의 green 실행(`/tmp/cov-ui-verified/run5.log`, `EXECUTED=1 RESULT=pass`)이 그대로 유효하다.
- 에뮬레이터 실행 없음: 구조 검사는 파일 스캔만 한다.

## 9. 리뷰

- reviewer: `omo-native-code-reviewer` (독립, 저자와 다른 신원)
- verdict: **APPROVE**, `codeQualityStatus CLEAR`, blockers 없음
- report: `/Volumes/Build/Worktrees/cov-ui/.omo/evidence/cov-ui-forbidden-apis-review.md`
- 리뷰 범위: `aae10f55..caf94af9`; LOW 2건은 아래처럼 반영하거나 기록했다.
  - LOW 1(`private static` → `static` 가시성 확장): `private static`으로 되돌리고 `green2`를 재실행했다(`EXECUTED=3 RESULT=pass`). 같은 타입 안의 테스트에서 호출하므로 가시성은 불필요했다.
  - LOW 2(보고서가 device 집계 `13 passed`를 로그 문구처럼 서술): 이 보고서는 두 수치를 구분해 적는다. `Test run with 3 tests in 1 suite passed`가 로그 문구이고, `13 passed`는 xcresult의 device 집계(11 매개변수 case + 2 테스트)다.
- receipt: `git-common-dir`의 `parentodo-review-receipts/<head>.json`, 범위 `aae10f55..<head>`

DONE-VERIFIED

Executed 3 tests
