# 맘스플래너 디자인 시스템 — 핸드오프

## 프로젝트 개요
- **이름**: 맘스플래너 (임신/육아 관리 앱)
- **톤앤매너**: Warm Minimal · "동글동글하고 귀여운"
- **참조 시스템**: Headspace (Primitives → Semantic 2-layer 구조)
- **사용자**: 노재 (디자이너)

## Foundation 결정사항

### Color
- **Primitives**: Red, Brown, Neutral(14단), Base(white #FFFFFF, black1000 #403B3B)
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

### Spacing (4pt grid, 13단계)
0/2/4/8/12/16/20/24/32/40/48/64/80/96

### Radius
none/4/8/12/16/24/32/full
- **shape/input = radius/md (12)** ← "동글동글" 방향성 반영해 4→12로 조정
- shape/button = full (캡슐)
- shape/card = 12~24

## 컴포넌트 사양 완료
- **Button**: 캡슐형, primary/secondary/tertiary, sm(36)/md(48)/lg(56), 5 states
- **Input**: filled 기본, radius 12, 7 states, label/helper/error 위성요소 포함
- **Card padding**: 20px (`inset/lg`) 확정 (24/28 검토 후 모바일 효율 우선)

## Tokens Studio 현재 상태
- **플랜**: Starter Plus 결제 + 라이선스 활성화 완료
- **Set 구조**: 10개 (primitives, semantic-color-light/dark, semantic-typography-spacing, semantic-font-{ko,ja,zh-cn,zh-tw,th,latin})
- **JSON Import**: 173개 토큰 모두 import 완료, 169개 alias 참조 정상
- **Figma Variables**: 10개 collection 생성됨 (수동 통합 시도했으나 무료 플러그인 한계로 실패)

## 다음 단계
1. **Tokens Studio Theme 생성** (Pro 활성화됐으니 가능)
   - Color group: Light, Dark
   - Language group: KO, JA, ZH-CN, ZH-TW, TH, Latin
2. **Theme 기반으로 재export** → Figma Variables가 통합 collection으로 재구성됨
3. **Card 컴포넌트 사양** (Anatomy → Props → Size → Variant×State Token Map → 사용 규칙 → 시각화 6단계)
4. **List Item 컴포넌트 사양**

## 작업 방식 합의
- 컴포넌트 사양 템플릿: Anatomy / Props / Size / Variant×State Token Map / 사용 규칙 / 시각화
- 결정 필요시 ask_user_input_v0 사용
- 시각화는 visualize 도구로 인라인 렌더링
- Figma 프레임 참조 시 MCP 도구로 직접 추출

## 전달 파일 (이전 대화에서 생성)
- `/mnt/user-data/outputs/momsplanner-tokens-v2/` — 10개 set JSON
- `/mnt/user-data/outputs/momsplanner-tokens/README.md` — Tokens Studio 가이드

## 참고
- 10개 collection 그대로 두고 Theme으로 묶는 것이 가장 실용적
- Pro Theme 기능이 collection 통합/multi-mode export를 한 번에 처리
