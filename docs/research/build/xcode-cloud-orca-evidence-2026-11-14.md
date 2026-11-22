2026-11-22: 소유자 결정으로 Xcode Cloud 빌드를 제거했다. 이 문서는 조사 기록으로만 남긴다.

# Xcode Cloud를 Orca 멀티 에이전트 레인에서 트리거·관찰하는 방법

- 작성일: 2026-11-14
- 상태: 연구·제안 문서. 앱 동작 계약이나 정책이 아니다.
- 범위: Orca 레인이 Xcode Cloud 빌드를 시작하고 결과를 게이트 증거로 가져오는 최소 구조.
- 권한: 이 문서는 커밋·푸시·클라우드 빌드 트리거·워크플로 생성·App Store Connect 상태 변경·머지·배포를 승인하지 않는다. 작성 중 자격 증명을 사용하지 않았고 실제 API 호출로 빌드를 시작하지 않았다.

## 근거 표기

| 표기 | 의미 |
|------|------|
| `[문서]` | Apple 공식 문서 또는 공식 OpenAPI 스펙에서 직접 확인했다. |
| `[레포]` | 이 저장소의 문서·스크립트에서 확인했다. |
| `[제안]` | 이 문서가 제안하는 어댑터나 운영 규칙이다. 아직 코드가 없다. |
| `[미검증]` | 공식 문서에 명시가 없거나, 실제 호출·실행으로 확인하지 않았다. |

공식 API 근거는 2026-11-14에 내려받은 App Store Connect OpenAPI 스펙 4.6(`openapi.oas.json`)과 Apple Developer 문서 페이지다. 스펙 파일은 저장소에 넣지 않았고 임시 경로에서만 읽었다.

## 결론 요약

1. `[문서]` App Store Connect API로 Xcode Cloud 빌드를 시작할 수 있다. `POST /v1/ciBuildRuns`에 `workflow` 관계를 넣으면 201과 `ciBuildRuns` id를 돌려준다.
2. `[문서]` 빌드 실행은 `GET /v1/ciBuildRuns/{id}`로 읽는다. `executionProgress`(PENDING/RUNNING/COMPLETE)와 `completionStatus`(SUCCEEDED/FAILED/ERRORED/CANCELED/SKIPPED)가 상태의 기준이다.
3. `[문서]` 소스는 branch 또는 tag 참조(`scmGitReferences`)로만 지정한다. 커밋 SHA를 직접 넣는 필드는 없다. 로컬 작업 트리나 패치를 올리는 필드도 없다. 따라서 원격 Git에 푸시된 커밋만 빌드할 수 있다.
4. `[문서]` Xcode Cloud 웹훅은 `BUILD_CREATED`, `BUILD_STARTED`, `BUILD_COMPLETED`를 보낸다. 웹훅은 Xcode 또는 App Store Connect UI에서 만들고, 제품당 최대 5개다. App Store Connect API의 `webhooks` 리소스는 이 빌드 이벤트를 다루지 않는다.
5. `[문서]` App Store Connect API에는 빌드 실행 취소 엔드포인트가 없다. `cancelReason` 속성만 읽을 수 있다. 취소는 Xcode/App Store Connect UI에서 한다.
6. `[문서]` `ciBuildRuns`는 컬렉션 전체 목록 엔드포인트가 없다. 목록은 `GET /v1/ciProducts/{id}/buildRuns` 또는 `GET /v1/ciWorkflows/{id}/buildRuns`로만 읽는다.
7. `[제안]` 레인은 커밋마다 고유 태그를 푸시하고, 코디네이터만 ASC API를 호출한다. 코디네이터는 `(lane, commitSha)`를 원장에 적고 `buildRunId`를 매핑한다. 공유 워크플로 1개로 시작하고, 레인별 워크플로는 액션이나 환경이 실제로 다를 때만 만든다.
8. `[제안]` 실제 iPhone 18 Pro의 가시 GUI가 필요한 UI 게이트는 클라우드가 대신할 수 없다. 클라우드 게이트(빌드·단위·통합·아카이브)와 기기 UI 게이트(실기기 1대, 가시 GUI)를 분리한다.

## 1. 확인된 리소스와 엔드포인트

`[문서]` OpenAPI 4.6 기준이다. 메서드와 경로를 그대로 적는다.

| 용도 | 메서드·경로 | 비고 |
|------|-------------|------|
| 제품 목록 | `GET /v1/ciProducts` | `filter[productType]`, `filter[app]` 지원 |
| 제품의 워크플로 목록 | `GET /v1/ciProducts/{id}/workflows` | 워크플로 id를 여기서 얻는다 |
| 워크플로 읽기 | `GET /v1/ciWorkflows/{id}` | 저장소 관계 포함 가능 |
| 워크플로 생성 | `POST /v1/ciWorkflows` | 2026-11-14 스펙에 존재 |
| 워크플로 수정 | `PATCH /v1/ciWorkflows/{id}` | 2026-11-14 스펙에 존재 |
| 워크플로 삭제 | `DELETE /v1/ciWorkflows/{id}` | 2026-11-14 스펙에 존재 |
| 워크플로의 빌드 목록 | `GET /v1/ciWorkflows/{id}/buildRuns` | SHA 필터 없음 |
| 제품의 빌드 목록 | `GET /v1/ciProducts/{id}/buildRuns` | SHA 필터 없음 |
| 빌드 시작 | `POST /v1/ciBuildRuns` | 201 응답 |
| 빌드 읽기 | `GET /v1/ciBuildRuns/{id}` | 상태·커밋·이슈 수 |
| 빌드 액션 목록 | `GET /v1/ciBuildRuns/{id}/actions` | BUILD/TEST/ANALYZE/ARCHIVE |
| 빌드가 만든 App Store 빌드 | `GET /v1/ciBuildRuns/{id}/builds` | TestFlight 빌드와 연결 |
| 액션 읽기 | `GET /v1/ciBuildActions/{id}` | |
| 액션 아티팩트 | `GET /v1/ciBuildActions/{id}/artifacts` | |
| 아티팩트 읽기 | `GET /v1/ciArtifacts/{id}` | `downloadUrl` 포함 |
| 액션 이슈 | `GET /v1/ciBuildActions/{id}/issues` | 정적 분석·빌드 오류 |
| 액션 테스트 결과 | `GET /v1/ciBuildActions/{id}/testResults` | |
| SCM 제공자 | `GET /v1/scmProviders` | |
| 저장소 | `GET /v1/scmRepositories` | |
| 저장소의 Git 참조 | `GET /v1/scmRepositories/{id}/gitReferences` | branch/tag 목록 |
| Git 참조 읽기 | `GET /v1/scmGitReferences/{id}` | `name`, `canonicalName`, `kind`, `isDeleted` |

`[문서]` 존재하지 않는 것도 확인했다. `GET /v1/ciBuildRuns` 컬렉션 목록, `PATCH /v1/ciBuildRuns/{id}`, `DELETE /v1/ciBuildRuns/{id}`, 빌드 취소 전용 경로는 스펙에 없다.

## 2. 빌드 실행 생성 요청

`[문서]` 요청 본문은 `CiBuildRunCreateRequest`다. `data.type`은 필수이고 값은 `ciBuildRuns`다.

```json
{
  "data": {
    "type": "ciBuildRuns",
    "attributes": { "clean": true },
    "relationships": {
      "workflow": {
        "data": { "type": "ciWorkflows", "id": "<workflow-uuid>" }
      },
      "sourceBranchOrTag": {
        "data": { "type": "scmGitReferences", "id": "<git-reference-uuid>" }
      }
    }
  }
}
```

- `attributes.clean`은 선택이다. `true`면 클린 빌드를 요청한다.
- `relationships.workflow`로 워크플로를 지정한다. Apple 예제는 `workflow`만 넣는다.
- `relationships.sourceBranchOrTag`는 선택이다. 생략할 수 있다. `[미검증]` 생략 시 정확히 어떤 참조가 선택되는지는 실제 호출로 확인하지 않았다.
- `relationships.pullRequest`는 PR 빌드용 선택 관계다.
- `relationships.buildRun`은 기존 빌드 실행을 관계로 넣는 선택 필드다. 문서 설명은 "생성하는 Build Runs 리소스와 관계시키는 Build Runs 리소스" 수준이다. 재실행 용도로 보이지만 `[미검증]` 동작은 확인하지 않았다.
- 성공 응답은 201이고 `data.id`가 `buildRunId`다. 응답에는 `number`, `sourceCommit.commitSha`, `executionProgress`, `completionStatus`, `startReason`이 포함된다. API로 시작한 빌드의 `startReason`은 예제에서 `MANUAL`이다.

## 3. 소스 참조, 저장소 접근, 푸시 요구

`[문서]` Xcode Cloud는 원격 Git 저장소가 필요하다. 지원 SCM은 GitHub/GitHub Enterprise, GitLab/self-managed GitLab, Bitbucket Cloud/Bitbucket Server다. Xcode Cloud가 저장소에 접근하도록 앱 설치나 권한 부여가 먼저 되어 있어야 한다.

`[문서]` 빌드 실행의 소스 지정 수단은 `scmGitReferences`다. `ScmGitReference`의 `kind`는 `BRANCH` 또는 `TAG`이고, `canonicalName`, `name`, `isDeleted`를 읽을 수 있다.

따라서 다음은 API로 할 수 없다.

- 로컬 작업 트리의 uncommitted 변경을 그대로 빌드에 넣기. 요청 본문에 경로·패치·파일 필드가 없다.
- 임의의 커밋 SHA를 직접 지정하기. SHA를 받는 필드가 없다.
- 원격에 없는 커밋 빌드하기. 참조가 원격에 있어야 한다.

`[제안]` 레인 커밋을 정확히 고정하려면 커밋마다 고유 태그를 푸시한다.

```sh
SHA="$(git rev-parse HEAD)"
TAG="ci/lane-<lane>/${SHA%????????????}"   # 앞 12자리
git push origin "HEAD:refs/tags/${TAG}"
```

- 태그는 브랜치보다 이동 위험이 낮다. 태그를 force-push로 옮기지 않는 규칙이 필요하다.
- `[미검증]` 푸시 직후 `GET /v1/scmRepositories/{id}/gitReferences`에 새 태그가 바로 보이는지는 실제 호출로 확인하지 않았다. 보이지 않으면 짧은 재시도 후 실패로 처리한다.
- `[미검증]` 브랜치 참조를 지정하면 빌드 시작 시점의 브랜치 head가 빌드된다고 이해했지만, Apple 문서에 그 문장을 직접 확인하지는 못했다. 태그 고정이 이 불확실성을 줄인다.

## 4. 관측 방법

### 4.1 폴링

`[문서]` 가장 단순한 관측은 `GET /v1/ciBuildRuns/{id}`다.

```sh
curl -sS \
  -H "Authorization: Bearer ${ASC_JWT}" \
  "https://api.appstoreconnect.apple.com/v1/ciBuildRuns/${BUILD_RUN_ID}?fields%5BciBuildRuns%5D=number,sourceCommit,executionProgress,completionStatus,issueCounts,startReason,cancelReason"
```

- `executionProgress`가 `COMPLETE`가 될 때까지 30~60초 간격으로 읽는다.
- `completionStatus`가 최종 판정이다. `SUCCEEDED`만 통과로 본다.
- `issueCounts`에는 `analyzerWarnings`, `errors`, `testFailures`, `warnings`가 있다.
- 종료 후 `GET /v1/ciBuildRuns/{id}/actions`로 액션별 결과를 읽고, 필요한 액션의 아티팩트·테스트 결과·이슈를 읽는다.

`[문서]` 레이트 리밋은 API 키 단위다. 모든 응답의 `X-Rate-Limit` 헤더에 `user-hour-lim`, `user-hour-rem`이 있다. 예시는 시간당 3500회이고 실제 한도는 달라질 수 있다. 초과하면 429와 `RATE_LIMIT_EXCEEDED`가 온다. 폴링 간격을 고정하고 429를 재시도 대상으로 처리한다.

### 4.2 Xcode Cloud 웹훅

`[문서]` Xcode Cloud는 빌드를 생성·시작·종료할 때 웹훅을 보낸다. 이벤트 타입은 `BUILD_CREATED`, `BUILD_STARTED`, `BUILD_COMPLETED`, `UNRECOGNIZED`다.

- 웹훅은 Xcode의 Report navigator 또는 App Store Connect의 Xcode Cloud > Settings > Webhooks에서 만든다.
- 제품당 최대 5개다.
- 수신 서버가 재시도 가능한 서버 오류를 내거나 30초 안에 응답하지 않으면 성공할 때까지 다시 보낸다.
- 페이로드에는 `webhook`, `metadata`, `app`, `ciWorkflow`, `ciProduct`, `ciBuildRun`, `ciBuildActions`, SCM 정보가 들어간다. `ciBuildRun.attributes.sourceCommit.commitSha`와 `id`가 있으므로 `buildRunId`와 SHA를 바로 대조할 수 있다.
- `[문서]` Xcode Cloud 웹훅에는 ASC API 웹훅 같은 `secret`/HMAC 서명 절차가 문서화되어 있지 않다. 노출되면 안 되는 공개 HTTPS 엔드포인트와 추측하기 어려운 URL을 쓰고, 페이로드의 `ciBuildRun.id`를 코디네이터 원장과 대조해 위조 요청을 걸러야 한다.
- `[문서]` App Store Connect API의 `webhooks` 리소스 이벤트 타입은 앱 상태, 빌드 업로드, 베타 빌드, 베타 피드백, 백그라운드 에셋, 마켓플레이스다. `ciBuildRuns` 이벤트는 없다. 두 웹훅을 혼동하지 않는다.

`[제안]` 단일 개발자 최소 구조에서는 폴링을 기본으로 한다. 공개 HTTPS 수신기가 이미 있을 때만 웹훅을 추가한다. 웹훅을 쓰더라도 최종 판정은 `GET /v1/ciBuildRuns/{id}`로 한 번 더 확인한다.

### 4.3 알림

`[문서]` 이 문서에서 확인한 공식 알림 수단은 Xcode Cloud 웹훅과 폴링이다. Xcode Cloud의 이메일·Slack 알림 설정은 공식 API 문서 범위에서 확인하지 않았다. `[미검증]` UI 알림 기능의 세부 동작은 이번 조사에서 확인하지 않았다.

## 5. 취소, 동시성, 큐

### 5.1 취소

`[문서]` App Store Connect API에는 빌드 실행 취소 엔드포인트가 없다. `CiBuildRun`의 `cancelReason`은 `AUTOMATICALLY_BY_NEWER_BUILD` 또는 `MANUALLY_BY_USER`를 읽을 수만 있다.

`[제안]` 취소가 필요하면 Xcode 또는 App Store Connect UI에서 사람이 한다. 자동 취소가 필요한 흐름을 API만으로 설계하지 않는다. 레인은 "취소 요청"을 코디네이터에 보내고, 코디네이터는 UI 조작이 필요한 작업으로 표시한다.

`[문서]` 워크플로의 `branchStartCondition`에는 `autoCancel`이 있다. 새 커밋이 오면 이전 빌드를 자동 취소하는 설정이다. 다만 이것은 브랜치 시작 조건의 동작이고, API로 수동 시작한 빌드에도 똑같이 적용되는지는 `[미검증]`이다.

### 5.2 동시성과 큐

`[문서]` Xcode Cloud는 시작 조건이 빌드를 큐에 넣는다고 설명한다. 과금 단위는 compute hour이고, 무료 25 compute hours/월을 포함한 구독 플랜이 있다. 미사용 시간은 다음 달로 이월되지 않는다.

`[미검증]` 동시에 실행되는 빌드 수의 공식 상한을 Apple 공개 문서에서 확인하지 못했다. 서드파티 글의 숫자는 근거로 쓰지 않는다.

`[제안]` 운영 규칙은 문서의 상한에 기대지 않는다.

- 레인당 클라우드 빌드 1개만 진행 중으로 둔다.
- 코디네이터가 `(lane)` 잠금을 잡고 POST 한다.
- 같은 레인에 새 커밋이 오면 이전 빌드는 끝날 때까지 관찰만 하고, 새 빌드는 이전 빌드 종료 후 시작한다.
- 제품 전체 동시 빌드 수는 보수적으로 1~2로 시작하고, 실제 대기 시간을 보고 조정한다.

## 6. 인증, 권한, 키 보관

`[문서]` ASC API는 JWT 베어러 토큰을 쓴다.

- 헤더는 `alg=ES256`, `kid=<key id>`, `typ=JWT`다.
- 페이로드는 `iss=<issuer id>`, `iat`, `exp`, `aud=appstoreconnect-v1`이다.
- 기본 토큰 수명은 최대 20분이다. `ciBuildRuns` 리소스는 최대 6개월 수명 토큰을 지원한다고 문서에 적혀 있다. `[제안]` 그래도 20분 이하 단명 토큰을 쓴다.
- 키는 Team 키와 Individual 키가 있다. 키의 역할은 App Store Connect 사용자 역할과 같다.
- Xcode Cloud를 쓰려면 Apple Developer Program 가입, Xcode 15 이상, App Store Connect 앱 레코드가 필요하다. 앱 레코드 생성에는 App Manager, Admin, Account Holder 역할이 필요하고, Developer 역할은 Create Apps 권한이 있어야 한다.
- `[미검증]` 빌드 시작 API에 필요한 최소 키 역할을 Apple이 엔드포인트별로 명시했는지 확인하지 못했다. App Manager 또는 Admin으로 시작하고, 최소 권한은 실제 호출로 줄인다.

`[문서]` 개인 키는 한 번만 내려받을 수 있고 Apple은 사본을 보관하지 않는다. 키가 유출되면 App Store Connect에서 즉시 폐기한다. 문서는 키를 코드 저장소에 두지 말라고 명시한다.

`[레포]` 이 저장소의 보안 경계는 `.env`, 인증서, API 키의 커밋을 금지한다. `docs/policies/operations/security-boundary.md`가 그 규칙의 기준이다.

`[제안]` 보관 방식은 다음이면 충분하다.

- `.p8`은 저장소 밖(`~/.config/parentodo/asc/AuthKey_<kid>.p8` 또는 Keychain)에 두고 권한 600으로 제한한다.
- `ASC_KEY_ID`, `ASC_ISSUER_ID`는 비밀이 아니지만 저장소에 넣지 않고 로컬 환경 변수로 둔다.
- 키 경로는 `ASC_PRIVATE_KEY_PATH`로 주입하고, 스크립트는 파일 내용을 로그에 찍지 않는다.
- 코디네이터만 키를 읽는다. 레인 프로세스에는 키 경로도 주지 않는다.
- 키 회전 주기를 정하고, 폐기 후 새 키로 교체하는 절차를 문서화한다.

## 7. 공유 워크플로와 레인별 워크플로

`[문서]` 워크플로는 API로 생성·수정·삭제할 수 있다. 생성 요청은 `attributes`(name, description, 시작 조건, actions, isEnabled, clean 등)와 `relationships`(product, repository, xcodeVersion, macOsVersion)를 요구한다. 액션은 `BUILD`, `ANALYZE`, `TEST`, `ARCHIVE`이고 `isRequiredToPass`를 가질 수 있다.

| 항목 | 공유 워크플로 1개 | 레인별 워크플로 |
|------|------------------|----------------|
| 초기 설정 | Xcode UI에서 1회 | 레인마다 생성·유지 |
| 액션 차이 | 공통 액션만 가능 | 레인별 테스트·아카이브 가능 |
| 소스 구분 | `sourceBranchOrTag`로 구분 | 워크플로 자체가 구분 |
| 웹훅 | 1개로 모든 레인 수신 | 제품당 5개 한도에 걸림 |
| 장애 반경 | 한 워크플로 변경이 전체에 영향 | 레인별 격리 |
| 운영 비용 | 낮음 | 높음 |

`[제안]` 단일 개발자 기본값은 공유 워크플로 1개다. 레인 구분은 태그 이름(`ci/lane-<lane>/<sha12>`)과 `sourceBranchOrTag`로 한다. 다음 경우에만 레인별 워크플로를 만든다.

- 레인마다 테스트 대상이나 `isRequiredToPass` 액션이 실제로 다르다.
- 레인마다 환경 변수·시크릿·배포 대상이 다르다.
- 한 레인의 실패가 다른 레인의 게이트를 막지 않아야 한다.

`[제안]` 워크플로 생성은 API로 자동화하지 않는다. Xcode UI에서 만들고 API로 읽는다. 워크플로는 빌드 파이프라인의 계약이므로, 코드 리뷰 대상이 아닌 API 호출로 조용히 바뀌지 않게 한다.

## 8. 레인 + SHA를 buildRunId에 매핑

`[문서]` 빌드 실행 응답에는 `id`와 `sourceCommit.commitSha`가 있다. 목록 응답에서도 `fields[ciBuildRuns]=sourceCommit,...`로 SHA를 읽을 수 있다.

`[문서]` 목록 엔드포인트의 필터는 `filter[builds]`뿐이다. 커밋 SHA로 서버 측 필터를 할 수 없다. 중복 확인은 목록을 페이지 단위로 읽어 클라이언트가 대조해야 한다.

`[제안]` 코디네이터 원장은 JSON Lines 한 파일이면 충분하다.

```json
{"lane":"xcloud-api","sha":"<40hex>","tag":"ci/lane-xcloud-api/<12hex>","workflowId":"<uuid>","buildRunId":"<uuid>","number":42,"createdAt":"2026-11-14T04:40:00Z","state":"started"}
```

매핑 절차:

1. 레인 작업 트리가 깨끗한지 확인한다. `git status --porcelain`이 비어 있어야 한다.
2. `SHA=$(git rev-parse HEAD)`로 커밋을 고정한다.
3. 태그를 푸시한다. 태그가 이미 있으면 같은 SHA인지 확인하고 재사용한다.
4. `GET /v1/ciProducts`와 `GET /v1/ciProducts/{id}/workflows`로 productId와 workflowId를 캐시한다.
5. `GET /v1/ciWorkflows/{id}/repository`로 저장소 id를 얻고, `GET /v1/scmRepositories/{id}/gitReferences`에서 태그 참조 id를 찾는다.
6. 중복 확인: `GET /v1/ciWorkflows/{id}/buildRuns?limit=20`을 읽어 `sourceCommit.commitSha == SHA`이고 `completionStatus`가 `CANCELED`/`ERRORED`가 아닌 빌드가 있으면 그 `buildRunId`를 재사용한다.
7. 없으면 `POST /v1/ciBuildRuns`로 시작하고 201의 `data.id`를 저장한다.
8. 응답의 `sourceCommit.commitSha`가 기대 SHA와 같은지 확인한다. 다르면 게이트 실패로 기록하고 새 태그로 다시 시도한다.
9. `executionProgress`가 `COMPLETE`가 될 때까지 폴링하거나 웹훅을 기다린다.
10. `completionStatus`와 `issueCounts`, 액션 결과, 아티팩트 메타데이터를 원장에 추가한다.

`[문서]` API에는 Idempotency-Key 헤더나 중복 방지 필드가 없다. `[제안]` POST 타임아웃처럼 결과를 모르는 재시도에서는 먼저 목록을 읽어 같은 SHA의 빌드가 있는지 확인한다.

`[미검증]` 목록 API가 최근 빌드만 돌려주는 범위와 정렬 기본값은 실제 호출로 확인하지 않았다. 원장에 `number`를 저장하고 `sort` 파라미터를 명시하는 편이 안전하다.

## 9. 권장 이벤트·명령 시퀀스

`[제안]` Orca 코디네이터 기준의 최소 시퀀스다. 레인은 ASC를 직접 호출하지 않는다.

```text
레인 -> 코디네이터: BUILD_REQUEST {lane, sha, tag, workflowId}
코디네이터: git status --porcelain == empty 확인
코디네이터: git push origin HEAD:refs/tags/<tag>
코디네이터: SCM 참조 id 조회 (캐시 우선)
코디네이터: 기존 buildRun 중복 확인 (workflow buildRuns 목록)
코디네이터: POST /v1/ciBuildRuns {workflow, sourceBranchOrTag, clean}
코디네이터: 201 buildRunId 저장, sourceCommit.commitSha 대조
코디네이터: BUILD_STARTED 웹훅 또는 첫 폴링에서 RUNNING 확인
코디네이터: BUILD_COMPLETED 웹훅 또는 COMPLETE 폴링
코디네이터: actions -> artifacts/testResults/issues 읽기
코디네이터: 게이트 영수증 작성
코디네이터 -> 레인: BUILD_RESULT {lane, sha, buildRunId, completionStatus, evidencePath}
```

실패 처리:

- 401/403: 키·역할 문제다. 재시도하지 않고 코디네이터가 사람에게 알린다.
- 409/422: 요청 조합이 잘못됐다. 워크플로·참조 id와 `sourceBranchOrTag`를 확인한다.
- 429: `X-Rate-Limit`을 읽고 백오프한다.
- 5xx: POST는 결과를 모를 수 있으므로 목록으로 중복 확인 후 재시도한다.
- SHA 불일치: 게이트 실패다. 같은 빌드를 통과로 쓰지 않는다.
- 태그가 참조 목록에 없음: 재시도 후 실패로 기록한다. `[미검증]` 지연 시간은 측정하지 않았다.

## 10. 게이트 증거

`[제안]` 클라우드 게이트 영수증은 다음 필드를 가진 JSON 또는 마크다운으로 남긴다.

| 필드 | 값 |
|------|-----|
| `lane` | 레인 이름 |
| `sha` | 빌드한 커밋 SHA |
| `tag` | 고정 태그 |
| `workflowId` | 사용한 워크플로 |
| `buildRunId` | ASC 빌드 실행 id |
| `number` | 빌드 번호 |
| `startedAt`, `finishedAt` | ASC 시각 |
| `completionStatus` | `SUCCEEDED`만 통과 |
| `issueCounts` | errors, testFailures, warnings, analyzerWarnings |
| `actions` | 액션 타입별 결과 |
| `artifacts` | fileName, fileType, fileSize, downloadUrl |
| `failureReason` | 실패 시 `cancelReason`, 이슈 요약 |
| `source` | `xcode-cloud` |

`[레포]` 이 저장소의 리뷰 영수증은 `scripts/review/review-receipt.sh`가 담당하고, 레인 보고서의 `DONE-VERIFIED`와 `Executed N>0`을 확인한다. `[제안]` 클라우드 게이트 영수증은 그 계약을 대체하지 않는다. 레인 보고서에 클라우드 게이트 결과를 인용하고, 리뷰 영수증 검증은 기존 절차를 그대로 따른다.

`[문서]` 아티팩트 `downloadUrl`은 빌드 산출물 다운로드 URL이다. `[미검증]` URL 만료 시간과 아티팩트 보존 기간은 이번에 읽은 문서에서 확인하지 못했다. 영수증에는 URL만 의존하지 말고 파일명·크기·타입과 다운로드 시각을 함께 남긴다.

## 11. UI 제약 충돌과 분리안

요구 제약: UI 검증은 iPhone 18 Pro 실기기 1대의 실제 가시 GUI에서만 한다. 헤드리스 UI 테스트는 허용하지 않는다.

`[문서]` Xcode Cloud는 Apple 관리형 환경에서 빌드·테스트를 실행한다. 사용자의 로컬 실기기를 조작하는 기능은 문서에서 확인되지 않았다. 따라서 클라우드 빌드는 이 UI 게이트를 대신할 수 없다.

`[제안]` 게이트를 두 개로 나눈다.

| 게이트 | 실행 위치 | 범위 | 증거 |
|--------|-----------|------|------|
| `cloud` | Xcode Cloud | 컴파일, 단위 테스트, 실기기·가시 GUI가 필요 없는 통합 테스트, 아카이브 | `buildRunId`, `completionStatus`, 액션·아티팩트 |
| `device-ui` | 로컬 iPhone 18 Pro 1대, 가시 GUI | UI 테스트, 화면 증거, 실기기 상호작용 | 로컬 실행 로그, 캡처·녹화, 기기 UDID |

규칙:

- UI를 바꾸는 레인은 두 게이트를 모두 통과해야 머지 후보가 된다.
- UI를 바꾸지 않는 레인은 `cloud` 게이트만으로 후보가 될 수 있다.
- 클라우드의 시뮬레이터 UI 테스트를 `device-ui` 통과로 쓰지 않는다.
- `device-ui`는 동시에 1대만 쓴다. 코디네이터가 순서를 정한다.
- `[레포]` 시뮬레이터 부팅 상한과 캡처 가드는 `docs/policies/operations/simulator-operating-rules.md`를 따른다. 이 문서는 그 규칙을 완화하지 않는다.
- `[레포]` 로컬 빌드는 `scripts/local-build.sh`와 빌드 슬롯을 그대로 쓴다. 클라우드 게이트가 생겨도 로컬 빌드 규칙을 우회하지 않는다.

이 분리는 "클라우드 CI를 쓰기 위해 UI 제약을 푼다"가 아니다. 클라우드는 클라우드가 잘하는 것만 하고, 실기기 UI는 로컬에 남긴다.

## 12. 단일 개발자 최소 운영 구조

`[제안]` 필요한 것은 다음 세 가지다. 스케줄러·데몬·별도 서비스는 만들지 않는다.

1. 코디네이터가 실행하는 스크립트 1개. 예: `scripts/ci/xcode-cloud.sh`. 서브커맨드는 `start`, `status`, `collect` 정도면 충분하다. 이 문서는 파일을 만들지 않았다.
2. JSON Lines 원장 1개. 저장소 밖 또는 gitignore 경로에 둔다.
3. 레인과 코디네이터 사이의 Orca 디스패치 메시지. 이미 쓰는 `orca orchestration send`를 그대로 쓴다.

운영 순서:

1. 레인이 작업을 끝내고 커밋 SHA를 보고한다.
2. 코디네이터가 태그를 푸시하고 빌드를 시작한다.
3. 코디네이터가 폴링으로 상태를 모은다. 웹훅은 나중에 필요할 때 추가한다.
4. 코디네이터가 게이트 영수증을 레인 보고서에 붙인다.
5. 레인은 다음 작업을 진행하거나, 실패 시 원인을 수정한다.

비용과 한도:

- `[문서]` compute hour가 과금 단위이고 무료 25시간/월이다. 빌드 빈도를 레인 수에 비례해 늘리지 않는다.
- `[제안]` 같은 SHA의 재빌드를 피하고, 야간·주간 트리거를 두지 않는다. 필요할 때만 수동 시작한다.

## 13. 미검증 가정과 위험

| 위험 | 내용 | 완화 |
|------|------|------|
| SHA 직접 지정 불가 | 태그/브랜치 참조만 가능하다. 태그 푸시가 선행되어야 한다. | 태그 고정, 푸시 후 참조 확인 |
| 태그 가시성 지연 | 푸시 직후 `scmGitReferences`에 안 보일 수 있다. `[미검증]` | 짧은 재시도, 실패 시 게이트 실패 |
| API 취소 없음 | 빌드 취소는 UI에서만 가능하다. | 코디네이터가 사람 작업으로 표시 |
| 중복 방지 없음 | Idempotency-Key가 없다. | 원장 + 목록 대조 |
| 목록 SHA 필터 없음 | 중복 확인이 페이지 스캔이다. | `limit`, `sort`, 원장 `number` |
| 동시성 상한 미문서 | 공개 상한을 확인하지 못했다. | 레인당 1개, 전체 1~2개로 시작 |
| 아티팩트 보존·URL 만료 미확인 | `[미검증]` | 메타데이터와 다운로드 시각 기록 |
| 웹훅 서명 없음 | Xcode Cloud 웹훅에 HMAC 문서가 없다. | 비밀 URL, `buildRunId` 원장 대조 |
| 웹훅 5개 한도 | 제품당 5개다. | 공유 웹훅 1개 |
| 키 역할 미확인 | 엔드포인트별 최소 역할 문서를 확인하지 못했다. | App Manager로 시작, 실제 호출로 축소 |
| 원격 저장소 접근 | Xcode Cloud가 저장소에 접근하도록 사전 설정이 필요하다. | 초기 설정을 한 번 사람이 한다 |
| UI 게이트 대체 불가 | 클라우드는 로컬 실기기를 조작하지 못한다. | 게이트 분리 |
| 비용 | compute hour 소모가 레인 수에 비례한다. | 수동 시작, 동일 SHA 재사용 |

## 14. 남은 작업

1. `scripts/ci/xcode-cloud.sh` 제안 구현. `start`, `status`, `collect`만 둔다.
2. 실제 테스트 저장소에서 태그 푸시 후 `scmGitReferences` 가시성 지연을 측정한다.
3. 공유 워크플로 1개를 Xcode UI에서 만들고, `sourceBranchOrTag`로 태그 빌드가 되는지 확인한다.
4. API 키 역할을 App Manager에서 시작해 Developer로 축소 가능한지 확인한다.
5. `X-Rate-Limit` 실제 한도와 429 백오프를 측정한다.
6. 아티팩트 보존 기간과 `downloadUrl` 만료를 실제 다운로드로 확인한다.
7. Xcode Cloud 웹훅 수신기를 붙일지 결정한다. 붙이면 `buildRunId` 대조와 재전송 멱등성을 구현한다.
8. `device-ui` 게이트를 기존 `record-proof.sh`·`sim-guard.sh` 흐름에 연결한다.
9. 레인당 1개 동시 빌드 규칙을 Orca 코디네이터 잠금으로 구현한다.
10. 비용 상한과 빌드 트리거 정책을 정책 문서로 승격할지 결정한다.

## 15. 출처

Apple 공식 문서와 스펙, 2026-11-14 확인.

- App Store Connect API OpenAPI 스펙 4.6: `https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip`
- Xcode Cloud Workflows and Builds: `https://developer.apple.com/documentation/appstoreconnectapi/xcode-cloud-workflows-and-builds`
- Build Runs: `https://developer.apple.com/documentation/appstoreconnectapi/build-runs`
- Start a build: `https://developer.apple.com/documentation/appstoreconnectapi/post-v1-cibuildruns`
- CiBuildRun: `https://developer.apple.com/documentation/appstoreconnectapi/cibuildrun`
- CiBuildRunCreateRequest: `https://developer.apple.com/documentation/appstoreconnectapi/cibuildruncreaterequest`
- Workflows: `https://developer.apple.com/documentation/appstoreconnectapi/workflows`
- CiWorkflowCreateRequest: `https://developer.apple.com/documentation/appstoreconnectapi/ciworkflowcreaterequest`
- Build Actions: `https://developer.apple.com/documentation/appstoreconnectapi/build-actions`
- Artifacts: `https://developer.apple.com/documentation/appstoreconnectapi/artifacts`
- CiArtifact.Attributes: `https://developer.apple.com/documentation/appstoreconnectapi/ciartifact/attributes-data.dictionary`
- Git References: `https://developer.apple.com/documentation/appstoreconnectapi/git-references`
- Repositories: `https://developer.apple.com/documentation/appstoreconnectapi/repositories`
- Products: `https://developer.apple.com/documentation/appstoreconnectapi/products`
- Generating Tokens for API Requests: `https://developer.apple.com/documentation/appstoreconnectapi/generating-tokens-for-api-requests`
- Creating API Keys: `https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api`
- Identifying Rate Limits: `https://developer.apple.com/documentation/appstoreconnectapi/identifying-rate-limits`
- Configuring webhooks in Xcode Cloud: `https://developer.apple.com/documentation/xcode/configuring-webhooks-in-xcode-cloud`
- Xcode Cloud webhook payload reference: `https://developer.apple.com/documentation/xcode/webhook-payload`
- Webhook notifications (ASC API): `https://developer.apple.com/documentation/appstoreconnectapi/webhook-notifications`
- Understanding webhook events (ASC API): `https://developer.apple.com/documentation/appstoreconnectapi/webhook-events`
- Setting up your project to use Xcode Cloud: `https://developer.apple.com/documentation/xcode/setting-up-your-project-to-use-xcode-cloud`
- Xcode Cloud: `https://developer.apple.com/documentation/Xcode/Xcode-Cloud`
- Xcode Cloud get started (compute hours, subscription): `https://developer.apple.com/xcode-cloud/get-started/`
- Xcode Cloud security: `https://developer.apple.com/xcode-cloud/security/`

저장소 근거.

- `AGENTS.md` (worktree 분기, 보안, 리뷰 영수증 규칙)
- `docs/policies/operations/worktree-rules.md`
- `docs/policies/operations/security-boundary.md`
- `docs/policies/operations/local-build-deploy.md`
- `docs/policies/operations/simulator-operating-rules.md`
- `scripts/AGENTS.md`
- `docs/research/README.md`
