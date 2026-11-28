#!/usr/bin/env node
// Where a child looks for cloud credentials: google-auth-library 10 (Node ADC) takes GOOGLE_APPLICATION_CREDENTIALS
// and throws when it names no file, else ~/.config/gcloud from HOME; google-auth (Python) and gcloud take
// CLOUDSDK_CONFIG before ~/.config/gcloud; firebase-tools takes its login from configstore in XDG_CONFIG_HOME, else
// ~/.config. Run as a script, it writes the file each lookup took and whether it is there, by stat only; it never
// opens one.
"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { cleanEnv } = require("./lib/clean-env");

function lookups(env) {
  const config = path.join(env.HOME || "", ".config");
  const gac = env.GOOGLE_APPLICATION_CREDENTIALS || env.google_application_credentials;
  const sdk = env.CLOUDSDK_CONFIG;
  const xdg = env.XDG_CONFIG_HOME;
  const at = (via, file) => ({ via, file, exists: fs.existsSync(file) });
  const adc = (dir) => path.join(dir, "application_default_credentials.json");
  const firebase = (dir) => path.join(dir, "configstore", "firebase-tools.json");
  return {
    "node ADC": gac ? at("GOOGLE_APPLICATION_CREDENTIALS", gac) : at("home", adc(path.join(config, "gcloud"))),
    "python ADC": gac ? at("GOOGLE_APPLICATION_CREDENTIALS", gac) : sdk ? at("CLOUDSDK_CONFIG", adc(sdk)) : at("home", adc(path.join(config, "gcloud"))),
    "gcloud": sdk ? at("CLOUDSDK_CONFIG", path.join(sdk, "credentials.db")) : at("home", path.join(config, "gcloud", "credentials.db")),
    "firebase login": xdg ? at("XDG_CONFIG_HOME", firebase(xdg)) : at("home", firebase(config)),
  };
}

// firebase-tools writes a configstore file of its own in the fenced folder, so that lookup must take the fence file,
// which may exist; each other lookup must find no file.
function assertFenced(file, what) {
  const { XDG_CONFIG_HOME } = cleanEnv({}, "row");
  for (const [lookup, { via, file: took, exists }] of Object.entries(JSON.parse(fs.readFileSync(file, "utf8")))) {
    assert.notEqual(via, "home", what + ": " + lookup + " falls back to ~/.config");
    if (lookup === "firebase login") assert.equal(took, path.join(XDG_CONFIG_HOME, "configstore", "firebase-tools.json"), what + ": " + lookup + " takes " + took);
    else assert.equal(exists, false, what + ": " + lookup + " finds a credential file through " + via);
  }
}

if (require.main === module) fs.writeFileSync(process.argv[2], JSON.stringify(lookups(process.env)));

module.exports = { PROBE: __filename, assertFenced };
