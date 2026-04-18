// ─────────────────────────────────────────────
// 맘스플래너 토큰 매퍼 — code.ts
// ─────────────────────────────────────────────

figma.showUI(__html__, { width: 520, height: 700, title: "토큰 매퍼" });

// ── 로컬 타입 (Figma 전역 타입과 이름 충돌 없도록 TM_ prefix 사용) ──

interface TM_FillProp {
  hex: string;
  opacity: number;
  boundVariableId: string | null;
}

interface TM_StrokeProp {
  hex: string;
  boundVariableId: string | null;
}

interface TM_PaddingProp {
  top: number; right: number; bottom: number; left: number;
  boundVariables: { top: string|null; right: string|null; bottom: string|null; left: string|null };
}

interface TM_GapProp {
  value: number;
  boundVariableId: string | null;
}

interface TM_CornerRadiusProp {
  value?: number;
  topLeft?: number; topRight?: number; bottomRight?: number; bottomLeft?: number;
}

interface TM_BorderWidthProp {
  value: number;
  boundVariableId: string | null;
}

interface TM_TypographyProp {
  fontFamily: string | null;
  fontSize: number | null;
  fontWeight: string | null;
  boundVariableId: string | null;
}

interface TM_LayerProperties {
  fill?: TM_FillProp[];
  stroke?: TM_StrokeProp[];
  padding?: TM_PaddingProp;
  gap?: TM_GapProp;
  cornerRadius?: TM_CornerRadiusProp;
  borderWidth?: TM_BorderWidthProp;
  typography?: TM_TypographyProp;
}

interface TM_LayerData {
  id: string;
  name: string;
  type: string;
  depth: number;
  properties: TM_LayerProperties;
}

// Figma 전역 Variable 타입과 완전히 분리
interface TM_VarInfo {
  varId: string;
  varName: string;
  resolvedKind: string;
  collectionName: string;
  sampleValue: VariableValue | null;
}

interface TM_ApplyMapping {
  layerId: string;
  propertyKey: string;
  variableId: string;
  subKey?: string;
}

// ── Util ──────────────────────────────────────

function rgbaToHex(r: number, g: number, b: number, a = 1): string {
  const h = (v: number) => Math.round(v * 255).toString(16).padStart(2, "0");
  return a < 1 ? `#${h(r)}${h(g)}${h(b)}${h(a)}` : `#${h(r)}${h(g)}${h(b)}`;
}

type BoundVarsMap = Record<string, VariableAlias | VariableAlias[]>;

function getBoundVarId(bv: BoundVarsMap | undefined, key: string): string | null {
  const v = bv?.[key];
  if (!v || Array.isArray(v)) return null;
  return (v as VariableAlias).id ?? null;
}

// ── Variable 수집 ─────────────────────────────

async function collectVariables(): Promise<TM_VarInfo[]> {
  const collections = await figma.variables.getLocalVariableCollectionsAsync();
  const allVars = await figma.variables.getLocalVariablesAsync();

  return allVars.map((v) => {
    const col = collections.find((c) => c.id === v.variableCollectionId);
    const modeId = col?.modes?.[0]?.modeId;
    const sampleValue = modeId != null ? (v.valuesByMode[modeId] ?? null) : null;
    return {
      varId: v.id,
      varName: v.name,
      resolvedKind: v.resolvedType as string,
      collectionName: col?.name ?? "unknown",
      sampleValue,
    };
  });
}

// ── 레이어 속성 추출 (재귀) ───────────────────

function extractLayerProps(node: SceneNode, depth = 0): TM_LayerData[] {
  const props: TM_LayerProperties = {};
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const bv: BoundVarsMap | undefined = (node as any).boundVariables;

  // Fill
  if ("fills" in node && Array.isArray(node.fills)) {
    const solid = (node.fills as Paint[]).filter(
      (f): f is SolidPaint => f.type === "SOLID" && f.visible !== false
    );
    if (solid.length > 0) {
      props.fill = solid.map((f) => ({
        hex: rgbaToHex(f.color.r, f.color.g, f.color.b, f.opacity ?? 1),
        opacity: f.opacity ?? 1,
        boundVariableId: getBoundVarId(f.boundVariables as BoundVarsMap, "color"),
      }));
    }
  }

  // Stroke
  if ("strokes" in node && Array.isArray(node.strokes)) {
    const solid = (node.strokes as Paint[]).filter(
      (s): s is SolidPaint => s.type === "SOLID" && s.visible !== false
    );
    if (solid.length > 0) {
      props.stroke = solid.map((s) => ({
        hex: rgbaToHex(s.color.r, s.color.g, s.color.b, s.opacity ?? 1),
        boundVariableId: getBoundVarId(s.boundVariables as BoundVarsMap, "color"),
      }));
    }
  }

  // Border Width
  if ("strokeWeight" in node) {
    const sw = (node as MinimalStrokesMixin).strokeWeight;
    if (typeof sw === "number") {
      props.borderWidth = {
        value: sw,
        boundVariableId: getBoundVarId(bv, "strokeWeight"),
      };
    }
  }

  // Padding
  if ("paddingTop" in node) {
    const fn = node as FrameNode;
    props.padding = {
      top: fn.paddingTop, right: fn.paddingRight,
      bottom: fn.paddingBottom, left: fn.paddingLeft,
      boundVariables: {
        top: getBoundVarId(bv, "paddingTop"),
        right: getBoundVarId(bv, "paddingRight"),
        bottom: getBoundVarId(bv, "paddingBottom"),
        left: getBoundVarId(bv, "paddingLeft"),
      },
    };
  }

  // Gap
  if ("itemSpacing" in node) {
    const fn = node as FrameNode;
    if (typeof fn.itemSpacing === "number") {
      props.gap = {
        value: fn.itemSpacing,
        boundVariableId: getBoundVarId(bv, "itemSpacing"),
      };
    }
  }

  // Corner Radius
  if ("cornerRadius" in node) {
    const fn = node as FrameNode;
    if (typeof fn.cornerRadius === "number") {
      props.cornerRadius = { value: fn.cornerRadius };
    } else if ("topLeftRadius" in fn) {
      props.cornerRadius = {
        topLeft: fn.topLeftRadius, topRight: fn.topRightRadius,
        bottomRight: fn.bottomRightRadius, bottomLeft: fn.bottomLeftRadius,
      };
    }
  }

  // Typography
  if (node.type === "TEXT") {
    const tn = node as TextNode;
    props.typography = {
      fontFamily: tn.fontName !== figma.mixed ? (tn.fontName as FontName).family : null,
      fontSize: typeof tn.fontSize === "number" ? tn.fontSize : null,
      fontWeight: tn.fontName !== figma.mixed ? (tn.fontName as FontName).style : null,
      boundVariableId: getBoundVarId(bv, "fontSize"),
    };
  }

  const result: TM_LayerData[] = [
    { id: node.id, name: node.name, type: node.type, depth, properties: props },
  ];

  if ("children" in node) {
    for (const child of node.children) {
      result.push(...extractLayerProps(child, depth + 1));
    }
  }
  return result;
}

// ── 메시지 핸들러 ─────────────────────────────

figma.ui.onmessage = async (msg: { type: string; mappings?: TM_ApplyMapping[] }) => {

  if (msg.type === "INIT") {
    const sel = figma.currentPage.selection;
    if (sel.length === 0) {
      figma.ui.postMessage({ type: "ERROR", message: "프레임을 먼저 선택해 주세요." });
      return;
    }
    const root = sel[0];
    const layers = extractLayerProps(root);
    const variables = await collectVariables();
    figma.ui.postMessage({ type: "SCAN_COMPLETE", layers, variables, rootName: root.name });
  }

  if (msg.type === "APPLY_MAPPINGS" && msg.mappings) {
    let applied = 0, failed = 0;
    const errors: string[] = [];

    for (const m of msg.mappings) {
      try {
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        const node = await figma.getNodeByIdAsync(m.layerId) as any;
        if (!node) { failed++; continue; }
        const variable = await figma.variables.getVariableByIdAsync(m.variableId);
        if (!variable) { failed++; continue; }

        if (m.propertyKey === "fill" && "fills" in node) {
          const fills: Paint[] = JSON.parse(JSON.stringify(node.fills));
          if (fills[0]?.type === "SOLID") {
            fills[0] = figma.variables.setBoundVariableForPaint(fills[0] as SolidPaint, "color", variable);
            node.fills = fills;
            applied++;
          } else { failed++; }
        }

        else if (m.propertyKey === "stroke" && "strokes" in node) {
          const strokes: Paint[] = JSON.parse(JSON.stringify(node.strokes));
          if (strokes[0]?.type === "SOLID") {
            strokes[0] = figma.variables.setBoundVariableForPaint(strokes[0] as SolidPaint, "color", variable);
            node.strokes = strokes;
            applied++;
          } else { failed++; }
        }

        else if (m.propertyKey === "borderWidth" && "strokeWeight" in node) {
          if ("setBoundVariable" in node) {
            node.setBoundVariable("strokeWeight", variable);
          } else {
            const modeId = Object.keys(variable.valuesByMode)[0];
            const val = variable.valuesByMode[modeId];
            if (typeof val === "number") node.strokeWeight = val;
          }
          applied++;
        }

        else if (m.propertyKey === "padding" && "paddingTop" in node) {
          const sub = m.subKey ?? "all";
          if (sub === "all") {
            node.setBoundVariable("paddingTop", variable);
            node.setBoundVariable("paddingRight", variable);
            node.setBoundVariable("paddingBottom", variable);
            node.setBoundVariable("paddingLeft", variable);
          } else {
            const k = "padding" + sub.charAt(0).toUpperCase() + sub.slice(1);
            node.setBoundVariable(k, variable);
          }
          applied++;
        }

        else if (m.propertyKey === "gap" && "itemSpacing" in node) {
          node.setBoundVariable("itemSpacing", variable);
          applied++;
        }

        else if (m.propertyKey === "cornerRadius" && "cornerRadius" in node) {
          // cornerRadius는 VariableBindableNodeField에 없음
          // topLeftRadius / topRightRadius / bottomLeftRadius / bottomRightRadius 4개에 각각 바인딩
          if ("setBoundVariable" in node) {
            node.setBoundVariable("topLeftRadius", variable);
            node.setBoundVariable("topRightRadius", variable);
            node.setBoundVariable("bottomLeftRadius", variable);
            node.setBoundVariable("bottomRightRadius", variable);
          } else {
            const modeId = Object.keys(variable.valuesByMode)[0];
            const val = variable.valuesByMode[modeId];
            if (typeof val === "number") node.cornerRadius = val;
          }
          applied++;
        }

        else if (m.propertyKey === "fontSize" && node.type === "TEXT") {
          node.setBoundVariable("fontSize", variable);
          applied++;
        }

        else { failed++; }

      } catch (e: unknown) {
        failed++;
        errors.push(`${m.layerId}/${m.propertyKey}: ${e instanceof Error ? e.message : String(e)}`);
      }
    }

    figma.ui.postMessage({ type: "APPLY_COMPLETE", applied, failed, errors });
  }

  if (msg.type === "CLOSE") figma.closePlugin();
};
