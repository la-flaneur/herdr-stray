# herdr-stray

Let one pane stray from the herd. **herdr-stray** pops a single [Herdr](https://herdr.dev) pane out into its own small window that floats above every other app, so an agent can sit on top of your browser while you work. Its spot in Herdr keeps its size and waits for it: *"this pane is out grazing — press Y to put it back."*

Handy on a laptop screen: keep a coding agent floating in a corner while you check the frontend it's changing.

<!-- ![herdr-stray](preview.png) -->

## What you get

- **⌘⇧O** on any pane pops it out into a floating window that stays on top of other apps and on every desktop.
- The pane's spot in Herdr keeps exactly its size and shows a placeholder. Press **Y** there to put it back.
- **Switch panes without leaving the window:** press **⌃⌥← / ⌃⌥→** (or ⌘⌥← / ⌘⌥→) to cycle through the panes of that space, and **⌃⌥↑ / ⌃⌥↓** to move to another space. Or click the window's title bar and use plain arrows as many times as you like.
- **Pick exactly which pane:** click the window's title (`demo : bash · herdr-stray`) to open a picker with every space and its panes. Star the ones you use most (☆) to keep them at the top.
- **Your main Herdr window stays put** while you switch: it keeps showing whatever space and pane you were on.
- Your other panes are never touched: no resizing, no garbled text.
- The window remembers its size and position.

## Requirements

- macOS 13 or later, on Apple Silicon (as the Herdr desktop app requires)
- The [Herdr desktop app](https://herdr.dev), opened at least once
- Xcode Command Line Tools, to build the floating window: `xcode-select --install`

## Install

```sh
git clone https://github.com/la-flaneur/herdr-stray.git
cd herdr-stray
./install.sh
```

The installer:

1. copies the `stray` mod into Herdr (`~/.config/herdr-app/mods/stray`, or `$HERDR_APP_HOME/mods/stray`)
2. binds **⌘⇧O** in Herdr's `keys.json`, but only if ⌘⇧O is free (your old file is kept as `keys.json.before-herdr-stray`)
3. builds the floating window, `~/Applications/Herdr Stray.app`, from the Swift source in this repo (the first build downloads [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and takes about a minute)
4. runs `herdr-app check` on the mod.

Herdr picks the mod up immediately: no restart needed. To update, `git pull` and run `./install.sh` again.

If ⌘⇧O is already taken, the installer leaves it alone and tells you. Bind any key you like instead, in `~/.config/herdr-app/keys.json`:

```json
{ "global": { "ctrl-alt-p": "mod.open:stray" } }
```

## Use

| Where | Key | Does |
|---|---|---|
| Herdr, on a pane | **⌘⇧O** | Pop it out |
| Herdr, on a pane | Command palette (**⌘⇧P**) → **Go stray** | Pop it out (same as ⌘⇧O) |
| Herdr, on the placeholder | **Y** (click it first) or **⌘⇧O** | Put it back |
| Floating window, anywhere | **⌃⌥← / ⌃⌥→**, or **⌘⌥← / ⌘⌥→** | Show the previous / next pane of that space (all its tabs) |
| Floating window, anywhere | **⌃⌥↑ / ⌃⌥↓**, or **⌘⌥↑ / ⌘⌥↓** | Show a pane from the previous / next space |
| Floating window | Click the title | Picker of every space and its panes: click one (or ↑/↓ and Enter) to show it, ☆ to star it (starred panes stay at the top), Esc to close |
| Floating window, title bar clicked | **← / →** and **↑ / ↓** | Same, as many times as you like |
| Floating window, title bar clicked | **Enter** or **Esc** | Back to typing in the terminal |
| Floating window | **⌘⇧O**, **put back** button, or the red or yellow window button | Put it back |

- **Drag the title bar** to move the window; drag its edges to resize it.
- **One pane at a time:** popping out another pane puts the first one back.
- **Ctrl+\\** inside the window detaches, which also puts the pane back.
- **If the window crashes or is force-quit,** the pane stays safe in Herdr's core: press Y on the placeholder to bring it back.

## How it works

Two pieces:

- **The `stray` mod** (JavaScript, `mods/stray/main.js`): the Herdr side. On ⌘⇧O it moves the pane's terminal out of the layout (`terminal.park`), leaving a placeholder pane in exactly its spot. When it's put back, it returns the terminal back into that spot (`terminal.keep`). It also handles switching panes and keeps the window's label and theme up to date.
- **Herdr Stray.app** (Swift, `mods/stray/app/`): the floating window. Herdr mods can't open real macOS windows, so this is a tiny separate app. It shows one terminal by running herdr-core's own `hc attach <terminal>` in a [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) view. Because it attaches to that one terminal only, the rest of Herdr is never resized.

The two talk through two small files in `~/.config/herdr-app/mods/stray/.float/`:
- `state.json` (mod → app): which terminal to show, its label and the theme
- `cmd.json` (app → mod): next, previous, show a given pane, or put back.

**What it runs:** `open` (to start the window app, which then stays running hidden between pop-outs so they show instantly; it quits after 30 minutes unused), `hc keep` and `hc attach`, and `/bin/sh -c "command -v hc"` (to find `hc`). It reads and writes only its own `.float` folder. No network access, beyond the one-time SwiftTerm download during the build.

## Uninstall

Put any pane that's out grazing back first, then:

```sh
./uninstall.sh
```

It removes the mod, its ⌘⇧O binding and `~/Applications/Herdr Stray.app`.

## Troubleshooting

- **Nothing happens on ⌘⇧O:**
  - Click the pane first; the mod pops out the *focused* pane.
  - Check that `keys.json` has `"cmd-shift-o": "mod.open:stray"`.
  - Check that `herdr-app status` shows no errors.
- **"Pop out" error toast mentioning `hc`:** herdr-core's CLI isn't on your PATH. It usually lives in `~/.local/bin`.
- **The window doesn't appear:** run `./install.sh` again to rebuild `~/Applications/Herdr Stray.app`. Without it, the mod falls back to a window *inside* Herdr.

## Credits

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) by Miguel de Icaza (MIT) draws the terminal.
- herdr-stray is a community mod, not affiliated with Herdr.

MIT licensed. See [LICENSE](LICENSE).
