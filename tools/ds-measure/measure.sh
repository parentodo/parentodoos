#!/bin/bash
# Reruns every PNG measurement cited in docs/figma-sync/design-system-spec.md.
# usage: tools/ds-measure/measure.sh [reference-png-dir] > measurements.tsv
# The reference PNGs are gitignored (D-04); default dir is the main checkout's copy.
# Figma renders come only from $DS_FIGMA_CACHE/export (DS_FIGMA_CACHE defaults to ~/ds-figma-cache); no API call is made.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
refs="${1:-$HOME/parentodoos/docs/figma-screenshot}"
renders="${DS_FIGMA_CACHE:-$HOME/ds-figma-cache}/export"
bin="${TMPDIR:-/tmp}/pxprobe-ds"
[ "$bin" -nt "$here/pxprobe.swift" ] || swiftc -O "$here/pxprobe.swift" -o "$bin"

printf 'id\tpng\tprobe\tresult\tfigma\n'
while IFS='|' read -r id png probe figma; do
  [ -z "$id" ] || [ "${id:0:1}" = "#" ] && continue
  # shellcheck disable=SC2086
  result="$("$bin" ${probe%% *} "$refs/$png" ${probe#* } | tr '\n' ' ' | sed 's/ *$//')"
  printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$png" "$probe" "$result" "$figma"
done <<'PROBES'
# id|png|command args (pt)|Figma node value
color.primary.fill|03_onboarding01.png|hist 60 735 40 20 2|pink capsule 1:4070 fill #FFAAAA
color.primary.fill.start|01_start.png|hist 60 735 40 20 2|pink capsule 1:4037 fill #FFAAAA (hero behind)
color.title|25_main_a.png|hist 24 50 140 24 3|Frame 170 title #616161 900 20/24
color.row.text|25_main_a.png|hist 67 311 80 26 3|item text #7D6E6A 16/25.6
color.section.date|25_main_a.png|hist 67 264 57 26 3|title date #C4C4C4 14/22.4
color.chip.bg|25_main_a.png|hist 330 316 6 6 2|Frame 36 fill #F7F7F7
color.divider|25_main_a.png|hist 100 354 100 1 3|Rectangle 19 1pt #F5F4ED at y=354
color.add.icon|25_main_a.png|hist 326 270 14 14 3|Rectangle 5 18x18 #FFAAAA + white plus
color.add.icon.dim|21_setting_a.png|hist 335 117 14 14 3|setting Rectangle 5 #FFC8C8
color.tab.active|25_main_a.png|hist 28 744 36 36 3|tab Group 37 #FFAAAA opacity 1
color.tab.inactive|25_main_a.png|hist 122 744 36 36 3|tab Group 44 #FFAAAA opacity 0.40 (= #FFDDDD on white)
color.tab.bg|25_main_a.png|hist 0 800 375 12 2|tab fill #FFFFFF
color.grey.capsule|21_setting_a.png|hist 290 160 8 6 2|grey capsule brown fill #F7F7F7
color.grey.capsule.label|21_setting_a.png|hist 303 165 32 26 3|label #7D6E6A 16/25.6
color.setting.row.text|21_setting_a.png|hist 64 165 32 26 3|row text #616161 16/25.6
color.setting.header|21_setting_a.png|hist 24 113 28 22 3|section title #616161 14/22.4
color.toggle.on|21_setting_a.png|hist 306 806 20 18 2|toggle on #FFAAAA, knob #FFFFFF
color.segment.selected|23_status.png|hist 200 104 50 6 2|Frame 74 fill #FFAAAA
color.segment.label|23_status.png|hist 40 113 50 26 3|unselected label #9E9E9E 16/25.6
color.segment.border|23_status.png|hrun 126 22 30 1|Frame 70 stroke #F7F7F7 w4 brush
color.percent|23_status.png|hist 150 175 80 60 3|67% #616161 900 48/76.8
color.status.sub|23_status.png|hist 120 242 140 22 3|sub #9E9E9E 14/22.4
color.status.count|23_status.png|hist 284 300 52 22 3|34/159 #616161 18/21.6
color.field.placeholder|24_new_edit.png|hist 150 101 80 26 3|placeholder #9E9E9E 16/25.6
color.field.outline|24_new_edit.png|vrun 187 82 94 1|stroke button stroke #F7F7F7 w4 brush (node top y=88)
color.chip.selected|24_new_edit.png|hist 190 212 10 6 2|date chip selected #FFAAAA
color.form.label|24_new_edit.png|hist 24 48 80 32 3|section label #616161 20/32
color.destructive.label|24_new_edit.png|hist 255 442 32 26 3|解除 #FF7171 (D-07/D-29 -> #C5031A)
color.dialog.title|34_frame156.png|hist 40 70 290 96 3|dialog title #7D6E6A 20/32
color.dialog.button|34_frame156.png|hist 70 400 30 10 2|grey capsule #F7F7F7
color.dialog.shadow|34_frame156.png|hist 0 300 20 40 4|shadow #B53333@0.13 y7 b20.4 s-7
color.dialog.scrim|32_iphone13mini.png|hist 0 600 375 100 2|scrim #000000@0.32 over white = #ADADAD
color.card.shadow|25_main_a.png|hist 0 260 8 200 4|card shadow #4B4B4B@0.16 y4 b20
color.contents.card.title|15_contents.png|hist 170 124 169 22 3|card title #7D6E6A 18/21.6
color.filter.check|37_filter_a.png|hist 283 51 8 8 2|check 24x24 #FFAAAA
geom.capsule.visible|03_onboarding01.png|bbox FFAAAA 12 0 700 375 112|node 24,724 153.5x52 r30 + brush w18 (outer box 15,715 171.5x70)
geom.capsule.edge.top|03_onboarding01.png|vrun 100 708 728 0|node top 724, brush outer 715
geom.capsule.edge.left|03_onboarding01.png|hrun 750 10 30 0|node left 24, brush outer 15
geom.grey.capsule.visible|21_setting_a.png|bbox F7F7F7 3 270 145 100 66|node 287,158 64x40 + brush w18 (outer 278,149 82x58)
geom.toggle.visible|21_setting_a.png|bbox FFAAAA 12 290 790 80 50|node 303,803 48x24 r20 + brush w12 (outer 297,797 60x36)
geom.segment.selected|23_status.png|bbox FFAAAA 12 180 95 100 62|node 187.5,100 81.75x52
geom.chip.time|25_main_a.png|bbox F7F7F7 2 297 302 62 44|node 307,312 41x24 r34 + brush w19 (outer 297.5,302.5 60x43)
geom.chip.date.selected|24_new_edit.png|bbox FFAAAA 12 170 195 100 78|node 184,208 72x52 r20 (fill only, outline brush w4 #F7F7F7)
geom.row.dividers|25_main_a.png|vrun 200 290 480 1|rows 60 + divider 1 (y=354, 415)
geom.status.dividers|23_status.png|vrun 200 330 470 1|rows 60 + divider 1 (y=341, 402, 463)
geom.title.ink|25_main_a.png|bbox 616161 60 15 40 200 50|text box 24,50 140x24, 20pt
geom.row.text.ink|25_main_a.png|bbox 7D6E6A 40 60 305 100 30|text box 67,311 80x26, 16pt
geom.tab.icon.active|25_main_a.png|bbox FFAAAA 40 20 735 60 60|group 28.5,744 36x36, glyph 34.5,751 24.7x21.7
geom.tab.shadow|25_main_a.png|vrun 187 700 760 1|tab node top 732, brush w26 outer 719, shadow y-4 b20
geom.percent.ink|23_status.png|bbox 616161 40 100 170 180 80|text box 24,169 327x77, 48pt 900->700 (D-03)
geom.dialog.extent|34_frame156.png|hrun 250 0 367 2|frame 300 wide + brush w34 (outer 334)
geom.avatar.row|25_main_a.png|inkbox FFFFFF 30 22 300 44 48|Ellipse 1 27,308 32x32 + white ring w4 center (photo ink ~30)
geom.avatar.setting|21_setting_a.png|inkbox FFFFFF 30 20 155 44 46|Ellipse 1 24,162 32x32 + white ring w4
geom.lineheight.dialog.1|34_frame156.png|bbox 7D6E6A 40 50 100 270 30|title 20/32 line 1 (frame offset +33.5)
geom.lineheight.dialog.2|34_frame156.png|bbox 7D6E6A 40 50 130 270 34|title 20/32 line 2: ink top +32 from line 1
geom.cardgap.header.1|25_main_a.png|bbox 7D6E6A 40 25 185 50 35|card Frame 25 y=182 h50, header text y=196
geom.cardgap.header.2|25_main_a.png|bbox 7D6E6A 40 25 255 40 35|card Frame 23 y=252 (= 182+50+20), header text y=266
geom.cardgap.header.3|25_main_a.png|bbox 7D6E6A 40 25 511 40 35|card Frame 24 y=508 (= 252+236+20)
geom.margin.status|23_status.png|bbox 616161 40 15 290 60 30|row text x=24 (page margin 24)
PROBES

# Staleness (D-04): current Figma render (cache) vs the reference PNG, share of 2pt grid samples off by >40/255.
for pair in "1_4032 01_start" "1_4059 03_onboarding01" "1_5210 25_main_a" "1_5717 34_frame156" "1_4808 23_status" "1_4416 21_setting_a"; do
  node="${pair% *}"; png="${pair#* }"
  render="$renders/cur_${node}@2x.png"
  [ -f "$render" ] || { printf 'stale.%s\t%s.png\tdiff\tmissing render %s\t-\n' "$png" "$png" "$render"; continue; }
  printf 'stale.%s\t%s.png\tdiff cur_%s@2x.png 2 40\t%s\t%s\n' "$png" "$png" "$node" \
    "$("$bin" diff "$render" "$refs/$png.png" 2 40)" "node ${node/_/:}"
done
