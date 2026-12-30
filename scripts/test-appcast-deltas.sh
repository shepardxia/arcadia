#!/bin/bash
# Tests Sparkle binary delta generation in scripts/appcast.sh:
#   1. Without CRA_DELTA_PREV_APPS: emits the standard full-update feed with no <sparkle:deltas>.
#   2. With CRA_DELTA_PREV_APPS (newline-separated, including paths with spaces): generates and signs
#      a valid .delta patch, verifies BinaryDelta apply reproduces the new app, and checks appcast.xml.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/fetch-sparkle.sh >/dev/null
DIR="$(mktemp -d /tmp/cra-appcast-deltas.XXXXXX)"
trap 'rm -rf "$DIR"' EXIT

# Throwaway Ed25519 key (32-byte seed) so nothing touches the user's login keychain.
export SPARKLE_PRIVATE_KEY="$(openssl rand -base64 32)"
export CRA_UPDATE_URL="https://example.test/releases/v0.2.0/Arcadia.zip"

STUB_BIN="$DIR/Cra"
printf 'int main(void) { return 0; }\n' | cc -arch arm64 -x c - -o "$STUB_BIN"

make_stub_app() {
  local app="$1" ver="$2" build="$3" payload="$4"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$STUB_BIN" "$app/Contents/MacOS/Cra"
  printf '%s\n' "$payload" > "$app/Contents/Resources/payload.txt"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dk.kildahl.cra</string>
<key>CFBundleExecutable</key><string>Cra</string>
<key>CFBundleShortVersionString</key><string>$ver</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
}

OLD_APP="$DIR/Previous Builds/Arcadia Previous.app"
NEW_APP="$DIR/New/Arcadia.app"
make_stub_app "$OLD_APP" "0.1.9" "202612010001" "old-content"
make_stub_app "$NEW_APP" "0.2.0" "202612050002" "new-content"

# 1. Deltas disabled: full-update feed only, no <sparkle:deltas>.
OUT_FULL="$DIR/out-full"
mkdir -p "$OUT_FULL"
ditto -c -k --keepParent "$NEW_APP" "$OUT_FULL/Arcadia.zip"
unset CRA_DELTA_PREV_APPS
CRA_STABLE_VERSION=0.2.0 scripts/appcast.sh "$OUT_FULL/Arcadia.zip" "$NEW_APP" >/dev/null
! grep -q "<sparkle:deltas>" "$OUT_FULL/appcast.xml" || { echo "FAIL: unexpected <sparkle:deltas> when disabled" >&2; exit 1; }
grep -q 'url="https://example.test/releases/v0.2.0/Arcadia.zip"' "$OUT_FULL/appcast.xml" || { echo "FAIL: missing full enclosure" >&2; exit 1; }
echo "ok: full-update feed without CRA_DELTA_PREV_APPS"

# 2. Deltas enabled with spaces in previous app path (plus a duplicate build that should be skipped).
OUT_DELTA="$DIR/out-delta"
mkdir -p "$OUT_DELTA"
ditto -c -k --keepParent "$NEW_APP" "$OUT_DELTA/Arcadia.zip"
CRA_STABLE_VERSION=0.2.0 CRA_DELTA_PREV_APPS="$(printf '%s\n%s\n' "$OLD_APP" "$NEW_APP")" \
  scripts/appcast.sh "$OUT_DELTA/Arcadia.zip" "$NEW_APP" >/dev/null

DELTA_FILE="$OUT_DELTA/Arcadia-from-202612010001.delta"
[ -s "$DELTA_FILE" ] || { echo "FAIL: delta file not created for path with spaces" >&2; exit 1; }
grep -q "<sparkle:deltas>" "$OUT_DELTA/appcast.xml" || { echo "FAIL: missing <sparkle:deltas>" >&2; exit 1; }
grep -q 'sparkle:deltaFrom="202612010001"' "$OUT_DELTA/appcast.xml" || { echo "FAIL: missing deltaFrom attribute" >&2; exit 1; }
grep -q 'url="https://example.test/releases/v0.2.0/Arcadia-from-202612010001.delta"' "$OUT_DELTA/appcast.xml" || { echo "FAIL: wrong delta URL" >&2; exit 1; }
! grep -q 'sparkle:deltaFrom="202612050002"' "$OUT_DELTA/appcast.xml" || { echo "FAIL: self-delta should be skipped" >&2; exit 1; }

# Verify the generated delta actually applies cleanly to OLD_APP and reproduces NEW_APP's payload.
APPLIED="$DIR/Applied.app"
vendor/sparkle/bin/BinaryDelta apply "$OLD_APP" "$APPLIED" "$DELTA_FILE"
cmp -s "$NEW_APP/Contents/Resources/payload.txt" "$APPLIED/Contents/Resources/payload.txt" || { echo "FAIL: applied delta payload mismatch" >&2; exit 1; }
echo "ok: delta generated, signed, listed in appcast.xml, and applied cleanly (with spaces in path)"

# Exercise the release path with a local stand-in for GitHub. Both channels point to the same base.
mkdir -p "$DIR/bin" "$DIR/archive"
ditto "$OLD_APP" "$DIR/archive/Arcadia.app"
ditto -c -k --keepParent "$DIR/archive/Arcadia.app" "$DIR/archive/Arcadia.zip"
# A delta base must come from Arcadia's own releases.
CRA_UPDATE_URL=https://github.com/shepardxia/arcadia/releases/download/v0.1.9/Arcadia.zip \
  CRA_STABLE_VERSION=0.1.9 scripts/appcast.sh "$DIR/archive/Arcadia.zip" "$DIR/archive/Arcadia.app" >/dev/null
cat > "$DIR/bin/curl" <<'STUB'
#!/bin/bash
set -eu
while [ "$1" != -o ]; do shift; done
case "$3" in
  */latest/download/appcast.xml) cp "$ARCHIVE/appcast.xml" "$2" ;;
  */download/v0.1.9/Arcadia.zip) cp "$ARCHIVE/Arcadia.zip" "$2" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$DIR/bin/curl"
bases() {
  PATH="$DIR/bin:$PATH" ARCHIVE="$DIR/archive" CRA_VERSION=0.2.0 CRA_STABLE_FEED="$DIR/archive/appcast.xml" \
    scripts/delta-bases.sh "$1" ""
}
BASES="$(bases "$DIR/bases")"
[ "$BASES" = "$DIR/bases/0.1.9/Arcadia.app" ] && [ -d "$BASES" ] || { echo "FAIL: verified bases" >&2; exit 1; }
grep -q 'sparkle:deltaFrom="202612010001"' "$OUT_DELTA/appcast-stable.xml"
cp "$DIR/archive/appcast.xml" "$DIR/archive/good.xml"
sed 's@shepardxia/arcadia@crabrowser/cra@g' "$DIR/archive/good.xml" > "$DIR/archive/appcast.xml"
[ -z "$(bases "$DIR/wrong-repo" 2>/dev/null)" ] || { echo "FAIL: another repository accepted" >&2; exit 1; }
mv "$DIR/archive/good.xml" "$DIR/archive/appcast.xml"
printf 'tampered' >> "$DIR/archive/Arcadia.zip"
[ -z "$(bases "$DIR/bad" 2>/dev/null)" ] || { echo "FAIL: corrupt archive accepted" >&2; exit 1; }
echo "ok: New and Stable deduplicated, invalid signature rejected"

# An oversized patch must not reach the feed or the release assets.
mkdir "$DIR/tiny"
printf x > "$DIR/tiny/Arcadia.zip"
CRA_STABLE_VERSION=0.2.0 CRA_DELTA_PREV_APPS="$OLD_APP" scripts/appcast.sh "$DIR/tiny/Arcadia.zip" "$NEW_APP" >/dev/null
[ ! -e "$DIR/tiny/Arcadia-from-202612010001.delta" ]
if grep -q 'deltaFrom' "$DIR/tiny/appcast.xml"; then exit 1; fi
echo "ok: oversized patch skipped"

# Intel uses its own asset names. Ignore an Apple silicon base even if the build number matches.
printf 'int main(void) { return 0; }\n' | cc -arch x86_64 -x c - -o "$STUB_BIN"
make_stub_app "$DIR/intel-old/Arcadia.app" "0.1.9" "202612010001" "old-content"
make_stub_app "$DIR/intel/Arcadia.app" "0.2.0" "202612050002" "new-content"
ditto -c -k --keepParent "$DIR/intel/Arcadia.app" "$DIR/intel/Arcadia-Intel.zip"
CRA_UPDATE_URL=https://example.test/releases/v0.2.0/Arcadia-Intel.zip CRA_STABLE_VERSION=0.2.0 \
  CRA_DELTA_PREV_APPS="$(printf '%s\n%s\n' "$OLD_APP" "$DIR/intel-old/Arcadia.app")" \
  scripts/appcast.sh "$DIR/intel/Arcadia-Intel.zip" "$DIR/intel/Arcadia.app" >/dev/null
grep -q 'Arcadia-Intel-from-202612010001.delta' "$DIR/intel/appcast-intel.xml"
vendor/sparkle/bin/BinaryDelta apply "$DIR/intel-old/Arcadia.app" "$DIR/check-intel.app" "$DIR/intel/Arcadia-Intel-from-202612010001.delta"
cmp "$DIR/intel/Arcadia.app/Contents/MacOS/Cra" "$DIR/check-intel.app/Contents/MacOS/Cra"
echo "ok: Intel feed and patch use the Intel base"
