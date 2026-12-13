#!/bin/zsh
# Dev helper: rebuild build/Profilify.app, relaunch it, and screenshot its first window.
# Usage: scripts/devrun.sh <output.png> [seconds-to-wait]
set -euo pipefail
ROOT="${0:A:h:h}"; cd "$ROOT"
scripts/build.sh >/dev/null
osascript -e 'quit app "Profilify"' 2>/dev/null || true
sleep 1.5
open build/Profilify.app
sleep "${2:-5}"
scripts/winshot.sh Profilify "$1"
