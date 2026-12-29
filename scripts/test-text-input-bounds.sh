#!/bin/bash
# What an input method may ask a native text field, off screen without Chromium or an input method.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-text-input-bounds.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Sources/Cra/App/TextInputBounds.swift Tests/TextInputBoundsTests.swift -o "$TEST_DIR/text-input-bounds-tests"
"$TEST_DIR/text-input-bounds-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/text-input-bounds-tests" "$CRA_TEST_KEEP/"
