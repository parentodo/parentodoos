"use strict";
// JS text reading for pin-walk.js: blanking comments and strings, bracket matching, argument lists, and the
// declarations a dynamic site's value comes from.
const path = require("node:path");

const STRING = /^\s*(["'])([^"'\\\n]*)\1\s*$/;

function jsCode(text, strings = false) {
  const out = text.split("");
  const blank = (a, b, keep) => { if (!keep) for (let k = a; k < b; k++) if (out[k] !== "\n") out[k] = " "; };
  const regexAfter = /(?:^|[=(,:\[!&|?{};+\-*%<>~^]|\breturn|\btypeof|\bcase|\bvoid|\bdelete|\bnew|\bin|\bof)\s*$/;
  const scan = (i, endChar) => {
    for (; i < text.length; i++) {
      const c = text[i];
      if (endChar && c === endChar) return i;
      if (c === "/" && text[i + 1] === "/") { const e = text.indexOf("\n", i); blank(i, e < 0 ? text.length : e); i = e < 0 ? text.length : e - 1; }
      else if (c === "/" && text[i + 1] === "*") { const e = text.indexOf("*/", i + 2); blank(i, e < 0 ? text.length : e + 2); i = e < 0 ? text.length : e + 1; }
      else if (c === '"' || c === "'") {
        let k = i + 1;
        for (; k < text.length && text[k] !== c && text[k] !== "\n"; k++) if (text[k] === "\\") k++;
        blank(i + 1, k, strings); i = k;
      } else if (c === "\x60") {
        let k = i + 1;
        while (k < text.length && text[k] !== "\x60") {
          if (text[k] === "\\") { blank(k, k + 2, strings); k += 2; }
          else if (text[k] === "$" && text[k + 1] === "{") k = scan(k + 2, "}") + 1;
          else { blank(k, k + 1, strings); k++; }
        }
        i = k;
      } else if (c === "/" && regexAfter.test(text.slice(Math.max(0, i - 12), i))) {
        let k = i + 1, cls = false;
        for (; k < text.length && text[k] !== "\n"; k++) {
          if (text[k] === "\\") k++;
          else if (text[k] === "[") cls = true;
          else if (text[k] === "]") cls = false;
          else if (text[k] === "/" && !cls) break;
        }
        blank(i + 1, k, strings); i = k;
      } else if (c === "{" && endChar === "}") i = scan(i + 1, "}");
    }
    return i;
  };
  scan(0, "");
  return out.join("");
}
function closing(code, open) {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if ("([{".includes(code[i])) depth++;
    else if (")]}".includes(code[i]) && --depth === 0) return i;
  }
  return code.length;
}
function parts(code, from, to) {
  const out = [];
  let at = from;
  for (let i = from; i <= to; i++) {
    if (i === to || code[i] === ",") { if (code.slice(at, i).trim()) out.push([at, i]); at = i + 1; }
    else if ("([{".includes(code[i])) i = closing(code, i);
  }
  return out;
}

const JS_SKIP = new Set(["const", "let", "var", "new", "typeof", "return", "true", "false", "null", "undefined", "process", "__dirname", "__filename", "JSON", "String", "Object", "Array", "Math", "async", "await", "function", "of", "in"]);
function jsValue(code, text, expr, depth = 0) {
  const e = expr.trim();
  if (depth > 4 || !e) return null;
  const s = STRING.exec(e);
  if (s) return s[2];
  const join = /^path\.(?:posix\.)?join\s*\(([\s\S]*)\)$/.exec(e);
  if (join) { const v = splitTop(join[1]).map((p) => jsValue(code, text, p, depth + 1)); return v.every((x) => x !== null) ? path.posix.join(...v) : null; }
  const plus = splitTop(e, "+");
  if (plus.length > 1) { const v = plus.map((p) => jsValue(code, text, p, depth + 1)); return v.every((x) => x !== null) ? v.join("") : null; }
  if (/^[A-Za-z_$][\w$]*$/.test(e)) { const d = new RegExp("(?:const|let|var)\\s+" + e.replace(/\$/g, "\\$") + "\\s*=\\s*([^;\\n]+)").exec(code); return d ? jsValue(code, text, text.slice(d.index + d[0].length - d[1].length, d.index + d[0].length), depth + 1) : null; }
  return null;
}
function splitTop(s, sep = ",") {
  const out = [];
  let depth = 0, at = 0, q = null;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (q) { if (c === "\\") i++; else if (c === q) q = null; continue; }
    if (c === '"' || c === "'" || c === "\x60") q = c;
    else if ("([{".includes(c)) depth++;
    else if (")]}".includes(c)) depth--;
    else if (c === sep && !depth) { out.push(s.slice(at, i)); at = i + 1; }
  }
  out.push(s.slice(at));
  return out.map((x) => x.trim()).filter(Boolean);
}
function jsFunctions(code) {
  const out = [];
  const body = (i) => {
    while (/\s/.test(code[i])) i++;
    if (code[i] === "{") return [i, closing(code, i)];
    let depth = 0, k = i;
    for (; k < code.length; k++) {
      if ("([{".includes(code[k])) depth++;
      else if (")]}".includes(code[k])) { if (--depth < 0) break; }
      else if ((code[k] === "," || code[k] === ";") && !depth) break;
    }
    return [i, k];
  };
  const params = (s) => splitTop(s).map((p) => p.replace(/\s*=[\s\S]*$/, "").replace(/^\.\.\./, "").trim());
  for (const m of code.matchAll(/\bfunction\b\s*([A-Za-z_$][\w$]*)?\s*\(/g)) {
    const open = m.index + m[0].length - 1, close = closing(code, open);
    const [from, to] = body(close + 1);
    const named = m[1] || ((/(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*$/.exec(code.slice(0, m.index)) || [])[1]);
    out.push({ name: named || null, params: params(code.slice(open + 1, close)), from, to, at: m.index });
  }
  for (const m of code.matchAll(/(\(([^()]*(?:\([^()]*\)[^()]*)*)\)|[A-Za-z_$][\w$]*)\s*=>/g)) {
    const [from, to] = body(m.index + m[0].length);
    const named = (/(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*(?:async\s*)?$/.exec(code.slice(0, m.index)) || [])[1];
    out.push({ name: named || null, params: params(m[2] !== undefined ? m[2] : m[1]), from, to, at: m.index });
  }
  return out;
}
function jsSources(text, arg, at) {
  const code = jsCode(text);
  const lineOf = (i) => text.slice(0, i).split("\n").length;
  const fns = jsFunctions(code);
  const scopes = (i) => fns.filter((f) => f.from <= i && i <= f.to).sort((a, b) => (b.from - a.from));
  const out = [];
  const declared = (id, from, to, before) => {
    const re = new RegExp("(?:const|let|var)\\s+" + id.replace(/\$/g, "\\$") + "\\s*=(?![=>])\\s*", "g");
    let last = null;
    for (const d of code.slice(from, to).matchAll(re)) if (from + d.index < before && !scopes(from + d.index).some((f) => f.from > from && f.from < from + d.index)) last = from + d.index + d[0].length;
    if (last === null) return null;
    const end = parts(code, last, code.length)[0];
    return text.slice(last, end ? end[1] : last).split(/;|\n(?=\s*(?:const|let|var|return|if|for)\b)/)[0].trim();
  };
  const seen = new Set();
  const resolveId = (id, i, depth) => {
    for (const f of [...scopes(i), { name: null, params: [], from: 0, to: code.length, top: true }]) {
      const pos = f.params.indexOf(id);
      if (pos >= 0) {
        if (!f.name) return;
        if (seen.has(f.name + "#" + pos)) return;
        seen.add(f.name + "#" + pos);
        if (depth > 8) { out.push({ line: lineOf(i), arg: id, value: null }); return; }
        for (const c of code.matchAll(new RegExp("(?<![.\\w$])" + f.name.replace(/\$/g, "\\$") + "\\s*\\(", "g"))) {
          if (c.index >= f.at && c.index <= f.at + f.name.length + 20) continue;
          const open = c.index + c[0].length - 1;
          const given = parts(code, open + 1, closing(code, open))[pos];
          const raw = given ? text.slice(...given).trim() : "undefined";
          if (/^[A-Za-z_$][\w$]*$/.test(raw)) { resolveId(raw, c.index, depth + 1); continue; }
          out.push({ line: lineOf(c.index), arg: raw, value: jsValue(code, text, raw) });
        }
        return;
      }
      const rhs = declared(id, f.from, f.to, f.top ? code.length : i);
      if (rhs !== null) {
        if (!/^require\s*\(/.test(rhs)) out.push({ line: lineOf(code.indexOf(rhs.slice(0, 1), code.slice(0, i).lastIndexOf(id + " ="))), arg: rhs, value: jsValue(code, text, rhs) });
        return;
      }
    }
  };
  for (const id of new Set((jsCode(arg).match(/(?<![.\w$])[A-Za-z_$][\w$]*(?!\s*:)/g) || []).filter((n) => !JS_SKIP.has(n)))) resolveId(id, at, 0);
  return out;
}

module.exports = { STRING, jsCode, closing, parts, jsSources };
