"use strict";
// An in-memory Firestore with the calls these scripts make. A test can never reach a real project through it.
function fakeDb(collections, { readOnly = false } = {}) {
  const writes = [];
  const store = Object.fromEntries(Object.entries(collections).map(([name, docs]) => [name, new Map(Object.entries(docs))]));
  const mutator = (name) => () => { throw new Error(`write call ${name} reached a read-only run`); };
  const snapshot = (id, data) => ({ id, exists: data !== undefined, data: () => data });
  const db = {
    collection(name) {
      const docs = store[name] || (store[name] = new Map());
      const query = (filter) => ({
        get: async () => {
          const found = [...docs].filter(([, data]) => filter(data)).map(([id, data]) => snapshot(id, data));
          return { docs: found, size: found.length, empty: found.length === 0 };
        },
      });
      return {
        ...query(() => true),
        where: (field, op, value) => {
          if (op !== "==") throw new Error(`unsupported op ${op}`);
          return query((data) => data[field] === value);
        },
        doc: (id) => ({
          id,
          get: async () => snapshot(id, docs.get(id)),
          set: readOnly ? mutator("set") : async (data, options) => {
            writes.push({ path: `${name}/${id}`, data, options });
            docs.set(id, options?.merge ? { ...(docs.get(id) || {}), ...data } : data);
          },
          update: mutator("update"),
          delete: mutator("delete"),
          create: mutator("create"),
        }),
        add: mutator("add"),
      };
    },
    batch: mutator("batch"),
    runTransaction: mutator("runTransaction"),
    recursiveDelete: mutator("recursiveDelete"),
    bulkWriter: mutator("bulkWriter"),
  };
  return { db, writes, store };
}

module.exports = { fakeDb };
