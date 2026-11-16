# Figma 디자인 토큰 명세

출처: Figma 파일 `kl944gKRmxe30KATkLOQKy` ("Screen Design"), Components 캔버스 `48:4483`.
추출: 2026-11-05, Figma REST API (`/v1/files/:key/nodes`).

> 이 문서는 Figma 가 정의한 값만 담는다. 앱에 적용할 때의 해석과 예외는 [[design-decisions]] 에 기록한다.

## 1. Color

Figma Color 섹션(`53:5610`)의 스와치. 각 스와치는 hex 라벨을 TEXT 노드로 함께 갖는다.

### red

| 단계 | 이름 | Hex |
|------|------|-----|
| 50 | Apple Red 50 | `#FFF6F7` |
| 100 | Apple Red 100 | `#FFE6E7` |
| 200 | Apple Red 200 | `#FFC8C8` |
| 300 | Apple Red 300 | `#FFA09E` |
| 400 | Apple Red 400 | `#FF6C6B` |
| 500 | Apple Red 500 | `#E64042` |
| 600 | Apple Red 600 | `#C5031A` |
| 700 | Apple Red 700 | `#92020C` |
| 800 | Apple Red 800 | `#4D0003` |
| 900 | Apple Red 900 | `#320001` |

### w/b

| 단계 | 이름 | Hex |
|------|------|-----|
| 50 | Apple Red 50 | `#FFFFFF` |
| 100 | Apple Red 100 | `#403B3B` |

### grey

| 단계 | 이름 | Hex |
|------|------|-----|
| 50 | Neutral Grey 50 | `#F8F8F8` |
| 115 | Neutral Grey 115 | `#F2F2F2` |
| 181 | Neutral Grey 181 | `#E9E9E9` |
| 246 | Neutral Grey 246 | `#DCDCDC` |
| 312 | Neutral Grey 312 | `#CCCCCC` |
| 377 | Neutral Grey 377 | `#BABABA` |
| 442 | Neutral Grey 442 | `#A6A6A6` |
| 508 | Neutral Grey 508 | `#919191` |
| 573 | Neutral Grey 573 | `#7B7B7B` |
| 638 | Neutral Grey 638 | `#666666` |
| 704 | Neutral Grey 704 | `#525252` |
| 769 | Neutral Grey 769 | `#404040` |
| 835 | Neutral Grey 835 | `#313131` |
| 900 | Neutral Grey 900 | `#242424` |

### brown

| 단계 | 이름 | Hex |
|------|------|-----|
| 50 | Pastel Brown 50 | `#FFFBF9` |
| 100 | Pastel Brown 100 | `#FAEFE9` |
| 200 | Pastel Brown 200 | `#E8DCD5` |
| 300 | Pastel Brown 300 | `#CEC0B9` |
| 400 | Pastel Brown 400 | `#AF9F97` |
| 500 | Pastel Brown 500 | `#8D7D74` |
| 600 | Pastel Brown 600 | `#6D5C53` |
| 700 | Pastel Brown 700 | `#503F36` |
| 800 | Pastel Brown 800 | `#37261D` |
| 900 | Pastel Brown 900 | `#221109` |

## 2. Type

Figma Font 섹션(`53:5611`). 스크린 프레임에서 실제로 쓰이는 패밀리는 **Zen Maru Gothic 700/900** 이다.

| 이름 | 패밀리 | Weight | Size | Line height |
|------|--------|--------|------|-------------|
| H1 | Jua | 400 | 40 | 48 |
| H2 | Jua | 400 | 32 | 38.4 |
| H3 | Jua | 400 | 28 | 33.6 |
| H4 | Jua | 400 | 24 | 38.4 |
| H5 | Jua | 400 | 20 | 32 |
| H6 | Jua | 400 | 16 | 25.6 |
| H7 | Jua | 400 | 12 | 19.2 |
| H8 | Jua | 400 | 10 | 16 |
| H9 | Jua | 400 | 8 | 12.8 |

언어별 대체 폰트 (같은 섹션의 샘플 노드):

| 언어 | 패밀리 | Weight | Size |
|------|--------|--------|------|
| The quick brown fox jumps over the lazy dog. (Fredoka) | Fredoka | 500 | 16 |
| 꽁꽁 얼어붙은 한강 위를 고양이가 걸어갑니다. (Jua) | Jua | 400 | 16 |
| 新しいアプリを開発する (Zen maru gothic) | Zen Maru Gothic | 700 | 16 |
| 我们一起去有趣的冒险吧 (YOUSHEhaoshenti) | YOUSHEhaoshenti | 400 | 16 |
| 我們一起去有趣的冒險吧 (jf-openhuninn-2.1) | jf-openhuninn-2.1 | 400 | 16 |
| มาเล่นสนุกด้วยกันเถอะ! (mali) | Mali | 500 | 16 |
| 언어 한국어 일본어 중국어 (간체) 중국어 (번체) 말레이어 타이어 영어 독일어 스페인어 브라질 포르투갈 ------------ 포르투갈? 이탈리아? | Jua | 400 | 16 |

## 3. Icon

Components 캔버스의 아이콘 컴포넌트. `Icon` 섹션(`54:5646`)은 비어 있고, 컴포넌트는 페이지 레벨에 있다.

| ID | 이름 | 크기 |
|----|------|------|
| `61:5219` | 3dots | 40x40 |
| `61:5222` | inbox | 40x40 |
| `61:5227` | account | 40x40 |
| `61:5232` | add | 40x40 |
| `61:5235` | delete | 40x40 |
| `61:5238` | copy | 40x40 |
| `61:5241` | export | 40x40 |
| `61:5244` | arrow | 24x24 |
| `61:5247` | back | 20x40 |
| `61:5249` | select | 40x40 |
| `61:5255` | selected | 40x40 |
| `61:5260` | search | 40x40 |
| `61:5263` | apple | 40x40 |
| `61:5267` | google | 40x40 |
| `61:5271` | arrow_down | 40x40 |
| `61:5274` | move | 40x40 |
| `61:5278` | arrow_down_ani | 131x80 |
| `61:5285` | menu | 40x40 |
| `61:5291` | edit | 40x40 |
| `61:5297` | calendar | 40x40 |
| `61:5379` | order | 32x32 |

## 4. Radius

스크린 프레임 전체에서 관측된 cornerRadius 빈도(상위):

`4`(403), `1`(190), `34`(183), `24`(140), `15`(130), `48`(122), `44`(122), `30`(83), `20`(64), `42`(61), `22`(59), `16`(57)

캡슐 버튼은 고정 반경이 아니라 높이의 절반을 쓴다. 높이 52pt 버튼에 `r=30` 이고, `r=44/48` 은 88/96pt 높이 요소다.

## 5. Screens 캔버스에서만 쓰이는 색

> 2026-11-15 주: 아래 등장 횟수는 숨김 레이어를 포함한다. `#897651`, `#80DC61`, `#F8F6EC` 는 보이는 노드에 없다. 보이는 노드 기준 값과 역할은 [[design-system-spec]] 3장을 따른다.

Color 섹션 램프에 없지만 스크린 프레임에서 다수 등장하는 색(등장 횟수):

| Hex | 등장 |
|-----|------|
| `#242424` | 1889 |
| `#9E9E9E` | 1340 |
| `#7D6E6A` | 846 |
| `#FFFFFF` | 443 |
| `#F8F6EC` | 387 |
| `#F7F7F7` | 353 |
| `#897651` | 309 |
| `#616161` | 196 |
| `#FFAAAA` | 182 |
| `#80DC61` | 129 |
| `#FFC8C8` | 60 |
| `#C4C4C4` | 50 |
| `#E3E3E3` | 48 |

이들은 램프의 의미 단계로 환원되지 않는다. 적용 값은 [[design-decisions]] 의 D-05 를 따른다.
