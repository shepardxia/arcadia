#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-mcp-peer.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Sources/Cra/Services/MCPPeer.swift \
  Tests/MCPPeerTests.swift -o "$TEST_DIR/mcp-peer-tests"
"$TEST_DIR/mcp-peer-tests"
# An agent's bridge running on from an app the updater has deleted (#2903), with Cra's checks on real signatures. It needs
# a Developer ID or Apple Development certificate, which CI doesn't have: CRA_TEST_SIGN_IDENTITY="Developer ID Application: …".
# Without one the certificate check still runs on a release's signature (Tests/Fixtures/CodeSignature).
if [ -n "${CRA_TEST_SIGN_IDENTITY:-}" ]; then
  # The harness's CraCore library is signed ad hoc, which a hardened copy only loads with this entitlement.
  plutil -create xml1 "$TEST_DIR/copy.entitlements"
  plutil -insert 'com\.apple\.security\.cs\.disable-library-validation' -bool true "$TEST_DIR/copy.entitlements"
  sign() {
    local to="$1"; shift
    cp "$TEST_DIR/mcp-peer-tests" "$to"
    codesign --force --timestamp=none --entitlements "$TEST_DIR/copy.entitlements" "$@" "$to" 2>/dev/null
  }
  me="$TEST_DIR/cra"
  sign "$me" --sign "$CRA_TEST_SIGN_IDENTITY" --options runtime --identifier dk.kildahl.cra.test
  sign "$TEST_DIR/earlier-cra" --sign "$CRA_TEST_SIGN_IDENTITY" --options runtime --identifier dk.kildahl.cra.test
  sign "$TEST_DIR/other-name" --sign "$CRA_TEST_SIGN_IDENTITY" --options runtime --identifier com.example.other
  sign "$TEST_DIR/not-hardened" --sign "$CRA_TEST_SIGN_IDENTITY" --identifier dk.kildahl.cra.test
  sign "$TEST_DIR/ad-hoc" --sign - --options runtime --identifier dk.kildahl.cra.test
  "$me" --deleted-bridge "$TEST_DIR/earlier-cra" own "$TEST_DIR/s1"
  "$me" --deleted-bridge "$TEST_DIR/other-name" unknown "$TEST_DIR/s2"
  "$me" --deleted-bridge "$TEST_DIR/not-hardened" unknown "$TEST_DIR/s3"
  "$me" --deleted-bridge "$TEST_DIR/ad-hoc" unknown "$TEST_DIR/s4"
else
  echo "skipped: a deleted bridge with a real signature (CRA_TEST_SIGN_IDENTITY)"
fi
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-peer-tests" "$CRA_TEST_KEEP/"
