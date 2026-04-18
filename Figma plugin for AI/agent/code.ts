// This file holds the main code for plugins. Code in this file has access to
// the *figma document* via the figma global object.
// You can access browser APIs in the <script> tag inside "ui.html" which has a
// full browser environment (See https://www.figma.com/plugin-docs/how-plugins-run).

// Runs this code if the plugin is run in Figma
if (figma.editorType === 'figma') {
  main().catch((err) => {
    figma.notify('오류: ' + err.message);
    figma.closePlugin();
  });
}

async function main() {
  await figma.loadFontAsync({ family: 'Inter', style: 'Regular' });
  await figma.loadFontAsync({ family: 'Inter', style: 'Medium' });

  // 1. 선택된 이미지 노드 확인
  const selection = figma.currentPage.selection;
  let referenceNode: SceneNode | null = selection.length > 0 ? selection[0] : null;
  let imageFill: ImagePaint | null = null;

  if (referenceNode && 'fills' in referenceNode) {
    const fills = (referenceNode as GeometryMixin).fills;
    if (Array.isArray(fills)) {
      const found = fills.find((f): f is ImagePaint => f.type === 'IMAGE');
      if (found) imageFill = found;
    }
  }

  // 2. 로컬 COLOR 배리어블 수집
  const allVars = figma.variables.getLocalVariables('COLOR');

  // 버튼 배경에 쓸 배리어블: 이름에 'primary' 또는 'brand' 포함된 것 우선, 없으면 첫 번째
  const bgVar = allVars.find(
    (v) => /primary|brand/i.test(v.name)
  ) ?? allVars[0] ?? null;

  // 버튼 텍스트에 쓸 배리어블: 이름에 'white' 또는 'on-primary' 포함된 것 우선
  const textVar = allVars.find(
    (v) => /white|on.?primary|text.?on/i.test(v.name)
  ) ?? null;

  // 3. 버튼 컴포넌트 생성 (오토 레이아웃)
  const button = figma.createComponent();
  button.name = '버튼/Primary/Default';
  button.layoutMode = 'HORIZONTAL';
  button.primaryAxisAlignItems = 'CENTER';
  button.counterAxisAlignItems = 'CENTER';
  button.primaryAxisSizingMode = 'FIXED';
  button.counterAxisSizingMode = 'FIXED';
  button.paddingLeft = 24;
  button.paddingRight = 24;
  button.paddingTop = 12;
  button.paddingBottom = 12;
  button.cornerRadius = 8;
  button.resize(160, 48);

  // 4. 배경색 적용 (배리어블 바인딩 or 폴백)
  if (bgVar) {
    const modeId = figma.variables.getVariableCollectionById(bgVar.variableCollectionId)?.defaultModeId;
    const rawValue = modeId ? bgVar.valuesByMode[modeId] : null;
    const fallbackColor = isRGBA(rawValue)
      ? { r: rawValue.r, g: rawValue.g, b: rawValue.b }
      : { r: 0, g: 0.47, b: 1 };

    button.fills = [{
      type: 'SOLID',
      color: fallbackColor,
      boundVariables: {
        color: { type: 'VARIABLE_ALIAS', id: bgVar.id },
      },
    }];
  } else {
    button.fills = [{ type: 'SOLID', color: { r: 0, g: 0.47, b: 1 } }];
  }

  // 5. 텍스트 노드 생성
  const label = figma.createText();
  label.name = 'Label';
  label.fontName = { family: 'Inter', style: 'Medium' };
  label.fontSize = 16;
  label.characters = '버튼';
  label.textAlignHorizontal = 'CENTER';
  label.textAlignVertical = 'CENTER';
  label.layoutSizingHorizontal = 'HUG';
  label.layoutSizingVertical = 'HUG';

  // 텍스트 색상 (배리어블 바인딩 or 폴백 흰색)
  if (textVar) {
    const modeId = figma.variables.getVariableCollectionById(textVar.variableCollectionId)?.defaultModeId;
    const rawValue = modeId ? textVar.valuesByMode[modeId] : null;
    const fallbackColor = isRGBA(rawValue)
      ? { r: rawValue.r, g: rawValue.g, b: rawValue.b }
      : { r: 1, g: 1, b: 1 };

    label.fills = [{
      type: 'SOLID',
      color: fallbackColor,
      boundVariables: {
        color: { type: 'VARIABLE_ALIAS', id: textVar.id },
      },
    }];
  } else {
    label.fills = [{ type: 'SOLID', color: { r: 1, g: 1, b: 1 } }];
  }

  button.appendChild(label);

  // 6. 선택된 이미지가 있으면 버튼 옆에 참고 이미지 표시 (주석 프레임)
  if (imageFill && referenceNode) {
    const refNote = figma.createText();
    refNote.fontName = { family: 'Inter', style: 'Regular' };
    refNote.fontSize = 12;
    refNote.characters = `※ 참고 이미지: "${referenceNode.name}" 기반으로 생성됨`;
    refNote.fills = [{ type: 'SOLID', color: { r: 0.4, g: 0.4, b: 0.4 } }];
    refNote.x = button.x;
    refNote.y = button.y + button.height + 12;
    figma.currentPage.appendChild(refNote);
  }

  // 7. 배치 및 뷰포트 이동
  figma.currentPage.appendChild(button);
  button.x = 100;
  button.y = 100;

  figma.currentPage.selection = [button];
  figma.viewport.scrollAndZoomIntoView([button]);

  // 사용된 배리어블 정보 알림
  const usedVars = [bgVar?.name, textVar?.name].filter(Boolean).join(', ');
  figma.notify(
    usedVars
      ? `버튼 컴포넌트 생성 완료 (사용된 배리어블: ${usedVars})`
      : '버튼 컴포넌트 생성 완료 (배리어블 없음 — 기본값 사용)'
  );

  figma.closePlugin();
}

function isRGBA(value: unknown): value is RGBA {
  return (
    typeof value === 'object' &&
    value !== null &&
    'r' in value &&
    'g' in value &&
    'b' in value &&
    'a' in value
  );
}

// Runs this code if the plugin is run in FigJam
if (figma.editorType === 'figjam') {
  figma.closePlugin();
}
