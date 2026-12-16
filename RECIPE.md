# How herdr-stray is built

## Pieces

- **The mod** (`mods/stray/main.js`). One view, three roles:
  - no role: what ⌘⇧O opens. Pops the focused pane out, or puts it back.
  - `slot`: the placeholder left in the pane's spot.
  - `ctl`: a hidden 2×2 window that takes the app's commands while a pane is out.
- **The app** (`mods/stray/app/`, Swift). An always-on-top window that runs `hc attach <terminal>` in a SwiftTerm view. Between pop-outs it stays running but hidden, and quits after 30 minutes unused.
- **They talk through files** in `mods/stray/.float/`:
  - `state.json`: the mod tells the app which terminal to show, plus its label and theme. `{"terminal": null}` means hide.
  - `cmd.json`: the app tells the mod next, prev, space-next, space-prev, show or in.
  - `alive`: the app writes the time here every second, so the mod knows whether to launch it.

## Pop out

1. Tell the app first, so the window shows the terminal right away.
2. Split a placeholder next to the pane, swap it in front, park the terminal, then rename the placeholder to the pane's name.
3. Open `ctl`, then `hc keep` the terminal (parking turns keep off).

Put back does the opposite: `terminal.keep` next to the placeholder, swap, close the placeholder.

## Gotchas

- Herdr's own windows can't float above other apps, and a second Herdr instance resizes every pane. `hc attach` on one terminal is the only safe way.
- Layout edits sent back to back don't merge; the newest wins. Wait for each step to show up in `panes()` before sending the next, and resend renames and closes if they didn't stick.
- When a pane closes, its space goes to the pane before it. That's why the placeholder is swapped in front.
- Only `pane.focus` changes the space the main window shows. `terminal.keep` lands beside the focused pane, so focus the placeholder, send keep, and switch the view back in the same moment. The main window never visibly moves.
- Overlay sizes of 1 or less are a share of the window. Use 2px for invisible windows, or they cover Herdr and eat clicks.
- SwiftTerm wants to be 80×25. Give it near-zero hugging and compression priorities or it resizes the window.
- ⌃←/→ belongs to macOS and ⌥←/→ is word-jump, hence ⌃⌥ for switching.
