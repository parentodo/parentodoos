# Firestore 글로벌 리전 전략 리서치 리포트

> 작성일: 2026-03-28
> 조건: 일본/미국/유럽 각 30만명 균등 분포 (총 90만 유저), Firestore DB

---

## Executive Summary

**단일 DB 최적 리전: `nam5` (US multi-region)**
3개 대륙 평균 latency가 가장 낮고 (평균 ~110ms), Firestore의 multi-region 중 유일하게 미국-유럽-아시아 중간 지점 역할을 함. 다만 일본 유저 write latency (~130ms)가 단점.

**비용 최적 전략: `us-central1` (regional) + 오프라인 캐시 + Data Bundles**
multi-region 대비 operation 비용 50% 절감. 육아 투두앱 특성상 write 빈도가 낮아 regional로도 충분.

---

## 1. Firestore 리전 옵션 정리

### 1.1 Multi-Region (높은 가용성, 높은 비용)

| 로케이션 | 리전 ID | 포함 리전 | SLA |
|----------|---------|-----------|-----|
| North America | `nam5` | us-central1, us-central2 | 99.999% |
| Europe | `eur3` | europe-west1, europe-west4 | 99.999% |

- **아시아 multi-region은 없음** — Firestore의 가장 큰 제약
- Write는 여러 리전에 commit 후 응답 → **regional 대비 write latency 증가**
- Read는 가장 가까운 replica에서 응답 → **read latency는 개선**

### 1.2 Single Region (낮은 비용, 낮은 가용성)

| 리전 | 위치 | SLA |
|------|------|-----|
| `us-central1` | Iowa, USA | 99.99% |
| `us-west1` | Oregon, USA | 99.99% |
| `asia-northeast1` | Tokyo, Japan | 99.99% |
| `europe-west1` | Belgium, Europe | 99.99% |

### 1.3 Multi-Database (2024 GA)

- **프로젝트당 여러 Firestore DB 인스턴스** 생성 가능
- 각 DB를 **다른 리전**에 배치 가능
- 독립적 성능 격리 (한 DB의 hotspot이 다른 DB에 영향 없음)
- Firestore Native Mode + Datastore Mode 혼용 가능

> 출처: [Firestore Multiple Databases GA](https://cloud.google.com/blog/products/databases/firestore-multiple-databases-is-now-generally-available)

---

## 2. 리전별 Latency 분석

### 2.1 GCP 리전 간 네트워크 RTT (Premium Tier 기준)

| 출발 → 도착 | 예상 RTT | 비고 |
|-------------|----------|------|
| Tokyo ↔ us-central1 | ~120-140ms | 태평양 횡단 |
| Tokyo ↔ us-west1 | ~95-110ms | 최단 태평양 경로 |
| Tokyo ↔ europe-west1 | ~220-280ms | 가장 먼 경로 |
| us-central1 ↔ europe-west1 | ~95-110ms | 대서양 횡단 |
| us-east1 ↔ europe-west1 | ~75-90ms | 최단 대서양 경로 |
| 리전 내부 | ~1-5ms | 동일 리전 |

> 측정 도구: [GCPing.com](https://www.gcping.com/), [Cloud Ping Test](https://cloudpingtest.com/gcp)
> 실제 Firestore latency = 네트워크 RTT + DB 처리 시간(~5-20ms)

### 2.2 단일 DB 시나리오별 3개 대륙 Latency 비교

#### 시나리오 A: `nam5` (US multi-region) ← 추천

| 대륙 | Read Latency | Write Latency | 유저 수 |
|------|-------------|---------------|---------|
| 일본 | ~130ms | ~140ms+ | 300K |
| 미국 | ~10-30ms | ~20-40ms | 300K |
| 유럽 | ~100ms | ~110ms+ | 300K |
| **가중 평균** | **~80ms** | **~90ms** | **900K** |

#### 시나리오 B: `eur3` (EU multi-region)

| 대륙 | Read Latency | Write Latency | 유저 수 |
|------|-------------|---------------|---------|
| 일본 | ~250ms | ~260ms+ | 300K |
| 미국 | ~80-100ms | ~100ms+ | 300K |
| 유럽 | ~10ms | ~20ms+ | 300K |
| **가중 평균** | **~113ms** | **~127ms** | **900K** |

#### 시나리오 C: `asia-northeast1` (Tokyo regional)

| 대륙 | Read Latency | Write Latency | 유저 수 |
|------|-------------|---------------|---------|
| 일본 | ~5ms | ~10ms | 300K |
| 미국 | ~110ms | ~115ms | 300K |
| 유럽 | ~250ms | ~260ms | 300K |
| **가중 평균** | **~122ms** | **~128ms** | **900K** |

#### 시나리오 D: `us-central1` (Iowa regional) ← 비용 최적

| 대륙 | Read Latency | Write Latency | 유저 수 |
|------|-------------|---------------|---------|
| 일본 | ~130ms | ~135ms | 300K |
| 미국 | ~10ms | ~15ms | 300K |
| 유럽 | ~100ms | ~105ms | 300K |
| **가중 평균** | **~80ms** | **~85ms** | **900K** |

**핵심 발견**: `us-central1` (regional)이 `nam5` (multi-region)과 거의 동일한 latency를 보이면서 비용은 절반.

---

## 3. 비용 분석

### 3.1 Firestore 요금 비교

| 항목 | Regional (US) | Multi-Region (nam5) | 차이 |
|------|--------------|--------------------:|------|
| Reads / 100K | $0.03 | $0.06 | **2x** |
| Writes / 100K | $0.09 | $0.18 | **2x** |
| Deletes / 100K | $0.01 | $0.02 | **2x** |
| Storage / GB / month | $0.15 | $0.30+ | **~2x** |
| SLA | 99.99% | 99.999% | 연 5분 vs 50분 다운타임 |

> 출처: [Firestore Pricing](https://cloud.google.com/firestore/pricing), [Airbyte Pricing Guide](https://airbyte.com/data-engineering-resources/google-firestore-pricing)

### 3.2 월간 비용 시뮬레이션

**가정**: 육아 투두앱 — DAU 30% (270K), 유저당 하루 평균 reads 20회, writes 5회

| 항목 | 월간 볼륨 | Regional ($) | Multi-Region ($) |
|------|----------|-------------|-----------------|
| Reads | 270K × 20 × 30 = 162M | $48.60 | $97.20 |
| Writes | 270K × 5 × 30 = 40.5M | $36.45 | $72.90 |
| Deletes | ~5M | $0.50 | $1.00 |
| Storage | ~10GB | $1.50 | $3.00 |
| Network egress | ~50GB | $6.00 | $6.00 |
| **월간 합계** | | **~$93** | **~$180** |
| **연간 합계** | | **~$1,116** | **~$2,160** |

**Regional 선택 시 연간 ~$1,044 절감** (약 48% 절감)

### 3.3 Multi-Database 비용 (3개 리전)

| 항목 | 3× Regional DB | 비고 |
|------|---------------|------|
| Operations | $93 × 1 (동일 총 볼륨, 리전 분산) | 각 리전에서 1/3 볼륨 |
| Storage | $1.50 × 3 = $4.50 | 3개 DB에 데이터 복제 |
| Sync Functions | ~$10-30/월 | Cloud Functions 동기화 비용 |
| **월간 합계** | **~$108-128** | |

---

## 4. 전략별 비교 및 추천

### 4.1 전략 비교표

| 전략 | Latency (평균) | 월 비용 | 복잡도 | 가용성 |
|------|---------------|---------|--------|--------|
| **A. `us-central1` regional + 오프라인 캐시** | Read ~0ms (캐시) / Write ~85ms | ~$93 | 낮음 | 99.99% |
| **B. `nam5` multi-region** | Read ~80ms / Write ~90ms | ~$180 | 낮음 | 99.999% |
| **C. Multi-DB (3개 리전)** | Read ~5-10ms / Write ~10-15ms | ~$120 | 높음 | 99.99% |
| **D. `us-central1` + Data Bundles** | Read ~0ms (번들) / Write ~85ms | ~$60-70 | 중간 | 99.99% |

### 4.2 추천: 단계적 접근

#### Phase 1 (런칭~MAU 10만): `us-central1` Regional + 오프라인 캐시 ✅

- **비용**: 최저 (~$93/월 at 900K users)
- **Latency**: 오프라인 캐시로 read는 즉시, write만 서버 latency 영향
- **이유**:
  - 육아 투두앱은 **read-heavy, write-light** — 캐시 효과 극대화
  - 유저가 자기 투두를 읽는 건 캐시에서, 새 투두 생성/수정만 서버 왕복
  - write 130ms는 UX에 거의 영향 없음 (optimistic update 적용 시)
  - `nam5` 대비 operation 비용 50% 절감

```
구현 체크리스트:
✅ Firestore 오프라인 캐시 활성화 (iOS/Android 기본 활성)
✅ Optimistic UI update (write 전에 UI 먼저 반영)
✅ 리전: us-central1
```

#### Phase 2 (MAU 10만~50만): + Data Bundles 도입

- **추가 절감**: read 비용 30-40% 감소
- 공통 데이터(투두 템플릿, 카테고리 목록 등)를 CDN에서 번들로 제공
- Firestore read 과금 없이 초기 데이터 로드

> 출처: [Firestore Data Bundles](https://firebase.blog/posts/2021/04/firestore-supports-data-bundles/)

#### Phase 3 (MAU 50만+, 일본 유저 불만 시): Multi-Database 검토

- `asia-northeast1` (일본) + `us-central1` (미국) + `europe-west1` (유럽)
- Cloud Functions로 cross-region 동기화
- 유저 위치 기반 DB 라우팅
- Conflict resolution: last-write-wins (서버 타임스탬프 기반)

> 출처: [Cross-Region Replication](https://oneuptime.com/blog/post/2026-02-17-how-to-implement-cross-region-firestore-replication-for-global-application-availability/view), [Custom Replication (crossfiresync)](https://medium.com/@jaredhatfield/overcoming-firestores-multi-region-limitations-with-custom-data-replication-df09bc5850cf)

---

## 5. Firestore 오프라인 캐시 주의사항

| 장점 | 주의사항 |
|------|---------|
| Read는 로컬 캐시에서 즉시 반환 | 캐시된 데이터에 대한 쿼리는 인덱스 없이 풀스캔 |
| 네트워크 없어도 앱 동작 | 기본 캐시 크기 100MB (모바일) — 초과 시 자동 정리 |
| Realtime listener 사용 시 캐시 우선 반환 후 서버 데이터 업데이트 | "오프라인 퍼스트" DB로 설계되지 않음 — 대량 오프라인 데이터 비추천 |
| write 시 optimistic update 가능 | 오프라인 write queue가 길어지면 동기화 지연 발생 가능 |

> 출처: [Firestore Offline Data](https://firebase.google.com/docs/firestore/manage-data/enable-offline), [Cache Optimization](https://medium.com/firebase-developers/firestore-clients-to-cache-or-not-to-cache-or-both-8f66a239c329)

---

## 6. 비용 최적화 체크리스트 (90만 유저 기준)

### 필수 (Phase 1)
- [ ] **오프라인 캐시 활성화** — iOS/Android 기본 활성, 확인만
- [ ] **Optimistic UI update** — write 응답 대기 없이 UI 먼저 반영
- [ ] **Realtime listener 사용** — 단발 fetch 대신 listener로 캐시 활용
- [ ] **쿼리 최적화** — 필요한 필드만 select, 컬렉션 전체 fetch 금지
- [ ] **Batch writes** — 여러 write를 하나의 batch로 묶기

### 권장 (Phase 2)
- [ ] **Data Bundles** — 공통/정적 데이터를 CDN 경유로 배포 (read 비용 30-40% 절감)
- [ ] **Listener 생명주기 관리** — 화면 벗어나면 listener detach
- [ ] **Pagination** — 리스트 쿼리에 limit 적용
- [ ] **데이터 비정규화** — join 대신 중복 저장으로 read 횟수 최소화

### 고급 (Phase 3)
- [ ] **Multi-Database** — 리전별 DB 분리 + Cloud Functions 동기화
- [ ] **Firebase Performance Monitoring** — 리전별 latency 실측 모니터링
- [ ] **커스텀 캐싱 레이어** — 앱 레벨 in-memory 캐시 (Firestore 캐시 위에 추가)

---

## 7. 최종 결론

| 질문 | 답변 |
|------|------|
| **단일 DB 최적 리전?** | `us-central1` (regional) — latency와 비용 모두 최적 |
| **왜 nam5가 아닌가?** | 거의 동일한 latency에 비용 2배. SLA 차이(99.99% vs 99.999%)는 육아앱에 과잉 |
| **일본 유저 latency 문제?** | Optimistic update + 오프라인 캐시로 체감 latency 최소화 |
| **비용 최소화 핵심?** | Regional DB + 오프라인 캐시 + Data Bundles = 연간 ~$720-840 (nam5 대비 60% 절감) |
| **언제 Multi-DB?** | 일본 유저가 write latency 불만을 실제로 보고할 때 (측정 후 결정) |

---

## Sources

- [Cloud Firestore Locations](https://firebase.google.com/docs/firestore/locations) — Firebase 공식 리전 문서
- [Firestore Pricing](https://cloud.google.com/firestore/pricing) — Google Cloud 공식 가격
- [Firestore Multiple Databases GA](https://cloud.google.com/blog/products/databases/firestore-multiple-databases-is-now-generally-available) — Multi-DB 기능 GA 발표
- [Cross-Region Replication Guide](https://oneuptime.com/blog/post/2026-02-17-how-to-implement-cross-region-firestore-replication-for-global-application-availability/view) — 리전 간 복제 구현 가이드
- [Custom Replication (crossfiresync)](https://medium.com/@jaredhatfield/overcoming-firestores-multi-region-limitations-with-custom-data-replication-df09bc5850cf) — 커스텀 동기화 오픈소스
- [Firestore Data Bundles](https://firebase.blog/posts/2021/04/firestore-supports-data-bundles/) — Data Bundles로 비용 절감
- [Firestore Offline Persistence](https://firebase.google.com/docs/firestore/manage-data/enable-offline) — 오프라인 캐시 공식 문서
- [Bucketeer Multi-Region Case Study](https://bucketeer.io/blog/improving-global-latency-with-multi-region-deployment-on-gcp/) — 글로벌 latency 개선 사례 (Tokyo→Frankfurt 400ms→100ms 이하)
- [GCPing.com](https://www.gcping.com/) — GCP 리전 latency 실측 도구
- [Google Cloud Region Picker](https://cloud.withgoogle.com/region-picker/) — 리전 선택 도구
- [Airbyte Firestore Pricing Guide](https://airbyte.com/data-engineering-resources/google-firestore-pricing) — 가격 가이드 및 최적화 팁
- [Firebase Cost Breakdown](https://candoconsulting.medium.com/firebase-costs-a-comprehensive-breakdown-27da1c403873) — 규모별 비용 시뮬레이션

## Related
- [[policies/architecture/software-architecture]]
- [[policies/domain/family-invite-flow]]
