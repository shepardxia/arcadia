#!/bin/bash
# Live folder plugin updates: real package replacement, origin persistence, rollback, and recovery.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-plugin-update.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/LiveFolderPluginStoreCraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" \
  -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  "${CRACORE[@]}" \
  Sources/Cra/Services/LiveFolderPluginUpdate.swift \
  Sources/Cra/Services/LiveFolderPluginStore.swift \
  Tests/LiveFolderPluginStoreSupport.swift \
  Tests/LiveFolderPluginUpdateTests.swift \
  -o "$TEST_DIR/plugin-update-tests"
"$TEST_DIR/plugin-update-tests" "$@"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/plugin-update-tests" "$CRA_TEST_KEEP/"
