#!/bin/bash
# Sign the final ZIP and any smaller updates. Run after packaging and stapling.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?Expected a release app}"
PLIST="$APP/Contents/Info.plist"
export CRA_VERSION="${CRA_VERSION:?Expected the release version}"
[[ "$CRA_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
SUFFIX="$(scripts/asset-suffix.sh "$APP")"
ZIP="build/dist/Arcadia$SUFFIX.zip"
FEED="appcast$(echo "$SUFFIX" | tr '[:upper:]' '[:lower:]').xml"
PUBLIC_KEY="$(plutil -extract SUPublicEDKey raw resources/Info.plist)"
# Never publish a build that cannot consume the next release.
unzip -p "$ZIP" Arcadia.app/Contents/Info.plist | cmp - "$PLIST"
[ "$(plutil -extract SUPublicEDKey raw "$PLIST")" = "$PUBLIC_KEY" ]
[ "$(plutil -extract SUFeedURL raw "$PLIST")" = "https://github.com/shepardxia/arcadia/releases/latest/download/$FEED" ]
[ "$(plutil -extract CFBundleShortVersionString raw "$PLIST")" = "$CRA_VERSION" ]
if [ -n "${CRA_BUILD:-}" ]; then
  [ "$(plutil -extract CFBundleVersion raw "$PLIST")" = "$CRA_BUILD" ]
fi
codesign --verify --deep --strict "$APP"
unset CRA_UPDATE_URL

# The Stable channel's release (GitHub #476, docs/release.md "Channels"): scripts/promote.sh sets it. Its own
# appcast holds its signed item, which goes into this release's feeds next to the new one.
export CRA_STABLE_VERSION="${CRA_STABLE_VERSION:-$(tr -d '[:space:]' < scripts/stable-version)}"
# Before a separate Stable version is promoted, both feeds serve this release.
if [ "$CRA_STABLE_VERSION" = latest ]; then CRA_STABLE_VERSION="$CRA_VERSION"; fi
[[ "$CRA_STABLE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid Stable version" >&2; exit 1; }
STABLE_DIR="$(mktemp -d /tmp/cra-stable.XXXXXX)"
trap 'rm -rf "$STABLE_DIR"' EXIT

export CRA_STABLE_FEED="$STABLE_DIR/$FEED"
if [ "$CRA_STABLE_VERSION" != "$CRA_VERSION" ]; then
  curl -fsSL -o "$CRA_STABLE_FEED" \
    "https://github.com/shepardxia/arcadia/releases/download/v$CRA_STABLE_VERSION/$FEED"
else
  unset CRA_STABLE_FEED  # this release is Stable itself
fi
# Installed copies update from the zip; the appcast must sign the final one.
# A resumed run may have patches left from an earlier attempt.
rm -f "build/dist/Arcadia$SUFFIX-from-"*.delta
BASES="${CRA_DELTA_PREV_APPS:-}"
if [ -z "$BASES" ] && [ "${CRA_DELTAS:-1}" = 1 ]; then
  BASES="$(scripts/delta-bases.sh "$STABLE_DIR/bases" "$SUFFIX")"
fi
CRA_DELTA_PREV_APPS="$BASES" scripts/appcast.sh "$ZIP" "$APP" "${CRA_RELEASE_NOTES:-}"
# Verify against the embedded public key, even when the signing tool accepted a different key.
xcrun swift scripts/verify-update.swift "$PUBLIC_KEY" "build/dist/$FEED" "$ZIP"
