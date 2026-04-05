# Parentodo Web

Firebase Hosting 기반 정적 웹페이지. 앱 초대 링크 랜딩 페이지.

## 구조

```
parentodo-web/
└── public/
    ├── .well-known/          # Apple App Site Association 등
    ├── index.html            # 메인 랜딩 페이지
    ├── invite.html           # 초대 링크 랜딩 (prod)
    └── dev-invite.html       # 초대 링크 랜딩 (dev)
```

## 배포

Firebase Hosting으로 배포. `firebase.json`의 hosting 설정 참조.

```bash
firebase deploy --only hosting
```

## 관련 문서

- 초대 플로우: `docs/service-overview.md`
- Firebase 프로젝트: `parentodo-4e4c6`
