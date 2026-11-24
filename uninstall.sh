#!/bin/sh
# Removes herdr-stray: the mod, its ⌘⇧O shortcut and ~/Applications/Herdr Stray.app.
# Send any strayed pane home first (Y on the placeholder), so it returns to its spot.
set -eu

HERDR_HOME="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
KEY="cmd-shift-o"
ACTION="mod.open:stray"
STATE="$HERDR_HOME/mods/stray/.float/state.json"

if [ -f "$STATE" ] && grep -q '"terminal":"' "$STATE" && [ "${1:-}" != "--force" ]; then
  echo "A pane is still strayed. Send it home first (click the \"Strayed\" placeholder, press Y),"
  echo "then run this again. Or run with --force: the strayed terminal keeps running,"
  echo "and you get it back with:  herdr-app do terminal.keep --terminal <address from hc ls>"
  exit 1
fi

pkill -f "Herdr Stray.app/Contents/MacOS/HerdrStray" 2>/dev/null || true
rm -rf "$HERDR_HOME/mods/stray" "$HOME/Applications/Herdr Stray.app"
defaults delete io.github.la-flaneur.herdr-stray >/dev/null 2>&1 || true

if [ -f "$HERDR_HOME/keys.json" ]; then
  /usr/bin/python3 - "$HERDR_HOME/keys.json" "$KEY" "$ACTION" <<'PY'
import json, sys
path, key, action = sys.argv[1:4]
with open(path) as f:
    keys = json.load(f)
if keys.get("global", {}).get(key) == action:
    del keys["global"][key]
    with open(path, "w") as f:
        json.dump(keys, f, indent=2)
        f.write("\n")
PY
fi

echo "herdr-stray removed."
