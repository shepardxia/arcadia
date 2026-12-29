#!/bin/bash
# Undocked DevTools windows forward red close button and direct close() calls without firing on orderOut(nil).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-devtools-chrome.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Sources/Cra/UI/Windows/ChromiumWindowCorners.swift \
  Sources/Cra/UI/Windows/ChromiumChildHover.swift \
  Sources/Cra/UI/Windows/DevToolsWindowChrome.swift \
  Tests/DevToolsWindowChromeTests.swift \
  -o "$TEST_DIR/devtools-window-chrome-tests"
CRA_DATA_DIR="$TEST_DIR" "$TEST_DIR/devtools-window-chrome-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/devtools-window-chrome-tests" "$CRA_TEST_KEEP/"
