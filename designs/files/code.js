// ParenTodo Button Component Generator
// 4 Variants × 3 Sizes × 4 States = 48 components → 1 Component Set

async function main() {

  // ── 1. Font load ──────────────────────────────────────────────────────────
  try {
    await figma.loadFontAsync({ family: "Zen Maru Gothic", style: "Bold" });
  } catch (e) {
    // fallback
    await figma.loadFontAsync({ family: "Noto Sans JP", style: "Bold" }).catch(() =>
      figma.loadFontAsync({ family: "Inter", style: "Bold" })
    );
  }

  // ── 2. Find Components page ───────────────────────────────────────────────
  const targetPage = figma.root.children.find(p => p.name === "Components");
  if (!targetPage) {
    figma.notify("❌ 'Components' 페이지를 찾을 수 없어요");
    return figma.closePlugin();
  }
  figma.currentPage = targetPage;

  // ── 3. Design Tokens ─────────────────────────────────────────────────────
  const C = {
    red50:       { r: 1,     g: 0.965, b: 0.969 }, // #fff6f7
    red100:      { r: 1,     g: 0.902, b: 0.906 }, // #ffe6e7
    red300:      { r: 1,     g: 0.627, b: 0.619 }, // #ffa09e
    red400:      { r: 1,     g: 0.424, b: 0.420 }, // #ff6c6b
    red500:      { r: 0.902, g: 0.251, b: 0.259 }, // #e64042
    red700:      { r: 0.573, g: 0.008, b: 0.047 }, // #92020c
    brown200:    { r: 0.910, g: 0.863, b: 0.835 }, // #e8dcd5
    brown300:    { r: 0.808, g: 0.753, b: 0.725 }, // #cec0b9
    neutral50:   { r: 0.973, g: 0.973, b: 0.973 }, // #f8f8f8
    neutral100:  { r: 0.949, g: 0.949, b: 0.949 }, // #f2f2f2
    neutral150:  { r: 0.914, g: 0.914, b: 0.914 }, // #e9e9e9
    neutral400:  { r: 0.651, g: 0.651, b: 0.651 }, // #a6a6a6
    neutral900:  { r: 0.141, g: 0.141, b: 0.141 }, // #242424
    white:       { r: 1,     g: 1,     b: 1     },
    transparent: { r: 0,     g: 0,     b: 0     },
  };

  const fill  = (c, o = 1) => [{ type: "SOLID", color: c, opacity: o }];
  const none  = ()         => [{ type: "SOLID", color: C.transparent, opacity: 0 }];
  const stroke = (c, w)   => ({ paints: [{ type: "SOLID", color: c }], weight: w });

  // ── 4. Variant / Size / State definitions ─────────────────────────────────
  const VARIANTS = [
    {
      name: "Primary",
      states: {
        Default:  { bg: fill(C.red300),     text: C.white,       border: null },
        Hover:    { bg: fill(C.red400),     text: C.white,       border: null },
        Pressed:  { bg: fill(C.red500),     text: C.white,       border: null },
        Disabled: { bg: fill(C.red100),     text: C.white,       border: null },
      }
    },
    {
      name: "Secondary",
      states: {
        Default:  { bg: none(),             text: C.red700,      border: stroke(C.red300,   1.5) },
        Hover:    { bg: fill(C.red50),      text: C.red700,      border: stroke(C.red400,   1.5) },
        Pressed:  { bg: fill(C.red100),     text: C.red700,      border: stroke(C.red500,   1.5) },
        Disabled: { bg: none(),             text: C.brown300,    border: stroke(C.brown200, 1.5) },
      }
    },
    {
      name: "Tertiary",
      states: {
        Default:  { bg: none(),             text: C.red700,      border: null },
        Hover:    { bg: fill(C.red50),      text: C.red700,      border: null },
        Pressed:  { bg: fill(C.red100),     text: C.red700,      border: null },
        Disabled: { bg: none(),             text: C.brown300,    border: null },
      }
    },
    {
      name: "Ghost",
      states: {
        Default:  { bg: fill(C.neutral50),  text: C.neutral900,  border: stroke(C.neutral150, 1) },
        Hover:    { bg: fill(C.neutral100), text: C.neutral900,  border: stroke(C.neutral150, 1) },
        Pressed:  { bg: fill(C.neutral150), text: C.neutral900,  border: stroke(C.neutral150, 1) },
        Disabled: { bg: fill(C.neutral50),  text: C.neutral400,  border: stroke(C.neutral100, 1) },
      }
    },
  ];

  const SIZES = {
    SM: { height: 36, paddingH: 16, fontSize: 13 },
    MD: { height: 48, paddingH: 24, fontSize: 15 },
    LG: { height: 56, paddingH: 28, fontSize: 16 },
  };

  // ── 5. Build components ───────────────────────────────────────────────────
  const components = [];

  for (const variant of VARIANTS) {
    for (const [sizeName, size] of Object.entries(SIZES)) {
      for (const [stateName, style] of Object.entries(variant.states)) {

        const comp = figma.createComponent();
        comp.name = `Variant=${variant.name}, Size=${sizeName}, State=${stateName}`;

        // Auto Layout
        comp.layoutMode          = "HORIZONTAL";
        comp.primaryAxisAlignItems   = "CENTER";
        comp.counterAxisAlignItems   = "CENTER";
        comp.primaryAxisSizingMode   = "AUTO";
        comp.counterAxisSizingMode   = "FIXED";
        comp.paddingLeft   = size.paddingH;
        comp.paddingRight  = size.paddingH;
        comp.paddingTop    = 0;
        comp.paddingBottom = 0;
        comp.itemSpacing   = 6;
        comp.resize(160, size.height);

        // Style
        comp.cornerRadius = 9999;
        comp.fills  = style.bg;

        if (style.border) {
          comp.strokes      = style.border.paints;
          comp.strokeWeight = style.border.weight;
          comp.strokeAlign  = "INSIDE";
        } else {
          comp.strokes      = [];
          comp.strokeWeight = 0;
        }

        // Label text
        const label = figma.createText();
        try {
          label.fontName = { family: "Zen Maru Gothic", style: "Bold" };
        } catch {
          label.fontName = { family: "Inter", style: "Bold" };
        }
        label.fontSize    = size.fontSize;
        label.lineHeight  = { value: 160, unit: "PERCENT" };
        label.fills       = fill(style.text);
        label.characters  = "ボタン";
        label.textAlignHorizontal = "CENTER";

        comp.appendChild(label);
        components.push(comp);
      }
    }
  }

  // ── 6. Combine as Component Set ───────────────────────────────────────────
  const set = figma.combineAsVariants(components, targetPage);
  set.name = "Button";

  // Layout the set
  set.layoutMode          = "HORIZONTAL";
  set.layoutWrap          = "WRAP";
  set.itemSpacing         = 20;
  set.counterAxisSpacing  = 20;
  set.paddingTop          = 40;
  set.paddingBottom       = 40;
  set.paddingLeft         = 40;
  set.paddingRight        = 40;
  set.fills = [{ type: "SOLID", color: { r: 0.992, g: 0.969, b: 0.969 }, opacity: 0.6 }];

  // Position: find space away from existing content
  set.x = 2200;
  set.y = -1600;

  // ── 7. Done ───────────────────────────────────────────────────────────────
  figma.viewport.scrollAndZoomIntoView([set]);
  figma.notify("✅ Button 컴포넌트 완성! 4 variants × 3 sizes × 4 states = 48개");
  figma.closePlugin();
}

main().catch(err => {
  figma.notify("❌ 오류: " + err.message);
  console.error(err);
  figma.closePlugin();
});
