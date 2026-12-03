# 디자인 시스템 명세

모든 화면 레인이 구현할 단일 명세다. 색, 글꼴, 치수, 컴포넌트, 화면 구성 틀을 한 곳에 정하고, 각 항목을 현재 코드 심볼에 연결한다.

- 우선순위: 결정(D-01..D-35) > Figma 노드 값 > 기준 PNG 측정값. 측정값이 Figma 나 결정과 다르면 결정·Figma 값을 채택하고, 차이는 표의 비고와 [불일치 기록](#11-불일치-기록)에 남긴다.
- 예외: 결정이 현재 코드와 어긋나면 코드가 이긴다. 이 명세는 restyle 명세라 지금 있는 동작과 저장 값을 없애지 않는다. D-11(성별 두 값)과 D-14(히어로 없음)가 여기에 해당하며, 두 결정은 「코드와 불일치」로 표시했다(2026-11-15).
- Figma 기준: 파일 `kl944gKRmxe30KATkLOQKy`, lastModified `2026-07-19T11:16:58Z`, version `2377867579818191507`. 2026-11-15 에 Screens(`1:3873`)와 Components(`48:4483`) 노드를 REST API 로 받아 저장소 밖 캐시(`~/ds-figma-cache`)에 두었다.
- 컴포넌트 기준 시트: Screens 캔버스의 `Frame 204`(`376:6407`). 디자이너가 만든 컴포넌트 시트다(버튼 상태 행렬, Toggle, Check, Tag, Input field, Cards, Thumbnail, List header, List item, Page header, Tab, Dialog). 노드 ID 가 화면 프레임(`1:xxxx`)보다 늦어 화면보다 새 정리본으로 본다 [I]. `audit/frame-index.json` 에는 없다.
- 단위는 pt. 기준 화면 폭은 375pt 다. 실기기(iPhone 12, 390pt)에서는 좌우 여백을 유지하고 내용 폭이 늘어난다.

표기:

| 표지 | 뜻 |
|------|----|
| [F] | Figma 노드 값. 괄호 안은 노드 ID |
| [M] | 기준 PNG 측정값. 괄호 안은 `tools/ds-measure/measure.sh` 의 probe id |
| [D] | 결정 문서 |
| [I] | 추론. 측정하지 않았거나 Figma 정의가 없다 |

## 1. 측정 방법

도구는 `tools/ds-measure/` 에 있고, 리뷰어가 그대로 다시 돌릴 수 있다.

| 파일 | 하는 일 |
|------|---------|
| `pxprobe.swift` | PNG 를 sRGB 로 읽어 pt 좌표에서 색(`color`), 빈도(`hist`), 같은 색 구간(`hrun`/`vrun`), 경계 상자(`bbox`), 두 이미지 차이(`diff`)를 잰다 |
| `measure.sh` | 이 문서가 인용하는 모든 PNG 측정을 한 번에 돌려 TSV 로 낸다 |
| `figma_nodes.py` | Figma 노드 덤프에서 프레임 목록, 노드 트리, 텍스트·선·효과·반경·간격·브러시 통계를 뽑는다. 숨김 노드와 그 하위는 제외한다 |
| `figma-values.sh` | 이 문서가 인용하는 Figma 값을 캐시에서 다시 출력한다. API 를 부르지 않는다 |
| `fetch.sh` | 캐시를 다시 받을 때만 쓴다. 토큰은 표준 입력으로 curl 에 넘겨 인자·로그·파일에 남지 않는다 |
| `compose.swift`, `felt-compare.sh` | D-28 비교 시트를 만든다 |

재현:

```sh
tools/ds-measure/measure.sh > /tmp/measurements.tsv   # 기준 PNG: ~/parentodoos/docs/figma-screenshot
tools/ds-measure/figma-values.sh > /tmp/figma-values.txt   # 캐시: ${DS_FIGMA_CACHE:-~/ds-figma-cache}
```

### 1.1 기준 PNG 의 배율

배율은 이미지 폭과 Figma 프레임 폭으로 정했다.

| PNG | 픽셀 폭 | Figma 프레임 폭 | 배율 (px/pt) |
|-----|---------|-----------------|--------------|
| 01~14, 16~24 | 750 | 375 | 2 |
| 15, 25~32 | 375 | 375 | 1 |
| 33~36, 42 (다이얼로그) | 357~367 | 290~300 | 1. 그림자 여백이 붙어 프레임보다 넓다 |
| 39 (Frame 161) | 422 | 375 (`1:6362`, 375x812) | 1. 여백이 붙어 프레임보다 넓다 [I] |
| 37, 38 (필터) | 358 | 291 | 1. 같은 이유 |
| 40 (count), 41 (Group 46) | 80, 25 | 80, 36 | 1 [I] |
| 43 (Component 1) | 610 | 610 | 1 |

### 1.2 기준 PNG 의 최신성 (D-04)

현재 Figma 렌더(2x)와 기준 PNG 를 2pt 격자에서 비교했다. 채널 차이가 40/255 를 넘는 표본의 비율이다 [M `stale.*`].

| 프레임 | 결과 |
|--------|------|
| start `1:4032`, onboarding01 `1:4059`, status `1:4808`, setting `1:4416` | 동일 |
| main `1:5210` | 1.06%, 글자 영역뿐 |
| Frame 156 `1:5717` | 0.43%, 글자 영역뿐 |

비교한 프레임에서는 PNG 가 현재 노드와 같다. 색 표본은 PNG 에서 뽑아도 된다. 나머지 프레임은 API 사용량 제한(2026-11-15, 429)으로 비교하지 못했다 [I].

### 1.3 측정 정밀도

- 대부분의 표면과 캡슐은 펠트 가장자리(2장)를 가진다. PNG 에서 보이는 크기는 노드 크기보다 크고 가장자리가 흐리다. 그래서 크기는 Figma 노드 값을 채택하고, PNG 는 색과 가장자리 모양을 재는 데 쓴다.
- 글자 크기는 PNG 잉크 높이로 교차 확인만 했다. 예: 20pt 제목의 한자 잉크 높이는 18pt(0.9em) [M `geom.title.ink`], 16pt 행 텍스트는 14pt [M `geom.row.text.ink`]. 크기 값 자체는 Figma 텍스트 스타일이다.
- PNG 로 확인한 치수: 줄 높이(다이얼로그 제목 20/32 의 줄 간격 32pt [M `geom.lineheight.dialog.*`]), 카드 사이 20(헤더 글자 위치 차 70 = 50+20, 256 = 236+20 [M `geom.cardgap.*`]), 행 높이 60(구분선 간격 [M `geom.row.dividers`, `geom.status.dividers`]), 페이지 여백 24 [M `geom.margin.status`], 아바타 32(흰 테두리 안쪽 사진 30 [M `geom.avatar.*`]), 탭 아이콘 글리프 [M `geom.tab.icon.active`].
- Figma 값만 쓰고 PNG 로 재지 않은 치수: 모서리 반경, 펠트 표면 안쪽 padding, 그림자 매개변수, 선 두께. 펠트 알갱이와 그림자가 경계를 2~9pt 흐려서 PNG 로는 ±3pt 보다 정밀하게 잴 수 없다.

## 2. 펠트 가장자리 (D-28)

Figma 의 표면·캡슐·아이콘 선은 채움과 같은 색의 브러시 선을 가운데 정렬로 두른다 [F `complexStrokeProperties.strokeType = BRUSH`]. PNG 에서 보이는 털실 같은 가장자리가 이 브러시다.

| 브러시 | 종류 | 매개변수 [F] | 쓰는 곳 | 노드 수 |
|--------|------|--------------|---------|---------|
| Oi! | scatter | gap 0.25, rotation 45, angularJitter 95 | 표면, 캡슐, 칩, 토글, 아이콘 선, 일부 제목 글자 | 1265 |
| Oi! | scatter | gap 0.37, rotation 45, angularJitter 95, sizeJitter 0.15 | 큰 사진 타일, 자녀 수 카드 | 85 |
| Witch house | scatter | gap 0.39, rotation 179, angularJitter 61 | 아바타·사진의 흰 테두리 | 213 |
| Shoegaze | scatter | gap 0.37, rotation 0, angularJitter 180, sizeJitter 0.11 | 태그 | 65 |

측정한 가장자리 모양 [M `geom.capsule.edge.top`, `geom.capsule.edge.left`]. 대상은 03_onboarding01 의 핑크 캡슐(노드 24,724 153.5x52, 브러시 w18)이다.

- 채움은 노드 경계 밖 약 w/6(3pt)까지 단색이다.
- 그 바깥은 점이 성기게 흩어지며 w/2(9pt)에서 끝난다.
- 보이는 크기: 두 캡슐을 합한 경계 상자 337x64.5, 노드 합 327x52 [M `geom.capsule.visible`]. 회색 캡슐 64x40(w18)은 77.5x55 [M `geom.grey.capsule.visible`], 토글 48x24(w12)는 54.5x32 [M `geom.toggle.visible`] 로 보인다.

명세 규칙:

1. **레이아웃 크기는 노드 크기다.** 펠트 가장자리는 레이아웃 바깥으로 그린다(`overlay`/`background` 의 음수 패딩). 행 높이, 간격, 히트 영역은 노드 값을 따른다.
2. **펠트는 공용 효과 하나로 그린다.** 화면 코드가 직접 그리지 않는다(상위 결정 2026-11-15). 표면·캡슐 컴포넌트가 `FeltSurface` 값 하나를 `.feltSurface(_:)` 로 적용한다. 채움과 테두리가 같은 색이면 `FeltSurface(color:shape:brushWidth:brush:shadow:)`, 입력 행·세그먼트·아바타 테두리처럼 다르면 `FeltSurface(fill:edge:shape:brushWidth:brush:shadow:)` 를 쓴다(`fill` 이 nil 이면 안쪽은 투명). 모양은 `.capsule`, `.rounded(r)`, `.uneven(RectangleCornerRadii)`(세그먼트 양끝 칸), 브러시는 `.oi`, `.witchHouse`, `.shoegaze` 다. Oi! 만 기준 PNG 로 맞췄고 나머지 둘은 2장 표의 매개변수로 만든 1차 값이다. 구현은 9-slice 타일이다. 흩뿌림 알고리즘으로 키마다 한 번 래스터화해 캐시하고 가운데를 타일로 늘린다. 키 규칙: 노드가 한 축의 양끝 캡을 담을 수 있으면 그 축은 길이 없이 9-slice 로 키를 만들고(짧은 노드는 가운데를 잘라 쓴다), 담을 수 없을 때만 그 축의 실제 길이를 키에 넣는다. 라벨 폭이 달라도 타일이 새로 생기지 않는다. 아바타·체크의 흰 고리는 `feltRing`(안쪽 단색 고리 + 바깥 펠트)이다. 캐시 한도는 32 MB 이고 앱 시작 시 `FeltPrewarm` 이 채운다 바깥 점은 거리에 따라 옅어지고, 그림자는 펠트 모양을 따라 드리운다 [D D-28]. 구현: `DesignSystem/Components/FeltSurface.swift`, `FeltTile.swift`. 검증: `ParentodoTests/RenderTests/FeltSurface*Tests.swift`.
3. 컴포넌트별 브러시 폭은 각 컴포넌트 표의 "펠트" 열을 따른다.
4. Frame 204 의 버튼·토글·체크·입력 필드에는 브러시가 없다. 화면 프레임에는 있다. 상위 결정(2026-11-15)에 따라 화면 프레임의 펠트를 따른다. 따라서 캡슐 버튼에도 펠트를 적용한다.

## 3. 색 역할

hex 는 라이트 모드 값이다. 앱은 라이트 고정이다 [D D-21]. "PNG" 열은 측정값, "채택" 열이 구현할 값이다.

### 3.1 글자

| 역할 | 채택 | Figma [F] | PNG [M] | 결정 | 쓰는 화면 |
|------|------|-----------|---------|------|-----------|
| `ink.heading` | `#616161` | `#616161` | `#616161` (`color.title`, `color.setting.row.text`, `color.percent`) | — | 페이지 제목, 설정 행·섹션 제목, 상태 수치, 폼 섹션 라벨, 다이얼로그 세로 버튼 라벨 |
| `ink.body` | `#7D6E6A` | `#7D6E6A` | `#7D6E6A` (`color.row.text`, `color.grey.capsule.label`, `color.dialog.title`) | — | 할 일 행, 목록 섹션 제목, 카드 제목·설명, 다이얼로그 제목·본문, 회색 캡슐 라벨, 칩 라벨 |
| `ink.secondary` | `#666666` | `#9E9E9E`, `#C4C4C4`, `#737373` | `#9E9E9E` (`color.segment.label`, `color.status.sub`, `color.field.placeholder`), `#C4C4C4` (`color.section.date`) | D-08 | 플레이스홀더, 보조 문구, 섹션 날짜·개수, 세그먼트 비선택 라벨, 헤더 아이콘 선 (D-31) |
| `ink.onPrimary` | `#242424` | `#FFFFFF` | — | D-01 (캡슐), D-30 (세그먼트·칩) | 핑크 캡슐 라벨, 선택된 세그먼트·칩 라벨 |
| `ink.onSuccess` | `#242424` | `#FFFFFF` | — | D-29 | 초록 완료 캡슐 라벨과 체크. 현재 숨김 노드에만 있다 |
| `ink.accent` | `#C5031A` | `#E64042`, `#FF7171` | `#FF7171` (`color.destructive.label`) | D-07, D-29 | 삭제·해제 라벨, 연분홍 캡슐 라벨 |
| `ink.hero` | `#503F36` | — | — | D-23 | 로그인 히어로 위 글자 |
| `ink.input` | `#333333` | `#333333` (Frame 204 입력 중) | — | — | 입력된 글자 [I: 화면 프레임에는 입력된 상태가 없다] |

### 3.2 채움

| 역할 | 채택 | Figma [F] | PNG [M] | 결정 | 쓰는 곳 |
|------|------|-----------|---------|------|---------|
| `fill.primary` | `#FFAAAA` | `#FFAAAA` | `#FFAAAA` (`color.primary.fill`, `color.toggle.on`, `color.segment.selected`, `color.chip.selected`) | D-01 | 핑크 캡슐, 선택 세그먼트·칩, 토글 켬, 체크, 아이콘 선, 탭 아이콘 |
| `fill.primary.hover` | `#FF8B8B` | `#FF8B8B` (Frame 204) | — | — | 포인터 hover. iOS 에서는 iPad 포인터에서만 [I] |
| `fill.primary.pressed` | `#F36969` | `#F36969` (Frame 204) | — | — | 누름 |
| `fill.primary.disabled` | `#E3E3E3` | 불투명도 30% (Frame 204), `#E3E3E3` (main 선택 모드 `1:5542`) | — | D-25 | 비활성 핑크 캡슐. 라벨은 `#666666` |
| `fill.primarySoft` | `#FFC8C8` | `#FFC8C8` | `#FFC8C8` (`color.add.icon.dim`) | — | 설정 「家族」 추가 아이콘, 리스케 헤더 아이콘 |
| `fill.muted` | `#F7F7F7` | `#F7F7F7` | `#F7F7F7` (`color.grey.capsule`, `color.chip.bg`, `color.dialog.button`) | — | 회색 캡슐, 시간 칩, 아이콘 버튼, 다이얼로그 보조 버튼 |
| `fill.mutedWarm` | `#F5F1EF` | `#F5F1EF` (Frame 204) | — | — | 연분홍·회색 텍스트 버튼, 새 태그 |
| `fill.mutedWarm.hover` | `#E8E4E2` | `#E8E4E2` | — | — | |
| `fill.mutedWarm.pressed` | `#DCD8D6` | `#DCD8D6` | — | — | |
| `fill.success` | `#80DC61` | `#80DC61` (숨김 노드만) | — | D-29 | 「完了」 캡슐. 보이는 노드와 현재 코드 사용처는 없다. 토큰만 둔다 |
| `fill.cream` | `#F8F6EC` | `#F8F6EC` (숨김 노드만) | — | D-23 | 로그인 시트 |
| `fill.tag` | `#FFF0EE` | `#FFF0EE` | — | — | 펼침 패널 태그 (main `1:5507`) |
| `fill.avatarPlaceholder` | `#FFDEDB` | `#FFDEDB` | — | — | 사진 없는 아바타 바탕 |
| `fill.toggleOff` | `#DCDCDC` | `#DCDCDC` (Frame 204) | — | — | 토글 끔 |
| `fill.controlDisabled` | `#FFE6E7` | `#FFE6E7` (Frame 204) | — | — | 비활성 토글·체크 |
| `surface.page` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` (`color.tab.bg`) | — | 페이지, 카드, 헤더, 탭바, 다이얼로그, 시트 |

### 3.3 선과 그림자

| 역할 | 채택 | Figma [F] | PNG [M] | 쓰는 곳 |
|------|------|-----------|---------|---------|
| `stroke.divider` | `#F5F4ED` 1pt, 안쪽 정렬 | 같음 | `#F5F4ED` (`color.divider`, `geom.status.dividers`) | 행 구분선 |
| `stroke.control` | `#F7F7F7` 4pt, Oi! 브러시 | 같음. Frame 204 는 `#EAE3E2`/`#EEE8E7` 2pt 직선 | `#F7F7F7` 1.5pt 폭으로 보임 (`color.field.outline`, `color.segment.border`) | 입력 행, 세그먼트, 날짜·옵션 칩, 멤버 카드 테두리. 1.07:1 은 기록된 차이 (D-34) |
| `stroke.focus` | `#FFAAAA` 2pt | Frame 204 입력 중 | — | 입력 중 필드 [I: 화면 프레임에 없음] |
| `stroke.checkOff` | `#DFDADA` 2pt | Frame 204 | — | 꺼진 체크 원 |
| `stroke.photo` | `#FFFFFF` | 아바타 3~4pt, 사진 타일 1~15pt | — | 사진 테두리. 펠트 브러시 Witch house/Oi! |

| 그림자 | 값 [F] | PNG [M] | 쓰는 곳 |
|--------|--------|---------|---------|
| `shadow.card` | `#4B4B4B` 16%, y4, blur 20 | 회색 띠 `#F3`~`#FB` (`color.card.shadow`) | main 섹션 카드, Frame 204 List header |
| `shadow.contentCard` | `#561919` 16%, y4, blur 28.8 | — | 콘텐츠 카드(327x140) |
| `shadow.dialog` | `#B53333` 13%, y7, blur 20.4, spread −7 | 분홍빛 `#FDF9F9` (`color.dialog.shadow`) | 다이얼로그 (Figma 의 떠 있는 필터 패널도 쓰지만 10장 후속 후보) |
| `shadow.tabBar` | `#000000` 6%, y−4, blur 20 | 위쪽 회색 띠 709~723pt (`geom.tab.shadow`) | 탭바, 선택 모드 하단 바 |
| `shadow.floatingButton` | `#000000` 15%, y4, blur 8 | — | 사진 위 32pt 뒤로 버튼 |

SwiftUI `shadow(radius:)` 에는 Figma blur 의 절반을 넣는다 [I: 두 렌더러의 blur 정의가 다르다. D-28 프로토타입에서 card 그림자로 눈 비교].

### 3.4 Figma 에 있지만 쓰지 않는 값

- 디자인 토큰 문서 5절의 `#897651`(309회), `#80DC61`(129회), `#F8F6EC`(387회)는 보이는 노드에 없다. 모두 숨김 레이어다. 보이는 노드 기준 빈도는 `figma-values.sh` 의 `stats fills`/`stats strokes` 로 다시 셀 수 있다.
- `#E64042`, `#F5F1EF`, `#737373` 은 Frame 204 에만 있다. 화면 프레임에는 없다.
- `#E64042`(Apple Red 500)는 연분홍 버튼 라벨에만 쓰였고, D-29 로 `#C5031A` 가 대신한다. 현재 코드는 탭 활성색, 추가 아이콘, 상태 링, 필터에 `#E64042` 를 쓰는데, Figma 의 같은 자리는 `#FFAAAA` 다(4장 컴포넌트 표).

## 4. 글꼴 역할

글꼴은 Zen Maru Gothic 하나다. 예외는 하나다. 로그인 시트의 Google 행 라벨은 시스템 글꼴 19pt medium 을 쓴다(`Auth/LoginSheet.swift:97`) [D D-26]. 번들에는 Regular/Medium/Bold 만 있다. weight 900 은 Bold(700)로 그린다 [D D-03]. 적용 경로는 `Font.zenMaru` 계열이다 [D D-06]. 크기는 D-06 의 스케일(10/12/14/16/18/20/24/40)을 따르되, Figma 가 쓰는 44/48 을 표시용 예외로 둔다.

| 역할 | 크기 / 줄 높이 | Figma weight → 채택 | 기본 색 | 쓰는 곳 [F] | 화면 노드 수 [F] |
|------|----------------|---------------------|---------|-------------|-----------------|
| `display.value` | 48 / 76.8 | 900 → Bold | `ink.heading` | 상태 퍼센트 「67%」 | 1 |
| `display.brand` | 40 / 48, 44 / 52.8 | 900 → Bold | `fill.primary` | 스플래시 父/母 글자 | 2 |
| `title.page` | 20 / 24 | 900 → Bold | `ink.heading` | 92pt 헤더 제목 | 14 |
| `title.section` | 20 / 32 | 700 | `ink.heading` 또는 `ink.body` | 폼 섹션 라벨, 온보딩 제목, 다이얼로그 제목, 튜토리얼 제목 | 21 + 11 |
| `title.detail` | 24 / 33.6 | 700 | `ink.body` | Guide 상세 제목 | 3 |
| `title.card` | 18 / 21.6 | 700 | `ink.body` | 콘텐츠 카드 제목, 상태 상단 수치 | 25 |
| `body` | 16 / 25.6 | 700 | `ink.body` | 행 제목, 버튼·필드·칩 라벨, 다이얼로그 본문 | 301 + 62 + 55 + 52 |
| `body.small` | 14 / 22.4 | 700 | `ink.body` | 목록 섹션 제목, 설명, 시간 칩, 설정 섹션 제목 | 225 + 18 |
| `caption` | 12 / 19.2 | 700 | `ink.body` | 시간 칩의 요일, 멤버 이름 | 51 + 22 |
| `caption.tag` | 12 / 17.4 | 700 | `ink.heading` [D D-33] | 태그 (main 펼침 패널, Frame 204) | 10 |

- 줄 높이: Figma 줄 높이는 글자 크기의 1.2~1.6 배다. 현재 `DSFontConfig.swiftUIFont` 는 줄 높이를 무시한다. 구현은 `lineSpacing = 줄 높이 − UIFont(name:size:).lineHeight` 로 맞춘다 [I: 폰트 고유 줄 높이를 이 문서에서 재지 않았다].
- 글자 간격은 모두 0 이다 [F].
- 10/14.5 `#9E9E9E` 는 숨김 노드를 포함하면 가장 많은 스타일(393회)이지만 보이는 노드에는 없다. 역할로 두지 않는다.
- Frame 204 회색 텍스트 버튼의 16/23.2, 14/20.3 `#737373` 은 `body`/`body.small` 과 `ink.secondary` 로 흡수한다. `#737373` 은 흰 바탕에서 4.74:1 이지만 `#F5F1EF` 위에서 4.22:1 이다.
- 제목 글자의 Oi! 브러시(예: 스플래시 「父母手帳」 w2)는 그리지 않는다 [I: 글자 펠트는 렌더 비용 대비 효과가 작다. D-28 범위 밖].

## 5. 치수

### 5.1 간격

Figma auto-layout 의 gap 과 padding 빈도(보이는 노드) [F `stats spacing`]: gap 8(652), 0(580), 10(338), 4(286), 12(128), 20(41), 24(25), 16(18). padding 10(458), 24(390), 12(307), 8(306), 16(165), 2(163), 20(142), 4(114), 6(107), 36(32), 28(25), 32(22).

| 토큰 | 값 | 쓰는 곳 [F] |
|------|----|-------------|
| `space.2` | 2 | 칩 아래 padding |
| `space.4` | 4 | 섹션 카드 안 행 간격, 칩 안 글자 간격 |
| `space.6` | 6 | 콘텐츠 카드 안쪽, 태그 좌우 |
| `space.8` | 8 | 행 안 아바타–글자, 라벨–필드, 헤더 액션 간격 |
| `space.10` | 10 | 섹션 카드 좌우 padding |
| `space.12` | 12 | 섹션 카드 위아래 padding, 콘텐츠 카드 열 간격, 모달 섹션 간격 |
| `space.16` | 16 | 회색 캡슐 좌우 padding |
| `space.20` | 20 | 섹션 카드 사이, 하단 버튼 사이, 하단 바 위 padding, 다이얼로그 큰 간격 |
| `space.24` | 24 | 페이지 좌우 여백, 콘텐츠 카드 사이, 다이얼로그 좌우, 버튼 2개 사이(다이얼로그) |
| `space.28` | 28 | 설정 섹션 사이, 폼 섹션 사이 |
| `space.32` | 32 | 헤더 위 padding, 다이얼로그 내부(작은 변형) |
| `space.36` | 36 | 큰 다이얼로그 위아래, 하단 바 아래 padding |

### 5.2 반경

캡슐은 높이의 절반이다. Figma 의 r30(높이 52), r34(높이 24 칩), r48(32pt 원)처럼 높이의 절반보다 큰 값은 모두 완전한 캡슐로 그린다 [F: Figma 가 높이의 절반으로 자른다].

| 토큰 | 값 | 쓰는 곳 [F] |
|------|----|-------------|
| `radius.tag` | 4 | 작은 태그 28x16 |
| `radius.tagLarge` | 8 | 태그 36x25, Guide 썸네일 33x33, 정사각 썸네일 M |
| `radius.thumbS` / `thumbL` | 6 / 12 | 정사각 썸네일 S 28, L 48 |
| `radius.photo` | 15 | 펼침 패널 사진 327x198 |
| `radius.card` | 16 | main 섹션 카드, 아바타 사진 60 정사각 |
| `radius.control` | 20 | 입력 행, 세그먼트 양끝, 날짜·옵션 칩 |
| `radius.panel` | 24 | 설정 「期間表示」 묶음 (Figma 의 떠 있는 필터 패널은 10장 후속 후보) |
| `radius.cardLarge` | 28 | 콘텐츠 카드, 멤버 선택 카드 152x160 |
| `radius.tile` | 32 | 콘텐츠 카드 128 사진 타일 |
| `radius.surface` | 36 | 다이얼로그, 자녀 수 카드, 로그인 시트 위 모서리 |
| `radius.capsule` | 높이/2 | 모든 캡슐, 원형 버튼, 토글, 체크 |

### 5.3 선 두께와 펠트 폭

| 대상 | 선 [F] | 펠트 브러시 폭 [F] |
|------|--------|--------------------|
| 행 구분선 | 1 | — |
| 입력 행·세그먼트·칩·멤버 카드 테두리 | 4 (`#F7F7F7`) | 4 |
| 아이콘 선 | 4 (아이콘 글리프), 3 (추가 아이콘의 십자) | 4 |
| 아바타 테두리 | 3~4 흰색 | 3~4 (Witch house) |
| 토글, 32pt 원형 버튼, 18pt 추가 아이콘 | — | 12 |
| 92pt 헤더 | — | 16 |
| 핑크·회색 캡슐 52/40, 하단 바 | — | 18 |
| 섹션 카드, 시간 칩, 32pt 아이콘 버튼 | — | 19 |
| 콘텐츠 카드 | — | 21 |
| 탭바 | — | 26 |
| 다이얼로그 | — | 34 |

## 6. 컴포넌트

각 표의 "PNG" 열은 보이는 크기다. 펠트 때문에 노드보다 크다(2장).

### 6.1 캡슐 버튼

| 크기 | 노드 [F] | 반경 | 좌우 padding | 라벨 | 펠트 | 기준 |
|------|----------|------|--------------|------|------|------|
| L (화면 하단) | 327x52 또는 153.5x52 | 26 (캡슐) | 24 | `body` | 18 | start `1:4037`, onboarding01 `1:4070`, new(edit) |
| L (다이얼로그) | 109x52 (2개), 252x52 (세로) | 캡슐 | 24 | `body` | 18 | Frame 141 `1:5711`, Frame 156~159 |
| L (시트) | 88x52 이상 | 26 | 20 | `body` | 화면 규칙 | Frame 204 |
| M | 80x44 이상 | 22 | 16 | `body` | 화면 규칙 | Frame 204 |
| M (펼침 패널) | 72x48 | 24 | 20 | `body` | Shoegaze 6 | main 펼침 `1:5507` 「復元」(핑크)·「削除」(회색), 간격 10 |
| S | 66x32 이상 | 16 | 12 | `body.small` | 화면 규칙 | Frame 204, 설정 「保存」 64x40 |
| 아이콘만 | 52 / 44 / 32 정사각 | 캡슐 | — | 아이콘 18/18/16 | 화면 규칙 | Frame 204 |
| 아이콘+글자 | 114x52, 106x44, 90x32 | 캡슐 | 20/16/12, 간격 8 | 아이콘 18/18/16 + 라벨 | 화면 규칙 | Frame 204 |

변형과 상태 [F Frame 204, D 결정 반영]:

| 변형 | 기본 채움 / 라벨 | 누름 | 비활성 |
|------|------------------|------|--------|
| 핑크 (주 행동) | `fill.primary` / `ink.onPrimary` | `fill.primary.pressed` | `fill.primary.disabled` / `ink.secondary` [D D-25] |
| 연분홍 (보조 강조) | `fill.mutedWarm` / `ink.accent` [D D-29] | `fill.mutedWarm.pressed`, 라벨 그대로 4.36:1 허용 [D D-35] | 30% 불투명 |
| 핑크 외곽선 | 투명 + `fill.primary` 2pt 안쪽 선 / `ink.accent` | 선 `#F46969` | 30% |
| 핑크 텍스트 | 투명 / `ink.accent` | `fill.mutedWarm.pressed` 채움 | 30% |
| 회색 (보조) | `fill.muted` / `ink.body` (다이얼로그는 `ink.heading`, 「いいえ」는 `ink.secondary`) | `fill.mutedWarm.pressed` [I] | 30% |
| 회색 텍스트 | 투명 / `ink.secondary` | `fill.mutedWarm.pressed` | 30% |
| 초록 완료 | `fill.success` / `ink.onSuccess` [D D-29]. 숨김 노드에만 있어 지금은 구현하지 않는다 | — | — |

- PNG: 화면 하단 핑크 캡슐 2개의 보이는 범위 337x64.5 [M `geom.capsule.visible`], 채움 `#FFAAAA` [M `color.primary.fill`].
- 선택 상태: 캡슐 버튼에는 없다. 선택은 세그먼트·칩·체크가 맡는다.
- hover: iPad 포인터에서만 의미가 있다. 구현은 선택 사항이다 [I].
- 비활성 30% 불투명(Frame 204)은 핑크 캡슐에서 D-25 가 대체한다. 다른 변형의 30% 는 Figma 값을 따른다.

### 6.2 회색 캡슐 (행 액션)

| 항목 | 값 |
|------|----|
| 노드 | 64x40 [F `grey capsule brown`, setting `1:4416`]. 멤버 선택 카드 안은 128x40 |
| 채움 / 라벨 | `fill.muted` / `ink.body` `body` (「編集」「詳細」「選択」) |
| 해제 라벨 | 「解除」는 `ink.accent` [D D-29] |
| 반경 / padding | 캡슐 / 좌우 16 |
| 펠트 | 18 |
| PNG | 보이는 크기 77.5x55 [M `geom.grey.capsule.visible`], 채움 `#F7F7F7` [M `color.grey.capsule`] |
| 상태 | 누름은 회색 캡슐 버튼과 같다. 비활성 30% |

### 6.3 태그

| 변형 | 노드 [F] | 반경 | padding | 채움 | 글자 | 펠트 |
|------|----------|------|---------|------|------|------|
| 태그 (main 펼침 패널) | 36x25, 48x25 (내용 폭) | 8 | 위아래 4, 좌우 6 | `fill.tag` | `caption.tag` `ink.heading` [D D-33] | Shoegaze 3 |
| 태그 (Frame 204) | 같음 | 8 | 같음 | `fill.mutedWarm` | 같음 | 없음 |

- 화면 프레임은 `#FFF0EE` 태그를 쓴다. 이를 채택한다.
- 대비: Figma 글자 `#7D6E6A` 는 `#FFF0EE` 위 4.40:1, `#F5F1EF` 위 4.34:1 이다. 그래서 `ink.heading`(`#616161`, 5.59:1 / 5.52:1)을 쓴다 [D D-33].
- 28x16 r4 `#F8F6EC` 태그(10/14.5)는 숨김 노드에만 있다.

### 6.4 목록 섹션 헤더

| 변형 | 구성 [F] |
|------|----------|
| main 카드 헤더 | 높이 26. 라벨 `body.small` `ink.body` + 날짜 `body.small` `ink.secondary` (간격 8). 오른쪽 추가 아이콘 18x18 `fill.primary` 원 + 흰 십자(선 3, 10.5pt) 펠트 12 |
| 리스케 헤더 | 같은 행에 개수 `body` `ink.secondary`. 오른쪽은 20x20 삼각 화살표 `ink.body` |
| 설정 섹션 헤더 | 높이 48, 라벨 `body.small` `ink.heading`. 오른쪽은 추가 아이콘(`fill.primarySoft`), 32x32 순서 버튼(`fill.muted`, 펠트 12) 또는 S 핑크 캡슐 「保存」 |

설정 「期間表示」의 순서 편집 모드는 이미 있다(`Setting/SettingView+PeriodDisplay.swift:14-39`). restyle 대상이다 [F `1:4416`, `1:4630`].

- 진입: 지금의 글자 버튼 「編集」을 32x32 순서 버튼(`fill.muted`, 펠트 12)으로 바꾼다. 접근성 라벨은 지금 문구를, 식별자 `setting-period-edit` 는 그대로 둔다.
- 편집 중: 「保存」은 S 핑크 캡슐 64x40 이다(식별자 `setting-period-save` 유지). 편집 행은 6.6 설정 행 규칙을 따른다. 다른 섹션은 30% 불투명으로 낮춘다 [F `1:4632`].
- 동작은 바꾸지 않는다. 화살표 순서, 「リスケ」 포함 여부, 저장한 순서를 홈이 읽지 않는 격차는 기능 문제라 이 명세 밖이다.

PNG: 추가 아이콘 `#FFAAAA` [M `color.add.icon`], 설정은 `#FFC8C8` [M `color.add.icon.dim`].

### 6.5 카드와 섹션 표면

| 변형 | 노드 [F] | 반경 | padding / 간격 | 채움 | 펠트 | 그림자 |
|------|----------|------|----------------|------|------|--------|
| main 섹션 카드 | 341 폭, 높이는 내용 (빈 섹션 50) | 16 | 12/10, 행 간격 4, 카드 사이 20 | `surface.page` | 19 | `shadow.card` |
| 콘텐츠 카드 | 327x140 | 28 | 6/12/6/6, 열 간격 12, 카드 사이 24 | `surface.page` | 21 | `shadow.contentCard` |
| 멤버 선택 카드 | 152x160 | 28 | 12, 열 간격 12, 카드 사이 14 | `surface.page` + `stroke.control` | 4 | — |
| 자녀 수 카드 | 327x169 | 36 | 24 | 사진 | Oi! 15 | — |
| 설정 「期間表示」 묶음 | 327 폭 | 24 | 0 | 없음 | — | — |

- PNG: main 카드의 흰 영역은 13~361pt 로 보인다(노드 17~358) [M `color.card.shadow` 와 1장 측정].
- 설정 화면은 카드가 아니다. 섹션은 배경 없는 목록이고, 행 사이에 1pt 구분선이 있다 [F `1:4416`]. `design-gap-map.md` 7절의 "327pt 카드 섹션"은 현재 노드와 다르다.
- 선택 상태: 멤버 선택 카드는 오른쪽 위에 체크 배지(6.7)를 단다. 자녀 수 카드는 2pt 선택 링을 쓴다 [D D-10].
- 비활성: 멤버 선택 카드 30% 불투명 [F `1:4182`].

### 6.6 목록 행

| 변형 | 높이 | 구성 [F] |
|------|------|----------|
| 할 일 행 (main) | 60 + 구분선 1 | 아바타 32, 간격 8, 제목 `body` `ink.body`. 오른쪽은 시간 칩(6.8) 또는 32x32 달력 아이콘 버튼(`fill.muted`, 펠트 19) |
| 할 일 행 (Guide 상세) | 44 이상 | 왼쪽 40pt 아바타 레일(40 원 + 22x44 사각형의 1pt 그라디언트 안쪽 선. 세로 레일로 보인다 [I]), 간격 8, 제목 `body`, 날짜 칩 117x24 이상 |
| 펼침 패널 | 내용 | 사진 327x198 r15 (흰 테두리 4, Shoegaze), 설명 `body.small`, 태그 줄(6.3) [F `1:5507`]. Figma 의 M 캡슐 「復元」·「削除」 72x48 은 앱의 펼침 패널에 없는 행동이라 10장 범위 밖이다. 보관함 시트의 기존 「復元」 버튼(`ArchivedTodosView.swift:68`)은 M 캡슐 모양으로 다시 꾸민다. 아이콘 버튼 40x40 3개와 초록 「完了」 변형은 숨김 노드에만 있다 |
| 설정 행 | 60 + 1 | 아바타 32 또는 Guide 썸네일 33 r8, 간격 8, 이름 `body` `ink.heading`, 오른쪽 회색 캡슐 64x40 또는 토글 |
| 상태 행 | 60 + 1 | 이름 `body` `ink.heading`. 오른쪽 수치 `title.card`(전체) 또는 `body.small`(멤버) `ink.heading` + 7x14 꺾쇠(선 4 `ink.body`), 간격 8~12 |
| 필터 행 | 60 + 1 | 좌우 padding 24, 이름 `body` `ink.body`, 오른쪽 체크 24 |

- 구분선은 `stroke.divider`, 행 폭 전체다. 행 간격은 PNG 에서 60pt 로 확인했다 [M `geom.row.dividers`, `geom.status.dividers`].
- 상태: 선택 모드에서 행 왼쪽에 체크 24(6.15)가 붙고 행이 오른쪽으로 민다. 비활성 행은 Figma 정의가 없다 [I].

### 6.7 아바타와 배지

| 항목 | 값 [F] |
|------|--------|
| 원형 썸네일 | L 52, M 44, S 32. 화면에서는 32(행), 40(Guide 상세 레일), 60(멤버 카드), 227(프로필). 흰 테두리 3~4 (Witch house 펠트). 단 32 행 아바타는 테두리 1, 사진 30 (Status 1:4870, Status·Home·Settings PNG 실측) |
| 정사각 썸네일 | L 48 r12, M 40 r8, S 28 r6, 흰 테두리 1. 설정·필터의 Guide 썸네일은 33 r8 |
| 사진 없음 | `fill.avatarPlaceholder` 원 위에 기본 인형 그림 [I] |
| 체크 배지 | 24x24 원 `fill.primary`, 흰 테두리 4(펠트), 흰 체크 선. 작은 배지 15x15 (콘텐츠 카드 멤버 줄) |
| 멤버 겹침 | 31pt 아바타 여러 개를 −7 간격으로 겹친다 (콘텐츠 카드) |

### 6.8 칩

| 변형 | 노드 [F] | 반경 | 구성 | 상태 |
|------|----------|------|------|------|
| 시간 칩 (main 행) | 41x24 이상 (padding 0/8/2/8) | 캡슐 | `fill.muted`, `body.small` 시간, 날짜가 있으면 `body` 날짜 + `caption` 요일 + `body.small` 시간 (간격 4) | 펠트 19. PNG 보이는 크기 52x38 [M `geom.chip.time`] |
| 날짜 칩 (Guide 상세) | 117x24 이상 | 캡슐 | `fill.muted`, `body.small` | 펠트 19 |
| 날짜·옵션 칩 (신규/편집) | 72x52 (글자 칩은 내용 폭, padding 20~24) | 20 | 기본 `surface.page` + `stroke.control`, 라벨 `body` `ink.secondary`. 선택 `fill.primary` + `ink.onPrimary` [D D-30] | 선택 PNG 70x50 `#FFAAAA` [M `geom.chip.date.selected`] |
| 헤더 칩 (선택 모드) | 72x24, 44x24 | 캡슐 | `fill.muted`, `body.small` `ink.body` | 펠트 19 |

### 6.9 세그먼트 컨트롤 (상태 기간 선택, 성별, 출생/출산예정)

| 항목 | 값 |
|------|----|
| 노드 | 327x52, 칸 4개(81.75) 또는 3개(109) [F `1:4808`, `1:4076`]. 2칸이면 163.5 [F `1:4144`] |
| 반경 | 양끝 칸만 바깥 모서리 20, 안쪽 0 |
| 칸 | `surface.page`, 테두리 `stroke.control` (각 칸이 자기 테두리를 가진다), 라벨 `body` 가운데 |
| 선택 | 채움 `fill.primary`, 라벨 `ink.onPrimary` [D D-30] |
| 비선택 라벨 | `ink.secondary` [D D-08] |
| 비활성 | 전체 30% [F Frame 204] |
| PNG | 선택 칸 79.5x50 `#FFAAAA` [M `geom.segment.selected`]. 테두리는 1.5pt `#F7F7F7`~`#F8F8F8` 로 보인다 [M `color.segment.border`] |
| 데이터 | 성별은 세 칸 男の子 / 指定なし / 女の子 다. `Child.Gender` 의 세 값(`Models/HardcodedData.swift:13-16`)을 `allCases` 순서대로 그린다(`Onboarding/ChildProfileView+Sections.swift:72`). Figma `1:4076` 도 3칸이다. D-11 의 「두 값」은 코드와 맞지 않아 따르지 않는다(1절 예외). 출생/출산예정은 같은 스타일 [D D-12] |

### 6.10 커스텀 탭바

> 메인 화면은 이 탭바 대신 시스템 `TabView` 탭바를 쓴다 [D D-36]. 아래 표는 `DSTabBar` 컴포넌트의 명세로 남긴다.

| 항목 | 값 [F `tab` 인스턴스] |
|------|----------------------|
| 노드 | 374x80, 화면 아래 고정. `surface.page`, 펠트 26, `shadow.tabBar` |
| 배치 | padding 위 12, 좌우 28, 아이콘 칸 36x36. 칸은 좌우 padding 사이에 같은 간격으로 퍼진다 (고정 간격 없음). Figma `25_main_a` 375 프레임에서 칸 중심은 46.5, 약 140, 234, 328.5 [F] |
| 아이콘 | 선 4 `fill.primary` (Oi! 펠트). 글리프 약 25x22 [M `geom.tab.icon.active`: 잉크 28x24] |
| 상태 | 활성 불투명 100%, 비활성 40% (흰 바탕에서 `#FFDDDD` 로 보임 [M `color.tab.inactive`]) |
| 라벨 | 보이는 라벨 없음. 탭마다 지금의 라벨 문구를 접근성 라벨로 유지한다 [D D-32] |
| 탭 | Home, Guides, Status, Settings 4개 [D D-22] |

### 6.11 내비게이션 헤더 (92pt 제목 바)

| 변형 | 구성 [F] |
|------|----------|
| 기본 | 375x92 `surface.page`, 펠트 16. padding 위 32, 좌우 24. 제목 `title.page` `ink.heading` 왼쪽, y=50 |
| 액션 | 오른쪽에 36x36 아이콘 버튼 묶음(간격 8). 아이콘 선 4 `#666666` [D D-31]. Figma 는 `#9E9E9E`(2.68:1) |
| 뒤로 | 왼쪽 32x32 흰 원(펠트 12) + 7x14 꺾쇠 `ink.body` 선 4. 사진 위에서는 `shadow.floatingButton` 을 더한다 [F `1:4182` Frame 149]. 가운데에 아바타 + 이름 |
| 선택 모드 | 제목 「0個選択」 + 오른쪽 헤더 칩 2개(6.8), 간격 16 |

- 콘텐츠는 헤더 아래에서 시작한다. main 은 위 padding 100, 설정·상태는 100, 콘텐츠는 113 [F].
- 현재 코드에 92pt 바는 없다(9장).

### 6.11.1 Guide 상세 히어로

`GuideHeroImage`(`Shared/GuideTodoTitlePreview.swift`, S5에서 삭제)가 이미 있다. 남기고 restyle 한다. D-14 의 「히어로를 넣지 않는다」는 코드와 맞지 않는다(1절 예외).

| 항목 | 값 |
|------|----|
| 크기 | 375x255, 화면 폭 전체 [F `1:4182`]. 코드 높이 255 와 같다 |
| 뒤로 | 6.11 「뒤로」의 사진 위 변형. 32x32 흰 원(펠트 12) + `shadow.floatingButton` + 꺾쇠 `ink.body` 선 4. 식별자 `guide-preview-back` 유지 |
| 아래 그라디언트 | Figma 정의를 확인하지 못했다. 현재 코드의 크림→흰 그라디언트를 유지한다 [I] |
| 자산 대응 | guideId 키워드 → `todoset_*` 자산 규칙은 바꾸지 않는다. 대응이 없으면 히어로를 그리지 않는 지금 동작도 그대로다 |

### 6.12 시트 크롬

Figma 에 시트 프레임은 없다. 정의는 다음 두 가지에서 가져온다.

| 항목 | 값 |
|------|----|
| 신규/편집 | 375 폭 흰 페이지, 위 padding 48, 섹션 간격 28, 하단 바 108 [F `1:5041`]. 시트로 띄울 때 배경 `surface.page`, 위 모서리 36, 끌기 손잡이 숨김 [I] |
| 로그인 시트 | 위 모서리 36, `fill.cream` [D D-23] |
| 하단 바 | 375x108 `surface.page`, 펠트 18, padding 20/24/36/24, 버튼 간격 20 [F `1:5041`]. 선택 모드의 동작은 지금 구조(탭바 위 버튼, 「完了/アーカイブ」)를 유지하고 버튼 모양만 맞춘다 [baseline §5.1]. Figma 의 탭바를 대신하는 375x108 선택 모드 바(`shadow.tabBar`, `1:5542`)는 10장 후속 후보다 |

### 6.13 커스텀 다이얼로그

| 항목 | 값 [F] |
|------|--------|
| 폭 | 290 (2버튼 가로) 또는 300 (세로 버튼, 목록 포함) |
| 표면 | 반경 36, `surface.page`, 펠트 34, `shadow.dialog` |
| padding | 작은 변형 24, 큰 변형 위아래 36 좌우 24 |
| 간격 | 작은 변형 32, 큰 변형 20~36 |
| 제목 | `title.section` `ink.body` 가운데 |
| 본문 | `body` `ink.body` 가운데. 제목–본문 간격 12 |
| 버튼 | 가로 2개: 109x52, 간격 24. 세로: 252x52, 간격 20. 보조 `fill.muted` + `ink.secondary`(「いいえ」) 또는 `ink.heading`, 주 행동 `fill.primary` + `ink.onPrimary`, 파괴 `fill.muted` + `ink.accent` [D D-07] |
| 목록 | 다이얼로그 안 행은 6.6 규칙, 폭 252 |
| 배경막 | 검정 32% [F `1:5702`, M `color.dialog.scrim`]. 현재 코드는 40%(`Setting/SettingPresentationModifiers.swift:15`)라 바꾼다 |
| PNG | 흰 영역 폭 약 318 (노드 300) [M `geom.dialog.extent`], 그림자는 분홍빛 [M `color.dialog.shadow`] |

Frame 204 의 Dialog(310x351 r16)는 화면 다이얼로그와 다르다. 화면 프레임 값(r36)을 채택한다.

### 6.14 필터 시트

필터는 지금처럼 시트로 띄우고 모양만 맞춘다 [baseline §5.1]. 시트 크롬은 6.12, 행은 6.6 필터 행, 선택 체크는 `#FFAAAA` [M `color.filter.check`]. Figma 의 291 폭 떠 있는 패널(반경 24, 펠트 34, `shadow.dialog`, 패딩 0 [F `1:5813`])은 구조 변경이라 10장의 후속 후보로 둔다.

### 6.15 토글과 체크

| 항목 | 화면 값 [F setting] | Frame 204 M / S | 상태 |
|------|---------------------|-----------------|------|
| 토글 | 48x24 r 캡슐, 손잡이 18 흰색, padding 좌우 4, 펠트 12 | 64x36 (손잡이 28, padding 4) / 52x28 (손잡이 22, padding 3) | 켬 `fill.primary`, 끔 `fill.toggleOff`, 비활성 `fill.controlDisabled` |
| 체크 | 24x24 원, 흰 테두리 4 (펠트) | 36 / 28 | 켬 `fill.primary` + 흰 체크(선 3/2.5), 끔 `stroke.checkOff` 2pt, 비활성 `fill.controlDisabled` + 흰 체크 |

- PNG: 토글 켬 `#FFAAAA` [M `color.toggle.on`], 보이는 크기 54.5x32 [M `geom.toggle.visible`].
- 화면 값(48x24 + 펠트)을 채택한다. 보이는 크기는 Frame 204 M 과 비슷하다.
- 시스템 `Toggle` 을 쓴다면 `.tint` 만으로는 이 모양이 안 나온다. 커스텀 `ToggleStyle` 이 필요하다 [I].

### 6.16 입력 행

| 항목 | 값 |
|------|----|
| 한 줄 | 327x52, 반경 20, 채움 없음, `stroke.control` (펠트 4). padding 좌우 24. 플레이스홀더 `body` `ink.secondary` 가운데 [F `1:5041`, `1:4076`]. 모든 입력 행은 보이는 라벨 또는 플레이스홀더를 가진다. 테두리 1.07:1 은 1.4.11 미달로 기록된 차이다 [D D-34] |
| 여러 줄 | 327x152, 반경 20, padding 24, 글자 왼쪽 위 [F Frame 204] |
| 입력 중 | 테두리 `stroke.focus`, 글자 `ink.input`, 커서 `fill.primary` 1.5x20 [F Frame 204] |
| 오류 | Figma 정의 없음. 현재 코드의 `#C5031A` 2pt 테두리를 유지한다 [I] |
| 비활성 | 30% [F Frame 204] |
| 라벨 | 행 바깥 위, `title.section` `ink.heading`, 간격 8 [F new(edit)]. 부모 이름 필드 [D D-09] |
| PNG | 테두리 `#F7F7F7` 가 노드 위 경계 근처에 1.5pt 로 보인다 [M `color.field.outline`] |

### 6.17 빈 상태

Figma 정의가 없다 [I]. 다음 조합을 권한다.

- 가운데 정렬, 위에서 헤더 아래 여백 36.
- 제목 `title.section` `ink.body`, 설명 `body` `ink.secondary`, 간격 12.
- 행동이 있으면 L 핑크 캡슐 하나, 위 간격 24.
- 시스템 `ContentUnavailableView` 를 쓰지 않는다.

### 6.18 토스트·배너

광고 배너 `AdBannerView`(`Main/HomeViewComponents.swift:90`, 호출 `Main/HomeView+Sections.swift:44`)는 이미 있다. 상위 결정(2026-11-15)에 따라 Figma 규격으로 restyle 한다.

| 항목 | 값 |
|------|----|
| 노드 | 348x62, 반경 16 [F main `Frame 67`]. 높이는 코드 `HomeViewLayout.adHeight` 62 와 같다 |
| 이미지 | 채워서 자르고 반경 16 으로 클립한다. 코드의 이미지 경로는 이미 62/r16(`DSRadius.card`)이다 |
| 자리 표시 | 이미지가 없을 때. 반경 12 → 16, 그라디언트 → `fill.muted`, 글자 `parentodoFont`(SF) → `caption`/`body.small` `ink.secondary` [I: Figma 에 자리 표시 상태가 없다] |
| 펠트·그림자 | 없음 [I: Figma 배너는 사진 한 장이다] |

토스트는 Figma 정의가 없다 [I]. 완료 취소 토스트는 다음 조합을 권한다.

- 표면: main 섹션 카드와 같은 흰 표면, 반경 16, 펠트 19, `shadow.card`.
- 글자: `body.small` `ink.body`.
- 「元に戻す」: S 연분홍 캡슐 (`ink.accent`).
- 하단 탭바 위 12 에 띄운다.

## 7. 화면 구성 틀

| 항목 | 값 [F] |
|------|--------|
| 페이지 배경 | `surface.page`. 스크롤 영역도 같은 흰색이다 |
| 좌우 여백 | 24. main 목록 카드는 좌우 17 (375 프레임의 341 카드 위치). 더 넓은 화면에서는 여백을 유지하고 카드가 넓어진다 |
| 헤더 | 92pt 바(6.11). 콘텐츠 시작 y=100 (main·상태·설정), 113 (콘텐츠) |
| 탭바 | 시스템 `TabView` 탭바 [D D-36]. 스크롤 콘텐츠 아래 여백은 시스템이 넣는다. iPhone Duo 처럼 탭바가 옆 세로 막대이면, 그쪽 좌우 여백은 안전 영역 끝이 아니라 막대 캡슐 끝에서 잰다. 그쪽 안전 영역(상태 표시줄 열 전체, 84)이 캡슐보다 11.5 넓기 때문이다(`verticalBarSafeArea()`, 사용자 결정 2026-11-16) |
| 하단 행동 바 | 108pt (6.12). 온보딩·신규/편집·Guide 상세 |
| 온보딩 | 헤더 바 없음. 위 padding 60, 제목 `title.section` 가운데, 섹션 간격 24 [F `1:4076`] |
| 섹션 간격 | main 카드 20, 설정 28, 폼 28, 콘텐츠 카드 24 |

## 8. 결정이 바꾼 Figma 값 요약

| Figma 값 | 채택 | 결정 |
|----------|------|------|
| 핑크 캡슐·선택 칸 라벨 `#FFFFFF` | `#242424` | D-01 |
| weight 900 | Bold 700 | D-03 |
| 보조 글자 `#9E9E9E`, `#C4C4C4` | `#666666` | D-08 |
| 파괴 라벨 `#FF7171` | `#C5031A` | D-07 |
| 연분홍 캡슐 라벨 `#E64042` | `#C5031A` | D-29 |
| 완료 캡슐 라벨 `#FFFFFF` (숨김 노드) | `#242424` | D-29 |
| 비활성 핑크 캡슐 30% 불투명 | `#E3E3E3` + `#666666` | D-25 |
| 펠트 가장자리 | 캐시한 9-slice 타일 공용 효과 | D-28 |
| 선택 세그먼트·칩 라벨 `#FFFFFF` | `#242424` | D-30 |
| 헤더 아이콘 선 `#9E9E9E` | `#666666` | D-31 |
| 탭 라벨 (Figma 없음, 앱은 보임) | 아이콘만, 접근성 라벨 유지 | D-32 |
| 태그 글자 `#7D6E6A` | `#616161` | D-33 |
| 입력 테두리 `#F7F7F7` (1.07:1) | 유지, 라벨·플레이스홀더 필수 | D-34 |
| 누름 상태 강조 라벨 4.36:1 | 허용 | D-35 |

## 9. 코드 매핑

조사 기준: `dev/build` `30ef68b` (2026-11-15). 처음 조사는 `800c134d` 에서 했고, 인용한 줄은 `30ef68b` 에서 다시 확인했다. 경로는 `parentodo-ios/Parentodo/Sources/` 기준이다.

### 9.1 현재 토큰 계열

| 계열 | 위치 | 성격 | 사용처 수 | 상태 |
|------|------|------|-----------|------|
| `DSColor` | `DesignSystem/Tokens/DSColor.swift` | `tokens/tokens.json` 에서 `scripts/tools/generate-tokens.js` 가 생성. 손으로 고치지 않는다 | 6 (`Views/Main/ScheduleEdit*`) | 보라 팔레트(`#873B73`, 글자 `#0A0408`). Figma 와 다르다 |
| `DSFont` | `DesignSystem/Tokens/DSFont.swift` | 생성. Zen Maru Gothic 700/900 | 13 | 줄 높이·자간을 무시한다(`DSFontConfig+SwiftUI.swift:6-8`). 같은 값 쌍 3개 |
| `DSRadius`, `DSSpacing`, `DSControlHeight` | `DesignSystem/Tokens/DSDimension.swift` | 생성 | 59 / 229 / 25 | 실제 치수 경로. 값 대부분이 Figma 와 맞다 |
| `Color.onboarding*`, `OnboardingLayout` | `DesignSystem/Tokens/OnboardingTokens.swift` | 손으로 씀. 고대비 변형 포함 | 253 / 83 | 사실상의 Figma 색 경로 |
| `Color.parentodo*`, `Radius` | `Views/Shared/SharedComponents.swift:6-44` | 손으로 씀. 대부분 `onboarding*` 별칭, `parentodoText`/`parentodoTextWarm` 은 독립 값 | 47 | 중복 |
| `Font.zenMaru*` | `Views/Shared/SharedComponents.swift:49-69` | 손으로 씀 | 113 | D-06 의 글꼴 경로 |
| `View.parentodoFont` | `DesignSystem/Tokens/ScaledFont.swift` | 시스템 SF 글꼴 | 76 | 텍스트에 쓰면 Figma 와 다르다. Google 라벨의 `.system` 글꼴(`Auth/LoginSheet.swift:97`)은 별개이고 D-26 예외로 남긴다 |
| 원시 값 | `Color(hex:)` 13, `cornerRadius:` 숫자 12, `#E64042` 5곳 | — | — | 토큰 밖 |

### 9.2 색 역할 대응

| 역할 | 기존 심볼 | 일치 | 격차 |
|------|-----------|------|------|
| `ink.heading` | `onboardingHeadingText`, `parentodoText` (독립 값) | 값 일치 | 같은 값이 두 번 정의됨 |
| `ink.body` | `onboardingBodyText`, `parentodoTextWarm`, `onboardingPhotoInk`, 탭 비활성 원시 값 | 값 일치 | 네 곳 정의 |
| `ink.secondary` | `onboardingSecondaryText`, `onboardingMutedInk`, `onboardingPrimaryActionDisabledForeground`, `parentodoTextSecondary` | 값 일치 | 세 리터럴. 시스템 `.secondary` 사용처(약 60곳)는 불일치 |
| `ink.onPrimary` | `onboardingPrimaryActionForeground` | 일치 | 선택 칩은 흰 글자(`NewEditChips.swift`) |
| `ink.accent` | `onboardingError` | 일치 | `#E64042` 원시 값 5곳, `#FF8484` 라벨 |
| `ink.hero` | `onboardingHeroInk` | 일치 | — |
| `fill.primary` | `onboardingPrimaryActionBackground`, `parentodoPink`, `parentodoPinkButton`, `SplashView.bookPink` | 일치 | 탭·추가 아이콘·필터가 `#E64042`, 선택 칩이 `#FF8484` |
| `fill.primary.pressed` | 없음 | 불일치 | 현재는 불투명도 0.85/0.7 로 표현 |
| `fill.primary.disabled` | `onboardingBorder` (로그인), `onboardingPrimaryActionDisabledBackground` `#F7F7F7` (그 밖) | 부분 | D-25 를 로그인에만 적용 |
| `fill.muted` | `onboardingFillMuted`, `onboardingPrimaryActionDisabledBackground` | 일치 | 두 리터럴 |
| `fill.mutedWarm` (+hover/pressed) | 없음 | 없음 | 새 토큰 |
| `fill.success` | `onboardingComplete` | 일치 | 라벨 색이 D-29 와 다를 수 있음(구현 확인 필요) |
| `fill.cream` | `onboardingCream` | 일치 | — |
| `fill.primarySoft`, `fill.toggleOff`, `fill.controlDisabled`, `fill.avatarPlaceholder` | 없음 (`#F5F0EB` 원시 3곳) | 없음 | 새 토큰 |
| `stroke.divider` | 시스템 `Divider` | 불일치 | `#F5F4ED` 토큰 없음 |
| `stroke.control` | `onboardingBorder` `#E3E3E3` 1pt | 불일치 | Figma 는 `#F7F7F7` 4pt 펠트 |
| 그림자 5종 | 없음 (`LoginSheet` 검정 6%, 토스트 r12) | 없음 | 새 토큰 |
| 탭바 배경 | `#FFF7F6` 원시 값 | 불일치 | Figma 는 흰색 + 그림자 |

### 9.3 글꼴·치수 대응

| 역할 | 기존 심볼 | 일치 | 격차 |
|------|-----------|------|------|
| 글꼴 역할 전체 | `DSFont.displayTitle`, `displayValue`, `headingMd`, `headingSm`, `labelLg`, `bodyMd`, `bodySm`, `captionDefault`, `tag` | 크기·weight 일치 | 줄 높이 미적용. 화면은 대부분 `zenMaru(size)` 를 직접 쓴다 |
| `caption.tag` 12/17.4 | 없음 | 없음 | 새 역할 |
| 간격 | `DSSpacing.gapXs..gapXl`, `screenMarginFrame`, `sectionGap` 20, `settingsSectionGap` 28 | 대부분 일치 | 2, 6, 10, 32, 36 이 이름 없이 쓰임. 같은 값에 이름이 여럿 |
| 반경 | `DSRadius.tag` 4, `controlSm` 8, `card` 16, `controlLg` 20, `panel` 24, `cardLg` 28, `capsule` 30, `surfaceXl` 36 | 대부분 일치 | 6, 12(썸네일), 15, 32 없음. 캡슐을 r30 과 `Capsule()` 두 방식으로 그림 |
| 높이 | `DSControlHeight.field` 52, `row` 60, `chip` 24, `iconButton` 32, `tag` 16, `actionBar` 108 | 일치 | 헤더 92, 탭바 80, 회색 캡슐 40, 토글 24 없음 |

### 9.4 컴포넌트 대응

| 명세 컴포넌트 | 기존 구현 (파일:줄) | 일치 | 격차 |
|---------------|---------------------|------|------|
| 캡슐 버튼 | `BottomActionButton` `Shared/SharedComponents.swift:6`, `DualBottomButtons` `:104`, `OnboardingPrimaryActionButton` `Onboarding/OnboardingComponents.swift:100`, `LoginPrimaryButton` `Auth/LoginSubViews.swift:61`, StartView `Splash/StartView.swift:57`, `HomeSelectionActionBar` `Main/HomeViewComponents.swift:237`, `TodoExpansionPanelView` `Main/TodoExpansionPanelView.swift:3`, `ScheduleSmallActionButton` `Main/ScheduleEditComponents.swift:180`, `DSButton` (호출 0) | 색 일부 일치 | 구현 10종 이상. 크기 M/S·변형·누름색·펠트 없음 |
| 회색 캡슐 | `DSButton(variant: .grey, size: .row)` `DesignSystem/Components/Button.swift:222`(높이 `DSControlHeight.greyCapsule` 40, 글꼴 `body`, 펠트 `DSFeltWidth.capsule`). 설정 사용처 `Setting/SettingSections.swift:97-110` | 재측정 안 함 | 2026-11-26 갱신(`ad0508e4`): `SettingActionCapsule`은 `bad5e56d`에서 지웠다 |
| 태그 | `TodoItemRowFigma.intervalBadge` `Main/TodoItemRowFigma.swift:217` | 불일치 | SF 글꼴, 시스템 빨강·회색 |
| 섹션 헤더 | `TimeSectionHeader` `Main/HomeViewComponents.swift:176`, `SettingTitleRow` `Setting/SettingSectionPrimitives.swift:36`, `SectionHeader` (호출 0) | 부분 | 추가 아이콘이 SF `#E64042` 22pt |
| 카드·섹션 표면 | Home 섹션 `Main/HomeView+Sections.swift:62`, `SettingSectionCard` `Setting/SettingSectionPrimitives.swift:16`, `GuideCard` `Contents/ContentsView.swift` (S5에서 삭제), `GuideSelectionCard` (S5에서 삭제), `ChildDateCard` | 반경 일치 | 그림자·펠트 없음. 설정은 카드가 아니어야 함 |
| 목록 행 | `TodoItemRowFigma` `Main/TodoItemRowFigma.swift:3`, `SettingFamilyMemberRow` `Setting/SettingSections.swift:49`, `StatRow` `Status/StatusView.swift:130`, `FilterRow` `Filter/FilterView.swift:94` | 부분 | padding 16/12 → 0, 아바타 크기, SF 글꼴 사용처, 시간 칩 없음 |
| 아바타·배지 | `AvatarImageView` `Shared/SharedComponents.swift:87`, `DSAvatar`(흰 테두리) `DesignSystem/Components/DSAvatar.swift`, `DSCheckBadge` `DSAvatar.swift:112`. `ChildDateCard`(`Contents/GuideChildSelectionView.swift`, S5에서 삭제)는 `DSCard(.memberSelection)`의 `DSCheckBadge`(`DSCard.swift:57`)를 쓴다 | 재측정 안 함 | 2026-11-26 갱신(`ad0508e4`): `ChildDateCard.checkBadge`의 SF Symbol 체크는 `fa55823e`에서 지웠다. 체크는 그린 도형 `DSCheckMark`(`DSToggleStyle.swift:86`)다 |
| 세그먼트 | 상태 기간 `Status/StatusView.swift:20`, 성별·출생 `Onboarding/ChildProfileView+Sections.swift:31` | 불일치 | 상태는 테두리 없는 알약, 선택색 `#F7F7F7`. 온보딩은 `#E3E3E3` 1pt, 선택 `#F7F7F7`. 성별은 세 칸이고 그대로 둔다(6.9) |
| 칩 | `SelectableChip`/`PortionChip` `NewEdit/NewEditChips.swift:5`, `DSChip` (호출 0) | 불일치 | SF 글꼴, 선택 `#FF8484` + 흰 글자, 반경 캡슐 |
| 탭바 | `MainTabView` `Main/MainTabView.swift:26` | 불일치 | 시스템 탭바, `#FFF7F6`, 활성 `#E64042`, 비활성 `#7D6E6A`, SF 라벨 |
| 92pt 헤더 | 없음. Home `Main/HomeView.swift:83`, Status `Status/StatusView.swift:12`, 그 밖은 시스템 `navigationTitle` | 불일치 | 컴포넌트 신설 |
| 시트 크롬 | 시스템 `.sheet`, `LoginSheet` `Auth/LoginSheet.swift:41` | 부분 | `presentationCornerRadius`·`presentationBackground` 미사용 |
| 다이얼로그 | `SettingDialogView` `SettingDialogComponents.swift` at f3d76c52, line 12, 시스템 `.alert` 12곳 | 부분 | 폭·반경 일치. 그림자·펠트 없음, 버튼 채움이 모두 `#F7F7F7`, 배경막 40% |
| 토글 | 시스템 `Toggle` `.tint(#FFAAAA)` `Setting/SettingView+PeriodDisplay.swift:46` | 불일치 | 크기·손잡이·펠트 |
| 입력 행 | `FormPillTextField` `Shared/TodoFormFields.swift:19`, `ProfileInputRow` `Onboarding/ProfileInputRow.swift:3`, `LoginFieldChrome` `Auth/LoginSubViews.swift:7` | 반경 일치 | 테두리 `#E3E3E3` 1pt → `#F7F7F7` 4pt 펠트, 글자 정렬 |
| 빈 상태 | `ContentUnavailableView` `Main/HomeView+Alerts.swift:6`, `Main/ArchivedTodosView.swift:39` | 불일치 | 6.17 로 교체 |
| 토스트 | `CompletionUndoToast` `Main/HomeCompletionUndoToast.swift:9` | 불일치 | 검정 86% 표면, SF 글꼴 |
| 광고 배너 | `AdBannerView` `Main/HomeViewComponents.swift:90` | 이미지 일치 | 자리 표시가 r12, 그라디언트, SF 글꼴 (6.18) |
| 기간 순서 편집 | `Setting/SettingView+PeriodDisplay.swift:10-40` | 재측정 안 함 | 2026-11-26 갱신(`ad0508e4`): 「保存」은 `DSSectionHeader`의 `.save` 액세서리(S 크기 분홍 `DSButton`, `DesignSystem/Components/DSSectionHeader.swift:29, 69`)다. `SettingActionCapsule`은 `bad5e56d`에서 지웠다 (6.4) |
| Guide 상세 히어로 | `GuideHeroImage` `Shared/GuideTodoTitlePreview.swift` (S5에서 삭제) | 크기 일치 | 뒤로 버튼에 펠트·그림자 없음, 꺾쇠가 SF Symbol (6.11.1) |

`DSButton`, `DSChip`, `DSModal`, `DSBottomSheet`, `DSTabBar` 는 앱 호출처가 0 이다. 테스트 `ParentodoTests/DesignSystemTokenCoverageTests.swift` 만 참조한다.

### 9.5 단일 토큰 경로 제안

목표: 값은 한 곳에서 정의하고, 화면은 역할 이름만 쓴다.

1. **원천**: `tokens/tokens.json` (DTCG). 3~5장의 역할 이름과 값을 이 파일에 둔다. 보라 팔레트를 Figma 역할로 교체한다.
2. **생성**: `scripts/tools/generate-tokens.js` 가 `DSColor`, `DSFont`, `DSDimension` 을 만든다. 생성 파일은 손으로 고치지 않고 preflight 의 `--check` 가 드리프트를 잡는다 [D D-21]. 생성기에 다음을 더한다.
   - 고대비 라이트 값(`highLight`). `onboarding*` 의 고대비 변형을 옮겨야 Increase Contrast 가 퇴행하지 않는다 [D D-24 후속 작업과 같은 일].
   - 그림자 토큰과 펠트 브러시 폭 토큰.
   - 글꼴 역할의 줄 높이.
3. **어댑터 (손으로 쓰는 얇은 층)**:
   - `Font.zenMaru(_ role: DSFontConfig)` 와 줄 높이 모디파이어. 글꼴 렌더 경로는 계속 `Font.zenMaru` 다 [D D-06]. 숫자 크기 대신 역할을 받는다.
   - `FeltSurface` 모디파이어 하나 [D D-28].
4. **컴포넌트**: `DesignSystem/Components/` 의 호출처 없는 DS 컴포넌트를 6장 규격으로 다시 쓴다. 화면은 이 컴포넌트와 역할 토큰만 쓴다.
5. **삭제 대상**: `Color.onboarding*` 색, `Color.parentodo*`, `Radius`, `#E64042` 등 원시 값, `parentodoFont` 의 텍스트 사용처, 보라 팔레트. D-26 의 Google 라벨 시스템 글꼴은 남긴다.

### 9.6 이전 순서

각 단계는 한 PR 이고, 호출처를 옮긴 뒤 옛 API 를 같은 PR 에서 지운다.

1. 생성기 확장과 `tokens.json` 값 교체(고대비, 그림자, 펠트, 줄 높이). 이 단계는 역할을 더하고 기존 생성 이름의 값만 바꾼다. 이름은 지우지 않으므로 `DSColor` 호출처 6곳(ScheduleEdit), 호출처 없는 DS 컴포넌트, `DesignSystemTokenCoverageTests` 가 그대로 컴파일된다. ScheduleEdit 는 Figma 색으로 바뀐다. 렌더 테스트로 전후를 남긴다. 옛 이름은 2~4단계에서 호출처를 옮긴 뒤 지우고, DS 컴포넌트와 그 테스트는 5단계에서 다시 쓴다.
2. 색 이전. `onboarding*`·`parentodo*`·원시 hex → `DSColor` 역할로 기계적 치환. 대응표는 9.2 를 쓴다. 끝에 `OnboardingTokens.swift` 의 색과 `SharedComponents.swift:6-44` 를 지운다. 원시 `Color(hex:)` 를 `Views/` 에서 막는 린트를 더한다.
3. 글꼴 이전. `zenMaru(size)` → `zenMaru(role)`, 텍스트에 쓴 `parentodoFont` → 역할. 아이콘 크기용 `parentodoFont` 는 별도 이름으로 남긴다. 예외: Google 행 라벨(`Auth/LoginSheet.swift:97`)은 시스템 글꼴을 유지한다 [D D-26].
4. 치수 이전. 원시 반경·간격 → `DSRadius`/`DSSpacing`. 캡슐은 `Capsule()` 하나로 통일한다.
5. 펠트 모디파이어와 공용 컴포넌트(캡슐, 회색 캡슐, 칩, 세그먼트, 토글, 입력 행, 카드, 92pt 헤더, 하단 바, 탭바, 다이얼로그, 빈 상태, 토스트).
6. 화면 레인. 각 레인은 5단계 컴포넌트만 조립한다.

## 10. 범위 밖 (Figma 에만 있는 기능)

다음은 restyle 범위가 아니라 신규 기능이라 명세하지 않는다.

- 부모 프로필 화면 [D D-13], 사진 등록 행 「写真登録」.
- 설정의 「有料プラン（広告非表示）」.
- main 펼침 패널의 「復元」·「削除」 등 Figma 에만 있는 행동.

구조를 바꾸는 Figma 변형은 이번 restyle 에서 하지 않고 후속 후보로 둔다 [baseline §5.1]:

- 291 폭 떠 있는 필터 패널 (6.14). 지금은 시트 유지.
- 탭바를 대신하는 375x108 선택 모드 바 (6.12). 지금은 탭바 위 버튼 유지.
- 일정 편집의 2택 중앙 다이얼로그, Guide 상세 한 화면 구성 (baseline §5.1).

코드에 이미 있어 범위 안으로 옮긴 것(2026-11-15). 이전 판은 이 넷을 Figma 전용으로 적었다.

| 기능 | 코드 | 명세 |
|------|------|------|
| 기간 표시 순서 편집 모드 | `Setting/SettingView+PeriodDisplay.swift:14-39` | 6.4 |
| main 광고 배너 | `AdBannerView` `Main/HomeViewComponents.swift:90` | 6.18 |
| Guide 상세 히어로 | `GuideHeroImage` `Shared/GuideTodoTitlePreview.swift` (S5에서 삭제) | 6.11.1. D-14 는 코드와 불일치 |
| 성별 「指定なし」 (Figma 「不明」) | `Models/HardcodedData.swift:13-16` | 6.9. D-11 은 코드와 불일치 |

## 11. 불일치 기록

| # | 항목 | 측정 또는 기존 문서 | 채택 | 근거 |
|---|------|---------------------|------|------|
| 1 | 탭바 | `design-gap-map.md`: 374x82 `#FFF7F6` | 374x80 `#FFFFFF` + 그림자, 비활성 40% | 현재 노드 [F] |
| 2 | 설정 섹션 | `design-gap-map.md`: 327pt 카드 섹션 | 배경 없는 목록 | 현재 노드 [F `1:4416`] |
| 3 | 색 빈도 | `design-tokens.md` 5절은 숨김 노드 포함 (`#897651`, `#80DC61`, `#F8F6EC` 는 보이는 노드에 없다). 2026-11-15 주석 추가 | 보이는 노드만 센다 | `figma_nodes.py` |
| 4 | 펠트 가장자리 | PNG 크기가 노드보다 4~9pt 크다 | 노드 크기 + 공용 효과 | 2장, D-28 |
| 5 | 핑크 캡슐 채움 (start) | 이전 판은 start PNG 를 `#FDADAD` 로 적었다 | `#FFAAAA` | 불일치 아님. 캡슐 안 표본은 `#FFAAAA` 100% [M `color.primary.fill.start`]. `#FDADAD` 는 y=720 가장자리에 약 4% 섞인 색이다 |
| 6 | Frame 204 대 화면 | 버튼·토글·입력에 펠트 없음, 다이얼로그 r16, 입력 테두리 `#EAE3E2` 2pt, 토글 64x36 | 화면 값 | 상위 결정(펠트 필수), 화면이 실제 쓰임 |
| 7 | Frame 204 비활성 | 불투명도 30% | 핑크 캡슐은 D-25 | D-25 |
| 8 | Frame 204 라벨 | 흰 라벨, `#E64042` 라벨 | `#242424`, `#C5031A` | D-01, D-29 |
| 9 | 보조 글자 | `#9E9E9E`, `#C4C4C4`, `#737373` | `#666666` | D-08 |
| 10 | 글꼴 크기 44/48 | D-06 스케일 밖 | 표시용 예외로 허용 | Figma 사용처 3곳 |
| 11 | 생성기 경로 | D-21 본문: `scripts/generate-tokens.js`, `scripts/preflight/checks.sh` | `scripts/tools/generate-tokens.js`, `scripts/verify/preflight/checks.sh` | 현재 저장소 |
| 12 | D-08 의 이름 | "grey 900 `#666666`" | 램프에서 `#666666` 은 grey 638, 900 은 `#242424` | `design-tokens.md` 1절. 값은 그대로 `#666666` |
| 13 | 태그 대비 | `#7D6E6A` / `#FFF0EE` 4.40:1 (Frame 204 `#F5F1EF` 4.34:1) | `#616161` 5.59:1 | D-33 |
| 14 | 입력 테두리 대비 | `#F7F7F7` 테두리는 흰 바탕과 1.07:1 | Figma 값 유지, 라벨·플레이스홀더 필수 | D-34. 1.4.11 미달을 기록된 차이로 둔다 |
| 15 | 성별 칸 수 | D-11: 두 값 | 세 칸 (`Child.Gender` 세 값) | 현재 코드. D-11 은 코드와 불일치 |
| 16 | Guide 상세 히어로 | D-14: 넣지 않음 | 지금 있는 히어로를 restyle | 현재 코드(`GuideHeroImage`). D-14 는 코드와 불일치 |
| 17 | 다이얼로그 배경막 | 이전 판: Figma 정의 없음. 기준선(baseline-2026-11-15): Figma 32% | 검정 32% | 32_iphone13mini.png(`1:5702`)에서 흰 바탕이 `#ADADAD` 로 보인다 [M `color.dialog.scrim`]. 255×0.68 = 173 이라 검정 32% 와 맞고, 40% 라면 `#999999` 다. Figma 캐시는 이 Mac 에서 볼 수 없어 노드 값은 다시 읽지 않았다 |
