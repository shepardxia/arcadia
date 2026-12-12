#!/bin/bash
# Builds Arcadia.app into build/Arcadia.app.
#   scripts/build.sh            release build, ad-hoc signed
#   scripts/build.sh debug      debug build
#   git config --local arcadia.signingIdentity <certificate SHA-1>
#                               reuse a local signer for subsequent dev builds
#   CRA_SIGN_IDENTITY="Developer ID Application: …" scripts/build.sh
#                               distributable build (see docs/release.md)
#   CRA_PROVISIONING_PROFILE=<path> (with CRA_SIGN_IDENTITY)
#                               adds the passkey entitlements the profile grants
#   CRA_INSTALL_DIR=<dir> scripts/build.sh
#                               also copies the app to <dir>/Arcadia.app
#   CRA_ARCH=x86_64 scripts/build.sh
#                               builds for the other CPU (arm64 or x86_64) into
#                               build/<arch>/Cra.app, with that CPU's engine in
#                               vendor/engine-<arch> and SwiftPM's files in build/swiftpm-<arch>
# Cra runs on Chrome's own framework with Cra's layer (docs/chromium-engine.md), the engine
# scripts/fetch-engine.sh downloads into vendor/engine (vendor/engine-<arch> for the other CPU).
#   CRA_ENGINE_OUT=~/chromium.noindex/src/out/Cra_arm64 scripts/build.sh
#                               takes the engine from a local scripts/build-chromium.sh build instead
#   CRA_ENGINE=cef scripts/build.sh
#                               builds on CEF (vendor/cef, scripts/fetch-cef.sh), as before the switch
#   CRA_ENGINE_TEST=1           a test app of its own (dk.kildahl.cra.engine, executable CraEngine,
#                               build/engine/Cra.app) that never meets an installed Cra
# The native Arcadia build is the daily browser. Register its finished bundle
# with LaunchServices so macOS can offer it in the default-browser picker.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
CONFIG="${1:-release}"
VERSION="${CRA_VERSION:-0.0.0-dev}"
BUILD_NUMBER="${CRA_BUILD:-$(date +%Y%m%d%H%M)}"

# The host CPU keeps the usual paths; the other one gets its own engine, SwiftPM folder and
# app, so building it never replaces vendor/engine (worktrees share it) or build/Cra.app.
# scripts/release.sh finds the app with the same rule.
ARCH="${CRA_ARCH:-$(uname -m)}"
case "$ARCH" in
  arm64)  CEF_PLATFORM=macosarm64 ;;
  x86_64) CEF_PLATFORM=macosx64 ;;
  *) echo "CRA_ARCH must be arm64 or x86_64, not $ARCH" >&2; exit 1 ;;
esac
if [ "$ARCH" = "$(uname -m)" ]; then
  CEF_DIR=vendor/cef
  FINAL_APP="$ROOT/build/Arcadia.app"
  SWIFT_ARGS=(-c "$CONFIG")
else
  CEF_DIR="vendor/cef-$ARCH"
  FINAL_APP="$ROOT/build/$ARCH/Arcadia.app"
  SWIFT_ARGS=(-c "$CONFIG" --arch "$ARCH" --scratch-path "$ROOT/build/swiftpm-$ARCH")
  export CRA_CEF_DIR="$ROOT/$CEF_DIR"  # read by Package.swift
fi
ENGINE="${CRA_ENGINE:-chromium}"
EXE=Cra
if [ "$ENGINE" = chromium ]; then
  ENGINE_CPU=$([ "$ARCH" = x86_64 ] && echo x64 || echo arm64)
  if [ -n "${CRA_ENGINE_OUT:-}" ]; then
    FRAMEWORKS="$CRA_ENGINE_OUT/Cra.app/Contents/Frameworks"
  else
    ENGINE_DIR="vendor/engine$([ "$ARCH" = "$(uname -m)" ] || echo "-$ARCH")"
    ENGINE_DIR="$ENGINE_DIR" ENGINE_CPU="$ENGINE_CPU" scripts/fetch-engine.sh
    FRAMEWORKS="$ROOT/$ENGINE_DIR"
  fi
  export CRA_ENGINE=chromium CRA_ENGINE_FRAMEWORKS="$FRAMEWORKS"  # read by Package.swift
  [ -d "$CRA_ENGINE_FRAMEWORKS/Cra Framework.framework" ] || { echo "No engine in $FRAMEWORKS" >&2; exit 1; }
  # Its own SwiftPM folder: Package.swift differs between the engines.
  SWIFT_ARGS=(-c "$CONFIG" --arch "$ARCH" --scratch-path "$ROOT/build/swiftpm-engine-$ARCH")
  if [ "${CRA_ENGINE_TEST:-}" = 1 ]; then
    FINAL_APP="$ROOT/build/engine$([ "$ARCH" = "$(uname -m)" ] || echo "-$ARCH")/Cra.app"
    EXE=CraEngine
  fi
else
  CEF_DIR="$CEF_DIR" CEF_ARCH="$CEF_PLATFORM" scripts/fetch-cef.sh
fi
scripts/fetch-sparkle.sh

swift build "${SWIFT_ARGS[@]}"
BIN="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)"

# Stage the bundle, then sync it into place so the existing Cra.app directory
# keeps its identity (LaunchServices otherwise launches duplicate instances).
STAGE="$(mktemp -d /tmp/cra-stage.XXXXXX)"
APP="$STAGE/Cra.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

cp "$BIN/Cra" "$APP/Contents/MacOS/$EXE"
cp "$BIN/CraPluginHost" "$APP/Contents/MacOS/CraPluginHost"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" resources/Info.plist > "$APP/Contents/Info.plist"
# CRA_BUNDLE_ID builds under another identifier: a test build signed with one's own team and
# a provisioning profile for it (docs/release.md, "iCloud sync"). The data folder stays Cra's,
# so run such a build with CRA_DATA_DIR.
[ -n "${CRA_BUNDLE_ID:-}" ] && /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $CRA_BUNDLE_ID" "$APP/Contents/Info.plist"
# Only release builds (scripts/release.sh) check the update feed; a dev build would
# otherwise replace itself with the latest release. Intel copies have their own feed,
# since each update archive holds one CPU's app (scripts/appcast.sh).
[ "$ARCH" = x86_64 ] && /usr/libexec/PlistBuddy -c "Set :SUFeedURL https://github.com/VictorKildahl/cra/releases/latest/download/appcast-intel.xml" "$APP/Contents/Info.plist"
[ "${CRA_RELEASE:-}" = 1 ] || /usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "$APP/Contents/Info.plist"
# Google API key for Safe Browsing (docs/release.md); CraCEF hands it to Chromium.
[ -n "${CRA_GOOGLE_API_KEY:-}" ] && /usr/libexec/PlistBuddy -c "Add :CraGoogleAPIKey string $CRA_GOOGLE_API_KEY" "$APP/Contents/Info.plist"
if [ "$EXE" = CraEngine ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier dk.kildahl.cra.engine" -c "Set :CFBundleExecutable $EXE" "$APP/Contents/Info.plist"
fi
echo -n "APPL????" > "$APP/Contents/PkgInfo"
scripts/stage-app-icon.sh "$APP/Contents/Resources"
# The AppleScript dictionary (Arc's, same terms and codes: Info.plist OSAScriptingDefinition).
cp Packages/CraCore/Sources/CraCore/Resources/SFSymbolEmojiLookupTable.json "$APP/Contents/Resources/"
cp resources/Cra.sdef resources/TopDomains.json resources/RegistrySuffixes.txt "$APP/Contents/Resources/"
[ -d resources/web ] && cp -R resources/web "$APP/Contents/Resources/web"
[ -d resources/brand ] && cp -R resources/brand "$APP/Contents/Resources/brand"
[ -d resources/blocklist ] && cp -R resources/blocklist "$APP/Contents/Resources/blocklist"
[ -d resources/browsers ] && cp -R resources/browsers "$APP/Contents/Resources/browsers"
[ -d resources/app-icons ] && cp -R resources/app-icons "$APP/Contents/Resources/app-icons"
ARC_REFERENCE="${CRA_ARC_REFERENCE:-/Applications/Arc.app}"
if [ "${CRA_RELEASE:-}" != 1 ] && [ "${CRA_SIGN_IDENTITY:--}" = - ] && [ -d "$ARC_REFERENCE/Contents/Resources/ARCClients_BaseAssets.bundle" ]; then
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_StorableSidebar.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_StorableSidebar.bundle" "$APP/Contents/Resources/"
  fi
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_SidebarBanner.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_SidebarBanner.bundle" "$APP/Contents/Resources/"
  fi
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_MembershipCard.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_MembershipCard.bundle" "$APP/Contents/Resources/"
  fi
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_PictureInPicture.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_PictureInPicture.bundle" "$APP/Contents/Resources/"
  fi
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_ContextMenus.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_ContextMenus.bundle" "$APP/Contents/Resources/"
  fi
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_SiteControlCenter.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_SiteControlCenter.bundle" "$APP/Contents/Resources/"
  fi
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_SidebarPlusButton.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_SidebarPlusButton.bundle" "$APP/Contents/Resources/"
  fi
  if [ -d "$ARC_REFERENCE/Contents/Resources/ARC_SpaceCreation.bundle" ]; then
    cp -R "$ARC_REFERENCE/Contents/Resources/ARC_SpaceCreation.bundle" "$APP/Contents/Resources/"
  fi
  ARC_SETUP="$ARC_REFERENCE/Contents/Resources/ARC_AuthFeature.bundle/Contents"
  if [ -f "$ARC_SETUP/Resources/Assets.car" ]; then
    SETUP_ART="$APP/Contents/Resources/SetupArtwork.bundle/Contents"
    mkdir -p "$SETUP_ART/Resources"
    cp "$ARC_SETUP/Info.plist" "$SETUP_ART/"
    cp "$ARC_SETUP/Resources/Assets.car" "$ARC_SETUP/Resources/static-bg.png" "$SETUP_ART/Resources/"
  fi
  ARC_TOUR="$ARC_REFERENCE/Contents/Resources/ARC_WelcomeToArcFeature.bundle"
  if [ -d "$ARC_TOUR" ]; then
    cp -R "$ARC_TOUR" "$APP/Contents/Resources/"
    ARC_GUIDE_FONT="$ARC_REFERENCE/Contents/Resources/ARCClients_FontsManager.bundle/Contents/Resources/MarlinSoftSQ-ExtraBold.otf"
    if [ -f "$ARC_GUIDE_FONT" ]; then
      cp "$ARC_GUIDE_FONT" "$APP/Contents/Resources/"
    fi
  fi
  ARC_SMILE="$ARC_REFERENCE/Contents/Resources/ARC_PreferencesFeature.bundle/Contents/Resources/smiley.json"
  if [ -f "$ARC_SMILE" ]; then
    mkdir -p "$APP/Contents/Resources/brand/settings"
    cp "$ARC_SMILE" "$APP/Contents/Resources/brand/settings/"
  fi
  swift scripts/stage-arc-icons.swift "$ARC_REFERENCE" "$APP/Contents/Resources"

fi
[ -d resources/licenses ] && cp -R resources/licenses "$APP/Contents/Resources/licenses"
cp -R resources/theme-textures "$APP/Contents/Resources/theme-textures"
cp -R resources/easel-export "$APP/Contents/Resources/easel-export"
cp -R resources/LibraryArtwork.bundle resources/CaptureArtwork.bundle resources/BoostArtwork.bundle "$APP/Contents/Resources/"
cp -R resources/library-animations "$APP/Contents/Resources/library-animations"
ditto "$BIN/Lottie.framework" "$APP/Contents/Frameworks/Lottie.framework"
[ -d resources/fonts ] && cp -R resources/fonts "$APP/Contents/Resources/fonts"
cp -R resources/live-folder-plugins "$APP/Contents/Resources/live-folder-plugins"

if [ "$ENGINE" = chromium ]; then
  FW_NAME="Cra Framework"
  ditto "$CRA_ENGINE_FRAMEWORKS/$FW_NAME.framework" "$APP/Contents/Frameworks/$FW_NAME.framework"
  # Chrome's helpers name Chromium's icon in an asset catalog, which macOS prefers to their app.icns (Cra's, from
  # engine/chromium/apply.sh): without the catalog they show Cra's icon in notifications and their prompt.
  for helper in "$APP/Contents/Frameworks/$FW_NAME.framework/Versions/"*/Helpers/*.app; do
    if [ -f "$helper/Contents/Resources/app.icns" ]; then
      cp "$APP/Contents/Resources/AppIcon.icns" "$helper/Contents/Resources/app.icns"
    fi
    rm -f "$helper/Contents/Resources/Assets.car"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$helper/Contents/Info.plist" 2>/dev/null || true
  done
else
  FW_NAME="Chromium Embedded Framework"
  cp -R "$ROOT/$CEF_DIR/Release/$FW_NAME.framework" "$APP/Contents/Frameworks/"
fi
# Sparkle's XPC services are only for sandboxed apps; Cra uses Autoupdate and Updater.app.
ditto "$ROOT/vendor/sparkle/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" "$APP/Contents/Frameworks/Sparkle.framework/XPCServices"

# CEF needs one helper app per process type (see cef_variables.cmake,
# CEF_HELPER_APP_SUFFIXES). Format: "<name suffix>|<plist suffix>".
# Chrome's framework has its own helpers inside it (Versions/<version>/Helpers).
[ "$ENGINE" = chromium ] || for entry in "|" " (Alerts)|.alerts" " (GPU)|.gpu" " (Plugin)|.plugin" " (Renderer)|.renderer"; do
  NAME_SUFFIX="${entry%%|*}"
  PLIST_SUFFIX="${entry#*|}"
  HELPER="$APP/Contents/Frameworks/Cra Helper${NAME_SUFFIX}.app"
  mkdir -p "$HELPER/Contents/MacOS"
  cp "$BIN/CraHelper" "$HELPER/Contents/MacOS/Cra Helper${NAME_SUFFIX}"
  sed -e "s/__NAME_SUFFIX__/${NAME_SUFFIX}/g" -e "s/__PLIST_SUFFIX__/${PLIST_SUFFIX}/g" \
      -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
      resources/Helper-Info.plist > "$HELPER/Contents/Info.plist"
  echo -n "APPL????" > "$HELPER/Contents/PkgInfo"
  # Chromium posts page notifications from the Alerts helper too, so macOS asks for it and lists
  # it under System Settings ▸ Notifications: Cra's name and icon there, like Arc's helper.
  if [ "$NAME_SUFFIX" = " (Alerts)" ]; then
    mkdir -p "$HELPER/Contents/Resources"
    cp "$APP/Contents/Resources/AppIcon.icns" "$HELPER/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Cra" -c "Add :CFBundleIconFile string AppIcon" \
      -c "Add :NSUserNotificationAlertStyle string alert" "$HELPER/Contents/Info.plist"
  fi
done

# The Dock tile plug-in (Info.plist NSDockTilePlugIn), a SwiftPM dynamic library in a bundle.
DOCK_TILE="$APP/Contents/PlugIns/CraDockTile.docktileplugin"
mkdir -p "$DOCK_TILE/Contents/MacOS"
cp "$BIN/libCraDockTile.dylib" "$DOCK_TILE/Contents/MacOS/CraDockTile"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" resources/DockTile-Info.plist > "$DOCK_TILE/Contents/Info.plist"

# Every executable must run on the CPU this build is for (Sparkle ships universal).
for exe in "$APP/Contents/MacOS/$EXE" "$APP/Contents/MacOS/CraPluginHost" "$APP"/Contents/Frameworks/*.app/Contents/MacOS/* \
           "$DOCK_TILE/Contents/MacOS/CraDockTile" \
           "$APP/Contents/Frameworks/$FW_NAME.framework/$FW_NAME" \
           "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle"; do
  [ -e "$exe" ] || continue
  lipo "$exe" -verify_arch "$ARCH" || { echo "$exe has no $ARCH code: $(lipo -archs "$exe")" >&2; exit 1; }
done

# SwiftPM links Cra's own binaries with an rpath into the toolchain that built them
# (/Applications/Xcode….app/…/usr/lib/swift-6.2/macosx, for back-deployed Swift libraries Cra doesn't load).
# Sparkle loads through @rpath, so that path comes first: syspolicy_check calls it a fatal "Bad Load Command" and
# macOS's malware check could fail on a Mac without that Xcode (GitHub #720, 0.1.54 for Intel). It goes before
# signing; nothing in the bundle may point outside it and the system after that.
scripts/check-load-paths.sh --strip "$APP/Contents/MacOS/$EXE" "$APP/Contents/MacOS/CraPluginHost" \
  "$APP"/Contents/Frameworks/*.app/Contents/MacOS/* "$DOCK_TILE/Contents/MacOS/CraDockTile"
scripts/check-load-paths.sh "$APP"

# Helpers link the framework at launch (Sources/CraHelper/main.cc says why: ~12 MB less in each
# page, GPU and utility process). The path has to resolve inside the bundle or no page starts.
if [ "$ENGINE" = cef ]; then
HELPER_EXE="$APP/Contents/Frameworks/Cra Helper.app/Contents/MacOS/Cra Helper"
FW_LINK="$(otool -L "$HELPER_EXE" | grep -o '@executable_path/.*Chromium Embedded Framework' || true)"
[ -n "$FW_LINK" ] && [ -f "$(dirname "$HELPER_EXE")/${FW_LINK#@executable_path/}" ] ||
  { echo "Cra Helper doesn't link the framework at launch (${FW_LINK:-no load command})" >&2; exit 1; }
fi

# Every app in the bundle shows Cra's icon. macOS takes a bundle's icon from its asset catalog (CFBundleIconName)
# before its .icns, and Chrome's alerts helpers carry Chromium's: the "Cra" notification prompt and every page's
# notification showed Chromium's icon (0.1.44, a user's screenshot).
for plist in $(find "$APP" -path '*.app/Contents/Info.plist' | tr ' ' '\001'); do
  plist="$(tr '\001' ' ' <<<"$plist")"
  [[ "$plist" == "$APP/Contents/Info.plist" ]] && continue
  if /usr/libexec/PlistBuddy -c "Print :CFBundleIconName" "$plist" >/dev/null 2>&1 ||
     [ -e "$(dirname "$plist")/Resources/Assets.car" ]; then
    echo "An app in the bundle takes its icon from an asset catalog, not Cra's .icns: ${plist#"$APP"/}" >&2
    exit 1
  fi
done

# Code signing, innermost first. Ad-hoc by default; set CRA_SIGN_IDENTITY to a
# "Developer ID Application: …" identity for a distributable build with the
# hardened runtime, timestamps and the CEF entitlements. scripts/release.sh
# then notarizes the result.
IDENTITY="${CRA_SIGN_IDENTITY:--}"
LOCAL_SIGNER=""
if [ -z "${CRA_SIGN_IDENTITY:-}" ] && [ "${CRA_RELEASE:-}" != 1 ]; then
  LOCAL_SIGNER="$(git config --local --get arcadia.signingIdentity || true)"
fi
sign() {  # sign <path> [entitlements]
  local target="$1" ent="${2:-}"
  if [ -n "$LOCAL_SIGNER" ]; then
    codesign --force --sign "$LOCAL_SIGNER" --timestamp=none "$target"
  elif [ "$IDENTITY" = "-" ]; then
    codesign --force --sign - "$target"
  else
    local args=(--force --sign "$IDENTITY" --options runtime --timestamp)
    [ -n "$ent" ] && args+=(--entitlements "$ent")
    codesign "${args[@]}" "$target"
  fi
}
FW="$APP/Contents/Frameworks/$FW_NAME.framework"
# The slash: Chrome's framework is versioned, Libraries is a symlink to Versions/<version>/Libraries, and find
# doesn't descend a symlinked start point (CEF's flat framework had a real folder).
find "$FW/Libraries/" -name '*.dylib' -print0 2>/dev/null | while IFS= read -r -d '' lib; do sign "$lib"; done
if [ "$ENGINE" = chromium ]; then
  # Chrome's helpers and tools inside the framework, before the framework itself.
  for h in "$FW"/Versions/Current/Helpers/*; do
    case "$h" in
      *.app) sign "$h" "$ROOT/resources/CraHelper.entitlements" ;;  # pages, GPU, utilities: JIT and devices
      *) sign "$h" ;;                                               # crashpad handler, app-mode loader
    esac
  done
fi
sign "$FW"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign "$APP/Contents/Frameworks/Lottie.framework"
sign "$APP/Contents/MacOS/CraPluginHost"
for h in "$APP"/Contents/Frameworks/*.app; do if [ -e "$h" ]; then sign "$h" "$ROOT/resources/CraHelper.entitlements"; fi; done
sign "$DOCK_TILE"
# Passkeys need entitlements only a provisioning profile can grant: the Touch ID
# keychain group ("<app id>.webauthn", scripts/cef-patches) and, once Apple approves
# it, iCloud Keychain (web-browser.public-key-credential). With
# CRA_PROVISIONING_PROFILE=<Developer ID profile> the app embeds it and claims what
# it allows; macOS refuses to launch an app that claims more. See docs/release.md.
APP_ENTITLEMENTS="$ROOT/resources/Cra.entitlements"
if [ -n "${CRA_PROVISIONING_PROFILE:-}" ] && [ "$IDENTITY" != "-" ]; then
  PB=/usr/libexec/PlistBuddy
  PROFILE="$STAGE/profile.plist"
  security cms -D -i "$CRA_PROVISIONING_PROFILE" -o "$PROFILE"
  APP_ID="$($PB -c "Print :Entitlements:com.apple.application-identifier" "$PROFILE")"
  BUNDLE_ID="$($PB -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")"
  [ "${APP_ID#*.}" = "$BUNDLE_ID" ] || { echo "Provisioning profile is for $APP_ID, not $BUNDLE_ID" >&2; exit 1; }
  cp "$CRA_PROVISIONING_PROFILE" "$APP/Contents/embedded.provisionprofile"
  APP_ENTITLEMENTS="$STAGE/Cra.entitlements"
  cp "$ROOT/resources/Cra.entitlements" "$APP_ENTITLEMENTS"
  $PB -c "Add :com.apple.application-identifier string $APP_ID" \
      -c "Add :com.apple.developer.team-identifier string ${APP_ID%%.*}" "$APP_ENTITLEMENTS"
  if $PB -c "Print :Entitlements:keychain-access-groups" "$PROFILE" >/dev/null 2>&1; then
    $PB -c "Add :keychain-access-groups array" -c "Add :keychain-access-groups:0 string $APP_ID.webauthn" "$APP_ENTITLEMENTS"
  fi
  if [ "$($PB -c "Print :Entitlements:com.apple.developer.web-browser.public-key-credential" "$PROFILE" 2>/dev/null)" = true ]; then
    $PB -c "Add :com.apple.developer.web-browser.public-key-credential bool true" "$APP_ENTITLEMENTS"
  else
    echo "Note: the provisioning profile has no web-browser.public-key-credential; iCloud Keychain passkeys stay off" >&2
  fi
fi
sign "$APP" "$APP_ENTITLEMENTS"
if [ "$IDENTITY" != "-" ]; then
  codesign --verify --deep --strict --verbose=2 "$APP"
  # What notarization checks in every Mach-O: the identity's team and a secure timestamp. --deep passes a
  # binary that still carries its build's own signature (the engine's Libraries, 0.1.44's first Release run:
  # "not signed with a valid Developer ID certificate").
  TEAM="$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
  unsigned=0
  while IFS= read -r -d '' bin; do
    file -b "$bin" | grep -q '^Mach-O' || continue
    info="$(codesign -dv --verbose=2 "$bin" 2>&1)"
    if ! grep -q "^TeamIdentifier=$TEAM$" <<<"$info" || ! grep -q '^Timestamp=' <<<"$info"; then
      echo "Not signed for notarization (team $TEAM and a secure timestamp): ${bin#"$APP"/}" >&2
      unsigned=1
    fi
  done < <(find "$APP" -type f -print0)
  [ "$unsigned" = 0 ] || exit 1
fi

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [[ "$FINAL_APP" == */Arcadia.app ]]; then
  legacy="$(dirname "$FINAL_APP")/Cra.app"
  if [ -d "$legacy" ] && [ ! -L "$legacy" ] && [ ! -e "$FINAL_APP" ]; then
    mv "$legacy" "$FINAL_APP"
  fi
  if [ ! -e "$legacy" ] && [ ! -L "$legacy" ]; then ln -s Arcadia.app "$legacy"; fi
fi
mkdir -p "$FINAL_APP"
rsync -a --delete "$APP/" "$FINAL_APP/"
"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
rm -rf "$STAGE"
echo "Built $FINAL_APP"

# Optional copy outside ~/Documents (an app that runs from Documents makes macOS ask
# for folder access and blocks the main thread until answered).
browser_app="$FINAL_APP"
if [ -n "${CRA_INSTALL_DIR:-}" ]; then
  INSTALL_APP="$CRA_INSTALL_DIR/$(basename "$FINAL_APP")"
  mkdir -p "$CRA_INSTALL_DIR"
  if [ ! "$INSTALL_APP" -ef "$FINAL_APP" ]; then
    rsync -a --delete "$FINAL_APP/" "$INSTALL_APP/"
    "$LSREGISTER" -u "$FINAL_APP" >/dev/null 2>&1 || true
  fi
  browser_app="$INSTALL_APP"
  echo "Installed $INSTALL_APP"
fi

if [[ "$FINAL_APP" == "$ROOT/build/Arcadia.app" && "${CRA_BUNDLE_ID:-dk.kildahl.cra}" == dk.kildahl.cra ]]; then
  "$LSREGISTER" -f "$browser_app"
else
  # Cross-architecture and test bundles have their own build paths or identifiers.
  "$LSREGISTER" -u "$browser_app" >/dev/null 2>&1 || true
fi
