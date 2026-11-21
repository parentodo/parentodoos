#!/usr/bin/env bash
# GLOSSARY: see scripts/verify/check-glossary.js. Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."
exec node scripts/verify/check-glossary.js "${@:---all}"
