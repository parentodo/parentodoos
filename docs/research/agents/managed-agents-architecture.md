# Managed Agents 아키텍처: 두뇌와 손의 분리

> 원문: [Scaling Managed Agents: Decoupling the Brain from the Hands](https://www.anthropic.com/engineering/managed-agents) (Anthropic Engineering Blog)

## 핵심 설계 원칙

| 원칙 | 설명 |
|------|------|
| **가상화** | 에이전트 구성 요소(세션, 하네스, 샌드박스)를 인터페이스로 추상화 |
| **Cattle, not Pets** | 모든 구성 요소가 대체 가능 — 실패 시 새로 생성 |
| **구조적 보안** | 자격 증명이 샌드박스에 물리적으로 도달 불가능 |
| **Many-to-Many** | 여러 두뇌 ↔ 여러 손의 유연한 연결 |

## 클래스 다이어그램

```mermaid
classDiagram
    class Session {
        +String sessionId
        +Event[] eventLog
        +getEvents() Event[]
        +getSession(id) Session
        +emitEvent(id, event) void
        «append-only log»
    }

    class Harness {
        +String harnessId
        +wake(sessionId) void
        +callClaude(context) Response
        +routeToolCall(name, input) string
        +transformContext(events) Context
        +compactContext() Summary
        «Brain - stateless, cattle»
    }

    class Claude {
        +reason(context) Decision
        +generateToolCall() ToolCall
        +decideSandboxTarget() string
        «LLM inference»
    }

    class Sandbox {
        +String sandboxId
        +provision(resources) void
        +execute(name, input) string
        +destroy() void
        «Hands - cattle, replaceable»
    }

    class SecureVault {
        +storeToken(sessionId, token) void
        +fetchCredential(sessionId) Credential
        «credentials never reach sandbox»
    }

    class MCPProxy {
        +callTool(sessionToken, toolName, input) string
        +resolveCredential(sessionToken) Credential
        «auth boundary»
    }

    class GitIntegration {
        +cloneWithToken(repoToken) void
        +push() void
        +pull() void
        «token wired at init, invisible to agent»
    }

    class CustomTool {
        +execute(name, input) string
        «MCP server, phone, emulator, ...»
    }

    class ContextEngine {
        +sliceEvents(from, to) Event[]
        +rewindBefore(eventId, n) Event[]
        +resumeFromLast() Event[]
        +optimizeCacheHitRate(events) Context
        «harness-side context engineering»
    }

    %% Brain ↔ Session (decoupled, durable)
    Harness --> Session : wake / getSession\nemitEvent / getEvents
    Harness --> ContextEngine : transform fetched events

    %% Brain ↔ Claude
    Harness --> Claude : callClaude(context)
    Claude --> Harness : tool calls

    %% Brain ↔ Hands (execute interface)
    Harness --> Sandbox : execute(name, input) → string\nprovision(resources)
    Harness --> CustomTool : execute(name, input) → string
    Harness --> MCPProxy : callTool(sessionToken, ...)

    %% Security flow
    MCPProxy --> SecureVault : fetchCredential
    Sandbox --> GitIntegration : push / pull\n(token invisible)

    %% Many-to-many
    Harness "many" --> "many" Sandbox : brain ↔ hands\n(many-to-many)

    %% Interface grouping
    CustomTool <|-- Sandbox : implements\nexecute interface
    CustomTool <|-- MCPProxy : implements\nexecute interface
    CustomTool <|-- GitIntegration : implements\nexecute interface
```

## 시퀀스 다이어그램: "README.md 오타 수정"

사용자가 "README.md에서 'Helo World'를 'Hello World'로 고쳐줘"라고 요청했을 때의 전체 흐름.

```mermaid
sequenceDiagram
    actor User
    participant Session
    participant Harness as Harness (두뇌)
    participant Claude
    participant Sandbox as Sandbox (손)
    participant Git as GitIntegration

    Note over User,Git: 1단계: 세션 시작 — 컨테이너 프로비저닝 없이 즉시 시작

    User->>Session: "README.md 오타 고쳐줘"
    Session->>Session: emitEvent(user_message)

    Harness->>Session: getEvents()
    Session-->>Harness: [user_message]

    Note over Harness: 컨텍스트 엔지니어링:<br/>이벤트를 Claude 프롬프트로 변환

    Harness->>Claude: callClaude(context)

    Note over Claude: 추론: 파일을 읽어야 한다<br/>→ 도구 호출 생성

    Claude-->>Harness: tool_call: execute("read_file",<br/>{path: "README.md"})

    Note over Harness,Sandbox: 2단계: 첫 도구 호출 시점에 샌드박스 프로비저닝 (lazy)

    Harness->>Sandbox: provision({repo: "user/repo"})
    activate Sandbox

    Note over Sandbox,Git: Git 토큰으로 클론<br/>(토큰은 초기화 후 사라짐)
    Sandbox->>Git: cloneWithToken(repoToken)
    Git-->>Sandbox: repo cloned

    Harness->>Sandbox: execute("read_file",<br/>{path: "README.md"})
    Sandbox-->>Harness: "# Helo World\n..."

    Harness->>Session: emitEvent(tool_result)

    Harness->>Claude: callClaude(context +<br/>tool_result)

    Note over Claude: 추론: 오타 발견<br/>"Helo" → "Hello"<br/>→ 파일 수정 도구 호출

    Claude-->>Harness: tool_call: execute("edit_file",<br/>{path: "README.md",<br/>old: "Helo", new: "Hello"})

    Harness->>Sandbox: execute("edit_file", ...)
    Sandbox-->>Harness: "OK: 1 replacement"

    Harness->>Session: emitEvent(tool_result)

    Harness->>Claude: callClaude(context +<br/>tool_result)

    Note over Claude: 추론: 수정 완료<br/>→ git commit & push

    Claude-->>Harness: tool_call: execute("git_commit",<br/>{msg: "fix: typo in README"})

    Harness->>Sandbox: execute("git_commit", ...)
    Sandbox->>Git: git commit + push
    Note over Git: push 시 내장 토큰 사용<br/>(에이전트는 토큰을 모름)
    Git-->>Sandbox: "pushed to main"
    Sandbox-->>Harness: "committed & pushed"

    Harness->>Session: emitEvent(tool_result)

    Harness->>Claude: callClaude(context +<br/>tool_result)
    Claude-->>Harness: "README.md의 오타를<br/>수정하고 푸시했습니다."

    Harness->>Session: emitEvent(assistant_message)

    Note over Harness,Sandbox: 3단계: 작업 완료 — 샌드박스 파기 (cattle)

    Harness->>Sandbox: destroy()
    deactivate Sandbox

    Harness-->>User: "README.md의 'Helo World'를<br/>'Hello World'로 수정하고<br/>푸시했습니다."
```

### 다이어그램 핵심 포인트

| 단계 | 일어나는 일 | 설계 원칙 |
|------|------------|----------|
| **1. 즉시 시작** | 샌드박스 없이 추론 시작 → TTFT 60% 단축 | Lazy provisioning |
| **2. 도구 호출 시점에 프로비저닝** | 첫 `execute()` 호출 시 컨테이너 생성 | Brain ↔ Hands 분리 |
| **3. Git 토큰 격리** | 클론 시 토큰 주입, 이후 에이전트는 토큰에 접근 불가 | 구조적 보안 |
| **4. 모든 이벤트 기록** | 매 단계마다 `emitEvent()` → 하네스 크래시 시 복원 가능 | Session 내구성 |
| **5. 샌드박스 파기** | 작업 완료 후 컨테이너 삭제 — 상태 없음 | Cattle, not Pets |

### 만약 하네스가 중간에 크래시한다면?

```mermaid
sequenceDiagram
    participant Session
    participant Harness1 as Harness #1 (크래시)
    participant Harness2 as Harness #2 (새로 생성)
    participant Claude
    participant Sandbox

    Harness1->>Session: emitEvent(tool_result)
    Note over Harness1: 💥 크래시 발생!

    rect rgb(255, 230, 230)
        Note over Harness1: Harness #1 소멸
    end

    Note over Session: 세션 로그는 안전하게 보존됨

    Harness2->>Harness2: wake(sessionId)
    Harness2->>Session: getSession(id)
    Session-->>Harness2: [모든 이벤트 로그]

    Note over Harness2: 마지막 이벤트부터 재개

    Harness2->>Claude: callClaude(복원된 context)
    Claude-->>Harness2: (이어서 작업)
    Harness2->>Sandbox: execute(...)
```

## 구성 요소 설명

### Session (세션)

- 발생한 모든 이벤트의 **append-only 로그**
- 하네스와 샌드박스 바깥에 독립적으로 존재
- 하네스가 죽어도 `wake(sessionId)` → `getSession(id)`로 복원 가능
- Claude의 컨텍스트 윈도우 외부의 **내구성 있는 컨텍스트 객체** 역할

### Harness (하네스 = 두뇌)

- Claude를 호출하고, 도구 호출을 라우팅하는 **오케스트레이션 루프**
- 상태 비저장(stateless) — 크래시 시 새로 생성하여 세션에서 복원
- 컨텍스트 엔지니어링 담당: 이벤트 슬라이싱, 변환, 캐시 최적화
- 컨테이너 안에 있지 않음 → 샌드박스가 필요할 때만 프로비저닝

### Sandbox (샌드박스 = 손)

- Claude가 코드를 실행하고 파일을 편집하는 **격리된 실행 환경**
- `execute(name, input) → string` 인터페이스로 통일
- 실패 시 새 컨테이너로 교체 (cattle)
- 자격 증명에 접근 불가 (구조적 보안 경계)

### 보안 계층

| 통합 | 메커니즘 |
|------|----------|
| **Git** | 초기화 시 토큰으로 클론, 로컬 리모트에 연결 → 에이전트는 토큰을 모름 |
| **MCP 도구** | MCPProxy가 세션 토큰으로 SecureVault에서 자격 증명 조회 → 샌드박스 밖에서 처리 |
| **OAuth** | 토큰을 SecureVault에 저장, 전용 프록시 경유 |

## 성능 개선

두뇌-손 분리로 인한 TTFT(첫 토큰까지 시간) 개선:

- **p50 TTFT**: ~60% 감소
- **p95 TTFT**: 90% 이상 감소
- 원인: 샌드박스가 필요 없는 세션은 컨테이너 프로비저닝을 기다리지 않음

## 세션 로그란 무엇인가 — 익숙한 것과 비교

### DB 트랜잭션 로그(WAL)와 비슷한가?

구조는 비슷하지만 목적이 다르다.

| 비유 대상 | 공통점 | 차이점 |
|-----------|--------|--------|
| **DB 트랜잭션 로그 (WAL)** | append-only, 크래시 복구 가능 | WAL은 *상태 복원*이 목적. 세션 로그는 *대화 맥락 복원*이 목적 |
| **이벤트 소싱 (Event Store)** | 이벤트를 순서대로 기록, 재생으로 현재 상태 재구성 | **가장 가까운 비유.** 세션 로그는 사실상 에이전트판 이벤트 소싱 |
| **채팅 히스토리** | 대화 내용을 순서대로 저장 | 채팅은 단순 텍스트 기록. 세션 로그는 도구 호출, 결과, 에러까지 포함하는 구조화된 이벤트 |
| **Git 커밋 로그** | 불변, 순서 보장, 특정 시점으로 되감기 가능 | Git은 파일 스냅샷 체인. 세션 로그는 행위(action) 체인 |

가장 정확한 비유는 **이벤트 소싱**이다:

```
DB 방식:    현재 상태만 저장       → users 테이블: {name: "Hello"}
이벤트 소싱: 일어난 일을 전부 저장  → [created, renamed "Helo", fixed "Hello"]
세션 로그:   에이전트에 일어난 일    → [user_msg, tool_call, tool_result, assistant_msg, ...]
```

핵심은 **"현재 상태"를 저장하는 게 아니라 "일어난 일"을 전부 저장**한다는 것이다.

- **DB WAL**: 크래시 → 로그 재생 → *DB 상태* 복구
- **세션 로그**: 하네스 크래시 → 로그 재생 → *Claude의 대화 맥락* 복구

이벤트 소싱처럼 `getEvents()`로 원하는 구간만 슬라이싱할 수 있다. Claude의 컨텍스트 윈도우가 꽉 차면 전체를 넣는 대신 최근 N개만 꺼내거나, 특정 시점 앞뒤만 꺼내는 식이다. WAL은 이런 "선택적 조회"를 하지 않는다.

> **한 줄 요약**: DB WAL이 "디스크에 쓰다가 전원이 나가도 데이터를 복구하는 장치"라면, 세션 로그는 "에이전트가 일하다가 죽어도 대화 맥락을 복구하는 장치"다. 구조는 이벤트 소싱에 더 가깝다.

### 기존 에이전트 도구(Claude Code, Codex)와의 비교

현재 Claude Code 같은 도구에는 이 세션 로그가 **부분적으로만** 존재한다.

**현재 있는 것:**

| 기능 | 설명 |
|------|------|
| CLAUDE.md / 메모리 파일 | 세션 간 지식 유지. 하지만 *Claude가 직접 써야* 함 |
| 컨텍스트 압축 (compaction) | 컨텍스트 윈도우가 차면 요약 후 오래된 메시지 제거 |
| 도구 호출 기록 | 현재 세션 안에서는 대화 흐름 유지 |

**현재 없는 것 (= Managed Agents의 세션 로그가 제공하는 것):**

| 기능 | 설명 |
|------|------|
| 내구성 있는 이벤트 로그 | Claude Code 크래시 → 대화 소실. 복구 불가 |
| 선택적 이벤트 조회 | `getEvents(from, to)` 같은 슬라이싱 없음. 컨텍스트 윈도우 = 세션 |
| 비가역 결정 회피 | 압축하면 원본 메시지가 사라짐. 되돌릴 수 없음 |
| 하네스 교체 가능성 | Claude Code가 죽으면 새 인스턴스가 이어서 작업할 수 없음 |

핵심 차이:

```
Claude Code / Codex (현재):   세션 = 컨텍스트 윈도우 (하나이자 전부)
Managed Agents:               세션 ≠ 컨텍스트 윈도우 (세션은 밖에, 윈도우는 뷰)
```

현재 Claude Code에서 컨텍스트가 꽉 차면 **요약하고 버린다** — 비가역적이다. 글에서 정확히 이것을 문제로 지적했다:

> "미래의 턴에서 어떤 토큰이 필요할지 미리 알기 어렵다"

Managed Agents는 세션 로그를 **외부 저장소**에 전부 보존하고, 하네스가 필요할 때마다 원하는 구간을 꺼내서 컨텍스트 윈도우에 넣는다. 컨텍스트 윈도우는 세션의 **뷰(view)** 일 뿐이고, 원본은 항상 남아있다.

DB로 비유하면 — 지금은 메모리에만 데이터가 있어서 프로세스가 죽으면 끝이고, Managed Agents는 디스크에 WAL을 쓰고 있어서 언제든 복구할 수 있는 것과 같다.

## OS 비유

| OS 개념 | Managed Agents 대응 |
|---------|---------------------|
| `read()` 시스콜 | `execute(name, input) → string` |
| 프로세스 추상화 | Session / Harness / Sandbox 분리 |
| 파일 시스템 | Session (append-only event log) |
| 하드웨어 가상화 | 손(Sandbox)의 인터페이스 통일 |

## 플랫폼 비즈니스 관점: 특수 하네스 생태계

### 왜 가능한가

Managed Agents가 **메타 하네스** — 특정 하네스에 의견을 강제하지 않는 범용 인터페이스 — 이기 때문이다. 글에서 명시적으로 이렇게 말한다:

> "Managed Agents는 Claude가 미래에 필요로 할 *특정* 하네스에 대해서는 의견을 강제하지 않는다. 다양한 하네스를 허용하는 범용 인터페이스를 갖춘 시스템이다."

인터페이스만 맞추면 누구든 하네스를 만들 수 있다:

```
세션 쪽:  wake(sessionId), getSession(id), getEvents(), emitEvent(id, event)
손 쪽:    execute(name, input) → string, provision({resources})
```

이 두 인터페이스를 구현하는 하네스라면 뭐든 Managed Agents 위에 올릴 수 있다.

### OS 생태계 비유

```
OS 커널            →  Managed Agents (메타 하네스, 인터페이스 정의)
디바이스 드라이버    →  특수 하네스 (인터페이스만 맞추면 플러그인)
응용 프로그램        →  사용자의 에이전트 워크플로우
```

리눅스 커널이 `read()/write()` 인터페이스를 정의하고 누구나 디바이스 드라이버를 만들어서 파는 것처럼 — Anthropic이 `execute()/getEvents()` 인터페이스를 정의하고 누구나 특수 하네스를 만들어서 파는 구조다.

**사실상 "에이전트 하네스 마켓플레이스"의 기술적 기반을 깔아놓은 것이다.** Anthropic은 플랫폼(커널)을 운영하고, 서드파티가 도메인별 하네스(드라이버)를 만들어 파는 생태계가 가능해진다.

### 특수 하네스 비즈니스 시나리오

| 특수 하네스 | 하는 일 | 범용 하네스 대비 차별점 |
|-------------|---------|----------------------|
| **코드 리뷰 하네스** | PR diff만 슬라이싱해서 Claude에 주입, 보안/스타일 규칙 내장 | 범용 Claude Code보다 리뷰 정확도 높음 |
| **데이터 파이프라인 하네스** | SQL 검증 → 실행 → 결과 검증 루프 + 롤백 로직 | 데이터 엔지니어링 특화 컨텍스트 엔지니어링 |
| **인프라 운영 하네스** | Terraform plan → 승인 게이트 → apply + 모니터링 | 위험한 작업에 인간 승인 단계 강제 |
| **QA 테스트 하네스** | 브라우저 샌드박스 연결 + 스크린샷 비교 + 리그레션 감지 | 손(sandbox)이 브라우저 |
| **규제 준수 하네스** | 의료/금융 도메인 규칙 주입 + 감사 로그 강화 | 산업별 컴플라이언스 |

### 플랫폼 계층 구조

```mermaid
graph TB
    subgraph "Anthropic 플랫폼 (커널)"
        MA[Managed Agents<br/>메타 하네스]
        SI[세션 인터페이스<br/>wake / getEvents / emitEvent]
        EI[실행 인터페이스<br/>execute / provision]
    end

    subgraph "서드파티 하네스 마켓플레이스 (드라이버)"
        H1[코드 리뷰 하네스]
        H2[데이터 파이프라인 하네스]
        H3[인프라 운영 하네스]
        H4[QA 테스트 하네스]
        H5[규제 준수 하네스]
        H6[...]
    end

    subgraph "사용자 워크플로우 (응용 프로그램)"
        U1[PR 자동 리뷰]
        U2[ETL 작업 자동화]
        U3[Terraform 배포]
        U4[E2E 테스트]
        U5[의료 데이터 처리]
    end

    MA --- SI
    MA --- EI

    SI --> H1
    SI --> H2
    SI --> H3
    SI --> H4
    SI --> H5
    SI --> H6
    EI --> H1
    EI --> H2
    EI --> H3
    EI --> H4
    EI --> H5
    EI --> H6

    H1 --> U1
    H2 --> U2
    H3 --> U3
    H4 --> U4
    H5 --> U5
```

### 핵심 인사이트

특수 하네스의 가치는 **컨텍스트 엔지니어링**에 있다. 범용 하네스(Claude Code)는 모든 상황에 쓸 수 있지만, 특정 도메인에서는 최적이 아니다. 특수 하네스는:

1. **어떤 이벤트를 Claude에게 보여줄지** 알고 있다 (도메인 지식 기반 슬라이싱)
2. **어떤 도구를 어떤 순서로 제공할지** 알고 있다 (작업 흐름 최적화)
3. **어떤 안전장치가 필요한지** 알고 있다 (도메인별 승인 게이트)

이것은 글에서 말한 "하네스가 가정을 인코딩한다"의 긍정적 측면이다. 범용 하네스의 가정은 낡아지기 쉽지만, 도메인 특수 하네스의 가정은 그 도메인에서 **경쟁 우위**가 된다.

## Related
- [[policies/architecture/software-architecture]]
- [[research/domain/firestore-region-strategy]]
