#!/bin/sh
# Installs herdr-stray into the Herdr desktop app:
#   1. the "stray" mod     -> <Herdr home>/mods/stray
#   2. the ⌘⇧O shortcut    -> <Herdr home>/keys.json (only if ⌘⇧O is free)
#   3. the floating window -> ~/Applications/Herdr Stray.app (built from source)
# Run it again to update. Herdr home: $HERDR_APP_HOME, else ~/.config/herdr-app.
set -eu

REPO="$(cd "$(dirname "$0")" && pwd)"
HERDR_HOME="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
KEY="cmd-shift-o"
ACTION="mod.open:stray"

step() { printf '\n==> %s\n' "$*"; }
fail() { printf '\nherdr-stray: %s\n' "$*" >&2; exit 1; }

[ "$(uname)" = "Darwin" ] || fail "this needs macOS (the floating window is a Mac app)."
[ -d "$HERDR_HOME" ] || fail "no Herdr app folder at $HERDR_HOME. Install the Herdr desktop app and open it once first."
xcrun --find swift >/dev/null 2>&1 || fail "Swift isn't installed. Run: xcode-select --install   then run this again."

step "Installing the mod into $HERDR_HOME/mods/stray"
mkdir -p "$HERDR_HOME/mods/stray"
# The app's source stays in this repo; Herdr only needs the mod itself.
rm -f "$HERDR_HOME/mods/stray/lamb.svg"
cp "$REPO/mods/stray/main.js" "$REPO/mods/stray/mod.json" "$REPO/mods/stray/pasture.svg" "$REPO/mods/stray/fence.svg" "$HERDR_HOME/mods/stray/"

step "Adding the ⌘⇧O shortcut"
if [ -f "$HERDR_HOME/keys.json" ]; then
  /usr/bin/python3 - "$HERDR_HOME/keys.json" "$KEY" "$ACTION" <<'PY'
import json, shutil, sys
path, key, action = sys.argv[1:4]
with open(path) as f:
    keys = json.load(f)
binds = keys.setdefault("global", {})
current = binds.get(key)
if current == action:
    print("    already set")
elif current:
    print(f"    {key} is already bound to {current!r}, so it was left alone.")
    print(f'    To use another key, add  "your-key": "{action}"  under "global" in {path}')
else:
    shutil.copy(path, path + ".before-herdr-stray")
    binds[key] = action
    with open(path, "w") as f:
        json.dump(keys, f, indent=2)
        f.write("\n")
    print(f"    added (your previous keys.json is saved as keys.json.before-herdr-stray)")
PY
else
  echo "    No keys.json yet (Herdr writes one when it starts)."
  echo "    Open Herdr once, then run this again, or add \"$KEY\": \"$ACTION\" under \"global\" yourself."
fi

step "Building the floating window app (first build downloads SwiftTerm, ~1 min)"
sh "$REPO/mods/stray/app/build.sh"

HERDR_CLI="$(command -v herdr-app || true)"
[ -n "$HERDR_CLI" ] || HERDR_CLI="/Applications/Herdr.app/Contents/MacOS/Herdr"
if [ -x "$HERDR_CLI" ]; then
  step "Checking the mod"
  HERDR_APP_HOME="$HERDR_HOME" "$HERDR_CLI" check "$HERDR_HOME/mods/stray" || fail "the mod didn't pass Herdr's check (see above)."
fi

cat <<EOF

Done. In Herdr, click a pane and press ⌘⇧O: it pops out into its own
always-on-top window, and a "this pane is out grazing — press Y"
placeholder keeps its spot. See README.md for every shortcut.
EOF
