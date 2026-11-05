# 감사 지적 수정 검증 기록

2026-11-04 로컬 검증 기록이다. 제품 정책은 [[policies/domain/two-track-reminder-strategy]]와 [[policies/domain/firestore-data-model-contract]]를 따른다. 이 문서는 배포 승인이나 앱 전체의 안전성 증명이 아니다.

## 검증 대상과 실제 결과

기준 커밋은 `4411d811f40089227751fecaaf25f3dbbcb57dc3`이다. 최종 실행 전 파일 manifest의 집계 SHA-256은 `fcaa4c11c7fead68ab9a3cc21b3a6a665b93808f8f36f5c985938d9aa2118390`이다. 이 manifest에는 로컬 에뮬레이터 설정도 포함된다. 아래 기록 문서와 INDEX 연결은 실행 후 추가했으며 앱·서버 소스는 바꾸지 않았다.

| 실행 | 관측 결과 | 로컬 증거 |
|---|---|---|
| 표준 `scripts/local-build.sh --skip-preflight` | 전체 exit 0, 앱 설치·실행 성공 | `.audit/delta-frozen-runner.log`, `.exit` |
| Unit | 1,213개 통과, 실패·건너뜀 0개 | `.audit/parent-final-unit-summary.json` |
| Integration | 74개 통과, 실패·건너뜀 0개 | `.audit/parent-final-integration-summary.json` |
| UI | 1개 통과, 실패·건너뜀 0개 | `.audit/parent-final-ui-summary.json` |
| 합산 커버리지 | 83.7%, 기준 80% 충족 | 표준 runner의 coverage 출력 |
| Release 시뮬레이터 빌드 | exit 0, `BUILD SUCCEEDED` | `.audit/parent-release-simulator.log`, `.exit` |
| Node 20 기본 테스트·구문 검사 재실행 | 84개 통과, 실패·건너뜀 0개, lint exit 0 | `.audit/parent-final-node20.log`, `.exit` |
| Auth·Firestore·Functions 분리 에뮬레이터 | 23개 통과, 실패·건너뜀 0개, exit 0 | `.audit/size-emulator-full.log`, `.exit` |
| 접근성 자동 검사 | 요소 0개로 **건너뜀** | 표준 runner 마지막 출력 |

Unit·Integration·UI는 각각 별도 프로세스로 실행했고 `-parallel-testing-enabled NO`를 유지했다. 사용한 시뮬레이터는 `C276D617-502E-40BD-84C2-50EF58A87E26`, DerivedData는 `/tmp/wt-audit-remediation`이다. `--skip-preflight`는 사전 환경 점검만 생략하며 필수 린트·아키텍처·AST 검사와 테스트를 생략하지 않는다. Release 앱은 실행하지 않았다. clean 빌드를 별도로 수행했다는 주장은 하지 않는다.

## 지적별 최종 처리

| 지적 | 처리와 근거 |
|---|---|
| 대상 월 밖 fuzzy 승격 | 대상 Gregorian 기간을 검사한다. 월말 승격의 다음 날 09:00 유예는 그 시각 전 foreground 재계산에서도 유지한다. |
| 습관 알림 ID·cadence 추론 | 고정 집계 ID와 필수 `NotificationCadence`를 사용한다. 런타임 `hashValue`와 ID 문자열 기반 cadence 추론은 필수 AST 검사로 거절한다. |
| 알림 Open·Done의 소비자 부재 | 세션 범위 inbox를 실제 Home·탭 이동 및 기존 완료일 UI에 연결했다. 사용자 결정에 따라 Snooze·Skip Today는 숨겼다. |
| 로그아웃 중 예약·초기 config 경합 | 세션과 generation을 확인하고 준비된 Member·config로 재계산한다. 제거 API 호출 반환을 OS의 제거 완료로 해석하지 않는다. |
| 비 Gregorian locale의 wire 날짜 | wire 날짜는 strict Gregorian 규약으로 파싱한다. 앱의 모든 날짜 표시에 대한 보편적 검증은 아니다. |
| 연도 캐시 | 현재 연도를 계산 속성으로 바꾸어 프로세스 시작 연도에 고정하지 않는다. |
| 오래된 반복 브리핑 본문 | 사용자 결정에 따라 최신 본문으로 **한 번만 예약**한다. 앱을 다시 열지 않으면 후속 브리핑이 예약되지 않을 수 있다. 실제 생성자의 반복 cadence 재주입은 `--skip-tests` 빌드에서도 `[BRIEFING_ONCE]`로 거절됐다. |
| transient index rollback | 안정적인 Todo ID, 세션·revision 소유권으로 복구 여부를 판단한다. 새 authoritative 값이나 다른 세션을 덮어쓰지 않는다. |
| 완료·Undo 중첩 실패 회귀 | 독립 검토에서 발견한 두 실패 순서를 재현했다. 진행 중 mutation의 lineage를 보존해 실패한 후속 작업의 optimistic 상태를 이전 작업의 성공으로 오인하지 않도록 수정했다. |
| 저장 중 Guide Todo 변경 | 사용자 결정에 따라 저장 확인 전 mutation을 막고 저장 상태를 표시한다. enqueue 후 drain을 요청한다. |
| 실패 표시·영구 삭제 rollback | rollback 가능 여부와 요청 성공 여부를 분리한다. 더 최신 authoritative 삭제를 실패한 이전 요청이 복원하지 않는다. |
| ACK 지연·큐 진행 | 서버 커밋 결과와 ACK 지연을 구분하고 대기 drain·재시도 요청을 유지한다. 영구 오류는 terminal로 처리한다. |
| 편집 불가 화면 | unavailable 상태에서 취소 경로와 오류 설명을 유지한다. |
| chain shift 성공 영수증 복구 | 현재 권한을 확인하고 서버가 actor·대상·intent·원래 revision을 정확히 바인딩한다. 사용자 결정에 따라 검증 불가능한 과거 영수증은 fail-closed로 거절한다. |
| 소수초·반밀리초 revision 손실 | 원본 Firestore Timestamp를 Date로 바꾸기 전에 Admin SDK와 같은 밀리초를 확정한다. 원본 경계 27개에서 기존 Date 경유 경로의 14개 실패를 관측했고 수정 경로는 실제 Admin SDK와 27개 모두 일치했다. |
| 큰 Activity 기록 | 사용자 결정에 따라 완전한 before·after와 binding을 보수적 크기 상한으로 검사하고 첫 write 전에 거절한다. 메모·기록을 자르거나 기존 데이터를 옮기지 않는다. 실제 에뮬레이터에서 정상 50개 변경 저장과 큰 메모 요청 반복 거절 후 Todo·Activity·operation 불변을 확인했다. 클라이언트는 범위를 나누라는 오류를 표시하며 영구 재시도하지 않는다. |
| FIFO 정렬 누락 주장 | **오탐으로 거절.** 기존 codec은 `createdAt`, 동률 ID 순으로 이미 정렬한다. |
| `today` 인자가 날짜를 오염시킨다는 주장 | **오탐으로 거절.** 사용하지 않는 인자라는 사실만으로 실행 오류를 입증할 수 없다. |
| soft-delete와 archive alias | **오탐으로 거절.** 기존 도메인 계약과 명시적 테스트가 alias를 규정한다. |
| fixed 알림 64개 슬롯 독점 | **생산 경로 주장으로 거절.** 습관 최대 2개와 브리핑 4개로 fixed 최대는 6개다. |
| 활성 HabitStreak 사용자 데이터 누출 | **현재 활성 경로 주장으로 거절.** 해당 기록 API에 생산 호출이 없다. 비활성 기능 전체나 모든 과거 파일의 안전성을 입증한 것은 아니다. |
| OS 권한 토글·타임존이 큐를 지운다는 주장 | **미검증 전제로 남김.** OS 동작을 추측해 새 정책이나 불필요한 API를 추가하지 않았다. |

## 독립 검토

선행 전체 유지보수성 검토는 승인됐다. 첫 전체 정확성 검토는 완료·Undo 중첩 실패 회귀 한 건으로 차단됐고 위 수정 대상으로 삼았다. 수정 후 delta의 독립 정확성·보안 검토와 유지보수성 검토는 모두 **APPROVE**다. 두 검토자는 별도 스냅샷의 746파일 무결성을 확인했다.

정확성 검토자는 production ownership의 4,280개 완료 순서·성공/실패 조합, 이전 코드 RED와 현재 코드 GREEN, 초과 요청 6회 모두 첫 write 시도 0회, SDK protobuf 크기와의 56개 표본 대조를 직접 실행했다. 이 조합·표본 검사는 앱 전체 형식 증명이 아니다. 검토자의 Node 25 재실행과 부모 세션의 Node 20 결과는 구분했다. 최종 승인과 보고서 경로는 로컬 `.audit/final-review-verdicts.md`에 기록했다. 기존 승인을 수정된 소스의 승인으로 재사용하지 않았다.

## 재실행과 보존

```bash
PARENTODO_SIMULATOR_ID=C276D617-502E-40BD-84C2-50EF58A87E26 \
XCODEBUILD_DERIVED_DATA_PATH=/tmp/wt-audit-remediation \
PARENTODO_SKIP_KEYCHAIN_RESET=1 \
PARENTODO_BUILD_LOG="$PWD/.audit/reverification-build.log" \
./scripts/local-build.sh --skip-preflight

npx --yes --package=node@20 -c 'cd functions && npm test && npm run lint'
```

시뮬레이터 UUID는 이 작업이 소유한 로컬 자원이다. 다른 머신에서는 소유한 UUID를 명시한다. 로컬 로그·xcresult·manifest는 작업 worktree의 `.audit/`에 보존한다. 테스트는 에뮬레이터 없이 직접 실행하지 않는다.

기존 메인 디렉터리의 `.gitignore`, `AGENTS.md`, 빌드 스크립트 및 `.agents/`는 별도 로컬 백업으로 보존했다. 빌드 스크립트의 기존 로컬 TLA+ 훅도 사용자 변경으로 보존하되, 이 작업의 필수 검증이나 앱 전체 수학적 증명으로 계산하지 않는다. 원격 push·Firebase 배포·TestFlight 배포·운영 데이터 변경은 수행하지 않는다. 배포 전 보안 수동 리뷰는 별도 절차다.
