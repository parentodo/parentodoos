# readyfix-test 리뷰 — st_01a1d99a

검증 대상: head `7c840f64` (base `dev/build` = `8bcf6476`). Diff는 테스트 파일 1개뿐이다: `TodoMutationReadinessTests.swift` — `committedTodo`가 이제 `subjectMemberIdOverride`, `anchorRef`, `taskType`를 원본 row에서 보존하고, `makeStore`가 Guide row가 앵커되는 child Member를 추가한다. assertion은 삭제·약화되지 않았고(`chainChecksEveryAffectedTodo`는 ready → shift 차단 → repo 미호출 → saving 오류를 그대로 검증), product 소스는 변경 없음, 추가된 Member로 인해 다른 테스트가 무의미해지지 않음. fixture가 이제 실제 committed Guide row와 일치한다(subject/anchor/taskType가 커밋 후에도 유지되며 `functions/src/chain-shift.js`의 subjectMemberId 체인 범위와 부합). product에서 nil subject member를 허용하는 대안은 유효한 가드를 깨진 fixture에 맞춰 약화시키는 것이므로 기각. 전체 보고서: `/Users/jpark/parentodoos/.omo/evidence/st_01a1d99a-code-review.md`.

Verdict: APPROVE
