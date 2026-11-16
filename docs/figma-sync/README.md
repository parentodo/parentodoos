# Figma 동기화 개요

Figma "Screen Design" 파일과 앱 화면을 맞추기 위한 작업 기준 문서다. 화면별 상세 격차는 `audit/` 아래 보고서에 있다.

## 문서

| 문서 | 내용 |
|------|------|
| [[design-tokens]] | Figma 가 정의한 색/타입/아이콘/반경 값 |
| [[design-decisions]] | 결정 인덱스. 개별 결정 본문은 `decisions/` 의 `D-NN-<slug>.md` 에 있다 |
| [[design-system-spec]] | 색·글꼴·치수·컴포넌트·화면 템플릿 단일 명세와 코드 매핑. 화면 레인은 이 문서를 구현한다 |
| [audit/main.md](audit/main.md) | 메인 목록, 상태, 신규/편집, 필터 |
| [audit/guides.md](audit/guides.md) | Guide 상세, 콘텐츠 목록, 완료/튜토리얼 |
| [audit/system.md](audit/system.md) | 디자인 시스템 토큰, 설정 화면, 공용 컴포넌트 |
| [audit/frame-index.json](audit/frame-index.json) | 프레임 ID → 이름 |

## 현재 상태 요약

앱은 이미 Figma 값을 부분적으로 반영한 상태다. 실제 화면 토큰은 `Color.parentodo*` 와 `Font.zenMaru` 이고, `DSColor`/`DSFont` 는 DTCG 생성물이라 실사용 경로가 아니다.

| 항목 | 앱 현재 | Figma | 판정 |
|------|---------|-------|------|
| 폰트 | ZenMaruGothic-Bold 번들, 화면에서 사용 | Zen Maru Gothic 700/900 | 부분 일치 (900 미번들) |
| CTA 색 | `#7A1F5C` 진자주 | `#FFAAAA` 연분홍 | 불일치 |
| 표면 | `#FFFFFF` / `#FCF7FC` | `#FFFFFF` / `#F8F6EC` | 부분 일치 |
| 본문 텍스트 | 시스템 `.primary` | `#7D6E6A` / `#616161` | 불일치 |
| 반경 | 8/12/20 | 4/8/16/20/24/28/30/32/34/36 | 불일치 |
| 하단 탭 | 시스템 4탭 | 커스텀 4탭 | 개수 일치, 커스텀 탭바는 미적용 |
| 카드 구조 | 목록형 | 카드 섹션형 | 불일치 |

## 우선순위

1. 토큰 계층 (색/타입/반경) — 모든 화면이 의존한다.
2. 공용 컴포넌트 (캡슐 버튼, 카드, 태그, 아바타 배지, 섹션 헤더, 커스텀 탭바).
3. 온보딩 흐름 — UI 테스트 게이트가 걸려 있다.
4. 메인 목록, 콘텐츠 목록, Guide 상세.
5. 설정, 다이얼로그, 튜토리얼.
