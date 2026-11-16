# 로컬 개발 (Firebase Emulator)

```bash
./scripts/local-dev.sh              # 에뮬레이터 + 빌드 + 시뮬레이터 실행
./scripts/local-dev.sh --skip-build # 에뮬레이터만 시작 (기존 빌드 사용)
./scripts/local-dev.sh --emulators-only  # 에뮬레이터만 (앱 실행 안 함)
./scripts/local-dev.sh --stop       # 에뮬레이터 종료
```

- **에뮬레이터 UI**: http://127.0.0.1:4000
- **DB 제약**: 에뮬레이터는 named database 미지원 → `--useEmulators` 시 `(default)` DB 사용
- **Rules 적용**: `emulator-lib.sh`는 `firebase.json`에서 `(default)` DB만 남긴 설정(`.firebase-emulators.<scope>.json`)으로 에뮬레이터를 띄워 `firestore.rules`를 적용한다. 다중 DB 설정이면 firebase-tools가 Rules를 로드하지 않기 때문이다. 비인증 쓰기가 403이 아니면 시작·재사용을 거절한다.
- **코드 서명**: 에뮬레이터 빌드는 `CODE_SIGN_IDENTITY=-` (ad-hoc) 필수. `CODE_SIGNING_ALLOWED=NO`이면 키체인 접근 불가 → Firebase Auth 실패
- **OAuth 불가**: Google/Apple 로그인은 에뮬레이터에서 작동 안 함. **이메일/비밀번호** 사용

## 에뮬레이터 로그인 방법

1. 이메일 입력 → "Send sign-in link" 탭
2. "Sign in with password" (회색 텍스트) 탭
3. 비밀번호 입력 → Continue
4. 계정이 없으면 자동 생성됨 (error 17011 → `createAccountWithEmail` fallback)

## 알려진 함정

- `Firestore.firestore()`와 `Firestore.firestore(database: "(default)")`는 **별도 싱글턴**일 수 있음 → 양쪽 모두 에뮬레이터 설정 필요
- DerivedData에 여러 `Parentodo-*` 폴더 존재 시 `find | head -1`은 **최신이 아닌** 폴더 선택 → `ls -td | head -1` 사용
