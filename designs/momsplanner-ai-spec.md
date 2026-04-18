# 맘스플래너 디자인 시스템 — AI 사양서 v1

> **이 문서의 목적**: Pencil AI가 맘스플래너 화면을 생성할 때 즉시 참조하는 단일 소스.
> 모든 값은 명확한 수치로 명시되어 있음. 추측 금지.

---

## 1. 프로젝트 정체성

| 항목 | 값 |
|---|---|
| 앱명 | 맘스플래너 (임신·육아 관리) |
| 톤앤매너 | Warm Minimal — 따뜻하고 동글동글하고 귀여운 |
| 플랫폼 | 모바일 우선 (iOS/Android) |
| 기본 언어 | 한국어 (ko) |
| 컬러 모드 | Light + Dark 양방향 지원 |

**디자인 원칙 3가지**
1. **둥글게** — 날카로운 모서리 없음. 버튼은 항상 캡슐(full radius). 카드는 12~24px radius.
2. **따뜻하게** — 브랜드 컬러는 파스텔 레드(#FFA09E). 차갑거나 무거운 색상 지양.
3. **단순하게** — 화면당 primary 버튼은 1개. 타이포그래피는 body/large(16px) 또는 body/small(12px) 2단계만.

---

## 2. 컬러 토큰

### 2-1. Primitive 색상표 (raw 값 — 직접 사용 금지, semantic 토큰 경유)

#### Red 팔레트
| 단계 | 헥스 코드 |
|---|---|
| red/100 | #FFF0EF |
| red/200 | #FFD6D5 |
| red/300 | #FFA09E ← **Brand Primary** |
| red/400 | #FF7875 |
| red/500 | #E04E4B |
| red/600 | #C02825 |
| red/700 | #92020C ← **Brand Text (가독성용)** |
| red/800 | #6B0007 |
| red/900 | #450004 |
| red/1000 | #200002 |

#### Brown 팔레트 (Success/완료 색상으로 사용 — Green 없음)
| 단계 | 헥스 코드 |
|---|---|
| brown/100 | #FDF6F0 |
| brown/200 | #F5E6D8 |
| brown/300 | #E8C9A8 |
| brown/400 | #D4A574 |
| brown/500 | #B8845A ← **Success/완료** |
| brown/600 | #9A6540 |
| brown/700 | #7A4A28 |
| brown/800 | #5C3316 |
| brown/900 | #3E1F08 |
| brown/1000 | #200E02 |

#### Neutral 팔레트
| 단계 | 헥스 코드 |
|---|---|
| neutral/100 | #F9F9F9 |
| neutral/200 | #F0F0F0 |
| neutral/300 | #E0E0E0 |
| neutral/400 | #C8C8C8 |
| neutral/500 | #A8A8A8 |
| neutral/600 | #888888 |
| neutral/700 | #666666 |
| neutral/800 | #444444 |
| neutral/900 | #2A2A2A |
| neutral/1000 | #1A1A1A |
| neutral/1100 | #111111 |
| neutral/1200 | #0A0A0A |
| white | #FFFFFF |
| black | #403B3B ← **Base Black (차분한 웜톤)** |

---

### 2-2. Semantic 컬러 토큰 (실제 사용 값)

#### Light Mode
| 토큰 이름 | 값 | 설명 |
|---|---|---|
| `$--background` | #FFFFFF | 페이지/앱 배경 |
| `$--foreground` | #403B3B | 기본 텍스트 |
| `$--muted-foreground` | #888888 (neutral/600) | 보조 텍스트, placeholder |
| `$--card` | #FFFFFF | 카드 배경 |
| `$--card-foreground` | #403B3B | 카드 내 텍스트 |
| `$--border` | #E0E0E0 (neutral/300) | 기본 border, divider |
| `$--primary` | #FFA09E (red/300) | Primary 버튼 배경, 브랜드 강조 |
| `$--primary-foreground` | #FFFFFF | Primary 버튼 텍스트 ⚠️ 대비 2.3:1 (의도된 트레이드오프) |
| `$--secondary` | #FFF0EF (red/100) | Secondary 버튼 배경 hover |
| `$--secondary-foreground` | #92020C (red/700) | Secondary 버튼 텍스트 |
| `$--muted` | #F9F9F9 (neutral/100) | 비활성 배경, tertiary 배경 |
| `$--accent` | #FFD6D5 (red/200) | 강조 배경, 선택 상태 배경 |
| `$--destructive` | #E04E4B (red/500) | 삭제/위험 액션 |
| `$--destructive-foreground` | #FFFFFF | 위험 버튼 텍스트 |
| `$--color-success` | #B8845A (brown/500) | 완료/성공 상태 ⚠️ Green 아님 |
| `$--color-success-foreground` | #FFFFFF | 완료 상태 텍스트 |
| `$--ring` | #E04E4B (red/500) | Focus ring 색상 |

#### Dark Mode (Light와 다른 값만 표기)
| 토큰 이름 | 값 |
|---|---|
| `$--background` | #1A1A1A |
| `$--foreground` | #F9F9F9 |
| `$--card` | #2A2A2A |
| `$--border` | #444444 (neutral/800) |
| `$--secondary` | #2A0002 |
| `$--accent` | #450004 (red/900) |
| `$--muted` | #2A2A2A |
| `$--ring` | #FF7875 (red/400) |

---

## 3. 타이포그래피

### 3-1. 폰트 패밀리
| 언어 | `$--font-primary` | 용도 |
|---|---|---|
| 한국어 (ko) | Jua | 헤딩, 레이블, 브랜드 텍스트 전체 |
| 일본어 (ja) | Zen Maru Gothic | |
| 중국어 간체 (zh-cn) | YOUSHEhaoshenti | |
| 중국어 번체 (zh-tw) | jf-openhuninn-2.1 | |
| 태국어 (th) | Mali | |
| 라틴 (latin) | Fredoka | |

> **중요**: `$--font-secondary` = `$--font-primary`와 동일 (모든 글자 Jua 단일 폰트, weight 400 고정)

### 3-2. 타이포그래피 스케일
| 토큰 | fontSize | lineHeight | fontWeight | 사용처 |
|---|---|---|---|---|
| `display/large` | 40px | 1.2 (48px) | 400 | 온보딩 타이틀 |
| `display/medium` | 32px | 1.2 (38px) | 400 | 섹션 타이틀 대형 |
| `heading/h1` | 28px | 1.2 (34px) | 400 | 화면 타이틀 |
| `heading/h2` | 24px | 1.6 (38px) | 400 | 카드 타이틀, 섹션 제목 |
| `heading/h3` | 20px | 1.6 (32px) | 400 | 소그룹 제목 |
| `body/large` | 16px | 1.6 (26px) | 400 | ✅ 기본 본문 (most-used) |
| `body/small` | 12px | 1.6 (19px) | 400 | ✅ 보조 텍스트, 캡션 |
| `label/micro` | 10px | 1.6 | 400 | 뱃지, 태그 (제한적 사용) |
| `label/nano` | 8px | 1.6 | 400 | 극히 제한적 — 아이콘 레이블 |

> ⚠️ **body/medium(14px) 없음** — 의도적 결정. 14px가 필요해 보이면 body/large(16px)로 올리거나 body/small(12px)로 내릴 것.
> ⚠️ **모든 weight = 400** — bold, semibold 사용 안 함. 계층은 크기와 컬러로만 표현.

---

## 4. 스페이싱

4pt 그리드 기반. 아래 값만 사용 (임의 값 금지):

| 토큰 | 값 |
|---|---|
| space/0 | 0px |
| space/1 | 2px |
| space/2 | 4px |
| space/3 | 8px |
| space/4 | 12px |
| space/5 | 16px |
| space/6 | 20px |
| space/7 | 24px |
| space/8 | 32px |
| space/9 | 40px |
| space/10 | 48px |
| space/11 | 64px |
| space/12 | 80px |
| space/13 | 96px |

**자주 쓰는 조합**
- 카드 내부 padding: 20px (space/6)
- 화면 좌우 여백: 16px (space/5)
- 컴포넌트 간 gap (세로): 12px (space/4) ~ 16px (space/5)
- 아이콘 ↔ 레이블 gap: 4px (space/2, sm) / 8px (space/3, md/lg)

---

## 5. 모서리 반경 (Radius)

| 토큰 | 값 | 사용처 |
|---|---|---|
| `$--radius-none` | 0px | 사용 안 함 |
| `radius/xs` | 4px | 내부 요소, 뱃지 |
| `radius/sm` | 8px | 소형 카드, 태그 |
| `radius/md` | 12px | ✅ Input, 기본 카드 |
| `radius/lg` | 16px | 카드 (강조) |
| `radius/xl` | 24px | 큰 카드, 모달 |
| `radius/2xl` | 32px | 바텀시트, 대형 컨테이너 |
| `$--radius-pill` | 9999px | ✅ 버튼 (항상 캡슐형) |

> ⚠️ **버튼은 항상 `$--radius-pill`** — 예외 없음. "동글동글" 정체성의 핵심.
> ✅ **Input은 항상 `radius/md` (12px)**

---

## 6. 테두리 두께

| 토큰 | 값 | 사용처 |
|---|---|---|
| `border/thin` | 1px | Secondary 버튼 disabled, 일반 border |
| `border/medium` | 1.5px | Secondary 버튼 default/hover/pressed |
| `border/thick` | 2px | Focus ring (모든 컴포넌트) |

---

## 7. 컨트롤 크기

| 사이즈 | 높이 | 아이콘 전용 너비 | 사용처 |
|---|---|---|---|
| sm | 36px | 36×36px | 보조 액션 (hit area 44px 보장 필요) |
| md | 48px | 48×48px | ✅ 기본값 |
| lg | 56px | 56×56px | 화면 하단 CTA, 온보딩 |

> ⚠️ **터치 타겟 최소 44px** — sm(36px)은 부모가 44px hit area 보장할 때만 사용

---

## 8. Button 컴포넌트 (완전 사양)

### 8-1. Variant 정의

| Variant | 외형 | 용도 |
|---|---|---|
| `primary` | Filled, 브랜드 컬러 배경 | 화면당 1개의 핵심 CTA |
| `secondary` | Outlined, 투명 배경 + 테두리 | 보조 액션, primary와 짝 |
| `tertiary` | Ghost, 배경·테두리 없음 | 인라인 반복 액션, 카드 내부 |

### 8-2. Size별 토큰 매핑

| 속성 | sm | md | lg |
|---|---|---|---|
| height | 36px | 48px | 56px |
| padding X (텍스트 모드) | 16px | 20px | 24px |
| icon ↔ label gap | 4px | 8px | 8px |
| icon 크기 | 16×16px | 20×20px | 24×24px |
| 타이포그래피 | body/small (12px) | body/large (16px) | body/large (16px) |
| radius | `$--radius-pill` | `$--radius-pill` | `$--radius-pill` |

### 8-3. Primary 버튼 — State별 컬러

| State | background | border | text/icon |
|---|---|---|---|
| default | #FFA09E (red/300) | 없음 | #FFFFFF |
| hover | #FF7875 (red/400) | 없음 | #FFFFFF |
| pressed | #E04E4B (red/500) | 없음 | #FFFFFF |
| focused | #FFA09E (red/300) | 2px solid #E04E4B (LM) / #FF7875 (DM) | #FFFFFF |
| disabled | #F0F0F0 (neutral/200) | 없음 | #A8A8A8 (neutral/500) |
| loading | #FFA09E (red/300) | 없음 | spinner #FFFFFF (자식 숨김) |

### 8-4. Secondary 버튼 — State별 컬러

| State | background | border | text/icon |
|---|---|---|---|
| default | transparent | 1.5px solid #FFA09E (red/300) | #92020C (red/700) |
| hover | #FFF0EF (red/100) | 1.5px solid #FF7875 (red/400) | #92020C |
| pressed | #FFD6D5 (red/200) | 1.5px solid #E04E4B (red/500) | #92020C |
| focused | transparent | 2px solid #E04E4B (LM) / #FF7875 (DM) | #92020C |
| disabled | transparent | 1px solid #E0E0E0 (neutral/300) | #A8A8A8 (neutral/500) |
| loading | transparent | 1.5px solid #FFA09E | spinner (색상 없음) |

### 8-5. Tertiary 버튼 — State별 컬러

| State | background | border | text/icon |
|---|---|---|---|
| default | transparent | 없음 | #92020C (red/700) |
| hover | #FFF0EF (red/100) | 없음 | #92020C |
| pressed | #FFD6D5 (red/200) | 없음 | #92020C |
| focused | transparent | 2px solid #E04E4B | #92020C |
| disabled | transparent | 없음 | #A8A8A8 (neutral/500) |
| loading | transparent | 없음 | spinner |

### 8-6. Button 사용 규칙

```
✅ DO
- 화면당 primary 버튼 1개
- secondary + primary 짝: secondary 좌측, primary 우측
- 모바일 좁은 화면: 둘 다 fullWidth, 세로 스택 (primary가 위)
- lg 버튼: 화면 하단 고정 CTA, 온보딩

❌ DON'T
- 한 화면에 primary 2개 이상
- 버튼 radius를 pill 이외로 변경
- disabled 상태로 이유 없이 정보 전달
- raw hex 색상 직접 입력 (토큰 우회)
```

---

## 9. Input 컴포넌트 사양 (예정)

| 속성 | 값 |
|---|---|
| 스타일 | Filled (배경색 있음) |
| Radius | 12px (`radius/md`) |
| Height | 48px (md 기준) |
| States | default / focused / filled / error / disabled / read-only / loading (7가지) |
| 위성 요소 | label (위) / helper text (아래) / error message (아래, error 시) |

> 상세 state별 토큰 맵은 Input 컴포넌트 사양서 완성 후 추가 예정

---

## 10. Card 컴포넌트 가이드라인

| 속성 | 값 |
|---|---|
| 내부 padding | 20px (space/6) |
| Radius | 12px ~ 24px (화면 맥락에 따라) |
| 배경색 | `$--card` |
| 기본 테두리 | 1px solid `$--border` 또는 shadow (variant 따름) |

**Card 내부 버튼은 secondary 또는 tertiary만 사용** — primary 금지

---

## 11. 레이아웃 패턴 (모바일)

### 기본 화면 구조
```
┌─────────────────────┐  ← 390px (iPhone 14)
│   Status Bar        │  height: 44px
│   App Bar           │  height: 56px, padding: 16px
├─────────────────────┤
│                     │
│   Content Area      │  padding: 16px, gap: 12~16px
│                     │
├─────────────────────┤
│   Bottom CTA        │  Button lg, fullWidth, padding: 16px
│   Bottom Nav        │  height: 83px (home indicator 포함)
└─────────────────────┘
```

### 주요 간격 기준
| 위치 | 값 |
|---|---|
| 화면 좌우 여백 | 16px |
| 섹션 간 gap | 24px |
| 카드 간 gap | 12px |
| 리스트 아이템 간 gap | 0 (divider로 구분) |
| App Bar 좌우 padding | 16px |

---

## 12. 아이콘 사용 기준

- **라이브러리**: Lucide (기본) — 선형, 둥근 스타일로 Warm Minimal 톤과 일치
- **크기**: 컨트롤 사이즈에 맞춰 16 / 20 / 24px
- **색상**: 텍스트 색상과 동일 토큰 사용 (`$--foreground`, `$--muted-foreground` 등)
- **아이콘 전용 버튼**: 반드시 정사각형 (width = height = control 크기)

---

## 13. 빈 상태 / 에러 상태 / 로딩 상태

### 빈 상태 (Empty State)
- 중앙 정렬
- 일러스트 또는 아이콘 (48~64px)
- heading/h3 (20px) 제목
- body/large (16px) 설명
- primary 또는 secondary 버튼 1개

### 에러 상태
- 인라인 에러: Input 아래 body/small (12px), #E04E4B (red/500) 색상
- 전체 화면 에러: 빈 상태와 동일 레이아웃 + 재시도 버튼

### 로딩 상태
- 버튼 로딩: 자식 숨기고 spinner만 (컨테이너 크기 유지)
- 화면 로딩: 스켈레톤 UI (`$--muted` 색상 플레이스홀더)

---

## 14. Do / Don't 요약

| ✅ Do | ❌ Don't |
|---|---|
| 버튼은 항상 캡슐형 (radius-pill) | 버튼에 radius 4, 8, 12 등 사용 |
| body/large(16) 또는 body/small(12) 중 선택 | body/medium(14px) 사용 |
| Success에 brown/500 (#B8845A) 사용 | Success에 green 계열 사용 |
| Primary 버튼 화면당 1개 | Primary 버튼 2개 이상 |
| 폰트 weight 400 고정 | bold(700), semibold(600) 사용 |
| 아이콘 Lucide (선형, 둥근) | 각진 아이콘 라이브러리 사용 |
| 4pt 그리드 스페이싱만 사용 | 임의 간격값(예: 15px, 18px) 사용 |
| 카드 radius 12~24px | 카드 radius 4px 이하 (날카로움 금지) |
| Input radius 12px | Input radius 4~8px |

---

## 15. Pencil `$--variable` 매핑 치트시트

Pencil에서 이 디자인 시스템을 사용할 때의 변수 대응표:

| Pencil 변수 | 맘스플래너 값 (Light) |
|---|---|
| `$--background` | #FFFFFF |
| `$--foreground` | #403B3B |
| `$--muted-foreground` | #888888 |
| `$--card` | #FFFFFF |
| `$--border` | #E0E0E0 |
| `$--primary` | #FFA09E |
| `$--primary-foreground` | #FFFFFF |
| `$--secondary` | #FFF0EF |
| `$--secondary-foreground` | #92020C |
| `$--muted` | #F9F9F9 |
| `$--accent` | #FFD6D5 |
| `$--destructive` | #E04E4B |
| `$--destructive-foreground` | #FFFFFF |
| `$--color-success` | #B8845A |
| `$--ring` | #E04E4B |
| `$--font-primary` | Jua |
| `$--font-secondary` | Jua (동일) |
| `$--radius-m` | 12px (카드, input 기준) |
| `$--radius-pill` | 9999px (버튼 전용) |

---

*문서 버전: v1 / 기반: 맘스플래너 핸드오프 v2 / 갱신 시점: Card·Input 사양 완료 시*
