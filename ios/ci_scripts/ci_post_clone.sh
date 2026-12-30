#!/bin/sh
# Xcode Cloud runs this right after cloning. DabbleMe.xcodeproj is gitignored (project.yml is the
# source of truth), so it has to be generated before Xcode Cloud can build anything.
set -e

export HOMEBREW_NO_AUTO_UPDATE=1
command -v xcodegen >/dev/null || brew install xcodegen

cd "$(dirname "$0")/.."
if [ "$CI_XCODE_CLOUD" = "TRUE" ]; then
  xcodegen generate --spec project-xcode-cloud.yml
else
  xcodegen generate
fi
