#!/bin/zsh
set -eo pipefail

# Figma ↔ App 시각적 비교 자동화 스크립트
# AXe + simctl로 앱의 모든 화면을 자동 캡처하여 Figma 스크린샷과 비교합니다.
#
# 사전 요구사항:
#   brew install cameroncooke/axe/axe
#   앱이 빌드되어 있을 것 (xcodebuild)
#
# 사용법:
#   ./scripts/release/figma-compare.sh              # 전체 화면 캡처
#   ./scripts/release/figma-compare.sh start        # 특정 화면만 캡처
#   ./scripts/release/figma-compare.sh --list       # 캡처 가능한 화면 목록

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
IOS_DIR="$PROJECT_DIR/parentodo-ios"
FIGMA_DIR="$PROJECT_DIR/docs/figma-screenshot"
OUT_DIR="$PROJECT_DIR/docs/app-screenshots"
BUNDLE_ID="com.2pac.parentodo.dev"
DEVICE_NAME="iPhone 17 Pro"
source "$PROJECT_DIR/scripts/build/lib/m4-simulator.sh"
# Set before the first capture: the M4's iPhone Duo (lib/m4-simulator.sh), else PARENTODO_SIMULATOR_ID, else empty
# (the first booted simulator, or an iPhone 17 Pro booted by name).
SIM_ID=""

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
NC='\033[0m'

# Screen definitions: name -> figma file mapping
declare -A SCREEN_FIGMA=(
    [start]="01_start.png"
    [childcount]="03_onboarding01.png"
    [childprofile]="04_onboarding02-1a.png"
    [todosetselection]="10_onboarding03.png"
    [tutorial1]="19_complete_d.png"
    [tutorial2]="16_complete_a.png"
    [tutorial3]="18_complete_c.png"
    [tutorial4]="17_complete_b.png"
    [home]="25_main_a.png"
    [contents]="15_contents.png"
    [status]="23_status.png"
    [setting]="21_setting_a.png"
)

# Ordered screen list for navigation
SCREEN_ORDER=(start childcount childprofile todosetselection tutorial1 tutorial2 tutorial3 tutorial4 home contents status setting)

# ---------- helpers ----------

check_deps() {
    if ! command -v axe &>/dev/null; then
        echo -e "${RED}ERROR: AXe not installed. Run: brew install cameroncooke/axe/axe${NC}"
        exit 1
    fi
    if ! command -v xcrun &>/dev/null; then
        echo -e "${RED}ERROR: Xcode command line tools not found${NC}"
        exit 1
    fi
}

get_udid() {
    xcrun simctl list devices -j | SIM_ID="$SIM_ID" python3 -c "
import json, os, sys
data = json.load(sys.stdin)
want = os.environ.get('SIM_ID', '')
for runtime, devices in data['devices'].items():
    for d in devices:
        if d['state'] == 'Booted' and want in ('', d['udid']):
            print(d['udid'])
            sys.exit(0)
print('')
"
}

boot_simulator() {
    echo -e "${CYAN}Booting ${SIM_ID:-$DEVICE_NAME}...${NC}"
    xcrun simctl boot "${SIM_ID:-$DEVICE_NAME}" 2>/dev/null || true
    sleep 2
}

install_app() {
    local app_path
    app_path=$(find ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app \
        -maxdepth 0 -exec sh -c 'test -f "$1/Parentodo" && echo "$1"' _ {} \; 2>/dev/null | sed -n 1p)

    if [ -z "$app_path" ]; then
        local dest="platform=iOS Simulator,name=$DEVICE_NAME"
        [ -z "$SIM_ID" ] || dest="platform=iOS Simulator,id=$SIM_ID"
        echo -e "${YELLOW}No built app found. Building...${NC}"
        cd "$IOS_DIR"
        xcodegen generate 2>&1 | tail -1
        xcodebuild -project Parentodo.xcodeproj -scheme Parentodo \
            -sdk iphonesimulator -destination "$dest" \
            -configuration Debug CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- \
            build 2>&1 | tail -3
        app_path=$(find ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app \
            -maxdepth 0 -exec sh -c 'test -f "$1/Parentodo" && echo "$1"' _ {} \; | sed -n 1p)
    fi

    echo -e "${CYAN}Installing app...${NC}"
    xcrun simctl install "${SIM_ID:-booted}" "$app_path"
}

launch_fresh() {
    xcrun simctl terminate "${SIM_ID:-booted}" "$BUNDLE_ID" 2>/dev/null || true
    sleep 0.5
    xcrun simctl launch "${SIM_ID:-booted}" "$BUNDLE_ID" >/dev/null 2>&1
    sleep 4  # wait for splash (2s) + transition
}

capture() {
    local name="$1"
    local udid="$2"
    local outfile="$OUT_DIR/screen_${name}.png"
    axe screenshot --output "$outfile" --udid "$udid" 2>/dev/null
    echo "$outfile"
}

tap_label() {
    local label="$1"
    local udid="$2"
    axe tap --label "$label" --udid "$udid" 2>/dev/null || true
    sleep 0.8
}

tap_xy() {
    local x="$1"
    local y="$2"
    local udid="$3"
    axe tap -x "$x" -y "$y" --udid "$udid" 2>/dev/null || true
    sleep 0.5
}

# ---------- screen capture functions ----------

capture_onboarding_flow() {
    local udid="$1"

    echo -e "${CYAN}[1/12] Start screen${NC}"
    capture "start" "$udid"

    echo -e "${CYAN}[2/12] Child count (tap 次へ)${NC}"
    tap_label "次へ" "$udid"
    capture "childcount" "$udid"

    echo -e "${CYAN}[3/12] Child profile (tap 次へ)${NC}"
    tap_label "次へ" "$udid"
    capture "childprofile" "$udid"

    echo -e "${CYAN}[4/12] TodoSet selection (tap 次へ)${NC}"
    tap_label "次へ" "$udid"
    capture "todosetselection" "$udid"

    echo -e "${CYAN}[5/12] Tutorial page 1 (tap 次へ)${NC}"
    tap_label "次へ" "$udid"
    capture "tutorial1" "$udid"

    echo -e "${CYAN}[6/12] Tutorial page 2 (tap 次へ)${NC}"
    tap_label "次へ" "$udid"
    capture "tutorial2" "$udid"

    echo -e "${CYAN}[7/12] Tutorial page 3 (tap 次へ)${NC}"
    tap_label "次へ" "$udid"
    capture "tutorial3" "$udid"

    echo -e "${CYAN}[8/12] Tutorial page 4 (tap 次へ)${NC}"
    tap_label "次へ" "$udid"
    capture "tutorial4" "$udid"

    echo -e "${CYAN}[9/12] Home (tap さあ、はじめましょう)${NC}"
    tap_label "さあ、はじめましょう" "$udid"
    sleep 0.5
    capture "home" "$udid"

    # Tab navigation by coordinates (tab bar at y≈830, 4 tabs across 402px)
    echo -e "${CYAN}[10/12] Contents tab${NC}"
    tap_xy 150 830 "$udid"
    capture "contents" "$udid"

    echo -e "${CYAN}[11/12] Status tab${NC}"
    tap_xy 250 830 "$udid"
    capture "status" "$udid"

    echo -e "${CYAN}[12/12] Settings tab${NC}"
    tap_xy 350 830 "$udid"
    capture "setting" "$udid"
}

capture_single() {
    local screen="$1"
    local udid="$2"

    # For single screen, we need to navigate to it
    # Re-launch app and navigate through flow
    echo -e "${CYAN}Navigating to '$screen'...${NC}"
    launch_fresh

    case "$screen" in
        start)
            capture "start" "$udid" ;;
        childcount)
            tap_label "次へ" "$udid"
            capture "childcount" "$udid" ;;
        childprofile)
            tap_label "次へ" "$udid"; tap_label "次へ" "$udid"
            capture "childprofile" "$udid" ;;
        todosetselection)
            tap_label "次へ" "$udid"; tap_label "次へ" "$udid"; tap_label "次へ" "$udid"
            capture "todosetselection" "$udid" ;;
        tutorial1)
            tap_label "次へ" "$udid"; tap_label "次へ" "$udid"; tap_label "次へ" "$udid"; tap_label "次へ" "$udid"
            capture "tutorial1" "$udid" ;;
        home|contents|status|setting)
            # Navigate through onboarding quickly
            tap_label "次へ" "$udid"; tap_label "次へ" "$udid"
            tap_label "次へ" "$udid"; tap_label "次へ" "$udid"
            tap_label "次へ" "$udid"; tap_label "次へ" "$udid"
            tap_label "次へ" "$udid"; tap_label "次へ" "$udid"
            tap_label "さあ、はじめましょう" "$udid"; sleep 0.5
            case "$screen" in
                home) capture "home" "$udid" ;;
                contents) tap_xy 150 830 "$udid"; capture "contents" "$udid" ;;
                status) tap_xy 250 830 "$udid"; capture "status" "$udid" ;;
                setting) tap_xy 350 830 "$udid"; capture "setting" "$udid" ;;
            esac ;;
        *)
            echo -e "${RED}Unknown screen: $screen${NC}"; exit 1 ;;
    esac
}

# ---------- report ----------

generate_report() {
    echo ""
    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo -e "${GREEN}  Figma ↔ App 비교 리포트${NC}"
    echo -e "${GREEN}═══════════════════════════════════════════════${NC}"
    echo ""

    local captured=0
    local missing=0

    for screen in "${SCREEN_ORDER[@]}"; do
        local app_file="$OUT_DIR/screen_${screen}.png"
        local figma_file="$FIGMA_DIR/${SCREEN_FIGMA[$screen]}"

        if [ -f "$app_file" ] && [ -f "$figma_file" ]; then
            local app_size=$(stat -f%z "$app_file" 2>/dev/null || echo "?")
            echo -e "  ${GREEN}✅${NC} $screen"
            echo -e "     App:   $app_file ($app_size bytes)"
            echo -e "     Figma: $figma_file"
            captured=$((captured + 1))
        elif [ -f "$app_file" ]; then
            echo -e "  ${YELLOW}⚠️${NC}  $screen — app captured, no Figma reference"
            captured=$((captured + 1))
        else
            echo -e "  ${RED}❌${NC} $screen — not captured"
            missing=$((missing + 1))
        fi
    done

    echo ""
    echo -e "  캡처: ${GREEN}$captured${NC} / ${#SCREEN_ORDER[@]} 화면"
    [ $missing -gt 0 ] && echo -e "  누락: ${RED}$missing${NC} 화면"
    echo ""
    echo -e "${CYAN}다음 단계:${NC}"
    echo "  1. docs/app-screenshots/ 의 캡처 이미지를 확인"
    echo "  2. docs/figma-screenshot/ 의 Figma 이미지와 나란히 비교"
    echo "  3. 구성(composition) 차이에 집중: 중심점, 간격 비율, 여백 분포"
    echo ""
}

# ---------- main ----------

main() {
    check_deps
    mkdir -p "$OUT_DIR"

    local target="${1:-all}"

    if [ "$target" = "--list" ]; then
        echo "캡처 가능한 화면:"
        for screen in "${SCREEN_ORDER[@]}"; do
            echo "  $screen → ${SCREEN_FIGMA[$screen]}"
        done
        exit 0
    fi

    # Get or boot simulator
    local udid
    SIM_ID="$(m4_simulator figma-compare "${PARENTODO_SIMULATOR_ID:-}")" || exit 2
    udid=$(get_udid)
    if [ -z "$udid" ]; then
        boot_simulator
        udid=$(get_udid)
    fi

    if [ -z "$udid" ]; then
        echo -e "${RED}ERROR: No booted simulator found${NC}"
        exit 1
    fi
    echo -e "${CYAN}Simulator UDID: $udid${NC}"

    # Install app
    install_app

    if [ "$target" = "all" ]; then
        launch_fresh
        capture_onboarding_flow "$udid"
    else
        capture_single "$target" "$udid"
    fi

    generate_report
}

main "$@"
