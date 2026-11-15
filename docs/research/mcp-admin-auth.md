# MCP 기반 Admin 선례와 MCP 인증 방식 (2026-11-14)

> 이슈: #85 (지도 #79 "Parentodo Admin: 콘텐츠 운영")
> 기준 커밋: `4d4cb199` (`dev/build`)
> 전제: 외부 1차 자료(MCP 명세, Anthropic 문서, Firebase 문서, 각 서비스 공식 문서)를 2026-11-14에 조사했다. 이 문서는 리서치이며 Admin 툴의 권한 모델이나 구현 순서를 확정하지 않는다. 결정은 후속 결정 티켓(#86 등)에서 내린다.
> 표기: **[확인]** 은 인용한 1차 자료에 그대로 있는 사실이다. **[추론]** 은 1차 자료를 조합한 내 판단이다. **[미확인]** 은 조사했지만 1차 자료에서 확인하지 못한 것이다.

## 결론 요약

1. **선례는 있다.** Stripe가 가장 가깝다. 같은 사용자 계정과 권한으로 Dashboard(사람 UI)와 원격 MCP(에이전트)를 쓰고, 위험한 쓰기는 에이전트가 요청만 하고 사람이 Dashboard에서 승인한 뒤 에이전트가 재시도한다. Linear와 Sentry도 사용자 OAuth로 원격 MCP를 연다. 읽기 전용 엔드포인트나 조직·프로젝트 범위 URL을 따로 둔다.
2. **인증 표준은 OAuth 2.1 기반 MCP Authorization이다.** MCP 서버는 리소스 서버이고, Protected Resource Metadata(RFC 9728)로 인가 서버를 알려야 한다. 최신 명세(2026-07-28)는 DCR을 deprecated로 돌리고 Client ID Metadata Document(CIMD)를 권장한다. Claude는 문서상 2025-11-25까지의 인가 명세를 따르고 DCR과 CIMD를 모두 지원한다.
3. **Firebase Auth는 그대로는 MCP 인가 서버가 될 수 없다** [추론]. Firebase ID 토큰의 `aud`는 Firebase 프로젝트 ID로 고정되고, Firebase 문서에서 제3자 OAuth 클라이언트용 authorize·token·register 엔드포인트를 찾지 못했다. 그래서 "Firebase Auth로 로그인하는 얇은 OAuth 인가 서버"를 직접 두거나, MCP를 지원하는 관리형 인가 서버를 앞에 둬야 한다.
4. **사람 승인은 세 층으로 나뉜다.** (a) 클라이언트의 도구 승인 UI는 사용자 설정이라 서버가 강제할 수 없다. (b) elicitation은 표준이지만 Claude 지원 여부는 [미확인]이다. (c) 서버 쪽 초안 후 승인(draft→approve)만 서버가 보장할 수 있다. Admin의 "같은 권한" 요구를 지키려면 (c)를 도메인 워크플로(작성→검수→배포)에 녹이는 쪽이 맞다.
5. **권한 모델을 하나로 유지하는 열쇠는 서버 계층이다.** Admin SDK(서버 클라이언트 라이브러리)는 Security Rules를 우회하므로, UI와 MCP가 같은 Cloud Functions 서비스 계층을 거쳐야 같은 권한 검사를 받는다.

## 1. 원격 MCP 인증 표준

### 1.1 명세 버전

| 버전 | 비고 |
|---|---|
| 2025-03-26 | OAuth 2.1 기반 인가가 처음 들어간 버전. Claude가 따르는 버전 중 하나 |
| 2025-06-18 | MCP 서버를 리소스 서버로 분리하고 RFC 9728을 도입. Claude가 따름 |
| 2025-11-25 | CIMD 추가, URL mode elicitation 추가. Claude 문서가 명시하는 최신 인가 명세 |
| **2026-07-28 (현재 latest)** | 무상태화(세션·`initialize` 제거), MRTR(`InputRequiredResult`), DCR deprecated, `iss` 검증(RFC 9207) 추가 |

- 출처: [Authorization (latest = 2026-07-28)](https://modelcontextprotocol.io/specification/latest/basic/authorization), [Key Changes 2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/changelog), [Build an MCP server for Claude](https://claude.com/docs/connectors/building/index.md) ("Claude follows the 2025-03-26, 2025-06-18, and 2025-11-25 authorization specifications") **[확인]**
- **버전 차이 주의 [추론]**: 명세 최신판과 Claude가 문서화한 지원 범위가 한 버전 어긋나 있다. Admin MCP 서버는 "최신 명세"가 아니라 **Claude가 문서화한 요구사항**에 맞춰 만들고, 2026-07-28의 추가 사항(`iss` 응답 등)은 넣어도 해가 없는 것만 넣는다.

### 1.2 역할과 필수 요구 [확인]

[Authorization](https://modelcontextprotocol.io/specification/latest/basic/authorization) 기준:

- MCP 서버 = OAuth 2.1 **리소스 서버**. MCP 클라이언트 = OAuth 2.1 클라이언트. 인가 서버는 리소스 서버와 같이 있어도, 따로 있어도 된다.
- MCP 서버는 **RFC 9728 Protected Resource Metadata를 MUST 구현**한다. 클라이언트는 이것으로 인가 서버를 찾는다.
- 인가 서버는 RFC 8414 메타데이터나 OIDC Discovery 중 하나를 MUST 제공한다.
- 클라이언트 등록: CIMD(SHOULD), 사전 등록, DCR(MAY, **deprecated**, 하위 호환용).
- 클라이언트는 RFC 8707 `resource` 파라미터를 MUST 보내고, PKCE를 쓴다.
- 서버는 토큰이 **자신을 audience로 발급됐는지 MUST 검증**하고, "MUST NOT accept or transit any other tokens"(토큰 패스스루 금지).
- 권한 부족은 `403` + `WWW-Authenticate: Bearer error="insufficient_scope", scope="..."`로 응답하고, 클라이언트는 step-up 재인가를 한다.

### 1.3 보안 모범 사례에서 Admin에 걸리는 것 [확인]

[Security Best Practices](https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices) 기준:

- **Confused deputy**: MCP 서버가 다른 IdP 앞에서 프록시 인가 서버 역할을 할 때(= Firebase 로그인을 감싸는 구조가 정확히 이것), 클라이언트별 동의 화면, `redirect_uri` 정확 일치, `state` 1회용 검증, `__Host-` 쿠키를 MUST 지킨다.
- **Scope 최소화**: 초기 범위는 읽기만, 쓰기는 step-up으로 올린다. "Treating claimed scopes in token as sufficient without server-side authorization logic"를 흔한 실수로 꼽는다. 즉 **scope는 상한일 뿐이고 역할 검사는 서버가 uid 기준으로 다시 한다.**
- **State handle 탈취**: 무상태 명세에서 서버가 만든 핸들(초안 ID 등)은 인증 수단이 아니다. 매 호출마다 토큰의 사용자와 핸들 소유자를 대조한다.

## 2. Claude(claude.ai·Desktop)가 원격 MCP에 붙는 방식

### 2.1 커스텀 커넥터 [확인]

[Add a connector that isn't in the directory](https://claude.com/docs/connectors/custom/add-unlisted.md):

- 원격 MCP URL로 **커스텀 커넥터**를 추가한다. Free·Pro·Max·Ultra·Team·Enterprise 모두 가능하다(Free는 1개).
- Team/Enterprise에서는 **Owner가 조직에 추가하고 멤버가 각자 계정으로 Connect**한다. 사용자별 권한 모델과 맞는다.
- OAuth 클라이언트 식별 방식 3가지: "Use Claude's published identity"(CIMD, 권장), "Register automatically"(DCR), "Use your own OAuth client"(사전 등록 client ID, secret 선택).
- 연결은 사용자 PC가 아니라 **Anthropic 클라우드에서** 나간다. 서버와 인가 서버 모두 인터넷에서 닿아야 하고, 송신 IP 대역은 `160.79.104.0/21`이다([Authentication](https://claude.com/docs/connectors/building/authentication.md)).
- 같은 커넥터 인프라가 claude.ai·Desktop·mobile·Cowork·Claude Code를 모두 받친다. claude.ai에 추가한 커넥터는 Claude Code에서도 보인다([Get started](https://claude.com/docs/connectors/getting-started.md)).
- Desktop 로컬 확장(MCPB)도 있지만 Desktop 전용이라 웹·모바일과 공유되지 않는다.

### 2.2 Claude OAuth 클라이언트가 요구하는 것 [확인]

[Authentication for connectors](https://claude.com/docs/connectors/building/authentication.md):

| 항목 | 요구 |
|---|---|
| 로그인 시작 | 미인증 요청에 **`401` + `WWW-Authenticate: Bearer resource_metadata="..."`**. `200`에 붙은 헤더는 무시 |
| Protected Resource Metadata | `resource`가 사용자가 입력한 MCP URL과 정확히 같아야 함. `authorization_servers`는 **첫 항목만** 사용 |
| 인가 서버 메타데이터 | RFC 8414 또는 OIDC Discovery를 `/.well-known/`에 제공. Anthropic 송신 IP에서 닿아야 함 |
| 클라이언트 등록 | DCR(`registration_endpoint`) 또는 CIMD(`client_id_metadata_document_supported: true` **및** `token_endpoint_auth_methods_supported`에 `"none"`). CIMD 조건이 안 맞으면 DCR로 폴백 |
| PKCE | 모든 요청에 S256. 메타데이터에 `code_challenge_methods_supported: ["S256"]` |
| 콜백 | 호스티드 앱: `https://claude.ai/api/mcp/auth_callback`. Claude Code: `http://localhost/callback`, `http://127.0.0.1/callback`를 **포트 무시**로 매칭 |
| 토큰 엔드포인트 | `application/x-www-form-urlencoded` 수용. 실패 시 `invalid_grant`. 공개 클라이언트면 refresh token 회전 |
| 지연 한도 | discovery·register·token **10초**, refresh 30초 |
| 미지원 | `client_credentials`(사용자 없는 M2M) |
| scope | `401`의 `scope`가 있으면 그것, 없으면 `scopes_supported` 전부. `offline_access`가 있으면 덧붙임 |

- **`static_headers`(요청 헤더 고정 키)** 는 베타이고 일부 조직만 쓸 수 있다. 조직 전체가 같은 키를 공유하므로 문서도 "don't use it to identify which user is calling"이라고 한다. **사용자별 권한이 필요한 Admin에는 맞지 않는다.**
- 지원하지 않는 MCP 기능: resource subscription, sampling, "Advanced or draft capabilities". 도구 결과 약 150,000자, 호출 타임아웃 **240초**(claude.ai·Desktop) ([Build an MCP server for Claude](https://claude.com/docs/connectors/building/index.md)).

### 2.3 Claude의 도구 승인 UI [확인]

- 커넥터별·도구별로 **Always allow / Needs approval / Blocked**를 사용자가 고른다. 호출 시 "Allow once / Always allow" 프롬프트가 뜬다([Get started](https://claude.com/docs/connectors/getting-started.md)).
- 디렉터리 심사 기준은 모든 도구에 `title`과 `readOnlyHint`/`destructiveHint`를 요구한다. "Read-only tools can run without per-call confirmation, and destructive tools always prompt." 또 읽기와 쓰기를 한 도구에 섞으면 반려한다([pre-submission checklist](https://claude.com/docs/connectors/building/review-criteria.md)). 커스텀 커넥터에는 심사가 없지만 같은 설계가 좋다 [추론].
- 명세상 annotation은 **신뢰할 수 없는 힌트**다: "clients MUST consider tool annotations to be untrusted unless they come from trusted servers"([Tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools)). 사용자가 Always allow를 누르면 서버는 막을 수 없다.

## 3. Firebase Auth를 신원 공급자로 쓰는 방법

### 3.1 왜 그대로는 안 되나

- Firebase ID 토큰은 `aud` = Firebase 프로젝트 ID, `iss` = `https://securetoken.google.com/<projectId>`여야 유효하다([Verify ID Tokens](https://firebase.google.com/docs/auth/admin/verify-id-tokens)) **[확인]**.
- MCP 명세는 토큰이 MCP 서버를 audience로 발급될 것을 요구한다(1.2) **[확인]**. ID 토큰을 그대로 받으면 이 요구와 충돌하고, 앱의 ID 토큰과 Admin 토큰이 구분되지 않는다 **[추론]**.
- Firebase 문서에서 제3자 OAuth 클라이언트(Claude)를 위한 authorize·token·DCR/CIMD 엔드포인트를 찾지 못했다 **[미확인 → 없다고 추정]**.

### 3.2 선택지

| 안 | 구조 | 장점 | 단점 |
|---|---|---|---|
| **A. 자체 얇은 인가 서버** | Cloud Functions(2nd gen)에 `/authorize`·`/token`·`/register`(또는 CIMD 수용)·메타데이터를 둔다. `/authorize`는 Hosting의 로그인 페이지로 보내 Firebase Auth(Google·Apple)로 로그인시키고, ID 토큰을 서버에서 검증한 뒤 **`aud`=MCP URL인 자체 JWT**를 발급한다 | 외부 의존 없음. 같은 uid·같은 역할 문서로 이어짐. 비용 0에 가까움 | OAuth 보안 구현 책임이 우리에게 있다(confused deputy 조항, PKCE, refresh 회전, 10초 한도). TypeScript SDK는 인가 서버 헬퍼(`mcpAuthRouter`, `ProxyOAuthServerProvider`)를 `server-legacy`에 **동결**하고 "Use a dedicated identity provider for new servers"라고 권한다([SDK docs: Require authorization](https://github.com/modelcontextprotocol/typescript-sdk/blob/main/docs/serving/authorization.md)) **[확인]** |
| **B. 관리형 인가 서버** | MCP 인가(DCR/CIMD)를 지원하는 외부 IdP를 인가 서버로 두고, 그 IdP의 로그인 수단으로 Google 로그인을 쓰거나 Firebase를 연동한다. MCP 서버는 그 IdP의 JWT만 검증한 뒤 이메일/외부 sub → Firebase uid로 매핑 | OAuth 보안 구현을 넘긴다. SDK 권고와 일치 | 벤더 비용·의존. 신원이 둘(IdP sub, Firebase uid)이라 매핑 테이블 필요. 특정 벤더의 MCP 지원 수준은 이번에 1차 확인하지 않음 **[미확인]** |
| **C. Google OAuth 직접** | 커스텀 커넥터의 "Use your own OAuth client"에 Google OAuth client ID/secret을 넣고 `authorization_servers`에 Google을 둔다. 서버는 Google 토큰의 `azp`/`aud`가 우리 client ID인지 확인 | 인가 서버 구현 없음 | Google이 RFC 8707 `resource`를 어떻게 다루는지, `aud` 바인딩이 MCP 요구를 만족하는지 **[미확인]**. 사용자마다 client ID를 입력해야 함. Apple 로그인 사용자는 못 씀 |
| D. `static_headers` 또는 Claude Code 헤더 | 공유 키 또는 개인 키를 헤더로 | 가장 단순 | 사용자별 권한 불가(공유 키), 베타·일부 조직 한정. 개인 키는 Claude Code에서만 자연스럽고 claude.ai·Desktop에서는 안 됨 **[추론]** |

### 3.3 이 저장소에 붙일 때의 제약 [확인 + 추론]

- 현재 로그인 수단은 Google(`GIDSignIn`)과 Apple(`ASAuthorizationAppleID`)이다(`parentodo-ios/Parentodo/Sources/Views/Auth/`).
- Firestore는 named DB(`parentodo-dev`, `parentodo-prod`)이고, Functions는 `functions/`의 2nd gen `onCall`이다(`functions/src/index-*.js`).
- **Security Rules 우회**: "The server client libraries bypass all Cloud Firestore Security Rules"([Firestore Security Rules 시작하기](https://firebase.google.com/docs/firestore/security/get-started)) **[확인]**. MCP 서버는 Admin SDK로 쓰게 되므로 Rules가 권한을 지켜 주지 않는다. **UI도 같은 Functions 서비스 계층을 호출해야 "같은 권한 검사"가 성립한다** [추론]. UI만 Rules로 직접 쓰고 MCP는 서버로 쓰면 권한 규칙이 두 벌이 된다.
- **역할 저장**: custom claims는 1000바이트 제한이고 토큰 갱신 전에는 반영되지 않는다([Custom claims](https://firebase.google.com/docs/auth/admin/custom-claims)) **[확인]**. 언어별 전문가처럼 범위가 붙는 역할은 Firestore 문서에 두고 서버가 매 호출마다 읽는 편이 안전하다 [추론].
- **Hosting 경유 주의**: Hosting → Functions rewrite는 **60초 요청 제한**이 있다([Hosting + Functions](https://firebase.google.com/docs/hosting/functions)) **[확인]**. Claude 도구 타임아웃(240초)보다 짧다. 초벌 번역처럼 오래 걸리는 도구는 Functions URL을 직접 쓰거나 작업을 비동기로 돌린다. 또 현재 `firebase.json`의 `"source": "**" → /index.html` rewrite가 `/.well-known/*`을 삼키므로 Hosting에 붙인다면 그보다 앞에 규칙이 필요하다. Claude는 `401`의 `resource_metadata`가 가리키는 아무 HTTPS URL이나 읽으므로, MCP를 Functions 도메인에 두고 메타데이터 URL을 명시하면 이 문제를 피한다.

## 4. 에이전트 쓰기 작업의 사람 승인 패턴

### 4.1 세 층

| 층 | 누가 강제하나 | Admin에서의 의미 |
|---|---|---|
| (a) 클라이언트 도구 승인 | 사용자 설정(Always allow 가능) | 실수 방지용. 보안 경계 아님. `readOnlyHint`/`destructiveHint`를 정확히 단다 |
| (b) Elicitation | 클라이언트 지원에 달림 | 명세 2026-07-28에서 `InputRequiredResult`로 재설계. form 모드는 비밀정보 금지, URL 모드는 브라우저로 보내 사람이 직접 입력([Elicitation](https://modelcontextprotocol.io/specification/2026-07-28/client/elicitation)) **[확인]**. **Claude가 elicitation을 지원하는지는 Anthropic 문서에서 찾지 못함 [미확인]**. 의존하지 않는다 |
| (c) 서버 쪽 초안→승인 | 서버 | 유일하게 서버가 보장하는 층 |

명세도 "there SHOULD always be a human in the loop with the ability to deny tool invocations"라고 하지만 이는 클라이언트 쪽 권고다([Tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools)) **[확인]**.

### 4.2 선례: Stripe의 Human confirmation [확인]

[Stripe MCP](https://docs.stripe.com/mcp):

- 환불 생성, 송금 같은 작업은 도구 설명에 **Human confirmation** 배지가 있다. 에이전트가 호출하면 승인 URL이 나오고, 사람이 **Dashboard(같은 사람 UI)** 에서 내용을 보고 Approve한다. Stripe가 승인 토큰을 주고, 에이전트가 재시도하면 실행된다. 24시간 안에 승인하지 않으면 만료된다.
- "Confirmation depends on the action, not only the tool name." 그리고 "Stripe's confirmation requirement is separate from your MCP client's tool-approval setting." 즉 승인은 서버 정책이다.
- OAuth 세션은 사용자 설정의 **OAuth sessions**에서 보고 취소한다. 관리자는 팀원 세션을 취소한다. MCP 도구 호출 로그는 Workbench에서 본다.
- 자동화 클라이언트용으로 **Agent 배지가 붙은 agent API key**를 따로 둔다. 2026-11-30부터 일반 키는 MCP에서 거부한다.

### 4.3 다른 선례 [확인 범위만]

- **Linear** ([MCP](https://linear.app/docs/mcp)): OAuth 2.1 + DCR. 읽기 전용 엔드포인트 `/mcp/readonly`, 또는 `read` scope만 요청하면 "the underlying token can't reach write APIs". Claude 자동 연결에서도 "Members retain their existing Linear permissions."
- **Sentry** ([mcp.sentry.dev](https://mcp.sentry.dev/)): 모든 연결이 OAuth. URL로 조직·프로젝트 범위를 좁힌다(`/mcp/{org}/{project}`). 권한·감사 방식은 페이지에 없다.
- **GitHub** ([github-mcp-server](https://github.com/github/github-mcp-server)): 원격 서버는 OAuth 또는 PAT. 로컬 서버에 `--read-only`와 toolset 선택이 있다. 원격 서버의 감사 기능은 이번에 확인하지 못했다(README 일부만 읽음) **[미확인]**.

공통점 [추론]: **사람 계정의 권한을 그대로 위임받고**, 에이전트용 축소 수단(읽기 전용 엔드포인트·scope·toolset)을 따로 두며, 위험 작업은 **사람 UI에서 확정**한다.

### 4.4 감사 기록에서 에이전트와 사람 구분

- OAuth 위임의 표준 표현은 RFC 8693의 `act`(actor) claim이다. `sub`는 권한 주체, `act.sub`는 실제 행위자다(RFC 8693, 2020-01, [§4.1](https://www.rfc-editor.org/rfc/rfc8693.html#section-4.1)) **[확인]**.
- Admin 적용안 [추론]: 모든 쓰기 기록에 `actorUid`(사람 uid), `channel`(`web` | `mcp`), `oauthClientId`(MCP일 때)를 남긴다. 자체 인가 서버(안 A)라면 발급 JWT에 `act` 또는 `client_id`를 넣어 그대로 옮긴다. CIMD는 client ID가 고정 URL이라 "Claude"를 안정적으로 식별하지만, DCR은 연결마다 새 client를 만든다([Authentication](https://claude.com/docs/connectors/building/authentication.md): "DCR causes Claude to register a new client on every fresh connection") **[확인]**. 그래서 DCR이라면 `client_name`과 세션 단위로 기록한다.

## 5. 권고와 트레이드오프

### 권고 [추론]

1. **하나의 서비스 계층, 두 어댑터.** Cloud Functions에 Admin 도메인 서비스(Guide 초안 작성, 검수 요청, 승인, 배포, 번역 제출)를 두고, 웹 UI는 `onCall`로, MCP는 Streamable HTTP 엔드포인트로 같은 함수를 부른다. 권한 검사는 서비스 계층에서 uid → 역할(Firestore 문서)로 한 번만 한다. Rules 직접 쓰기는 Admin 데이터에 열지 않는다.
2. **인증은 안 A(Firebase 로그인 + 자체 얇은 인가 서버)를 1순위로 검토한다.** 사용자가 4개 역할의 소수 운영자라 트래픽이 작고, 이미 Google·Apple 로그인과 Functions가 있다. CIMD를 1차로 받고 DCR은 폴백으로만 연다. 다만 OAuth 보안 조항을 직접 지는 비용이 커서, 결정 티켓에서 안 B(관리형 IdP)와 비용·보안 책임을 비교해야 한다.
3. **승인은 도메인 워크플로로 표현한다.** 에이전트 전용 승인 게이트를 따로 만들기보다, "Guide 초안 → 검수 → 배포"처럼 이미 지도에 있는 역할 흐름을 상태 전이로 만들고, 되돌리기 어려운 전이(원격 배포, Todo 마이그레이션 실행)는 **누가 호출하든 승인 상태를 요구**한다. 그러면 사람과 에이전트가 같은 권한과 같은 규칙을 쓴다는 #79 전제가 깨지지 않는다.
4. **MCP 도구 설계**: 읽기와 쓰기를 분리하고, 모든 도구에 `title`·`readOnlyHint`/`destructiveHint`를 단다. scope는 `admin:read` 기본, 쓰기는 step-up(`403 insufficient_scope`)으로 올린다. scope는 상한이고 실제 판정은 역할이 한다.
5. **감사 로그**: 쓰기마다 `actorUid`·`channel`·`oauthClientId`·요청 요지를 남긴다.

### 트레이드오프

| 쟁점 | 선택지 1 | 선택지 2 |
|---|---|---|
| 인가 서버 | 자체(안 A): 비용 0, 신원 하나, 보안 구현 책임 큼 | 관리형(안 B): 보안 위임, 비용·벤더 의존, 신원 매핑 필요 |
| 승인 위치 | 도메인 워크플로(검수·배포 상태): 사람·AI 동일 규칙, 승인 단계가 모든 경로에 생김 | 채널별 게이트(MCP 쓰기만 Stripe식 확인 URL): 사람 UI 빠름, 대신 "같은 권한" 전제가 깨짐 |
| 에이전트 권한 | 사람 권한 그대로 위임(Stripe·Linear OAuth 방식): 단순, 사람 권한 전체가 노출 | 에이전트 축소 scope·읽기 전용 엔드포인트 추가: 안전, 설정 한 겹 증가 |
| 호스팅 경로 | Functions URL 직접: 타임아웃·`/.well-known` 문제 없음 | Hosting 커스텀 도메인 경유: URL 깔끔, 60초 제한과 rewrite 순서 관리 필요 |

### 열린 질문 (결정 티켓으로 넘김)

- 안 A와 안 B 중 무엇으로 갈지. B라면 어떤 IdP인지(MCP DCR/CIMD 지원을 1차 문서로 재확인).
- 언어 전문가 역할의 범위(언어별)를 scope로도 표현할지, 역할 문서만으로 판정할지.
- 되돌리기 어려운 작업 목록: 원격 배포, Todo 마이그레이션 실행 외에 무엇이 있는지.
- Claude의 elicitation 지원 여부 재확인(지원한다면 4.1(b)를 보조 확인 수단으로 쓸 수 있다).

## 출처

- MCP Authorization (latest, 2026-07-28): https://modelcontextprotocol.io/specification/latest/basic/authorization
- MCP Key Changes 2026-07-28: https://modelcontextprotocol.io/specification/2026-07-28/changelog
- MCP Elicitation 2026-07-28: https://modelcontextprotocol.io/specification/2026-07-28/client/elicitation
- MCP Tools 2026-07-28: https://modelcontextprotocol.io/specification/2026-07-28/server/tools
- MCP Security Best Practices 2026-07-28: https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices
- MCP TypeScript SDK, Require authorization: https://github.com/modelcontextprotocol/typescript-sdk/blob/main/docs/serving/authorization.md
- Claude, Authentication for connectors: https://claude.com/docs/connectors/building/authentication.md
- Claude, Build an MCP server for Claude: https://claude.com/docs/connectors/building/index.md
- Claude, Add a connector that isn't in the directory: https://claude.com/docs/connectors/custom/add-unlisted.md
- Claude, Get started with connectors: https://claude.com/docs/connectors/getting-started.md
- Claude, Connector pre-submission checklist: https://claude.com/docs/connectors/building/review-criteria.md
- Firebase, Verify ID Tokens: https://firebase.google.com/docs/auth/admin/verify-id-tokens
- Firebase, Custom claims: https://firebase.google.com/docs/auth/admin/custom-claims
- Firebase, Firestore Security Rules get started: https://firebase.google.com/docs/firestore/security/get-started
- Firebase, Hosting + Cloud Functions: https://firebase.google.com/docs/hosting/functions
- Stripe MCP: https://docs.stripe.com/mcp
- Linear MCP: https://linear.app/docs/mcp
- Sentry MCP: https://mcp.sentry.dev/
- GitHub MCP Server: https://github.com/github/github-mcp-server
- RFC 8693 OAuth 2.0 Token Exchange (2020-01): https://www.rfc-editor.org/rfc/rfc8693.html
