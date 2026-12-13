#!/bin/zsh
# Builds Profilify, signs it with the XPLOREDATUM Developer ID, notarizes and staples
# the app, then builds, signs, notarizes and staples Profilify-<version>.dmg.
# Everything goes to build/release/ (app, zip, DMG, notary logs). build/Profilify.app
# stays the ad-hoc dev build, so a notarized bundle that macOS has since protected
# (com.apple.macl) never blocks dev builds. If build/release/Profilify.app itself is
# protected, the next free build/release-N/ is used instead.
# Notary credentials: keychain profile AC_PASSWORD (xcrun notarytool store-credentials).
# Never deletes anything: outputs are overwritten in place.
set -euo pipefail

ROOT="${0:A:h:h}"

# True when the bundle is absent or all its files can be opened for writing.
writable_app() {
  local app="$1" f
  [[ -d "$app" ]] || return 0
  for f in Contents/MacOS/Profilify Contents/Info.plist Contents/PkgInfo \
      Contents/Resources/Assets.car Contents/Resources/AppIcon.icns; do
    [[ -e "$app/$f" ]] || continue
    { : >> "$app/$f" } 2>/dev/null || return 1
  done
}
BUILD="$ROOT/build/release"
n=1
# The output folder is usable when its app and any earlier DMG staging copy are writable.
usable_folder() {
  local app
  for app in "$1/Profilify.app" "$1"/dmg-stage-*/Profilify.app(N); do
    writable_app "$app" || return 1
  done
}
while ! usable_folder "$BUILD"; do
  n=$((n + 1)); BUILD="$ROOT/build/release-$n"
done
mkdir -p "$BUILD"
APP="$BUILD/Profilify.app"
TEAM_ID="SUHRWJYB95"
IDENTITY="Developer ID Application: XPLOREDATUM TECHNOLOGIES LLP ($TEAM_ID)"
NOTARY_PROFILE="${NOTARY_PROFILE:-AC_PASSWORD}"

step() { print -P "%F{cyan}==> $1%f"; }
die()  { print -P "%F{red}error:%f $1" >&2; exit 1; }

step "Preflight"
[[ "$(security find-identity -v -p codesigning)" == *"$IDENTITY"* ]] || die "Signing identity not found: $IDENTITY"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
  || die "Notary profile $NOTARY_PROFILE not usable. Create it: xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <id> --team-id $TEAM_ID"

step "Build and sign app (hardened runtime)"
print "Output folder: $BUILD"
APP_PATH="$APP" SIGN_IDENTITY="$IDENTITY" "$ROOT/scripts/build.sh"
SIG_INFO="$(codesign -dvv "$APP" 2>&1)"
[[ "$SIG_INFO" == *"TeamIdentifier=$TEAM_ID"* ]] || die "App not signed by team $TEAM_ID"
[[ "$SIG_INFO" == *"(runtime)"* ]] || die "Hardened runtime missing"
# build.sh compiles the app icon (actool) before signing; confirm it shipped in the signed bundle.
for f in Assets.car AppIcon.icns; do
  [[ -s "$APP/Contents/Resources/$f" ]] || die "App icon missing: Contents/Resources/$f"
done
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$APP/Contents/Info.plist" 2>/dev/null)" == "AppIcon" ]] \
  || die "CFBundleIconName is not AppIcon in $APP/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$BUILD/Profilify-$VERSION.dmg"

# Submits a file, waits, and fails with the notary log saved if it is not Accepted.
notarize() {
  local file="$1" label="$2" out="$BUILD/notary-$2.json" id notary_status
  step "Notarize $label"
  xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$out" || true
  id="$(/usr/bin/plutil -extract id raw -o - "$out" 2>/dev/null || true)"
  notary_status="$(/usr/bin/plutil -extract status raw -o - "$out" 2>/dev/null || true)"
  [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" "$BUILD/notary-$label-log.json" >/dev/null 2>&1 || true
  [[ "$notary_status" == "Accepted" ]] || die "Notarization of $label: ${notary_status:-no result} (see $out and $BUILD/notary-$label-log.json)"
}

ZIP="$BUILD/Profilify-$VERSION-notarize.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
notarize "$ZIP" app
step "Staple app"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

step "Build DMG"
STAGE="$BUILD/dmg-stage-$VERSION"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Profilify.app"
[[ -L "$STAGE/Applications" ]] || ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Profilify $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
notarize "$DMG" dmg
step "Staple DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

step "Gatekeeper checks"
spctl -a -vvv -t exec "$APP"
spctl -a -vvv -t open --context context:primary-signature "$DMG"
print -P "%F{green}Done:%f $DMG"
