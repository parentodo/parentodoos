// The Firestore seam the server shift tests replace, shared by formal-trace-replay.test.js and
// calendar-oracle-wire.test.js. Only adapter-core.dbFor is swapped; every other module is the real one.
const assert = require("node:assert/strict");

const adapterCore = require("../../src/adapter-core");

// In-memory Firestore: the calls commitChainShift makes (doc/collection refs, transaction get/getAll/update, an
// equality query). Writes apply when the transaction callback resolves, as a Firestore commit does.
function memoryDb(docs) {
  const snap = (docPath) => ({
    id: docPath.split("/").pop(),
    exists: docs.has(docPath),
    data: () => (docs.has(docPath) ? structuredClone(docs.get(docPath)) : undefined),
  });
  const collectionRef = (collPath) => ({
    path: collPath,
    doc: (id) => docRef(`${collPath}/${id}`),
    where: (field, op, value) => {
      assert.equal(op, "==", `memoryDb supports equality queries only, got ${op}`);
      return { query: true, collPath, field, value };
    },
  });
  const docRef = (docPath) => ({ path: docPath, id: docPath.split("/").pop(), collection: (name) => collectionRef(`${docPath}/${name}`) });
  const read = (ref) => {
    if (!ref.query) return snap(ref.path);
    const prefix = `${ref.collPath}/`;
    const matches = [...docs.keys()]
      .filter((key) => key.startsWith(prefix) && !key.slice(prefix.length).includes("/"))
      .filter((key) => docs.get(key)[ref.field] === ref.value)
      .sort();
    return { docs: matches.map(snap) };
  };
  return {
    collection: (name) => collectionRef(name),
    async runTransaction(callback) {
      const writes = [];
      const transaction = {
        get: async (ref) => read(ref),
        getAll: async (...refs) => refs.map(read),
        update: (ref, fields) => writes.push([ref.path, fields]),
        set: (ref, fields) => writes.push([ref.path, fields, "set"]),
      };
      const result = await callback(transaction);
      for (const [docPath, fields, kind] of writes) {
        docs.set(docPath, kind === "set" ? structuredClone(fields) : { ...docs.get(docPath), ...structuredClone(fields) });
      }
      return result;
    },
  };
}

// The real chain-shift module, with only the Firestore handle replaced. chain-shift.js reads dbFor when it loads,
// so the stand-in is installed first and the module is loaded fresh.
function loadCommitChainShift(db) {
  const original = adapterCore.dbFor;
  const modulePath = require.resolve("../../src/chain-shift");
  delete require.cache[modulePath];
  adapterCore.dbFor = () => db;
  try {
    return require("../../src/chain-shift").commitChainShift;
  } finally {
    adapterCore.dbFor = original;
    delete require.cache[modulePath];
  }
}

module.exports = { memoryDb, loadCommitChainShift };
