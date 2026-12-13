#!/bin/zsh
# Builds a signed Profilify.app, overwriting the bundle's files in place (nothing is deleted).
# Target: build/Profilify.app (the dev build), or APP_PATH when set (release.sh uses
# build/release/Profilify.app so the dev build and the notarized build never share a bundle).
# SIGN_IDENTITY defaults to "-" (ad-hoc). With a real identity the app is signed with
# the hardened runtime and scripts/Profilify.entitlements.
set -euo pipefail

ROOT="${0:A:h:h}"
APP="${APP_PATH:-$ROOT/build/Profilify.app}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
FILES=(Contents/MacOS/Profilify Contents/Info.plist Contents/PkgInfo Contents/Resources/Assets.car Contents/Resources/AppIcon.icns)

die() { print -P "%F{red}error:%f $1" >&2; exit 1; }

# macOS can protect a bundle that was launched or notarized (com.apple.macl / App
# Management). Writes into it then fail with "Operation not permitted", and `cp -f`
# would unlink the old binary before failing, leaving a broken half-copied app.
# Check every file first by opening it for append without writing (changes nothing).
if [[ -d "$APP" ]]; then
  for f in $FILES; do
    if [[ -e "$APP/$f" ]] && ! { : >> "$APP/$f" } 2>/dev/null; then
      die "$APP/$f is not writable, so nothing was changed.
  macOS protects app bundles that were launched or notarized (xattr: $(xattr "$APP" 2>/dev/null | tr '\n' ' '))
  Fix: give your terminal App Management access (System Settings > Privacy & Security > App Management),
  or move the bundle aside (e.g. mv \"$APP\" \"${APP:h}/protected-old-N\") and run this again."
    fi
  done
fi

cd "$ROOT"
swift build -c release --product Profilify
BIN="$(swift build -c release --show-bin-path)/Profilify"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Plain cp (no -f): if a write is refused it fails without unlinking the existing file.
cp "$BIN" "$APP/Contents/MacOS/Profilify"
cp "$ROOT/scripts/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# App icon: Resources/AppIcon.icon (Icon Composer; default, dark and tinted appearances)
# compiles to Assets.car plus AppIcon.icns for older macOS. Resources/Assets.xcassets holds
# a light-only AppIcon.appiconset fallback; when both are given, actool uses the .icon.
ICON_PARTIAL="${APP:h}/actool-partial-Info.plist"
ICON_LOG="${APP:h}/actool.log"
if ! xcrun actool "$ROOT/Resources/Assets.xcassets" "$ROOT/Resources/AppIcon.icon" \
    --compile "$APP/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 \
    --app-icon AppIcon --output-partial-info-plist "$ICON_PARTIAL" \
    --errors --warnings --output-format human-readable-text > "$ICON_LOG" 2>&1; then
  cat "$ICON_LOG" >&2
  die "actool failed to compile the app icon (log: $ICON_LOG)"
fi
grep -q 'error:' "$ICON_LOG" && { cat "$ICON_LOG" >&2; die "actool reported errors (log: $ICON_LOG)"; }
grep -q 'warning:' "$ICON_LOG" && print -P "%F{yellow}actool warnings:%f\n$(grep 'warning:' "$ICON_LOG")" >&2
for f in Assets.car AppIcon.icns; do
  [[ -s "$APP/Contents/Resources/$f" ]] || die "actool did not produce Contents/Resources/$f (log: $ICON_LOG)"
done

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - --entitlements "$ROOT/scripts/Profilify.entitlements" "$APP"
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT/scripts/Profilify.entitlements" "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"
echo "Built $APP"
