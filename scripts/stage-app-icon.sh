#!/bin/bash
# Package the layered icon for current macOS and its ICNS fallback for older systems.
set -euo pipefail
output="$1"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -RL brand/AppIcon.icon "$stage/AppIcon.icon"
mkdir "$stage/catalog"
xcrun actool "$stage/AppIcon.icon" --compile "$stage/catalog" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$stage/Info.plist" --output-format human-readable-text
cp "$stage/catalog/Assets.car" resources/AppIcon.icns "$output/"
