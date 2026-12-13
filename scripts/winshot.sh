#!/bin/zsh
# Dev helper: screenshot only one on-screen window of an app.
# Usage: scripts/winshot.sh <AppOwnerName> <output.png> [window-title]
# Without a title, the first (frontmost) normal window is used.
set -euo pipefail
OWNER="$1"; OUT="$2"; TITLE="${3:-}"
ID=$(osascript -l JavaScript -e "ObjC.import('CoreGraphics'); var a=ObjC.castRefToObject(\$.CGWindowListCopyWindowInfo(1,0)); var id=''; for (var i=0;i<a.count;i++){var w=a.objectAtIndex(i); if(ObjC.unwrap(w.objectForKey('kCGWindowOwnerName'))=='$OWNER' && ObjC.unwrap(w.objectForKey('kCGWindowLayer'))==0 && ('$TITLE'=='' || ObjC.unwrap(w.objectForKey('kCGWindowName'))=='$TITLE')){id=ObjC.unwrap(w.objectForKey('kCGWindowNumber')); break}} id")
[[ -n "$ID" ]] || { echo "no window for $OWNER${TITLE:+ titled $TITLE}" >&2; exit 1; }
screencapture -x -o -l "$ID" "$OUT"
echo "$OUT (window $ID)"
