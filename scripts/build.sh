#!/bin/zsh
# Builds a signed Profilify.app, overwriting the bundle's files in place (nothing is deleted).
# Target: build/Profilify.app (the dev build), or APP_PATH when set (release.sh uses
# build/release/Profilify.app so the dev build and the notarized build never share a bundle).
# SIGN_IDENTITY defaults to "-" (ad-hoc). With a real identity the app is signed with
# the hardened runtime and scripts/Profilify.entitlements.
# Sparkle.framework (auto-updates) is embedded in Contents/Frameworks and signed inside-out:
# Autoupdate, Updater.app, the framework, then the app. --deep is never used for signing.
set -euo pipefail

ROOT="${0:A:h:h}"
APP="${APP_PATH:-$ROOT/build/Profilify.app}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
FILES=(Contents/MacOS/Profilify Contents/Info.plist Contents/PkgInfo Contents/Resources/Assets.car Contents/Resources/AppIcon.icns
       Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle)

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
BIN_DIR="$(swift build -c release --show-bin-path)"
BIN="$BIN_DIR/Profilify"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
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

# Sparkle.framework: SwiftPM copies it next to the binary; the resolved artifact is the fallback.
# The binary loads it via @rpath, and Package.swift adds @executable_path/../Frameworks.
SPARKLE_SRC="$BIN_DIR/Sparkle.framework"
[[ -d "$SPARKLE_SRC" ]] || SPARKLE_SRC="$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
[[ -f "$SPARKLE_SRC/Versions/B/Sparkle" ]] || die "Sparkle.framework not found (run: swift package resolve)"
otool -l "$APP/Contents/MacOS/Profilify" | grep -q '@executable_path/../Frameworks' \
  || die "Profilify binary lacks the @executable_path/../Frameworks rpath (see Package.swift linkerSettings)"
# Not copied: the XPC services (Installer, Downloader) are only needed by sandboxed apps,
# and Profilify is not sandboxed (Info.plist sets SUEnableInstallerLauncherService false);
# headers and module maps are build-time only. Copying overwrites in place.
rsync -a --exclude XPCServices --exclude Headers --exclude PrivateHeaders --exclude Modules \
  "$SPARKLE_SRC" "$APP/Contents/Frameworks/"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
[[ -e "$SPARKLE/XPCServices" ]] && die "$SPARKLE/XPCServices exists (left by an older build); move it out of the bundle and run this again"

# Inside-out signing, per Sparkle's guide for apps outside the Mac App Store.
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  SIGN=(codesign --force --sign -)
else
  SIGN=(codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY")
fi
$SIGN "$SPARKLE/Versions/B/Autoupdate"
$SIGN "$SPARKLE/Versions/B/Updater.app"
$SIGN "$SPARKLE"
$SIGN --entitlements "$ROOT/scripts/Profilify.entitlements" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built $APP"
