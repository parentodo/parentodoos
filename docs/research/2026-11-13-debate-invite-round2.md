# 초대 생성 MOVE 2라운드 반박 검토 (2026-11-13)

기준 커밋: `61157cd`. `attackinvite2` 워크트리는 `dev/build` 61157cd에서 분기했다.
공격 대상: 1라운드에서 살아남은 유일한 MOVE 주장, `createFamilyInvite`.
throughput checkpoint: n/a, probe-driven adversarial verification. 프로덕션 코드, Rules, Functions, 배포는 바꾸지 않았다. 쓰기는 에뮬레이터 fixture와 probe뿐이다.

## 판정

**REFUTE MOVE**. 1라운드가 제시한 Rules는 링크와 유일성을 증명하지 못한다. invite만 쓰고 index를 생략하면 같은 short code를 가진 살아있는 invite 두 개가 만들어지고(`live=2`), 전역 index를 아무 signed-in 사용자나 읽어 `family_id`와 `invite_token`을 얻은 뒤 `acceptJoinFamily`로 다른 가족에 합류할 수 있다(`ACCEPT status=200`). 가장 강한 증거는 아래 두 줄이다.

```text
DUPLICATE code=210005 A.status=200 B.status=200 live=2 A.short_code=210005 B.short_code=210005 A.used=false B.used=false
ACCEPT status=200 body={"result":{"familyId":"A","parentMemberId":"AZWHa4bUtO8pli5pn7Gn","childMemberIds":[]}}
```

이 판정은 1라운드가 증거로 든 규칙 집합에 대한 것이다. 이동 자체는 9절의 고친 규칙으로 복구된다. 1라운드의 경쟁 실험(5/5, 이번 라운드 100/100)은 틀리지 않았다. 경쟁이 아니라 **index를 쓰지 않는 invite**가 구멍이다.

## 목표와 전제

`createFamilyInvite`는 서버에서 token과 6자리 code를 만들고 invite 문서, 전역 `inviteShortCodes` 색인, collection-group 충돌 검사를 한 트랜잭션에 묶는다(`functions/src/invites.js:13-68`). 1라운드는 이 함수를 클라이언트 트랜잭션으로 옮기고 Rules가 두 문서의 링크와 code 유일성을 증명할 수 있다고 주장했다.

1라운드의 증거는 `!exists(/inviteShortCodes/{code})`, `existsAfter(family/{family_id}/invites/{invite_token})`, `getAfter(...).short_code == code` 세 조건과 5회 경쟁의 단일 승자다. 공격은 이 세 조건이 **말하는 것과 실제로 증명하는 것**의 차이를 찾는다. 특히 링크가 한 방향으로만 증명되는지, 색인 읽기가 서버의 조회 쿼터를 우회하는지, 권한 검사가 서버와 같은지, 만료와 token 엔트로피가 Rules로 유지되는지를 본다.

데이터 형태는 두 문서다.

- `family/{family_id}/invites/{token}`: `token`, `family_id`, `created_by`, `short_code`, `expires_at`, `used`, `used_by`, `created_at`, `updated_at`.
- `inviteShortCodes/{short_code}`: `family_id`, `invite_token`, `created_at`.

유일성의 단일 출처가 되려면 모든 invite가 정확히 하나의 색인 문서를 가져야 한다. 1라운드 규칙은 색인→invite 방향만 요구하고, invite→색인 방향은 요구하지 않는다.

## 1. 유일성: invite만 쓰면 색인을 우회한다

실행한 명령은 10절의 claim probe다. probe는 1라운드의 초대 관련 두 규칙 블록을 실제 Rules에 그대로 적용한 `claim.firestore.rules`를 쓴다.

```text
PASS client invite and index create -> 200 (expected allow)
PASS second family claims the same code -> 403 (expected deny)
PASS index points at a missing invite -> 403 (expected deny)
PASS invite only, no index -> 200 (expected allow)
PASS index first, invite later -> 403 (expected deny)
PASS duplicate A: invite only -> 200 (expected allow)
PASS duplicate B: invite and index -> 200 (expected allow)
DUPLICATE code=210005 A.status=200 B.status=200 live=2 A.short_code=210005 B.short_code=210005 A.used=false B.used=false
```

A 가족은 `inviteShortCodes/210005`를 쓰지 않고 invite만 만들었다. B 가족은 같은 code로 invite와 색인을 함께 만들었다. 두 invite 모두 `used=false`이고 `short_code=210005`다. 살아있는 invite 두 개가 같은 short code를 가진다.

원인은 링크의 방향이다. 색인 규칙은 `existsAfter(invite)`와 `getAfter(invite).short_code == code`로 색인→invite를 증명한다. invite 규칙은 색인의 존재를 전혀 요구하지 않는다. 그래서 invite 한 문서만 쓰는 커밋이 200으로 통과한다. 서버가 하던 collection-group 충돌 검사도 이동 후에는 없으므로, 색인에 없는 기존 invite와 같은 code를 새 invite가 가져도 막히지 않는다.

이 상태에서 code 조회는 색인이 가리키는 B 가족으로 간다. A 가족이 공유한 code는 B 가족으로 연결된다. A 가족의 invite는 token으로만 도달할 수 있다. "색인이 유일성의 단일 출처"라는 1라운드 문장은 성립하지 않는다.

## 2. 열거: 전역 색인 읽기가 조회 쿼터를 우회한다

claim 규칙은 `inviteShortCodes`와 `invites` 모두에 `allow get: if signedIn()`을 둔다. 아래는 가족에 속하지 않은 signed-in 사용자가 읽은 결과다.

```text
ENUM index status=200 family_id=A invite_token=E0aDzS-Szq9Nuzeq0c2hdRuJanDP4b4rBeRgO-42uZU
ENUM invite status=200 used=false short_code=212001
PASS outsider reads a free code -> 404 (expected 404)
ENUM scanRange=212000..212009 found=[212001,212002] directReads=10
```

색인 문서 하나가 `family_id`와 `invite_token`을 그대로 준다. 없는 code는 404, 있는 code는 200이므로 6자리 공간에 대한 오라클이 된다. Rules는 요청 횟수를 셀 수 없으므로 직접 읽기에는 `consumeInviteLookupQuota`의 20회/10분 제한이 적용되지 않는다(`functions/src/invites.js:82-98`). 10개 code를 훑어 2개를 찾은 것이 이번 실행이고, 100만 개 전체 훑기는 같은 방식의 추론이다(실행하지 않았다).

token은 `acceptJoinFamily`의 bearer 자격증명이다. 색인에서 얻은 `family_id`와 `invite_token`만으로 다른 가족에 합류되는지 별도 probe로 확인했다.

```text
CREATE status=200
LEAK index.status=200 family_id=A invite_token=QF7s4QOiTCS54OY0pWW0gsg1rcOoKQWxmwirPElM610
LEAK invite.status=200 used=false short_code=900001
ACCEPT status=200 body={"result":{"familyId":"A","parentMemberId":"AZWHa4bUtO8pli5pn7Gn","childMemberIds":[]}}
JOINED outsider.family_id=A member_id=AZWHa4bUtO8pli5pn7Gn
USED invite.used=true used_by=K0sMSpbopgcBJAm4VGA1i6X1gqJa
RESULT failures=0
```

가족에 속하지 않은 사용자가 색인을 읽고, 그 token으로 `acceptJoinFamily`를 호출해 A 가족의 구성원이 되었다. 이것이 이번 라운드의 가장 강한 단일 공격이다. 같은 probe의 `--functions` 전체 실행도 `ACCEPT outsider.family_id=A`와 `RESULT mode=claim failures=0`으로 끝났다.

같은 문서의 1라운드 2절은 "색인 읽기를 클라이언트에 열면 100만 개 code를 대입할 수 있다"는 이유로 `lookupFamilyInvite`를 KEEP했다. 그런데 이번 MOVE의 probe 규칙이 바로 그 색인 읽기를 열었다. 1라운드의 두 판정이 서로 모순된다. MOVE를 유지하려면 `lookupFamilyInvite`의 KEEP 근거가 사라지고, 반대로 lookup을 KEEP하려면 이 MOVE의 색인 읽기를 닫아야 한다.

## 3. 권한: active parent 검사가 서버보다 약하다

```text
PASS ex-parent invite while active -> 200 (expected allow)
PASS ex-parent indexes after removal -> 200 (expected allow)
PASS active parent without member doc creates invite -> 200 (expected allow)
```

서버의 `assertTransactionAuthority`는 user 문서의 `family_id`/`member_id`, family의 `active_parent_user_ids`/`archived_parent_user_ids`, 그리고 actor Member 문서의 `role`/`user_id`/`archived_at`/`deleted_at`을 모두 본다(`functions/src/adapter-core.js:13-35`). claim 규칙의 invite 생성은 `isActiveParent(familyId)`만 본다.

- `active_parent_user_ids`에는 있지만 Member 문서가 없는 사용자가 invite와 색인을 만들었다(200). 서버라면 `actor_member_mismatch`로 거부된다.
- EX 가족의 부모가 invite를 만든 뒤 관리자가 `active_parent_user_ids`에서 제거하고 `archived_parent_user_ids`에 넣었다. 그 뒤 색인 쓰기는 여전히 200이었다. 색인 규칙이 `signedIn()`만 요구하고, invite의 `created_by`가 그 사용자이면 통과하기 때문이다. 서버의 invoke 권한은 "지금 active parent"이므로, 이는 생성 시점의 권한을 나중까지 연장하는 구멍이다.

1라운드 보고서는 "실제 규칙에는 `activeParentMemberWriter`를 한 줄 더해야 한다"고 적고 probe하지 않았다. 이번 실행이 그 한 줄의 차이를 확인했다. claim 규칙 그대로는 서버보다 약한 권한으로 invite를 만든다.

## 4. 필드 parity: 키는 같고, token 엔트로피와 만료는 다르다

```text
PARITY inviteKeys=created_at,created_by,expires_at,family_id,short_code,token,updated_at,used,used_by
PARITY expectedInviteKeys=created_at,created_by,expires_at,family_id,short_code,token,updated_at,used,used_by equal=true
PARITY indexKeys=created_at,family_id,invite_token equal=true
PARITY expiresInDays=7.000 server=7.000
PASS weak token is accepted -> 200 (expected allow)
```

| 필드 | 서버 `invites.js:13-68` | claim 규칙 | 차이 |
|---|---|---|---|
| `token` | 32 random bytes, base64url 43자 | 임의 string, 형식 검사 없음 | `"1"`도 200. 서버의 엔트로피 보장이 사라진다 |
| `family_id` | 함수 인자 | `== familyId` | 같음 |
| `created_by` | `request.auth.uid` | `== request.auth.uid` | 같음 |
| `short_code` | 6자리 0-padded | `^[0-9]{6}$` | 같음 |
| `expires_at` | `now + 7일` | `request.time + 6..8일` | 8일까지 허용, 6일 경계 거부 |
| `used` | `false` | `== false` | 같음 |
| `used_by` | `null` | `== null` | 같음 |
| `created_at` | 함수 시작 시각 `now` | `request.time` transform | 구조적 차이, 이동 후에는 문제 없음 |
| `updated_at` | 함수 시작 시각 `now` | `request.time` transform | 위와 같음 |

색인 문서의 세 필드(`family_id`, `invite_token`, `created_at`)는 서버와 같다.

token은 `acceptJoinFamily`가 familyId와 함께 받는 bearer 값이다. 서버는 32바이트 난수를 보장하지만, claim 규칙은 `"1"`을 허용한다. 악성 클라이언트가 자기 가족의 invite에 약한 token을 쓰는 것은 자해에 가깝다. 그러나 이동의 전제는 "Rules가 남은 경계"이므로, token 엔트로피를 클라이언트 구현에 맡기는 것은 필드 parity의 실질적 손실이다. 9절의 strict 규칙은 43자 base64url을 요구해 이를 닫는다.

## 5. 만료: 6~8일 밴드는 유지되지만 8일은 서버보다 하루 길다

```text
PASS expiry 30 days -> 403 (expected deny)
PASS expiry 365 days -> 403 (expected deny)
PASS expiry year 2100 -> 403 (expected deny)
PASS expiry 9 days -> 403 (expected deny)
PASS expiry 8 days -> 200 (expected allow)
PASS expiry 7 days -> 200 (expected allow)
PASS expiry 6 days -> 403 (expected deny)
PASS expiry 6 days plus one hour -> 200 (expected allow)
PASS expiry string timestamp -> 403 (expected deny)
PASS expiry null timestamp -> 403 (expected deny)
PASS expiry missing field -> 403 (expected deny)
```

- 30일, 365일, 2100년, 9일은 모두 403이다. 먼 미래 만료는 만들 수 없다.
- `null`, 누락, string은 403이다. 만료 없는 invite도 만들 수 없다.
- 8일은 200이다. 서버의 정확한 7일보다 하루 길다. 6일 정각은 403이고, 6일+1시간은 200이다. 밴드는 `(6일, 8일]`이다.
- 생성에는 서버 쿼터가 없다. 서버의 rate limit은 조회(`consumeInviteLookupQuota`)에만 있으므로 "rate limit을 넘겨 오래 사는 invite"는 생성 경로에 해당하지 않는다. 이 공격은 실패다.
- 기기 시계가 1일 이상 느리면 6일 경계에서 거부된다. 보안 침해는 아니고 신뢰성 문제다. 1라운드가 인정한 편차가 그대로 남는다.

`9999-12-31`은 Rules 평가 전에 Firestore API가 400 INVALID_ARGUMENT로 거부했다. Rules를 보려면 2100년을 써야 했고, 그 값은 403이었다.

## 6. 예약: 코드 블록을 선점할 수 있고 Rules는 개수를 셀 수 없다

```text
RESERVE allowed=102/102 batchSize=2
PASS second family blocked by reserved code -> 403 (expected deny)
RESERVE index read status=200
```

A 가족이 102개 code를 51개의 2-pair 커밋으로 모두 예약했다. 예약된 code를 B 가족이 쓰려 하면 403이다. 색인 읽기는 200이므로 예약된 code의 token도 읽힌다.

서버도 생성 쿼터가 없으므로 많은 invite를 만들 수 있다. 차이는 비용과 선택성이다. 서버는 code가 무작위이고 invite마다 함수 호출이 든다. 클라이언트는 code를 고를 수 있고, 한 커밋에 여러 쌍을 넣을 수 있다. 102개는 짧은 실행으로 가능한 양이다. Rules는 요청 수나 가족별 invite 수를 셀 수 없으므로, 이 이동은 targeted squatting과 색인 채우기를 싸게 만든다.

strict 규칙도 이 공격을 막지 못한다(30/30). 이동을 유지하려면 만료된 invite의 색인 정리, 가족별/전역 생성 제한, 또는 6자리보다 긴 code가 서버 쪽에 남아야 한다. 1라운드 비용 계산에는 이 항목이 없었다.

## 7. 삭제·덮어쓰기: 막힌다

```text
PASS outsider deletes index -> 403 (expected deny)
PASS outsider overwrites index -> 403 (expected deny)
PASS owner updates index -> 403 (expected deny)
PASS outsider deletes invite -> 403 (expected deny)
PASS outsider marks invite used -> 403 (expected deny)
PASS owner extends invite -> 403 (expected deny)
PASS outsider indexes another family's invite -> 403 (expected deny)
ABUSE indexAfter status=200 family_id=A invite_token=E0aDzS-Szq9Nuzeq0c2hdRuJanDP4b4rBeRgO-42uZU
```

`allow update, delete: if false`가 유지된다. 다른 가족의 색인을 지우거나 덮어쓸 수 없다. 소유자도 자기 색인을 바꿀 수 없다. 색인은 write-once이고, invite가 사용되거나 만료돼도 색인은 남는다. code는 회수되지 않는다. 서버 경로도 같은 성질이지만, 클라이언트 생성은 채우는 비용을 낮춘다. 이 항목 자체는 공격 성공이 아니다.

## 8. 실패한 공격

### 8.1 경쟁

```text
RACE 2x100 rounds=100 contenders=2 winners=100 expected=100 anomalies=0 duplicateRounds=0
RACE 5x30 rounds=30 contenders=5 winners=30 expected=30 anomalies=0 duplicateRounds=0
RACE same-family rounds=40 contenders=2 winners=40 expected=40 anomalies=0 duplicateRounds=0
```

서로 다른 두 가족 100회, 다섯 가족 30회, 같은 가족 두 token 40회를 동시에 커밋했다. 매회 정확히 한 건만 200이었고, 색인과 invite의 code가 어긋난 라운드는 없었다. 색인 문서 쓰기는 create이고, 규칙의 `!exists`와 Firestore create 의미가 한 승자를 만든다. 1라운드의 5/5는 재현됐고 더 강해졌다. 경쟁은 이 주장의 약점이 아니다.

### 8.2 index만 쓰기 / index 먼저 쓰기

`index points at a missing invite -> 403`, `index first, invite later -> 403`. 색인 규칙의 `existsAfter(invite)`가 막는다. 색인만으로 code를 선점할 수 없다.

### 8.3 실패한 트랜잭션 뒤 재시도

```text
RETRY loser invite exists=false status=404
```

A가 code를 잡은 뒤 B의 같은-code 커밋은 403이었고, B의 invite 문서는 존재하지 않았다. 커밋이 원자적이므로 패자는 아무것도 남기지 않는다. B가 새 code로 재시도하면 200이다.

### 8.4 삭제·덮어쓰기

7절의 모든 시도가 403이고, 색인은 원래 값을 유지했다.

### 8.5 필드 가드

`created_by` 불일치, `used=true`, `used_by` 비-null, `created_at` 리터럴, 추가 필드, 5자리/7자리/문자 code, `family_id` 불일치, `used_by` 누락은 모두 403이다. 1라운드의 필드 가드는 유효하다.

### 8.6 먼 미래·무기한 만료

30일, 365일, 2100년, 9일, string, null, 누락이 모두 403이다. 밴드가 유지된다.

## 9. 고친 규칙은 공격을 막는다

1라운드 규칙에 다섯 가지를 더한 `strict.firestore.rules`를 같은 probe로 돌렸다. 이 규칙은 1라운드의 주장이 아니라 이번 라운드의 반증에 대한 수정안이다.

```text
== strict: uniqueness ==
PASS client invite and index create -> 200 (expected allow)
PASS invite only, no index -> 403 (expected deny)
PASS index points at a missing invite -> 403 (expected deny)
PASS second family claims the same code -> 403 (expected deny)
== strict: expiry ==
PASS expiry 8 days -> 200 (expected allow)
PASS expiry 7 days -> 200 (expected allow)
PASS expiry 9 days -> 403 (expected deny)
PASS expiry 6 days -> 403 (expected deny)
== strict: field parity ==
PARITY inviteKeys=created_at,created_by,expires_at,family_id,short_code,token,updated_at,used,used_by equal=true
PARITY indexKeys=created_at,family_id,invite_token equal=true
PASS weak token is rejected -> 403 (expected deny)
== strict: enumeration ==
PASS outsider index read -> 403 (expected deny)
PASS outsider invite read -> 403 (expected deny)
== strict: authority ==
PASS active parent without member doc -> 403 (expected deny)
PASS ex-parent invite while active -> 200 (expected allow)
PASS ex-parent after removal -> 403 (expected deny)
== strict: deletion and overwrite ==
PASS outsider deletes index -> 403 (expected deny)
PASS outsider overwrites index -> 403 (expected deny)
PASS owner updates index -> 403 (expected deny)
RACE 2x100 rounds=100 contenders=2 winners=100 expected=100 anomalies=0 duplicateRounds=0
RESULT mode=strict failures=0
```

수정안은 다음 다섯 가지다.

1. invite 생성에 색인을 요구한다. `existsAfter(/inviteShortCodes/$(request.resource.data.short_code))`, `getAfter(...).invite_token == inviteId`, `getAfter(...).family_id == familyId`. 1라운드에 없던 converse 링크다.
2. `invites`와 `inviteShortCodes`의 클라이언트 읽기를 닫는다(`allow get: if false`). 생성 규칙의 `existsAfter`/`getAfter`는 서버 평가이므로 클라이언트 읽기가 필요 없다. 클라이언트 트랜잭션이 색인을 미리 읽어 충돌을 확인하려 했다면 그 읽기를 빼고 커밋 실패로 재시도한다.
3. 권한을 서버와 맞춘다. invite 생성은 `activeParentMemberWriter(familyId, currentUserMemberId())`, 색인 생성은 `isActiveParent(request.resource.data.family_id)`와 `getAfter(invite).expires_at > request.time`.
4. token 형식을 `^[A-Za-z0-9_-]{43}$`로 고정한다.
5. 만료 밴드는 유지하거나 7일 ± 시계 오차로 좁힌다. 8일 허용과 6일 경계 거부는 남는다.

strict도 6절의 예약 공격은 막지 못한다(30/30). Rules가 개수를 셀 수 없기 때문이다. 이동을 유지하려면 만료 색인 정리와 생성 제한을 서버에 남겨야 한다.

## 10. 재현

probe 디렉터리는 `docs/research/probes/2026-11-13-debate-invite-round2/`다. 생성된 `*.firestore.rules`는 gitignore 대상이고 `generate-probe-rules.js`가 실제 Rules에서 만든다.

```bash
node docs/research/probes/2026-11-13-debate-invite-round2/generate-probe-rules.js
```

baseline(실제 Rules):

```bash
firebase emulators:exec --project parentodo-4e4c6 \
  --config docs/research/probes/2026-11-13-debate-invite-round2/firebase.baseline.json \
  --only auth,firestore \
  "node docs/research/probes/2026-11-13-debate-invite-round2/invite-probe.js baseline"
```

claim(1라운드 규칙):

```bash
firebase emulators:exec --project parentodo-4e4c6 \
  --config docs/research/probes/2026-11-13-debate-invite-round2/firebase.claim.json \
  --only auth,firestore \
  "node docs/research/probes/2026-11-13-debate-invite-round2/invite-probe.js claim"
```

strict(수정안):

```bash
firebase emulators:exec --project parentodo-4e4c6 \
  --config docs/research/probes/2026-11-13-debate-invite-round2/firebase.strict.json \
  --only auth,firestore \
  "node docs/research/probes/2026-11-13-debate-invite-round2/invite-probe.js strict"
```

색인 누출에서 합류까지:

```bash
ln -sfn /Users/jpark/parentodoos/functions/node_modules functions/node_modules
firebase emulators:exec --project parentodo-4e4c6 \
  --config docs/research/probes/2026-11-13-debate-invite-round2/firebase.claim-functions.json \
  --only auth,firestore,functions \
  "node docs/research/probes/2026-11-13-debate-invite-round2/accept-leak.js"
```

전체 claim probe를 functions와 함께 돌리는 변형은 같은 config에서 스크립트만 바꾼다.

```bash
firebase emulators:exec --project parentodo-4e4c6 \
  --config docs/research/probes/2026-11-13-debate-invite-round2/firebase.claim-functions.json \
  --only auth,firestore,functions \
  "node docs/research/probes/2026-11-13-debate-invite-round2/invite-probe.js claim --functions"
```

포트는 오프셋 60이다. Firestore 8140, Auth 9159, Functions 5061. baseline 로그:

```text
PASS client invite and index create -> 403 (expected deny)
PASS client invite only -> 403 (expected deny)
PASS client index only -> 403 (expected deny)
PASS outsider index read -> 403 (expected deny)
PASS outsider invite read -> 403 (expected deny)
RESULT mode=baseline failures=0
```

## 11. 확인하지 않은 것

- 프로덕션 Rules, Functions, 앱을 배포하거나 수정하지 않았다. iOS 빌드와 앱 실행도 하지 않았다. 증거는 Firestore/Auth/Functions 에뮬레이터 실행이다.
- Functions 에뮬레이터는 호스트 Node 25에서 돌았고, `functions/package.json`의 engines는 22다. `acceptJoinFamily` 호출은 통과했지만 런타임 버전 차이는 남는다.
- 경쟁 시험은 REST `:commit` 원자 커밋이다. iOS SDK의 `runTransaction` 읽기 집합 충돌 감지와 완전히 같지는 않다. 다만 색인 문서 create 의미가 한 승자를 만들고, 100/100이 일치한다.
- 100만 code 전체 열거는 돌리지 않았다. 10개 직접 읽기에서 2개를 찾은 결과와 Rules에 요청 카운터가 없다는 사실로 추론했다.
- `lookupFamilyInvite`의 20회/10분 쿼터 자체는 호출해 보지 않았다. 이번 발견은 그 쿼터를 우회하는 색인 직접 읽기다.
- 9999년 timestamp는 Firestore API가 400으로 거부해 Rules 평가를 보지 못했다. 2100년으로 대체했다.
- 1라운드 claim의 초대 관련 두 블록을 그대로 썼다. 1라운드 probe의 다른 변경(가이드 버전, 커스텀 Todo receipt)은 초대와 무관해 넣지 않았다. `activeParentMemberWriter` 한 줄도 넣지 않았다. strict는 이번 라운드의 수정안이며 1라운드 코드가 아니다.
- `scripts/verify/rules-test-invites.js`의 REQ-015는 클라이언트 Invite create/read가 거부된다고 단정한다. 이동하면 이 테스트와 `docs/policies/domain/firestore-data-model-contract.md:18,68`도 함께 바뀌어야 한다. 프로덕션 코드 읽기 전용 규칙 때문에 수정하지 않았다.
- 예약 공격의 102개는 한 번의 실행이다. 100만 개 채우기의 비용과 시간은 측정하지 않았다.

## 12. 결론

1라운드의 경쟁 증거는 맞다. 색인을 함께 쓰는 한 커밋은 code 유일성을 지킨다. 그러나 그 증거는 "모든 invite가 색인을 쓴다"는 클라이언트 계약을 전제하고, Rules는 그 계약을 강제하지 않는다. invite만 쓰는 커밋이 200이고, 같은 code의 살아있는 invite 두 개가 만들어졌다.

색인 읽기는 더 나쁘다. 모든 signed-in 사용자가 `family_id`와 `invite_token`을 읽고, 그 token으로 가족에 합류했다. 1라운드가 `lookupFamilyInvite`를 KEEP한 근거(조회 쿼터)를 이 MOVE의 규칙이 스스로 무효화한다.

따라서 1라운드의 MOVE 주장은 **REFUTE MOVE**다. 이동 자체는 9절의 다섯 가지 수정으로 복구되고 strict probe가 모든 공격을 막는다. 다음 라운드는 (a) 1라운드 규칙을 그대로 머지하지 말고, (b) converse 링크·읽기 차단·권한 일치·token 형식·만료 밴드를 반영한 뒤, (c) 예약과 만료 색인 정리를 서버에 남기는 결정을 해야 한다.
