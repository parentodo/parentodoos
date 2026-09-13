# Parentodo Web

Firebase Hosting 기반 정적 웹페이지. 앱 초대 링크 랜딩 페이지.

## 구조

```text
parentodo-web/
└── public/
    ├── .well-known/
    │   └── apple-app-site-association   # Universal Links 매니페스트 (확장자 없음, AASA)
    ├── index.html                       # 메인 랜딩
    ├── invite.html                      # 초대 링크 랜딩 — prod (com.2pac.parentodo.prod)
    └── dev-invite.html                  # 초대 링크 랜딩 — dev (com.2pac.parentodo.dev)
```

Dev 빌드는 `dev-invite.html`로, prod 빌드는 `invite.html`로 유도된다. 딥링크 경로 규칙은
[`docs/policies/domain/family-invite-flow.md`](../docs/policies/domain/family-invite-flow.md) 참조.

## 로컬 프리뷰

```bash
firebase serve --only hosting          # http://localhost:5000
firebase emulators:start --only hosting  # 에뮬레이터 UI에서 확인
```

## 배포

```bash
firebase deploy --only hosting
firebase deploy --only hosting --project parentodo-4e4c6   # 프로젝트 명시 (CLI 캐시 함정 회피)
```

`firebase.json`의 rewrite 규칙이 `/invite/*` → `invite.html`을 처리한다.

## 함정

- **AASA Content-Type**: `.well-known/apple-app-site-association`는 확장자가 없어야 하며
  `application/json`으로 서빙되어야 한다. `firebase.json`의 `headers` 설정이 이를 강제 —
  설정 제거 시 Universal Links 전체가 조용히 실패한다.
- **루트 도메인 테스트 금지**: AASA는 HTTPS + 유효 인증서 + 리다이렉트 없음이 필수.
  로컬 `firebase serve`에서는 Universal Links 자체는 검증 불가 (디바이스에서만 작동).

## 관련 문서

- 초대 플로우: [`docs/policies/domain/family-invite-flow.md`](../docs/policies/domain/family-invite-flow.md)
- Firebase 프로젝트: `parentodo-4e4c6`
