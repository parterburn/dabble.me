#!/bin/sh
# Xcode Cloud runs this after each xcodebuild action. After an archive, it fails the build if the
# app links JournalingSuggestions strongly: Macs (the iPad app on Apple silicon) don't have that
# framework, and a strong link stops the app from opening there at all (build 160, Dec 2026).
set -e

[ -n "$CI_ARCHIVE_PATH" ] || exit 0
app_binary="$CI_ARCHIVE_PATH/Products/Applications/DabbleMe.app/DabbleMe"
[ -f "$app_binary" ] || exit 0

strong=$(otool -l "$app_binary" | grep -A2 'cmd LC_LOAD_DYLIB$' | grep 'JournalingSuggestions' || true)
if [ -n "$strong" ]; then
  echo "error: DabbleMe links JournalingSuggestions strongly, so it won't open on a Mac. Keep -weak_framework JournalingSuggestions in project.yml's OTHER_LDFLAGS."
  exit 1
fi
echo "JournalingSuggestions is weak-linked (or not linked): the app opens on a Mac."
