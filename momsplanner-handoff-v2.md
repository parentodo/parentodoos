# 맘스플래너 디자인 시스템 — 핸드오프 v2

## 프로젝트 개요
- **이름**: 맘스플래너 (임신/육아 관리 앱)
- **톤앤매너**: Warm Minimal · "동글동글하고 귀여운"
- **참조 시스템**: Headspace (Primitives → Semantic 2-layer 구조)
- **사용자**: 노재 (디자이너)

## Foundation 결정사항

### Color
- **Primitives**: Red(10단), Brown(10단), Neutral(14단), Base(white #FFFFFF, black1000 #403B3B)
- **Brand primary**: `red/300` #FFA09E (파스텔, 의도적 선택)
- **text/on-brand**: 흰색 (대비 2.3:1, WCAG 미달이지만 의도된 트레이드오프)
- **text/brand**: `red/700` #92020C (가독성용 별도 분리)
- **Mode**: Light + Dark 양방향
- **Success 컬러**: Brown 계열 사용 (Green 램프 없음)

### Typography
- **Font**: Jua 단일 (한국어 기준), 6개 언어 Mode
  - ko=Jua, ja=Zen Maru Gothic, zh-cn=YOUSHEhaoshenti, zh-tw=jf-openhuninn-2.1, th=Mali, latin=Fredoka
- **스케일** (모두 weight 400):
  - display/large: 40/1.2, display/medium: 32/1.2
  - heading/h1: 28/1.2, h2: 24/1.6, h3: 20/1.6
  - body/large: 16/1.6, body/small: 12/1.6
  - label/micro: 10/1.6, label/nano: 8/1.6 (제한적 사용)
- **참고**: body/medium(14px) 없음 — 의도적으로 2단계 유지

### Spacing (4pt grid, 14단계)
0/2/4/8/12/16/20/24/32/40/48/64/80/96

### Radius
none/4/8/12/16/24/32/full
- **shape/input = radius/md (12)** — "동글동글" 방향성 반영
- shape/button = full (캡슐)
- shape/card = 12~24

### Border Width (v2 신규)
- `border/width/none` (0), `thin` (1), `medium` (1.5), `thick` (2)
- thick는 focus ring용

### Size/Control (v2 수정)
- sm: 36, md: 48, lg: 56 (Button height와 일치하도록 재정의)
- 기존 32/44/48/56 → 36/48/56 3단계로 정리
- size/touch/min: 44 (터치 타겟 최소값 가드)

## Token Studio 상태 ✅ 완료

### Set 구조 (10개)
- primitives, semantic-color-light, semantic-color-dark
- semantic-typography-spacing
- semantic-font-{ko, ja, zh-cn, zh-tw, th, latin}

### Theme 구조 (10개 테마, 4 그룹)
- **primitives** 그룹: Primitives 1개
- **foundation** 그룹: Foundation 1개
- **mode** 그룹: Light, Dark
- **language** 그룹: KO, JA, ZH-CN, ZH-TW, TH, Latin

### Figma Variables (4 Collections, alias 정상 연결)
- **primitives** Collection (85 vars) — Primitives mode
- **foundation** Collection (28 vars) — Foundation mode
- **mode** Collection (48 vars) — Light/Dark 2 modes
- **language** Collection (1 var × 6 modes) — 6개 언어

### Export 옵션 (재export 시 동일하게 설정)
- Variables: Color/String/Number/Boolean 모두 ON
- Styles: Color/Typography/Effects ON, Gradients OFF
- **Create styles with variable references**: ON ⭐ (alias 유지 핵심)
- Update existing style and variable names: ON
- Remove styles and variables without connection to a token: ON
- Prefix styles with active theme name: OFF
- Ignore first part of token name for styles: OFF

### 알려진 이슈와 해결
- **첫 export 시 Dark mode에 물음표 표시**: 같은 옵션으로 한 번 더 export하면 해결됨 (Token Studio Pro 알려진 동작)
- **cross-collection reference 끊김**: 모든 테마 한 번에 export, 기존 Collection 전부 삭제 후 깨끗한 상태에서 재실행

## Semantic 토큰 보강 (v2)

semantic-color-light/dark 양쪽에 추가됨:
```
semantic.interactive.secondary.border: {
  default, hover, pressed, disabled
}
```

색상 매핑:
| 키 | Light | Dark |
|---|---|---|
| default | red/300 | red/300 |
| hover | red/400 | red/200 |
| pressed | red/500 | red/100 |
| disabled | neutral/200 | neutral/700 |

## Button 컴포넌트 사양 ✅ 6단계 완료

### 1. Anatomy
- Container (필수) → Leading icon (선택) → Label (필수, icon-only 시 숨김) → Trailing icon (선택) → Loading spinner (loading 시)
- Horizontal auto-layout, vertical center 정렬
- Loading 시: 모든 자식 숨기고 spinner만 중앙 (Container 크기 유지)

### 2. Props
**Variants 축 (Figma Variants):**
- Variant: primary / secondary / tertiary
- Size: sm / md / lg
- State: default / hover / pressed / focused / disabled / loading

**Boolean/Text/Instance Properties:**
- Label (text)
- Show leading icon (boolean) + Leading icon (instance swap)
- Show trailing icon (boolean) + Trailing icon (instance swap)
- Icon only (boolean)
- Full width (boolean)

총 54 variants (3 × 3 × 6)

### 3. Size 토큰 매핑

| 속성 | sm | md | lg |
|---|---|---|---|
| Height | size/control/sm (36) | size/control/md (48) | size/control/lg (56) |
| Padding X (텍스트) | space/5 (16) | space/6 (20) | space/7 (24) |
| Gap (icon↔label) | space/2 (4) | space/3 (8) | space/3 (8) |
| Icon size | size/icon/sm (16) | size/icon/md (20) | size/icon/lg (24) |
| Label typography | body/small (12) | body/large (16) | body/large (16) |
| Radius | radius/full | radius/full | radius/full |
| Border width (secondary) | border/width/thin (1) | border/width/medium (1.5) | border/width/medium (1.5) |
| Icon-only width | 36 (정사각) | 48 (정사각) | 56 (정사각) |

### 4. Variant × State Token Map

#### Primary (filled)
| State | bg | border | fg |
|---|---|---|---|
| default | interactive/primary/bg/default | none | interactive/primary/fg/default |
| hover | interactive/primary/bg/hover | none | interactive/primary/fg/default |
| pressed | interactive/primary/bg/pressed | none | interactive/primary/fg/default |
| focused | interactive/primary/bg/default | border/focus + width/thick | interactive/primary/fg/default |
| disabled | interactive/primary/bg/disabled | none | interactive/primary/fg/disabled |
| loading | interactive/primary/bg/default | none | spinner: interactive/primary/fg/default |

#### Secondary (outlined)
| State | bg | border | fg |
|---|---|---|---|
| default | transparent | interactive/secondary/border/default + width/medium | interactive/secondary/fg/default |
| hover | interactive/secondary/bg/hover | interactive/secondary/border/hover | interactive/secondary/fg/default |
| pressed | interactive/secondary/bg/pressed | interactive/secondary/border/pressed | interactive/secondary/fg/default |
| focused | transparent | border/focus + width/thick | interactive/secondary/fg/default |
| disabled | transparent | interactive/secondary/border/disabled + width/thin | interactive/secondary/fg/disabled |
| loading | transparent | interactive/secondary/border/default | spinner |

#### Tertiary (ghost)
| State | bg | border | fg |
|---|---|---|---|
| default | transparent | none | interactive/tertiary/fg/default |
| hover | interactive/tertiary/bg/hover | none | interactive/tertiary/fg/default |
| pressed | interactive/tertiary/bg/pressed | none | interactive/tertiary/fg/default |
| focused | transparent | border/focus + width/thick | interactive/tertiary/fg/default |
| disabled | transparent | none | interactive/tertiary/fg/disabled |
| loading | transparent | none | spinner |

**Focus ring**: 3 variant 모두 `semantic/border/focus` (Light: red/500, Dark: red/400) + border/width/thick

### 5. 사용 규칙

**Variant 위계:**
- primary: 화면당 1개의 핵심 CTA만
- secondary: 보조 액션, primary와 짝
- tertiary: 인라인/반복 액션, 카드/리스트 내부

**Size 가드:**
- lg: 화면 하단 고정 CTA, 온보딩
- md: 기본값
- sm: 부모가 hit area 보장 + 8pt 여백 + 데스크톱 우선일 때만 (44pt 미달 주의)

**버튼 그룹:**
- Primary + Secondary 짝: secondary 좌측, primary 우측
- 모바일 좁은 너비: 둘 다 fullWidth + 세로 스택 (primary 위)

**금지:**
- 한 화면에 primary 2개 이상
- 의미 모호한 icon-only
- 캡슐형 외 radius
- semantic 토큰 우회한 raw 색상
- disabled로 정보 전달

### 6. 빌드 ⏭️ 진행 예정 (노재가 Figma에서 직접)

## 다음 단계 (우선순위)

1. **Button 컴포넌트 Figma 빌드** (노재 직접 작업)
   - 54 variants 매트릭스 생성
   - 8개 boolean/text/instance property 설정
   - icon-only 모드는 정사각형 (height=width)
2. **Card 컴포넌트 사양** (6단계 템플릿)
   - 핸드오프 결정: padding 20px (inset/lg), radius 12~24
   - 빠진 결정: variant 범위(elevated/outlined/filled?), anatomy
3. **Input 컴포넌트 사양**
   - 핸드오프 결정: filled, radius 12, 7 states, label/helper/error 위성요소
4. **List Item 컴포넌트 사양**

## 작업 방식 합의
- 컴포넌트 사양 템플릿: Anatomy → Props → Size → Variant×State Token Map → 사용 규칙 → 시각화
- 결정 필요 시 ask_user_input_v0 사용
- 시각화는 visualize 도구로 인라인 렌더링
- Figma 프레임 참조 시 MCP 도구로 직접 추출
- **장기 컨텍스트**: Claude Projects + 이 핸드오프 문서를 knowledge로 업로드

## 전달 파일
- `/mnt/user-data/outputs/primitives.json` — border/width 추가, size/control 재정의된 v2
- `/mnt/user-data/outputs/semantic-color-patch-guide.md` — secondary border 추가 패치 가이드
- semantic-color-light.json, semantic-color-dark.json — secondary border 추가 적용 완료 (노재 보유)

## 핵심 메모
- Token Studio Pro 활성, 4 Collection 구조 안정화 완료
- alias 169개 + 추가분 정상 작동, light/dark mode 전환 동작 확인
- Button 사양 완전 확정, 빌드만 남음
- 핸드오프 문서 갱신 시점: Button 빌드 완료 후 또는 Card 사양 완료 시
