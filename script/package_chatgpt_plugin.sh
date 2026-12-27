#!/usr/bin/env bash
# Build the ChatGPT upload of plugins/dabble-me, with the logo added.
# The logo stays out of the plugin folder because the Claude directory, which reads
# that folder from main, refuses text changes in a plugin that bundles images.
# Usage: ./script/package_chatgpt_plugin.sh [output.zip]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-/tmp/dabble-me-plugin.zip}"
[[ "$OUT" = /* ]] || OUT="$PWD/$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp -R "$ROOT/plugins/dabble-me" "$WORK/"
mkdir "$WORK/dabble-me/assets"
cp "$ROOT/public/android-chrome-512x512.png" "$WORK/dabble-me/assets/logo.png"
jq '.extensions["com.openai"].interface += {logo: "./assets/logo.png", composerIcon: "./assets/logo.png"}' \
  "$ROOT/plugins/dabble-me/plugin.json" >"$WORK/dabble-me/plugin.json"

rm -f "$OUT"
(cd "$WORK" && zip -qrX "$OUT" dabble-me -x '*.DS_Store')
echo "Wrote $OUT"
