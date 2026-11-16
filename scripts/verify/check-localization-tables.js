#!/usr/bin/env node
// Usage: node scripts/verify/check-localization-tables.js
// Fails when a key used in code is missing from its table, when a catalog's sourceLanguage is not en,
// when a table entry lacks an en, ja or ko value, when a .strings table lacks a key in one language, when a translation drops a format argument,
// when a file in USER_TEXT_FILES ships an English literal outside a localization call, or when a
// named Image is neither hidden from nor labelled for VoiceOver.

const fs = require("node:fs");
const path = require("node:path");

const DEFAULT_ROOT = path.resolve(__dirname, "../..");
const SOURCE_LANGUAGE = "en";
const REQUIRED_LANGUAGES = ["en", "ja", "ko"];
const STRINGS_TABLES = ["Siri"];

const ACCESSOR_TABLE = {
  home: "Home",
  onboarding: "Onboarding",
  settings: "Settings",
  guides: "Guides",
  todos: "Todos",
  auth: "Auth",
  family: "Family",
  common: "Common",
};

const CALL_PATTERNS = [
  {
    re: new RegExp(String.raw`AppStrings\.(home|onboarding|settings|guides|todos|auth|family|common)\(\s*"([^"]+)"`, "g"),
    read: (m) => ({ table: ACCESSOR_TABLE[m[1]], key: m[2] }),
  },
  {
    re: new RegExp(String.raw`AppStrings\.(?:localized|format)\(\s*"([A-Za-z]+)",\s*"([^"]+)"`, "g"),
    read: (m) => ({ table: m[1], key: m[2] }),
  },
  {
    re: new RegExp(String.raw`ScheduleEditStrings\.(?:text|format)\(\s*"([^"]+)"`, "g"),
    read: (m) => ({ table: "ScheduleEdit", key: m[1] }),
  },
];

// Calls whose first literal is a key, and the table it resolves in when the call has no table:.
const LOCALIZED_CALLS = [
  { re: /\bString\(\s*localized:/g, name: "String(localized:)" },
  { re: /\bLocalizedStringResource\(/g, name: "LocalizedStringResource()" },
  { re: /\bSiriDialog\.(?:text|dialog)\(/g, name: "SiriDialog", table: "Siri" },
  { re: /\bSummary\(/g, name: "Summary()", parameterSummary: true },
];

// Literals inside these calls are localized, or are diagnostics a parent never sees.
const EXEMPT_CALLS = new RegExp(
  [
    String.raw`\bString\(\s*localized:`,
    String.raw`\bLocalizedStringResource\(`,
    String.raw`\bSiriDialog\.(?:text|dialog|record)\(`,
    String.raw`\bSummary\(`,
    String.raw`\bAppStrings\.\w+\(`,
    String.raw`\bScheduleEditStrings\.\w+\(`,
    String.raw`\b(?:precondition|preconditionFailure|fatalError|assert|assertionFailure|print|debugPrint)\(`,
    String.raw`\b\w*[Ll]ogger\b(?:\.\w+)*\(`,
  ].join("|"),
  "g"
);

// Files that build notification text, error messages a parent reads, or Siri text.
// Relative to parentodo-ios/Parentodo/Sources.
const USER_TEXT_FILES = [
  "Models/HardLegalScheduler.swift",
  "Models/DailyHabitScheduler.swift",
  "Models/DailyHabitScheduler+FollowUp.swift",
  "Models/BriefingScheduler+Descriptors.swift",
  "Models/PromotedTodoScheduler.swift",
  "Models/HabitStreak.swift",
  "Models/DataModelPolicy+Persistence.swift",
  "Models/TodoCreateMutationValidator.swift",
  "Repositories/TodoUpdateMutationValidator.swift",
  "Models/TodoStatusTransitionServiceLifecycle.swift",
  "Store/FamilyDataStoreLifecycle.swift",
  "Store/FamilyDataStoreScheduleShift.swift",
  "Repositories/AuthRepository.swift",
  "App/CaptureFuzzyTodoIntent.swift",
  "App/CaptureExactTodoToolIntent.swift",
  "App/OpenParentodoIntent.swift",
  "App/ParentodoAppShortcuts.swift",
  "Store/FamilyDataStoreActor.swift",
  "Store/GuideFailureCopy.swift",
  "Store/FamilyDataStoreCustomTodoCreation.swift",
  "Store/FamilyDataStore+GuideCreation.swift",
  "Repositories/TodoLifecycleAPIClientRepository.swift",
  "Repositories/TodoRepository.swift",
  "Models/ScheduleShiftService.swift",
  "Models/ScheduleIntervalValidator.swift",
  "Views/Main/ScheduleShiftModeOption.swift",
];

const GUIDE_DEFECT = "bundled Guide JSON defect; normal input never produces it";
const FIELD_NAMES = "names internal field keys; normal input never produces it";
const UNKNOWN_VALUE = "rejects a raw field value the app never writes; normal input never produces it";
const MODEL_FACING = "model-facing tool instruction; only intent titles and dialogs are localized";
const NEVER_THROWN = "legacy error type kept for a type reference; nothing throws it";

// Defaults passed separately from a computed key. `key` names the entry whose en value must equal the literal.
const KEYED_FALLBACKS = [
  ...[
    ["store.custom_todo.error.save_failed", "The Todo could not be saved."],
    ["store.todo.error.stale", "The Todo was not saved because the family data changed."],
    ["store.todo.error.invalid_request", "The Todo could not be saved."],
    ["store.todo.error.permission_denied", "The Todo was not saved because permission was denied."],
    ["store.todo.error.not_found", "The Todo could not be saved because it is no longer available."],
    ["store.todo.error.unauthenticated", "The Todo was not saved because you are signed out."],
  ].map(([key, literal]) => ({ file: "Store/FamilyDataStoreActor.swift", literal, key: `Family/${key}` })),
  ...[
    ["added", "add"],
    ["removed", "remove", "guide_unsubscribe"],
    ["upgraded", "upgrade", "guide_upgrade"],
  ].flatMap(([past, verb, prefix = "guide"]) => [
    ["stale", `The Guide was not ${past} because the family data changed.`],
    ["invalid_request", `The Guide could not be ${past}.`],
    ["permission_denied", `The Guide was not ${past} because permission was denied.`],
    ["not_found", `The Guide could not be ${past} because its data is no longer available.`],
    ["unauthenticated", `The Guide was not ${past} because you are signed out.`],
  ].map(([code, literal]) => ({ file: "Store/GuideFailureCopy.swift", literal, key: `Family/store.${prefix}.error.${code}` }))),
  ...[
    ["solo_relative.title", "Move only this Todo"],
    ["solo_pinned.title", "Pin only this Todo"],
    ["with_chain.title", "Move later Todos too"],
    ["solo_relative.detail", "This Todo moves %1$@ %2$@. It keeps following future date changes in this guide."],
    ["solo_pinned.detail", "This Todo moves %1$@ %2$@ and stays on these exact dates when the guide's dates change."],
    ["with_chain.detail", "This Todo and every later Todo in this guide move %1$@ %2$@ together."],
  ].map(([key, literal]) => ({
    file: "Views/Main/ScheduleShiftModeOption.swift",
    literal,
    key: `ScheduleEdit/schedule.edit.mode.${key}`,
  })),
];

// Literals in USER_TEXT_FILES that stay English. Interpolations are removed from `literal`.
const INTERNAL_LITERALS = [
  { file: "Models/DataModelPolicy+Persistence.swift", literal: " uses unsupported schedule fields: .", reason: FIELD_NAMES },
  { file: "Models/TodoCreateMutationValidator.swift", literal: "Guide contains an invalid Todo item.", reason: GUIDE_DEFECT },
  { file: "Models/TodoCreateMutationValidator.swift", literal: "Guide Todo schedule calendar must be Gregorian.", reason: GUIDE_DEFECT },
  { file: "Models/TodoCreateMutationValidator.swift", literal: "Guide Todo schedule target uses unsupported fields: .", reason: GUIDE_DEFECT },
  { file: "Models/TodoCreateMutationValidator.swift", literal: "Guide Todo window duration uses unsupported fields: .", reason: GUIDE_DEFECT },
  { file: "Models/TodoCreateMutationValidator.swift", literal: "Guide Todo", reason: "synthetic preflight title; never shown" },
  { file: "Models/TodoCreateMutationValidator.swift", literal: "TodoCreateMutationValidator", reason: "NSError domain" },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "Todo update contains unsupported legacy field: .", reason: FIELD_NAMES },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "Todo update contains repository-managed audit field: .", reason: FIELD_NAMES },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "shiftIntent.relativeOffset uses unsupported schedule fields: .", reason: FIELD_NAMES },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "TodoUpdateMutationValidator", reason: "NSError domain" },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "Choose a valid Todo type before saving changes.", reason: UNKNOWN_VALUE },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "Choose a valid Todo status before saving changes.", reason: UNKNOWN_VALUE },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "Choose a valid Todo precision before saving changes.", reason: UNKNOWN_VALUE },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "Choose a valid shift intent before saving changes.", reason: UNKNOWN_VALUE },
  { file: "Repositories/TodoUpdateMutationValidator.swift", literal: "Choose a valid shift offset before saving changes.", reason: UNKNOWN_VALUE },
  { file: "App/CaptureFuzzyTodoIntent.swift", literal: "Adds a Todo to ParenTodo when a time period is spoken, such as next month or this week.", reason: MODEL_FACING },
  { file: "App/CaptureFuzzyTodoIntent.swift", literal: "Full request with the task and period in the person's original language.", reason: MODEL_FACING },
  {
    file: "App/CaptureFuzzyTodoIntent.swift",
    literal:
      "Saves a Todo or appointment in ParenTodo for a range such as next week, the middle of a month, or the end of a month. " +
      "Use when no exact day was chosen. Use this tool whenever the person names ParenTodo and asks to add, save, or schedule something. " +
      "Keep the request in ParenTodo; do not hand it to the Calendar app. Does not set a time or create a calendar event.",
    reason: MODEL_FACING,
  },
  { file: "App/CaptureFuzzyTodoIntent.swift", literal: "date range", reason: MODEL_FACING },
  { file: "App/CaptureFuzzyTodoIntent.swift", literal: "next week", reason: MODEL_FACING },
  { file: "App/CaptureFuzzyTodoIntent.swift", literal: "end of month", reason: MODEL_FACING },
  { file: "App/CaptureFuzzyTodoIntent.swift", literal: "time period", reason: MODEL_FACING },
  {
    file: "App/CaptureExactTodoToolIntent.swift",
    literal:
      "Saves a Todo or appointment in ParenTodo for one exact calendar day. Use when the person names a specific day. " +
      "Keep the request in ParenTodo; do not hand it to the Calendar app. Does not set a time, book an appointment, or create a calendar event.",
    reason: MODEL_FACING,
  },
  { file: "App/CaptureExactTodoToolIntent.swift", literal: "exact date", reason: MODEL_FACING },
  { file: "App/CaptureExactTodoToolIntent.swift", literal: "specific day", reason: MODEL_FACING },
  { file: "App/CaptureExactTodoToolIntent.swift", literal: "calendar day", reason: MODEL_FACING },
  { file: "App/CaptureExactTodoToolIntent.swift", literal: "on that day", reason: MODEL_FACING },
  { file: "App/CaptureExactTodoToolIntent.swift", literal: "The task or appointment title in the person's own words.", reason: MODEL_FACING },
  { file: "App/CaptureExactTodoToolIntent.swift", literal: "The exact calendar day the person named. Do not add a time.", reason: MODEL_FACING },
  { file: "App/OpenParentodoIntent.swift", literal: "Opens ParenTodo. Does not add, change, or save a Todo.", reason: MODEL_FACING },
  { file: "Store/FamilyDataStoreActor.swift", literal: "FamilyDataStore", reason: "NSError domain" },
  { file: "Repositories/TodoRepository.swift", literal: "TodoRepository", reason: "NSError domain" },
  { file: "Store/FamilyDataStoreCustomTodoCreation.swift", literal: "FamilyDataStore", reason: "NSError domain" },
  { file: "Store/FamilyDataStore+GuideCreation.swift", literal: "FamilyDataStore", reason: "NSError domain" },
  { file: "Repositories/TodoRepository.swift", literal: "Todo updated_at is unavailable in the local revision cache", reason: FIELD_NAMES },
  {
    file: "Repositories/TodoLifecycleAPIClientRepository.swift",
    literal: "Custom Todo window resolution is unavailable.",
    reason: "protocol default for test clients; TodoLifecycleAPIClientRepository overrides it",
  },
  {
    file: "Models/ScheduleShiftService.swift",
    literal: "Schedule shifts only support year, month, week, and day components. ",
    reason: FIELD_NAMES,
  },
  { file: "Models/ScheduleShiftService.swift", literal: "Unsupported fields: .", reason: FIELD_NAMES },
  { file: "Models/ScheduleShiftService.swift", literal: "Schedule shifts require date-only Gregorian YYYY-MM-DD values. ", reason: UNKNOWN_VALUE },
  { file: "Models/ScheduleShiftService.swift", literal: " was ''.", reason: UNKNOWN_VALUE },
  {
    file: "Models/ScheduleIntervalValidator.swift",
    literal: "Previous rule requires a minimum interval before this todo. ",
    reason: NEVER_THROWN,
  },
  { file: "Models/ScheduleIntervalValidator.swift", literal: "Earliest allowed date is .", reason: NEVER_THROWN },
  ...KEYED_FALLBACKS,
];

const FORMAT_SPECIFIER = /%(?:(\d+)\$)?(?:ll|l|q|h|hh)?([@dfsuixXc])/g;
const SPECIFIER_KIND = { "@": "object", d: "integer", i: "integer", u: "integer", x: "integer", X: "integer", c: "integer", f: "double", s: "C string" };

function walk(dir, files = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, files);
    else if (entry.isFile() && entry.name.endsWith(".swift")) files.push(full);
  }
  return files;
}

const ESCAPES = { n: "\n", t: "\t", r: "\r", 0: "\0" };

function unescape(raw) {
  return raw.replace(/\\(u\{[0-9a-fA-F]+\}|[^])/g, (_, c) =>
    c.startsWith("u{") ? String.fromCodePoint(parseInt(c.slice(2, -1), 16)) : ESCAPES[c] ?? c
  );
}

function parseStringsFile(text) {
  const entries = {};
  let i = 0;
  const skipTrivia = () => {
    for (;;) {
      while (i < text.length && /\s/.test(text[i])) i++;
      if (text.startsWith("/*", i)) i = text.indexOf("*/", i) + 2;
      else if (text.startsWith("//", i)) i = text.includes("\n", i) ? text.indexOf("\n", i) : text.length;
      else return;
    }
  };
  const quoted = () => {
    skipTrivia();
    if (text[i] !== '"') throw new Error(`expected a quoted string at offset ${i}`);
    let j = i + 1;
    while (j < text.length && text[j] !== '"') j += text[j] === "\\" ? 2 : 1;
    const value = unescape(text.slice(i + 1, j));
    i = j + 1;
    return value;
  };
  const expect = (ch) => {
    skipTrivia();
    if (text[i] !== ch) throw new Error(`expected '${ch}' at offset ${i}`);
    i++;
  };
  for (skipTrivia(); i < text.length; skipTrivia()) {
    const key = quoted();
    expect("=");
    entries[key] = quoted();
    expect(";");
  }
  return entries;
}

function loadTables(resources) {
  const tables = new Map();
  for (const name of fs.readdirSync(resources)) {
    if (!name.endsWith(".xcstrings")) continue;
    const catalog = JSON.parse(fs.readFileSync(path.join(resources, name), "utf8"));
    tables.set(name.replace(".xcstrings", ""), {
      file: name,
      entries: catalog.strings || {},
      languages: [],
      sourceLanguage: catalog.sourceLanguage,
    });
  }
  const lprojs = fs.readdirSync(resources).filter((name) => name.endsWith(".lproj"));
  for (const table of STRINGS_TABLES) {
    const entries = {};
    const languages = [];
    for (const lproj of lprojs) {
      const file = path.join(resources, lproj, `${table}.strings`);
      if (!fs.existsSync(file)) continue;
      const language = lproj.replace(".lproj", "");
      languages.push(language);
      for (const [key, value] of Object.entries(parseStringsFile(fs.readFileSync(file, "utf8")))) {
        entries[key] ??= { localizations: {} };
        entries[key].localizations[language] = { stringUnit: { value } };
      }
    }
    if (languages.length > 0) tables.set(table, { file: `${table}.strings`, entries, languages });
  }
  return tables;
}

function unitValues(localization) {
  if (!localization) return [];
  if (localization.stringUnit) return [localization.stringUnit.value];
  const values = [];
  for (const cases of Object.values(localization.variations || {})) {
    for (const variant of Object.values(cases)) values.push(...unitValues(variant));
  }
  return values;
}

// Maps each argument position a value reads to its kind; unnumbered specifiers take the next position.
function formatSignature(value) {
  const signature = new Map();
  let next = 1;
  for (const [, position, conversion] of value.replace(/%%/g, "").matchAll(FORMAT_SPECIFIER)) {
    const index = position ? Number(position) : next++;
    const kind = SPECIFIER_KIND[conversion];
    if (signature.has(index) && signature.get(index) !== kind) return { signature, conflict: index };
    signature.set(index, kind);
  }
  return { signature };
}

function describeSignature(signature) {
  if (signature.size === 0) return "no format arguments";
  return [...signature].sort(([a], [b]) => a - b).map(([index, kind]) => `%${index} ${kind}`).join(", ");
}

// Plural forms of one language may each read a subset of the arguments (en one: "One todo",
// other: "%lld todos"), so the union of a language's forms is compared with the union of en's.
function unionSignature(values) {
  const union = new Map();
  for (const value of values) {
    const { signature, conflict } = formatSignature(value);
    if (conflict !== undefined) return { conflict };
    for (const [index, kind] of signature) {
      if (union.has(index) && union.get(index) !== kind) return { conflict: index };
      union.set(index, kind);
    }
  }
  return { union };
}

function checkCatalogEntries(tables, problems) {
  for (const [table, { file, entries, languages, sourceLanguage }] of tables) {
    if (sourceLanguage !== undefined && sourceLanguage !== SOURCE_LANGUAGE) {
      problems.push(`${file} — sourceLanguage is ${sourceLanguage}; every catalog must use ${SOURCE_LANGUAGE}, the development region`);
    }
    for (const [key, entry] of Object.entries(entries)) {
      if (entry.shouldTranslate === false) continue;
      const localizations = entry.localizations || {};
      const missing = new Set([...languages, ...REQUIRED_LANGUAGES].filter((language) => {
        const values = unitValues(localizations[language]);
        return values.length === 0 || values.some((value) => !value || !value.trim());
      }));
      for (const language of missing) {
        problems.push(
          languages.length > 0
            ? `${table}/${key} — missing from ${language}.lproj/${file}`
            : `${table}/${key} — no ${language} value`
        );
      }
      if (missing.size > 0) continue;
      const english = unitValues(localizations.en);
      if (english.length === 0) continue;
      const expected = unionSignature(english).union;
      for (const [language, localization] of Object.entries(localizations)) {
        const { union, conflict } = unionSignature(unitValues(localization));
        if (conflict !== undefined) {
          problems.push(`${table}/${key} — ${language} reads argument %${conflict} with two different types`);
        } else if (expected && describeSignature(union) !== describeSignature(expected)) {
          problems.push(
            `${table}/${key} — ${language} reads ${describeSignature(union)}, en reads ${describeSignature(expected)}`
          );
        }
      }
    }
  }
}

const RAW_STRING_START = /^#+"/;

// Returns every string literal (value unescaped, interpolations removed) and `code`, a
// same-length copy of the source with literals and comments blanked so that parentheses and
// argument labels can be matched without tripping over quoted text.
function lexSwift(text) {
  const literals = [];
  const code = text.split("");
  const blank = (from, to) => {
    for (let k = from; k < to; k++) if (code[k] !== "\n") code[k] = " ";
  };
  const startsLiteral = (i) => text[i] === '"' || (text[i] === "#" && RAW_STRING_START.test(text.slice(i, i + 8)));

  function readLiteral(start) {
    let hashes = 0;
    while (text[start + hashes] === "#") hashes++;
    const multiline = text.startsWith('"""', start + hashes);
    const close = (multiline ? '"""' : '"') + "#".repeat(hashes);
    const escape = "\\" + "#".repeat(hashes);
    let i = start + hashes + (multiline ? 3 : 1);
    let value = "";
    while (i < text.length && !text.startsWith(close, i)) {
      if (text.startsWith(escape + "(", i)) {
        i = skipInterpolation(i + escape.length + 1);
      } else if (text.startsWith(escape, i)) {
        const sequence = /^u\{[0-9a-fA-F]+\}/.exec(text.slice(i + escape.length))?.[0] ?? text[i + escape.length];
        if (!(multiline && sequence === "\n")) value += unescape("\\" + sequence);
        i += escape.length + sequence.length;
      } else {
        value += text[i];
        i++;
      }
    }
    if (multiline) value = value.replace(/\s+/g, " ").trim();
    return { start, end: i + close.length, value };
  }

  function skipInterpolation(i) {
    let depth = 1;
    while (i < text.length && depth > 0) {
      if (startsLiteral(i)) {
        i = readLiteral(i).end;
        continue;
      }
      if (text[i] === "(") depth++;
      else if (text[i] === ")") depth--;
      i++;
    }
    return i;
  }

  let i = 0;
  while (i < text.length) {
    if (text.startsWith("//", i)) {
      const stop = text.includes("\n", i) ? text.indexOf("\n", i) : text.length;
      blank(i, stop);
      i = stop;
    } else if (text.startsWith("/*", i)) {
      let depth = 0;
      let j = i;
      do {
        if (text.startsWith("/*", j)) {
          depth++;
          j += 2;
        } else if (text.startsWith("*/", j)) {
          depth--;
          j += 2;
        } else j++;
      } while (depth > 0 && j < text.length);
      blank(i, j);
      i = j;
    } else if (startsLiteral(i)) {
      const literal = readLiteral(i);
      literal.line = lineOf(text, i);
      literals.push(literal);
      blank(literal.start, literal.end);
      i = literal.end;
    } else {
      i++;
    }
  }
  return { text, literals, code: code.join("") };
}

function lineOf(text, index) {
  return text.slice(0, index).split("\n").length;
}

function closingBracket(code, open) {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if (code[i] === "[") depth++;
    else if (code[i] === "]" && --depth === 0) return i;
  }
  return code.length;
}

function closingParen(code, open) {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if (code[i] === "(") depth++;
    else if (code[i] === ")" && --depth === 0) return i;
  }
  return code.length;
}

// Skips whitespace in the original text; in `code` a blanked literal also reads as whitespace.
function skipSpace(text, index) {
  while (index < text.length && /\s/.test(text[index])) index++;
  return index;
}

function literalAt(literals, index) {
  return literals.find((literal) => literal.start === index);
}

// The literal passed as `label:` at the top level of the call whose parentheses span (open, close).
function labelledLiteral({ text, code, literals }, open, close, label) {
  let depth = 0;
  for (let i = open + 1; i < close; i++) {
    if (code[i] === "(" || code[i] === "[") depth++;
    else if (code[i] === ")" || code[i] === "]") depth--;
    else if (depth === 0 && code.startsWith(`${label}:`, i) && !/\w/.test(code[i - 1])) {
      return literalAt(literals, skipSpace(text, i + label.length + 1));
    }
  }
  return undefined;
}

function lookUp(tables, allKeys, table, key, where, problems) {
  const found = tables.get(table);
  if (!found) problems.push(`${where} — no ${table} table`);
  else if (Object.hasOwn(found.entries, key)) return;
  else if (allKeys.has(key)) problems.push(`${where} — key lives in ${allKeys.get(key)}`);
  else problems.push(`${where} — no entry in ${found.file}, so the English default ships in every language`);
}

// Resolves String(localized:), LocalizedStringResource and SiriDialog calls against their tables.
// Returns the literals already reported, so the bare-literal rule does not report them twice.
function checkLocalizedCalls({ where, text, lexed, tables, allKeys, used, problems }) {
  const { code, literals } = lexed;
  for (const { re, name, table: fixedTable, parameterSummary } of LOCALIZED_CALLS) {
    re.lastIndex = 0;
    let match;
    while ((match = re.exec(code)) !== null) {
      const literal = literalAt(literals, skipSpace(text, match.index + match[0].length));
      if (!literal) continue;
      const key = parameterSummary ? { value: summaryKey(text, literal) } : literal;
      const line = lineOf(text, match.index);
      let table = fixedTable;
      if (!table) {
        const open = code.indexOf("(", match.index);
        table = labelledLiteral(lexed, open, closingParen(code, open), "table")?.value;
      }
      if (!table) {
        problems.push(`${where}:${line}: ${name} ${JSON.stringify(key.value)} has no table:, so it reads Localizable — pass its domain table`);
        continue;
      }
      used.add(`${table}/${key.value}`);
      lookUp(tables, allKeys, table, key.value, `${where}:${line}: ${table}/${key.value}`, problems);
    }
  }
  const reported = new Set();
  const phrases = /\bphrases:\s*\[/g;
  let list;
  while ((list = phrases.exec(code)) !== null) {
    const close = closingBracket(code, list.index + list[0].length - 1);
    for (const literal of literals.filter((l) => l.start > list.index && l.start < close)) {
      reported.add(literal);
      const key = phraseKey(text, literal);
      used.add(`AppShortcuts/${key}`);
      lookUp(tables, allKeys, "AppShortcuts", key, `${where}:${literal.line}: AppShortcuts/${key}`, problems);
    }
  }
  const implicit = /\bLocalizedStringResource\s*=|\bshortTitle:/g;
  let match;
  while ((match = implicit.exec(code)) !== null) {
    const literal = literalAt(literals, skipSpace(text, match.index + match[0].length));
    if (!literal) continue;
    reported.add(literal);
    problems.push(
      `${where}:${lineOf(text, match.index)}: ${match[0]} ${JSON.stringify(literal.value)} reads Localizable — ` +
        `write LocalizedStringResource(${JSON.stringify(literal.value)}, table: "<Table>")`
    );
  }
  return reported;
}

// A ParameterSummary key spells each parameter as ${name}: Summary("Add \\(\\.$request)") reads "Add ${request}".
function summaryKey(text, literal) {
  return unescape(text.slice(literal.start + 1, literal.end - 1).replace(/\\\(\\\.\$(\w+)\)/g, "${$1}"));
}

// An AppShortcut phrase key spells each token as ${name}: "\\(.applicationName) 열기" reads "${applicationName} 열기".
function phraseKey(text, literal) {
  return unescape(text.slice(literal.start + 1, literal.end - 1).replace(/\\\(\.(\w+)\)/g, "${$1}"));
}

// The modifier names chained onto the expression whose last character sits at `end`.
function modifierChain(code, end) {
  const names = [];
  let i = end + 1;
  for (;;) {
    while (i < code.length && /\s/.test(code[i])) i++;
    const modifier = /^\.(\w+)/.exec(code.slice(i, i + 80));
    if (!modifier) return names;
    names.push(modifier[1]);
    i += modifier[0].length;
    while (i < code.length && /[ \t]/.test(code[i])) i++;
    if (code[i] === "(") i = closingParen(code, i) + 1;
    while (i < code.length && /[ \t]/.test(code[i])) i++;
    if (code[i] === "{") i = closingBrace(code, i) + 1;
  }
}

function closingBrace(code, open) {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if (code[i] === "{") depth++;
    else if (code[i] === "}" && --depth === 0) return i;
  }
  return code.length;
}

// VoiceOver reads a named image by its symbol or asset name ("backpack.fill") unless the image
// is hidden or labelled, and in a ja or ko run that name is English.
const NAMED_IMAGE = /\bImage\(\s*(?!uiImage:|decorative:)/g;

// A file wrapped whole in #if DEBUG (the DS catalog) never ships, so no VoiceOver user meets it.
function isDebugOnly(text) {
  return /^\s*#if DEBUG\b/.test(text) && /#endif\s*$/.test(text);
}

// The call whose open parenthesis is the nearest unclosed one before `index`, with its name
// (a leading dot kept, so `.order` names an enum case) and its top-level arguments.
function enclosingCall(code, index) {
  let depth = 0;
  for (let i = index - 1; i >= 0; i--) {
    if (code[i] === ")") depth++;
    else if (code[i] === "(" && depth-- === 0) {
      const name = /\.?\w+$/.exec(code.slice(Math.max(0, i - 80), i));
      if (!name) return null;
      return { name: name[0], args: topLevelArguments(code, i, closingParen(code, i)) };
    }
  }
  return null;
}

function topLevelArguments(code, open, close) {
  const args = [];
  let depth = 0;
  let start = open + 1;
  for (let i = open + 1; i < close; i++) {
    if ("([{".includes(code[i])) depth++;
    else if (")]}".includes(code[i])) depth--;
    else if (code[i] === "," && depth === 0) {
      args.push({ start, end: i, text: code.slice(start, i).trim() });
      start = i + 1;
    }
  }
  args.push({ start, end: close, text: code.slice(start, close).trim() });
  return args;
}

// A DS control draws the icon inside one element that speaks its own label: DSButton's icon:
// beside an accessibilityLabel: or a title, and DSSectionHeader's .order(icon, DSAction(title, ...)).
function isLabelledControlIcon(code, imageStart) {
  const call = enclosingCall(code, imageStart);
  if (!call) return false;
  const index = call.args.findIndex((arg) => arg.start <= imageStart && imageStart < arg.end);
  if (index < 0) return false;
  const arg = call.args[index].text;
  if (call.name === "DSButton" && /^icon:\s*(?:[^?]+\?\s*)?Image\(/.test(arg)) {
    const others = call.args.filter((_, i) => i !== index).map((a) => a.text);
    return others.some((a) => /^accessibilityLabel:/.test(a)) || (index > 0 && !/^\w+:/.test(call.args[0].text));
  }
  if (call.name === ".order" && index === 0 && /^Image\(/.test(arg)) {
    return call.args.length === 2 && /^DSAction\(/.test(call.args[1].text);
  }
  return false;
}

// A DSTabItem's icon is drawn inside a DSTabBar Button that speaks the item's accessibilityLabel.
function isTabItemIcon(code, imageStart) {
  const property = code.lastIndexOf("var icon: Image", imageStart);
  if (property < 0) return false;
  const body = code.indexOf("{", property);
  if (body < 0 || body > imageStart || closingBrace(code, body) < imageStart) return false;
  const owner = [...code.slice(0, property).matchAll(/\b(?:struct|class|enum|extension)\s+\w+[^{]*\{/g)].at(-1);
  return owner !== undefined && /:[^{]*\bDSTabItem\b/.test(owner[0]);
}

function checkImageLabels({ where, text, lexed, problems }) {
  const { code } = lexed;
  NAMED_IMAGE.lastIndex = 0;
  let match;
  while ((match = NAMED_IMAGE.exec(code)) !== null) {
    const open = match.index + match[0].indexOf("(");
    const chain = modifierChain(code, closingParen(code, open));
    if (chain.includes("accessibilityHidden") || chain.includes("accessibilityLabel")) continue;
    if (isLabelledControlIcon(code, match.index) || isTabItemIcon(code, match.index)) continue;
    problems.push(
      `${where}:${lineOf(text, match.index)}: ${text.slice(match.index, closingParen(code, open) + 1).replace(/\s+/g, " ")} ` +
        "has no accessibilityHidden or accessibilityLabel, so VoiceOver reads its name — hide it or give it a localized label"
    );
  }
  // ContentUnavailableView exposes a systemImage: symbol as its own element, read by name.
  const unavailable = /\bContentUnavailableView\b/g;
  while ((match = unavailable.exec(code)) !== null) {
    const start = match.index + match[0].length;
    const open = skipSpace(code, start);
    const close = code[open] === "(" ? closingParen(code, open) : code[open] === "{" ? closingBrace(code, open) : open;
    const inner = /\bsystemImage:/g;
    inner.lastIndex = open;
    let symbol;
    while ((symbol = inner.exec(code)) !== null && symbol.index < close) {
      problems.push(
        `${where}:${lineOf(text, symbol.index)}: ContentUnavailableView systemImage: is read by name — ` +
          "pass Label { Text(...) } icon: { Image(systemName: ...).accessibilityHidden(true) }"
      );
    }
  }
}

function isProse(value) {
  return /\p{L}{2,}/u.test(value) && (/\s/.test(value) || /^\p{Lu}/u.test(value));
}

function checkBareLiterals({ relative, where, lexed, reported, siriKeys, allowlist, problems }) {
  const { code, literals } = lexed;
  const exempt = [];
  EXEMPT_CALLS.lastIndex = 0;
  let match;
  while ((match = EXEMPT_CALLS.exec(code)) !== null) {
    const open = match.index + match[0].lastIndexOf("(");
    exempt.push([open, closingParen(code, open)]);
  }
  for (const literal of literals) {
    if (reported.has(literal) || !isProse(literal.value) || siriKeys.has(literal.value)) continue;
    if (exempt.some(([open, close]) => literal.start > open && literal.start < close)) continue;
    const allowed = allowlist.filter((entry) => entry.file === relative && entry.literal === literal.value);
    if (allowed.length > 0) {
      for (const entry of allowed) entry.seen = true;
      continue;
    }
    problems.push(
      `${where}:${literal.line}: ${JSON.stringify(literal.value)} is English shown to the user — ` +
        "localize it, or add it to the internal allowlist with a reason"
    );
  }
}

function checkCallSites(root, tables, problems, { userTextFiles, allowlist }) {
  const sources = path.join(root, "parentodo-ios/Parentodo/Sources");
  const allKeys = new Map();
  for (const { file, entries } of tables.values()) for (const key of Object.keys(entries)) allKeys.set(key, file);
  const siriKeys = new Set(Object.keys(tables.get("Siri")?.entries || {}));
  const used = new Set();
  const pending = new Set(userTextFiles);
  const allowed = allowlist.map((entry) => ({ ...entry, seen: false }));

  for (const file of walk(sources)) {
    const text = fs.readFileSync(file, "utf8");
    const relative = path.relative(sources, file);
    const where = path.relative(root, file);
    for (const { re, read } of CALL_PATTERNS) {
      re.lastIndex = 0;
      let match;
      while ((match = re.exec(text)) !== null) {
        const { table, key } = read(match);
        used.add(`${table}/${key}`);
        lookUp(tables, allKeys, table, key, `${where}:${lineOf(text, match.index)}: ${table}/${key}`, problems);
      }
    }
    const lexed = lexSwift(text);
    const reported = checkLocalizedCalls({ where, text, lexed, tables, allKeys, used, problems });
    if (!isDebugOnly(text)) checkImageLabels({ where, text, lexed, problems });
    if (pending.delete(relative)) {
      checkBareLiterals({ relative, where, lexed, reported, siriKeys, allowlist: allowed, problems });
    }
  }
  for (const missing of pending) problems.push(`${missing} — listed in USER_TEXT_FILES but not found`);
  for (const entry of allowed) {
    if (!entry.seen) problems.push(`${entry.file}: allowlisted ${JSON.stringify(entry.literal)} no longer appears — drop the entry`);
    if (!entry.key) continue;
    const [table, key] = [entry.key.slice(0, entry.key.indexOf("/")), entry.key.slice(entry.key.indexOf("/") + 1)];
    const english = unitValues(tables.get(table)?.entries[key]?.localizations?.en)[0];
    used.add(entry.key);
    if (english !== entry.literal) {
      problems.push(`${entry.file}: fallback ${JSON.stringify(entry.literal)} does not match ${entry.key} en ${JSON.stringify(english)}`);
    }
  }
  return used;
}

function main(root = DEFAULT_ROOT, log = console.log, options = {}) {
  const resources = path.join(root, "parentodo-ios/Parentodo/Resources");
  const tables = loadTables(resources);
  const problems = [];
  const used = checkCallSites(root, tables, problems, {
    userTextFiles: options.userTextFiles ?? USER_TEXT_FILES,
    allowlist: options.allowlist ?? INTERNAL_LITERALS,
  });
  checkCatalogEntries(tables, problems);
  if (fs.readdirSync(resources).includes("Localizable.xcstrings")) {
    problems.push("Localizable.xcstrings still exists; every key must live in a domain table");
  }

  if (problems.length === 0) {
    log(`[l10n] ${used.size} references resolve across ${tables.size} tables, every entry has ${REQUIRED_LANGUAGES.join(", ")}`);
    return 0;
  }
  for (const problem of problems) log(`[l10n] ERROR ${problem}`);
  log(`[l10n] ${problems.length} problem(s)`);
  return 1;
}

if (require.main === module) process.exit(main());

module.exports = { main };
