"use strict";
// Path-keyed in-memory Firestore: enough of the Admin SDK surface for family-purge.js and account-deletion-steps.js.
function memDb(seed = {}, hooks = {}) {
  const docs = new Map();
  for (const [col, byId] of Object.entries(seed)) for (const [id, data] of Object.entries(byId)) docs.set(col + "/" + id, structuredClone(data));
  const parentOf = (path) => path.slice(0, path.lastIndexOf("/"));
  const segOf = (fp) => fp?._segments || fp?.segments || null;
  const applyUpdate = (path, fieldsOrPath, value) => {
    if (!docs.has(path)) { const e = new Error("NOT_FOUND " + path); e.code = 5; throw e; }
    const cur = structuredClone(docs.get(path));
    const set = (segs, v) => { let o = cur; for (const s of segs.slice(0, -1)) { o[s] = o[s] && typeof o[s] === "object" ? o[s] : {}; o = o[s]; } const last = segs[segs.length - 1]; if (v && v.constructor && /DeleteTransform/.test(v.constructor.name)) delete o[last]; else if (v && v.constructor && /ArrayUnion/.test(v.constructor.name)) o[last] = [...new Set([...(o[last] || []), ...(v.elements || v._elements || [])])]; else if (v && v.constructor && /ArrayRemove/.test(v.constructor.name)) { const rm = v.elements || v._elements || []; o[last] = (o[last] || []).filter((x) => !rm.includes(x)); } else o[last] = v; };
    const segs = segOf(fieldsOrPath);
    if (segs) set(segs, value);
    else for (const [k, v] of Object.entries(fieldsOrPath)) set(k.split("."), v);
    docs.set(path, cur);
  };
  const snap = (path) => ({ id: path.split("/").pop(), ref: docRef(path), exists: docs.has(path), data: () => (docs.has(path) ? structuredClone(docs.get(path)) : undefined) });
  function docRef(path) {
    return {
      id: path.split("/").pop(), path, firestore: db,
      get: async () => { if (hooks.beforeGet) await hooks.beforeGet(path); return snap(path); },
      set: async (data, opts) => { docs.set(path, opts?.merge ? { ...(docs.get(path) || {}), ...structuredClone(data) } : structuredClone(data)); },
      update: async (a, b) => applyUpdate(path, a, b),
      delete: async () => { docs.delete(path); },
      create: async (data) => { if (docs.has(path)) { const e = new Error("ALREADY_EXISTS"); e.code = 6; throw e; } docs.set(path, structuredClone(data)); },
      collection: (name) => colRef(path + "/" + name),
      listCollections: async () => [...new Set([...docs.keys()].filter((p) => p.startsWith(path + "/")).map((p) => p.slice(path.length + 1).split("/")[0]))].map((n) => colRef(path + "/" + n)),
    };
  }
  function query(colPath, filters = [], lim = Infinity) {
    const q = {
      where: (f, op, v) => query(colPath, [...filters, [f, op, v]], lim),
      select: () => q, limit: (n) => query(colPath, filters, n),
      get: async () => {
        if (hooks.beforeQuery) await hooks.beforeQuery(colPath);
        let found = [...docs.keys()].filter((p) => parentOf(p) === colPath).sort().map(snap).filter((s) => filters.every(([f, op, v]) => {
          const d = s.data()[f];
          if (op === "==") return d === v;
          if (op === "array-contains") return Array.isArray(d) && d.includes(v);
          if (op === "<=") return d != null && new Date(d) <= new Date(v);
          throw new Error("op " + op);
        }));
        found = found.slice(0, lim);
        return { docs: found, size: found.length, empty: found.length === 0 };
      },
    };
    return q;
  }
  function colRef(colPath) {
    return { id: colPath.split("/").pop(), path: colPath, firestore: db, ...query(colPath), doc: (id) => docRef(colPath + "/" + (id ?? Math.random().toString(36).slice(2))),
      listDocuments: async () => [...new Set([...docs.keys()].filter((p) => p.startsWith(colPath + "/")).map((p) => p.slice(colPath.length + 1).split("/")[0]))].map((id) => docRef(colPath + "/" + id)) };
  }
  const db = {
    collection: (name) => colRef(name),
    batch() { const ops = []; return { set: (r, d, o) => ops.push(() => r.set(d, o)), update: (r, a, b) => ops.push(() => r.update(a, b)), delete: (r) => ops.push(() => r.delete()), commit: async () => { for (const op of ops) await op(); } }; },
    async runTransaction(fn) { const ops = []; const t = { get: (x) => x.get(), set: (r, d, o) => { ops.push(() => r.set(d, o)); return t; }, update: (r, a, b) => { ops.push(() => r.update(a, b)); return t; }, delete: (r) => { ops.push(() => r.delete()); return t; } }; const out = await fn(t); for (const op of ops) await op(); return out; },
    recursiveDelete: async (ref) => { for (const p of [...docs.keys()]) if (p === ref.path || p.startsWith(ref.path + "/")) docs.delete(p); },
    getAll: async (...refs) => refs.map((r) => snap(r.path)),
  };
  const topLevel = () => { const out = {}; for (const [p, d] of docs) { const parts = p.split("/"); if (parts.length === 2) (out[parts[0]] ||= {})[parts[1]] = structuredClone(d); } return out; };
  return { db, docs, topLevel };
}
module.exports = { memDb };
