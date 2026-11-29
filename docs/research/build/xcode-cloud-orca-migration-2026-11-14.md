2026-11-22: 소유자 결정으로 Xcode Cloud 빌드를 제거했다. 이 문서는 조사 기록으로만 남긴다.

# Orca 멀티 에이전트와 Xcode Cloud 빌드 이전 방안

- 작성일: 2026-11-14
- 조사 시작 기준: `dev/build`의 `6d284639e0e5a4099f3b0fd254b780473da2b00c`
- 성격: 조사와 제안. 구현·계정 설정·배포 승인이 아니다.

## 1. 결론과 권장 범위

**Orca는 현재 Mac에서 작업을 배분하고, Xcode Cloud는 원격 저장소에 있는 커밋을 빌드하게 하는 구성이 가능하다. 다만 현재 빌드 절차 전체를 그대로 옮길 수는 없다.** Apple은 빌드 시작·상태·액션·산출물 API를 제공한다. 이를 Orca의 레인과 커밋에 연결하는 작은 조정 도구가 필요하다. [A1][A2][A3]

권장하는 첫 이전 대상은 **컴파일과 Firebase emulator가 필요 없는 Swift 유닛 테스트**다. 아카이브·업로드보다 먼저 검토하는 이유는 배포용 서명과 업로드 자격 증명을 초기 실험에서 분리할 수 있기 때문이다. UI 테스트는 사용자의 현재 조건대로 **실제 화면이 보이는 iPhone 18 Pro 시뮬레이터 한 대**에 남긴다. Cloud 테스트가 만든 스크린샷·결과 번들을 실시간 DeviceHub 화면과 같은 증거로 인정하지 않는다. Cloud의 문서화된 기능에서 이 실시간 화면 요건을 충족하는 수단을 확인하지 못했으므로, 현재 조건으로 UI 이전을 승인할 근거가 없다. [A4][A5]

이 기기·화면 조건은 사용자의 요구사항이다. 조사 기준 커밋은 UDID 형식과 최대 두 대의 부팅만 검사하며, 이 조건을 코드로 보장하지 않는다. 강제화 변경은 별도 `fix/visible-ui-tests` 레인에서 진행 중이다. [R7]

또한 이 저장소의 생성된 Xcode 프로젝트는 Git에 없다. Apple은 항상 존재하는 일관된 프로젝트 또는 워크스페이스를 요구하고, 동적으로 생성하는 도구 때문에 초기 설정과 이후 빌드가 실패할 수 있다고 명시한다. **프로젝트 인식 문제와 사용 가능한 Cloud Xcode 버전을 먼저 해결해야 한다.** `ci_post_clone.sh`에서 XcodeGen을 실행하면 모든 문제가 해결된다고 가정하면 안 된다. [A6][R1]

이 보고서에서는 커밋·푸시·유료 구독·워크플로 생성·Cloud 빌드·배포를 실행하지 않았다. `fix/visible-ui-tests` 작업 트리의 미완료 변경도 배포된 동작으로 취급하지 않는다.

## 2. Orca와 Cloud의 역할

```text
현재 Mac
  Orca 조정자
    ├─ 레인 A: worktree A → 커밋 A → BUILD_REQUEST
    ├─ 레인 B: worktree B → 커밋 B → BUILD_REQUEST
    └─ 레인 C: worktree C → 커밋 C → BUILD_REQUEST
             │
             ▼
    조정자가 검증할 커밋을 원격 참조에 고정
    요청 원장: lane + SHA + workflow + 설정 지문
             │
             ▼
Xcode Cloud
  공유 검증 workflow
    ├─ 커밋 A의 빌드 실행 → buildRunId A
    ├─ 커밋 B의 빌드 실행 → buildRunId B
    └─ 커밋 C의 빌드 실행 → buildRunId C
             │
             ▼
현재 Mac
  조정자: 실제 SHA·설정·필수 액션·테스트 실행 수 대조
    ├─ 실패: 해당 활성 레인에 로그와 결과 전달
    └─ 성공: 통합 후보의 증거로 보관
             │
             ▼
  통합 후보 커밋 검증
  + 로컬 iPhone 18 Pro 한 대에서 visible UI 검증
  + 독립 리뷰와 기존 릴리스 게이트 충족
             │
             ▼
  통합 판단 / 사용자가 요청한 경우에만 배포
```

이 구조는 제안이다. 레인 수만큼 Cloud workflow를 만드는 방식은 권장하지 않는다. 같은 검사라면 공유 검증 workflow로 시작하고, 배포 workflow만 분리한다. 레인은 코드를 작성하고 결과를 해석하며, 조정자만 Cloud 요청·상태 수집·최종 증거 연결을 담당한다.

실제 Cloud 동시 실행 수와 대기열 한도는 조사한 공개 자료에서 확정하지 못했다. Orca 레인 여러 개가 코드를 작성하는 것과 Cloud 빌드가 그 수만큼 즉시 동시에 시작되는 것은 별개다. 초기 동시 요청 수는 작은 값으로 제한하고, 계정에서 확인한 실행·대기·과금 결과로 정한다. [A7]

## 3. 커밋을 정확히 지정하는 방법

### 로컬 worktree를 직접 보내는 API는 없다

확인한 App Store Connect OpenAPI 요청은 workflow와 `sourceBranchOrTag` 또는 PR 관계를 사용한다. 임의의 로컬 경로·패치·미커밋 파일·직접 SHA를 제출하는 필드는 없다. 따라서 Cloud가 접근할 수 있는 원격 Git 참조가 필요하다. [A1][A6]

Orca 레인의 worktree를 그대로 Cloud VM에 연결하는 방식으로 설계하지 않는다. 레인이 검증할 커밋을 만든 뒤 원격에 게시해야 한다. 이번 요청은 조사이므로 그 게시 작업은 하지 않았다.

### 커밋별 고유 태그를 쓰는 안

제안하는 태그 이름은 `ci/<lane>/<full-sha>`다. 태그를 이동시키지 않고, Cloud에서 실제로 빌드한 SHA도 결과에서 확인한다. 이 방식은 계속 움직이는 레인 브랜치의 최신 head와 요청 커밋이 달라지는 위험을 줄인다.

다음은 구현 시의 예시이며 실행한 명령이 아니다.

```bash
SHA="$(git rev-parse HEAD)"
TAG="ci/<lane>/$SHA"
git push origin "$SHA:refs/tags/$TAG"
```

태그 푸시만으로 Cloud 빌드도 자동 시작하는 workflow 조건과 API 수동 시작을 함께 사용하면 중복 실행될 수 있다. 시작 조건은 한 방식으로 정해야 한다. 태그가 Cloud의 SCM 참조 목록에 나타나는 지연도 실제로 확인해야 한다.

### API 흐름

| 순서 | API 또는 판단 | 결과 |
|---|---|---|
| 소스 참조 찾기 | `GET /v1/scmRepositories/{id}/gitReferences` | 태그의 `scmGitReferences` id |
| 기존 실행 찾기 | `GET /v1/ciWorkflows/{id}/buildRuns` | 응답 불명 요청·중복 실행 대조 |
| 빌드 시작 | `POST /v1/ciBuildRuns` | `buildRunId` |
| 상태 확인 | `GET /v1/ciBuildRuns/{id}` | 실제 SHA, 진행·완료 상태 |
| 액션 확인 | `GET /v1/ciBuildRuns/{id}/actions` | 필수 빌드·테스트 액션의 결과 |
| 테스트 결과 확인 | `GET /v1/ciBuildActions/{id}/testResults` | 실제 테스트별 상태 확인, 페이지네이션 필요 |
| 산출물 수집 | `GET /v1/ciBuildActions/{id}/artifacts` | 결과 번들·로그 등의 메타데이터 |

이 엔드포인트와 요청 필드는 API 조사 레인이 공식 OpenAPI 스펙과 대조했다. 계정에 실제 빌드를 요청한 검증은 아니다. [A1][A2][A3]

빌드 시작 요청의 개념은 다음과 같다. id는 Git 태그 문자열이나 커밋 SHA가 아니라 Apple 리소스 id다.

```json
{
  "data": {
    "type": "ciBuildRuns",
    "relationships": {
      "workflow": {
        "data": { "type": "ciWorkflows", "id": "<workflow-id>" }
      },
      "sourceBranchOrTag": {
        "data": { "type": "scmGitReferences", "id": "<tag-reference-id>" }
      }
    }
  }
}
```

`executionProgress=COMPLETE`는 종료됐다는 뜻이고, `completionStatus=SUCCEEDED`가 성공 상태다. 그러나 전체 상태만으로 우리 검증을 통과시켜서는 안 된다. 선택한 필수 액션이 실제로 실행됐는지, 테스트가 0개였는지, 요청 SHA와 실제 SHA가 같은지도 확인해야 한다. [A2][R2]

`executedTests`는 단순한 전체 빌드 상태에서 만들지 않는다. 테스트 결과 API를 모든 페이지까지 읽어 필수 테스트의 상태를 확인하고, 다운로드한 xcresult의 실제 실행 요약에서 실행 수를 추출한다. 건너뛴 테스트를 실행 성공으로 세지 않고, 실행 수가 없거나 0이면 실패로 처리한다. API 결과와 xcresult는 같은 테스트의 표현이므로 두 개수를 더하지 않는다. [A13][R2]

## 4. Orca가 결과를 기다리고 작업을 이어가는 방법

조정자 쪽에 시작·상태 확인·수집 기능을 가진 작은 도구와 요청 원장 하나를 두는 안을 권장한다. 레인마다 API 키나 별도 웹 서버를 제공할 필요는 없다.

```text
BUILD_REQUEST
  lane, requestedSha, sourceRef, workflowId, configurationFingerprint

BUILD_RESULT
  lane, requestedSha, actualSha, workflowId, buildRunId,
  completionStatus, requiredActions, executedTests, evidencePath
```

`configurationFingerprint`는 제안한 식별자다. 같은 SHA라도 workflow의 검사 범위나 외부 환경 설정이 바뀌면 같은 검증이 아니다. 요청 시점의 workflow 설정, 선택한 Xcode 환경, destination 기기·런타임과 테스트 범위를 함께 기록한다. 나중에 수정된 workflow의 현재 설정을 과거 빌드의 설정으로 쓰지 않는다. 성공 결과 재사용은 같은 SHA·workflow·검증 설정일 때만 허용한다. 실패·취소·건너뜀·다른 검사 범위의 결과를 성공으로 재사용하지 않는다.

상태 대기는 조정자의 대화 턴마다 반복 조회하는 대신, 별도 상태 구독 명령이 담당하도록 한다. 처음에는 API 상태 확인만으로 시작할 수 있다. Webhook을 쓰려면 외부에서 접근 가능한 HTTPS 수신기가 필요하므로, 이미 그런 수신기가 있을 때 추가하는 편이 단순하다. Xcode Cloud는 생성·시작·종료 이벤트를 제공한다. [A8]

Webhook 메시지는 알림으로 취급하고, 최종 판정은 인증된 API 조회로 확인한다. 알려진 `buildRunId`가 메시지에 들어 있다는 사실만으로 발신자를 인증했다고 보지 않는다. API 요청의 응답을 받지 못했을 때도 즉시 POST를 반복하지 않고, 요청 원장과 기존 실행 목록으로 시작 여부를 먼저 확인한다.

이 목록은 `GET /v1/ciWorkflows/{id}/buildRuns` 또는 제품별 `GET /v1/ciProducts/{id}/buildRuns`로 읽는다. 전체 컬렉션 `GET /v1/ciBuildRuns`가 있다고 가정하지 않는다. 확인한 스펙에는 SHA 서버 필터가 없으므로 필요한 페이지를 읽고 클라이언트에서 SHA·workflow·설정을 대조한다. [A1]

Orca의 결과 전달 대상은 살아 있는 dispatch여야 한다. 이번 조사에서 완료된 dispatch에 `orchestration send`를 시도했을 때 `dispatch_inactive`로 거절됐다. 따라서 완료된 작업에 메시지를 보내면 워커가 자동 재개된다고 가정하지 않는다. 레인은 결과를 받을 동안 활성 작업을 유지하고, 이미 끝난 레인의 늦은 결과는 조정자가 보관한 뒤 새 작업에 연결한다.

확인한 공식 API 스펙에는 빌드 취소 전용 엔드포인트가 없다. 취소를 자동화할 수 있다고 가정하지 말고, 필요하면 App Store Connect/Xcode UI에서 처리하는 항목으로 둔다. 실제 계정의 권한과 자동 취소 동작은 별도 검증 대상이다. [A1]

## 5. 현재 절차에서 옮길 부분과 남길 부분

| 현재 작업 | 첫 단계의 실행 위치 | 필요한 변경 또는 조건 |
|---|---|---|
| 앱 컴파일 | Xcode Cloud 후보 | 사용 가능한 Xcode 환경, 프로젝트 인식, 의존 도구 확인 |
| Swift 유닛 테스트 | Xcode Cloud 후보 | Integration·UI가 제외된 공유 test plan, 직렬 실행, 실행 수·coverage 수집 |
| SwiftLint·ArchitectureRules·코드 생성 검사 | Cloud 빌드에 포함 검토 | 도구 버전과 설치 경로 고정, 현재 검사를 유지 |
| iOS와 Firebase emulator 통합 테스트 | 우선 현재 Mac | Java·Firebase CLI와 테스트 VM의 서비스 수명 검증 후 별도 판단 |
| Functions·Firestore Rules·TLA+ 검사 | 우선 현재 Mac | Node·Java 중심 검사는 후속 범용 CI 이전 후보 |
| UI 테스트·화면 접근성 감사·녹화 | 현재 Mac의 iPhone 18 Pro 시뮬레이터 한 대 | 실제 GUI 확인, 동시에 한 UI 실행, 기존 증거 절차 유지 |
| 독립 리뷰·최종 릴리스 영수증 봉인 | 현재 조정자 | Cloud 결과를 기존 게이트와 연결하는 증거 계약 필요 |
| 아카이브 | 후속 Cloud 후보 | 자동 서명과 설정 분리 검증 |
| TestFlight·Firebase 배포 | 기존 수동 경계 유지 | 이번 조사로 자동 배포를 켜지 않음 |

Cloud의 Test 액션은 테스트용 빌드도 수행하므로, 동일 목적의 Build 액션을 반드시 추가할 필요는 없다. 초기 컴파일 확인 후 유닛 검사로 확대할 때 불필요한 중복 액션과 과금을 피한다. [A4]

Node·Java·Firebase 작업이 Cloud에서 기술적으로 불가능하다는 판정은 아니다. 현재 스크립트는 로컬 경로·프로세스·포트·수명에 의존하므로 그대로 이전할 수 없고, 해당 실행 환경의 실험을 아직 하지 않았다는 뜻이다. [R2][R3][A9]

유닛 검사에서도 현재 pass의 `-parallel-testing-enabled NO` 조건을 보존한다. 이 저장소는 프로세스 전역 알림 상태를 다루는 suite의 순서 의존 문제 때문에 이 조건을 사용한다. Cloud test plan에서도 동등한 직렬 실행 설정이 실제로 적용되는지 확인해야 한다. 통합 검사 확대 시에도 같은 조건을 유지한다. [R2]

## 6. 저장소에서 먼저 해결해야 할 것

### 프로젝트와 의존성

`.gitignore:105`는 생성된 `Parentodo.xcodeproj/project.pbxproj`를 제외한다. `project.yml`이 현재 프로젝트 생성의 출처다. Cloud 초기 설정과 새 체크아웃이 인식할 수 있는 안정적인 프로젝트를 어떻게 제공할지 결정해야 한다. [R1][A6]

`parentodo-ios/project.yml:5`에는 `xcodeVersion: "16.0"` 선언이 있고, 같은 파일 137행의 주석에는 Xcode 27.3 전제가 있다. 이 선언의 의도와 실제 선택할 Cloud 툴체인을 대조하고, 생성 결과의 차이를 확인해야 한다. 선언값 하나로 실제 컴파일러 버전이나 Cloud 가용 버전을 추정하지 않는다. [R1]

검토할 첫 안은 **재현 가능한 생성 프로젝트와 공유 scheme을 저장소에 제공하고, XcodeGen 결과가 어긋나지 않게 확인하는 방식**이다. 생성 결과를 추적하는 비용이 생기므로 기존 생성 정책과 함께 검토해야 한다. 생성 정책을 유지한 채 후처리 스크립트만 추가하는 안은 Cloud 초기 프로젝트 발견부터 입증해야 한다. 둘 다 아직 구현하지 않았다.

Cloud용 `ci_scripts`는 프로젝트 옆에 둔다. 도구 설치, Firebase plist 준비, 경로 변경이 필요하다. Apple은 사용자 정의 스크립트와 의존 도구 설치를 지원하지만 `sudo`는 허용하지 않는다. 자동 서명 요구와 현재 Fastlane `match`·수동 서명 설정도 맞춰야 한다. 비밀 키·인증서·`.env`를 Git에 넣어 해결하지 않는다. [A6][A9][R4]

### 에뮬레이터와 액션 수명

현재 통합 테스트는 localhost emulator와 같은 실행 흐름을 전제한다. Cloud는 액션별 임시 환경을 사용하고, Test 액션은 테스트 빌드와 실제 실행을 두 단계로 나눈다. 실제 테스트 단계에는 소스 코드가 없다. [R2][R3][A4]

따라서 pre-build 스크립트에서 emulator를 띄우면 테스트 VM에서도 그 프로세스와 포트가 살아 있다고 가정할 수 없다. 설치 가능 여부와 별개로, 테스트가 실행되는 환경에서 emulator를 시작·연결·종료하는 방법을 입증해야 한다. 이 조건을 입증하기 전에는 기존 통합 검사를 Cloud 성공으로 대체하지 않는다.

### 영수증과 경로

현재 `release-verify.sh`는 `dev/build`, 깨끗한 트리, 지정한 시뮬레이터와 HEAD를 요구한다. 리뷰 영수증은 Git common 디렉터리, 릴리스 증거는 `/tmp`, coverage는 xcresult의 절대 경로에 연결된다. 기능 브랜치의 Cloud 초록 상태는 현재 릴리스 영수증과 같은 계약이 아니다. [R5][R6]

처음에는 Cloud 결과를 추가 증거로만 사용하고 최종 로컬 게이트를 유지한다. 이후 중복 컴파일을 제거하려면 원본 테스트 결과를 다운로드하고, SHA·액션·설정·해시를 검증하는 명시적 어댑터가 필요하다. 경로만 바꾸거나 영수증의 기대 SHA를 이전 커밋으로 돌리는 방법은 쓰지 않는다.

계보 검사는 필요한 Git 이력이 있어야 한다. Cloud 체크아웃이 얕으면 리뷰 base와 head의 조상 관계를 판정할 이력이 없을 수 있다. Cloud에서 이 검사를 수행한다면 필요한 이력을 먼저 확보하거나, 전체 이력이 있는 조정자에서 검증해야 한다. 이력 부족을 영수증 검사 생략으로 처리하지 않는다. [R6]

사용자 정의 스크립트의 임의 산출물은 Cloud의 다운로드 아티팩트가 된다고 가정하지 않는다. 공식 xcresult·로그는 Cloud 아티팩트 API로 수집하고, 별도 영수증은 조정자가 검증한 결과에서 생성하거나 별도 보관 경로를 설계한다. 장기 보관이 필요한 증거는 다운로드해야 한다. Apple의 안내상 빌드 아티팩트 보관은 완료 후 30일이다. [A3][A5][A9]

## 7. 비용과 처리량

아래는 조사일의 Apple 공개 미국 달러 가격이다. 실제 계정의 통화·세금·구독 조건은 확인하지 않았다. [A7]

| 월 compute hours | 공개 가격 |
|---|---|
| 25 | Apple Developer Program에 포함 |
| 100 | US$49.99/월 |
| 250 | US$99.99/월 |
| 1,000 | US$399.99/월 |
| 10,000 | US$3,999.99/월 |

Compute 사용량은 병렬 실행한 액션들의 시간 합으로 생각해야 한다. 병렬화로 사람이 기다리는 시간이 줄어도, 과금 시간이 같은 비율로 줄어드는 것은 아니다. 사용하지 않은 시간은 이월되지 않는다. [A7][A10][A11]

다음은 실제 측정값이 아닌 가정 예산이다. 빌드당 모든 액션의 합산 사용시간을 15분, 작업일을 월 20일로 가정했다.

| 하루 Cloud 실행 횟수 | 계산 | 가정 월 사용량 |
|---|---|---|
| 5회 | 5 × 20 × 15 ÷ 60 | 25시간 |
| 10회 | 10 × 20 × 15 ÷ 60 | 50시간 |

이 표는 로컬 빌드 시간으로 Cloud 속도를 추정한 것이 아니다. 실제 Cloud 액션 사용량이 가정의 두 배면 필요한 시간도 두 배가 된다. 계정에서 확인한 액션별 사용시간과 대기시간으로 다시 계산해야 한다.

Orca 레인마다 사소한 수정 때마다 빌드를 요청하면 쿼터를 빨리 쓴다. 로컬에서 값싼 정적 검사를 먼저 하고, 의미 있는 검증 단위가 준비됐을 때 요청한다. 같은 커밋과 같은 설정의 이미 확인한 성공 결과는 재사용한다.

## 8. 단계별 도입과 완료 기준

| 단계 | 할 일 | 다음 단계로 갈 증거 |
|---|---|---|
| 환경 확인 | 계정의 Xcode·macOS 환경, 권한, 저장소 연결 확인 | 현재 소스를 지원하는 툴체인과 프로젝트를 선택할 수 있음 |
| 프로젝트 준비 | 안정적인 프로젝트·공유 scheme·의존 도구 준비 | 새 원격 체크아웃을 Cloud가 인식함 |
| 컴파일 실험 | 배포 없는 검증 workflow로 고정 참조 빌드 | 요청 SHA와 실제 SHA가 같고, 빌드 결과 수집 가능 |
| 유닛 실험 | emulator·UI가 없고 직렬 실행하는 test plan 사용 | 건너뜀을 제외한 실제 실행 수가 0보다 크고, 필수 테스트·xcresult·coverage 확인 |
| Orca 연결 | 요청 원장과 API 상태 수집·레인 결과 전달 | 서로 다른 커밋의 결과가 섞이지 않고 실패를 올바른 레인에 돌려줌 |
| 통합 판단 | Cloud 증거와 로컬 UI·리뷰·릴리스 게이트 연결 | 다른 SHA·다른 설정·검사 누락 결과를 거부함 |
| 후속 확대 | 통합 테스트 VM·서명·아카이브 검증 | 각 범위를 실제로 검증한 뒤에만 로컬 작업을 줄임 |

초기 실험은 배포 없는 workflow로 한다. TestFlight 업로드나 Firebase 배포를 첫 이전 단계에 섞지 않는다. UI 테스트를 Cloud로 옮기는 단계는 현재 요구사항에 포함하지 않는다.

## 9. 반대 관점 검토와 보류한 주장

| 검토한 주장 | 판단 |
|---|---|
| Cloud가 UI 테스트를 지원하니 visible UI 조건도 만족한다 | 채택하지 않음. 테스트 결과와 실행 중 기기 화면은 다른 조건 |
| 공개 릴리스 노트에 Xcode 27이 없으니 계정에도 없다 | 채택하지 않음. 오래되거나 불완전한 문서의 부재로 현재 환경을 확정할 수 없음 |
| 같은 SHA의 초록이면 어느 workflow 결과든 재사용한다 | 채택하지 않음. 검사 범위와 외부 설정이 다를 수 있음 |
| 기능 브랜치 Cloud 성공을 릴리스 영수증으로 바로 쓴다 | 채택하지 않음. 현재 브랜치·리뷰·coverage·경로 계약과 다름 |
| Firebase와 TLA+는 Cloud에서 실행 자체가 불가능하다 | 채택하지 않음. 현재 스크립트의 이전과 서비스 수명을 검증하지 않은 상태 |
| 완료된 Orca dispatch에 보내면 워커가 자동 재개된다 | 이 세션의 CLI에서 거절됨. 활성 채널 또는 새 작업 연결 필요 |

세 조사 레인의 결과를 종합하면서, API 보고서의 “실기기” 표현은 사용자 요구인 “시뮬레이터”와 구분했다. SHA의 마지막 글자를 제거하는 식을 앞부분 추출로 설명한 예시는 최종안에 사용하지 않았다. 문서에 없는 live GUI나 자동 취소 API를 구현 가능한 기능처럼 제안하지 않았다.

## 10. 미검증 범위

- 계정에서 실제 선택 가능한 Xcode 버전, Cloud 머신 사양과 동시 빌드 한도.
- iPhone 18 Pro Cloud destination 제공 여부. 제공되더라도 visible UI 조건을 충족했다는 뜻은 아니다.
- 프로젝트 발견과 XcodeGen 정책 변경의 실제 호환성.
- 체크아웃의 Git 이력 깊이, 필요한 조상 이력 확보 방법과 생성 프로젝트 버전 선언의 의도.
- 태그 게시 후 SCM 참조가 보이기까지의 시간, API 키의 최소 역할과 실제 rate limit.
- Cloud 테스트 단계에서 emulator를 유지하는 방법과 결과.
- 동일 소스·목적지·캐시 조건의 로컬 대비 성능, 실제 월 사용량.
- 아카이브 자동 서명과 TestFlight 업로드의 기존 배포 절차 호환성.

이 항목은 실제 Cloud 실험 전에 확정할 수 없다. 이번 보고서의 남은 구현·실험 범위이며, 이미 성공한 이전으로 보고하지 않는다.

## 11. 출처와 조사 기록

외부 출처는 Apple 공식 자료이며 접근일은 2026-11-14다. 가격·버전·API는 이후 바뀔 수 있다.

| ID | 출처 | 확인한 범위 |
|---|---|---|
| A1 | [App Store Connect 공식 OpenAPI 스펙](https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip), [빌드 시작 요청](https://developer.apple.com/documentation/appstoreconnectapi/cibuildruncreaterequest) | 생성 요청, branch/tag 관계, 엔드포인트 목록 |
| A2 | [CiBuildRun](https://developer.apple.com/documentation/appstoreconnectapi/cibuildrun) | 실제 커밋, 진행·완료 상태, 액션 관계 |
| A3 | [Build Actions](https://developer.apple.com/documentation/appstoreconnectapi/build-actions), [Artifacts](https://developer.apple.com/documentation/appstoreconnectapi/artifacts) | 액션 결과와 산출물 수집 |
| A4 | [워크플로 액션 구성](https://developer.apple.com/documentation/xcode/configuring-your-xcode-cloud-workflow-s-actions) | 액션별 임시 환경, 테스트의 두 단계, 중복 Build 액션 불필요 |
| A5 | [첫 workflow 구성](https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow) | 결과 번들·스크린샷과 아티팩트 보관 |
| A6 | [프로젝트 준비](https://developer.apple.com/documentation/xcode/setting-up-your-project-to-use-xcode-cloud) | 지속적으로 존재하는 프로젝트, 공유 scheme, 원격 저장소, 자동 서명 |
| A7 | [Xcode Cloud 소개와 요금](https://developer.apple.com/xcode-cloud/) | 포함 시간, 가격, compute hour 개념 |
| A8 | [Xcode Cloud webhook](https://developer.apple.com/documentation/xcode/configuring-webhooks-in-xcode-cloud) | 외부 HTTPS 수신기, 생성·시작·종료 이벤트 |
| A9 | [사용자 정의 스크립트](https://developer.apple.com/documentation/xcode/writing-custom-build-scripts), [의존성 준비](https://developer.apple.com/documentation/xcode/making-dependencies-available-to-xcode-cloud) | ci_scripts, 도구 설치·권한·산출물 수명 |
| A10 | [Get the most out of Xcode Cloud, WWDC22](https://developer.apple.com/videos/play/wwdc2022/110374/) | 병렬 액션과 합산 compute 사용량 |
| A11 | [Get started](https://developer.apple.com/xcode-cloud/get-started/) | 포함 시간과 미사용 시간 이월 없음 |
| A12 | [환경 변수](https://developer.apple.com/documentation/xcode/environment-variable-reference) | CI 커밋·빌드·결과 번들 경로 식별 |
| A13 | [CiTestResult](https://developer.apple.com/documentation/appstoreconnectapi/citestresult), [Build Actions](https://developer.apple.com/documentation/appstoreconnectapi/build-actions) | 테스트별 결과와 액션의 testResults 관계 |

저장소 근거는 모두 위 기준 커밋의 파일 위치다.

| ID | 파일 위치 | 확인한 내용 |
|---|---|---|
| R1 | `.gitignore:105`, `parentodo-ios/project.yml` | 생성 프로젝트 제외와 XcodeGen 설정 |
| R2 | `scripts/build/lib/test-passes.sh` at 996e3026, lines 38-48,225-237,255-330,354-466 | 세 테스트 pass, emulator 초기화, 실행 수, coverage 산출물 |
| R3 | `scripts/dev/emulator-lib.sh:78-94`, `scripts/build/build-slot.sh`의 `leased_slots`~`choose_derived_data` | localhost 포트·프로세스·슬롯 상태 |
| R4 | `parentodo-ios/fastlane/Fastfile:40-107,115-174` | plist, match, 서명, 아카이브, 업로드 |
| R5 | `scripts/release/release-verify.sh:18-61` | 브랜치·HEAD·시뮬레이터·릴리스 게이트 |
| R6 | `scripts/review/review-receipt.sh` 의 `RECEIPTS_DIR`, `cmd_record`, `scripts/review/lib/verify-report.sh` 의 `receipt_reports` | 리뷰 영수증과 보고서 경로·실행 수 |
| R7 | `scripts/build/local-build.sh:250-254`, `scripts/build/sim-guard.sh:30,158` | 기준 커밋에서의 UDID 형식 검사와 부팅 상한 |

병렬 조사 기록은 별도 작업 트리에서 작성됐다. 그 작업 트리는 제거됐고, 세 보고서는 이 저장소 `docs/research/build/`에 복원했다. 세 레인 모두 같은 기준 커밋에서 시작했다.

- `xcloud-research`: `docs/research/build/xcode-cloud-platform-evidence-2026-11-14.md`
- `xcloud-build`: `docs/research/build/xcode-cloud-pipeline-evidence-2026-11-14.md`
- `xcloud-api`: `docs/research/build/xcode-cloud-orca-evidence-2026-11-14.md`

원본 레인 보고서보다 이 문서의 근거 강도·시뮬레이터 구분·재사용 조건을 최종 판단으로 사용한다. 구현 시에는 계정 확인과 위 완료 기준을 다시 적용한다.

## 통합 기록 (2026-11-14)

이 문서 본문은 `6d284639` 시점의 조사 스냅샷이다. 조사 이후 저장소 변경은 아래처럼 병합됐다.

- visible UI 강제: `1c3d2110`으로 병합.
- cov-ui 사용자 흐름 수정과 구조 검사(scanner) 교정: `b8a47de`로 병합.
- 최종 로컬 gate: `b8a47de`에서 통과.
- 원본 조사 워크트리: 제거됨. 세 레인 보고서는 이 저장소의 `docs/research/build/`에 복원했다.

이 문장들은 저장소 변경과 로컬 검증만 기록한다. **Xcode Cloud 이전이 구현됐다는 뜻이 아니다.** 본문의 미검증 범위(10장)와 단계별 완료 기준(8장)은 그대로 유효하다.
