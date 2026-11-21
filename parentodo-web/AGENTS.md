# Parentodo Web

Firebase Hosting 기반 정적 웹페이지. 앱 초대 링크 랜딩 페이지(`parentodo-web/public/`).

- `invite.html`은 prod(`com.2pac.parentodo.prod`), `dev-invite.html`은 dev(`com.2pac.parentodo.dev`) 랜딩이다. 경로 매핑은 루트 `firebase.json`의 `hosting.rewrites`가 정한다. 딥링크 경로 규칙은 [`docs/policies/domain/family-invite-flow.md`](../docs/policies/domain/family-invite-flow.md).
- 배포는 `firebase deploy --only hosting --project parentodo-4e4c6` (프로젝트를 명시해 CLI 캐시 함정을 피한다).

## 함정

- **AASA Content-Type**: `public/.well-known/apple-app-site-association`은 확장자가 없어야 하며 `application/json`으로 서빙되어야 한다. `firebase.json`의 `headers` 설정이 이를 강제한다. 설정을 지우면 Universal Links 전체가 조용히 실패한다.
- **로컬에서 Universal Links 검증 불가**: AASA는 HTTPS + 유효 인증서 + 리다이렉트 없음이 필수다. 로컬 `firebase serve --only hosting`(http://localhost:5000)은 페이지만 보여 준다. Universal Links는 디바이스에서만 확인된다.
