## D-20 릴리스 영수증은 만들지 않는다

- 대상: TestFlight 배포 게이트(`scripts/tf-deploy.sh` 의 `FamilyCreateReleaseCheckpoint`).
- 모호한 점: 여섯 게이트(`strict_lint, architecture, test_only, debug_build, release_build, local_build`)의 명령 매핑이 저장소 어디에도 없다. 스크립트, 테스트, `docs/policies/operations/` 를 모두 확인했다.
- 결정: 명령을 추측해서 영수증을 만들지 않는다. 배포는 이 저장소 밖의 릴리스 파이프라인에 맡긴다.
- 근거: 영수증은 "무엇을 실행했는지"를 주장하는 산출물이다. 매핑을 모르는 채 만들면 통과하더라도 사실과 다른 기록이 된다.
- 대신 확인한 것: `local-build.sh` 전체 통과(커버리지 83.4%), SwiftLint strict 0건, ParentodoTests 1257건, Debug/Release 빌드 성공.
