#!/usr/bin/env node
// Where a child looks for Google credentials: google-auth-library 10 (Node ADC) takes GOOGLE_APPLICATION_CREDENTIALS
// and throws when it names no file, else ~/.config/gcloud from HOME; google-auth (Python) and gcloud take
// CLOUDSDK_CONFIG before ~/.config/gcloud. Run as a script, it writes the lookup each took and whether a file is there,
// by stat only; it never opens one.
"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

function lookups(env) {
  const home = path.join(env.HOME || "", ".config", "gcloud");
  const gac = env.GOOGLE_APPLICATION_CREDENTIALS || env.google_application_credentials;
  const sdk = env.CLOUDSDK_CONFIG;
  const at = (via, file) => ({ via, exists: fs.existsSync(file) });
  const adc = (dir) => path.join(dir, "application_default_credentials.json");
  return {
    "node ADC": gac ? at("GOOGLE_APPLICATION_CREDENTIALS", gac) : at("home", adc(home)),
    "python ADC": gac ? at("GOOGLE_APPLICATION_CREDENTIALS", gac) : sdk ? at("CLOUDSDK_CONFIG", adc(sdk)) : at("home", adc(home)),
    "gcloud": sdk ? at("CLOUDSDK_CONFIG", path.join(sdk, "credentials.db")) : at("home", path.join(home, "credentials.db")),
  };
}

function assertFenced(file, what) {
  for (const [lookup, { via, exists }] of Object.entries(JSON.parse(fs.readFileSync(file, "utf8")))) {
    assert.notEqual(via, "home", what + ": " + lookup + " falls back to ~/.config/gcloud");
    assert.equal(exists, false, what + ": " + lookup + " finds a credential file through " + via);
  }
}

if (require.main === module) fs.writeFileSync(process.argv[2], JSON.stringify(lookups(process.env)));

module.exports = { PROBE: __filename, assertFenced };
