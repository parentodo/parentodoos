# AuthRepository

**Kind:** Repository
**Source:** parentodo-ios/Parentodo/Sources/Repositories/AuthRepository.swift

## Responsibility

Firebase Auth를 통한 Google, Apple, 이메일/비밀번호, 매직링크 로그인을 처리한다. nonce 생성·관리(Apple Sign-In용)와 로그아웃을 제공한다.

## Key relationships

- [[policies/product/user-state-diagram]]
- [[policies/operations/known-traps]]
- [[architecture/AppState]]

## Notes

- `ASAuthorizationController`는 로컬 변수로 생성하면 ARC가 콜백 전에 해제할 수 있다. 반드시 프로퍼티로 유지해야 한다 (CLAUDE.md 참조).
- `UIViewRepresentable` + `@Observable` + `.onChange` 조합에서 Apple Sign-In 콜백이 SwiftUI observation 그래프와 분리된 실행 컨텍스트에서 실행되면 `.onChange`가 발화하지 않는다. `signIn` 완료 후 직접 네비게이션해야 한다.
- 에뮬레이터 환경에서는 Google/Apple 로그인이 작동하지 않는다. 이메일/비밀번호 로그인을 사용한다.
- `currentAuthResult()`는 Firebase Keychain을 읽기 때문에 앱 재설치 후에도 세션이 유지될 수 있다. 개발 중 `--resetAuth` 실행 인자로 초기화한다.
