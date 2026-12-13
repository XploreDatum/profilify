#!/bin/zsh
# Builds Profilify, signs it with the XPLOREDATUM Developer ID, notarizes and staples
# the app, then builds, signs, notarizes and staples Profilify-<version>.dmg.
# Everything goes to build/release/ (app, zip, DMG, notary logs). build/Profilify.app
# stays the ad-hoc dev build, so a notarized bundle that macOS has since protected
# (com.apple.macl) never blocks dev builds. If build/release/Profilify.app itself is
# protected, the next free build/release-N/ is used instead.
# Notary credentials: keychain profile AC_PASSWORD (xcrun notarytool store-credentials).
# Sparkle: copies the notarized DMG to Profilify.dmg, signs it with the EdDSA key in the
# login Keychain (Sparkle's sign_update) and adds this version's item to docs/appcast.xml.
# PUBLISH=1 also creates the GitHub release v<version> with Profilify.dmg and commits and
# pushes docs/appcast.xml (release first, so the appcast never points at a missing file).
# Default: prints those steps instead. RELEASE_NOTES=<file.html> sets the appcast notes.
# Never deletes anything: outputs are overwritten in place.
set -euo pipefail

ROOT="${0:A:h:h}"

# True when the bundle is absent or all its files can be opened for writing.
writable_app() {
  local app="$1" f
  [[ -d "$app" ]] || return 0
  for f in Contents/MacOS/Profilify Contents/Info.plist Contents/PkgInfo \
      Contents/Resources/Assets.car Contents/Resources/AppIcon.icns \
      Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle; do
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

SPARKLE_BIN="$ROOT/.build/artifacts/sparkle/Sparkle/bin"
APPCAST="$ROOT/docs/appcast.xml"
REPO="XploreDatum/profilify"
PUBLISH="${PUBLISH:-0}"

step "Preflight"
[[ -x "$SPARKLE_BIN/sign_update" && -x "$SPARKLE_BIN/generate_keys" ]] \
  || die "Sparkle tools missing in $SPARKLE_BIN (run: swift package resolve)"
# Updates only install when the DMG is signed with the key whose public half ships in the app.
PLIST_KEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$ROOT/scripts/Info.plist")"
KEYCHAIN_KEY="$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null)" \
  || die "No Sparkle EdDSA key in the login Keychain (run $SPARKLE_BIN/generate_keys, or import a backup with -f)"
[[ "$PLIST_KEY" == "$KEYCHAIN_KEY" ]] \
  || die "SUPublicEDKey in scripts/Info.plist ($PLIST_KEY) does not match the Keychain key ($KEYCHAIN_KEY)"
python3 "$ROOT/scripts/tests/test_appcast.py" >/dev/null 2>&1 || die "appcast tests fail (python3 scripts/tests/test_appcast.py)"
if [[ "$PUBLISH" == "1" ]]; then
  command -v gh >/dev/null || die "PUBLISH=1 needs the GitHub CLI (gh)"
  gh auth status >/dev/null 2>&1 || die "PUBLISH=1: gh is not signed in (gh auth login)"
  [[ -z "$(git -C "$ROOT" status --porcelain -- . ':!docs/appcast.xml')" ]] \
    || die "PUBLISH=1: commit the release source first (only docs/appcast.xml may be uncommitted)"
  [[ -n "$(git -C "$ROOT" branch -r --contains HEAD 2>/dev/null)" ]] \
    || die "PUBLISH=1: push HEAD first, so the release tag points at published source"
fi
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
step "Sparkle: sign the update and add it to the appcast"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
UPDATE_DMG="$BUILD/Profilify.dmg"
# Stable asset name (README links to releases/latest/download/Profilify.dmg); the URL in the
# appcast is the per-version one, which never changes once released. Plain cp overwrites.
cp "$DMG" "$UPDATE_DMG"
SIGNATURE_LINE="$("$SPARKLE_BIN/sign_update" "$UPDATE_DMG")" || die "sign_update failed"
ED_SIGNATURE="$(print -r -- "$SIGNATURE_LINE" | sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p')"
[[ -n "$ED_SIGNATURE" ]] || die "Unexpected sign_update output: $SIGNATURE_LINE"
"$SPARKLE_BIN/sign_update" --verify "$UPDATE_DMG" "$ED_SIGNATURE" >/dev/null || die "EdDSA signature does not verify"
NOTES_ARGS=()
[[ -n "${RELEASE_NOTES:-}" ]] && NOTES_ARGS=(--notes-html "$RELEASE_NOTES")
python3 "$ROOT/scripts/appcast.py" --appcast "$APPCAST" --version "$BUILD_NUMBER" --short-version "$VERSION" \
  --signature "$SIGNATURE_LINE" --minimum-system-version 14.0 \
  --url "https://github.com/$REPO/releases/download/v$VERSION/Profilify.dmg" $NOTES_ARGS
xmllint --noout "$APPCAST"

if [[ "$PUBLISH" == "1" ]]; then
  step "Publish GitHub release v$VERSION"
  if gh release view "v$VERSION" --repo "$REPO" >/dev/null 2>&1; then
    [[ "${ALLOW_REPLACE:-0}" == "1" ]] || die "Release v$VERSION already exists. ALLOW_REPLACE=1 replaces its Profilify.dmg."
    gh release upload "v$VERSION" "$UPDATE_DMG" --repo "$REPO" --clobber
  else
    gh release create "v$VERSION" "$UPDATE_DMG" --repo "$REPO" \
      --target "$(git -C "$ROOT" rev-parse HEAD)" --title "Profilify $VERSION" --generate-notes
  fi
  step "Publish appcast"
  git -C "$ROOT" add docs/appcast.xml
  # A re-run after a failed push has nothing new to commit; it only pushes.
  git -C "$ROOT" diff --cached --quiet -- docs/appcast.xml \
    || git -C "$ROOT" commit -m "Appcast: Profilify $VERSION" -- docs/appcast.xml
  git -C "$ROOT" push
  print -P "%F{green}Published:%f v$VERSION; docs/appcast.xml is live after GitHub Pages deploys."
else
  print -P "%F{yellow}Next steps (or re-run with PUBLISH=1):%f
  1. gh release create v$VERSION \"$UPDATE_DMG\" --repo $REPO --title \"Profilify $VERSION\" --generate-notes
  2. git -C \"$ROOT\" commit -m \"Appcast: Profilify $VERSION\" -- docs/appcast.xml && git -C \"$ROOT\" push
  Do step 1 before step 2, so the appcast never points at a missing download."
fi
print -P "%F{green}Done:%f $DMG and $UPDATE_DMG"
