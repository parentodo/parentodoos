"use strict";
// Preload (node --require) for tests that spawn the real CLIs: firebase-admin resolves to an in-memory fakeDb seeded
// from FAMILY_ID_TOMBSTONE_SEEDS ({ [database]: collections }), and any other Google client load throws.
const Module = require("node:module");
const { fakeDb } = require("./family-id-tombstone-fake-db");

const seeds = JSON.parse(process.env.FAMILY_ID_TOMBSTONE_SEEDS || "{}");
const FAKE_ADMIN = "family-id-tombstone-fake-admin";
const resolveFilename = Module._resolveFilename;
const load = Module._load;
Module._resolveFilename = function (request, ...rest) {
  if (/^firebase-admin(\/|$)/.test(request)) return FAKE_ADMIN;
  return resolveFilename.call(this, request, ...rest);
};
Module._load = function (request, ...rest) {
  if (request === FAKE_ADMIN) return { initializeApp: () => ({}), getFirestore: (app, database) => fakeDb(seeds[database] || {}).db };
  if (/firebase-admin|@google-cloud|googleapis/.test(request)) throw new Error(`a real client was requested: ${request}`);
  return load.call(this, request, ...rest);
};
