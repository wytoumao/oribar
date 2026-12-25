#!/usr/bin/env bash
# Builds, checks and publishes the site, then checks the live copy.
#   CLOUDFLARE_API_TOKEN=... ./deploy.sh
# The token needs Workers Scripts and Workers Routes write access. Keep it out of this repository.
set -euo pipefail
cd "$(dirname "$0")"
: "${CLOUDFLARE_API_TOKEN:?set CLOUDFLARE_API_TOKEN first}"
export WRANGLER_SEND_METRICS=false

node build.mjs
node --test --test-reporter=dot test.mjs & unit=$!
node browser-test.mjs & browser=$!
wait "$unit"
wait "$browser"

npx --yes wrangler@4.177.0 deploy
node live-test.mjs
SITE="$(node -p "require('./src/release.js').site")" node browser-test.mjs
