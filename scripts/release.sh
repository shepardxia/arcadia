#!/bin/bash
# Full distributable build: build, sign, notarize, package, notarize the DMG, and
# write the Sparkle appcast for the update archive, once per CPU.
#   CRA_VERSION=0.1.0 CRA_SIGN_IDENTITY="Developer ID Application: …" scripts/release.sh
# Every release ships Apple silicon (Arcadia.dmg, Arcadia.zip, appcast.xml, appcast-stable.xml) and Intel
# (Arcadia-Intel.dmg, Arcadia-Intel.zip, appcast-intel.xml, appcast-stable-intel.xml). CRA_ARCHS="arm64" (or "x86_64")
# builds one; the Release workflow runs one per job and merges them.
# Without CRA_SIGN_IDENTITY it still produces an ad-hoc build and packages, so
# the pipeline can be exercised before certificates exist. The appcast needs the
# update signing key (SPARKLE_PRIVATE_KEY, or the "arcadia" key in the login keychain).
set -euo pipefail
cd "$(dirname "$0")/.."
export CRA_VERSION="${CRA_VERSION:?Set CRA_VERSION to the Arcadia release version}"
[[ "$CRA_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected version X.Y.Z" >&2; exit 1; }
# One build number for both CPUs.
export CRA_BUILD="${CRA_BUILD:-$(date +%Y%m%d%H%M)}"
# Release builds carry the update feed (scripts/build.sh drops it otherwise).
export CRA_RELEASE=1
IDENTITY="${CRA_SIGN_IDENTITY:--}"
ARCHS="${CRA_ARCHS:-arm64 x86_64}"

# A release ships an engine with every security fix Chrome stable has shipped: Chromium fixes security bugs only in
# its newest builds. CRA_ALLOW_OLD_ENGINE=1 ships the pinned one anyway (an urgent fix while the new engine
# is still building); say so in the release notes.
if [ "${CRA_ALLOW_OLD_ENGINE:-}" != 1 ]; then
  scripts/check-engine-update.sh --check ||
    { echo "Release stopped: the engine lacks Chrome stable's security fixes (CRA_ALLOW_OLD_ENGINE=1 to ship it anyway)" >&2; exit 1; }
fi

# CRA_RESUME=<dir> (the Release workflow's rerun, or by hand): a CPU whose signed app, DMG and
# Apple submission id are in <dir> (scripts/keep-pending.sh wrote them when a run stopped while
# Apple was still checking) is not built again: its notarization is picked up where it was.
RESUME="${CRA_RESUME:-}"
[ -n "$RESUME" ] || rm -rf build/dist
mkdir -p build/dist
for ARCH in $ARCHS; do
  case "$ARCH" in arm64|x86_64) ;; *) echo "Invalid architecture" >&2; exit 1 ;; esac
  # Never package through build/Arcadia.app, which may point at the daily installation.
  APP="build/release/$ARCH/Arcadia.app"
  DSYMS="$(dirname "$APP")/dSYMs"
  if [ -n "$RESUME" ] && [ -f "$RESUME/$ARCH/Arcadia.app.zip" ] && ls "$RESUME/$ARCH"/*.dmg.submission >/dev/null 2>&1; then
    echo "Resuming $ARCH from $RESUME/$ARCH (submission $(cat "$RESUME/$ARCH"/*.dmg.submission))"
    rm -rf "$APP" && mkdir -p "$(dirname "$APP")"
    ditto -x -k "$RESUME/$ARCH/Arcadia.app.zip" "$(dirname "$APP")"
    cp "$RESUME/$ARCH"/*.dmg "$RESUME/$ARCH"/*.dmg.submission build/dist/
    scripts/fetch-sparkle.sh   # build.sh fetches it; the appcast below signs with it
    SUFFIX="$(scripts/asset-suffix.sh "$APP")"
    [ -s "$RESUME/$ARCH/Arcadia$SUFFIX-dSYMs.zip" ] ||
      { echo "Release stopped: missing Arcadia$SUFFIX-dSYMs.zip in $RESUME/$ARCH" >&2; exit 1; }
    cp "$RESUME/$ARCH/Arcadia$SUFFIX-dSYMs.zip" "build/dist/Arcadia$SUFFIX-dSYMs.zip"
  else
    CRA_ARCH="$ARCH" CRA_INSTALL_DIR="$(dirname "$APP")" scripts/build.sh release
    # A signed release claims Touch ID and iCloud Keychain passkeys and iCloud sync, as its profile grants, before
    # Apple sees it. CRA_SKIP_ENTITLEMENTS="<why>" releases without them; say why in the notes.
    if [ "$IDENTITY" != "-" ] && [ -z "${CRA_SKIP_ENTITLEMENTS:-}" ]; then
      scripts/check-entitlements.sh "$APP" ||
        { echo "Release stopped (CRA_SKIP_ENTITLEMENTS=\"<why>\" to release anyway)" >&2; exit 1; }
    fi
    SUFFIX="$(scripts/asset-suffix.sh "$APP")"
    for dsym_bin in Cra CraPluginHost CraPinchHelper CraDockTile; do
      [ -s "$DSYMS/$dsym_bin.dSYM/Contents/Resources/DWARF/$dsym_bin" ] ||
        { echo "Release stopped: missing dSYM $DSYMS/$dsym_bin.dSYM/Contents/Resources/DWARF/$dsym_bin" >&2; exit 1; }
    done
    rm -f "build/dist/Arcadia$SUFFIX-dSYMs.zip"
    ditto -c -k --keepParent "$DSYMS" "build/dist/Arcadia$SUFFIX-dSYMs.zip"
    rm -f "build/dist/Arcadia$SUFFIX.dmg.submission"
    # The DMG holds the app as signed; its notarization covers both, and notarize-dist.sh packs it again stapled.
    scripts/package.sh "$APP"
  fi

  # The web features (docs/web-features.md): file pickers, print, dialogs, prompts and choosers on this build, in
  # the background while Apple notarizes it. 0.1.49 shipped with every upload button dead (#571) and print preview
  # 3 pt tall (#574) because nothing tried them. On a copy (stapling writes into the app), for this Mac's CPU
  # (the other CPU's app is the same code). CRA_SKIP_WEB_FEATURES="<why>" releases without it; say why in the notes.
  # Then the snapshots (scripts/scenario.sh snapshots): every scenario's snapshots against Tests/Snapshots on a 2x
  # screen, one at a time, on the same copy. Two broke on main unseen when a PR gave a fixture its icons (22 Nov
  # 2026): nothing ran them. CRA_SKIP_SNAPSHOTS="<why>" releases without them.
  WEB_FEATURES_PID=""
  if [ "$ARCH" = "$(uname -m)" ] && { [ -z "${CRA_SKIP_WEB_FEATURES:-}" ] || [ -z "${CRA_SKIP_SNAPSHOTS:-}" ]; }; then
    rm -rf build/web-features && mkdir -p build/web-features
    ditto "$APP" build/web-features/Arcadia.app
    (
      # Each writes 0 or 1 (set -e would end the subshell on the first failure, before the snapshots ran).
      if [ -z "${CRA_SKIP_WEB_FEATURES:-}" ]; then
        if CRA_APP="$PWD/build/web-features/Arcadia.app" CRA_BUDGETS=report scripts/scenario.sh web-features \
          > build/web-features/run.log 2>&1; then echo 0; else echo 1; fi > build/web-features/web-features.status
      fi
      if [ -z "${CRA_SKIP_SNAPSHOTS:-}" ]; then
        if CRA_APP="$PWD/build/web-features/Arcadia.app" scripts/scenario.sh snapshots \
          > build/web-features/snapshots.log 2>&1; then echo 0; else echo 1; fi > build/web-features/snapshots.status
      fi
    ) &
    WEB_FEATURES_PID=$!
  fi
  [ -z "${CRA_SKIP_WEB_FEATURES:-}" ] || echo "web features skipped: $CRA_SKIP_WEB_FEATURES" | tee "build/dist/web-features-$ARCH.txt"
  [ -z "${CRA_SKIP_SNAPSHOTS:-}" ] || echo "snapshots skipped: $CRA_SKIP_SNAPSHOTS" | tee "build/dist/snapshots-$ARCH.txt"

  if [ "$IDENTITY" != "-" ]; then
    # Two submissions per CPU (notarize-dist.sh): the DMG as packaged, whose ticket goes on the app, then the DMG
    # packed again with that stapled app. An install from the DMG then carries its ticket offline (GitHub #720).
    scripts/notarize-dist.sh "$APP" "build/dist/Arcadia$SUFFIX.dmg"
    # The DMG and the app inside it both carry their tickets, or the release stops.
    MNT="$(mktemp -d)"
    hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "build/dist/Arcadia$SUFFIX.dmg" > /dev/null
    if xcrun stapler validate -q "$MNT/Arcadia.app"; then IN_DMG=stapled; else IN_DMG=missing; fi
    hdiutil detach -quiet "$MNT" || true
    [ "$IN_DMG" = stapled ] || { echo "Release stopped: Arcadia.app in Arcadia$SUFFIX.dmg has no notarization ticket" >&2; exit 1; }
    xcrun stapler validate -q "build/dist/Arcadia$SUFFIX.dmg" ||
      { echo "Release stopped: Arcadia$SUFFIX.dmg has no notarization ticket" >&2; exit 1; }
    # Zip the stapled app so Sparkle updates carry the ticket offline.
    ditto -c -k --keepParent "$APP" "build/dist/Arcadia$SUFFIX.zip"
    # On its own line so set -e fails the release when Gatekeeper rejects the app.
    spctl --assess --type execute --verbose=2 "$APP"
    echo "Gatekeeper accepts $APP"
  else
    echo "Ad-hoc build: not notarized. Set CRA_SIGN_IDENTITY and notary credentials for a distributable build." >&2
  fi
  if [ -n "$WEB_FEATURES_PID" ]; then
    echo "Waiting for the web features and snapshots on $ARCH (build/web-features/run.log, snapshots.log)"
    wait "$WEB_FEATURES_PID" || true
    # Never left registered next to the installed Cra.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
      -u build/web-features/Arcadia.app 2>/dev/null || true
    rm -rf build/web-features/Arcadia.app
    if [ -z "${CRA_SKIP_WEB_FEATURES:-}" ]; then
      cp build/scenarios/web-features.txt "build/dist/web-features-$ARCH.txt"
      cat "build/dist/web-features-$ARCH.txt"
      if [ "$(cat build/web-features/web-features.status 2>/dev/null)" != 0 ]; then
        tail -40 build/web-features/run.log >&2
        echo "Release stopped: a web feature is broken on this build (docs/web-features.md)." >&2
        echo "Fix it, or CRA_SKIP_WEB_FEATURES=\"<why>\" to release anyway and say so in the notes." >&2
        exit 1
      fi
    fi
    if [ -z "${CRA_SKIP_SNAPSHOTS:-}" ]; then
      cp build/scenarios/snapshots.txt "build/dist/snapshots-$ARCH.txt" 2>/dev/null || true
      cat build/web-features/snapshots.log
      if [ "$(cat build/web-features/snapshots.status 2>/dev/null)" != 0 ]; then
        echo "Release stopped: a snapshot differs from Tests/Snapshots on this build (build/scenarios/<name>/snapshots/*.diff.png)." >&2
        echo "Fix it, re-record an intended change (CRA_SNAPSHOT_RECORD=1 scripts/scenario.sh <name>, on a Retina screen)," >&2
        echo "or CRA_SKIP_SNAPSHOTS=\"<why>\" to release anyway and say so in the notes." >&2
        exit 1
      fi
    fi
  fi
  # The workflow passes the private key only to the signing step.
  if [ "${CRA_DEFER_SPARKLE:-}" != 1 ]; then scripts/sign-release.sh "$APP"; fi
done
(cd build/dist && shopt -s nullglob && shasum -a 256 Arcadia*.zip Arcadia*.dmg Arcadia*.delta > SHA256SUMS.txt)
echo "Release artifacts in build/dist:"
ls -la build/dist
