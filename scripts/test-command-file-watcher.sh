#!/bin/bash
# Kernel vnode watcher for CRA_COMMAND_FILE: appends, truncation, atomic replace, and /dev/null.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-cmd-watcher.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Sources/Cra/Services/CommandFileWatcher.swift \
  Tests/CommandFileWatcherTests.swift -o "$TEST_DIR/cmd-watcher-tests"
"$TEST_DIR/cmd-watcher-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/cmd-watcher-tests" "$CRA_TEST_KEEP/"
