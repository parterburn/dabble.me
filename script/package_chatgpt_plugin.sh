#!/usr/bin/env bash
# Build the ChatGPT upload: the shared skills, the ChatGPT manifest and README, and the
# logo. The logo and the ChatGPT files stay out of plugins/dabble-me because the Claude
# directory refuses updates to a folder that contains them. See docs/plugins.md.
# Usage: ./script/package_chatgpt_plugin.sh [output.zip]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-/tmp/dabble-me-plugin.zip}"
[[ "$OUT" = /* ]] || OUT="$PWD/$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp -R "$ROOT/plugins/dabble-me" "$WORK/"
cp "$ROOT"/plugins/dabble-me-chatgpt/* "$WORK/dabble-me/"
mkdir "$WORK/dabble-me/assets"
cp "$ROOT/public/android-chrome-512x512.png" "$WORK/dabble-me/assets/logo.png"

rm -f "$OUT"
(cd "$WORK" && zip -qrX "$OUT" dabble-me -x '*.DS_Store')
echo "Wrote $OUT"
